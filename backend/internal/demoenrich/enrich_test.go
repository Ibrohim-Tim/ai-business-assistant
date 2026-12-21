package demoenrich_test

import (
	"errors"
	"fmt"
	"sort"
	"testing"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/demodata"
	"assistant-backend/internal/demoenrich"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func seedDemo(t *testing.T, db *gorm.DB) models.Client {
	t.Helper()
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatalf("запись демо-датасета: %v", err)
	}
	var c models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&c).Error; err != nil {
		t.Fatal(err)
	}
	return c
}

func count(t *testing.T, db *gorm.DB, model any, clientID uuid.UUID) int64 {
	t.Helper()
	var n int64
	if err := db.Model(model).Where("client_id = ?", clientID).Count(&n).Error; err != nil {
		t.Fatal(err)
	}
	return n
}

func sum(t *testing.T, db *gorm.DB, table string, clientID uuid.UUID) int64 {
	t.Helper()
	var s int64
	if err := db.Raw("SELECT COALESCE(SUM(amount_kopecks), 0) FROM "+table+" WHERE client_id = ?", clientID).Scan(&s).Error; err != nil {
		t.Fatal(err)
	}
	return s
}

// splitTables — всё, что строит разбивка.
func splitTables() map[string]any {
	return map[string]any{"stores": &models.Store{}, "departments": &models.Department{}, "employees": &models.Employee{},
		"income_allocations": &models.IncomeAllocation{}, "expense_allocations": &models.ExpenseAllocation{}}
}

// fingerprint — отпечаток разбивки без идентификаторов: порядок магазинов, их названия и даты, доли по магазинам.
func fingerprint(t *testing.T, db *gorm.DB, clientID uuid.UUID) string {
	t.Helper()
	var st []models.Store
	if err := db.Where("client_id = ?", clientID).Order("code").Find(&st).Error; err != nil {
		t.Fatal(err)
	}
	out := ""
	for _, s := range st {
		var inc, exp int64
		db.Raw("SELECT COALESCE(SUM(amount_kopecks),0) FROM income_allocations WHERE store_id = ?", s.ID).Scan(&inc)
		db.Raw("SELECT COALESCE(SUM(amount_kopecks),0) FROM expense_allocations WHERE store_id = ?", s.ID).Scan(&exp)
		out += fmt.Sprintf("%s|%s|%s|%d|%d;", s.Code, s.Name, s.OpenedOn.Format("2006-01-02"), inc, exp)
	}
	return out
}

func storeIDs(t *testing.T, db *gorm.DB, clientID uuid.UUID) []string {
	t.Helper()
	var ids []string
	if err := db.Model(&models.Store{}).Where("client_id = ?", clientID).Order("code").Pluck("id", &ids).Error; err != nil {
		t.Fatal(err)
	}
	return ids
}

