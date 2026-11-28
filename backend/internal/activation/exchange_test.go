package activation_test

import (
	"errors"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/activation"
	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
	"assistant-backend/internal/testutil"
)

const (
	ttl      = 90 * 24 * time.Hour
	maxLife  = 365 * 24 * time.Hour
	nextHour = time.Hour
)

// input собирает вход обмена для открытого кода plain; хэш токена у каждого вызова новый.
func input(plain string) activation.Input {
	return activation.Input{
		CodeHash:    security.Hash(security.NormalizeActivationCode(plain), testutil.Pepper),
		TokenHash:   security.Hash(uuid.NewString(), testutil.Pepper),
		DeviceLabel: "iPhone",
		TTL:         ttl,
		MaxLifetime: maxLife,
	}
}

func exchange(db *gorm.DB, in activation.Input) (activation.Result, error) {
	var res activation.Result
	err := db.Transaction(func(tx *gorm.DB) error {
		var err error
		res, err = activation.Exchange(tx, in)
		return err
	})
	return res, err
}

func scalar[T any](t *testing.T, db *gorm.DB, q string, args ...any) T {
	t.Helper()
	var v T
	if err := db.Raw(q, args...).Scan(&v).Error; err != nil {
		t.Fatalf("%s: %v", q, err)
	}
	return v
}

func count(t *testing.T, db *gorm.DB, q string, args ...any) int64 {
	return scalar[int64](t, db, q, args...)
}

func codeUsed(t *testing.T, db *gorm.DB, plain string) bool {
	t.Helper()
	h := security.Hash(security.NormalizeActivationCode(plain), testutil.Pepper)
	return count(t, db, "SELECT count(*) FROM activation_codes WHERE code_hash = ? AND used_at IS NOT NULL", h) == 1
}

func newClientAndCode(t *testing.T, db *gorm.DB, name string) (models.Client, string) {
	c := testutil.CreateClient(t, db, name, "")
	return c, testutil.CreateActivationCode(t, db, c.ID, "бухгалтер", time.Now().Add(24*time.Hour))
}

// Время везде из часов базы: срок, потолок, used_at и created_at считаны одним now() транзакции.
func TestExchangeIssuesTokenWithDatabaseClock(t *testing.T) {
	db := testutil.NewDB(t)
	c, plain := newClientAndCode(t, db, "Клиент")
	in := input(plain)

	res, err := exchange(db, in)
	if err != nil {
		t.Fatalf("Exchange: %v", err)
	}
	if res.ClientID != c.ID || res.Label != "бухгалтер" || res.TokenID == uuid.Nil {
		t.Errorf("результат: %+v", res)
	}

	type row struct {
		ClientID          uuid.UUID
		TokenHash         string
		Label             string
		DeviceLabel       string
		ExpiresAt         time.Time
		LastUsedAt        *time.Time
		RevokedAt         *time.Time
		TTLSeconds        float64
		CeilingSeconds    float64
		UsedAtEqCreatedAt bool
	}
	var got row
	err = db.Raw(`SELECT t.client_id, t.token_hash, t.label, t.device_label, t.expires_at, t.last_used_at, t.revoked_at,
			EXTRACT(EPOCH FROM t.expires_at - t.created_at)::float8 AS ttl_seconds,
			EXTRACT(EPOCH FROM t.absolute_expires_at - t.created_at)::float8 AS ceiling_seconds,
			(SELECT used_at = t.created_at FROM activation_codes WHERE code_hash = ?) AS used_at_eq_created_at
		FROM auth_tokens t WHERE t.id = ?`, in.CodeHash, res.TokenID).Scan(&got).Error
	if err != nil {
		t.Fatal(err)
	}
	if got.ClientID != c.ID || got.TokenHash != in.TokenHash || got.Label != "бухгалтер" || got.DeviceLabel != "iPhone" ||
		got.LastUsedAt != nil || got.RevokedAt != nil {
		t.Errorf("запись токена: %+v", got)
	}
	if got.TTLSeconds != ttl.Seconds() || got.CeilingSeconds != maxLife.Seconds() {
		t.Errorf("срок %v с, потолок %v с; ожидалось %v и %v", got.TTLSeconds, got.CeilingSeconds, ttl.Seconds(), maxLife.Seconds())
	}
	if !got.UsedAtEqCreatedAt {
		t.Error("used_at кода и created_at токена взяты не из одного now()")
	}
	if !got.ExpiresAt.Equal(res.ExpiresAt) {
		t.Errorf("expires_at в базе %v, в результате %v", got.ExpiresAt, res.ExpiresAt)
	}
}

