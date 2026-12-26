package models

import (
	"time"

	"github.com/google/uuid"
)

// Выручка по сменам кассы (ОФД): docs/design/shift-revenue.md, раздел 3. Отдельные таблицы, а не строки sales_daily: у sales_daily один источник на
// магазин и день (последний записавший), а выручка по кассе живёт рядом с продажами базы и не должна их затирать. Названий касс нет нигде: только
// sha256 нормализованного названия (KeyHash), владелец называет магазин сам.

// RegisterBinding — подтверждённая владельцем связка «касса → магазин». Касса клиента принадлежит ровно одному магазину; у магазина касс может быть
// несколько. Связка создаётся при первой загрузке файла смен кассы в магазин, названный владельцем, и дальше не меняется сама: файл той же кассы в
// другой магазин загрузка отвергает.
type RegisterBinding struct {
	BaseModel
	ClientID uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:uq_register_bindings_client_key,priority:1" json:"-"`
	Client   Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	StoreID  uuid.UUID `gorm:"type:uuid;not null;index:idx_register_bindings_store" json:"-"`
	Store    Store     `gorm:"foreignKey:StoreID;constraint:OnDelete:CASCADE" json:"-"`
	KeyHash  string    `gorm:"type:varchar(64);not null;uniqueIndex:uq_register_bindings_client_key,priority:2;check:chk_register_bindings_key,length(key_hash) = 64" json:"-"`
}

// ShiftSource — один загруженный файл смен одной кассы: отпечаток, период по содержимому, счётчики. Один и тот же файл у того же магазина второй раз
// не записывается.
type ShiftSource struct {
	BaseModel
	ClientID uuid.UUID `gorm:"type:uuid;not null;index:idx_shift_sources_client" json:"-"`
	Client   Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	StoreID  uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:uq_shift_sources_store_sha,priority:1" json:"-"`
	Store    Store     `gorm:"foreignKey:StoreID;constraint:OnDelete:CASCADE" json:"-"`
	KeyHash  string    `gorm:"type:varchar(64);not null;check:chk_shift_sources_key,length(key_hash) = 64" json:"-"`
	FirstDay time.Time `gorm:"type:date;not null" json:"-"`
	LastDay  time.Time `gorm:"type:date;not null;check:chk_shift_sources_period,last_day >= first_day" json:"-"`
	SHA256   string    `gorm:"column:sha256;type:varchar(64);not null;uniqueIndex:uq_shift_sources_store_sha,priority:2;check:chk_shift_sources_sha,length(sha256) = 64" json:"-"`
	Shifts   int       `gorm:"not null;check:chk_shift_sources_shifts,shifts >= 1" json:"-"`
	Days     int       `gorm:"not null;check:chk_shift_sources_days,days >= 1" json:"-"`
	Status   string    `gorm:"type:varchar(16);not null;check:chk_shift_sources_status,status IN ('loaded','superseded')" json:"-"`
}

// ShiftDaily — выручка одной кассы за день по сменам (день смены это день её открытия): наличные, безналичные, итого, число чеков и смен. По одной строке
// на кассу и день; файл, загруженный позже, заменяет дни своего периода (решение владельца 2026-12-26: побеждает последняя загрузка). Выручка может
// быть отрицательной (возвраты больше продаж). Число чеков и смен только хранится, на экран не выводится.
type ShiftDaily struct {
	BaseModel
	ClientID     uuid.UUID   `gorm:"type:uuid;not null;index:idx_shift_daily_client_day,priority:1" json:"-"`
	Client       Client      `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	StoreID      uuid.UUID   `gorm:"type:uuid;not null;uniqueIndex:uq_shift_daily_store_key_day,priority:1" json:"-"`
	Store        Store       `gorm:"foreignKey:StoreID;constraint:OnDelete:CASCADE" json:"-"`
	KeyHash      string      `gorm:"type:varchar(64);not null;uniqueIndex:uq_shift_daily_store_key_day,priority:2;check:chk_shift_daily_key,length(key_hash) = 64" json:"-"`
	Day          time.Time   `gorm:"type:date;not null;uniqueIndex:uq_shift_daily_store_key_day,priority:3;index:idx_shift_daily_client_day,priority:2" json:"-"`
	SourceID     uuid.UUID   `gorm:"type:uuid;not null;index:idx_shift_daily_source" json:"-"`
	Source       ShiftSource `gorm:"foreignKey:SourceID;constraint:OnDelete:CASCADE" json:"-"`
	CashKopecks  int64       `gorm:"not null" json:"-"`
	CardKopecks  int64       `gorm:"not null" json:"-"`
	TotalKopecks int64       `gorm:"not null;check:chk_shift_daily_total,total_kopecks = cash_kopecks + card_kopecks" json:"-"`
	Receipts     int         `gorm:"not null;check:chk_shift_daily_receipts,receipts >= 0" json:"-"`
	Shifts       int         `gorm:"not null;check:chk_shift_daily_shifts,shifts >= 1" json:"-"`
}

// TableName задаёт имя явно: множественное число GORM для «daily» даёт «dailies».
func (ShiftDaily) TableName() string { return "shift_daily" }
