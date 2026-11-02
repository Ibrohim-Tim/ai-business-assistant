package router_test

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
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
	"gorm.io/gorm/logger"

	"assistant-backend/internal/config"
	"assistant-backend/internal/handlers"
	"assistant-backend/internal/models"
	"assistant-backend/internal/router"
	"assistant-backend/internal/security"
	"assistant-backend/internal/testutil"
)

const (
	activatePath = "/v1/auth/activate"
	invalidCode  = `{"error":"invalid_code"}`
	badRequest   = `{"error":"invalid_request"}`
	tooLarge     = `{"error":"request_too_large"}`
	tooMany      = `{"error":"too_many_attempts"}`
	tokenTTL     = 90 * 24 * time.Hour
)

var ipCounter atomic.Int64

// nextIP — свежий адрес клиента для каждого запроса: лимитер неудач считает по IP, и серии отказов
// в одном тесте не должны блокировать друг друга.
func nextIP() string {
	n := ipCounter.Add(1)
	return fmt.Sprintf("10.%d.%d.%d", n>>16&255, n>>8&255, n&255)
}

func activateRouter(db *gorm.DB) *gin.Engine {
	gin.SetMode(gin.TestMode)
	return router.New(db, config.Config{AuthHashPepper: testutil.Pepper, AuthTokenTTL: tokenTTL})
}

func activateRaw(r http.Handler, ip, body string, mutate func(*http.Request)) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodPost, activatePath, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	if ip == "" {
		ip = nextIP()
	}
	req.RemoteAddr = ip + ":5000"
	if mutate != nil {
		mutate(req)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func activate(r http.Handler, body string) *httptest.ResponseRecorder {
	return activateRaw(r, "", body, nil)
}

func codeBody(code string) string {
	b, _ := json.Marshal(map[string]string{"code": code})
	return string(b)
}

func tokenOf(t *testing.T, w *httptest.ResponseRecorder) string {
	t.Helper()
	if w.Code != http.StatusOK {
		t.Fatalf("активация: код %d, тело %s", w.Code, w.Body.String())
	}
	var got map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	tok, _ := got["token"].(string)
	return tok
}

func n(t *testing.T, db *gorm.DB, q string, args ...any) int64 {
	t.Helper()
	var v int64
	if err := db.Raw(q, args...).Scan(&v).Error; err != nil {
		t.Fatalf("%s: %v", q, err)
	}
	return v
}

func codeHashOf(plain string) string {
	return security.Hash(security.NormalizeActivationCode(plain), testutil.Pepper)
}

func codeUsed(t *testing.T, db *gorm.DB, plain string) bool {
	t.Helper()
	return n(t, db, "SELECT count(*) FROM activation_codes WHERE code_hash = ? AND used_at IS NOT NULL", codeHashOf(plain)) == 1
}

func newCode(t *testing.T, db *gorm.DB, clientID uuid.UUID) string {
	t.Helper()
	return testutil.CreateActivationCode(t, db, clientID, "директор", time.Now().Add(24*time.Hour))
}

// countingLogger считает все SQL-запросы, которые прошли через базу, независимо от уровня журнала.
type countingLogger struct{ queries atomic.Int64 }

func (l *countingLogger) LogMode(logger.LogLevel) logger.Interface      { return l }
func (l *countingLogger) Info(context.Context, string, ...interface{})  {}
func (l *countingLogger) Warn(context.Context, string, ...interface{})  {}
func (l *countingLogger) Error(context.Context, string, ...interface{}) {}
func (l *countingLogger) Trace(context.Context, time.Time, func() (string, int64), error) {
	l.queries.Add(1)
}

func countedDB(db *gorm.DB) (*gorm.DB, *countingLogger) {
	l := &countingLogger{}
	return db.Session(&gorm.Session{Logger: l}), l
}

// syncBuf — потокобезопасный приёмник журнала.
type syncBuf struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (s *syncBuf) Write(p []byte) (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.Write(p)
}

func (s *syncBuf) String() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.b.String()
}

// captureLogs перенаправляет журнал приложения, журнал Gin и (для возвращённой базы) журнал GORM на уровне
// Info в один буфер. Вернуть нужно базу, из которой строится роутер.
func captureLogs(t *testing.T, db *gorm.DB) (*gorm.DB, *syncBuf) {
	t.Helper()
	buf := &syncBuf{}
	oldLog, oldFlags := log.Writer(), log.Flags()
	oldGin, oldGinErr := gin.DefaultWriter, gin.DefaultErrorWriter
	log.SetOutput(buf)
	gin.DefaultWriter, gin.DefaultErrorWriter = buf, buf
	t.Cleanup(func() {
		log.SetOutput(oldLog)
		log.SetFlags(oldFlags)
		gin.DefaultWriter, gin.DefaultErrorWriter = oldGin, oldGinErr
	})
	gl := logger.New(log.New(buf, "", 0), logger.Config{LogLevel: logger.Info})
	return db.Session(&gorm.Session{Logger: gl}), buf
}

