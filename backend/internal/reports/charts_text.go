package reports

import (
	"fmt"
	"strings"
	"time"

	"assistant-backend/internal/format"
)

// Строки под графиком (`summary_text`) и для чтения вслух (`speech_text`): только факты ряда, без оценок («растёт быстрее»,
// «снижается N месяцев подряд» и прогнозов, решение 2026-11-11). Суммы, склонения и даты подставляет код (пакет format),
// модель не участвует. Тексты написаны от первого лица данных: «Остаток на …», «Вам должны …».

// chartNoDataText — ряд пуст: у клиента нет ни одного снимка остатка.
const chartNoDataText = "Данных ещё нет, синхронизация не прошла."

var monthsShort = [12]string{"Янв", "Фев", "Мар", "Апр", "Май", "Июн", "Июл", "Авг", "Сен", "Окт", "Ноя", "Дек"}

// chartMonthLabel — короткая подпись месяца для оси («Сен»); год в key точки.
func chartMonthLabel(t time.Time) string { return monthsShort[int(t.Month())-1] }

// monthWithYear — «сентябрь 2026».
func monthWithYear(t time.Time) string {
	return fmt.Sprintf("%s %d", format.MonthNominative(t.Month()), t.Year())
}

// periodPhrase — начало фразы о периоде: неполный месяц «С 1 по 29 сентября», целый «В августе».
func periodPhrase(p PeriodView) string {
	if p.Partial {
		return fmt.Sprintf("С %d по %s", p.From.Time().Day(), format.DayMonth(p.To.Time()))
	}
	return "В " + format.MonthPrepositional(p.From.Time().Month())
}

// profitPhrase — «прибыль 120 000 ₽» или при отрицательном значении «убыток 120 000 ₽» (без минуса).
func profitPhrase(kopecks int64) string {
	if kopecks < 0 {
		return "убыток " + format.Rubles(-kopecks)
	}
	return "прибыль " + format.Rubles(kopecks)
}

// dataFromSentence — «Данные начинаются с 1 декабря 2024 года.»; пусто, если первая дата неизвестна.
func dataFromSentence(dataFrom *Date) string {
	if dataFrom == nil {
		return ""
	}
	return " Данные начинаются с " + format.LongDateBreakable(dataFrom.Time()) + "."
}

func balanceChartTexts(c BalanceChart, months []Period) (summary, speech string) {
	asOf := c.AsOf.Time()
	summary = "Остаток на " + format.LongDateBreakable(asOf) + ": " + format.Rubles(*c.BalanceKopecks) + "."

	var parts []string
	firstMissing := false
	for i, p := range c.Points {
		label := monthWithYear(months[i].From)
		if p.Partial {
			// У неполного месяца последний снимок — это as_of, он же To периода: отдельно брать дату снимка не нужно.
			label += ", на " + format.DayMonth(months[i].To)
		}
		if p.ValueKopecks == nil {
			parts = append(parts, label+" — нет данных")
			if i == 0 {
				firstMissing = true
			}
			continue
		}
		parts = append(parts, label+" — "+format.Rubles(*p.ValueKopecks))
	}
	tail := ""
	if firstMissing {
		tail = dataFromSentence(c.DataFrom)
	}
	summary += tail
	speech = "Деньги на счёте. Остаток на конец месяца: " + strings.Join(parts, "; ") + "." + tail
	return summary, speech
}

func cashflowChartTexts(c CashflowChart, months []Period) (summary, speech string) {
	line := func(p CashflowChartPoint) string {
		return "доходы " + format.Rubles(*p.IncomeKopecks) + ", расходы " + format.Rubles(*p.ExpenseKopecks) + ", " + profitPhrase(*p.ProfitKopecks)
	}

	last := -1
	for i, p := range c.Points {
		if p.IncomeKopecks != nil {
			last = i
		}
	}
	if last < 0 {
		summary = "За эти месяцы данных ещё нет." + dataFromSentence(c.DataFrom)
	} else {
		m := months[last]
		view := PeriodView{Key: m.Key, From: newDate(m.From), To: newDate(m.To), Partial: m.Partial}
		summary = periodPhrase(view) + ": " + line(c.Points[last]) + "."
	}

	var parts []string
	for i, p := range c.Points {
		label := monthWithYear(months[i].From)
		if p.Partial {
			label += ", данные на " + format.DayMonth(months[i].To)
		}
		if p.IncomeKopecks == nil {
			parts = append(parts, label+" — нет данных")
			continue
		}
		parts = append(parts, label+" — "+line(p))
	}
	speech = "Доходы, расходы и прибыль по месяцам: " + strings.Join(parts, "; ") + "."
	return summary, speech
}

