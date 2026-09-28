package models

import (
	"time"

	"github.com/google/uuid"
)

// Expense — расход клиента с категорией, для отчёта "расходы по категориям".
type Expense struct {
	BaseModel
	ClientID      uuid.UUID `gorm:"type:uuid;not null;index:idx_expense_client_date,priority:1" json:"client_id"`
	Client        Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Category      string    `gorm:"type:varchar(255);not null" json:"category"`
	AmountKopecks int64     `gorm:"not null" json:"amount_kopecks"`
	Date          time.Time `gorm:"type:date;not null;index:idx_expense_client_date,priority:2" json:"date"`
	Description   string    `gorm:"type:varchar(500)" json:"description,omitempty"`
}
