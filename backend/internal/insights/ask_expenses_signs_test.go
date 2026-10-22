package insights

import (
	"fmt"
	"regexp"
	"strconv"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/reports"
)

// Ответ /ask по расходам при отрицательных суммах (возвраты; ограничения на колонке нет). Принцип: отрицательная
// сумма расходом не называется, процент и доля берутся только там, где они осмысленны, а сравнение, которого не
// было, не выдаётся за «всё стабильно».

const (
	notComparableText = "Сравнить расходы с прошлым периодом нельзя: итог периода или прошлого периода не положителен."
	unassessedText    = "По статьям расходов сравнение не проводилось."
)

func sepTotalText(amount int64) string {
	return askNorm("Расходы за 1–29 сентября — ") + rs(amount) + "."
}

func augTotalText(amount int64) string {
	return askNorm("Расходы за август — ") + rs(amount) + "."
}

func wantAnswer(t *testing.T, name string, a Answer, kinds []string, texts []string) {
	t.Helper()
	wantList(t, name+": виды", exKinds(a), kinds...)
	if len(texts) > 0 {
		wantList(t, name+": тексты", exTexts(a), texts...)
	}
}

func TestAskExpensesNegativeAmounts(t *testing.T) {
	// N1: сентябрь не закончен, в базе (августе) есть возврат, роста нет: статьи не сравнивались.
	t.Run("N1 неполный месяц, возврат в базе, роста нет", func(t *testing.T) {
		f := exPartial(
			[]reports.ExpenseCategory{cat("Аренда", rub(70_000), 0)},
			[]reports.ExpenseCategory{cat("Аренда", rub(100_000), 0), cat("Возврат", -rub(20_000), 0)})
		wantAnswer(t, "N1", exAsk(t, f, "this_month", nil),
			[]string{"expenses_total", "expenses_categories_unassessed"},
			[]string{sepTotalText(rub(70_000)), unassessedText})
	})
	t.Run("N1б неполный месяц, возврат в базе, рост по итогу", func(t *testing.T) {
		f := exPartial(
			[]reports.ExpenseCategory{cat("Аренда", rub(120_000), 0)},
			[]reports.ExpenseCategory{cat("Аренда", rub(100_000), 0), cat("Возврат", -rub(20_000), 0)})
		wantAnswer(t, "N1б", exAsk(t, f, "this_month", nil),
			[]string{"expenses_change", "expenses_categories_unassessed"},
			[]string{"Расходы месяца уже " + rs(rub(120_000)) + " — на 50% больше, чем за весь прошлый месяц (" + rs(rub(80_000)) + ").", unassessedText})
	})
	// N2: целый месяц, возврат в базе: итог растёт, статьи не сравнивались.
	t.Run("N2 целый месяц, возврат в базе", func(t *testing.T) {
		f := exComplete(cat("Аренда", rub(120_000), rub(100_000)), cat("Возврат", 0, -rub(20_000)))
		wantAnswer(t, "N2", exAsk(t, f, "last_month", nil),
			[]string{"expenses_change", "expenses_categories_unassessed"},
			[]string{"Расходы за месяц выросли на 50%: " + rs(rub(120_000)) + " против " + rs(rub(80_000)) + " месяцем ранее.", unassessedText})
	})
	// N3: итог базы отрицателен, итог периода положителен: итог периода, затем «сравнить нельзя»; ни процента, ни «выросли».
	t.Run("N3 итог базы отрицателен", func(t *testing.T) {
		f := exComplete(cat("Аренда", rub(100_000), 0), cat("Возврат", 0, -rub(50_000)))
		wantAnswer(t, "N3", exAsk(t, f, "last_month", nil),
			[]string{"expenses_total", "expenses_not_comparable"},
			[]string{augTotalText(rub(100_000)), notComparableText})
	})
	// N4: итог периода отрицателен: отрицательная сумма расходом не называется.
	t.Run("N4 итог периода отрицателен", func(t *testing.T) {
		f := exComplete(cat("Аренда", rub(30_000), rub(100_000)), cat("Возврат", -rub(50_000), 0))
		wantAnswer(t, "N4", exAsk(t, f, "last_month", nil),
			[]string{"expenses_not_comparable"}, []string{notComparableText})
	})
	t.Run("N4б итог периода ноль, итог базы отрицателен", func(t *testing.T) {
		f := exComplete(cat("Аренда", rub(50_000), 0), cat("Возврат", -rub(50_000), -rub(10_000)))
		wantAnswer(t, "N4б", exAsk(t, f, "last_month", nil),
			[]string{"expenses_not_comparable"}, []string{notComparableText})
	})
	t.Run("N4в неполный месяц, итог периода отрицателен", func(t *testing.T) {
		f := exPartial(
			[]reports.ExpenseCategory{cat("Аренда", rub(30_000), 0), cat("Возврат", -rub(50_000), 0)},
			[]reports.ExpenseCategory{cat("Аренда", rub(100_000), 0)})
		wantAnswer(t, "N4в", exAsk(t, f, "this_month", nil),
			[]string{"expenses_not_comparable"}, []string{notComparableText})
	})
	// N7: итог периода и итог базы отрицательны и равны (изменение 0): раньше это паника format.PercentExact.
	t.Run("N7 итог периода и итог базы отрицательны и равны", func(t *testing.T) {
		f := exComplete(cat("Возврат", -rub(15_000), -rub(15_000)))
		wantAnswer(t, "N7", exAsk(t, f, "last_month", nil),
			[]string{"expenses_not_comparable"}, []string{notComparableText})
	})
	// N8: статьи не сравнивались из-за возврата только в БАЗЕ; период без отрицательных статей, «Прочее» 30%:
	// находка о «Прочем» остаётся после фразы «статьи не сравнивались».
	t.Run("N8 возврат только в базе, «Прочее» заметно", func(t *testing.T) {
		f := exComplete(
			cat("Прочее", rub(30_000), rub(20_000)),
			cat("Аренда", rub(70_000), rub(60_000)),
			cat("Возврат", 0, -rub(10_000)))
		a := exAsk(t, f, "last_month", nil)
		wantAnswer(t, "N8", a,
			[]string{"expenses_change", "expenses_categories_unassessed", "expenses_other_share"}, nil)
		if texts := exTexts(a); len(texts) == 3 && texts[2] != "На статью «Прочее» приходится 30% расходов периода." {
			t.Errorf("N8: третья находка %q", texts[2])
		}
	})
	// N9: итог базы отрицателен (в июле только возврат), период без возвратов, «Прочее» 30%: после «сравнить нельзя»
	// находка о «Прочем» остаётся.
	t.Run("N9 итог базы отрицателен, «Прочее» заметно", func(t *testing.T) {
		f := exComplete(
			cat("Прочее", rub(30_000), 0),
			cat("Аренда", rub(70_000), 0),
			cat("Возврат", 0, -rub(50_000)))
		wantAnswer(t, "N9", exAsk(t, f, "last_month", nil),
			[]string{"expenses_total", "expenses_not_comparable", "expenses_other_share"},
			[]string{augTotalText(rub(100_000)), notComparableText, "На статью «Прочее» приходится 30% расходов периода."})
	})
	// N5: «Прочее» 100 при итоге 30 (возврат 120): доля была бы 333%. «Прочее» не строится, статьи не сравнивались.
	t.Run("N5 доля «Прочего» от итога меньше самой статьи", func(t *testing.T) {
		f := exComplete(cat("Прочее", rub(100_000), rub(20_000)), cat("Аренда", rub(50_000), rub(30_000)), cat("Возврат", -rub(120_000), 0))
		a := exAsk(t, f, "last_month", nil)
		wantList(t, "N5: виды", exKinds(a), "expenses_change", "expenses_categories_unassessed")
		for _, text := range exTexts(a) {
			if strings.Contains(text, "Прочее") || strings.Contains(text, "%") && strings.Contains(text, "приходится") {
				t.Errorf("N5: доля «Прочего» в ответе: %q", text)
			}
		}
	})
	// N6: ветки данных: итог периода отрицателен, а база неполна или раньше данных.
	t.Run("N6 база неполна, итог периода отрицателен", func(t *testing.T) {
		f := dfComplete(dfPtr(2026, time.July, 10), cat("Аренда", rub(30_000), 0), cat("Возврат", -rub(50_000), 0))
		a := exAsk(t, f, "last_month", nil)
		wantList(t, "N6", exKinds(a), "expenses_not_comparable", "expenses_base_incomplete")
	})
	t.Run("N6б база до данных, итог периода отрицателен", func(t *testing.T) {
		f := dfComplete(dfPtr(2026, time.August, 1), cat("Аренда", rub(30_000), 0), cat("Возврат", -rub(50_000), 0))
		a := exAsk(t, f, "last_month", nil)
		wantList(t, "N6б", exKinds(a), "expenses_not_comparable", "expenses_base_before_data")
	})
}

