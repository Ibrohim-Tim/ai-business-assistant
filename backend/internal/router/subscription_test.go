package router_test

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"sort"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgconn"
	"gorm.io/gorm"

	"assistant-backend/internal/config"
	"assistant-backend/internal/models"
	"assistant-backend/internal/router"
	"assistant-backend/internal/subscription"
	"assistant-backend/internal/testutil"
)

// Закрытие по подписке: отчёты и ассистент только при status = active; /me и /auth/logout открыты всегда.

const inactiveBody = `{"error":"subscription_inactive"}`
const unavailableBody = `{"error":"subscription_unavailable"}`

// protectedRoutes — все маршруты, закрываемые подпиской: шесть отчётов, шесть метрик графиков и четыре маршрута ассистента.
var protectedRoutes = []struct {
	name, method, path, body string
}{
	{"balance", http.MethodGet, "/v1/reports/balance", ""},
	{"forecast", http.MethodGet, "/v1/forecast?horizon=30", ""},
	{"money flow", http.MethodGet, "/v1/money/flow?period=this_month", ""},
	{"tax overview", http.MethodGet, "/v1/tax/overview", ""},
	{"messages", http.MethodGet, "/v1/messages?screen=tax", ""},
	{"tax usn", http.MethodGet, "/v1/tax/usn?period=year", ""},
	{"tax calendar", http.MethodGet, "/v1/tax/calendar", ""},
	{"dimensions", http.MethodGet, "/v1/dimensions", ""},
	{"stores overview", http.MethodGet, "/v1/stores/overview?range=year", ""},
	{"stores store", http.MethodGet, "/v1/stores/store?id=" + testStoreID, ""},
	{"stores employees", http.MethodGet, "/v1/stores/employees", ""},
	{"receivables", http.MethodGet, "/v1/reports/receivables", ""},
	{"payables", http.MethodGet, "/v1/reports/payables", ""},
	{"deadlines", http.MethodGet, "/v1/reports/deadlines", ""},
	{"expenses", http.MethodGet, "/v1/reports/expenses", ""},
	{"profit", http.MethodGet, "/v1/reports/profit", ""},
	{"withdrawals", http.MethodGet, "/v1/reports/withdrawals", ""},
	{"expenses overview", http.MethodGet, "/v1/reports/expenses/overview", ""},
	{"expenses category", http.MethodGet, "/v1/reports/expenses/category?name=%D0%90%D1%80%D0%B5%D0%BD%D0%B4%D0%B0", ""},
	{"expenses review", http.MethodGet, "/v1/reports/expenses/review", ""},
	{"charts balance", http.MethodGet, "/v1/charts/series?metric=balance", ""},
	{"charts cashflow", http.MethodGet, "/v1/charts/series?metric=cashflow", ""},
	{"charts expenses_by_category", http.MethodGet, "/v1/charts/series?metric=expenses_by_category", ""},
	{"charts receivables_aging", http.MethodGet, "/v1/charts/series?metric=receivables_aging", ""},
	{"charts payments_30d", http.MethodGet, "/v1/charts/series?metric=payments_30d", ""},
	{"charts receivables_debtors", http.MethodGet, "/v1/charts/series?metric=receivables_debtors&bucket=overdue_1_30", ""},
	{"daily-insight", http.MethodGet, insightURL, ""},
	{"ask", http.MethodPost, askURL, `{"report":"balance"}`},
	{"chat", http.MethodPost, chatURL, `{"chip":{"intent":"balance_now"}}`},
	{"highlights", http.MethodGet, highlightsURL, ""},
}

type clock struct{ t atomic.Pointer[time.Time] }

func newClock(t time.Time) *clock { c := &clock{}; c.set(t); return c }
func (c *clock) set(t time.Time)  { c.t.Store(&t) }
func (c *clock) now() time.Time   { return *c.t.Load() }

func subRouter(db *gorm.DB, now func() time.Time, mutate func(*config.Config)) *gin.Engine {
	gin.SetMode(gin.TestMode)
	cfg := config.Config{AuthHashPepper: testutil.Pepper, AuthTokenTTL: time.Hour}
	if mutate != nil {
		mutate(&cfg)
	}
	return router.NewWithClock(db, cfg, now)
}

