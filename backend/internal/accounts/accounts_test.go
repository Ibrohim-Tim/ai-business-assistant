package accounts_test

import (
	"bytes"
	"context"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"assistant-backend/internal/accounts"
	"assistant-backend/internal/activation"
	"assistant-backend/internal/config"
	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/router"
	"assistant-backend/internal/security"
	"assistant-backend/internal/testutil"
)

const (
	far       = "now() + interval '365 days'"
	inOneHour = "now() + interval '1 hour'"
)

// newDB — пустая временная схема с рабочими таблицами.
func newDB(t *testing.T) *gorm.DB {
	t.Helper()
	db, _ := testutil.NewSchemaDB(t)
	if err := appdb.Migrate(db); err != nil {
		t.Fatal(err)
	}
	return db
}

func inTx(t *testing.T, db *gorm.DB, f func(tx *gorm.DB)) {
	t.Helper()
	tx := db.Begin()
	if tx.Error != nil {
		t.Fatal(tx.Error)
	}
	defer tx.Rollback()
	f(tx)
}

func mkToken(t *testing.T, db *gorm.DB, clientID uuid.UUID, expires string, revoked bool, label, device string) (string, uuid.UUID) {
	t.Helper()
	plain, id := testutil.CreateTokenWithTimes(t, db, clientID, testutil.TokenTimes{Expires: expires, Absolute: far}, revoked)
	if label != "" || device != "" {
		if err := db.Exec("UPDATE auth_tokens SET label = ?, device_label = ? WHERE id = ?", label, device, id).Error; err != nil {
			t.Fatal(err)
		}
	}
	return plain, id
}

// mkCode создаёт код со сроком, заданным SQL-выражением, и при необходимости помечает его использованным или отозванным.
func mkCode(t *testing.T, db *gorm.DB, clientID uuid.UUID, label, expires string, used, revoked bool) uuid.UUID {
	t.Helper()
	id := uuid.New()
	usedAt, revokedAt := "NULL", "NULL"
	if used {
		usedAt = "now()"
	}
	if revoked {
		revokedAt = "now()"
	}
	q := "INSERT INTO activation_codes (id, created_at, updated_at, client_id, code_hash, label, expires_at, used_at, revoked_at) " +
		"VALUES (?, now(), now(), ?, ?, ?, " + expires + ", " + usedAt + ", " + revokedAt + ")"
	if err := db.Exec(q, id, clientID, "hash-"+id.String(), label).Error; err != nil {
		t.Fatal(err)
	}
	return id
}

// sqlLog запоминает все SQL-запросы (с подставленными значениями) независимо от уровня журнала.
type sqlLog struct {
	mu    sync.Mutex
	stmts []string
}

func (l *sqlLog) LogMode(logger.LogLevel) logger.Interface      { return l }
func (l *sqlLog) Info(context.Context, string, ...interface{})  {}
func (l *sqlLog) Warn(context.Context, string, ...interface{})  {}
func (l *sqlLog) Error(context.Context, string, ...interface{}) {}
func (l *sqlLog) Trace(_ context.Context, _ time.Time, fc func() (string, int64), _ error) {
	sql, _ := fc()
	l.mu.Lock()
	l.stmts = append(l.stmts, sql)
	l.mu.Unlock()
}

func (l *sqlLog) all() []string {
	l.mu.Lock()
	defer l.mu.Unlock()
	return append([]string(nil), l.stmts...)
}

func logged(db *gorm.DB) (*gorm.DB, *sqlLog) {
	l := &sqlLog{}
	return db.Session(&gorm.Session{Logger: l}), l
}

func isWrite(sql string) bool {
	u := strings.ToUpper(strings.TrimSpace(sql))
	return strings.HasPrefix(u, "UPDATE") || strings.HasPrefix(u, "INSERT") || strings.HasPrefix(u, "DELETE")
}

func scalarBool(t *testing.T, db *gorm.DB, q string, args ...any) bool {
	t.Helper()
	var v bool
	if err := db.Raw(q, args...).Scan(&v).Error; err != nil {
		t.Fatalf("%s: %v", q, err)
	}
	return v
}

func scalarInt(t *testing.T, db *gorm.DB, q string, args ...any) int64 {
	t.Helper()
	var v int64
	if err := db.Raw(q, args...).Scan(&v).Error; err != nil {
		t.Fatalf("%s: %v", q, err)
	}
	return v
}

func client(t *testing.T, db *gorm.DB, name string) models.Client {
	return testutil.CreateClient(t, db, name, "")
}

