package models

import "github.com/google/uuid"

// Признак учёта категории расхода в налоговой оценке (docs/design/real-client-loader.md, раздел 6). Значение по умолчанию у новой
// категории «no»: платёж не уменьшает налог молча, а попадает в «Не учтено» с вопросом бухгалтеру.
const (
	DeductibleYes = "yes" // категория учитывается в расходах УСН «доходы минус расходы»
	DeductibleNo  = "no"  // не учитывается
	DeductibleAsk = "ask" // не учитывается, пока бухгалтер не подтвердит; в списке «К проверке у бухгалтера» есть вопрос
)

// ExpenseCategorySetting — признак учёта новой категории расходов клиента (категории из файла правил клиента). Стандартные категории
// загрузчика здесь не хранятся: их признак задаёт таблица налогового расчёта. Строки пишет загрузчик вместе с данными, по клиенту целиком.
type ExpenseCategorySetting struct {
	BaseModel
	ClientID   uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:uq_expense_category_setting,priority:1" json:"-"`
	Client     Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Category   string    `gorm:"type:varchar(64);not null;uniqueIndex:uq_expense_category_setting,priority:2" json:"-"`
	Deductible string    `gorm:"type:varchar(8);not null;check:chk_expense_category_setting_deductible,deductible IN ('yes','no','ask')" json:"-"`
}