func call(t *testing.T, r http.Handler, method, path, body, token string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(method, path, strings.NewReader(body))
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	req.Header.Set("Authorization", bearer(token))
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func date(s string) *subscription.Date {
	v, err := subscription.ParseDate(s)
	if err != nil {
		panic(err)
	}
	return &v
}

// Обычная для всех тестов «сейчас»: 10 ноября 2026, полдень по Москве.
var noon = time.Date(2026, 11, 10, 9, 0, 0, 0, time.UTC)

func TestSubscription_EveryProtectedRouteByStatus(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	// маршруты «Налогов» отвечают 200 только клиенту с налоговым профилем, карточка магазина только при магазине
	seedStore(t, db, client.ID)
	if err := db.Create(&models.TaxProfile{ClientID: client.ID, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 500, MinTaxBps: 100}).Error; err != nil {
		t.Fatal(err)
	}
	r := subRouter(db, newClock(noon).now, nil)

	cases := []struct {
		name string
		paid *subscription.Date
		code int
	}{
		{"active: в день окончания", date("2026-11-10"), http.StatusOK},
		{"active: впереди", date("2026-12-31"), http.StatusOK},
		{"expired: вчера", date("2026-11-09"), http.StatusForbidden},
		{"expired: давно", date("2020-01-01"), http.StatusForbidden},
		{"none", nil, http.StatusForbidden},
	}
	for _, c := range cases {
		testutil.SetPaidUntil(t, db, client.ID, c.paid)
		for _, route := range protectedRoutes {
			w := call(t, r, route.method, route.path, route.body, token)
			if w.Code != c.code {
				t.Errorf("%s, %s: статус %d, ожидался %d; тело %s", c.name, route.name, w.Code, c.code, w.Body.String())
				continue
			}
			if c.code == http.StatusForbidden {
				if strings.TrimSpace(w.Body.String()) != inactiveBody {
					t.Errorf("%s, %s: тело %q, ожидалось %s", c.name, route.name, w.Body.String(), inactiveBody)
				}
				if got := w.Header().Get("Cache-Control"); got != "no-store" {
					t.Errorf("%s, %s: Cache-Control %q, ожидалось no-store", c.name, route.name, got)
				}
				if got := w.Header().Get("Pragma"); got != "no-cache" {
					t.Errorf("%s, %s: Pragma %q, ожидалось no-cache", c.name, route.name, got)
				}
			}
		}
	}
}

// Токен чужого клиента без подписки не мешает клиенту с подпиской: статус считается по клиенту из токена.
func TestSubscription_StatusIsPerClient(t *testing.T) {
	db := testutil.NewDB(t)
	paid, tokenPaid := seedDemo(t, db)
	other := testutil.CreateClient(t, db, "Другой клиент", "тест")
	tokenOther := testutil.CreateToken(t, db, other.ID, time.Now().Add(time.Hour), false)
	testutil.SetPaidUntil(t, db, other.ID, nil)
	r := subRouter(db, newClock(noon).now, nil)

	testutil.SetPaidUntil(t, db, paid.ID, date("2026-11-10"))
	if w := call(t, r, http.MethodGet, "/v1/reports/balance", "", tokenPaid); w.Code != http.StatusOK {
		t.Errorf("клиент с подпиской: %d", w.Code)
	}
	if w := call(t, r, http.MethodGet, "/v1/reports/balance", "", tokenOther); w.Code != http.StatusForbidden {
		t.Errorf("клиент без подписки: %d", w.Code)
	}
}

// Без токена по-прежнему 401: подписка проверяется после RequireAuth и ничего не меняет в ответе на неизвестный токен.
func TestSubscription_NoTokenStillUnauthorized(t *testing.T) {
	db := testutil.NewDB(t)
	r := subRouter(db, newClock(noon).now, nil)
	for _, route := range protectedRoutes {
		w := call(t, r, route.method, route.path, route.body, "not-a-token")
		if w.Code != http.StatusUnauthorized || strings.TrimSpace(w.Body.String()) != unauthorizedBody {
			t.Errorf("%s: %d %q", route.name, w.Code, w.Body.String())
		}
	}
}

// Граница по Москве на уровне HTTP: переход через московскую полночь, конец года, високосный день.
func TestSubscription_MoscowDayBoundaryOverHTTP(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	clk := newClock(noon)
	r := subRouter(db, clk.now, nil)

	cases := []struct {
		name string
		paid string
		now  time.Time
		code int
	}{
		{"23:59:59 МСК в день окончания", "2026-11-10", time.Date(2026, 11, 10, 20, 59, 59, 0, time.UTC), http.StatusOK},
		{"00:00:00 МСК следующего дня", "2026-11-10", time.Date(2026, 11, 10, 21, 0, 0, 0, time.UTC), http.StatusForbidden},
		{"полночь UTC, но ещё утро в Москве, день окончания", "2026-11-10", time.Date(2026, 11, 10, 0, 0, 0, 0, time.UTC), http.StatusOK},
		{"конец года, 23:59:59 МСК", "2026-12-31", time.Date(2026, 12, 31, 20, 59, 59, 0, time.UTC), http.StatusOK},
		{"конец года, 00:00 МСК нового года", "2026-12-31", time.Date(2026, 12, 31, 21, 0, 0, 0, time.UTC), http.StatusForbidden},
		{"високосный: 29 февраля до полуночи", "2028-02-29", time.Date(2028, 2, 29, 20, 59, 59, 0, time.UTC), http.StatusOK},
		{"високосный: 29 февраля после полуночи", "2028-02-29", time.Date(2028, 2, 29, 21, 0, 0, 0, time.UTC), http.StatusForbidden},
		{"невисокосный: 28 февраля после полуночи", "2027-02-28", time.Date(2027, 2, 28, 21, 0, 0, 0, time.UTC), http.StatusForbidden},
	}
	for _, c := range cases {
		testutil.SetPaidUntil(t, db, client.ID, date(c.paid))
		clk.set(c.now)
		if w := call(t, r, http.MethodGet, "/v1/reports/balance", "", token); w.Code != c.code {
			t.Errorf("%s: статус %d, ожидался %d", c.name, w.Code, c.code)
		}
	}
}

// /me и /auth/logout не закрываются подпиской ни при expired, ни при none.
func TestSubscription_MeAndLogoutStayOpen(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)

	for name, paid := range map[string]*subscription.Date{"expired": date("2026-11-09"), "none": nil} {
		testutil.SetPaidUntil(t, db, client.ID, paid)
		w := call(t, r, http.MethodGet, "/v1/me", "", token)
		if w.Code != http.StatusOK {
			t.Fatalf("%s: /me вернул %d, тело %s", name, w.Code, w.Body.String())
		}
		var got struct {
			Subscription struct {
				Status    string  `json:"status"`
				PaidUntil *string `json:"paid_until"`
			} `json:"subscription"`
		}
		if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil {
			t.Fatal(err)
		}
		if got.Subscription.Status != name {
			t.Errorf("%s: статус в /me %q", name, got.Subscription.Status)
		}
	}
	// выйти можно всегда, и после выхода токен перестаёт работать
	testutil.SetPaidUntil(t, db, client.ID, date("2026-11-09"))
	if w := call(t, r, http.MethodPost, "/v1/auth/logout", "", token); w.Code != http.StatusNoContent {
		t.Errorf("logout при expired: %d, тело %s", w.Code, w.Body.String())
	}
	if w := call(t, r, http.MethodGet, "/v1/me", "", token); w.Code != http.StatusUnauthorized {
		t.Errorf("после logout /me: %d", w.Code)
	}
}

