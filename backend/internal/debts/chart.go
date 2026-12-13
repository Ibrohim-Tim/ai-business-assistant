package debts

import (
	"context"

	"github.com/google/uuid"

	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

// AgingChart — карточка «Кто должен» на «Графиках»: те же корзины возраста счетов и те же суммы, что на экране «Долги» покупателей
// (одно место подсчёта, поэтому цифры карточки и экрана не расходятся). Переплаты покупателей в корзины не входят, как и на экране.
func (s *Service) AgingChart(ctx context.Context, clientID uuid.UUID) (reports.AgingChart, error) {
	ov, err := s.Overview(ctx, clientID, Params{Side: models.DebtSideCustomer, Limit: 1})
	if err != nil {
		return reports.AgingChart{}, err
	}
	buckets := make([]reports.AgingBucket, 0, len(BucketKeys))
	for _, key := range BucketKeys {
		b := reports.AgingBucket{Key: key}
		for _, got := range ov.Buckets {
			if got.Key == key {
				b.AmountKopecks, b.Count = got.AmountKopecks, got.Count
			}
		}
		buckets = append(buckets, b)
	}
	var overdue *int64
	if ov.AsOf != nil {
		overdue = &ov.OverdueKopecks
	}
	return reports.AgingChartByAge(ov.AsOf, ov.TotalKopecks, overdue, buckets), nil
}
