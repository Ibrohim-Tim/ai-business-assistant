package models

import (
	"time"

	"github.com/google/uuid"
)

// Income — доход клиента. Вместе с Expense используется для расчёта прибыли
// за период (income - expense) на этапе отчётов.
type Income struct {
	BaseModel
	ClientID      uuid.UUID `gorm:"type:uuid;not null;index:idx_income_client_date,priority:1" json:"client_id"`
	Client        Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Category      string    `gorm:"type:varchar(255)" json:"category,omitempty"`
	AmountKopecks int64     `gorm:"not null" json:"amount_kopecks"`
	// VATKopecks — часть AmountKopecks, которая является НДС (по проводкам исходящего НДС продажи); ноль, если НДС в данных нет.
	// Расчёт УСН убирает её из дохода плательщика НДС; остальные отчёты показывают выручку как есть.
	VATKopecks  int64     `gorm:"not null;default:0" json:"vat_kopecks,omitempty"`
	Date        time.Time `gorm:"type:date;not null;index:idx_income_client_date,priority:2" json:"date"`
	Description string    `gorm:"type:varchar(500)" json:"description,omitempty"`
}
