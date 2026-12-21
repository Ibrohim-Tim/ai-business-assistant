// Package clientprofile — профиль клиента на нашей стороне: вид бизнеса, налоговый режим, плательщик НДС, метод учёта. Его задают посев и
// команда cmd/clientprofile, пользователь в приложении не меняет. Пакет решает, что применимо клиенту (магазины, налоговый расчёт), и
// гасит неприменимое в одном месте: остальной код спрашивает только отсюда. Нет профиля или значение не задано: всё применимо, как до
// профиля (клиенты пилота и демо без строки ведут себя прежним образом).
package clientprofile

import (
	"errors"
	"fmt"
	"slices"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"assistant-backend/internal/models"
)

// ErrClientNotFound — клиента с таким id нет.
var ErrClientNotFound = errors.New("clientprofile: клиент не найден")

// ErrInvalid — значение вне допустимого набора; текст безопасен для печати.
type ErrInvalid struct{ Field, Value string }

func (e ErrInvalid) Error() string {
	return fmt.Sprintf("недопустимое значение %s: %q", e.Field, e.Value)
}

// SupportedTaxRegime — режимы, по которым считается налоговый блок. Остальные известные режимы скрывают блок «Налоги».
func SupportedTaxRegime(regime string) bool { return regime == models.TaxRegimeUSNIncomeExpense }

// StoresApplicable — применимы ли клиенту магазины и точки. Не задан вид бизнеса: применимы (прежнее поведение).
func StoresApplicable(kind string) bool {
	switch kind {
	case models.BusinessServices, models.BusinessMarketplace:
		return false
	}
	return true
}

// Profile — профиль клиента целиком (строка клиента и налоговый режим из его налогового профиля).
type Profile struct {
	BusinessKind     string
	TaxRegime        string
	VATPayer         *bool
	AccountingMethod string
	// HasRow — строка профиля есть; без неё поля пусты, а клиент ведёт себя по-старому.
	HasRow bool
}

// Get читает профиль клиента; нет строк: пустой Profile.
func Get(db *gorm.DB, clientID uuid.UUID) (Profile, error) {
	var out Profile
	// Limit(1).Find, а не First: отсутствие строки это штатный случай, и First пишет его в журнал как «record not found».
	var rows []models.ClientProfile
	if err := db.Where("client_id = ?", clientID).Limit(1).Find(&rows).Error; err != nil {
		return Profile{}, err
	}
	if len(rows) == 1 {
		row := rows[0]
		out = Profile{BusinessKind: row.BusinessKind, VATPayer: row.VATPayer, AccountingMethod: row.AccountingMethod, HasRow: true}
	}
	var tps []models.TaxProfile
	if err := db.Where("client_id = ?", clientID).Limit(1).Find(&tps).Error; err != nil {
		return Profile{}, err
	}
	if len(tps) == 1 {
		out.TaxRegime = tps[0].Regime
	}
	return out, nil
}

// StoresEnabled — читает вид бизнеса клиента и отвечает, применимы ли ему магазины.
func StoresEnabled(db *gorm.DB, clientID uuid.UUID) (bool, error) {
	var rows []models.ClientProfile
	if err := db.Select("business_kind").Where("client_id = ?", clientID).Limit(1).Find(&rows).Error; err != nil {
		return false, err
	}
	if len(rows) == 0 {
		return true, nil
	}
	return StoresApplicable(rows[0].BusinessKind), nil
}

// Change — что менять: nil поле остаётся как есть. VAT: nil — не менять; Unknown — сбросить в «неизвестно».
type Change struct {
	BusinessKind     *string
	TaxRegime        *string
	VAT              *VATChange
	AccountingMethod *string
}

// VATChange — новое значение флага НДС.
type VATChange struct {
	Unknown bool
	Payer   bool
}

// Validate проверяет значения Change до записи.
func (c Change) Validate() error {
	if c.BusinessKind != nil && !slices.Contains(models.BusinessKinds, *c.BusinessKind) {
		return ErrInvalid{"вид бизнеса", *c.BusinessKind}
	}
	if c.TaxRegime != nil && !slices.Contains(models.TaxRegimes, *c.TaxRegime) {
		return ErrInvalid{"налоговый режим", *c.TaxRegime}
	}
	if c.AccountingMethod != nil && !slices.Contains(models.AccountingMethods, *c.AccountingMethod) {
		return ErrInvalid{"метод учёта", *c.AccountingMethod}
	}
	return nil
}