// «Прочее» не строится, если сумма любой статьи отрицательна: ни в одной ветке ответа.
func TestAskExpensesOtherShareNeverWithNegativeCategory(t *testing.T) {
	withReturn := []reports.ExpenseCategory{cat("Прочее", rub(100_000), 0), cat("Аренда", rub(50_000), 0), cat("Возврат", -rub(20_000), 0)}
	noReturn := []reports.ExpenseCategory{cat("Прочее", rub(100_000), 0), cat("Аренда", rub(50_000), 0)}
	withReturnBase := []reports.ExpenseCategory{cat("Прочее", rub(100_000), rub(50_000)), cat("Аренда", rub(50_000), rub(50_000)), cat("Возврат", -rub(20_000), 0)}
	for _, c := range []struct {
		name string
		f    *exFake
		per  string
		want []string
	}{
		{"обычный путь", exComplete(withReturnBase...), "last_month", []string{"expenses_change", "expenses_categories_unassessed"}},
		{"база пуста", exComplete(withReturn...), "last_month", []string{"expenses_total", "expenses_no_base"}},
		{"база неполна", dfComplete(dfPtr(2026, time.July, 10), withReturn...), "last_month", []string{"expenses_total", "expenses_base_incomplete"}},
		{"база до данных", dfComplete(dfPtr(2026, time.August, 1), withReturn...), "last_month", []string{"expenses_total", "expenses_base_before_data"}},
		// Контроль: без возврата то же самое «Прочее» строится.
		{"база пуста, без возврата", exComplete(noReturn...), "last_month", []string{"expenses_total", "expenses_no_base", "expenses_other_share"}},
		{"база неполна, без возврата", dfComplete(dfPtr(2026, time.July, 10), noReturn...), "last_month", []string{"expenses_total", "expenses_base_incomplete", "expenses_other_share"}},
	} {
		wantList(t, c.name, exKinds(exAsk(t, c.f, c.per, nil)), c.want...)
	}
}

