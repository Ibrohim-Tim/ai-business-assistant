package chat

import (
	"context"
	"sort"
	"strings"

	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

// Ответы по деньгам на счетах, долгам и срокам: остаток, дебиторка, кредиторка, сроки.

func (a *Assembler) balance(ctx context.Context, b *builder, clientID uuid.UUID, r Result) (Answer, error) {
	rep, err := a.Reports.Balance(ctx, clientID)
	if err != nil {
		return Answer{}, err
	}
	if rep.AsOf == nil {
		return noData(noDataText), nil
	}
	ans := Answer{Status: AnswerOK, AsOf: dayOf(rep.AsOf)}
	if r.Intent == BalanceNow {
		ans.Headline = &Headline{Label: "Остаток на счетах", Value: b.rub(rep.BalanceKopecks)}
		if rep.BalanceKopecks <= 0 {
			ans.Notes = append(ans.Notes, "Остаток нулевой или отрицательный.")
		}
		return ans, nil
	}
	// изменение за 30 дней
	if rep.Change30dKopecks == nil {
		ans.Headline = &Headline{Label: "Остаток на счетах", Value: b.rub(rep.BalanceKopecks)}
		ans.Notes = append(ans.Notes, "Изменение за "+b.lit("30")+" дней неизвестно: данных за этот срок пока нет.")
		return ans, nil
	}
	change := *rep.Change30dKopecks
	ans.Headline = &Headline{Label: "Изменение остатка за " + b.lit("30") + " дней", Value: b.srub(change)}
	switch {
	case change > 0:
		ans.Notes = append(ans.Notes, "Остаток вырос.")
	case change < 0:
		ans.Notes = append(ans.Notes, "Остаток снизился.")
	default:
		ans.Notes = append(ans.Notes, "Остаток не изменился.")
	}
	ans.Notes = append(ans.Notes,
		"Сейчас на счетах: "+b.rub(rep.BalanceKopecks)+".",
		b.lit("30")+" дней назад было: "+b.rub(rep.BalanceKopecks-change)+".")
	return ans, nil
}

// Уровни просрочки дебиторки в днях (строго больше): как overdueDays30 и overdueDays60 правила insights.ReceivableOverdue;
// совпадение с правилом держит тест TestКарточкаИОтветПроДолгиДаютОдниЧисла.
const (
	overdueTier30 = 30
	overdueTier60 = 60
)

// debtor — долги одного контрагента, сложенные вместе.
type debtor struct {
	name   string
	amount int64
	// over60, over30 — сумма просрочки дебитора больше 60 дней и от 31 до 60 дней (уровни правила receivable_overdue карточки «Обзора»:
	// те же числа, что в её фразе «просрочено …»); у кредиторки не заполняются.
	over60, over30 int64
	// days: у дебиторки — наибольшая просрочка, у кредиторки — наименьшее число дней до срока; nil, если у всех долгов срока нет.
	days *int
	due  *reports.Date // самый ранний срок
}

func addDebtor(m map[string]*debtor, name string, amount int64, days *int, due *reports.Date, overdueFirst bool) {
	d, ok := m[name]
	if !ok {
		d = &debtor{name: name}
		m[name] = d
	}
	d.amount += amount
	if overdueFirst && days != nil {
		switch {
		case *days > overdueTier60:
			d.over60 += amount
		case *days > overdueTier30:
			d.over30 += amount
		}
	}
	if days != nil {
		better := d.days == nil || (overdueFirst && *days > *d.days) || (!overdueFirst && *days < *d.days)
		if better {
			v := *days
			d.days = &v
		}
	}
	if due != nil && (d.due == nil || due.Time().Before(d.due.Time())) {
		v := *due
		d.due = &v
	}
}

func sortedDebtors(m map[string]*debtor) []*debtor {
	out := make([]*debtor, 0, len(m))
	for _, d := range m {
		out = append(out, d)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].amount != out[j].amount {
			return out[i].amount > out[j].amount
		}
		return out[i].name < out[j].name
	})
	return out
}

func (b *builder) moreNote(shown, total int) string {
	return "Показаны первые " + b.num(shown) + " из " + b.num(total) + "."
}

