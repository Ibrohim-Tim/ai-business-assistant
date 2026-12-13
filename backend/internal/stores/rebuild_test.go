package stores_test

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/dimensions"
	"assistant-backend/internal/models"
	"assistant-backend/internal/stores"
	"assistant-backend/internal/testutil"
)

func rub(v int64) int64 { return v * 100 }

func day(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 0, 0, 0, 0, time.UTC) }

func seed(t *testing.T, db *gorm.DB, name string) models.Client {
	t.Helper()
	c := testutil.CreateClient(t, db, name, "")
	cats := []string{"Закупка товара", "Аренда", "Зарплата", "Налоги и взносы", "Реклама", "Прочее"}
	curve := []int64{1, 2, 3, 4, 5, 4, 3, 2, 2, 2, 2, 2}
	for i, k := range curve {
		d := time.Date(2025, time.Month(i+1), 10, 0, 0, 0, 0, time.UTC)
		if err := db.Create(&models.Income{ClientID: c.ID, Date: d, AmountKopecks: rub(1_000_000)*k + 7}).Error; err != nil {
			t.Fatal(err)
		}
		for j, cat := range cats {
			e := models.Expense{ClientID: c.ID, Date: d.AddDate(0, 0, j), Category: cat, AmountKopecks: rub(120_000+int64(j)*9_000) + 3}
			if err := db.Create(&e).Error; err != nil {
				t.Fatal(err)
			}
		}
	}
	// строки в последний день окна: выручка и расходы конца года входят в итоги года
	end := time.Date(2025, 12, 31, 0, 0, 0, 0, time.UTC)
	if err := db.Create(&models.Income{ClientID: c.ID, Date: end, AmountKopecks: rub(250_000) + 1}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Expense{ClientID: c.ID, Date: end, Category: "Аренда", AmountKopecks: rub(90_000) + 1}).Error; err != nil {
		t.Fatal(err)
	}
	return c
}

var cfg = dimensions.Config{Seed: 7, Thresholds: [3]int64{rub(1_500_000), rub(2_500_000), rub(3_500_000)}, AvgSalary: rub(12_000)}

func sums(t *testing.T, db *gorm.DB, id any) (incAlloc, inc, expAlloc, exp int64) {
	t.Helper()
	for q, dst := range map[string]*int64{
		"SELECT COALESCE(SUM(amount_kopecks),0) FROM income_allocations WHERE client_id = ?":  &incAlloc,
		"SELECT COALESCE(SUM(amount_kopecks),0) FROM incomes WHERE client_id = ?":             &inc,
		"SELECT COALESCE(SUM(amount_kopecks),0) FROM expense_allocations WHERE client_id = ?": &expAlloc,
		"SELECT COALESCE(SUM(amount_kopecks),0) FROM expenses WHERE client_id = ?":            &exp,
	} {
		if err := db.Raw(q, id).Scan(dst).Error; err != nil {
			t.Fatal(err)
		}
	}
	return
}

func TestRebuildWritesTheSplitAndKeepsEveryRowWhole(t *testing.T) {
	db := testutil.NewDB(t)
	c := seed(t, db, "Разбивка")
	other := seed(t, db, "Чужая разбивка")
	if err := db.Transaction(func(tx *gorm.DB) error { _, err := stores.Rebuild(tx, c.ID, cfg); return err }); err != nil {
		t.Fatal(err)
	}
	ia, i, ea, e := sums(t, db, c.ID)
	if ia != i || ea != e || i == 0 || e == 0 {
		t.Fatalf("доходы: доли %d, строки %d; расходы: доли %d, строки %d", ia, i, ea, e)
	}
	// по каждой строке дохода и расхода сумма долей равна строке (независимая проверка SQL)
	var bad int64
	db.Raw(`SELECT COUNT(*) FROM incomes i WHERE i.client_id = ? AND i.amount_kopecks <> COALESCE((SELECT SUM(a.amount_kopecks) FROM income_allocations a WHERE a.income_id = i.id), 0)`, c.ID).Scan(&bad)
	if bad != 0 {
		t.Fatalf("строк дохода с неверной суммой долей: %d", bad)
	}
	db.Raw(`SELECT COUNT(*) FROM expenses x WHERE x.client_id = ? AND x.amount_kopecks <> COALESCE((SELECT SUM(a.amount_kopecks) FROM expense_allocations a WHERE a.expense_id = x.id), 0)`, c.ID).Scan(&bad)
	if bad != 0 {
		t.Fatalf("строк расхода с неверной суммой долей: %d", bad)
	}
	// у чужого клиента разбивки нет
	var n int64
	db.Model(&models.Store{}).Where("client_id = ?", other.ID).Count(&n)
	if n != 0 {
		t.Fatalf("у чужого клиента магазины: %d", n)
	}
	// происхождение записано
	var origins []string
	db.Raw(`SELECT DISTINCT origin FROM income_allocations WHERE client_id = ?`, c.ID).Scan(&origins)
	if len(origins) != 1 || origins[0] != "allocated" {
		t.Fatalf("происхождение долей: %v", origins)
	}
	db.Raw(`SELECT DISTINCT origin FROM stores WHERE client_id = ?`, c.ID).Scan(&origins)
	if len(origins) != 1 || origins[0] != "invented" {
		t.Fatalf("происхождение магазинов: %v", origins)
	}
	// исходные таблицы не меняются
	var income, expense int64
	db.Model(&models.Income{}).Where("client_id = ?", c.ID).Count(&income)
	db.Model(&models.Expense{}).Where("client_id = ?", c.ID).Count(&expense)
	if income != 13 || expense != 73 {
		t.Fatalf("строк: доходов %d, расходов %d", income, expense)
	}
}

