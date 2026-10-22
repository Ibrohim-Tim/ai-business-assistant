package insights

import (
	"fmt"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/reports"
)

// Карточки «Обзор» и первый день данных (data_from). Правило не оценивается, если не может утверждать:
// category_change — когда база (предыдущий месяц) не целиком после data_from (общий periodCoverage),
// когда базы или итога периода нет, когда суммы статей отрицательны; profit_decline — когда месяц серии
// начинается раньше data_from (месяц, содержащий data_from не с первого числа, неизвестен).

// --- category_change: покрытие базы ---

func catCompleteAug(df *reports.Date) reports.ExpensesReport {
	return dfReport(2026, time.August, 31, false, df, cat("Аренда", 130_000_000, 100_000_000))
}

func catPartialSep(df *reports.Date) (reports.ExpensesReport, *reports.ExpensesReport) {
	cur := dfReport(2026, time.September, 29, true, df, cat("Аренда", 130_000_000, 0))
	prev := dfReport(2026, time.August, 31, false, df, cat("Аренда", 100_000_000, 0))
	return cur, &prev
}

func TestCategoryChangeBaseCoverageBoundaries(t *testing.T) {
	type row struct {
		name string
		df   *reports.Date
		want bool // оценено ли правило
	}
	complete := []row{
		{"целый август, данные с января", dfPtr(2026, time.January, 1), true},
		{"база июль начинается ровно в data_from (1 июля): полная", dfPtr(2026, time.July, 1), true},
		{"data_from днём раньше начала базы (30 июня)", dfPtr(2026, time.June, 30), true},
		{"data_from на день позже начала базы (2 июля): база неполна", dfPtr(2026, time.July, 2), false},
		{"data_from в последний день базы (31 июля)", dfPtr(2026, time.July, 31), false},
		{"data_from в первый день периода (1 августа): базы не было", dfPtr(2026, time.August, 1), false},
		{"data_from внутри периода (15 августа)", dfPtr(2026, time.August, 15), false},
		{"data_from неизвестна", nil, false},
	}
	for _, c := range complete {
		res := CategoryChange(catCompleteAug(c.df), nil, nil)
		if res.Evaluated != c.want {
			t.Errorf("целый месяц, %s: оценено %v, ожидалось %v (флагов %d)", c.name, res.Evaluated, c.want, len(res.Flags))
		}
		if c.want && len(res.Flags) != 1 {
			t.Errorf("целый месяц, %s: флагов %d, ожидался один (рост аренды на 30%%)", c.name, len(res.Flags))
		}
		if !c.want && len(res.Flags) != 0 {
			t.Errorf("целый месяц, %s: правило не оценено, а флагов %d", c.name, len(res.Flags))
		}
	}
	partial := []row{
		{"неполный сентябрь, август покрыт с 1 августа", dfPtr(2026, time.August, 1), true},
		{"данные с января", dfPtr(2026, time.January, 1), true},
		{"data_from 2 августа: полный август неполон", dfPtr(2026, time.August, 2), false},
		{"data_from в последний день августа", dfPtr(2026, time.August, 31), false},
		{"data_from 1 сентября: августа не было", dfPtr(2026, time.September, 1), false},
		{"data_from 10 сентября: период начинается раньше данных", dfPtr(2026, time.September, 10), false},
		{"data_from неизвестна", nil, false},
	}
	for _, c := range partial {
		cur, prev := catPartialSep(c.df)
		res := CategoryChange(cur, prev, nil)
		if res.Evaluated != c.want {
			t.Errorf("неполный месяц, %s: оценено %v, ожидалось %v (флагов %d)", c.name, res.Evaluated, c.want, len(res.Flags))
		}
		if !c.want && len(res.Flags) != 0 {
			t.Errorf("неполный месяц, %s: правило не оценено, а флагов %d", c.name, len(res.Flags))
		}
	}
}

// --- category_change: знаки и пороги ---

// gridExpect — независимая от кода ожидаемая классификация одной статьи (база b, период c, оба не меньше нуля).
func gridExpect(b, c int64, partial bool) (flagged bool, tier Tier) {
	switch {
	case b == 0 && c == 0:
		return false, ""
	case b == 0:
		return true, TierSpike
	case c == 0:
		return !partial, TierSpike
	}
	if partial && c <= b {
		return false, ""
	}
	if c >= 2*b {
		return true, TierSpike
	}
	d := c - b
	if d < 0 {
		d = -d
	}
	if d*100 > 15*b {
		return true, TierChange
	}
	return false, ""
}

