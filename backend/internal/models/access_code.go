package models

import (
	"time"

	"github.com/google/uuid"
)

// AccessCode — постоянный секрет клиента, выдаётся вручную при онбординге.
// Один активный (RevokedAt == nil) код на клиента: uniqueIndex частичный,
// иначе нельзя переиздать код после отзыва без конфликта уникальности.
type AccessCode struct {
	BaseModel
	ClientID  uuid.UUID  `gorm:"type:uuid;not null;uniqueIndex:idx_access_code_active_client,where:revoked_at IS NULL" json:"client_id"`
	Client    Client     `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	CodeHash  string     `gorm:"type:varchar(64);not null;uniqueIndex" json:"-"`
	Label     string     `gorm:"type:varchar(255)" json:"label,omitempty"`
	RevokedAt *time.Time `gorm:"index" json:"-"`
}
