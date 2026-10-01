package reports

import (
	"context"

	"github.com/google/uuid"

	"assistant-backend/internal/models"
)

const (
	// balanceHistoryDays — длина графика остатка (ТЗ: за последние 30 дней).
	balanceHistoryDays = 30
	// balanceChangeDays — на сколько дней назад сравнивается остаток.
	balanceChangeDays = 30
)

type BalancePoint struct {
	Date           Date  `json:"date"`
	BalanceKopecks int64 `json:"balance_kopecks"`
}

// BalanceReport — остаток денег на as_of (дату последнего снимка), график за
// 30 дней и изменение к остатку 30 дней назад. Для клиента без данных
// as_of == nil, остаток 0, history пустой.
type BalanceReport struct {
	AsOf           *Date `json:"as_of"`
	BalanceKopecks int64 `json:"balance_kopecks"`
	// Change30dKopecks — остаток на as_of минус остаток ровно 30 дней назад;
	// nil, если снимка за ту дату нет.
	Change30dKopecks *int64         `json:"change_30d_kopecks"`
	History          []BalancePoint `json:"history"`
}

// Balance считает отчёт «остаток денег». Одним запросом берётся окно от
// as_of−30 дней до as_of, где as_of — последний снимок клиента: так as_of,
// график и изменение берутся из одного согласованного среза, даже если
// синхронизация запишет новый день между запросами.
func (s *Service) Balance(ctx context.Context, clientID uuid.UUID) (BalanceReport, error) {
	report := BalanceReport{History: []BalancePoint{}}

	var rows []models.BalanceSnapshot
	err := s.DB.WithContext(ctx).
		Where("client_id = ? AND date > "+
			// CAST: без него тип параметра неизвестен, и Postgres выбирает
			// date - date (integer) вместо date - integer (date).
			"(SELECT MAX(date) FROM balance_snapshots WHERE client_id = ?) - CAST(? AS integer)",
			clientID, clientID, balanceChangeDays+1).
		Order("date").
		Find(&rows).Error
	if err != nil {
		return BalanceReport{}, err
	}
	if len(rows) == 0 {
		return report, nil
	}

	last := rows[len(rows)-1]
	asOf := day(last.Date)
	report.AsOf = datePtr(asOf)
	report.BalanceKopecks = last.BalanceKopecks

	historyFrom := asOf.AddDate(0, 0, -(balanceHistoryDays - 1))
	changeDate := asOf.AddDate(0, 0, -balanceChangeDays)
	for _, r := range rows {
		d := day(r.Date)
		if !d.Before(historyFrom) {
			report.History = append(report.History, BalancePoint{Date: newDate(d), BalanceKopecks: r.BalanceKopecks})
		}
		if d.Equal(changeDate) {
			change := last.BalanceKopecks - r.BalanceKopecks
			report.Change30dKopecks = &change
		}
	}
	return report, nil
}
