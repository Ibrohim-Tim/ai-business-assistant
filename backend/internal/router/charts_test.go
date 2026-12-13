package router_test

import (
	"log"
	"net/http"
	"net/url"
	"sort"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/subscription"
	"assistant-backend/internal/testutil"
)

// GET /v1/charts/series: тот же замок (RequireAuth, затем RequireSubscription), no-store и ошибки, что у отчётов. Подписка
// проверяется для всех метрик в subscription_test.go (protectedRoutes); здесь — маршрут, параметры, ответы на демо-данных.

var chartMetrics = []string{"balance", "cashflow", "expenses_by_category", "receivables_aging", "payments_30d", "receivables_debtors"}

func chartPath(metric string, query ...string) string {
	q := url.Values{}
	if metric != "" {
		q.Set("metric", metric)
	}
	for i := 0; i+1 < len(query); i += 2 {
		q.Set(query[i], query[i+1])
	}
	if len(q) == 0 {
		return "/v1/charts/series"
	}
	return "/v1/charts/series?" + q.Encode()
}

// chartTarget — запрос метрики со всем, что ей обязательно нужно: у списка должников это корзина.
func chartTarget(metric string) string {
	if metric == "receivables_debtors" {
		return chartPath(metric, "bucket", "current")
	}
	return chartPath(metric)
}

// Мета-тест: в роутере ровно один маршрут /v1/charts/*, и это GET /v1/charts/series. Новый маршрут графиков без тестов (и
// без замка подписки в protectedRoutes) уронит его.
func TestChartRoutesAreExactlyTheSeries(t *testing.T) {
	r := newRouter(testutil.NewDB(t))
	var got []string
	for _, ri := range r.Routes() {
		if strings.HasPrefix(ri.Path, "/v1/charts") {
			got = append(got, ri.Method+" "+ri.Path)
		}
	}
	sort.Strings(got)
	if len(got) != 1 || got[0] != "GET /v1/charts/series" {
		t.Fatalf("маршруты графиков: %v, ожидался один GET /v1/charts/series", got)
	}
}

func TestChartsRequireAuth(t *testing.T) {
	db := testutil.NewDB(t)
	client := testutil.CreateClient(t, db, "Клиент", "Сфера")
	valid := testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), false)
	expired := testutil.CreateToken(t, db, client.ID, time.Now().Add(-time.Hour), false)
	revoked := testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), true)
	r := newRouter(db)

	cases := []struct{ name, header string }{
		{"нет заголовка", ""},
		{"чужая схема", "Basic " + valid},
		{"неизвестный токен", bearer("no-such-token")},
		{"просроченный токен", bearer(expired)},
		{"отозванный токен", bearer(revoked)},
	}
	// без метрики и с неверной метрикой клиент тоже сначала проверяется: ответ 401, а не 400
	for _, metric := range append([]string{"", "нет-такой"}, chartMetrics...) {
		for _, tc := range cases {
			w := do(r, http.MethodGet, chartTarget(metric), tc.header)
			if w.Code != http.StatusUnauthorized || strings.TrimSpace(w.Body.String()) != unauthorizedBody {
				t.Errorf("%q, %s: статус %d, тело %s; ожидался 401 %s", metric, tc.name, w.Code, w.Body.String(), unauthorizedBody)
			}
		}
	}
}

