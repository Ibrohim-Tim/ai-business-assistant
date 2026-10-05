// Package insights — слой правил «на что обратить внимание» для карточки
// «Обзор» (ТЗ, раздел 9). Правила — чистые функции над структурами отчётов
// reports.*; в БД пакет не ходит, и импортировать gorm или database/sql ему
// нельзя. Код решает, что важно и в каком порядке, LLM только формулирует
// выбранное; все числа флага типизированы (копейки, дни, базисные пункты) и
// форматируются позже пакетом format.
package insights

import "fmt"

// Rule — идентификатор правила.
type Rule string

const (
	RuleReceivableOverdue Rule = "receivable_overdue" // дебитор не платит больше 30 или 60 дней
	RuleCashGap           Rule = "cash_gap_30d"       // кассовый разрыв по известным платежам
	RuleRunway            Rule = "runway"             // запас хода по деньгам
	RuleProfitDecline     Rule = "profit_decline"     // прибыль падает несколько месяцев подряд
	RuleCategoryChange    Rule = "category_change"    // изменение или скачок расходов по категории
	RuleSeasonalOutlook   Rule = "seasonal_outlook"   // сезонное предупреждение (прогноз)
)

// Tier — дискретный уровень флага внутри правила. Это и есть «уровень
// серьёзности»: отдельного числового поля серьёзности нет, она выводится из
// позиции пары {Rule, Tier} в таблице приоритетов (priority.go).
type Tier string

const (
	TierNone Tier = "" // у правила нет уровней

	TierOver30 Tier = "over_30" // receivable_overdue: просрочка больше 30 дней
	TierOver60 Tier = "over_60" // receivable_overdue: просрочка больше 60 дней

	TierWithReceivables    Tier = "with_receivables"    // cash_gap_30d: разрыв даже если дебиторы заплатят
	TierWithoutReceivables Tier = "without_receivables" // cash_gap_30d: разрыв, если дебиторы не заплатят

	TierCritical Tier = "critical" // runway: запас ниже критического порога
	TierWarning  Tier = "warning"  // runway: запас ниже порога предупреждения

	TierSpike  Tier = "spike"  // category_change: скачок или исчезновение статьи
	TierChange Tier = "change" // category_change: изменение больше порога
)

// Facts — типизированные числа флага (копейки, дни, базисные пункты). Каждое
// правило определяет свою структуру фактов и помечает её методом isFacts;
// готового текста в фактах нет: форматирует пакет format, а подставляет код.
type Facts interface{ isFacts() }

// Flag — найденное правилом наблюдение. Создаётся только кодом правил этого
// пакета через NewFlag: ключ {Rule, Tier} обязан быть в таблице приоритетов.
type Flag struct {
	Rule Rule
	Tier Tier

	// Subject — то, к чему относится флаг: имя контрагента (receivable_overdue),
	// имя категории (category_change), пусто для флагов по бизнесу в целом.
	// Нужен для детерминированного порядка и сборки текста внутри кода; в
	// запросы к LLM НЕ отправляется: имена контрагентов и категорий остаются
	// внутри (CLAUDE.md).
	Subject string

	// Weight — материальность внутри одной строки таблицы приоритетов: чем
	// БОЛЬШЕ, тем важнее. Правило само сводит свою меру к этому направлению:
	// сумма просроченного в копейках, размер разрыва, модуль изменения; для
	// запаса хода, где меньше дней важнее, это минус число дней.
	Weight int64

	Facts Facts
}

// NewFlag создаёт флаг и проверяет, что ключ {rule, tier} есть в таблице
// приоритетов. Неизвестный ключ — ошибка программирования (правило выдало
// комбинацию, которой нет в таблице), поэтому паника, а не молчаливый
// «самый низкий приоритет»: так ошибка находится там, где она сделана.
func NewFlag(rule Rule, tier Tier, subject string, weight int64, facts Facts) Flag {
	if _, ok := rankOf(rule, tier); !ok {
		panic(fmt.Sprintf("insights: нет в таблице приоритетов ключа {%s, %q}", rule, tier))
	}
	return Flag{Rule: rule, Tier: tier, Subject: subject, Weight: weight, Facts: facts}
}

// IsForecast — флаг прогнозного типа (сезонное предупреждение). Признак берётся
// из таблицы приоритетов, а не хранится во флаге: один источник правды.
func (f Flag) IsForecast() bool {
	e, ok := entryOf(f.Rule, f.Tier)
	if !ok {
		panic(fmt.Sprintf("insights: нет в таблице приоритетов ключа {%s, %q}", f.Rule, f.Tier))
	}
	return e.forecast
}
