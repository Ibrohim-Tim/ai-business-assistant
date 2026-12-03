package router_test

import (
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/subscription"
	"assistant-backend/internal/testutil"
)

// Экраны «Расходы» и запись категории платежа: четыре маршрута за токеном и подпиской, строгий разбор тела, изоляция клиентов.

const decisionURL = "/v1/expenses/category"

func screenClient(t *testing.T, db *gorm.DB, name string) (uuid.UUID, string) {
	t.Helper()
	c := testutil.CreateClient(t, db, name, "")
	token := testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
	snap := models.BalanceSnapshot{ClientID: c.ID, Date: time.Date(2026, 9, 15, 0, 0, 0, 0, time.UTC), BalanceKopecks: 100}
	if err := db.Create(&snap).Error; err != nil {
		t.Fatal(err)
	}
	return c.ID, token
}

func addPay(t *testing.T, db *gorm.DB, id uuid.UUID, category string, kop int64, day int, cp, key string) {
	t.Helper()
	e := models.Expense{ClientID: id, Category: category, AmountKopecks: kop, Date: time.Date(2026, 9, day, 0, 0, 0, 0, time.UTC), Counterparty: cp, DocKind: "Списание с расчетного счета", ExternalKey: key}
	if err := db.Create(&e).Error; err != nil {
		t.Fatal(err)
	}
}

func decode(t *testing.T, body string) map[string]any {
	t.Helper()
	var m map[string]any
	if err := json.Unmarshal([]byte(body), &m); err != nil {
		t.Fatalf("тело %q: %v", body, err)
	}
	return m
}

func TestExpenseScreens_RequireTokenAndSubscription(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)
	routes := []struct{ method, path, body string }{
		{http.MethodGet, "/v1/reports/expenses/overview", ""},
		{http.MethodGet, "/v1/reports/expenses/category?name=" + url.QueryEscape("Аренда"), ""},
		{http.MethodGet, "/v1/reports/expenses/review", ""},
		{http.MethodPost, decisionURL, `{"key":"k","category":"c"}`},
	}
	for _, rt := range routes {
		if w := call(t, r, rt.method, rt.path, rt.body, ""); w.Code != http.StatusUnauthorized {
			t.Errorf("%s %s без токена: %d", rt.method, rt.path, w.Code)
		}
	}
	for name, paid := range map[string]*subscription.Date{"вчера": date("2026-11-09"), "нет": nil} {
		testutil.SetPaidUntil(t, db, client.ID, paid)
		for _, rt := range routes {
			w := call(t, r, rt.method, rt.path, rt.body, token)
			if w.Code != http.StatusForbidden || strings.TrimSpace(w.Body.String()) != inactiveBody {
				t.Errorf("подписка %s, %s %s: %d %s", name, rt.method, rt.path, w.Code, w.Body.String())
			}
		}
	}
	var n int64
	db.Model(&models.ExpenseFix{}).Count(&n)
	if n != 0 {
		t.Errorf("запись при закрытой подписке: %d исправлений", n)
	}
}

