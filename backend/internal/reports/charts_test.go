package reports

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/testutil"
)

// Графики на демо-датасете сверяются с независимым расчётом (demodata.ChartReferenceFor и прямые циклы по строкам
// датасета), а не с запросами пакета; границы и пробелы данных — на небольших синтетических клиентах.

var bg = context.Background()

func chartSvc(db *gorm.DB) *Service { return &Service{DB: db} }

func mustNoErr(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatalf("ошибка: %v", err)
	}
}

func strPtr(d *Date) string {
	if d == nil {
		return "<nil>"
	}
	return d.Time().Format("2006-01-02")
}

// ---- остаток на конец месяца

func TestChartBalanceDemoAgainstReference(t *testing.T) {
	db, id, ds := seedDemo(t)
	for _, n := range []int{1, 3, 6, 12, 24} {
		c, err := chartSvc(db).ChartBalanceSeries(bg, id, "", n)
		mustNoErr(t, err)
		ref := demodata.ChartReferenceFor(ds, n)

		if c.Metric != "balance" || len(c.Points) != n {
			t.Fatalf("n=%d: метрика %q, точек %d", n, c.Metric, len(c.Points))
		}
		if strPtr(c.AsOf) != ref.AsOf || strPtr(c.DataFrom) != ref.DataFrom {
			t.Errorf("n=%d: as_of %s, data_from %s; эталон %s, %s", n, strPtr(c.AsOf), strPtr(c.DataFrom), ref.AsOf, ref.DataFrom)
		}
		if c.Period == nil || c.Period.Key != "2026-09" || !c.Period.Partial {
			t.Errorf("n=%d: период %+v, ожидался 2026-09 неполный", n, c.Period)
		}
		if c.BalanceKopecks == nil || *c.BalanceKopecks != 152_948_200 {
			t.Errorf("n=%d: остаток на as_of %v, ожидалось 152 948 200", n, c.BalanceKopecks)
		}
		byKey := map[string]demodata.ChartReferenceBal{}
		for _, r := range ref.Balance {
			byKey[r.Key] = r
		}
		for i, p := range c.Points {
			if p.Kind != "fact" {
				t.Errorf("n=%d, %s: kind %q", n, p.Key, p.Kind)
			}
			r, ok := byKey[p.Key]
			if !ok { // месяц до первого снимка: значения нет, а не 0
				if p.ValueKopecks != nil || p.Date != nil {
					t.Errorf("n=%d, %s: до data_from значение %v, дата %v; ожидалось null", n, p.Key, p.ValueKopecks, p.Date)
				}
				continue
			}
			if p.ValueKopecks == nil || *p.ValueKopecks != r.ValueKopecks || strPtr(p.Date) != r.Date || p.Partial != r.Partial {
				t.Errorf("n=%d, %s: %v на %s partial=%v; эталон %d на %s partial=%v",
					n, p.Key, p.ValueKopecks, strPtr(p.Date), p.Partial, r.ValueKopecks, r.Date, r.Partial)
			}
			if i == n-1 && !p.Partial {
				t.Errorf("n=%d: последняя точка (29 сентября) должна быть неполной", n)
			}
		}
	}
}

func TestChartBalanceDemoAnchors(t *testing.T) {
	db, id, _ := seedDemo(t)
	c, err := chartSvc(db).ChartBalanceSeries(bg, id, "", 12)
	mustNoErr(t, err)
	// последние три месяца демо: опорные значения из эталонного расчёта и из TestBalanceDemoDataset
	want := map[string]int64{"2026-07": 162_802_000, "2026-08": 162_106_800, "2026-09": 152_948_200}
	for _, p := range c.Points {
		if v, ok := want[p.Key]; ok && (p.ValueKopecks == nil || *p.ValueKopecks != v) {
			t.Errorf("%s: %v, ожидалось %d", p.Key, p.ValueKopecks, v)
		}
	}
	labels := ""
	for _, p := range c.Points {
		labels += p.Label + " "
	}
	if labels != "Окт Ноя Дек Янв Фев Мар Апр Май Июн Июл Авг Сен " {
		t.Errorf("подписи осей: %q", labels)
	}
}

// 24 месяца назад месяцы раньше первого снимка (декабрь 2024) дают null, месяц первого снимка считается.
func TestChartBalanceBeforeDataFrom(t *testing.T) {
	db, id, _ := seedDemo(t)
	c, err := chartSvc(db).ChartBalanceSeries(bg, id, "", 24)
	mustNoErr(t, err)
	if c.Points[0].Key != "2024-10" || c.Points[1].Key != "2024-11" || c.Points[2].Key != "2024-12" {
		t.Fatalf("первые ключи: %s %s %s", c.Points[0].Key, c.Points[1].Key, c.Points[2].Key)
	}
	if c.Points[0].ValueKopecks != nil || c.Points[1].ValueKopecks != nil {
		t.Errorf("месяцы до data_from имеют значения: %v, %v", c.Points[0].ValueKopecks, c.Points[1].ValueKopecks)
	}
	if c.Points[2].ValueKopecks == nil {
		t.Errorf("месяц первого снимка без значения")
	}
}

