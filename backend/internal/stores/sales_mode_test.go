package stores_test

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/stores"
	"assistant-backend/internal/testutil"
)

// Магазины источника: выручка из продаж баз (sales_daily), расходов, прибыли, отделов и сотрудников по ним нет. Данные выдуманные.

type salesStore struct {
	models.Store
	src models.DataSource
}

func salesClient(t *testing.T, db *gorm.DB, name string) (models.Client, *stores.Service) {
	t.Helper()
	c := seed(t, db, name) // журнал: выручка и расходы 2025 года, их магазины источника использовать не должны
	if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: day(2025, 12, 31), BalanceKopecks: rub(1)}).Error; err != nil {
		t.Fatal(err)
	}
	return c, &stores.Service{DB: db, Reports: &reports.Service{DB: db}}
}

func addSalesStore(t *testing.T, db *gorm.DB, c models.Client, code string, opened time.Time, closed *time.Time) salesStore {
	t.Helper()
	st := models.Store{ClientID: c.ID, Code: code, Name: "Магазин " + code, OpenedOn: opened, ClosedOn: closed, Origin: models.OriginSource}
	if err := db.Create(&st).Error; err != nil {
		t.Fatal(err)
	}
	src := models.DataSource{ClientID: c.ID, StoreID: st.ID, Role: models.SourceRoleSales, Kind: models.SourceKindItem, Layout: "A", FirstDay: day(2025, 1, 1), LastDay: day(2025, 12, 31),
		SHA256: strings.Repeat(string(rune('a'+len(code))), 64), Lines: 1, Days: 1, Status: models.SourceStatusLoaded}
	if err := db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}
	return salesStore{Store: st, src: src}
}

func (s salesStore) sell(t *testing.T, db *gorm.DB, d time.Time, kopecks int64) {
	t.Helper()
	row := models.SalesDaily{ClientID: s.ClientID, StoreID: s.ID, SourceID: s.src.ID, Day: d, RevenueKopecks: kopecks, QtyMilli: 1000, Lines: 1}
	if err := db.Create(&row).Error; err != nil {
		t.Fatal(err)
	}
}

func rowOf(ov stores.OverviewReport, id uuid.UUID) (stores.StoreRow, bool) {
	for _, r := range ov.Stores {
		if r.ID == id {
			return r, true
		}
	}
	return stores.StoreRow{}, false
}

func TestSalesModeReadsRevenueFromSalesAndIgnoresTheLedger(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Продажи")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	b := addSalesStore(t, db, c, "S2", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 1, 5), rub(1000))
	a.sell(t, db, day(2025, 2, 6), rub(2000))
	a.sell(t, db, day(2025, 2, 7), -rub(150)) // возврат больше продаж дня: нетто может быть отрицательным
	b.sell(t, db, day(2025, 2, 6), rub(500))
	b.sell(t, db, day(2025, 12, 31), rub(700))

	ov, err := svc.Overview(context.Background(), c.ID, "year", "2025", nil)
	if err != nil {
		t.Fatal(err)
	}
	if ov.Method != stores.MethodSales || ov.Origin == "test" || !ov.HasSplit {
		t.Fatalf("способ %q, происхождение %q, разбивка %v", ov.Method, ov.Origin, ov.HasSplit)
	}
	ra, _ := rowOf(ov, a.ID)
	rb, _ := rowOf(ov, b.ID)
	if ra.RevenueKopecks != rub(2850) || rb.RevenueKopecks != rub(1200) || ov.Total.RevenueKopecks != rub(4050) {
		t.Fatalf("выручка: S1 %d, S2 %d, итог %d", ra.RevenueKopecks, rb.RevenueKopecks, ov.Total.RevenueKopecks)
	}
	for _, r := range ov.Stores {
		if r.ExpensesKopecks != 0 || r.ProfitKopecks != 0 || r.Employees != 0 {
			t.Errorf("магазин %s: расходы %d, прибыль %d, сотрудники %d", r.Code, r.ExpensesKopecks, r.ProfitKopecks, r.Employees)
		}
	}
	if ov.Total.ExpensesKopecks != 0 || ov.Total.ProfitKopecks != 0 || ov.SharedExpensesKopecks != 0 {
		t.Errorf("итог: расходы %d, прибыль %d, общие %d", ov.Total.ExpensesKopecks, ov.Total.ProfitKopecks, ov.SharedExpensesKopecks)
	}
	// столбцы по месяцам: выручка магазинов из продаж, не из журнала
	var feb, dec int64
	for _, m := range ov.Months {
		for _, p := range m.ByStore {
			switch m.Month {
			case "2025-02":
				feb += p.RevenueKopecks
			case "2025-12":
				dec += p.RevenueKopecks
			}
		}
	}
	if feb != rub(2350) || dec != rub(700) || len(ov.Months) != 3 {
		t.Errorf("месяцы: февраль %d, декабрь %d, всего %d", feb, dec, len(ov.Months))
	}
}

