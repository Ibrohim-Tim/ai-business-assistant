package insights

import (
	"fmt"
	"math/rand"
	"reflect"
	"strings"
	"testing"
)

func mk(rule Rule, tier Tier, subject string, weight int64) Flag {
	return NewFlag(rule, tier, subject, weight, testFacts{})
}

// describe — компактная запись результата Select для сравнения: выбранный
// флаг и остальные по порядку.
func describe(chosen *Flag, others []Flag) string {
	var b strings.Builder
	if chosen == nil {
		b.WriteString("<nil>")
	} else {
		b.WriteString(fmt.Sprintf("%s/%s/%s/%d", chosen.Rule, chosen.Tier, chosen.Subject, chosen.Weight))
	}
	for _, o := range others {
		b.WriteString(fmt.Sprintf(" | %s/%s/%s/%d", o.Rule, o.Tier, o.Subject, o.Weight))
	}
	return b.String()
}

func TestSelectEmptyInput(t *testing.T) {
	for _, in := range [][]Flag{nil, {}} {
		chosen, others := Select(in)
		if chosen != nil || others != nil {
			t.Errorf("Select(%v) = %v, %v: для пустого входа ожидалось nil, nil", in, chosen, others)
		}
	}
}

func TestSelectSingleFlag(t *testing.T) {
	f := mk(RuleProfitDecline, TierNone, "", 7)
	chosen, others := Select([]Flag{f})
	if chosen == nil || chosen.Rule != RuleProfitDecline || chosen.Weight != 7 {
		t.Fatalf("chosen = %+v", chosen)
	}
	if others == nil || len(others) != 0 {
		t.Errorf("others = %#v, ожидался пустой непустой-nil срез", others)
	}
}

// Один флаг на каждую строку таблицы, вход перемешан: выбран ранг 1, остальные
// идут строго в порядке таблицы.
func TestSelectFollowsThePriorityTable(t *testing.T) {
	var all []Flag
	for _, e := range priorityTable {
		all = append(all, mk(e.rule, e.tier, "s", 1))
	}
	rng := rand.New(rand.NewSource(1))
	for i := 0; i < 500; i++ {
		in := append([]Flag(nil), all...)
		rng.Shuffle(len(in), func(a, b int) { in[a], in[b] = in[b], in[a] })

		chosen, others := Select(in)
		got := append([]Flag{*chosen}, others...)
		if len(got) != len(priorityTable) {
			t.Fatalf("на выходе %d флагов, на входе %d: часть флагов потеряна", len(got), len(priorityTable))
		}
		for j, e := range priorityTable {
			if got[j].Rule != e.rule || got[j].Tier != e.tier {
				t.Fatalf("позиция %d: {%s, %q}, по таблице {%s, %q}", j+1, got[j].Rule, got[j].Tier, e.rule, e.tier)
			}
		}
	}
}

// Для КАЖДОГО из 1023 непустых подмножеств строк таблицы выбранным оказывается
// строка с наименьшим рангом из присутствующих, а остальные идут по рангам.
func TestSelectOnEverySubsetOfTheTable(t *testing.T) {
	n := len(priorityTable)
	for mask := 1; mask < 1<<n; mask++ {
		var in []Flag
		var wantRanks []int
		for i := 0; i < n; i++ {
			if mask&(1<<i) != 0 {
				in = append(in, mk(priorityTable[i].rule, priorityTable[i].tier, "s", 1))
				wantRanks = append(wantRanks, i+1)
			}
		}
		// развернуть вход, чтобы порядок на входе не совпадал с таблицей
		for a, b := 0, len(in)-1; a < b; a, b = a+1, b-1 {
			in[a], in[b] = in[b], in[a]
		}

		chosen, others := Select(in)
		got := append([]Flag{*chosen}, others...)
		if len(got) != len(wantRanks) {
			t.Fatalf("маска %b: получено %d флагов, ожидалось %d", mask, len(got), len(wantRanks))
		}
		for j, f := range got {
			if rank, _ := rankOf(f.Rule, f.Tier); rank != wantRanks[j] {
				t.Fatalf("маска %b, позиция %d: ранг %d, ожидался %d", mask, j, rank, wantRanks[j])
			}
		}
	}
}

