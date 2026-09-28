package models

import (
	"time"

	"github.com/google/uuid"
)

// AuthToken — bearer-токен, выданный по AccessCode. Хранится в БД (не JWT),
// чтобы поддержать отзыв (logout, переиздание кода). ClientID НЕ уникален —
// один клиент может держать токены на нескольких устройствах одновременно.
type AuthToken struct {
	BaseModel
	ClientID  uuid.UUID  `gorm:"type:uuid;not null;index" json:"client_id"`
	Client    Client     `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	TokenHash string     `gorm:"type:varchar(64);not null;uniqueIndex" json:"-"`
	ExpiresAt time.Time  `gorm:"not null;index" json:"expires_at"`
	RevokedAt *time.Time `gorm:"index" json:"-"`
}