func TestExpenseScreens_DemoOverviewMatchesTheExpensesReport(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)
	rep := mustOK(t, get(t, r, reportPath("expenses"), token), "expenses")
	ov := mustOK(t, get(t, r, "/v1/reports/expenses/overview", token), "overview")
	if num(t, ov, "total_kopecks") != num(t, rep, "total_kopecks") {
		t.Errorf("итог обзора %v, отчёта «расходы» %v", ov["total_kopecks"], rep["total_kopecks"])
	}
	cats := ov["categories"].([]any)
	if len(cats) == 0 || len(cats) > 6 {
		t.Fatalf("статей %d", len(cats))
	}
	top := cats[0].(map[string]any)
	repCats := rep["categories"].([]any)
	if top["name"] != repCats[0].(map[string]any)["category"] || num(t, top, "amount_kopecks") != num(t, repCats[0].(map[string]any), "amount_kopecks") {
		t.Errorf("первая статья обзора %v, отчёта %v", top, repCats[0])
	}
	shares := int64(0)
	for _, c := range cats {
		shares += num(t, c.(map[string]any), "share_bps")
	}
	if o, ok := ov["other"].(map[string]any); ok {
		shares += num(t, o, "share_bps")
	}
	if shares != 10_000 {
		t.Errorf("доли дают %d", shares)
	}
	if ov["uncategorized"] != nil {
		t.Errorf("у демо нет расходов без категории: %v", ov["uncategorized"])
	}
	cat := mustOK(t, get(t, r, "/v1/reports/expenses/category?name="+url.QueryEscape(top["name"].(string)), token), "category")
	if num(t, cat, "total_kopecks") != num(t, top, "amount_kopecks") || len(cat["months"].([]any)) != 12 {
		t.Errorf("статья: %v", cat["total_kopecks"])
	}
	rev := mustOK(t, get(t, r, "/v1/reports/expenses/review", token), "review")
	if num(t, rev, "total_count") != 0 || len(rev["items"].([]any)) != 0 || len(rev["categories"].([]any)) == 0 {
		t.Errorf("проверка у демо: %v", rev)
	}
}

func TestExpenseScreens_InvalidParametersAreCodedBadRequests(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)
	for target, code := range map[string]string{
		"/v1/reports/expenses/overview?range=decade":         "invalid_range",
		"/v1/reports/expenses/overview?period=garbage":       "invalid_period",
		"/v1/reports/expenses/overview?range=year&period=26": "invalid_period",
		"/v1/reports/expenses/category":                      "invalid_category",
		"/v1/reports/expenses/category?name=x&by=weird":      "invalid_by",
		"/v1/reports/expenses/category?name=x&range=week":    "invalid_range",
		"/v1/reports/expenses/review?limit=101":              "invalid_page",
		"/v1/reports/expenses/review?offset=-1":              "invalid_page",
		"/v1/reports/expenses/review?limit=abc":              "invalid_page",
	} {
		w := get(t, r, target, token)
		if w.Code != http.StatusBadRequest || decode(t, w.Body.String())["error"] != code {
			t.Errorf("%s: %d %s, ожидался 400 %s", target, w.Code, w.Body.String(), code)
		}
	}
}

