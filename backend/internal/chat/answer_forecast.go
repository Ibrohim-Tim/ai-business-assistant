package chat

import (
	"context"

	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

type forecastSource interface {
	Forecast(context.Context, uuid.UUID, int) (reports.ForecastReport, error)
}

func (a *Assembler) forecast(ctx context.Context, b *builder, id uuid.UUID, r Result) (Answer, error) {
	source, ok := a.Reports.(forecastSource)
	if !ok {
		return noData(noDataText), nil
	}
	days := r.Horizon
	if days == 0 {
		days = 30
	}
	p, err := source.Forecast(ctx, id, days)
	if err != nil {
		return Answer{}, err
	}
	ans := Answer{Status: AnswerOK, Title: "Показываю: прогноз остатка на " + b.days(days), AsOf: dayOf(p.AsOf), Disclaimer: p.Disclaimer}
	if len(p.Scenarios) == 0 {
		ans.Status, ans.Message = AnswerNoData, p.Message
		return ans, nil
	}
	if p.Scenarios[0].IncomeTotal == nil {
		ans.Notes = append(ans.Notes, "Средние поступления отсутствуют в расчёте: нет полного окна данных по счетам.")
	}
	end := func(i int) int64 {
		series := p.Scenarios[i].Series
		return series[len(series)-1].Balance
	}
	low, high := end(0), end(0)
	for i, s := range p.Scenarios {
		balance := end(i)
		low, high = min(low, balance), max(high, balance)
		if s.Key == r.Scenario {
			ans.Headline = &Headline{Label: s.Label + " сценарий", Value: b.rub(balance)}
			return ans, nil
		}
	}
	ans.Headline = &Headline{Label: "Остаток на конец горизонта", Value: "от " + b.rub(low) + " до " + b.rub(high)}
	return ans, nil
}
