package stores_test

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/stores"
	"assistant-backend/internal/testutil"
)

// Данные выдуманные. addMargin пишет свёртку одного магазина за день.
func addMargin(t *testing.T, db *gorm.DB, c models.Client, store uuid.UUID, d time.Time, m models.StoreMarginDay) {
	t.Helper()
	m.ClientID, m.StoreID, m.Date, m.Origin = c.ID, store, d, models.OriginInvented
	if err := db.Create(&m).Error; err != nil {
		t.Fatal(err)
	}
}

func TestMarginIsAbsentWhenThereIsNoSummary(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Без свёртки")
	ctx := context.Background()
	ov, err := svc.Overview(ctx, c.ID, "year", "2025", nil)
	if err != nil {
		t.Fatal(err)
	}
	if ov.Margin != nil {
		t.Errorf("итог без свёртки: %+v", ov.Margin)
	}
	for _, r := range ov.Stores {
		if r.Margin != nil {
			t.Errorf("магазин %s без свёртки: %+v", r.Code, r.Margin)
		}
	}
	card, err := svc.Store(ctx, c.ID, ov.Stores[0].ID, "year", "2025")
	if err != nil || card.Margin != nil || card.MarginMonths == nil || len(card.MarginMonths) != 0 {
		t.Fatalf("карточка без свёртки: %+v %v", card.Margin, err)
	}
	raw, _ := json.Marshal(ov)
	if !strings.Contains(string(raw), `"margin":null`) {
		t.Errorf("в JSON ожидалось margin:null: %s", raw)
	}
	rawCard, _ := json.Marshal(card)
	if !strings.Contains(string(rawCard), `"margin_months":[]`) || !strings.Contains(string(rawCard), `"margin":null`) {
		t.Errorf("карточка в JSON: %s", rawCard)
	}
}

func TestMarginOfTheOverviewAddsUpTheStores(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Свёртка")
	ctx := context.Background()
	ov, _ := svc.Overview(ctx, c.ID, "year", "2025", nil)
	a, b, third := ov.Stores[0].ID, ov.Stores[1].ID, ov.Stores[2].ID
	addMargin(t, db, c, a, day(2025, 2, 3), models.StoreMarginDay{Lines: 5, RevenueCostedKopecks: rub(1000), CostKopecks: rub(400), RevenueNoCostKopecks: rub(300), NoCostLines: 1})
	addMargin(t, db, c, a, day(2025, 3, 9), models.StoreMarginDay{Lines: 4, RevenueCostedKopecks: rub(500), CostKopecks: rub(250), LossLines: 1, LossKopecks: rub(20)})
	addMargin(t, db, c, b, day(2025, 3, 10), models.StoreMarginDay{Lines: 3, RevenueCostedKopecks: rub(2000), CostKopecks: rub(1500), RevenueSuspectKopecks: rub(100), CostSuspectKopecks: rub(700), SuspectLines: 1})
	got, err := svc.Overview(ctx, c.ID, "year", "2025", nil)
	if err != nil {
		t.Fatal(err)
	}
	byID := map[uuid.UUID]stores.StoreRow{}
	for _, r := range got.Stores {
		byID[r.ID] = r
	}
	ma := byID[a].Margin
	if ma == nil || ma.RevenueCostedKopecks != rub(1500) || ma.CostKopecks != rub(650) || ma.GrossProfitKopecks != rub(850) || ma.NoCostRevenueKopecks != rub(300) || ma.SuspectRevenueKopecks != 0 {
		t.Fatalf("магазин A: %+v", ma)
	}
	if ma.MarginBps == nil || *ma.MarginBps != 5667 || ma.MarkupBps == nil || *ma.MarkupBps != 13077 {
		t.Errorf("проценты магазина A: %v %v", ma.MarginBps, ma.MarkupBps)
	}
	if ma.From == nil || ma.To == nil || ma.From.Time() != day(2025, 2, 3) || ma.To.Time() != day(2025, 3, 9) {
		t.Errorf("покрытие магазина A: %v %v", ma.From, ma.To)
	}
	if len(ma.Findings) != 1 || ma.Findings[0].Kind != stores.FindingCostAbovePrice || ma.Findings[0].Lines != 1 || ma.Findings[0].AmountKopecks != rub(20) {
		t.Errorf("находки магазина A: %+v", ma.Findings)
	}
	mb := byID[b].Margin
	if mb == nil || mb.GrossProfitKopecks != rub(500) || mb.SuspectRevenueKopecks != rub(100) || len(mb.Findings) != 1 ||
		mb.Findings[0].Kind != stores.FindingCostProbableError || mb.Findings[0].Lines != 1 || mb.Findings[0].AmountKopecks != rub(700) {
		t.Errorf("магазин B: %+v", mb)
	}
	if byID[third].Margin != nil {
		t.Errorf("у магазина без свёртки маржи быть не должно: %+v", byID[third].Margin)
	}
	tot := got.Margin
	if tot == nil || tot.RevenueCostedKopecks != rub(3500) || tot.CostKopecks != rub(2150) || tot.GrossProfitKopecks != rub(1350) ||
		tot.NoCostRevenueKopecks != rub(300) || tot.SuspectRevenueKopecks != rub(100) || len(tot.Findings) != 2 {
		t.Fatalf("итог: %+v", tot)
	}
	if tot.Findings[0].Kind != stores.FindingCostAbovePrice || tot.Findings[1].Kind != stores.FindingCostProbableError {
		t.Errorf("порядок находок итога: %+v", tot.Findings)
	}
	if tot.From == nil || tot.To == nil || tot.From.Time() != day(2025, 2, 3) || tot.To.Time() != day(2025, 3, 10) {
		t.Errorf("покрытие итога: %v %v", tot.From, tot.To)
	}
}

