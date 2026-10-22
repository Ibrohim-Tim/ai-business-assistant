package insights

import (
	"testing"
	"time"

	"assistant-backend/internal/reports"
)

// Согласованность data_from между отчётами, одного правила: prevMonth и yearAgo приходят отдельными запросами;
// если их data_from не совпадает с data_from основного отчёта (nil тоже отличие), срез мог измениться посередине
// сбора: category_change по prevMonth не оценивается, yearAgo считается отсутствующим (подавления нет).

func catPartialSepFrom(dfCur, dfPrev *reports.Date) (reports.ExpensesReport, *reports.ExpensesReport) {
	cur := dfReport(2026, time.September, 29, true, dfCur, cat("Аренда", 130_000_000, 0))
	prev := dfReport(2026, time.August, 31, false, dfPrev, cat("Аренда", 100_000_000, 0))
	return cur, &prev
}

func TestCategoryChangeDataFromMustMatchPrevMonth(t *testing.T) {
	jan1 := dfPtr(2026, time.January, 1)
	for _, c := range []struct {
		name      string
		cur, prev *reports.Date
		evaluated bool
	}{
		{"совпадают (контроль)", jan1, dfPtr(2026, time.January, 1), true},
		{"у prevMonth на день позже", jan1, dfPtr(2026, time.January, 2), false},
		{"у prevMonth на день раньше", jan1, dfPtr(2025, time.December, 31), false},
		{"у основного отчёта nil", nil, jan1, false},
		{"у prevMonth nil", jan1, nil, false},
		{"у обоих nil", nil, nil, false},
	} {
		cur, prev := catPartialSepFrom(c.cur, c.prev)
		res := CategoryChange(cur, prev, nil)
		if res.Evaluated != c.evaluated || (!c.evaluated && len(res.Flags) != 0) {
			t.Errorf("%s: оценено %v (флагов %d), ожидалось %v", c.name, res.Evaluated, len(res.Flags), c.evaluated)
		}
	}
}

// yearAgoSuppressed: сентябрь 2026 целиком с ростом аренды на 30% и такой же рост годом раньше (подавление).
func yearAgoSuppressed(t *testing.T, name string, cur, yearAgo reports.ExpensesReport) (evaluated, flagged bool) {
	t.Helper()
	noPanic(t, name, func() {
		res := CategoryChange(cur, nil, &yearAgo)
		evaluated, flagged = res.Evaluated, len(res.Flags) == 1
	})
	return
}

func TestCategoryChangeYearAgoDataFromMustMatch(t *testing.T) {
	cats := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000)}
	jan := dfPtr(2024, time.January, 1)
	for _, c := range []struct {
		name        string
		cur, ago    *reports.Date
		wantEval    bool
		wantFlagged bool // флаг остаётся (подавления нет)
	}{
		{"совпадают: сезонность подавляет флаг (контроль)", jan, dfPtr(2024, time.January, 1), true, false},
		{"у yearAgo на день позже: отчёт отсутствует, флаг остаётся", jan, dfPtr(2024, time.January, 2), true, true},
		{"у yearAgo nil: отчёт отсутствует", jan, nil, true, true},
		{"у основного nil: правило не оценено", nil, dfPtr(2024, time.January, 1), false, false},
	} {
		cur := dfReport(2026, time.September, 30, false, c.cur, cats...)
		ago := dfReport(2025, time.September, 30, false, c.ago, cats...)
		eval, flagged := yearAgoSuppressed(t, c.name, cur, ago)
		if eval != c.wantEval || flagged != c.wantFlagged {
			t.Errorf("%s: оценено %v, флаг %v; ожидалось %v и %v", c.name, eval, flagged, c.wantEval, c.wantFlagged)
		}
	}
}

func TestCategoryChangeYearAgoWithoutPeriodDoesNotPanic(t *testing.T) {
	cats := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000)}
	df := dfPtr(2024, time.January, 1)
	cur := dfReport(2026, time.September, 30, false, df, cats...)
	ago := dfReport(2025, time.September, 30, false, df, cats...)
	ago.Period = nil
	eval, flagged := yearAgoSuppressed(t, "yearAgo без периода", cur, ago)
	if !eval || !flagged {
		t.Errorf("yearAgo без периода: оценено %v, флаг %v; ожидалось: оценено, флаг остаётся (отчёт отсутствует)", eval, flagged)
	}
}

func TestCategoryChangeYearAgoWithNegativeAmountsIsAbsent(t *testing.T) {
	cats := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000)}
	df := dfPtr(2024, time.January, 1)
	for _, c := range []struct {
		name    string
		ago     []reports.ExpenseCategory
		flagged bool // флаг остаётся
	}{
		{"прошлый год без отрицательных сумм: подавление (контроль)", cats, false},
		{"отрицательная статья в месяце год назад", []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000), cat("Возврат", -10_000_000, 0)}, true},
		{"отрицательная статья в базе прошлогоднего изменения", []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000), cat("Возврат", 0, -5_000_000)}, true},
	} {
		cur := dfReport(2026, time.September, 30, false, df, cats...)
		ago := dfReport(2025, time.September, 30, false, df, c.ago...)
		eval, flagged := yearAgoSuppressed(t, c.name, cur, ago)
		if !eval || flagged != c.flagged {
			t.Errorf("%s: оценено %v, флаг %v; ожидалось: оценено, флаг %v", c.name, eval, flagged, c.flagged)
		}
	}
}

// --- ключи месяцев не YYYY-MM ---

var badMonthKeys = []string{"", "2026-W10", "last_30_days", "2026-13", "2026-00", "2026-1", "26-01", "2026-01-05"}

