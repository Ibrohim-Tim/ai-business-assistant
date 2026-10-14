// Package reports считает отчёты для клиента детерминированным кодом по
// данным БД (ТЗ: LLM только формулирует ответы, цифры — код). Деньги только
// целыми копейками, доли — целыми базисными пунктами, без float.
//
// «Сегодня» отчёта — as_of, дата последнего снимка остатка клиента
// (ТЗ: синхронизация раз в сутки), а не time.Now(): отчёт всегда про то, что
// реально есть в базе, и воспроизводим на демо-датасете.
package reports

import (
	"errors"
	"time"
)

// ErrInvalidPeriod — параметр period не распознан или указывает в будущее.
var ErrInvalidPeriod = errors.New("invalid period")

const (
	PeriodThisMonth = "this_month"
	PeriodLastMonth = "last_month"

	minPeriodYear = 2000
)

// Period — календарный месяц, обрезанный по as_of. From и To включительно,
// даты без времени (UTC). Для текущего месяца To == as_of и Partial == true,
// пока месяц не закончился.
type Period struct {
	Key     string // "2026-09"
	From    time.Time
	To      time.Time
	Partial bool
}

// ParsePeriod разбирает параметр period: "" и "this_month" — текущий месяц
// на as_of, "last_month" — предыдущий, "YYYY-MM" — конкретный месяц. Месяц
// позже as_of и любой другой формат — ErrInvalidPeriod.
func ParsePeriod(raw string, asOf time.Time) (Period, error) {
	asOf = day(asOf)
	current := monthStart(asOf)

	var first time.Time
	switch raw {
	case "", PeriodThisMonth:
		first = current
	case PeriodLastMonth:
		first = current.AddDate(0, -1, 0)
	default:
		t, err := time.Parse("2006-01", raw)
		if err != nil || t.Year() < minPeriodYear {
			return Period{}, ErrInvalidPeriod
		}
		first = date(t.Year(), t.Month(), 1)
		if first.After(current) {
			return Period{}, ErrInvalidPeriod
		}
	}
	return monthPeriod(first, asOf), nil
}

// CheckPeriodSyntax отвергает заведомо неверный period, не зная as_of:
// проверка формата не должна зависеть от того, есть ли у клиента данные. Месяц позже
// as_of отсюда не виден (as_of неизвестен), его отвергает ParsePeriod, когда as_of известен.
func CheckPeriodSyntax(raw string) error {
	farFuture := time.Date(9999, time.December, 31, 0, 0, 0, 0, time.UTC)
	_, err := ParsePeriod(raw, farFuture)
	return err
}

// Previous — предыдущий период ТОЙ ЖЕ длины для честного сравнения: для
// незаконченного месяца это тот же срез (с 1-го по то же число) прошлого
// месяца, для целого месяца — целый прошлый месяц. Если в прошлом месяце
// нет такого числа (31 марта → февраль), берётся его последний день.
func (p Period) Previous() Period {
	first := p.From.AddDate(0, -1, 0)
	to := lastOfMonth(first)
	if p.Partial {
		if d := date(first.Year(), first.Month(), p.To.Day()); d.Before(to) {
			to = d
		}
	}
	return Period{
		Key:     first.Format("2006-01"),
		From:    first,
		To:      to,
		Partial: to.Before(lastOfMonth(first)),
	}
}

// TrailingMonths — последние n месяцев по возрастанию, последний — месяц as_of
// (обрезанный по as_of, с Partial, пока месяц не закончился).
func TrailingMonths(asOf time.Time, n int) []Period {
	asOf = day(asOf)
	return MonthsEndingAt(monthPeriod(monthStart(asOf), asOf), asOf, n)
}

// MonthsEndingAt — n месяцев по возрастанию, последний — месяц периода end
// (его задаёт end.From). Месяцы, закончившиеся до as_of, целые; месяц as_of
// обрезается по as_of и помечается Partial, пока не закончился. Ряд графика
// заканчивается на выбранном периоде, а не всегда на месяце as_of.
func MonthsEndingAt(end Period, asOf time.Time, n int) []Period {
	asOf = day(asOf)
	last := monthStart(end.From)
	out := make([]Period, 0, n)
	for i := n - 1; i >= 0; i-- {
		out = append(out, monthPeriod(last.AddDate(0, -i, 0), asOf))
	}
	return out
}

// DaysBetween — число дней от from до to (to − from), по датам без времени.
// Просрочка: DaysBetween(срок, as_of); дней до срока: DaysBetween(as_of, срок).
func DaysBetween(from, to time.Time) int {
	return int(day(to).Sub(day(from)).Hours() / 24)
}

// PeriodView — период в JSON ответов отчётов: клиент подписывает им экран
// («с 1 по 29 августа») и по Partial понимает, что месяц ещё не закончился.
type PeriodView struct {
	Key     string `json:"key"`
	From    Date   `json:"from"`
	To      Date   `json:"to"`
	Partial bool   `json:"partial"`
}

// View возвращает период в виде для JSON.
func (p Period) View() PeriodView {
	return PeriodView{Key: p.Key, From: newDate(p.From), To: newDate(p.To), Partial: p.Partial}
}

func monthPeriod(first, asOf time.Time) Period {
	end := lastOfMonth(first)
	to := end
	if to.After(asOf) {
		to = asOf
	}
	return Period{
		Key:     first.Format("2006-01"),
		From:    first,
		To:      to,
		Partial: to.Before(end),
	}
}

func date(y int, m time.Month, d int) time.Time {
	return time.Date(y, m, d, 0, 0, 0, 0, time.UTC)
}

// day отбрасывает время и приводит дату к UTC-полуночи.
func day(t time.Time) time.Time { return date(t.Year(), t.Month(), t.Day()) }

func monthStart(t time.Time) time.Time { return date(t.Year(), t.Month(), 1) }

func lastOfMonth(t time.Time) time.Time { return date(t.Year(), t.Month()+1, 0) }
