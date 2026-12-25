package loadclient_test

import (
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/margin"
	"assistant-backend/internal/models"
	"assistant-backend/internal/storesales"
)

// Выдуманные данные: «Клиент А», «Магазин А», «Товар 1», суммы условные.

func jday(d int) time.Time { return day(2026, time.March, d) }

func item(d int, qty, rev, cost int64, has bool) storesales.Line {
	return storesales.Line{Day: jday(d), QtyMilli: qty, RevenueKopecks: rev, CostKopecks: cost, HasCost: has}
}

// itemFile — отчёт по позициям: по две строки в день (одна с себестоимостью, одна без) на дни from…to; k масштабирует выручку.
func itemFile(from, to int, k int64) *storesales.File {
	f := &storesales.File{Layout: "A", Granularity: storesales.GranItem, FirstDay: jday(from), LastDay: jday(to)}
	for d := from; d <= to; d++ {
		f.Lines = append(f.Lines, item(d, 1000, 10000*k, 6000, true), item(d, 2000, 5000*k, 0, false))
	}
	return f
}

func dayFile(from, to int, rev int64) *storesales.File {
	f := &storesales.File{Layout: "B", Granularity: storesales.GranDay, FirstDay: jday(from), LastDay: jday(to)}
	for d := from; d <= to; d++ {
		f.Lines = append(f.Lines, storesales.Line{Day: jday(d), QtyMilli: 3000, RevenueKopecks: rev})
	}
	return f
}

type salesEnv struct {
	db     *gorm.DB
	client models.Client
	store  models.Store
}

func newSalesEnv(t *testing.T) *salesEnv {
	t.Helper()
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	st, err := loadclient.AddStore(db, c.ID, "A", "Магазин А", day(2026, 1, 1))
	if err != nil {
		t.Fatal(err)
	}
	return &salesEnv{db: db, client: c, store: st}
}

func (e *salesEnv) in(f *storesales.File, sha byte) loadclient.SalesInput {
	return loadclient.SalesInput{ClientID: e.client.ID, StoreCode: "A", File: f, SHA: strings.Repeat(string(sha), 64)}
}

func (e *salesEnv) days(t *testing.T) []models.SalesDaily {
	t.Helper()
	var out []models.SalesDaily
	if err := e.db.Where("store_id = ?", e.store.ID).Order("day").Find(&out).Error; err != nil {
		t.Fatal(err)
	}
	return out
}

func (e *salesEnv) margins(t *testing.T) []models.StoreMarginDay {
	t.Helper()
	var out []models.StoreMarginDay
	if err := e.db.Where("store_id = ?", e.store.ID).Order("date").Find(&out).Error; err != nil {
		t.Fatal(err)
	}
	return out
}

func (e *salesEnv) sources(t *testing.T) []models.DataSource {
	t.Helper()
	var out []models.DataSource
	if err := e.db.Where("store_id = ?", e.store.ID).Order("created_at").Find(&out).Error; err != nil {
		t.Fatal(err)
	}
	return out
}

func TestAddStoreCreatesASourceStoreWithTheCodeAndNameOfTheOwner(t *testing.T) {
	e := newSalesEnv(t)
	if e.store.Origin != models.OriginSource || e.store.Code != "A" || e.store.Name != "Магазин А" || e.store.ClientID != e.client.ID {
		t.Fatalf("магазин: %+v", e.store)
	}
	if !e.store.OpenedOn.Equal(day(2026, 1, 1)) {
		t.Errorf("дата открытия: %v", e.store.OpenedOn)
	}
	var n int64
	e.db.Model(&models.Store{}).Where("client_id = ?", e.client.ID).Count(&n)
	if n != 1 {
		t.Errorf("магазинов %d, нужен один", n)
	}
}

func TestAddStoreRefusesBadInput(t *testing.T) {
	e := newSalesEnv(t)
	for _, c := range []struct{ code, name string }{{"", "Магазин Б"}, {"b", "Магазин Б"}, {"1B", "Магазин Б"}, {"B-1", "Магазин Б"}, {"B2345678901234567", "Магазин Б"},
		{"B", ""}, {"B", "   "}, {"B", "Магазин\nБ"}, {"B", strings.Repeat("я", 256)}} {
		if _, err := loadclient.AddStore(e.db, e.client.ID, c.code, c.name, day(2026, 1, 1)); !errors.Is(err, loadclient.ErrBadStore) {
			t.Errorf("код %q название %q: %v", c.code, c.name, err)
		}
	}
	for _, d := range []time.Time{{}, day(1999, 12, 31), day(2101, 1, 1)} {
		if _, err := loadclient.AddStore(e.db, e.client.ID, "B", "Магазин Б", d); !errors.Is(err, loadclient.ErrBadStore) {
			t.Errorf("дата %v: %v", d, err)
		}
	}
	if _, err := loadclient.AddStore(e.db, e.client.ID, "B", strings.Repeat("я", 255), day(2026, 1, 1)); err != nil {
		t.Errorf("255 символов допустимо: %v", err)
	}
	if _, err := loadclient.AddStore(e.db, e.client.ID, "ABCDEFGHJKLMNPQ1", "Магазин В", day(2000, 1, 1)); err != nil {
		t.Errorf("16 символов кода и 2000 год допустимы: %v", err)
	}
}

func TestAddStoreRefusesADuplicateCodeButNotInAnotherClient(t *testing.T) {
	e := newSalesEnv(t)
	if _, err := loadclient.AddStore(e.db, e.client.ID, "A", "Магазин Б", day(2026, 1, 1)); !errors.Is(err, loadclient.ErrStoreExists) {
		t.Errorf("тот же код: %v", err)
	}
	other := realClient(t, e.db, "Клиент Б")
	if _, err := loadclient.AddStore(e.db, other.ID, "A", "Магазин А", day(2026, 1, 1)); err != nil {
		t.Errorf("у другого клиента такой код допустим: %v", err)
	}
}

func TestAddStoreRefusesNotRealUnknownAndMixedClients(t *testing.T) {
	e := newSalesEnv(t)
	demo := models.Client{Name: "Демо А", Industry: "розница", Kind: models.ClientKindDemo}
	e.db.Create(&demo)
	e.db.Create(&models.TaxProfile{ClientID: demo.ID, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 500, MinTaxBps: 100})
	if _, err := loadclient.AddStore(e.db, demo.ID, "A", "Магазин А", day(2026, 1, 1)); !errors.Is(err, loadclient.ErrNotRealClient) {
		t.Errorf("не настоящий клиент: %v", err)
	}
	if _, err := loadclient.AddStore(e.db, uuid.New(), "A", "Магазин А", day(2026, 1, 1)); !errors.Is(err, loadclient.ErrClientNotFound) {
		t.Errorf("нет клиента: %v", err)
	}
	third := realClient(t, e.db, "Клиент В")
	e.db.Create(&models.Store{ClientID: third.ID, Code: "S1", Name: "Магазин из разбивки", OpenedOn: day(2026, 1, 1), Origin: "allocated"})
	if _, err := loadclient.AddStore(e.db, third.ID, "A", "Магазин А", day(2026, 1, 1)); !errors.Is(err, loadclient.ErrMixedStores) {
		t.Errorf("магазины разбивки: %v", err)
	}
}

