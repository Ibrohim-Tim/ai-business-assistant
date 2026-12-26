package models

import "github.com/google/uuid"

// Виды бизнеса клиента. Профиль задаёт только наша сторона (посев и команда cmd/clientprofile), пользователь в приложении его не меняет.
const (
	BusinessRetail      = "retail"      // розница (один магазин или сеть)
	BusinessWholesale   = "wholesale"   // опт и дистрибуция
	BusinessServices    = "services"    // услуги, в том числе транспорт: товара и магазинов нет
	BusinessCatering    = "catering"    // общепит и производство
	BusinessMarketplace = "marketplace" // онлайн и маркетплейсы
	BusinessMixed       = "mixed"       // смешанный
)

// BusinessKinds — допустимые виды бизнеса в порядке показа.
var BusinessKinds = []string{BusinessRetail, BusinessWholesale, BusinessServices, BusinessCatering, BusinessMarketplace, BusinessMixed}

// Методы учёта: как ведутся доходы и расходы в данных клиента. Приложение сейчас считает всё кассовым методом (docs/design/core-coverage.md).
const (
	AccountingCash    = "cash"    // по оплате
	AccountingAccrual = "accrual" // по начислению
)

// AccountingMethods — допустимые методы учёта.
var AccountingMethods = []string{AccountingCash, AccountingAccrual}

// Остальные налоговые режимы (поддерживается только TaxRegimeUSNIncomeExpense; режим хранится в TaxProfile, один источник).
const (
	TaxRegimeUSNIncome = "usn_income" // УСН «доходы»
	TaxRegimeOSNO      = "osno"       // общая система
	TaxRegimePatent    = "patent"     // патент
	TaxRegimeNPD       = "npd"        // налог на профессиональный доход
)

// TaxRegimes — известные режимы в порядке показа.
var TaxRegimes = []string{TaxRegimeUSNIncomeExpense, TaxRegimeUSNIncome, TaxRegimeOSNO, TaxRegimePatent, TaxRegimeNPD}

// ClientProfile — профиль клиента на нашей стороне: вид бизнеса, плательщик НДС, метод учёта. Пустое значение означает «не задано»
// (VATPayer nil — неизвестно). Налоговый режим хранится в TaxProfile и в приложение уходит из обоих вместе. Нет строки — клиент ведёт
// себя как раньше (всё применимо).
type ClientProfile struct {
	BaseModel
	ClientID         uuid.UUID `gorm:"type:uuid;not null;uniqueIndex" json:"client_id"`
	Client           Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	BusinessKind     string    `gorm:"type:varchar(16);not null;default:''" json:"business_kind"`
	VATPayer         *bool     `json:"vat_payer"`
	AccountingMethod string    `gorm:"type:varchar(16);not null;default:''" json:"accounting_method"`
	// HasStaff — у бизнеса есть штат (отметка нашей стороны): nil — не задано, true — штат есть, false — отметки «есть» нет. Один из трёх признаков,
	// по которым в приложении появляется раздел «Сотрудники» (остальные: данные по сотрудникам и зарплата в учёте).
	HasStaff *bool `json:"has_staff"`
}
