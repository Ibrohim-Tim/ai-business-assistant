package middleware

import (
	"bytes"
	"context"
	"errors"
	"log"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/activation"
	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/security"
	"assistant-backend/internal/testutil"
)

const ttl90 = 90 * 24 * time.Hour

const (
	farAbsolute = "now() + interval '365 days'"
	inOneHour   = "now() + interval '1 hour'"
)

// inTx выполняет f в транзакции, которая в конце откатывается: now() внутри неё неизменен, и границы
// проверяются точно (равенство «момент = now()»).
func inTx(t *testing.T, db *gorm.DB, f func(tx *gorm.DB)) {
	t.Helper()
	tx := db.Begin()
	if tx.Error != nil {
		t.Fatal(tx.Error)
	}
	defer tx.Rollback()
	f(tx)
}

func sqlBool(t *testing.T, tx *gorm.DB, q string, args ...any) bool {
	t.Helper()
	var v bool
	if err := tx.Raw(q, args...).Scan(&v).Error; err != nil {
		t.Fatalf("%s: %v", q, err)
	}
	return v
}

type tokenRow struct {
	ExpiresAt  time.Time
	LastUsedAt *time.Time
	UpdatedAt  time.Time
}

func readToken(t *testing.T, tx *gorm.DB, id uuid.UUID) tokenRow {
	t.Helper()
	var r tokenRow
	if err := tx.Raw("SELECT expires_at, last_used_at, updated_at FROM auth_tokens WHERE id = ?", id).Scan(&r).Error; err != nil {
		t.Fatal(err)
	}
	return r
}

func sameRow(a, b tokenRow) bool {
	if !a.ExpiresAt.Equal(b.ExpiresAt) || !a.UpdatedAt.Equal(b.UpdatedAt) {
		return false
	}
	if (a.LastUsedAt == nil) != (b.LastUsedAt == nil) {
		return false
	}
	return a.LastUsedAt == nil || a.LastUsedAt.Equal(*b.LastUsedAt)
}

// staleUpdatedAt отодвигает updated_at токена в прошлое. Токен создаётся в той же транзакции, где now()
// неизменен, поэтому без этого `updated_at = now()` верно и без продления, и тест не различал бы запись updated_at.
func staleUpdatedAt(t *testing.T, tx *gorm.DB, id uuid.UUID) {
	t.Helper()
	if err := tx.Exec("UPDATE auth_tokens SET updated_at = now() - interval '3 days' WHERE id = ?", id).Error; err != nil {
		t.Fatal(err)
	}
	if sqlBool(t, tx, "SELECT updated_at = now() FROM auth_tokens WHERE id = ?", id) {
		t.Fatal("updated_at не отодвинут в прошлое")
	}
}

// Первое использование (last_used_at пуст): срок = now() + ttl, last_used_at и updated_at = now().
func TestExtendTokenFirstUse(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	inTx(t, db, func(tx *gorm.DB) {
		_, id := testutil.CreateTokenWithTimes(t, tx, c.ID, testutil.TokenTimes{Expires: "now() + interval '1 day'", Absolute: farAbsolute}, false)
		staleUpdatedAt(t, tx, id)
		extended, err := extendToken(context.Background(), tx, id, ttl90)
		if err != nil || !extended {
			t.Fatalf("extended=%v, ошибка %v", extended, err)
		}
		if !sqlBool(t, tx, `SELECT expires_at = now() + interval '90 days' AND last_used_at = now() AND updated_at = now()
			FROM auth_tokens WHERE id = ?`, id) {
			t.Errorf("поля после продления: %+v", readToken(t, tx, id))
		}
	})
}