func assertNoSecrets(t *testing.T, text string, secrets map[string]string) {
	t.Helper()
	for name, value := range secrets {
		if value != "" && strings.Contains(text, value) {
			t.Errorf("в журнале есть %s (%q):\n%s", name, value, text)
		}
	}
}

// Успех: форма ответа, хранение хэшей, сроки по часам базы, выданный токен работает на /me и отчётах, logout
// его отзывает.
func TestActivateSuccessAndIssuedTokenWorks(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "ООО «Тёплый Дом»", "торговля")
	plain := testutil.CreateActivationCode(t, db, c.ID, "директор", time.Now().Add(24*time.Hour))

	w := activate(r, `{"code":"`+plain+`","device_label":"iPhone Ивана"}`)
	if w.Code != http.StatusOK {
		t.Fatalf("код %d, тело %s", w.Code, w.Body.String())
	}
	if got := w.Header().Get("Cache-Control"); got != "no-store" {
		t.Errorf("Cache-Control = %q", got)
	}
	var body map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if len(body) != 3 || body["client_id"] != c.ID.String() || body["token"] == nil || body["expires_at"] == nil {
		t.Fatalf("тело ответа должно содержать ровно token, client_id, expires_at: %v", body)
	}
	token := body["token"].(string)
	if len(token) != 43 {
		t.Errorf("длина токена %d, ожидалось 43", len(token))
	}
	expiresAt, err := time.Parse(time.RFC3339Nano, body["expires_at"].(string))
	if err != nil {
		t.Fatalf("expires_at: %v", err)
	}

	// В базе: хэш токена, а не токен; метки; сроки по одному now() базы.
	if n(t, db, "SELECT count(*) FROM auth_tokens WHERE token_hash = ?", security.Hash(token, testutil.Pepper)) != 1 {
		t.Error("нет токена с ожидаемым хэшем")
	}
	if n(t, db, "SELECT count(*) FROM auth_tokens WHERE token_hash = ?", token) != 0 {
		t.Error("открытый токен лежит в базе")
	}
	var row struct {
		Label, DeviceLabel string
		ExpiresAt          time.Time
		LastUsedAt         *time.Time
		TTLSeconds         float64
		CeilingSeconds     float64
	}
	err = db.Raw(`SELECT label, device_label, expires_at, last_used_at,
		EXTRACT(EPOCH FROM expires_at - created_at)::float8 AS ttl_seconds,
		EXTRACT(EPOCH FROM absolute_expires_at - created_at)::float8 AS ceiling_seconds
		FROM auth_tokens WHERE client_id = ?`, c.ID).Scan(&row).Error
	if err != nil {
		t.Fatal(err)
	}
	if row.Label != "директор" || row.DeviceLabel != "iPhone Ивана" || row.LastUsedAt != nil {
		t.Errorf("запись токена: %+v", row)
	}
	if row.TTLSeconds != tokenTTL.Seconds() || row.CeilingSeconds != (365*24*time.Hour).Seconds() {
		t.Errorf("срок %v с, потолок %v с", row.TTLSeconds, row.CeilingSeconds)
	}
	if !row.ExpiresAt.Equal(expiresAt) {
		t.Errorf("expires_at в ответе %v, в базе %v", expiresAt, row.ExpiresAt)
	}

	// Токен работает: /me и отчёт.
	if me := do(r, http.MethodGet, "/v1/me", bearer(token)); me.Code != http.StatusOK || decodeMe(t, me).Name != "ООО «Тёплый Дом»" {
		t.Fatalf("/me: код %d, тело %s", me.Code, me.Body.String())
	}
	if rep := do(r, http.MethodGet, "/v1/reports/balance", bearer(token)); rep.Code != http.StatusOK {
		t.Errorf("отчёт: код %d, тело %s", rep.Code, rep.Body.String())
	}
	// Logout отзывает токен.
	if out := do(r, http.MethodPost, "/v1/auth/logout", bearer(token)); out.Code != http.StatusNoContent {
		t.Fatalf("logout: код %d", out.Code)
	}
	if me := do(r, http.MethodGet, "/v1/me", bearer(token)); me.Code != http.StatusUnauthorized {
		t.Errorf("после logout /me: код %d", me.Code)
	}
}

// Токен выдаётся клиенту, которому принадлежит код, а не кому-то другому.
func TestActivateTokenBelongsToTheCodesClient(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	a := testutil.CreateClient(t, db, "Клиент A", "")
	b := testutil.CreateClient(t, db, "Клиент B", "")
	tokenA := tokenOf(t, activate(r, codeBody(newCode(t, db, a.ID))))
	tokenB := tokenOf(t, activate(r, codeBody(newCode(t, db, b.ID))))
	if got := decodeMe(t, do(r, http.MethodGet, "/v1/me", bearer(tokenA))).Name; got != "Клиент A" {
		t.Errorf("токен кода A открыл клиента %q", got)
	}
	if got := decodeMe(t, do(r, http.MethodGet, "/v1/me", bearer(tokenB))).Name; got != "Клиент B" {
		t.Errorf("токен кода B открыл клиента %q", got)
	}
}

