package insights

import (
	"context"
	"reflect"
	"testing"
	"time"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// plus — дата as_of + n дней (as_of тестов — testAsOf, 29.09.2026).
func plus(n int) reports.Date { return reports.Date(time.Time(testAsOf).AddDate(0, 0, n)) }

func rub(v int64) int64 { return v * 100 }

func ptrK(v int64) *int64 { return &v }

func cgPayable(kop int64, off int) reports.PayableItem {
	d, days := plus(off), off
	return reports.PayableItem{Counterparty: "X", AmountKopecks: kop, DueDate: &d, DaysUntilDue: &days}
}

func cgPayableNoDate(kop int64) reports.PayableItem {
	return reports.PayableItem{Counterparty: "X", AmountKopecks: kop, Bucket: reports.BucketNoDueDate}
}

func cgDeadline(kop *int64, off int) reports.DeadlineItem {
	days := off
	return reports.DeadlineItem{Title: "срок", DueDate: plus(off), AmountKopecks: kop, DaysUntilDue: &days}
}

func cgReceivable(kop int64, off int) reports.ReceivableItem {
	d := plus(off)
	return reports.ReceivableItem{Counterparty: "Y", AmountKopecks: kop, DueDate: &d}
}

func cgReceivableNoDate(kop int64) reports.ReceivableItem {
	return reports.ReceivableItem{Counterparty: "Y", AmountKopecks: kop, Bucket: reports.BucketNoDueDate}
}

// cgRun собирает четыре отчёта на общий as_of и запускает правило.
func cgRun(balance int64, pays []reports.PayableItem, dls []reports.DeadlineItem, recs []reports.ReceivableItem) Result {
	bal, pay, dl, rec := cgReports(balance, pays, dls, recs)
	return CashGap(bal, pay, dl, rec)
}

func cgReports(balance int64, pays []reports.PayableItem, dls []reports.DeadlineItem, recs []reports.ReceivableItem) (reports.BalanceReport, reports.PayablesReport, reports.DeadlinesReport, reports.ReceivablesReport) {
	a1, a2, a3, a4 := testAsOf, testAsOf, testAsOf, testAsOf
	return reports.BalanceReport{AsOf: &a1, BalanceKopecks: balance},
		reports.PayablesReport{AsOf: &a2, Items: pays},
		reports.DeadlinesReport{AsOf: &a3, Items: dls},
		reports.ReceivablesReport{AsOf: &a4, Items: recs}
}

// wantGap проверяет единственный флаг: тир, самый низкий остаток, первый день
// с отрицательным остатком, суммы платежей и поступлений.
func wantGap(t *testing.T, name string, res Result, tier Tier, minBalance int64, firstOff int, outflows, inflows int64) CashGapFacts {
	t.Helper()
	if !res.Evaluated || len(res.Flags) != 1 {
		t.Fatalf("%s: ожидался один флаг, есть %+v", name, res)
	}
	f := res.Flags[0]
	facts := f.Facts.(CashGapFacts)
	if f.Rule != RuleCashGap || f.Tier != tier || f.Subject != "" || f.Weight != -minBalance ||
		facts.MinBalanceKopecks != minBalance || !facts.FirstGapDate.Time().Equal(plus(firstOff).Time()) ||
		facts.OutflowsKopecks != outflows || facts.InflowsKopecks != inflows || facts.WindowDays != 30 {
		t.Errorf("%s: флаг %+v\n  ожидалось tier=%s min=%d first=+%d outflows=%d inflows=%d", name, f, tier, minBalance, firstOff, outflows, inflows)
	}
	return facts
}

func wantNoFlag(t *testing.T, name string, res Result) {
	t.Helper()
	if !res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("%s: ожидалось «оценено, флага нет», есть %+v", name, res)
	}
}