// failSubscriptionRead заставляет упасть только запрос чтения подписки (по имени колонки paid_until в SQL); остальные
// запросы идут как обычно. Ошибка берётся из mk. Callback живёт в gorm.DB этого теста (testutil.NewDB создаёт его заново).
func failSubscriptionRead(t *testing.T, db *gorm.DB, mk func() error) {
	t.Helper()
	fail := func(g *gorm.DB) {
		if strings.Contains(g.Statement.SQL.String(), "paid_until") {
			_ = g.AddError(mk())
		}
	}
	for kind, register := range map[string]func(string, func(*gorm.DB)) error{
		"query": db.Callback().Query().Register,
		"row":   db.Callback().Row().Register,
		"raw":   db.Callback().Raw().Register,
	} {
		if err := register("test:fail_subscription", fail); err != nil {
			t.Fatalf("callback %s: %v", kind, err)
		}
	}
}

// Сбой чтения подписки закрывает доступ (503 subscription_unavailable), а не открывает; обработчик и модель не
// вызываются; в журнале только фиксированный текст и SQLSTATE, без текста ошибки базы.
func TestSubscription_DatabaseErrorFailsClosed(t *testing.T) {
	var modelCalls atomic.Int64
	model := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		modelCalls.Add(1)
		_, _ = io.WriteString(w, `{"choices":[{"message":{"content":"x"},"finish_reason":"stop"}]}`)
	}))
	t.Cleanup(model.Close)

	for name, mk := range map[string]func() error{
		"обычная ошибка": func() error { return errors.New("секретный-текст-ошибки-базы") },
		"ошибка Postgres": func() error {
			return &pgconn.PgError{Code: "57014", Message: "секретный-текст-ошибки-базы"}
		},
	} {
		t.Run(name, func(t *testing.T) {
			db := testutil.NewDB(t)
			client, token := seedDemo(t, db)
			testutil.SetPaidUntil(t, db, client.ID, date("2026-12-31")) // подписка активна: закрывает именно сбой
			db, logs := captureLogs(t, db)
			failSubscriptionRead(t, db, mk)
			r := subRouter(db, newClock(noon).now, func(c *config.Config) {
				c.LLM = config.LLMConfig{Provider: config.ProviderOpenAICompat, APIKey: "k", BaseURL: model.URL + "/v1", Model: "m", AuthScheme: "Bearer", Timeout: time.Second}
			})
			modelCalls.Store(0)

			for _, route := range protectedRoutes {
				w := call(t, r, route.method, route.path, route.body, token)
				if w.Code != http.StatusServiceUnavailable || strings.TrimSpace(w.Body.String()) != unavailableBody {
					t.Errorf("%s: статус %d, тело %q; ожидалось 503 %s", route.name, w.Code, w.Body.String(), unavailableBody)
				}
				if got := w.Header().Get("Cache-Control"); got != "no-store" {
					t.Errorf("%s: Cache-Control %q", route.name, got)
				}
				if got := w.Header().Get("Pragma"); got != "no-cache" {
					t.Errorf("%s: Pragma %q, ожидалось no-cache", route.name, got)
				}
			}
			if modelCalls.Load() != 0 {
				t.Errorf("при сбое чтения подписки модель вызвана %d раз", modelCalls.Load())
			}
			assertNoSecrets(t, logs.String(), map[string]string{"текст ошибки базы": "секретный-текст-ошибки-базы"})
			if !strings.Contains(logs.String(), "доступ закрыт") {
				t.Errorf("в журнале нет записи о закрытом доступе:\n%s", logs.String())
			}
			if name == "ошибка Postgres" && !strings.Contains(logs.String(), "SQLSTATE 57014") {
				t.Errorf("в журнале нет SQLSTATE:\n%s", logs.String())
			}
		})
	}
}