// Граница суток: last_used_at ровно сутки назад — продление есть (граница включительно), на 1 мкс свежее — нет.
func TestExtendTokenDayBoundary(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	cases := []struct {
		name     string
		lastUsed string
		want     bool
	}{
		{"только что", "now()", false},
		{"час назад", "now() - interval '1 hour'", false},
		{"сутки без 1 мкс", "now() - interval '1 day' + interval '1 microsecond'", false},
		{"ровно сутки", "now() - interval '1 day'", true},
		{"сутки и 1 мкс", "now() - interval '1 day' - interval '1 microsecond'", true},
		{"двое суток", "now() - interval '2 days'", true},
		{"не использовался", "", true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			inTx(t, db, func(tx *gorm.DB) {
				_, id := testutil.CreateTokenWithTimes(t, tx, c.ID, testutil.TokenTimes{
					Expires: "now() + interval '1 day'", Absolute: farAbsolute, LastUsed: tc.lastUsed}, false)
				staleUpdatedAt(t, tx, id)
				before := readToken(t, tx, id)
				extended, err := extendToken(context.Background(), tx, id, ttl90)
				if err != nil || extended != tc.want {
					t.Fatalf("extended=%v (ожидалось %v), ошибка %v", extended, tc.want, err)
				}
				after := readToken(t, tx, id)
				if !tc.want && !sameRow(before, after) {
					t.Errorf("без продления строка изменилась: было %+v, стало %+v", before, after)
				}
				if tc.want && !sqlBool(t, tx, "SELECT expires_at = now() + interval '90 days' AND last_used_at = now() AND updated_at = now() FROM auth_tokens WHERE id = ?", id) {
					t.Errorf("после продления: %+v", after)
				}
			})
		})
	}
}

// Потолок: срок не выходит за absolute_expires_at, а CHECK expires_at <= absolute_expires_at не нарушается.
func TestExtendTokenCeiling(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	cases := []struct {
		name, absolute, wantExpires string
	}{
		{"потолок через 10 дней", "now() + interval '10 days'", "now() + interval '10 days'"},
		{"потолок = now() + ttl", "now() + interval '90 days'", "now() + interval '90 days'"},
		{"потолок на 1 мкс дальше", "now() + interval '90 days' + interval '1 microsecond'", "now() + interval '90 days'"},
		{"потолок через 365 дней", farAbsolute, "now() + interval '90 days'"},
		{"потолок через 2 часа", "now() + interval '2 hours'", "now() + interval '2 hours'"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			inTx(t, db, func(tx *gorm.DB) {
				_, id := testutil.CreateTokenWithTimes(t, tx, c.ID, testutil.TokenTimes{Expires: inOneHour, Absolute: tc.absolute}, false)
				if extended, err := extendToken(context.Background(), tx, id, ttl90); err != nil || !extended {
					t.Fatalf("extended=%v, ошибка %v", extended, err)
				}
				if !sqlBool(t, tx, "SELECT expires_at = "+tc.wantExpires+" AND expires_at <= absolute_expires_at FROM auth_tokens WHERE id = ?", id) {
					t.Errorf("срок после продления: %+v", readToken(t, tx, id))
				}
			})
		})
	}
}

// Неактивный токен продление не оживляет: просроченный (в том числе ровно now()), отозванный; граница +1 мкс.
func TestExtendTokenNeverRevivesInactiveTokens(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	cases := []struct {
		name    string
		expires string
		revoked bool
		want    bool
	}{
		{"истёк ровно now()", "now()", false, false},
		{"истёк на 1 мкс раньше", "now() - interval '1 microsecond'", false, false},
		{"истёк давно", "now() - interval '10 days'", false, false},
		{"отозван, срок в будущем", inOneHour, true, false},
		{"истекает через 1 мкс", "now() + interval '1 microsecond'", false, true},
		{"истекает через час", inOneHour, false, true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			inTx(t, db, func(tx *gorm.DB) {
				_, id := testutil.CreateTokenWithTimes(t, tx, c.ID, testutil.TokenTimes{Expires: tc.expires, Absolute: farAbsolute}, tc.revoked)
				before := readToken(t, tx, id)
				extended, err := extendToken(context.Background(), tx, id, ttl90)
				if err != nil || extended != tc.want {
					t.Fatalf("extended=%v (ожидалось %v), ошибка %v", extended, tc.want, err)
				}
				if !tc.want && !sameRow(before, readToken(t, tx, id)) {
					t.Error("неактивный токен изменён")
				}
			})
		})
	}
}

func TestExtendTokenWithoutTTLDoesNothing(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	for name, ttl := range map[string]time.Duration{"ноль": 0, "отрицательный": -time.Hour} {
		t.Run(name, func(t *testing.T) {
			inTx(t, db, func(tx *gorm.DB) {
				_, id := testutil.CreateTokenWithTimes(t, tx, c.ID, testutil.TokenTimes{Expires: inOneHour, Absolute: farAbsolute}, false)
				before := readToken(t, tx, id)
				if extended, err := extendToken(context.Background(), tx, id, ttl); err != nil || extended {
					t.Fatalf("extended=%v, ошибка %v", extended, err)
				}
				if !sameRow(before, readToken(t, tx, id)) {
					t.Error("строка изменилась")
				}
			})
		})
	}
}

