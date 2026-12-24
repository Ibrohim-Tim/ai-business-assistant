package salesrecon_test

import (
	"reflect"
	"testing"
	"time"

	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/salesrecon"
)

func d(y int, m time.Month, day int) time.Time { return time.Date(y, m, day, 0, 0, 0, 0, time.UTC) }

// store строит магазин «А»: продажи каждый день месяца from..to по perDay копеек, кроме дней из skip.
func store(code string, from, to time.Time, perDay int64, skip ...time.Time) salesrecon.Store {
	s := salesrecon.Store{Code: code, OpenedOn: from, Days: map[time.Time]int64{}}
	for x := from; !x.After(to); x = x.AddDate(0, 0, 1) {
		s.Days[x] = perDay
	}
	for _, x := range skip {
		delete(s.Days, x)
	}
	return s
}

func march(perDay int64, skip ...time.Time) salesrecon.Store {
	return store("A", d(2026, 3, 1), d(2026, 3, 31), perDay, skip...)
}

func one(t *testing.T, in salesrecon.Input) salesrecon.Month {
	t.Helper()
	got := salesrecon.Compare(in)
	if len(got) != 1 {
		t.Fatalf("месяцев %d: %+v", len(got), got)
	}
	return got[0]
}

func TestThresholdsAreTheOwnersDecision(t *testing.T) {
	if salesrecon.ToleranceKopecks != 100 || salesrecon.AttentionPercent != 1 || salesrecon.AttentionKopecks != 100_000 ||
		salesrecon.ImportantPercent != 5 || salesrecon.ImportantKopecks != 1_000_000 {
		t.Error("допуск 1 ₽, «Внимание» от 1% или 1 000 ₽, «Важно» от 5% или 10 000 ₽")
	}
	if salesrecon.MinGapDays != loadclient.SalesGapDays {
		t.Errorf("серия пустых дней в сверке (%d) и в загрузчике (%d) должна быть одной", salesrecon.MinGapDays, loadclient.SalesGapDays)
	}
}

func TestSeverityBoundaries(t *testing.T) {
	// выручка учёта 100 000 000 коп. (1 млн ₽): 1% = 1 000 000 коп., 5% = 5 000 000 коп.; абсолютные пороги 100 000 и 1 000 000 коп. ниже процентных
	cases := []struct {
		name        string
		diff, books int64
		want        salesrecon.Severity
	}{
		{"ровно допуск", 100, 100_000_000, salesrecon.SeverityNone},
		{"на копейку выше допуска", 101, 100_000_000, salesrecon.SeverityNone},
		{"ниже порога внимания в рублях", 99_999, 100_000_000, salesrecon.SeverityNone},
		{"ровно порог внимания в рублях", 100_000, 100_000_000, salesrecon.SeverityAttention},
		{"ровно порог важности в рублях", 1_000_000, 100_000_000, salesrecon.SeverityImportant},
		{"ровно один процент на малой выручке", 1_000, 100_000, salesrecon.SeverityAttention},
		{"чуть меньше одного процента на малой выручке", 999, 100_000, salesrecon.SeverityNone},
		{"ровно пять процентов на малой выручке", 5_000, 100_000, salesrecon.SeverityImportant},
		{"чуть меньше пяти процентов на малой выручке", 4_999, 100_000, salesrecon.SeverityAttention},
	}
	for _, c := range cases {
		for _, sign := range []int64{1, -1} {
			sales := c.books + sign*c.diff
			days := int64(31)
			// продажи распределяются по дням так, чтобы сумма была точной: все дни по sales/31, остаток в первый день
			s := salesrecon.Store{Code: "A", OpenedOn: d(2026, 3, 1), Days: map[time.Time]int64{}}
			for x := 0; x < 31; x++ {
				s.Days[d(2026, 3, 1+x)] = sales / days
			}
			s.Days[d(2026, 3, 1)] += sales % days
			m := one(t, salesrecon.Input{Stores: []salesrecon.Store{s}, Books: map[string]int64{"2026-03": c.books}, ClosedThrough: "2026-03"})
			if !m.Compared || m.DiffKopecks != sign*c.diff || m.Severity != c.want {
				t.Errorf("%s (знак %d): %+v", c.name, sign, m)
			}
		}
	}
}

