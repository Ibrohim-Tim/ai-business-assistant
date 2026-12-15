package stores_test

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/stores"
	"assistant-backend/internal/testutil"
)

// Клиент с ежедневными снимками остатка за весь 2025 год: окна «за 7 дней» полные, плитки «Обзора» собираются.
func scopeClient(t *testing.T, db *gorm.DB, name string, rebuild bool) (models.Client, []uuid.UUID) {
	t.Helper()
	c := seed(t, db, name)
	var snaps []models.BalanceSnapshot
	for d := day(2025, 1, 1); !d.After(day(2025, 12, 31)); d = d.AddDate(0, 0, 1) {
		snaps = append(snaps, models.BalanceSnapshot{ClientID: c.ID, Date: d, BalanceKopecks: rub(1_000_000) + int64(d.YearDay())*100})
	}
	if err := db.CreateInBatches(snaps, 200).Error; err != nil {
		t.Fatal(err)
	}
	if rebuild {
		if err := db.Transaction(func(tx *gorm.DB) error { _, err := stores.Rebuild(tx, c.ID, cfg); return err }); err != nil {
			t.Fatal(err)
		}
	}
	var ids []uuid.UUID
	db.Model(&models.Store{}).Where("client_id = ?", c.ID).Order("code").Pluck("id", &ids)
	return c, ids
}

