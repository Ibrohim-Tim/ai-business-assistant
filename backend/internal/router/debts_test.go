package router_test

import (
	"net/http"
	"net/url"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/subscription"
	"assistant-backend/internal/testutil"
)

// «Долги» через весь роутер: разбор параметров, коды ответов, изоляция клиентов, замок подписки, срок клиента и контрагента двигают просрочку.

const debtsURL = "/v1/debts"

func debtDay(daysAgo int) *time.Time {
	t := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC).AddDate(0, 0, -daysAgo)
	return &t
}

// debtsClient — клиент с токеном и снимком остатка на 30 сентября 2026 (as_of долгов).
func debtsClient(t *testing.T, db *gorm.DB, name string) (uuid.UUID, string) {
	t.Helper()
	c := testutil.CreateClient(t, db, name, "")
	token := testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
	if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: *debtDay(0), BalanceKopecks: 1}).Error; err != nil {
		t.Fatal(err)
	}
	return c.ID, token
}

func TestDebts_ListCardAndTerms(t *testing.T) {
	db := testutil.NewDB(t)
	a, tokenA := debtsClient(t, db, "Долги А")
	b, tokenB := debtsClient(t, db, "Долги Б")
	rows := []models.Receivable{
		{ClientID: a, CounterpartyName: "Покупатель 001", AmountKopecks: 500_000_00, DocumentDate: debtDay(40), DueDate: debtDay(26), TermAssumed: true},
		{ClientID: a, CounterpartyName: "Покупатель 002", AmountKopecks: 10_000_00, DocumentDate: debtDay(5), DueDate: debtDay(-9), TermAssumed: true},
		{ClientID: b, CounterpartyName: "Покупатель Б1", AmountKopecks: 777_00, DocumentDate: debtDay(5), DueDate: debtDay(-9), TermAssumed: true},
	}
	if err := db.Create(&rows).Error; err != nil {
		t.Fatal(err)
	}
	r := newRouter(db)

	o := mustOK(t, get(t, r, debtsURL+"?side=customers", tokenA), "debts")
	if num(t, o, "total_kopecks") != 510_000_00 || num(t, o, "counterparty_count") != 2 || num(t, o, "overdue_kopecks") != 500_000_00 {
		t.Fatalf("список клиента А: %v", o)
	}
	items := o["items"].([]any)
	if len(items) != 2 || items[0].(map[string]any)["counterparty"] != "Покупатель 001" {
		t.Fatalf("порядок и состав: %v", items)
	}
	if w := get(t, r, debtsURL+"?side=customers&filter=large&hide_small=1&sort=age&limit=1", tokenA); w.Code != http.StatusOK {
		t.Errorf("сочетание параметров: %d", w.Code)
	}
	for _, q := range []string{"", "?side=x", "?side=customers&sort=bad", "?side=customers&filter=bad", "?side=customers&limit=0x", "?side=customers&limit=101", "?side=customers&hide_small=yes", "?side=customers&offset=-1"} {
		w := get(t, r, debtsURL+q, tokenA)
		if w.Code != http.StatusBadRequest {
			t.Errorf("%q: %d %s, ожидался 400", q, w.Code, w.Body.String())
		}
	}
	// карточка
	cardURL := func(name string) string {
		return debtsURL + "/counterparty?side=customers&name=" + url.QueryEscape(name)
	}
	card := mustOK(t, get(t, r, cardURL("Покупатель 001"), tokenA), "card")
	if card["term_source"] != "client" || num(t, card, "days_overdue") != 26 {
		t.Fatalf("карточка: %v", card)
	}
	if w := get(t, r, cardURL("Покупатель Б1"), tokenA); w.Code != http.StatusNotFound {
		t.Errorf("карточка чужого контрагента: %d", w.Code)
	}
	if w := get(t, r, debtsURL+"/counterparty?side=customers", tokenA); w.Code != http.StatusBadRequest {
		t.Errorf("без имени: %d", w.Code)
	}
	// срок контрагента двигает просрочку, старые отчёты согласованы
	w := call(t, r, http.MethodPut, debtsURL+"/term", `{"side":"customers","counterparty":"Покупатель 001","days":60}`, tokenA)
	card = decode(t, w.Body.String())
	if w.Code != http.StatusOK || card["term_source"] != "counterparty" || num(t, card, "term_days") != 60 || num(t, card, "days_overdue") != 0 {
		t.Fatalf("PUT срока: %d %v", w.Code, card)
	}
	o = mustOK(t, get(t, r, debtsURL+"?side=customers", tokenA), "debts")
	if num(t, o, "overdue_kopecks") != 0 {
		t.Errorf("срок 60 дней: просрочки нет, получено %v", o["overdue_kopecks"])
	}
	rep := mustOK(t, get(t, r, "/v1/reports/receivables", tokenA), "receivables")
	if num(t, rep, "overdue_kopecks") != 0 {
		t.Errorf("отчёт «дебиторка» не увидел срок контрагента: %v", rep["overdue_kopecks"])
	}
	// сброс
	w = call(t, r, http.MethodDelete, debtsURL+"/term?side=customers&name="+url.QueryEscape("Покупатель 001"), "", tokenA)
	card = decode(t, w.Body.String())
	if w.Code != http.StatusOK || card["term_source"] != "client" || num(t, card, "days_overdue") != 26 {
		t.Fatalf("DELETE срока: %d %v", w.Code, card)
	}
	// ошибки записи
	for _, c := range []struct {
		body, code string
		status     int
	}{
		{`{"side":"customers","counterparty":"Покупатель 001","days":366}`, "invalid_term", 400},
		{`{"side":"customers","counterparty":"Покупатель 001","days":-1}`, "invalid_term", 400},
		{`{"side":"customers","counterparty":"Покупатель 001"}`, "invalid_request", 400},
		{`{"side":"x","counterparty":"Покупатель 001","days":5}`, "invalid_request", 400},
		{`{"side":"customers","counterparty":"","days":5}`, "invalid_request", 400},
		{`{"side":"customers","counterparty":"Покупатель 001","days":5,"extra":1}`, "invalid_request", 400},
		{`{"side":"customers","counterparty":"Покупатель Б1","days":5}`, "not_found", 404},
		{``, "invalid_request", 400},
	} {
		w := call(t, r, http.MethodPut, debtsURL+"/term", c.body, tokenA)
		if w.Code != c.status || decode(t, w.Body.String())["error"] != c.code {
			t.Errorf("%.60s: %d %s, ожидался %d %s", c.body, w.Code, w.Body.String(), c.status, c.code)
		}
	}
	// клиент Б не затронут сроком клиента А
	ob := mustOK(t, get(t, r, debtsURL+"?side=customers", tokenB), "debts")
	if num(t, ob, "total_kopecks") != 777_00 || num(t, ob, "overdue_kopecks") != 0 {
		t.Errorf("клиент Б: %v", ob)
	}
}