func TestChartsParameterErrors(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)

	cases := []struct{ name, target, code string }{
		{"нет метрики", chartPath(""), "invalid_metric"},
		{"пустая метрика", chartPath("", "metric", ""), "invalid_metric"},
		{"метрика из ТЗ, которой нет", chartPath("profit"), "invalid_metric"},
		{"регистр метрики", chartPath("Balance"), "invalid_metric"},
		{"пробел в метрике", chartPath("balance "), "invalid_metric"},
		{"months=0", chartPath("balance", "months", "0"), "invalid_months"},
		{"months=25", chartPath("cashflow", "months", "25"), "invalid_months"},
		{"months=1000", chartPath("balance", "months", "1000"), "invalid_months"},
		{"months=abc", chartPath("balance", "months", "abc"), "invalid_months"},
		{"months=-1", chartPath("balance", "months", "-1"), "invalid_months"},
		{"months=+5", chartPath("balance", "months", "+5"), "invalid_months"},
		{"months=1.5", chartPath("balance", "months", "1.5"), "invalid_months"},
		{"months=пробел", chartPath("balance", "months", " 5"), "invalid_months"},
		{"top=0", chartPath("expenses_by_category", "top", "0"), "invalid_top"},
		{"top=11", chartPath("expenses_by_category", "top", "11"), "invalid_top"},
		{"top=x", chartPath("expenses_by_category", "top", "x"), "invalid_top"},
		{"period=bad", chartPath("balance", "period", "bad"), "invalid_period"},
		{"period=2026-13", chartPath("cashflow", "period", "2026-13"), "invalid_period"},
		{"period позже as_of", chartPath("balance", "period", "2026-10"), "invalid_period"},
		{"period у расходов", chartPath("expenses_by_category", "period", "next_month"), "invalid_period"},
		// параметры, которых метрика не использует, проверяются на синтаксис, если заданы
		{"months у дебиторки", chartPath("receivables_aging", "months", "abc"), "invalid_months"},
		{"top=x у платежей", chartPath("payments_30d", "top", "x"), "invalid_top"},
		{"period у платежей", chartPath("payments_30d", "period", "bad"), "invalid_period"},
		// корзина списка должников
		{"список без корзины", chartPath("receivables_debtors"), "invalid_bucket"},
		{"пустая корзина", chartPath("receivables_debtors", "bucket", ""), "invalid_bucket"},
		{"корзина не из списка", chartPath("receivables_debtors", "bucket", "overdue"), "invalid_bucket"},
		{"корзина в другом регистре", chartPath("receivables_debtors", "bucket", "CURRENT"), "invalid_bucket"},
		{"корзина с пробелом", chartPath("receivables_debtors", "bucket", "current "), "invalid_bucket"},
		{"bucket у остатка проверяется на значение", chartPath("balance", "bucket", "nonsense"), "invalid_bucket"},
		{"bucket у дебиторки проверяется на значение", chartPath("receivables_aging", "bucket", "x"), "invalid_bucket"},
		{"months у списка должников", chartPath("receivables_debtors", "bucket", "current", "months", "abc"), "invalid_months"},
		{"period у списка должников", chartPath("receivables_debtors", "bucket", "current", "period", "bad"), "invalid_period"},
	}
	for _, tc := range cases {
		w := get(t, r, tc.target, token)
		if w.Code != http.StatusBadRequest || strings.TrimSpace(w.Body.String()) != `{"error":"`+tc.code+`"}` {
			t.Errorf("%s: статус %d, тело %s; ожидался 400 {\"error\":\"%s\"}", tc.name, w.Code, w.Body.String(), tc.code)
		}
		if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
			t.Errorf("%s: Cache-Control %q, ожидался no-store", tc.name, cc)
		}
	}

	// границы допустимого
	for _, target := range []string{
		chartPath("balance", "months", "1"), chartPath("balance", "months", "24"), chartPath("cashflow", "months", "24"),
		chartPath("expenses_by_category", "top", "1"), chartPath("expenses_by_category", "top", "10"),
		chartPath("balance", "period", "2026-09"), chartPath("balance", "period", "last_month"), chartPath("balance", "period", "this_month"),
		chartPath("balance", "months", ""), chartPath("receivables_aging", "months", "6"),
		// диапазон проверяется только там, где параметр нужен метрике (у остальных проверяется лишь, что это число)
		chartPath("payments_30d", "top", "0"), chartPath("payments_30d", "months", "99"), chartPath("balance", "top", "99"),
		// корзина допустима у любой метрики и используется только списком должников
		chartPath("balance", "bucket", "unknown"), chartPath("receivables_aging", "bucket", "no_due_date"),
		chartPath("receivables_debtors", "bucket", "overdue_60_plus"), chartPath("receivables_debtors", "bucket", "unknown", "top", "99"),
	} {
		if w := get(t, r, target, token); w.Code != http.StatusOK {
			t.Errorf("%s: статус %d, ожидался 200; тело %s", target, w.Code, w.Body.String())
		}
	}
}