func TestSalesModeFollowsThePeriodWindow(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Окно")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	for _, d := range []time.Time{day(2025, 4, 30), day(2025, 5, 1), day(2025, 5, 31), day(2025, 6, 1)} {
		a.sell(t, db, d, rub(100))
	}
	may, err := svc.Overview(context.Background(), c.ID, "month", "2025-05", nil)
	if err != nil {
		t.Fatal(err)
	}
	r, ok := rowOf(may, a.ID)
	if !ok || r.RevenueKopecks != rub(200) || may.Total.RevenueKopecks != rub(200) {
		t.Fatalf("май: %+v %v", r, ok)
	}
}

func TestSalesModeHidesStoresWithoutData(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Без данных")
	ctx := context.Background()
	empty := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)

	dim, err := svc.Dimensions(ctx, c.ID)
	if err != nil || dim.HasSplit || len(dim.Stores) != 0 {
		t.Fatalf("справочники без данных: %+v %v", dim, err)
	}
	ov, err := svc.Overview(ctx, c.ID, "year", "2025", nil)
	if err != nil || ov.HasSplit || len(ov.Stores) != 0 || ov.Message == "" {
		t.Fatalf("обзор без данных: %+v %v", ov, err)
	}
	if _, err := svc.Store(ctx, c.ID, empty.ID, "year", "2025"); !errors.Is(err, stores.ErrUnknownStore) {
		t.Errorf("карточка магазина без данных: %v", err)
	}

	full := addSalesStore(t, db, c, "S2", day(2025, 1, 1), nil)
	full.sell(t, db, day(2025, 3, 3), rub(10))
	dim, err = svc.Dimensions(ctx, c.ID)
	if err != nil || !dim.HasSplit || len(dim.Stores) != 1 || dim.Stores[0].ID != full.ID || dim.Method != stores.MethodSales {
		t.Fatalf("справочники: %+v %v", dim, err)
	}
	if _, err := svc.Overview(ctx, c.ID, "year", "2025", []uuid.UUID{empty.ID}); !errors.Is(err, stores.ErrUnknownStore) {
		t.Errorf("фильтр по магазину без данных: %v", err)
	}
}

