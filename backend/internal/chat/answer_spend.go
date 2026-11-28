package chat

import (
	"context"
	"errors"
	"sort"

	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

// Ответы по расходам, выручке и прибыли за период (этот месяц, прошлый месяц, YYYY-MM как у отчётов expenses и profit).

// Порог «существенно не изменилось»: изменение не больше 15% (ТЗ, «Находки /assistant/ask»: общее число для расходов и
// прибыли; в insights оно лежит в неэкспортируемых константах, здесь записано отдельно, значение закреплено тестом).
const (
	expensesNoChangeBps = 1500
	profitNoChangeBps   = 1500
)

// maxCategories — сколько статей расходов показывает «на что уходят деньги»; «расходы за период» показывает три.
const (
	topCategories      = 5
	summaryCategories  = 3
	changedCategories  = 2
	noPeriodDataText   = "Данных за этот период пока нет."
	noHistoryChangeMsg = "Сравнить не с чем: данных за предыдущий период нет."
)

func (a *Assembler) buildSpending(ctx context.Context, b *builder, clientID uuid.UUID, r Result) (Answer, error) {
	switch r.Intent {
	case ExpensesTotal, ExpensesChange, ExpensesTop:
		return a.expenses(ctx, b, clientID, r)
	case IncomeTotal, ProfitTotal, ProfitChange:
		return a.profit(ctx, b, clientID, r)
	case BalanceRunway:
		return a.runway(ctx, b, clientID)
	case Overview:
		return a.overview(ctx, b, clientID)
	}
	return Answer{}, ErrNotRouted
}

// dataFromNote — период начинается раньше первого дня данных клиента: итог может быть неполным.
func (b *builder) dataFromNote(from reports.Date, dataFrom *reports.Date, what string) (string, bool) {
	if dataFrom == nil || !from.Time().Before(dataFrom.Time()) {
		return "", false
	}
	return "Данные начинаются с " + b.date(dataFrom.Time()) + ", поэтому " + what + " может быть неполным.", true
}

func (a *Assembler) expenses(ctx context.Context, b *builder, clientID uuid.UUID, r Result) (Answer, error) {
	rep, err := a.Reports.Expenses(ctx, clientID, r.Period)
	if errors.Is(err, reports.ErrInvalidPeriod) {
		return noData(noPeriodDataText), nil
	}
	if err != nil {
		return Answer{}, err
	}
	if rep.AsOf == nil || rep.Period == nil || rep.TotalKopecks == nil {
		return noData(noDataText), nil
	}
	ans := Answer{Status: AnswerOK, AsOf: dayOf(rep.AsOf)}
	total := *rep.TotalKopecks
	label := "Расходы " + b.actualPeriod(*rep.Period)
	if rep.DataFrom != nil && rep.Period.To.Time().Before(rep.DataFrom.Time()) {
		ans.Message = "Данные начинаются с " + b.date(rep.DataFrom.Time()) + ", за этот период их нет."
		return ans, nil
	}
	if total == 0 {
		ans.Message = "Расходов " + b.actualPeriod(*rep.Period) + " нет."
		return ans, nil
	}
	ans.Headline = &Headline{Label: label, Value: b.rub(total)}
	if n, ok := b.dataFromNote(rep.Period.From, rep.DataFrom, "итог"); ok {
		ans.Notes = append(ans.Notes, n)
	}

	cats := positiveCategories(rep.Categories)
	switch r.Intent {
	case ExpensesTotal:
		for i, c := range cats {
			if i == summaryCategories {
				break
			}
			ans.Items = append(ans.Items, Item{Name: c.Category, Detail: b.pct(c.ShareBps) + " расходов", Amount: b.rub(c.AmountKopecks)})
		}
	case ExpensesTop:
		for i, c := range cats {
			if i == topCategories {
				break
			}
			ans.Items = append(ans.Items, Item{Name: c.Category, Detail: b.pct(c.ShareBps) + " расходов", Amount: b.rub(c.AmountKopecks)})
		}
		if len(cats) > topCategories {
			ans.Notes = append(ans.Notes, "Показаны первые "+b.num(topCategories)+" статей из "+b.num(len(cats))+".")
		}
	case ExpensesChange:
		b.expensesChange(&ans, rep)
	}
	return ans, nil
}

// positiveCategories — статьи с расходом в периоде, в порядке отчёта (сумма по убыванию); исчезнувшие статьи с нулём не берутся.
func positiveCategories(all []reports.ExpenseCategory) []reports.ExpenseCategory {
	var out []reports.ExpenseCategory
	for _, c := range all {
		if c.AmountKopecks > 0 {
			out = append(out, c)
		}
	}
	return out
}

func (b *builder) expensesChange(ans *Answer, rep reports.ExpensesReport) {
	if rep.Comparison == nil {
		ans.Notes = append(ans.Notes, noHistoryChangeMsg)
		return
	}
	cmp := rep.Comparison
	ans.Notes = append(ans.Notes, "В предыдущем периоде ("+b.actualPeriod(cmp.Period)+"): "+b.rub(cmp.TotalKopecks)+".")
	switch {
	case cmp.TotalKopecks == 0:
		ans.Notes = append(ans.Notes, "Раньше расходов не было, поэтому процент изменения не считается.")
	case cmp.ChangeBps == nil || absInt(*cmp.ChangeBps) <= expensesNoChangeBps:
		bps := 0
		if cmp.ChangeBps != nil {
			bps = *cmp.ChangeBps
		}
		ans.Notes = append(ans.Notes, "Расходы существенно не изменились: "+b.srub(cmp.ChangeKopecks)+" ("+b.spct(bps)+").")
	case cmp.ChangeKopecks > 0:
		ans.Notes = append(ans.Notes, "Расходы выросли на "+b.rub(cmp.ChangeKopecks)+" ("+b.spct(*cmp.ChangeBps)+").")
	default:
		ans.Notes = append(ans.Notes, "Расходы снизились на "+b.rub(-cmp.ChangeKopecks)+" ("+b.spct(*cmp.ChangeBps)+").")
	}
	if n, ok := b.dataFromNote(cmp.Period.From, rep.DataFrom, "сравнение"); ok {
		ans.Notes = append(ans.Notes, n)
	}

	// статьи, которые изменились сильнее всего
	changed := append([]reports.ExpenseCategory(nil), rep.Categories...)
	sort.SliceStable(changed, func(i, j int) bool {
		return absInt64(changed[i].ChangeKopecks) > absInt64(changed[j].ChangeKopecks)
	})
	for _, c := range changed {
		if len(ans.Items) == changedCategories || c.ChangeKopecks == 0 {
			break
		}
		detail := "было " + b.rub(c.PreviousAmountKopecks) + ", стало " + b.rub(c.AmountKopecks)
		switch {
		case c.AmountKopecks == 0:
			detail = "статьи больше нет, было " + b.rub(c.PreviousAmountKopecks)
		case c.PreviousAmountKopecks == 0:
			detail = "новая статья, стало " + b.rub(c.AmountKopecks)
		}
		ans.Items = append(ans.Items, Item{Name: c.Category, Detail: detail, Amount: b.srub(c.ChangeKopecks)})
	}
}

func absInt(v int) int {
	if v < 0 {
		return -v
	}
	return v
}

func absInt64(v int64) int64 {
	if v < 0 {
		return -v
	}
	return v
}

func (a *Assembler) profit(ctx context.Context, b *builder, clientID uuid.UUID, r Result) (Answer, error) {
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

	if r.Intent == IncomeTotal {
		if income == 0 {
			ans.Message = "Поступлений " + period + " нет."
			return ans, nil
		}
		ans.Headline = &Headline{Label: "Выручка " + period, Value: b.rub(income)}
		ans.Notes = append(ans.Notes, "Расходы за это время: "+b.rub(expense)+".")
		if n, ok := b.dataFromNote(rep.Period.From, rep.DataFrom, "итог"); ok {
			ans.Notes = append(ans.Notes, n)
		}
		return ans, nil
	}

	b.profitHeadline(&ans, period, profit)
	ans.Notes = append(ans.Notes, "Доходы: "+b.rub(income)+", расходы: "+b.rub(expense)+".")
	if rep.MarginBps != nil && profit > 0 {
		ans.Notes = append(ans.Notes, "Рентабельность: "+b.pct(*rep.MarginBps)+".")
	}
	if n, ok := b.dataFromNote(rep.Period.From, rep.DataFrom, "итог"); ok {
		ans.Notes = append(ans.Notes, n)
	}
	if r.Intent == ProfitChange {
		b.profitChange(&ans, rep, income, expense)
	}
	return ans, nil
}

// profitHeadline — «Прибыль …» или «Убыток …» со значением по модулю.
func (b *builder) profitHeadline(ans *Answer, period string, profit int64) {
	if profit < 0 {
		ans.Headline = &Headline{Label: "Убыток " + period, Value: b.rub(-profit)}
		return
	}
	ans.Headline = &Headline{Label: "Прибыль " + period, Value: b.rub(profit)}
}

func profitWord(profit int64) string {
	if profit < 0 {
		return "убыток"
	}
	return "прибыль"
}

func (b *builder) profitChange(ans *Answer, rep reports.ProfitReport, income, expense int64) {
	cmp := rep.Comparison
	if cmp == nil {
		ans.Notes = append(ans.Notes, noHistoryChangeMsg)
		return
	}
	prev := cmp.ProfitKopecks
	ans.Notes = append(ans.Notes, "В предыдущем периоде ("+b.actualPeriod(cmp.Period)+"): "+profitWord(prev)+" "+b.rub(absInt64(prev))+".")
	switch {
	case cmp.ProfitChangeBps == nil:
		ans.Notes = append(ans.Notes, "Прошлая прибыль равна нулю, поэтому процент изменения не считается; изменение: "+b.srub(cmp.ProfitChangeKopecks)+".")
	case absInt(*cmp.ProfitChangeBps) <= profitNoChangeBps:
		ans.Notes = append(ans.Notes, "Прибыль существенно не изменилась: "+b.srub(cmp.ProfitChangeKopecks)+" ("+b.spct(*cmp.ProfitChangeBps)+").")
	case cmp.ProfitChangeKopecks > 0:
		ans.Notes = append(ans.Notes, "Результат вырос на "+b.rub(cmp.ProfitChangeKopecks)+" ("+b.spct(*cmp.ProfitChangeBps)+").")
	default:
		ans.Notes = append(ans.Notes, "Результат снизился на "+b.rub(-cmp.ProfitChangeKopecks)+" ("+b.spct(*cmp.ProfitChangeBps)+").")
	}
	ans.Notes = append(ans.Notes,
		"Доходы: "+b.rub(income)+" против "+b.rub(cmp.IncomeKopecks)+".",
		"Расходы: "+b.rub(expense)+" против "+b.rub(cmp.ExpenseKopecks)+".")
	if n, ok := b.dataFromNote(cmp.Period.From, rep.DataFrom, "сравнение"); ok {
		ans.Notes = append(ans.Notes, n)
	}
}
