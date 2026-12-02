package chat

import (
	"regexp"
	"strconv"
	"strings"
	"time"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// Проверка чисел по фактам. Каждое число и каждая дата в тексте ответа обязаны быть записаны сборщиком как факт: значение
// проходит через помощник builder (rub, days, date…), который регистрирует его цифры. Затем verify находит все числа в
// текстах ответа и требует, чтобы каждое было среди фактов. Число, написанное в шаблоне буквой (например «за 30 дней»), без
// b.lit не пройдёт: так опечатка в шаблоне или устаревшая цифра не дойдёт до клиента. Названия контрагентов и статей (Item.Name)
// в проверку не входят: это данные клиента, в них бывают цифры.

var numberRe = regexp.MustCompile("[0-9]+(?:[\u00a0][0-9]{3})*(?:,[0-9]+)?")

// digitRuns — числа текста в нормализованном виде: без пробелов между разрядами, запятая как точка.
func digitRuns(s string) []string {
	var out []string
	for _, m := range numberRe.FindAllString(s, -1) {
		m = strings.NewReplacer("\u00a0", "", ",", ".").Replace(m)
		out = append(out, m)
	}
	return out
}

type builder struct {
	facts map[string]bool
}

func newBuilder() *builder { return &builder{facts: map[string]bool{}} }

// reg записывает числа строки как факты и возвращает строку.
func (b *builder) reg(s string) string {
	for _, r := range digitRuns(s) {
		b.facts[r] = true
	}
	return s
}

// lit — число, записанное в самом шаблоне («7», «30»); регистрируется явно.
func (b *builder) lit(s string) string { return b.reg(s) }

func (b *builder) rub(k int64) string          { return b.reg(format.Rubles(k)) }
func (b *builder) days(n int) string           { return b.reg(format.Days(n)) }
func (b *builder) date(t time.Time) string     { return b.reg(format.LongDate(t)) }
func (b *builder) dayMonth(t time.Time) string { return b.reg(format.DayMonth(t)) }
func (b *builder) pct(bps int) string          { return b.reg(format.Percent(bps)) }
func (b *builder) owers(n int) string          { return b.reg(format.Owers(n)) }
func (b *builder) num(n int) string            { return b.reg(strconv.Itoa(n)) }

// srub — сумма со знаком: «+12 000 ₽», «минус 3 400 ₽»; нуль — «без изменений» (числа нет).
func (b *builder) srub(k int64) string {
	switch {
	case k > 0:
		return b.reg("+" + format.Rubles(k))
	case k < 0:
		return b.reg(format.Rubles(k))
	}
	return "без изменений"
}

// spct — изменение в процентах со знаком: «+8%», «минус 3%».
func (b *builder) spct(bps int) string {
	text, _ := format.WholePercent(bps)
	return b.reg(text)
}

// untilText — «сегодня», «завтра», «через 6 дней».
func (b *builder) untilText(days int) string { return b.reg(format.DaysUntil(days)) }

// monthYear — «августа 2026» в виде «август 2026» для заголовков («за август 2026»).
func (b *builder) monthYear(year int, m time.Month) string {
	return b.reg(format.MonthNominative(m) + " " + strconv.Itoa(year))
}

// verify проверяет, что каждое число текстов ответа есть среди фактов.
func (b *builder) verify(a Answer) error {
	var texts []string
	texts = append(texts, a.Title, a.Message, a.DataLine)
	if a.Headline != nil {
		texts = append(texts, a.Headline.Label, a.Headline.Value)
	}
	texts = append(texts, a.Notes...)
	for _, it := range a.Items {
		texts = append(texts, it.Detail, it.Amount)
	}
	for _, t := range texts {
		for _, run := range digitRuns(t) {
			if !b.facts[run] {
				return ErrUnverified
			}
		}
	}
	return nil
}

// title — заголовок «Показываю: …» по интенту и периоду роутера.
func (b *builder) title(r Result) string {
	return "Показываю: " + b.what(r)
}

func (b *builder) what(r Result) string {
	noun := intentNoun(r.Intent)
	if infoOf(r.Intent).HasPeriod {
		return noun + " " + b.periodWords(r.Period)
	}
	if r.Intent == PayablesDueWeek {
		return "платежи на ближайшие " + b.lit("7") + " дней"
	}
	if r.Intent == BalanceChange {
		return "изменение остатка за " + b.lit("30") + " дней"
	}
	return noun
}

func intentNoun(i Intent) string {
	switch i {
	case BalanceNow:
		return "остаток на счетах"
	case BalanceChange:
		return "изменение остатка"
	case BalanceRunway:
		return "на сколько хватит денег"
	case ReceivablesTotal:
		return "кто нам должен"
	case ReceivablesOverdue:
		return "кто просрочил оплату"
	case PayablesTotal:
		return "что мы должны"
	case PayablesOverdue:
		return "что мы просрочили"
	case PayablesDueWeek:
		return "платежи на ближайшую неделю"
	case DeadlinesNext:
		return "ближайшие сроки"
	case ExpensesTotal:
		return "расходы"
	case ExpensesChange:
		return "как изменились расходы"
	case ExpensesTop:
		return "на что уходят деньги"
	case IncomeTotal:
		return "выручка"
	case ProfitTotal:
		return "прибыль"
	case ProfitChange:
		return "как изменилась прибыль"
	case Overview:
		return "как у вас дела"
	case PeriodSummary:
		return "итоги"
	}
	return string(i)
}

// periodWords — период словами по ключу роутера: «за этот месяц», «за прошлый месяц», «за август 2026».
func (b *builder) periodWords(key string) string {
	switch key {
	case "", PeriodThisMonth:
		return "за этот месяц"
	case PeriodLastMonth:
		return "за прошлый месяц"
	}
	t, err := time.Parse("2006-01", key)
	if err != nil {
		return "за " + key
	}
	return "за " + b.monthYear(t.Year(), t.Month())
}

// actualPeriod — фактический период отчёта: «с 1 по 29 сентября» пока месяц не закончился, «за 1 сентября» в первый день,
// «за август 2026» для целого месяца.
func (b *builder) actualPeriod(v reports.PeriodView) string {
	from, to := v.From.Time(), v.To.Time()
	switch {
	case from.Equal(to):
		return "за " + b.dayMonth(from)
	case v.Partial || to.Day() != daysInMonth(to) || from.Day() != 1:
		return "с " + b.num(from.Day()) + " по " + b.num(to.Day()) + " " + format.MonthGenitive(to.Month())
	}
	return "за " + b.monthYear(to.Year(), to.Month())
}

func daysInMonth(t time.Time) int {
	return time.Date(t.Year(), t.Month()+1, 0, 0, 0, 0, 0, time.UTC).Day()
}