func TestSalesModeShowsWhereTheDataEnds(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Данные до")
	ctx := context.Background()
	full := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	short := addSalesStore(t, db, c, "S2", day(2025, 1, 1), nil)
	closedEarly := addSalesStore(t, db, c, "S3", day(2025, 1, 1), ptrTime(day(2025, 7, 1)))
	notOpened := addSalesStore(t, db, c, "S4", day(2025, 12, 1), nil)
	closedInWindow := addSalesStore(t, db, c, "S5", day(2025, 1, 1), ptrTime(day(2025, 12, 15)))
	closedInWindow.sell(t, db, day(2025, 6, 20), rub(5))
	for _, d := range []time.Time{day(2025, 6, 20), day(2025, 12, 31)} {
		full.sell(t, db, d, rub(100))
	}
	short.sell(t, db, day(2025, 6, 20), rub(50))
	closedEarly.sell(t, db, day(2025, 6, 30), rub(30))
	notOpened.sell(t, db, day(2025, 12, 31), rub(1))

	year, err := svc.Overview(ctx, c.ID, "year", "2025", nil)
	if err != nil {
		t.Fatal(err)
	}
	rf, _ := rowOf(year, full.ID)
	rs, _ := rowOf(year, short.ID)
	if rf.DataUntil != nil {
		t.Errorf("магазин с данными до конца окна: %v", rf.DataUntil)
	}
	if rs.DataUntil == nil || rs.DataUntil.Time() != day(2025, 6, 20) {
		t.Errorf("магазин с короткими данными: %v", rs.DataUntil)
	}
	rc, _ := rowOf(year, closedEarly.ID)
	if rc.DataUntil == nil || rc.DataUntil.Time() != day(2025, 6, 30) {
		t.Errorf("закрытый магазин за год: %v", rc.DataUntil)
	}

	dec, err := svc.Overview(ctx, c.ID, "month", "2025-12", nil)
	if err != nil {
		t.Fatal(err)
	}
	r2, ok := rowOf(dec, short.ID)
	if !ok || r2.RevenueKopecks != 0 || r2.DataUntil == nil || r2.DataUntil.Time() != day(2025, 6, 20) {
		t.Errorf("работающий магазин, данные которого кончились до окна, должен остаться в списке: %+v %v", r2, ok)
	}
	if _, ok := rowOf(dec, closedEarly.ID); ok {
		t.Error("магазин, закрытый до окна, показан")
	}
	if r, ok := rowOf(dec, closedInWindow.ID); !ok || r.DataUntil == nil || r.DataUntil.Time() != day(2025, 6, 20) {
		t.Errorf("магазин, закрытый внутри окна, с данными до окна: %+v %v", r, ok)
	}
	if r, ok := rowOf(dec, notOpened.ID); !ok || r.RevenueKopecks != rub(1) || r.DataUntil != nil {
		t.Errorf("магазин, открытый в окне: %+v %v", r, ok)
	}
	if dec.Total.RevenueKopecks != rub(101) { // продажи S1 и S4 в окне
		t.Errorf("итог декабря: %d", dec.Total.RevenueKopecks)
	}

	// окно до открытия магазина: данных там нет, строки нет
	mar, err := svc.Overview(ctx, c.ID, "month", "2025-03", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := rowOf(mar, notOpened.ID); ok {
		t.Error("магазин, не открытый в окне и без данных до него, показан")
	}
}

func ptrTime(t time.Time) *time.Time { return &t }

func TestSalesModeCardHasNoExpensesAndKeepsMargin(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Карточка")
	ctx := context.Background()
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 3, 3), rub(1000))
	a.sell(t, db, day(2025, 3, 4), rub(500))
	m := models.StoreMarginDay{Lines: 2, RevenueCostedKopecks: rub(1500), CostKopecks: rub(900), Origin: models.OriginSource, SourceID: &a.src.ID}
	m.ClientID, m.StoreID, m.Date = c.ID, a.ID, day(2025, 3, 4)
	if err := db.Create(&m).Error; err != nil {
		t.Fatal(err)
	}

	// разбивка расходов по магазину, если она вдруг есть в базе, у магазина источника не читается
	exp := models.Expense{ClientID: c.ID, Date: day(2025, 3, 5), Category: "Аренда", AmountKopecks: rub(700)}
	if err := db.Create(&exp).Error; err != nil {
		t.Fatal(err)
	}
	dept := models.Department{ClientID: c.ID, Code: "D1", Kind: "store", Name: "Отдел", StoreID: &a.ID, Origin: models.OriginInvented}
	if err := db.Create(&dept).Error; err != nil {
		t.Fatal(err)
	}
	alloc := models.ExpenseAllocation{ClientID: c.ID, ExpenseID: exp.ID, StoreID: &a.ID, DepartmentID: dept.ID, AmountKopecks: rub(700), Origin: models.OriginAllocated}
	if err := db.Create(&alloc).Error; err != nil {
		t.Fatal(err)
	}

	card, err := svc.Store(ctx, c.ID, a.ID, "year", "2025")
	if err != nil {
		t.Fatal(err)
	}
	if card.Method != stores.MethodSales || card.Origin == "test" || card.RevenueKopecks != rub(1500) {
		t.Fatalf("карточка: способ %q, происхождение %q, выручка %d", card.Method, card.Origin, card.RevenueKopecks)
	}
	if card.ExpensesKopecks != 0 || card.ProfitKopecks != 0 || card.Employees != 0 || len(card.Categories) != 0 ||
		card.Compare.RevenuePerM2Kopecks != 0 || card.Compare.StoresInAverage != 0 {
		t.Errorf("расходов, прибыли, сотрудников и сравнения быть не должно: %+v", card)
	}
	if card.Margin == nil || card.Margin.GrossProfitKopecks != rub(600) || len(card.MarginMonths) != 1 {
		t.Errorf("валовая прибыль: %+v, месяцев %d", card.Margin, len(card.MarginMonths))
	}
	if card.DataUntil == nil || card.DataUntil.Time() != day(2025, 3, 4) {
		t.Errorf("данные до: %v", card.DataUntil)
	}
	raw := toJSON(t, card)
	if !strings.Contains(raw, `"method":"sales"`) || !strings.Contains(raw, `"data_until":"2025-03-04"`) {
		t.Errorf("JSON карточки: %s", raw)
	}
}