// Граница нуля: остаток ровно 0 после платежа не разрыв, минус копейка — разрыв.
func TestCashGapZeroBoundary(t *testing.T) {
	wantNoFlag(t, "ровно ноль", cgRun(rub(1000), []reports.PayableItem{cgPayable(rub(1000), 5)}, nil, nil))

	res := cgRun(rub(1000), []reports.PayableItem{cgPayable(rub(1000)+1, 5)}, nil, nil)
	// Дебиторов в окне нет, поэтому сценарий «даже если дебиторы заплатят» тот же,
	// и это самый тяжёлый тир.
	wantGap(t, "минус копейка", res, TierWithReceivables, -1, 5, rub(1000)+1, 0)
}

// Окно: день 30 входит, день 31 нет; просроченное — день 0; срок сегодня входит.
func TestCashGapWindowEdges(t *testing.T) {
	bal := rub(100)
	cases := []struct {
		name  string
		pays  []reports.PayableItem
		dls   []reports.DeadlineItem
		first int // -1 — разрыва нет
	}{
		{"кредиторка на 30-й день", []reports.PayableItem{cgPayable(rub(200), 30)}, nil, 30},
		{"кредиторка на 31-й день", []reports.PayableItem{cgPayable(rub(200), 31)}, nil, -1},
		{"просроченная кредиторка — день 0", []reports.PayableItem{cgPayable(rub(200), -3)}, nil, 0},
		{"кредиторка сегодня", []reports.PayableItem{cgPayable(rub(200), 0)}, nil, 0},
		{"срок с суммой на 30-й день", nil, []reports.DeadlineItem{cgDeadline(ptrK(rub(200)), 30)}, 30},
		{"срок с суммой на 31-й день", nil, []reports.DeadlineItem{cgDeadline(ptrK(rub(200)), 31)}, -1},
		{"срок с суммой сегодня", nil, []reports.DeadlineItem{cgDeadline(ptrK(rub(200)), 0)}, 0},
	}
	for _, c := range cases {
		res := cgRun(bal, c.pays, c.dls, nil)
		if c.first < 0 {
			wantNoFlag(t, c.name, res)
			continue
		}
		wantGap(t, c.name, res, TierWithReceivables, bal-rub(200), c.first, rub(200), 0)
	}
}

// Порядок по дням: поздний приход не прикрывает ранний платёж; просроченная
// дебиторка оплачена в день 0 (самое щедрое допущение).
func TestCashGapTimingAndTiers(t *testing.T) {
	pay := []reports.PayableItem{cgPayable(rub(300), 3)}

	// Приход на 20-й день не спасает платёж на 3-й: разрыв есть и «с дебиторами».
	wantGap(t, "поздний приход", cgRun(rub(100), pay, nil, []reports.ReceivableItem{cgReceivable(rub(500), 20)}),
		TierWithReceivables, -rub(200), 3, rub(300), rub(500))

	// Просроченная дебиторка оплачена в день 0: с дебиторами разрыва нет,
	// без них есть. Флаг один, тир без дебиторов.
	for _, off := range []int{-10, 0} {
		res := cgRun(rub(100), pay, nil, []reports.ReceivableItem{cgReceivable(rub(500), off)})
		wantGap(t, "дебитор платит сразу", res, TierWithoutReceivables, -rub(200), 3, rub(300), 0)
	}

	// Платёж и поступление в один день взаимно зачитываются.
	res := cgRun(rub(100), []reports.PayableItem{cgPayable(rub(300), 5)}, nil, []reports.ReceivableItem{cgReceivable(rub(300), 5)})
	wantGap(t, "один день", res, TierWithoutReceivables, -rub(200), 5, rub(300), 0)

	// Дебиторка позже окна не помогает: сценарии совпадают, тир самый тяжёлый.
	wantGap(t, "дебитор позже окна", cgRun(rub(100), pay, nil, []reports.ReceivableItem{cgReceivable(rub(500), 31)}),
		TierWithReceivables, -rub(200), 3, rub(300), 0)
}