func (a *Assembler) receivables(ctx context.Context, b *builder, clientID uuid.UUID, r Result) (Answer, error) {
	rep, err := a.Reports.Receivables(ctx, clientID)
	if err != nil {
		return Answer{}, err
	}
	if rep.AsOf == nil {
		return noData(noDataText), nil
	}
	ans := Answer{Status: AnswerOK, AsOf: dayOf(rep.AsOf)}
	overdue := r.Intent == ReceivablesOverdue
	m := map[string]*debtor{}
	undated := 0
	for _, it := range rep.Items {
		if it.DueDate == nil {
			undated++
		}
		if overdue && (it.DaysOverdue == nil || *it.DaysOverdue <= 0) {
			continue
		}
		addDebtor(m, it.Counterparty, it.AmountKopecks, it.DaysOverdue, it.DueDate, true)
	}
	list := sortedDebtors(m)

	if overdue {
		if len(list) == 0 || rep.OverdueKopecks == nil || *rep.OverdueKopecks <= 0 {
			ans.Message = "Просроченных долгов нет."
			return ans, nil
		}
		ans.Headline = &Headline{Label: "Просрочено", Value: b.rub(*rep.OverdueKopecks)}
		if rep.Overdue30Kopecks != nil && *rep.Overdue30Kopecks > 0 {
			ans.Notes = append(ans.Notes, "Просрочено больше "+b.lit("30")+" дней: "+b.rub(*rep.Overdue30Kopecks)+".")
		}
		if rep.Overdue60Kopecks != nil && *rep.Overdue60Kopecks > 0 {
			ans.Notes = append(ans.Notes, "Просрочено больше "+b.lit("60")+" дней: "+b.rub(*rep.Overdue60Kopecks)+".")
		}
	} else {
		if len(list) == 0 || rep.TotalKopecks <= 0 {
			ans.Message = "Сейчас вам никто не должен."
			return ans, nil
		}
		ans.Headline = &Headline{Label: "Нам должны", Value: b.rub(rep.TotalKopecks)}
		ans.Notes = append(ans.Notes, "Должников: "+b.num(len(list))+".")
		if rep.OverdueKopecks != nil {
			if *rep.OverdueKopecks > 0 {
				ans.Notes = append(ans.Notes, "Из них просрочено: "+b.rub(*rep.OverdueKopecks)+".")
			} else {
				ans.Notes = append(ans.Notes, "Просроченных долгов нет.")
			}
		}
	}
	if undated > 0 {
		ans.Notes = append(ans.Notes, "Долгов без срока оплаты: "+b.num(undated)+", просрочку по ним посчитать нельзя.")
	}
	for i, d := range list {
		if i == maxItems {
			break
		}
		ans.Items = append(ans.Items, Item{Name: d.name, Detail: b.receivableDetail(d), Amount: b.rub(d.amount)})
	}
	if len(list) > maxItems {
		ans.Notes = append(ans.Notes, b.moreNote(maxItems, len(list)))
	}
	return ans, nil
}

func (b *builder) receivableDetail(d *debtor) string {
	switch {
	case d.days != nil && *d.days > 0:
		s := "просрочено на " + b.days(*d.days)
		var tiers []string
		if d.over60 > 0 {
			tiers = append(tiers, "больше "+b.lit("60")+" дней: "+b.rub(d.over60))
		}
		if d.over30 > 0 {
			tiers = append(tiers, "от "+b.lit("31")+" до "+b.lit("60")+" дней: "+b.rub(d.over30))
		}
		if len(tiers) > 0 {
			s += " (" + strings.Join(tiers, "; ") + ")"
		}
		return s
	case d.due != nil:
		return "срок " + b.dayMonth(d.due.Time())
	}
	return "срок оплаты не указан"
}

