package models

import (
	"time"

	"github.com/google/uuid"
)

// Deadline — срок сдачи отчётности/уплаты налога. AmountKopecks nullable —
// сумма может быть неизвестна заранее.
type Deadline struct {
	BaseModel
	ClientID      uuid.UUID `gorm:"type:uuid;not null;index:idx_deadline_client_date,priority:1" json:"client_id"`
	Client        Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Title         string    `gorm:"type:varchar(255);not null" json:"title"`
	DueDate       time.Time `gorm:"type:date;not null;index:idx_deadline_client_date,priority:2" json:"due_date"`
	AmountKopecks *int64    `json:"amount_kopecks,omitempty"`
	Estimated     bool      `gorm:"not null;default:false" json:"-"`
}
