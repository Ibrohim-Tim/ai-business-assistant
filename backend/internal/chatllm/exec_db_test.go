package chatllm

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// Тесты исполнителя на демо-датасете в тестовой базе: числа сверяются с расчётом по строкам генератора (support_test.go).

func typicalCalls() []Resolved {
	return []Resolved{
		{Tool: ToolBalance},
		{Tool: ToolBalanceSeries, Period: "this_month", Months: 6},
		{Tool: ToolCashflow, Period: "last_month", Months: 6},
		{Tool: ToolExpenses, Period: "this_month"},
		{Tool: ToolIncome, Period: "last_month"},
		{Tool: ToolProfit, Period: "this_month"},
		{Tool: ToolReceivables},
		{Tool: ToolReceivables, Focus: "overdue"},
		{Tool: ToolPayables},
		{Tool: ToolPayables, Focus: "overdue"},
		{Tool: ToolPayables, Focus: "due_week"},
		{Tool: ToolDeadlines},
		{Tool: ToolRunway},
		{Tool: ToolOverview},
		{Tool: ToolCompare, Metric: "expenses", PeriodA: "this_month", PeriodB: "last_month"},
		{Tool: ToolChart, Metric: "expenses_by_category", Period: "last_month", Top: 6},
		{Tool: ToolChart, Metric: "receivables_aging"},
		{Tool: ToolChart, Metric: "payments_30d"},
		{Tool: ToolChart, Metric: "receivables_debtors", Bucket: "overdue_1_30"},
		{Tool: ToolChart, Metric: "balance", Period: "this_month", Months: 3},
		{Tool: ToolChart, Metric: "cashflow", Period: "this_month", Months: 3},
	}
}

func TestБДВсеИнструментыМаскируютИмена(t *testing.T) {
	db, id, ds := seedDemo(t)
	m := newIndep(ds)
	ex := NewExecutor(backendOf(db))
	today := m.asOf.AddDate(0, 0, 1)
	names := m.counterparties()
	if len(names) < 8 {
		t.Fatalf("в демо-данных мало контрагентов: %d", len(names))
	}
	nm := NewNamer()
	outs, err := ex.Run(context.Background(), id, typicalCalls(), nm, true, today)
	if err != nil {
		t.Fatal(err)
	}
	for i, o := range outs {
		call := typicalCalls()[i]
		if o.Empty || len(o.Blocks) == 0 || len(o.Lines) == 0 || o.AsOf == nil || !o.AsOf.Equal(m.asOf) {
			t.Errorf("%s %+v: пустой результат %+v", call.Tool, call, o)
		}
		if o.DataLine != "Данные на "+format.LongDate(m.asOf) {
			t.Errorf("%s: строка данных %q", call.Tool, o.DataLine)
		}
		for _, l := range o.Lines {
			for _, name := range names {
				if strings.Contains(l, name) {
					t.Errorf("%s: в строке для модели настоящее имя %q: %q", call.Tool, name, l)
				}
			}
		}
	}
	// в блоках для экрана имена настоящие, в строках для модели токены
	rec := outs[6]
	var shown []string
	for _, b := range rec.Blocks {
		for _, it := range b.Items {
			shown = append(shown, it.Name)
		}
	}
	if len(shown) == 0 {
		t.Fatal("в списке дебиторов нет строк")
	}
	for _, n := range shown {
		if !contains(names, n) {
			t.Errorf("в блоке имя %q не из данных", n)
		}
	}
	tokens := 0
	for _, l := range rec.Lines {
		if strings.Contains(l, "Контрагент №") {
			tokens++
		}
	}
	if tokens != len(shown) {
		t.Errorf("токенов в строках %d, строк в блоке %d", tokens, len(shown))
	}
	// токены сквозные: один контрагент в дебиторке и кредиторке получает один и тот же токен
	for _, n := range names {
		if nm.Token(KindCounterparty, n) == "" {
			t.Errorf("контрагент %q не в таблице имён", n)
		}
	}
}

func contains(list []string, s string) bool {
	for _, x := range list {
		if x == s {
			return true
		}
	}
	return false
}