func TestChartBalancePeriodEarlierThanAsOfMonth(t *testing.T) {
	db, id, ds := seedDemo(t)
	c, err := chartSvc(db).ChartBalanceSeries(bg, id, "2026-03", 3)
	mustNoErr(t, err)
	if c.Period.Key != "2026-03" || c.Period.Partial {
		t.Fatalf("период %+v, ожидался 2026-03 целый", c.Period)
	}
	keys := []string{c.Points[0].Key, c.Points[1].Key, c.Points[2].Key}
	if keys[0] != "2026-01" || keys[2] != "2026-03" {
		t.Errorf("ключи %v", keys)
	}
	for _, p := range c.Points {
		if p.Partial {
			t.Errorf("%s: целый месяц помечен неполным", p.Key)
		}
	}
	// остаток на конец марта — снимок 31 марта; as_of остаётся сегодняшним
	var want int64
	for _, b := range ds.Balances {
		if day(b.Date).Equal(date(2026, time.March, 31)) {
			want = b.BalanceKopecks
		}
	}
	if c.Points[2].ValueKopecks == nil || *c.Points[2].ValueKopecks != want {
		t.Errorf("конец марта %v, в датасете %d", c.Points[2].ValueKopecks, want)
	}
	if strPtr(c.AsOf) != "2026-09-29" || *c.BalanceKopecks != 152_948_200 {
		t.Errorf("as_of %s, остаток %d: должны оставаться на сегодня", strPtr(c.AsOf), *c.BalanceKopecks)
	}
	last, err := chartSvc(db).ChartBalanceSeries(bg, id, "last_month", 1)
	mustNoErr(t, err)
	if last.Points[0].Key != "2026-08" {
		t.Errorf("last_month: %s", last.Points[0].Key)
	}
}

// Значение месяца — снимок с самой поздней датой месяца, вставленный в любом порядке; месяц без снимков (пропуск) — null.
func TestChartBalanceLastSnapshotOfMonthAndGap(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Пропуски", "Тест")
	snapshot(t, db, c.ID, date(2026, time.January, 30), 300)
	snapshot(t, db, c.ID, date(2026, time.January, 5), 100)
	snapshot(t, db, c.ID, date(2026, time.January, 20), 200)
	// февраля нет вообще
	snapshot(t, db, c.ID, date(2026, time.March, 2), 500)
	snapshot(t, db, c.ID, date(2026, time.March, 15), 700) // as_of: март неполный

	got, err := chartSvc(db).ChartBalanceSeries(bg, c.ID, "", 3)
	mustNoErr(t, err)
	vals := []*int64{got.Points[0].ValueKopecks, got.Points[1].ValueKopecks, got.Points[2].ValueKopecks}
	if vals[0] == nil || *vals[0] != 300 || strPtr(got.Points[0].Date) != "2026-01-30" {
		t.Errorf("январь %v на %s, ожидалось 300 на 2026-01-30", vals[0], strPtr(got.Points[0].Date))
	}
	if vals[1] != nil || got.Points[1].Date != nil {
		t.Errorf("февраль без снимков: %v, ожидалось null", vals[1])
	}
	if vals[2] == nil || *vals[2] != 700 || !got.Points[2].Partial || strPtr(got.Points[2].Date) != "2026-03-15" {
		t.Errorf("март %v partial=%v на %s, ожидалось 700 неполный на 2026-03-15", vals[2], got.Points[2].Partial, strPtr(got.Points[2].Date))
	}
	if *got.BalanceKopecks != 700 {
		t.Errorf("остаток на as_of %d, ожидалось 700", *got.BalanceKopecks)
	}
}

// Одна точка: клиент с единственным снимком; остальные месяцы ряда без значений.
func TestChartBalanceSinglePoint(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Одна точка", "Тест")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 123_00)

	one, err := chartSvc(db).ChartBalanceSeries(bg, c.ID, "", 1)
	mustNoErr(t, err)
	if len(one.Points) != 1 || one.Points[0].ValueKopecks == nil || *one.Points[0].ValueKopecks != 123_00 || !one.Points[0].Partial {
		t.Fatalf("одна точка: %+v", one.Points)
	}
	six, err := chartSvc(db).ChartBalanceSeries(bg, c.ID, "", 6)
	mustNoErr(t, err)
	for i, p := range six.Points {
		if (i == 5) != (p.ValueKopecks != nil) {
			t.Errorf("точка %d (%s): значение %v", i, p.Key, p.ValueKopecks)
		}
	}
}

// ---- доходы, расходы и прибыль

func TestChartCashflowDemoAgainstReference(t *testing.T) {
	db, id, ds := seedDemo(t)
	for _, n := range []int{1, 3, 6, 12, 24} {
		c, err := chartSvc(db).ChartCashflowSeries(bg, id, "", n)
		mustNoErr(t, err)
		ref := demodata.ChartReferenceFor(ds, n)
		if c.Metric != "cashflow" || len(c.Points) != n || len(ref.Cashflow) != n {
			t.Fatalf("n=%d: метрика %q, точек %d, эталон %d", n, c.Metric, len(c.Points), len(ref.Cashflow))
		}
		dataFrom := date(2024, time.December, 1)
		for i, p := range c.Points {
			r := ref.Cashflow[i]
			if p.Key != r.Key || p.Partial != r.Partial || p.Kind != "fact" {
				t.Errorf("n=%d, точка %d: %s partial=%v kind=%s; эталон %s partial=%v", n, i, p.Key, p.Partial, p.Kind, r.Key, r.Partial)
			}
			monthEnd := lastOfMonth(dateOfKey(t, p.Key))
			if monthEnd.Before(dataFrom) {
				if p.IncomeKopecks != nil || p.ExpenseKopecks != nil || p.ProfitKopecks != nil {
					t.Errorf("n=%d, %s: до data_from суммы %v/%v/%v, ожидалось null", n, p.Key, p.IncomeKopecks, p.ExpenseKopecks, p.ProfitKopecks)
				}
				continue
			}
			if p.IncomeKopecks == nil || p.ExpenseKopecks == nil || p.ProfitKopecks == nil {
				t.Fatalf("n=%d, %s: суммы null при наличии данных", n, p.Key)
			}
			if *p.IncomeKopecks != r.IncomeKopecks || *p.ExpenseKopecks != r.ExpenseKopecks || *p.ProfitKopecks != r.ProfitKopecks {
				t.Errorf("n=%d, %s: %d/%d/%d; эталон %d/%d/%d", n, p.Key, *p.IncomeKopecks, *p.ExpenseKopecks, *p.ProfitKopecks,
					r.IncomeKopecks, r.ExpenseKopecks, r.ProfitKopecks)
			}
			// инвариант: прибыль равна доходам минус расходам того же ответа
			if *p.ProfitKopecks != *p.IncomeKopecks-*p.ExpenseKopecks {
				t.Errorf("n=%d, %s: прибыль %d ≠ доходы %d − расходы %d", n, p.Key, *p.ProfitKopecks, *p.IncomeKopecks, *p.ExpenseKopecks)
			}
		}
	}
}

