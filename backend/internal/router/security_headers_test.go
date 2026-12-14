package router_test

import (
	"net/http"
	"net/http/httptest"
	"net/url"
	"reflect"
	"runtime"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Три заголовка у ответов API: значения записаны здесь, отдельно от кода.
var wantHeaders = map[string]string{
	"Cache-Control":          "no-store",
	"Pragma":                 "no-cache",
	"X-Content-Type-Options": "nosniff",
}

func headersOK(t *testing.T, label string, w *httptest.ResponseRecorder) {
	t.Helper()
	for name, want := range wantHeaders {
		// Result().Header — заголовки, ушедшие вместе со статусом (w.Header() живая карта, поздняя запись в ней видна).
		if got := w.Result().Header.Get(name); got != want {
			t.Errorf("%s (статус %d): %s = %q, ожидалось %q", label, w.Code, name, got, want)
		}
	}
}

// Все маршруты роутера, как их регистрирует router.New. Новый маршрут сначала попадает сюда (тест падает), потому что
// каждый маршрут обязан пройти проверку заголовков на успехе и на отказе.
var allRoutes = []string{
	"GET /health",
	"POST /v1/auth/activate",
	"POST /v1/auth/logout",
	"GET /v1/me",
	"GET /v1/reports/balance", "GET /v1/reports/receivables", "GET /v1/reports/payables",
	"GET /v1/reports/deadlines", "GET /v1/reports/expenses", "GET /v1/reports/profit", "GET /v1/reports/withdrawals",
	"GET /v1/reports/expenses/overview", "GET /v1/reports/expenses/category", "GET /v1/reports/expenses/review", "POST /v1/expenses/category",
	"PATCH /v1/me/settings", "GET /v1/me/consents", "PUT /v1/me/consents/cloud_llm",
	"GET /v1/control/findings", "GET /v1/control/finding", "POST /v1/control/status", "GET /v1/control/quality", "GET /v1/control/summary",
	"GET /v1/forecast", "GET /v1/money/flow", "GET /v1/messages", "GET /v1/tax/overview", "GET /v1/tax/usn", "GET /v1/tax/calendar", "GET /v1/dimensions", "GET /v1/stores/overview", "GET /v1/stores/store", "GET /v1/stores/employees",
	"GET /v1/debts", "GET /v1/debts/counterparty", "PUT /v1/debts/term", "DELETE /v1/debts/term",
	"GET /v1/charts/series",
	"GET /v1/assistant/daily-insight", "POST /v1/assistant/ask", "POST /v1/assistant/chat", "GET /v1/assistant/highlights",
}

// Запрос, который доходит до обработчика маршрута (путь с параметрами и тело).
func requestFor(route string) (method, target, body string) {
	method, path, _ := strings.Cut(route, " ")
	switch route {
	case "GET /v1/stores/store":
		return method, path + "?id=" + testStoreID, ""
	case "GET /v1/messages":
		return method, path + "?screen=control", ""
	case "GET /v1/charts/series":
		return method, path + "?metric=balance", ""
	case "POST /v1/assistant/ask":
		return method, path, `{"report":"balance"}`
	case "GET /v1/reports/expenses/category":
		return method, path + "?name=c", ""
	case "GET /v1/debts":
		return method, path + "?side=customers", ""
	case "GET /v1/debts/counterparty", "DELETE /v1/debts/term":
		return method, path + "?side=customers&name=" + url.QueryEscape("ООО «Меридиан»"), ""
	case "PUT /v1/debts/term":
		return method, path, `{"side":"customers","counterparty":"ООО «Меридиан»","days":5}`
	case "PATCH /v1/me/settings":
		return method, path, `{"payment_term_suppliers_days":20}`
	case "PUT /v1/me/consents/cloud_llm":
		return method, path, `{"given":false}`
	case "GET /v1/control/finding":
		return method, path + "?key=duplicate_entries%7Cledger%7C2026-09", ""
	case "POST /v1/control/status":
		return method, path, `{"key":"duplicate_entries|ledger|2026-09","status":"checked"}`
	case "POST /v1/expenses/category":
		return method, path, `{"key":"k","category":"c"}`
	case "POST /v1/assistant/chat":
		return method, path, `{"chip":{"intent":"balance_now"}}`
	case "POST /v1/auth/activate":
		return method, path, `{"code":"AAAA-BBBB-CCCC"}`
	}
	return method, path, ""
}

func serve(r http.Handler, method, target, body, token string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, target, strings.NewReader(body))
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		req.Header.Set("Authorization", bearer(token))
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

// Перебор ВСЕХ зарегистрированных маршрутов (r.Routes()): набор совпадает со списком, а у каждого маршрута три
// заголовка на успешном ответе (кроме обмена кода: успех у него зависит от одноразового кода, его проверяет отдельный
// тест) и на отказе 401 (без токена).
func TestSecurityHeadersOnEveryRegisteredRoute(t *testing.T) {
	db := testutil.NewDB(t)
	client := testutil.CreateClient(t, db, "ООО Заголовки", "Торговля")
	if err := db.Create(&models.TaxProfile{ClientID: client.ID, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 500, MinTaxBps: 100}).Error; err != nil {
		t.Fatal(err)
	}
	seedStore(t, db, client.ID)
	// платёж с ключом и статьёй: запись категории проходит до конца (успех 200)
	if err := db.Create(&models.Expense{ClientID: client.ID, Category: "c", AmountKopecks: 100, Date: time.Now(), ExternalKey: "k"}).Error; err != nil {
		t.Fatal(err)
	}
	// находка «дубли проводок»: сведение загрузчика и снимок остатка (для маршрутов контроля учёта успех 200)
	if err := db.Create(&models.BalanceSnapshot{ClientID: client.ID, Date: time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC), BalanceKopecks: 1}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.DataFact{ClientID: client.ID, Key: models.FactDuplicateEntries, Count: 1, AmountKopecks: 100}).Error; err != nil {
		t.Fatal(err)
	}
	// контрагент для маршрутов «Долги»
	if err := db.Create(&models.Receivable{ClientID: client.ID, CounterpartyName: "ООО «Меридиан»", AmountKopecks: 100}).Error; err != nil {
		t.Fatal(err)
	}
	r := newRouter(db)

	var registered []string
	for _, ri := range r.Routes() {
		registered = append(registered, ri.Method+" "+ri.Path)
	}
	want := append([]string(nil), allRoutes...)
	sort.Strings(registered)
	sort.Strings(want)
	if !reflect.DeepEqual(registered, want) {
		t.Fatalf("набор маршрутов изменился.\nзарегистрировано: %v\nв тесте:          %v", registered, want)
	}

	for _, route := range allRoutes {
		method, target, body := requestFor(route)

		// Отказ 401: протектед-маршруты без токена; обмен кода с неверным кодом; /health без токена открыт (200).
		w := serve(r, method, target, body, "")
		switch {
		case route == "GET /health":
			if w.Code != http.StatusOK {
				t.Errorf("%s без токена: статус %d, ожидался 200", route, w.Code)
			}
		default:
			if w.Code != http.StatusUnauthorized {
				t.Errorf("%s без токена: статус %d, ожидался 401", route, w.Code)
			}
		}
		headersOK(t, route+" без токена", w)

		// Успех: свой токен (токен выбрасывается после /auth/logout, поэтому каждый запрос со свежим).
		if route == "POST /v1/auth/activate" {
			continue
		}
		token := testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), false)
		w = serve(r, method, target, body, token)
		wantCode := http.StatusOK
		if route == "POST /v1/auth/logout" {
			wantCode = http.StatusNoContent
		}
		if w.Code != wantCode {
			t.Errorf("%s с токеном: статус %d, ожидался %d; тело %s", route, w.Code, wantCode, w.Body.String())
		}
		headersOK(t, route+" с токеном", w)
	}
}

