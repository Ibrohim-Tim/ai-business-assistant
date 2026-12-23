// Package demoenrich дополняет демо-клиента тем, чего нет у старой записи: налоговым профилем (экраны «Налоги») и разбивкой по магазинам
// (экраны «Магазины», плашка выбора). Ничего не удаляет и не меняет в данных клиента: доходы, расходы и остальное остаются теми же, а разбивка
// только делит настоящие строки на доли (внутренняя проверка Check в stores.Rebuild требует, чтобы доли сходились до копейки).
//
// Повторный запуск ничего не делает: разбивка строится только у клиента, у которого магазинов ещё нет. Иначе Rebuild пересоздавал бы магазины с
// новыми идентификаторами, а телефон хранит выбор плашки по идентификаторам (settings_store_filter_v1).
package demoenrich

import (
	"errors"
	"fmt"
	"math"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/demodata"
	"assistant-backend/internal/dimensions"
	"assistant-backend/internal/margin"
	"assistant-backend/internal/models"
	"assistant-backend/internal/stores"
)

// ErrNoDemo — демо-клиента или его данных нет: дополнять нечего (сначала seeddemo без флагов).
var ErrNoDemo = errors.New("у демо-клиента нет данных: сначала запустите seeddemo без флагов")

// Config — разбивка демо-клиента: четыре магазина, открытых всё окно данных. Число магазинов задаёт только MinStores (последние MinStores
// магазинов не закрываются); пороги выручки недостижимы, поэтому число магазинов не зависит от кривой выручки демо. Сид и средняя зарплата
// записаны здесь, а не берутся из ~/ClientData/work/stores.json: у демо ничего настоящего нет, и результат одинаков на любой машине.
var Config = dimensions.Config{Seed: 20261219, MinStores: 4, Thresholds: [3]int64{math.MaxInt64, math.MaxInt64, math.MaxInt64}, AvgSalary: 3_900_000}

// DemoBusinessKind — вид бизнеса демо-клиента: «смешанный», чтобы магазины, сотрудники и налоги демо работали (у видов «услуги» и «онлайн» магазинов
// нет, а демо показывает разбивку).
const DemoBusinessKind = models.BusinessMixed

// demoVATPayer — демо-клиент на УСН, НДС не платит.
var demoVATPayer = false

// Report — что сделано при запуске.
type Report struct {
	// TaxProfileAdded — профиль добавлен (false: уже был).
	TaxProfileAdded bool
	// ClientProfileAdded — профиль клиента (вид бизнеса, НДС, метод учёта) добавлен (false: уже был).
	ClientProfileAdded bool
	// SplitAdded — разбивка построена (false: уже была, магазины и их идентификаторы не тронуты).
	SplitAdded bool
	// Stores — число магазинов у клиента после запуска.
	Stores int
	// MarginDays — число дней магазинов, которым добавлена свёртка продаж с себестоимостью (валовая прибыль); 0: свёртка уже была.
	MarginDays int
	// BreakdownRows — число снимков остатка, которым добавлен состав (расчётный счёт и деньги в пути); 0: состав уже был у всех.
	BreakdownRows int
}

// Enrich дополняет демо-клиента одной транзакцией: любая ошибка откатывает всё.
func Enrich(db *gorm.DB) (Report, error) {
	var rep Report
	err := db.Transaction(func(tx *gorm.DB) error {
		var found []models.Client
		if err := tx.Where("name = ?", demodata.ClientName).Limit(1).Find(&found).Error; err != nil {
			return err
		}
		if len(found) == 0 {
			return ErrNoDemo
		}
		if found[0].Kind == models.ClientKindReal {
			return demodata.ErrNotDemoClient
		}
		clientID := found[0].ID
		var rows int64
		for _, m := range []any{&models.Income{}, &models.Expense{}} {
			var n int64
			if err := tx.Model(m).Where("client_id = ?", clientID).Count(&n).Error; err != nil {
				return err
			}
			rows += n
		}
		if rows == 0 {
			return ErrNoDemo
		}

		added, err := addTaxProfile(tx, clientID)
		if err != nil {
			return fmt.Errorf("налоговый профиль: %w", err)
		}
		rep.TaxProfileAdded = added

		profAdded, err := clientprofile.Seed(tx, clientID, DemoBusinessKind, &demoVATPayer, models.AccountingCash)
		if err != nil {
			return fmt.Errorf("профиль клиента: %w", err)
		}
		rep.ClientProfileAdded = profAdded

		var have int64
		if err := tx.Model(&models.Store{}).Where("client_id = ?", clientID).Count(&have).Error; err != nil {
			return err
		}
		if have == 0 {
			res, err := stores.Rebuild(tx, clientID, Config)
			if err != nil {
				return fmt.Errorf("разбивка по магазинам: %w", err)
			}
			rep.SplitAdded = true
			have = int64(len(res.Stores))
		}
		rep.Stores = int(have)

		days, err := addMargin(tx, clientID, margin.Default())
		if err != nil {
			return fmt.Errorf("свёртка продаж для валовой прибыли: %w", err)
		}
		rep.MarginDays = days

		n, err := addBalanceBreakdown(tx, clientID)
		if err != nil {
			return fmt.Errorf("состав остатка: %w", err)
		}
		rep.BreakdownRows = n
		return nil
	})
	return rep, err
}

// addBalanceBreakdown дописывает составу остатка демо-клиента: деньги в пути (счёт 57) за день равны поступлениям этого и предыдущего дня (но не
// больше остатка), остальное на расчётном счёте. Берутся только уже записанные числа снимков, новых случайных значений нет; главная цифра остатка
// и касса не меняются. Трогает только снимки, у которых состава ещё нет, поэтому повтор ничего не делает.
func addBalanceBreakdown(tx *gorm.DB, clientID uuid.UUID) (int, error) {
	res := tx.Exec(`
		WITH calc AS (
			SELECT id, LEAST(GREATEST(balance_kopecks, 0),
				COALESCE(account_receipts_kopecks, 0) + COALESCE(LAG(account_receipts_kopecks) OVER (ORDER BY date), 0)) AS transit
			FROM balance_snapshots WHERE client_id = ?
		)
		UPDATE balance_snapshots b
		SET transit_balance_kopecks = c.transit, account_balance_kopecks = b.balance_kopecks - c.transit
		FROM calc c
		WHERE b.id = c.id AND b.account_balance_kopecks IS NULL AND b.transit_balance_kopecks IS NULL`, clientID)
	return int(res.RowsAffected), res.Error
}

// addTaxProfile пишет профиль УСН «доходы минус расходы» по умолчанию, если строки у клиента нет; готовую не трогает.
func addTaxProfile(tx *gorm.DB, clientID uuid.UUID) (bool, error) {
	row := models.TaxProfile{ClientID: clientID, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: models.DefaultTaxRateBps, MinTaxBps: models.DefaultMinTaxBps}
	res := tx.Clauses(clause.OnConflict{DoNothing: true}).Create(&row)
	return res.RowsAffected == 1, res.Error
}