func expensesChartTexts(c ExpensesChart) (summary, speech string) {
	phrase := periodPhrase(*c.Period)
	total := *c.TotalKopecks
	if total == 0 {
		summary = phrase + " расходов не было."
	} else {
		summary = phrase + " расходы: " + format.Rubles(total) + "."
		if top := c.Items[0]; !top.Other {
			summary += " Больше всего — «" + top.Category + "»: " + format.Rubles(top.AmountKopecks) + ", " + format.Percent(top.ShareBps) + "."
		}
	}
	if c.DataFrom != nil && c.DataFrom.Time().After(c.Period.From.Time()) {
		summary += dataFromSentence(c.DataFrom)
	}

	speech = "Расходы по статьям. " + phrase + " всего " + format.Rubles(total) + "."
	for _, it := range c.Items {
		name := "«" + it.Category + "»"
		if it.Other {
			name = fmt.Sprintf("%s (%s)", it.Category, format.Count(int64(it.Count), "статья", "статьи", "статей"))
		}
		speech += " " + name + " — " + format.Rubles(it.AmountKopecks) + ", " + format.Percent(it.ShareBps) + " всех расходов"
		if it.PreviousAmountKopecks > 0 {
			speech += ", в прошлом периоде " + format.Rubles(it.PreviousAmountKopecks)
		} else {
			speech += ", в прошлом периоде расходов по ним не было"
		}
		speech += "."
	}
	if c.DataFrom != nil && c.DataFrom.Time().After(c.Period.From.Time()) {
		speech += dataFromSentence(c.DataFrom)
	}
	return summary, speech
}

// agingBucketPhrase — название корзины в середине фразы.
var agingBucketPhrase = map[string]string{
	BucketCurrent:       "не просрочено",
	BucketOverdue1to30:  "просрочка до 30 дней",
	BucketOverdue31to60: "просрочка от 31 до 60 дней",
	BucketOverdue60Plus: "просрочка больше 60 дней",
	BucketNoDueDate:     "срок оплаты не указан",
	BucketUnknown:       "возраст не определён",

	// Корзины возраста счетов («Долги»).
	"0_30":     "до 30 дней",
	"31_60":    "от 31 до 60 дней",
	"61_90":    "от 61 до 90 дней",
	"91_180":   "от 91 до 180 дней",
	"181_365":  "от 181 до 365 дней",
	"365_plus": "больше года",
	"no_date":  "возраст не определён",
}

func agingChartTexts(c AgingChart) (summary, speech string) {
	if c.TotalKopecks == 0 {
		text := "Долгов клиентов перед вами нет."
		return text, text
	}
	summary = "Вам должны " + format.Rubles(c.TotalKopecks)
	if c.OverdueKopecks != nil {
		summary += ", из них просрочено " + format.Rubles(*c.OverdueKopecks) + "."
	} else {
		summary += ". Просрочку посчитать нельзя: данных об остатке ещё нет."
	}

	var parts []string
	for _, b := range c.Buckets {
		if b.AmountKopecks != 0 || b.Count != 0 {
			parts = append(parts, agingBucketPhrase[b.Key]+" — "+format.Rubles(b.AmountKopecks))
		}
	}
	lead := ": "
	if len(c.Buckets) > 0 && c.Buckets[0].Key == "0_30" {
		lead = ", по возрасту счетов: "
	}
	speech = "Кто должен. Вам должны всего " + format.Rubles(c.TotalKopecks) + lead + strings.Join(parts, "; ") + "."
	return summary, speech
}

