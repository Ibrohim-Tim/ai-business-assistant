package stores_test

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/stores"
	"assistant-backend/internal/testutil"
)

// Выручка магазина по кассе ОФД (шаг S4 плана shift-revenue.md). Данные выдуманные: «Касса 1», «Касса 2», суммы условные.

func keyOf(c byte) string { return strings.Repeat(string(c), 64) }

// register — касса магазина: источник смен для внешних ключей и набор дней.
type register struct {
	st  salesStore
	key string
	src models.ShiftSource
}

// addRegister создаёт кассу магазина; bound — подтверждена ли связка владельцем (без неё выручка кассы не показывается).
func addRegister(t *testing.T, db *gorm.DB, st salesStore, key byte, bound bool) register {
	t.Helper()
	src := models.ShiftSource{ClientID: st.ClientID, StoreID: st.ID, KeyHash: keyOf(key), FirstDay: day(2025, 1, 1), LastDay: day(2025, 12, 31),
		SHA256: strings.Repeat(string(rune('a'+int(key)%20)), 63) + string(rune('0'+int(key)%10)), Shifts: 1, Days: 1, Status: models.SourceStatusLoaded}
	if err := db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}
	if bound {
		if err := db.Create(&models.RegisterBinding{ClientID: st.ClientID, StoreID: st.ID, KeyHash: keyOf(key)}).Error; err != nil {
			t.Fatal(err)
		}
	}
	return register{st: st, key: keyOf(key), src: src}
}

// shift записывает день смен: наличные и безналичные в рублях.
func (r register) shift(t *testing.T, db *gorm.DB, d time.Time, cash, card int64) {
	t.Helper()
	row := models.ShiftDaily{ClientID: r.st.ClientID, StoreID: r.st.ID, KeyHash: r.key, Day: d, SourceID: r.src.ID, CashKopecks: rub(cash), CardKopecks: rub(card),
		TotalKopecks: rub(cash + card), Receipts: 10, Shifts: 1}
	if err := db.Create(&row).Error; err != nil {
		t.Fatal(err)
	}
}

func overview(t *testing.T, svc *stores.Service, c models.Client, rng, period string, only []uuid.UUID) stores.OverviewReport {
	t.Helper()
	ov, err := svc.Overview(context.Background(), c.ID, rng, period, only)
	if err != nil {
		t.Fatal(err)
	}
	return ov
}

func TestOverviewShowsTheRegisterRevenueNextToTheSalesRevenue(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Касса рядом")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	b := addSalesStore(t, db, c, "S2", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 3, 5), rub(900))
	b.sell(t, db, day(2025, 3, 5), rub(400))
	ra := addRegister(t, db, a, 1, true)
	ra.shift(t, db, day(2025, 3, 5), 600, 300)
	ra.shift(t, db, day(2025, 3, 6), 100, 50)
	rb := addRegister(t, db, b, 2, true)
	rb.shift(t, db, day(2025, 3, 5), 250, 150)

	ov := overview(t, svc, c, "year", "2025", nil)
	r1, _ := rowOf(ov, a.ID)
	r2, _ := rowOf(ov, b.ID)
	if r1.RevenueKopecks != rub(900) || r2.RevenueKopecks != rub(400) {
		t.Fatalf("выручка по продажам не должна зависеть от кассы: %d %d", r1.RevenueKopecks, r2.RevenueKopecks)
	}
	if r1.Register == nil || r1.Register.CashKopecks != rub(700) || r1.Register.CardKopecks != rub(350) || r1.Register.TotalKopecks != rub(1050) || r1.Register.SalesMissing {
		t.Fatalf("касса S1: %+v", r1.Register)
	}
	if r2.Register == nil || r2.Register.TotalKopecks != rub(400) || r2.Register.CashKopecks != rub(250) || r2.Register.CardKopecks != rub(150) {
		t.Fatalf("касса S2: %+v", r2.Register)
	}
	if ov.Register == nil || ov.Register.TotalKopecks != rub(1450) || ov.Register.CashKopecks != rub(950) || ov.Register.CardKopecks != rub(500) {
		t.Fatalf("итог по кассе: %+v", ov.Register)
	}
	if ov.Total.RevenueKopecks != rub(1300) {
		t.Errorf("итог выручки по продажам не складывается с кассой: %d", ov.Total.RevenueKopecks)
	}
	if r1.Margin != nil || ov.Margin != nil {
		t.Error("маржи по кассе нет")
	}
}