func TestCategoryChangeSignGrid(t *testing.T) {
	bases := []int64{-1000, -1, 0, 1, 1000}
	curs := []int64{-1000, -1, 0, 1, 850, 1000, 1149, 1150, 1151, 1999, 2000, 3000}
	for _, filler := range []bool{true, false} {
		for _, partial := range []bool{false, true} {
			for _, b := range bases {
				for _, c := range curs {
					label := fmt.Sprintf("база %d, период %d, filler=%v, неполный=%v", b, c, filler, partial)
					noPanic(t, label, func() {
						cats := []reports.ExpenseCategory{cat("Аренда", c, b)}
						prevCats := []reports.ExpenseCategory{cat("Аренда", b, 0)}
						baseTotal, curTotal := b, c
						if filler {
							cats = append(cats, cat("Налоги", 5000, 5000))
							prevCats = append(prevCats, cat("Налоги", 5000, 0))
							baseTotal, curTotal = b+5000, c+5000
						}
						df := dfPtr(2020, time.January, 1)
						var res Result
						if partial {
							cur := dfReport(2026, time.September, 29, true, df, cats...)
							prev := dfReport(2026, time.August, 31, false, df, prevCats...)
							res = CategoryChange(cur, &prev, nil)
						} else {
							res = CategoryChange(dfReport(2026, time.August, 31, false, df, cats...), nil, nil)
						}

						negative := b < 0 || c < 0
						wantEvaluated := baseTotal > 0 && !negative && (partial || curTotal > 0)
						if res.Evaluated != wantEvaluated {
							t.Errorf("%s: оценено %v, ожидалось %v", label, res.Evaluated, wantEvaluated)
						}
						if !res.Evaluated {
							if len(res.Flags) != 0 {
								t.Errorf("%s: правило не оценено, а флагов %d", label, len(res.Flags))
							}
							return
						}
						var got *Flag
						for i := range res.Flags {
							f := res.Flags[i]
							facts := factsAs[CategoryChangeFacts](f)
							if facts.PreviousKopecks < 0 || facts.CurrentKopecks < 0 {
								t.Errorf("%s: в факте отрицательная сумма: %+v", label, facts)
							}
							if facts.ChangeBps != nil && *facts.ChangeBps < -10_000 {
								t.Errorf("%s: абсурдный процент %d б.п.", label, *facts.ChangeBps)
							}
							if txt := PhraseFor(f).Text(); strings.Contains(txt, "−") {
								t.Errorf("%s: в тексте отрицательная сумма: %q", label, txt)
							}
							if f.Subject == "Аренда" {
								got = &res.Flags[i]
							}
						}
						wantFlag, wantTier := gridExpect(b, c, partial)
						if (got != nil) != wantFlag || (got != nil && got.Tier != wantTier) {
							t.Errorf("%s: флаг по «Аренде» %v (уровень %v), ожидался %v (%v)", label, got != nil, tierOf(got), wantFlag, wantTier)
						}
					})
				}
			}
		}
	}
}

func tierOf(f *Flag) Tier {
	if f == nil {
		return ""
	}
	return f.Tier
}

// --- profit_decline: покрытие месяцев ---

// profitSeries — ряд Apr…Aug 2026 с убывающей прибылью (500, 400, 300, 200, 100) и неполный сентябрь. Месяцы, целиком
// предшествующие data_from, без сумм (как в отчёте); месяц с data_from внутри, как в отчёте, с суммой.
func profitSeries(df *reports.Date) reports.ProfitReport {
	asOf := testAsOf
	months := []struct {
		key    string
		profit int64
		last   time.Time
	}{
		{"2026-04", 500, nd(2026, 4, 30).Time()}, {"2026-05", 400, nd(2026, 5, 31).Time()}, {"2026-06", 300, nd(2026, 6, 30).Time()},
		{"2026-07", 200, nd(2026, 7, 31).Time()}, {"2026-08", 100, nd(2026, 8, 31).Time()},
	}
	r := reports.ProfitReport{AsOf: &asOf, DataFrom: df}
	for _, m := range months {
		pm := reports.ProfitMonth{Key: m.key}
		if df == nil || !m.last.Before(df.Time()) {
			p := m.profit * 100_000
			pm.ProfitKopecks = &p
		}
		r.Months = append(r.Months, pm)
	}
	sep := int64(10_000_000)
	r.Months = append(r.Months, reports.ProfitMonth{Key: "2026-09", Partial: true, ProfitKopecks: &sep})
	return r
}

