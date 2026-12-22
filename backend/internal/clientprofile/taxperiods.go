package clientprofile

import (
	"database/sql"
	"errors"
	"slices"
	"strconv"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"assistant-backend/internal/models"
	"assistant-backend/internal/tax"
)

// ErrPeriodNotFound — периода с такой датой начала у клиента нет.
var ErrPeriodNotFound = errors.New("clientprofile: периода с такой датой нет")

// earliestPeriodStart — самая ранняя допустимая дата начала периода «с даты»; всё раньше — опечатка, а «с начала учёта» задаёт сам налоговый профиль.
var earliestPeriodStart = time.Date(2000, time.January, 1, 0, 0, 0, 0, time.UTC)

// TaxTimeline читает историю налоговых условий клиента: условия «с начала учёта» (налоговый профиль и флаг НДС профиля клиента) и периоды
// «с даты». Правило источников: в начальном периоде статус НДС берётся из профиля клиента, в каждом следующем из его собственной строки.
// ok == false: налогового профиля у клиента нет.
func TaxTimeline(db *gorm.DB, clientID uuid.UUID) (tax.Timeline, bool, error) {
	var base []models.TaxProfile
	if err := db.Where("client_id = ?", clientID).Limit(1).Find(&base).Error; err != nil {
		return nil, false, err
	}
	if len(base) == 0 {
		return nil, false, nil
	}
	var cp []models.ClientProfile
	if err := db.Select("vat_payer").Where("client_id = ?", clientID).Limit(1).Find(&cp).Error; err != nil {
		return nil, false, err
	}
	first := tax.ProfilePeriod{Regime: base[0].Regime, RateBps: int64(base[0].RateBps), MinTaxBps: int64(base[0].MinTaxBps)}
	if len(cp) == 1 {
		first.VATPayer = cp[0].VATPayer
	}
	periods := []tax.ProfilePeriod{first}
	rows, err := ListPeriods(db, clientID)
	if err != nil {
		return nil, false, err
	}
	for _, r := range rows {
		periods = append(periods, tax.ProfilePeriod{From: r.ValidFrom, Regime: r.Regime, RateBps: int64(r.RateBps), MinTaxBps: int64(r.MinTaxBps), VATPayer: r.VATPayer})
	}
	tl, err := tax.NewTimeline(periods)
	return tl, err == nil, err
}

// ListPeriods — периоды «с даты» клиента по возрастанию даты начала.
func ListPeriods(db *gorm.DB, clientID uuid.UUID) ([]models.TaxProfilePeriod, error) {
	var rows []models.TaxProfilePeriod
	err := db.Where("client_id = ?", clientID).Order("valid_from").Find(&rows).Error
	return rows, err
}

// GetAt — профиль клиента с налоговыми условиями на дату date: режим и статус НДС того периода, который на эту дату действует.
// Без налогового профиля налоговых полей нет, как у Get.
func GetAt(db *gorm.DB, clientID uuid.UUID, date time.Time) (Profile, error) {
	p, err := Get(db, clientID)
	if err != nil {
		return Profile{}, err
	}
	tl, ok, err := TaxTimeline(db, clientID)
	if err != nil || !ok {
		return p, err
	}
	cur := tl.At(date)
	p.TaxRegime, p.VATPayer = cur.Regime, cur.VATPayer
	return p, nil
}

// PeriodChange — период «с даты» целиком: условия с From и до начала следующего периода. VAT nil — «неизвестно».
type PeriodChange struct {
	From               time.Time
	Regime             string
	RateBps, MinTaxBps int
	VAT                *VATChange
}

