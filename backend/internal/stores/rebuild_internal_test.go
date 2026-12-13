package stores

import (
	"errors"
	"testing"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/dimensions"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Проверка инвариантов в самой записи: движок вернул разбивку с потерянной копейкой, запись не делается и возвращается ошибка.
func TestRebuildRefusesABrokenSplit(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Сломанная разбивка", "")
	if err := db.Create(&models.Income{ClientID: c.ID, Date: time.Date(2025, 3, 3, 0, 0, 0, 0, time.UTC), AmountKopecks: 1000}).Error; err != nil {
		t.Fatal(err)
	}
	orig := allocate
	defer func() { allocate = orig }()
	allocate = func(cfg dimensions.Config, inc []dimensions.IncomeRow, exp []dimensions.ExpenseRow) (dimensions.Result, error) {
		res, err := orig(cfg, inc, exp)
		res.IncomeShares[0].Amount-- // потеряна копейка
		return res, err
	}
	err := db.Transaction(func(tx *gorm.DB) error {
		_, err := Rebuild(tx, c.ID, dimensions.Config{Seed: 1})
		return err
	})
	if err == nil {
		t.Fatal("ломаная разбивка записана")
	}
	var n int64
	db.Model(&models.Store{}).Where("client_id = ?", c.ID).Count(&n)
	db.Model(&models.IncomeAllocation{}).Where("client_id = ?", c.ID).Count(new(int64))
	if n != 0 {
		t.Fatalf("после отказа остались магазины: %d", n)
	}
	// движок вернул ошибку: она проходит наружу
	allocate = func(dimensions.Config, []dimensions.IncomeRow, []dimensions.ExpenseRow) (dimensions.Result, error) {
		return dimensions.Result{}, errors.New("движок отказал")
	}
	if err := db.Transaction(func(tx *gorm.DB) error { _, err := Rebuild(tx, c.ID, dimensions.Config{}); return err }); err == nil {
		t.Fatal("ошибка движка потеряна")
	}
}