func TestExpenseDecision_FlowValidationAndIsolation(t *testing.T) {
	db := testutil.NewDB(t)
	a, tokenA := screenClient(t, db, "Клиент А")
	b, tokenB := screenClient(t, db, "Клиент Б")
	addPay(t, db, a, "Аренда", 90_000_00, 3, "Поставщик 001", "a-rent")
	addPay(t, db, a, models.ExpenseNeedsReview, 10_000_00, 4, "Поставщик 002", "a-unk")
	addPay(t, db, b, "Аренда", 5_000_00, 3, "Поставщик 001", "b-rent")
	addPay(t, db, b, models.ExpenseNeedsReview, 7_000_00, 4, "Поставщик 002", "same-key")
	addPay(t, db, a, models.ExpenseNeedsReview, 1_000_00, 5, "Поставщик 003", "same-key")
	r := newRouter(db)

	// отказы разбора тела и значений; ничего не записывается
	for _, c := range []struct {
		body, code string
		status     int
	}{
		{`{"key":"a-unk","category":"Аренда","extra":1}`, "invalid_request", 400},
		{`{"key":"a-unk","category":"Аренда"} {"x":1}`, "invalid_request", 400},
		{`not json`, "invalid_request", 400},
		{``, "invalid_request", 400},
		{`{"key":"","category":"Аренда"}`, "invalid_request", 400},
		{`{"key":"a-unk","category":""}`, "invalid_request", 400},
		{`{"key":"a-unk","category":"Выдуманная"}`, "invalid_category", 400},
		{`{"key":"a-unk","category":"Требует проверки"}`, "invalid_category", 400},
		{`{"key":"a-unk","category":"` + strings.Repeat("я", 5000) + `"}`, "invalid_request", 400},
		{`{"key":"b-rent","category":"Аренда"}`, "not_found", 404}, // ключ клиента Б у клиента А
		{`{"key":"нет","category":"Аренда"}`, "not_found", 404},
	} {
		w := post(r, decisionURL, tokenA, c.body)
		if w.Code != c.status || decode(t, w.Body.String())["error"] != c.code {
			t.Errorf("%.60s: %d %s, ожидался %d %s", c.body, w.Code, w.Body.String(), c.status, c.code)
		}
	}
	var n int64
	db.Model(&models.ExpenseFix{}).Count(&n)
	if n != 0 {
		t.Fatalf("после отказов записано %d исправлений", n)
	}

	before := mustBody(t, r, "/v1/reports/expenses/overview", tokenB)
	w := post(r, decisionURL, tokenA, `{"key":"a-unk","category":"Аренда","remember":true}`)
	if w.Code != http.StatusOK || decode(t, w.Body.String())["remembered"] != true {
		t.Fatalf("назначение: %d %s", w.Code, w.Body.String())
	}
	if w.Header().Get("Cache-Control") != "no-store" {
		t.Errorf("Cache-Control %q", w.Header().Get("Cache-Control"))
	}
	ov := mustOK(t, get(t, r, "/v1/reports/expenses/overview?period=2026-09", tokenA), "overview")
	cats := ov["categories"].([]any)
	if len(cats) != 2 {
		t.Fatalf("статьи после решения: %v", cats)
	}
	rent, unk := cats[0].(map[string]any), cats[1].(map[string]any)
	// 90 000 ₽ аренды и 10 000 ₽ по исправлению; платёж Поставщика 003 (1 000 ₽) остался без категории
	if rent["name"] != "Аренда" || num(t, rent, "amount_kopecks") != 100_000_00 || unk["name"] != "Требует проверки" || num(t, unk, "amount_kopecks") != 1_000_00 || num(t, rent, "share_bps")+num(t, unk, "share_bps") != 10_000 {
		t.Errorf("статьи: %v", cats)
	}
	if got := mustBody(t, r, "/v1/reports/expenses/overview", tokenB); got != before {
		t.Errorf("отчёт клиента Б изменился после решения клиента А")
	}
	// у клиента Б тот же ключ платежа «same-key» принадлежит ему самому: решение А по ключу a-unk Б не затрагивает, и наоборот
	if w := post(r, decisionURL, tokenB, `{"key":"same-key","category":"Аренда"}`); w.Code != http.StatusOK {
		t.Fatalf("клиент Б, свой ключ: %d %s", w.Code, w.Body.String())
	}
	// платёж без поставщика: «запомнить» правила не создаёт
	addPay(t, db, b, models.ExpenseNeedsReview, 300_00, 6, "", "b-nocp")
	w = post(r, decisionURL, tokenB, `{"key":"b-nocp","category":"Аренда","remember":true}`)
	if w.Code != http.StatusOK || decode(t, w.Body.String())["remembered"] != false {
		t.Errorf("платёж без поставщика: %d %s", w.Code, w.Body.String())
	}
	var rules int64
	db.Model(&models.ExpenseRule{}).Where("client_id = ?", b).Count(&rules)
	if rules != 0 {
		t.Errorf("правил у клиента Б %d, ожидалось 0", rules)
	}
	var fixes []models.ExpenseFix
	db.Order("external_key").Find(&fixes)
	if len(fixes) != 3 || fixes[0].ClientID != a || fixes[1].ClientID != b {
		t.Errorf("исправления: %+v", fixes)
	}
	// у клиента А платёж с тем же ключом «same-key» остался без категории
	rev := mustOK(t, get(t, r, "/v1/reports/expenses/review", tokenA), "review")
	items := rev["items"].([]any)
	if len(items) != 1 || items[0].(map[string]any)["key"] != "same-key" {
		t.Errorf("проверка клиента А: %v", items)
	}
}
