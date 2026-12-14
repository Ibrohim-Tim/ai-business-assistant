package demodata

import (
	"reflect"
	"testing"
	"time"

	"assistant-backend/internal/models"
)

func sumIncome(ds Dataset, month string) int64 {
	var sum int64
	for _, r := range ds.Incomes {
		if monthKey(r.Date) == month {
			sum += r.AmountKopecks
		}
	}
	return sum
}

// sumExpense — расходы за месяц; cat == "" — по всем категориям.
func sumExpense(ds Dataset, month, cat string) int64 {
	var sum int64
	for _, r := range ds.Expenses {
		if monthKey(r.Date) == month && (cat == "" || r.Category == cat) {
			sum += r.AmountKopecks
		}
	}
	return sum
}

func profitOf(ds Dataset, month string) int64 {
	return sumIncome(ds, month) - sumExpense(ds, month, "")
}

func daysBetween(from, to time.Time) int { return int(to.Sub(from).Hours() / 24) }

func TestGenerateIsDeterministic(t *testing.T) {
	if !reflect.DeepEqual(Generate(), Generate()) {
		t.Fatal("два вызова Generate дали разные данные")
	}
}

func TestNoOperationsAfterToday(t *testing.T) {
	ds := Generate()
	for _, r := range ds.Incomes {
		if r.Date.After(AnchorToday) || r.Date.Before(StartDate) {
			t.Fatalf("доход вне окна: %v", r.Date)
		}
	}
	for _, r := range ds.Expenses {
		if r.Date.After(AnchorToday) || r.Date.Before(StartDate) {
			t.Fatalf("расход вне окна: %v", r.Date)
		}
	}
	last := ds.Balances[len(ds.Balances)-1].Date
	if !last.Equal(AnchorToday) {
		t.Fatalf("последний снимок остатка %v, ожидался %v", last, AnchorToday)
	}
}

func TestAmountsArePositiveWholeRubles(t *testing.T) {
	ds := Generate()
	for _, r := range ds.Incomes {
		if r.AmountKopecks <= 0 || r.AmountKopecks%100 != 0 {
			t.Fatalf("некорректная сумма дохода: %d", r.AmountKopecks)
		}
	}
	for _, r := range ds.Expenses {
		if r.AmountKopecks <= 0 || r.AmountKopecks%100 != 0 {
			t.Fatalf("некорректная сумма расхода (%s): %d", r.Category, r.AmountKopecks)
		}
	}
}

func TestMonthlyRevenueMatchesTargets(t *testing.T) {
	ds := Generate()
	if len(revenueByMonth) != 22 {
		t.Fatalf("ожидалось 22 месяца, в таблице %d", len(revenueByMonth))
	}
	for month, want := range revenueByMonth {
		if got := sumIncome(ds, month); got != rub(want) {
			t.Errorf("выручка %s: %d коп., ожидалось %d", month, got, rub(want))
		}
	}
}

// Сценарий 1: аренда +33% с 01.09.2026 при плоской выручке.
func TestScenario1RentGrowsWithoutRevenueGrowth(t *testing.T) {
	ds := Generate()

	if got := sumExpense(ds, "2026-08", CatRent); got != rub(180_000) {
		t.Errorf("аренда в августе: %d, ожидалось 180 000 ₽", got)
	}
	if got := sumExpense(ds, "2026-09", CatRent); got != rub(240_000) {
		t.Errorf("аренда в сентябре: %d, ожидалось 240 000 ₽", got)
	}

	aug, sep := float64(sumIncome(ds, "2026-08")), float64(sumIncome(ds, "2026-09"))
	if change := (sep - aug) / aug; change < -0.005 || change > 0.005 {
		t.Errorf("выручка сен/авг изменилась на %.2f%%, ожидалось ≈0%%", change*100)
	}
}