func TestChartsDemoResponses(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)
	ref := demodata.ChartReferenceFor(demodata.Generate(), 6)

	// форма ответа: общие поля и тексты
	for _, metric := range chartMetrics {
		target := chartTarget(metric)
		body := mustOK(t, get(t, r, target, token), target)
		if str(t, body, "metric") != metric {
			t.Errorf("%s: metric %q", metric, body["metric"])
		}
		if str(t, body, "as_of") != "2026-09-29" {
			t.Errorf("%s: as_of %v", metric, body["as_of"])
		}
		if str(t, body, "summary_text") == "" || str(t, body, "speech_text") == "" {
			t.Errorf("%s: пустые тексты", metric)
		}
	}

	// остаток: шесть точек по умолчанию, значения совпадают с независимым эталоном, деньги целыми копейками
	b := mustOK(t, get(t, r, chartPath("balance"), token), "balance")
	points := list(t, b, "points")
	if len(points) != 6 || num(t, b, "balance_kopecks") != 152_948_200 || str(t, b, "data_from") != "2024-12-01" {
		t.Fatalf("остаток: %d точек, остаток %v, data_from %v", len(points), b["balance_kopecks"], b["data_from"])
	}
	for i, p := range points {
		pt := p.(map[string]any)
		if str(t, pt, "key") != ref.Balance[i].Key || num(t, pt, "value_kopecks") != ref.Balance[i].ValueKopecks ||
			str(t, pt, "date") != ref.Balance[i].Date || pt["partial"] != ref.Balance[i].Partial || str(t, pt, "kind") != "fact" || str(t, pt, "label") == "" {
			t.Errorf("точка остатка %d: %v; эталон %+v", i, pt, ref.Balance[i])
		}
	}

	// доходы и расходы
	c := mustOK(t, get(t, r, chartPath("cashflow"), token), "cashflow")
	for i, p := range list(t, c, "points") {
		pt := p.(map[string]any)
		want := ref.Cashflow[i]
		if str(t, pt, "key") != want.Key || num(t, pt, "income_kopecks") != want.IncomeKopecks || num(t, pt, "expense_kopecks") != want.ExpenseKopecks ||
			num(t, pt, "profit_kopecks") != want.ProfitKopecks {
			t.Errorf("точка потока %d: %v; эталон %+v", i, pt, want)
		}
	}

	// расходы по статьям: итог равен сумме позиций, «Остальные» при top меньше числа статей
	e := mustOK(t, get(t, r, chartPath("expenses_by_category", "top", "3"), token), "expenses")
	items := list(t, e, "items")
	if len(items) != 4 {
		t.Fatalf("расходы top=3: %d позиций, ожидалось 4", len(items))
	}
	var sum int64
	for _, it := range items {
		sum += num(t, it.(map[string]any), "amount_kopecks")
	}
	if sum != num(t, e, "total_kopecks") {
		t.Errorf("сумма позиций %d ≠ итог %d", sum, num(t, e, "total_kopecks"))
	}
	if last := items[3].(map[string]any); last["other"] != true || str(t, last, "category") != "Остальные статьи" {
		t.Errorf("последняя позиция %v, ожидалась «Остальные статьи»", last)
	}

	// «Кто должен»: корзины возраста счетов, как на экране «Долги» покупателей; суммы и число счетов равны эталону по генератору,
	// пустая корзина «без даты» есть всегда, сумма корзин равна итогу
	a := mustOK(t, get(t, r, chartPath("receivables_aging"), token), "aging")
	var keys []string
	var asum int64
	byKey := map[string]map[string]any{}
	for _, bk := range list(t, a, "buckets") {
		m := bk.(map[string]any)
		keys = append(keys, str(t, m, "key"))
		byKey[str(t, m, "key")] = m
		asum += num(t, m, "amount_kopecks")
	}
	if strings.Join(keys, ",") != "0_30,31_60,61_90,91_180,181_365,365_plus,no_date" || asum != num(t, a, "total_kopecks") {
		t.Errorf("корзины %v, сумма %d, итог %d", keys, asum, num(t, a, "total_kopecks"))
	}
	customers := ref.Debts["customers"]
	if num(t, a, "total_kopecks") != customers.Total || num(t, a, "overdue_kopecks") != customers.Overdue {
		t.Errorf("итог %d и просрочка %d, эталон %d и %d", num(t, a, "total_kopecks"), num(t, a, "overdue_kopecks"), customers.Total, customers.Overdue)
	}
	for _, want := range customers.Buckets {
		got := byKey[want.Key]
		if got == nil || num(t, got, "amount_kopecks") != want.Amount || int(num(t, got, "count")) != want.Count {
			t.Errorf("корзина %s: %v, эталон %+v", want.Key, got, want)
		}
	}

	// платежи: пять недель по 7 дней, последняя из 3 дней
	p := mustOK(t, get(t, r, chartPath("payments_30d"), token), "payments")
	weeks := list(t, p, "weeks")
	if len(weeks) != 5 || str(t, p, "window_from") != "2026-09-29" || str(t, p, "window_to") != "2026-10-29" {
		t.Fatalf("платежи: %d недель, окно %v…%v", len(weeks), p["window_from"], p["window_to"])
	}
	if num(t, weeks[0].(map[string]any), "days") != 7 || num(t, weeks[4].(map[string]any), "days") != 3 {
		t.Errorf("дней в неделях: %v … %v", weeks[0], weeks[4])
	}
}