func TestSalesModeHasNoEmployeesScreen(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Сотрудники")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 3, 3), rub(10))
	emp, err := svc.Employees(context.Background(), c.ID, "", nil, "", "")
	if err != nil || emp.HasSplit || emp.Placeholder == nil || emp.Message != "" || len(emp.Employees) != 0 {
		t.Fatalf("сотрудники при продажах: %+v %v", emp, err)
	}
}

func TestSalesModeFilterAndIsolation(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Фильтр")
	other, _ := salesClient(t, db, "Чужой")
	ctx := context.Background()
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	b := addSalesStore(t, db, c, "S2", day(2025, 1, 1), nil)
	x := addSalesStore(t, db, other, "S1", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 3, 3), rub(100))
	b.sell(t, db, day(2025, 3, 3), rub(40))
	x.sell(t, db, day(2025, 3, 3), rub(9999))

	all, _ := svc.Overview(ctx, c.ID, "year", "2025", nil)
	if all.Total.RevenueKopecks != rub(140) || len(all.Stores) != 2 {
		t.Fatalf("все магазины: %d, строк %d (чужие продажи не должны попасть)", all.Total.RevenueKopecks, len(all.Stores))
	}
	one, err := svc.Overview(ctx, c.ID, "year", "2025", []uuid.UUID{a.ID})
	if err != nil || !one.Filtered || one.Total.RevenueKopecks != rub(100) || len(one.Stores) != 1 {
		t.Fatalf("один магазин: %+v %v", one.Total, err)
	}
	both, err := svc.Overview(ctx, c.ID, "year", "2025", []uuid.UUID{a.ID, b.ID})
	if err != nil || both.Filtered || both.Total.RevenueKopecks != all.Total.RevenueKopecks {
		t.Fatalf("набор из всех магазинов равен «Все магазины»: %+v %v", both.Total, err)
	}
	if _, err := svc.Overview(ctx, c.ID, "year", "2025", []uuid.UUID{x.ID}); !errors.Is(err, stores.ErrUnknownStore) {
		t.Errorf("чужой магазин в фильтре: %v", err)
	}
	if _, err := svc.Store(ctx, c.ID, x.ID, "year", "2025"); !errors.Is(err, stores.ErrUnknownStore) {
		t.Errorf("чужая карточка: %v", err)
	}
}

// У клиента с разбивкой правилом всё прежнее: способ «allocated», метка «тест», расходы и сотрудники есть, данных до нет.
func TestAllocatedModeIsUnchanged(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Правило")
	ctx := context.Background()
	ov, err := svc.Overview(ctx, c.ID, "year", "2025", nil)
	if err != nil {
		t.Fatal(err)
	}
	if ov.Method != stores.MethodAllocated || ov.Origin != "test" || ov.Total.ExpensesKopecks == 0 || ov.SharedExpensesKopecks == 0 {
		t.Fatalf("обзор: способ %q, происхождение %q, расходы %d", ov.Method, ov.Origin, ov.Total.ExpensesKopecks)
	}
	for _, r := range ov.Stores {
		if r.DataUntil != nil {
			t.Errorf("магазин %s: данные до у клиента без продаж: %v", r.Code, r.DataUntil)
		}
	}
	dim, _ := svc.Dimensions(ctx, c.ID)
	card, err := svc.Store(ctx, c.ID, ov.Stores[0].ID, "year", "2025")
	if err != nil || dim.Method != stores.MethodAllocated || card.Method != stores.MethodAllocated || len(card.Categories) == 0 || card.Origin != "test" {
		t.Fatalf("справочники %q, карточка %q, статей %d: %v", dim.Method, card.Method, len(card.Categories), err)
	}
}

// Продажи раньше даты открытия, которую задал владелец: в окне до открытия магазин не показывается, даже если данные кончились до окна.
func TestSalesModeDoesNotShowAStoreBeforeItsOpeningDate(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "До открытия")
	ctx := context.Background()
	late := addSalesStore(t, db, c, "S1", day(2025, 12, 1), nil)
	late.sell(t, db, day(2025, 2, 1), rub(10))
	other := addSalesStore(t, db, c, "S2", day(2025, 1, 1), nil)
	other.sell(t, db, day(2025, 3, 3), rub(20))
	mar, err := svc.Overview(ctx, c.ID, "month", "2025-03", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := rowOf(mar, late.ID); ok {
		t.Error("магазин показан в окне до даты открытия")
	}
	if _, ok := rowOf(mar, other.ID); !ok {
		t.Error("работающий магазин пропал")
	}
}
