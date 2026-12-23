package demoenrich

import (
	"errors"
	"fmt"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
)

// IncomeBusinessKind — вид бизнеса второго демо-клиента: «услуги» (магазинов у него нет, плашка и экраны «Магазины» скрыты).
const IncomeBusinessKind = models.BusinessServices

// IncomeReport — что сделано при посеве второго демо-клиента.
type IncomeReport struct {
	// Seeded — датасет записан сейчас (false: данные у клиента уже были, ничего не менялось).
	Seeded bool
	// TaxProfileAdded — налоговый профиль УСН «доходы» добавлен (false: уже был).
	TaxProfileAdded bool
	// ClientProfileAdded — профиль клиента добавлен (false: уже был).
	ClientProfileAdded bool
}

// SeedIncomeClient создаёт второго выдуманного демо-клиента на УСН «доходы» или дополняет существующего. Повторный запуск ничего не меняет:
// данные не перезаписываются (без --reset), профили пишутся ON CONFLICT DO NOTHING. Первого демо-клиента команда не касается.
func SeedIncomeClient(db *gorm.DB) (IncomeReport, error) {
	var rep IncomeReport
	_, err := demodata.SeedAs(db, demodata.IncomeClientName, demodata.IncomeClientIndustry, demodata.GenerateIncome(), false)
	switch {
	case err == nil:
		rep.Seeded = true
	case errors.Is(err, demodata.ErrDataExists):
	default:
		return rep, fmt.Errorf("данные второго демо-клиента: %w", err)
	}
	err = db.Transaction(func(tx *gorm.DB) error {
		var found []models.Client
		if err := tx.Where("name = ?", demodata.IncomeClientName).Limit(1).Find(&found).Error; err != nil {
			return err
		}
		if len(found) == 0 {
			return ErrNoDemo
		}
		if found[0].Kind == models.ClientKindReal {
			return demodata.ErrNotDemoClient
		}
		row := models.TaxProfile{ClientID: found[0].ID, Regime: models.TaxRegimeUSNIncome, RateBps: demodata.IncomeRateBps, MinTaxBps: 0}
		res := tx.Clauses(clause.OnConflict{DoNothing: true}).Create(&row)
		if res.Error != nil {
			return fmt.Errorf("налоговый профиль: %w", res.Error)
		}
		rep.TaxProfileAdded = rep.Seeded || res.RowsAffected == 1 // при первом посеве профиль пишет сам датасет
		vat := false
		added, err := clientprofile.Seed(tx, found[0].ID, IncomeBusinessKind, &vat, models.AccountingCash)
		if err != nil {
			return fmt.Errorf("профиль клиента: %w", err)
		}
		rep.ClientProfileAdded = added
		return nil
	})
	return rep, err
}