func dateOfKey(t *testing.T, key string) time.Time {
	t.Helper()
	d, err := time.Parse("2006-01", key)
	if err != nil {
		t.Fatalf("ключ %q: %v", key, err)
	}
	return d
}

func TestChartCashflowDemoAnchors(t *testing.T) {
	db, id, _ := seedDemo(t)
	c, err := chartSvc(db).ChartCashflowSeries(bg, id, "", 6)
	mustNoErr(t, err)
	// август 2026: доходы 2 502 000 ₽, расходы 2 158 952 ₽, прибыль 343 048 ₽ (в «Прибыль» макета «343 тыс. ₽»)
	aug := c.Points[4]
	if aug.Key != "2026-08" || *aug.IncomeKopecks != 250_200_000 || *aug.ExpenseKopecks != 215_895_200 || *aug.ProfitKopecks != 34_304_800 {
		t.Errorf("август: %+v", aug)
	}
	// январь 2026 — убыток: прибыль отрицательна и это не 0 и не null
	jan, err := chartSvc(db).ChartCashflowSeries(bg, id, "2026-01", 1)
	mustNoErr(t, err)
	if jan.Points[0].ProfitKopecks == nil || *jan.Points[0].ProfitKopecks >= 0 {
		t.Errorf("январь 2026: прибыль %v, ожидался убыток", jan.Points[0].ProfitKopecks)
	}
}

// Месяц с данными без операций — нули; месяц целиком до первого снимка — null; операции раньше первого снимка data_from не сдвигают.
func TestChartCashflowZerosNullsAndOperationsBeforeData(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Нули", "Тест")
	snapshot(t, db, c.ID, date(2026, time.July, 10), 1)
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1)
	incomeRow(t, db, c.ID, 1000, date(2026, time.June, 20)) // раньше первого снимка
	incomeRow(t, db, c.ID, 5000, date(2026, time.July, 11))
	expense(t, db, c.ID, "Аренда", 2000, date(2026, time.July, 12))
	// август пуст

	got, err := chartSvc(db).ChartCashflowSeries(bg, c.ID, "", 4)
	mustNoErr(t, err)
	keys := []string{}
	for _, p := range got.Points {
		keys = append(keys, p.Key)
	}
	if keys[0] != "2026-06" || keys[3] != "2026-09" {
		t.Fatalf("ключи %v", keys)
	}
	if got.Points[0].IncomeKopecks != nil {
		t.Errorf("июнь (до первого снимка) с суммами: %v", got.Points[0].IncomeKopecks)
	}
	jul, aug := got.Points[1], got.Points[2]
	if *jul.IncomeKopecks != 5000 || *jul.ExpenseKopecks != 2000 || *jul.ProfitKopecks != 3000 {
		t.Errorf("июль: %d/%d/%d", *jul.IncomeKopecks, *jul.ExpenseKopecks, *jul.ProfitKopecks)
	}
	if aug.IncomeKopecks == nil || *aug.IncomeKopecks != 0 || *aug.ExpenseKopecks != 0 || *aug.ProfitKopecks != 0 {
		t.Errorf("август без операций: %+v, ожидались нули (не null)", aug)
	}
}

// ---- параметры

func TestChartParamsValidation(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Без данных", "Тест") // без снимков: ошибка параметра не зависит от наличия данных
	svc := chartSvc(db)

	for _, months := range []int{-1, 0, 25, 1000} {
		if _, err := svc.ChartBalanceSeries(bg, c.ID, "", months); !errors.Is(err, ErrInvalidMonths) {
			t.Errorf("balance months=%d: %v, ожидалось ErrInvalidMonths", months, err)
		}
		if _, err := svc.ChartCashflowSeries(bg, c.ID, "", months); !errors.Is(err, ErrInvalidMonths) {
			t.Errorf("cashflow months=%d: %v, ожидалось ErrInvalidMonths", months, err)
		}
	}
	for _, months := range []int{1, 24} {
		if _, err := svc.ChartBalanceSeries(bg, c.ID, "", months); err != nil {
			t.Errorf("balance months=%d: %v, граница допустима", months, err)
		}
	}
	for _, top := range []int{-1, 0, 11} {
		if _, err := svc.ChartExpensesByCategorySeries(bg, c.ID, "", top); !errors.Is(err, ErrInvalidTop) {
			t.Errorf("top=%d: %v, ожидалось ErrInvalidTop", top, err)
		}
	}
	for _, top := range []int{1, 10} {
		if _, err := svc.ChartExpensesByCategorySeries(bg, c.ID, "", top); err != nil {
			t.Errorf("top=%d: %v, граница допустима", top, err)
		}
	}
	for _, period := range []string{"bad", "2026-13", "26-09", "next_month"} {
		if _, err := svc.ChartBalanceSeries(bg, c.ID, period, 6); !errors.Is(err, ErrInvalidPeriod) {
			t.Errorf("balance period=%q: %v", period, err)
		}
		if _, err := svc.ChartCashflowSeries(bg, c.ID, period, 6); !errors.Is(err, ErrInvalidPeriod) {
			t.Errorf("cashflow period=%q: %v", period, err)
		}
		if _, err := svc.ChartExpensesByCategorySeries(bg, c.ID, period, 6); !errors.Is(err, ErrInvalidPeriod) {
			t.Errorf("expenses period=%q: %v", period, err)
		}
	}
}

