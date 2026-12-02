package chat

import (
	"context"
	"errors"
	"sort"

	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

// Итоги периода («как прошёл октябрь», «итоги месяца»): доходы, расходы и прибыль периода, изменение к предыдущему периоду,
// остаток на счетах на дату данных и статья расходов, которая изменилась сильнее всего. Только существующие отчёты profit,
// balance и expenses; числа проходят через builder и сверяются по фактам, как у остальных ответов.
func (a *Assembler) periodSummary(ctx context.Context, b *builder, clientID uuid.UUID, r Result) (Answer, error) {
	rep, err := a.Reports.Profit(ctx, clientID, r.Period)
	if errors.Is(err, reports.ErrInvalidPeriod) {
		return noData(noPeriodDataText), nil
	}
	if err != nil {
		return Answer{}, err
	}
	if rep.AsOf == nil || rep.Period == nil || rep.IncomeKopecks == nil || rep.ExpenseKopecks == nil || rep.ProfitKopecks == nil {
		return noData(noDataText), nil
	}
	ans := Answer{Status: AnswerOK, AsOf: dayOf(rep.AsOf)}
	income, expense, profit := *rep.IncomeKopecks, *rep.ExpenseKopecks, *rep.ProfitKopecks
	period := b.actualPeriod(*rep.Period)
	if rep.DataFrom != nil && rep.Period.To.Time().Before(rep.DataFrom.Time()) {
		ans.Message = "Данные начинаются с " + b.date(rep.DataFrom.Time()) + ", за этот период их нет."
		return ans, nil
	}
	if income == 0 && expense == 0 {
		ans.Message = "Поступлений и расходов " + period + " нет."
		return ans, nil
	}

	b.profitHeadline(&ans, period, profit)
	ans.Notes = append(ans.Notes, "Доходы: "+b.rub(income)+", расходы: "+b.rub(expense)+".")
	if n, ok := b.dataFromNote(rep.Period.From, rep.DataFrom, "итог"); ok {
		ans.Notes = append(ans.Notes, n)
	}
	b.summaryChange(&ans, rep)

	// остаток на дату данных
	bal, err := a.Reports.Balance(ctx, clientID)
	if err != nil {
		return Answer{}, err
	}
	if bal.AsOf != nil {
		ans.Notes = append(ans.Notes, "Остаток на счетах на "+b.dayMonth(bal.AsOf.Time())+": "+b.rub(bal.BalanceKopecks)+".")
	}

	// главное изменение: статья расходов, которая изменилась сильнее всего к предыдущему периоду
	exp, err := a.Reports.Expenses(ctx, clientID, r.Period)
	if err != nil && !errors.Is(err, reports.ErrInvalidPeriod) {
		return Answer{}, err
	}
	if err == nil && exp.Comparison != nil {
		cats := append([]reports.ExpenseCategory(nil), exp.Categories...)
		sort.SliceStable(cats, func(i, j int) bool { return absInt64(cats[i].ChangeKopecks) > absInt64(cats[j].ChangeKopecks) })
		if len(cats) > 0 && cats[0].ChangeKopecks != 0 {
			c := cats[0]
			detail := "главное изменение расходов: было " + b.rub(c.PreviousAmountKopecks) + ", стало " + b.rub(c.AmountKopecks)
			switch {
			case c.AmountKopecks == 0:
				detail = "главное изменение расходов: статьи больше нет, было " + b.rub(c.PreviousAmountKopecks)
			case c.PreviousAmountKopecks == 0:
				detail = "главное изменение расходов: новая статья, стало " + b.rub(c.AmountKopecks)
			}
			ans.Items = append(ans.Items, Item{Name: c.Category, Detail: detail, Amount: b.srub(c.ChangeKopecks)})
		}
	}
	return ans, nil
}

// summaryChange — одной заметкой: как прибыль изменилась к предыдущему периоду (те же пороги, что у «как изменилась прибыль»).
func (b *builder) summaryChange(ans *Answer, rep reports.ProfitReport) {
	cmp := rep.Comparison
	if cmp == nil {
		ans.Notes = append(ans.Notes, noHistoryChangeMsg)
		return
	}
	prefix := "К предыдущему периоду (" + b.actualPeriod(cmp.Period) + "): "
	switch {
	case cmp.ProfitChangeBps == nil:
		ans.Notes = append(ans.Notes, prefix+"прошлая прибыль равна нулю, изменение "+b.srub(cmp.ProfitChangeKopecks)+".")
	case absInt(*cmp.ProfitChangeBps) <= profitNoChangeBps:
		ans.Notes = append(ans.Notes, prefix+"прибыль существенно не изменилась: "+b.srub(cmp.ProfitChangeKopecks)+" ("+b.spct(*cmp.ProfitChangeBps)+").")
	case cmp.ProfitChangeKopecks > 0:
		ans.Notes = append(ans.Notes, prefix+"результат вырос на "+b.rub(cmp.ProfitChangeKopecks)+" ("+b.spct(*cmp.ProfitChangeBps)+").")
	default:
		ans.Notes = append(ans.Notes, prefix+"результат снизился на "+b.rub(-cmp.ProfitChangeKopecks)+" ("+b.spct(*cmp.ProfitChangeBps)+").")
	}
}