func TestEqualRowsGiveNoDifference(t *testing.T) {
	m := one(t, salesrecon.Input{Stores: []salesrecon.Store{march(10_000)}, Books: map[string]int64{"2026-03": 310_000}, ClosedThrough: "2026-03"})
	if !m.Compared || m.DiffKopecks != 0 || m.PercentBps != 0 || m.Severity != salesrecon.SeverityNone || m.Cause != salesrecon.CauseNone {
		t.Errorf("%+v", m)
	}
}

func TestPercentIsTheModulusOfTheDifferenceOverBooksRoundedToBasisPoints(t *testing.T) {
	// 3 дня по 1000 в декаду; books 1 000 000, продажи 1 012 345 → 1,2345% → 123 б.п. (округление 123,45)
	s := salesrecon.Store{Code: "A", OpenedOn: d(2026, 3, 1), Days: map[time.Time]int64{}}
	for x := 0; x < 31; x++ {
		s.Days[d(2026, 3, 1+x)] = 32_000
	}
	s.Days[d(2026, 3, 1)] += 1_012_345 - 31*32_000
	m := one(t, salesrecon.Input{Stores: []salesrecon.Store{s}, Books: map[string]int64{"2026-03": 1_000_000}, ClosedThrough: "2026-03"})
	if m.DiffKopecks != 12_345 || m.PercentBps != 123 {
		t.Errorf("%+v", m)
	}
	s.Days[d(2026, 3, 1)] += 5 - 0 // 12 350 → 123,5 → округляется вверх
	m = one(t, salesrecon.Input{Stores: []salesrecon.Store{s}, Books: map[string]int64{"2026-03": 1_000_000}, ClosedThrough: "2026-03"})
	if m.PercentBps != 124 {
		t.Errorf("123,5 б.п. округляется к ближайшему вверх: %+v", m)
	}
	// в обратную сторону модуль тот же
	s.Days[d(2026, 3, 1)] -= 5
	m = one(t, salesrecon.Input{Stores: []salesrecon.Store{s}, Books: map[string]int64{"2026-03": 1_012_345 + 24_690}, ClosedThrough: "2026-03"})
	if m.DiffKopecks != -24_690 || m.PercentBps != 238 {
		t.Errorf("%+v", m)
	}
}

func TestMonthsAreComparedOnlyWhenClosed(t *testing.T) {
	in := salesrecon.Input{Stores: []salesrecon.Store{march(10_000)}, Books: map[string]int64{"2026-03": 310_000}}
	if m := one(t, in); m.Compared || m.Reason != salesrecon.ReasonNotClosed || m.DiffKopecks != 0 || m.Severity != salesrecon.SeverityNone {
		t.Errorf("ни один месяц не закрыт: %+v", m)
	}
	in.ClosedThrough = "2026-02"
	if m := one(t, in); m.Compared || m.Reason != salesrecon.ReasonNotClosed {
		t.Errorf("закрыт предыдущий месяц: %+v", m)
	}
	in.ClosedThrough = "2026-03"
	if m := one(t, in); !m.Compared {
		t.Errorf("месяц закрыт включительно: %+v", m)
	}
	in.ClosedThrough = "2026-04"
	if m := one(t, in); !m.Compared {
		t.Errorf("закрыт более поздний месяц: %+v", m)
	}
}

func TestMonthWithoutBooksOrSalesIsNotCompared(t *testing.T) {
	in := salesrecon.Input{Stores: []salesrecon.Store{march(10_000)}, Books: map[string]int64{}, ClosedThrough: "2026-03"}
	if m := one(t, in); m.Compared || m.Reason != salesrecon.ReasonNoBooks || m.SalesKopecks != 310_000 {
		t.Errorf("в учёте нет выручки: %+v", m)
	}
	in.Books = map[string]int64{"2026-03": 0}
	if m := one(t, in); m.Compared || m.Reason != salesrecon.ReasonNoBooks {
		t.Errorf("нулевая выручка учёта: %+v", m)
	}
	in.Books = map[string]int64{"2026-03": -5}
	if m := one(t, in); m.Compared || m.Reason != salesrecon.ReasonNoBooks {
		t.Errorf("отрицательная выручка учёта: %+v", m)
	}
	in = salesrecon.Input{Stores: []salesrecon.Store{{Code: "A", OpenedOn: d(2026, 3, 1), Days: map[time.Time]int64{}}}, Books: map[string]int64{"2026-03": 5_000}, ClosedThrough: "2026-03"}
	if m := one(t, in); m.Compared || m.Reason != salesrecon.ReasonNoSales {
		t.Errorf("продаж нет: %+v", m)
	}
}

