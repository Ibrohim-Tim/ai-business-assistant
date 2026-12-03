package models

import (
	"time"

	"github.com/google/uuid"
)

// Receivable — дебиторская задолженность (кто должен клиенту). Дни просрочки
// не хранятся полем — считаются на этапе отчёта как today - DueDate.
type Receivable struct {
	BaseModel
	ClientID         uuid.UUID  `gorm:"type:uuid;not null;index" json:"client_id"`
	Client           Client     `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	CounterpartyName string     `gorm:"type:varchar(255);not null" json:"counterparty_name"`
	AmountKopecks    int64      `gorm:"not null" json:"amount_kopecks"`
	DueDate          *time.Time `gorm:"type:date;index" json:"due_date,omitempty"`
	// DocumentDate — дата документа (остаток после зачёта оплат по FIFO), от неё считается возраст долга; пусто у данных без дат документов
	// (демо). TermAssumed — срок оплаты не из договора: DueDate = DocumentDate + срок контрагента или клиента и пересчитывается при смене
	// срока (internal/debts). Ложь — срок известен, DueDate не меняется.
	DocumentDate *time.Time `gorm:"type:date" json:"document_date,omitempty"`
	TermAssumed  bool       `gorm:"not null;default:false" json:"term_assumed"`
}
