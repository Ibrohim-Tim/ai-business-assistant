package debts

import (
	"context"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

// Document — один открытый документ контрагента (остаток после зачёта оплат по FIFO: оплата гасит самые старые документы первыми).
type Document struct {
	DocumentDate  *reports.Date `json:"document_date"`
	AmountKopecks int64         `json:"amount_kopecks"`
	DueDate       *reports.Date `json:"due_date"`
	DaysOverdue   int           `json:"days_overdue"`
	AgeDays       *int          `json:"age_days"`
	// AgeAssumed — даты документа нет, возраст оценён по сроку.
	AgeAssumed bool `json:"age_assumed"`
}

// MonthAmount — остаток долга на конец месяца.
type MonthAmount struct {
	Month         reports.Date `json:"month"`
	AmountKopecks int64        `json:"amount_kopecks"`
}

// Card — карточка контрагента.
type Card struct {
	AsOf          *reports.Date `json:"as_of"`
	Side          string        `json:"side"`
	Counterparty  string        `json:"counterparty"`
	AmountKopecks int64         `json:"amount_kopecks"`
	DaysOverdue   int           `json:"days_overdue"`
	TermDays      *int          `json:"term_days"`
	TermSource    string        `json:"term_source"`
	// ClientTermDays — срок клиента по умолчанию (то, к чему вернётся контрагент после сброса своего срока).
	ClientTermDays int `json:"client_term_days"`
	// Documents — от старых к новым; сумма документов равна AmountKopecks. History — по месяцам от старых к новым, пусто без истории.
	Documents []Document    `json:"documents"`
	History   []MonthAmount `json:"history"`
}

// Counterparty строит карточку; gorm.ErrRecordNotFound, если контрагента среди долгов клиента нет.
func (s *Service) Counterparty(ctx context.Context, clientID uuid.UUID, side, name string) (Card, error) {
	var out Card
	err := s.snapshot(ctx, func(tx *gorm.DB) error {
		rs := &reports.Service{DB: tx}
		asOf, hasAsOf, err := rs.AsOf(ctx, clientID)
		if err != nil {
			return err
		}
		t, err := s.loadTerms(ctx, tx, clientID)
		if err != nil {
			return err
		}
		rows, err := s.loadRows(ctx, tx, clientID, side, asOf, hasAsOf, t.client[side])
		if err != nil {
			return err
		}
		days, source := t.days(side, name)
		out = Card{Side: side, Counterparty: name, TermSource: source, ClientTermDays: t.client[side], Documents: []Document{}, History: []MonthAmount{}}
		if hasAsOf {
			out.AsOf = ptrDate(asOf)
		}
		found, assumed := false, false
		for _, r := range rows {
			if r.name != name {
				continue
			}
			found = true
			out.AmountKopecks += r.amount
			if r.assumed {
				assumed = true
			}
			if r.overdue > 0 {
				out.DaysOverdue = max(out.DaysOverdue, r.overdue)
			}
			d := Document{AmountKopecks: r.amount, AgeDays: r.age, AgeAssumed: r.ageGuess, DaysOverdue: r.overdue}
			if r.doc != nil {
				d.DocumentDate = ptrDate(*r.doc)
			}
			if r.due != nil {
				d.DueDate = ptrDate(*r.due)
			}
			out.Documents = append(out.Documents, d)
		}
		if !found {
			return gorm.ErrRecordNotFound
		}
		if source == SourceClient && !assumed {
			out.TermSource = SourceContract
		} else {
			out.TermDays = &days
		}
		sortDocuments(out.Documents)
		var hist []models.DebtHistory
		if err := tx.WithContext(ctx).Where("client_id = ? AND side = ? AND counterparty = ?", clientID, side, name).Order("month").Find(&hist).Error; err != nil {
			return err
		}
		for _, h := range hist {
			out.History = append(out.History, MonthAmount{Month: reports.NewDate(h.Month), AmountKopecks: h.AmountKopecks})
		}
		return nil
	})
	return out, err
}

// sortDocuments — от старых к новым: по дате документа, без неё — по сроку; равные — по сумме по убыванию.
func sortDocuments(docs []Document) {
	key := func(d Document) (time.Time, bool) {
		switch {
		case d.DocumentDate != nil:
			return d.DocumentDate.Time(), true
		case d.DueDate != nil:
			return d.DueDate.Time(), true
		}
		return time.Time{}, false
	}
	sortStable(docs, func(a, b Document) bool {
		ta, oa := key(a)
		tb, ob := key(b)
		switch {
		case oa && !ob:
			return true
		case !oa && ob:
			return false
		case oa && ob && !ta.Equal(tb):
			return ta.Before(tb)
		}
		return a.AmountKopecks > b.AmountKopecks
	})
}