func TestMonthCoverageBadKeysAreUnknown(t *testing.T) {
	df := dfPtr(2020, time.January, 1)
	for _, key := range badMonthKeys {
		if got := monthCoverage(key, df); got != coverageUnknown {
			t.Errorf("ключ %q: покрытие %v, ожидалось неизвестно", key, got)
		}
	}
	if got := monthCoverage("2026-02", df); got != coverageFull {
		t.Errorf("ключ 2026-02 (контроль): покрытие %v, ожидалось полное", got)
	}
}

func TestBadMonthKeysBreakTheRules(t *testing.T) {
	df := dfPtr(2020, time.January, 1)
	cats := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000)}
	for _, key := range badMonthKeys {
		// база целого месяца
		cur := dfReport(2026, time.August, 31, false, df, cats...)
		cur.Comparison.Period.Key = key
		noPanic(t, "база: "+key, func() {
			if res := CategoryChange(cur, nil, nil); res.Evaluated || len(res.Flags) != 0 {
				t.Errorf("база с ключом %q: оценено %v (флагов %d), ожидалось: не оценено", key, res.Evaluated, len(res.Flags))
			}
		})
		// база неполного месяца: ключ prevMonth должен совпасть с ключом comparison
		curP, prev := catPartialSepFrom(df, dfPtr(2020, time.January, 1))
		curP.Comparison.Period.Key = key
		prev.Period.Key = key
		noPanic(t, "база неполного: "+key, func() {
			if res := CategoryChange(curP, prev, nil); res.Evaluated || len(res.Flags) != 0 {
				t.Errorf("база неполного месяца с ключом %q: оценено %v (флагов %d), ожидалось: не оценено", key, res.Evaluated, len(res.Flags))
			}
		})
		// база прошлогоднего изменения: подавления нет, флаг остаётся
		cur2 := dfReport(2026, time.September, 30, false, df, cats...)
		ago := dfReport(2025, time.September, 30, false, df, cats...)
		ago.Comparison.Period.Key = key
		eval, flagged := yearAgoSuppressed(t, "yearAgo: "+key, cur2, ago)
		if !eval || !flagged {
			t.Errorf("yearAgo с ключом базы %q: оценено %v, флаг %v; ожидалось: оценено, флаг остаётся", key, eval, flagged)
		}
		// звено серии прибыли: оборванный ключ обрывает серию
		for _, at := range []int{4, 3} { // август (последний завершённый) и июль
			r := profitSeries(dfPtr(2020, time.January, 1))
			r.Months[at].Key = key
			if res := ProfitDecline(r); res.Evaluated || len(res.Flags) != 0 {
				t.Errorf("серия с ключом %q в позиции %d: оценено %v (флагов %d), ожидалось: не оценено", key, at, res.Evaluated, len(res.Flags))
			}
		}
	}
}

// S1: при неизвестной data_from правило не оценивается до всех остальных проверок, в том числе до проверки ключа
// prevMonth: чужой ключ при неизвестной data_from не паника, а «не оценено».
func TestCategoryChangeUnknownDataFromIsCheckedBeforeKeys(t *testing.T) {
	cats := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000)}
	cur := dfReport(2026, time.September, 29, true, nil, cats...)
	wrongMonth := dfReport(2026, time.July, 31, false, nil, cats...) // ключ 2026-07, а база сентября — 2026-08
	noPanic(t, "data_from неизвестна, чужой prevMonth", func() {
		res := CategoryChange(cur, &wrongMonth, nil)
		if res.Evaluated || len(res.Flags) != 0 {
			t.Errorf("оценено %v (флагов %d), ожидалось: не оценено", res.Evaluated, len(res.Flags))
		}
	})
	// Контроль: с известной data_from тот же чужой ключ остаётся ошибкой программирования.
	known := dfPtr(2020, time.January, 1)
	curKnown := dfReport(2026, time.September, 29, true, known, cats...)
	wrongKnown := dfReport(2026, time.July, 31, false, known, cats...)
	func() {
		defer func() {
			if recover() == nil {
				t.Errorf("контроль: чужой prevMonth при известной data_from должен паниковать")
			}
		}()
		CategoryChange(curKnown, &wrongKnown, nil)
	}()
}

// S2: monthCoverage возвращает точные значения (не только «полное / не полное»): данных не было, частично, полностью.
func TestMonthCoverageValues(t *testing.T) {
	for _, c := range []struct {
		name string
		key  string
		df   *reports.Date
		want coverage
	}{
		{"data_from через месяц после его конца", "2026-07", dfPtr(2026, time.September, 1), coverageNone},
		{"data_from на следующий день после конца месяца", "2026-07", dfPtr(2026, time.August, 1), coverageNone},
		{"data_from в последний день месяца", "2026-07", dfPtr(2026, time.July, 31), coveragePartial},
		{"data_from в середине месяца", "2026-07", dfPtr(2026, time.July, 15), coveragePartial},
		{"data_from 2-го числа", "2026-07", dfPtr(2026, time.July, 2), coveragePartial},
		{"data_from 1-го числа", "2026-07", dfPtr(2026, time.July, 1), coverageFull},
		{"data_from за день до начала", "2026-07", dfPtr(2026, time.June, 30), coverageFull},
		{"февраль високосного года, data_from 29-го", "2028-02", dfPtr(2028, time.February, 29), coveragePartial},
		{"февраль, data_from 1 марта", "2026-02", dfPtr(2026, time.March, 1), coverageNone},
		{"data_from неизвестна", "2026-07", nil, coverageUnknown},
	} {
		if got := monthCoverage(c.key, c.df); got != c.want {
			t.Errorf("%s: покрытие %d, ожидалось %d", c.name, got, c.want)
		}
	}
}
