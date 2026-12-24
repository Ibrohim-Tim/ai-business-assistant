package models

import (
	"time"

	"github.com/google/uuid"
)

// StoreMarginDay — свёртка продаж магазина за день для валовой прибыли (docs/design/profit-margin.md). Строк продаж здесь нет: строки классифицирует
// загрузка (пакет margin) и пишет суммы по классам. Выручка трёх классов (с себестоимостью, без неё и вероятные ошибки) равна выручке магазина за день.
type StoreMarginDay struct {
	BaseModel
	ClientID uuid.UUID `gorm:"type:uuid;not null;index:idx_store_margin_client_date,priority:1" json:"-"`
	Client   Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	StoreID  uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:uq_store_margin_store_date,priority:1" json:"-"`
	Store    Store     `gorm:"foreignKey:StoreID;constraint:OnDelete:CASCADE" json:"-"`
	Date     time.Time `gorm:"type:date;not null;uniqueIndex:uq_store_margin_store_date,priority:2;index:idx_store_margin_client_date,priority:2" json:"-"`

	// Lines — число строк продаж за день; остальные счётчики и суммы разложены по классам строк.
	Lines                 int    `gorm:"not null;check:chk_store_margin_lines,lines >= 0" json:"-"`
	RevenueCostedKopecks  int64  `gorm:"not null" json:"-"` // выручка строк, вошедших в маржу (обычные и «себестоимость выше цены»)
	CostKopecks           int64  `gorm:"not null" json:"-"` // их себестоимость
	RevenueNoCostKopecks  int64  `gorm:"not null" json:"-"` // выручка строк без себестоимости: в марже не участвует
	RevenueSuspectKopecks int64  `gorm:"not null" json:"-"` // выручка строк с вероятной ошибкой себестоимости: в марже не участвует
	CostSuspectKopecks    int64  `gorm:"not null" json:"-"` // их себестоимость
	LossLines             int    `gorm:"not null;check:chk_store_margin_loss_lines,loss_lines >= 0" json:"-"`
	LossKopecks           int64  `gorm:"not null" json:"-"` // на сколько себестоимость строк «выше цены» превышает их выручку
	SuspectLines          int    `gorm:"not null;check:chk_store_margin_suspect_lines,suspect_lines >= 0" json:"-"`
	NoCostLines           int    `gorm:"not null;check:chk_store_margin_no_cost_lines,no_cost_lines >= 0" json:"-"`
	Origin                string `gorm:"type:varchar(16);not null" json:"-"`

	// SourceID — файл продаж, из которого получена строка (пусто у демо). Удаление источника убирает его строки.
	SourceID *uuid.UUID  `gorm:"type:uuid;index:idx_store_margin_source" json:"-"`
	Source   *DataSource `gorm:"foreignKey:SourceID;constraint:OnDelete:CASCADE" json:"-"`
}
