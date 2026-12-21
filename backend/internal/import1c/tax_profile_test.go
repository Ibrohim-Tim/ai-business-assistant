package import1c

import (
	"testing"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Загрузка пилота пишет налоговый профиль (УСН «доходы минус расходы», 5% и 1%), а повторная загрузка не затирает изменённый.
func TestReplaceWritesTaxProfileAndKeepsChangedOne(t *testing.T) {
	db := testutil.NewDB(t)
	id := loadReview(t, db)
	var p models.TaxProfile
	if err := db.Where("client_id = ?", id).First(&p).Error; err != nil {
		t.Fatal(err)
	}
	if p.Regime != models.TaxRegimeUSNIncomeExpense || p.RateBps != 500 || p.MinTaxBps != 100 {
		t.Fatalf("профиль: %+v", p)
	}
	if err := db.Model(&models.TaxProfile{}).Where("client_id = ?", id).Updates(map[string]any{"rate_bps": 600}).Error; err != nil {
		t.Fatal(err)
	}
	if again := loadReview(t, db); again != id {
		t.Fatalf("клиент другой: %s", again)
	}
	var n int64
	var q models.TaxProfile
	db.Model(&models.TaxProfile{}).Where("client_id = ?", id).Count(&n)
	db.Where("client_id = ?", id).First(&q)
	if n != 1 || q.RateBps != 600 {
		t.Fatalf("после перезагрузки строк %d, ставка %d: изменённый профиль должен остаться", n, q.RateBps)
	}
}

// Загрузка пилота пишет профиль клиента (розница, учёт по оплате, НДС неизвестен), а перезагрузка не затирает изменённый.
func TestReplaceWritesClientProfileAndKeepsChangedOne(t *testing.T) {
	db := testutil.NewDB(t)
	id := loadReview(t, db)
	var p models.ClientProfile
	if err := db.Where("client_id = ?", id).First(&p).Error; err != nil {
		t.Fatal(err)
	}
	if p.BusinessKind != models.BusinessRetail || p.AccountingMethod != models.AccountingCash || p.VATPayer != nil {
		t.Fatalf("профиль пилота: %+v", p)
	}
	if err := db.Model(&models.ClientProfile{}).Where("client_id = ?", id).Update("business_kind", models.BusinessMixed).Error; err != nil {
		t.Fatal(err)
	}
	loadReview(t, db)
	var n int64
	var q models.ClientProfile
	db.Model(&models.ClientProfile{}).Where("client_id = ?", id).Count(&n)
	db.Where("client_id = ?", id).First(&q)
	if n != 1 || q.BusinessKind != models.BusinessMixed {
		t.Fatalf("после перезагрузки строк %d, вид %q: изменённый профиль должен остаться", n, q.BusinessKind)
	}
}