// Отказы всех видов через настоящую цепочку роутера: 401 (чужой токен), 403 (подписка закончилась), 404 (нет такого
// маршрута и чужой метод: роутер отвечает 404, см. TestAsk_OnlyPost), 405 (HandleMethodNotAllowed включается только
// в тесте: проверяется, что заголовки есть и у ответа, который отдаёт сам gin), 429 (лимит неудач обмена кода) и 500
// после recover (маршрут с паникой, зарегистрированный на настоящем движке после его сборки: он получает ту же
// общую цепочку).
func TestSecurityHeadersOnEveryErrorStatus(t *testing.T) {
	db := testutil.NewDB(t)
	r := newRouter(db)
	r.GET("/__panic", func(c *gin.Context) { panic("сбой обработчика") })
	r.HandleMethodNotAllowed = true

	expired := testutil.CreateClient(t, db, "ООО Просрочка", "Торговля")
	testutil.SetPaidUntil(t, db, expired.ID, date("2000-01-01"))
	expiredToken := testutil.CreateToken(t, db, expired.ID, time.Now().Add(time.Hour), false)

	check := func(label string, w *httptest.ResponseRecorder, wantCode int) {
		t.Helper()
		if w.Code != wantCode {
			t.Errorf("%s: статус %d, ожидался %d; тело %s", label, w.Code, wantCode, w.Body.String())
		}
		headersOK(t, label, w)
	}
	check("401 чужой токен", serve(r, http.MethodGet, "/v1/me", "", "not-a-token"), http.StatusUnauthorized)
	check("403 подписка закончилась", serve(r, http.MethodGet, "/v1/reports/balance", "", expiredToken), http.StatusForbidden)
	check("404 нет маршрута", serve(r, http.MethodGet, "/v1/nothing", "", ""), http.StatusNotFound)
	check("405 чужой метод", serve(r, http.MethodGet, "/v1/auth/activate", "", ""), http.StatusMethodNotAllowed)
	check("500 после recover", serve(r, http.MethodGet, "/__panic", "", ""), http.StatusInternalServerError)

	// 429: после десяти неудач обмена кода с одного адреса следующий запрос получает 429, а у каждого ответа до него
	// (400/401) заголовки тоже есть.
	var last *httptest.ResponseRecorder
	for i := 0; i < 11; i++ {
		last = serve(r, http.MethodPost, "/v1/auth/activate", `{"code":"AAAA-BBBB-CCCC"}`, "")
		headersOK(t, "обмен кода, попытка", last)
	}
	check("429 лимит неудач", last, http.StatusTooManyRequests)
}

// Заголовки безопасности — первый обработчик общей цепочки: впереди них не стоит ни журнал, ни recover, ни что-то ещё,
// что могло бы прервать ответ без заголовков.
func TestSecurityHeadersAreTheFirstGlobalMiddleware(t *testing.T) {
	r := newRouter(testutil.NewDB(t))
	if len(r.Handlers) == 0 {
		t.Fatal("в общей цепочке нет ни одного обработчика")
	}
	name := runtime.FuncForPC(reflect.ValueOf(r.Handlers[0]).Pointer()).Name()
	if !strings.Contains(name, "middleware.SecureHeaders") {
		t.Errorf("первым в общей цепочке стоит %s, ожидался middleware.SecureHeaders", name)
	}
}
