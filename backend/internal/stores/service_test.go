package stores_test

import (
	"context"
	"encoding/json"
	"testing"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/stores"
	"assistant-backend/internal/testutil"
)

func build(t *testing.T, db *gorm.DB, name string) (models.Client, *stores.Service, *reports.Service) {
	t.Helper()
	c := seed(t, db, name)
	if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: day(2025, 12, 31), BalanceKopecks: rub(1)}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Transaction(func(tx *gorm.DB) error { _, err := stores.Rebuild(tx, c.ID, cfg); return err }); err != nil {
		t.Fatal(err)
	}
	rs := &reports.Service{DB: db}
	return c, &stores.Service{DB: db, Reports: rs}, rs
}

func TestOverviewTotalsEqualTheRealOnes(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Итоги")
	ctx := context.Background()
	for _, tc := range []struct{ rng, period string }{{"year", "2025"}, {"month", "2025-05"}, {"all", ""}} {
		ov, err := svc.Overview(ctx, c.ID, tc.rng, tc.period, nil)
		if err != nil {
			t.Fatal(err)
		}
		var wantRev, wantExp int64
		db.Raw(`SELECT COALESCE(SUM(amount_kopecks),0) FROM incomes WHERE client_id = ? AND date >= ? AND date <= ?`, c.ID, ov.From.Time(), ov.To.Time()).Scan(&wantRev)
		db.Raw(`SELECT COALESCE(SUM(amount_kopecks),0) FROM expenses WHERE client_id = ? AND date >= ? AND date <= ?`, c.ID, ov.From.Time(), ov.To.Time()).Scan(&wantExp)
		var rev, exp int64
		for _, r := range ov.Stores {
			rev += r.RevenueKopecks
			exp += r.ExpensesKopecks
			if r.ProfitKopecks != r.RevenueKopecks-r.ExpensesKopecks {
				t.Errorf("%s/%s: прибыль магазина %s не равна выручке минус расходам", tc.rng, tc.period, r.Code)
			}
			if r.Origin != "invented" {
				t.Errorf("происхождение магазина %q", r.Origin)
			}
		}
		if rev != wantRev || ov.Total.RevenueKopecks != wantRev {
			t.Errorf("%s %s: выручка магазинов %d, итог %d, настоящая %d", tc.rng, tc.period, rev, ov.Total.RevenueKopecks, wantRev)
		}
		if exp+ov.SharedExpensesKopecks != wantExp || ov.Total.ExpensesKopecks != wantExp {
			t.Errorf("%s %s: расходы магазинов %d + общие %d, итог %d, настоящие %d", tc.rng, tc.period, exp, ov.SharedExpensesKopecks, ov.Total.ExpensesKopecks, wantExp)
		}
		if ov.Total.ProfitKopecks != wantRev-wantExp {
			t.Errorf("%s %s: прибыль %d, настоящая %d", tc.rng, tc.period, ov.Total.ProfitKopecks, wantRev-wantExp)
		}
		var staff int
		for _, r := range ov.Stores {
			staff += r.Employees
		}
		if tc.rng == "year" && staff == 0 {
			t.Errorf("число сотрудников магазинов нулевое")
		}
		if ov.Origin != "test" || !ov.HasSplit {
			t.Errorf("метка: %+v", ov.Origin)
		}
		// у месяца столбцы идут за двенадцать последних месяцев (здесь данные с января: пять месяцев)
		if tc.rng == "month" && len(ov.Months) != 5 {
			t.Errorf("месяц: столбцов %d, ожидалось 5 (январь–май)", len(ov.Months))
		}
		// столбцы: сумма по месяцам равна выручке окна (для года и всего времени)
		if tc.rng != "month" {
			var months int64
			for _, m := range ov.Months {
				for _, p := range m.ByStore {
					months += p.RevenueKopecks
				}
			}
			if months != wantRev {
				t.Errorf("%s: столбцы %d, выручка %d", tc.rng, months, wantRev)
			}
		}
	}
}