func TestARegisterWithoutAConfirmedBindingIsNeverShown(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Без связки")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 3, 5), rub(900))
	free := addRegister(t, db, a, 1, false)
	free.shift(t, db, day(2025, 3, 5), 600, 300)
	// связка есть у другой кассы, а не у этой: чужая связка выручку кассы без связи не открывает
	other := addRegister(t, db, a, 2, true)
	_ = other

	ov := overview(t, svc, c, "year", "2025", nil)
	r, _ := rowOf(ov, a.ID)
	if r.Register != nil || ov.Register != nil {
		t.Fatalf("касса без связи показана: %+v %+v", r.Register, ov.Register)
	}
	for _, m := range ov.Months {
		for _, p := range m.ByStore {
			if p.RegisterKopecks != 0 {
				t.Errorf("месяц %s: выручка кассы без связи в столбцах", m.Month)
			}
		}
	}
	card, err := svc.Store(context.Background(), c.ID, a.ID, "year", "2025")
	if err != nil || card.Register != nil || len(card.RegisterMonths) != 0 {
		t.Errorf("карточка: %+v %v", card.Register, err)
	}
	// связка той же кассы у другого магазина не в счёт: у магазина a она не подтверждена
	b := addSalesStore(t, db, c, "S2", day(2025, 1, 1), nil)
	b.sell(t, db, day(2025, 3, 5), rub(10))
	if err := db.Create(&models.RegisterBinding{ClientID: c.ID, StoreID: b.ID, KeyHash: keyOf(1)}).Error; err != nil {
		t.Fatal(err)
	}
	ov = overview(t, svc, c, "year", "2025", nil)
	if r, _ := rowOf(ov, a.ID); r.Register != nil {
		t.Errorf("связка кассы с другим магазином открыла выручку: %+v", r.Register)
	}
}

func TestAStoreWithOnlyRegisterDaysIsShownWithZeroSalesAndAMissingSalesMark(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Только касса")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 3, 5), rub(900))
	b := addSalesStore(t, db, c, "S2", day(2025, 1, 1), nil) // продаж нет совсем
	rb := addRegister(t, db, b, 2, true)
	rb.shift(t, db, day(2025, 4, 1), 300, 200)

	dim, err := svc.Dimensions(context.Background(), c.ID)
	if err != nil || len(dim.Stores) != 2 {
		t.Fatalf("справочник должен содержать магазин с одной кассой: %+v %v", dim.Stores, err)
	}
	ov := overview(t, svc, c, "year", "2025", nil)
	r, ok := rowOf(ov, b.ID)
	if !ok || r.RevenueKopecks != 0 || r.Register == nil || r.Register.TotalKopecks != rub(500) || !r.Register.SalesMissing {
		t.Fatalf("магазин только с кассой: %+v %v", r, ok)
	}
	ra, _ := rowOf(ov, a.ID)
	if ra.Register != nil {
		t.Errorf("у магазина без смен кассы нет: %+v", ra.Register)
	}
	card, err := svc.Store(context.Background(), c.ID, b.ID, "year", "2025")
	if err != nil || card.Register == nil || !card.Register.SalesMissing || card.RevenueKopecks != 0 || card.Margin != nil {
		t.Fatalf("карточка: %+v %v", card, err)
	}
}