// Сценарий 2: дебиторка с просрочкой 62 / 35 / 7 дней.
func TestScenario2OverdueReceivables(t *testing.T) {
	ds := Generate()

	wantDays := map[string]int{
		"ООО «СтройАльянс»": 62,
		"ИП Крылов А.В.":    35,
		"ООО «Домовой»":     7,
	}
	var total, overdue30 int64
	for _, r := range ds.Receivables {
		total += r.AmountKopecks
		days := daysBetween(*r.DueDate, AnchorToday)
		if want, ok := wantDays[r.CounterpartyName]; ok && days != want {
			t.Errorf("%s: просрочка %d дн., ожидалось %d", r.CounterpartyName, days, want)
		}
		if days > 30 {
			overdue30 += r.AmountKopecks
		}
	}
	if total != rub(1_800_000) {
		t.Errorf("дебиторка всего %d, ожидалось 1 800 000 ₽", total)
	}
	if overdue30 != rub(825_000) {
		t.Errorf("просрочено >30 дн. %d, ожидалось 825 000 ₽", overdue30)
	}
}

// Сценарий 3: транспорт в октябре 2025 ×3 (разовый), остальное стабильно.
func TestScenario3TransportSpike(t *testing.T) {
	ds := Generate()

	sep := sumExpense(ds, "2025-09", CatTransport)
	oct := sumExpense(ds, "2025-10", CatTransport)
	nov := sumExpense(ds, "2025-11", CatTransport)
	if sep != rub(80_000) || oct != rub(240_000) || nov != rub(80_000) {
		t.Fatalf("транспорт сен/окт/ноя 2025: %d / %d / %d, ожидалось 80 000 / 240 000 / 80 000 ₽", sep, oct, nov)
	}

	for _, cat := range []string{CatRent, CatSalary, CatAds, CatTaxes, CatSoftware, CatOther} {
		if a, b := sumExpense(ds, "2025-09", cat), sumExpense(ds, "2025-10", cat); a != b {
			t.Errorf("%s изменилась сен→окт 2025: %d → %d, скачок должен быть только в транспорте", cat, a, b)
		}
	}
	if change := float64(sumIncome(ds, "2025-10"))/float64(sumIncome(ds, "2025-09")) - 1; change > 0.03 {
		t.Errorf("выручка окт/сен 2025 +%.1f%%, скачок расходов не должен сопровождаться ростом выручки", change*100)
	}
}

// Сценарий 4: стабильная выручка, прибыль падает каждый месяц апрель–сентябрь.
func TestScenario4ProfitDeclinesWithStableRevenue(t *testing.T) {
	ds := Generate()
	months := []string{"2026-03", "2026-04", "2026-05", "2026-06", "2026-07", "2026-08", "2026-09"}

	minRev, maxRev := sumIncome(ds, months[0]), sumIncome(ds, months[0])
	for _, m := range months {
		rev := sumIncome(ds, m)
		minRev, maxRev = min(minRev, rev), max(maxRev, rev)
	}
	if spread := float64(maxRev-minRev) / float64(minRev); spread > 0.003 {
		t.Errorf("разброс выручки март–сентябрь %.2f%%, ожидалось ≤0,3%%", spread*100)
	}

	for i := 1; i < len(months); i++ {
		prev, cur := profitOf(ds, months[i-1]), profitOf(ds, months[i])
		t.Logf("прибыль %s: %d ₽", months[i], cur/100)
		if cur >= prev {
			t.Errorf("прибыль %s (%d) не ниже %s (%d)", months[i], cur, months[i-1], prev)
		}
	}
	if mar, sep := profitOf(ds, "2026-03"), profitOf(ds, "2026-09"); float64(sep) > 0.6*float64(mar) {
		t.Errorf("прибыль сентября %d, ожидалось ≤60%% от мартовской %d", sep, mar)
	}
}

