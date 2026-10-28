package insights

import (
	"context"
	"errors"
	"fmt"
	"math"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// Тесты /ask по прибыли (шаг 5, А3). Написаны раньше кода: пока askProfit нет, они красные.
// Виды находок заданы строками, а не константами кода, чтобы пакет компилировался и остальные
// тесты оставались зелёными.
const (
	pfKUnknown        = FindingKind("profit_data_unknown")
	pfKNoDataYet      = FindingKind("profit_no_data_yet")
	pfKDataFrom       = FindingKind("profit_data_from")
	pfKBaseIncomplete = FindingKind("profit_base_incomplete")
	pfKBaseBefore     = FindingKind("profit_base_before_data")
	pfKTotal          = FindingKind("profit_total")
	pfKChange         = FindingKind("profit_change")
	pfKToZero         = FindingKind("profit_to_zero")
	pfKTurnedLoss     = FindingKind("profit_turned_loss")
	pfKFromZero       = FindingKind("profit_from_zero")
	pfKZero           = FindingKind("profit_zero")
	pfKLossFromZero   = FindingKind("profit_loss_from_zero")
	pfKTurnedProfit   = FindingKind("profit_turned_profit")
	pfKLossToZero     = FindingKind("profit_loss_to_zero")
	pfKLossChange     = FindingKind("profit_loss_change")
	pfKDrivers        = FindingKind("profit_drivers")
	pfKDecline        = FindingKind("profit_decline")
)

const (
	pfBase    = int64(100_000_000) // 1 млн ₽: проценты в копейках читаются сразу
	pfExpense = int64(200_000_000) // постоянные расходы тестовых сторон: доходы = прибыль + расходы
	pfNil     = math.MinInt64      // «сумма месяца неизвестна» в pfMonths
)

// pfSide — доходы и расходы одного периода; прибыль = доходы − расходы.
type pfSide struct{ income, expense int64 }

// pfProfitSide — сторона с заданной прибылью и теми же расходами: доходы и расходы между
// сторонами меняются только за счёт доходов.
func pfProfitSide(profit int64) pfSide { return pfSide{income: profit + pfExpense, expense: pfExpense} }

// pfFake — подставные отчёты: только прибыль; любой другой отчёт вызывать нельзя.
type pfFake struct {
	byPeriod map[string]reports.ProfitReport
	errs     map[string]error
	calls    []string
}

func (f *pfFake) Profit(_ context.Context, _ uuid.UUID, period string) (reports.ProfitReport, error) {
	f.calls = append(f.calls, period)
	if err := f.errs[period]; err != nil {
		return reports.ProfitReport{}, err
	}
	r, ok := f.byPeriod[period]
	if !ok {
		return reports.ProfitReport{}, fmt.Errorf("pfFake: неожиданный Profit(%q)", period)
	}
	return r, nil
}

func (*pfFake) Balance(context.Context, uuid.UUID) (reports.BalanceReport, error) {
	panic("pfFake: прибыль не должна запрашивать баланс")
}
func (*pfFake) Receivables(context.Context, uuid.UUID) (reports.ReceivablesReport, error) {
	panic("pfFake: прибыль не должна запрашивать дебиторку")
}
func (*pfFake) Payables(context.Context, uuid.UUID) (reports.PayablesReport, error) {
	panic("pfFake: прибыль не должна запрашивать кредиторку")
}
func (*pfFake) Deadlines(context.Context, uuid.UUID) (reports.DeadlinesReport, error) {
	panic("pfFake: прибыль не должна запрашивать сроки")
}
func (*pfFake) Expenses(context.Context, uuid.UUID, string) (reports.ExpensesReport, error) {
	panic("pfFake: прибыль не должна запрашивать расходы")
}

func monthEndDay(y int, m time.Month) int { return time.Date(y, m+1, 0, 0, 0, 0, 0, time.UTC).Day() }

// pfMonths — ряд месяцев по возрастанию, заканчивающийся на (y, m); profits — прибыль по месяцам,
// pfNil — сумма неизвестна. partialLast помечает последнюю точку неполной.
func pfMonths(y int, m time.Month, partialLast bool, profits ...int64) []reports.ProfitMonth {
	out := make([]reports.ProfitMonth, len(profits))
	cy, cm := y, m
	for i := len(profits) - 1; i >= 0; i-- {
		pm := reports.ProfitMonth{Key: exMonthKey(cy, cm), Partial: partialLast && i == len(profits)-1}
		if profits[i] != pfNil {
			v, inc, exp := profits[i], profits[i]+pfExpense, pfExpense
			pm.ProfitKopecks, pm.IncomeKopecks, pm.ExpenseKopecks = &v, &inc, &exp
		}
		out[i] = pm
		cy, cm = previousOf(cy, cm)
	}
	return out
}

// pfDefaultMonths — ряд без серии снижений: четыре и более завершённых месяца растут, правило
// серии оценено и не сработало. Последняя точка — прибыль периода.
func pfDefaultMonths(y int, m time.Month, partial bool, last int64) []reports.ProfitMonth {
	const u = int64(10_000_000)
	return pfMonths(y, m, partial, 5*u, 6*u, 7*u, 8*u, 9*u, last)
}

// pfReport — отчёт о прибыли за (y, m) по день toDay. Сравнение с прошлым месяцем: для целого месяца
// весь прошлый месяц, для неполного срез той же длины. months == nil — pfDefaultMonths.
func pfReport(y int, m time.Month, toDay int, partial bool, cur, prev pfSide, months []reports.ProfitMonth) reports.ProfitReport {
	py, pm := previousOf(y, m)
	asOf, dataFrom := testAsOf, exDataFrom
	income, expense := cur.income, cur.expense
	profit, prevProfit := income-expense, prev.income-prev.expense
	cmpTo := monthEndDay(py, pm)
	if partial {
		cmpTo = toDay
	}
	var bps *int
	if prevProfit != 0 {
		v := int((profit - prevProfit) * 10_000 / abs64(prevProfit))
		bps = &v
	}
	if months == nil {
		months = pfDefaultMonths(y, m, partial, profit)
	}
	return reports.ProfitReport{
		AsOf:           &asOf,
		DataFrom:       &dataFrom,
		Period:         &reports.PeriodView{Key: exMonthKey(y, m), From: nd(y, m, 1), To: nd(y, m, toDay), Partial: partial},
		IncomeKopecks:  &income,
		ExpenseKopecks: &expense,
		ProfitKopecks:  &profit,
		Comparison: &reports.ProfitComparison{
			Period:              reports.PeriodView{Key: exMonthKey(py, pm), From: nd(py, pm, 1), To: nd(py, pm, cmpTo)},
			IncomeKopecks:       prev.income,
			ExpenseKopecks:      prev.expense,
			ProfitKopecks:       prevProfit,
			ProfitChangeKopecks: profit - prevProfit,
			ProfitChangeBps:     bps,
		},
		Months: months,
	}
}

// pfComplete — август 2026 целиком (period "last_month"), база — июль.
func pfComplete(cur, prev pfSide) *pfFake {
	return &pfFake{byPeriod: map[string]reports.ProfitReport{
		"last_month": pfReport(2026, time.August, 31, false, cur, prev, nil),
	}}
}

// pfPartial — сентябрь на 29-е (period "this_month"), срез августа той же длины в comparison.
func pfPartial(cur, prev pfSide) *pfFake {
	return &pfFake{byPeriod: map[string]reports.ProfitReport{
		"this_month": pfReport(2026, time.September, 29, true, cur, prev, nil),
	}}
}

func pfAsk(t *testing.T, f *pfFake, period string, model Formulator) Answer {
	t.Helper()
	txCaptureLog(t)
	a, err := NewNarrator(model).Ask(context.Background(), f, uuid.New(), ReportProfit, period, time.Second)
	if err != nil {
		t.Fatalf("Ask(profit, %q): %v", period, err)
	}
	return a
}

// pfPairTail — «{amount} против {previous} месяцем ранее.» с парой сумм так же, как её пишет код
// (RublesPair: при одинаковом округлении оба числа уточняются).
func pfPairTail(cur, prev int64) string {
	a, b := format.RublesPair(cur, prev)
	return askNorm(a) + " против " + askNorm(b) + " месяцем ранее."
}

func pfSign(v int64) int {
	switch {
	case v > 0:
		return 1
	case v < 0:
		return -1
	}
	return 0
}

// --- таблица 3×3: прошлая и текущая прибыль (>0, =0, <0) ---

type pfCell struct {
	name      string
	prev, cur int64
	kind      FindingKind
	text      string
}

// pfCells — по тесту на клетку (в клетках «>0 → >0» и «<0 → <0» три исхода: рост, снижение,
// без существенных изменений).
func pfCells() []pfCell {
	k := func(v int64) string { return rs(abs64(v)) }
	return []pfCell{
		{"было >0, стало >0: рост", pfBase, 130_000_000, pfKChange,
			"Прибыль за месяц выросла на 30%: " + pfPairTail(130_000_000, pfBase)},
		{"было >0, стало >0: снижение", pfBase, 70_000_000, pfKChange,
			"Прибыль за месяц снизилась на 30%: " + pfPairTail(70_000_000, pfBase)},
		{"было >0, стало >0: без существенных изменений", pfBase, 110_000_000, pfKChange,
			"Прибыль за месяц существенно не изменилась: " + pfPairTail(110_000_000, pfBase)},

		{"было >0, стало =0: упала до нуля", pfBase, 0, pfKToZero,
			"Прибыль за месяц упала до нуля: доходы сравнялись с расходами, а месяцем ранее прибыль составляла " + k(pfBase) + "."},
		{"было >0, стало <0: прибыль сменилась убытком", pfBase, -50_000_000, pfKTurnedLoss,
			"За месяц прибыль сменилась убытком: убыток " + k(-50_000_000) + ", а месяцем ранее прибыль составляла " + k(pfBase) + "."},

		{"было =0, стало >0: стала ненулевой из нуля", 0, pfBase, pfKFromZero,
			"За месяц появилась прибыль " + k(pfBase) + ": месяцем ранее прибыль была нулевой."},
		{"было =0, стало =0: нуль и нуль", 0, 0, pfKZero,
			"Прибыли за месяц нет: доходы равны расходам, как и месяцем ранее."},
		{"было =0, стало <0: убыток из нуля", 0, -pfBase, pfKLossFromZero,
			"За месяц появился убыток " + k(-pfBase) + ": месяцем ранее прибыль была нулевой."},

		{"было <0, стало >0: убыток сменился прибылью", -40_000_000, pfBase, pfKTurnedProfit,
			"За месяц убыток сменился прибылью: прибыль " + k(pfBase) + ", а месяцем ранее был убыток " + k(-40_000_000) + "."},
		{"было <0, стало =0: убыток закрыт", -pfBase, 0, pfKLossToZero,
			"Убыток за месяц закрыт: прибыль нулевая, а месяцем ранее был убыток " + k(-pfBase) + "."},

		{"было <0, стало <0: убыток вырос", -pfBase, -130_000_000, pfKLossChange,
			"Убыток за месяц вырос на 30%: " + pfPairTail(130_000_000, pfBase)},
		{"было <0, стало <0: убыток сократился", -pfBase, -70_000_000, pfKLossChange,
			"Убыток за месяц сократился на 30%: " + pfPairTail(70_000_000, pfBase)},
		{"было <0, стало <0: без существенных изменений", -pfBase, -110_000_000, pfKLossChange,
			"Убыток за месяц существенно не изменился: " + pfPairTail(110_000_000, pfBase)},
	}
}

// Каждая клетка таблицы: первая находка — нужного вида и с нужным текстом, модель не вызывается.
func TestProfitSignTable(t *testing.T) {
	for _, c := range pfCells() {
		c := c
		t.Run(c.name, func(t *testing.T) {
			model := &txFormulator{out: "x"}
			a := pfAsk(t, pfComplete(pfProfitSide(c.cur), pfProfitSide(c.prev)), "last_month", model)
			if a.Status != AnswerOK || len(a.Findings) == 0 {
				t.Fatalf("ответ %+v", a)
			}
			if got := a.Findings[0]; got.Kind != c.kind || askNorm(got.Text) != askNorm(c.text) {
				t.Errorf("первая находка:\n  есть      %s %q\n  ожидалось %s %q", got.Kind, askNorm(got.Text), c.kind, askNorm(c.text))
			}
			if model.calls() != 0 || a.Source != SourceTemplate {
				t.Errorf("вызовов модели %d, источник %s: фразы прибыли идут по шаблону до замера", model.calls(), a.Source)
			}
		})
	}
}

// Таблица покрывает все девять сочетаний знаков (прошлая × текущая).
func TestProfitSignTableCoversAllNineCells(t *testing.T) {
	seen := map[[2]int]bool{}
	for _, c := range pfCells() {
		seen[[2]int{pfSign(c.prev), pfSign(c.cur)}] = true
	}
	for _, p := range []int{1, 0, -1} {
		for _, c := range []int{1, 0, -1} {
			if !seen[[2]int{p, c}] {
				t.Errorf("нет клетки: прошлая прибыль %+d, текущая %+d", p, c)
			}
		}
	}
	if len(seen) != 9 {
		t.Errorf("сочетаний знаков %d, ожидалось 9", len(seen))
	}
}

// --- порог «без существенных изменений»: 15% модуля прошлой прибыли, строго больше ---

func TestProfitChangeThreshold(t *testing.T) {
	up := func(change string, cur int64) string {
		return "Прибыль за месяц выросла на " + change + ": " + pfPairTail(cur, pfBase)
	}
	down := func(change string, cur int64) string {
		return "Прибыль за месяц снизилась на " + change + ": " + pfPairTail(cur, pfBase)
	}
	flat := func(cur int64) string {
		return "Прибыль за месяц существенно не изменилась: " + pfPairTail(cur, pfBase)
	}
	cases := []struct {
		name string
		cur  int64
		want string
	}{
		{"ровно +15% — без существенных изменений", 115_000_000, flat(115_000_000)},
		{"+15% плюс копейка — рост, «15,00%»", 115_000_001, up("15,00%", 115_000_001)},
		{"15,0005% — округлилось бы до порога", 115_000_500, up("15,00%", 115_000_500)},
		{"15,04%", 115_040_000, up("15,04%", 115_040_000)},
		{"15,49%", 115_490_000, up("15,49%", 115_490_000)},
		{"15,5% уже читается как 16%", 115_500_000, up("16%", 115_500_000)},
		{"+33%", 133_000_000, up("33%", 133_000_000)},
		{"удвоение", 200_000_000, up("100%", 200_000_000)},
		{"ровно −15% — без существенных изменений", 85_000_000, flat(85_000_000)},
		{"−15% и копейка — снижение «15,00%»", 84_999_999, down("15,00%", 84_999_999)},
		{"−15,04%", 84_960_000, down("15,04%", 84_960_000)},
		{"−15,49%", 84_510_000, down("15,49%", 84_510_000)},
		{"−50%", 50_000_000, down("50%", 50_000_000)},
		{"без изменений", pfBase, flat(pfBase)},
	}
	for _, c := range cases {
		a := pfAsk(t, pfComplete(pfProfitSide(c.cur), pfProfitSide(pfBase)), "last_month", nil)
		got := exTexts(a)
		if len(got) == 0 || got[0] != askNorm(c.want) {
			t.Errorf("%s: первая находка %q, ожидалось %q", c.name, got, askNorm(c.want))
		}
		if a.Findings[0].Kind != pfKChange {
			t.Errorf("%s: вид %s, ожидался profit_change (и для «не изменилась»)", c.name, a.Findings[0].Kind)
		}
	}
}

// Убыток к убытку: порог считается от модуля прошлого убытка, «вырос» значит «стал больше по модулю».
func TestProfitLossChangeThreshold(t *testing.T) {
	grew := func(change string, cur int64) string {
		return "Убыток за месяц вырос на " + change + ": " + pfPairTail(cur, pfBase)
	}
	shrank := func(change string, cur int64) string {
		return "Убыток за месяц сократился на " + change + ": " + pfPairTail(cur, pfBase)
	}
	flat := func(cur int64) string {
		return "Убыток за месяц существенно не изменился: " + pfPairTail(cur, pfBase)
	}
	cases := []struct {
		name   string
		curAbs int64 // модуль текущего убытка
		want   string
	}{
		{"убыток ровно +15% — без существенных изменений", 115_000_000, flat(115_000_000)},
		{"убыток +15% плюс копейка — вырос «15,00%»", 115_000_001, grew("15,00%", 115_000_001)},
		{"убыток +15,04%", 115_040_000, grew("15,04%", 115_040_000)},
		{"убыток +30%", 130_000_000, grew("30%", 130_000_000)},
		{"убыток ровно −15% — без существенных изменений", 85_000_000, flat(85_000_000)},
		{"убыток −15% и копейка — сократился «15,00%»", 84_999_999, shrank("15,00%", 84_999_999)},
		{"убыток −50%", 50_000_000, shrank("50%", 50_000_000)},
		{"убыток без изменений", pfBase, flat(pfBase)},
	}
	for _, c := range cases {
		a := pfAsk(t, pfComplete(pfProfitSide(-c.curAbs), pfProfitSide(-pfBase)), "last_month", nil)
		got := exTexts(a)
		if len(got) == 0 || got[0] != askNorm(c.want) {
			t.Errorf("%s: первая находка %q, ожидалось %q", c.name, got, askNorm(c.want))
		}
		if a.Findings[0].Kind != pfKLossChange {
			t.Errorf("%s: вид %s, ожидался profit_loss_change", c.name, a.Findings[0].Kind)
		}
	}
}

// --- что двигало результат: доходы и расходы отдельно ---

func TestProfitDrivers(t *testing.T) {
	prev := pfSide{income: 500_000_000, expense: 300_000_000}
	m := func(v int64) string { return rs(v) }
	cases := []struct {
		name string
		cur  pfSide
		want string // "" — находки drivers нет
	}{
		{"доходы выросли, расходы выросли", pfSide{600_000_000, 350_000_000},
			"Доходы выросли на " + m(100_000_000) + ", расходы выросли на " + m(50_000_000) + "."},
		{"доходы выросли, расходы снизились", pfSide{600_000_000, 250_000_000},
			"Доходы выросли на " + m(100_000_000) + ", расходы снизились на " + m(50_000_000) + "."},
		{"доходы снизились, расходы выросли", pfSide{400_000_000, 350_000_000},
			"Доходы снизились на " + m(100_000_000) + ", расходы выросли на " + m(50_000_000) + "."},
		{"доходы снизились, расходы снизились", pfSide{400_000_000, 250_000_000},
			"Доходы снизились на " + m(100_000_000) + ", расходы снизились на " + m(50_000_000) + "."},
		{"доходы не изменились, расходы изменились", pfSide{500_000_000, 350_000_000},
			"Доходы не изменились, расходы выросли на " + m(50_000_000) + "."},
		{"расходы не изменились, доходы изменились", pfSide{600_000_000, 300_000_000},
			"Доходы выросли на " + m(100_000_000) + ", расходы не изменились."},
		{"не изменилось ни то ни другое — находки нет", prev, ""},
		// прибыль «существенно не изменилась», но причины всё равно названы
		{"прибыль в пределах порога, доходы изменились", pfSide{510_000_000, 300_000_000},
			"Доходы выросли на " + m(10_000_000) + ", расходы не изменились."},
	}
	for _, c := range cases {
		a := pfAsk(t, pfComplete(c.cur, prev), "last_month", nil)
		kinds := exKinds(a)
		if c.want == "" {
			if len(kinds) != 1 || kinds[0] != string(pfKChange) {
				t.Errorf("%s: виды %v, ожидался один profit_change", c.name, kinds)
			}
			continue
		}
		if len(kinds) < 2 || kinds[1] != string(pfKDrivers) {
			t.Errorf("%s: виды %v, второй должна быть profit_drivers", c.name, kinds)
			continue
		}
		if got := exTexts(a)[1]; got != askNorm(c.want) {
			t.Errorf("%s: причины %q, ожидалось %q", c.name, got, askNorm(c.want))
		}
	}
}

// Причины идут и при смене знака (клетки таблицы), и не идут при нулях с обеих сторон.
func TestProfitDriversForSignChanges(t *testing.T) {
	a := pfAsk(t, pfComplete(pfProfitSide(-50_000_000), pfProfitSide(pfBase)), "last_month", nil)
	wantList(t, "виды: прибыль сменилась убытком", exKinds(a), string(pfKTurnedLoss), string(pfKDrivers))
	if got := exTexts(a)[1]; got != askNorm("Доходы снизились на "+rs(150_000_000)+", расходы не изменились.") {
		t.Errorf("причины: %q", got)
	}
	a = pfAsk(t, pfComplete(pfProfitSide(0), pfProfitSide(0)), "last_month", nil)
	wantList(t, "виды: нуль и нуль", exKinds(a), string(pfKZero))
}

// --- итог за неполный месяц: суммы без вердикта о направлении ---

func TestProfitPartialMonthTotal(t *testing.T) {
	label := "1" + dash + "29" + nb + "сентября"
	cases := []struct {
		name string
		cur  int64
		want string
	}{
		{"прибыль", 200_000_000, "Прибыль за " + label + " — " + rs(200_000_000) + "."},
		{"убыток", -150_000_000, "Убыток за " + label + " — " + rs(150_000_000) + "."},
		{"нуль", 0, "За " + label + " прибыли нет: доходы равны расходам."},
	}
	for _, c := range cases {
		// База к неполному месяцу не применяется: даже огромный рост или падение не дают вердикта.
		for _, prev := range []int64{pfBase, 0, -pfBase, 5_000_000} {
			a := pfAsk(t, pfPartial(pfProfitSide(c.cur), pfProfitSide(prev)), "this_month", nil)
			wantList(t, c.name+": виды", exKinds(a), string(pfKTotal))
			if got := exTexts(a); len(got) != 1 || got[0] != askNorm(c.want) {
				t.Errorf("%s (прошлая %d): %q, ожидалось %q", c.name, prev, got, askNorm(c.want))
			}
		}
	}
}

func TestProfitPartialMonthHasNoVerdictOrDrivers(t *testing.T) {
	for _, cur := range []int64{pfBase, 0, -pfBase} {
		a := pfAsk(t, pfPartial(pfProfitSide(cur), pfSide{income: 10, expense: 300_000_000}), "this_month", nil)
		for _, f := range a.Findings {
			switch f.Kind {
			case pfKChange, pfKLossChange, pfKDrivers, pfKToZero, pfKTurnedLoss, pfKFromZero, pfKZero,
				pfKLossFromZero, pfKTurnedProfit, pfKLossToZero:
				t.Errorf("неполный месяц (прибыль %d): вердикт о направлении %s", cur, f.Kind)
			}
		}
	}
}

// --- серия снижений: правило profit_decline, если сработало ---

func TestProfitSeriesFindingOrderAndCap(t *testing.T) {
	// май 160, июнь 140, июль 100, август 60 млн коп.: три снижения подряд
	months := pfMonths(2026, time.August, false, 50_000_000, 150_000_000, 160_000_000, 140_000_000, 100_000_000, 60_000_000)
	rep := pfReport(2026, time.August, 31, false, pfProfitSide(60_000_000), pfProfitSide(100_000_000), months)
	f := &pfFake{byPeriod: map[string]reports.ProfitReport{"last_month": rep}}
	a := pfAsk(t, f, "last_month", nil)

	res := ProfitDecline(rep)
	if len(res.Flags) != 1 {
		t.Fatalf("правило серии не сработало на исходных данных теста: %+v", res)
	}
	wantList(t, "порядок и предел находок", exKinds(a), string(pfKChange), string(pfKDrivers), string(pfKDecline))
	if len(a.Findings) != maxFindings {
		t.Errorf("находок %d, предел %d", len(a.Findings), maxFindings)
	}
	if got, want := exTexts(a)[2], askNorm(PhraseFor(res.Flags[0]).Text()); got != want {
		t.Errorf("текст серии %q, ожидалось %q (та же фраза, что в «Обзоре»)", got, want)
	}
	if got := exTexts(a)[0]; got != askNorm("Прибыль за месяц снизилась на 40%: "+pfPairTail(60_000_000, 100_000_000)) {
		t.Errorf("вердикт: %q", got)
	}
}

func TestProfitSeriesNotFiredAddsNothing(t *testing.T) {
	a := pfAsk(t, pfComplete(pfProfitSide(130_000_000), pfProfitSide(pfBase)), "last_month", nil)
	for _, f := range a.Findings {
		if f.Kind == pfKDecline {
			t.Errorf("серии нет, а находка есть: %q", f.Text)
		}
	}
	// Правило оценено, значит оговорки «не оценивалось» нет: в notes только период.
	if len(a.Notes) != 1 {
		t.Errorf("notes %q, ожидалась одна строка о периоде", a.Notes)
	}
}

func TestProfitSeriesNotEvaluatedIsSaid(t *testing.T) {
	// завершённых месяцев с известной прибылью всего два: серия из трёх снижений не оценивается
	months := pfMonths(2026, time.August, false, pfNil, pfNil, pfNil, pfNil, 100_000_000, 60_000_000)
	rep := pfReport(2026, time.August, 31, false, pfProfitSide(60_000_000), pfProfitSide(100_000_000), months)
	a := pfAsk(t, &pfFake{byPeriod: map[string]reports.ProfitReport{"last_month": rep}}, "last_month", nil)
	for _, f := range a.Findings {
		if f.Kind == pfKDecline {
			t.Errorf("серия не оценивалась, а находка есть: %q", f.Text)
		}
	}
	wantList(t, "notes", a.Notes,
		"Период: август"+nb+"2026 (весь месяц); сравнение с июлем"+nb+"2026.",
		"Динамика за несколько месяцев не оценивалась: мало завершённых месяцев данных.")
}

func TestProfitSeriesInPartialMonth(t *testing.T) {
	// Серия считается по завершённым месяцам и в неполном месяце остаётся правдой о прошлом.
	months := pfMonths(2026, time.September, true, 150_000_000, 160_000_000, 140_000_000, 100_000_000, 60_000_000, 20_000_000)
	rep := pfReport(2026, time.September, 29, true, pfProfitSide(20_000_000), pfProfitSide(60_000_000), months)
	a := pfAsk(t, &pfFake{byPeriod: map[string]reports.ProfitReport{"this_month": rep}}, "this_month", nil)
	res := ProfitDecline(rep)
	if len(res.Flags) != 1 {
		t.Fatalf("правило серии не сработало на исходных данных теста: %+v", res)
	}
	wantList(t, "виды", exKinds(a), string(pfKTotal), string(pfKDecline))
	if got, want := exTexts(a)[1], askNorm(PhraseFor(res.Flags[0]).Text()); got != want {
		t.Errorf("текст серии %q, ожидалось %q", got, want)
	}
}

// --- notes ---

func TestProfitNotes(t *testing.T) {
	a := pfAsk(t, pfComplete(pfProfitSide(pfBase), pfProfitSide(pfBase)), "last_month", nil)
	wantList(t, "notes целого месяца", a.Notes, "Период: август"+nb+"2026 (весь месяц); сравнение с июлем"+nb+"2026.")

	// Месяц не последний: база и подпись считаются от него.
	may := &pfFake{byPeriod: map[string]reports.ProfitReport{
		"2026-05": pfReport(2026, time.May, 31, false, pfProfitSide(pfBase), pfProfitSide(pfBase), nil),
	}}
	a = pfAsk(t, may, "2026-05", nil)
	wantList(t, "notes прошлого месяца", a.Notes, "Период: май"+nb+"2026 (весь месяц); сравнение с апрелем"+nb+"2026.")

	const partial = "; прибыль за неполный месяц с прошлым периодом не сравнивается."
	a = pfAsk(t, pfPartial(pfProfitSide(pfBase), pfProfitSide(pfBase)), "this_month", nil)
	wantList(t, "notes неполного месяца", a.Notes, "Период: 1"+dash+"29"+nb+"сентября"+nb+"2026, месяц не закончен"+partial)

	// 1 сентября
	p := pfPartial(pfProfitSide(pfBase), pfProfitSide(pfBase))
	r := p.byPeriod["this_month"]
	r.Period.To = nd(2026, time.September, 1)
	p.byPeriod["this_month"] = r
	a = pfAsk(t, p, "this_month", nil)
	wantList(t, "notes первого числа", a.Notes, "Период: 1"+nb+"сентября"+nb+"2026, месяц только начался"+partial)

	// 2 сентября: «только начался» относится лишь к первому числу, со второго месяц «не закончен»
	p = pfPartial(pfProfitSide(pfBase), pfProfitSide(pfBase))
	r = p.byPeriod["this_month"]
	r.Period.To = nd(2026, time.September, 2)
	p.byPeriod["this_month"] = r
	a = pfAsk(t, p, "this_month", nil)
	wantList(t, "notes второго числа", a.Notes, "Период: 1"+dash+"2"+nb+"сентября"+nb+"2026, месяц не закончен"+partial)
}

// --- ответ целиком, нет данных, ошибки ---

func TestProfitAnswerEnvelope(t *testing.T) {
	a := pfAsk(t, pfComplete(pfProfitSide(130_000_000), pfProfitSide(pfBase)), "last_month", nil)
	if a.Status != AnswerOK || a.Report != ReportProfit || a.AsOf == nil || !a.AsOf.Time().Equal(testAsOf.Time()) ||
		a.Source != SourceTemplate || a.Notes == nil {
		t.Errorf("ответ: %+v", a)
	}
}

func TestProfitNoData(t *testing.T) {
	f := &pfFake{byPeriod: map[string]reports.ProfitReport{"this_month": {}}}
	a := pfAsk(t, f, "this_month", nil)
	if a.Status != AnswerNoData || a.AsOf != nil || a.Source != SourceTemplate || len(a.Notes) != 0 || a.Notes == nil ||
		len(a.Findings) != 1 || a.Findings[0].Kind != FindingNoData || a.Findings[0].Text != StatusText(Evaluation{}) {
		t.Errorf("%+v", a)
	}
}

func TestProfitErrors(t *testing.T) {
	txCaptureLog(t)
	n := NewNarrator(nil)
	ask := func(f *pfFake, period string) (Answer, error) {
		return n.Ask(context.Background(), f, uuid.New(), ReportProfit, period, time.Second)
	}

	// Месяц позже as_of: ошибка отчёта доходит как есть (handler отвечает 400).
	if _, err := ask(&pfFake{errs: map[string]error{"2099-01": reports.ErrInvalidPeriod}}, "2099-01"); !errors.Is(err, reports.ErrInvalidPeriod) {
		t.Errorf("ошибка периода: %v", err)
	}
	// Сбой отчёта — внутренняя ошибка, а не пустой ответ.
	if _, err := ask(&pfFake{errs: map[string]error{"last_month": errors.New("db down")}}, "last_month"); err == nil {
		t.Error("сбой отчёта проглочен")
	}
	// as_of известен, а периода, сравнения, доходов, расходов или прибыли нет: отчёт сломан, ответа по нему быть не может,
	// и ошибка именно от охраны полноты отчёта (errProfitIncomplete), а не какая-то другая и не паника.
	for name, mut := range map[string]func(*reports.ProfitReport){
		"без периода":   func(r *reports.ProfitReport) { r.Period = nil },
		"без сравнения": func(r *reports.ProfitReport) { r.Comparison = nil },
		"без доходов":   func(r *reports.ProfitReport) { r.IncomeKopecks = nil },
		"без расходов":  func(r *reports.ProfitReport) { r.ExpenseKopecks = nil },
		"без прибыли":   func(r *reports.ProfitReport) { r.ProfitKopecks = nil },
	} {
		f := pfComplete(pfProfitSide(pfBase), pfProfitSide(pfBase))
		r := f.byPeriod["last_month"]
		mut(&r)
		f.byPeriod["last_month"] = r
		if _, err := ask(f, "last_month"); !errors.Is(err, errProfitIncomplete) {
			t.Errorf("%s: ответ построен по сломанному отчёту или ошибка не errProfitIncomplete: %v", name, err)
		}
	}
}

// Запрашивается один отчёт о прибыли с тем же периодом, другие отчёты не нужны (pfFake паникует на них).
func TestProfitRequestsOnlyTheProfitReportOnce(t *testing.T) {
	for _, period := range []string{"last_month", "this_month", "2026-05", ""} {
		rep := pfReport(2026, time.August, 31, false, pfProfitSide(pfBase), pfProfitSide(pfBase), nil)
		f := &pfFake{byPeriod: map[string]reports.ProfitReport{period: rep}}
		pfAsk(t, f, period, nil)
		wantList(t, "вызовы отчёта, период "+fmt.Sprintf("%q", period), f.calls, period)
	}
}

// Изменение меньше рубля: сумма в причинах округляется так же, как везде (format.RublesShort: до 49
// копеек включительно «0 ₽», от 50 «1 ₽»), без отдельной оговорки; изменение ровно в 0 копеек читается
// как «не изменились».
func TestProfitDriversSubRubleChange(t *testing.T) {
	prev := pfSide{income: 500_000_000, expense: 300_000_000}
	cases := []struct {
		name string
		cur  pfSide
		want string
	}{
		{"доходы +49 копеек", pfSide{500_000_049, 300_000_000}, "Доходы выросли на 0 ₽, расходы не изменились."},
		{"доходы +50 копеек", pfSide{500_000_050, 300_000_000}, "Доходы выросли на 1 ₽, расходы не изменились."},
		{"расходы −49 копеек", pfSide{500_000_000, 299_999_951}, "Доходы не изменились, расходы снизились на 0 ₽."},
		{"доходы −1 копейка, расходы −1 копейка", pfSide{499_999_999, 299_999_999}, "Доходы снизились на 0 ₽, расходы снизились на 0 ₽."},
		{"ровно 0 копеек — не изменились", pfSide{500_000_000, 300_000_000}, ""},
	}
	for _, c := range cases {
		a := pfAsk(t, pfComplete(c.cur, prev), "last_month", nil)
		kinds := exKinds(a)
		if c.want == "" {
			if len(kinds) != 1 {
				t.Errorf("%s: виды %v, причин быть не должно", c.name, kinds)
			}
			continue
		}
		if len(kinds) < 2 || kinds[1] != string(pfKDrivers) {
			t.Errorf("%s: виды %v, второй должна быть profit_drivers", c.name, kinds)
			continue
		}
		if got := exTexts(a)[1]; got != askNorm(c.want) {
			t.Errorf("%s: причины %q, ожидалось %q", c.name, got, askNorm(c.want))
		}
	}
}
