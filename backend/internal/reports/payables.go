package reports

import (
	"context"
	"sort"

	"github.com/google/uuid"

	"assistant-backend/internal/models"
)

// Корзины кредиторки по сроку оплаты. BucketNoDueDate и BucketUnknown общие
// с дебиторкой.
const (
	PayableBucketOverdue = "overdue" // срок прошёл
	PayableBucketDue7d   = "due_7d"  // сегодня или в ближайшие 7 дней
	PayableBucketDue30d  = "due_30d" // через 8–30 дней
	PayableBucketLater   = "later"   // позже чем через 30 дней

	payablesNearDays   = 7
	payablesWindowDays = 30
)

type PayableItem struct {
	Counterparty  string `json:"counterparty"`
	AmountKopecks int64  `json:"amount_kopecks"`
	DueDate       *Date  `json:"due_date"`
	// DaysUntilDue — дней до срока оплаты: 0 — срок сегодня, отрицательное —
	// срок прошёл. nil, если срока нет или as_of неизвестен.
	DaysUntilDue *int   `json:"days_until_due"`
	Bucket       string `json:"bucket"`
	// TermAssumed — срок оплаты принят по умолчанию (в договоре не указан): дата оценочная. В ответ API не попадает.
	TermAssumed bool `json:"-"`
}

// PayablesReport — кредиторская задолженность на as_of. Суммы по срокам —
// nil, пока as_of неизвестен (нет ни одного снимка остатка). Долги без срока
// входят в total_kopecks, но не в просрочку и не в окна.
type PayablesReport struct {
	AsOf         *Date `json:"as_of"`
	TotalKopecks int64 `json:"total_kopecks"`
	// OverdueKopecks — срок прошёл (days_until_due < 0).
	OverdueKopecks *int64 `json:"overdue_kopecks"`
	// Окна накопительные и не включают просрочку: 0 ≤ days ≤ 7 и 0 ≤ days ≤ 30
	// (второе включает первое).
	DueWithin7dKopecks  *int64        `json:"due_within_7d_kopecks"`
	DueWithin30dKopecks *int64        `json:"due_within_30d_kopecks"`
	Items               []PayableItem `json:"items"`
}

// Payables считает отчёт «кредиторка». Строки идут по сроку оплаты по
// возрастанию (просроченные первыми), без срока — в конце; при равных сроках
// сумма по убыванию, затем имя контрагента.
func (s *Service) Payables(ctx context.Context, clientID uuid.UUID) (PayablesReport, error) {
	report := PayablesReport{Items: []PayableItem{}}

	asOf, hasAsOf, err := s.AsOf(ctx, clientID)
	if err != nil {
		return PayablesReport{}, err
	}

	var rows []models.Payable
	if err := s.DB.WithContext(ctx).Where("client_id = ?", clientID).Find(&rows).Error; err != nil {
		return PayablesReport{}, err
	}

	var total, overdue, within7, within30 int64
	for _, r := range rows {
		total += r.AmountKopecks
		item := PayableItem{Counterparty: r.CounterpartyName, AmountKopecks: r.AmountKopecks, TermAssumed: r.TermAssumed}
		if r.DueDate != nil {
			item.DueDate = datePtr(*r.DueDate)
		}

		switch {
		case r.DueDate == nil:
			item.Bucket = BucketNoDueDate
		case !hasAsOf:
			item.Bucket = BucketUnknown
		default:
			days := DaysBetween(asOf, *r.DueDate)
			item.DaysUntilDue = &days
			item.Bucket = payableBucket(days)
			switch {
			case days < 0:
				overdue += r.AmountKopecks
			default:
				if days <= payablesNearDays {
					within7 += r.AmountKopecks
				}
				if days <= payablesWindowDays {
					within30 += r.AmountKopecks
				}
			}
		}
		report.Items = append(report.Items, item)
	}
	sortPayables(report.Items)

	report.TotalKopecks = total
	if hasAsOf {
		report.AsOf = datePtr(asOf)
		report.OverdueKopecks = &overdue
		report.DueWithin7dKopecks = &within7
		report.DueWithin30dKopecks = &within30
	}
	return report, nil
}

func payableBucket(daysUntilDue int) string {
	switch {
	case daysUntilDue < 0:
		return PayableBucketOverdue
	case daysUntilDue <= payablesNearDays:
		return PayableBucketDue7d
	case daysUntilDue <= payablesWindowDays:
		return PayableBucketDue30d
	default:
		return PayableBucketLater
	}
}

// sortPayables сортирует по сроку оплаты, а не по дням до срока, поэтому
// порядок остаётся осмысленным и при неизвестном as_of.
func sortPayables(items []PayableItem) {
	sort.SliceStable(items, func(a, b int) bool {
		da, db := items[a].DueDate, items[b].DueDate
		switch {
		case da != nil && db == nil:
			return true
		case da == nil && db != nil:
			return false
		case da != nil && db != nil && !da.Time().Equal(db.Time()):
			return da.Time().Before(db.Time())
		}
		if items[a].AmountKopecks != items[b].AmountKopecks {
			return items[a].AmountKopecks > items[b].AmountKopecks
		}
		return items[a].Counterparty < items[b].Counterparty
	})
}
