package demoenrich_test

import (
	"context"
	"testing"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/demoenrich"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/tax"
	"assistant-backend/internal/testutil"
)

func incomeClient(t *testing.T, db *gorm.DB) models.Client {
	t.Helper()
	var c models.Client
	if err := db.Where("name = ?", demodata.IncomeClientName).First(&c).Error; err != nil {
		t.Fatal(err)
	}
	return c
}

func TestSeedIncomeClientWritesTheSecondDemoWithAnIncomeProfileAndNoStores(t *testing.T) {
	db := testutil.NewDB(t)
	rep, err := demoenrich.SeedIncomeClient(db)
	if err != nil {
		t.Fatal(err)
	}
	if !rep.Seeded || !rep.TaxProfileAdded || !rep.ClientProfileAdded {
		t.Errorf("первый запуск: %+v", rep)
	}
	c := incomeClient(t, db)
	if c.Kind != models.ClientKindDemo || c.Name == demodata.ClientName {
		t.Errorf("клиент: %+v", c)
	}
	var p models.TaxProfile
	if err := db.Where("client_id = ?", c.ID).First(&p).Error; err != nil {
		t.Fatal(err)
	}
	if p.Regime != models.TaxRegimeUSNIncome || p.RateBps != demodata.IncomeRateBps || p.MinTaxBps != 0 {
		t.Errorf("налоговый профиль: %+v", p)
	}
	var cp models.ClientProfile
	if err := db.Where("client_id = ?", c.ID).First(&cp).Error; err != nil {
		t.Fatal(err)
	}
	if cp.BusinessKind != models.BusinessServices || cp.VATPayer == nil || *cp.VATPayer || cp.AccountingMethod != models.AccountingCash {
		t.Errorf("профиль клиента: %+v", cp)
	}
	if n := count(t, db, &models.Store{}, c.ID); n != 0 {
		t.Errorf("у второго демо магазинов быть не должно: %d", n)
	}
	if count(t, db, &models.Income{}, c.ID) == 0 || count(t, db, &models.Expense{}, c.ID) == 0 {
		t.Error("доходов и расходов нет")
	}
}

func TestSeedIncomeClientIsIdempotent(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demoenrich.SeedIncomeClient(db); err != nil {
		t.Fatal(err)
	}
	c := incomeClient(t, db)
	models1 := []any{&models.Income{}, &models.Expense{}, &models.Receivable{}, &models.Payable{}, &models.Deadline{}, &models.BalanceSnapshot{}, &models.TaxProfile{}, &models.ClientProfile{}}
	before := make([]int64, len(models1))
	for i, m := range models1 {
		before[i] = count(t, db, m, c.ID)
	}
	rep, err := demoenrich.SeedIncomeClient(db)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Seeded || rep.TaxProfileAdded || rep.ClientProfileAdded {
		t.Errorf("повторный запуск что-то добавил: %+v", rep)
	}
	for i, m := range models1 {
		if got := count(t, db, m, c.ID); got != before[i] {
			t.Errorf("%T: было %d, стало %d", m, before[i], got)
		}
	}
	var n int64
	if err := db.Model(&models.Client{}).Where("name = ?", demodata.IncomeClientName).Count(&n).Error; err != nil || n != 1 {
		t.Errorf("клиентов с этим именем %d (%v)", n, err)
	}
}

func TestSeedIncomeClientKeepsAnAlteredProfileAndLeavesTheFirstDemoAlone(t *testing.T) {
	db := testutil.NewDB(t)
	first := seedDemo(t, db)
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	fp := fingerprint(t, db, first.ID)
	firstIncomes, firstExpenses := count(t, db, &models.Income{}, first.ID), count(t, db, &models.Expense{}, first.ID)
	if _, err := demoenrich.SeedIncomeClient(db); err != nil {
		t.Fatal(err)
	}
	c := incomeClient(t, db)
	if err := db.Model(&models.TaxProfile{}).Where("client_id = ?", c.ID).Update("rate_bps", 700).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := demoenrich.SeedIncomeClient(db); err != nil {
		t.Fatal(err)
	}
	var p models.TaxProfile
	if err := db.Where("client_id = ?", c.ID).First(&p).Error; err != nil || p.RateBps != 700 {
		t.Errorf("изменённый профиль затёрт: %+v %v", p, err)
	}
	if got := fingerprint(t, db, first.ID); got != fp {
		t.Error("разбивка первого демо изменилась")
	}
	if count(t, db, &models.Income{}, first.ID) != firstIncomes || count(t, db, &models.Expense{}, first.ID) != firstExpenses {
		t.Error("доходы или расходы первого демо изменились")
	}
	var firstProfile models.TaxProfile
	if err := db.Where("client_id = ?", first.ID).First(&firstProfile).Error; err != nil || firstProfile.Regime != models.TaxRegimeUSNIncomeExpense {
		t.Errorf("профиль первого демо: %+v %v", firstProfile, err)
	}
}

