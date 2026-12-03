package router_test

import (
	"net/http"
	"net/url"
	"strings"
	"testing"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/config"
	"assistant-backend/internal/control"
	"assistant-backend/internal/models"
	"assistant-backend/internal/subscription"
	"assistant-backend/internal/testutil"
)

// «Контроль учёта»: пять маршрутов за токеном и подпиской, строгий разбор записи статуса, изоляция клиентов.

const (
	controlFindings = "/v1/control/findings"
	controlStatus   = "/v1/control/status"
)

// controlClient создаёт клиента с одной находкой «дубли проводок» (сведение загрузчика) и снимком остатка на 30 сентября 2026.
func controlClient(t *testing.T, db *gorm.DB, name string) (string, string) {
	t.Helper()
	c := testutil.CreateClient(t, db, name, "")
	token := testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
	if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC), BalanceKopecks: 100}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.DataFact{ClientID: c.ID, Key: models.FactDuplicateEntries, Count: 2, AmountKopecks: 5000}).Error; err != nil {
		t.Fatal(err)
	}
	return c.ID.String(), token
}

const dupKey = "duplicate_entries|ledger|2026-09"

func findingURL(key string) string { return "/v1/control/finding?key=" + url.QueryEscape(key) }

func TestControl_RequireTokenAndSubscription(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)
	routes := []struct{ method, path, body string }{
		{http.MethodGet, controlFindings, ""},
		{http.MethodGet, findingURL(dupKey), ""},
		{http.MethodPost, controlStatus, `{"key":"` + dupKey + `","status":"checked"}`},
		{http.MethodGet, "/v1/control/quality", ""},
		{http.MethodGet, "/v1/control/summary", ""},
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
}

func TestControl_DemoClientAndShapes(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := newRouter(db)
	l := mustOK(t, get(t, r, controlFindings, token), "findings")
	counts := l["counts"].(map[string]any)
	list := l["findings"].([]any)
	if l["as_of"] == nil || l["resolved_count"] == nil {
		t.Fatalf("ответ: %v", l)
	}
	want, err := (&control.Service{DB: db}).Findings(t.Context(), client.ID, false)
	if err != nil {
		t.Fatal(err)
	}
	if len(list) != len(want.Findings) || int(num(t, counts, "important")) != want.Counts.Important {
		t.Errorf("список %d, ожидалось %d", len(list), len(want.Findings))
	}
	for _, it := range list {
		m := it.(map[string]any)
		if m["facts"] != nil || m["chart"] != nil {
			t.Errorf("в списке факты и график не нужны: %v", m)
		}
		full := mustOK(t, get(t, r, findingURL(m["key"].(string)), token), "finding")
		if len(full["facts"].([]any)) == 0 || full["question"] == "" || !strings.HasSuffix(full["question"].(string), "?") {
			t.Errorf("находка целиком: %v", full)
		}
	}
	q := mustOK(t, get(t, r, "/v1/control/quality", token), "quality")
	if len(q["coverage"].([]any)) == 0 || q["period"] == nil {
		t.Errorf("качество данных: %v", q)
	}
	s := mustOK(t, get(t, r, "/v1/control/summary", token), "summary")
	if int(num(t, s, "important_count")) != want.Counts.Important {
		t.Errorf("сводка: %v", s)
	}
}

func TestControl_InvalidParameters(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := controlClient(t, db, "Параметры")
	r := newRouter(db)
	for target, code := range map[string]string{
		controlFindings + "?include=all":                     "invalid_include",
		"/v1/control/finding":                                "invalid_key",
		"/v1/control/finding?key=" + strings.Repeat("я", 90): "invalid_key",
	} {
		w := get(t, r, target, token)
		if w.Code != http.StatusBadRequest || decode(t, w.Body.String())["error"] != code {
			t.Errorf("%s: %d %s", target, w.Code, w.Body.String())
		}
	}
	if w := get(t, r, findingURL("нет|такого|ключа"), token); w.Code != http.StatusNotFound || decode(t, w.Body.String())["error"] != "not_found" {
		t.Errorf("неизвестный ключ: %d %s", w.Code, w.Body.String())
	}
}