func TestUncoveredDaysBlockTheMonthAndNameTheStores(t *testing.T) {
	// два дня подряд без продаж ещё допустимы, три дня подряд нет
	two := march(10_000, d(2026, 3, 10), d(2026, 3, 11))
	three := march(10_000, d(2026, 3, 10), d(2026, 3, 11), d(2026, 3, 12))
	books := map[string]int64{"2026-03": 290_000}
	if m := one(t, salesrecon.Input{Stores: []salesrecon.Store{two}, Books: books, ClosedThrough: "2026-03"}); !m.Compared || m.SalesKopecks != 290_000 {
		t.Errorf("два пустых дня подряд: %+v", m)
	}
	m := one(t, salesrecon.Input{Stores: []salesrecon.Store{three}, Books: books, ClosedThrough: "2026-03"})
	if m.Compared || m.Reason != salesrecon.ReasonUncoveredDays || !reflect.DeepEqual(m.Uncovered, []string{"A"}) || m.DiffKopecks != 0 || m.Severity != salesrecon.SeverityNone {
		t.Errorf("три пустых дня подряд: %+v", m)
	}
	// серия в начале и в конце месяца тоже считается
	startGap := march(10_000, d(2026, 3, 1), d(2026, 3, 2), d(2026, 3, 3))
	endGap := march(10_000, d(2026, 3, 29), d(2026, 3, 30), d(2026, 3, 31))
	for name, s := range map[string]salesrecon.Store{"начало": startGap, "конец": endGap} {
		if m := one(t, salesrecon.Input{Stores: []salesrecon.Store{s}, Books: books, ClosedThrough: "2026-03"}); m.Reason != salesrecon.ReasonUncoveredDays {
			t.Errorf("серия в %s месяца: %+v", name, m)
		}
	}
	// у второго магазина данные полные, у первого нет: назван только первый
	b := store("B", d(2026, 3, 1), d(2026, 3, 31), 5_000)
	m = one(t, salesrecon.Input{Stores: []salesrecon.Store{b, three}, Books: books, ClosedThrough: "2026-03"})
	if !reflect.DeepEqual(m.Uncovered, []string{"A"}) {
		t.Errorf("%+v", m)
	}
}

func TestStoreOutsideItsWorkingPeriodDoesNotBlockTheMonth(t *testing.T) {
	closed := d(2026, 3, 15)
	a := store("A", d(2026, 3, 1), closed, 10_000)
	a.ClosedOn = &closed
	late := store("L", d(2026, 3, 20), d(2026, 3, 31), 1_000) // открылся 20 марта: до открытия дни не требуются
	m := one(t, salesrecon.Input{Stores: []salesrecon.Store{a, late}, Books: map[string]int64{"2026-03": 150_000 + 12_000}, ClosedThrough: "2026-03"})
	if !m.Compared || m.SalesKopecks != 162_000 || m.DiffKopecks != 0 {
		t.Errorf("магазин сверяется только на срок работы: %+v", m)
	}
	// магазин ещё не открыт в месяце и не закрыт ранее: в сверке не участвует вовсе
	april := store("N", d(2026, 4, 5), d(2026, 4, 30), 1_000)
	got := salesrecon.Compare(salesrecon.Input{Stores: []salesrecon.Store{store("A", d(2026, 3, 1), d(2026, 3, 31), 10_000), april}, Books: map[string]int64{"2026-03": 310_000}, ClosedThrough: "2026-03"})
	m = got[0]
	if m.Reason != salesrecon.ReasonNone || !m.Compared || len(m.Uncovered) != 0 {
		t.Errorf("магазин, открывшийся в апреле, март не блокирует: %+v", m)
	}
}

