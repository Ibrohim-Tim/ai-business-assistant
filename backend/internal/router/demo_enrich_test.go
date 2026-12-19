package router_test

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"assistant-backend/internal/demoenrich"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Дополненный демо-клиент по HTTP: «Магазины» и плашка появляются, «Налоги» считаются, ответы без фильтра магазина не меняются ни на байт,
// набор из всех магазинов равен «Все магазины», выручка и расходы по магазинам складываются в итог до копейки.
func TestEnrichedDemoOverHTTP(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)

	companyPaths := []string{
		"/v1/reports/balance",
		"/v1/reports/expenses/overview?range=all",
		"/v1/reports/profit",
		"/v1/charts/series?metric=cashflow&months=6",
		"/v1/charts/series?metric=expenses_by_category",
		"/v1/assistant/highlights",
		"/v1/tax/overview",
		"/v1/tax/usn?period=year",
		"/v1/tax/calendar",
	}
	body := func(path string) string {
		t.Helper()
		w := call(t, r, http.MethodGet, path, "", token)
		if w.Code != 200 {
			t.Fatalf("%s: %d %s", path, w.Code, w.Body.String())
		}
		return w.Body.String()
	}
	before := map[string]string{}
	for _, p := range companyPaths {
		before[p] = body(p)
	}
	var dim struct {
		HasSplit bool  `json:"has_split"`
		Stores   []any `json:"stores"`
	}
	if w := call(t, r, http.MethodGet, "/v1/dimensions", "", token); w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &dim) != nil || dim.HasSplit || len(dim.Stores) != 0 {
		t.Fatalf("до дополнения разбивки быть не должно: %s", w.Body.String())
	}

	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}

	// 1. ответы без фильтра магазина прежние побайтно: разбивка делит настоящие строки и ничего в них не меняет
	for _, p := range companyPaths {
		if got := body(p); got != before[p] {
			t.Errorf("%s: ответ без фильтра изменился после дополнения", p)
		}
	}

	// 2. справочник: четыре магазина, разбивка есть
	var ids []string
	w := call(t, r, http.MethodGet, "/v1/dimensions", "", token)
	var dimAfter struct {
		HasSplit bool `json:"has_split"`
		Stores   []struct {
			ID string `json:"id"`
		} `json:"stores"`
	}
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &dimAfter) != nil || !dimAfter.HasSplit || len(dimAfter.Stores) != 4 {
		t.Fatalf("после дополнения: %d %s", w.Code, w.Body.String())
	}
	for _, s := range dimAfter.Stores {
		ids = append(ids, s.ID)
	}
	all := strings.Join(ids, ",")

	// 3. «все магазины» набором равно «Все магазины»: побайтно, в любом порядке
	reversed := strings.Join([]string{ids[3], ids[2], ids[1], ids[0]}, ",")
	for _, p := range []string{"/v1/reports/expenses/overview?range=all", "/v1/charts/series?metric=cashflow&months=6", "/v1/charts/series?metric=expenses_by_category", "/v1/assistant/highlights"} {
		sep := "?"
		if strings.Contains(p, "?") {
			sep = "&"
		}
		for _, set := range []string{all, reversed} {
			if got := body(p + sep + "store_ids=" + set); got != before[p] {
				t.Errorf("%s: набор из всех магазинов не равен «Все магазины»", p)
			}
		}
	}

	// 4. выручка по магазинам складывается в доходы клиента, расходы магазинов и склада с офисом в расходы клиента, до копейки
	var incomes, expenses int64
	db.Raw("SELECT COALESCE(SUM(amount_kopecks),0) FROM incomes WHERE client_id = ?", client.ID).Scan(&incomes)
	db.Raw("SELECT COALESCE(SUM(amount_kopecks),0) FROM expenses WHERE client_id = ?", client.ID).Scan(&expenses)
	var ov struct {
		Stores []struct {
			RevenueKopecks  int64 `json:"revenue_kopecks"`
			ExpensesKopecks int64 `json:"expenses_kopecks"`
		} `json:"stores"`
		Shared int64 `json:"shared_expenses_kopecks"`
		Total  struct {
			Revenue  int64 `json:"revenue_kopecks"`
			Expenses int64 `json:"expenses_kopecks"`
		} `json:"total"`
	}
	if w := call(t, r, http.MethodGet, "/v1/stores/overview?range=all", "", token); w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &ov) != nil {
		t.Fatalf("обзор магазинов: %d %s", w.Code, w.Body.String())
	}
	var rev, exp int64
	for _, s := range ov.Stores {
		rev += s.RevenueKopecks
		exp += s.ExpensesKopecks
		if s.RevenueKopecks <= 0 || s.ExpensesKopecks <= 0 {
			t.Errorf("у магазина нет продаж или расходов: %+v", s)
		}
	}
	if rev != incomes || ov.Total.Revenue != incomes {
		t.Errorf("выручка по магазинам %d, итог %d, доходы клиента %d", rev, ov.Total.Revenue, incomes)
	}
	if exp+ov.Shared != expenses || ov.Total.Expenses != expenses {
		t.Errorf("расходы магазинов %d + склад и офис %d, итог %d, расходы клиента %d", exp, ov.Shared, ov.Total.Expenses, expenses)
	}
	if len(ov.Stores) != 4 {
		t.Fatalf("в обзоре %d магазинов", len(ov.Stores))
	}

	// 5. по одному магазину выручка и расходы суммируются так же; набор из одного равен прежнему store_id
	var oneRev, oneExp int64
	for _, id := range ids {
		var one struct {
			Total struct {
				Revenue  int64 `json:"revenue_kopecks"`
				Expenses int64 `json:"expenses_kopecks"`
			} `json:"total"`
		}
		if w := call(t, r, http.MethodGet, "/v1/stores/overview?range=all&store_ids="+id, "", token); w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &one) != nil {
			t.Fatalf("магазин %s: %d %s", id, w.Code, w.Body.String())
		}
		oneRev += one.Total.Revenue
		oneExp += one.Total.Expenses
		if body("/v1/reports/expenses/overview?range=all&store_ids="+id) != body("/v1/reports/expenses/overview?range=all&store_id="+id) {
			t.Errorf("store_ids из одного магазина не равен store_id: %s", id)
		}
	}
	if oneRev != incomes || oneExp+ov.Shared != expenses {
		t.Errorf("по одному магазину: выручка %d из %d, расходы %d + общие %d из %d", oneRev, incomes, oneExp, ov.Shared, expenses)
	}

	// 6. налоги считаются: оценка и календарь отвечают, профиль в /v1/me
	var tov struct {
		NextPayment *struct {
			Title string `json:"title"`
		} `json:"next_payment"`
	}
	if err := json.Unmarshal([]byte(body("/v1/tax/overview")), &tov); err != nil || tov.NextPayment == nil || tov.NextPayment.Title == "" {
		t.Errorf("налоги не считаются: %s", body("/v1/tax/overview"))
	}
}

// Старая запись демо без налогового профиля получает его дополнением: до этого «Налоги» отвечают 404 no_tax_profile.
func TestEnrichBringsTaxScreensToAnOldDemo(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	if err := db.Where("client_id = ?", client.ID).Delete(&models.TaxProfile{}).Error; err != nil {
		t.Fatal(err)
	}
	r := subRouter(db, newClock(noon).now, nil)
	w := call(t, r, http.MethodGet, "/v1/tax/overview", "", token)
	if w.Code != 404 || !strings.Contains(w.Body.String(), "no_tax_profile") {
		t.Fatalf("без профиля: %d %s", w.Code, w.Body.String())
	}
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	for _, p := range []string{"/v1/tax/overview", "/v1/tax/usn?period=year", "/v1/tax/calendar"} {
		if w := call(t, r, http.MethodGet, p, "", token); w.Code != 200 {
			t.Errorf("%s после дополнения: %d %s", p, w.Code, w.Body.String())
		}
	}
}