func TestAddStoreRefusesABusinessWithoutStores(t *testing.T) {
	e := newSalesEnv(t)
	c := realClient(t, e.db, "Клиент Г")
	e.db.Create(&models.ClientProfile{ClientID: c.ID, BusinessKind: models.BusinessServices, AccountingMethod: "cash"})
	if _, err := loadclient.AddStore(e.db, c.ID, "A", "Магазин А", day(2026, 1, 1)); !errors.Is(err, loadclient.ErrStoresNotUsed) {
		t.Errorf("услуги: %v", err)
	}
}

func TestFirstItemLoadWritesDaysMarginAndTheSource(t *testing.T) {
	e := newSalesEnv(t)
	out, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 5, 1), 'a'))
	if err != nil {
		t.Fatal(err)
	}
	if out.AlreadyLoaded || out.DryRun || out.Days != 5 || out.NewDays != 5 || out.SameDays != 0 || out.ChangedDays != 0 || out.Granularity != "item" {
		t.Errorf("итог: %+v", out)
	}
	if out.Lines != 10 || out.NoCostLines != 5 || out.LossLines != 0 || out.SuspectLines != 0 {
		t.Errorf("классы: %+v", out)
	}
	days := e.days(t)
	if len(days) != 5 {
		t.Fatalf("дней %d", len(days))
	}
	for _, d := range days {
		if d.RevenueKopecks != 15000 || d.CostKopecks != 6000 || d.QtyMilli != 3000 || d.Lines != 2 || d.SourceID != out.SourceID {
			t.Fatalf("день: %+v", d)
		}
	}
	ms := e.margins(t)
	if len(ms) != 5 {
		t.Fatalf("строк маржи %d", len(ms))
	}
	for _, m := range ms {
		if m.RevenueCostedKopecks != 10000 || m.CostKopecks != 6000 || m.RevenueNoCostKopecks != 5000 || m.NoCostLines != 1 || m.Lines != 2 ||
			m.Origin != models.OriginSource || m.SourceID == nil || *m.SourceID != out.SourceID {
			t.Fatalf("маржа: %+v", m)
		}
	}
	src := e.sources(t)
	if len(src) != 1 || src[0].Status != models.SourceStatusLoaded || src[0].Kind != "item" || src[0].Layout != "A" || src[0].Lines != 10 || src[0].Days != 5 ||
		!src[0].FirstDay.Equal(jday(1)) || !src[0].LastDay.Equal(jday(5)) || src[0].SHA256 != strings.Repeat("a", 64) || src[0].Role != models.SourceRoleSales {
		t.Errorf("источник: %+v", src)
	}
	var runs int64
	e.db.Model(&models.LoadRun{}).Where("client_id = ?", e.client.ID).Count(&runs)
	if runs != 0 {
		t.Errorf("продажи не должны писать load_runs: %d", runs)
	}
}

func TestADayOnlyFileWritesDaysButNoMargin(t *testing.T) {
	e := newSalesEnv(t)
	out, err := loadclient.LoadSales(e.db, e.in(dayFile(1, 3, 20000), 'b'))
	if err != nil {
		t.Fatal(err)
	}
	if out.Granularity != "day" || out.NewDays != 3 || out.Lines != 0 {
		t.Errorf("итог: %+v", out)
	}
	if len(e.days(t)) != 3 || len(e.margins(t)) != 0 {
		t.Errorf("дней %d, строк маржи %d", len(e.days(t)), len(e.margins(t)))
	}
}

func TestTheSameFileIsAlreadyLoadedAndNothingChanges(t *testing.T) {
	e := newSalesEnv(t)
	f := itemFile(1, 5, 1)
	first, err := loadclient.LoadSales(e.db, e.in(f, 'a'))
	if err != nil {
		t.Fatal(err)
	}
	again, err := loadclient.LoadSales(e.db, e.in(f, 'a'))
	if err != nil || !again.AlreadyLoaded || again.SourceID != first.SourceID {
		t.Fatalf("повтор: %+v %v", again, err)
	}
	if len(e.days(t)) != 5 || len(e.sources(t)) != 1 || len(e.margins(t)) != 5 {
		t.Errorf("данные изменились: дней %d источников %d маржи %d", len(e.days(t)), len(e.sources(t)), len(e.margins(t)))
	}
}

// Тот же файл под другим кодом магазина того же клиента (выбран не тот код): отказ, ничего не пишется, иначе выручка сети задвоилась бы.
func TestTheSameFileForAnotherStoreOfTheClientIsRefused(t *testing.T) {
	e := newSalesEnv(t)
	other, err := loadclient.AddStore(e.db, e.client.ID, "B", "Магазин Б", day(2026, 1, 1))
	if err != nil {
		t.Fatal(err)
	}
	f := itemFile(1, 5, 1)
	if _, err := loadclient.LoadSales(e.db, e.in(f, 'a')); err != nil {
		t.Fatal(err)
	}
	for name, mod := range map[string]func(*loadclient.SalesInput){
		"запись":          func(*loadclient.SalesInput) {},
		"пробный прогон":  func(in *loadclient.SalesInput) { in.DryRun = true },
		"с --allow-older": func(in *loadclient.SalesInput) { in.AllowOlder = true },
		"с --accept-diff": func(in *loadclient.SalesInput) {
			in.AcceptDiff = true
			in.Confirm = loadclient.ConfirmCode(e.client.ID)
		},
		"со сверкой исключений": func(in *loadclient.SalesInput) { in.SyncExclusions = true },
	} {
		in := e.in(f, 'a')
		in.StoreCode = "B"
		mod(&in)
		if _, err := loadclient.LoadSales(e.db, in); !errors.Is(err, loadclient.ErrSalesOtherStore) || !errors.Is(err, loadclient.ErrSales) {
			t.Errorf("%s: %v", name, err)
		}
	}
	var n int64
	if err := e.db.Model(&models.SalesDaily{}).Where("store_id = ?", other.ID).Count(&n).Error; err != nil || n != 0 {
		t.Errorf("у второго магазина появились дни: %d %v", n, err)
	}
	if err := e.db.Model(&models.DataSource{}).Where("store_id = ?", other.ID).Count(&n).Error; err != nil || n != 0 {
		t.Errorf("у второго магазина появились источники: %d %v", n, err)
	}
	if len(e.days(t)) != 5 || len(e.sources(t)) != 1 {
		t.Errorf("первый магазин изменился: дней %d источников %d", len(e.days(t)), len(e.sources(t)))
	}
	// повтор в свой магазин по-прежнему «уже загружено», а другой файл во второй магазин грузится
	if out, err := loadclient.LoadSales(e.db, e.in(f, 'a')); err != nil || !out.AlreadyLoaded {
		t.Errorf("повтор в свой магазин: %+v %v", out, err)
	}
	in := e.in(itemFile(1, 5, 2), 'b')
	in.StoreCode = "B"
	if _, err := loadclient.LoadSales(e.db, in); err != nil {
		t.Errorf("другой файл во второй магазин: %v", err)
	}
}

// Файл, замещённый более новым в другом магазине, тоже остаётся тем же файлом; а у другого клиента такой же отпечаток не мешает.
func TestTheSameFileGuardSeesSupersededSourcesAndIgnoresOtherClients(t *testing.T) {
	e := newSalesEnv(t)
	if _, err := loadclient.AddStore(e.db, e.client.ID, "B", "Магазин Б", day(2026, 1, 1)); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadSales(e.db, e.in(itemFile(3, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 9, 1), 'b')); err != nil { // замещает первый источник магазина А
		t.Fatal(err)
	}
	in := e.in(itemFile(3, 5, 1), 'a')
	in.StoreCode = "B"
	if _, err := loadclient.LoadSales(e.db, in); !errors.Is(err, loadclient.ErrSalesOtherStore) {
		t.Errorf("замещённый источник другого магазина: %v", err)
	}
	c2 := realClient(t, e.db, "Клиент Б")
	if _, err := loadclient.AddStore(e.db, c2.ID, "A", "Магазин А", day(2026, 1, 1)); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadSales(e.db, loadclient.SalesInput{ClientID: c2.ID, StoreCode: "A", File: itemFile(3, 5, 1), SHA: strings.Repeat("a", 64)}); err != nil {
		t.Errorf("тот же отпечаток у другого клиента: %v", err)
	}
}