func TestActivateCodeCanBeUsedOnlyOnce(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "Клиент", "")
	plain := newCode(t, db, c.ID)

	tokenOf(t, activate(r, codeBody(plain)))
	w := activate(r, codeBody(plain))
	if w.Code != http.StatusUnauthorized || w.Body.String() != invalidCode {
		t.Errorf("повторное использование: код %d, тело %s", w.Code, w.Body.String())
	}
	if tokens := n(t, db, "SELECT count(*) FROM auth_tokens WHERE client_id = ?", c.ID); tokens != 1 {
		t.Errorf("токенов %d, ожидался 1", tokens)
	}
}

// Двадцать параллельных запросов с одним кодом дают ровно один токен.
func TestActivateSameCodeInParallelGivesOneToken(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "Клиент", "")
	plain := newCode(t, db, c.ID)

	const total = 20
	codes := make([]int, total)
	var wg sync.WaitGroup
	for i := 0; i < total; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			codes[i] = activate(r, codeBody(plain)).Code
		}()
	}
	wg.Wait()
	ok, unauthorized := 0, 0
	for _, code := range codes {
		switch code {
		case http.StatusOK:
			ok++
		case http.StatusUnauthorized:
			unauthorized++
		default:
			t.Errorf("неожиданный код %d", code)
		}
	}
	if ok != 1 || unauthorized != total-1 {
		t.Errorf("успехов %d, 401 %d; ожидалось 1 и %d", ok, unauthorized, total-1)
	}
	if tokens := n(t, db, "SELECT count(*) FROM auth_tokens WHERE client_id = ?", c.ID); tokens != 1 {
		t.Errorf("токенов %d, ожидался 1", tokens)
	}
}

// Код можно вводить с дефисами и без, в любом регистре, с пробелами (в том числе неразрывными).
func TestActivateAcceptsTypedForms(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "Клиент", "")
	forms := map[string]func(string) string{
		"как выдан":          func(s string) string { return s },
		"строчные":           strings.ToLower,
		"без дефисов":        func(s string) string { return strings.ReplaceAll(s, "-", "") },
		"пробелы по краям":   func(s string) string { return "  " + s + "\n" },
		"пробелы вместо -":   func(s string) string { return strings.ReplaceAll(s, "-", " ") },
		"неразрывный пробел": func(s string) string { return strings.ReplaceAll(s, "-", "\u00a0") },
	}
	for name, f := range forms {
		t.Run(name, func(t *testing.T) {
			plain := newCode(t, db, c.ID)
			if w := activate(r, codeBody(f(plain))); w.Code != http.StatusOK {
				t.Fatalf("код %d, тело %s", w.Code, w.Body.String())
			}
			// У клиента не больше 10 активных токенов: освободить место для следующей формы.
			db.Exec("UPDATE auth_tokens SET revoked_at = now() WHERE client_id = ?", c.ID)
		})
	}
}

// Неизвестный, использованный, просроченный, отозванный коды и лимит устройств неотличимы по ответу.
func TestActivateRefusalsLookTheSame(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "Клиент", "")
	mk := func() string { return newCode(t, db, c.ID) }
	used, revoked, expired := mk(), mk(), mk()
	db.Exec("UPDATE activation_codes SET used_at = now() WHERE code_hash = ?", codeHashOf(used))
	db.Exec("UPDATE activation_codes SET revoked_at = now() WHERE code_hash = ?", codeHashOf(revoked))
	db.Exec("UPDATE activation_codes SET expires_at = now() - interval '1 second' WHERE code_hash = ?", codeHashOf(expired))

	limitedClient := testutil.CreateClient(t, db, "Клиент с полным лимитом", "")
	for i := 0; i < 10; i++ {
		testutil.CreateToken(t, db, limitedClient.ID, time.Now().Add(time.Hour), false)
	}
	atLimit := newCode(t, db, limitedClient.ID)

	cases := map[string]string{
		"неизвестный":        "ZZZZ-ZZZZ-ZZZZ",
		"использованный":     used,
		"отозванный":         revoked,
		"просроченный":       expired,
		"лимит устройств":    atLimit,
		"неверный формат":    "ABCD-EFGH-JKL",
		"пустая строка":      "",
		"слишком длинный":    strings.Repeat("A", 500),
		"символы вне набора": "ABCD-EFGH-JK0M",
	}
	for name, code := range cases {
		t.Run(name, func(t *testing.T) {
			w := activate(r, codeBody(code))
			if w.Code != http.StatusUnauthorized || w.Body.String() != invalidCode {
				t.Errorf("код %d, тело %s", w.Code, w.Body.String())
			}
			if ct := w.Header().Get("Content-Type"); !strings.HasPrefix(ct, "application/json") {
				t.Errorf("Content-Type = %q", ct)
			}
		})
	}
	if tokens := n(t, db, "SELECT count(*) FROM auth_tokens WHERE client_id = ?", c.ID); tokens != 0 {
		t.Errorf("отказы выдали %d токенов", tokens)
	}
}