// --- сетка: ветка ответа × знак итога периода × знак итога базы × знак статей ---

type amountSet struct {
	name   string
	amount [3]int64 // Прочее, Аренда, Возврат
	total  int64
	neg    bool // есть статья с отрицательной суммой
}

func mkSet(name string, other, rent, refund int64) amountSet {
	return amountSet{name: name, amount: [3]int64{rub(other), rub(rent), rub(refund)}, total: rub(other + rent + refund), neg: other < 0 || rent < 0 || refund < 0}
}

// Наборы: итог положительный / нулевой / отрицательный, со статьёй-возвратом и без.
var signSets = []amountSet{
	mkSet("плюс без возврата", 30_000, 70_000, 0),
	mkSet("плюс с возвратом", 100_000, 50_000, -120_000),
	mkSet("плюс, возврат меньше «Прочего»", 100_000, 50_000, -20_000),
	mkSet("ноль без статей", 0, 0, 0),
	mkSet("ноль с возвратом", 50_000, 0, -50_000),
	mkSet("минус", 10_000, 5_000, -30_000),
}

var (
	pctRe   = regexp.MustCompile(`(\d+(?:,\d+)?)\s?%`)
	minusRe = regexp.MustCompile(`[\x{2212}-]\s?\d`)
)

func TestAskExpensesSignGridInvariants(t *testing.T) {
	old := dfPtr(2020, time.January, 1)
	type branch struct {
		name   string
		period string
		build  func(cur, prev amountSet) *exFake
		// unknown — суммы в ответе не участвуют (нет вердикта о суммах).
	}
	mk := func(s amountSet) []reports.ExpenseCategory {
		names := [3]string{"Прочее", "Аренда", "Возврат"}
		var out []reports.ExpenseCategory
		for i, n := range names {
			out = append(out, cat(n, s.amount[i], 0))
		}
		return out
	}
	both := func(cur, prev amountSet) []reports.ExpenseCategory {
		names := [3]string{"Прочее", "Аренда", "Возврат"}
		var out []reports.ExpenseCategory
		for i, n := range names {
			out = append(out, cat(n, cur.amount[i], prev.amount[i]))
		}
		return out
	}
	branches := []branch{
		{"обычный путь", "last_month", func(c, p amountSet) *exFake { return dfComplete(old, both(c, p)...) }},
		{"неполный месяц", "this_month", func(c, p amountSet) *exFake { return dfPartial(old, mk(c), mk(p)) }},
		{"база неполна", "last_month", func(c, p amountSet) *exFake { return dfComplete(dfPtr(2026, time.July, 10), both(c, p)...) }},
		{"база до данных", "last_month", func(c, p amountSet) *exFake { return dfComplete(dfPtr(2026, time.August, 1), both(c, p)...) }},
		{"начало данных неизвестно", "last_month", func(c, p amountSet) *exFake { return dfComplete(nil, both(c, p)...) }},
	}
	for _, br := range branches {
		for _, cur := range signSets {
			for _, prev := range signSets {
				label := fmt.Sprintf("%s | период: %s | база: %s", br.name, cur.name, prev.name)
				noPanic(t, label, func() {
					a := exAsk(t, br.build(cur, prev), br.period, nil)
					checkExpensesInvariant(t, label, a, cur, prev, br.name)
				})
			}
		}
	}
}