func TestProfitDeclineMonthCoverageBoundaries(t *testing.T) {
	for _, c := range []struct {
		name      string
		df        *reports.Date
		evaluated bool
		declines  int
		from      string
	}{
		{"данные с 1 апреля: апрель полный, четыре снижения", dfPtr(2026, time.April, 1), true, 4, "2026-04"},
		{"data_from 2 апреля: апрель неизвестен, серия с мая", dfPtr(2026, time.April, 2), true, 3, "2026-05"},
		{"data_from 1 мая: апрель без сумм, серия с мая", dfPtr(2026, time.May, 1), true, 3, "2026-05"},
		{"data_from 2 мая: май неизвестен, остаются июнь–август", dfPtr(2026, time.May, 2), false, 0, ""},
		{"data_from в последний день мая", dfPtr(2026, time.May, 31), false, 0, ""},
		{"data_from 1 июня: июнь–август, три месяца мало", dfPtr(2026, time.June, 1), false, 0, ""},
		{"data_from неизвестна", nil, false, 0, ""},
	} {
		res := ProfitDecline(profitSeries(c.df))
		if res.Evaluated != c.evaluated {
			t.Errorf("%s: оценено %v, ожидалось %v (флагов %d)", c.name, res.Evaluated, c.evaluated, len(res.Flags))
			continue
		}
		if !c.evaluated {
			if len(res.Flags) != 0 {
				t.Errorf("%s: правило не оценено, а флагов %d", c.name, len(res.Flags))
			}
			continue
		}
		if len(res.Flags) != 1 {
			t.Errorf("%s: флагов %d, ожидался один", c.name, len(res.Flags))
			continue
		}
		facts := factsAs[ProfitDeclineFacts](res.Flags[0])
		if facts.Declines != c.declines || facts.FromMonth != c.from {
			t.Errorf("%s: снижений %d с %s, ожидалось %d с %s", c.name, facts.Declines, facts.FromMonth, c.declines, c.from)
		}
	}
}

// Месяц целиком до data_from, но с заданной прибылью (отчёт так не отдаёт: там у такого месяца ProfitKopecks == nil,
// profitMonths в reports/profit.go), в серию не входит: без него звеньев меньше N+1 (правило не оценено), с ним
// прибыль падала бы три раза подряд (400, 300, 200, 100) и был бы флаг. Покрытие месяца проверяется само, а не через nil.
func TestProfitDeclineIgnoresMonthWhollyBeforeDataFromEvenWithProfit(t *testing.T) {
	r := profitSeries(dfPtr(2026, time.June, 1)) // июнь–август после data_from; апрель и май целиком до неё
	may := int64(400) * 100_000
	if r.Months[1].Key != "2026-05" || r.Months[1].ProfitKopecks != nil {
		t.Fatalf("фикстура изменилась: %+v", r.Months[1])
	}
	r.Months[1].ProfitKopecks = &may
	if res := ProfitDecline(r); res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("оценено %v (флагов %d): месяц целиком до data_from не должен входить в серию", res.Evaluated, len(res.Flags))
	}
	// Контроль: тот же ряд с data_from на 1 мая — май известен, четыре звена, флаг.
	r = profitSeries(dfPtr(2026, time.May, 1))
	if res := ProfitDecline(r); !res.Evaluated || len(res.Flags) != 1 {
		t.Errorf("контроль: оценено %v (флагов %d), ожидался флаг", res.Evaluated, len(res.Flags))
	}
}

// --- итог: пропущенное по покрытию правило не даёт «всё стабильно» ---

// withDataFrom проставляет первый день данных во все отчёты фейка Evaluate.
func withDataFrom(f *evFake, df *reports.Date) *evFake {
	for k, r := range f.expenses {
		r.DataFrom = df
		f.expenses[k] = r
	}
	for k, r := range f.profit {
		r.DataFrom = df
		f.profit[k] = r
	}
	return f
}

