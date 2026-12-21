package models

import "time"

type Client struct {
	BaseModel
	// Kind — какой это клиент: настоящий, демо или клиент пилота. По умолчанию демо (меньше всего прав): настоящим клиент становится только
	// явно, командой создания. Загрузчик настоящих клиентов пишет только real, загрузчик пилота только pilot; наружу поле не отдаётся.
	Kind     string `gorm:"type:varchar(16);not null;default:demo;check:chk_clients_kind,kind IN ('real','demo','pilot')" json:"-"`
	Name     string `gorm:"type:varchar(255);not null;uniqueIndex" json:"name"`
	Industry string `gorm:"type:varchar(255)" json:"industry,omitempty"`
	// PaidUntil — подписка оплачена по эту дату включительно (календарная дата, колонка date); пусто — подписка не
	// оформлялась. Статус считает пакет subscription по дате в Москве. Выставляет саппорт командой cmd/subscription.
	PaidUntil *time.Time `gorm:"type:date" json:"paid_until,omitempty"`
	// PaymentTermSuppliersDays и PaymentTermCustomersDays — срок оплаты по умолчанию в днях для долгов поставщикам и покупателей (настройка
	// клиента, S3); по нему backend считает просрочку там, где срок по договору неизвестен. Импорт данных их не меняет.
	PaymentTermSuppliersDays int `gorm:"not null;default:14" json:"payment_term_suppliers_days"`
	PaymentTermCustomersDays int `gorm:"not null;default:14" json:"payment_term_customers_days"`
}

// Виды клиента (Client.Kind).
const (
	ClientKindReal  = "real"
	ClientKindDemo  = "demo"
	ClientKindPilot = "pilot"
)

// ClientKinds — допустимые виды клиента.
var ClientKinds = []string{ClientKindReal, ClientKindDemo, ClientKindPilot}

// Границы срока оплаты по умолчанию, дней.
const (
	MinPaymentTermDays     = 0
	MaxPaymentTermDays     = 365
	DefaultPaymentTermDays = 14
)