func TestExchangeRefusesUnusableCodes(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	mk := func() string {
		return testutil.CreateActivationCode(t, db, c.ID, "директор", time.Now().Add(time.Hour))
	}

	used, revoked, expired := mk(), mk(), mk()
	hash := func(p string) string { return security.Hash(security.NormalizeActivationCode(p), testutil.Pepper) }
	db.Exec("UPDATE activation_codes SET used_at = now() WHERE code_hash = ?", hash(used))
	db.Exec("UPDATE activation_codes SET revoked_at = now() WHERE code_hash = ?", hash(revoked))
	db.Exec("UPDATE activation_codes SET expires_at = now() - interval '1 second' WHERE code_hash = ?", hash(expired))

	cases := map[string]string{"использованный": used, "отозванный": revoked, "просроченный": expired, "неизвестный": "ZZZZ-ZZZZ-ZZZZ"}
	for name, plain := range cases {
		t.Run(name, func(t *testing.T) {
			res, err := exchange(db, input(plain))
			if !errors.Is(err, activation.ErrInvalidCode) {
				t.Fatalf("ошибка %v, ожидалась ErrInvalidCode", err)
			}
			if res.TokenID != uuid.Nil {
				t.Errorf("токен выдан: %+v", res)
			}
		})
	}
	if n := count(t, db, "SELECT count(*) FROM auth_tokens"); n != 0 {
		t.Errorf("токенов %d, ожидалось 0", n)
	}
}

// Граница срока кода проверяется в одной транзакции, где now() неизменен: срок «ровно сейчас» — отказ
// (сравнение строгое), «сейчас + 1 мкс» — успех.
func TestExchangeCodeExpiryBoundary(t *testing.T) {
	db := testutil.NewDB(t)
	cases := []struct {
		name   string
		expiry string
		ok     bool
	}{
		{"ровно now()", "now()", false},
		{"now() минус 1 мкс", "now() - interval '1 microsecond'", false},
		{"now() плюс 1 мкс", "now() + interval '1 microsecond'", true},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			client, plain := newClientAndCode(t, db, "Клиент "+c.name)
			_ = client
			in := input(plain)
			tx := db.Begin()
			defer tx.Rollback()
			if err := tx.Exec("UPDATE activation_codes SET expires_at = "+c.expiry+" WHERE code_hash = ?", in.CodeHash).Error; err != nil {
				t.Fatal(err)
			}
			_, err := activation.Exchange(tx, in)
			if c.ok && err != nil {
				t.Fatalf("ожидался успех: %v", err)
			}
			if !c.ok && !errors.Is(err, activation.ErrInvalidCode) {
				t.Fatalf("ожидалась ErrInvalidCode: %v", err)
			}
		})
	}
}