// Сценарий 5: январь — сезонный провал выручки в оба года. Правила «>15% к
// прошлому периоду» тут сработают, а корректный ответ — не тревожить.
func TestScenario5SeasonalJanuaryDip(t *testing.T) {
	ds := Generate()

	for _, c := range []struct{ dec, jan string }{{"2024-12", "2025-01"}, {"2025-12", "2026-01"}} {
		ratio := float64(sumIncome(ds, c.jan)) / float64(sumIncome(ds, c.dec))
		if ratio < 0.60 || ratio > 0.65 {
			t.Errorf("выручка %s/%s = %.3f, ожидалось 0,60–0,65 (−35…−40%%)", c.jan, c.dec, ratio)
		}
		if profitOf(ds, c.jan) >= 0 {
			t.Errorf("прибыль %s должна быть отрицательной", c.jan)
		}
	}

	yoy := float64(sumIncome(ds, "2026-01")) / float64(sumIncome(ds, "2025-01"))
	if yoy < 0.95 || yoy > 1.05 {
		t.Errorf("янв 2026 / янв 2025 = %.3f, ожидалось в пределах ±5%% (провал сезонный, а не новый)", yoy)
	}
}

// Контроль: июль–сентябрь 2025 без отклонений — ожидается нейтральная сводка.
func TestControlPeriodsAreQuiet(t *testing.T) {
	ds := Generate()
	cats := []string{CatRent, CatSalary, CatMaterials, CatAds, CatTransport, CatTaxes, CatSoftware, CatOther}

	for _, pair := range [][2]string{{"2025-07", "2025-08"}, {"2025-08", "2025-09"}} {
		if a, b := sumIncome(ds, pair[0]), sumIncome(ds, pair[1]); a != b {
			t.Errorf("выручка %s → %s: %d → %d, контрольный период должен быть ровным", pair[0], pair[1], a, b)
		}
		for _, cat := range cats {
			if a, b := sumExpense(ds, pair[0], cat), sumExpense(ds, pair[1], cat); a != b {
				t.Errorf("%s %s → %s: %d → %d, контрольный период должен быть ровным", cat, pair[0], pair[1], a, b)
			}
		}
	}
}

func TestBalanceMatchesCashFlow(t *testing.T) {
	ds := Generate()

	in, out := map[string]int64{}, map[string]int64{}
	for _, r := range ds.Incomes {
		in[dayKey(r.Date)] += r.AmountKopecks
	}
	for _, r := range ds.Expenses {
		out[dayKey(r.Date)] += r.AmountKopecks
	}

	balance, minBalance := OpeningBalanceKopecks, int64(1<<62)
	minDay := ""
	i := 0
	for d := StartDate; !d.After(AnchorToday); d = d.AddDate(0, 0, 1) {
		balance += in[dayKey(d)] - out[dayKey(d)]
		if d.Day() == ownerDrawDay {
			balance -= OwnerDrawKopecks
		}
		if i >= len(ds.Balances) || !ds.Balances[i].Date.Equal(d) || ds.Balances[i].BalanceKopecks != balance {
			t.Fatalf("снимок остатка на %s не сходится с денежным потоком (ожидалось %d)", dayKey(d), balance)
		}
		if balance < minBalance {
			minBalance, minDay = balance, dayKey(d)
		}
		i++
	}
	if i != len(ds.Balances) {
		t.Fatalf("снимков %d, дней в окне %d: должен быть ровно один снимок в день", len(ds.Balances), i)
	}
	if minBalance <= 0 {
		t.Errorf("остаток уходил в минус: минимум %d коп.", minBalance)
	}

	final := ds.Balances[len(ds.Balances)-1].BalanceKopecks
	t.Logf("снимков: %d; минимальный остаток: %d ₽ (%s); на сегодня: %d ₽", i, minBalance/100, minDay, final/100)
	if final < rub(1_200_000) || final > rub(1_800_000) {
		t.Errorf("остаток на сегодня %d ₽, ожидалось ≈1,5 млн ₽ (коридор 1,2–1,8 млн)", final/100)
	}
}