// Поиск: те же границы активности.
func TestFindActiveTokenBoundaries(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	cases := []struct {
		name    string
		expires string
		revoked bool
		want    bool
	}{
		{"активен", inOneHour, false, true},
		{"истекает через 1 мкс", "now() + interval '1 microsecond'", false, true},
		{"истёк ровно now()", "now()", false, false},
		{"истёк на 1 мкс раньше", "now() - interval '1 microsecond'", false, false},
		{"отозван", inOneHour, true, false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			inTx(t, db, func(tx *gorm.DB) {
				plain, id := testutil.CreateTokenWithTimes(t, tx, c.ID, testutil.TokenTimes{Expires: tc.expires, Absolute: farAbsolute}, tc.revoked)
				got, err := findActiveToken(tx, security.Hash(plain, testutil.Pepper))
				if tc.want {
					if err != nil || got.ID != id || got.ClientID != c.ID {
						t.Fatalf("токен не найден: %+v, ошибка %v", got, err)
					}
				} else if !errors.Is(err, gorm.ErrRecordNotFound) {
					t.Fatalf("ожидалась ErrRecordNotFound, получено %v", err)
				}
			})
		})
	}
	inTx(t, db, func(tx *gorm.DB) {
		if _, err := findActiveToken(tx, security.Hash("неизвестный", testutil.Pepper)); !errors.Is(err, gorm.ErrRecordNotFound) {
			t.Errorf("неизвестный токен: %v", err)
		}
	})
}

// «Активный токен» одно и то же для входа (RequireAuth) и для лимита устройств при обмене кода.
func TestActiveTokenDefinitionAgreesBetweenAuthAndExchangeLimit(t *testing.T) {
	db := testutil.NewDB(t)
	states := []struct {
		name    string
		expires string
		revoked bool
	}{
		{"активен", inOneHour, false},
		{"истекает через 1 мкс", "now() + interval '1 microsecond'", false},
		{"истёк ровно now()", "now()", false},
		{"истёк на 1 мкс раньше", "now() - interval '1 microsecond'", false},
		{"отозван", inOneHour, true},
	}
	for _, st := range states {
		t.Run(st.name, func(t *testing.T) {
			inTx(t, db, func(tx *gorm.DB) {
				c := testutil.CreateClient(t, tx, "Клиент "+st.name, "")
				var plains []string
				for i := 0; i < activation.MaxActiveTokensPerClient; i++ {
					plain, _ := testutil.CreateTokenWithTimes(t, tx, c.ID, testutil.TokenTimes{Expires: st.expires, Absolute: farAbsolute}, st.revoked)
					plains = append(plains, plain)
				}
				_, err := findActiveToken(tx, security.Hash(plains[0], testutil.Pepper))
				authAccepts := err == nil

				code := testutil.CreateActivationCode(t, tx, c.ID, "роль", time.Now().Add(time.Hour))
				_, exErr := activation.Exchange(tx, activation.Input{
					CodeHash:    security.Hash(security.NormalizeActivationCode(code), testutil.Pepper),
					TokenHash:   security.Hash(uuid.NewString(), testutil.Pepper),
					TTL:         ttl90,
					MaxLifetime: 365 * 24 * time.Hour,
				})
				limitCounts := errors.Is(exErr, activation.ErrDeviceLimit)
				if !limitCounts && exErr != nil {
					t.Fatalf("обмен: %v", exErr)
				}
				if authAccepts != limitCounts {
					t.Errorf("RequireAuth принимает токен: %v, лимит устройств его считает: %v", authAccepts, limitCounts)
				}
			})
		})
	}
}

// Сколько бы запросов ни пришло одновременно с одним токеном, запись выполнит ровно один.
func TestExtendTokenParallelWritesOnce(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	_, id := testutil.CreateTokenWithTimes(t, db, c.ID, testutil.TokenTimes{Expires: inOneHour, Absolute: farAbsolute}, false)

	const workers = 50
	var wrote atomic.Int64
	var wg sync.WaitGroup
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			extended, err := extendToken(context.Background(), db, id, ttl90)
			if err != nil {
				t.Errorf("extendToken: %v", err)
			}
			if extended {
				wrote.Add(1)
			}
		}()
	}
	wg.Wait()
	if wrote.Load() != 1 {
		t.Errorf("записей %d, ожидалась ровно 1", wrote.Load())
	}
}