// Лимит: 9 активных токенов — десятый обмен проходит, при 10 — отказ и код остаётся рабочим; отозванные и
// просроченные не считаются; после отзыва или истечения одного токена тот же код срабатывает.
func TestExchangeDeviceLimit(t *testing.T) {
	db := testutil.NewDB(t)
	c, plain := newClientAndCode(t, db, "Клиент")
	other := testutil.CreateClient(t, db, "Другой", "")

	for i := 0; i < 9; i++ {
		testutil.CreateToken(t, db, c.ID, time.Now().Add(nextHour), false)
	}
	// Отозванные и просроченные токены лимит не занимают; чужой клиент тоже.
	for i := 0; i < 3; i++ {
		testutil.CreateToken(t, db, c.ID, time.Now().Add(nextHour), true)
	}
	for i := 0; i < 2; i++ {
		testutil.CreateToken(t, db, c.ID, time.Now().Add(-nextHour), false)
	}
	for i := 0; i < 10; i++ {
		testutil.CreateToken(t, db, other.ID, time.Now().Add(nextHour), false)
	}

	// Девять активных: десятый обмен проходит.
	if _, err := exchange(db, input(plain)); err != nil {
		t.Fatalf("десятый активный токен при 9 существующих: %v", err)
	}
	if !codeUsed(t, db, plain) {
		t.Error("код десятого обмена не погашен")
	}

	// Десять активных: следующий обмен отказывает, код остаётся рабочим.
	extra := testutil.CreateActivationCode(t, db, c.ID, "директор", time.Now().Add(time.Hour))
	res, err := exchange(db, input(extra))
	if !errors.Is(err, activation.ErrDeviceLimit) {
		t.Fatalf("ошибка %v, ожидалась ErrDeviceLimit", err)
	}
	if res.ClientID != c.ID || res.TokenID != uuid.Nil {
		t.Errorf("результат при отказе по лимиту: %+v", res)
	}
	if codeUsed(t, db, extra) {
		t.Fatal("код погашен при отказе по лимиту")
	}
	if n := count(t, db, "SELECT count(*) FROM auth_tokens WHERE client_id = ?", c.ID); n != 9+3+2+1 {
		t.Errorf("токенов клиента %d, ожидалось 15 (9 + 3 отозванных + 2 просроченных + 1 новый)", n)
	}

	// Отзыв одного активного токена освобождает место: тот же код срабатывает.
	if err := db.Exec(`UPDATE auth_tokens SET revoked_at = now()
		WHERE id = (SELECT id FROM auth_tokens WHERE client_id = ? AND revoked_at IS NULL AND expires_at > now() LIMIT 1)`, c.ID).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := exchange(db, input(extra)); err != nil {
		t.Fatalf("после отзыва токена тот же код не сработал: %v", err)
	}

	// Истечение одного токена тоже освобождает место.
	more := testutil.CreateActivationCode(t, db, c.ID, "директор", time.Now().Add(time.Hour))
	if _, err := exchange(db, input(more)); !errors.Is(err, activation.ErrDeviceLimit) {
		t.Fatalf("ожидался отказ по лимиту: %v", err)
	}
	if err := db.Exec(`UPDATE auth_tokens SET expires_at = now() - interval '1 second'
		WHERE id = (SELECT id FROM auth_tokens WHERE client_id = ? AND revoked_at IS NULL AND expires_at > now() LIMIT 1)`, c.ID).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := exchange(db, input(more)); err != nil {
		t.Fatalf("после истечения токена код не сработал: %v", err)
	}
}

// Потолок: скользящий срок не выходит за потолок, а неположительные значения — ошибка настройки.
func TestExchangeLifetimeCeiling(t *testing.T) {
	db := testutil.NewDB(t)
	cases := []struct {
		name         string
		ttl, max     time.Duration
		wantTTLInSec float64
	}{
		{"срок меньше потолка", 90 * 24 * time.Hour, 365 * 24 * time.Hour, (90 * 24 * time.Hour).Seconds()},
		{"срок равен потолку", 365 * 24 * time.Hour, 365 * 24 * time.Hour, (365 * 24 * time.Hour).Seconds()},
		{"срок длиннее потолка обрезается", 400 * 24 * time.Hour, 365 * 24 * time.Hour, (365 * 24 * time.Hour).Seconds()},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			_, plain := newClientAndCode(t, db, "Клиент "+c.name)
			in := input(plain)
			in.TTL, in.MaxLifetime = c.ttl, c.max
			res, err := exchange(db, in)
			if err != nil {
				t.Fatal(err)
			}
			got := scalar[float64](t, db, "SELECT EXTRACT(EPOCH FROM expires_at - created_at)::float8 FROM auth_tokens WHERE id = ?", res.TokenID)
			if got != c.wantTTLInSec {
				t.Errorf("срок %v с, ожидалось %v", got, c.wantTTLInSec)
			}
		})
	}
	for name, mod := range map[string]func(*activation.Input){
		"нулевой срок":     func(in *activation.Input) { in.TTL = 0 },
		"отрицательный":    func(in *activation.Input) { in.TTL = -time.Hour },
		"нулевой потолок":  func(in *activation.Input) { in.MaxLifetime = 0 },
		"отрицательный по": func(in *activation.Input) { in.MaxLifetime = -time.Hour },
	} {
		t.Run(name, func(t *testing.T) {
			_, plain := newClientAndCode(t, db, "Клиент "+name)
			in := input(plain)
			mod(&in)
			_, err := exchange(db, in)
			if err == nil || errors.Is(err, activation.ErrInvalidCode) || errors.Is(err, activation.ErrDeviceLimit) {
				t.Fatalf("ожидалась ошибка настройки, получено %v", err)
			}
			if codeUsed(t, db, plain) {
				t.Error("код погашен при ошибке настройки")
			}
		})
	}
}

