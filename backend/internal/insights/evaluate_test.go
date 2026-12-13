package insights

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"log"
	"os"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/forecast"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// evFake — подставные отчёты: помнит вызовы, умеет отдавать ошибку и «сдвигать»
// as_of на день вперёд у первых n вызовов (синхронизация посередине сбора).
type evFake struct {
	balance     reports.BalanceReport
	receivables reports.ReceivablesReport
	payables    reports.PayablesReport
	deadlines   reports.DeadlinesReport
	profit      map[string]reports.ProfitReport
	expenses    map[string]reports.ExpensesReport
	fail        map[string]error
	failFrom    map[string]int // имя вызова → с какого по счёту вызова он отдаёт ошибку
	skew        map[string]int
	calls       []string
}

// enter записывает вызов и говорит, надо ли сдвинуть as_of и вернуть ли ошибку.
func (f *evFake) enter(name string) (skewed bool, err error) {
	f.calls = append(f.calls, name)
	n := 0
	for _, c := range f.calls {
		if c == name {
			n++
		}
	}
	err = f.fail[name]
	if from := f.failFrom[name]; from > 0 && n >= from {
		err = errors.New("fake: отказ при повторном вызове " + name)
	}
	return f.skew[name] >= n, err
}

func (f *evFake) count(name string) int {
	n := 0
	for _, c := range f.calls {
		if c == name {
			n++
		}
	}
	return n
}

func evShift(d *reports.Date, skewed bool) *reports.Date {
	if d == nil || !skewed {
		return d
	}
	x := reports.Date(time.Time(*d).AddDate(0, 0, 1))
	return &x
}

func (f *evFake) Balance(_ context.Context, _ uuid.UUID) (reports.BalanceReport, error) {
	skewed, err := f.enter("Balance")
	r := f.balance
	r.AsOf = evShift(r.AsOf, skewed)
	return r, err
}

func (f *evFake) Receivables(_ context.Context, _ uuid.UUID) (reports.ReceivablesReport, error) {
	skewed, err := f.enter("Receivables")
	r := f.receivables
	r.AsOf = evShift(r.AsOf, skewed)
	return r, err
}

func (f *evFake) Payables(_ context.Context, _ uuid.UUID) (reports.PayablesReport, error) {
	skewed, err := f.enter("Payables")
	r := f.payables
	r.AsOf = evShift(r.AsOf, skewed)
	return r, err
}

func (f *evFake) Deadlines(_ context.Context, _ uuid.UUID) (reports.DeadlinesReport, error) {
	skewed, err := f.enter("Deadlines")
	r := f.deadlines
	r.AsOf = evShift(r.AsOf, skewed)
	return r, err
}

// Forecast — прогноз на 30 дней теми же правилами движка по известным долгам и налогам фикстуры (без поступлений и регулярных платежей).
func (f *evFake) Forecast(_ context.Context, _ uuid.UUID, horizon int) (reports.ForecastReport, error) {
	skewed, err := f.enter("Forecast")
	if err != nil || f.balance.AsOf == nil {
		return reports.ForecastReport{AsOf: evShift(f.balance.AsOf, skewed), Horizon: horizon}, err
	}
	in := forecast.Input{AsOf: f.balance.AsOf.Time(), Balance: f.balance.BalanceKopecks, Horizon: horizon}
	for _, p := range f.payables.Items {
		pp := forecast.Payable{Supplier: p.Counterparty, Amount: p.AmountKopecks}
		if p.DueDate != nil {
			pp.Due = p.DueDate.Time()
		}
		in.Payables = append(in.Payables, pp)
	}
	for _, d := range f.deadlines.Items {
		in.Deadlines = append(in.Deadlines, forecast.Deadline{Label: d.Title, Due: d.DueDate.Time(), Amount: d.AmountKopecks})
	}
	res, err := forecast.Run(in)
	bal := f.balance.BalanceKopecks
	return reports.ForecastReport{AsOf: evShift(f.balance.AsOf, skewed), Horizon: horizon, BalanceKopecks: &bal, Result: res}, err
}

