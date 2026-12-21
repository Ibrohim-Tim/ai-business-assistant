package demodata_test

import (
	"errors"
	"testing"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Посев демо ставит клиенту вид demo и не трогает клиента, помеченного настоящим, даже при совпадении имени.
func TestSeedMarksTheClientAsDemo(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatal(err)
	}
	var c models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&c).Error; err != nil {
		t.Fatal(err)
	}
	if c.Kind != models.ClientKindDemo {
		t.Errorf("вид демо-клиента %q", c.Kind)
	}
}

func TestSeedRefusesARealClientWithTheDemoName(t *testing.T) {
	db := testutil.NewDB(t)
	real := models.Client{Name: demodata.ClientName, Industry: "розница", Kind: models.ClientKindReal}
	if err := db.Create(&real).Error; err != nil {
		t.Fatal(err)
	}
	for _, reset := range []bool{false, true} {
		if _, err := demodata.Seed(db, demodata.Generate(), reset); !errors.Is(err, demodata.ErrNotDemoClient) {
			t.Errorf("reset=%v: %v", reset, err)
		}
	}
	var n int64
	for _, table := range []string{"incomes", "expenses", "receivables", "payables", "balance_snapshots"} {
		db.Table(table).Where("client_id = ?", real.ID).Count(&n)
		if n != 0 {
			t.Errorf("в %s у настоящего клиента появилось %d строк", table, n)
		}
	}
}