// --- сбои продления: триггеры только во временной схеме, она удаляется целиком ---

type captured struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (c *captured) Write(p []byte) (int, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.b.Write(p)
}
func (c *captured) String() string { c.mu.Lock(); defer c.mu.Unlock(); return c.b.String() }

func captureLog(t *testing.T) *captured {
	t.Helper()
	buf := &captured{}
	old, flags := log.Writer(), log.Flags()
	log.SetOutput(buf)
	t.Cleanup(func() { log.SetOutput(old); log.SetFlags(flags) })
	return buf
}

func protectedEngine(db *gorm.DB) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.GET("/p", RequireAuth(db, testutil.Pepper, ttl90), func(c *gin.Context) { c.Status(http.StatusOK) })
	return r
}

func schemaWithToken(t *testing.T) (db *gorm.DB, plain string, id uuid.UUID) {
	t.Helper()
	db, _ = testutil.NewSchemaDB(t)
	if err := appdb.Migrate(db); err != nil {
		t.Fatal(err)
	}
	c := testutil.CreateClient(t, db, "Клиент", "")
	plain, id = testutil.CreateTokenWithTimes(t, db, c.ID, testutil.TokenTimes{Expires: inOneHour, Absolute: farAbsolute}, false)
	return db, plain, id
}