func toJSON(t *testing.T, v any) string {
	t.Helper()
	b, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

// Отчёты, которые умеют делиться по магазину: сумма по магазинам равна итогу компании (расходы вместе со складом и офисом).
func TestStoreScopedReportsAddUpToTheCompany(t *testing.T) {
	db := testutil.NewDB(t)
	c, ids := scopeClient(t, db, "Сумма по магазинам", true)
	rs := &reports.Service{DB: db}
	ctx := context.Background()
	var shared int64
	db.Raw(`SELECT COALESCE(SUM(a.amount_kopecks),0) FROM expense_allocations a JOIN expenses x ON x.id = a.expense_id WHERE a.client_id = ? AND a.store_id IS NULL`, c.ID).Scan(&shared)
	sharedIn := func(from, to time.Time) int64 {
		var v int64
		db.Raw(`SELECT COALESCE(SUM(a.amount_kopecks),0) FROM expense_allocations a JOIN expenses x ON x.id = a.expense_id WHERE a.client_id = ? AND a.store_id IS NULL AND x.date >= ? AND x.date <= ?`, c.ID, from, to).Scan(&v)
		return v
	}
	for _, period := range []string{"", "last_month", "2025-05", "2025-12"} {
		total, err := rs.Profit(ctx, c.ID, period)
		if err != nil {
			t.Fatal(err)
		}
		var inc, exp int64
		for _, id := range ids {
			r, err := rs.Profit(reports.WithStore(ctx, id), c.ID, period)
			if err != nil {
				t.Fatal(err)
			}
			inc += *r.IncomeKopecks
			exp += *r.ExpenseKopecks
			if *r.ProfitKopecks != *r.IncomeKopecks-*r.ExpenseKopecks {
				t.Errorf("%q: прибыль магазина не равна доходу минус расходу", period)
			}
		}
		from, to := total.Period.From.Time(), total.Period.To.Time()
		if inc != *total.IncomeKopecks {
			t.Errorf("%q: доходы магазинов %d, компании %d", period, inc, *total.IncomeKopecks)
		}
		if exp+sharedIn(from, to) != *total.ExpenseKopecks {
			t.Errorf("%q: расходы магазинов %d + склад и офис %d, компании %d", period, exp, sharedIn(from, to), *total.ExpenseKopecks)
		}
	}
	_ = shared

	// ряд «доходы и расходы по месяцам»: по каждому месяцу сумма по магазинам равна компании
	whole, err := rs.ChartCashflowSeries(ctx, c.ID, "2025-12", 12)
	if err != nil {
		t.Fatal(err)
	}
	perStore := make([]reports.CashflowChart, len(ids))
	for i, id := range ids {
		if perStore[i], err = rs.ChartCashflowSeries(reports.WithStore(ctx, id), c.ID, "2025-12", 12); err != nil {
			t.Fatal(err)
		}
	}
	for m, p := range whole.Points {
		if p.IncomeKopecks == nil {
			continue
		}
		var inc int64
		for i := range ids {
			inc += *perStore[i].Points[m].IncomeKopecks
		}
		if inc != *p.IncomeKopecks {
			t.Errorf("месяц %s: доходы магазинов %d, компании %d", p.Key, inc, *p.IncomeKopecks)
		}
	}

	// расходы по статьям месяца: итог по магазинам и складу с офисом равен итогу компании
	exp, err := rs.ChartExpensesByCategorySeries(ctx, c.ID, "2025-05", 6)
	if err != nil {
		t.Fatal(err)
	}
	var sum int64
	for _, id := range ids {
		r, err := rs.ChartExpensesByCategorySeries(reports.WithStore(ctx, id), c.ID, "2025-05", 6)
		if err != nil {
			t.Fatal(err)
		}
		if r.TotalKopecks != nil {
			sum += *r.TotalKopecks
		}
	}
	if sum+sharedIn(day(2025, 5, 1), day(2025, 5, 31)) != *exp.TotalKopecks {
		t.Errorf("расходы по статьям: магазины %d + склад и офис, компания %d", sum, *exp.TotalKopecks)
	}

	// поступления за окно
	win, err := rs.IncomeWindow(ctx, c.ID, 31)
	if err != nil {
		t.Fatal(err)
	}
	var winSum int64
	for _, id := range ids {
		w, err := rs.IncomeWindow(reports.WithStore(ctx, id), c.ID, 31)
		if err != nil {
			t.Fatal(err)
		}
		winSum += w.IncomeKopecks
	}
	if winSum != win.IncomeKopecks || win.IncomeKopecks == 0 {
		t.Errorf("поступления за окно: магазины %d, компания %d", winSum, win.IncomeKopecks)
	}
}

// «Все магазины»: ответы побайтно те же с разбивкой и без неё, и с контекстом без магазина.
func TestWithoutStoreAnswersAreByteIdentical(t *testing.T) {
	db := testutil.NewDB(t)
	c, _ := scopeClient(t, db, "До и после", false)
	rs := &reports.Service{DB: db}
	ctx := context.Background()
	snapshot := func() []string {
		var out []string
		for _, p := range []string{"", "last_month", "2025-05"} {
			r, err := rs.Profit(ctx, c.ID, p)
			if err != nil {
				t.Fatal(err)
			}
			out = append(out, toJSON(t, r))
		}
		cf, _ := rs.ChartCashflowSeries(ctx, c.ID, "2025-12", 12)
		ec, _ := rs.ChartExpensesByCategorySeries(ctx, c.ID, "2025-05", 6)
		win, _ := rs.IncomeWindow(ctx, c.ID, 7)
		ex, _ := rs.Expenses(ctx, c.ID, "")
		hl, err := insights.BuildHighlights(ctx, rs, c.ID)
		if err != nil {
			t.Fatal(err)
		}
		return append(out, toJSON(t, cf), toJSON(t, ec), toJSON(t, win), toJSON(t, ex), toJSON(t, hl))
	}
	before := snapshot()
	if err := db.Transaction(func(tx *gorm.DB) error { _, err := stores.Rebuild(tx, c.ID, cfg); return err }); err != nil {
		t.Fatal(err)
	}
	after := snapshot()
	for i := range before {
		if before[i] != after[i] {
			t.Errorf("ответ %d изменился после пересборки разбивки:\n%s\n%s", i, before[i], after[i])
		}
	}
}

// Плитки «Обзора» при выбранном магазине: поступления, прибыль и расходы по магазину, остальное по компании и подписано так.
func TestHighlightsScopeLabels(t *testing.T) {
	db := testutil.NewDB(t)
	c, ids := scopeClient(t, db, "Плитки", true)
	rs := &reports.Service{DB: db}
	ctx := context.Background()
	all, err := insights.BuildHighlights(ctx, rs, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	if len(all.Tiles) < 2 {
		t.Fatalf("плиток без магазина %d", len(all.Tiles))
	}
	for _, tile := range all.Tiles {
		if tile.Scope != insights.ScopeCompany {
			t.Errorf("без магазина плитка %s по %q", tile.ID, tile.Scope)
		}
	}
	one, err := insights.BuildHighlights(reports.WithStore(ctx, ids[0]), rs, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	byID := map[insights.TileID]insights.Tile{}
	for _, tile := range one.Tiles {
		byID[tile.ID] = tile
	}
	for _, tile := range one.Tiles {
		want := insights.ScopeCompany
		if tile.ID == insights.TileIncome7d || tile.ID == insights.TileProfitMonth || tile.ID == insights.TileExpensesMonth {
			want = insights.ScopeStore
		}
		if tile.Scope != want {
			t.Errorf("плитка %s по %q, ожидалось %q", tile.ID, tile.Scope, want)
		}
	}
	// остаток всегда по компании: та же плитка и с магазином, и без него
	var companyBalance, storeBalance string
	for _, tile := range all.Tiles {
		if tile.ID == insights.TileBalance {
			companyBalance = tile.Value
		}
	}
	if b, ok := byID[insights.TileBalance]; ok {
		storeBalance = b.Value
	}
	if companyBalance == "" || companyBalance != storeBalance {
		t.Errorf("плитка остатка: компания %q, с магазином %q", companyBalance, storeBalance)
	}
	// плитка поступлений меняется: у магазина она меньше, чем у компании
	incomeAll, incomeOne := tileOf(all, insights.TileIncome7d), tileOf(one, insights.TileIncome7d)
	if incomeAll == nil || incomeOne == nil {
		t.Fatalf("плитки поступлений нет: компания %v, магазин %v", incomeAll, incomeOne)
	}
	if incomeAll.Value == incomeOne.Value {
		t.Errorf("поступления за 7 дней у магазина %q совпали с компанией", incomeOne.Value)
	}
}

// Запас хода считается по компании, даже когда выбран магазин: остаток общий, и делить на расход одного магазина нельзя. Плитки прибыли и
// расходов месяца при выбранном магазине другие, чем у компании.
func TestRunwayStaysCompanyWideAndStoreTilesDiffer(t *testing.T) {
	db := testutil.NewDB(t)
	c, _ := scopeClient(t, db, "Запас хода", false)
	// с сентября выручки нет, остаток мал по сравнению с расходами: месяц убыточный, запас хода меньше 30 дней, плитка есть
	if err := db.Where("client_id = ? AND date >= ?", c.ID, day(2025, 9, 1)).Delete(&models.Income{}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Model(&models.BalanceSnapshot{}).Where("client_id = ?", c.ID).Update("balance_kopecks", rub(100_000)).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Transaction(func(tx *gorm.DB) error { _, err := stores.Rebuild(tx, c.ID, cfg); return err }); err != nil {
		t.Fatal(err)
	}
	var ids []uuid.UUID
	db.Model(&models.Store{}).Where("client_id = ?", c.ID).Order("code").Pluck("id", &ids)
	rs := &reports.Service{DB: db}
	ctx := context.Background()
	all, err := insights.BuildHighlights(ctx, rs, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	one, err := insights.BuildHighlights(reports.WithStore(ctx, ids[0]), rs, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	a, b := tileOf(all, insights.TileRunway), tileOf(one, insights.TileRunway)
	if a == nil || b == nil {
		t.Fatalf("плитки запаса хода нет: компания %v, магазин %v", a, b)
	}
	if a.Value != b.Value || a.Caption != b.Caption || b.Scope != insights.ScopeCompany {
		t.Errorf("запас хода у магазина %q/%q (%s), у компании %q/%q: должен быть общий", b.Value, b.Caption, b.Scope, a.Value, a.Caption)
	}
	for _, id := range []insights.TileID{insights.TileProfitMonth, insights.TileExpensesMonth} {
		x, y := tileOf(all, id), tileOf(one, id)
		if x == nil || y == nil {
			continue
		}
		if x.Value == y.Value && x.Caption == y.Caption {
			t.Errorf("плитка %s у магазина %q совпала с компанией", id, y.Value)
		}
	}
	// прибыль месяца у магазина считается по долям: плитка есть и подписана «по магазину»
	if p := tileOf(one, insights.TileProfitMonth); p == nil || p.Scope != insights.ScopeStore {
		t.Errorf("плитка прибыли магазина: %+v", p)
	}
}

// Данные начались в этом месяце: плитка прибыли считается по текущему месяцу, и у магазина это его прибыль, а не компании.
func TestProfitTileOfTheCurrentMonthFollowsTheStore(t *testing.T) {
	db := testutil.NewDB(t)
	c, ids := scopeClient(t, db, "Данные с этого месяца", true)
	if err := db.Where("client_id = ? AND date < ?", c.ID, day(2025, 12, 1)).Delete(&models.BalanceSnapshot{}).Error; err != nil {
		t.Fatal(err)
	}
	rs := &reports.Service{DB: db}
	ctx := context.Background()
	all, err := insights.BuildHighlights(ctx, rs, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	one, err := insights.BuildHighlights(reports.WithStore(ctx, ids[0]), rs, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	a, b := tileOf(all, insights.TileProfitMonth), tileOf(one, insights.TileProfitMonth)
	if a == nil || b == nil {
		t.Fatalf("плитки прибыли нет: компания %v, магазин %v", a, b)
	}
	if a.Value == b.Value || b.Scope != insights.ScopeStore || a.Scope != insights.ScopeCompany {
		t.Errorf("прибыль: компания %q (%s), магазин %q (%s)", a.Value, a.Scope, b.Value, b.Scope)
	}
	// расходы месяца у магазина свои
	if x, y := tileOf(all, insights.TileExpensesMonth), tileOf(one, insights.TileExpensesMonth); x != nil && y != nil && x.Value == y.Value && x.Caption == y.Caption {
		t.Errorf("расходы месяца у магазина %q совпали с компанией", y.Value)
	}
}

func tileOf(h insights.Highlights, id insights.TileID) *insights.Tile {
	for i := range h.Tiles {
		if h.Tiles[i].ID == id {
			return &h.Tiles[i]
		}
	}
	return nil
}

// Набор магазинов: для каждого непустого набора значение отчёта равно сумме значений его магазинов (доли выбранных), проверка идёт по всем
// непустым наборам, по доходам, расходам, прибыли, рядам графиков и окну поступлений.
func TestStoreSetEqualsTheSumOfItsStores(t *testing.T) {
	db := testutil.NewDB(t)
	c, ids := scopeClient(t, db, "Наборы магазинов", true)
	if len(ids) < 3 {
		t.Fatalf("для проверки наборов нужно не меньше трёх магазинов, есть %d", len(ids))
	}
	rs := &reports.Service{DB: db}
	ctx := context.Background()
	type vals struct{ income, expense, window, cashIncome, cashExpense int64 }
	one := map[uuid.UUID]vals{}
	get := func(sc context.Context) vals {
		var v vals
		p, err := rs.Profit(sc, c.ID, "2025-05")
		if err != nil {
			t.Fatal(err)
		}
		v.income, v.expense = *p.IncomeKopecks, *p.ExpenseKopecks
		w, err := rs.IncomeWindow(sc, c.ID, 31)
		if err != nil {
			t.Fatal(err)
		}
		v.window = w.IncomeKopecks
		ch, err := rs.ChartCashflowSeries(sc, c.ID, "2025-12", 12)
		if err != nil {
			t.Fatal(err)
		}
		for _, pt := range ch.Points {
			if pt.IncomeKopecks != nil {
				v.cashIncome += *pt.IncomeKopecks
			}
			if pt.ExpenseKopecks != nil {
				v.cashExpense += *pt.ExpenseKopecks
			}
		}
		return v
	}
	for _, id := range ids {
		one[id] = get(reports.WithStore(ctx, id))
	}
	checked := 0
	for mask := 1; mask < 1<<len(ids); mask++ {
		var set []uuid.UUID
		var want vals
		for i, id := range ids {
			if mask&(1<<i) != 0 {
				set = append(set, id)
				w := one[id]
				want.income += w.income
				want.expense += w.expense
				want.window += w.window
				want.cashIncome += w.cashIncome
				want.cashExpense += w.cashExpense
			}
		}
		if got := get(reports.WithStores(ctx, set)); got != want {
			t.Errorf("набор %v: %+v, сумма магазинов %+v", set, got, want)
		}
		checked++
	}
	if checked != 1<<len(ids)-1 || one[ids[0]].income == 0 {
		t.Errorf("проверено наборов %d, доход первого магазина %d", checked, one[ids[0]].income)
	}
	// порядок и повторы в наборе значения не меняют; пустой набор это все магазины
	a := get(reports.WithStores(ctx, []uuid.UUID{ids[0], ids[1]}))
	b := get(reports.WithStores(ctx, []uuid.UUID{ids[1], ids[0]}))
	if a != b {
		t.Errorf("порядок набора меняет значение: %+v и %+v", a, b)
	}
	if empty, none := get(reports.WithStores(ctx, nil)), get(ctx); empty != none {
		t.Errorf("пустой набор не равен «Все магазины»: %+v и %+v", empty, none)
	}
	// SQL набора: в запрос попадают только свои идентификаторы
	if !reports.HasStore(reports.WithStores(ctx, ids[:2])) || reports.HasStore(reports.WithStores(ctx, nil)) || reports.HasStore(reports.WithoutStore(reports.WithStores(ctx, ids[:2]))) {
		t.Error("HasStore: набор есть, пустого набора и снятого набора нет")
	}
}

// «Расходы» (обзор, статья по платежам, отчёт по категориям) читают платежи через общий подзапрос: у набора магазинов итог равен сумме
// итогов его магазинов, и это не итог одного из них.
func TestExpenseReportsOfAStoreSetAddUp(t *testing.T) {
	db := testutil.NewDB(t)
	c, ids := scopeClient(t, db, "Расходы набора магазинов", true)
	if len(ids) < 3 {
		t.Fatalf("нужно не меньше трёх магазинов, есть %d", len(ids))
	}
	rs := &reports.Service{DB: db}
	ctx := context.Background()
	type sums struct{ overview, report, category int64 }
	one := map[uuid.UUID]sums{}
	get := func(sc context.Context) sums {
		var v sums
		o, err := rs.ExpensesOverview(sc, c.ID, reports.RangeYear, "2025")
		if err != nil {
			t.Fatal(err)
		}
		if o.TotalKopecks != nil {
			v.overview = *o.TotalKopecks
		}
		r, err := rs.Expenses(sc, c.ID, "2025-05")
		if err != nil {
			t.Fatal(err)
		}
		if r.TotalKopecks != nil {
			v.report = *r.TotalKopecks
		}
		if len(o.Categories) == 0 {
			return v
		}
		cat, err := rs.ExpensesCategory(sc, c.ID, o.Categories[0].Name, reports.RangeYear, "2025", "payments")
		if err != nil {
			t.Fatal(err)
		}
		v.category = cat.TotalKopecks
		return v
	}
	for _, id := range ids {
		one[id] = get(reports.WithStore(ctx, id))
	}
	if one[ids[0]].overview == 0 || one[ids[0]].report == 0 {
		t.Fatalf("у первого магазина нет расходов: %+v", one[ids[0]])
	}
	checked := 0
	for mask := 3; mask < 1<<len(ids); mask++ {
		var set []uuid.UUID
		var want sums
		for i, id := range ids {
			if mask&(1<<i) != 0 {
				set = append(set, id)
				want.overview += one[id].overview
				want.report += one[id].report
			}
		}
		if len(set) < 2 {
			continue
		}
		got := get(reports.WithStores(ctx, set))
		if got.overview != want.overview || got.report != want.report {
			t.Errorf("набор %v: обзор %d и отчёт %d, сумма магазинов %d и %d", set, got.overview, got.report, want.overview, want.report)
		}
		checked++
	}
	if checked == 0 {
		t.Error("ни одного набора из двух и больше магазинов не проверено")
	}
	// статья по платежам: набор из двух магазинов даёт не итог первого магазина, если у второго по этой статье тоже есть платежи
	a := get(reports.WithStores(ctx, ids[:2]))
	if a.category < one[ids[0]].category || a.category < one[ids[1]].category {
		t.Errorf("статья по платежам набора %d меньше статьи магазина (%d, %d)", a.category, one[ids[0]].category, one[ids[1]].category)
	}
}
