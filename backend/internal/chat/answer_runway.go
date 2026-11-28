package chat

import (
	"context"
	"errors"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

// «На сколько хватит денег» и «как дела».

// runwayMonths — сколько последних завершённых месяцев дают средние расходы (как у правила insights.Runway).
const runwayMonths = 3

// runwayEstimate — запас хода: остаток, делённый на средние расходы в день за последние три завершённых месяца подряд.
type runwayEstimate struct {
	days  int
	daily int64 // расходы в день, копейки
}

// estimateRunway считает запас хода ТОЧНО по той же арифметике, что правило insights.Runway, но без порогов: правило
// выдаёт число только когда запас короче 30 дней, а чат отвечает всегда. Совпадение с правилом держит тест: везде, где
// правило ставит флаг, дни и расходы в день совпадают. Не считается (false), когда: as_of неизвестен или у отчётов разный;
// нет трёх завершённых месяцев подряд с известными суммами; расходов за них не было.
func estimateRunway(bal reports.BalanceReport, profit reports.ProfitReport) (runwayEstimate, bool) {
	if bal.AsOf == nil || profit.AsOf == nil || !bal.AsOf.Time().Equal(profit.AsOf.Time()) {
		return runwayEstimate{}, false
	}
	var run []reports.ProfitMonth
	for i := len(profit.Months) - 1; i >= 0 && len(run) < runwayMonths; i-- {
		m := profit.Months[i]
		if m.Partial {
			continue
		}
		if m.ProfitKopecks == nil || m.ExpenseKopecks == nil {
			break
		}
		if len(run) > 0 && !isNextMonthKey(m.Key, run[len(run)-1].Key) {
			break
		}
		run = append(run, m)
	}
	if len(run) < runwayMonths {
		return runwayEstimate{}, false
	}
	var expense int64
	totalDays := 0
	for _, m := range run {
		start, err := time.Parse("2006-01", m.Key)
		if err != nil {
			return runwayEstimate{}, false
		}
		totalDays += int(start.AddDate(0, 1, 0).Sub(start) / (24 * time.Hour))
		expense += *m.ExpenseKopecks
	}
	if expense <= 0 {
		return runwayEstimate{}, false
	}
	est := runwayEstimate{daily: expense / int64(totalDays)}
	if bal.BalanceKopecks > 0 {
		est.days = int(bal.BalanceKopecks * int64(totalDays) / expense)
	}
	return est, true
}

// isNextMonthKey: месяц next идёт сразу за месяцем prev.
func isNextMonthKey(prev, next string) bool {
	p, err1 := time.Parse("2006-01", prev)
	n, err2 := time.Parse("2006-01", next)
	return err1 == nil && err2 == nil && p.AddDate(0, 1, 0).Equal(n)
}

func (a *Assembler) runway(ctx context.Context, b *builder, clientID uuid.UUID) (Answer, error) {
	bal, err := a.Reports.Balance(ctx, clientID)
	if err != nil {
		return Answer{}, err
	}
	if bal.AsOf == nil {
		return noData(noDataText), nil
	}
	prof, err := a.Reports.Profit(ctx, clientID, PeriodThisMonth)
	if err != nil && !errors.Is(err, reports.ErrInvalidPeriod) {
		return Answer{}, err
	}
	pay, err := a.Reports.Payables(ctx, clientID)
	if err != nil {
		return Answer{}, err
	}
	rec, err := a.Reports.Receivables(ctx, clientID)
	if err != nil {
		return Answer{}, err
	}
	dl, err := a.Reports.Deadlines(ctx, clientID)
	if err != nil {
		return Answer{}, err
	}

	ans := Answer{Status: AnswerOK, AsOf: dayOf(bal.AsOf)}
	est, ok := estimateRunway(bal, prof)
	switch {
	case !ok:
		ans.Notes = append(ans.Notes, "Не хватает истории: нужны три завершённых месяца подряд с известными расходами.")
	case bal.BalanceKopecks <= 0:
		ans.Message = "Денег на счетах нет: остаток нулевой или отрицательный."
	default:
		ans.Headline = &Headline{Label: "Денег хватит примерно на", Value: b.days(est.days)}
		ans.Notes = append(ans.Notes,
			"Остаток "+b.rub(bal.BalanceKopecks)+", средние расходы за три последних месяца "+b.rub(est.daily)+" в день.",
			"Поступления не учитываются, выплаты собственнику и налоги в расходы не входят.")
	}

	if res := insights.CashGap(bal, pay, dl, rec); res.Evaluated {
		if len(res.Flags) > 0 {
			f := res.Flags[0]
			facts, _ := f.Facts.(insights.CashGapFacts)
			if f.Tier == insights.TierWithReceivables {
				ans.Notes = append(ans.Notes, "По известным платежам и ожидаемым поступлениям на "+b.lit("30")+" дней остаток уйдёт в минус "+b.date(facts.FirstGapDate.Time())+", минимум: "+b.rub(facts.MinBalanceKopecks)+".")
			} else {
				ans.Notes = append(ans.Notes, "Если долги не вернут, по известным платежам на "+b.lit("30")+" дней остаток уйдёт в минус "+b.date(facts.FirstGapDate.Time())+", минимум: "+b.rub(facts.MinBalanceKopecks)+".")
			}
		} else {
			ans.Notes = append(ans.Notes, "По известным платежам на "+b.lit("30")+" дней кассового разрыва нет; регулярные расходы и продажи в эту проверку не входят.")
		}
	}
	return ans, nil
}

func (a *Assembler) overview(ctx context.Context, b *builder, clientID uuid.UUID) (Answer, error) {
	ev, err := insights.Evaluate(ctx, a.Reports, clientID)
	if err != nil {
		return Answer{}, err
	}
	if ev.AsOf == nil {
		return noData(noDataText), nil
	}
	// Карточка «Обзора» собирается существующим кодом по типизированным фактам правил, без модели (Narrator без формулировщика).
	// Её числа в нашей проверке не пересчитываются: они регистрируются как факты как есть.
	card := insights.NewNarrator(nil).Card(ctx, ev)
	ans := Answer{Status: AnswerOK, AsOf: dayOf(ev.AsOf), Message: b.reg(card.Main)}
	for _, n := range card.Notes {
		ans.Notes = append(ans.Notes, b.reg(n))
	}
	for _, o := range card.Others {
		ans.Notes = append(ans.Notes, b.reg(o))
	}
	return ans, nil
}