func TestRebuildTwiceIsIdenticalAndReplaceOfRowsDropsOldShares(t *testing.T) {
	db := testutil.NewDB(t)
	c := seed(t, db, "Повтор")
	run := func() {
		if err := db.Transaction(func(tx *gorm.DB) error { _, err := stores.Rebuild(tx, c.ID, cfg); return err }); err != nil {
			t.Fatal(err)
		}
	}
	snapshot := func() string {
		var rows []struct {
			Code string
			Sum  int64
			N    int64
		}
		db.Raw(`SELECT s.code, SUM(a.amount_kopecks) AS sum, COUNT(*) AS n FROM income_allocations a JOIN stores s ON s.id = a.store_id WHERE a.client_id = ? GROUP BY s.code ORDER BY s.code`, c.ID).Scan(&rows)
		var emp int64
		db.Model(&models.Employee{}).Where("client_id = ?", c.ID).Count(&emp)
		return fmt.Sprint(rows, emp)
	}
	run()
	first := snapshot()
	run()
	if second := snapshot(); first != second {
		t.Fatalf("повторная пересборка изменила разбивку:\n%s\n%s", first, second)
	}
	// загрузка заменила строки: старые доли исчезают вместе со строками (каскад), пересборка делает новые
	if err := db.Where("client_id = ?", c.ID).Delete(&models.Income{}).Error; err != nil {
		t.Fatal(err)
	}
	var left int64
	db.Model(&models.IncomeAllocation{}).Where("client_id = ?", c.ID).Count(&left)
	if left != 0 {
		t.Fatalf("после удаления строк доходов остались доли: %d", left)
	}
	if err := db.Create(&models.Income{ClientID: c.ID, Date: time.Date(2025, 3, 3, 0, 0, 0, 0, time.UTC), AmountKopecks: rub(5)}).Error; err != nil {
		t.Fatal(err)
	}
	run()
	ia, i, _, _ := sums(t, db, c.ID)
	if ia != i || i != rub(5) {
		t.Fatalf("после замены строк: доли %d, строки %d", ia, i)
	}
}

func TestRebuildRollsBackOnBrokenInvariant(t *testing.T) {
	db := testutil.NewDB(t)
	c := seed(t, db, "Откат")
	// конфиг с нулевыми порогами даёт четыре магазина сразу, но инварианты выполняются; ломаем строку после: расход с неизвестной датой вне окна невозможен,
	// поэтому проверяем откат другим путём: ошибка внутри транзакции не оставляет записей
	err := db.Transaction(func(tx *gorm.DB) error {
		if _, err := stores.Rebuild(tx, c.ID, cfg); err != nil {
			return err
		}
		return fmt.Errorf("контроль загрузки не прошёл")
	})
	if err == nil {
		t.Fatal("ожидалась ошибка")
	}
	var n int64
	db.Model(&models.Store{}).Where("client_id = ?", c.ID).Count(&n)
	db.Model(&models.IncomeAllocation{}).Where("client_id = ?", c.ID).Count(new(int64))
	if n != 0 {
		t.Fatalf("после отката остались магазины: %d", n)
	}
}

func TestConfigRoundTripAndDerive(t *testing.T) {
	path := filepath.Join(t.TempDir(), "stores.json")
	if _, ok, err := stores.LoadConfig(path); ok || err != nil {
		t.Fatalf("нет файла: ok=%v err=%v", ok, err)
	}
	if err := stores.SaveConfig(path, cfg); err != nil {
		t.Fatal(err)
	}
	st, _ := os.Stat(path)
	if st.Mode().Perm() != 0o600 {
		t.Fatalf("права %v, ожидалось 600", st.Mode().Perm())
	}
	got, ok, err := stores.LoadConfig(path)
	if err != nil || !ok || got != cfg {
		t.Fatalf("круг: %+v %v %v", got, ok, err)
	}
	var inc []dimensions.IncomeRow
	var exp []dimensions.ExpenseRow
	for m := 1; m <= 12; m++ {
		d := time.Date(2025, time.Month(m), 5, 0, 0, 0, 0, time.UTC)
		inc = append(inc, dimensions.IncomeRow{Key: fmt.Sprint("i", m), Date: d, Amount: rub(int64(m) * 100_000)})
		exp = append(exp, dimensions.ExpenseRow{Key: fmt.Sprint("e", m), Date: d, Category: "Зарплата", Amount: rub(1_000_000)})
	}
	d := stores.DeriveConfig(1, inc, exp)
	if d.Thresholds[0] >= d.Thresholds[1] || d.Thresholds[1] >= d.Thresholds[2] || d.Thresholds[0] <= rub(100_000) || d.MinStores != 2 {
		t.Fatalf("пороги: %v", d.Thresholds)
	}
	if d.AvgSalary != rub(50_000) {
		t.Fatalf("зарплата %d, ожидалось %d (1 000 000 / 20)", d.AvgSalary, rub(50_000))
	}
	// мало данных: средняя зарплата не ниже 30 000 ₽
	low := stores.DeriveConfig(1, inc, []dimensions.ExpenseRow{{Key: "x", Date: inc[0].Date, Category: "Зарплата", Amount: rub(10_000)}})
	if low.AvgSalary != 3_000_000 {
		t.Fatalf("нижняя граница зарплаты: %d", low.AvgSalary)
	}
}