func TestARegisterWithoutSalesDaysInTheWindowButWithSalesElsewhereIsMissingSales(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Нет продаж в окне")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 3, 5), rub(900)) // продажи только в марте
	ra := addRegister(t, db, a, 1, true)
	ra.shift(t, db, day(2025, 3, 5), 600, 300)
	ra.shift(t, db, day(2025, 7, 5), 100, 100)

	mar := overview(t, svc, c, "month", "2025-03", nil)
	if r, _ := rowOf(mar, a.ID); r.Register == nil || r.Register.SalesMissing || r.Register.TotalKopecks != rub(900) {
		t.Errorf("март: %+v", r.Register)
	}
	jul := overview(t, svc, c, "month", "2025-07", nil)
	r, ok := rowOf(jul, a.ID)
	if !ok || r.RevenueKopecks != 0 || r.Register == nil || !r.Register.SalesMissing || r.Register.TotalKopecks != rub(200) {
		t.Fatalf("июль: %+v %v", r, ok)
	}
}

func TestRegisterDataUntilIsSetOnlyWhenTheShiftsEndBeforeTheWindowEnd(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Данные до")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 5, 31), rub(10))
	ra := addRegister(t, db, a, 1, true)
	ra.shift(t, db, day(2025, 5, 20), 100, 0)

	ov := overview(t, svc, c, "month", "2025-05", nil)
	r, _ := rowOf(ov, a.ID)
	if r.Register == nil || r.Register.DataUntil == nil || r.Register.DataUntil.Time() != day(2025, 5, 20) {
		t.Fatalf("смены кончаются 20 мая: %+v", r.Register)
	}
	ra.shift(t, db, day(2025, 5, 31), 100, 0) // последний день окна
	ov = overview(t, svc, c, "month", "2025-05", nil)
	if r, _ = rowOf(ov, a.ID); r.Register == nil || r.Register.DataUntil != nil {
		t.Errorf("смены доходят до конца окна: %+v", r.Register)
	}
	// смены после окна не считаются концом данных окна и не попадают в сумму
	ra.shift(t, db, day(2025, 6, 10), 999, 0)
	ov = overview(t, svc, c, "month", "2025-05", nil)
	if r, _ = rowOf(ov, a.ID); r.Register == nil || r.Register.TotalKopecks != rub(200) || r.Register.DataUntil != nil {
		t.Errorf("смены после окна: %+v", r.Register)
	}
}

func TestRegisterMonthsAreMergedIntoTheChartMonthsAndFollowTheFilter(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Столбцы")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	b := addSalesStore(t, db, c, "S2", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 2, 6), rub(100))
	b.sell(t, db, day(2025, 2, 6), rub(50))
	ra := addRegister(t, db, a, 1, true)
	ra.shift(t, db, day(2025, 2, 6), 30, 20) // месяц с продажами
	ra.shift(t, db, day(2025, 9, 6), 70, 30) // месяц только с кассой, раньше и позже месяцев с продажами нет
	ra.shift(t, db, day(2025, 1, 20), 10, 0) // месяц только с кассой, раньше месяцев с продажами
	rb := addRegister(t, db, b, 2, true)
	rb.shift(t, db, day(2025, 9, 7), 5, 5)
	ra.shift(t, db, day(2024, 12, 31), 777, 0) // до окна года: в столбцы 2025 года не входит

	ov := overview(t, svc, c, "year", "2025", nil)
	var months []string
	got := map[string]map[uuid.UUID][2]int64{}
	for _, m := range ov.Months {
		months = append(months, m.Month)
		got[m.Month] = map[uuid.UUID][2]int64{}
		for _, p := range m.ByStore {
			got[m.Month][p.StoreID] = [2]int64{p.RevenueKopecks, p.RegisterKopecks}
		}
	}
	if strings.Join(months, " ") != "2025-01 2025-02 2025-09" {
		t.Fatalf("месяцы по возрастанию: %v", months)
	}
	if got["2025-02"][a.ID] != [2]int64{rub(100), rub(50)} || got["2025-02"][b.ID] != [2]int64{rub(50), 0} {
		t.Errorf("февраль: %v", got["2025-02"])
	}
	if got["2025-01"][a.ID] != [2]int64{0, rub(10)} || got["2025-09"][a.ID] != [2]int64{0, rub(100)} || got["2025-09"][b.ID] != [2]int64{0, rub(10)} {
		t.Errorf("месяцы без продаж: %v %v", got["2025-01"], got["2025-09"])
	}
	// фильтр по магазину
	only := overview(t, svc, c, "year", "2025", []uuid.UUID{b.ID})
	for _, m := range only.Months {
		for _, p := range m.ByStore {
			if p.StoreID != b.ID {
				t.Errorf("месяц %s: чужой магазин в фильтре", m.Month)
			}
		}
	}
	if only.Register == nil || only.Register.TotalKopecks != rub(10) || len(only.Stores) != 1 {
		t.Errorf("итог по кассе при фильтре: %+v", only.Register)
	}
}

