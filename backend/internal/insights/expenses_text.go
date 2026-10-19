package insights

import (
	"fmt"
	"strconv"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// categoryNameRunes — предел названия статьи расходов в ответе. Название пишет клиент: длинное
// сокращается (оговорку пишет вызывающий), иначе фраза не уложилась бы в предел карточки.
const categoryNameRunes = 60

// categoryNoName — вместо пустого названия статьи.
const categoryNoName = "без названия"

// cleanCategoryName приводит название статьи расходов к одной строке без невидимых символов
// (см. cleanClientText) и сокращает до categoryNameRunes.
func cleanCategoryName(raw string) (name string, truncated bool) {
	return cleanClientText(raw, categoryNameRunes, categoryNoName)
}

// periodNote — строка notes о том, за какой период ответ и с чем он сравнивается. Что период
// неполный, решает флаг Partial отчёта, а не даты: отчёт сам считает месяц целым, когда as_of
// дошёл до его последнего дня. comparison — предыдущий месяц (для неполного периода сравнение
// идёт с ним целиком, поэтому «с полным …»). Между числами, месяцем и годом неразрывные пробелы,
// между днями en dash.
func periodNote(period, comparison reports.PeriodView) string {
	from, to, prev := period.From.Time(), period.To.Time(), comparison.From.Time()
	prevName := format.MonthInstrumental(prev.Month()) + nbsp + strconv.Itoa(prev.Year())
	label := periodLabel(period) + nbsp + strconv.Itoa(from.Year())

	if !period.Partial {
		return fmt.Sprintf("Период: %s (весь месяц); сравнение с %s.", label, prevName)
	}
	state := "месяц только начался"
	if to.Day() > 1 {
		state = "месяц не закончен"
	}
	return fmt.Sprintf("Период: %s, %s; сравнение с полным %s.", label, state, prevName)
}

// periodLabel — подпись периода без года: целый месяц по имени («август»), неполный числами
// («1–29 сентября», в первый день месяца «1 сентября»). Между числом и месяцем неразрывный пробел,
// между днями en dash.
func periodLabel(period reports.PeriodView) string {
	from, to := period.From.Time(), period.To.Time()
	if !period.Partial {
		return format.MonthNominative(from.Month())
	}
	days := "1"
	if to.Day() > 1 {
		days = "1\u2013" + strconv.Itoa(to.Day())
	}
	return days + nbsp + format.MonthGenitive(from.Month())
}