func checkExpensesInvariant(t *testing.T, label string, a Answer, cur, prev amountSet, branch string) {
	t.Helper()
	if n := len(a.Findings); n < 1 || n > 3 {
		t.Errorf("%s: находок %d, ожидалось от 1 до 3: %q", label, n, exKinds(a))
	}
	baseKnown := branch == "обычный путь" || branch == "неполный месяц"
	for _, f := range a.Findings {
		text := askNorm(f.Text)
		if minusRe.MatchString(text) {
			t.Errorf("%s: отрицательное число в тексте: %q", label, text)
		}
		switch f.Kind {
		case "expenses_total", "expenses_change":
			if cur.total <= 0 {
				t.Errorf("%s: итог периода %d, а ответ называет его расходами (%s): %q", label, cur.total, f.Kind, text)
			}
		case "expenses_none_with_base":
			if cur.neg {
				t.Errorf("%s: «расходов нет» при статье с отрицательной суммой в периоде: %q", label, text)
			}
			if prev.total <= 0 {
				t.Errorf("%s: итог базы %d, а ответ называет его расходами прошлого периода: %q", label, prev.total, text)
			}
		case "expenses_none":
			if cur.neg {
				t.Errorf("%s: «расходов нет» при статье с отрицательной суммой в периоде: %q", label, text)
			}
		case "expenses_no_base":
			if prev.neg {
				t.Errorf("%s: «расходов не было» при статье с отрицательной суммой в базе: %q", label, text)
			}
		case "expenses_categories_unassessed":
			if !cur.neg && !prev.neg {
				t.Errorf("%s: «статьи не сравнивались» без статьи с отрицательной суммой: %q", label, text)
			}
		case "expenses_other_share":
			if cur.neg || cur.total <= 0 {
				t.Errorf("%s: доля «Прочего» построена при отрицательной статье или неположительном итоге: %q", label, text)
			}
		}
		if f.Kind == "expenses_change" && baseKnown && prev.total <= 0 {
			t.Errorf("%s: сравнение с неположительной базой: %q", label, text)
		}
		for _, m := range pctRe.FindAllStringSubmatch(text, -1) {
			v, err := strconv.ParseFloat(strings.Replace(m[1], ",", ".", 1), 64)
			if err != nil {
				t.Fatalf("%s: процент %q не разобран", label, m[0])
			}
			if f.Kind == "expenses_other_share" && v > 100 {
				t.Errorf("%s: доля «Прочего» %v%% больше 100%%: %q", label, v, text)
			}
			if strings.Contains(text, "снизились") && v >= 100 {
				t.Errorf("%s: снижение на %v%%: %q", label, v, text)
			}
		}
	}
}