func TestStoreCardListsRegisterMonthsWithTheMissingSalesMark(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Месяцы карточки")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 2, 6), rub(100))
	ra := addRegister(t, db, a, 1, true)
	ra.shift(t, db, day(2025, 8, 3), 70, 30)
	ra.shift(t, db, day(2025, 2, 6), 30, 20)
	ra.shift(t, db, day(2025, 2, 7), 10, 0)

	card, err := svc.Store(context.Background(), c.ID, a.ID, "year", "2025")
	if err != nil || len(card.RegisterMonths) != 2 {
		t.Fatalf("месяцы: %+v %v", card.RegisterMonths, err)
	}
	feb, aug := card.RegisterMonths[0], card.RegisterMonths[1]
	if feb.Month != "2025-02" || feb.CashKopecks != rub(40) || feb.CardKopecks != rub(20) || feb.TotalKopecks != rub(60) || feb.SalesMissing {
		t.Errorf("февраль: %+v", feb)
	}
	if aug.Month != "2025-08" || aug.CashKopecks != rub(70) || aug.CardKopecks != rub(30) || aug.TotalKopecks != rub(100) || !aug.SalesMissing {
		t.Errorf("август: %+v", aug)
	}
	if card.Register == nil || card.Register.TotalKopecks != rub(160) {
		t.Errorf("итог окна: %+v", card.Register)
	}
	// окно «месяц» даёт двенадцать месяцев до него включительно: мартовское окно видит февраль, но не август следующего
	mar, err := svc.Store(context.Background(), c.ID, a.ID, "month", "2025-03")
	if err != nil || len(mar.RegisterMonths) != 1 || mar.RegisterMonths[0].Month != "2025-02" {
		t.Fatalf("месяцы окна «месяц»: %+v %v", mar.RegisterMonths, err)
	}
}

func TestRegisterRevenueOfOneClientIsNotShownToAnother(t *testing.T) {
	db := testutil.NewDB(t)
	c1, svc := salesClient(t, db, "Клиент 1")
	c2, _ := salesClient(t, db, "Клиент 2")
	a1 := addSalesStore(t, db, c1, "S1", day(2025, 1, 1), nil)
	a2 := addSalesStore(t, db, c2, "S1", day(2025, 1, 1), nil)
	a1.sell(t, db, day(2025, 3, 5), rub(10))
	a2.sell(t, db, day(2025, 3, 5), rub(10))
	addRegister(t, db, a1, 1, true).shift(t, db, day(2025, 3, 5), 600, 300)

	ov := overview(t, svc, c2, "year", "2025", nil)
	r, _ := rowOf(ov, a2.ID)
	if r.Register != nil || ov.Register != nil {
		t.Errorf("касса другого клиента: %+v %+v", r.Register, ov.Register)
	}
	if _, err := svc.Store(context.Background(), c2.ID, a1.ID, "year", "2025"); err == nil {
		t.Error("магазин другого клиента недоступен")
	}
}