func TestEnrichBuildsFourOpenStoresWithShares(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	before := map[string]int64{}
	for name, m := range map[string]any{"incomes": &models.Income{}, "expenses": &models.Expense{}, "balances": &models.BalanceSnapshot{},
		"receivables": &models.Receivable{}, "payables": &models.Payable{}, "deadlines": &models.Deadline{}, "withdrawals": &models.CashWithdrawal{}, "tax": &models.TaxProfile{}} {
		before[name] = count(t, db, m, c.ID)
	}
	incSum, expSum := sum(t, db, "incomes", c.ID), sum(t, db, "expenses", c.ID)

	rep, err := demoenrich.Enrich(db)
	if err != nil {
		t.Fatal(err)
	}
	if rep.TaxProfileAdded || !rep.SplitAdded || rep.Stores != 4 {
		t.Fatalf("отчёт: %+v (профиль уже есть в датасете, разбивка новая, магазинов четыре)", rep)
	}
	// настоящие строки не тронуты
	for name, m := range map[string]any{"incomes": &models.Income{}, "expenses": &models.Expense{}, "balances": &models.BalanceSnapshot{},
		"receivables": &models.Receivable{}, "payables": &models.Payable{}, "deadlines": &models.Deadline{}, "withdrawals": &models.CashWithdrawal{}, "tax": &models.TaxProfile{}} {
		if got := count(t, db, m, c.ID); got != before[name] {
			t.Errorf("%s: было %d, стало %d", name, before[name], got)
		}
	}
	if sum(t, db, "incomes", c.ID) != incSum || sum(t, db, "expenses", c.ID) != expSum {
		t.Error("суммы доходов или расходов изменились")
	}

	var st []models.Store
	if err := db.Where("client_id = ?", c.ID).Order("code").Find(&st).Error; err != nil {
		t.Fatal(err)
	}
	if len(st) != 4 {
		t.Fatalf("магазинов %d, ожидалось 4", len(st))
	}
	names := map[string]bool{}
	for i, s := range st {
		if s.Code != fmt.Sprintf("S%d", i+1) || s.ClosedOn != nil || s.Origin != models.OriginInvented {
			t.Errorf("магазин %d: %+v (ожидался открытый выдуманный S%d)", i+1, s, i+1)
		}
		names[s.Name] = true
	}
	if len(names) != 4 {
		t.Errorf("названия магазинов не различаются: %v", names)
	}

	// доли сходятся с настоящими суммами до копейки: по всему клиенту и по каждой строке
	if got := sum(t, db, "income_allocations", c.ID); got != incSum {
		t.Errorf("доли доходов %d, доходы %d", got, incSum)
	}
	if got := sum(t, db, "expense_allocations", c.ID); got != expSum {
		t.Errorf("доли расходов %d, расходы %d", got, expSum)
	}
	var badInc, badExp int64
	db.Raw(`SELECT COUNT(*) FROM incomes i WHERE i.client_id = ? AND i.amount_kopecks <> (SELECT COALESCE(SUM(a.amount_kopecks),0) FROM income_allocations a WHERE a.income_id = i.id)`, c.ID).Scan(&badInc)
	db.Raw(`SELECT COUNT(*) FROM expenses e WHERE e.client_id = ? AND e.amount_kopecks <> (SELECT COALESCE(SUM(a.amount_kopecks),0) FROM expense_allocations a WHERE a.expense_id = e.id)`, c.ID).Scan(&badExp)
	if badInc != 0 || badExp != 0 {
		t.Errorf("строк с долями не равными сумме: доходов %d, расходов %d", badInc, badExp)
	}
	// у каждого магазина есть продажи и расходы, в том числе в последнем месяце данных
	for _, s := range st {
		var inc, last, exp int64
		db.Raw("SELECT COALESCE(SUM(amount_kopecks),0) FROM income_allocations WHERE store_id = ?", s.ID).Scan(&inc)
		db.Raw(`SELECT COALESCE(SUM(a.amount_kopecks),0) FROM income_allocations a JOIN incomes i ON i.id = a.income_id
		        WHERE a.store_id = ? AND i.date >= ?`, s.ID, demodata.AnchorToday.AddDate(0, -1, 0)).Scan(&last)
		db.Raw("SELECT COALESCE(SUM(amount_kopecks),0) FROM expense_allocations WHERE store_id = ?", s.ID).Scan(&exp)
		if inc <= 0 || last <= 0 || exp <= 0 {
			t.Errorf("магазин %s: продажи %d, продажи последнего месяца %d, расходы %d: у каждого должны быть все три", s.Code, inc, last, exp)
		}
	}
	if count(t, db, &models.Employee{}, c.ID) == 0 || count(t, db, &models.Department{}, c.ID) != 6 {
		t.Errorf("отделов %d (ожидалось 6: четыре магазина, склад, офис), сотрудников %d", count(t, db, &models.Department{}, c.ID), count(t, db, &models.Employee{}, c.ID))
	}
}

