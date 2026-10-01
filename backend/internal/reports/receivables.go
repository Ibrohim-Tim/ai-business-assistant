package reports

import (
	"context"
	"sort"

	"github.com/google/uuid"

	"assistant-backend/internal/models"
)

// Корзины просрочки дебиторки.
const (
	BucketCurrent       = "current"         // срок ещё не прошёл (в том числе сам день срока)
	BucketOverdue1to30  = "overdue_1_30"    //
	BucketOverdue31to60 = "overdue_31_60"   //
	BucketOverdue60Plus = "overdue_60_plus" //
	BucketNoDueDate     = "no_due_date"     // срок не указан — просрочку посчитать нельзя
	BucketUnknown       = "unknown"         // as_of неизвестен (нет снимков остатка)
)

type ReceivableItem struct {
	Counterparty  string `json:"counterparty"`
	AmountKopecks int64  `json:"amount_kopecks"`
	DueDate       *Date  `json:"due_date"`
	// DaysOverdue — 0, пока срок не прошёл; nil, если срока нет или as_of
	// неизвестен.
	DaysOverdue *int   `json:"days_overdue"`
	Bucket      string `json:"bucket"`
}

// ReceivablesReport — дебиторская задолженность на as_of. Поля просрочки —
// nil, пока as_of неизвестен (нет ни одного снимка остатка): «неизвестно» не
// должно выглядеть как «не просрочено».
type ReceivablesReport struct {
	AsOf         *Date `json:"as_of"`
	TotalKopecks int64 `json:"total_kopecks"`
	// Просрочено: дней > 0 / > 30 / > 60. Долги без срока не входят.
	OverdueKopecks   *int64 `json:"overdue_kopecks"`
	Overdue30Kopecks *int64 `json:"overdue_30_kopecks"`
	Overdue60Kopecks *int64 `json:"overdue_60_kopecks"`
	// RiskShareBps — доля долга, просроченного более 30 дней, в общей сумме,
	// в базисных пунктах (4583 = 45,83%). 0 при нулевой дебиторке.
	RiskShareBps *int             `json:"risk_share_bps"`
	Items        []ReceivableItem `json:"items"`
}

// Receivables считает отчёт «дебиторка». Просрочка — DaysBetween(срок, as_of):
// в день срока долг ещё не просрочен. Строки отсортированы: сначала по
// просрочке (убывание), затем без просрочки и без дат — по сумме (убывание),
// имя контрагента — для стабильного порядка.
func (s *Service) Receivables(ctx context.Context, clientID uuid.UUID) (ReceivablesReport, error) {
	report := ReceivablesReport{Items: []ReceivableItem{}}

	asOf, hasAsOf, err := s.AsOf(ctx, clientID)
	if err != nil {
		return ReceivablesReport{}, err
	}

	var rows []models.Receivable
	if err := s.DB.WithContext(ctx).Where("client_id = ?", clientID).Find(&rows).Error; err != nil {
		return ReceivablesReport{}, err
	}

	var total, overdue, overdue30, overdue60 int64
	for _, r := range rows {
		total += r.AmountKopecks
		item := ReceivableItem{Counterparty: r.CounterpartyName, AmountKopecks: r.AmountKopecks}
		if r.DueDate != nil {
			item.DueDate = datePtr(*r.DueDate)
		}

		switch {
		case r.DueDate == nil:
			item.Bucket = BucketNoDueDate
		case !hasAsOf:
			item.Bucket = BucketUnknown
		default:
			days := max(DaysBetween(*r.DueDate, asOf), 0)
			item.DaysOverdue = &days
			item.Bucket = overdueBucket(days)
			if days > 0 {
				overdue += r.AmountKopecks
			}
			if days > 30 {
				overdue30 += r.AmountKopecks
			}
			if days > 60 {
				overdue60 += r.AmountKopecks
			}
		}
		report.Items = append(report.Items, item)
	}
	sortReceivables(report.Items)

	report.TotalKopecks = total
	if hasAsOf {
		report.AsOf = datePtr(asOf)
		report.OverdueKopecks = &overdue
		report.Overdue30Kopecks = &overdue30
		report.Overdue60Kopecks = &overdue60
		risk := shareBps(overdue30, total)
		report.RiskShareBps = &risk
	}
	return report, nil
}

func overdueBucket(days int) string {
	switch {
	case days <= 0:
		return BucketCurrent
	case days <= 30:
		return BucketOverdue1to30
	case days <= 60:
		return BucketOverdue31to60
	default:
		return BucketOverdue60Plus
	}
}

func sortReceivables(items []ReceivableItem) {
	days := func(i ReceivableItem) int {
		if i.DaysOverdue == nil {
			return -1 // без срока / неизвестно — после всех со сроком
		}
		return *i.DaysOverdue
	}
	sort.SliceStable(items, func(a, b int) bool {
		if da, db := days(items[a]), days(items[b]); da != db {
			return da > db
		}
		if items[a].AmountKopecks != items[b].AmountKopecks {
			return items[a].AmountKopecks > items[b].AmountKopecks
		}
		return items[a].Counterparty < items[b].Counterparty
	})
}

// shareBps — доля part в total в базисных пунктах (целочисленно, половины
// округляются вверх). При total == 0 — 0.
func shareBps(part, total int64) int {
	if total == 0 {
		return 0
	}
	return int((part*10_000 + total/2) / total)
}