// Evaluated == false при положительных итогах и полном покрытии бывает только при отрицательной статье
// (в периоде или в базе): иначе «статьи не сравнивались» говорило бы неправду.
func TestCategoryChangeUnevaluatedWithPositiveTotalsNeedsNegativeCategory(t *testing.T) {
	vals := []int64{-2, -1, 0, 1, 2}
	for _, partial := range []bool{false, true} {
		for _, a0 := range vals {
			for _, a1 := range vals {
				for _, a2 := range vals {
					for _, b0 := range vals {
						for _, b1 := range vals {
							for _, b2 := range vals {
								cur := [3]int64{a0, a1, a2}
								prev := [3]int64{b0, b1, b2}
								names := [3]string{"Прочее", "Аренда", "Налоги"}
								var curCats, prevCats []reports.ExpenseCategory
								var neg bool
								var curTotal, prevTotal int64
								for i := range names {
									curCats = append(curCats, cat(names[i], cur[i]*1_000_000, prev[i]*1_000_000))
									prevCats = append(prevCats, cat(names[i], prev[i]*1_000_000, 0))
									neg = neg || cur[i] < 0 || prev[i] < 0
									curTotal += cur[i]
									prevTotal += prev[i]
								}
								if curTotal <= 0 || prevTotal <= 0 || neg {
									continue
								}
								var res Result
								if partial {
									p := exReport(2026, time.August, 31, false, prevCats...)
									res = CategoryChange(exReport(2026, time.September, 29, true, curCats...), &p, nil)
								} else {
									res = CategoryChange(exReport(2026, time.August, 31, false, curCats...), nil, nil)
								}
								if !res.Evaluated {
									t.Fatalf("partial=%v, период %v, база %v: правило не оценено без отрицательных статей", partial, cur, prev)
								}
							}
						}
					}
				}
			}
		}
	}
}

const (
	noneText   = "В данных за этот период расходов нет."
	noneMonth  = "В данных за этот месяц расходов пока нет."
	noBaseText = "Сравнить не с чем: расходов за прошлый период в данных нет."
)