// Набор магазинов в «Магазинах»: строки и итог это сумма выбранных, общие расходы не входят, чужого магазина в наборе нет; набор из всех
// магазинов клиента ничем не отличается от «Все магазины».
func TestOverviewStoreSet(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Набор")
	ctx := context.Background()
	all, err := svc.Overview(ctx, c.ID, "all", "", nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(all.Stores) < 3 {
		t.Fatalf("для набора нужно не меньше трёх магазинов, есть %d", len(all.Stores))
	}
	var ids []uuid.UUID
	for _, s := range all.Stores {
		ids = append(ids, s.ID)
	}
	pair := []uuid.UUID{ids[1], ids[0]}
	got, err := svc.Overview(ctx, c.ID, "all", "", pair)
	if err != nil {
		t.Fatal(err)
	}
	wantRev := all.Stores[0].RevenueKopecks + all.Stores[1].RevenueKopecks
	wantExp := all.Stores[0].ExpensesKopecks + all.Stores[1].ExpensesKopecks
	if !got.Filtered || len(got.Stores) != 2 || got.SharedExpensesKopecks != 0 ||
		got.Total.RevenueKopecks != wantRev || got.Total.ExpensesKopecks != wantExp {
		t.Fatalf("набор из двух: %+v, ждали выручку %d и расходы %d", got.Total, wantRev, wantExp)
	}
	for _, m := range got.Months {
		for _, p := range m.ByStore {
			if p.StoreID != ids[0] && p.StoreID != ids[1] {
				t.Fatalf("в столбцах магазин вне набора: %s", p.StoreID)
			}
		}
	}
	// полный набор в любом порядке и с чужим магазином: «все» (чужой отвергается)
	rev := append([]uuid.UUID(nil), ids...)
	for i, j := 0, len(rev)-1; i < j; i, j = i+1, j-1 {
		rev[i], rev[j] = rev[j], rev[i]
	}
	full, err := svc.Overview(ctx, c.ID, "all", "", rev)
	if err != nil {
		t.Fatal(err)
	}
	if full.Filtered || full.SharedExpensesKopecks != all.SharedExpensesKopecks || full.Total != all.Total || len(full.Stores) != len(all.Stores) {
		t.Errorf("полный набор не равен «Все магазины»: %+v и %+v", full.Total, all.Total)
	}
	if _, err := svc.Overview(ctx, c.ID, "all", "", []uuid.UUID{ids[0], uuid.New()}); err != stores.ErrUnknownStore {
		t.Errorf("чужой магазин в наборе: %v", err)
	}
}

func TestOverviewFilterAndClosedStores(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Фильтр")
	ctx := context.Background()
	all, _ := svc.Overview(ctx, c.ID, "all", "", nil)
	if len(all.Stores) < 2 {
		t.Fatalf("магазинов %d", len(all.Stores))
	}
	one := all.Stores[len(all.Stores)-1]
	got, err := svc.Overview(ctx, c.ID, "all", "", []uuid.UUID{one.ID})
	if err != nil {
		t.Fatal(err)
	}
	if !got.Filtered || len(got.Stores) != 1 || got.Stores[0].ID != one.ID || got.SharedExpensesKopecks != 0 ||
		got.Total.RevenueKopecks != one.RevenueKopecks || got.Total.ExpensesKopecks != one.ExpensesKopecks {
		t.Fatalf("фильтр: %+v", got)
	}
	for _, m := range got.Months {
		for _, p := range m.ByStore {
			if p.StoreID != one.ID {
				t.Fatalf("в столбцах чужой магазин")
			}
		}
	}
	if _, err := svc.Overview(ctx, c.ID, "all", "", []uuid.UUID{uuid.New()}); err != stores.ErrUnknownStore {
		t.Errorf("неизвестный магазин: %v", err)
	}
	// закрытый магазин показан со статусом и датой
	closed := 0
	for _, s := range all.Stores {
		if s.Status == "closed" {
			closed++
			if s.ClosedOn == nil {
				t.Errorf("закрытый без даты: %s", s.Code)
			}
		}
	}
	if closed == 0 {
		t.Errorf("закрытых магазинов нет, а кривая выручки их даёт")
	}
}

func ptr(id uuid.UUID) *uuid.UUID { return &id }

// Ответы расходов без фильтра побайтно те же с разбивкой и без неё; с фильтром сумма по магазинам и общим подразделениям равна итогу.
func TestExpensesFilterByStoreKeepsTotals(t *testing.T) {
	db := testutil.NewDB(t)
	c := seed(t, db, "Расходы по магазинам")
	if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: day(2025, 12, 31), BalanceKopecks: rub(1)}).Error; err != nil {
		t.Fatal(err)
	}
	rs := &reports.Service{DB: db}
	ctx := context.Background()
	before, err := rs.ExpensesOverview(ctx, c.ID, "year", "2025")
	if err != nil {
		t.Fatal(err)
	}
	if err := db.Transaction(func(tx *gorm.DB) error { _, err := stores.Rebuild(tx, c.ID, cfg); return err }); err != nil {
		t.Fatal(err)
	}
	after, err := rs.ExpensesOverview(ctx, c.ID, "year", "2025")
	if err != nil {
		t.Fatal(err)
	}
	b1, _ := json.Marshal(before)
	b2, _ := json.Marshal(after)
	if string(b1) != string(b2) {
		t.Fatalf("разбивка изменила ответ расходов без фильтра:\n%s\n%s", b1, b2)
	}
	var ids []uuid.UUID
	db.Model(&models.Store{}).Where("client_id = ?", c.ID).Pluck("id", &ids)
	var perStore int64
	for _, id := range ids {
		r, err := rs.ExpensesOverview(reports.WithStore(ctx, id), c.ID, "year", "2025")
		if err != nil {
			t.Fatal(err)
		}
		if r.TotalKopecks != nil {
			perStore += *r.TotalKopecks
		}
	}
	var shared int64
	db.Raw(`SELECT COALESCE(SUM(a.amount_kopecks),0) FROM expense_allocations a JOIN expenses x ON x.id = a.expense_id WHERE a.client_id = ? AND a.store_id IS NULL AND x.date >= '2025-01-01' AND x.date <= '2025-12-31'`, c.ID).Scan(&shared)
	if perStore+shared != *after.TotalKopecks {
		t.Fatalf("расходы магазинов %d + общие %d, итог %d", perStore, shared, *after.TotalKopecks)
	}
	// категория статьи с фильтром: сумма совпадает с суммой статьи в карточке магазина
	cat, err := rs.ExpensesCategory(reports.WithStore(ctx, ids[0]), c.ID, "Аренда", "year", "2025", "")
	if err != nil {
		t.Fatal(err)
	}
	card, err := (&stores.Service{DB: db, Reports: rs}).Store(ctx, c.ID, ids[0], "year", "2025")
	if err != nil {
		t.Fatal(err)
	}
	var fromCard int64
	for _, l := range card.Categories {
		if l.Category == "Аренда" {
			fromCard = l.AmountKopecks
		}
	}
	if cat.TotalKopecks != fromCard {
		t.Fatalf("статья «Аренда»: отчёт %d, карточка %d", cat.TotalKopecks, fromCard)
	}
}

