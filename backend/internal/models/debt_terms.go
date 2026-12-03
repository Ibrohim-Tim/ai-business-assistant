package models

import (
	"time"

	"github.com/google/uuid"
)

// Стороны долга.
const (
	DebtSideCustomer = "customer" // дебиторка: мне должны
	DebtSideSupplier = "supplier" // кредиторка: я должен
)

// DebtTerm — срок оплаты для одного контрагента: переопределяет срок клиента по умолчанию. Отдельная таблица: загрузка данных её не трогает,
// ключ — имя контрагента (псевдоним), стабильное между загрузками.
type DebtTerm struct {
	BaseModel
	ClientID     uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_debt_term,priority:1" json:"client_id"`
	Client       Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Side         string    `gorm:"type:varchar(16);not null;uniqueIndex:idx_debt_term,priority:2" json:"side"`
	Counterparty string    `gorm:"type:varchar(255);not null;uniqueIndex:idx_debt_term,priority:3" json:"counterparty"`
	Days         int       `gorm:"not null" json:"days"`
}

// DebtHistory — остаток долга контрагента на конец месяца (Month — первое число месяца); пишет загрузчик, динамика карточки контрагента.
type DebtHistory struct {
	BaseModel
	ClientID      uuid.UUID `gorm:"type:uuid;not null;index:idx_debt_history,priority:1" json:"client_id"`
	Client        Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Side          string    `gorm:"type:varchar(16);not null;index:idx_debt_history,priority:2" json:"side"`
	Counterparty  string    `gorm:"type:varchar(255);not null;index:idx_debt_history,priority:3" json:"counterparty"`
	Month         time.Time `gorm:"type:date;not null" json:"month"`
	AmountKopecks int64     `gorm:"not null" json:"amount_kopecks"`
}
