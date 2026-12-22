package models

import (
	"time"

	"github.com/google/uuid"
)

// Виды строк таблицы изъятий (docs/design/cash-withdrawals.md).
const (
	// WithdrawalCashNotBooked — прирост кассы 50 за месяц, «касса, не оформлено» (пилот). Плюс: деньги ушли из остатка 51+57 в кассу.
	WithdrawalCashNotBooked = "cash_not_booked"
	// WithdrawalOwnerPayout — выплата собственнику (настоящие клиенты, позже). Плюс: изъято.
	WithdrawalOwnerPayout = "owner_payout"
	// WithdrawalOtherMovement — прочие движения денег (займы, взносы собственника, основные средства): влияние на 50+51+57. Плюс: деньги
	// пришли. Нужна только контролю сходимости, на экранах не показывается.
	WithdrawalOtherMovement = "other_movement"
	// WithdrawalCardTransit — деньги по картам в пути: поступили на счёт 57, но продажа ещё не признана доходом (доход на дату поступления на
	// расчётный счёт). Плюс: деньги пришли. Нужна контролю сходимости и разбору движения денег, на экранах как изъятие не показывается.
	WithdrawalCardTransit = "card_transit"
)

// CashWithdrawal — месячная сумма изъятий или прочих движений денег. Не расход и не часть прибыли.
type CashWithdrawal struct {
	BaseModel
	ClientID      uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_withdrawal_client_month_kind,priority:1" json:"client_id"`
	Client        Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Month         time.Time `gorm:"type:date;not null;uniqueIndex:idx_withdrawal_client_month_kind,priority:2" json:"month"`
	Kind          string    `gorm:"type:varchar(32);not null;uniqueIndex:idx_withdrawal_client_month_kind,priority:3" json:"kind"`
	AmountKopecks int64     `gorm:"not null" json:"amount_kopecks"`
}

// Shown — строка выводится на экранах (как «Изъято из кассы»), а не только для контроля.
func (w CashWithdrawal) Shown() bool {
	return w.Kind == WithdrawalCashNotBooked || w.Kind == WithdrawalOwnerPayout
}
