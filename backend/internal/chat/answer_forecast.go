package chat

import (
	"context"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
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
	if note := b.verdictNote(p); note != "" {
		ans.Notes = append(ans.Notes, note)
	}
	return ans, nil
}

// verdictNote — предложение вердикта прогноза слово в слово; его дата и сумма записываются среди фактов ответа, поэтому проверка чисел
// пропускает ровно их. Пусто, если вердикта нет.
func (b *builder) verdictNote(p reports.ForecastReport) string {
	v := p.Verdict
	if v == nil {
		return ""
	}
	if v.Kind == "unreliable" { // forecast.VerdictUnreliable: пакет chat не импортирует forecast (guard_test)
		// В предложении «ненадёжен» нет суммы и даты прогноза, а числа (месяцы проверки, проценты промаха) посчитаны сервером в этом же предложении:
		// проверка чисел пропускает ровно их.
		return b.reg(v.Text)
	}
	b.reg(format.Rubles(v.Amount))
	if day, err := time.Parse(time.DateOnly, v.Date); err == nil {
		b.reg(format.DayMonth(day))
	}
	return v.Text
}