func TestAPartialFileAddsOnlyNewDaysAndTheOldSourceIsKeptWhenNotCovered(t *testing.T) {
	e := newSalesEnv(t)
	if _, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	out, err := loadclient.LoadSales(e.db, e.in(itemFile(4, 9, 1), 'b'))
	if err != nil {
		t.Fatal(err)
	}
	if out.NewDays != 4 || out.SameDays != 2 || out.ChangedDays != 0 || out.Superseded != 0 {
		t.Errorf("итог: %+v", out)
	}
	if len(e.days(t)) != 9 || len(e.margins(t)) != 9 {
		t.Errorf("дней %d, маржи %d", len(e.days(t)), len(e.margins(t)))
	}
	byDay := map[int]uuid.UUID{}
	for _, d := range e.days(t) {
		byDay[d.Day.Day()] = d.SourceID
	}
	src := e.sources(t)
	if len(src) != 2 || src[0].Status != models.SourceStatusLoaded || src[1].Status != models.SourceStatusLoaded {
		t.Fatalf("источники: %+v", src)
	}
	if byDay[4] != src[0].ID || byDay[5] != src[0].ID || byDay[6] != src[1].ID || byDay[1] != src[0].ID {
		t.Errorf("совпавшие дни остаются у прежнего источника, новые у нового: %v", byDay)
	}
}

func TestACoveringFileSupersedesTheOlderSourceAndTakesItsDays(t *testing.T) {
	e := newSalesEnv(t)
	small, err := loadclient.LoadSales(e.db, e.in(itemFile(3, 5, 1), 'a'))
	if err != nil {
		t.Fatal(err)
	}
	big, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 9, 1), 'b'))
	if err != nil {
		t.Fatal(err)
	}
	if big.Superseded != 1 || big.NewDays != 6 || big.SameDays != 3 {
		t.Errorf("итог: %+v", big)
	}
	for _, s := range e.sources(t) {
		switch s.ID {
		case small.SourceID:
			if s.Status != models.SourceStatusSuperseded {
				t.Errorf("старый источник должен быть замещён: %+v", s)
			}
		case big.SourceID:
			if s.Status != models.SourceStatusLoaded {
				t.Errorf("новый источник: %+v", s)
			}
		}
	}
	for _, d := range e.days(t) {
		if d.SourceID != big.SourceID {
			t.Errorf("день %v остался у замещённого источника", d.Day)
		}
	}
	for _, m := range e.margins(t) {
		if m.SourceID == nil || *m.SourceID != big.SourceID {
			t.Errorf("маржа дня %v осталась у замещённого источника", m.Date)
		}
	}
	// замещённый источник не мешает загрузить его файл снова только при --allow-older (он старше уже загруженного)
	if _, err := loadclient.LoadSales(e.db, e.in(itemFile(3, 5, 1), 'a')); !errors.Is(err, loadclient.ErrOlderSales) {
		t.Errorf("повтор замещённого файла: %v", err)
	}
	ok := e.in(itemFile(3, 5, 1), 'a')
	ok.AllowOlder = true
	if out, err := loadclient.LoadSales(e.db, ok); err != nil || out.AlreadyLoaded || out.SameDays != 3 {
		t.Errorf("с --allow-older: %+v %v", out, err)
	}
}

func TestChangedDaysNeedAcceptDiffAndConfirmation(t *testing.T) {
	e := newSalesEnv(t)
	if _, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	changed := itemFile(1, 5, 2)
	in := e.in(changed, 'b')
	if out, err := loadclient.LoadSales(e.db, in); !errors.Is(err, loadclient.ErrSalesChanged) || out.ChangedDays != 5 || len(out.Changes) != 1 ||
		out.Changes[0].Month != "2026-03" || out.Changes[0].Percent != 100 {
		t.Fatalf("без --accept-diff: %+v %v", out, err)
	}
	in.AcceptDiff = true
	if _, err := loadclient.LoadSales(e.db, in); !errors.Is(err, loadclient.ErrSalesConfirm) {
		t.Fatalf("без подтверждения: %v", err)
	}
	if d := e.days(t); d[0].RevenueKopecks != 15000 || len(e.sources(t)) != 1 {
		t.Fatalf("отказ не должен менять данные: %+v", d[0])
	}
	in.Confirm = "00000000"
	if _, err := loadclient.LoadSales(e.db, in); !errors.Is(err, loadclient.ErrSalesConfirm) {
		t.Fatalf("чужой код: %v", err)
	}
	in.Confirm = loadclient.ConfirmCode(e.client.ID)
	out, err := loadclient.LoadSales(e.db, in)
	if err != nil || out.ChangedDays != 5 || out.NewDays != 0 {
		t.Fatalf("с подтверждением: %+v %v", out, err)
	}
	for _, d := range e.days(t) {
		if d.RevenueKopecks != 30000 || d.SourceID != out.SourceID {
			t.Fatalf("день: %+v", d)
		}
	}
	for _, m := range e.margins(t) {
		if m.RevenueCostedKopecks != 20000 || m.RevenueNoCostKopecks != 10000 {
			t.Fatalf("маржа должна быть заменена вместе с днями: %+v", m)
		}
	}
	if len(e.days(t)) != 5 || len(e.margins(t)) != 5 {
		t.Errorf("дублей быть не должно: %d %d", len(e.days(t)), len(e.margins(t)))
	}
}

func TestADayOnlyFileOverAnItemDayDropsItsMarginRow(t *testing.T) {
	e := newSalesEnv(t)
	if _, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 3, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	in := e.in(dayFile(1, 3, 99999), 'b')
	in.AcceptDiff, in.Confirm = true, loadclient.ConfirmCode(e.client.ID)
	if _, err := loadclient.LoadSales(e.db, in); err != nil {
		t.Fatal(err)
	}
	if len(e.margins(t)) != 0 {
		t.Errorf("у дней без позиций маржи быть не должно: %d", len(e.margins(t)))
	}
	if d := e.days(t); len(d) != 3 || d[0].RevenueKopecks != 99999 {
		t.Errorf("дни: %+v", d)
	}
}

func TestAnOlderFileIsRefusedUnlessAllowed(t *testing.T) {
	e := newSalesEnv(t)
	if _, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 9, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	in := e.in(itemFile(1, 5, 1), 'b')
	if _, err := loadclient.LoadSales(e.db, in); !errors.Is(err, loadclient.ErrOlderSales) {
		t.Fatalf("откат: %v", err)
	}
	same := e.in(itemFile(1, 9, 1), 'c')
	if _, err := loadclient.LoadSales(e.db, same); err != nil {
		t.Errorf("файл с той же последней датой не откат: %v", err)
	}
	in.AllowOlder = true
	if _, err := loadclient.LoadSales(e.db, in); err != nil {
		t.Errorf("с --allow-older: %v", err)
	}
}