func TestБДБезСтрокДляМоделиСтрокНет(t *testing.T) {
	db, id, ds := seedDemo(t)
	m := newIndep(ds)
	ex := NewExecutor(backendOf(db))
	outs, err := ex.Run(context.Background(), id, typicalCalls(), NewNamer(), false, m.asOf.AddDate(0, 0, 1))
	if err != nil {
		t.Fatal(err)
	}
	for i, o := range outs {
		if len(o.Lines) != 0 {
			t.Errorf("%s: в режиме planner строки для модели не строятся: %q", typicalCalls()[i].Tool, o.Lines)
		}
		if len(o.Blocks) == 0 {
			t.Errorf("%s: блоков нет", typicalCalls()[i].Tool)
		}
	}
}

func lineWith(o Output, sub string) bool {
	for _, l := range o.Lines {
		if strings.Contains(l, sub) {
			return true
		}
	}
	return false
}

func TestБДЧислаИнструментовПротивНезависимогоРасчёта(t *testing.T) {
	db, id, ds := seedDemo(t)
	m := newIndep(ds)
	ex := NewExecutor(backendOf(db))
	today := m.asOf.AddDate(0, 0, 1)
	run := func(c Resolved) Output {
		outs, err := ex.Run(context.Background(), id, []Resolved{c}, NewNamer(), true, today)
		if err != nil || len(outs) != 1 || outs[0].Empty {
			t.Fatalf("%+v: %+v, %v", c, outs, err)
		}
		return outs[0]
	}

	if o := run(Resolved{Tool: ToolBalance}); !lineWith(o, format.Rubles(m.balance())) {
		t.Errorf("остаток: нет %s в %q", format.Rubles(m.balance()), o.Lines)
	}

	thisFrom, thisTo := m.month(0)
	lastFrom, lastTo := m.month(-1)
	expThis, catsThis := m.expenses(thisFrom, thisTo)
	expLast, _ := m.expenses(lastFrom, lastTo)
	incLast := m.income(lastFrom, lastTo)
	incThis := m.income(thisFrom, thisTo)

	o := run(Resolved{Tool: ToolExpenses, Period: "this_month"})
	if !lineWith(o, format.Rubles(expThis)) {
		t.Errorf("расходы этого месяца: нет %s", format.Rubles(expThis))
	}
	for _, s := range sortedSums(catsThis)[:3] {
		if !lineWith(o, s.name) || !lineWith(o, format.Rubles(s.amount)) {
			t.Errorf("статья %s %s не в строках", s.name, format.Rubles(s.amount))
		}
	}
	if o := run(Resolved{Tool: ToolIncome, Period: "last_month"}); !lineWith(o, format.Rubles(incLast)) {
		t.Errorf("выручка прошлого месяца: нет %s", format.Rubles(incLast))
	}
	profit := incThis - expThis
	want := format.Rubles(profit)
	if profit < 0 {
		want = format.Rubles(-profit)
	}
	if o := run(Resolved{Tool: ToolProfit, Period: "this_month"}); !lineWith(o, want) {
		t.Errorf("прибыль: нет %s", want)
	}

	// сравнение периодов: значения обоих периодов и разница считаются кодом
	o = run(Resolved{Tool: ToolCompare, Metric: "expenses", PeriodA: "this_month", PeriodB: "last_month"})
	diff := expThis - expLast
	for _, w := range []string{format.Rubles(expThis), format.Rubles(expLast), signedRub(diff)} {
		if !lineWith(o, w) {
			t.Errorf("сравнение: нет %q в %q", w, o.Lines)
		}
	}
	base := expLast
	if base < 0 {
		base = -base
	}
	pct, _ := format.WholePercent(int(diff * 10000 / base))
	if !lineWith(o, "("+pct+")") {
		t.Errorf("сравнение: нет процента %s в %q", pct, o.Lines)
	}
	if !lineWith(o, "ещё не закончился") {
		t.Errorf("текущий месяц не закончен, а замечания нет: %q", o.Lines)
	}
	o = run(Resolved{Tool: ToolCompare, Metric: "income", PeriodA: "last_month", PeriodB: "this_month"})
	if !lineWith(o, format.Rubles(incLast)) || !lineWith(o, format.Rubles(incThis)) {
		t.Errorf("сравнение выручки: %q", o.Lines)
	}
}