func TestMarginRespectsThePeriodWindow(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Окно")
	ctx := context.Background()
	ov, _ := svc.Overview(ctx, c.ID, "year", "2025", nil)
	a := ov.Stores[0].ID
	addMargin(t, db, c, a, day(2025, 4, 30), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(100), CostKopecks: rub(60)})
	addMargin(t, db, c, a, day(2025, 5, 1), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(200), CostKopecks: rub(120)})
	addMargin(t, db, c, a, day(2025, 5, 31), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(400), CostKopecks: rub(240)})
	addMargin(t, db, c, a, day(2025, 6, 1), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(800), CostKopecks: rub(480)})
	may, err := svc.Overview(ctx, c.ID, "month", "2025-05", nil)
	if err != nil {
		t.Fatal(err)
	}
	var row *stores.MarginView
	for _, r := range may.Stores {
		if r.ID == a {
			row = r.Margin
		}
	}
	if row == nil || row.RevenueCostedKopecks != rub(600) || row.CostKopecks != rub(360) || row.From.Time() != day(2025, 5, 1) || row.To.Time() != day(2025, 5, 31) {
		t.Fatalf("май: %+v", row)
	}
	// окно без свёртки: блока нет
	jan, err := svc.Overview(ctx, c.ID, "month", "2025-01", nil)
	if err != nil || jan.Margin != nil {
		t.Errorf("январь: %+v %v", jan.Margin, err)
	}
}