func TestControl_StatusFlowValidationAndIsolation(t *testing.T) {
	db := testutil.NewDB(t)
	_, tokenA := controlClient(t, db, "Клиент А")
	_, tokenB := controlClient(t, db, "Клиент Б")
	r := newRouter(db)

	for _, c := range []struct {
		body, code string
		status     int
	}{
		{`{"key":"` + dupKey + `","status":"checked","extra":1}`, "invalid_request", 400},
		{`{"key":"` + dupKey + `","status":"checked"} {}`, "invalid_request", 400},
		{`oops`, "invalid_request", 400},
		{`{"key":"","status":"checked"}`, "invalid_request", 400},
		{`{"key":"` + dupKey + `","status":"deleted"}`, "invalid_status", 400},
		{`{"key":"` + dupKey + `","status":""}`, "invalid_status", 400},
		{`{"key":"нет|такого|ключа","status":"checked"}`, "not_found", 404},
	} {
		w := post(r, controlStatus, tokenA, c.body)
		if w.Code != c.status || decode(t, w.Body.String())["error"] != c.code {
			t.Errorf("%.50s: %d %s, ожидался %d %s", c.body, w.Code, w.Body.String(), c.status, c.code)
		}
	}
	var n int64
	db.Model(&models.FindingState{}).Count(&n)
	if n != 0 {
		t.Fatalf("после отказов записано %d статусов", n)
	}

	before := mustBody(t, r, controlFindings, tokenB)
	// у клиента Б та же находка (тот же ключ) скрыта: решение А её не трогает и «вернуть» у А её не возвращает
	if w := post(r, controlStatus, tokenB, `{"key":"`+dupKey+`","status":"hidden"}`); w.Code != http.StatusOK {
		t.Fatalf("клиент Б: %d %s", w.Code, w.Body.String())
	}
	before = mustBody(t, r, controlFindings+"?include=resolved", tokenB)
	for _, st := range []string{"checked", "checked", "hidden"} { // повтор и смена статуса
		w := post(r, controlStatus, tokenA, `{"key":"`+dupKey+`","status":"`+st+`"}`)
		if w.Code != http.StatusOK || decode(t, w.Body.String())["status"] != st || w.Header().Get("Cache-Control") != "no-store" {
			t.Fatalf("статус %s: %d %s", st, w.Code, w.Body.String())
		}
	}
	l := mustOK(t, get(t, r, controlFindings+"?include=resolved", tokenA), "findings")
	if len(l["findings"].([]any)) != 0 || num(t, l, "resolved_count") != 1 || len(l["resolved"].([]any)) != 1 || l["resolved"].([]any)[0].(map[string]any)["status"] != "hidden" {
		t.Errorf("после смены статуса на «скрыто»: %v", l)
	}
	if got := mustBody(t, r, controlFindings+"?include=resolved", tokenB); got != before {
		t.Errorf("статус клиента А изменил список клиента Б")
	}
	db.Model(&models.FindingState{}).Count(&n)
	if n != 2 {
		t.Errorf("строк статусов %d, ожидалось две (по одной у каждого клиента, повтор заменяет)", n)
	}
	// возврат в список
	if w := post(r, controlStatus, tokenA, `{"key":"`+dupKey+`","status":"open"}`); w.Code != http.StatusOK {
		t.Fatalf("open: %d %s", w.Code, w.Body.String())
	}
	l = mustOK(t, get(t, r, controlFindings, tokenA), "findings")
	if len(l["findings"].([]any)) != 1 || num(t, l, "resolved_count") != 0 {
		t.Errorf("после возврата: %v", l)
	}
	db.Model(&models.FindingState{}).Count(&n)
	if n != 1 {
		t.Errorf("после возврата у клиента А осталась строка Б: статусов %d, ожидался 1", n)
	}
	if got := mustBody(t, r, controlFindings+"?include=resolved", tokenB); got != before {
		t.Errorf("возврат у клиента А вернул находку клиента Б")
	}
}

// Порог мелких долгов приходит из настройки: список находок и запись статуса считают по одним и тем же ключам.
func TestControl_MinDebtFromConfigGroupsSmallDebtsAndStatusUsesTheSameKeys(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Порог", "")
	token := testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
	asOf := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)
	db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: asOf, BalanceKopecks: 1})
	due := asOf.AddDate(0, 0, -300)
	db.Create(&models.Receivable{ClientID: c.ID, CounterpartyName: "Покупатель 001", AmountKopecks: 500_00, DueDate: &due})
	db.Create(&models.Receivable{ClientID: c.ID, CounterpartyName: "Покупатель 002", AmountKopecks: 5_000_00, DueDate: &due})
	r := subRouter(db, newClock(time.Date(2026, 10, 1, 9, 0, 0, 0, time.UTC)).now, func(cfg *config.Config) { cfg.Control = config.ControlConfig{MinDebtKopecks: 1000_00} })
	l := mustOK(t, get(t, r, controlFindings, token), "findings")
	keys := map[string]bool{}
	for _, it := range l["findings"].([]any) {
		keys[it.(map[string]any)["key"].(string)] = true
	}
	if !keys["old_receivable|small|"] || !keys["old_receivable|Покупатель 002|"] || keys["old_receivable|Покупатель 001|"] {
		t.Fatalf("ключи находок: %v", keys)
	}
	if w := post(r, controlStatus, token, `{"key":"old_receivable|small|","status":"hidden"}`); w.Code != http.StatusOK {
		t.Errorf("группа мелких: %d %s", w.Code, w.Body.String())
	}
	if w := post(r, controlStatus, token, `{"key":"old_receivable|Покупатель 001|","status":"hidden"}`); w.Code != http.StatusNotFound {
		t.Errorf("отдельной находки на мелкий долг при пороге нет: %d %s", w.Code, w.Body.String())
	}
}
