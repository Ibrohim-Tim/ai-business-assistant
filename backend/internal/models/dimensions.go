package models

import (
	"time"

	"github.com/google/uuid"
)

// Происхождение строк разбивки по магазинам (docs/pilot-synth.md): справочники выдуманы, доли настоящих сумм поделены правилами.
const (
	OriginInvented  = "invented"
	OriginAllocated = "allocated"
)

// Store — выдуманный магазин тестовой разбивки пилота. Нет строк — у клиента нет разбивки, блоки «Магазины» и «Сотрудники» не показываются.
type Store struct {
	BaseModel
	ClientID uuid.UUID  `gorm:"type:uuid;not null;uniqueIndex:idx_store_client_code,priority:1" json:"client_id"`
	Client   Client     `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Code     string     `gorm:"type:varchar(16);not null;uniqueIndex:idx_store_client_code,priority:2" json:"code"`
	Name     string     `gorm:"type:varchar(255);not null" json:"name"`
	Address  string     `gorm:"type:varchar(255);not null" json:"address"`
	AreaM2   int        `gorm:"not null" json:"area_m2"`
	OpenedOn time.Time  `gorm:"type:date;not null" json:"opened_on"`
	ClosedOn *time.Time `gorm:"type:date" json:"closed_on"`
	Origin   string     `gorm:"type:varchar(16);not null" json:"origin"`
}

// Department — отдел: по одному на магазин, склад и офис.
type Department struct {
	BaseModel
	ClientID uuid.UUID  `gorm:"type:uuid;not null;uniqueIndex:idx_department_client_code,priority:1" json:"client_id"`
	Client   Client     `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Code     string     `gorm:"type:varchar(16);not null;uniqueIndex:idx_department_client_code,priority:2" json:"code"`
	Kind     string     `gorm:"type:varchar(16);not null" json:"kind"`
	Name     string     `gorm:"type:varchar(255);not null" json:"name"`
	StoreID  *uuid.UUID `gorm:"type:uuid" json:"store_id"`
	Origin   string     `gorm:"type:varchar(16);not null" json:"origin"`
}

// Employee — выдуманный сотрудник.
type Employee struct {
	BaseModel
	ClientID     uuid.UUID  `gorm:"type:uuid;not null;index:idx_employee_client" json:"client_id"`
	Client       Client     `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Name         string     `gorm:"type:varchar(255);not null" json:"name"`
	Position     string     `gorm:"type:varchar(64);not null" json:"position"`
	DepartmentID uuid.UUID  `gorm:"type:uuid;not null" json:"department_id"`
	HiredOn      time.Time  `gorm:"type:date;not null" json:"hired_on"`
	FiredOn      *time.Time `gorm:"type:date" json:"fired_on"`
	Origin       string     `gorm:"type:varchar(16);not null" json:"origin"`
}

// IncomeAllocation — доля строки дохода магазина. Строки `incomes` загрузка заменяет, доли пересоздаются тем же шагом в той же транзакции.
type IncomeAllocation struct {
	BaseModel
	ClientID      uuid.UUID `gorm:"type:uuid;not null;index:idx_income_alloc_client_store,priority:1" json:"client_id"`
	Client        Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	IncomeID      uuid.UUID `gorm:"type:uuid;not null;index:idx_income_alloc_income" json:"income_id"`
	Income        Income    `gorm:"foreignKey:IncomeID;constraint:OnDelete:CASCADE" json:"-"`
	StoreID       uuid.UUID `gorm:"type:uuid;not null;index:idx_income_alloc_client_store,priority:2" json:"store_id"`
	AmountKopecks int64     `gorm:"not null" json:"amount_kopecks"`
	Origin        string    `gorm:"type:varchar(16);not null" json:"origin"`
}

// ExpenseAllocation — доля строки расхода: магазин (пусто у склада и офиса), отдел, сотрудник (пусто, если за долей не один человек).
type ExpenseAllocation struct {
	BaseModel
	ClientID      uuid.UUID  `gorm:"type:uuid;not null;index:idx_expense_alloc_client_store,priority:1" json:"client_id"`
	Client        Client     `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	ExpenseID     uuid.UUID  `gorm:"type:uuid;not null;index:idx_expense_alloc_expense" json:"expense_id"`
	Expense       Expense    `gorm:"foreignKey:ExpenseID;constraint:OnDelete:CASCADE" json:"-"`
	StoreID       *uuid.UUID `gorm:"type:uuid;index:idx_expense_alloc_client_store,priority:2" json:"store_id"`
	DepartmentID  uuid.UUID  `gorm:"type:uuid;not null" json:"department_id"`
	EmployeeID    *uuid.UUID `gorm:"type:uuid;index:idx_expense_alloc_employee" json:"employee_id"`
	AmountKopecks int64      `gorm:"not null" json:"amount_kopecks"`
	Origin        string     `gorm:"type:varchar(16);not null" json:"origin"`
}
