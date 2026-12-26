package main

import (
	"bytes"
	"regexp"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/forecast"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

// Выдуманный клиент на десять месяцев (то же описание, что в internal/reports/forecast_backtest_test.go: ожидаемые отклонения июня посчитаны отдельно).
func (e *env) seedForecastHistory(t *testing.T) {
	t.Helper()
	balance := int64(5_000_000)
	var snaps []models.BalanceSnapshot
	var expenses []models.Expense
	for d := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC); !d.After(time.Date(2026, 10, 31, 0, 0, 0, 0, time.UTC)); d = d.AddDate(0, 0, 1) {
		receipts, goods := int64(10_000), int64(11_000)
		if !d.Before(time.Date(2026, 6, 3, 0, 0, 0, 0, time.UTC)) {
			receipts = 12_000
		}
		if !d.Before(time.Date(2026, 4, 1, 0, 0, 0, 0, time.UTC)) {
			goods = 15_000
		}
		r, p, b := receipts, goods+7_000, balance
		snaps = append(snaps, models.BalanceSnapshot{ClientID: e.client, Date: d, BalanceKopecks: b, AccountReceiptsKopecks: &r, AccountPaymentsKopecks: &p})
		expenses = append(expenses,
			models.Expense{ClientID: e.client, Category: reports.GoodsCategory, AmountKopecks: goods, Date: d, Counterparty: "Поставщик товара 1"},
			models.Expense{ClientID: e.client, Category: "Реклама", AmountKopecks: 7_000, Date: d, Counterparty: "Агентство"})
		balance += receipts - p
	}
	if err := e.db.CreateInBatches(&snaps, 200).Error; err != nil {
		t.Fatal(err)
	}
	if err := e.db.CreateInBatches(&expenses, 200).Error; err != nil {
		t.Fatal(err)
	}
}

func TestForecastCheckPrintsPercentsAndCounters(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	e.seedForecastHistory(t)
	var before int64
	e.db.Model(&models.BalanceSnapshot{}).Count(&before)
	var out, errOut bytes.Buffer
	if code := run([]string{"forecast-check", "--expect-role", "rehearsal", "--client", e.client.String(), "--months", "12"}, &out, &errOut); code != 0 {
		t.Fatalf("forecast-check: %d %s", code, errOut.String())
	}
	text := out.String()
	var june string
	for _, line := range strings.Split(text, "\n") {
		if strings.HasPrefix(line, "2026-06") {
			june = line
		}
	}
	// поступления 28 дней, 3 мес.; закупки 3, 6 мес.; остаток без закупок, закупки 3, 6 мес., все списания
	want := []string{"0,0 %", "-11,5 %", "0,0 %", "-13,3 %", "20,9 %", "5,7 %", "7,7 %", "-1,4 %"}
	cells := strings.Split(june, "|")
	if len(cells) != 9 {
		t.Fatalf("строка июня: %q", june)
	}
	for i, w := range want {
		if strings.TrimSpace(cells[i+1]) != w {
			t.Errorf("столбец %d июня: %q, ожидалось %q", i+1, strings.TrimSpace(cells[i+1]), w)
		}
	}
	// январь и февраль: истории для регулярных платежей нет, остаток «нет»
	for _, month := range []string{"2026-01", "2026-02"} {
		for _, line := range strings.Split(text, "\n") {
			if strings.HasPrefix(line, month) {
				if c := strings.Split(line, "|"); strings.TrimSpace(c[7]) != "нет" {
					t.Errorf("%s: остаток 3 мес. %q, ожидалось «нет»", month, c[7])
				}
			}
		}
	}
	for _, w := range []string{"закупки 3 мес. или закупки 6 мес.: точнее «закупки 3 мес.»", "остаток, закупки 3 мес. или остаток, все списания: точнее «остаток, все списания»", "надёжность прогноза экрана", "известные долги и налоговые сроки"} {
		if !strings.Contains(text, w) {
			t.Errorf("в выводе нет %q:\n%s", w, text)
		}
	}
	if !strings.Contains(text, "проверено месяцев 6,") {
		t.Errorf("надёжность считается по последним шести месяцам:\n%s", text)
	}
	// в выводе нет сумм и дат дня: только месяцы и проценты
	if regexp.MustCompile(`\d{4}-\d{2}-\d{2}`).MatchString(text) {
		t.Errorf("в выводе есть дата дня:\n%s", text)
	}
	for _, bad := range []string{"5000000", "3254000", "2954000", "Поставщик", "Агентство", "Клиент А", "Реклама"} {
		if strings.Contains(text, bad) {
			t.Errorf("в выводе %q", bad)
		}
	}
	var after int64
	e.db.Model(&models.BalanceSnapshot{}).Count(&after)
	if before != after || before == 0 {
		t.Errorf("команда меняет данные: было %d, стало %d", before, after)
	}
}