func TestSalesDryRunChecksButWritesNothing(t *testing.T) {
	e := newSalesEnv(t)
	in := e.in(itemFile(1, 5, 1), 'a')
	in.DryRun = true
	out, err := loadclient.LoadSales(e.db, in)
	if err != nil || !out.DryRun || out.NewDays != 5 || out.SourceID != uuid.Nil {
		t.Fatalf("пробный прогон: %+v %v", out, err)
	}
	if len(e.days(t)) != 0 || len(e.margins(t)) != 0 || len(e.sources(t)) != 0 {
		t.Error("пробный прогон ничего не пишет")
	}
	if _, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	changed := e.in(itemFile(1, 5, 2), 'b')
	changed.DryRun = true
	if _, err := loadclient.LoadSales(e.db, changed); !errors.Is(err, loadclient.ErrSalesChanged) {
		t.Errorf("пробный прогон тоже отказывает при изменении дней: %v", err)
	}
}

func TestSalesFailedVerifyRollsEverythingBack(t *testing.T) {
	e := newSalesEnv(t)
	in := e.in(itemFile(1, 5, 1), 'a')
	in.Verify = func(*gorm.DB) error { return errors.New("контроль") }
	if _, err := loadclient.LoadSales(e.db, in); err == nil {
		t.Fatal("ошибка контроля должна откатывать загрузку")
	}
	if len(e.days(t)) != 0 || len(e.margins(t)) != 0 || len(e.sources(t)) != 0 {
		t.Error("после отката ничего не остаётся")
	}
}

func TestCoverageReportsGapsAndEarlyEnd(t *testing.T) {
	e := newSalesEnv(t)
	f := itemFile(1, 3, 1)
	f.Lines = append(f.Lines, item(8, 1000, 10000, 6000, true), item(9, 1000, 10000, 6000, true), item(12, 1000, 10000, 6000, true), item(15, 1000, 10000, 6000, true))
	f.LastDay = jday(15)
	in := e.in(f, 'a')
	to := jday(20)
	from := jday(1)
	in.ExpectFrom, in.ExpectTo = &from, &to
	out, err := loadclient.LoadSales(e.db, in)
	if err != nil {
		t.Fatal(err)
	}
	// между 3 и 8: 4 пустых дня (серия), между 9 и 12: 2 дня (короче порога), между 12 и 15: 2 дня
	if out.Gaps != 1 || out.LongestGap != 4 || out.EndsEarlyDays != 5 {
		t.Errorf("покрытие: %+v", out)
	}
	src := e.sources(t)[0]
	if src.ExpectedTo == nil || !src.ExpectedTo.Equal(to) || src.ExpectedFrom == nil || !src.ExpectedFrom.Equal(from) {
		t.Errorf("заявленный период не записан: %+v", src)
	}
	views, err := loadclient.SalesStatusOf(e.db, e.client.ID)
	if err != nil || len(views) != 1 {
		t.Fatal(err, views)
	}
	v := views[0]
	if v.Code != "A" || v.Days != 7 || !v.FirstDay.Equal(jday(1)) || !v.LastDay.Equal(jday(15)) || v.Gaps != 1 || v.LongestGap != 4 ||
		len(v.Sources) != 1 || v.Sources[0].EndsEarly != 5 || v.Sources[0].Lines != len(f.Lines) {
		t.Errorf("статус: %+v", v)
	}
}

func TestExactlyThreeEmptyDaysIsAGapAndTwoIsNot(t *testing.T) {
	e := newSalesEnv(t)
	f := &storesales.File{Layout: "A", Granularity: storesales.GranItem, FirstDay: jday(1), LastDay: jday(10),
		Lines: []storesales.Line{item(1, 1, 100, 50, true), item(4, 1, 100, 50, true), item(8, 1, 100, 50, true), item(10, 1, 100, 50, true)}}
	out, err := loadclient.LoadSales(e.db, e.in(f, 'a'))
	if err != nil {
		t.Fatal(err)
	}
	// 1→4: пустых 2; 4→8: пустых 3 (серия); 8→10: пустой 1
	if out.Gaps != 1 || out.LongestGap != 3 {
		t.Errorf("серий %d, наибольшая %d", out.Gaps, out.LongestGap)
	}
}

func TestLoadSalesRefusesAMissingStoreAndOtherClientsStores(t *testing.T) {
	e := newSalesEnv(t)
	in := e.in(itemFile(1, 2, 1), 'a')
	in.StoreCode = "Z"
	if _, err := loadclient.LoadSales(e.db, in); !errors.Is(err, loadclient.ErrNoSourceStore) {
		t.Errorf("нет магазина: %v", err)
	}
	other := realClient(t, e.db, "Клиент Б")
	in = e.in(itemFile(1, 2, 1), 'a')
	in.ClientID = other.ID
	if _, err := loadclient.LoadSales(e.db, in); !errors.Is(err, loadclient.ErrNoSourceStore) {
		t.Errorf("магазин другого клиента не виден: %v", err)
	}
	demo := models.Client{Name: "Демо А", Industry: "розница", Kind: models.ClientKindDemo}
	e.db.Create(&demo)
	e.db.Create(&models.TaxProfile{ClientID: demo.ID, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 500, MinTaxBps: 100})
	in.ClientID = demo.ID
	if _, err := loadclient.LoadSales(e.db, in); !errors.Is(err, loadclient.ErrNotRealClient) {
		t.Errorf("не настоящий клиент: %v", err)
	}
	if len(e.days(t)) != 0 {
		t.Error("ничего не записано")
	}
}

func TestLoadSalesRefusesBadInput(t *testing.T) {
	e := newSalesEnv(t)
	for name, in := range map[string]loadclient.SalesInput{
		"нет файла":     {ClientID: e.client.ID, StoreCode: "A", SHA: strings.Repeat("a", 64)},
		"пустой файл":   {ClientID: e.client.ID, StoreCode: "A", File: &storesales.File{}, SHA: strings.Repeat("a", 64)},
		"короткий хэш":  {ClientID: e.client.ID, StoreCode: "A", File: itemFile(1, 2, 1), SHA: "abc"},
		"нет отпечатка": {ClientID: e.client.ID, StoreCode: "A", File: itemFile(1, 2, 1)},
	} {
		if _, err := loadclient.LoadSales(e.db, in); !errors.Is(err, loadclient.ErrSalesNoFile) {
			t.Errorf("%s: %v", name, err)
		}
	}
	in := e.in(itemFile(1, 2, 1), 'a')
	in.Thresholds = margin.Thresholds{SuspectFactor: -1}
	if _, err := loadclient.LoadSales(e.db, in); !errors.Is(err, loadclient.ErrSales) {
		t.Errorf("порог: %v", err)
	}
}

func TestTheSuspectThresholdIsTakenFromTheInput(t *testing.T) {
	e := newSalesEnv(t)
	f := &storesales.File{Layout: "A", Granularity: storesales.GranItem, FirstDay: jday(1), LastDay: jday(1),
		Lines: []storesales.Line{item(1, 1, 1000, 4000, true), item(1, 1, 1000, 9000, true)}}
	out, err := loadclient.LoadSales(e.db, e.in(f, 'a'))
	if err != nil || out.LossLines != 1 || out.SuspectLines != 1 {
		t.Fatalf("порог по умолчанию 5: %+v %v", out, err)
	}
	m := e.margins(t)[0]
	if m.LossLines != 1 || m.SuspectLines != 1 || m.RevenueCostedKopecks != 1000 || m.RevenueSuspectKopecks != 1000 || m.LossKopecks != 3000 {
		t.Errorf("маржа: %+v", m)
	}
	if _, err := loadclient.AddStore(e.db, e.client.ID, "B", "Магазин Б", day(2026, 1, 1)); err != nil {
		t.Fatal(err)
	}
	in := e.in(f, 'b') // другой отпечаток: тот же файл во второй магазин того же клиента отказ (TestTheSameFileForAnotherStoreOfTheClientIsRefused)
	in.StoreCode = "B"
	in.Thresholds = margin.Thresholds{SuspectFactor: 20}
	out, err = loadclient.LoadSales(e.db, in)
	if err != nil || out.LossLines != 2 || out.SuspectLines != 0 {
		t.Errorf("порог 20: %+v %v", out, err)
	}
}