func TestБДСтатьяРасходов(t *testing.T) {
	db, id, ds := seedDemo(t)
	m := newIndep(ds)
	ex := NewExecutor(backendOf(db))
	today := m.asOf.AddDate(0, 0, 1)
	from, to := m.month(-1)
	total, cats := m.expenses(from, to)
	top := sortedSums(cats)[0]
	for _, spelled := range []string{top.name, strings.ToUpper(top.name), "  " + top.name + " "} {
		outs, err := ex.Run(context.Background(), id, []Resolved{{Tool: ToolExpenses, Period: "last_month", Category: spelled}}, NewNamer(), true, today)
		if err != nil || outs[0].Empty {
			t.Fatalf("%q: %+v, %v", spelled, outs, err)
		}
		o := outs[0]
		if o.Blocks[0].Value != format.Rubles(top.amount) || !strings.Contains(o.Blocks[0].Label, top.name) {
			t.Errorf("%q: заголовок %+v, ждали %s", spelled, o.Blocks[0], format.Rubles(top.amount))
		}
		share := int(top.amount * 10000 / total)
		if !lineWith(o, "Доля в расходах периода: "+format.Percent(share)) {
			t.Errorf("доля %d б.п. не в строках %q", share, o.Lines)
		}
	}
	outs, err := ex.Run(context.Background(), id, []Resolved{{Tool: ToolExpenses, Period: "last_month", Category: "Несуществующая статья"}}, NewNamer(), true, today)
	if err != nil || !outs[0].Empty || outs[0].Message != noCategoryText {
		t.Errorf("неизвестная статья: %+v, %v", outs, err)
	}
}

func TestБДГрафикиОтдаютДанныеРядаИПодпись(t *testing.T) {
	db, id, ds := seedDemo(t)
	m := newIndep(ds)
	ex := NewExecutor(backendOf(db))
	today := m.asOf.AddDate(0, 0, 1)
	outs, err := ex.Run(context.Background(), id, []Resolved{
		{Tool: ToolBalanceSeries, Period: "this_month", Months: 3},
		{Tool: ToolChart, Metric: "receivables_debtors", Bucket: "overdue_1_30"},
	}, NewNamer(), true, today)
	if err != nil {
		t.Fatal(err)
	}
	for _, o := range outs {
		var chart *ChartBlock
		for _, b := range o.Blocks {
			if b.Type == "chart" {
				chart = b.Chart
			}
		}
		if chart == nil || chart.Caption == "" || chart.Spoken == "" || len(chart.Data) == 0 {
			t.Fatalf("%s: блок графика %+v", o.Tool, chart)
		}
		var decoded map[string]any
		if err := json.Unmarshal(chart.Data, &decoded); err != nil || decoded["metric"] != chart.Metric {
			t.Errorf("%s: данные ряда: %v %v", o.Tool, decoded["metric"], err)
		}
	}
	if got := outs[0].Blocks[0].Chart.Params; got["months"] != "3" || got["period"] != "this_month" {
		t.Errorf("параметры графика: %v", got)
	}
	// ряд остатка: на конец месяца должны быть три точки со значениями из базы
	pts := 0
	for _, l := range outs[0].Lines {
		if strings.HasPrefix(l, "Остаток на конец месяца, ") {
			pts++
		}
	}
	if pts != 3 {
		t.Errorf("точек ряда в строках %d, ждали 3: %q", pts, outs[0].Lines)
	}
}