// Отрицательный остаток на as_of — разрыв с первого дня.
func TestCashGapNegativeOpeningBalance(t *testing.T) {
	wantGap(t, "минус на старте", cgRun(-rub(50), nil, nil, nil), TierWithReceivables, -rub(50), 0, 0, 0)
	// День-0 приход поднимает остаток выше нуля: с дебиторами разрыва нет.
	res := cgRun(-rub(50), nil, nil, []reports.ReceivableItem{cgReceivable(rub(100), -5)})
	wantGap(t, "минус на старте, дебитор платит", res, TierWithoutReceivables, -rub(50), 0, 0, 0)
}

// Самый низкий остаток — в конце окна при монотонных платежах, и вес равен нехватке.
func TestCashGapMinimumAndWeight(t *testing.T) {
	res := cgRun(rub(1000), []reports.PayableItem{cgPayable(rub(600), 2), cgPayable(rub(700), 9)}, []reports.DeadlineItem{cgDeadline(ptrK(rub(100)), 20)}, nil)
	// 1000 → 400 (день 2) → −300 (день 9, первый разрыв) → −400 (день 20, минимум).
	wantGap(t, "минимум в конце", res, TierWithReceivables, -rub(400), 9, rub(1400), 0)
}

// Пробелы в данных: оговорка возвращается всегда, когда они есть, независимо
// от флага; чистые данные оговорки не дают.
func TestCashGapIncompleteInputsCaveat(t *testing.T) {
	caveat := func(f IncompleteCashGapFacts) []Caveat {
		return []Caveat{{Rule: RuleCashGap, Kind: CaveatIncompleteCashGapInputs, Facts: f}}
	}

	// Чистые данные: оговорки нет.
	if res := cgRun(rub(1000), []reports.PayableItem{cgPayable(rub(100), 5)}, nil, []reports.ReceivableItem{cgReceivable(rub(50), 8)}); len(res.Caveats) != 0 {
		t.Errorf("чистые данные: оговорка не ожидалась, есть %+v", res.Caveats)
	}

	// Срок без суммы в окне, флага нет: оговорка есть.
	res := cgRun(rub(1000), nil, []reports.DeadlineItem{cgDeadline(nil, 10)}, nil)
	wantNoFlag(t, "срок без суммы", res)
	if !reflect.DeepEqual(res.Caveats, caveat(IncompleteCashGapFacts{UnknownAmountDeadlines: 1})) {
		t.Errorf("срок без суммы: %+v", res.Caveats)
	}

	// Срок без суммы за пределами окна оговорки не даёт.
	if res := cgRun(rub(1000), nil, []reports.DeadlineItem{cgDeadline(nil, 40)}, nil); len(res.Caveats) != 0 {
		t.Errorf("срок без суммы после окна: оговорка не ожидалась, есть %+v", res.Caveats)
	}

	// Долги без срока: кредиторка и дебиторка, в расчёт не входят, в оговорку да.
	all := IncompleteCashGapFacts{
		UnknownAmountDeadlines: 1,
		UndatedPayablesCount:   2, UndatedPayablesKopecks: rub(150),
		UndatedReceivablesCount: 1, UndatedReceivablesKopecks: rub(70),
	}
	res = cgRun(rub(100),
		[]reports.PayableItem{cgPayableNoDate(rub(100)), cgPayableNoDate(rub(50))},
		[]reports.DeadlineItem{cgDeadline(nil, 3)},
		[]reports.ReceivableItem{cgReceivableNoDate(rub(70))})
	wantNoFlag(t, "долги без срока не создают разрыв", res)
	if !reflect.DeepEqual(res.Caveats, caveat(all)) {
		t.Errorf("долги без срока: %+v", res.Caveats)
	}

	// Флаг и оговорка вместе; во флаге те же числа продублированы. Дебиторка без
	// срока в приток не входит, поэтому «с дебиторами» разрыв тот же.
	res = cgRun(rub(100),
		[]reports.PayableItem{cgPayable(rub(300), 3), cgPayableNoDate(rub(50))},
		[]reports.DeadlineItem{cgDeadline(nil, 10)},
		[]reports.ReceivableItem{cgReceivableNoDate(rub(5000))})
	want := IncompleteCashGapFacts{UnknownAmountDeadlines: 1, UndatedPayablesCount: 1, UndatedPayablesKopecks: rub(50), UndatedReceivablesCount: 1, UndatedReceivablesKopecks: rub(5000)}
	facts := wantGap(t, "флаг с пробелами", res, TierWithReceivables, -rub(200), 3, rub(300), 0)
	if !reflect.DeepEqual(res.Caveats, caveat(want)) || facts.Incomplete != want {
		t.Errorf("флаг с пробелами: оговорка %+v, во флаге %+v", res.Caveats, facts.Incomplete)
	}
}