func TestEnrichIsIdempotent(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	ids := storeIDs(t, db, c.ID)
	rows := map[string]int64{}
	for name, m := range splitTables() {
		rows[name] = count(t, db, m, c.ID)
	}
	fp := fingerprint(t, db, c.ID)
	for run := 2; run <= 3; run++ {
		rep, err := demoenrich.Enrich(db)
		if err != nil {
			t.Fatal(err)
		}
		if rep.TaxProfileAdded || rep.SplitAdded || rep.Stores != 4 {
			t.Fatalf("запуск %d: %+v, ничего не должно добавляться", run, rep)
		}
		if got := storeIDs(t, db, c.ID); fmt.Sprint(got) != fmt.Sprint(ids) {
			t.Fatalf("запуск %d: идентификаторы магазинов изменились (телефон хранит выбор плашки по ним)", run)
		}
		for name, m := range splitTables() {
			if got := count(t, db, m, c.ID); got != rows[name] {
				t.Errorf("запуск %d: %s было %d, стало %d", run, name, rows[name], got)
			}
		}
		if got := fingerprint(t, db, c.ID); got != fp {
			t.Errorf("запуск %d: отпечаток разбивки изменился", run)
		}
	}
}

func TestEnrichAddsAMissingTaxProfileAndKeepsAnExistingOne(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	if err := db.Where("client_id = ?", c.ID).Delete(&models.TaxProfile{}).Error; err != nil {
		t.Fatal(err)
	}
	rep, err := demoenrich.Enrich(db)
	if err != nil || !rep.TaxProfileAdded {
		t.Fatalf("профиль не добавлен: %+v %v", rep, err)
	}
	var tp models.TaxProfile
	if err := db.Where("client_id = ?", c.ID).First(&tp).Error; err != nil {
		t.Fatal(err)
	}
	if tp.Regime != models.TaxRegimeUSNIncomeExpense || tp.RateBps != models.DefaultTaxRateBps || tp.MinTaxBps != models.DefaultMinTaxBps {
		t.Errorf("профиль: %+v", tp)
	}
	if n := count(t, db, &models.TaxProfile{}, c.ID); n != 1 {
		t.Errorf("профилей %d, ожидался один", n)
	}
	// чужое значение (профиль, изменённый вручную) не затирается
	if err := db.Model(&models.TaxProfile{}).Where("client_id = ?", c.ID).Update("rate_bps", 600).Error; err != nil {
		t.Fatal(err)
	}
	rep, err = demoenrich.Enrich(db)
	if err != nil || rep.TaxProfileAdded {
		t.Fatalf("второй запуск: %+v %v", rep, err)
	}
	db.Where("client_id = ?", c.ID).First(&tp)
	if tp.RateBps != 600 || count(t, db, &models.TaxProfile{}, c.ID) != 1 {
		t.Errorf("готовый профиль изменён: %+v", tp)
	}
}

func TestEnrichRefusesWithoutDemoData(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demoenrich.Enrich(db); !errors.Is(err, demoenrich.ErrNoDemo) {
		t.Fatalf("пустая база: %v", err)
	}
	// клиент есть, строк нет: тоже отказ, и ничего не записано
	c := models.Client{Name: demodata.ClientName, Industry: demodata.ClientIndustry}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := demoenrich.Enrich(db); !errors.Is(err, demoenrich.ErrNoDemo) {
		t.Fatalf("клиент без строк: %v", err)
	}
	if count(t, db, &models.TaxProfile{}, c.ID) != 0 || count(t, db, &models.Store{}, c.ID) != 0 {
		t.Error("отказ оставил записи")
	}
}

func TestEnrichDoesNotTouchOtherClients(t *testing.T) {
	db := testutil.NewDB(t)
	other := testutil.CreateClient(t, db, "Другой клиент", "")
	st := models.Store{ClientID: other.ID, Code: "S1", Name: "Чужой магазин", Address: "ул. Тестовая, 1", AreaM2: 10, OpenedOn: demodata.StartDate, Origin: models.OriginInvented}
	if err := db.Create(&st).Error; err != nil {
		t.Fatal(err)
	}
	seedDemo(t, db)
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	if count(t, db, &models.Store{}, other.ID) != 1 || count(t, db, &models.TaxProfile{}, other.ID) != 0 || count(t, db, &models.IncomeAllocation{}, other.ID) != 0 {
		t.Error("дополнение демо задело чужого клиента")
	}
}