func TestDebts_ClientTermFromSettingsMovesOverdue(t *testing.T) {
	db := testutil.NewDB(t)
	c, token := debtsClient(t, db, "Долги настройка")
	if err := db.Create(&models.Payable{ClientID: c, CounterpartyName: "Поставщик 001", AmountKopecks: 1000_00, DocumentDate: debtDay(20), DueDate: debtDay(6), TermAssumed: true}).Error; err != nil {
		t.Fatal(err)
	}
	r := newRouter(db)
	list := func() map[string]any {
		return mustOK(t, get(t, r, debtsURL+"?side=suppliers", token), "debts")
	}
	if num(t, list(), "overdue_kopecks") != 1000_00 {
		t.Fatal("срок 14 дней: документ 20 дней назад просрочен")
	}
	w := patch(t, r, settingsURL, `{"payment_term_suppliers_days":30}`, token)
	if w.Code != http.StatusOK {
		t.Fatalf("PATCH: %d %s", w.Code, w.Body.String())
	}
	if num(t, list(), "overdue_kopecks") != 0 {
		t.Error("срок 30 дней: просрочки нет")
	}
	// срок покупателей на долги поставщиков не влияет
	patch(t, r, settingsURL, `{"payment_term_customers_days":0}`, token)
	if num(t, list(), "overdue_kopecks") != 0 {
		t.Error("срок покупателей изменил кредиторку")
	}
	rep := mustOK(t, get(t, r, "/v1/reports/payables", token), "payables")
	if num(t, rep, "overdue_kopecks") != 0 {
		t.Errorf("отчёт «кредиторка»: %v", rep["overdue_kopecks"])
	}
}

func TestDebts_RequireTokenAndSubscription(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)
	routes := []struct{ method, path, body string }{
		{http.MethodGet, debtsURL + "?side=customers", ""},
		{http.MethodGet, debtsURL + "/counterparty?side=customers&name=x", ""},
		{http.MethodPut, debtsURL + "/term", `{"side":"customers","counterparty":"x","days":5}`},
		{http.MethodDelete, debtsURL + "/term?side=customers&name=x", ""},
	}
	for _, rt := range routes {
		if w := call(t, r, rt.method, rt.path, rt.body, ""); w.Code != http.StatusUnauthorized {
			t.Errorf("%s %s без токена: %d", rt.method, rt.path, w.Code)
		}
	}
	for name, paid := range map[string]*subscription.Date{"вчера": date("2026-11-09"), "нет": nil} {
		testutil.SetPaidUntil(t, db, client.ID, paid)
		for _, rt := range routes {
			if w := call(t, r, rt.method, rt.path, rt.body, token); w.Code != http.StatusForbidden {
				t.Errorf("подписка %s, %s %s: %d", name, rt.method, rt.path, w.Code)
			}
		}
	}
}
