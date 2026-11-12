package reports

import (
	"testing"
	"time"
)

// CollectKnownPayments: окно от as_of до as_of+30 включительно, просроченное в дне 0 и отдельно подсчитано, срок без
// суммы и кредиторка без срока не теряются. Ожидания написаны здесь отдельно от кода.

func dateOf(asOf time.Time, offset int) *Date {
	d := newDate(asOf.AddDate(0, 0, offset))
	return &d
}

func TestKnownPaymentsWindowIsThirtyOneDaysInclusive(t *testing.T) {
	asOf := date(2026, time.September, 29)
	if KnownPaymentsWindowDays != 30 {
		t.Fatalf("окно %d дней, ожидалось 30", KnownPaymentsWindowDays)
	}
	pay := PayablesReport{Items: []PayableItem{
		{AmountKopecks: 100, DueDate: dateOf(asOf, -1)}, // просрочено вчера: день 0, просрочка
		{AmountKopecks: 200, DueDate: dateOf(asOf, 0)},  // сегодня
		{AmountKopecks: 400, DueDate: dateOf(asOf, 1)},
		{AmountKopecks: 800, DueDate: dateOf(asOf, 30)},  // последний день окна
		{AmountKopecks: 1600, DueDate: dateOf(asOf, 31)}, // уже за окном
		{AmountKopecks: 3200, DueDate: dateOf(asOf, -400)},
		{AmountKopecks: 6400}, // без срока
	}}
	k := CollectKnownPayments(asOf, pay, DeadlinesReport{})

	want := map[int]int64{0: 100 + 200 + 3200, 1: 400, 30: 800}
	for d, got := range k.Outflows {
		if got != want[d] {
			t.Errorf("день %d: %d коп., ожидалось %d", d, got, want[d])
		}
	}
	if k.OverdueKopecks != 100+3200 || k.OverdueCount != 2 {
		t.Errorf("просрочено %d коп. (%d), ожидалось 3300 (2)", k.OverdueKopecks, k.OverdueCount)
	}
	if k.UndatedPayablesCount != 1 || k.UndatedPayablesKopecks != 6400 {
		t.Errorf("без срока %d на %d коп., ожидалось 1 на 6400", k.UndatedPayablesCount, k.UndatedPayablesKopecks)
	}
	if k.UnknownAmountDeadlines != 0 {
		t.Errorf("сроков без суммы %d, ожидалось 0", k.UnknownAmountDeadlines)
	}
}

func TestKnownPaymentsDeadlines(t *testing.T) {
	asOf := date(2026, time.September, 29)
	amount := func(v int64) *int64 { return &v }
	dl := DeadlinesReport{Items: []DeadlineItem{
		{DueDate: *dateOf(asOf, 0), AmountKopecks: amount(5)},
		{DueDate: *dateOf(asOf, 0)},                            // без суммы, день 0
		{DueDate: *dateOf(asOf, 30)},                           // без суммы, последний день окна
		{DueDate: *dateOf(asOf, 31)},                           // без суммы за окном: не считается
		{DueDate: *dateOf(asOf, 31), AmountKopecks: amount(7)}, // за окном
		{DueDate: *dateOf(asOf, 12), AmountKopecks: amount(0)}, // нулевая сумма — это сумма, а не «неизвестно»
	}}
	k := CollectKnownPayments(asOf, PayablesReport{}, dl)
	if k.Outflows[0] != 5 || k.Outflows[12] != 0 || k.Outflows[30] != 0 {
		t.Errorf("Outflows[0,12,30] = %d, %d, %d; ожидалось 5, 0, 0", k.Outflows[0], k.Outflows[12], k.Outflows[30])
	}
	if k.UnknownAmountDeadlines != 2 || k.UnknownAmountByDay[0] != 1 || k.UnknownAmountByDay[30] != 1 {
		t.Errorf("без суммы всего %d, день 0: %d, день 30: %d; ожидалось 2, 1, 1",
			k.UnknownAmountDeadlines, k.UnknownAmountByDay[0], k.UnknownAmountByDay[30])
	}
	if k.OverdueKopecks != 0 || k.OverdueCount != 0 {
		t.Errorf("просрочка из сроков отчётности %d (%d), ожидалось 0 (0)", k.OverdueKopecks, k.OverdueCount)
	}
}

// Просрочка считается только по кредиторке: срок отчётности раньше as_of в окно не попадает как просроченный платёж, но если
// он всё же пришёл (отчёт о сроках его не отдаёт), он лежит в дне 0, а не в просрочке.
func TestKnownPaymentsPastDeadlineLandsOnDayZeroNotInOverdue(t *testing.T) {
	asOf := date(2026, time.September, 29)
	amount := int64(9)
	dl := DeadlinesReport{Items: []DeadlineItem{{DueDate: *dateOf(asOf, -3), AmountKopecks: &amount}}}
	k := CollectKnownPayments(asOf, PayablesReport{}, dl)
	if k.Outflows[0] != 9 || k.OverdueKopecks != 0 {
		t.Errorf("день 0: %d, просрочка %d; ожидалось 9 и 0", k.Outflows[0], k.OverdueKopecks)
	}
}

func TestKnownPaymentsEmpty(t *testing.T) {
	k := CollectKnownPayments(date(2026, time.September, 29), PayablesReport{}, DeadlinesReport{})
	if k != (KnownPayments{}) {
		t.Errorf("пустые входы дали %+v", k)
	}
}

// Кредиторка без срока складывается: число и сумма нескольких.
func TestKnownPaymentsSeveralUndatedPayablesAreSummed(t *testing.T) {
	asOf := date(2026, time.September, 29)
	pay := PayablesReport{Items: []PayableItem{{AmountKopecks: 7}, {AmountKopecks: 5}, {AmountKopecks: 1}}}
	k := CollectKnownPayments(asOf, pay, DeadlinesReport{})
	if k.UndatedPayablesCount != 3 || k.UndatedPayablesKopecks != 13 {
		t.Errorf("без срока %d на %d коп., ожидалось 3 на 13", k.UndatedPayablesCount, k.UndatedPayablesKopecks)
	}
}
