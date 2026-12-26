package models

import (
	"time"

	"github.com/google/uuid"
)

// BalanceSnapshot — остаток денег клиента на конкретную дату. Одна запись
// в день на клиента (синк раз в сутки). "Остаток на сегодня" = последняя
// запись по Date; график за 30 дней = последние 30 записей.
type BalanceSnapshot struct {
	BaseModel
	ClientID       uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_balance_client_date" json:"client_id"`
	Client         Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Date           time.Time `gorm:"type:date;not null;uniqueIndex:idx_balance_client_date" json:"date"`
	BalanceKopecks int64     `gorm:"not null" json:"balance_kopecks"`
	// Account flows cross the boundary of accounts 51+57. Nil denotes legacy data.
	AccountReceiptsKopecks *int64 `json:"-"`
	AccountPaymentsKopecks *int64 `json:"-"`
	CashBalanceKopecks     *int64 `json:"-"`
	// AccountBalanceKopecks и TransitBalanceKopecks — состав остатка 51+57: расчётный счёт и деньги в пути (счёт 57). Оба nil — состава нет
	// (строки, загруженные до появления состава). Загрузчик 1С пишет оба всегда. Когда оба заданы, их сумма равна BalanceKopecks.
	AccountBalanceKopecks *int64 `json:"-"`
	TransitBalanceKopecks *int64 `json:"-"`
}