// Закрытые запросы не попадают в лимит ассистента (ни как успех, ни как расход): после 40 отказов подряд лимит
// (30 в час) не сработал, а после оплаты квота цела.
func TestSubscription_BlockedRequestsDoNotSpendTheQuota(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)
	testutil.SetPaidUntil(t, db, client.ID, date("2026-11-09"))

	for i := 0; i < 40; i++ {
		for _, route := range []struct{ method, path, body string }{
			{http.MethodGet, insightURL, ""},
			{http.MethodPost, askURL, `{"report":"balance"}`},
		} {
			if w := call(t, r, route.method, route.path, route.body, token); w.Code != http.StatusForbidden {
				t.Fatalf("запрос %d к %s: статус %d, ожидался 403 (не 429)", i+1, route.path, w.Code)
			}
		}
	}
	testutil.SetPaidUntil(t, db, client.ID, date("2026-12-31"))
	for i := 0; i < 30; i++ {
		if w := call(t, r, http.MethodGet, insightURL, "", token); w.Code != http.StatusOK {
			t.Fatalf("после оплаты запрос %d к daily-insight: %d (квота должна быть цела: 30 запросов)", i+1, w.Code)
		}
		if w := call(t, r, http.MethodPost, askURL, `{"report":"balance"}`, token); w.Code != http.StatusOK {
			t.Fatalf("после оплаты запрос %d к ask: %d", i+1, w.Code)
		}
	}
	// 31-й запрос ограничен лимитом: сам лимит на месте
	if w := call(t, r, http.MethodGet, insightURL, "", token); w.Code != http.StatusTooManyRequests {
		t.Errorf("31-й запрос: %d, ожидался 429", w.Code)
	}
}