// Код, какого генератор выдать не мог, отвергается без единого запроса к базе.
func TestActivateBadFormatNeverTouchesTheDatabase(t *testing.T) {
	db := testutil.NewDB(t)
	counted, queries := countedDB(db)
	r := activateRouter(counted)

	for name, code := range map[string]string{
		"11 символов": "ABCD-EFGH-JKL", "13 символов": "ABCD-EFGH-JKLMN", "16 символов": "ABCD-EFGH-JKLM-NPQR",
		"нуль": "ABCDEFGH0KLM", "единица": "ABCDEFGH1KLM", "буква I": "ABCDEFGHIKLM", "буква O": "ABCDEFGHOKLM",
		"кириллица": "АВСД-ЕФГН-ЖКЛМ", "эмодзи": "😀😀😀😀", "пустая": "", "пробелы": "   ", "дефисы": "--",
		"800 символов": strings.Repeat("A", 800),
	} {
		t.Run(name, func(t *testing.T) {
			w := activate(r, codeBody(code))
			if w.Code != http.StatusUnauthorized || w.Body.String() != invalidCode {
				t.Errorf("код %d, тело %s", w.Code, w.Body.String())
			}
		})
	}
	if q := queries.queries.Load(); q != 0 {
		t.Errorf("запросов к базе %d, ожидалось 0", q)
	}
}

// Неразобранный запрос — 400 без обращения к базе и без записи в счёт неудач.
func TestActivateMalformedRequests(t *testing.T) {
	db := testutil.NewDB(t)
	counted, queries := countedDB(db)
	r := activateRouter(counted)
	const fine = "ABCD-EFGH-JKLM"

	bodies := map[string]string{
		"пустое тело":         "",
		"не JSON":             "не json",
		"массив":              "[]",
		"строка":              `"строка"`,
		"число":               "123",
		"null":                "null",
		"пустой объект":       "{}",
		"code null":           `{"code":null}`,
		"code число":          `{"code":123}`,
		"code массив":         `{"code":["A"]}`,
		"code объект":         `{"code":{"a":1}}`,
		"code булево":         `{"code":true}`,
		"обрезанный JSON":     `{"code":`,
		"два объекта":         `{"code":"` + fine + `"} {}`,
		"хвост после объекта": `{"code":"` + fine + `"} x`,
		"только название устройства": `{"device_label":"iPhone"}`,
	}
	const ip = "203.0.113.7"
	for name, body := range bodies {
		t.Run(name, func(t *testing.T) {
			w := activateRaw(r, ip, body, nil)
			if w.Code != http.StatusBadRequest || w.Body.String() != badRequest {
				t.Errorf("код %d, тело %s", w.Code, w.Body.String())
			}
		})
	}
	if q := queries.queries.Load(); q != 0 {
		t.Errorf("запросов к базе %d, ожидалось 0", q)
	}
	// Больше десяти таких запросов с одного адреса его не блокируют: в счёт неудач идут только 401.
	c := testutil.CreateClient(t, db, "Клиент", "")
	if w := activateRaw(r, ip, codeBody(newCode(t, db, c.ID)), nil); w.Code != http.StatusOK {
		t.Errorf("после %d запросов 400 верный код: код %d, тело %s", len(bodies), w.Code, w.Body.String())
	}
}

// Предел тела — 1024 байта; ровно 1024 принимается, 1025 — 413; chunked без Content-Length тоже.
func TestActivateBodySizeLimit(t *testing.T) {
	db := testutil.NewDB(t)
	counted, queries := countedDB(db)
	r := activateRouter(counted)
	c := testutil.CreateClient(t, db, "Клиент", "")

	padTo := func(body string, size int) string { return body + strings.Repeat(" ", size-len(body)) }
	chunked := func(req *http.Request) { req.ContentLength = -1 }

	t.Run("ровно 1024 байта", func(t *testing.T) {
		body := padTo(codeBody(newCode(t, db, c.ID)), 1024)
		if w := activateRaw(r, "", body, nil); w.Code != http.StatusOK {
			t.Errorf("код %d, тело %s", w.Code, w.Body.String())
		}
	})
	t.Run("ровно 1024 байта без Content-Length", func(t *testing.T) {
		db.Exec("UPDATE auth_tokens SET revoked_at = now() WHERE client_id = ?", c.ID)
		body := padTo(codeBody(newCode(t, db, c.ID)), 1024)
		if w := activateRaw(r, "", body, chunked); w.Code != http.StatusOK {
			t.Errorf("код %d, тело %s", w.Code, w.Body.String())
		}
	})
	before := queries.queries.Load()
	for name, mutate := range map[string]func(*http.Request){"1025 байт": nil, "1025 байт без Content-Length": chunked} {
		t.Run(name, func(t *testing.T) {
			body := padTo(codeBody("ABCD-EFGH-JKLM"), 1025)
			w := activateRaw(r, "", body, mutate)
			if w.Code != http.StatusRequestEntityTooLarge || w.Body.String() != tooLarge {
				t.Errorf("код %d, тело %s", w.Code, w.Body.String())
			}
		})
	}
	t.Run("мегабайт", func(t *testing.T) {
		w := activateRaw(r, "", `{"code":"`+strings.Repeat("A", 1<<20)+`"}`, nil)
		if w.Code != http.StatusRequestEntityTooLarge {
			t.Errorf("код %d", w.Code)
		}
	})
	if q := queries.queries.Load() - before; q != 0 {
		t.Errorf("отказы по размеру обратились к базе %d раз", q)
	}
}

