package insights

import (
	"strings"
	"testing"
)

// testFacts — пустая реализация Facts для тестов флагов.
type testFacts struct{}

func (testFacts) isFacts() {}

// mustPanic выполняет f и возвращает текст паники; провал теста, если паники нет.
func mustPanic(t *testing.T, f func()) string {
	t.Helper()
	var msg string
	func() {
		defer func() {
			if r := recover(); r != nil {
				msg, _ = r.(string)
				if msg == "" {
					msg = "<паника не строкой>"
				}
			}
		}()
		f()
		t.Fatal("ожидалась паника, её не было")
	}()
	return msg
}

// ---- таблица приоритетов: ровно тот порядок, который мы согласовали ---------

func TestPriorityTableIsTheAgreedOrder(t *testing.T) {
	want := []struct {
		rule Rule
		tier Tier
	}{
		{RuleCashGap, TierWithReceivables},    // 1
		{RuleReceivableOverdue, TierOver60},   // 2
		{RuleRunway, TierCritical},            // 3
		{RuleCashGap, TierWithoutReceivables}, // 4
		{RuleReceivableOverdue, TierOver30},   // 5
		{RuleProfitDecline, TierNone},         // 6
		{RuleRunway, TierWarning},             // 7
		{RuleCategoryChange, TierSpike},       // 8
		{RuleCategoryChange, TierChange},      // 9
		{RuleSeasonalOutlook, TierNone},       // 10
	}
	if len(priorityTable) != len(want) {
		t.Fatalf("в таблице %d строк, согласовано %d", len(priorityTable), len(want))
	}
	for i, w := range want {
		got := priorityTable[i]
		if got.rule != w.rule || got.tier != w.tier {
			t.Errorf("строка %d: {%s, %q}, согласовано {%s, %q}", i+1, got.rule, got.tier, w.rule, w.tier)
		}
		if rank, ok := rankOf(w.rule, w.tier); !ok || rank != i+1 {
			t.Errorf("rankOf(%s, %q) = %d (%v), ожидался ранг %d", w.rule, w.tier, rank, ok, i+1)
		}
	}
}

func TestEveryRuleIsInTheTableAndTiersBelongToTheirRule(t *testing.T) {
	allRules := []Rule{
		RuleReceivableOverdue, RuleCashGap, RuleRunway,
		RuleProfitDecline, RuleCategoryChange, RuleSeasonalOutlook,
	}
	inTable := map[Rule]int{}
	for _, e := range priorityTable {
		inTable[e.rule]++
	}
	for _, r := range allRules {
		if inTable[r] == 0 {
			t.Errorf("правила %q нет в таблице приоритетов: его флаги вызывали бы панику", r)
		}
	}
	for r := range inTable {
		found := false
		for _, a := range allRules {
			if a == r {
				found = true
			}
		}
		if !found {
			t.Errorf("в таблице правило %q, которого нет в списке правил", r)
		}
	}
	// Уровень чужого правила — не ключ.
	for _, bad := range []struct {
		rule Rule
		tier Tier
	}{
		{RuleReceivableOverdue, TierCritical},
		{RuleRunway, TierOver60},
		{RuleCategoryChange, TierWithReceivables},
		{RuleProfitDecline, TierOver30},
		{RuleCashGap, TierNone},
		{RuleReceivableOverdue, TierNone},
		{"no_such_rule", TierNone},
	} {
		if rank, ok := rankOf(bad.rule, bad.tier); ok || rank != 0 {
			t.Errorf("rankOf(%s, %q) = %d (%v): такого ключа в таблице быть не должно", bad.rule, bad.tier, rank, ok)
		}
	}
}

func TestOnlySeasonalOutlookIsForecast(t *testing.T) {
	for _, e := range priorityTable {
		f := Flag{Rule: e.rule, Tier: e.tier}
		want := e.rule == RuleSeasonalOutlook
		if got := f.IsForecast(); got != want {
			t.Errorf("{%s, %q}.IsForecast() = %v, ожидалось %v", e.rule, e.tier, got, want)
		}
	}
}

func TestForecastFlagIsLastInTheTable(t *testing.T) {
	// Прогнозный флаг всегда последний, без исключений.
	last := priorityTable[len(priorityTable)-1]
	if !last.forecast {
		t.Fatal("последняя строка таблицы должна быть прогнозной")
	}
	for i, e := range priorityTable[:len(priorityTable)-1] {
		if e.forecast {
			t.Errorf("строка %d прогнозная, но не последняя", i+1)
		}
	}
}

// ---- конструктор и проверка ключа ---------------------------------------------

func TestNewFlagAcceptsEveryKeyOfTheTable(t *testing.T) {
	for _, e := range priorityTable {
		f := NewFlag(e.rule, e.tier, "субъект", 42, testFacts{})
		if f.Rule != e.rule || f.Tier != e.tier || f.Subject != "субъект" || f.Weight != 42 || f.Facts == nil {
			t.Errorf("NewFlag исказил поля: %+v", f)
		}
	}
}

func TestNewFlagPanicsOnUnknownKey(t *testing.T) {
	cases := []struct {
		name string
		rule Rule
		tier Tier
	}{
		{"неизвестное правило", "no_such_rule", TierNone},
		{"уровень чужого правила", RuleReceivableOverdue, TierCritical},
		{"у правила нет такого уровня", RuleProfitDecline, TierOver30},
		{"пустое правило", "", TierNone},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			msg := mustPanic(t, func() { NewFlag(tc.rule, tc.tier, "x", 1, testFacts{}) })
			if !strings.Contains(msg, "таблице приоритетов") {
				t.Errorf("сообщение паники %q не называет причину", msg)
			}
		})
	}
}

func TestIsForecastPanicsOnUnknownKey(t *testing.T) {
	mustPanic(t, func() { Flag{Rule: "no_such_rule"}.IsForecast() })
}

// Дубликат ключа в самой таблице — ошибка при инициализации пакета, а не в
// рабочем запросе.
func TestDuplicateKeyInTheTablePanicsAtBuild(t *testing.T) {
	saved := priorityTable
	defer func() { priorityTable = saved }()

	priorityTable = append(append([]priorityEntry{}, saved...), saved[0])
	msg := mustPanic(t, func() { buildPriorityIndex() })
	if !strings.Contains(msg, "повторяется") {
		t.Errorf("сообщение паники %q не называет повтор", msg)
	}
}