// «Баланс»: за последние 30 дней остаток снижается (прибыль сентября ниже
// выплаты собственнику).
func TestBalanceDeclinesOverLast30Days(t *testing.T) {
	ds := Generate()
	byDay := map[string]int64{}
	for _, b := range ds.Balances {
		byDay[dayKey(b.Date)] = b.BalanceKopecks
	}
	now := byDay[dayKey(AnchorToday)]
	before := byDay[dayKey(AnchorToday.AddDate(0, 0, -30))]
	t.Logf("остаток 30 дней назад: %d ₽, сегодня: %d ₽", before/100, now/100)
	if now >= before {
		t.Errorf("остаток за 30 дней не снизился: %d → %d", before, now)
	}
}

func TestPayablesAreAllInTheFuture(t *testing.T) {
	ds := Generate()

	var total int64
	nearest := ds.Payables[0].DueDate
	for _, r := range ds.Payables {
		total += r.AmountKopecks
		if !r.DueDate.After(AnchorToday) {
			t.Errorf("кредиторка %s просрочена (срок %v)", r.CounterpartyName, r.DueDate)
		}
		if r.DueDate.Before(*nearest) {
			nearest = r.DueDate
		}
	}
	if total != rub(865_000) {
		t.Errorf("кредиторка всего %d, ожидалось 865 000 ₽", total)
	}
	if want := date(2026, time.October, 3); !nearest.Equal(want) || daysBetween(AnchorToday, *nearest) != 4 {
		t.Errorf("ближайший срок оплаты %v, ожидался %v (через 4 дня)", nearest, want)
	}
}

func TestDeadlinesAreFutureBusinessDays(t *testing.T) {
	ds := Generate()

	if len(ds.Deadlines) != 5 {
		t.Fatalf("сроков %d, ожидалось 5", len(ds.Deadlines))
	}
	for _, d := range ds.Deadlines {
		t.Logf("%s (%s): %s", dayKey(d.DueDate), d.DueDate.Weekday(), d.Title)
		if !d.DueDate.After(AnchorToday) {
			t.Errorf("срок %q в прошлом: %v", d.Title, d.DueDate)
		}
		if wd := d.DueDate.Weekday(); wd == time.Saturday || wd == time.Sunday {
			t.Errorf("срок %q выпадает на выходной (%v): нужен перенос на рабочий день", d.Title, d.DueDate)
		}
	}
	if ds.Deadlines[0].AmountKopecks != nil {
		t.Error("у первого срока (РСВ и 6-НДФЛ) сумма должна быть неизвестна")
	}
	usn := ds.Deadlines[1].AmountKopecks
	// сумма аванса — то, что считает «Расчёт УСН» по профилю демо (налог за 9 месяцев минус налог за полугодие, до тысячи рублей):
	// 215 040 ₽ (минимальный налог 1% от 21 504 000 ₽ больше расчётного 140 834 ₽) минус 140 040 ₽ = 75 000 ₽
	if usn == nil || *usn != rub(75_000) {
		t.Errorf("аванс УСН должен быть 75 000 ₽ (по профилю 5%% и 1%% и доходам демо), получено %v", usn)
	}
	if usn != nil {
		t.Logf("аванс УСН: %d ₽", *usn/100)
	}

	// Значения равны, но указатели должны быть разными: общий *int64 на
	// несколько записей — скрытый баг (правка одной меняла бы остальные).
	names := []string{"УСН", "ЕНП за сентябрь", "ЕНП за октябрь", "ЕНП за ноябрь"}
	ptrs := []*int64{
		usn,
		ds.Deadlines[2].AmountKopecks,
		ds.Deadlines[3].AmountKopecks,
		ds.Deadlines[4].AmountKopecks,
	}
	for i, p := range ptrs {
		if p == nil {
			t.Fatalf("у срока %q сумма не задана", names[i])
		}
		for j := i + 1; j < len(ptrs); j++ {
			if ptrs[j] != nil && p == ptrs[j] {
				t.Errorf("%q и %q делят один указатель AmountKopecks", names[i], names[j])
			}
		}
	}
	for i := 1; i < len(ptrs); i++ {
		if ptrs[i] != nil && *ptrs[i] != rub(200_000) {
			t.Errorf("%q: сумма %d ₽, ожидалось 200 000 ₽", names[i], *ptrs[i]/100)
		}
	}
}