// Повторная запись с --reset не оставляет разбивку без долей: она убирается целиком и строится заново теми же магазинами.
func TestResetRemovesTheSplitAndEnrichRebuildsTheSame(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	fp := fingerprint(t, db, c.ID)
	other := testutil.CreateClient(t, db, "Соседний клиент", "")
	if err := db.Create(&models.Store{ClientID: other.ID, Code: "S1", Name: "Соседний магазин", Address: "ул. Тестовая, 1", AreaM2: 10, OpenedOn: demodata.StartDate, Origin: models.OriginInvented}).Error; err != nil {
		t.Fatal(err)
	}

	if _, err := demodata.Seed(db, demodata.Generate(), true); err != nil {
		t.Fatalf("сброс: %v", err)
	}
	for name, m := range splitTables() {
		if n := count(t, db, m, c.ID); n != 0 {
			t.Errorf("после --reset осталось %s: %d (магазины без долей)", name, n)
		}
	}
	if count(t, db, &models.Store{}, other.ID) != 1 {
		t.Error("сброс демо задел чужого клиента")
	}
	rep, err := demoenrich.Enrich(db)
	if err != nil || !rep.SplitAdded || rep.Stores != 4 {
		t.Fatalf("после сброса: %+v %v", rep, err)
	}
	if got := fingerprint(t, db, c.ID); got != fp {
		t.Errorf("разбивка после сброса другая:\n%s\n%s", fp, got)
	}
}

func TestStoreNamesAreMadeUp(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	var names []string
	db.Model(&models.Store{}).Where("client_id = ?", c.ID).Order("code").Pluck("name", &names)
	sort.Strings(names)
	for _, n := range names {
		if len(n) < len("Магазин №1 (ул. ") || n[:len("Магазин №")] != "Магазин №" {
			t.Errorf("название %q не из выдуманного набора «Магазин №N (ул. …)»", n)
		}
	}
}

// Отпечаток разбивки закреплён: сид, число магазинов и средняя зарплата в Config, а также правила dimensions дают одни и те же магазины, доли и
// число сотрудников на любой машине. Менять числа ниже можно только вместе с осознанным изменением Config или правил разбивки (как отпечаток
// расходов демо в demodata: TestDemoExpensesAreUnchangedByKeys).
func TestSplitFingerprintIsPinned(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	const want = "S1|Магазин №1 (ул. Примерная)|2024-12-01|1445935180|886273705;" +
		"S2|Магазин №2 (ул. Пробная)|2024-12-01|1543927731|907387884;" +
		"S3|Магазин №3 (ул. Примерная)|2024-12-01|1108100695|788267848;" +
		"S4|Магазин №4 (ул. Пробная)|2024-12-01|1205436394|768335844;"
	if got := fingerprint(t, db, c.ID); got != want {
		t.Errorf("отпечаток разбивки изменился:\n%s\nбыло:\n%s", got, want)
	}
	for name, want := range map[string]int64{"сотрудников": 22} {
		if got := count(t, db, &models.Employee{}, c.ID); got != want {
			t.Errorf("%s %d, ожидалось %d", name, got, want)
		}
	}
	if got := count(t, db, &models.IncomeAllocation{}, c.ID); got != 1080 {
		t.Errorf("долей доходов %d, ожидалось 1080 (по строке дохода на каждый из четырёх магазинов)", got)
	}
	if got := count(t, db, &models.ExpenseAllocation{}, c.ID); got != 2554 {
		t.Errorf("долей расходов %d, ожидалось 2554", got)
	}
}