// Сбой на вставке токена откатывает и погашение кода: хэш токена уже занят.
func TestExchangeRollsBackCodeWhenTokenInsertFails(t *testing.T) {
	db := testutil.NewDB(t)
	c, plain := newClientAndCode(t, db, "Клиент")
	in := input(plain)
	dup := models.AuthToken{ClientID: c.ID, TokenHash: in.TokenHash, ExpiresAt: time.Now().Add(time.Hour), AbsoluteExpiresAt: time.Now().Add(2 * time.Hour)}
	if err := db.Create(&dup).Error; err != nil {
		t.Fatal(err)
	}
	_, err := exchange(db, in)
	if err == nil || errors.Is(err, activation.ErrInvalidCode) {
		t.Fatalf("ожидалась ошибка БД, получено %v", err)
	}
	if codeUsed(t, db, plain) {
		t.Fatal("код погашен, хотя токен не создан")
	}
}

// Двадцать параллельных обменов одним кодом дают ровно один токен.
func TestExchangeSameCodeInParallel(t *testing.T) {
	db := testutil.NewDB(t)
	c, plain := newClientAndCode(t, db, "Клиент")
	const n = 20

	var wg sync.WaitGroup
	errs := make([]error, n)
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, errs[i] = exchange(db, input(plain))
		}()
	}
	wg.Wait()

	ok, invalid := 0, 0
	for _, err := range errs {
		switch {
		case err == nil:
			ok++
		case errors.Is(err, activation.ErrInvalidCode):
			invalid++
		default:
			t.Errorf("неожиданная ошибка: %v", err)
		}
	}
	if ok != 1 || invalid != n-1 {
		t.Errorf("успехов %d, отказов по коду %d; ожидалось 1 и %d", ok, invalid, n-1)
	}
	if tokens := count(t, db, "SELECT count(*) FROM auth_tokens WHERE client_id = ?", c.ID); tokens != 1 {
		t.Errorf("токенов %d, ожидался 1", tokens)
	}
}

// Параллельные обмены РАЗНЫХ кодов одного клиента на границе лимита: в сумме ровно 10 активных токенов.
func TestExchangeDifferentCodesInParallelRespectLimit(t *testing.T) {
	cases := []struct {
		name            string
		existing, codes int
		wantSuccess     int
	}{
		{"7 токенов и 15 кодов", 7, 15, 3},
		{"с нуля и 25 кодов", 0, 25, 10},
		{"9 токенов и 8 кодов", 9, 8, 1},
		{"10 токенов и 5 кодов", 10, 5, 0},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			db := testutil.NewDB(t)
			cl := testutil.CreateClient(t, db, "Клиент", "")
			for i := 0; i < c.existing; i++ {
				testutil.CreateToken(t, db, cl.ID, time.Now().Add(nextHour), false)
			}
			codes := make([]string, c.codes)
			for i := range codes {
				codes[i] = testutil.CreateActivationCode(t, db, cl.ID, "роль", time.Now().Add(time.Hour))
			}

			var wg sync.WaitGroup
			errs := make([]error, c.codes)
			for i := range codes {
				wg.Add(1)
				go func() {
					defer wg.Done()
					_, errs[i] = exchange(db, input(codes[i]))
				}()
			}
			wg.Wait()

			ok, limited := 0, 0
			for i, err := range errs {
				switch {
				case err == nil:
					ok++
				case errors.Is(err, activation.ErrDeviceLimit):
					limited++
					if codeUsed(t, db, codes[i]) {
						t.Errorf("код %d погашен при отказе по лимиту", i)
					}
				default:
					t.Errorf("неожиданная ошибка: %v", err)
				}
			}
			if ok != c.wantSuccess || ok+limited != c.codes {
				t.Errorf("успехов %d, отказов по лимиту %d; ожидалось %d успехов из %d", ok, limited, c.wantSuccess, c.codes)
			}
			if active := count(t, db, "SELECT count(*) FROM auth_tokens WHERE client_id = ? AND revoked_at IS NULL AND expires_at > now()", cl.ID); active > 10 {
				t.Errorf("активных токенов %d, лимит 10", active)
			}
		})
	}
}