func (f *evFake) Profit(_ context.Context, _ uuid.UUID, period string) (reports.ProfitReport, error) {
	skewed, err := f.enter("Profit:" + period)
	r, ok := f.profit[period]
	if !ok && err == nil {
		err = fmt.Errorf("fake: неожиданный Profit(%q)", period)
	}
	r.AsOf = evShift(r.AsOf, skewed)
	return r, err
}

func (f *evFake) Expenses(_ context.Context, _ uuid.UUID, period string) (reports.ExpensesReport, error) {
	skewed, err := f.enter("Expenses:" + period)
	r, ok := f.expenses[period]
	if !ok && err == nil {
		err = fmt.Errorf("fake: неожиданный Expenses(%q)", period)
	}
	r.AsOf = evShift(r.AsOf, skewed)
	return r, err
}

// evMonthKey — ключ месяца asOf, сдвинутого на delta месяцев.
func evMonthKey(asOf reports.Date, delta int) string {
	t := asOf.Time()
	return time.Date(t.Year(), t.Month()+time.Month(delta), 1, 0, 0, 0, 0, time.UTC).Format("2006-01")
}

// evExpenses — отчёт о расходах на as_of asOf.
func evExpenses(asOf reports.Date, key string, partial bool, prevKey string, cats ...reports.ExpenseCategory) reports.ExpensesReport {
	r := expReport(key, partial, prevKey, cats...)
	a := asOf
	r.AsOf = &a
	return r
}

// evHealthy — клиент без единой проблемы на as_of asOf: все правила оценены, флагов нет.
func evHealthy(asOf reports.Date) *evFake {
	a := func() *reports.Date { x := asOf; return &x }
	cur, prev, yearAgo := evMonthKey(asOf, 0), evMonthKey(asOf, -1), evMonthKey(asOf, -12)
	stable := cat("Аренда", rub(100), rub(100))

	var months []reports.ProfitMonth
	for d := -5; d <= -1; d++ {
		months = append(months, rwMonth(evMonthKey(asOf, d), 31_000, 100))
	}
	partial := rwMonth(cur, 10_000, 50)
	partial.Partial = true

	f := &evFake{
		balance:     reports.BalanceReport{AsOf: a(), BalanceKopecks: rub(5_000_000), Change30dKopecks: ptrK(1)},
		receivables: reports.ReceivablesReport{AsOf: a()},
		payables:    reports.PayablesReport{AsOf: a()},
		deadlines:   reports.DeadlinesReport{AsOf: a()},
		profit:      map[string]reports.ProfitReport{"": {AsOf: a(), DataFrom: &evDataFrom, Months: append(months, partial)}},
		expenses: map[string]reports.ExpensesReport{
			"":      evExpenses(asOf, cur, true, prev, stable),
			prev:    evExpenses(asOf, prev, false, evMonthKey(asOf, -2), stable),
			yearAgo: evExpenses(asOf, yearAgo, false, evMonthKey(asOf, -13), stable),
		},
		fail:     map[string]error{},
		failFrom: map[string]int{},
		skew:     map[string]int{},
	}
	// Прошлые годы для сезонного правила (нужны только в окне): рост выручки, не спад.
	for _, period := range SeasonalPriorPeriods(asOf.Time(), 2) {
		t, _ := time.Parse("2006-01", period)
		prevKey := t.AddDate(0, -1, 0).Format("2006-01")
		f.profit[period] = srPrior(prevKey, rub(1000), period, rub(1020))
	}
	return f
}

// evDataFrom — первый день данных здорового клиента: намного раньше любого периода, покрытие полное.
var evDataFrom = exDataFrom

var (
	evD15 = srDate(2026, time.September, 15) // вне окна сезонного правила
	evD29 = srDate(2026, time.September, 29) // в окне
)

// evRunLogged вызывает Evaluate и возвращает то, что он написал в лог.
func evRunLogged(t *testing.T, f Reports) (Evaluation, string) {
	t.Helper()
	var buf bytes.Buffer
	log.SetOutput(&buf)
	defer log.SetOutput(os.Stderr)
	ev, err := Evaluate(context.Background(), f, uuid.New())
	if err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	return ev, buf.String()
}

