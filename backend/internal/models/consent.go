package models

import (
	"time"

	"github.com/google/uuid"
)

// Виды согласий клиента.
const ConsentCloudLLM = "cloud_llm"

// ClientConsent — согласие клиента на отправку данных в облако модели («Свободные вопросы (облако)»). Хранится на сервере, чтобы действовало
// для всех устройств компании и отзывалось одним действием. Одна строка на клиента и вид; TextVersion — версия показанного текста согласия.
type ClientConsent struct {
	BaseModel
	ClientID    uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_consent_client_kind,priority:1" json:"client_id"`
	Client      Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Kind        string    `gorm:"type:varchar(32);not null;uniqueIndex:idx_consent_client_kind,priority:2" json:"kind"`
	Given       bool      `gorm:"not null" json:"given"`
	TextVersion string    `gorm:"type:varchar(64);not null" json:"text_version"`
	ChangedAt   time.Time `gorm:"not null" json:"changed_at"`
}