// Название устройства: неверное значение сохраняется пустым, активация не отменяется.
func TestActivateDeviceLabel(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "Клиент", "")
	l64 := strings.Repeat("я", 64)

	cases := []struct {
		name  string
		value any // nil — поле не передаётся
		omit  bool
		want  string
	}{
		{"хорошее", "iPhone Ивана", false, "iPhone Ивана"},
		{"пробелы по краям обрезаются", "  iPhone  ", false, "iPhone"},
		{"ровно 64 символа", l64, false, l64},
		{"65 символов", l64 + "я", false, ""},
		{"U+202E внутри", "iP\u202ehone", false, ""},
		{"U+200B внутри", "iP\u200bhone", false, ""},
		{"перевод строки", "a\nb", false, ""},
		{"неразрывный пробел внутри", "iPhone\u00a0Ивана", false, ""},
		{"число", 123, false, ""},
		{"null", nil, false, ""},
		{"объект", map[string]any{"a": 1}, false, ""},
		{"массив", []string{"a"}, false, ""},
		{"булево", true, false, ""},
		{"поля нет", nil, true, ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			db.Exec("UPDATE auth_tokens SET revoked_at = now() WHERE client_id = ?", c.ID)
			plain := newCode(t, db, c.ID)
			payload := map[string]any{"code": plain}
			if !tc.omit {
				payload["device_label"] = tc.value
			}
			b, _ := json.Marshal(payload)
			w := activate(r, string(b))
			if w.Code != http.StatusOK {
				t.Fatalf("активация отменена: код %d, тело %s", w.Code, w.Body.String())
			}
			var got string
			db.Raw("SELECT device_label FROM auth_tokens WHERE token_hash = ?", security.Hash(tokenOf(t, w), testutil.Pepper)).Scan(&got)
			if got != tc.want {
				t.Errorf("device_label = %q, ожидалось %q", got, tc.want)
			}
		})
	}
}

// Лимит устройств по HTTP: 9 активных — обмен проходит; 10 — отказ, код остаётся рабочим; после отзыва
// одного токена тот же код срабатывает.
func TestActivateDeviceLimit(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "Клиент", "")
	for i := 0; i < 9; i++ {
		testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
	}
	first, second := newCode(t, db, c.ID), newCode(t, db, c.ID)

	tokenOf(t, activate(r, codeBody(first))) // десятый активный токен
	w := activate(r, codeBody(second))       // одиннадцатый
	if w.Code != http.StatusUnauthorized || w.Body.String() != invalidCode {
		t.Fatalf("одиннадцатый обмен: код %d, тело %s", w.Code, w.Body.String())
	}
	if codeUsed(t, db, second) {
		t.Fatal("код погашен при отказе по лимиту")
	}
	if tokens := n(t, db, "SELECT count(*) FROM auth_tokens WHERE client_id = ?", c.ID); tokens != 10 {
		t.Errorf("токенов %d, ожидалось 10", tokens)
	}

	db.Exec(`UPDATE auth_tokens SET revoked_at = now()
		WHERE id = (SELECT id FROM auth_tokens WHERE client_id = ? AND revoked_at IS NULL LIMIT 1)`, c.ID)
	if w := activate(r, codeBody(second)); w.Code != http.StatusOK {
		t.Errorf("после отзыва токена тот же код: код %d, тело %s", w.Code, w.Body.String())
	}
}

// Параллельные обмены разных кодов одного клиента на границе лимита: в сумме ровно 10 активных токенов.
func TestActivateDifferentCodesInParallelRespectTheLimit(t *testing.T) {
	cases := []struct {
		name            string
		existing, codes int
		wantOK          int
	}{
		{"7 токенов и 15 кодов", 7, 15, 3},
		{"с нуля и 25 кодов", 0, 25, 10},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			db := testutil.NewDB(t)
			r := activateRouter(db)
			c := testutil.CreateClient(t, db, "Клиент", "")
			for i := 0; i < tc.existing; i++ {
				testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
			}
			codes := make([]string, tc.codes)
			for i := range codes {
				codes[i] = newCode(t, db, c.ID)
			}
			status := make([]int, tc.codes)
			var wg sync.WaitGroup
			for i := range codes {
				wg.Add(1)
				go func() {
					defer wg.Done()
					status[i] = activate(r, codeBody(codes[i])).Code
				}()
			}
			wg.Wait()
			ok := 0
			for i, s := range status {
				switch s {
				case http.StatusOK:
					ok++
				case http.StatusUnauthorized:
					if codeUsed(t, db, codes[i]) {
						t.Errorf("код %d погашен при отказе", i)
					}
				default:
					t.Errorf("неожиданный код %d", s)
				}
			}
			if ok != tc.wantOK {
				t.Errorf("успехов %d, ожидалось %d", ok, tc.wantOK)
			}
			if active := n(t, db, "SELECT count(*) FROM auth_tokens WHERE client_id = ? AND revoked_at IS NULL AND expires_at > now()", c.ID); active != 10 {
				t.Errorf("активных токенов %d, ожидалось ровно 10", active)
			}
		})
	}
}