func TestSalesOfOneClientDoNotTouchAnother(t *testing.T) {
	e := newSalesEnv(t)
	other := realClient(t, e.db, "Клиент Б")
	st, err := loadclient.AddStore(e.db, other.ID, "A", "Магазин А", day(2026, 1, 1))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	in := e.in(itemFile(1, 5, 2), 'a')
	in.ClientID = other.ID
	if out, err := loadclient.LoadSales(e.db, in); err != nil || out.AlreadyLoaded {
		t.Fatalf("тот же отпечаток у другого клиента это новая загрузка: %+v %v", out, err)
	}
	var n int64
	e.db.Model(&models.SalesDaily{}).Where("store_id = ?", st.ID).Count(&n)
	if n != 5 || len(e.days(t)) != 5 {
		t.Errorf("дней у второго %d, у первого %d", n, len(e.days(t)))
	}
	if e.days(t)[0].RevenueKopecks != 15000 {
		t.Error("данные первого клиента не должны меняться")
	}
}

func TestSalesStatusOfListsOnlyThisClientsSourceStores(t *testing.T) {
	e := newSalesEnv(t)
	if _, err := loadclient.AddStore(e.db, e.client.ID, "B", "Магазин Б", day(2026, 1, 1)); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.SalesStatusOf(e.db, uuid.New()); !errors.Is(err, loadclient.ErrClientNotFound) {
		t.Errorf("нет клиента: %v", err)
	}
	v, err := loadclient.SalesStatusOf(e.db, e.client.ID)
	if err != nil || len(v) != 2 || v[0].Code != "A" || v[1].Code != "B" || v[0].Days != 0 || len(v[0].Sources) != 0 {
		t.Errorf("статус: %+v %v", v, err)
	}
	other := realClient(t, e.db, "Клиент Б")
	if v, _ := loadclient.SalesStatusOf(e.db, other.ID); len(v) != 0 {
		t.Errorf("магазины чужого клиента: %+v", v)
	}
}

func TestUnloadSalesRemovesTheSourceWithItsDaysAfterConfirmation(t *testing.T) {
	e := newSalesEnv(t)
	small, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 3, 1), 'a'))
	if err != nil {
		t.Fatal(err)
	}
	big, err := loadclient.LoadSales(e.db, e.in(itemFile(5, 9, 1), 'b'))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.UnloadSales(e.db, e.client.ID, big.SourceID, ""); !errors.Is(err, loadclient.ErrSalesConfirm) {
		t.Fatalf("без подтверждения: %v", err)
	}
	if len(e.days(t)) != 8 {
		t.Fatal("отказ не должен ничего убирать")
	}
	out, err := loadclient.UnloadSales(e.db, e.client.ID, big.SourceID, loadclient.ConfirmCode(e.client.ID))
	if err != nil || out.SalesDays != 5 || out.MarginDays != 5 || !out.SourceFound {
		t.Fatalf("итог: %+v %v", out, err)
	}
	if len(e.days(t)) != 3 || len(e.margins(t)) != 3 || len(e.sources(t)) != 1 {
		t.Errorf("остаток: дней %d маржи %d источников %d", len(e.days(t)), len(e.margins(t)), len(e.sources(t)))
	}
	for _, d := range e.days(t) {
		if d.SourceID != small.SourceID {
			t.Errorf("убран не тот источник")
		}
	}
	if _, err := loadclient.UnloadSales(e.db, e.client.ID, big.SourceID, loadclient.ConfirmCode(e.client.ID)); !errors.Is(err, loadclient.ErrNoSource) {
		t.Errorf("повторное снятие: %v", err)
	}
	// снятый файл можно загрузить заново: «уже загружено» его больше не закрывает
	if out, err := loadclient.LoadSales(e.db, e.in(itemFile(5, 9, 1), 'b')); err != nil || out.AlreadyLoaded || out.NewDays != 5 {
		t.Errorf("повторная загрузка: %+v %v", out, err)
	}
}

func TestUnloadSalesDoesNotTouchOtherClients(t *testing.T) {
	e := newSalesEnv(t)
	out, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 3, 1), 'a'))
	if err != nil {
		t.Fatal(err)
	}
	other := realClient(t, e.db, "Клиент Б")
	if _, err := loadclient.UnloadSales(e.db, other.ID, out.SourceID, loadclient.ConfirmCode(other.ID)); !errors.Is(err, loadclient.ErrNoSource) {
		t.Errorf("чужой источник: %v", err)
	}
	if _, err := loadclient.UnloadSales(e.db, uuid.New(), out.SourceID, "00000000"); !errors.Is(err, loadclient.ErrClientNotFound) {
		t.Errorf("нет клиента: %v", err)
	}
	if len(e.days(t)) != 3 {
		t.Error("чужое снятие ничего не убирает")
	}
}

func TestPercentChangeRoundsUpAndHandlesZeroAndNegativeBases(t *testing.T) {
	for _, c := range []struct{ was, now, want int64 }{
		{15000, 15001, 1}, {15000, 15150, 1}, {15000, 15151, 2}, {15000, 30000, 100}, {30000, 15000, 50}, {0, 500, 100}, {0, 0, 100},
		{-10000, -9000, 10}, {-10000, -11000, 10}, {100, 100, 0},
	} {
		if got := loadclient.PercentChangeForTest(c.was, c.now); got != c.want {
			t.Errorf("%d → %d: %d, нужно %d", c.was, c.now, got, c.want)
		}
	}
}

func TestChangeInOnlyCostOrOnlyQuantityIsAChangedDay(t *testing.T) {
	e := newSalesEnv(t)
	base := &storesales.File{Layout: "A", Granularity: storesales.GranItem, FirstDay: jday(1), LastDay: jday(2),
		Lines: []storesales.Line{item(1, 1000, 10000, 6000, true), item(2, 1000, 10000, 6000, true)}}
	if _, err := loadclient.LoadSales(e.db, e.in(base, 'a')); err != nil {
		t.Fatal(err)
	}
	costOnly := &storesales.File{Layout: "A", Granularity: storesales.GranItem, FirstDay: jday(1), LastDay: jday(2),
		Lines: []storesales.Line{item(1, 1000, 10000, 6001, true), item(2, 1000, 10000, 6000, true)}}
	out, err := loadclient.LoadSales(e.db, e.in(costOnly, 'b'))
	if !errors.Is(err, loadclient.ErrSalesChanged) || out.ChangedDays != 1 || out.SameDays != 1 || out.Changes[0].Percent != 0 {
		t.Errorf("только себестоимость: %+v %v", out, err)
	}
	qtyOnly := &storesales.File{Layout: "A", Granularity: storesales.GranItem, FirstDay: jday(1), LastDay: jday(2),
		Lines: []storesales.Line{item(1, 1000, 10000, 6000, true), item(2, 1001, 10000, 6000, true)}}
	out, err = loadclient.LoadSales(e.db, e.in(qtyOnly, 'c'))
	if !errors.Is(err, loadclient.ErrSalesChanged) || out.ChangedDays != 1 || out.SameDays != 1 {
		t.Errorf("только количество: %+v %v", out, err)
	}
}