// Данные у клиента есть, налогового профиля нет (удалён руками): повтор добавляет именно профиль «доходы» со своей ставкой.
func TestSeedIncomeClientAddsAMissingTaxProfileInTheIncomeRegime(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demoenrich.SeedIncomeClient(db); err != nil {
		t.Fatal(err)
	}
	c := incomeClient(t, db)
	if err := db.Where("client_id = ?", c.ID).Delete(&models.TaxProfile{}).Error; err != nil {
		t.Fatal(err)
	}
	rep, err := demoenrich.SeedIncomeClient(db)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Seeded || !rep.TaxProfileAdded || rep.ClientProfileAdded {
		t.Errorf("повтор без профиля: %+v", rep)
	}
	var p models.TaxProfile
	if err := db.Where("client_id = ?", c.ID).First(&p).Error; err != nil {
		t.Fatal(err)
	}
	if p.Regime != models.TaxRegimeUSNIncome || p.RateBps != demodata.IncomeRateBps || p.MinTaxBps != 0 {
		t.Errorf("добавленный профиль: %+v", p)
	}
}

func TestSeedIncomeClientRefusesARealClientWithThatName(t *testing.T) {
	db := testutil.NewDB(t)
	if err := db.Create(&models.Client{Name: demodata.IncomeClientName, Industry: "x", Kind: models.ClientKindReal}).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := demoenrich.SeedIncomeClient(db); err == nil {
		t.Fatal("настоящего клиента с этим именем трогать нельзя")
	}
}

// «Налоги» второго демо считаются по доходам по ставке профиля без вычета расходов и без минимального налога; ожидание посчитано из строк
// датасета (кумулятивные доходы на конец периода, округление половины вверх до копейки), а не из кода отчёта.
func TestIncomeClientTaxIsTheRateOfCumulativeIncomeAndIgnoresExpenses(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demoenrich.SeedIncomeClient(db); err != nil {
		t.Fatal(err)
	}
	c := incomeClient(t, db)
	svc := &reports.Service{DB: db}
	o, err := svc.TaxOverview(context.Background(), c.ID)
	if err != nil {
		t.Fatal(err)
	}
	if o.Profile.Regime != models.TaxRegimeUSNIncome || o.Profile.RateBps != demodata.IncomeRateBps {
		t.Fatalf("профиль в ответе: %+v", o.Profile)
	}
	ds := demodata.GenerateIncome()
	cum := func(through time.Time) int64 {
		var s int64
		for _, in := range ds.Incomes {
			if in.Date.Year() == 2026 && !in.Date.After(through) && !in.Date.After(demodata.AnchorToday) {
				s += in.AmountKopecks
			}
		}
		return s
	}
	ends := map[string]time.Time{tax.PeriodQ1: time.Date(2026, 3, 31, 0, 0, 0, 0, time.UTC), tax.PeriodH1: time.Date(2026, 6, 30, 0, 0, 0, 0, time.UTC),
		tax.PeriodM9: time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)}
	checked := 0
	for _, q := range o.Quarters {
		end, ok := ends[q.Key]
		if !ok {
			continue
		}
		want := (cum(end)*int64(demodata.IncomeRateBps) + 5000) / 10000
		if q.TaxKopecks != want || q.ToPayKopecks != want || q.MinTaxKopecks != 0 || q.MinApplies {
			t.Errorf("%s: налог %d, к уплате %d, минимальный %d (применён %v), ожидалось %d", q.Key, q.TaxKopecks, q.ToPayKopecks, q.MinTaxKopecks, q.MinApplies, want)
		}
		if q.IncomeKopecks != cum(end) {
			t.Errorf("%s: доходы %d, по строкам датасета %d", q.Key, q.IncomeKopecks, cum(end))
		}
		checked++
	}
	if checked != 3 {
		t.Errorf("проверено периодов: %d, ожидалось 3 (1 квартал, полугодие, 9 месяцев)", checked)
	}
}

// Сумма аванса УСН за девять месяцев в календаре второго демо считается по его профилю (6% от доходов), а не по профилю первого демо.
func TestIncomeClientUsnDeadlineMatchesItsOwnTaxScreen(t *testing.T) {
	ds, first := demodata.GenerateIncome(), demodata.Generate()
	find := func(d demodata.Dataset) int64 {
		for _, x := range d.Deadlines {
			if x.AmountKopecks != nil && len(x.Title) > 0 && x.Title == "Авансовый платёж по УСН за 9 месяцев" {
				return *x.AmountKopecks
			}
		}
		t.Fatal("нет срока аванса УСН за девять месяцев")
		return 0
	}
	if find(ds) == find(first) {
		t.Error("аванс второго демо равен авансу первого: профиль не учтён")
	}
	var h1, m9 int64
	for _, in := range ds.Incomes {
		if in.Date.Year() != 2026 || in.Date.After(demodata.AnchorToday) {
			continue
		}
		if !in.Date.After(time.Date(2026, 6, 30, 0, 0, 0, 0, time.UTC)) {
			h1 += in.AmountKopecks
		}
		m9 += in.AmountKopecks
	}
	adv := (m9*600+5000)/10000 - (h1*600+5000)/10000
	got := find(ds)
	if diff := got - adv; diff > 100_000/2+100 || diff < -(100_000/2+100) {
		t.Errorf("аванс в календаре %d, по доходам %d (допуск: округление до тысячи рублей)", got, adv)
	}
}