// Ноль, полученный из расхода и равного ему возврата, не «расходов нет» и не «расходов не было»: это несравнимый
// итог. Если все статьи нулевые, прежние ответы остаются.
func TestAskExpensesZeroTotalWithReturn(t *testing.T) {
	zeroWithReturn := func() []reports.ExpenseCategory {
		return []reports.ExpenseCategory{cat("Аренда", rub(50_000), 0), cat("Возврат", -rub(50_000), 0)}
	}
	t.Run("период 0 с возвратом, целый месяц", func(t *testing.T) {
		f := exComplete(cat("Аренда", rub(50_000), rub(100_000)), cat("Возврат", -rub(50_000), 0))
		wantAnswer(t, "Z1", exAsk(t, f, "last_month", nil), []string{"expenses_not_comparable"}, []string{notComparableText})
	})
	t.Run("период 0 с возвратом, неполный месяц", func(t *testing.T) {
		f := exPartial(zeroWithReturn(), []reports.ExpenseCategory{cat("Аренда", rub(100_000), 0)})
		wantAnswer(t, "Z2", exAsk(t, f, "this_month", nil), []string{"expenses_not_comparable"}, []string{notComparableText})
	})
	t.Run("база 0 с возвратом, целый месяц", func(t *testing.T) {
		f := exComplete(cat("Аренда", rub(100_000), rub(50_000)), cat("Возврат", 0, -rub(50_000)))
		wantAnswer(t, "Z3", exAsk(t, f, "last_month", nil),
			[]string{"expenses_total", "expenses_not_comparable"}, []string{augTotalText(rub(100_000)), notComparableText})
	})
	t.Run("база 0 с возвратом, неполный месяц", func(t *testing.T) {
		f := exPartial([]reports.ExpenseCategory{cat("Аренда", rub(70_000), 0)}, zeroWithReturn())
		wantAnswer(t, "Z4", exAsk(t, f, "this_month", nil),
			[]string{"expenses_total", "expenses_not_comparable"}, []string{sepTotalText(rub(70_000)), notComparableText})
	})
	t.Run("ветка «база неполна»: период 0 с возвратом", func(t *testing.T) {
		f := dfComplete(dfPtr(2026, time.July, 10), zeroWithReturn()...)
		wantList(t, "Z5", exKinds(exAsk(t, f, "last_month", nil)), "expenses_not_comparable", "expenses_base_incomplete")
	})
	t.Run("ветка «база до данных»: период 0 с возвратом", func(t *testing.T) {
		f := dfComplete(dfPtr(2026, time.August, 1), zeroWithReturn()...)
		wantList(t, "Z6", exKinds(exAsk(t, f, "last_month", nil)), "expenses_not_comparable", "expenses_base_before_data")
	})

	// Контроль: все статьи нулевые — прежние ответы.
	t.Run("контроль: все нули, целый месяц, база положительна", func(t *testing.T) {
		f := exComplete(cat("Аренда", 0, rub(100_000)))
		wantAnswer(t, "C1", exAsk(t, f, "last_month", nil), []string{"expenses_none_with_base"},
			[]string{"За период расходов в данных нет, а в прошлом периоде было " + rs(rub(100_000)) + "."})
	})
	t.Run("контроль: все нули, целый месяц, база нулевая", func(t *testing.T) {
		f := exComplete(cat("Аренда", 0, 0))
		wantAnswer(t, "C2", exAsk(t, f, "last_month", nil), []string{"expenses_none"}, []string{noneText})
	})
	t.Run("контроль: все нули, неполный месяц", func(t *testing.T) {
		f := exPartial([]reports.ExpenseCategory{cat("Аренда", 0, 0)}, []reports.ExpenseCategory{cat("Аренда", rub(100_000), 0)})
		wantAnswer(t, "C3", exAsk(t, f, "this_month", nil), []string{"expenses_none"}, []string{noneMonth})
	})
	t.Run("контроль: база из нулей, период положителен", func(t *testing.T) {
		f := exComplete(cat("Аренда", rub(100_000), 0))
		wantAnswer(t, "C4", exAsk(t, f, "last_month", nil),
			[]string{"expenses_total", "expenses_no_base"}, []string{augTotalText(rub(100_000)), noBaseText})
	})
	t.Run("контроль: база из нулей, неполный месяц", func(t *testing.T) {
		f := exPartial([]reports.ExpenseCategory{cat("Аренда", rub(70_000), 0)}, []reports.ExpenseCategory{cat("Аренда", 0, 0)})
		wantAnswer(t, "C5", exAsk(t, f, "this_month", nil),
			[]string{"expenses_total", "expenses_no_base"}, []string{sepTotalText(rub(70_000)), noBaseText})
	})
	t.Run("контроль: ветка «база неполна», все нули", func(t *testing.T) {
		f := dfComplete(dfPtr(2026, time.July, 10), cat("Аренда", 0, 0))
		wantList(t, "C6", exKinds(exAsk(t, f, "last_month", nil)), "expenses_none", "expenses_base_incomplete")
	})
	t.Run("контроль: ветка «база до данных», все нули", func(t *testing.T) {
		f := dfComplete(dfPtr(2026, time.August, 1), cat("Аренда", 0, 0))
		wantList(t, "C7", exKinds(exAsk(t, f, "last_month", nil)), "expenses_none", "expenses_base_before_data")
	})
}