func TestChartsDefaultsAndLimits(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)
	for _, metric := range []string{"balance", "cashflow"} {
		for months, want := range map[string]int{"": 6, "1": 1, "3": 3, "12": 12, "24": 24} {
			target := chartPath(metric)
			if months != "" {
				target = chartPath(metric, "months", months)
			}
			if n := len(list(t, mustOK(t, get(t, r, target, token), target), "points")); n != want {
				t.Errorf("%s months=%q: %d точек, ожидалось %d", metric, months, n, want)
			}
		}
	}
	// top по умолчанию 6: из восьми статей демо — шесть и «Остальные»
	e := mustOK(t, get(t, r, chartPath("expenses_by_category"), token), "expenses")
	if n := len(list(t, e, "items")); n != 7 {
		t.Errorf("расходы по умолчанию: %d позиций, ожидалось 7 (шесть и «Остальные»)", n)
	}
}

// Лимитера на графиках нет (как у отчётов): 80 запросов подряд, больше квоты ассистента (30 в час), не дают 429.
func TestChartsAreNotRateLimited(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)
	for i := 0; i < 80; i++ {
		if w := get(t, r, chartPath("balance"), token); w.Code != http.StatusOK {
			t.Fatalf("запрос %d: статус %d, ожидался 200", i+1, w.Code)
		}
	}
}

// Данные одного клиента не видны другому: другой клиент со своим токеном видит только свои ряды, а ряды демо-клиента не меняются.
func TestChartsIsolationBetweenClients(t *testing.T) {
	db := testutil.NewDB(t)
	_, demoToken := seedDemo(t, db)
	r := newRouter(db)
	before := map[string]string{}
	for _, m := range chartMetrics {
		before[m] = get(t, r, chartTarget(m), demoToken).Body.String()
	}

	other := testutil.CreateClient(t, db, "Другой клиент", "Сфера")
	paid := subscription.Today(time.Now()).AddDays(30)
	testutil.SetPaidUntil(t, db, other.ID, &paid)
	otherToken := testutil.CreateToken(t, db, other.ID, time.Now().Add(time.Hour), false)
	if err := db.Create(&models.BalanceSnapshot{ClientID: other.ID, Date: time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC), BalanceKopecks: 777_00}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Expense{ClientID: other.ID, Category: "Только у него", AmountKopecks: 5_00, Date: time.Date(2026, time.September, 3, 0, 0, 0, 0, time.UTC)}).Error; err != nil {
		t.Fatal(err)
	}

	for _, m := range chartMetrics {
		if got := get(t, r, chartTarget(m), demoToken).Body.String(); got != before[m] {
			t.Errorf("%s: данные другого клиента изменили ответ демо-клиента", m)
		}
	}
	b := mustOK(t, get(t, r, chartPath("balance"), otherToken), "balance другого")
	if num(t, b, "balance_kopecks") != 777_00 {
		t.Errorf("остаток другого клиента %v, ожидалось 77700", b["balance_kopecks"])
	}
	e := mustOK(t, get(t, r, chartPath("expenses_by_category"), otherToken), "расходы другого")
	items := list(t, e, "items")
	if len(items) != 1 || str(t, items[0].(map[string]any), "category") != "Только у него" {
		t.Errorf("расходы другого клиента: %v", items)
	}
	for _, m := range chartMetrics {
		body := get(t, r, chartTarget(m), otherToken).Body.String()
		for _, leak := range []string{"Тёплый Дом", "ЛесТорг", "СтройАльянс", "Аренда"} {
			if strings.Contains(body, leak) {
				t.Errorf("%s другого клиента содержит чужое %q", m, leak)
			}
		}
	}
}