// Профиль клиента демо (смешанный вид, учёт по оплате, не плательщик НДС) добавляется один раз; изменённый нашей стороной профиль повторный
// запуск не затирает. «Смешанный» нужен демо: у видов «услуги» и «онлайн» магазинов нет, а демо показывает разбивку.
func TestEnrichSeedsTheClientProfileOnceAndKeepsChanges(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	rep, err := demoenrich.Enrich(db)
	if err != nil || !rep.ClientProfileAdded {
		t.Fatalf("профиль клиента не добавлен: %+v %v", rep, err)
	}
	var cp models.ClientProfile
	if err := db.Where("client_id = ?", c.ID).First(&cp).Error; err != nil {
		t.Fatal(err)
	}
	if cp.BusinessKind != models.BusinessMixed || cp.AccountingMethod != models.AccountingCash || cp.VATPayer == nil || *cp.VATPayer {
		t.Fatalf("профиль демо: %+v", cp)
	}
	if !clientprofile.StoresApplicable(demoenrich.DemoBusinessKind) {
		t.Fatal("у вида демо магазинов нет: плашка и экраны демо не появятся")
	}
	if err := db.Model(&models.ClientProfile{}).Where("client_id = ?", c.ID).Update("business_kind", models.BusinessRetail).Error; err != nil {
		t.Fatal(err)
	}
	rep, err = demoenrich.Enrich(db)
	if err != nil || rep.ClientProfileAdded {
		t.Fatalf("второй запуск: %+v %v", rep, err)
	}
	db.Where("client_id = ?", c.ID).First(&cp)
	if cp.BusinessKind != models.BusinessRetail || count(t, db, &models.ClientProfile{}, c.ID) != 1 {
		t.Errorf("готовый профиль затёрт или продублирован: %+v", cp)
	}
}

// Состав остатка демо: счёт и деньги в пути в сумме дают остаток каждого снимка до копейки, главная цифра, касса и поступления не тронуты;
// деньги в пути равны поступлениям двух дней, но не больше остатка; повтор ничего не меняет.
func TestEnrichAddsBalanceBreakdown(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	var before []models.BalanceSnapshot
	if err := db.Where("client_id = ?", c.ID).Order("date").Find(&before).Error; err != nil || len(before) == 0 {
		t.Fatalf("снимки: %d %v", len(before), err)
	}
	for _, b := range before {
		if b.AccountBalanceKopecks != nil || b.TransitBalanceKopecks != nil {
			t.Fatal("у свежего демо состав уже есть: тест ничего не проверяет")
		}
	}
	rep, err := demoenrich.Enrich(db)
	if err != nil {
		t.Fatal(err)
	}
	if rep.BreakdownRows != len(before) {
		t.Errorf("добавлено %d снимков из %d", rep.BreakdownRows, len(before))
	}
	var after []models.BalanceSnapshot
	if err := db.Where("client_id = ?", c.ID).Order("date").Find(&after).Error; err != nil {
		t.Fatal(err)
	}
	if len(after) != len(before) {
		t.Fatalf("число снимков: %d, было %d", len(after), len(before))
	}
	nonZero := 0
	for i, a := range after {
		b := before[i]
		if a.BalanceKopecks != b.BalanceKopecks || *a.CashBalanceKopecks != *b.CashBalanceKopecks || *a.AccountReceiptsKopecks != *b.AccountReceiptsKopecks || *a.AccountPaymentsKopecks != *b.AccountPaymentsKopecks {
			t.Fatalf("%s: прежние поля изменены", a.Date.Format("2006-01-02"))
		}
		if a.AccountBalanceKopecks == nil || a.TransitBalanceKopecks == nil {
			t.Fatalf("%s: состава нет", a.Date.Format("2006-01-02"))
		}
		if *a.AccountBalanceKopecks+*a.TransitBalanceKopecks != a.BalanceKopecks {
			t.Fatalf("%s: счёт %d + в пути %d != остаток %d", a.Date.Format("2006-01-02"), *a.AccountBalanceKopecks, *a.TransitBalanceKopecks, a.BalanceKopecks)
		}
		want := *a.AccountReceiptsKopecks
		if i > 0 {
			want += *after[i-1].AccountReceiptsKopecks
		}
		want = min(max(a.BalanceKopecks, 0), want)
		if *a.TransitBalanceKopecks != want {
			t.Fatalf("%s: в пути %d, ожидалось %d", a.Date.Format("2006-01-02"), *a.TransitBalanceKopecks, want)
		}
		if *a.TransitBalanceKopecks != 0 {
			nonZero++
		}
	}
	if nonZero == 0 {
		t.Error("деньги в пути нулевые во всех снимках: на экране показывать нечего")
	}

	rep2, err := demoenrich.Enrich(db)
	if err != nil {
		t.Fatal(err)
	}
	if rep2.BreakdownRows != 0 {
		t.Errorf("повтор изменил %d снимков", rep2.BreakdownRows)
	}
	var again []models.BalanceSnapshot
	_ = db.Where("client_id = ?", c.ID).Order("date").Find(&again).Error
	for i := range again {
		if *again[i].TransitBalanceKopecks != *after[i].TransitBalanceKopecks || *again[i].AccountBalanceKopecks != *after[i].AccountBalanceKopecks {
			t.Fatal("повтор перезаписал состав")
		}
	}
}

