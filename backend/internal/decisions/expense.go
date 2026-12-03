// Package decisions записывает решения пользователя: категория платежа расхода (docs/design/expenses.md) и статус находки контроля учёта.
// Решения лежат в отдельных таблицах и импорт данных их не трогает. Клиент всегда из токена вызывающего.
package decisions

import (
	"context"
	"errors"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"assistant-backend/internal/control"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

// Ошибки записи решений.
var (
	// ErrNotFound — платёж или находка не найдены у этого клиента.
	ErrNotFound = errors.New("decisions: не найдено")
	// ErrInvalidCategory — категории нет среди категорий клиента.
	ErrInvalidCategory = errors.New("decisions: неизвестная категория")
)

// Service пишет решения пользователя. Control — те же настройки находок, что у сервиса находок (по ним определяется набор ключей).
type Service struct {
	DB      *gorm.DB
	Control control.Config
}

// ExpenseResult — итог назначения категории.
type ExpenseResult struct {
	// Remembered — правило поставщика записано (запрошено и у платежа есть поставщик).
	Remembered bool `json:"remembered"`
}

// SetExpenseCategory назначает категорию платежу с ключом key и при remember запоминает её для поставщика платежа. Категория обязана быть
// одной из категорий клиента (reports.ExpenseCategoryChoices), платёж обязан принадлежать клиенту. Повтор с теми же значениями ничего не меняет,
// новая категория заменяет прежнее решение.
func (s *Service) SetExpenseCategory(ctx context.Context, clientID uuid.UUID, key, category string, remember bool) (ExpenseResult, error) {
	var res ExpenseResult
	if key == "" {
		return res, ErrNotFound
	}
	err := s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var found []models.Expense
		if err := tx.Where("client_id = ? AND external_key = ?", clientID, key).Limit(1).Find(&found).Error; err != nil {
			return err
		}
		if len(found) == 0 {
			return ErrNotFound
		}
		choices, err := (&reports.Service{DB: tx}).ExpenseCategoryChoices(ctx, clientID)
		if err != nil {
			return err
		}
		if !contains(choices, category) {
			return ErrInvalidCategory
		}
		fix := models.ExpenseFix{ClientID: clientID, ExternalKey: key, Category: category}
		if err := tx.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "client_id"}, {Name: "external_key"}},
			DoUpdates: clause.AssignmentColumns([]string{"category", "updated_at"}),
		}).Create(&fix).Error; err != nil {
			return err
		}
		if remember && found[0].Counterparty != "" {
			rule := models.ExpenseRule{ClientID: clientID, Counterparty: found[0].Counterparty, Category: category}
			if err := tx.Clauses(clause.OnConflict{
				Columns:   []clause.Column{{Name: "client_id"}, {Name: "counterparty"}},
				DoUpdates: clause.AssignmentColumns([]string{"category", "updated_at"}),
			}).Create(&rule).Error; err != nil {
				return err
			}
			res.Remembered = true
		}
		return nil
	})
	return res, err
}

func contains(list []string, s string) bool {
	for _, v := range list {
		if v == s {
			return true
		}
	}
	return false
}