func TestБДПустойКлиентБезДанных(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Пустой клиент", "")
	ex := NewExecutor(backendOf(db))
	outs, err := ex.Run(context.Background(), c.ID, typicalCalls(), NewNamer(), true, testutilToday())
	if err != nil {
		t.Fatal(err)
	}
	for i, o := range outs {
		if !o.Empty || o.Message == "" || len(o.Blocks) != 1 || o.Blocks[0].Type != "notes" {
			t.Errorf("%s: у клиента без данных результат не пустой: %+v", typicalCalls()[i].Tool, o)
		}
		for _, l := range o.Lines {
			if strings.ContainsAny(l, "0123456789") {
				t.Errorf("%s: в тексте «данных нет» цифры: %q", typicalCalls()[i].Tool, l)
			}
		}
	}
}

// Данные одного клиента не попадают в результаты другого: результаты привязаны к клиенту из токена.
func TestБДИзоляцияКлиентов(t *testing.T) {
	db, id, ds := seedDemo(t)
	other := testutil.CreateClient(t, db, "Другой клиент", "")
	m := newIndep(ds)
	ex := NewExecutor(backendOf(db))
	today := m.asOf.AddDate(0, 0, 1)
	mine, err := ex.Run(context.Background(), id, []Resolved{{Tool: ToolBalance}}, NewNamer(), true, today)
	if err != nil || mine[0].Empty {
		t.Fatal(mine, err)
	}
	theirs, err := ex.Run(context.Background(), other.ID, []Resolved{{Tool: ToolBalance}}, NewNamer(), true, today)
	if err != nil || !theirs[0].Empty {
		t.Fatalf("у другого клиента данных нет, а результат %+v, %v", theirs, err)
	}
	if lineWith(theirs[0], format.Rubles(m.balance())) {
		t.Error("остаток первого клиента виден второму")
	}
}

type failingBackend struct {
	Backend
	failAfter string
	err       error
}

func (f failingBackend) Balance(ctx context.Context, id uuid.UUID) (reports.BalanceReport, error) {
	if f.failAfter == "balance" {
		return reports.BalanceReport{}, f.err
	}
	return f.Backend.Balance(ctx, id)
}

func (f failingBackend) Receivables(ctx context.Context, id uuid.UUID) (reports.ReceivablesReport, error) {
	if f.failAfter == "receivables" {
		return reports.ReceivablesReport{}, f.err
	}
	return f.Backend.Receivables(ctx, id)
}

func (f failingBackend) ChartCashflowSeries(ctx context.Context, id uuid.UUID, p string, n int) (reports.CashflowChart, error) {
	if f.failAfter == "cashflow" {
		return reports.CashflowChart{}, f.err
	}
	return f.Backend.ChartCashflowSeries(ctx, id, p, n)
}

func TestБДОшибкиОтчётовНеСкрываются(t *testing.T) {
	db, id, ds := seedDemo(t)
	today := newIndep(ds).asOf.AddDate(0, 0, 1)
	boom := errors.New("база недоступна")
	for _, c := range []struct {
		fail  string
		calls []Resolved
		lines bool
	}{
		{"balance", []Resolved{{Tool: ToolBalance}}, false},
		{"receivables", []Resolved{{Tool: ToolBalance}}, true}, // имена контрагентов читаются до инструментов
		{"cashflow", []Resolved{{Tool: ToolCashflow, Period: "this_month", Months: 3}}, false},
	} {
		ex := NewExecutor(failingBackend{Backend: backendOf(db), failAfter: c.fail, err: boom})
		if _, err := ex.Run(context.Background(), id, c.calls, NewNamer(), c.lines, today); !errors.Is(err, boom) {
			t.Errorf("отказ %s: ошибка %v", c.fail, err)
		}
	}
	if _, err := NewExecutor(backendOf(db)).Run(context.Background(), id, []Resolved{{Tool: "get_clients"}}, NewNamer(), false, today); !errors.Is(err, ErrUnknownTool) {
		t.Errorf("неизвестный инструмент в исполнителе: %v", err)
	}
}