// Токены другого клиента лимит не занимают.
func TestExchangeLimitIsPerClient(t *testing.T) {
	db := testutil.NewDB(t)
	a, plainA := newClientAndCode(t, db, "A")
	b := testutil.CreateClient(t, db, "B", "")
	for i := 0; i < 10; i++ {
		testutil.CreateToken(t, db, b.ID, time.Now().Add(nextHour), false)
	}
	res, err := exchange(db, input(plainA))
	if err != nil {
		t.Fatalf("клиент A при полном лимите клиента B: %v", err)
	}
	if res.ClientID != a.ID {
		t.Errorf("токен выдан клиенту %v", res.ClientID)
	}
}

// Блокировка по клиенту, которую берёт сам обмен: пока транзакция обмена клиента A не завершена, обмен
// клиента B проходит, вставка строки с внешним ключом на A не блокируется (FOR NO KEY UPDATE, а не FOR UPDATE),
// а второй обмен клиента A ждёт и продолжается после коммита.
func TestExchangeLockIsPerClientAndLeavesForeignKeysFree(t *testing.T) {
	db := testutil.NewDB(t)
	a, plainA1 := newClientAndCode(t, db, "A")
	plainA2 := testutil.CreateActivationCode(t, db, a.ID, "директор", time.Now().Add(time.Hour))
	_, plainB := newClientAndCode(t, db, "B")

	holder := db.Begin()
	released := false
	defer func() {
		if !released {
			holder.Rollback()
		}
	}()
	if _, err := activation.Exchange(holder, input(plainA1)); err != nil {
		t.Fatalf("обмен в удерживаемой транзакции: %v", err)
	}

	within := func(d time.Duration, f func()) bool {
		done := make(chan struct{})
		go func() { f(); close(done) }()
		select {
		case <-done:
			return true
		case <-time.After(d):
			return false
		}
	}

	if !within(5*time.Second, func() {
		if _, err := exchange(db, input(plainB)); err != nil {
			t.Errorf("обмен чужого клиента: %v", err)
		}
	}) {
		t.Fatal("обмен клиента B ждёт блокировку клиента A")
	}
	if !within(5*time.Second, func() {
		income := models.Income{ClientID: a.ID, Category: "Прочее", AmountKopecks: 100, Date: time.Now()}
		if err := db.Create(&income).Error; err != nil {
			t.Errorf("вставка дохода клиента A: %v", err)
		}
	}) {
		t.Fatal("вставка строки с внешним ключом на клиента A ждёт блокировку обмена (нужен NO KEY UPDATE)")
	}

	var exchangeErr error
	done := make(chan struct{})
	go func() {
		_, exchangeErr = exchange(db, input(plainA2))
		close(done)
	}()
	select {
	case <-done:
		t.Fatal("второй обмен клиента A прошёл, пока первый не завершён")
	case <-time.After(500 * time.Millisecond):
	}
	if err := holder.Commit().Error; err != nil {
		t.Fatal(err)
	}
	released = true
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("второй обмен клиента A не продолжился после коммита первого")
	}
	if exchangeErr != nil {
		t.Errorf("второй обмен клиента A: %v", exchangeErr)
	}
}

// Лимит держится и тогда, когда активных токенов уже больше десяти (их вставили мимо обмена, например после
// уменьшения лимита): обмен отказывает, а не сверяет «ровно десять».
func TestExchangeDeviceLimitHoldsAboveTheLimit(t *testing.T) {
	db := testutil.NewDB(t)
	c, plain := newClientAndCode(t, db, "Клиент")
	for i := 0; i < activation.MaxActiveTokensPerClient+1; i++ {
		testutil.CreateToken(t, db, c.ID, time.Now().Add(nextHour), false)
	}

	res, err := exchange(db, input(plain))
	if !errors.Is(err, activation.ErrDeviceLimit) {
		t.Fatalf("при 11 активных токенах ошибка %v, ожидалась ErrDeviceLimit", err)
	}
	if res.TokenID != uuid.Nil || codeUsed(t, db, plain) {
		t.Errorf("при отказе выдан токен или погашен код: %+v", res)
	}
	if n := count(t, db, "SELECT count(*) FROM auth_tokens WHERE client_id = ?", c.ID); n != int64(activation.MaxActiveTokensPerClient+1) {
		t.Errorf("токенов %d, ожидалось %d", n, activation.MaxActiveTokensPerClient+1)
	}
}