// evRun — как evRunLogged, но паника правила считается ошибкой теста: иначе
// правило, упавшее из-за неверной фикстуры, молча выглядело бы «не оценённым».
func evRun(t *testing.T, f Reports) Evaluation {
	t.Helper()
	ev, out := evRunLogged(t, f)
	if strings.Contains(out, "упало") {
		t.Errorf("правило упало с паникой:\n%s", out)
	}
	return ev
}

// Здоровый клиент: все правила оценены, нейтральная сводка допустима.
func TestEvaluateAllClear(t *testing.T) {
	f := evHealthy(evD15)
	ev := evRun(t, f)
	if ev.Status() != StatusAllClear || ev.Chosen != nil || len(ev.Others) != 0 || len(ev.Caveats) != 0 ||
		!reflect.DeepEqual(ev.Evaluated, ruleOrder) || len(ev.NotEvaluated) != 0 ||
		ev.AsOf == nil || !ev.AsOf.Time().Equal(evD15.Time()) {
		t.Errorf("здоровый клиент: %+v, статус %s", ev, ev.Status())
	}
	want := []string{"Balance", "Receivables", "Payables", "Deadlines", "Profit:", "Expenses:", "Forecast", "Expenses:2026-08", "Expenses:2025-09"}
	if !reflect.DeepEqual(f.calls, want) {
		t.Errorf("запрошено %v, ожидалось %v", f.calls, want)
	}
}

// Нет as_of: правила не оценивались, закрытые месяцы не запрашиваются.
func TestEvaluateNoData(t *testing.T) {
	f := evHealthy(evD15)
	f.balance.AsOf, f.receivables.AsOf, f.payables.AsOf, f.deadlines.AsOf = nil, nil, nil, nil
	p, e := f.profit[""], f.expenses[""]
	p.AsOf, e.AsOf = nil, nil
	f.profit[""], f.expenses[""] = p, e

	ev := evRun(t, f)
	if ev.Status() != StatusNoData || ev.AsOf != nil || len(ev.Evaluated) != 0 || len(ev.NotEvaluated) != 0 {
		t.Errorf("нет данных: %+v, статус %s", ev, ev.Status())
	}
	if len(f.calls) != 7 {
		t.Errorf("запрошено %v: закрытые месяцы без as_of не нужны", f.calls)
	}

	// Баланс уже без as_of, остальные с ним (первый снимок записан посередине):
	// сбор повторяется, баланс по-прежнему пуст — данных нет.
	f = evHealthy(evD15)
	f.balance.AsOf = nil
	if ev := evRun(t, f); ev.Status() != StatusNoData || f.count("Balance") != 2 {
		t.Errorf("баланс без as_of: статус %s, сборов %d", ev.Status(), f.count("Balance"))
	}
}

// Правила без вердикта: флагов нет, но нейтральную сводку выдавать нельзя.
func TestEvaluateInconclusive(t *testing.T) {
	f := evHealthy(evD15)
	p := f.profit[""]
	p.Months = []reports.ProfitMonth{
		{Key: evMonthKey(evD15, -5)}, {Key: evMonthKey(evD15, -4)}, {Key: evMonthKey(evD15, -3)},
		rwMonth(evMonthKey(evD15, -2), 31_000, 100), rwMonth(evMonthKey(evD15, -1), 31_000, 100),
		p.Months[len(p.Months)-1],
	}
	f.profit[""] = p

	ev := evRun(t, f)
	if ev.Status() != StatusInconclusive || ev.Chosen != nil ||
		!reflect.DeepEqual(ev.NotEvaluated, []Rule{RuleRunway, RuleProfitDecline}) {
		t.Errorf("короткая история: %+v, статус %s", ev, ev.Status())
	}
}