func TestChangedPercentIsAgainstTheStoredRevenueOfTheMonthBothWays(t *testing.T) {
	e := newSalesEnv(t)
	if _, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 5, 2), 'a')); err != nil {
		t.Fatal(err)
	}
	out, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 5, 1), 'b'))
	if !errors.Is(err, loadclient.ErrSalesChanged) || len(out.Changes) != 1 || out.Changes[0].Percent != 50 {
		t.Errorf("уменьшение вдвое это 50%%: %+v %v", out, err)
	}
}

func TestChangesAreListedPerMonthInOrder(t *testing.T) {
	e := newSalesEnv(t)
	mk := func(k int64) *storesales.File {
		f := &storesales.File{Layout: "A", Granularity: storesales.GranItem, FirstDay: day(2026, 1, 30), LastDay: day(2026, 3, 2)}
		for _, d := range []time.Time{day(2026, 3, 2), day(2026, 1, 30), day(2026, 2, 15)} {
			f.Lines = append(f.Lines, storesales.Line{Day: d, QtyMilli: 1000, RevenueKopecks: 10000 * k, CostKopecks: 6000, HasCost: true})
		}
		slicesSort(f.Lines)
		return f
	}
	if _, err := loadclient.LoadSales(e.db, e.in(mk(1), 'a')); err != nil {
		t.Fatal(err)
	}
	out, err := loadclient.LoadSales(e.db, e.in(mk(3), 'b'))
	if !errors.Is(err, loadclient.ErrSalesChanged) || len(out.Changes) != 3 || out.Changes[0].Month != "2026-01" || out.Changes[1].Month != "2026-02" ||
		out.Changes[2].Month != "2026-03" || out.Changes[0].Percent != 200 {
		t.Errorf("%+v %v", out, err)
	}
}

func slicesSort(l []storesales.Line) {
	for i := 1; i < len(l); i++ {
		for j := i; j > 0 && l[j].Day.Before(l[j-1].Day); j-- {
			l[j], l[j-1] = l[j-1], l[j]
		}
	}
}

func TestTheLongestGapIsTheLargestNotTheLast(t *testing.T) {
	e := newSalesEnv(t)
	f := &storesales.File{Layout: "A", Granularity: storesales.GranItem, FirstDay: jday(1), LastDay: jday(15),
		Lines: []storesales.Line{item(1, 1, 100, 50, true), item(7, 1, 100, 50, true), item(11, 1, 100, 50, true), item(15, 1, 100, 50, true)}}
	out, err := loadclient.LoadSales(e.db, e.in(f, 'a'))
	// 1→7: пустых 5, 7→11: 3, 11→15: 3
	if err != nil || out.Gaps != 3 || out.LongestGap != 5 {
		t.Errorf("%+v %v", out, err)
	}
}

func TestAStoreNotFromASourceIsNotLoadable(t *testing.T) {
	e := newSalesEnv(t)
	other := realClient(t, e.db, "Клиент Б")
	if err := e.db.Create(&models.Store{ClientID: other.ID, Code: "S1", Name: "Магазин из разбивки", OpenedOn: day(2026, 1, 1), Origin: "allocated"}).Error; err != nil {
		t.Fatal(err)
	}
	in := e.in(itemFile(1, 2, 1), 'a')
	in.ClientID, in.StoreCode = other.ID, "S1"
	if _, err := loadclient.LoadSales(e.db, in); !errors.Is(err, loadclient.ErrNoSourceStore) {
		t.Errorf("магазин разбивки: %v", err)
	}
	var n int64
	e.db.Model(&models.SalesDaily{}).Count(&n)
	if n != 0 {
		t.Errorf("записано дней %d", n)
	}
}

func TestASupersededSourceIsNotSupersededTwice(t *testing.T) {
	e := newSalesEnv(t)
	if _, err := loadclient.LoadSales(e.db, e.in(itemFile(3, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	if out, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 9, 1), 'b')); err != nil || out.Superseded != 1 {
		t.Fatalf("%+v %v", out, err)
	}
	out, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 12, 1), 'c'))
	if err != nil || out.Superseded != 1 {
		t.Errorf("замещается только загруженный источник: %+v %v", out, err)
	}
}

func TestSalesDayWithZeroTotalCanChangeAndIsHundredPercent(t *testing.T) {
	e := newSalesEnv(t)
	zero := &storesales.File{Layout: "A", Granularity: storesales.GranItem, FirstDay: jday(1), LastDay: jday(1),
		Lines: []storesales.Line{item(1, 1000, 500, 300, true), item(1, -1000, -500, -300, true)}}
	if _, err := loadclient.LoadSales(e.db, e.in(zero, 'a')); err != nil {
		t.Fatal(err)
	}
	nonzero := &storesales.File{Layout: "A", Granularity: storesales.GranItem, FirstDay: jday(1), LastDay: jday(1), Lines: []storesales.Line{item(1, 1000, 500, 300, true)}}
	out, err := loadclient.LoadSales(e.db, e.in(nonzero, 'b'))
	if !errors.Is(err, loadclient.ErrSalesChanged) || len(out.Changes) != 1 || out.Changes[0].Percent != 100 {
		t.Errorf("%+v %v", out, err)
	}
}

func TestVerifySalesCatchesEveryKindOfMismatch(t *testing.T) {
	e := newSalesEnv(t)
	out, err := loadclient.LoadSales(e.db, e.in(itemFile(1, 3, 1), 'a'))
	if err != nil {
		t.Fatal(err)
	}
	src := e.sources(t)[0]
	if src.ID != out.SourceID {
		t.Fatal("источник")
	}
	items := func(rows int, rev, cost, qty int64, items bool) error {
		return loadclient.VerifySalesForTest(e.db, src, rows, rev, cost, qty, items)
	}
	// записано: 3 дня, выручка 3×15000, себестоимость 3×6000, количество 3×3000
	if err := items(3, 45000, 18000, 9000, true); err != nil {
		t.Fatalf("здоровая запись: %v", err)
	}
	for name, err := range map[string]error{
		"дней меньше":         items(2, 45000, 18000, 9000, true),
		"дней больше":         items(4, 45000, 18000, 9000, true),
		"выручка":             items(3, 45001, 18000, 9000, true),
		"себестоимость":       items(3, 45000, 18001, 9000, true),
		"количество":          items(3, 45000, 18000, 9001, true),
		"выручка и остальное": items(3, 45001, 18001, 9001, true),
	} {
		if !errors.Is(err, loadclient.ErrSalesControl) {
			t.Errorf("%s: %v", name, err)
		}
	}
	// классы выручки в марже не равны выручке дней
	if err := e.db.Model(&models.StoreMarginDay{}).Where("source_id = ?", src.ID).Limit(1).Update("revenue_no_cost_kopecks", 1).Error; err != nil {
		t.Fatal(err)
	}
	if err := items(3, 45000, 18000, 9000, true); !errors.Is(err, loadclient.ErrSalesControl) {
		t.Errorf("классы: %v", err)
	}
	if err := items(3, 45000, 18000, 9000, false); err != nil {
		t.Errorf("у отчёта по дням классов нет и проверка их не делает: %v", err)
	}
}