func TestAnAllocatedClientHasNoRegisterFieldsEvenWithShiftRows(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Разбивка правилом")
	var st models.Store
	if err := db.Where("client_id = ?", c.ID).First(&st).Error; err != nil {
		t.Fatal(err)
	}
	// строки смен у клиента разбивки правилом читать некому: способ allocated кассу не читает
	src := models.ShiftSource{ClientID: c.ID, StoreID: st.ID, KeyHash: keyOf(1), FirstDay: day(2025, 3, 1), LastDay: day(2025, 3, 5), SHA256: keyOf(9), Shifts: 1, Days: 1, Status: models.SourceStatusLoaded}
	if err := db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.RegisterBinding{ClientID: c.ID, StoreID: st.ID, KeyHash: keyOf(1)}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.ShiftDaily{ClientID: c.ID, StoreID: st.ID, KeyHash: keyOf(1), Day: day(2025, 3, 5), SourceID: src.ID, CashKopecks: 1, TotalKopecks: 1, Receipts: 1, Shifts: 1}).Error; err != nil {
		t.Fatal(err)
	}
	ov, err := svc.Overview(context.Background(), c.ID, "year", "2025", nil)
	if err != nil || ov.Method != stores.MethodAllocated || ov.Register != nil {
		t.Fatalf("итог: %+v %v", ov.Register, err)
	}
	for _, r := range ov.Stores {
		if r.Register != nil {
			t.Errorf("магазин %s: касса при разбивке правилом", r.Code)
		}
	}
	for _, m := range ov.Months {
		for _, p := range m.ByStore {
			if p.RegisterKopecks != 0 {
				t.Errorf("месяц %s: касса при разбивке правилом", m.Month)
			}
		}
	}
	card, err := svc.Store(context.Background(), c.ID, st.ID, "year", "2025")
	if err != nil || card.Register != nil || len(card.RegisterMonths) != 0 {
		t.Errorf("карточка: %+v %v", card.Register, err)
	}
}

// Строки с рассогласованным клиентом (связка или день другого клиента на магазине этого) не должны попадать в выручку: защита держится на client_id
// в запросах, а не только на уникальности идентификаторов магазинов.
func TestRegisterRowsOfAnotherClientOnThisClientsStoreAreNotCounted(t *testing.T) {
	db := testutil.NewDB(t)
	c1, svc := salesClient(t, db, "Клиент 1")
	c2, _ := salesClient(t, db, "Клиент 2")
	a := addSalesStore(t, db, c1, "S1", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 3, 5), rub(10))
	onlyAlien := addSalesStore(t, db, c1, "S2", day(2025, 1, 1), nil) // продаж нет: показывается только если у него есть своя касса

	// день клиента 1 без его связки; связка есть только у клиента 2 на тех же магазине и ключе
	own := addRegister(t, db, a, 1, false)
	own.shift(t, db, day(2025, 3, 5), 600, 300)
	if err := db.Create(&models.RegisterBinding{ClientID: c2.ID, StoreID: a.ID, KeyHash: keyOf(1)}).Error; err != nil {
		t.Fatal(err)
	}
	// день и связка клиента 2 на магазине клиента 1
	alienSrc := models.ShiftSource{ClientID: c2.ID, StoreID: onlyAlien.ID, KeyHash: keyOf(7), FirstDay: day(2025, 1, 1), LastDay: day(2025, 12, 31), SHA256: strings.Repeat("e", 64), Shifts: 1, Days: 1, Status: models.SourceStatusLoaded}
	if err := db.Create(&alienSrc).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.RegisterBinding{ClientID: c2.ID, StoreID: onlyAlien.ID, KeyHash: keyOf(7)}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.ShiftDaily{ClientID: c2.ID, StoreID: onlyAlien.ID, KeyHash: keyOf(7), Day: day(2025, 3, 5), SourceID: alienSrc.ID, CashKopecks: rub(500), TotalKopecks: rub(500), Receipts: 1, Shifts: 1}).Error; err != nil {
		t.Fatal(err)
	}
	alienOnA := models.ShiftDaily{ClientID: c2.ID, StoreID: a.ID, KeyHash: keyOf(1), Day: day(2025, 3, 6), SourceID: own.src.ID, CashKopecks: rub(900), TotalKopecks: rub(900), Receipts: 1, Shifts: 1}
	if err := db.Create(&alienOnA).Error; err != nil {
		t.Fatal(err)
	}

	ov := overview(t, svc, c1, "year", "2025", nil)
	if r, _ := rowOf(ov, a.ID); r.Register != nil {
		t.Errorf("связка другого клиента открыла кассу: %+v", r.Register)
	}
	if _, ok := rowOf(ov, onlyAlien.ID); ok {
		t.Error("магазин, у которого есть только чужие смены, показан")
	}
	if ov.Register != nil {
		t.Errorf("итог по кассе из чужих строк: %+v", ov.Register)
	}
	dim, err := svc.Dimensions(context.Background(), c1.ID)
	if err != nil {
		t.Fatal(err)
	}
	for _, v := range dim.Stores {
		if v.ID == onlyAlien.ID {
			t.Error("магазин, у которого есть только чужие смены, попал в справочник магазинов")
		}
	}
	card, err := svc.Store(context.Background(), c1.ID, a.ID, "year", "2025")
	if err != nil || card.Register != nil || len(card.RegisterMonths) != 0 {
		t.Errorf("карточка: %+v %v", card.Register, err)
	}
}

