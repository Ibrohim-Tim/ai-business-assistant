package reports

import "time"

// KnownPaymentsWindowDays — окно известных платежей: от as_of до as_of+30 дней включительно (как due_within_30d в отчёте о
// кредиторке). Окно то же, что у прогноза на 30 дней (вердикт, на который опирается правило cash_gap_30d), и у графика «Платежи на 30 дней» (charts payments_30d):
// платёж не может попасть в одно и выпасть из другого.
const KnownPaymentsWindowDays = 30

// KnownPayments — платежи, о которых система знает из данных клиента: кредиторка с известным сроком и сроки отчётности и
// налогов с известной суммой. Регулярных расходов (зарплата, аренда, закупки) здесь нет: в базе их будущих дат не бывает.
type KnownPayments struct {
	// Outflows — суммы платежей по дням окна (индекс — число дней от as_of). Просроченная кредиторка (срок раньше as_of)
	// лежит в дне 0: правило кассового разрыва считает её платежом сегодняшнего дня.
	Outflows [KnownPaymentsWindowDays + 1]int64
	// OverdueKopecks и OverdueCount — часть Outflows[0], которая просрочена (срок раньше as_of), а не наступает сегодня.
	OverdueKopecks int64
	OverdueCount   int
	// UnknownAmountByDay — сроки отчётности и налогов без известной суммы по дням окна; в Outflows их нет.
	UnknownAmountByDay [KnownPaymentsWindowDays + 1]int
	// UnknownAmountDeadlines — их общее число в окне.
	UnknownAmountDeadlines int
	// UndatedPayablesCount и UndatedPayablesKopecks — кредиторка без срока: когда платить, неизвестно, в Outflows её нет.
	UndatedPayablesCount   int
	UndatedPayablesKopecks int64
}

// CollectKnownPayments собирает известные платежи на as_of из отчётов о кредиторке и о сроках. Платёж позже окна не
// учитывается; срок без суммы и кредиторка без срока не теряются молча, а считаются отдельно.
func CollectKnownPayments(asOf time.Time, pay PayablesReport, dl DeadlinesReport) KnownPayments {
	var k KnownPayments

	// offset — день окна для срока due: просроченное — день 0, дальше окна — false.
	offset := func(due Date) (int, bool) {
		days := DaysBetween(asOf, due.Time())
		if days > KnownPaymentsWindowDays {
			return 0, false
		}
		return max(days, 0), true
	}

	for _, p := range pay.Items {
		if p.DueDate == nil {
			k.UndatedPayablesCount++
			k.UndatedPayablesKopecks += p.AmountKopecks
			continue
		}
		if d, ok := offset(*p.DueDate); ok {
			k.Outflows[d] += p.AmountKopecks
			if DaysBetween(asOf, p.DueDate.Time()) < 0 {
				k.OverdueKopecks += p.AmountKopecks
				k.OverdueCount++
			}
		}
	}
	for _, it := range dl.Items {
		d, ok := offset(it.DueDate)
		if !ok {
			continue
		}
		if it.AmountKopecks == nil {
			k.UnknownAmountByDay[d]++
			k.UnknownAmountDeadlines++
			continue
		}
		k.Outflows[d] += *it.AmountKopecks
	}
	return k
}