func TestSalesStatusSkipsStoresNotFromASourceAndDoesNotReportEndingOnTheExpectedDay(t *testing.T) {
	e := newSalesEnv(t)
	if err := e.db.Create(&models.Store{ClientID: e.client.ID, Code: "S9", Name: "Магазин из разбивки", OpenedOn: day(2026, 1, 1), Origin: "allocated"}).Error; err != nil {
		t.Fatal(err)
	}
	in := e.in(itemFile(1, 5, 1), 'a')
	to := jday(5)
	in.ExpectTo = &to
	if out, err := loadclient.LoadSales(e.db, in); err != nil || out.EndsEarlyDays != 0 {
		t.Fatalf("%+v %v", out, err)
	}
	v, err := loadclient.SalesStatusOf(e.db, e.client.ID)
	if err != nil || len(v) != 1 || v[0].Code != "A" {
		t.Fatalf("магазин не из источника не показывается: %+v %v", v, err)
	}
	if v[0].Sources[0].EndsEarly != 0 {
		t.Errorf("данные кончаются в заявленный день: %+v", v[0].Sources[0])
	}
}

func excl(d int, kop int64) loadclient.SalesExclusionRule {
	return loadclient.SalesExclusionRule{Day: jday(d), AmountKopecks: kop}
}

func (e *salesEnv) exclusions(t *testing.T) map[string]string {
	t.Helper()
	var rows []models.SalesExclusion
	if err := e.db.Where("store_id = ?", e.store.ID).Find(&rows).Error; err != nil {
		t.Fatal(err)
	}
	out := map[string]string{}
	for _, r := range rows {
		out[fmt.Sprintf("%d/%d", r.Day.Day(), r.AmountKopecks)] = r.State
	}
	return out
}

func TestExclusionsGetStatesFromTheLinesOfTheFile(t *testing.T) {
	e := newSalesEnv(t)
	f := itemFile(1, 5, 1) // в день две строки: 10000 и 5000
	f.Lines = append(f.Lines, item(5, 1, 5000, 1, true))
	slicesSort(f.Lines)
	in := e.in(f, 'a')
	in.SyncExclusions = true
	in.Exclusions = []loadclient.SalesExclusionRule{excl(3, 10000), excl(4, 77777), excl(5, 5000), excl(9, 10000), excl(3, 10000)}
	out, err := loadclient.LoadSales(e.db, in)
	if err != nil {
		t.Fatal(err)
	}
	if c := out.Exclusions; c.Matched != 1 || c.Missing != 1 || c.Ambiguous != 1 || c.Pending != 1 || c.Total() != 4 {
		t.Errorf("счётчики: %+v", c)
	}
	want := map[string]string{"3/10000": "matched", "4/77777": "missing", "5/5000": "ambiguous", "9/10000": "pending"}
	if got := e.exclusions(t); len(got) != 4 || got["3/10000"] != want["3/10000"] || got["4/77777"] != want["4/77777"] || got["5/5000"] != want["5/5000"] || got["9/10000"] != want["9/10000"] {
		t.Errorf("записи: %v", got)
	}
}

func TestExclusionsAreUntouchedWithoutSync(t *testing.T) {
	e := newSalesEnv(t)
	if err := e.db.Create(&models.SalesExclusion{ClientID: e.client.ID, StoreID: e.store.ID, Day: jday(3), AmountKopecks: 10000, State: models.ExclusionMatched}).Error; err != nil {
		t.Fatal(err)
	}
	in := e.in(itemFile(1, 5, 1), 'a')
	in.Exclusions = []loadclient.SalesExclusionRule{excl(4, 5)}
	out, err := loadclient.LoadSales(e.db, in)
	if err != nil || out.Exclusions.Total() != 0 {
		t.Fatalf("%+v %v", out, err)
	}
	if got := e.exclusions(t); len(got) != 1 || got["3/10000"] != "matched" {
		t.Errorf("список не должен меняться без синхронизации: %v", got)
	}
}

func TestSyncingWithASmallerOrEmptyListRemovesTheOthers(t *testing.T) {
	e := newSalesEnv(t)
	in := e.in(itemFile(1, 5, 1), 'a')
	in.SyncExclusions = true
	in.Exclusions = []loadclient.SalesExclusionRule{excl(3, 10000), excl(4, 10000)}
	if _, err := loadclient.LoadSales(e.db, in); err != nil {
		t.Fatal(err)
	}
	again := e.in(itemFile(1, 5, 1), 'a')
	again.SyncExclusions = true
	again.Exclusions = []loadclient.SalesExclusionRule{excl(4, 10000)}
	out, err := loadclient.LoadSales(e.db, again)
	if err != nil || !out.AlreadyLoaded || out.Exclusions.Matched != 1 {
		t.Fatalf("тот же файл с другим списком обновляет список: %+v %v", out, err)
	}
	if got := e.exclusions(t); len(got) != 1 || got["4/10000"] != "matched" {
		t.Errorf("остаться должна одна запись: %v", got)
	}
	empty := e.in(itemFile(1, 5, 1), 'a')
	empty.SyncExclusions = true
	if _, err := loadclient.LoadSales(e.db, empty); err != nil {
		t.Fatal(err)
	}
	if got := e.exclusions(t); len(got) != 0 {
		t.Errorf("пустой список убирает записи: %v", got)
	}
}

func TestExclusionStateOutsideTheFilePeriodIsKept(t *testing.T) {
	e := newSalesEnv(t)
	first := e.in(itemFile(1, 5, 1), 'a')
	first.SyncExclusions = true
	first.Exclusions = []loadclient.SalesExclusionRule{excl(3, 10000)}
	if _, err := loadclient.LoadSales(e.db, first); err != nil {
		t.Fatal(err)
	}
	second := e.in(itemFile(6, 9, 1), 'b')
	second.SyncExclusions = true
	second.Exclusions = []loadclient.SalesExclusionRule{excl(3, 10000), excl(7, 10000)}
	out, err := loadclient.LoadSales(e.db, second)
	if err != nil || out.Exclusions.Matched != 2 {
		t.Fatalf("%+v %v", out, err)
	}
	if got := e.exclusions(t); got["3/10000"] != "matched" || got["7/10000"] != "matched" {
		t.Errorf("записи: %v", got)
	}
}

func TestExclusionsOfADayOnlyFileWait(t *testing.T) {
	e := newSalesEnv(t)
	in := e.in(dayFile(1, 3, 10000), 'a')
	in.SyncExclusions = true
	in.Exclusions = []loadclient.SalesExclusionRule{excl(2, 10000)}
	out, err := loadclient.LoadSales(e.db, in)
	if err != nil || out.Exclusions.Pending != 1 || out.Exclusions.Matched != 0 {
		t.Fatalf("у отчёта по дням строк позиций нет: %+v %v", out, err)
	}
}

func TestDryRunCountsExclusionsButWritesNone(t *testing.T) {
	e := newSalesEnv(t)
	in := e.in(itemFile(1, 5, 1), 'a')
	in.DryRun, in.SyncExclusions = true, true
	in.Exclusions = []loadclient.SalesExclusionRule{excl(3, 10000)}
	out, err := loadclient.LoadSales(e.db, in)
	if err != nil || !out.DryRun || out.Exclusions.Matched != 1 {
		t.Fatalf("%+v %v", out, err)
	}
	if got := e.exclusions(t); len(got) != 0 {
		t.Errorf("пробный прогон записей не пишет: %v", got)
	}
	done := e.in(itemFile(1, 5, 1), 'a')
	done.SyncExclusions = true
	done.Exclusions = in.Exclusions
	if _, err := loadclient.LoadSales(e.db, done); err != nil {
		t.Fatal(err)
	}
	dry := e.in(itemFile(1, 5, 1), 'a')
	dry.DryRun, dry.SyncExclusions = true, true
	if out, err := loadclient.LoadSales(e.db, dry); err != nil || !out.AlreadyLoaded || out.Exclusions.Total() != 0 {
		t.Fatalf("%+v %v", out, err)
	}
	if got := e.exclusions(t); len(got) != 1 {
		t.Errorf("пробный прогон с пустым списком записи не убирает: %v", got)
	}
}

