package reports

import (
	"context"
	"sort"

	"github.com/google/uuid"

	"assistant-backend/internal/models"
)

type DeadlineItem struct {
	Title string `json:"title"`
	// DueDate — срок сдачи отчётности или уплаты налога.
	DueDate Date `json:"due_date"`
	// AmountKopecks — nil, если сумма заранее неизвестна.
	AmountKopecks *int64 `json:"amount_kopecks"`
	Estimated     bool   `json:"-"`
	// DaysUntilDue — дней до срока (0 — срок сегодня); nil, пока as_of
	// неизвестен.
	DaysUntilDue *int `json:"days_until_due"`
	// IsNearest — срок с самой ранней датой; если в этот день несколько
	// сроков, отмечены все. Выбирает код, а не клиент.
	IsNearest bool `json:"is_nearest"`
}

// DeadlinesReport — ближайшие сроки отчётности и налогов на as_of.
type DeadlinesReport struct {
	AsOf  *Date          `json:"as_of"`
	Items []DeadlineItem `json:"items"`
}

// Deadlines возвращает сроки с due_date >= as_of по хронологии. Прошедшие
// не показываются: в модели нет статуса «выполнен», и прошедший срок нельзя
// отличить от сданного. Пока as_of неизвестен (нет снимков остатка), прошлое
// от будущего не отделить — отдаются все сроки по хронологии без days_until_due
// и без is_nearest: «неизвестно» не должно выглядеть как «известно».
//
// Порядок: по сроку по возрастанию; в один день — сначала известная сумма по
// убыванию, неизвестная в конце, затем заголовок.
func (s *Service) Deadlines(ctx context.Context, clientID uuid.UUID) (DeadlinesReport, error) {
	report := DeadlinesReport{Items: []DeadlineItem{}}

	asOf, hasAsOf, err := s.AsOf(ctx, clientID)
	if err != nil {
		return DeadlinesReport{}, err
	}

	query := s.DB.WithContext(ctx).Where("client_id = ?", clientID)
	if hasAsOf {
		query = query.Where("due_date >= ?", asOf)
	}
	var rows []models.Deadline
	if err := query.Find(&rows).Error; err != nil {
		return DeadlinesReport{}, err
	}

	for _, r := range rows {
		item := DeadlineItem{
			Title:         r.Title,
			DueDate:       newDate(r.DueDate),
			AmountKopecks: r.AmountKopecks,
			Estimated:     r.Estimated,
		}
		if hasAsOf {
			days := DaysBetween(asOf, r.DueDate)
			item.DaysUntilDue = &days
		}
		report.Items = append(report.Items, item)
	}
	sortDeadlines(report.Items)

	if hasAsOf {
		report.AsOf = datePtr(asOf)
		if len(report.Items) > 0 {
			nearest := report.Items[0].DueDate.Time()
			for i := range report.Items {
				report.Items[i].IsNearest = report.Items[i].DueDate.Time().Equal(nearest)
			}
		}
	}
	return report, nil
}

func sortDeadlines(items []DeadlineItem) {
	sort.SliceStable(items, func(a, b int) bool {
		if da, db := items[a].DueDate.Time(), items[b].DueDate.Time(); !da.Equal(db) {
			return da.Before(db)
		}
		aa, ab := items[a].AmountKopecks, items[b].AmountKopecks
		switch {
		case aa != nil && ab == nil:
			return true
		case aa == nil && ab != nil:
			return false
		case aa != nil && ab != nil && *aa != *ab:
			return *aa > *ab
		}
		return items[a].Title < items[b].Title
	})
}