// При неактивной подписке модель не вызывается ни в daily-insight, ни в ask; при активной вызывается (контроль, чтобы
// тест не проходил вхолостую).
func TestSubscription_ModelIsNotCalledWhenInactive(t *testing.T) {
	var modelCalls atomic.Int64
	model := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		modelCalls.Add(1)
		_, _ = io.WriteString(w, `{"choices":[{"message":{"content":"{counterparty} давно не платит: {days}, {amount}."},"finish_reason":"stop"}]}`)
	}))
	t.Cleanup(model.Close)

	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	// У каждого роутера свой кэш формулировок (Narrator): на кэшированном ответе вызов модели не виден, поэтому
	// каждая проверка идёт на свежем роутере.
	fresh := func() *gin.Engine {
		return subRouter(db, newClock(noon).now, func(c *config.Config) {
			c.LLM = config.LLMConfig{Provider: config.ProviderOpenAICompat, APIKey: "k", BaseURL: model.URL + "/v1", Model: "m", AuthScheme: "Bearer", Timeout: 2 * time.Second}
		})
	}
	askBody := `{"report":"receivables"}`

	testutil.SetPaidUntil(t, db, client.ID, date("2026-12-31"))
	active := fresh()
	grantCloudConsent(t, active, token)
	if w := call(t, active, http.MethodGet, insightURL, "", token); w.Code != http.StatusOK {
		t.Fatalf("daily-insight при активной подписке: %d", w.Code)
	}
	if modelCalls.Load() == 0 {
		t.Fatal("контроль: при активной подписке daily-insight не обратился к модели")
	}
	modelCalls.Store(0)
	if w := call(t, fresh(), http.MethodPost, askURL, askBody, token); w.Code != http.StatusOK {
		t.Fatalf("ask при активной подписке: %d", w.Code)
	}
	if modelCalls.Load() == 0 {
		t.Fatal("контроль: при активной подписке ask не обратился к модели")
	}

	for _, paid := range []*subscription.Date{date("2026-11-09"), nil} {
		testutil.SetPaidUntil(t, db, client.ID, paid)
		modelCalls.Store(0)
		r := fresh()
		for i := 0; i < 3; i++ {
			if w := call(t, r, http.MethodGet, insightURL, "", token); w.Code != http.StatusForbidden {
				t.Errorf("daily-insight: %d", w.Code)
			}
			if w := call(t, r, http.MethodPost, askURL, askBody, token); w.Code != http.StatusForbidden {
				t.Errorf("ask: %d", w.Code)
			}
		}
		if modelCalls.Load() != 0 {
			t.Errorf("paid=%v: модель вызвана %d раз при неактивной подписке", paid, modelCalls.Load())
		}
	}
}

func meJSON(t *testing.T, r http.Handler, token string) map[string]any {
	t.Helper()
	w := call(t, r, http.MethodGet, "/v1/me", "", token)
	if w.Code != http.StatusOK {
		t.Fatalf("/me: %d, тело %s", w.Code, w.Body.String())
	}
	var got map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	return got
}

