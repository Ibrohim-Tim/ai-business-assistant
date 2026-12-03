package decisions

import (
	"context"
	"errors"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"assistant-backend/internal/control"
	"assistant-backend/internal/models"
)

// ErrInvalidStatus — статус не из списка checked, hidden, open.
var ErrInvalidStatus = errors.New("decisions: неизвестный статус находки")

// SetFindingStatus ставит находке с ключом key статус «проверено» (checked), «скрыто» (hidden) или возвращает её в список (open: запись
// удаляется). Находка обязана существовать у клиента сейчас; повтор ничего не меняет. Ключ держится за правило, предмет и период, поэтому
// пересчёт находок и перезагрузка импорта решение не стирают.
func (s *Service) SetFindingStatus(ctx context.Context, clientID uuid.UUID, key, status string) error {
	if status != control.StatusChecked && status != control.StatusHidden && status != control.StatusOpen {
		return ErrInvalidStatus
	}
	keys, err := (&control.Service{DB: s.DB, Config: s.Control}).Keys(ctx, clientID)
	if err != nil {
		return err
	}
	if !keys[key] {
		return ErrNotFound
	}
	return s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		if status == control.StatusOpen {
			return tx.Where("client_id = ? AND key = ?", clientID, key).Delete(&models.FindingState{}).Error
		}
		row := models.FindingState{ClientID: clientID, Key: key, Status: status}
		return tx.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "client_id"}, {Name: "key"}},
			DoUpdates: clause.AssignmentColumns([]string{"status", "updated_at"}),
		}).Create(&row).Error
	})
}