// Прямой вызов expensesFindings для неполного месяца без отчёта за прошлый месяц (prev == nil). Через Ask такой
// вызов недостижим (askExpenses отсекает его раньше), но функция не должна выдавать отсутствие базы за
// «базу с возвратом».
func TestExpensesFindingsPartialWithoutPrevious(t *testing.T) {
	kindsAndTexts := func(fs []finding) (kinds, texts []string) {
		for _, f := range fs {
			kinds = append(kinds, string(f.kind))
			texts = append(texts, askNorm(f.phrase.Text()))
		}
		return
	}
	for _, c := range []struct {
		name  string
		cats  []reports.ExpenseCategory
		kinds []string
		texts []string
	}{
		{"(а) итог больше нуля, отрицательная статья периода, базы нет",
			[]reports.ExpenseCategory{cat("Аренда", rub(70_000), 0), cat("Возврат", -rub(10_000), 0)},
			[]string{"expenses_total", "expenses_no_base"}, []string{sepTotalText(rub(60_000)), noBaseText}},
		{"(б) контроль: то же без отрицательной статьи",
			[]reports.ExpenseCategory{cat("Аренда", rub(70_000), 0)},
			[]string{"expenses_total", "expenses_no_base"}, []string{sepTotalText(rub(70_000)), noBaseText}},
		{"(в) контроль: итог 0, статьи нулевые",
			[]reports.ExpenseCategory{cat("Аренда", 0, 0)},
			[]string{"expenses_none"}, []string{noneMonth}},
	} {
		noPanic(t, c.name, func() {
			kinds, texts := kindsAndTexts(expensesFindings(exReport(2026, time.September, 29, true, c.cats...), nil))
			wantList(t, c.name+": виды", kinds, c.kinds...)
			wantList(t, c.name+": тексты", texts, c.texts...)
		})
	}
}

// otherShareFinding не доверяет итогу: при несогласованных входах (итог не больше нуля, а статьи положительные) находка
// «Прочее» не строится и деления на ноль нет. Через ответ /ask это недостижимо (итог равен сумме статей, а отрицательная
// статья отсекается раньше), поэтому защиту `total <= 0` проверяет прямой вызов.
func TestOtherShareFindingIgnoresNonPositiveTotalEvenWithPositiveCategories(t *testing.T) {
	positive := []reports.ExpenseCategory{cat("Прочее", 30_000_000, 0), cat("Аренда", 70_000_000, 0)}
	for _, c := range []struct {
		name  string
		cats  []reports.ExpenseCategory
		total int64
		want  int // находок «Прочее»
	}{
		{"итог 0 при положительных статьях (деление на ноль)", positive, 0, 0},
		{"итог отрицательный при положительных статьях", positive, -15_000_000, 0},
		{"итог 0, все статьи нулевые", []reports.ExpenseCategory{cat("Прочее", 0, 0), cat("Аренда", 0, 0)}, 0, 0},
		{"контроль: итог равен сумме статей", positive, 100_000_000, 1},
	} {
		noPanic(t, c.name, func() {
			got := otherShareFinding(reports.ExpensesReport{Categories: c.cats}, c.total)
			if len(got) != c.want {
				t.Errorf("%s: находок «Прочее» %d, ожидалось %d", c.name, len(got), c.want)
			}
		})
	}
}
