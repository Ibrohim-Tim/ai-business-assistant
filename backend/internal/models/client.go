package models

import "time"

type Client struct {
	BaseModel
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

// Границы срока оплаты по умолчанию, дней.
const (
	MinPaymentTermDays     = 0
	MaxPaymentTermDays     = 365
	DefaultPaymentTermDays = 14
)