func (a *Assembler) payables(ctx context.Context, b *builder, clientID uuid.UUID, r Result) (Answer, error) {
	rep, err := a.Reports.Payables(ctx, clientID)
	if err != nil {
		return Answer{}, err
	}
	if rep.AsOf == nil {
		return noData(noDataText), nil
	}
	ans := Answer{Status: AnswerOK, AsOf: dayOf(rep.AsOf)}
	m := map[string]*debtor{}
	undated := 0
	for _, it := range rep.Items {
		if it.DueDate == nil || it.DaysUntilDue == nil {
			undated++
		}
		switch r.Intent {
		case PayablesOverdue:
			if it.DaysUntilDue == nil || *it.DaysUntilDue >= 0 {
				continue
			}
		case PayablesDueWeek:
			if it.DaysUntilDue == nil || *it.DaysUntilDue < 0 || *it.DaysUntilDue > 7 {
				continue
			}
		}
		addDebtor(m, it.Counterparty, it.AmountKopecks, it.DaysUntilDue, it.DueDate, false)
	}
	list := sortedDebtors(m)
	switch r.Intent {
	case PayablesOverdue:
		if len(list) == 0 || rep.OverdueKopecks == nil || *rep.OverdueKopecks <= 0 {
			ans.Message = "Просроченных платежей нет."
			return ans, nil
		}
		ans.Headline = &Headline{Label: "Просрочено", Value: b.rub(*rep.OverdueKopecks)}
	case PayablesDueWeek:
		if len(list) == 0 || rep.DueWithin7dKopecks == nil || *rep.DueWithin7dKopecks <= 0 {
			ans.Message = "На ближайшие " + b.lit("7") + " дней платежей поставщикам нет, просроченные не считаются."
			b.overdueNote(&ans, rep.OverdueKopecks)
			return ans, nil
		}
		ans.Headline = &Headline{Label: "К оплате в ближайшие " + b.lit("7") + " дней, не считая просроченных", Value: b.rub(*rep.DueWithin7dKopecks)}
		b.overdueNote(&ans, rep.OverdueKopecks)
		ans.Notes = append(ans.Notes, "Налоги и отчётность смотрите в «Ближайших сроках».")
	default:
		if len(list) == 0 || rep.TotalKopecks <= 0 {
			ans.Message = "Сейчас вы никому не должны."
			return ans, nil
		}
		ans.Headline = &Headline{Label: "Мы должны", Value: b.rub(rep.TotalKopecks)}
		ans.Notes = append(ans.Notes, "Кредиторов: "+b.num(len(list))+".")
		if rep.OverdueKopecks != nil && *rep.OverdueKopecks > 0 {
			ans.Notes = append(ans.Notes, "Из них просрочено: "+b.rub(*rep.OverdueKopecks)+".")
		}
		if rep.DueWithin7dKopecks != nil && *rep.DueWithin7dKopecks > 0 {
			ans.Notes = append(ans.Notes, "К оплате в ближайшие "+b.lit("7")+" дней, не считая просроченных: "+b.rub(*rep.DueWithin7dKopecks)+".")
		}
	}
	if undated > 0 && r.Intent == PayablesTotal {
		ans.Notes = append(ans.Notes, "Долгов без срока оплаты: "+b.num(undated)+".")
	}
	for i, d := range list {
		if i == maxItems {
			break
		}
		ans.Items = append(ans.Items, Item{Name: d.name, Detail: b.payableDetail(d), Amount: b.rub(d.amount)})
	}
	if len(list) > maxItems {
		ans.Notes = append(ans.Notes, b.moreNote(maxItems, len(list)))
	}
	return ans, nil
}

// overdueNote — просроченные платежи поставщикам идут отдельной строкой: в сумму «на ближайшие 7 дней» они не входят.
func (b *builder) overdueNote(ans *Answer, overdue *int64) {
	if overdue != nil && *overdue > 0 {
		ans.Notes = append(ans.Notes, "Просрочено отдельно: "+b.rub(*overdue)+".")
		return
	}
	ans.Notes = append(ans.Notes, "Просроченных платежей нет.")
}

func (b *builder) payableDetail(d *debtor) string {
	switch {
	case d.days != nil && *d.days < 0:
		return "просрочено на " + b.days(-*d.days)
	case d.days != nil && d.due != nil:
		return "срок " + b.dayMonth(d.due.Time()) + ", " + b.untilText(*d.days)
	}
	return "срок оплаты не указан"
}

func (a *Assembler) deadlines(ctx context.Context, b *builder, clientID uuid.UUID, r Result) (Answer, error) {
	rep, err := a.Reports.Deadlines(ctx, clientID)
	if err != nil {
		return Answer{}, err
	}
	if rep.AsOf == nil {
		return noData(noDataText), nil
	}
	ans := Answer{Status: AnswerOK, AsOf: dayOf(rep.AsOf)}
	if len(rep.Items) == 0 {
		ans.Message = "Ближайших сроков нет."
		return ans, nil
	}
	first := rep.Items[0] // отчёт сортирует сроки по дате: первый и есть ближайший (is_nearest у всех сроков этого дня)
	ans.Headline = &Headline{Label: "Ближайший срок", Value: b.deadlineWhen(first)}
	for i, it := range rep.Items {
		if i == maxItems {
			break
		}
		amount := "сумма пока неизвестна"
		if it.AmountKopecks != nil {
			amount = b.rub(*it.AmountKopecks)
		}
		ans.Items = append(ans.Items, Item{Name: it.Title, Detail: b.deadlineWhen(it), Amount: amount})
	}
	if len(rep.Items) > maxItems {
		ans.Notes = append(ans.Notes, b.moreNote(maxItems, len(rep.Items)))
	}
	return ans, nil
}

func (b *builder) deadlineWhen(it reports.DeadlineItem) string {
	s := b.dayMonth(it.DueDate.Time())
	if it.DaysUntilDue != nil {
		s += ", " + b.untilText(*it.DaysUntilDue)
	}
	return s
}