// Месяц позже as_of отвергается, когда as_of известен.
func TestChartFuturePeriodRejected(t *testing.T) {
	db, id, _ := seedDemo(t)
	svc := chartSvc(db)
	if _, err := svc.ChartBalanceSeries(bg, id, "2026-10", 6); !errors.Is(err, ErrInvalidPeriod) {
		t.Errorf("balance: %v", err)
	}
	if _, err := svc.ChartCashflowSeries(bg, id, "2026-10", 6); !errors.Is(err, ErrInvalidPeriod) {
		t.Errorf("cashflow: %v", err)
	}
	if _, err := svc.ChartExpensesByCategorySeries(bg, id, "2026-10", 6); !errors.Is(err, ErrInvalidPeriod) {
		t.Errorf("expenses: %v", err)
	}
}

func TestValidChartMetric(t *testing.T) {
	for _, m := range []string{"balance", "cashflow", "expenses_by_category", "receivables_aging", "payments_30d", "receivables_debtors"} {
		if !ValidChartMetric(m) {
			t.Errorf("метрика %q отвергнута", m)
		}
	}
	for _, m := range []string{"", "income", "profit", "expenses", "Balance", "balance ", "payables", "forecast"} {
		if ValidChartMetric(m) {
			t.Errorf("метрика %q принята", m)
		}
	}
	if len(ChartMetrics) != 6 {
		t.Errorf("метрик %d, ожидалось 6", len(ChartMetrics))
	}
}

// ---- клиент без данных

func TestChartsWithoutSnapshots(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Пустой", "Тест")
	svc := chartSvc(db)
	noData := "Данных ещё нет, синхронизация не прошла."

	b, err := svc.ChartBalanceSeries(bg, c.ID, "", 6)
	mustNoErr(t, err)
	if b.AsOf != nil || b.BalanceKopecks != nil || b.Period != nil || len(b.Points) != 0 || b.SummaryText != noData || b.SpeechText != noData {
		t.Errorf("остаток без данных: %+v", b)
	}
	cf, err := svc.ChartCashflowSeries(bg, c.ID, "", 6)
	mustNoErr(t, err)
	if cf.AsOf != nil || len(cf.Points) != 0 || cf.SummaryText != noData {
		t.Errorf("доходы и расходы без данных: %+v", cf)
	}
	ex, err := svc.ChartExpensesByCategorySeries(bg, c.ID, "", 6)
	mustNoErr(t, err)
	if ex.AsOf != nil || ex.TotalKopecks != nil || ex.Period != nil || len(ex.Items) != 0 || ex.SummaryText != noData {
		t.Errorf("расходы без данных: %+v", ex)
	}
	ag, err := svc.ChartReceivablesAgingSeries(bg, c.ID)
	mustNoErr(t, err)
	if ag.AsOf != nil || ag.OverdueKopecks != nil || ag.TotalKopecks != 0 || len(ag.Buckets) != 6 {
		t.Errorf("дебиторка без данных: %+v", ag)
	}
	pm, err := svc.ChartPayments30dSeries(bg, c.ID)
	mustNoErr(t, err)
	if pm.AsOf != nil || pm.TotalKopecks != nil || pm.OverdueKopecks != nil || pm.UndatedKopecks != nil || len(pm.Weeks) != 0 || pm.SummaryText != noData {
		t.Errorf("платежи без данных: %+v", pm)
	}

	// «неизвестно» не выглядит как 0: в JSON null, массивы пустые, а не null
	raw, _ := json.Marshal(b)
	var m map[string]any
	_ = json.Unmarshal(raw, &m)
	if m["as_of"] != nil || m["balance_kopecks"] != nil || m["points"] == nil {
		t.Errorf("JSON остатка без данных: %s", raw)
	}
}

// Долги есть, снимков нет: возраст не определить, корзина «unknown», просрочка null, а не 0.
func TestChartAgingWithDebtsButWithoutSnapshots(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Долги без снимков", "Тест")
	d := date(2026, time.September, 1)
	receivable(t, db, c.ID, "А", 100, &d)
	receivable(t, db, c.ID, "Б", 50, nil)

	got, err := chartSvc(db).ChartReceivablesAgingSeries(bg, c.ID)
	mustNoErr(t, err)
	if got.OverdueKopecks != nil || got.Overdue30Kopecks != nil || got.Overdue60Kopecks != nil {
		t.Errorf("просрочка без as_of: %v/%v/%v, ожидался null", got.OverdueKopecks, got.Overdue30Kopecks, got.Overdue60Kopecks)
	}
	if b := bucketOf(got, BucketUnknown); b.AmountKopecks != 100 || b.Count != 1 {
		t.Errorf("unknown: %+v", b)
	}
	if b := bucketOf(got, BucketNoDueDate); b.AmountKopecks != 50 || b.Count != 1 {
		t.Errorf("no_due_date: %+v", b)
	}
	if got.TotalKopecks != 150 {
		t.Errorf("итог %d, ожидалось 150", got.TotalKopecks)
	}
}

func bucketOf(c AgingChart, key string) AgingBucket {
	for _, b := range c.Buckets {
		if b.Key == key {
			return b
		}
	}
	return AgingBucket{Key: "нет корзины " + key}
}