// Прогнозное правило без вердикта нейтральную сводку не блокирует; в окне
// запрашиваются два прошлых года.
func TestEvaluateForecastRuleDoesNotBlockAllClear(t *testing.T) {
	f := evHealthy(evD29)
	a := evD29
	unusable := func(prev, key string) reports.ProfitReport {
		return reports.ProfitReport{AsOf: &a, Months: []reports.ProfitMonth{{Key: prev}, {Key: key}}}
	}
	f.profit["2025-10"], f.profit["2024-10"] = unusable("2025-09", "2025-10"), unusable("2024-09", "2024-10")

	ev := evRun(t, f)
	if ev.Status() != StatusAllClear || !reflect.DeepEqual(ev.NotEvaluated, []Rule{RuleSeasonalOutlook}) {
		t.Errorf("сезонное правило без вердикта: %+v, статус %s", ev, ev.Status())
	}
	if f.count("Profit:2025-10") != 1 || f.count("Profit:2024-10") != 1 {
		t.Errorf("прошлые годы: %v", f.calls)
	}
}

// Флаг и оговорки: карточка по приоритету, оговорки в порядке правил.
func TestEvaluateFlagAndCaveatOrder(t *testing.T) {
	f := evHealthy(evD15)
	a := evD15
	f.receivables = reports.ReceivablesReport{AsOf: &a, TotalKopecks: rub(840_000),
		Items: []reports.ReceivableItem{dated("ООО «А»", rub(640_000), 62), undated("ООО «Б»", rub(200_000))}}
	f.deadlines = reports.DeadlinesReport{AsOf: &a, Items: []reports.DeadlineItem{cgDeadline(nil, 10)}}

	ev := evRun(t, f)
	if ev.Status() != StatusFlag || ev.Chosen == nil || ev.Chosen.Rule != RuleReceivableOverdue ||
		ev.Chosen.Tier != TierOver60 || ev.Chosen.Subject != "ООО «А»" || len(ev.Others) != 0 {
		t.Fatalf("карточка: %+v, остальные %+v", ev.Chosen, ev.Others)
	}
	var got [][2]string
	for _, c := range ev.Caveats {
		got = append(got, [2]string{string(c.Rule), string(c.Kind)})
	}
	want := [][2]string{
		{string(RuleReceivableOverdue), string(CaveatUndatedReceivables)},
		{string(RuleCashGap), string(CaveatIncompleteCashGapInputs)},
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("оговорки %v, ожидались %v", got, want)
	}

	// Расчёт детерминирован.
	if again := evRun(t, f); !reflect.DeepEqual(ev, again) {
		t.Errorf("повторный расчёт дал другое:\n %+v\n %+v", ev, again)
	}
}

// Паника одного правила не роняет карточку: правило не оценено, ошибка в логе.
func TestEvaluateRulePanicIsIsolated(t *testing.T) {
	f := evHealthy(evD15)
	a := evD15
	f.receivables = reports.ReceivablesReport{AsOf: &a, TotalKopecks: rub(640_000),
		Items: []reports.ReceivableItem{dated("ООО «А»", rub(640_000), 62)}}
	// Отчёт «за прошлый месяц» не за тот месяц: category_change считает это ошибкой вызывающего кода.
	f.expenses["2026-08"] = evExpenses(evD15, "2026-07", false, "2026-06", cat("Аренда", rub(100), rub(100)))

	ev, out := evRunLogged(t, f)
	if ev.Status() != StatusFlag || ev.Chosen == nil || ev.Chosen.Rule != RuleReceivableOverdue ||
		!reflect.DeepEqual(ev.NotEvaluated, []Rule{RuleCategoryChange}) || len(ev.Evaluated) != 5 {
		t.Errorf("паника правила: %+v, статус %s", ev, ev.Status())
	}
	if !strings.Contains(out, string(RuleCategoryChange)) || !strings.Contains(out, "goroutine") {
		t.Errorf("в логе нет правила и трассировки: %q", out)
	}
}

// Сбой получения любого отчёта — ошибка, а не «не оценено».
func TestEvaluateReportErrorIsAnError(t *testing.T) {
	boom := errors.New("база недоступна")
	for _, name := range []string{
		"Balance", "Receivables", "Payables", "Deadlines", "Profit:", "Expenses:", "Forecast",
		"Expenses:2026-08", "Expenses:2025-09", "Profit:2025-10", "Profit:2024-10",
	} {
		f := evHealthy(evD29)
		f.fail[name] = boom
		ev, err := Evaluate(context.Background(), f, uuid.New())
		if !errors.Is(err, boom) || !reflect.DeepEqual(ev, Evaluation{}) {
			t.Errorf("%s: ошибка %v, результат %+v", name, err, ev)
		}
	}
}

