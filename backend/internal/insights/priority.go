package insights

import "fmt"

// priorityEntry — строка таблицы приоритетов: ключ {rule, tier} и свойства
// флага с таким ключом.
type priorityEntry struct {
	rule     Rule
	tier     Tier
	forecast bool // прогнозный тип: к карточке добавляется приписка о прогнозе
}

// priorityTable — единственный источник порядка флагов (ТЗ, раздел 9, и
// решение по приоритизации): сверху вниз от самого важного. Логика порядка:
// сначала немедленные денежные риски, затем долги, затем тенденции, затем
// расходы; прогнозный флаг всегда последний и без исключений вида «если
// прогноз очень уверенный»: такое исключение превращает чистую функцию в
// эвристику внутри эвристики.
//
// Изменение порядка или набора строк — продуктовое решение; оно требует
// обновить ТЗ и тесты (priority_test.go сверяет таблицу с принятым порядком).
var priorityTable = []priorityEntry{
	{RuleCashGap, TierWithReceivables, false},    // 1: денег на ближайшие платежи не хватит и при оплате дебиторами
	{RuleReceivableOverdue, TierOver60, false},   // 2: большой долг почти потерян
	{RuleRunway, TierCritical, false},            // 3: очень малый запас хода
	{RuleCashGap, TierWithoutReceivables, false}, // 4: разрыв, если дебиторы не заплатят
	{RuleReceivableOverdue, TierOver30, false},   // 5
	{RuleProfitDecline, TierNone, false},         // 6: устойчивая тенденция
	{RuleRunway, TierWarning, false},             // 7
	{RuleCategoryChange, TierSpike, false},       // 8: скачок расходов
	{RuleCategoryChange, TierChange, false},      // 9
	{RuleSeasonalOutlook, TierNone, true},        // 10: прогноз, не факт
}

type priorityKey struct {
	rule Rule
	tier Tier
}

// priorityIndex — позиция строки в таблице по ключу. Строится при
// инициализации пакета; дубликат ключа в таблице — ошибка программирования.
var priorityIndex = buildPriorityIndex()

func buildPriorityIndex() map[priorityKey]int {
	idx := make(map[priorityKey]int, len(priorityTable))
	for i, e := range priorityTable {
		k := priorityKey{e.rule, e.tier}
		if _, dup := idx[k]; dup {
			panic(fmt.Sprintf("insights: ключ {%s, %q} повторяется в таблице приоритетов", e.rule, e.tier))
		}
		idx[k] = i
	}
	return idx
}

// rankOf возвращает ранг ключа в таблице: 1 — самый важный.
func rankOf(rule Rule, tier Tier) (int, bool) {
	i, ok := priorityIndex[priorityKey{rule, tier}]
	if !ok {
		return 0, false // не 1: отсутствующий ключ не должен выглядеть самым важным
	}
	return i + 1, true
}

func entryOf(rule Rule, tier Tier) (priorityEntry, bool) {
	i, ok := priorityIndex[priorityKey{rule, tier}]
	if !ok {
		return priorityEntry{}, false
	}
	return priorityTable[i], true
}