// Лимитер неудач: десять 401 с адреса, затем 429 даже на верный код; другой адрес не затронут;
// X-Forwarded-For обойти лимит не помогает; неверный формат тоже идёт в счёт.
func TestActivateFailureRateLimit(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")

	t.Run("неизвестные коды", func(t *testing.T) {
		r := activateRouter(db)
		const ip = "198.51.100.10"
		for i := 1; i <= 10; i++ {
			if w := activateRaw(r, ip, codeBody("ZZZZ-ZZZZ-ZZ"+fmt.Sprint(i%8+2)+"Z"), nil); w.Code != http.StatusUnauthorized {
				t.Fatalf("неудача %d: код %d", i, w.Code)
			}
		}
		good := newCode(t, db, c.ID)
		w := activateRaw(r, ip, codeBody(good), nil)
		if w.Code != http.StatusTooManyRequests || w.Body.String() != tooMany || w.Header().Get("Cache-Control") != "no-store" {
			t.Errorf("после десяти неудач: код %d, тело %s, Cache-Control %q", w.Code, w.Body.String(), w.Header().Get("Cache-Control"))
		}
		if codeUsed(t, db, good) {
			t.Error("заблокированный запрос погасил код")
		}
		// Подмена заголовка не меняет адрес, с которого считается лимит.
		spoof := func(req *http.Request) { req.Header.Set("X-Forwarded-For", "203.0.113.200") }
		if w := activateRaw(r, ip, codeBody(good), spoof); w.Code != http.StatusTooManyRequests {
			t.Errorf("с X-Forwarded-For: код %d, ожидался 429", w.Code)
		}
		if w := activateRaw(r, "198.51.100.11", codeBody(good), nil); w.Code != http.StatusOK {
			t.Errorf("другой адрес: код %d, тело %s", w.Code, w.Body.String())
		}
	})
	t.Run("неверный формат тоже идёт в счёт", func(t *testing.T) {
		r := activateRouter(db)
		const ip = "198.51.100.20"
		for i := 1; i <= 10; i++ {
			if w := activateRaw(r, ip, codeBody("мусор"), nil); w.Code != http.StatusUnauthorized {
				t.Fatalf("неудача %d: код %d", i, w.Code)
			}
		}
		if w := activateRaw(r, ip, codeBody(newCode(t, db, c.ID)), nil); w.Code != http.StatusTooManyRequests {
			t.Errorf("код %d, ожидался 429", w.Code)
		}
	})
	t.Run("девять неудач не блокируют", func(t *testing.T) {
		r := activateRouter(db)
		const ip = "198.51.100.30"
		for i := 1; i <= 9; i++ {
			activateRaw(r, ip, codeBody("мусор"), nil)
		}
		db.Exec("UPDATE auth_tokens SET revoked_at = now() WHERE client_id = ?", c.ID)
		if w := activateRaw(r, ip, codeBody(newCode(t, db, c.ID)), nil); w.Code != http.StatusOK {
			t.Errorf("после девяти неудач: код %d, тело %s", w.Code, w.Body.String())
		}
	})
}

// Cache-Control: no-store на всех статусах маршрута.
func TestActivateNoStoreOnEveryStatus(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "Клиент", "")
	const ip = "198.51.100.40"

	responses := map[int]*httptest.ResponseRecorder{
		http.StatusOK:                    activateRaw(r, "", codeBody(newCode(t, db, c.ID)), nil),
		http.StatusUnauthorized:          activateRaw(r, ip, codeBody("ZZZZ-ZZZZ-ZZZZ"), nil),
		http.StatusBadRequest:            activateRaw(r, "", "не json", nil),
		http.StatusRequestEntityTooLarge: activateRaw(r, "", strings.Repeat(" ", 2000), nil),
	}
	for i := 0; i < 9; i++ { // девять 401 уже есть выше (один) плюс восемь: десятая неудача блокирует адрес
		activateRaw(r, ip, codeBody("ZZZZ-ZZZZ-ZZZZ"), nil)
	}
	responses[http.StatusTooManyRequests] = activateRaw(r, ip, codeBody("ZZZZ-ZZZZ-ZZZZ"), nil)

	for status, w := range responses {
		if w.Code != status {
			t.Errorf("ожидался %d, получен %d", status, w.Code)
		}
		if got := w.Header().Get("Cache-Control"); got != "no-store" {
			t.Errorf("статус %d: Cache-Control = %q", status, got)
		}
	}
}