func TestSelectOrdersByWeightWithinTheSameRow(t *testing.T) {
	t.Run("больше — важнее", func(t *testing.T) {
		chosen, others := Select([]Flag{
			mk(RuleReceivableOverdue, TierOver60, "малый", 100),
			mk(RuleReceivableOverdue, TierOver60, "крупный", 900),
			mk(RuleReceivableOverdue, TierOver60, "средний", 500),
		})
		if got := describe(chosen, others); !strings.HasPrefix(got, "receivable_overdue/over_60/крупный/900 | receivable_overdue/over_60/средний/500 | receivable_overdue/over_60/малый/100") {
			t.Errorf("порядок: %s", got)
		}
	})

	t.Run("запас хода: вес — минус число дней, меньше дней важнее", func(t *testing.T) {
		// Субъекты разные только затем, чтобы ключи не совпали: реальное правило
		// даёт один флаг запаса хода, а здесь проверяется направление веса.
		chosen, _ := Select([]Flag{
			mk(RuleRunway, TierCritical, "десять дней", -10),
			mk(RuleRunway, TierCritical, "три дня", -3),
		})
		if chosen.Weight != -3 {
			t.Errorf("выбран вес %d, ожидался -3 (3 дня запаса хуже, чем 10)", chosen.Weight)
		}
	})

	t.Run("отрицательные и нулевые веса сравниваются как числа", func(t *testing.T) {
		chosen, _ := Select([]Flag{
			mk(RuleCategoryChange, TierChange, "a", -5),
			mk(RuleCategoryChange, TierChange, "b", 0),
			mk(RuleCategoryChange, TierChange, "c", -1),
		})
		if chosen.Subject != "b" {
			t.Errorf("выбран %q, ожидался b (вес 0 — наибольший)", chosen.Subject)
		}
	})
}

func TestSelectBreaksTiesBySubject(t *testing.T) {
	chosen, others := Select([]Flag{
		mk(RuleReceivableOverdue, TierOver30, "Яблоко", 100),
		mk(RuleReceivableOverdue, TierOver30, "Арбуз", 100),
		mk(RuleReceivableOverdue, TierOver30, "Груша", 100),
	})
	got := []string{chosen.Subject, others[0].Subject, others[1].Subject}
	if !reflect.DeepEqual(got, []string{"Арбуз", "Груша", "Яблоко"}) {
		t.Errorf("при равном весе порядок по субъекту: %v, ожидалось [Арбуз Груша Яблоко]", got)
	}
}

// Результат не зависит от порядка флагов на входе: все перестановки набора с
// равными весами и субъектами дают один и тот же ответ.
func TestSelectIsIndependentOfInputOrder(t *testing.T) {
	base := []Flag{
		mk(RuleReceivableOverdue, TierOver60, "Б", 500),
		mk(RuleReceivableOverdue, TierOver60, "А", 500), // равный вес — по субъекту
		mk(RuleReceivableOverdue, TierOver60, "В", 900),
		mk(RuleProfitDecline, TierNone, "", 10),
		mk(RuleRunway, TierWarning, "Y", -5),
		mk(RuleRunway, TierWarning, "X", -5), // равный вес — по субъекту
		mk(RuleCategoryChange, TierChange, "аренда", 60),
		mk(RuleSeasonalOutlook, TierNone, "", 3800),
	}
	chosenRef, othersRef := Select(append([]Flag(nil), base...))
	want := describe(chosenRef, othersRef)

	count := 0
	permute(len(base), func(p []int) {
		in := make([]Flag, len(base))
		for i, idx := range p {
			in[i] = base[idx]
		}
		chosen, others := Select(in)
		if got := describe(chosen, others); got != want {
			t.Fatalf("перестановка %v дала другой результат:\n%s\nожидалось:\n%s", p, got, want)
		}
		count++
	})
	if count != 40320 {
		t.Fatalf("перебрано %d перестановок, ожидалось 8! = 40320", count)
	}
}

// permute вызывает f для каждой перестановки индексов 0..n-1 (алгоритм Хипа).
func permute(n int, f func([]int)) {
	p := make([]int, n)
	for i := range p {
		p[i] = i
	}
	c := make([]int, n)
	f(p)
	for i := 0; i < n; {
		if c[i] < i {
			if i%2 == 0 {
				p[0], p[i] = p[i], p[0]
			} else {
				p[c[i]], p[i] = p[i], p[c[i]]
			}
			f(p)
			c[i]++
			i = 0
		} else {
			c[i] = 0
			i++
		}
	}
}

