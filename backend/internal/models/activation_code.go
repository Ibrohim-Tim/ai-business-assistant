package models

import (
	"time"

	"github.com/google/uuid"
)

// ActiveCodeSQL — условие «код действует» для WHERE по таблице activation_codes: не использован, не отозван и
// срок строго в будущем (по часам базы). Единое определение для погашения кода при обмене и для команд
// саппорта (список и отзыв неиспользованных кодов).
const ActiveCodeSQL = "used_at IS NULL AND revoked_at IS NULL AND expires_at > now()"

// ActivationCode — одноразовый код активации: его выдаёт саппорт на одного человека в компании
// клиента (cmd/issuecode), приложение обменивает его на токен устройства. В базе только хэш
// нормализованного кода (security.NormalizeActivationCode, security.Hash). Кодов у клиента может быть
// несколько (по одному на человека), уникален только хэш.
//
// Label — роль человека («директор», «бухгалтер»), не ФИО; токен наследует её. База не пускает пустую
// метку и метку из одних пробельных символов (CHECK); остальное проверяет NormalizeLabel. UsedAt проставляет
// обмен кода на токен, RevokedAt — отзыв неиспользованного кода саппортом.
type ActivationCode struct {
	BaseModel
	ClientID  uuid.UUID  `gorm:"type:uuid;not null;index" json:"client_id"`
	Client    Client     `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	CodeHash  string     `gorm:"type:varchar(64);not null;uniqueIndex" json:"-"`
	Label     string     `gorm:"type:varchar(64);not null;check:chk_activation_codes_label,label ~ '[^[:space:]]'" json:"label"`
	ExpiresAt time.Time  `gorm:"not null" json:"expires_at"`
	UsedAt    *time.Time `json:"-"`
	RevokedAt *time.Time `json:"-"`
}