// Ошибка при повторном сборе (после расхождения as_of) — тоже ошибка.
func TestEvaluateErrorOnRetryIsAnError(t *testing.T) {
	f := evHealthy(evD15)
	f.skew["Payables"] = 1 // первый сбор расходится, нужен повтор
	f.failFrom["Balance"] = 2
	ev, err := Evaluate(context.Background(), f, uuid.New())
	if err == nil || !reflect.DeepEqual(ev, Evaluation{}) {
		t.Errorf("ошибка повторного сбора: ошибка %v, результат %+v", err, ev)
	}
}

// Расхождение as_of: один повтор сбора; если оно осталось, объединяющие отчёты
// правила не оценены, а правила по одному отчёту считают как обычно.
func TestEvaluateAsOfSkew(t *testing.T) {
	// Временное: первый сбор расходится, повтор согласован.
	f := evHealthy(evD15)
	f.skew["Payables"] = 1
	ev := evRun(t, f)
	if ev.Status() != StatusAllClear || f.count("Balance") != 2 || f.count("Payables") != 2 {
		t.Errorf("временное расхождение: статус %s, вызовов баланса %d", ev.Status(), f.count("Balance"))
	}

	// Постоянное: ровно один повтор, дальше считаем с тем, что есть.
	cases := []struct {
		name         string
		skew         string
		notEvaluated []Rule
	}{
		{"кредиторка", "Payables", []Rule{RuleCashGap}},
		{"сроки", "Deadlines", []Rule{RuleCashGap}},
		{"прогноз", "Forecast", []Rule{RuleCashGap}},
		{"прибыль", "Profit:", []Rule{RuleRunway}},
	}
	for _, c := range cases {
		f := evHealthy(evD15)
		f.skew[c.skew] = 99
		ev := evRun(t, f)
		if f.count("Balance") != 2 || !reflect.DeepEqual(ev.NotEvaluated, c.notEvaluated) {
			t.Errorf("%s: не оценено %v, сборов %d; ожидалось %v и 2 сбора", c.name, ev.NotEvaluated, f.count("Balance"), c.notEvaluated)
		}
		if ev.Status() != StatusInconclusive {
			t.Errorf("%s: статус %s", c.name, ev.Status())
		}
		// Правило по одному отчёту (дебиторка) работает на своём отчёте.
		if c.skew == "Receivables" {
			found := false
			for _, r := range ev.Evaluated {
				found = found || r == RuleReceivableOverdue
			}
			if !found {
				t.Errorf("receivable_overdue читает один отчёт и должен быть оценён: %v", ev.Evaluated)
			}
		}
	}
}

// Какие закрытые месяцы запрашиваются: прошлый месяц только для неполного
// текущего, год назад всегда, прошлые годы только в окне.
func TestEvaluateRequestedPeriods(t *testing.T) {
	f := evHealthy(evD29)
	evRun(t, f)
	want := []string{"Balance", "Receivables", "Payables", "Deadlines", "Profit:", "Expenses:", "Forecast",
		"Expenses:2026-08", "Expenses:2025-09", "Profit:2025-10", "Profit:2024-10"}
	if !reflect.DeepEqual(f.calls, want) {
		t.Errorf("в окне запрошено %v, ожидалось %v", f.calls, want)
	}

	// Текущий месяц закончен: прошлый месяц не нужен, сравнение уже с полным.
	f = evHealthy(evD15)
	e := f.expenses[""]
	e.Period = &reports.PeriodView{Key: "2026-09", Partial: false}
	f.expenses[""] = e
	evRun(t, f)
	want = []string{"Balance", "Receivables", "Payables", "Deadlines", "Profit:", "Expenses:", "Forecast", "Expenses:2025-09"}
	if !reflect.DeepEqual(f.calls, want) {
		t.Errorf("завершённый месяц: запрошено %v, ожидалось %v", f.calls, want)
	}
}