// ---- расходы по статьям

type catSum struct{ cur, prev int64 }

// datasetCategories — расходы по статьям за [from,to] и за предыдущий срез, прямым циклом по датасету.
func datasetCategories(ds demodata.Dataset, cur, prev Period) map[string]catSum {
	out := map[string]catSum{}
	for _, r := range ds.Expenses {
		d := day(r.Date)
		s := out[r.Category]
		if !d.Before(cur.From) && !d.After(cur.To) {
			s.cur += r.AmountKopecks
		}
		if !d.Before(prev.From) && !d.After(prev.To) {
			s.prev += r.AmountKopecks
		}
		out[r.Category] = s
	}
	return out
}

func TestChartExpensesByCategoryDemoAgainstDataset(t *testing.T) {
	db, id, ds := seedDemo(t)
	cur, prev := mustPeriods(t, "this_month", demodata.AnchorToday)
	want := datasetCategories(ds, cur, prev)

	c, err := chartSvc(db).ChartExpensesByCategorySeries(bg, id, "", 10)
	mustNoErr(t, err)
	if c.Period.Key != "2026-09" || !c.Period.Partial || c.Previous == nil || c.Previous.Period.Key != "2026-08" {
		t.Fatalf("период %+v, предыдущий %+v", c.Period, c.Previous)
	}
	var total, sum int64
	for _, s := range want {
		total += s.cur
	}
	if c.TotalKopecks == nil || *c.TotalKopecks != total {
		t.Fatalf("итог %v, эталон %d", c.TotalKopecks, total)
	}
	seen := 0
	for i, it := range c.Items {
		sum += it.AmountKopecks
		w, ok := want[it.Category]
		if !ok || it.Other {
			t.Errorf("статья %q неизвестна эталону или помечена как «остальные»", it.Category)
			continue
		}
		seen++
		if it.AmountKopecks != w.cur || it.PreviousAmountKopecks != w.prev || it.ChangeKopecks != w.cur-w.prev {
			t.Errorf("%s: %d (было %d, изменение %d); эталон %d (было %d)", it.Category, it.AmountKopecks, it.PreviousAmountKopecks, it.ChangeKopecks, w.cur, w.prev)
		}
		if i > 0 && it.AmountKopecks > c.Items[i-1].AmountKopecks {
			t.Errorf("статьи не по убыванию суммы: %s после %s", it.Category, c.Items[i-1].Category)
		}
	}
	if sum != total {
		t.Errorf("сумма статей %d ≠ итог %d", sum, total)
	}
	nonZero := 0
	for _, s := range want {
		if s.cur != 0 || s.prev != 0 {
			nonZero++
		}
	}
	if seen != nonZero || len(c.Items) != nonZero {
		t.Errorf("статей %d, в эталоне %d", len(c.Items), nonZero)
	}
	if nonZero < 8 {
		t.Fatalf("демо должно иметь не меньше 8 статей, а имеет %d: дальнейшие проверки свёртки теряют смысл", nonZero)
	}
}

func TestChartExpensesTopFoldsTheRest(t *testing.T) {
	db, id, ds := seedDemo(t)
	cur, prev := mustPeriods(t, "this_month", demodata.AnchorToday)
	want := datasetCategories(ds, cur, prev)
	full, err := chartSvc(db).ChartExpensesByCategorySeries(bg, id, "", 10)
	mustNoErr(t, err)

	for _, top := range []int{1, 3, 5, 7} {
		c, err := chartSvc(db).ChartExpensesByCategorySeries(bg, id, "", top)
		mustNoErr(t, err)
		if len(c.Items) != top+1 {
			t.Fatalf("top=%d: позиций %d, ожидалось %d (с «Остальные статьи»)", top, len(c.Items), top+1)
		}
		rest := c.Items[top]
		if !rest.Other || rest.Category != "Остальные статьи" || rest.Count != len(full.Items)-top {
			t.Errorf("top=%d: свёртка %+v, ожидалось «Остальные статьи» из %d", top, rest, len(full.Items)-top)
		}
		var wantRest, wantRestPrev, sum int64
		for _, it := range full.Items[top:] {
			wantRest += it.AmountKopecks
			wantRestPrev += it.PreviousAmountKopecks
		}
		if rest.AmountKopecks != wantRest || rest.PreviousAmountKopecks != wantRestPrev {
			t.Errorf("top=%d: свёртка %d (было %d), ожидалось %d (было %d)", top, rest.AmountKopecks, rest.PreviousAmountKopecks, wantRest, wantRestPrev)
		}
		var shares int
		for i, it := range c.Items {
			sum += it.AmountKopecks
			shares += it.ShareBps
			if i < top && (it.Other || it.Category != full.Items[i].Category) {
				t.Errorf("top=%d: позиция %d %q, ожидалась %q", top, i, it.Category, full.Items[i].Category)
			}
		}
		if sum != *c.TotalKopecks {
			t.Errorf("top=%d: сумма %d ≠ итог %d", top, sum, *c.TotalKopecks)
		}
		if shares < 9990 || shares > 10010 {
			t.Errorf("top=%d: доли в сумме %d б.п., ожидалось около 10000", top, shares)
		}
	}
	_ = want
	// статей не больше top — «Остальные» нет
	all, err := chartSvc(db).ChartExpensesByCategorySeries(bg, id, "", 10)
	mustNoErr(t, err)
	for _, it := range all.Items {
		if it.Other {
			t.Errorf("при top=10 и %d статьях появилась свёртка", len(all.Items))
		}
	}
}