// Магазин без продаж, у которого смены есть, но касса не связана, в списке не показывается.
func TestAStoreWithOnlyUnboundRegisterDaysIsNotListed(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Только несвязанная")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	b := addSalesStore(t, db, c, "S2", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 3, 5), rub(10))
	addRegister(t, db, b, 2, false).shift(t, db, day(2025, 3, 5), 100, 50)
	ov := overview(t, svc, c, "year", "2025", nil)
	if _, ok := rowOf(ov, b.ID); ok {
		t.Error("магазин с несвязанной кассой и без продаж показан")
	}
	if _, ok := rowOf(ov, a.ID); !ok {
		t.Error("магазин с продажами пропал")
	}
	dim, err := svc.Dimensions(context.Background(), c.ID)
	if err != nil {
		t.Fatal(err)
	}
	for _, v := range dim.Stores {
		if v.ID == b.ID {
			t.Error("магазин с несвязанной кассой и без продаж попал в справочник магазинов")
		}
	}
	if len(dim.Stores) != 1 {
		t.Errorf("справочник: %+v", dim.Stores)
	}
}

// Окно «месяц» читает ровно двенадцать месяцев: первый день месяца двенадцатью месяцами раньше (включая его) виден, месяц до него нет.
func TestStoreCardMonthWindowReadsExactlyTwelveMonthsOfRegisterDays(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Окно месяцев")
	a := addSalesStore(t, db, c, "S1", day(2024, 1, 1), nil)
	a.sell(t, db, day(2025, 3, 5), rub(10))
	r := addRegister(t, db, a, 1, true)
	r.shift(t, db, day(2024, 3, 31), 5, 5) // двенадцать с лишним месяцев назад: вне окна
	r.shift(t, db, day(2024, 4, 1), 20, 10)
	r.shift(t, db, day(2025, 3, 31), 40, 10)
	card, err := svc.Store(context.Background(), c.ID, a.ID, "month", "2025-03")
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	for _, m := range card.RegisterMonths {
		got = append(got, m.Month)
	}
	if len(got) != 2 || got[0] != "2024-04" || got[1] != "2025-03" {
		t.Errorf("месяцы окна: %v", got)
	}
}