// Крайние случаи состава: деньги в пути не больше остатка, а при отрицательном остатке равны нулю (весь остаток на счёте).
func TestEnrichBreakdownClampsTransitToTheBalance(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	var days []models.BalanceSnapshot
	if err := db.Where("client_id = ?", c.ID).Order("date").Limit(10).Find(&days).Error; err != nil || len(days) < 10 {
		t.Fatalf("снимки: %d %v", len(days), err)
	}
	small, negative := days[5], days[8]
	// поступления дня и предыдущего больше остатка: «в пути» упирается в остаток
	if err := db.Model(&models.BalanceSnapshot{}).Where("id = ?", small.ID).
		Updates(map[string]any{"balance_kopecks": 1000, "account_receipts_kopecks": 5000}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Model(&models.BalanceSnapshot{}).Where("id = ?", negative.ID).
		Updates(map[string]any{"balance_kopecks": -500, "account_receipts_kopecks": 5000}).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	get := func(id any) models.BalanceSnapshot {
		var s models.BalanceSnapshot
		if err := db.Where("id = ?", id).First(&s).Error; err != nil {
			t.Fatal(err)
		}
		return s
	}
	if s := get(small.ID); *s.TransitBalanceKopecks != 1000 || *s.AccountBalanceKopecks != 0 {
		t.Errorf("остаток меньше поступлений: в пути %d, на счёте %d, ожидалось 1000 и 0", *s.TransitBalanceKopecks, *s.AccountBalanceKopecks)
	}
	if s := get(negative.ID); *s.TransitBalanceKopecks != 0 || *s.AccountBalanceKopecks != -500 {
		t.Errorf("отрицательный остаток: в пути %d, на счёте %d, ожидалось 0 и -500", *s.TransitBalanceKopecks, *s.AccountBalanceKopecks)
	}
}

func TestEnrichRefusesARealClientWithTheDemoName(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	if err := db.Model(&models.Client{}).Where("id = ?", c.ID).Update("kind", models.ClientKindReal).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Where("client_id = ?", c.ID).Delete(&models.TaxProfile{}).Error; err != nil {
		t.Fatal(err)
	}
	stores := count(t, db, &models.Store{}, c.ID)
	if _, err := demoenrich.Enrich(db); !errors.Is(err, demodata.ErrNotDemoClient) {
		t.Fatalf("настоящий клиент с именем демо: %v", err)
	}
	if count(t, db, &models.Store{}, c.ID) != stores || count(t, db, &models.TaxProfile{}, c.ID) != 0 {
		t.Error("обогащение изменило настоящего клиента: появился налоговый профиль или изменились магазины")
	}
}