// Пока нечего считать, вердикта нет: as_of неизвестен или отчёты на разные даты.
func TestCashGapNotEvaluated(t *testing.T) {
	pays := []reports.PayableItem{cgPayable(rub(500), 3)}
	mk := func() (reports.BalanceReport, reports.PayablesReport, reports.DeadlinesReport, reports.ReceivablesReport) {
		return cgReports(rub(100), pays, nil, nil)
	}
	empty := func(name string, res Result) {
		t.Helper()
		if res.Evaluated || len(res.Flags) != 0 || len(res.Caveats) != 0 {
			t.Errorf("%s: ожидался пустой Result, есть %+v", name, res)
		}
	}

	b, p, d, r := mk()
	b.AsOf = nil
	empty("нет as_of баланса", CashGap(b, p, d, r))
	b, p, d, r = mk()
	p.AsOf = nil
	empty("нет as_of кредиторки", CashGap(b, p, d, r))
	b, p, d, r = mk()
	d.AsOf = nil
	empty("нет as_of сроков", CashGap(b, p, d, r))
	b, p, d, r = mk()
	r.AsOf = nil
	empty("нет as_of дебиторки", CashGap(b, p, d, r))

	for name, set := range map[string]func(b *reports.BalanceReport, p *reports.PayablesReport, d *reports.DeadlinesReport, r *reports.ReceivablesReport){
		"кредиторка на другой день": func(_ *reports.BalanceReport, p *reports.PayablesReport, _ *reports.DeadlinesReport, _ *reports.ReceivablesReport) {
			x := plus(1)
			p.AsOf = &x
		},
		"сроки на другой день": func(_ *reports.BalanceReport, _ *reports.PayablesReport, d *reports.DeadlinesReport, _ *reports.ReceivablesReport) {
			x := plus(-1)
			d.AsOf = &x
		},
		"дебиторка на другой день": func(_ *reports.BalanceReport, _ *reports.PayablesReport, _ *reports.DeadlinesReport, r *reports.ReceivablesReport) {
			x := plus(2)
			r.AsOf = &x
		},
	} {
		b, p, d, r = mk()
		set(&b, &p, &d, &r)
		empty(name, CashGap(b, p, d, r))
	}
}

// Входные отчёты правило не меняет.
func TestCashGapInputUntouched(t *testing.T) {
	bal, pay, dl, rec := cgReports(rub(100),
		[]reports.PayableItem{cgPayable(rub(300), 3), cgPayableNoDate(rub(1))},
		[]reports.DeadlineItem{cgDeadline(nil, 4), cgDeadline(ptrK(rub(5)), 6)},
		[]reports.ReceivableItem{cgReceivable(rub(7), 8), cgReceivableNoDate(rub(9))})
	pay2 := reports.PayablesReport{AsOf: pay.AsOf, Items: append([]reports.PayableItem(nil), pay.Items...)}
	dl2 := reports.DeadlinesReport{AsOf: dl.AsOf, Items: append([]reports.DeadlineItem(nil), dl.Items...)}
	rec2 := reports.ReceivablesReport{AsOf: rec.AsOf, Items: append([]reports.ReceivableItem(nil), rec.Items...)}
	CashGap(bal, pay, dl, rec)
	if !reflect.DeepEqual(pay, pay2) || !reflect.DeepEqual(dl, dl2) || !reflect.DeepEqual(rec, rec2) {
		t.Error("правило изменило входные отчёты")
	}
}