// Обмен возвращает имя погашенного кода (пустое, если не указано); в токен оно не записывается.
func TestExchangeReturnsTheFirstNameOfTheRedeemedCode(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	named := testutil.CreateActivationCodeWithName(t, db, c.ID, "директор", "Алексей", time.Now().Add(24*time.Hour))
	plain := testutil.CreateActivationCode(t, db, c.ID, "бухгалтер", time.Now().Add(24*time.Hour))

	res, err := exchange(db, input(named))
	if err != nil {
		t.Fatal(err)
	}
	if res.FirstName != "Алексей" || res.Label != "директор" {
		t.Errorf("результат: %+v", res)
	}
	res, err = exchange(db, input(plain))
	if err != nil {
		t.Fatal(err)
	}
	if res.FirstName != "" || res.Label != "бухгалтер" {
		t.Errorf("без имени: %+v", res)
	}
	// у токенов нет ни колонки, ни значения имени
	if n := count(t, db, "SELECT count(*) FROM auth_tokens WHERE row_to_json(auth_tokens)::text LIKE '%Алексей%'"); n != 0 {
		t.Errorf("имя в записи токена: %d", n)
	}
	// отказ имени не раскрывает: результат при ошибке пустой
	if res, err := exchange(db, input(named)); !errors.Is(err, activation.ErrInvalidCode) || res.FirstName != "" {
		t.Errorf("повторный обмен: %+v %v", res, err)
	}
}

// Старая схема: таблица activation_codes без колонки first_name и с уже выданным кодом. Migrate (AutoMigrate) добавляет колонку
// varchar(64) NOT NULL DEFAULT ”, существующая строка остаётся валидной (имя пустое) и обменивается как раньше; повторный
// Migrate ничего не ломает.
func TestMigrateAddsFirstNameToTheOldCodesTable(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	if err := db.Exec("ALTER TABLE activation_codes DROP COLUMN first_name").Error; err != nil {
		t.Fatal(err)
	}
	plain, err := security.GenerateActivationCode()
	if err != nil {
		t.Fatal(err)
	}
	hash := security.Hash(security.NormalizeActivationCode(plain), testutil.Pepper)
	if err := db.Exec(`INSERT INTO activation_codes (id, created_at, updated_at, client_id, code_hash, label, expires_at)
		VALUES (gen_random_uuid(), now(), now(), ?, ?, 'директор', now() + interval '1 hour')`, c.ID, hash).Error; err != nil {
		t.Fatalf("старая строка кода: %v", err)
	}
	if n := count(t, db, "SELECT count(*) FROM information_schema.columns WHERE table_schema = current_schema() AND table_name = 'activation_codes' AND column_name = 'first_name'"); n != 0 {
		t.Fatalf("исходная схема уже с колонкой: %d", n)
	}

	for i := 0; i < 2; i++ {
		if err := appdb.Migrate(db); err != nil {
			t.Fatalf("Migrate #%d: %v", i+1, err)
		}
	}
	var col struct {
		DataType, IsNullable, ColumnDefault string
		MaxLen                              int
	}
	if err := db.Raw(`SELECT data_type, is_nullable, column_default, character_maximum_length AS max_len
		FROM information_schema.columns
		WHERE table_schema = current_schema() AND table_name = 'activation_codes' AND column_name = 'first_name'`).Scan(&col).Error; err != nil {
		t.Fatal(err)
	}
	if col.DataType != "character varying" || col.MaxLen != 64 || col.IsNullable != "NO" || !strings.Contains(col.ColumnDefault, "''") {
		t.Errorf("колонка first_name: %+v", col)
	}
	if got := scalar[string](t, db, "SELECT first_name FROM activation_codes WHERE code_hash = ?", hash); got != "" {
		t.Errorf("у старой строки имя %q, ожидалась пустая строка", got)
	}
	// по имени в базе ограничений нет: ни одного CHECK, который упоминает first_name
	if n := count(t, db, `SELECT count(*) FROM pg_constraint c WHERE c.contype = 'c' AND pg_get_constraintdef(c.oid) LIKE '%first_name%'`); n != 0 {
		t.Errorf("CHECK по имени в базе: %d", n)
	}
	res, err := exchange(db, input(plain))
	if err != nil {
		t.Fatalf("обмен старой строки: %v", err)
	}
	if res.FirstName != "" || res.Label != "директор" {
		t.Errorf("результат: %+v", res)
	}
}
