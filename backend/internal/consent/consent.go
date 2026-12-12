// Package consent хранит и читает согласия клиента (сейчас одно: отправка данных в облако модели). Клиент всегда из токена вызывающего.
package consent

import (
	"context"
	"errors"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"assistant-backend/internal/models"
)

// CloudTextVersion — версия текста согласия на облако (docs/chat-llm.md, раздел 14). Пока текст «на проверке до договора с Яндексом», в версии
// слово draft; согласие, данное на другую версию, не считается данным (после правки текста его нужно дать заново).
const CloudTextVersion = "2026-12-12-v2-draft"

// Check разрешает облачный вызов только при подтверждённом согласии клиента.
type Check func(context.Context, uuid.UUID) (bool, error)

func (check Check) Allows(ctx context.Context, clientID uuid.UUID) bool {
	if check == nil || clientID == uuid.Nil || ctx.Err() != nil {
		return false
	}
	allowed, err := check(ctx, clientID)
	return err == nil && allowed && ctx.Err() == nil
}

// ErrVersionMismatch — клиент прислал не ту версию текста, которую сервер сейчас показывает.
var ErrVersionMismatch = errors.New("consent: версия текста не совпадает")

// Service читает и пишет согласия.
type Service struct {
	DB  *gorm.DB
	Now func() time.Time
}

// State — состояние согласия на облако для ответа клиенту.
type State struct {
	Given           bool    `json:"given"`
	TextVersion     string  `json:"text_version"`
	RequiredVersion string  `json:"required_version"`
	ChangedAt       *string `json:"changed_at"`
}

func (s *Service) now() time.Time {
	if s.Now != nil {
		return s.Now()
	}
	return time.Now()
}

// Cloud возвращает состояние согласия на облако; без записи оно «не дано».
func (s *Service) Cloud(ctx context.Context, clientID uuid.UUID) (State, error) {
	st := State{RequiredVersion: CloudTextVersion}
	var rows []models.ClientConsent
	if err := s.DB.WithContext(ctx).Where("client_id = ? AND kind = ?", clientID, models.ConsentCloudLLM).Limit(1).Find(&rows).Error; err != nil {
		return State{}, err
	}
	if len(rows) == 1 {
		at := rows[0].ChangedAt.UTC().Format(time.RFC3339)
		st.Given, st.TextVersion, st.ChangedAt = rows[0].Given && rows[0].TextVersion == CloudTextVersion, rows[0].TextVersion, &at
	}
	return st, nil
}

// Given — согласие дано на действующую версию текста. При сбое чтения облачный вызов запрещён.
func (s *Service) Given(ctx context.Context, clientID uuid.UUID) (bool, error) {
	st, err := s.Cloud(ctx, clientID)
	return st.Given, err
}

// SetCloud даёт или отзывает согласие. При даче версия текста обязана совпасть с действующей (ErrVersionMismatch); отзыв версии не требует.
func (s *Service) SetCloud(ctx context.Context, clientID uuid.UUID, given bool, version string) error {
	if given && version != CloudTextVersion {
		return ErrVersionMismatch
	}
	if !given {
		version = CloudTextVersion
	}
	row := models.ClientConsent{ClientID: clientID, Kind: models.ConsentCloudLLM, Given: given, TextVersion: version, ChangedAt: s.now()}
	return s.DB.WithContext(ctx).Clauses(clause.OnConflict{
		Columns:   []clause.Column{{Name: "client_id"}, {Name: "kind"}},
		DoUpdates: clause.AssignmentColumns([]string{"given", "text_version", "changed_at", "updated_at"}),
	}).Create(&row).Error
}
