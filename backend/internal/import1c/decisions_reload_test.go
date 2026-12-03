package import1c

import (
	"context"
	"testing"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/decisions"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// Решения пользователя по категориям переживают перезагрузку импорта (docs/design/expenses.md): исправление держится за ключ платежа,
// правило за псевдоним поставщика, а Replace заменяет только данные импорта.

func reviewWorld() []Entry {
	return book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(50000)},
		ent{date: "2023-01-05", dt: "44.01", kt: "60.01", kop: rub(400), sd: [3]string{"Аренда"}, sk: [3]string{supB, "Д", "П2"}, doc: "Поступление (акт, накладная, УПД) 5 от 05.01.2023"},
		ent{date: "2023-01-10", dt: "60.01", kt: "51", kop: rub(400), sd: [3]string{supB, "Д", "С2"}, doc: "Списание с расчетного счета 11 от 10.01.2023"},
		ent{date: "2023-01-12", dt: "44.01", kt: "60.01", kop: rub(90), sd: [3]string{"Загадочная статья"}, sk: [3]string{supA, "Д", "П1"}, doc: "Поступление (акт, накладная, УПД) 6 от 12.01.2023"},
		ent{date: "2023-01-15", dt: "60.01", kt: "51", kop: rub(90), sd: [3]string{supA, "Д", "С1"}, doc: "Списание с расчетного счета 12 от 15.01.2023"},
		ent{date: "2023-01-20", dt: "44.01", kt: "60.01", kop: rub(30), sd: [3]string{"Реклама"}, sk: [3]string{supA, "Д", "П1"}, doc: "Поступление (акт, накладная, УПД) 8 от 20.01.2023"},
		ent{date: "2023-01-25", dt: "60.01", kt: "51", kop: rub(30), sd: [3]string{supA, "Д", "С1"}, doc: "Списание с расчетного счета 14 от 25.01.2023"},
		ent{date: "2023-02-12", dt: "44.01", kt: "60.01", kop: rub(60), sd: [3]string{"Загадочная статья"}, sk: [3]string{supA, "Д", "П1"}, doc: "Поступление (акт, накладная, УПД) 7 от 12.02.2023"},
		ent{date: "2023-02-15", dt: "60.01", kt: "51", kop: rub(60), sd: [3]string{supA, "Д", "С1"}, doc: "Списание с расчетного счета 13 от 15.02.2023"},
	)
}

func loadReview(t *testing.T, db *gorm.DB) uuid.UUID {
	t.Helper()
	o := testOpts
	o.Cutoff = Day(2023, 3, 31)
	r := mustRun(t, reviewWorld(), o)
	al := NewAliases()
	al.Assign(r)
	id, _, err := Replace(db, BuildRows(r, al), paid, nil)
	if err != nil {
		t.Fatal(err)
	}
	return id
}

func byCategory(t *testing.T, db *gorm.DB, id uuid.UUID) map[string]int64 {
	t.Helper()
	rep, err := (&reports.Service{DB: db}).Expenses(context.Background(), id, "2025-01")
	if err != nil {
		t.Fatal(err)
	}
	out := map[string]int64{}
	for _, c := range rep.Categories {
		out[c.Category] = c.AmountKopecks
	}
	return out
}