func getP(r http.Handler, token string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodGet, "/p", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

// Ошибка продления (исключение в триггере на UPDATE) запрос не отменяет: токен уже признан действительным.
// Текст исключения содержит хэш токена нарочно: в журнал он попасть не должен.
func TestRequireAuthSurvivesExtensionFailure(t *testing.T) {
	db, plain, id := schemaWithToken(t)
	if err := db.Exec(`CREATE FUNCTION fail_token_update() RETURNS trigger LANGUAGE plpgsql AS $$
		BEGIN RAISE EXCEPTION 'зафиксированный сбой %', NEW.token_hash; END $$`).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Exec(`CREATE TRIGGER trg_fail_token_update BEFORE UPDATE ON auth_tokens
		FOR EACH ROW EXECUTE FUNCTION fail_token_update()`).Error; err != nil {
		t.Fatal(err)
	}
	before := readToken(t, db, id)
	logs := captureLog(t)

	w := getP(protectedEngine(db), plain)
	if w.Code != http.StatusOK {
		t.Fatalf("код %d, тело %s: сбой продления не должен давать отказ", w.Code, w.Body.String())
	}
	if !sameRow(before, readToken(t, db, id)) {
		t.Error("срок или last_used_at изменились, хотя продление упало")
	}
	text := logs.String()
	if !strings.Contains(text, "SQLSTATE P0001") || !strings.Contains(text, "срок не продлён") {
		t.Errorf("в журнале нет SQLSTATE и пометки о непродлении:\n%s", text)
	}
	for name, secret := range map[string]string{"токен": plain, "хэш токена": security.Hash(plain, testutil.Pepper), "текст исключения": "зафиксированный сбой"} {
		if strings.Contains(text, secret) {
			t.Errorf("в журнале есть %s:\n%s", name, text)
		}
	}
}

// Продление упирается в блокировку строки токена: запрос завершается успешно примерно за extendTimeout.
func TestRequireAuthDoesNotWaitLongerThanExtendTimeout(t *testing.T) {
	db, plain, id := schemaWithToken(t)
	old := extendTimeout
	extendTimeout = 300 * time.Millisecond
	t.Cleanup(func() { extendTimeout = old })

	holder := db.Begin()
	defer holder.Rollback()
	var locked []uuid.UUID
	if err := holder.Raw("SELECT id FROM auth_tokens WHERE id = ? FOR UPDATE", id).Scan(&locked).Error; err != nil || len(locked) != 1 {
		t.Fatalf("блокировка строки токена: %v", err)
	}
	before := readToken(t, db, id)
	logs := captureLog(t)

	start := time.Now()
	w := getP(protectedEngine(db), plain)
	elapsed := time.Since(start)
	if w.Code != http.StatusOK {
		t.Fatalf("код %d, тело %s", w.Code, w.Body.String())
	}
	if elapsed < 250*time.Millisecond || elapsed > 3*time.Second {
		t.Errorf("запрос занял %v: ожидалось около %v", elapsed, extendTimeout)
	}
	if !strings.Contains(logs.String(), "превышено время ожидания") {
		t.Errorf("в журнале нет пометки о таймауте:\n%s", logs.String())
	}
	if !sameRow(before, readToken(t, db, id)) {
		t.Error("токен изменился, хотя продление не выполнено")
	}
}

// Продление трогает только свой токен: другой токен того же клиента и токен другого клиента не меняются.
func TestExtendTokenTouchesOnlyItsOwnToken(t *testing.T) {
	db := testutil.NewDB(t)
	a := testutil.CreateClient(t, db, "Клиент A", "")
	b := testutil.CreateClient(t, db, "Клиент B", "")
	old := testutil.TokenTimes{Expires: inOneHour, Absolute: farAbsolute, LastUsed: "now() - interval '3 days'"}
	inTx(t, db, func(tx *gorm.DB) {
		_, own := testutil.CreateTokenWithTimes(t, tx, a.ID, old, false)
		_, sibling := testutil.CreateTokenWithTimes(t, tx, a.ID, old, false)
		_, foreign := testutil.CreateTokenWithTimes(t, tx, b.ID, old, false)
		for _, id := range []uuid.UUID{own, sibling, foreign} {
			staleUpdatedAt(t, tx, id)
		}
		siblingBefore, foreignBefore := readToken(t, tx, sibling), readToken(t, tx, foreign)

		extended, err := extendToken(context.Background(), tx, own, ttl90)
		if err != nil || !extended {
			t.Fatalf("extended=%v, ошибка %v", extended, err)
		}
		if !sqlBool(t, tx, "SELECT last_used_at = now() AND expires_at = now() + interval '90 days' FROM auth_tokens WHERE id = ?", own) {
			t.Error("свой токен не продлён")
		}
		if !sameRow(siblingBefore, readToken(t, tx, sibling)) {
			t.Error("продление изменило другой токен того же клиента")
		}
		if !sameRow(foreignBefore, readToken(t, tx, foreign)) {
			t.Error("продление изменило токен другого клиента")
		}
	})
}

func getPHeader(r http.Handler, header string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodGet, "/p", nil)
	if header != "" {
		req.Header.Set("Authorization", header)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

// Заголовок без токена отвергается без обращения к базе: при недоступной базе это по-прежнему 401, а не 500.
// Контроль: заголовок с токеном на той же недоступной базе даёт 500, иначе тест ничего не доказывает.
func TestRequireAuthRejectsMalformedHeadersWithoutTouchingTheDatabase(t *testing.T) {
	testutil.NewDB(t) // база тестов занята под лок; недоступная — отдельный закрытый пул
	broken := testutil.NewExtraConn(t)
	sqlDB, err := broken.DB()
	if err != nil {
		t.Fatal(err)
	}
	sqlDB.Close()
	r := protectedEngine(broken)

	for name, header := range map[string]string{
		"без заголовка":                "",
		"схема и пробел без токена":    "Bearer ",
		"схема без пробела и токена":   "Bearer",
		"только пробелы вместо токена": "Bearer    ",
		"чужая схема":                  "Basic abc",
	} {
		t.Run(name, func(t *testing.T) {
			w := getPHeader(r, header)
			if w.Code != http.StatusUnauthorized || w.Body.String() != `{"error":"unauthorized"}` {
				t.Errorf("код %d, тело %s: ожидался 401 без обращения к базе", w.Code, w.Body.String())
			}
		})
	}
	if w := getPHeader(r, "Bearer какой-то-токен"); w.Code != http.StatusInternalServerError {
		t.Fatalf("контроль: заголовок с токеном на закрытой базе дал %d, ожидался 500", w.Code)
	}
}

// Лишние пробелы вокруг токена не мешают: «Bearer  токен» с двумя пробелами, пробелы после токена, схема в
// другом регистре.
func TestRequireAuthAcceptsExtraWhitespaceAroundTheToken(t *testing.T) {
	db, plain, _ := schemaWithToken(t)
	r := protectedEngine(db)
	for name, header := range map[string]string{
		"два пробела после схемы": "Bearer  " + plain,
		"много пробелов":          "Bearer       " + plain,
		"пробелы после токена":    "Bearer " + plain + "   ",
		"схема в другом регистре": "bEaReR " + plain,
		"обычный заголовок":       "Bearer " + plain,
	} {
		t.Run(name, func(t *testing.T) {
			if w := getPHeader(r, header); w.Code != http.StatusOK {
				t.Errorf("код %d, тело %s", w.Code, w.Body.String())
			}
		})
	}
}