// Сбой БД: 500, код не погашен (проверяется через исправное подключение), в журнале нет секретов.
func TestActivateDatabaseFailureLeavesCodeUsable(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	plain := newCode(t, db, c.ID)

	broken := testutil.NewExtraConn(t)
	loggedBroken, buf := captureLogs(t, broken)
	r := activateRouter(loggedBroken)
	sqlDB, _ := broken.DB()
	_ = sqlDB.Close()

	w := activate(r, codeBody(plain))
	if w.Code != http.StatusInternalServerError || w.Body.String() != `{"error":"internal_error"}` {
		t.Fatalf("код %d, тело %s", w.Code, w.Body.String())
	}
	if w.Header().Get("Cache-Control") != "no-store" {
		t.Errorf("Cache-Control = %q", w.Header().Get("Cache-Control"))
	}
	if codeUsed(t, db, plain) {
		t.Fatal("код погашен при сбое БД")
	}
	assertNoSecrets(t, buf.String(), map[string]string{
		"код": plain, "код без дефисов": strings.ReplaceAll(plain, "-", ""), "хэш кода": codeHashOf(plain), "pepper": testutil.Pepper,
	})
	// После восстановления тот же код срабатывает.
	if w := activate(activateRouter(db), codeBody(plain)); w.Code != http.StatusOK {
		t.Errorf("после сбоя тот же код: код %d, тело %s", w.Code, w.Body.String())
	}
}

// Ошибка БД с секретами в тексте (дубль хэша токена): 500, откат, в журнале только SQLSTATE.
func TestActivateDuplicateTokenHashNeverLeaksIntoLogs(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	plain := newCode(t, db, c.ID)
	const fixedToken = "fixed-token-for-the-duplicate-test-0123456789"
	tokenHash := security.Hash(fixedToken, testutil.Pepper)
	dup := models.AuthToken{ClientID: c.ID, TokenHash: tokenHash, ExpiresAt: time.Now().Add(time.Hour), AbsoluteExpiresAt: time.Now().Add(2 * time.Hour)}
	if err := db.Create(&dup).Error; err != nil {
		t.Fatal(err)
	}

	logged, buf := captureLogs(t, db)
	gin.SetMode(gin.TestMode)
	engine := gin.New()
	engine.POST("/a", (&handlers.AuthHandler{
		DB: logged, Pepper: testutil.Pepper, TokenTTL: time.Hour,
		NewToken: func() (string, error) { return fixedToken, nil },
	}).Activate)

	req := httptest.NewRequest(http.MethodPost, "/a", strings.NewReader(codeBody(plain)))
	w := httptest.NewRecorder()
	engine.ServeHTTP(w, req)
	if w.Code != http.StatusInternalServerError {
		t.Fatalf("код %d, тело %s", w.Code, w.Body.String())
	}
	if codeUsed(t, db, plain) {
		t.Fatal("код погашен, хотя токен не создан")
	}
	text := buf.String()
	if !strings.Contains(text, "SQLSTATE 23505") {
		t.Errorf("в журнале нет SQLSTATE ошибки БД:\n%s", text)
	}
	assertNoSecrets(t, text, map[string]string{
		"код": plain, "код без дефисов": strings.ReplaceAll(plain, "-", ""), "хэш кода": codeHashOf(plain),
		"токен": fixedToken, "хэш токена": tokenHash, "pepper": testutil.Pepper,
	})
}

// Журнал штатных путей: успех и отказ по лимиту записываются, но без кода, токена и хэшей.
func TestActivateLogsContainNoSecrets(t *testing.T) {
	db := testutil.NewDB(t)
	logged, buf := captureLogs(t, db)
	r := activateRouter(logged)
	c := testutil.CreateClient(t, db, "Клиент", "")

	good := newCode(t, db, c.ID)
	token := tokenOf(t, activate(r, `{"code":"`+good+`","device_label":"iPhone-секретное-имя-устройства"}`))
	unknown := "ZZZZ-ZZZZ-ZZZZ"
	activate(r, codeBody(unknown))
	activate(r, codeBody("мусор"))
	activate(r, "не json")

	for i := 0; i < 9; i++ {
		testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
	}
	limited := newCode(t, db, c.ID)
	activate(r, codeBody(limited))

	text := buf.String()
	var tokenID string
	db.Raw("SELECT id FROM auth_tokens WHERE token_hash = ?", security.Hash(token, testutil.Pepper)).Scan(&tokenID)
	for _, want := range []string{
		"client_id=" + c.ID.String(), "token_id=" + tokenID, `метка="директор"`,
		"исчерпан лимит активных токенов",
	} {
		if !strings.Contains(text, want) {
			t.Errorf("в журнале нет %q:\n%s", want, text)
		}
	}
	secrets := map[string]string{"pepper": testutil.Pepper, "токен": token, "хэш токена": security.Hash(token, testutil.Pepper)}
	for name, code := range map[string]string{"код": good, "неизвестный код": unknown, "код при лимите": limited} {
		secrets[name] = code
		secrets[name+" без дефисов"] = strings.ReplaceAll(code, "-", "")
		secrets[name+": хэш"] = codeHashOf(code)
	}
	assertNoSecrets(t, text, secrets)
}