// Пустое название — «Без статьи»; если статья с таким названием уже есть, суммы складываются в одну позицию.
func TestChartExpensesEmptyCategoryAndMerge(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Без статьи", "Тест")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1)
	expense(t, db, c.ID, "", 300, date(2026, time.September, 5))
	expense(t, db, c.ID, "Без статьи", 200, date(2026, time.September, 6))
	expense(t, db, c.ID, "Аренда", 1000, date(2026, time.September, 7))
	expense(t, db, c.ID, "", 50, date(2026, time.August, 5))

	got, err := chartSvc(db).ChartExpensesByCategorySeries(bg, c.ID, "", 6)
	mustNoErr(t, err)
	if len(got.Items) != 2 || got.Items[0].Category != "Аренда" || got.Items[1].Category != "Без статьи" {
		t.Fatalf("позиции: %+v", got.Items)
	}
	if got.Items[1].AmountKopecks != 500 || got.Items[1].PreviousAmountKopecks != 50 || got.Items[1].ChangeKopecks != 450 {
		t.Errorf("«Без статьи»: %+v", got.Items[1])
	}
	if *got.TotalKopecks != 1500 {
		t.Errorf("итог %d, ожидалось 1500", *got.TotalKopecks)
	}
}

func TestChartExpensesNoExpensesInPeriod(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Без расходов", "Тест")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1)
	got, err := chartSvc(db).ChartExpensesByCategorySeries(bg, c.ID, "", 6)
	mustNoErr(t, err)
	if got.TotalKopecks == nil || *got.TotalKopecks != 0 || len(got.Items) != 0 {
		t.Errorf("без расходов: итог %v, статей %d; ожидался 0 и пусто (а не null)", got.TotalKopecks, len(got.Items))
	}
}

// ---- возраст дебиторки

func TestChartReceivablesAgingDemoAgainstDataset(t *testing.T) {
	db, id, ds := seedDemo(t)
	got, err := chartSvc(db).ChartReceivablesAgingSeries(bg, id)
	mustNoErr(t, err)

	// независимая классификация по числу дней просрочки на 29 сентября 2026
	type agg struct {
		sum int64
		n   int
	}
	want := map[string]*agg{}
	for _, k := range agingBucketOrder {
		want[k] = &agg{}
	}
	var total int64
	for _, r := range ds.Receivables {
		total += r.AmountKopecks
		key := BucketNoDueDate
		if r.DueDate != nil {
			days := int(demodata.AnchorToday.Sub(*r.DueDate).Hours() / 24)
			switch {
			case days <= 0:
				key = BucketCurrent
			case days <= 30:
				key = BucketOverdue1to30
			case days <= 60:
				key = BucketOverdue31to60
			default:
				key = BucketOverdue60Plus
			}
		}
		want[key].sum += r.AmountKopecks
		want[key].n++
	}
	if got.TotalKopecks != total {
		t.Errorf("итог %d, эталон %d", got.TotalKopecks, total)
	}
	var sum int64
	for i, k := range agingBucketOrder {
		b := got.Buckets[i]
		sum += b.AmountKopecks
		if b.Key != k || b.AmountKopecks != want[k].sum || b.Count != want[k].n {
			t.Errorf("корзина %d: %+v, эталон %s: %d (%d)", i, b, k, want[k].sum, want[k].n)
		}
	}
	if sum != got.TotalKopecks {
		t.Errorf("сумма корзин %d ≠ итог %d", sum, got.TotalKopecks)
	}
	// сходится с отчётом о дебиторке: просрочено = всё, кроме «не просрочено» и «без срока»
	over := got.Buckets[1].AmountKopecks + got.Buckets[2].AmountKopecks + got.Buckets[3].AmountKopecks
	if got.OverdueKopecks == nil || *got.OverdueKopecks != over {
		t.Errorf("просрочено %v, сумма просроченных корзин %d", got.OverdueKopecks, over)
	}
	if *got.Overdue60Kopecks != got.Buckets[3].AmountKopecks || *got.Overdue30Kopecks != got.Buckets[2].AmountKopecks+got.Buckets[3].AmountKopecks {
		t.Errorf("просрочка >30 %d и >60 %d не сходится с корзинами", *got.Overdue30Kopecks, *got.Overdue60Kopecks)
	}
	if got.Buckets[0].AmountKopecks == 0 {
		t.Errorf("в демо есть непросроченные долги (880 тыс. ₽), а корзина «не просрочено» пуста")
	}
}

// Границы корзин: срок сегодня — не просрочено, +1 день — 1–30, 30 — 1–30, 31 — 31–60, 60 — 31–60, 61 — больше 60.
func TestChartReceivablesAgingBucketBoundaries(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Границы", "Тест")
	asOf := date(2026, time.September, 29)
	snapshot(t, db, c.ID, asOf, 1)
	for i, off := range []int{+5, 0, -1, -30, -31, -60, -61} {
		d := asOf.AddDate(0, 0, off)
		receivable(t, db, c.ID, "К", int64(1)<<uint(i), &d)
	}
	got, err := chartSvc(db).ChartReceivablesAgingSeries(bg, c.ID)
	mustNoErr(t, err)
	want := map[string]int64{
		BucketCurrent:       1 + 2,
		BucketOverdue1to30:  4 + 8,
		BucketOverdue31to60: 16 + 32,
		BucketOverdue60Plus: 64,
	}
	for k, v := range want {
		if b := bucketOf(got, k); b.AmountKopecks != v {
			t.Errorf("%s: %d, ожидалось %d", k, b.AmountKopecks, v)
		}
	}
}

// ---- платежи на 30 дней