func TestForecastCheckRefusals(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	cases := map[string][]string{
		"роль":          {"forecast-check", "--expect-role", "prod", "--client", e.client.String()},
		"нет клиента":   {"forecast-check", "--expect-role", "rehearsal"},
		"месяцев ноль":  {"forecast-check", "--expect-role", "rehearsal", "--client", e.client.String(), "--months", "0"},
		"месяцев много": {"forecast-check", "--expect-role", "rehearsal", "--client", e.client.String(), "--months", "37"},
	}
	for name, args := range cases {
		var out, errOut bytes.Buffer
		if code := run(args, &out, &errOut); code == 0 {
			t.Errorf("%s: код 0\n%s", name, out.String())
		}
	}
	// клиент без данных: честное «проверять нечего», без падения
	var out, errOut bytes.Buffer
	if code := run([]string{"forecast-check", "--expect-role", "rehearsal", "--client", e.client.String()}, &out, &errOut); code != 0 || !strings.Contains(out.String(), "проверять нечего") {
		t.Errorf("пустой клиент: %d %s %s", code, out.String(), errOut.String())
	}
}

func TestPercentAndReliabilityWords(t *testing.T) {
	v := func(x int64) *int64 { return &x }
	for _, c := range []struct {
		in   *int64
		want string
	}{{v(0), "0,0 %"}, {v(1153), "11,5 %"}, {v(1155), "11,6 %"}, {v(-1325), "-13,3 %"}, {v(5), "0,1 %"}, {v(4), "0,0 %"}, {v(-5), "-0,1 %"}, {v(-4), "0,0 %"}, {v(-1), "0,0 %"}, {v(10_000), "100,0 %"}, {nil, "нет"}} {
		if got := percent(c.in); got != c.want {
			t.Errorf("percent(%v) = %q, ожидалось %q", c.in, got, c.want)
		}
	}
	if got := reliabilityLine(forecast.NewBacktest([]int64{100, 200, 300})); !strings.HasSuffix(got, "надёжен") || !strings.Contains(got, "проверено месяцев 3") {
		t.Errorf("надёжный: %q", got)
	}
	if got := reliabilityLine(forecast.NewBacktest([]int64{100})); !strings.Contains(got, "ненадёжен, истории мало") {
		t.Errorf("мало истории: %q", got)
	}
}

// --months ограничивает таблицу: три последних месяца, а не все.
func TestForecastCheckMonthsFlagLimitsTheTable(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	e.seedForecastHistory(t)
	var out, errOut bytes.Buffer
	if code := run([]string{"forecast-check", "--expect-role", "rehearsal", "--client", e.client.String(), "--months", "3"}, &out, &errOut); code != 0 {
		t.Fatalf("%d %s", code, errOut.String())
	}
	rows := 0
	for _, line := range strings.Split(out.String(), "\n") {
		if strings.HasPrefix(line, "2026-") && strings.Count(line, "|") == 8 {
			rows++
			if line[:7] < "2026-07" {
				t.Errorf("лишний месяц: %s", line[:7])
			}
		}
	}
	if rows != 3 {
		t.Errorf("строк таблицы %d, ожидалось 3:\n%s", rows, out.String())
	}
}

func TestSummarizeAndMoreAccurateOnTheirOwnData(t *testing.T) {
	v := func(x int64) *int64 { return &x }
	rows := []reports.BacktestRow{
		{Month: "2026-01", Receipts28Bps: v(-100), Receipts3mBps: v(300)},
		{Month: "2026-02", Receipts28Bps: v(900), Receipts3mBps: v(-300)},
		{Month: "2026-03", Receipts28Bps: nil, Receipts3mBps: v(5_000)}, // у первого варианта данных нет: месяц в сравнение не входит
		{Month: "2026-04", Receipts28Bps: v(500), Receipts3mBps: nil},
	}
	get28 := func(r reports.BacktestRow) *int64 { return r.Receipts28Bps }
	get3m := func(r reports.BacktestRow) *int64 { return r.Receipts3mBps }
	// пустые месяцы не считаются нулями: у первого варианта три проверенных месяца (100, 900, 500: медиана 500, наибольший 900)
	if n, med, mx := summarize(rows, get28); n != 3 || med != 500 || mx != 900 {
		t.Errorf("summarize: %d %d %d", n, med, mx)
	}
	a, b := metric{"28", get28}, metric{"3м", get3m}
	// общие месяцы январь и февраль: у 28 дней модули 100 и 900 (медиана 500), у трёх месяцев 300 и 300 (медиана 300): точнее три месяца
	if got := moreAccurate(rows, a, b); !strings.Contains(got, "«3м»") || !strings.Contains(got, "месяцев 2") {
		t.Errorf("общие месяцы: %q", got)
	}
	// равные медианы: выбирается первый (меньшее окно)
	tie := []reports.BacktestRow{{Receipts28Bps: v(300), Receipts3mBps: v(-300)}}
	if got := moreAccurate(tie, a, b); !strings.Contains(got, "«28»") {
		t.Errorf("при равенстве: %q", got)
	}
	if got := moreAccurate([]reports.BacktestRow{{Receipts28Bps: v(1)}}, a, b); !strings.Contains(got, "нет месяцев") {
		t.Errorf("нет общих месяцев: %q", got)
	}
}