// Validate проверяет период до записи. Ставку, как и везде, нужно задать явно (в Go нет различия «не задано» и 0, поэтому явность
// требует командная строка); режим «доходы» минимального налога не имеет, режим без расчёта не имеет ставок.
func (c PeriodChange) Validate() error {
	if c.From.Before(earliestPeriodStart) {
		return ErrInvalid{"дата начала", c.From.Format("2006-01-02")}
	}
	if !slices.Contains(models.TaxRegimes, c.Regime) {
		return ErrInvalid{"налоговый режим", c.Regime}
	}
	if c.RateBps < 0 || c.RateBps > maxBps {
		return ErrInvalid{"ставка (базисные пункты)", strconv.Itoa(c.RateBps)}
	}
	if c.MinTaxBps < 0 || c.MinTaxBps > maxBps {
		return ErrInvalid{"минимальный налог (базисные пункты)", strconv.Itoa(c.MinTaxBps)}
	}
	if c.Regime != models.TaxRegimeUSNIncomeExpense && c.MinTaxBps != 0 {
		return ErrInvalid{"минимальный налог", "его нет у этого режима"}
	}
	if !SupportedTaxRegime(c.Regime) && c.RateBps != 0 {
		return ErrInvalid{"ставка", "у режима без расчёта ставок нет"}
	}
	return nil
}

// SetPeriod записывает период «с даты»; период с той же датой начала заменяется. Нужен налоговый профиль «с начала учёта»
// (ErrNoBaseProfile): периоды описывают изменения, а не заменяют его.
func SetPeriod(db *gorm.DB, clientID uuid.UUID, c PeriodChange) error {
	if err := c.Validate(); err != nil {
		return err
	}
	return db.Transaction(func(tx *gorm.DB) error {
		var n int64
		if err := tx.Model(&models.Client{}).Where("id = ?", clientID).Count(&n).Error; err != nil {
			return err
		}
		if n == 0 {
			return ErrClientNotFound
		}
		if err := tx.Model(&models.TaxProfile{}).Where("client_id = ?", clientID).Count(&n).Error; err != nil {
			return err
		}
		if n == 0 {
			return ErrNoBaseProfile
		}
		var vat *bool
		if c.VAT != nil && !c.VAT.Unknown {
			v := c.VAT.Payer
			vat = &v
		}
		row := models.TaxProfilePeriod{ClientID: clientID, ValidFrom: c.From, Regime: c.Regime, RateBps: c.RateBps, MinTaxBps: c.MinTaxBps, VATPayer: vat}
		if err := tx.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "client_id"}, {Name: "valid_from"}},
			DoUpdates: clause.AssignmentColumns([]string{"regime", "rate_bps", "min_tax_bps", "vat_payer", "updated_at"}),
		}).Create(&row).Error; err != nil {
			return err
		}
		return checkObjectPerYear(tx, clientID)
	})
}

// checkObjectPerYear проверяет всю историю клиента после записи (внутри той же транзакции): объект налогообложения один на календарный год
// (НК РФ, ст. 346.14, п. 2). Правка периода или базового режима, ломающая это, откатывается; проверяется вся история, а не только новая
// строка, потому что удаление периода с 1 января тоже может оставить смену объекта в середине года.
func checkObjectPerYear(tx *gorm.DB, clientID uuid.UUID) error {
	tl, ok, err := TaxTimeline(tx, clientID)
	if err != nil || !ok {
		return err
	}
	return tax.CheckObjectPerYear(tl)
}

// RemovePeriod убирает период с датой начала from; такого нет — ErrPeriodNotFound.
func RemovePeriod(db *gorm.DB, clientID uuid.UUID, from time.Time) error {
	return db.Transaction(func(tx *gorm.DB) error {
		res := tx.Where("client_id = ? AND valid_from = ?", clientID, from).Delete(&models.TaxProfilePeriod{})
		if res.Error != nil {
			return res.Error
		}
		if res.RowsAffected == 0 {
			return ErrPeriodNotFound
		}
		return checkObjectPerYear(tx, clientID)
	})
}

// EffectiveDate — дата, на которую приложению показываются налоговые условия: «сегодня» отчётов клиента (дата последнего снимка остатка),
// чтобы профиль в /me и расчёт на экранах «Налоги» брали один и тот же период; без снимков — fallback (текущее время сервера).
func EffectiveDate(db *gorm.DB, clientID uuid.UUID, fallback time.Time) (time.Time, error) {
	var latest sql.NullTime
	if err := db.Model(&models.BalanceSnapshot{}).Where("client_id = ?", clientID).Select("MAX(date)").Scan(&latest).Error; err != nil {
		return time.Time{}, err
	}
	if !latest.Valid {
		return time.Date(fallback.Year(), fallback.Month(), fallback.Day(), 0, 0, 0, 0, time.UTC), nil
	}
	t := latest.Time
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC), nil
}
