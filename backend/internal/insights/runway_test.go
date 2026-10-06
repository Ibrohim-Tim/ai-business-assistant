package insights

import (
	"context"
	"reflect"
	"testing"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// rwMonth — завершённый месяц с расходами и прибылью (в рублях).
func rwMonth(key string, expense, profit int64) reports.ProfitMonth {
	e, p := rub(expense), rub(profit)
	return reports.ProfitMonth{Key: key, ExpenseKopecks: &e, ProfitKopecks: &p}
}

// rwSummer — июнь, июль, август 2026 (30 + 31 + 31 = 92 дня) с расходами по
// 1000 ₽ в день: запас хода в днях равен остатку в тысячах рублей.
func rwSummer(profit int64) []reports.ProfitMonth {
	return []reports.ProfitMonth{
		rwMonth("2026-06", 30_000, profit),
		rwMonth("2026-07", 31_000, profit),
		rwMonth("2026-08", 31_000, profit),
	}
}

func rwBalance(kop int64, change *int64) reports.BalanceReport {
	a := testAsOf
	return reports.BalanceReport{AsOf: &a, BalanceKopecks: kop, Change30dKopecks: change}
}

func rwProfit(months ...reports.ProfitMonth) reports.ProfitReport {
	a := testAsOf
	return reports.ProfitReport{AsOf: &a, Months: months}
}

// wantRunway проверяет единственный флаг: тир, целые дни запаса и вес.
func wantRunway(t *testing.T, name string, res Result, tier Tier, days int) RunwayFacts {
	t.Helper()
	if !res.Evaluated || len(res.Flags) != 1 {
		t.Fatalf("%s: ожидался один флаг, есть %+v", name, res)
	}
	f := res.Flags[0]
	facts := f.Facts.(RunwayFacts)
	if f.Rule != RuleRunway || f.Tier != tier || f.Subject != "" || facts.Days != days || f.Weight != -int64(days) || facts.Months != 3 {
		t.Errorf("%s: флаг %+v, ожидалось tier=%s days=%d weight=%d", name, f, tier, days, -days)
	}
	return facts
}

func wantNoRunwayFlag(t *testing.T, name string, res Result) {
	t.Helper()
	if !res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("%s: ожидалось «оценено, флага нет», есть %+v", name, res)
	}
}

func wantRunwayNotEvaluated(t *testing.T, name string, res Result) {
	t.Helper()
	if res.Evaluated || len(res.Flags) != 0 || len(res.Caveats) != 0 {
		t.Errorf("%s: ожидался пустой Result, есть %+v", name, res)
	}
}

// Пороги 14 и 30 дней строгие, дни считаются без округления вверх.
func TestRunwayThresholds(t *testing.T) {
	falling := ptrK(-1)
	months := rwProfit(rwSummer(100)...)
	cases := []struct {
		name    string
		balance int64 // копейки; расходы 1000 ₽ в день, поэтому дни = остаток / 100 000
		tier    Tier  // TierNone — флага нет
		days    int
	}{
		{"ровно 14 дней — уже warning", 14_000_00, TierWarning, 14},
		{"13,99 дня — critical", 13_999_99, TierCritical, 13},
		{"1 день", 1_000_00, TierCritical, 1},
		{"меньше дня", 99_999, TierCritical, 0},
		{"ровно 30 дней — флага нет", 30_000_00, TierNone, 0},
		{"29,99 дня — warning", 29_999_99, TierWarning, 29},
		{"запаса много", 500_000_00, TierNone, 0},
	}
	for _, c := range cases {
		res := Runway(rwBalance(c.balance, falling), months)
		if c.tier == TierNone {
			wantNoRunwayFlag(t, c.name, res)
			continue
		}
		wantRunway(t, c.name, res, c.tier, c.days)
	}
}