func TestMarginFollowsTheStoreSetAndNeverLeaksAnotherClient(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Набор свёртки")
	ctx := context.Background()
	ov, _ := svc.Overview(ctx, c.ID, "year", "2025", nil)
	a, b := ov.Stores[0].ID, ov.Stores[1].ID
	addMargin(t, db, c, a, day(2025, 5, 2), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(100), CostKopecks: rub(50)})
	addMargin(t, db, c, b, day(2025, 5, 2), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(1000), CostKopecks: rub(900)})
	one, err := svc.Overview(ctx, c.ID, "year", "2025", []uuid.UUID{a})
	if err != nil || one.Margin == nil || one.Margin.RevenueCostedKopecks != rub(100) || len(one.Stores) != 1 {
		t.Fatalf("набор из одного: %+v %v", one.Margin, err)
	}
	// набор из всех магазинов равен «Все магазины»
	var all []uuid.UUID
	for _, r := range ov.Stores {
		all = append(all, r.ID)
	}
	full, err := svc.Overview(ctx, c.ID, "year", "2025", all)
	plain, _ := svc.Overview(ctx, c.ID, "year", "2025", nil)
	if err != nil || full.Margin == nil || *full.Margin.MarginBps != *plain.Margin.MarginBps || full.Margin.GrossProfitKopecks != plain.Margin.GrossProfitKopecks {
		t.Errorf("полный набор и «Все магазины» разошлись: %+v %+v", full.Margin, plain.Margin)
	}
	// свёртка чужого клиента не попадает в отчёт
	other := testutil.CreateClient(t, db, "Чужой для свёртки", "")
	var os models.Store
	if err := db.Create(&models.Store{ClientID: other.ID, Code: "S1", Name: "Чужой магазин", Address: "ул. Тестовая, 1", AreaM2: 10, OpenedOn: day(2024, 1, 1), Origin: models.OriginInvented}).Error; err != nil {
		t.Fatal(err)
	}
	db.Where("client_id = ?", other.ID).First(&os)
	addMargin(t, db, other, os.ID, day(2025, 5, 2), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(7777), CostKopecks: rub(1)})
	again, _ := svc.Overview(ctx, c.ID, "year", "2025", nil)
	if again.Margin.RevenueCostedKopecks != rub(1100) {
		t.Errorf("свёртка чужого клиента попала в отчёт: %+v", again.Margin)
	}
	if _, err := svc.Store(ctx, c.ID, os.ID, "year", "2025"); err != stores.ErrUnknownStore {
		t.Errorf("чужой магазин: %v", err)
	}
}

func TestStoreCardCarriesTheMarginByMonth(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Помесячно")
	ctx := context.Background()
	ov, _ := svc.Overview(ctx, c.ID, "year", "2025", nil)
	a := ov.Stores[0].ID
	addMargin(t, db, c, a, day(2025, 3, 5), models.StoreMarginDay{Lines: 2, RevenueCostedKopecks: rub(100), CostKopecks: rub(40)})
	addMargin(t, db, c, a, day(2025, 3, 25), models.StoreMarginDay{Lines: 2, RevenueCostedKopecks: rub(100), CostKopecks: rub(60), RevenueNoCostKopecks: rub(50)})
	addMargin(t, db, c, a, day(2025, 5, 7), models.StoreMarginDay{Lines: 2, RevenueCostedKopecks: rub(300), CostKopecks: rub(150), SuspectLines: 1, RevenueSuspectKopecks: rub(10), CostSuspectKopecks: rub(90)})
	card, err := svc.Store(ctx, c.ID, a, "year", "2025")
	if err != nil {
		t.Fatal(err)
	}
	if card.Margin == nil || card.Margin.GrossProfitKopecks != rub(250) {
		t.Fatalf("карточка: %+v", card.Margin)
	}
	if len(card.MarginMonths) != 2 || card.MarginMonths[0].Month != "2025-03" || card.MarginMonths[1].Month != "2025-05" {
		t.Fatalf("месяцы: %+v", card.MarginMonths)
	}
	m3, m5 := card.MarginMonths[0], card.MarginMonths[1]
	if m3.RevenueCostedKopecks != rub(200) || m3.CostKopecks != rub(100) || m3.NoCostRevenueKopecks != rub(50) || *m3.MarginBps != 5000 || *m3.MarkupBps != 10000 {
		t.Errorf("март: %+v", m3)
	}
	if m3.From != nil || m3.To != nil {
		t.Errorf("у месяца покрытия нет: %v %v", m3.From, m3.To)
	}
	if m5.GrossProfitKopecks != rub(150) || len(m5.Findings) != 1 || m5.Findings[0].Kind != stores.FindingCostProbableError {
		t.Errorf("май: %+v", m5)
	}
	var sum int64
	for _, m := range card.MarginMonths {
		sum += m.GrossProfitKopecks
	}
	if sum != card.Margin.GrossProfitKopecks {
		t.Errorf("сумма месяцев %d, карточка %d", sum, card.Margin.GrossProfitKopecks)
	}
}

