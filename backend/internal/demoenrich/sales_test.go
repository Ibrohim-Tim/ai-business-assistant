package demoenrich_test

import (
	"context"
	"strings"
	"testing"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/control"
	"assistant-backend/internal/demodata"
	"assistant-backend/internal/demoenrich"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func salesClient(t *testing.T, db *gorm.DB) models.Client {
	t.Helper()
	var c models.Client
	if err := db.Where("name = ?", demoenrich.SalesClientName).First(&c).Error; err != nil {
		t.Fatal(err)
	}
	return c
}

func TestSeedSalesClientWritesTwoSourceStoresWithDailySalesAndAClosedMonth(t *testing.T) {
	db := testutil.NewDB(t)
	rep, err := demoenrich.SeedSalesClient(db)
	if err != nil {
		t.Fatal(err)
	}
	if !rep.Seeded || !rep.ProfileAdded || !rep.StoresAdded || rep.Days == 0 {
		t.Errorf("первый запуск: %+v", rep)
	}
	c := salesClient(t, db)
	if c.Kind != models.ClientKindDemo || c.Name == demodata.ClientName || c.Name == demodata.IncomeClientName {
		t.Errorf("клиент: %+v", c)
	}
	var stores []models.Store
	if err := db.Where("client_id = ?", c.ID).Order("code").Find(&stores).Error; err != nil {
		t.Fatal(err)
	}
	if len(stores) != 2 || stores[0].Code != "A" || stores[1].Code != "B" || stores[0].Origin != models.OriginSource || stores[1].Origin != models.OriginSource ||
		stores[0].Name != demoenrich.SalesStoreAName || stores[1].Name != demoenrich.SalesStoreBName {
		t.Fatalf("магазины: %+v", stores)
	}
	var cp models.ClientProfile
	if err := db.Where("client_id = ?", c.ID).First(&cp).Error; err != nil || cp.BusinessKind != models.BusinessRetail {
		t.Errorf("профиль клиента: %+v %v", cp, err)
	}
	var run models.LoadRun
	if err := db.Where("client_id = ?", c.ID).First(&run).Error; err != nil || run.ClosedThrough != demoenrich.SalesClosedThrough {
		t.Errorf("запись загрузки: %+v %v", run, err)
	}
	var srcs []models.DataSource
	if err := db.Where("client_id = ?", c.ID).Order("store_id").Find(&srcs).Error; err != nil || len(srcs) != 2 {
		t.Fatalf("источники: %+v %v", srcs, err)
	}
	if srcs[0].SHA256 == srcs[1].SHA256 || srcs[0].Status != models.SourceStatusLoaded {
		t.Errorf("источники: %+v", srcs)
	}
	// продажи Б кончаются раньше, чем у А; у обоих нет пропусков внутри
	for _, s := range stores {
		var r struct {
			First, Last time.Time
			N           int
		}
		if err := db.Raw(`SELECT MIN(day) AS first, MAX(day) AS last, CAST(COUNT(*) AS int) AS n FROM sales_daily WHERE store_id = ?`, s.ID).Scan(&r).Error; err != nil {
			t.Fatal(err)
		}
		if want := int(r.Last.Sub(r.First).Hours()/24) + 1; r.N != want {
			t.Errorf("магазин %s: дней %d, подряд должно быть %d", s.Code, r.N, want)
		}
		if s.Code == "B" && !r.Last.Equal(demoenrich.SalesStoreBLastDay) {
			t.Errorf("Б кончается %v", r.Last)
		}
		if s.Code == "A" && !r.Last.After(demoenrich.SalesStoreBLastDay.AddDate(0, 0, 10)) {
			t.Errorf("А кончается рано: %v", r.Last)
		}
	}
}

func TestSalesClientSalesEqualBooksExceptTheTwoPlantedMonths(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demoenrich.SeedSalesClient(db); err != nil {
		t.Fatal(err)
	}
	c := salesClient(t, db)
	var rows []struct {
		Month        string
		Sales, Books int64
	}
	if err := db.Raw(`SELECT m.month AS month, CAST(COALESCE(s.amount, 0) AS bigint) AS sales, CAST(m.amount AS bigint) AS books FROM
		(SELECT to_char(date, 'YYYY-MM') AS month, SUM(amount_kopecks) AS amount FROM incomes WHERE client_id = ? GROUP BY 1) m
		LEFT JOIN (SELECT to_char(day, 'YYYY-MM') AS month, SUM(revenue_kopecks) AS amount FROM sales_daily WHERE client_id = ? GROUP BY 1) s ON s.month = m.month
		ORDER BY m.month`, c.ID, c.ID).Scan(&rows).Error; err != nil {
		t.Fatal(err)
	}
	planted := 0
	for _, r := range rows {
		switch {
		case r.Month >= "2026-09":
			// последний месяц данных не закрыт и у магазина Б неполный: в сверке не участвует
		case r.Month == demoenrich.SalesMonthImportant:
			planted++
			if d := r.Sales - r.Books; d < 1_000_000 || d*100 >= r.Books*5 {
				t.Errorf("%s: продажи больше учёта на %d коп. из %d, ожидалось не меньше 10 000 ₽ и меньше 5%%", r.Month, d, r.Books)
			}
		case r.Month == demoenrich.SalesMonthAttention:
			planted++
			if d := r.Books - r.Sales; d < 100_000 || d >= 1_000_000 {
				t.Errorf("%s: продажи меньше учёта на %d коп. из %d, ожидалось от 1 000 до 10 000 ₽", r.Month, d, r.Books)
			}
		default:
			if r.Sales != r.Books {
				t.Errorf("%s: продажи %d не равны учёту %d", r.Month, r.Sales, r.Books)
			}
		}
	}
	if planted != 2 {
		t.Errorf("намеренных расхождений %d", planted)
	}
}

func TestSalesClientGivesTheExpectedFindingsAndQualityRows(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demoenrich.SeedSalesClient(db); err != nil {
		t.Fatal(err)
	}
	c := salesClient(t, db)
	svc := &control.Service{DB: db}
	list, err := svc.Findings(context.Background(), c.ID, true)
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]string{}
	for _, f := range append(append([]control.Finding{}, list.Findings...), list.Resolved...) {
		if f.ID == control.RuleSalesRecon || f.ID == control.RuleSalesSourceGap {
			got[f.Key] = f.Importance
		}
	}
	want := map[string]string{
		"sales_recon|network|" + demoenrich.SalesMonthImportant: control.Important,
		"sales_recon|network|" + demoenrich.SalesMonthAttention: control.Attention,
		"sales_source_gap|B|2026-09-10":                         control.Attention,
	}
	if len(got) != len(want) {
		t.Fatalf("находки сверки: %v", got)
	}
	for k, v := range want {
		if got[k] != v {
			t.Errorf("находка %s: %q, ожидалось %q (все: %v)", k, got[k], v, got)
		}
	}
	q, err := svc.Quality(context.Background(), c.ID)
	if err != nil {
		t.Fatal(err)
	}
	res := map[string]string{}
	for _, ch := range q.Checks {
		if strings.HasPrefix(ch.ID, "sales_") {
			res[ch.ID] = ch.Result
		}
	}
	if res["sales_source_a"] != "ok" || res["sales_source_b"] != "issues" || res["sales_recon"] != "issues" || len(res) != 3 {
		t.Errorf("проверки качества: %v", res)
	}
}

