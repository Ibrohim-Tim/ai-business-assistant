package models

import "time"

type Client struct {
	BaseModel
	Name     string `gorm:"type:varchar(255);not null;uniqueIndex" json:"name"`
	Industry string `gorm:"type:varchar(255)" json:"industry,omitempty"`
	// PaidUntil — подписка оплачена по эту дату включительно (календарная дата, колонка date); пусто — подписка не
	// оформлялась. Статус считает пакет subscription по дате в Москве. Выставляет саппорт командой cmd/subscription.
	PaidUntil *time.Time `gorm:"type:date" json:"paid_until,omitempty"`
}