func TestStoreCardMarginMonthsOfAMonthRangeReachBackTwelveMonths(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Двенадцать")
	ctx := context.Background()
	ov, _ := svc.Overview(ctx, c.ID, "year", "2025", nil)
	a := ov.Stores[0].ID
	addMargin(t, db, c, a, day(2025, 5, 7), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(300), CostKopecks: rub(150)})
	addMargin(t, db, c, a, day(2025, 1, 7), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(100), CostKopecks: rub(50)})
	// граница окна: двенадцать месяцев включают июнь 2024 (одиннадцать месяцев до мая 2025), май 2024 уже не входит
	addMargin(t, db, c, a, day(2024, 6, 1), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(70), CostKopecks: rub(30)})
	addMargin(t, db, c, a, day(2024, 5, 31), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(999), CostKopecks: rub(1)})
	card, err := svc.Store(ctx, c.ID, a, "month", "2025-05")
	if err != nil {
		t.Fatal(err)
	}
	if card.Margin == nil || card.Margin.RevenueCostedKopecks != rub(300) {
		t.Fatalf("карточка за месяц: %+v", card.Margin)
	}
	if len(card.MarginMonths) != 3 || card.MarginMonths[0].Month != "2024-06" || card.MarginMonths[1].Month != "2025-01" || card.MarginMonths[2].Month != "2025-05" {
		t.Errorf("месяцы за двенадцать: %+v", card.MarginMonths)
	}
	// для года окно месяцев это сам год, без захода в прошлый
	year, err := svc.Store(ctx, c.ID, a, "year", "2025")
	if err != nil || len(year.MarginMonths) != 2 || year.MarginMonths[0].Month != "2025-01" {
		t.Errorf("месяцы года: %+v %v", year.MarginMonths, err)
	}
}

func TestMarginSummaryFollowsTheStoreWhenItIsDeleted(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Каскад")
	ctx := context.Background()
	ov, _ := svc.Overview(ctx, c.ID, "year", "2025", nil)
	addMargin(t, db, c, ov.Stores[0].ID, day(2025, 5, 7), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(300), CostKopecks: rub(150)})
	if err := db.Where("client_id = ?", c.ID).Delete(&models.Store{}).Error; err != nil {
		t.Fatal(err)
	}
	var n int64
	db.Model(&models.StoreMarginDay{}).Where("client_id = ?", c.ID).Count(&n)
	if n != 0 {
		t.Errorf("свёртка пережила магазины: %d", n)
	}
}

func TestStoreMarginDayIsUniquePerStoreAndDay(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Уникальность")
	ov, _ := svc.Overview(context.Background(), c.ID, "year", "2025", nil)
	m := models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: 1, CostKopecks: 1}
	addMargin(t, db, c, ov.Stores[0].ID, day(2025, 5, 7), m)
	m.ClientID, m.StoreID, m.Date, m.Origin = c.ID, ov.Stores[0].ID, day(2025, 5, 7), models.OriginInvented
	m.ID = uuid.Nil
	if err := db.Create(&m).Error; err == nil {
		t.Error("второй день того же магазина должен отвергаться")
	}
	neg := models.StoreMarginDay{ClientID: c.ID, StoreID: ov.Stores[1].ID, Date: day(2025, 5, 8), Lines: -1, Origin: models.OriginInvented}
	if err := db.Create(&neg).Error; err == nil {
		t.Error("отрицательное число строк должно отвергаться")
	}
}

// Последний день окна входит и в итог, и в месяцы карточки (граница включена с обеих сторон).
func TestStoreCardMarginMonthsIncludeTheLastDayOfTheWindow(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Последний день")
	ctx := context.Background()
	ov, _ := svc.Overview(ctx, c.ID, "year", "2025", nil)
	a := ov.Stores[0].ID
	last := ov.To.Time()
	addMargin(t, db, c, a, last, models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(100), CostKopecks: rub(40)})
	addMargin(t, db, c, a, last.AddDate(0, 0, 1), models.StoreMarginDay{Lines: 1, RevenueCostedKopecks: rub(5000), CostKopecks: rub(1)})
	card, err := svc.Store(ctx, c.ID, a, "year", "2025")
	if err != nil {
		t.Fatal(err)
	}
	if card.Margin == nil || card.Margin.RevenueCostedKopecks != rub(100) {
		t.Fatalf("итог карточки: %+v", card.Margin)
	}
	if len(card.MarginMonths) != 1 || card.MarginMonths[0].RevenueCostedKopecks != rub(100) || card.MarginMonths[0].Month != last.Format("2006-01") {
		t.Errorf("месяцы карточки: %+v (последний день окна %s)", card.MarginMonths, last.Format("2006-01-02"))
	}
}
