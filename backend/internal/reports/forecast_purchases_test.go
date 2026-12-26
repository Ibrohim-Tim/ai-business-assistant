package reports_test

import (
	"context"
	"testing"
	"time"

	"assistant-backend/internal/forecast"
	"assistant-backend/internal/import1c"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// Выдуманный торговый клиент: поступления 10 000 в день, закупки у двух поставщиков товара 11 000 в день за три полных месяца (92 дня),
// реклама 7 000 в день (не закупки), остаток 20 000 на 30.09. Известные долги: поставщику товара 100 000 и подрядчику 70 000.
func seedTrading(t *testing.T) (*reports.Service, models.Client, time.Time) {
	t.Helper()
	db := testutil.NewDB(t)
	asOf := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)
	c := models.Client{Name: "Синтетика закупок"}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	receipts := int64(10_000) // платежей по счетам в снимках нет: прогноз считает закупки отдельно (с платежами по счетам закупки входят в общее среднее)
	for d := time.Date(2026, 6, 25, 0, 0, 0, 0, time.UTC); !d.After(asOf); d = d.AddDate(0, 0, 1) {
		bal := int64(20_000)
		if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: d, BalanceKopecks: bal, AccountReceiptsKopecks: &receipts}).Error; err != nil {
			t.Fatal(err)
		}
	}
	for d := time.Date(2026, 7, 1, 0, 0, 0, 0, time.UTC); !d.After(asOf); d = d.AddDate(0, 0, 1) {
		supplier := "Поставщик товара 1"
		if d.Day()%2 == 0 {
			supplier = "Поставщик товара 2"
		}
		rows := []models.Expense{
			{ClientID: c.ID, Category: reports.GoodsCategory, AmountKopecks: 11_000, Date: d, Counterparty: supplier},
			{ClientID: c.ID, Category: "Реклама", AmountKopecks: 7_000, Date: d, Counterparty: "Агентство"},
		}
		if err := db.Create(&rows).Error; err != nil {
			t.Fatal(err)
		}
	}
	// подрядчик получает платежи не за товар: его долг не считается долгом поставщика товара
	if err := db.Create(&models.Expense{ClientID: c.ID, Category: "Прочее", AmountKopecks: 1_000, Date: asOf, Counterparty: "Подрядчик"}).Error; err != nil {
		t.Fatal(err)
	}
	// закупка до окна трёх месяцев в среднее не входит
	if err := db.Create(&models.Expense{ClientID: c.ID, Category: reports.GoodsCategory, AmountKopecks: 999_999, Date: time.Date(2026, 6, 30, 0, 0, 0, 0, time.UTC), Counterparty: "Поставщик товара 1"}).Error; err != nil {
		t.Fatal(err)
	}
	due1, due2 := asOf.AddDate(0, 0, 5), asOf.AddDate(0, 0, 7)
	for _, p := range []models.Payable{
		{ClientID: c.ID, CounterpartyName: "Поставщик товара 1", AmountKopecks: 100_000, DueDate: &due1},
		{ClientID: c.ID, CounterpartyName: "Подрядчик", AmountKopecks: 70_000, DueDate: &due2},
	} {
		if err := db.Create(&p).Error; err != nil {
			t.Fatal(err)
		}
	}
	return &reports.Service{DB: db}, c, asOf
}

func TestForecastCountsGoodsPurchasesFromTheLedger(t *testing.T) {
	svc, c, _ := seedTrading(t)
	r, err := svc.Forecast(context.Background(), c.ID, 30)
	if err != nil {
		t.Fatal(err)
	}
	// закупки: 11 000 × 92 дня на горизонт 30 дней = 330 000; известный долг поставщику товара 100 000 вычтен, долг подрядчику не вычтен
	want := forecast.Purchases{Expected: 330_000, Known: 100_000, Added: 230_000}
	if r.Purchases == nil || *r.Purchases != want {
		t.Fatalf("закупки: %+v, ожидалось %+v", r.Purchases, want)
	}
	if got := r.Scenarios[1].PurchasesTotal; got != 230_000 {
		t.Fatalf("закупки в сценарии: %d", got)
	}
	// платежи сценария: долги 100 000 + 70 000 и добавленные закупки 230 000 (реклама и закупка до окна в прогноз не входят)
	if got := r.Scenarios[1].OutflowTotal; got != 400_000 {
		t.Fatalf("платежи сценария: %d", got)
	}
}