// Сбой БД — 500 internal_error без подробностей и с no-store, для всех метрик (как у отчётов).
func TestChartsDatabaseErrorIsInternalErrorWithoutLeak(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := newRouter(db)

	if err := db.Exec("ALTER TABLE balance_snapshots RENAME TO balance_snapshots_broken").Error; err != nil {
		t.Fatalf("поломка таблицы: %v", err)
	}
	t.Cleanup(func() {
		_ = db.Exec("ALTER TABLE IF EXISTS balance_snapshots_broken RENAME TO balance_snapshots").Error
	})
	forbidden := []string{"sql", "SQL", "relation", "balance_snapshots", "SQLSTATE", "does not exist", client.ID.String(), "ERROR"}
	for _, m := range chartMetrics {
		w := get(t, r, chartTarget(m), token)
		if w.Code != http.StatusInternalServerError || strings.TrimSpace(w.Body.String()) != `{"error":"internal_error"}` {
			t.Errorf("%s: статус %d, тело %s; ожидался 500 {\"error\":\"internal_error\"}", m, w.Code, w.Body.String())
		}
		for _, bad := range forbidden {
			if strings.Contains(w.Body.String(), bad) {
				t.Errorf("%s: в теле 500 утекло %q", m, bad)
			}
		}
		if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
			t.Errorf("%s: Cache-Control %q на 500", m, cc)
		}
	}
}

// Число, не влезающее в int, не «заворачивается» в допустимое: 2^64+1 при переполнении дало бы months=1.
func TestChartsHugeNumbersAreRejected(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)
	for _, tc := range []struct{ name, target, code string }{
		{"months 2^64+1", chartPath("balance", "months", "18446744073709551617"), "invalid_months"},
		{"top 2^64+1", chartPath("expenses_by_category", "top", "18446744073709551617"), "invalid_top"},
		{"months из нулей и единицы", chartPath("cashflow", "months", strings.Repeat("0", 40)+"1"), "invalid_months"},
	} {
		w := get(t, r, tc.target, token)
		if w.Code != http.StatusBadRequest || strings.TrimSpace(w.Body.String()) != `{"error":"`+tc.code+`"}` {
			t.Errorf("%s: статус %d, тело %s; ожидался 400 %s", tc.name, w.Code, w.Body.String(), tc.code)
		}
	}
}

// period доходит до построителя у всех трёх метрик с периодом.
func TestChartsPeriodReachesEveryMetricThatHasOne(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)

	b := mustOK(t, get(t, r, chartPath("balance", "period", "2026-03", "months", "2"), token), "balance")
	if pts := list(t, b, "points"); str(t, pts[1].(map[string]any), "key") != "2026-03" || str(t, obj(t, b, "period"), "key") != "2026-03" {
		t.Errorf("balance: %v", pts)
	}
	c := mustOK(t, get(t, r, chartPath("cashflow", "period", "2026-03", "months", "2"), token), "cashflow")
	if pts := list(t, c, "points"); str(t, pts[1].(map[string]any), "key") != "2026-03" || str(t, obj(t, c, "period"), "key") != "2026-03" {
		t.Errorf("cashflow: %v", pts)
	}
	e := mustOK(t, get(t, r, chartPath("expenses_by_category", "period", "2026-08"), token), "expenses")
	if str(t, obj(t, e, "period"), "key") != "2026-08" {
		t.Errorf("expenses: период %v", e["period"])
	}
}