// cgDemo поднимает демо-датасет, при extraPayable > 0 добавляет крупную
// кредиторку на 10.10.2026 и возвращает четыре настоящих отчёта.
func cgDemo(t *testing.T, extraPayable int64) (reports.BalanceReport, reports.PayablesReport, reports.DeadlinesReport, reports.ReceivablesReport) {
	t.Helper()
	db := testutil.NewDB(t)
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatalf("запись демо-датасета: %v", err)
	}
	var client models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&client).Error; err != nil {
		t.Fatalf("демо-клиент не найден: %v", err)
	}
	if extraPayable > 0 {
		due := time.Date(2026, time.October, 10, 0, 0, 0, 0, time.UTC)
		row := models.Payable{ClientID: client.ID, CounterpartyName: "ООО «Тест»", AmountKopecks: extraPayable, DueDate: &due}
		if err := db.Create(&row).Error; err != nil {
			t.Fatalf("добавление кредиторки: %v", err)
		}
	}
	svc, ctx := &reports.Service{DB: db}, context.Background()
	bal, err := svc.Balance(ctx, client.ID)
	if err != nil {
		t.Fatal(err)
	}
	pay, err := svc.Payables(ctx, client.ID)
	if err != nil {
		t.Fatal(err)
	}
	dl, err := svc.Deadlines(ctx, client.ID)
	if err != nil {
		t.Fatal(err)
	}
	rec, err := svc.Receivables(ctx, client.ID)
	if err != nil {
		t.Fatal(err)
	}
	return bal, pay, dl, rec
}

// Демо на 29.09.2026: известные платежи окна 1 149 000 ₽ меньше остатка,
// разрыва нет ни в одном сценарии; РСВ без суммы попадает в оговорку.
func TestCashGapOnDemoDatasetNoGap(t *testing.T) {
	res := CashGap(cgDemo(t, 0))
	wantNoFlag(t, "демо", res)
	want := []Caveat{{Rule: RuleCashGap, Kind: CaveatIncompleteCashGapInputs, Facts: IncompleteCashGapFacts{UnknownAmountDeadlines: 1}}}
	if !reflect.DeepEqual(res.Caveats, want) {
		t.Errorf("демо: оговорка %+v, ожидалась %+v", res.Caveats, want)
	}
}

// Демо плюс платёж 1 600 000 ₽ на 10.10: без дебиторов разрыв с 10.10, а с
// дебиторами (920 000 ₽ просроченных в день 0, 420 000 ₽ 10.10, 310 000 ₽ 20.10)
// остатка хватает: флаг без дебиторов.
func TestCashGapOnDemoDatasetGapWithoutReceivables(t *testing.T) {
	bal, pay, dl, rec := cgDemo(t, rub(1_600_000))
	res := CashGap(bal, pay, dl, rec)
	// Платежи окна: 805 000 + 344 000 известных налогов + 1 600 000 добавленных.
	wantGap(t, "демо + 1,6 млн", res, TierWithoutReceivables, bal.BalanceKopecks-rub(2_749_000), 11, rub(2_749_000), 0)
	if len(res.Caveats) != 1 || res.Caveats[0].Facts.(IncompleteCashGapFacts).UnknownAmountDeadlines != 1 {
		t.Errorf("оговорка про РСВ: %+v", res.Caveats)
	}
}

// Демо плюс платёж 3 000 000 ₽ на 10.10: разрыв и при оплате дебиторами.
func TestCashGapOnDemoDatasetGapEvenWithReceivables(t *testing.T) {
	bal, pay, dl, rec := cgDemo(t, rub(3_000_000))
	res := CashGap(bal, pay, dl, rec)
	// Поступления: 920 000 + 420 000 + 310 000 (Соколова 05.11 вне окна).
	wantGap(t, "демо + 3 млн", res, TierWithReceivables, bal.BalanceKopecks-rub(2_499_000), 11, rub(4_149_000), rub(1_650_000))
	if chosen, _ := Select(res.Flags); chosen == nil || chosen.Tier != TierWithReceivables {
		t.Errorf("Select выбрал %+v", chosen)
	}
}
