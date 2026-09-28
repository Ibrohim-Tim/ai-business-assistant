package models

import (
	"time"

	"github.com/google/uuid"
)

// Payable — кредиторская задолженность (кому должен клиент). DueDate —
// срок оплаты (дедлайн), не просрочка.
type Payable struct {
	BaseModel
	ClientID         uuid.UUID  `gorm:"type:uuid;not null;index" json:"client_id"`
	Client           Client     `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	CounterpartyName string     `gorm:"type:varchar(255);not null" json:"counterparty_name"`
	AmountKopecks    int64      `gorm:"not null" json:"amount_kopecks"`
	DueDate          *time.Time `gorm:"type:date;index" json:"due_date,omitempty"`
}