// Список должников на демо-данных против независимого эталона (demodata.ChartReferenceFor: свои правила корзин и дней), по каждой
// корзине: итог, число долгов и должников, строки с именем, суммой, сроком и просрочкой, остаток; порядок корзин и сумма до копейки
// против ряда «Кто должен».
func TestChartsDebtorsDemoAgainstReference(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)
	ref := demodata.ChartReferenceFor(demodata.Generate(), 6)

	// Списки идут по корзинам просрочки (старые ключи): карточка «Кто должен» теперь считает корзины возраста счетов, поэтому с ней
	// эти списки не сверяются (её корзины сверены с экраном «Долги» выше).
	if len(ref.Receivables) != 6 {
		t.Fatalf("корзин в эталоне: %d", len(ref.Receivables))
	}
	for _, want := range ref.Receivables {
		target := chartPath("receivables_debtors", "bucket", want.Key)
		got := mustOK(t, get(t, r, target, token), target)
		if str(t, got, "metric") != "receivables_debtors" || str(t, got, "bucket") != want.Key || str(t, got, "as_of") != ref.AsOf {
			t.Errorf("%s: шапка ответа %v", want.Key, got)
		}
		if num(t, got, "total_kopecks") != want.TotalKopecks || int(num(t, got, "debts_count")) != want.DebtsCount || int(num(t, got, "debtors_count")) != want.DebtorsCount {
			t.Errorf("%s: итог %v, долгов %v, должников %v; эталон %d, %d, %d", want.Key, got["total_kopecks"], got["debts_count"], got["debtors_count"], want.TotalKopecks, want.DebtsCount, want.DebtorsCount)
		}
		items := list(t, got, "items")
		if len(items) != len(want.Items) {
			t.Errorf("%s: %d строк, эталон %d", want.Key, len(items), len(want.Items))
			continue
		}
		var sum int64
		for j, it := range items {
			m, w := it.(map[string]any), want.Items[j]
			sum += num(t, m, "amount_kopecks")
			if str(t, m, "name") != w.Name || num(t, m, "amount_kopecks") != w.AmountKopecks {
				t.Errorf("%s, строка %d: %v; эталон %+v", want.Key, j, m, w)
			}
			if w.DueDate == nil {
				if m["due_date"] != nil || m["days_overdue"] != nil {
					t.Errorf("%s, строка %d: срок и просрочка должны быть null: %v", want.Key, j, m)
				}
			} else if str(t, m, "due_date") != *w.DueDate || int(num(t, m, "days_overdue")) != *w.DaysOverdue {
				t.Errorf("%s, строка %d: срок %v, просрочка %v; эталон %s и %d", want.Key, j, m["due_date"], m["days_overdue"], *w.DueDate, *w.DaysOverdue)
			}
		}
		more := got["more"]
		if want.MoreCount == 0 {
			if more != nil {
				t.Errorf("%s: остаток %v, ожидался null", want.Key, more)
			}
		} else {
			m := more.(map[string]any)
			sum += num(t, m, "amount_kopecks")
			if int(num(t, m, "count")) != want.MoreCount || num(t, m, "amount_kopecks") != want.MoreKopecks {
				t.Errorf("%s: остаток %v; эталон %d на %d", want.Key, m, want.MoreCount, want.MoreKopecks)
			}
		}
		if sum != want.TotalKopecks {
			t.Errorf("%s: строки и остаток %d, итог %d", want.Key, sum, want.TotalKopecks)
		}
		if str(t, got, "summary_text") == "" || str(t, got, "speech_text") == "" {
			t.Errorf("%s: пустые тексты", want.Key)
		}
	}
}