// Категория платежа берётся эффективная: исправление пользователя делает платёж закупкой, а поставщика поставщиком товара.
func TestForecastGoodsUseTheEffectiveCategory(t *testing.T) {
	svc, c, asOf := seedTrading(t)
	db := svc.DB
	row := models.Expense{ClientID: c.ID, Category: "Прочее", AmountKopecks: 50_000, Date: asOf, Counterparty: "Новый поставщик", ExternalKey: "fix-1"}
	if err := db.Create(&row).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.ExpenseFix{ClientID: c.ID, ExternalKey: "fix-1", Category: reports.GoodsCategory}).Error; err != nil {
		t.Fatal(err)
	}
	due := asOf.AddDate(0, 0, 3)
	if err := db.Create(&models.Payable{ClientID: c.ID, CounterpartyName: "Новый поставщик", AmountKopecks: 20_000, DueDate: &due}).Error; err != nil {
		t.Fatal(err)
	}
	r, err := svc.Forecast(context.Background(), c.ID, 30)
	if err != nil {
		t.Fatal(err)
	}
	// окно: 92 × 11 000 + исправленный платёж 50 000 = 1 062 000; на 30 дней 346 304; известно 100 000 + 20 000
	want := forecast.Purchases{Expected: 1_062_000 * 30 / 92, Known: 120_000, Added: 1_062_000*30/92 - 120_000}
	if r.Purchases == nil || *r.Purchases != want {
		t.Fatalf("закупки: %+v, ожидалось %+v", r.Purchases, want)
	}
}

// Без трёх полных месяцев данных закупок в прогнозе нет, как и регулярных платежей; клиент без закупок их не получает.
func TestForecastWithoutHistoryOrGoodsHasNoPurchases(t *testing.T) {
	db := testutil.NewDB(t)
	asOf := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)
	c := models.Client{Name: "Синтетика без истории"}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	receipts := int64(10_000)
	for d := asOf.AddDate(0, 0, -30); !d.After(asOf); d = d.AddDate(0, 0, 1) {
		if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: d, BalanceKopecks: 20_000, AccountReceiptsKopecks: &receipts}).Error; err != nil {
			t.Fatal(err)
		}
		if err := db.Create(&models.Expense{ClientID: c.ID, Category: reports.GoodsCategory, AmountKopecks: 11_000, Date: d, Counterparty: "Поставщик товара 1"}).Error; err != nil {
			t.Fatal(err)
		}
	}
	r, err := (&reports.Service{DB: db}).Forecast(context.Background(), c.ID, 30)
	if err != nil || r.Purchases != nil {
		t.Fatalf("история меньше трёх месяцев: %v %+v", err, r.Purchases)
	}
}

// Клиент без закупок (категория товара пуста) закупок в прогнозе не получает, хотя история есть.
func TestForecastClientWithoutGoodsHasNoPurchases(t *testing.T) {
	svc, services, _ := seedTrading(t)
	if err := svc.DB.Where("client_id = ? AND category = ?", services.ID, reports.GoodsCategory).Delete(&models.Expense{}).Error; err != nil {
		t.Fatal(err)
	}
	r, err := svc.Forecast(context.Background(), services.ID, 30)
	if err != nil || r.Purchases != nil {
		t.Fatalf("клиент без закупок: %v %+v", err, r.Purchases)
	}
}

// Платёж без названия поставщика в среднее входит, а долг без названия поставщиком товара не считается.
func TestForecastUnnamedDebtIsNotAGoodsDebt(t *testing.T) {
	svc, c, asOf := seedTrading(t)
	if err := svc.DB.Create(&models.Expense{ClientID: c.ID, Category: reports.GoodsCategory, AmountKopecks: 0, Date: asOf, Counterparty: ""}).Error; err != nil {
		t.Fatal(err)
	}
	due := asOf.AddDate(0, 0, 2)
	if err := svc.DB.Create(&models.Payable{ClientID: c.ID, CounterpartyName: "", AmountKopecks: 5_000, DueDate: &due}).Error; err != nil {
		t.Fatal(err)
	}
	r, err := svc.Forecast(context.Background(), c.ID, 30)
	if err != nil || r.Purchases == nil || r.Purchases.Known != 100_000 {
		t.Fatalf("%v %+v", err, r.Purchases)
	}
}

// Категория закупок это категория загрузчика, записанная дословно: опечатка в константе отчёта не должна совпасть сама с собой.
func TestGoodsCategoryIsTheLoaderCategory(t *testing.T) {
	got, loader := reports.GoodsCategory, import1c.CatGoods
	if got != "Закупка товара" {
		t.Fatalf("категория закупок %q", got)
	}
	if got != loader {
		t.Fatalf("категория закупок %q, у загрузчика %q", got, loader)
	}
}