func TestDayShiftIsProvedByTheNumbers(t *testing.T) {
	last := d(2026, 3, 31)
	s := march(10_000)
	s.Days[last] = 75_000 // продажи последнего дня месяца
	books := 310_000 - 10_000 + 75_000 - 75_000
	// учёт провёл 31 марта в апреле: в марте учёта меньше на сумму дня → продажи больше учёта ровно на неё
	m := one(t, salesrecon.Input{Stores: []salesrecon.Store{s}, Books: map[string]int64{"2026-03": int64(books)}, ClosedThrough: "2026-03"})
	if m.Severity == salesrecon.SeverityNone || m.Cause != salesrecon.CauseDayShift {
		t.Errorf("перенос последнего дня: %+v", m)
	}
	// разница на копейку меньше допуска от суммы дня: причина та же, на 2 ₽ больше нет
	near := int64(books) + 100
	if m := one(t, salesrecon.Input{Stores: []salesrecon.Store{s}, Books: map[string]int64{"2026-03": near}, ClosedThrough: "2026-03"}); m.Cause != salesrecon.CauseDayShift {
		t.Errorf("в пределах допуска: %+v", m)
	}
	far := int64(books) + 101
	if m := one(t, salesrecon.Input{Stores: []salesrecon.Store{s}, Books: map[string]int64{"2026-03": far}, ClosedThrough: "2026-03"}); m.Cause != salesrecon.CauseUnknown {
		t.Errorf("за пределом допуска: %+v", m)
	}
	// обратный перенос: учёт провёл 28 февраля в марте, в марте учёта больше на сумму дня
	feb := store("A", d(2026, 2, 1), d(2026, 2, 28), 10_000)
	mar := store("A", d(2026, 3, 1), d(2026, 3, 31), 10_000)
	all := salesrecon.Store{Code: "A", OpenedOn: d(2026, 2, 1), Days: map[time.Time]int64{}}
	for k, v := range feb.Days {
		all.Days[k] = v
	}
	for k, v := range mar.Days {
		all.Days[k] = v
	}
	got := salesrecon.Compare(salesrecon.Input{Stores: []salesrecon.Store{all}, Books: map[string]int64{"2026-02": 280_000 - 10_000, "2026-03": 310_000 + 10_000}, ClosedThrough: "2026-03"})
	if len(got) != 2 || got[1].Cause != salesrecon.CauseDayShift || got[0].Cause != salesrecon.CauseDayShift {
		t.Errorf("перенос через границу в обе стороны: %+v", got)
	}
	// без разницы причина пустая; при разнице, не равной ни одному дню, «неизвестна»
	other := march(10_000)
	if m := one(t, salesrecon.Input{Stores: []salesrecon.Store{other}, Books: map[string]int64{"2026-03": 200_000}, ClosedThrough: "2026-03"}); m.Cause != salesrecon.CauseUnknown {
		t.Errorf("%+v", m)
	}
}

func TestDayShiftSumsAllStoresOfTheDay(t *testing.T) {
	a, b := march(10_000), store("B", d(2026, 3, 1), d(2026, 3, 31), 4_000)
	books := int64(310_000 + 124_000 - 14_000)
	m := one(t, salesrecon.Input{Stores: []salesrecon.Store{a, b}, Books: map[string]int64{"2026-03": books}, ClosedThrough: "2026-03"})
	if m.Cause != salesrecon.CauseDayShift {
		t.Errorf("перенос дня считается по сумме всех магазинов: %+v", m)
	}
}

func TestMonthsAreSortedAndIncludeMonthsOfBothSeries(t *testing.T) {
	s := salesrecon.Store{Code: "A", OpenedOn: d(2026, 1, 1), Days: map[time.Time]int64{d(2026, 4, 2): 5, d(2026, 1, 5): 7}}
	got := salesrecon.Compare(salesrecon.Input{Stores: []salesrecon.Store{s}, Books: map[string]int64{"2026-03": 100, "bad": 5, "2026-13": 1}, ClosedThrough: "2026-12"})
	var months []string
	for _, m := range got {
		months = append(months, m.Month)
	}
	if !reflect.DeepEqual(months, []string{"2026-01", "2026-03", "2026-04"}) {
		t.Errorf("месяцы: %v", months)
	}
}

func TestLag(t *testing.T) {
	if got := salesrecon.Lag(d(2026, 6, 26), d(2026, 11, 30)); got != 157 {
		t.Errorf("отставание %d", got)
	}
	if got := salesrecon.Lag(d(2026, 6, 26), d(2026, 6, 26)); got != 0 {
		t.Errorf("совпадающие дни: %d", got)
	}
	if got := salesrecon.Lag(d(2026, 6, 26), d(2026, 6, 20)); got != 0 {
		t.Errorf("продажи впереди учёта: %d", got)
	}
	// нет выручки в учёте (нулевой день): отставать не от чего, на этом держится находка «база отстаёт» без отдельной проверки
	if got := salesrecon.Lag(d(2026, 6, 26), time.Time{}); got != 0 {
		t.Errorf("нет дня учёта: %d", got)
	}
}