func TestStoreCardAndComparison(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Карточка")
	ctx := context.Background()
	ov, _ := svc.Overview(ctx, c.ID, "year", "2025", nil)
	first := ov.Stores[0]
	card, err := svc.Store(ctx, c.ID, first.ID, "year", "2025")
	if err != nil {
		t.Fatal(err)
	}
	if card.RevenueKopecks != first.RevenueKopecks || card.ExpensesKopecks != first.ExpensesKopecks || card.ProfitKopecks != first.ProfitKopecks || card.Origin != "test" {
		t.Fatalf("карточка %+v и строка %+v расходятся", card, first)
	}
	var byCat, share int64
	for _, l := range card.Categories {
		byCat += l.AmountKopecks
		share += int64(l.ShareBasisPoint)
	}
	if byCat != card.ExpensesKopecks {
		t.Fatalf("статьи %d, расходы магазина %d", byCat, card.ExpensesKopecks)
	}
	if share < 9990 || share > 10010 {
		t.Fatalf("доли статей %d б. п., ожидалось около 10000", share)
	}
	if card.Compare.RevenuePerM2Kopecks != first.RevenueKopecks/int64(first.AreaM2) || card.Compare.StoresInAverage == 0 || card.Compare.AvgRevenuePerM2Kopecks == 0 {
		t.Fatalf("сравнение: %+v", card.Compare)
	}
	if _, err := svc.Store(ctx, c.ID, uuid.New(), "year", "2025"); err != stores.ErrUnknownStore {
		t.Errorf("неизвестный магазин: %v", err)
	}
	other := testutil.CreateClient(t, db, "Чужой", "")
	if _, err := svc.Store(ctx, other.ID, first.ID, "year", "2025"); err != stores.ErrUnknownStore {
		t.Errorf("чужой магазин: %v", err)
	}
}