func keysOf(m map[string]any) []string {
	var keys []string
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

// /me отдаёт ровно описанные поля: name, industry, subscription {status, paid_until}, payment (только заданные поля), settings (срок оплаты).
func TestMe_SubscriptionAndPaymentFields(t *testing.T) {
	db := testutil.NewDB(t)
	client := testutil.CreateClient(t, db, "ООО Ромашка", "Розничная торговля")
	token := testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), false)
	full := config.PaymentConfig{SBPPhone: "+7 900 000-00-00", AmountRub: 15000, SupportContact: "@support_example"}
	withPayment := func(p config.PaymentConfig) *gin.Engine {
		return subRouter(db, newClock(noon).now, func(c *config.Config) { c.Payment = p })
	}

	t.Run("active, все реквизиты", func(t *testing.T) {
		testutil.SetPaidUntil(t, db, client.ID, date("2026-12-05"))
		got := meJSON(t, withPayment(full), token)
		if k := strings.Join(keysOf(got), ","); k != "industry,name,payment,settings,subscription,tax_profile" {
			t.Errorf("поля /me: %s", k)
		}
		if got["name"] != "ООО Ромашка" || got["industry"] != "Розничная торговля" {
			t.Errorf("name/industry изменились: %v", got)
		}
		sub := got["subscription"].(map[string]any)
		if k := strings.Join(keysOf(sub), ","); k != "paid_until,status" || sub["status"] != "active" || sub["paid_until"] != "2026-12-05" {
			t.Errorf("subscription: %v", sub)
		}
		pay := got["payment"].(map[string]any)
		if k := strings.Join(keysOf(pay), ","); k != "amount_rub,sbp_phone,support_contact" ||
			pay["sbp_phone"] != "+7 900 000-00-00" || pay["amount_rub"] != float64(15000) || pay["support_contact"] != "@support_example" {
			t.Errorf("payment: %v", pay)
		}
	})
	t.Run("expired, реквизиты частично", func(t *testing.T) {
		testutil.SetPaidUntil(t, db, client.ID, date("2026-11-09"))
		got := meJSON(t, withPayment(config.PaymentConfig{SBPPhone: "+7 900 000-00-00"}), token)
		sub := got["subscription"].(map[string]any)
		if sub["status"] != "expired" || sub["paid_until"] != "2026-11-09" {
			t.Errorf("subscription: %v", sub)
		}
		if pay := got["payment"].(map[string]any); strings.Join(keysOf(pay), ",") != "sbp_phone" {
			t.Errorf("payment: только заданные поля, получено %v", pay)
		}
	})
	t.Run("статус считается по поданным часам, не по часам хоста", func(t *testing.T) {
		// Часы далеко в прошлом: «оплачено до» этого дня по ним активно, по настоящим часам хоста истекло.
		past := newClock(time.Date(2020, 6, 15, 9, 0, 0, 0, time.UTC))
		r := subRouter(db, past.now, nil)
		testutil.SetPaidUntil(t, db, client.ID, date("2020-06-15"))
		if sub := meJSON(t, r, token)["subscription"].(map[string]any); sub["status"] != "active" {
			t.Errorf("в день окончания по поданным часам статус active, получено %v", sub)
		}
		testutil.SetPaidUntil(t, db, client.ID, date("2020-06-14"))
		if sub := meJSON(t, r, token)["subscription"].(map[string]any); sub["status"] != "expired" {
			t.Errorf("на следующий день статус expired, получено %v", sub)
		}
	})
	t.Run("none, реквизитов нет", func(t *testing.T) {
		testutil.SetPaidUntil(t, db, client.ID, nil)
		got := meJSON(t, withPayment(config.PaymentConfig{}), token)
		sub := got["subscription"].(map[string]any)
		if v, present := sub["paid_until"]; !present || v != nil || sub["status"] != "none" {
			t.Errorf("paid_until должен быть null при none: %v", sub)
		}
		if pay, ok := got["payment"].(map[string]any); !ok || len(pay) != 0 {
			t.Errorf("payment должен быть пустым объектом: %v", got["payment"])
		}
	})
}

// Реквизиты оплаты не попадают в журнал (ни приложения, ни Gin, ни GORM) и не утекают в ответы закрытых маршрутов.
func TestSubscription_PaymentDetailsAreNotLogged(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	db, logs := captureLogs(t, db)
	pay := config.PaymentConfig{SBPPhone: "+7 987 654-32-10", AmountRub: 987654, SupportContact: "@sentinel_support"}
	r := subRouter(db, newClock(noon).now, func(c *config.Config) { c.Payment = pay })

	var bodies strings.Builder
	for _, paid := range []*subscription.Date{date("2026-12-31"), date("2026-11-09"), nil} {
		testutil.SetPaidUntil(t, db, client.ID, paid)
		for _, route := range protectedRoutes {
			bodies.WriteString(call(t, r, route.method, route.path, route.body, token).Body.String())
		}
		_ = call(t, r, http.MethodGet, "/v1/me", "", token)
	}
	secrets := map[string]string{"номер СБП": "987-654-32-10", "номер СБП без знаков": "9876543210", "сумма": "987654", "контакт поддержки": "sentinel_support"}
	assertNoSecrets(t, logs.String(), secrets)
	if !strings.Contains(logs.String(), "/v1/me") {
		t.Fatalf("контроль: журнал не захвачен:\n%s", logs.String())
	}
	// ответы отчётов и ассистента реквизитов не содержат (они только в /me)
	assertNoSecrets(t, bodies.String(), secrets)
}