// Параметры графика попадают в блок так, как их запросили: приложение открывает подробности с теми же параметрами.
func TestБДПараметрыГрафиковВБлоке(t *testing.T) {
	db, id, ds := seedDemo(t)
	today := newIndep(ds).asOf.AddDate(0, 0, 1)
	ex := NewExecutor(backendOf(db))
	outs, err := ex.Run(context.Background(), id, []Resolved{
		{Tool: ToolChart, Metric: "expenses_by_category", Period: "last_month", Top: 4},
		{Tool: ToolChart, Metric: "receivables_debtors", Bucket: "overdue_1_30"},
		{Tool: ToolCashflow, Period: "this_month", Months: 5},
	}, NewNamer(), false, today)
	if err != nil {
		t.Fatal(err)
	}
	want := []map[string]string{
		{"period": "last_month", "top": "4"}, {"bucket": "overdue_1_30"}, {"period": "this_month", "months": "5"},
	}
	for i, o := range outs {
		got := o.Blocks[0].Chart.Params
		if len(got) != len(want[i]) {
			t.Errorf("%s: параметры %v, ждали %v", o.Tool, got, want[i])
		}
		for k, v := range want[i] {
			if got[k] != v {
				t.Errorf("%s: параметр %s=%q, ждали %q", o.Tool, k, got[k], v)
			}
		}
	}
}

// Изъятия из кассы: у демо-клиента строк нет (ответ «в данных нет», не ноль); при строках суммы месяца и окна и пояснение берутся из таблицы,
// прочие движения и чужой клиент в ответ не попадают; отрицательное нетто это «внесено».
func TestБДИнструментИзъятий(t *testing.T) {
	db, id, ds := seedDemo(t)
	m := newIndep(ds)
	ex := NewExecutor(backendOf(db))
	today := m.asOf.AddDate(0, 0, 1)
	run := func(c Resolved) Output {
		t.Helper()
		outs, err := ex.Run(context.Background(), id, []Resolved{c}, NewNamer(), true, today)
		if err != nil || len(outs) != 1 {
			t.Fatalf("%v %v", outs, err)
		}
		return outs[0]
	}
	if o := run(Resolved{Tool: ToolWithdrawals, Period: "this_month"}); !o.Empty || o.Message != noWithdrawalsText {
		t.Errorf("у демо-клиента изъятий нет: %+v", o)
	}
	// клиент без снимков остатка: «данных пока нет», а не «изъятий нет»
	fresh := testutil.CreateClient(t, db, "Без данных", "")
	if outs, err := ex.Run(context.Background(), fresh.ID, []Resolved{{Tool: ToolWithdrawals, Period: "this_month"}}, NewNamer(), true, today); err != nil || len(outs) != 1 || !outs[0].Empty || outs[0].Message != noDataMessage {
		t.Errorf("клиент без данных: %+v %v", outs, err)
	}
	other := testutil.CreateClient(t, db, "Чужой", "")
	first := time.Date(m.asOf.Year(), m.asOf.Month(), 1, 0, 0, 0, 0, time.UTC)
	// в демо выплаты собственнику записаны прочими движениями: тест кладёт свою строку этого вида, прежние убираются
	if err := db.Where("client_id = ? AND kind = ?", id, models.WithdrawalOtherMovement).Delete(&models.CashWithdrawal{}).Error; err != nil {
		t.Fatal(err)
	}
	rows := []models.CashWithdrawal{
		{ClientID: id, Month: first, Kind: models.WithdrawalCashNotBooked, AmountKopecks: 250_000_00},
		{ClientID: id, Month: first.AddDate(0, -1, 0), Kind: models.WithdrawalCashNotBooked, AmountKopecks: 100_000_00},
		{ClientID: id, Month: first, Kind: models.WithdrawalOtherMovement, AmountKopecks: 9_000_000_00},
		{ClientID: other.ID, Month: first, Kind: models.WithdrawalCashNotBooked, AmountKopecks: 7_000_000_00},
	}
	if err := db.Create(&rows).Error; err != nil {
		t.Fatal(err)
	}
	o := run(Resolved{Tool: ToolWithdrawals, Period: "this_month"})
	text := strings.Join(o.Lines, "\n")
	for _, want := range []string{"Изъято из кассы", format.Rubles(250_000_00), "Касса, не оформлено: " + format.Rubles(250_000_00), "за 3" + "\u00a0" + "месяца", reports.WithdrawalsExplanation} {
		if !strings.Contains(text, want) {
			t.Errorf("в строках нет %q:\n%s", want, text)
		}
	}
	for _, bad := range []string{format.Rubles(9_000_000_00), format.Rubles(7_000_000_00)} {
		if strings.Contains(text, bad) {
			t.Errorf("в ответ попала чужая или прочая сумма %q", bad)
		}
	}
	if o.Empty || len(o.Blocks) != 2 || o.Blocks[0].Value != format.Rubles(250_000_00) {
		t.Errorf("блоки: %+v", o.Blocks)
	}
	if err := db.Model(&models.CashWithdrawal{}).Where("client_id = ? AND month = ? AND kind = ?", id, first, models.WithdrawalCashNotBooked).Update("amount_kopecks", -40_000_00).Error; err != nil {
		t.Fatal(err)
	}
	o = run(Resolved{Tool: ToolWithdrawals, Period: "this_month"})
	if !strings.Contains(strings.Join(o.Lines, "\n"), "Внесено в кассу") || o.Blocks[0].Value != format.Rubles(40_000_00) {
		t.Errorf("отрицательное нетто: %+v", o.Blocks)
	}
	// в месяце периода изъятий нет, но в окне из трёх месяцев есть: ответ не пустой, месяц показан нулём, окно названо
	if err := db.Where("client_id = ? AND month = ?", id, first).Delete(&models.CashWithdrawal{}).Error; err != nil {
		t.Fatal(err)
	}
	o = run(Resolved{Tool: ToolWithdrawals, Period: "this_month"})
	if o.Empty || o.Blocks[0].Value != format.Rubles(0) || !strings.Contains(strings.Join(o.Lines, "\n"), format.RublesShort(100_000_00)) || !strings.HasPrefix(o.Blocks[0].Label, "Изъято из кассы") {
		t.Errorf("месяц пуст, окно нет: %+v", o)
	}
}