// Условие «(остаток падает ИЛИ убыток)» по каждой ветке, остаток 20 дней.
func TestRunwayCondition(t *testing.T) {
	bal := rub(20_000)
	profitPositive := rwProfit(rwSummer(100)...)
	profitLoss := rwProfit(rwSummer(-100)...)
	profitZero := rwProfit(rwSummer(0)...)
	// Убыток в сумме при одном прибыльном месяце: -100 + 50 + 10 < 0.
	profitMixedLoss := rwProfit(rwMonth("2026-06", 30_000, -100), rwMonth("2026-07", 31_000, 50), rwMonth("2026-08", 31_000, 10))

	facts := wantRunway(t, "остаток падает, прибыль есть", Runway(rwBalance(bal, ptrK(-1)), profitPositive), TierWarning, 20)
	if !facts.BalanceFalling || facts.Loss || facts.Change30dKopecks == nil || *facts.Change30dKopecks != -1 {
		t.Errorf("факты: %+v", facts)
	}

	wantNoRunwayFlag(t, "остаток растёт, прибыль есть", Runway(rwBalance(bal, ptrK(1)), profitPositive))
	wantNoRunwayFlag(t, "остаток не изменился (строго меньше нуля)", Runway(rwBalance(bal, ptrK(0)), profitPositive))
	wantNoRunwayFlag(t, "прибыль ровно ноль — не убыток", Runway(rwBalance(bal, ptrK(1)), profitZero))
	wantRunwayNotEvaluated(t, "изменение неизвестно, убытка нет", Runway(rwBalance(bal, nil), profitPositive))
	wantRunwayNotEvaluated(t, "изменение неизвестно, прибыль ровно ноль", Runway(rwBalance(bal, nil), profitZero))

	facts = wantRunway(t, "изменение неизвестно, но убыток", Runway(rwBalance(bal, nil), profitLoss), TierWarning, 20)
	if facts.BalanceFalling || !facts.Loss || facts.Change30dKopecks != nil {
		t.Errorf("факты: %+v", facts)
	}
	wantRunway(t, "остаток растёт, но убыток", Runway(rwBalance(bal, ptrK(5)), profitLoss), TierWarning, 20)
	wantRunway(t, "убыток в сумме при одном прибыльном месяце", Runway(rwBalance(bal, ptrK(5)), profitMixedLoss), TierWarning, 20)
	facts = wantRunway(t, "и падает, и убыток", Runway(rwBalance(bal, ptrK(-5)), profitLoss), TierWarning, 20)
	if !facts.BalanceFalling || !facts.Loss {
		t.Errorf("факты: %+v", facts)
	}
}

// Остаток ноль или меньше — critical с запасом 0 дней и без условия.
func TestRunwayNonPositiveBalanceNeedsNoCondition(t *testing.T) {
	positive := rwProfit(rwSummer(100)...)

	// Остаток -50 000 ₽, месяц назад было -500 000 ₽ (вырос), прибыль есть:
	// падения и убытка нет, но денег на счёте нет вовсе.
	facts := wantRunway(t, "минус, остаток вырос", Runway(rwBalance(-rub(50_000), ptrK(rub(450_000))), positive), TierCritical, 0)
	if facts.BalanceFalling || facts.Loss || facts.BalanceKopecks != -rub(50_000) {
		t.Errorf("факты: %+v", facts)
	}
	wantRunway(t, "ровно ноль", Runway(rwBalance(0, ptrK(rub(1))), positive), TierCritical, 0)
	wantRunway(t, "минус, изменение неизвестно", Runway(rwBalance(-1, nil), positive), TierCritical, 0)

	// Копейка на счёте — уже не этот случай: без падения и убытка флага нет.
	wantNoRunwayFlag(t, "одна копейка, остаток растёт", Runway(rwBalance(1, ptrK(1)), positive))
}

// Три завершённых месяца подряд; неполный игнорируется; пробелы обрывают цепочку.
func TestRunwayMonths(t *testing.T) {
	falling := ptrK(-1)
	bal := rwBalance(rub(20_000), falling)
	nilExpense := reports.ProfitMonth{Key: "2026-07", ProfitKopecks: ptrK(rub(100))}

	partial := rwMonth("2026-09", 999_999_999, 100)
	partial.Partial = true
	wantRunway(t, "неполный месяц игнорируется", Runway(bal, rwProfit(append(rwSummer(100), partial)...)), TierWarning, 20)

	// Старые месяцы дальше трёх не влияют на средние расходы.
	old := []reports.ProfitMonth{rwMonth("2026-03", 1_000_000, 100), rwMonth("2026-04", 1_000_000, 100), rwMonth("2026-05", 1_000_000, 100)}
	wantRunway(t, "старые месяцы не влияют", Runway(bal, rwProfit(append(old, rwSummer(100)...)...)), TierWarning, 20)

	for name, ms := range map[string][]reports.ProfitMonth{
		"два месяца":            rwSummer(100)[1:],
		"два и неполный":        append(rwSummer(100)[1:], partial),
		"месяц без данных":      {rwMonth("2026-06", 30_000, 100), {Key: "2026-07"}, rwMonth("2026-08", 31_000, 100)},
		"нет расходов у месяца": {rwMonth("2026-06", 30_000, 100), nilExpense, rwMonth("2026-08", 31_000, 100)},
		"пропущен месяц":        {rwMonth("2026-05", 31_000, 100), rwMonth("2026-07", 31_000, 100), rwMonth("2026-08", 31_000, 100)},
		"нечитаемый ключ":       {rwMonth("2026-06", 30_000, 100), rwMonth("2026-07", 31_000, 100), rwMonth("мусор", 31_000, 100)},
		"пустой ряд":            nil,
	} {
		wantRunwayNotEvaluated(t, name, Runway(bal, rwProfit(ms...)))
	}

	wantRunwayNotEvaluated(t, "расходов нет вовсе", Runway(bal, rwProfit(rwMonth("2026-06", 0, 100), rwMonth("2026-07", 0, 100), rwMonth("2026-08", 0, 100))))
}