// --- список токенов ---

func TestListTokensStatusesAndBoundaries(t *testing.T) {
	db := newDB(t)
	inTx(t, db, func(tx *gorm.DB) {
		c := client(t, tx, "Клиент")
		_, active := mkToken(t, tx, c.ID, inOneHour, false, "директор", "iPhone")
		_, microsecond := mkToken(t, tx, c.ID, "now() + interval '1 microsecond'", false, "", "")
		_, expiredNow := mkToken(t, tx, c.ID, "now()", false, "", "")
		_, expiredMicro := mkToken(t, tx, c.ID, "now() - interval '1 microsecond'", false, "", "")
		_, revoked := mkToken(t, tx, c.ID, inOneHour, true, "", "")
		_, revokedExpired := mkToken(t, tx, c.ID, "now() - interval '1 day'", true, "", "")

		rows, err := accounts.ListTokens(tx, nil)
		if err != nil {
			t.Fatal(err)
		}
		got := map[uuid.UUID]accounts.TokenRow{}
		for _, r := range rows {
			got[r.ID] = r
		}
		want := map[uuid.UUID]string{
			active: "активен", microsecond: "активен", expiredNow: "истёк", expiredMicro: "истёк",
			revoked: "отозван", revokedExpired: "отозван",
		}
		if len(rows) != len(want) {
			t.Fatalf("строк %d, ожидалось %d", len(rows), len(want))
		}
		for id, status := range want {
			if r, ok := got[id]; !ok || r.Status() != status {
				t.Errorf("токен %s: статус %q, ожидался %q", id, r.Status(), status)
			}
		}
		if r := got[active]; r.ClientName != "Клиент" || r.Label != "директор" || r.DeviceLabel != "iPhone" || !r.Active {
			t.Errorf("поля активного токена: %+v", r)
		}
	})
}

func TestListTokensFilterAndOrder(t *testing.T) {
	db := newDB(t)
	b := client(t, db, "Б клиент")
	a := client(t, db, "А клиент")
	_, old := mkToken(t, db, a.ID, inOneHour, false, "", "")
	_, fresh := mkToken(t, db, a.ID, inOneHour, false, "", "")
	_, other := mkToken(t, db, b.ID, inOneHour, false, "", "")
	db.Exec("UPDATE auth_tokens SET created_at = now() - interval '5 days' WHERE id = ?", old)

	rows, err := accounts.ListTokens(db, nil)
	if err != nil {
		t.Fatal(err)
	}
	var order []uuid.UUID
	for _, r := range rows {
		order = append(order, r.ID)
	}
	if !reflect.DeepEqual(order, []uuid.UUID{fresh, old, other}) {
		t.Errorf("порядок: клиент по имени, внутри новые раньше: получено %v", order)
	}
	only, err := accounts.ListTokens(db, &b.ID)
	if err != nil || len(only) != 1 || only[0].ID != other {
		t.Errorf("фильтр по клиенту: %v, ошибка %v", only, err)
	}
	none, err := accounts.ListTokens(db, ptr(uuid.New()))
	if err != nil || len(none) != 0 {
		t.Errorf("неизвестный клиент: %v, ошибка %v", none, err)
	}
}

func ptr[T any](v T) *T { return &v }