func TestChartPayments30dDemoAgainstDataset(t *testing.T) {
	db, id, ds := seedDemo(t)
	got, err := chartSvc(db).ChartPayments30dSeries(bg, id)
	mustNoErr(t, err)

	anchor := demodata.AnchorToday
	weeks := make([]int64, 5)
	unknown := make([]int, 5)
	var inWindowDeadlineAmounts int64
	for _, p := range ds.Payables {
		off := int(p.DueDate.Sub(anchor).Hours() / 24)
		if off >= 0 && off <= 30 {
			weeks[off/7] += p.AmountKopecks
		}
	}
	for _, d := range ds.Deadlines {
		off := int(d.DueDate.Sub(anchor).Hours() / 24)
		if off < 0 || off > 30 {
			continue
		}
		if d.AmountKopecks == nil {
			unknown[off/7]++
			continue
		}
		weeks[off/7] += *d.AmountKopecks
		inWindowDeadlineAmounts += *d.AmountKopecks
	}

	if len(got.Weeks) != 5 {
		t.Fatalf("недель %d, ожидалось 5", len(got.Weeks))
	}
	var total int64
	days := 0
	for i, w := range got.Weeks {
		total += w.AmountKopecks
		days += w.Days
		if w.AmountKopecks != weeks[i] || w.UnknownAmountCount != unknown[i] {
			t.Errorf("неделя %d (с %s): %d коп., %d без суммы; эталон %d, %d", i, w.From.Time().Format("2006-01-02"), w.AmountKopecks, w.UnknownAmountCount, weeks[i], unknown[i])
		}
		if want := anchor.AddDate(0, 0, 7*i); !w.From.Time().Equal(want) {
			t.Errorf("неделя %d начинается %s, ожидалось %s", i, w.From.Time().Format("2006-01-02"), want.Format("2006-01-02"))
		}
	}
	if days != 31 || got.Weeks[4].Days != 3 || got.Weeks[0].Days != 7 {
		t.Errorf("дней в неделях: всего %d, первая %d, последняя %d; ожидалось 31, 7, 3", days, got.Weeks[0].Days, got.Weeks[4].Days)
	}
	if !got.Weeks[4].To.Time().Equal(anchor.AddDate(0, 0, 30)) || strPtr(got.WindowTo) != "2026-10-29" || strPtr(got.WindowFrom) != "2026-09-29" {
		t.Errorf("окно %s…%s, последняя неделя до %s; ожидалось 2026-09-29…2026-10-29", strPtr(got.WindowFrom), strPtr(got.WindowTo), got.Weeks[4].To.Time().Format("2006-01-02"))
	}
	if got.TotalKopecks == nil || *got.TotalKopecks != total {
		t.Errorf("итог %v ≠ сумма столбцов %d", got.TotalKopecks, total)
	}
	if got.UnknownAmountCount != 1 {
		t.Errorf("сроков без суммы %d, ожидался 1 (РСВ и 6-НДФЛ)", got.UnknownAmountCount)
	}
	if *got.OverdueKopecks != 0 || got.OverdueCount != 0 || *got.UndatedKopecks != 0 || got.UndatedCount != 0 {
		t.Errorf("в демо нет просрочки и долгов без срока, а ответ: %d (%d), %d (%d)", *got.OverdueKopecks, got.OverdueCount, *got.UndatedKopecks, got.UndatedCount)
	}

	// сходится с отчётом о кредиторке: кредиторка окна + суммы сроков окна
	pay, err := chartSvc(db).Payables(bg, id)
	mustNoErr(t, err)
	if total != *pay.DueWithin30dKopecks+inWindowDeadlineAmounts {
		t.Errorf("столбцы %d ≠ кредиторка в окне %d + сроки с суммой %d", total, *pay.DueWithin30dKopecks, inWindowDeadlineAmounts)
	}
}

// Границы окна и особые случаи на синтетическом клиенте: просрочка отдельно, день 0, день 6/7, день 30 включительно, день 31
// за окном, без срока отдельно, срок без суммы в своей неделе.
func TestChartPayments30dBoundaries(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Платежи", "Тест")
	asOf := date(2026, time.September, 29)
	snapshot(t, db, c.ID, asOf, 1)
	at := func(off int) *time.Time { d := asOf.AddDate(0, 0, off); return &d }

	payable(t, db, c.ID, "просрочен", 1, at(-5))
	payable(t, db, c.ID, "сегодня", 10, at(0))
	payable(t, db, c.ID, "день 6", 100, at(6))
	payable(t, db, c.ID, "день 7", 1000, at(7))
	payable(t, db, c.ID, "день 30", 10_000, at(30))
	payable(t, db, c.ID, "день 31", 100_000, at(31))
	payable(t, db, c.ID, "без срока", 1_000_000, nil)
	amount := int64(50_000)
	deadline(t, db, c.ID, "с суммой", *at(14), &amount)
	deadline(t, db, c.ID, "без суммы", *at(30), nil)
	deadline(t, db, c.ID, "без суммы за окном", *at(31), nil)

	got, err := chartSvc(db).ChartPayments30dSeries(bg, c.ID)
	mustNoErr(t, err)
	want := []int64{10 + 100, 1000, 50_000, 0, 10_000}
	for i, w := range got.Weeks {
		if w.AmountKopecks != want[i] {
			t.Errorf("неделя %d: %d, ожидалось %d", i, w.AmountKopecks, want[i])
		}
	}
	if got.Weeks[4].UnknownAmountCount != 1 || got.Weeks[3].UnknownAmountCount != 0 || got.UnknownAmountCount != 1 {
		t.Errorf("без суммы: неделя 4 %d, неделя 3 %d, всего %d; ожидалось 1, 0, 1", got.Weeks[4].UnknownAmountCount, got.Weeks[3].UnknownAmountCount, got.UnknownAmountCount)
	}
	if *got.TotalKopecks != 10+100+1000+50_000+10_000 {
		t.Errorf("итог %d", *got.TotalKopecks)
	}
	if *got.OverdueKopecks != 1 || got.OverdueCount != 1 {
		t.Errorf("просрочено %d (%d), ожидалось 1 (1): в первый столбец оно не входит", *got.OverdueKopecks, got.OverdueCount)
	}
	if *got.UndatedKopecks != 1_000_000 || got.UndatedCount != 1 {
		t.Errorf("без срока %d (%d), ожидалось 1 000 000 (1)", *got.UndatedKopecks, got.UndatedCount)
	}
}