func TestEmployeesSearchSortAndPayroll(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Сотрудники")
	ctx := context.Background()
	rep, err := svc.Employees(ctx, c.ID, "", nil, "name", "2025-05")
	if err != nil {
		t.Fatal(err)
	}
	if len(rep.Employees) < 6 || rep.Origin != "test" {
		t.Fatalf("сотрудников %d", len(rep.Employees))
	}
	var want int64
	db.Raw(`SELECT COALESCE(SUM(amount_kopecks),0) FROM expenses WHERE client_id = ? AND category = 'Зарплата' AND date >= '2025-05-01' AND date <= '2025-05-31'`, c.ID).Scan(&want)
	if rep.PayrollKopecks != want {
		t.Fatalf("ФОТ %d, настоящая оплата труда %d", rep.PayrollKopecks, want)
	}
	var byDept int64
	for _, g := range rep.Departments {
		byDept += g.PayrollKopecks
	}
	if byDept != want {
		t.Fatalf("ФОТ по отделам %d, итог %d", byDept, want)
	}
	for i := 1; i < len(rep.Employees); i++ {
		if rep.Employees[i-1].Name > rep.Employees[i].Name {
			t.Fatal("не по имени")
		}
	}
	pay, _ := svc.Employees(ctx, c.ID, "", nil, "payroll", "2025-05")
	for i := 1; i < len(pay.Employees); i++ {
		if pay.Employees[i-1].PayrollKopecks < pay.Employees[i].PayrollKopecks {
			t.Fatal("не по ФОТ")
		}
	}
	pos, _ := svc.Employees(ctx, c.ID, "", nil, "position", "2025-05")
	if pos.Employees[0].Position != "директор" {
		t.Fatalf("первым по должности %q", pos.Employees[0].Position)
	}
	// поиск по части должности без учёта регистра; фильтр по отделу
	found, _ := svc.Employees(ctx, c.ID, "ДИРЕКТОР", nil, "name", "2025-05")
	if len(found.Employees) != 1 || found.Employees[0].Position != "директор" {
		t.Fatalf("поиск: %+v", found.Employees)
	}
	none, _ := svc.Employees(ctx, c.ID, "нет такого", nil, "name", "2025-05")
	if len(none.Employees) != 0 || none.PayrollKopecks != 0 {
		t.Fatal("пустой поиск")
	}
	dim, _ := svc.Dimensions(ctx, c.ID)
	var office uuid.UUID
	for _, d := range dim.Departments {
		if d.Kind == "office" {
			office = d.ID
		}
	}
	inOffice, _ := svc.Employees(ctx, c.ID, "", &office, "name", "2025-05")
	if len(inOffice.Employees) == 0 || len(inOffice.Employees) >= len(rep.Employees) {
		t.Fatalf("фильтр по отделу: %d из %d", len(inOffice.Employees), len(rep.Employees))
	}
	if _, err := svc.Employees(ctx, c.ID, "", ptr(uuid.New()), "name", "2025-05"); err != stores.ErrUnknownDept {
		t.Errorf("неизвестный отдел: %v", err)
	}
	if _, err := svc.Employees(ctx, c.ID, "", nil, "salary", "2025-05"); err != stores.ErrInvalidSort {
		t.Errorf("сортировка: %v", err)
	}
	// уволенный до месяца в списке месяца не показывается
	late, _ := svc.Employees(ctx, c.ID, "", nil, "name", "2025-12")
	for _, e := range late.Employees {
		if e.FiredOn != nil && e.FiredOn.Time().Before(day(2025, 12, 1)) {
			t.Errorf("уволен %v, а показан в декабре", e.FiredOn.Time())
		}
	}
}

func TestNoSplitClient(t *testing.T) {
	db := testutil.NewDB(t)
	c := seed(t, db, "Без разбивки")
	if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: day(2025, 12, 31), BalanceKopecks: rub(1)}).Error; err != nil {
		t.Fatal(err)
	}
	svc := &stores.Service{DB: db, Reports: &reports.Service{DB: db}}
	ctx := context.Background()
	dim, err := svc.Dimensions(ctx, c.ID)
	if err != nil || dim.HasSplit || len(dim.Stores) != 0 || len(dim.Employees) != 0 {
		t.Fatalf("без разбивки: %+v %v", dim, err)
	}
	ov, err := svc.Overview(ctx, c.ID, "year", "", nil)
	if err != nil || ov.HasSplit || ov.Message == "" || len(ov.Stores) != 0 {
		t.Fatalf("обзор без разбивки: %+v %v", ov, err)
	}
	emp, err := svc.Employees(ctx, c.ID, "", nil, "", "")
	if err != nil || emp.HasSplit || emp.Placeholder == nil || emp.Message != "" {
		t.Fatalf("сотрудники без разбивки: %+v %v", emp, err)
	}
}