func paymentsChartTexts(c PaymentsChart) (summary, speech string) {
	window := "по " + format.LongDateBreakable(c.WindowTo.Time())
	extras := ""
	if c.OverdueCount > 0 {
		extras += " Просрочено: " + format.Rubles(*c.OverdueKopecks) + " (" + format.Count(int64(c.OverdueCount), "платёж", "платежа", "платежей") + ")."
	}
	if c.UndatedCount > 0 {
		extras += " Без срока оплаты, в расчёт не входит: " + format.Rubles(*c.UndatedKopecks) + " (" + format.Count(int64(c.UndatedCount), "платёж", "платежа", "платежей") + ")."
	}
	if c.UnknownAmountCount > 0 {
		extras += " " + format.Count(int64(c.UnknownAmountCount), "срок", "срока", "сроков") + " без известной суммы."
	}

	if *c.TotalKopecks == 0 {
		summary = "Известных платежей на 30 дней " + window + " нет." + extras
	} else {
		summary = "Известные платежи на 30 дней " + window + ": " + format.Rubles(*c.TotalKopecks) + "." + extras
	}

	var weeks []string
	for _, w := range c.Weeks {
		part := "с " + format.DayMonth(w.From.Time()) + " — " + format.Rubles(w.AmountKopecks)
		if w.UnknownAmountCount > 0 {
			part += " и " + format.Count(int64(w.UnknownAmountCount), "срок", "срока", "сроков") + " без известной суммы"
		}
		weeks = append(weeks, part)
	}
	speech = "Платежи на 30 дней. Известные платежи с " + format.DayMonth(c.WindowFrom.Time()) + " " + window + " включительно: " +
		format.Rubles(*c.TotalKopecks) + ". По неделям: " + strings.Join(weeks, "; ") + "." + extras
	return summary, speech
}

// debtorsBucketTitle — название корзины в начале фразы списка должников.
var debtorsBucketTitle = map[string]string{
	BucketCurrent:       "Не просрочено",
	BucketOverdue1to30:  "Просрочка до 30 дней",
	BucketOverdue31to60: "Просрочка от 31 до 60 дней",
	BucketOverdue60Plus: "Просрочка больше 60 дней",
	BucketNoDueDate:     "Срок оплаты не указан",
	BucketUnknown:       "Возраст долга не определён",
}

func debtorsCount(n int) string {
	return format.Count(int64(n), "должник", "должника", "должников")
}

// debtorSpeech — одна строка списка для чтения вслух: «Имя» — сумма, срок такого-то числа, просрочено N дней.
func debtorSpeech(r DebtorRow) string {
	s := "«" + r.Name + "» — " + format.Rubles(r.AmountKopecks)
	switch {
	case r.DueDate == nil:
		s += ", срок оплаты не указан"
	default:
		s += ", срок " + format.LongDateBreakable(r.DueDate.Time())
		if r.DaysOverdue != nil && *r.DaysOverdue > 0 {
			s += ", просрочено " + format.Days(*r.DaysOverdue)
		}
	}
	return s
}

func debtorsChartTexts(c DebtorsChart) (summary, speech string) {
	title := debtorsBucketTitle[c.Bucket]
	if c.DebtsCount == 0 {
		text := title + ": долгов нет."
		return text, "Кто должен. " + text
	}
	summary = title + ": " + format.Rubles(c.TotalKopecks) + ", " + debtorsCount(c.DebtorsCount) + "."
	if len(c.Items) > 0 {
		summary += " Больше всех должен «" + c.Items[0].Name + "»: " + format.Rubles(c.Items[0].AmountKopecks) + "."
	}

	var parts []string
	for _, r := range c.Items {
		parts = append(parts, debtorSpeech(r))
	}
	speech = "Кто должен. " + title + ": " + format.Rubles(c.TotalKopecks) + ", " + debtorsCount(c.DebtorsCount) + ". " + strings.Join(parts, "; ") + "."
	if c.More != nil {
		speech += " Ещё " + debtorsCount(c.More.Count) + " на " + format.Rubles(c.More.AmountKopecks) + "."
	}
	return summary, speech
}