func TestSeedSalesClientIsIdempotentAndLeavesTheOtherDemosAlone(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demoenrich.SeedSalesClient(db); err != nil {
		t.Fatal(err)
	}
	c := salesClient(t, db)
	count := func(m any) int64 {
		var n int64
		if err := db.Model(m).Where("client_id = ?", c.ID).Count(&n).Error; err != nil {
			t.Fatal(err)
		}
		return n
	}
	before := [...]int64{count(&models.Store{}), count(&models.SalesDaily{}), count(&models.StoreMarginDay{}), count(&models.DataSource{}), count(&models.LoadRun{}), count(&models.Income{})}
	rep, err := demoenrich.SeedSalesClient(db)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Seeded || rep.ProfileAdded || rep.StoresAdded || rep.Days != 0 {
		t.Errorf("повтор: %+v", rep)
	}
	after := [...]int64{count(&models.Store{}), count(&models.SalesDaily{}), count(&models.StoreMarginDay{}), count(&models.DataSource{}), count(&models.LoadRun{}), count(&models.Income{})}
	if before != after {
		t.Errorf("повтор изменил данные: %v -> %v", before, after)
	}
	var others int64
	if err := db.Model(&models.Client{}).Where("name IN ?", []string{demodata.ClientName, demodata.IncomeClientName}).Count(&others).Error; err != nil || others != 0 {
		t.Errorf("другие демо-клиенты не создаются: %d %v", others, err)
	}
}