// Set применяет изменения в одной транзакции: строку профиля создаёт при необходимости; налоговый режим пишет в налоговый профиль (ставки:
// у поддерживаемого режима прежние или по умолчанию, у остальных нули; ранее заданные ставки поддерживаемого режима не трогает).
func Set(db *gorm.DB, clientID uuid.UUID, c Change) (Profile, error) {
	if err := c.Validate(); err != nil {
		return Profile{}, err
	}
	err := db.Transaction(func(tx *gorm.DB) error {
		var n int64
		if err := tx.Model(&models.Client{}).Where("id = ?", clientID).Count(&n).Error; err != nil {
			return err
		}
		if n == 0 {
			return ErrClientNotFound
		}
		if c.BusinessKind != nil || c.VAT != nil || c.AccountingMethod != nil {
			row := models.ClientProfile{ClientID: clientID}
			if err := tx.Clauses(clause.OnConflict{Columns: []clause.Column{{Name: "client_id"}}, DoNothing: true}).Create(&row).Error; err != nil {
				return err
			}
			upd := map[string]any{}
			if c.BusinessKind != nil {
				upd["business_kind"] = *c.BusinessKind
			}
			if c.AccountingMethod != nil {
				upd["accounting_method"] = *c.AccountingMethod
			}
			if c.VAT != nil {
				if c.VAT.Unknown {
					upd["vat_payer"] = nil
				} else {
					upd["vat_payer"] = c.VAT.Payer
				}
			}
			if err := tx.Model(&models.ClientProfile{}).Where("client_id = ?", clientID).Updates(upd).Error; err != nil {
				return err
			}
		}
		if c.TaxRegime != nil {
			return setRegime(tx, clientID, *c.TaxRegime)
		}
		return nil
	})
	if err != nil {
		return Profile{}, err
	}
	return Get(db, clientID)
}

func setRegime(tx *gorm.DB, clientID uuid.UUID, regime string) error {
	var tps []models.TaxProfile
	if err := tx.Where("client_id = ?", clientID).Limit(1).Find(&tps).Error; err != nil {
		return err
	}
	if len(tps) == 1 {
		tp := tps[0]
		rate, minTax := tp.RateBps, tp.MinTaxBps
		if !SupportedTaxRegime(regime) {
			rate, minTax = 0, 0
		} else if !SupportedTaxRegime(tp.Regime) {
			rate, minTax = models.DefaultTaxRateBps, models.DefaultMinTaxBps
		}
		return tx.Model(&models.TaxProfile{}).Where("client_id = ?", clientID).
			Updates(map[string]any{"regime": regime, "rate_bps": rate, "min_tax_bps": minTax}).Error
	}
	rate, minTax := 0, 0
	if SupportedTaxRegime(regime) {
		rate, minTax = models.DefaultTaxRateBps, models.DefaultMinTaxBps
	}
	return tx.Create(&models.TaxProfile{ClientID: clientID, Regime: regime, RateBps: rate, MinTaxBps: minTax}).Error
}

// Seed записывает профиль клиента, только если строки ещё нет; готовый профиль не трогает (ничего не затирает, повтор безвреден).
// added — строка создана этим вызовом. Для посева демо и загрузчика пилота, налоговый режим они пишут сами.
func Seed(tx *gorm.DB, clientID uuid.UUID, kind string, vat *bool, method string) (added bool, err error) {
	c := Change{BusinessKind: &kind, AccountingMethod: &method}
	if err := c.Validate(); err != nil {
		return false, err
	}
	row := models.ClientProfile{ClientID: clientID, BusinessKind: kind, VATPayer: vat, AccountingMethod: method}
	res := tx.Clauses(clause.OnConflict{Columns: []clause.Column{{Name: "client_id"}}, DoNothing: true}).Create(&row)
	return res.RowsAffected == 1, res.Error
}