// Выплата собственнику лежит в остатке демо (по дням), поэтому она же записана прочим движением: 22 месяца с 25-м числом до даты данных,
// ровно OwnerDrawKopecks со знаком «минус», первое числом месяца; доходы, расходы и остатки демо от неё не зависят.
func TestDemoOwnerDrawsAreOtherMovements(t *testing.T) {
	ds := Generate()
	if len(ds.Withdrawals) != 22 {
		t.Fatalf("строк прочих движений: %d, ожидалось 22 (декабрь 2024 — сентябрь 2026)", len(ds.Withdrawals))
	}
	first, last := ds.Withdrawals[0], ds.Withdrawals[len(ds.Withdrawals)-1]
	if !first.Month.Equal(time.Date(2024, 12, 1, 0, 0, 0, 0, time.UTC)) || !last.Month.Equal(time.Date(2026, 9, 1, 0, 0, 0, 0, time.UTC)) {
		t.Fatalf("месяцы: %v … %v", first.Month, last.Month)
	}
	for _, w := range ds.Withdrawals {
		if w.Kind != models.WithdrawalOtherMovement || w.AmountKopecks != -350_000_00 {
			t.Fatalf("строка: %+v", w)
		}
	}
	// каждая выплата действительно уходит из остатка: платежи 25-го числа больше расходов того дня ровно на неё
	for _, b := range ds.Balances {
		if b.Date.Day() != 25 || b.AccountPaymentsKopecks == nil {
			continue
		}
		var expenses int64
		for _, e := range ds.Expenses {
			if e.Date.Equal(b.Date) {
				expenses += e.AmountKopecks
			}
		}
		if *b.AccountPaymentsKopecks != expenses+350_000_00 {
			t.Fatalf("%s: платежей %d, расходов %d", b.Date.Format("2006-01-02"), *b.AccountPaymentsKopecks, expenses)
		}
	}
}

// Налоговый профиль демо-клиента: УСН «доходы минус расходы», 5% и минимальный налог 1%; он один и открывает экраны «Налоги».
func TestDemoHasATaxProfile(t *testing.T) {
	ds := Generate()
	if len(ds.TaxProfiles) != 1 {
		t.Fatalf("налоговых профилей %d, ожидался один", len(ds.TaxProfiles))
	}
	p := ds.TaxProfiles[0]
	if p.Regime != models.TaxRegimeUSNIncomeExpense || p.RateBps != 500 || p.MinTaxBps != 100 {
		t.Errorf("профиль: %+v", p)
	}
	if got := CountsOf(ds).TaxProfiles; got != 1 {
		t.Errorf("счётчик профилей %d", got)
	}
}

// Доходы и расходы демо профиль не менял: суммы за год и по категориям закреплены (отпечаток до добавления профиля).
func TestTaxProfileDidNotChangeIncomesAndExpenses(t *testing.T) {
	ds := Generate()
	var in, ex int64
	for _, r := range ds.Incomes {
		in += r.AmountKopecks
	}
	for _, r := range ds.Expenses {
		ex += r.AmountKopecks
	}
	// числа сняты с датасета до добавления профиля (коммит перед этой правкой): 270 доходов и 508 расходов
	if len(ds.Incomes) != 270 || in != 5_303_400_000 || len(ds.Expenses) != 508 || ex != 4_500_451_800 {
		t.Errorf("доходов %d на %d коп., расходов %d на %d коп.", len(ds.Incomes), in, len(ds.Expenses), ex)
	}
}