func TestSeedSalesClientRefusesARealClientOfTheSameName(t *testing.T) {
	db := testutil.NewDB(t)
	real := models.Client{Name: demoenrich.SalesClientName, Industry: "x", Kind: models.ClientKindReal}
	if err := db.Create(&real).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := demoenrich.SeedSalesClient(db); err == nil {
		t.Fatal("настоящий клиент с таким именем должен отвергаться")
	}
	var n int64
	if err := db.Model(&models.Store{}).Where("client_id = ?", real.ID).Count(&n).Error; err != nil || n != 0 {
		t.Errorf("у настоящего клиента магазинов быть не должно: %d %v", n, err)
	}
}

// Доля магазина А в обычном месяце равна 60% выручки месяца, остальное у Б (спецификация записана здесь отдельно от кода).
func TestSalesClientSplitsAnOrdinaryMonthSixtyForty(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demoenrich.SeedSalesClient(db); err != nil {
		t.Fatal(err)
	}
	c := salesClient(t, db)
	var rows []struct {
		Code string
		Sum  int64
	}
	if err := db.Raw(`SELECT s.code, CAST(SUM(d.revenue_kopecks) AS bigint) AS sum FROM sales_daily d JOIN stores s ON s.id = d.store_id
		WHERE d.client_id = ? AND to_char(d.day, 'YYYY-MM') = '2026-05' GROUP BY s.code`, c.ID).Scan(&rows).Error; err != nil {
		t.Fatal(err)
	}
	sum := map[string]int64{}
	for _, r := range rows {
		sum[r.Code] = r.Sum
	}
	total := sum["A"] + sum["B"]
	if total == 0 || sum["A"] != total*60/100 || sum["B"] != total-total*60/100 {
		t.Errorf("доли: А %d, Б %d из %d", sum["A"], sum["B"], total)
	}
}

// Остаток от деления выручки месяца на дни идёт в первый день месяца, а себестоимость дня продаж равна себестоимости свёртки маржи вместе с вероятно ошибочной.
func TestSalesClientPutsTheRemainderOnTheFirstDayAndKeepsCostEqualToTheMarginRow(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demoenrich.SeedSalesClient(db); err != nil {
		t.Fatal(err)
	}
	c := salesClient(t, db)
	var may struct{ Total int64 }
	if err := db.Raw(`SELECT CAST(SUM(amount_kopecks) AS bigint) AS total FROM incomes WHERE client_id = ? AND to_char(date, 'YYYY-MM') = '2026-05'`, c.ID).Scan(&may).Error; err != nil {
		t.Fatal(err)
	}
	share := may.Total * 60 / 100
	per, rest := share/31, share%31
	if rest == 0 {
		t.Skip("остатка нет: проверять первый день нечем")
	}
	var days []struct {
		Day     string
		Revenue int64
	}
	if err := db.Raw(`SELECT to_char(d.day, 'YYYY-MM-DD') AS day, d.revenue_kopecks AS revenue FROM sales_daily d JOIN stores s ON s.id = d.store_id
		WHERE d.client_id = ? AND s.code = 'A' AND d.day IN ('2026-05-01', '2026-05-02')`, c.ID).Scan(&days).Error; err != nil {
		t.Fatal(err)
	}
	got := map[string]int64{}
	for _, r := range days {
		got[r.Day] = r.Revenue
	}
	if got["2026-05-01"] != per+rest || got["2026-05-02"] != per {
		t.Errorf("остаток: первый день %d (ожидалось %d), второй %d (ожидалось %d)", got["2026-05-01"], per+rest, got["2026-05-02"], per)
	}
	var diff int64
	if err := db.Raw(`SELECT COUNT(*) FROM sales_daily d JOIN store_margin_days m ON m.store_id = d.store_id AND m.date = d.day
		WHERE d.client_id = ? AND d.cost_kopecks <> m.cost_kopecks + m.cost_suspect_kopecks`, c.ID).Scan(&diff).Error; err != nil {
		t.Fatal(err)
	}
	var suspect int64
	if err := db.Raw(`SELECT COUNT(*) FROM store_margin_days WHERE client_id = ? AND cost_suspect_kopecks > 0`, c.ID).Scan(&suspect).Error; err != nil {
		t.Fatal(err)
	}
	if diff != 0 || suspect == 0 {
		t.Errorf("себестоимость дня продаж не равна свёртке маржи: расхождений %d, дней с вероятной ошибкой %d (ожидалось > 0 для проверки)", diff, suspect)
	}
}