// Строчные ASCII-буквы код принимает, а «ſ» (U+017F) и «ı» (U+0131) в S и I не превращаются: такой ввод — 401,
// код остаётся не погашенным.
func TestActivateDoesNotFoldNonASCIILetters(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "Клиент", "")

	insert := func(plain string) {
		t.Helper()
		code := models.ActivationCode{ClientID: c.ID, CodeHash: codeHashOf(plain), Label: "роль", ExpiresAt: time.Now().Add(time.Hour)}
		if err := db.Create(&code).Error; err != nil {
			t.Fatal(err)
		}
	}
	insert("SSSS-SSSS-SSSS")
	insert("IIII-IIII-IIII")

	for name, typed := range map[string]string{"длинная s": "ſſſſ-ſſſſ-ſſſſ", "i без точки": "ıııı-ıııı-ıııı"} {
		t.Run(name, func(t *testing.T) {
			w := activate(r, codeBody(typed))
			if w.Code != http.StatusUnauthorized || w.Body.String() != invalidCode {
				t.Errorf("код %d, тело %s", w.Code, w.Body.String())
			}
		})
	}
	if codeUsed(t, db, "SSSS-SSSS-SSSS") || codeUsed(t, db, "IIII-IIII-IIII") {
		t.Fatal("код погашен вводом с посторонними символами")
	}
	// Обычный нижний регистр работает.
	if w := activate(r, codeBody("ssss-ssss-ssss")); w.Code != http.StatusOK {
		t.Errorf("ASCII-строчные: код %d, тело %s", w.Code, w.Body.String())
	}
}

// Обмен ждёт базу не дольше ActivateTimeout: очередь на блокировку клиента обрывается, код не погашен,
// после снятия блокировки тот же код срабатывает.
func TestActivateTimesOutWhileWaitingForTheClientLock(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	plain := newCode(t, db, c.ID)
	logged, buf := captureLogs(t, db)

	gin.SetMode(gin.TestMode)
	engine := gin.New()
	engine.POST("/a", (&handlers.AuthHandler{
		DB: logged, Pepper: testutil.Pepper, TokenTTL: time.Hour, ActivateTimeout: 300 * time.Millisecond,
	}).Activate)
	send := func() *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPost, "/a", strings.NewReader(codeBody(plain)))
		w := httptest.NewRecorder()
		engine.ServeHTTP(w, req)
		return w
	}

	holder := db.Begin()
	var locked []uuid.UUID
	if err := holder.Raw("SELECT id FROM clients WHERE id = ? FOR NO KEY UPDATE", c.ID).Scan(&locked).Error; err != nil || len(locked) != 1 {
		t.Fatalf("блокировка клиента: %v", err)
	}
	defer holder.Rollback()
	start := time.Now()
	result := make(chan *httptest.ResponseRecorder, 1)
	go func() { result <- send() }()
	var w *httptest.ResponseRecorder
	select {
	case w = <-result:
	case <-time.After(10 * time.Second):
		t.Fatal("обмен не оборвался по таймауту: он ждёт блокировку клиента")
	}
	elapsed := time.Since(start)
	if w.Code != http.StatusInternalServerError || w.Body.String() != `{"error":"internal_error"}` {
		t.Fatalf("код %d, тело %s", w.Code, w.Body.String())
	}
	if elapsed < 250*time.Millisecond || elapsed > 3*time.Second {
		t.Errorf("обмен занял %v: ожидалось около 300 мс", elapsed)
	}
	if !strings.Contains(buf.String(), "превышено время ожидания") {
		t.Errorf("в журнале нет пометки о таймауте:\n%s", buf.String())
	}
	assertNoSecrets(t, buf.String(), map[string]string{"код": plain, "хэш кода": codeHashOf(plain), "pepper": testutil.Pepper})
	if codeUsed(t, db, plain) {
		t.Fatal("код погашен при таймауте")
	}

	holder.Rollback()
	if w := send(); w.Code != http.StatusOK {
		t.Errorf("после снятия блокировки тот же код: код %d, тело %s", w.Code, w.Body.String())
	}
}

// Значение по умолчанию — 5 секунд: обмен без явного ActivateTimeout не обрывается раньше.
func TestActivateDefaultTimeoutIsLongEnough(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	plain := newCode(t, db, c.ID)

	gin.SetMode(gin.TestMode)
	engine := gin.New()
	engine.POST("/a", (&handlers.AuthHandler{DB: db, Pepper: testutil.Pepper, TokenTTL: time.Hour}).Activate)

	holder := db.Begin()
	var locked []uuid.UUID
	if err := holder.Raw("SELECT id FROM clients WHERE id = ? FOR NO KEY UPDATE", c.ID).Scan(&locked).Error; err != nil {
		t.Fatal(err)
	}
	done := make(chan int, 1)
	go func() {
		req := httptest.NewRequest(http.MethodPost, "/a", strings.NewReader(codeBody(plain)))
		w := httptest.NewRecorder()
		engine.ServeHTTP(w, req)
		done <- w.Code
	}()
	select {
	case code := <-done:
		t.Fatalf("обмен завершился (код %d), пока блокировка клиента удержана", code)
	case <-time.After(1500 * time.Millisecond): // заведомо дольше тестовых 300 мс и короче 5 с
	}
	holder.Commit()
	select {
	case code := <-done:
		if code != http.StatusOK {
			t.Errorf("после снятия блокировки: код %d", code)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("обмен не завершился после снятия блокировки")
	}
}
