// Package salesrecon — сверка «продажи магазинов по базам против выручки розницы в бухгалтерии» по месяцам (docs/design/store-sales-loader.md, раздел 8,
// сверки С3 и С4). Пакет чистый: ни базы, ни сети, ни часов. Он получает ряды продаж по магазинам и месячные суммы учёта и возвращает по каждому месяцу, можно
// ли его сравнивать, разницу и важность по порогам решения владельца. Причина разницы только та, что доказывается самими числами (перенос дня через границу
// месяца), иначе «неизвестна»: догадок нет. Тексты находок строит пакет control, здесь только числа и закрытые коды.
package salesrecon

import (
	"sort"
	"time"
)

// Пороги решения владельца (docs/design/multi-source.md, «Решения владельца», п. 4); меняются здесь и в документах одновременно.
const (
	// ToleranceKopecks — разница не больше 1 ₽ за месяц не считается расхождением.
	ToleranceKopecks int64 = 100
	// AttentionPercent и AttentionKopecks — от 1% выручки учёта или от 1 000 ₽ находка «Внимание».
	AttentionPercent       = 1
	AttentionKopecks int64 = 100_000
	// ImportantPercent и ImportantKopecks — от 5% или от 10 000 ₽ находка «Важно».
	ImportantPercent       = 5
	ImportantKopecks int64 = 1_000_000
	// MinGapDays — серия дней без продаж не короче этого числа делает месяц магазина непокрытым (совпадает с loadclient.SalesGapDays).
	MinGapDays = 3
)

// Severity — важность расхождения.
type Severity string

// Значения важности; пустая строка означает «расхождения нет».
const (
	SeverityNone      Severity = ""
	SeverityAttention Severity = "attention"
	SeverityImportant Severity = "important"
)

// Reason — почему месяц не сравнивался.
type Reason string

// Причины отказа сравнить месяц.
const (
	ReasonNone          Reason = ""
	ReasonNotClosed     Reason = "not_closed"     // месяц позже последнего закрытого бухгалтером
	ReasonNoBooks       Reason = "no_books"       // в учёте за месяц выручки розницы нет
	ReasonNoSales       Reason = "no_sales"       // ни у одного магазина за месяц нет продаж
	ReasonUncoveredDays Reason = "uncovered_days" // у одного или нескольких магазинов в месяце нет данных за период работы
)

// Cause — доказанная причина расхождения.
type Cause string

// Причины расхождения; других нет.
const (
	CauseNone     Cause = ""
	CauseDayShift Cause = "day_shift" // разница равна продажам одного дня на границе месяца: документ учёта проведён в соседнем месяце
	CauseUnknown  Cause = "unknown"
)

// Store — ряд продаж магазина: дни работы и выручка по дням (после исключения подтверждённых отгрузок юрлицам). Дни без данных в карту не входят.
type Store struct {
	Code     string
	OpenedOn time.Time
	ClosedOn *time.Time
	Days     map[time.Time]int64
}

// Input — всё, что нужно сверке. Books: сумма выручки розницы по месяцам учёта («ГГГГ-ММ»), месяц без записи это «выручки нет».
type Input struct {
	Stores        []Store
	Books         map[string]int64
	ClosedThrough string // «ГГГГ-ММ» последнего закрытого бухгалтером месяца; пусто: ни один месяц не закрыт
}

// Month — итог по месяцу.
type Month struct {
	Month    string
	Compared bool
	Reason   Reason
	// Uncovered — коды магазинов, у которых в месяце не хватает данных (только при ReasonUncoveredDays).
	Uncovered []string

	SalesKopecks int64
	BooksKopecks int64
	// DiffKopecks — продажи минус учёт: плюс значит «в базах больше».
	DiffKopecks int64
	// PercentBps — модуль разницы к выручке учёта в сотых долях процента, округлён к ближайшему.
	PercentBps int
	Severity   Severity
	Cause      Cause
}

func dayOf(t time.Time) time.Time {
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
}

func monthStart(m string) (time.Time, bool) {
	t, err := time.Parse("2006-01", m)
	if err != nil || t.Format("2006-01") != m {
		return time.Time{}, false
	}
	return t, true
}

func abs(v int64) int64 {
	if v < 0 {
		return -v
	}
	return v
}

// covered — есть ли у магазина данные на весь срок работы в месяце: без серии дней без продаж длиной MinGapDays и больше (в том числе в начале и в
// конце срока). Магазин, который в месяце не работал (ещё не открыт или уже закрыт), в сверке не участвует: required ложно.
func (s Store) covered(from, to time.Time) (covered, required bool) {
	if s.OpenedOn.After(from) {
		from = dayOf(s.OpenedOn)
	}
	if s.ClosedOn != nil && s.ClosedOn.Before(to) {
		to = dayOf(*s.ClosedOn)
	}
	if from.After(to) {
		return true, false
	}
	run := 0
	any := false
	for d := from; !d.After(to); d = d.AddDate(0, 0, 1) {
		if _, ok := s.Days[d]; ok {
			any = true
			run = 0
			continue
		}
		run++
		if run >= MinGapDays {
			return false, true
		}
	}
	return any, true
}

