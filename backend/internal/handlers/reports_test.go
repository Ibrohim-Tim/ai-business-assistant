package handlers

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"reflect"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

// clientIDContextKey — значение неэкспортируемой константы middleware
// (ctxClientID). Тест кладёт под него значения в обход RequireAuth, чтобы
// проверить защиту в serve. Рядом есть положительный контроль
// (TestControlValidClientIDReachesTheDatabase): если ключ в middleware
// поменяется, он упадёт, а не даст ложную зелёную.
const clientIDContextKey = "auth.client_id"

var reportPaths = []string{
	"/v1/reports/balance",
	"/v1/reports/receivables",
	"/v1/reports/payables",
	"/v1/reports/deadlines",
	"/v1/reports/expenses",
	"/v1/reports/profit",
	"/v1/reports/withdrawals",
	"/v1/reports/expenses/overview",
	"/v1/reports/expenses/review",
}

// period не должен иметь значения: проверка client_id в serve идёт раньше
// вызова отчёта и разбора периода, поэтому даже заведомо неверный period
// даёт 500, а не 400 invalid_period.
var periodQueries = []string{"", "?period=garbage", "?period=2026-10", "?period=2026-9", "?period=last_month"}

// newEngine строит движок БЕЗ Recovery (gin.New): паника от nil DB не должна
// превращаться в «обычный 500», а обязана дойти до serveRecovering.
func newEngine(t *testing.T, before ...gin.HandlerFunc) *gin.Engine {
	t.Helper()
	gin.SetMode(gin.TestMode)

	// DB: nil — любая попытка выполнить запрос паникует (см. контрольные тесты).
	h := &ReportsHandler{Service: &reports.Service{DB: nil}}
	r := gin.New()
	r.Use(before...)
	r.GET("/v1/reports/balance", h.Balance)
	r.GET("/v1/reports/receivables", h.Receivables)
	r.GET("/v1/reports/payables", h.Payables)
	r.GET("/v1/reports/deadlines", h.Deadlines)
	r.GET("/v1/reports/expenses", h.Expenses)
	r.GET("/v1/reports/profit", h.Profit)
	r.GET("/v1/reports/withdrawals", h.Withdrawals)
	r.GET("/v1/reports/expenses/overview", h.ExpensesOverview)
	r.GET("/v1/reports/expenses/category", h.ExpensesCategory)
	r.GET("/v1/reports/expenses/review", h.ExpensesReview)
	return r
}

// serveRecovering выполняет запрос и возвращает панику (если она была), а не
// прячет её: паника хендлера — не успех и не «обычный 500».
func serveRecovering(r http.Handler, target string) (w *httptest.ResponseRecorder, panicked any) {
	w = httptest.NewRecorder()
	defer func() { panicked = recover() }()
	r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, target, nil))
	return w, nil
}

// assertInternalError: ровно 500, тело — JSON, равный {"error":"internal_error"}
// целиком (не подстрока: лишнее поле не пройдёт), и Cache-Control: no-store.
func assertInternalError(t *testing.T, w *httptest.ResponseRecorder) {
	t.Helper()

	if w.Code != http.StatusInternalServerError {
		t.Errorf("статус %d, ожидался 500; тело: %q", w.Code, w.Body.String())
	}
	var got map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil {
		t.Errorf("тело %q не JSON: %v", w.Body.String(), err)
		return
	}
	if want := map[string]any{"error": "internal_error"}; !reflect.DeepEqual(got, want) {
		t.Errorf("тело %v, ожидалось строго %v", got, want)
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("Cache-Control %q, ожидался no-store", cc)
	}
}

// Маршрут вне группы protected: middleware не отработал, client_id в
// контексте нет. Все шесть отчётов при любом period отвечают закрытым отказом
// 500 internal_error и не доходят до БД (с nil DB это была бы паника, а тест
// превращает панику в явный провал).
func TestReportsWithoutAuthMiddlewareFailClosed(t *testing.T) {
	r := newEngine(t)

	for _, path := range reportPaths {
		for _, query := range periodQueries {
			target := path + query
			t.Run(target, func(t *testing.T) {
				w, panicked := serveRecovering(r, target)
				if panicked != nil {
					t.Fatalf("хендлер дошёл до БД (паника с nil DB), а не отказал по client_id: %v", panicked)
				}
				assertInternalError(t, w)
			})
		}
	}
}

// uuid.Nil и значение неверного типа под ключом клиента — тоже отказ, а не
// вызов отчёта: ClientIDFrom проверяет только тип, поэтому Nil отсекает serve.
func TestReportsRejectNilAndWrongTypeClientID(t *testing.T) {
	cases := []struct {
		name  string
		value any
	}{
		{"uuid.Nil", uuid.Nil},
		{"строка вместо uuid", "not-a-uuid"},
		{"указатель на uuid вместо значения", func() *uuid.UUID { id := uuid.New(); return &id }()},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			r := newEngine(t, func(c *gin.Context) { c.Set(clientIDContextKey, tc.value) })

			for _, path := range reportPaths {
				w, panicked := serveRecovering(r, path+"?period=garbage")
				if panicked != nil {
					t.Fatalf("%s: хендлер дошёл до БД: %v", path, panicked)
				}
				assertInternalError(t, w)
			}
		})
	}
}

// ---- контрольные тесты: стенд действительно замечает обращение к БД -------

// Положительный контроль: с ВАЛИДНЫМ client_id под тем же ключом хендлер
// обязан дойти до отчёта, а с nil DB это паника. Если бы ключ в middleware
// сменился, клиент не нашёлся бы, хендлер вернул бы 500 и этот тест упал —
// а значит, предыдущие тесты не дают ложной зелёной.
func TestControlValidClientIDReachesTheDatabase(t *testing.T) {
	r := newEngine(t, func(c *gin.Context) { c.Set(clientIDContextKey, uuid.New()) })

	for _, path := range reportPaths {
		t.Run(path, func(t *testing.T) {
			if _, panicked := serveRecovering(r, path); panicked == nil {
				t.Fatal("с валидным client_id хендлер должен дойти до БД и упасть на nil DB; " +
					"не упал — значит, ключ контекста в middleware изменился и защитные тесты бессмысленны")
			}
		})
	}
}

// Контроль наблюдателя: gin.Recovery превращает ту же панику в 500 с ПУСТЫМ
// телом. Строгое сравнение с {"error":"internal_error"} такой ответ не
// пропустит — recovered-паника не может сойти за закрытый отказ.
func TestControlRecoveredPanicIsNotMistakenForFailClosed(t *testing.T) {
	gin.SetMode(gin.TestMode)
	h := &ReportsHandler{Service: &reports.Service{DB: nil}}

	r := gin.New()
	r.Use(gin.RecoveryWithWriter(io.Discard))
	r.Use(func(c *gin.Context) { c.Set(clientIDContextKey, uuid.New()) })
	r.GET("/v1/reports/balance", h.Balance)

	w, panicked := serveRecovering(r, "/v1/reports/balance")
	if panicked != nil {
		t.Fatalf("паника не должна пробиться сквозь Recovery: %v", panicked)
	}
	if w.Code != http.StatusInternalServerError {
		t.Fatalf("статус %d, ожидался 500 от Recovery", w.Code)
	}
	if w.Body.Len() != 0 {
		t.Fatalf("Recovery вернул тело %q, ожидалось пустое", w.Body.String())
	}
	var got map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &got); err == nil && reflect.DeepEqual(got, map[string]any{"error": "internal_error"}) {
		t.Fatal("ответ Recovery совпал с закрытым отказом: строгая проверка тела бесполезна")
	}
}