// Запросы используют общие определения «активный токен» и «действующий код», а не свои копии.
func TestQueriesUseTheSharedActiveConditions(t *testing.T) {
	db := newDB(t)
	c := client(t, db, "Клиент")
	_, tokenID := mkToken(t, db, c.ID, inOneHour, false, "", "")
	codeID := mkCode(t, db, c.ID, "роль", inOneHour, false, false)
	ldb, log := logged(db)

	if _, err := accounts.ListTokens(ldb, nil); err != nil {
		t.Fatal(err)
	}
	if _, _, err := accounts.RevokeToken(ldb, tokenID); err != nil {
		t.Fatal(err)
	}
	if _, err := accounts.PlanRevokeAll(ldb, c.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := accounts.RevokeAllTokens(ldb, c.ID, "Клиент"); err != nil {
		t.Fatal(err)
	}
	tokenQueries := strings.Join(log.all(), "\n")
	if n := strings.Count(tokenQueries, models.ActiveTokenSQL); n < 4 {
		t.Errorf("условие models.ActiveTokenSQL встретилось %d раз, ожидалось в каждом из 4 запросов:\n%s", n, tokenQueries)
	}

	ldb, log = logged(db)
	if _, err := accounts.ListCodes(ldb, nil); err != nil {
		t.Fatal(err)
	}
	if _, _, err := accounts.RevokeCode(ldb, codeID); err != nil {
		t.Fatal(err)
	}
	if n := strings.Count(strings.Join(log.all(), "\n"), models.ActiveCodeSQL); n < 2 {
		t.Errorf("условие models.ActiveCodeSQL встретилось %d раз, ожидалось в списке и в отзыве", n)
	}
}

// В строках для показа нет полей с хэшем, а запросы не называют колонки с хэшами.
func TestRowsAndQueriesCarryNoHashes(t *testing.T) {
	for _, typ := range []reflect.Type{reflect.TypeOf(accounts.TokenRow{}), reflect.TypeOf(accounts.CodeRow{})} {
		for i := 0; i < typ.NumField(); i++ {
			if strings.Contains(strings.ToLower(typ.Field(i).Name), "hash") {
				t.Errorf("%s.%s: поле с хэшем", typ.Name(), typ.Field(i).Name)
			}
		}
	}
	db := newDB(t)
	c := client(t, db, "Клиент")
	_, tokenID := mkToken(t, db, c.ID, inOneHour, false, "", "")
	codeID := mkCode(t, db, c.ID, "роль", inOneHour, false, false)
	ldb, log := logged(db)
	accounts.ListTokens(ldb, nil)
	accounts.RevokeToken(ldb, tokenID)
	accounts.PlanRevokeAll(ldb, c.ID)
	accounts.RevokeAllTokens(ldb, c.ID, "Клиент")
	accounts.ListCodes(ldb, nil)
	accounts.RevokeCode(ldb, codeID)
	for _, q := range log.all() {
		if strings.Contains(strings.ToLower(q), "hash") {
			t.Errorf("запрос называет колонку с хэшем: %s", q)
		}
	}
}

// --- отзыв одного токена ---

func TestRevokeToken(t *testing.T) {
	db := newDB(t)
	c := client(t, db, "Клиент")
	other := client(t, db, "Другой")
	_, target := mkToken(t, db, c.ID, inOneHour, false, "директор", "iPhone Ивана")
	_, sibling := mkToken(t, db, c.ID, inOneHour, false, "", "")
	_, foreign := mkToken(t, db, other.ID, inOneHour, false, "", "")
	_, alreadyRevoked := mkToken(t, db, c.ID, inOneHour, true, "", "")
	_, expired := mkToken(t, db, c.ID, "now() - interval '1 hour'", false, "", "")

	type snap struct {
		RevokedAt *time.Time
		UpdatedAt time.Time
	}
	state := func(id uuid.UUID) snap {
		var s snap
		db.Raw("SELECT revoked_at, updated_at FROM auth_tokens WHERE id = ?", id).Scan(&s)
		return s
	}

	t.Run("активный отзывается", func(t *testing.T) {
		o, row, err := accounts.RevokeToken(db, target)
		if err != nil || o != accounts.TokenRevoked {
			t.Fatalf("итог %v, ошибка %v", o, err)
		}
		if row.ClientName != "Клиент" || row.Label != "директор" || row.DeviceLabel != "iPhone Ивана" || row.Active {
			t.Errorf("данные в ответе: %+v", row)
		}
		if state(target).RevokedAt == nil {
			t.Error("revoked_at не задан")
		}
		if state(sibling).RevokedAt != nil || state(foreign).RevokedAt != nil {
			t.Error("отозван чужой токен: того же или другого клиента")
		}
	})
	t.Run("повторный отзыв ничего не пишет", func(t *testing.T) {
		before := state(target)
		o, _, err := accounts.RevokeToken(db, target)
		if err != nil || o != accounts.TokenAlreadyRevoked {
			t.Fatalf("итог %v, ошибка %v", o, err)
		}
		after := state(target)
		if !after.RevokedAt.Equal(*before.RevokedAt) || !after.UpdatedAt.Equal(before.UpdatedAt) {
			t.Errorf("строка изменилась: было %+v, стало %+v", before, after)
		}
	})
	t.Run("ранее отозванный", func(t *testing.T) {
		before := state(alreadyRevoked)
		if o, _, err := accounts.RevokeToken(db, alreadyRevoked); err != nil || o != accounts.TokenAlreadyRevoked {
			t.Fatalf("итог %v, ошибка %v", o, err)
		}
		if after := state(alreadyRevoked); !after.RevokedAt.Equal(*before.RevokedAt) {
			t.Error("revoked_at перезаписан")
		}
	})
	t.Run("истёкший не меняется", func(t *testing.T) {
		before := state(expired)
		o, row, err := accounts.RevokeToken(db, expired)
		if err != nil || o != accounts.TokenExpired {
			t.Fatalf("итог %v, ошибка %v", o, err)
		}
		if row.Status() != "истёк" {
			t.Errorf("статус в ответе: %s", row.Status())
		}
		if after := state(expired); after.RevokedAt != nil || !after.UpdatedAt.Equal(before.UpdatedAt) {
			t.Errorf("истёкший токен изменён: %+v", after)
		}
	})
	t.Run("неизвестный id", func(t *testing.T) {
		o, row, err := accounts.RevokeToken(db, uuid.New())
		if err != nil || o != accounts.TokenNotFound || row.ID != uuid.Nil {
			t.Errorf("итог %v, строка %+v, ошибка %v", o, row, err)
		}
	})
	t.Run("граница срока внутри транзакции", func(t *testing.T) {
		inTx(t, db, func(tx *gorm.DB) {
			cc := client(t, tx, "Граница")
			_, atNow := mkToken(t, tx, cc.ID, "now()", false, "", "")
			_, plusMicro := mkToken(t, tx, cc.ID, "now() + interval '1 microsecond'", false, "", "")
			if o, _, err := accounts.RevokeToken(tx, atNow); err != nil || o != accounts.TokenExpired {
				t.Errorf("срок = now(): итог %v, ошибка %v", o, err)
			}
			if o, _, err := accounts.RevokeToken(tx, plusMicro); err != nil || o != accounts.TokenRevoked {
				t.Errorf("срок = now()+1 мкс: итог %v, ошибка %v", o, err)
			}
		})
	})
}

// Отзыв — один условный UPDATE ... RETURNING id; при отказе дальше только чтение.
func TestRevokeIsOneConditionalUpdate(t *testing.T) {
	db := newDB(t)
	c := client(t, db, "Клиент")
	_, active := mkToken(t, db, c.ID, inOneHour, false, "", "")
	_, expired := mkToken(t, db, c.ID, "now() - interval '1 hour'", false, "", "")
	activeCode := mkCode(t, db, c.ID, "роль", inOneHour, false, false)
	usedCode := mkCode(t, db, c.ID, "роль", inOneHour, true, false)

	check := func(name string, run func(*gorm.DB), wantWrites int) {
		t.Run(name, func(t *testing.T) {
			ldb, log := logged(db)
			run(ldb)
			stmts := log.all()
			if len(stmts) == 0 || !isWrite(stmts[0]) || !strings.Contains(stmts[0], "RETURNING id") || !strings.Contains(strings.ToUpper(stmts[0]), "WHERE ID") {
				t.Fatalf("первым должен идти условный UPDATE ... RETURNING id:\n%s", strings.Join(stmts, "\n"))
			}
			writes := 0
			for _, s := range stmts {
				if isWrite(s) {
					writes++
				}
			}
			if writes != 1 {
				t.Errorf("записывающих запросов %d, ожидался 1:\n%s", writes, strings.Join(stmts, "\n"))
			}
		})
	}
	check("токен", func(d *gorm.DB) { accounts.RevokeToken(d, active) }, 1)
	check("токен: отказ", func(d *gorm.DB) { accounts.RevokeToken(d, expired) }, 1)
	check("код", func(d *gorm.DB) { accounts.RevokeCode(d, activeCode) }, 1)
	check("код: отказ", func(d *gorm.DB) { accounts.RevokeCode(d, usedCode) }, 1)

	// При нуле строк причина определяется чтением: после UPDATE нет других записей и есть SELECT.
	ldb, log := logged(db)
	accounts.RevokeToken(ldb, expired)
	stmts := log.all()
	if len(stmts) < 2 || isWrite(stmts[1]) || !strings.HasPrefix(strings.ToUpper(strings.TrimSpace(stmts[1])), "SELECT") {
		t.Errorf("после отказа ожидалось чтение:\n%s", strings.Join(stmts, "\n"))
	}
}

// Отозванный токен перестаёт открывать API.
func TestRevokedTokenStopsWorking(t *testing.T) {
	db := newDB(t)
	gin.SetMode(gin.TestMode)
	r := router.New(db, config.Config{AuthHashPepper: testutil.Pepper, AuthTokenTTL: time.Hour})
	c := client(t, db, "Клиент")
	plain, id := mkToken(t, db, c.ID, inOneHour, false, "", "")
	me := func() int {
		req := httptest.NewRequest(http.MethodGet, "/v1/me", nil)
		req.Header.Set("Authorization", "Bearer "+plain)
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		return w.Code
	}
	if me() != http.StatusOK {
		t.Fatal("токен не работает до отзыва")
	}
	if o, _, err := accounts.RevokeToken(db, id); err != nil || o != accounts.TokenRevoked {
		t.Fatalf("отзыв: %v, %v", o, err)
	}
	if got := me(); got != http.StatusUnauthorized {
		t.Errorf("после отзыва /me: код %d", got)
	}
}

// --- отзыв всех токенов клиента ---

func TestRevokeAllTokensNeedsTheExactName(t *testing.T) {
	db := newDB(t)
	c := client(t, db, "ООО «Тёплый Дом»")
	other := client(t, db, "Другой клиент")
	_, a1 := mkToken(t, db, c.ID, inOneHour, false, "", "")
	_, a2 := mkToken(t, db, c.ID, inOneHour, false, "", "")
	_, rev := mkToken(t, db, c.ID, inOneHour, true, "", "")
	_, exp := mkToken(t, db, c.ID, "now() - interval '1 hour'", false, "", "")
	_, foreign := mkToken(t, db, other.ID, inOneHour, false, "", "")
	activeCount := func(id uuid.UUID) int64 {
		return scalarInt(t, db, "SELECT count(*) FROM auth_tokens WHERE client_id = ? AND "+models.ActiveTokenSQL, id)
	}

	for name, confirm := range map[string]string{
		"пустое": "", "другой регистр": "ооо «тёплый дом»", "пробел в конце": "ООО «Тёплый Дом» ", "пробел в начале": " ООО «Тёплый Дом»",
		"префикс": "ООО", "имя другого клиента": "Другой клиент", "неразрывный пробел": "ООО «Тёплый\u00a0Дом»",
	} {
		t.Run("отказ: "+name, func(t *testing.T) {
			res, err := accounts.RevokeAllTokens(db, c.ID, confirm)
			if err != accounts.ErrConfirmMismatch || res.Revoked != 0 {
				t.Fatalf("результат %+v, ошибка %v", res, err)
			}
			if activeCount(c.ID) != 2 || activeCount(other.ID) != 1 {
				t.Error("при отказе что-то отозвано")
			}
		})
	}

	plan, err := accounts.PlanRevokeAll(db, c.ID)
	if err != nil || plan.ClientName != "ООО «Тёплый Дом»" || plan.Active != 2 {
		t.Errorf("план: %+v, ошибка %v", plan, err)
	}

	res, err := accounts.RevokeAllTokens(db, c.ID, "ООО «Тёплый Дом»")
	if err != nil || res.Revoked != 2 || res.ClientName != "ООО «Тёплый Дом»" {
		t.Fatalf("результат %+v, ошибка %v", res, err)
	}
	for _, id := range []uuid.UUID{a1, a2} {
		if !scalarBool(t, db, "SELECT revoked_at IS NOT NULL FROM auth_tokens WHERE id = ?", id) {
			t.Errorf("токен %s не отозван", id)
		}
	}
	if scalarBool(t, db, "SELECT revoked_at IS NOT NULL FROM auth_tokens WHERE id = ?", foreign) {
		t.Error("отозван токен другого клиента")
	}
	if scalarBool(t, db, "SELECT revoked_at IS NOT NULL FROM auth_tokens WHERE id = ?", exp) {
		t.Error("истёкший токен помечен отозванным")
	}
	_ = rev

	res, err = accounts.RevokeAllTokens(db, c.ID, "ООО «Тёплый Дом»")
	if err != nil || res.Revoked != 0 {
		t.Errorf("повторный отзыв: %+v, ошибка %v", res, err)
	}
}

func TestRevokeAllTokensEdgeCases(t *testing.T) {
	db := newDB(t)
	empty := client(t, db, "Без токенов")
	if res, err := accounts.RevokeAllTokens(db, empty.ID, "Без токенов"); err != nil || res.Revoked != 0 {
		t.Errorf("клиент без токенов: %+v, ошибка %v", res, err)
	}
	if _, err := accounts.RevokeAllTokens(db, uuid.New(), "Любое"); err != accounts.ErrClientNotFound {
		t.Errorf("неизвестный клиент: %v", err)
	}
	if _, err := accounts.PlanRevokeAll(db, uuid.New()); err != accounts.ErrClientNotFound {
		t.Errorf("план неизвестного клиента: %v", err)
	}
}

// --- коды ---

func TestListCodesOnlyActive(t *testing.T) {
	db := newDB(t)
	inTx(t, db, func(tx *gorm.DB) {
		c := client(t, tx, "Клиент")
		active := mkCode(t, tx, c.ID, "директор", inOneHour, false, false)
		micro := mkCode(t, tx, c.ID, "бухгалтер", "now() + interval '1 microsecond'", false, false)
		mkCode(t, tx, c.ID, "использован", inOneHour, true, false)
		mkCode(t, tx, c.ID, "отозван", inOneHour, false, true)
		mkCode(t, tx, c.ID, "истёк давно", "now() - interval '1 hour'", false, false)
		mkCode(t, tx, c.ID, "истёк ровно now()", "now()", false, false)
		mkCode(t, tx, c.ID, "истёк на мкс раньше", "now() - interval '1 microsecond'", false, false)

		rows, err := accounts.ListCodes(tx, nil)
		if err != nil {
			t.Fatal(err)
		}
		ids := map[uuid.UUID]bool{}
		for _, r := range rows {
			ids[r.ID] = true
		}
		if len(rows) != 2 || !ids[active] || !ids[micro] {
			t.Errorf("показаны не те коды: %+v", rows)
		}
		for _, r := range rows {
			if r.ClientName != "Клиент" || r.Label == "" || r.CreatedAt.IsZero() || r.ExpiresAt.IsZero() {
				t.Errorf("поля строки: %+v", r)
			}
		}
	})
}

func TestListCodesFilterByClient(t *testing.T) {
	db := newDB(t)
	a, b := client(t, db, "А"), client(t, db, "Б")
	idA := mkCode(t, db, a.ID, "роль", inOneHour, false, false)
	mkCode(t, db, b.ID, "роль", inOneHour, false, false)
	rows, err := accounts.ListCodes(db, &a.ID)
	if err != nil || len(rows) != 1 || rows[0].ID != idA {
		t.Errorf("фильтр: %+v, ошибка %v", rows, err)
	}
	all, _ := accounts.ListCodes(db, nil)
	if len(all) != 2 {
		t.Errorf("без фильтра %d кодов", len(all))
	}
}

func TestRevokeCodeOutcomes(t *testing.T) {
	db := newDB(t)
	c := client(t, db, "Клиент")
	active := mkCode(t, db, c.ID, "директор", inOneHour, false, false)
	sibling := mkCode(t, db, c.ID, "бухгалтер", inOneHour, false, false)
	used := mkCode(t, db, c.ID, "использован", inOneHour, true, false)
	revoked := mkCode(t, db, c.ID, "отозван", inOneHour, false, true)
	expired := mkCode(t, db, c.ID, "истёк", "now() - interval '1 hour'", false, false)

	type snap struct {
		UsedAt, RevokedAt *time.Time
		UpdatedAt         time.Time
	}
	state := func(id uuid.UUID) snap {
		var s snap
		db.Raw("SELECT used_at, revoked_at, updated_at FROM activation_codes WHERE id = ?", id).Scan(&s)
		return s
	}
	unchanged := func(name string, id uuid.UUID, want accounts.CodeOutcome) {
		t.Run(name, func(t *testing.T) {
			before := state(id)
			o, row, err := accounts.RevokeCode(db, id)
			if err != nil || o != want {
				t.Fatalf("итог %v, ошибка %v", o, err)
			}
			if row.ID != id || row.ClientName != "Клиент" {
				t.Errorf("данные кода: %+v", row)
			}
			after := state(id)
			if !after.UpdatedAt.Equal(before.UpdatedAt) || (after.RevokedAt == nil) != (before.RevokedAt == nil) || (after.UsedAt == nil) != (before.UsedAt == nil) {
				t.Errorf("запись при отказе: было %+v, стало %+v", before, after)
			}
		})
	}

	t.Run("действующий отзывается", func(t *testing.T) {
		o, row, err := accounts.RevokeCode(db, active)
		if err != nil || o != accounts.CodeRevoked || row.Label != "директор" {
			t.Fatalf("итог %v, строка %+v, ошибка %v", o, row, err)
		}
		if state(active).RevokedAt == nil {
			t.Error("revoked_at не задан")
		}
		if state(sibling).RevokedAt != nil {
			t.Error("отозван соседний код")
		}
	})
	unchanged("повторный отзыв", active, accounts.CodeAlreadyRevoked)
	unchanged("использованный", used, accounts.CodeUsed)
	unchanged("ранее отозванный", revoked, accounts.CodeAlreadyRevoked)
	unchanged("просроченный", expired, accounts.CodeExpired)
	t.Run("неизвестный", func(t *testing.T) {
		if o, _, err := accounts.RevokeCode(db, uuid.New()); err != nil || o != accounts.CodeNotFound {
			t.Errorf("итог %v, ошибка %v", o, err)
		}
	})
	t.Run("граница срока внутри транзакции", func(t *testing.T) {
		inTx(t, db, func(tx *gorm.DB) {
			cc := client(t, tx, "Граница")
			atNow := mkCode(t, tx, cc.ID, "р", "now()", false, false)
			plusMicro := mkCode(t, tx, cc.ID, "р", "now() + interval '1 microsecond'", false, false)
			if o, _, err := accounts.RevokeCode(tx, atNow); err != nil || o != accounts.CodeExpired {
				t.Errorf("срок = now(): %v, %v", o, err)
			}
			if o, _, err := accounts.RevokeCode(tx, plusMicro); err != nil || o != accounts.CodeRevoked {
				t.Errorf("срок = now()+1 мкс: %v, %v", o, err)
			}
		})
	})
}

// Отозванный код нельзя обменять: ни ядром обмена, ни по HTTP; погашенный Exchange код отозвать нельзя.
func TestRevokedCodeCannotBeExchanged(t *testing.T) {
	db := newDB(t)
	gin.SetMode(gin.TestMode)
	r := router.New(db, config.Config{AuthHashPepper: testutil.Pepper, AuthTokenTTL: time.Hour})
	c := client(t, db, "Клиент")
	revokedPlain := testutil.CreateActivationCode(t, db, c.ID, "директор", time.Now().Add(time.Hour))
	keptPlain := testutil.CreateActivationCode(t, db, c.ID, "бухгалтер", time.Now().Add(time.Hour))
	hash := func(p string) string { return security.Hash(security.NormalizeActivationCode(p), testutil.Pepper) }
	codeID := func(plain string) uuid.UUID {
		var ids []uuid.UUID
		if err := db.Raw("SELECT id FROM activation_codes WHERE code_hash = ?", hash(plain)).Scan(&ids).Error; err != nil || len(ids) != 1 {
			t.Fatalf("id кода: %v, %v", ids, err)
		}
		return ids[0]
	}
	revokedID := codeID(revokedPlain)

	if o, _, err := accounts.RevokeCode(db, revokedID); err != nil || o != accounts.CodeRevoked {
		t.Fatalf("отзыв: %v, %v", o, err)
	}
	err := db.Transaction(func(tx *gorm.DB) error {
		_, err := activation.Exchange(tx, activation.Input{CodeHash: hash(revokedPlain), TokenHash: hash(uuid.NewString()), TTL: time.Hour, MaxLifetime: 24 * time.Hour})
		return err
	})
	if err != activation.ErrInvalidCode {
		t.Errorf("Exchange отозванного кода: %v", err)
	}
	post := func(code string) int {
		body := `{"code":"` + code + `"}`
		req := httptest.NewRequest(http.MethodPost, "/v1/auth/activate", bytes.NewBufferString(body))
		req.RemoteAddr = "10.0.0." + "1:5000"
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		return w.Code
	}
	if got := post(revokedPlain); got != http.StatusUnauthorized {
		t.Errorf("активация отозванным кодом: %d", got)
	}
	if got := post(keptPlain); got != http.StatusOK {
		t.Errorf("соседний код: %d", got)
	}
	if o, _, err := accounts.RevokeCode(db, codeID(keptPlain)); err != nil || o != accounts.CodeUsed {
		t.Errorf("отзыв использованного кода: %v, %v", o, err)
	}
}

// RevokeAllTokens берёт ту же блокировку клиента, что и обмен кода: пока обмен не завершён, отзыв ждёт, а после
// коммита видит токен, выданный обменом, и отзывает его тоже.
func TestRevokeAllTokensWaitsForAnExchangeInProgress(t *testing.T) {
	db := newDB(t)
	c := client(t, db, "Клиент")
	mkToken(t, db, c.ID, inOneHour, false, "", "")
	plain := testutil.CreateActivationCode(t, db, c.ID, "директор", time.Now().Add(time.Hour))

	holder := db.Begin()
	released := false
	defer func() {
		if !released {
			holder.Rollback()
		}
	}()
	issued, err := activation.Exchange(holder, activation.Input{
		CodeHash:    security.Hash(security.NormalizeActivationCode(plain), testutil.Pepper),
		TokenHash:   security.Hash(uuid.NewString(), testutil.Pepper),
		TTL:         time.Hour,
		MaxLifetime: 24 * time.Hour,
	})
	if err != nil {
		t.Fatalf("обмен в удерживаемой транзакции: %v", err)
	}

	type outcome struct {
		res accounts.RevokeAllResult
		err error
	}
	done := make(chan outcome, 1)
	go func() {
		res, err := accounts.RevokeAllTokens(db, c.ID, "Клиент")
		done <- outcome{res, err}
	}()

	select {
	case <-done:
		t.Fatal("отзыв всех токенов прошёл, пока обмен кода держит блокировку клиента")
	case <-time.After(500 * time.Millisecond):
	}
	if err := holder.Commit().Error; err != nil {
		t.Fatal(err)
	}
	released = true

	select {
	case o := <-done:
		if o.err != nil {
			t.Fatalf("отзыв всех токенов: %v", o.err)
		}
		if o.res.Revoked != 2 {
			t.Errorf("отозвано %d токенов, ожидалось 2 (прежний и выданный обменом)", o.res.Revoked)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("отзыв всех токенов не продолжился после коммита обмена")
	}
	if !scalarBool(t, db, "SELECT revoked_at IS NOT NULL FROM auth_tokens WHERE id = ?", issued.TokenID) {
		t.Error("токен, выданный обменом, не отозван")
	}
}

// Коды показаны по имени клиента, внутри клиента новые раньше старых.
func TestListCodesShowsNewestFirst(t *testing.T) {
	db := newDB(t)
	b := client(t, db, "Б клиент")
	a := client(t, db, "А клиент")
	bOld := mkCode(t, db, b.ID, "старый", inOneHour, false, false)
	bNew := mkCode(t, db, b.ID, "новый", inOneHour, false, false)
	aOnly := mkCode(t, db, a.ID, "единственный", inOneHour, false, false)
	if err := db.Exec("UPDATE activation_codes SET created_at = now() - interval '2 days' WHERE id = ?", bOld).Error; err != nil {
		t.Fatal(err)
	}

	order := func(rows []accounts.CodeRow) []uuid.UUID {
		var ids []uuid.UUID
		for _, r := range rows {
			ids = append(ids, r.ID)
		}
		return ids
	}
	all, err := accounts.ListCodes(db, nil)
	if err != nil {
		t.Fatal(err)
	}
	if got := order(all); !reflect.DeepEqual(got, []uuid.UUID{aOnly, bNew, bOld}) {
		t.Errorf("порядок кодов %v, ожидался клиент А, затем клиент Б от новых к старым: %v", got, []uuid.UUID{aOnly, bNew, bOld})
	}
	own, err := accounts.ListCodes(db, &b.ID)
	if err != nil {
		t.Fatal(err)
	}
	if got := order(own); !reflect.DeepEqual(got, []uuid.UUID{bNew, bOld}) {
		t.Errorf("порядок кодов клиента Б %v, ожидался %v", got, []uuid.UUID{bNew, bOld})
	}
}

// Имя из кода (first_name) команды саппорта не выводят: ни полем строки, ни запросом, ни печатью списка и отзыва.
func TestCodeListsAndRevocationNeverShowTheFirstName(t *testing.T) {
	const name = "Секретоимя"
	typ := reflect.TypeOf(accounts.CodeRow{})
	for i := 0; i < typ.NumField(); i++ {
		if strings.Contains(strings.ToLower(typ.Field(i).Name), "first") {
			t.Errorf("CodeRow.%s: поле с именем человека", typ.Field(i).Name)
		}
	}
	db := newDB(t)
	c := client(t, db, "Клиент")
	codeID := mkCode(t, db, c.ID, "директор", inOneHour, false, false)
	if err := db.Exec("UPDATE activation_codes SET first_name = ? WHERE id = ?", name, codeID).Error; err != nil {
		t.Fatal(err)
	}
	ldb, log := logged(db)
	rows, err := accounts.ListCodes(ldb, nil)
	if err != nil || len(rows) != 1 {
		t.Fatalf("список кодов: %v %+v", err, rows)
	}
	var out bytes.Buffer
	accounts.PrintCodes(&out, rows, true)
	outcome, row, err := accounts.RevokeCode(ldb, codeID)
	if err != nil {
		t.Fatal(err)
	}
	accounts.PrintCodeRevocation(&out, outcome, row)
	if strings.Contains(out.String(), name) {
		t.Errorf("имя в печати:\n%s", out.String())
	}
	for _, q := range log.all() {
		if strings.Contains(strings.ToLower(q), "first_name") || strings.Contains(q, name) {
			t.Errorf("запрос касается имени: %s", q)
		}
	}
}