// Сценарий демо-датасета на 29.09.2026: несколько флагов сразу, на карточку
// выходит просроченный долг СтройАльянса, остальные не теряются и идут в
// порядке приоритета.
func TestSelectDemoScenario(t *testing.T) {
	in := []Flag{
		mk(RuleCategoryChange, TierChange, "аренда", 6_000_000),                // +33% при плоской выручке
		mk(RuleProfitDecline, TierNone, "", 8_900_000),                         // 4 завершённых месяца подряд
		mk(RuleReceivableOverdue, TierOver60, "ООО «СтройАльянс»", 64_000_000), // 62 дня
		mk(RuleRunway, TierWarning, "", -21),                                   // около 22 дней запаса
	}
	chosen, others := Select(in)

	if chosen.Rule != RuleReceivableOverdue || chosen.Subject != "ООО «СтройАльянс»" {
		t.Fatalf("на карточку вышло %+v, ожидался долг СтройАльянса", *chosen)
	}
	wantOthers := []Rule{RuleProfitDecline, RuleRunway, RuleCategoryChange}
	if len(others) != len(wantOthers) {
		t.Fatalf("остальных флагов %d, ожидалось %d", len(others), len(wantOthers))
	}
	for i, r := range wantOthers {
		if others[i].Rule != r {
			t.Errorf("остальные, позиция %d: %s, ожидалось %s", i, others[i].Rule, r)
		}
	}
}

func TestSelectKeepsEveryFlag(t *testing.T) {
	in := []Flag{
		mk(RuleCashGap, TierWithReceivables, "", 1),
		mk(RuleReceivableOverdue, TierOver60, "a", 2),
		mk(RuleReceivableOverdue, TierOver60, "b", 3),
		mk(RuleSeasonalOutlook, TierNone, "", 4),
	}
	chosen, others := Select(in)
	if len(others)+1 != len(in) {
		t.Fatalf("на выходе %d флагов, на входе %d", len(others)+1, len(in))
	}
	seen := map[string]int{}
	for _, f := range append([]Flag{*chosen}, others...) {
		seen[describe(&f, nil)]++
	}
	for _, f := range in {
		if seen[describe(&f, nil)] != 1 {
			t.Errorf("флаг %+v потерян или продублирован", f)
		}
	}
}

func TestSelectDoesNotMutateOrAliasTheInput(t *testing.T) {
	in := []Flag{
		mk(RuleCategoryChange, TierChange, "x", 1),
		mk(RuleReceivableOverdue, TierOver60, "y", 2),
		mk(RuleProfitDecline, TierNone, "", 3),
	}
	snapshot := append([]Flag(nil), in...)

	chosen, others := Select(in)
	if !reflect.DeepEqual(in, snapshot) {
		t.Fatalf("Select изменил входной срез: %+v, было %+v", in, snapshot)
	}

	chosen.Subject = "изменено"
	others[0].Subject = "изменено"
	others[1].Weight = 999
	if !reflect.DeepEqual(in, snapshot) {
		t.Errorf("правка результата затронула вход: %+v", in)
	}
}

func TestSelectPanicsOnProgrammingErrors(t *testing.T) {
	t.Run("ключ вне таблицы", func(t *testing.T) {
		msg := mustPanic(t, func() { Select([]Flag{{Rule: "no_such_rule", Tier: TierNone}}) })
		if !strings.Contains(msg, "таблице приоритетов") {
			t.Errorf("сообщение %q", msg)
		}
	})
	t.Run("уровень чужого правила", func(t *testing.T) {
		mustPanic(t, func() { Select([]Flag{{Rule: RuleReceivableOverdue, Tier: TierCritical}}) })
	})
	t.Run("валидный флаг рядом с невалидным", func(t *testing.T) {
		mustPanic(t, func() {
			Select([]Flag{mk(RuleProfitDecline, TierNone, "", 1), {Rule: "no_such_rule"}})
		})
	})
	t.Run("повторяющийся ключ", func(t *testing.T) {
		msg := mustPanic(t, func() {
			Select([]Flag{
				mk(RuleReceivableOverdue, TierOver60, "А", 1),
				mk(RuleReceivableOverdue, TierOver60, "А", 2), // тот же {правило, уровень, субъект}
			})
		})
		if !strings.Contains(msg, "повторяется") {
			t.Errorf("сообщение %q", msg)
		}
	})
	t.Run("одинаковый субъект при разных уровнях — не дубликат", func(t *testing.T) {
		chosen, others := Select([]Flag{
			mk(RuleReceivableOverdue, TierOver60, "А", 1),
			mk(RuleReceivableOverdue, TierOver30, "А", 2),
		})
		if chosen.Tier != TierOver60 || len(others) != 1 {
			t.Errorf("результат: %s", describe(chosen, others))
		}
	})
}