// Имена должников не попадают в журнал: ни при успешном ответе, ни при сбое БД.
func TestChartsDebtorsNamesAreNotLogged(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := newRouter(db)
	var buf strings.Builder
	prev := log.Writer()
	log.SetOutput(&buf)
	t.Cleanup(func() { log.SetOutput(prev) })

	names := []string{"СтройАльянс", "Крылов", "Домовой", "Меридиан", "Ремстрой", "Соколова"}
	for _, bucket := range []string{"current", "overdue_1_30", "overdue_31_60", "overdue_60_plus", "no_due_date", "unknown"} {
		mustOK(t, get(t, r, chartPath("receivables_debtors", "bucket", bucket), token), bucket)
	}
	if err := db.Exec("ALTER TABLE receivables RENAME TO receivables_broken").Error; err != nil {
		t.Fatalf("поломка таблицы: %v", err)
	}
	t.Cleanup(func() { _ = db.Exec("ALTER TABLE IF EXISTS receivables_broken RENAME TO receivables").Error })
	w := get(t, r, chartPath("receivables_debtors", "bucket", "current"), token)
	if w.Code != http.StatusInternalServerError || strings.TrimSpace(w.Body.String()) != `{"error":"internal_error"}` {
		t.Errorf("сбой БД: статус %d, тело %s", w.Code, w.Body.String())
	}
	for _, n := range names {
		if strings.Contains(buf.String(), n) {
			t.Errorf("в журнале имя должника %q", n)
		}
	}
	if strings.Contains(buf.String(), client.ID.String()) {
		t.Errorf("в журнале идентификатор клиента")
	}
	if !strings.Contains(buf.String(), "charts receivables_debtors") {
		t.Errorf("сбой БД в журнал не попал: %q", buf.String())
	}
}

// Чужой клиент не видит должников демо-клиента, а демо-клиент — его должников.
func TestChartsDebtorsIsolationBetweenClients(t *testing.T) {
	db := testutil.NewDB(t)
	_, demoToken := seedDemo(t, db)
	r := newRouter(db)
	other := testutil.CreateClient(t, db, "Другой клиент", "Сфера")
	paid := subscription.Today(time.Now()).AddDays(30)
	testutil.SetPaidUntil(t, db, other.ID, &paid)
	otherToken := testutil.CreateToken(t, db, other.ID, time.Now().Add(time.Hour), false)
	if err := db.Create(&models.BalanceSnapshot{ClientID: other.ID, Date: time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC), BalanceKopecks: 100}).Error; err != nil {
		t.Fatal(err)
	}
	due := time.Date(2026, time.September, 20, 0, 0, 0, 0, time.UTC)
	if err := db.Create(&models.Receivable{ClientID: other.ID, CounterpartyName: "Только у другого", AmountKopecks: 12_300, DueDate: &due}).Error; err != nil {
		t.Fatal(err)
	}

	got := mustOK(t, get(t, r, chartPath("receivables_debtors", "bucket", "overdue_1_30"), otherToken), "другой")
	items := list(t, got, "items")
	if len(items) != 1 || str(t, items[0].(map[string]any), "name") != "Только у другого" || num(t, got, "total_kopecks") != 12_300 {
		t.Errorf("другой клиент: %v", got)
	}
	for _, bucket := range []string{"current", "overdue_1_30", "overdue_31_60", "overdue_60_plus", "no_due_date", "unknown"} {
		body := get(t, r, chartPath("receivables_debtors", "bucket", bucket), otherToken).Body.String()
		for _, leak := range []string{"СтройАльянс", "Крылов", "Домовой", "Меридиан", "Ремстрой", "Соколова"} {
			if strings.Contains(body, leak) {
				t.Errorf("%s другого клиента содержит чужое %q", bucket, leak)
			}
		}
		if demo := get(t, r, chartPath("receivables_debtors", "bucket", bucket), demoToken).Body.String(); strings.Contains(demo, "Только у другого") {
			t.Errorf("%s демо-клиента содержит чужое имя", bucket)
		}
	}
}