func (s Store) sum(from, to time.Time) int64 {
	var total int64
	for d, v := range s.Days {
		if !d.Before(from) && !d.After(to) {
			total += v
		}
	}
	return total
}

// Compare считает все месяцы, у которых есть выручка учёта или продажи, по возрастанию. Месяц сравнивается, если он закрыт, в учёте есть выручка и у
// каждого работавшего в нём магазина есть данные на весь срок работы; иначе у него Reason, а разница и важность не считаются.
func Compare(in Input) []Month {
	months := map[string]bool{}
	for m := range in.Books {
		months[m] = true
	}
	for _, s := range in.Stores {
		for d := range s.Days {
			months[d.Format("2006-01")] = true
		}
	}
	keys := make([]string, 0, len(months))
	for m := range months {
		if _, ok := monthStart(m); ok {
			keys = append(keys, m)
		}
	}
	sort.Strings(keys)
	out := make([]Month, 0, len(keys))
	for _, m := range keys {
		start, _ := monthStart(m)
		end := start.AddDate(0, 1, -1)
		res := Month{Month: m}
		books, hasBooks := in.Books[m]
		res.BooksKopecks = books
		var any bool
		for _, s := range in.Stores {
			cov, req := s.covered(start, end)
			if !req {
				continue
			}
			res.SalesKopecks += s.sum(start, end)
			any = any || len(s.Days) > 0
			if !cov {
				res.Uncovered = append(res.Uncovered, s.Code)
			}
		}
		switch {
		case in.ClosedThrough == "" || m > in.ClosedThrough:
			res.Reason = ReasonNotClosed
		case !hasBooks || books <= 0:
			res.Reason = ReasonNoBooks
		case !any:
			res.Reason = ReasonNoSales
		case len(res.Uncovered) > 0:
			res.Reason = ReasonUncoveredDays
		default:
			res.Compared = true
		}
		if !res.Compared {
			out = append(out, res)
			continue
		}
		res.DiffKopecks = res.SalesKopecks - res.BooksKopecks
		d := abs(res.DiffKopecks)
		res.PercentBps = int((d*10_000 + res.BooksKopecks/2) / res.BooksKopecks)
		res.Severity = severity(d, res.BooksKopecks)
		if res.Severity != SeverityNone {
			res.Cause = causeOf(in.Stores, res, start, end)
		}
		out = append(out, res)
	}
	return out
}

func severity(diff, books int64) Severity {
	if diff <= ToleranceKopecks {
		return SeverityNone
	}
	if diff >= ImportantKopecks || diff*100 >= books*ImportantPercent {
		return SeverityImportant
	}
	if diff >= AttentionKopecks || diff*100 >= books*AttentionPercent {
		return SeverityAttention
	}
	return SeverityNone
}

// causeOf доказывает причину только переносом дня: разница равна продажам последнего дня месяца (учёт провёл его следующим месяцем) или минус продажам
// последнего дня прошлого месяца (учёт провёл его в этом). Продажи дня считаются по всем магазинам, работавшим в этот день.
func causeOf(stores []Store, m Month, start, end time.Time) Cause {
	daySales := func(d time.Time) int64 {
		var total int64
		for _, s := range stores {
			total += s.Days[d]
		}
		return total
	}
	if v := daySales(end); v > 0 && abs(m.DiffKopecks-v) <= ToleranceKopecks {
		return CauseDayShift
	}
	if v := daySales(start.AddDate(0, 0, -1)); v > 0 && abs(m.DiffKopecks+v) <= ToleranceKopecks {
		return CauseDayShift
	}
	return CauseUnknown
}

// Lag — отставание продаж магазина от учёта: сколько дней прошло от последнего дня продаж до последнего дня выручки учёта (0, если продажи не отстают).
func Lag(lastSales, lastBooks time.Time) int {
	if !lastBooks.After(lastSales) {
		return 0
	}
	return int(dayOf(lastBooks).Sub(dayOf(lastSales)).Hours() / 24)
}

// GapSeries — сколько серий пустых дней длиной не меньше MinGapDays лежит внутри ряда магазина: между его первым и последним днём продаж.
func GapSeries(s Store) int {
	var first, last time.Time
	for d := range s.Days {
		if first.IsZero() || d.Before(first) {
			first = d
		}
		if d.After(last) {
			last = d
		}
	}
	series, run := 0, 0
	for d := first; !first.IsZero() && !d.After(last); d = d.AddDate(0, 0, 1) {
		if _, ok := s.Days[d]; ok {
			run = 0
			continue
		}
		run++
		if run == MinGapDays {
			series++
		}
	}
	return series
}

// LastDay — последний день с продажами у магазина; нулевое время, если дней нет.
func LastDay(s Store) time.Time {
	var last time.Time
	for d := range s.Days {
		if d.After(last) {
			last = d
		}
	}
	return last
}