// В боевом сервере «Кто должен» считает сервис «Долгов» (хук AgingByAge): инструмент `show_chart` отдаёт корзины возраста счетов, а текст
// подписи берёт у графика, а не пересчитывает.
func TestБДГрафикКтоДолженБерётКорзиныВозрастаИзХука(t *testing.T) {
	db, id, ds := seedDemo(t)
	m := newIndep(ds)
	svc := &reports.Service{DB: db}
	asOf := reports.NewDate(m.asOf)
	overdue := int64(0)
	buckets := []reports.AgingBucket{{Key: "0_30", AmountKopecks: 700, Count: 1}, {Key: "31_60"}, {Key: "61_90"}, {Key: "91_180"}, {Key: "181_365"}, {Key: "365_plus"}, {Key: "no_date"}}
	want := reports.AgingChartByAge(&asOf, 700, &overdue, buckets)
	svc.AgingByAge = func(context.Context, uuid.UUID) (reports.AgingChart, error) { return want, nil }
	out, err := NewExecutor(svc).Run(context.Background(), id, []Resolved{{Tool: ToolChart, Metric: "receivables_aging"}}, NewNamer(), false, m.asOf.AddDate(0, 0, 1))
	if err != nil || len(out) != 1 {
		t.Fatalf("%v, %d", err, len(out))
	}
	var chart *ChartBlock
	for _, b := range out[0].Blocks {
		if b.Chart != nil {
			chart = b.Chart
		}
	}
	if chart == nil || chart.Metric != reports.ChartReceivablesAging || chart.Caption != want.SummaryText || chart.Spoken != want.SpeechText {
		t.Fatalf("блок графика: %+v", chart)
	}
	var got struct {
		Buckets      []struct{ Key string }
		TotalKopecks int64 `json:"total_kopecks"`
	}
	if err := json.Unmarshal(chart.Data, &got); err != nil {
		t.Fatal(err)
	}
	if len(got.Buckets) != 7 || got.Buckets[0].Key != "0_30" || got.Buckets[6].Key != "no_date" || got.TotalKopecks != 700 {
		t.Fatalf("корзины: %+v", got.Buckets)
	}
}
