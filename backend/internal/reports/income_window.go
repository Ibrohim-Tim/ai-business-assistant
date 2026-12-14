package reports

import (
	"context"

	"github.com/google/uuid"
)

// IncomeWindowReport — поступления за [Days] дней, заканчивающихся датой данных (as_of), включая её. Окно считается от as_of, а не
// от сегодняшней даты: данные могут быть старыми. Нужен плитке «поступило за 7 дней» (GET /v1/assistant/highlights); отдельного
// суточного ряда доходов в отчётах нет.
type IncomeWindowReport struct {
	AsOf *Date
	// From — первый день окна (as_of − (Days − 1)); nil, пока as_of неизвестен.
	From          *Date
	Days          int
	IncomeKopecks int64
	// Complete — окно целиком не раньше первого дня данных (первого снимка остатка): иначе сумма могла бы быть неполной, и плитка
	// её не показывает. false и при неизвестном as_of.
	Complete bool
}

// IncomeWindow считает поступления за days дней, заканчивающихся as_of клиента. Весь отчёт (as_of, первый день данных, сумма)
// считается в одной read-only транзакции REPEATABLE READ, клиент только из токена. Пока as_of неизвестен, всё пусто.
func (s *Service) IncomeWindow(ctx context.Context, clientID uuid.UUID, days int) (IncomeWindowReport, error) {
	if days < 1 {
		return IncomeWindowReport{}, ErrInvalidPeriod
	}
	return readSnapshot(ctx, s, func(tx *Service) (IncomeWindowReport, error) {
		return tx.incomeWindow(ctx, clientID, days)
	})
}

func (s *Service) incomeWindow(ctx context.Context, clientID uuid.UUID, days int) (IncomeWindowReport, error) {
	report := IncomeWindowReport{Days: days}
	asOf, hasAsOf, err := s.AsOf(ctx, clientID)
	if err != nil || !hasAsOf {
		return report, err
	}
	dataFrom, hasDataFrom, err := s.DataFrom(ctx, clientID)
	if err != nil {
		return IncomeWindowReport{}, err
	}
	from := asOf.AddDate(0, 0, -(days - 1))

	var sum int64
	err = s.DB.WithContext(ctx).Raw(
		`SELECT CAST(COALESCE(SUM(amount_kopecks), 0) AS bigint) FROM `+incomeTable(ctx)+` WHERE client_id = ? AND date >= ? AND date <= ?`,
		clientID, from, asOf,
	).Scan(&sum).Error
	if err != nil {
		return IncomeWindowReport{}, err
	}
	report.AsOf = datePtr(asOf)
	report.From = datePtr(from)
	report.IncomeKopecks = sum
	report.Complete = hasDataFrom && !from.Before(dataFrom)
	return report, nil
}