// Месяц, в котором продажи загружены, но их сумма равна нулю, остаётся месяцем с продажами: подпись «товарных продаж нет» не ставится.
func TestAStoreWithZeroSalesRevenueStillHasSalesForTheMissingMark(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Нулевые продажи")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 3, 5), 0)
	addRegister(t, db, a, 1, true).shift(t, db, day(2025, 3, 5), 100, 50)
	ov := overview(t, svc, c, "year", "2025", nil)
	r, ok := rowOf(ov, a.ID)
	if !ok || r.Register == nil || r.Register.SalesMissing {
		t.Errorf("загруженные продажи с нулевой суммой: %+v %v", r.Register, ok)
	}
}

// Продажи другого магазина и продажи вне окна не снимают подпись «товарных продаж нет» у месяца кассы.
func TestRegisterMonthIsMissingSalesWhenOnlyAnotherStoreOrAnotherPeriodSells(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Чужие продажи")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	b := addSalesStore(t, db, c, "S2", day(2025, 1, 1), nil)
	b.sell(t, db, day(2025, 3, 5), rub(10)) // продаёт другой магазин
	a.sell(t, db, day(2025, 5, 5), rub(10)) // свои продажи в другом месяце
	addRegister(t, db, a, 1, true).shift(t, db, day(2025, 3, 5), 100, 50)
	card, err := svc.Store(context.Background(), c.ID, a.ID, "year", "2025")
	if err != nil || len(card.RegisterMonths) != 1 || !card.RegisterMonths[0].SalesMissing {
		t.Errorf("месяц кассы без своих продаж: %+v %v", card.RegisterMonths, err)
	}
}

// Продажи, загруженные после конца окна (позже даты данных), не снимают подпись «товарных продаж нет» у месяца кассы внутри окна.
func TestRegisterMonthIsMissingSalesWhenSalesFallAfterTheWindowEnd(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "После окна")
	if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: day(2026, 3, 10), BalanceKopecks: rub(1)}).Error; err != nil {
		t.Fatal(err)
	}
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	a.sell(t, db, day(2026, 3, 20), rub(10)) // после даты данных (10 марта): в окно года не входит
	addRegister(t, db, a, 1, true).shift(t, db, day(2026, 3, 5), 100, 50)
	card, err := svc.Store(context.Background(), c.ID, a.ID, "year", "2026")
	if err != nil || len(card.RegisterMonths) != 1 || card.RegisterMonths[0].Month != "2026-03" || !card.RegisterMonths[0].SalesMissing {
		t.Errorf("месяц кассы: %+v %v", card.RegisterMonths, err)
	}
}

// Месяцы карточки идут по возрастанию при любом их числе, а выручка другого магазина в месяцах, где у этого смен нет, в карточку не попадает.
func TestStoreCardRegisterMonthsAreAscendingAndOnlyOfItsOwnStore(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc := salesClient(t, db, "Порядок месяцев")
	a := addSalesStore(t, db, c, "S1", day(2025, 1, 1), nil)
	b := addSalesStore(t, db, c, "S2", day(2025, 1, 1), nil)
	a.sell(t, db, day(2025, 1, 5), rub(10))
	b.sell(t, db, day(2025, 1, 5), rub(10))
	ra := addRegister(t, db, a, 1, true)
	rb := addRegister(t, db, b, 2, true)
	for m := 1; m <= 8; m++ {
		ra.shift(t, db, day(2025, time.Month(m), 3), int64(m), 0)
	}
	rb.shift(t, db, day(2025, 9, 3), 999, 0) // другой магазин торговал в сентябре, этот нет
	rb.shift(t, db, day(2025, 11, 3), 999, 0)
	card, err := svc.Store(context.Background(), c.ID, a.ID, "year", "2025")
	if err != nil || len(card.RegisterMonths) != 8 {
		t.Fatalf("месяцы: %+v %v", card.RegisterMonths, err)
	}
	for i, m := range card.RegisterMonths {
		want := time.Date(2025, time.Month(i+1), 1, 0, 0, 0, 0, time.UTC).Format("2006-01")
		if m.Month != want || m.TotalKopecks != rub(int64(i+1)) {
			t.Errorf("позиция %d: %+v, нужен %s", i, m, want)
		}
	}
}