func TestEvaluationStatus(t *testing.T) {
	asOf := evD15
	flag := NewFlag(RuleProfitDecline, TierNone, "", 1, ProfitDeclineFacts{})
	cases := []struct {
		name string
		ev   Evaluation
		want Status
	}{
		{"нет as_of", Evaluation{}, StatusNoData},
		{"нет as_of, но есть что-то ещё", Evaluation{NotEvaluated: []Rule{RuleRunway}}, StatusNoData},
		{"карточка", Evaluation{AsOf: &asOf, Chosen: &flag}, StatusFlag},
		{"карточка и неоценённое правило", Evaluation{AsOf: &asOf, Chosen: &flag, NotEvaluated: []Rule{RuleRunway}}, StatusFlag},
		{"всё оценено", Evaluation{AsOf: &asOf}, StatusAllClear},
		{"не оценено только прогнозное", Evaluation{AsOf: &asOf, NotEvaluated: []Rule{RuleSeasonalOutlook}}, StatusAllClear},
		{"не оценено обычное", Evaluation{AsOf: &asOf, NotEvaluated: []Rule{RuleProfitDecline}}, StatusInconclusive},
		{"прогнозное и обычное", Evaluation{AsOf: &asOf, NotEvaluated: []Rule{RuleSeasonalOutlook, RuleRunway}}, StatusInconclusive},
	}
	for _, c := range cases {
		if got := c.ev.Status(); got != c.want {
			t.Errorf("%s: статус %s, ожидался %s", c.name, got, c.want)
		}
	}

	for _, r := range ruleOrder {
		if got, want := ruleIsForecast(r), r == RuleSeasonalOutlook; got != want {
			t.Errorf("ruleIsForecast(%s) = %v", r, got)
		}
	}
	if ruleIsForecast("no_such_rule") {
		t.Error("неизвестное правило не может быть прогнозным")
	}
}

// Сквозной сценарий на настоящем демо-датасете (as_of 29.09.2026): карточка —
// просроченный дебитор, остальные флаги идут по приоритету.
func TestEvaluateOnDemoDataset(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatalf("запись демо-датасета: %v", err)
	}
	var client models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&client).Error; err != nil {
		t.Fatalf("демо-клиент не найден: %v", err)
	}

	ev, err := Evaluate(context.Background(), &reports.Service{DB: db}, client.ID)
	if err != nil {
		t.Fatal(err)
	}
	if ev.Status() != StatusFlag || ev.AsOf == nil || !ev.AsOf.Time().Equal(evD29.Time()) {
		t.Fatalf("демо: статус %s, as_of %v", ev.Status(), ev.AsOf)
	}
	if c := ev.Chosen; c.Rule != RuleReceivableOverdue || c.Tier != TierOver60 || c.Subject != "ООО «СтройАльянс»" || c.Weight != rub(640_000) {
		t.Errorf("карточка: %+v", *c)
	}

	type key struct {
		rule Rule
		tier Tier
	}
	var others []key
	for _, f := range ev.Others {
		others = append(others, key{f.Rule, f.Tier})
	}
	wantOthers := []key{
		{RuleReceivableOverdue, TierOver30}, // ИП Крылов, 35 дней
		{RuleProfitDecline, TierNone},
		{RuleRunway, TierWarning},
		{RuleCategoryChange, TierChange}, // аренда +33%
	}
	if !reflect.DeepEqual(others, wantOthers) {
		t.Errorf("остальные флаги %v, ожидались %v", others, wantOthers)
	}

	// Все шесть правил оценены (сезонное — в окне, годом раньше выручка выросла).
	if !reflect.DeepEqual(ev.Evaluated, ruleOrder) || len(ev.NotEvaluated) != 0 {
		t.Errorf("оценено %v, не оценено %v", ev.Evaluated, ev.NotEvaluated)
	}
	// Единственная оговорка: срок РСВ без известной суммы.
	if len(ev.Caveats) != 1 || ev.Caveats[0].Rule != RuleCashGap ||
		ev.Caveats[0].Facts.(IncompleteCashGapFacts).UnknownAmountDeadlines != 1 {
		t.Errorf("оговорки: %+v", ev.Caveats)
	}
}
