package models

import (
	"time"

	"github.com/google/uuid"
)

// ExpenseNeedsReview — категория платежа, который загрузчик не смог отнести к статье: такие платежи показывает экран «Требует проверки»,
// и решение пользователя (исправление платежа или правило поставщика) заменяет её при чтении.
const ExpenseNeedsReview = "Требует проверки"

// Expense — расход клиента с категорией, для отчёта "расходы по категориям".
type Expense struct {
	BaseModel
	ClientID      uuid.UUID `gorm:"type:uuid;not null;index:idx_expense_client_date,priority:1;index:idx_expense_client_extkey,priority:1" json:"client_id"`
	Client        Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Category      string    `gorm:"type:varchar(255);not null" json:"category"`
	AmountKopecks int64     `gorm:"not null" json:"amount_kopecks"`
	Date          time.Time `gorm:"type:date;not null;index:idx_expense_client_date,priority:2" json:"date"`
	Description   string    `gorm:"type:varchar(500)" json:"description,omitempty"`
	PayrollPart   string    `gorm:"type:varchar(16);not null;default:''" json:"-"`
	// Counterparty — псевдоним поставщика («Поставщик 017»); пусто у прямых платежей и у демо-данных.
	Counterparty string `gorm:"type:varchar(255)" json:"counterparty,omitempty"`
	// DocKind — вид документа без цифр и дат («Списание с расчётного счёта»); других сведений из назначения платежа не хранится.
	DocKind string `gorm:"type:varchar(120)" json:"doc_kind,omitempty"`
	// ExternalKey — стабильный ключ платежа (хэш исходных полей проводки): по нему исправления категории переживают перезагрузку импорта.
	ExternalKey string `gorm:"type:varchar(64);index:idx_expense_client_extkey,priority:2" json:"external_key,omitempty"`
}