// Число дней берётся из календаря: январь–март 2026 — 31 + 28 + 31 = 90 дней.
func TestRunwayUsesCalendarDays(t *testing.T) {
	falling := ptrK(-1)
	winter := rwProfit(rwMonth("2026-01", 31_000, 100), rwMonth("2026-02", 28_000, 100), rwMonth("2026-03", 31_000, 100))
	wantNoRunwayFlag(t, "ровно 30 дней при 90-дневном окне", Runway(rwBalance(30_000_00, falling), winter))
	wantRunway(t, "29,99 дня при 90-дневном окне", Runway(rwBalance(29_999_99, falling), winter), TierWarning, 29)
}

// Пока as_of неизвестен или разный, вердикта нет.
func TestRunwayNotEvaluatedWithoutMatchingAsOf(t *testing.T) {
	prof := rwProfit(rwSummer(100)...)
	bal := rwBalance(rub(20_000), ptrK(-1))

	noBal := bal
	noBal.AsOf = nil
	wantRunwayNotEvaluated(t, "нет as_of баланса", Runway(noBal, prof))
	noProf := prof
	noProf.AsOf = nil
	wantRunwayNotEvaluated(t, "нет as_of прибыли", Runway(bal, noProf))
	other := plus(1)
	diff := prof
	diff.AsOf = &other
	wantRunwayNotEvaluated(t, "as_of разные", Runway(bal, diff))
}

// Вход не меняется, а изменение остатка во флаге — копия, не ссылка на вход.
func TestRunwayInputUntouched(t *testing.T) {
	change := int64(-5)
	bal := rwBalance(rub(20_000), &change)
	prof := rwProfit(rwSummer(100)...)
	snapshot := append([]reports.ProfitMonth(nil), prof.Months...)

	res := Runway(bal, prof)
	*res.Flags[0].Facts.(RunwayFacts).Change30dKopecks = 12345
	if change != -5 {
		t.Error("факты флага ссылаются на входной отчёт")
	}
	if !reflect.DeepEqual(prof.Months, snapshot) {
		t.Error("правило изменило входной ряд")
	}
}

// Сквозной сценарий на настоящем демо-датасете (as_of 29.09.2026).
func TestRunwayOnDemoDataset(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatalf("запись демо-датасета: %v", err)
	}
	var client models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&client).Error; err != nil {
		t.Fatalf("демо-клиент не найден: %v", err)
	}
	svc, ctx := &reports.Service{DB: db}, context.Background()
	bal, err := svc.Balance(ctx, client.ID)
	if err != nil {
		t.Fatal(err)
	}

	// Текущий период (сентябрь неполный, не учитывается) и август как период
	// (шесть завершённых месяцев): в обоих случаях средние расходы июнь–август.
	for _, period := range []string{"", "2026-08"} {
		prof, err := svc.Profit(ctx, client.ID, period)
		if err != nil {
			t.Fatalf("прибыль %q: %v", period, err)
		}
		facts := wantRunway(t, "демо "+period, Runway(bal, prof), TierWarning, 21)
		if facts.BalanceKopecks != 152_948_200 || facts.DailyExpenseKopecks != 6_967_702 ||
			!facts.BalanceFalling || facts.Loss || facts.Change30dKopecks == nil || *facts.Change30dKopecks != *bal.Change30dKopecks {
			t.Errorf("демо %q: факты %+v", period, facts)
		}
	}

	// Старый период: суммы до первого снимка неизвестны, вердикта нет.
	old, err := svc.Profit(ctx, client.ID, "2025-01")
	if err != nil {
		t.Fatal(err)
	}
	wantRunwayNotEvaluated(t, "демо 2025-01", Runway(bal, old))
}
