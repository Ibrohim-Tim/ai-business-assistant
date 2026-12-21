package models

import (
	"time"

	"github.com/google/uuid"
)

// Режимы налогообложения.
const (
	TaxRegimeUSNIncomeExpense = "usn_income_expense" // УСН «доходы минус расходы»
)

// Ставки по умолчанию в базисных пунктах: 5% от базы и минимальный налог 1% от доходов.
const (
	DefaultTaxRateBps = 500
	DefaultMinTaxBps  = 100
)

// TaxProfile — налоговый профиль клиента; нет строки — блок «Налоги» не показывается. Профиль пишет загрузчик пилота (`ON CONFLICT DO
// NOTHING`, позднее изменённое не затирается); менять его через API нельзя.
type TaxProfile struct {
	BaseModel
	ClientID  uuid.UUID `gorm:"type:uuid;not null;uniqueIndex" json:"client_id"`
	Client    Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Regime    string    `gorm:"type:varchar(32);not null" json:"regime"`
	RateBps   int       `gorm:"not null" json:"rate_bps"`
	MinTaxBps int       `gorm:"not null" json:"min_tax_bps"`
}

// TaxProfilePeriod — изменение налоговых условий клиента «с даты»: режим, ставки и статус плательщика НДС с ValidFrom (включительно) до
// начала следующего периода. Строка налогового профиля (TaxProfile) остаётся условиями «с начала учёта» и по-прежнему единственное, что
// пишет загрузчик; периоды задаёт только наша сторона (cmd/clientprofile), в приложении их менять нельзя. Для начального периода статус
// плательщика НДС лежит в профиле клиента (ClientProfile.VATPayer), для периодов со ValidFrom он в своей строке: VATPayer nil — неизвестно.
type TaxProfilePeriod struct {
	BaseModel
	ClientID  uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_tax_period_client_from" json:"client_id"`
	Client    Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	ValidFrom time.Time `gorm:"type:date;not null;uniqueIndex:idx_tax_period_client_from" json:"valid_from"`
	Regime    string    `gorm:"type:varchar(32);not null" json:"regime"`
	RateBps   int       `gorm:"not null" json:"rate_bps"`
	MinTaxBps int       `gorm:"not null" json:"min_tax_bps"`
	VATPayer  *bool     `json:"vat_payer"`
}