// ---- чужой клиент

func TestChartsIgnoreOtherClients(t *testing.T) {
	db, id, ds := seedDemo(t)
	svc := chartSvc(db)
	before := chartsSnapshot(t, svc, id)

	other := testutil.CreateClient(t, db, "Чужой", "Другое")
	snapshot(t, db, other.ID, date(2026, time.September, 30), 999_999_999) // позже снимков демо-клиента: ловит чтение чужих строк
	snapshot(t, db, other.ID, date(2026, time.August, 31), 888_888_888)
	incomeRow(t, db, other.ID, 777_777, date(2026, time.September, 10))
	expense(t, db, other.ID, "Чужая статья", 555_555, date(2026, time.September, 11))
	d := date(2026, time.September, 1)
	receivable(t, db, other.ID, "Чужой должник", 444_444, &d)
	payable(t, db, other.ID, "Чужой кредитор", 333_333, &d)
	deadline(t, db, other.ID, "Чужой срок", date(2026, time.October, 5), nil)

	after := chartsSnapshot(t, svc, id)
	if before != after {
		t.Fatalf("данные другого клиента изменили графики демо-клиента:\nдо:    %s\nпосле: %s", before, after)
	}
	_ = ds

	// а другому клиенту видны только его данные
	b, err := svc.ChartBalanceSeries(bg, other.ID, "", 2)
	mustNoErr(t, err)
	if *b.BalanceKopecks != 999_999_999 || *b.Points[0].ValueKopecks != 888_888_888 {
		t.Errorf("графики другого клиента: %v, %v", *b.BalanceKopecks, b.Points)
	}
}

// chartsSnapshot — все пять метрик демо-клиента одной строкой JSON (для сравнения до и после).
func chartsSnapshot(t *testing.T, svc *Service, id uuid.UUID) string {
	t.Helper()
	var parts []any
	b, err := svc.ChartBalanceSeries(bg, id, "", 24)
	mustNoErr(t, err)
	cf, err := svc.ChartCashflowSeries(bg, id, "", 24)
	mustNoErr(t, err)
	ex, err := svc.ChartExpensesByCategorySeries(bg, id, "", 10)
	mustNoErr(t, err)
	ag, err := svc.ChartReceivablesAgingSeries(bg, id)
	mustNoErr(t, err)
	pm, err := svc.ChartPayments30dSeries(bg, id)
	mustNoErr(t, err)
	parts = append(parts, b, cf, ex, ag, pm)
	raw, err := json.Marshal(parts)
	mustNoErr(t, err)
	return string(raw)
}

// Каждая метрика читает всё через транзакцию readSnapshot (as_of, data_from и суммы из одного среза БД). Техника та же, что у
// TestExpensesAndProfitQueryOnlyThroughTheTransaction: GORM-callback на Query, Row и Raw смотрит, через что идёт запрос.
func TestChartsQueryOnlyThroughTheTransaction(t *testing.T) {
	db, clientID, _ := seedDemo(t)

	var inTx, viaPool int
	record := func(g *gorm.DB) {
		if _, ok := g.Statement.ConnPool.(*sql.Tx); ok {
			inTx++
		} else {
			viaPool++
		}
	}
	const name = "test:charts_conn_pool"
	for kind, register := range map[string]func(string, func(*gorm.DB)) error{
		"query": db.Callback().Query().Register,
		"row":   db.Callback().Row().Register,
		"raw":   db.Callback().Raw().Register,
	} {
		if err := register(name, record); err != nil {
			t.Fatalf("callback %s: %v", kind, err)
		}
	}

	s := chartSvc(db)
	// контроль: запрос вне транзакции callback видит как запрос через пул
	if _, _, err := s.AsOf(bg, clientID); err != nil {
		t.Fatal(err)
	}
	if viaPool == 0 {
		t.Fatal("callback не отличает запрос через пул от запроса в транзакции")
	}

	for label, call := range map[string]func() error{
		"balance":              func() error { _, err := s.ChartBalanceSeries(bg, clientID, "", 6); return err },
		"cashflow":             func() error { _, err := s.ChartCashflowSeries(bg, clientID, "", 6); return err },
		"expenses_by_category": func() error { _, err := s.ChartExpensesByCategorySeries(bg, clientID, "", 6); return err },
		"receivables_aging":    func() error { _, err := s.ChartReceivablesAgingSeries(bg, clientID); return err },
		"payments_30d":         func() error { _, err := s.ChartPayments30dSeries(bg, clientID); return err },
		"receivables_debtors": func() error {
			_, err := s.ChartReceivablesDebtorsSeries(bg, clientID, BucketOverdue1to30)
			return err
		},
	} {
		inTx, viaPool = 0, 0
		if err := call(); err != nil {
			t.Fatalf("%s: %v", label, err)
		}
		if viaPool != 0 {
			t.Errorf("%s: %d запросов прошли мимо транзакции (через пул)", label, viaPool)
		}
		if inTx == 0 {
			t.Errorf("%s: ни одного запроса внутри транзакции", label)
		}
	}
}
