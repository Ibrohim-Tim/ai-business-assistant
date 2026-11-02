package models

import (
	"time"

	"github.com/google/uuid"
)

// ActiveTokenSQL — условие «токен активен» для WHERE по таблице auth_tokens: не отозван и срок строго в
// будущем (по часам базы). Единое определение для RequireAuth, лимита активных токенов при обмене кода
// и команд саппорта.
const ActiveTokenSQL = "revoked_at IS NULL AND expires_at > now()"

// AuthToken — bearer-токен устройства, выданный в обмен на ActivationCode. Хранится в БД (не JWT),
// чтобы поддержать отзыв (logout, команда саппорта). ClientID НЕ уникален — у клиента может быть
// несколько токенов: по устройству на каждого человека.
//
// Срок скользящий: ExpiresAt продлевается при использовании (90 дней), но не позже
// AbsoluteExpiresAt (потолок 365 дней от выдачи); это держит CHECK. Label — роль из кода активации,
// DeviceLabel — название устройства от приложения; LastUsedAt обновляется вместе с продлением,
// не чаще раза в сутки.
type AuthToken struct {
	BaseModel
	ClientID          uuid.UUID  `gorm:"type:uuid;not null;index" json:"client_id"`
	Client            Client     `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	TokenHash         string     `gorm:"type:varchar(64);not null;uniqueIndex" json:"-"`
	Label             string     `gorm:"type:varchar(64);not null;default:''" json:"label"`
	DeviceLabel       string     `gorm:"type:varchar(64);not null;default:''" json:"device_label"`
	ExpiresAt         time.Time  `gorm:"not null;index" json:"expires_at"`
	AbsoluteExpiresAt time.Time  `gorm:"not null;check:chk_auth_tokens_expiry,expires_at <= absolute_expires_at" json:"-"`
	LastUsedAt        *time.Time `json:"last_used_at,omitempty"`
	RevokedAt         *time.Time `gorm:"index" json:"-"`
}
