package models_test

import (
	"testing"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func exclusion(c models.Client, s models.Store, day, kop int64) models.SalesExclusion {
	return models.SalesExclusion{ClientID: c.ID, StoreID: s.ID, Day: srcDay(3, int(day)), AmountKopecks: kop, State: models.ExclusionPending}
}

// Ограничения исключения из сверки: сумма не меньше копейки, состояние из закрытого списка, одна запись на магазин, день и сумму.
func TestSalesExclusionConstraints(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	s := srcStore(t, db, c, "S1")
	ok := exclusion(c, s, 5, 1)
	if err := db.Create(&ok).Error; err != nil {
		t.Fatalf("корректная запись с суммой в одну копейку: %v", err)
	}
	for name, mut := range map[string]func(*models.SalesExclusion){
		"нулевая сумма":         func(x *models.SalesExclusion) { x.AmountKopecks = 0 },
		"отрицательная":         func(x *models.SalesExclusion) { x.AmountKopecks = -1 },
		"неизвестное состояние": func(x *models.SalesExclusion) { x.State = "applied" },
		"повтор записи":         func(x *models.SalesExclusion) { x.Day, x.AmountKopecks = ok.Day, ok.AmountKopecks },
	} {
		x := exclusion(c, s, 6, 100)
		mut(&x)
		if err := db.Create(&x).Error; err == nil {
			t.Errorf("%s: запись принята", name)
		}
	}
	for i, st := range []string{models.ExclusionPending, models.ExclusionMatched, models.ExclusionAmbiguous, models.ExclusionMissing} {
		x := exclusion(c, s, 7, int64(i)+1000)
		x.State = st
		if err := db.Create(&x).Error; err != nil {
			t.Errorf("состояние %q допустимо: %v", st, err)
		}
	}
	// та же сумма в другой день и в другом магазине допустима
	s2 := srcStore(t, db, c, "S2")
	for _, x := range []models.SalesExclusion{exclusion(c, s, 8, 1), exclusion(c, s2, 5, 1)} {
		if err := db.Create(&x).Error; err != nil {
			t.Errorf("та же сумма в другой день или магазине допустима: %v", err)
		}
	}
	// состояние по умолчанию
	var def string
	raw := models.SalesExclusion{ClientID: c.ID, StoreID: s.ID, Day: srcDay(3, 9), AmountKopecks: 77}
	if err := db.Omit("State").Create(&raw).Error; err != nil {
		t.Fatal(err)
	}
	db.Raw("SELECT state FROM sales_exclusions WHERE id = ?", raw.ID).Scan(&def)
	if def != models.ExclusionPending {
		t.Errorf("состояние по умолчанию %q", def)
	}
}

func TestSalesExclusionsAreRemovedWithTheStoreAndTheClient(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	other := testutil.CreateClient(t, db, "Другой", "")
	s, s2, so := srcStore(t, db, c, "S1"), srcStore(t, db, c, "S2"), srcStore(t, db, other, "S1")
	for _, x := range []models.SalesExclusion{exclusion(c, s, 5, 1), exclusion(c, s2, 5, 1), exclusion(other, so, 5, 1)} {
		if err := db.Create(&x).Error; err != nil {
			t.Fatal(err)
		}
	}
	if err := db.Delete(&models.Store{}, "id = ?", s.ID).Error; err != nil {
		t.Fatal(err)
	}
	if n := count(t, db, &models.SalesExclusion{}, "client_id = ?", c.ID); n != 1 {
		t.Errorf("после удаления магазина осталось %d, нужна одна", n)
	}
	if err := db.Delete(&models.Client{}, "id = ?", c.ID).Error; err != nil {
		t.Fatal(err)
	}
	if n := count(t, db, &models.SalesExclusion{}, "client_id = ?", c.ID); n != 0 {
		t.Errorf("после удаления клиента осталось %d", n)
	}
	if n := count(t, db, &models.SalesExclusion{}, "client_id = ?", other.ID); n != 1 {
		t.Errorf("каскад затронул чужого клиента: %d", n)
	}
}