func TestCompareDoesNotChangeTheInput(t *testing.T) {
	s := march(10_000)
	before := len(s.Days)
	in := salesrecon.Input{Stores: []salesrecon.Store{s}, Books: map[string]int64{"2026-03": 1}, ClosedThrough: "2026-03"}
	salesrecon.Compare(in)
	if len(s.Days) != before || in.Books["2026-03"] != 1 || len(in.Books) != 1 {
		t.Error("вход изменился")
	}
}

func TestToleranceBoundaryOnASmallBook(t *testing.T) {
	// выручка учёта мала, поэтому один процент (50 коп.) ниже допуска: отсекает только допуск в 1 ₽
	mk := func(sales int64) salesrecon.Month {
		s := salesrecon.Store{Code: "A", OpenedOn: d(2026, 3, 1), Days: map[time.Time]int64{}}
		for x := 0; x < 31; x++ {
			s.Days[d(2026, 3, 1+x)] = sales / 31
		}
		s.Days[d(2026, 3, 1)] += sales % 31
		return one(t, salesrecon.Input{Stores: []salesrecon.Store{s}, Books: map[string]int64{"2026-03": 5_000}, ClosedThrough: "2026-03"})
	}
	if m := mk(5_100); m.Severity != salesrecon.SeverityNone {
		t.Errorf("разница ровно 1 ₽ расхождением не считается: %+v", m)
	}
	if m := mk(5_101); m.Severity != salesrecon.SeverityAttention {
		t.Errorf("разница 1 ₽ 1 коп. уже расхождение: %+v", m)
	}
}

func TestTwoShortGapsSeparatedByASalesDayDoNotBlockTheMonth(t *testing.T) {
	// два дня без продаж, день с продажами, ещё два дня: серии не складываются
	s := march(10_000, d(2026, 3, 10), d(2026, 3, 11), d(2026, 3, 13), d(2026, 3, 14))
	m := one(t, salesrecon.Input{Stores: []salesrecon.Store{s}, Books: map[string]int64{"2026-03": 270_000}, ClosedThrough: "2026-03"})
	if !m.Compared || len(m.Uncovered) != 0 {
		t.Errorf("%+v", m)
	}
}

func TestAStoreOpenedLateInTheMonthWithoutAnySalesIsUncovered(t *testing.T) {
	// открылся 30 марта: срок работы два дня, серии в три дня нет, но продаж нет вовсе
	late := salesrecon.Store{Code: "N", OpenedOn: d(2026, 3, 30), Days: map[time.Time]int64{}}
	m := one(t, salesrecon.Input{Stores: []salesrecon.Store{march(10_000), late}, Books: map[string]int64{"2026-03": 310_000}, ClosedThrough: "2026-03"})
	if m.Compared || m.Reason != salesrecon.ReasonUncoveredDays || !reflect.DeepEqual(m.Uncovered, []string{"N"}) {
		t.Errorf("%+v", m)
	}
}

func TestGapSeriesCountsInnerSeriesOfAtLeastThreeDays(t *testing.T) {
	s := store("A", d(2026, 3, 1), d(2026, 3, 31), 100, d(2026, 3, 5), d(2026, 3, 6), d(2026, 3, 7), d(2026, 3, 8), // серия из четырёх: одна
		d(2026, 3, 12), d(2026, 3, 13), // две дня: нет
		d(2026, 3, 20), d(2026, 3, 21), d(2026, 3, 22), // ровно три: да
		d(2026, 3, 30), d(2026, 3, 31)) // концевые дни не пропуск: ряд кончается 29 марта
	if got := salesrecon.GapSeries(s); got != 2 {
		t.Errorf("серий %d", got)
	}
	if got := salesrecon.GapSeries(salesrecon.Store{Code: "A", Days: map[time.Time]int64{}}); got != 0 {
		t.Errorf("пустой ряд: %d", got)
	}
	if got := salesrecon.GapSeries(salesrecon.Store{Code: "A", Days: map[time.Time]int64{d(2026, 3, 3): 1}}); got != 0 {
		t.Errorf("один день: %d", got)
	}
}

func TestLastDay(t *testing.T) {
	s := store("A", d(2026, 3, 1), d(2026, 3, 9), 100)
	if got := salesrecon.LastDay(s); !got.Equal(d(2026, 3, 9)) {
		t.Errorf("%v", got)
	}
	if got := salesrecon.LastDay(salesrecon.Store{}); !got.IsZero() {
		t.Errorf("%v", got)
	}
}