func TestExclusionsAreKeptSeparateBetweenStoresAndClients(t *testing.T) {
	e := newSalesEnv(t)
	other := realClient(t, e.db, "Клиент Б")
	st, err := loadclient.AddStore(e.db, other.ID, "A", "Магазин А", day(2026, 1, 1))
	if err != nil {
		t.Fatal(err)
	}
	if err := e.db.Create(&models.SalesExclusion{ClientID: other.ID, StoreID: st.ID, Day: jday(3), AmountKopecks: 10000, State: models.ExclusionMatched}).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.AddStore(e.db, e.client.ID, "B", "Магазин Б", day(2026, 1, 1)); err != nil {
		t.Fatal(err)
	}
	inB := e.in(itemFile(1, 5, 1), 'a')
	inB.StoreCode, inB.SyncExclusions = "B", true
	inB.Exclusions = []loadclient.SalesExclusionRule{excl(3, 10000)}
	if _, err := loadclient.LoadSales(e.db, inB); err != nil {
		t.Fatal(err)
	}
	inA := e.in(itemFile(1, 5, 1), 'b')
	inA.SyncExclusions = true
	if _, err := loadclient.LoadSales(e.db, inA); err != nil {
		t.Fatal(err)
	}
	var n int64
	e.db.Model(&models.SalesExclusion{}).Count(&n)
	if n != 2 {
		t.Errorf("записей всего %d: у магазина B и у чужого клиента должны остаться по одной", n)
	}
}

func TestUnloadingASourceMakesItsPeriodExclusionsPendingAgain(t *testing.T) {
	e := newSalesEnv(t)
	in := e.in(itemFile(1, 5, 1), 'a')
	in.SyncExclusions = true
	in.Exclusions = []loadclient.SalesExclusionRule{excl(3, 10000), excl(8, 10000)}
	out, err := loadclient.LoadSales(e.db, in)
	if err != nil {
		t.Fatal(err)
	}
	later := e.in(itemFile(8, 9, 1), 'b')
	later.SyncExclusions = true
	later.Exclusions = in.Exclusions
	if _, err := loadclient.LoadSales(e.db, later); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.UnloadSales(e.db, e.client.ID, out.SourceID, loadclient.ConfirmCode(e.client.ID)); err != nil {
		t.Fatal(err)
	}
	got := e.exclusions(t)
	if got["3/10000"] != "pending" || got["8/10000"] != "matched" {
		t.Errorf("после снятия: %v", got)
	}
}

func TestExclusionStatesAtTheEdgesOfThePeriod(t *testing.T) {
	e := newSalesEnv(t)
	in := e.in(itemFile(3, 5, 1), 'a')
	in.SyncExclusions = true
	in.Exclusions = []loadclient.SalesExclusionRule{excl(2, 10000), excl(3, 10000), excl(5, 10000), excl(6, 10000)}
	out, err := loadclient.LoadSales(e.db, in)
	if err != nil {
		t.Fatal(err)
	}
	got := e.exclusions(t)
	if out.Exclusions.Matched != 2 || out.Exclusions.Pending != 2 || got["3/10000"] != "matched" || got["5/10000"] != "matched" || got["2/10000"] != "pending" || got["6/10000"] != "pending" {
		t.Errorf("первый и последний день периода входят, соседние дни нет: %+v %v", out.Exclusions, got)
	}
}

func TestAWaitingExclusionBecomesMatchedWhenALaterFileCoversItsDay(t *testing.T) {
	e := newSalesEnv(t)
	first := e.in(itemFile(1, 3, 1), 'a')
	first.SyncExclusions = true
	first.Exclusions = []loadclient.SalesExclusionRule{excl(8, 10000), excl(9, 424242)}
	if out, err := loadclient.LoadSales(e.db, first); err != nil || out.Exclusions.Pending != 2 {
		t.Fatalf("%+v %v", out, err)
	}
	second := e.in(itemFile(6, 9, 1), 'b')
	second.SyncExclusions = true
	second.Exclusions = first.Exclusions
	out, err := loadclient.LoadSales(e.db, second)
	if err != nil || out.Exclusions.Matched != 1 || out.Exclusions.Missing != 1 {
		t.Fatalf("%+v %v", out, err)
	}
	if got := e.exclusions(t); got["8/10000"] != "matched" || got["9/424242"] != "missing" || len(got) != 2 {
		t.Errorf("состояния обновляются у существующих записей: %v", got)
	}
}

func TestSalesStatusCountsExclusionsByState(t *testing.T) {
	e := newSalesEnv(t)
	f := itemFile(1, 5, 1)
	f.Lines = append(f.Lines, item(5, 1, 5000, 1, true))
	slicesSort(f.Lines)
	in := e.in(f, 'a')
	in.SyncExclusions = true
	in.Exclusions = []loadclient.SalesExclusionRule{excl(1, 10000), excl(2, 10000), excl(3, 99), excl(5, 5000), excl(9, 1), excl(10, 1)}
	if _, err := loadclient.LoadSales(e.db, in); err != nil {
		t.Fatal(err)
	}
	v, err := loadclient.SalesStatusOf(e.db, e.client.ID)
	if err != nil || len(v) != 1 {
		t.Fatal(err, v)
	}
	if c := v[0].Exclusions; c.Matched != 2 || c.Missing != 1 || c.Ambiguous != 1 || c.Pending != 2 {
		t.Errorf("счётчики статуса: %+v", c)
	}
}

func TestSuggestWithAZeroThresholdStillIgnoresEmptyLines(t *testing.T) {
	lines := []storesales.Line{sl(5, 0), sl(6, 100)}
	docs := []loadclient.LedgerDoc{doc(5, 0), doc(6, 100)}
	got := loadclient.SuggestExclusions(lines, docs, 0, nil)
	if len(got) != 1 || got[0].AmountKopecks != 100 {
		t.Errorf("порог не меньше одной копейки: %+v", got)
	}
}

func TestUnloadingALaterSourceKeepsTheExclusionsOfAnEarlierOne(t *testing.T) {
	e := newSalesEnv(t)
	first := e.in(itemFile(1, 5, 1), 'a')
	first.SyncExclusions = true
	first.Exclusions = []loadclient.SalesExclusionRule{excl(3, 10000), excl(8, 10000)}
	if _, err := loadclient.LoadSales(e.db, first); err != nil {
		t.Fatal(err)
	}
	later := e.in(itemFile(8, 9, 1), 'b')
	later.SyncExclusions = true
	later.Exclusions = first.Exclusions
	out, err := loadclient.LoadSales(e.db, later)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.UnloadSales(e.db, e.client.ID, out.SourceID, loadclient.ConfirmCode(e.client.ID)); err != nil {
		t.Fatal(err)
	}
	if got := e.exclusions(t); got["3/10000"] != "matched" || got["8/10000"] != "pending" {
		t.Errorf("день раннего источника остаётся подтверждённым, день снятого ждёт: %v", got)
	}
}