func TestEvaluateRuleSkippedByCoverageIsInconclusive(t *testing.T) {
	// Контроль: данные с давних пор, все правила оценены, флагов нет.
	ev := evRun(t, withDataFrom(evHealthy(evD29), dfPtr(2020, time.January, 1)))
	if ev.Status() != StatusAllClear || len(ev.NotEvaluated) != 0 {
		t.Fatalf("контроль: статус %s, не оценено %v", ev.Status(), ev.NotEvaluated)
	}

	// База category_change (август) начинается раньше data_from: правило пропущено, остальные ничего не нашли.
	ev = evRun(t, withDataFrom(evHealthy(evD29), dfPtr(2026, time.August, 15)))
	if ev.Status() != StatusInconclusive || ev.Chosen != nil || !hasRule(ev.NotEvaluated, RuleCategoryChange) {
		t.Errorf("база частично до data_from: статус %s, не оценено %v; ожидались inconclusive и category_change среди неоценённых",
			ev.Status(), ev.NotEvaluated)
	}
	if txt := StatusText(ev); !strings.Contains(txt, "изменения расходов") || strings.Contains(txt, "Всё стабильно") {
		t.Errorf("текст карточки: %q", txt)
	}

	// Месяц серии прибыли начинается раньше data_from: profit_decline пропущен.
	ev = evRun(t, withDataFrom(evHealthy(evD29), dfPtr(2026, time.July, 15)))
	if ev.Status() != StatusInconclusive || ev.Chosen != nil || !hasRule(ev.NotEvaluated, RuleProfitDecline) {
		t.Errorf("месяц серии частично до data_from: статус %s, не оценено %v; ожидались inconclusive и profit_decline среди неоценённых",
			ev.Status(), ev.NotEvaluated)
	}
	if txt := StatusText(ev); !strings.Contains(txt, "динамика прибыли") || strings.Contains(txt, "Всё стабильно") {
		t.Errorf("текст карточки: %q", txt)
	}
}

func hasRule(rules []Rule, want Rule) bool {
	for _, r := range rules {
		if r == want {
			return true
		}
	}
	return false
}

// --- category_change: сезонное подавление (yearAgo) только при полном покрытии прошлого года ---

// yearAgoSuppression: целый сентябрь 2026 с ростом аренды на 30%, и в сентябре 2025 аренда выросла так же
// (подавление сезонности). Прошлый год учитывается, только если и месяц год назад, и месяц перед ним
// (база его изменения) целиком после data_from; иначе отчёт за прошлый год считается отсутствующим и флаг остаётся.
func TestCategoryChangeYearAgoCountsOnlyWhenFullyCovered(t *testing.T) {
	cats := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000)}
	for _, c := range []struct {
		name       string
		df         *reports.Date
		suppressed bool // флаг подавлен сезонностью прошлого года
		evaluated  bool
	}{
		{"данные давно: прошлый год покрыт", dfPtr(2025, time.January, 1), true, true},
		{"месяц перед прошлогодним (август 2025) начинается ровно в data_from: покрыт", dfPtr(2025, time.August, 1), true, true},
		{"тот же месяц на день позже (2 августа 2025): прошлый год отсутствует, флаг остаётся", dfPtr(2025, time.August, 2), false, true},
		{"прошлогодний сентябрь начинается ровно в data_from, база его изменения до данных: отсутствует", dfPtr(2025, time.September, 1), false, true},
		{"data_from внутри прошлогоднего сентября", dfPtr(2025, time.September, 15), false, true},
		{"data_from неизвестна: правило не оценено", nil, false, false},
	} {
		cur := dfReport(2026, time.September, 30, false, c.df, cats...)
		yearAgo := dfReport(2025, time.September, 30, false, c.df, cats...)
		res := CategoryChange(cur, nil, &yearAgo)
		if res.Evaluated != c.evaluated {
			t.Errorf("%s: оценено %v, ожидалось %v", c.name, res.Evaluated, c.evaluated)
			continue
		}
		if !c.evaluated {
			if len(res.Flags) != 0 {
				t.Errorf("%s: правило не оценено, а флагов %d", c.name, len(res.Flags))
			}
			continue
		}
		if flagged := len(res.Flags) == 1; flagged == c.suppressed {
			t.Errorf("%s: флагов %d, подавление ожидалось %v", c.name, len(res.Flags), c.suppressed)
		}
	}
}