func reviewKeys(t *testing.T, db *gorm.DB, id uuid.UUID) []reports.ReviewItem {
	t.Helper()
	rev, err := (&reports.Service{DB: db}).ExpensesReview(context.Background(), id, 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	return rev.Items
}

func TestFixAndRuleSurviveReloadOfTheImport(t *testing.T) {
	db := schemaDB(t)
	id := loadReview(t, db)
	if got := byCategory(t, db, id); got[CatCheck] != rub(90) || got[CatRent] != rub(400) || got[CatAds] != rub(30) {
		t.Fatalf("до решений: %v", got)
	}
	items := reviewKeys(t, db, id)
	if len(items) != 2 || items[0].AmountKopecks != rub(60) || items[1].AmountKopecks != rub(90) || items[1].Counterparty != "Поставщик 002" || items[1].DocKind != "Списание с расчетного счета" {
		t.Fatalf("список проверки (новые сверху): %+v", items)
	}
	// назначение платежу февраля с «запомнить»: февраль по исправлению, январь того же поставщика по правилу
	res, err := (&decisions.Service{DB: db}).SetExpenseCategory(context.Background(), id, items[0].Key, CatRent, true)
	if err != nil || !res.Remembered {
		t.Fatalf("назначение: %+v %v", res, err)
	}
	check := func(stage string) {
		t.Helper()
		got := byCategory(t, db, id)
		if got[CatCheck] != 0 || got[CatRent] != rub(490) || got[CatAds] != rub(30) {
			t.Errorf("%s: %v (реклама того же поставщика правилом не меняется)", stage, got)
		}
		if left := reviewKeys(t, db, id); len(left) != 0 {
			t.Errorf("%s: в списке проверки осталось %+v", stage, left)
		}
	}
	check("после назначения")
	loadReview(t, db) // перезагрузка импорта: платежи заменены, решения остались
	check("после перезагрузки")
	var fixes, rules int64
	db.Model(&models.ExpenseFix{}).Where("client_id = ?", id).Count(&fixes)
	db.Model(&models.ExpenseRule{}).Where("client_id = ?", id).Count(&rules)
	if fixes != 1 || rules != 1 {
		t.Errorf("исправлений %d, правил %d, ожидалось по одному", fixes, rules)
	}
}

func TestFixWithoutRememberTouchesOnlyThePayment(t *testing.T) {
	db := schemaDB(t)
	id := loadReview(t, db)
	items := reviewKeys(t, db, id)
	res, err := (&decisions.Service{DB: db}).SetExpenseCategory(context.Background(), id, items[1].Key, CatRent, false)
	if err != nil || res.Remembered {
		t.Fatalf("назначение: %+v %v", res, err)
	}
	if left := reviewKeys(t, db, id); len(left) != 1 || left[0].AmountKopecks != rub(60) {
		t.Errorf("февральский платёж того же поставщика остаётся в проверке: %+v", left)
	}
	// новое назначение заменяет прежнее решение, а не добавляет второе
	if _, err := (&decisions.Service{DB: db}).SetExpenseCategory(context.Background(), id, items[1].Key, CatAds, false); err != nil {
		t.Fatal(err)
	}
	got := byCategory(t, db, id)
	if got[CatAds] != rub(120) || got[CatRent] != rub(400) || got[CatCheck] != 0 {
		t.Errorf("после замены решения: %v", got)
	}
	var fixes int64
	db.Model(&models.ExpenseFix{}).Where("client_id = ?", id).Count(&fixes)
	if fixes != 1 {
		t.Errorf("исправлений %d", fixes)
	}
}

func TestSetExpenseCategoryRejectsUnknownCategoryAndKey(t *testing.T) {
	db := schemaDB(t)
	id := loadReview(t, db)
	items := reviewKeys(t, db, id)
	svc := &decisions.Service{DB: db}
	for _, bad := range []string{"Выдуманная статья", "", models.ExpenseNeedsReview} {
		if _, err := svc.SetExpenseCategory(context.Background(), id, items[0].Key, bad, false); err != decisions.ErrInvalidCategory {
			t.Errorf("категория %q: %v", bad, err)
		}
	}
	for _, key := range []string{"", "нет-такого-ключа"} {
		if _, err := svc.SetExpenseCategory(context.Background(), id, key, CatRent, false); err != decisions.ErrNotFound {
			t.Errorf("ключ %q: %v", key, err)
		}
	}
	var n int64
	db.Model(&models.ExpenseFix{}).Count(&n)
	if n != 0 {
		t.Errorf("после отказов записано исправлений: %d", n)
	}
}

func TestDecisionsAreIsolatedBetweenClients(t *testing.T) {
	db := schemaDB(t)
	id := loadReview(t, db)
	other := testutil.CreateClient(t, db, "Другой клиент", "")
	items := reviewKeys(t, db, id)
	// ключ платежа одного клиента у другого не найден
	if _, err := (&decisions.Service{DB: db}).SetExpenseCategory(context.Background(), other.ID, items[0].Key, CatRent, false); err != decisions.ErrNotFound {
		t.Errorf("чужой ключ: %v", err)
	}
	var n int64
	db.Model(&models.ExpenseFix{}).Count(&n)
	if n != 0 {
		t.Errorf("исправлений в базе %d после отказа", n)
	}
}

// Настройки клиента (срок оплаты по умолчанию) переживают перезагрузку импорта: загрузчик обновляет у клиента только paid_until.
func TestReloadKeepsClientSettings(t *testing.T) {
	db := schemaDB(t)
	id := loadReview(t, db)
	if err := db.Model(&models.Client{}).Where("id = ?", id).Updates(map[string]any{"payment_term_suppliers_days": 30, "payment_term_customers_days": 0}).Error; err != nil {
		t.Fatal(err)
	}
	loadReview(t, db)
	var c models.Client
	if err := db.First(&c, "id = ?", id).Error; err != nil {
		t.Fatal(err)
	}
	if c.PaymentTermSuppliersDays != 30 || c.PaymentTermCustomersDays != 0 {
		t.Errorf("после перезагрузки: %d и %d, ожидалось 30 и 0", c.PaymentTermSuppliersDays, c.PaymentTermCustomersDays)
	}
}
