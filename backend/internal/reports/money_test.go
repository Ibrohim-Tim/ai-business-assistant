package reports_test

import (
	"context"
	"sort"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/forecast"
	"assistant-backend/internal/import1c"
	"assistant-backend/internal/insights"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

func TestMoneyReportsUseOneClientAndAccountReceipts(t *testing.T) {
	db := testutil.NewDB(t)
	ctx := context.Background()
	date := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)
	c, other := models.Client{Name: "Синтетика 1"}, models.Client{Name: "Синтетика 2"}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&other).Error; err != nil {
		t.Fatal(err)
	}
	money := int64(100)
	var rows []models.BalanceSnapshot
	for d := date.AddDate(0, -4, 0); !d.After(date); d = d.AddDate(0, 0, 1) {
		out, cash := int64(4), int64(d.Day())
		rows = append(rows, models.BalanceSnapshot{
			ClientID: c.ID, Date: d, BalanceKopecks: 2_000 + int64(d.Day()),
			AccountReceiptsKopecks: &money, AccountPaymentsKopecks: &out, CashBalanceKopecks: &cash,
		})
	}
	// Equal dates with separate client IDs must never feed into the totals.
	rows = append(rows, models.BalanceSnapshot{ClientID: other.ID, Date: date, BalanceKopecks: 99_000})
	if err := db.Create(&rows).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Income{ClientID: c.ID, AmountKopecks: 100_000, Date: date}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Expense{ClientID: c.ID, AmountKopecks: 55_000, Category: "Материалы", Date: date}).Error; err != nil {
		t.Fatal(err)
	}
	svc := &reports.Service{DB: db, ForecastMultipliers: forecast.Multipliers{500, 1000, 1500}}
	got, err := svc.Forecast(ctx, c.ID, 90)
	if err != nil {
		t.Fatal(err)
	}
	if got.AsOf == nil || *got.BalanceKopecks != 2030 || *got.Scenarios[0].IncomeDaily != 50 ||
		*got.Scenarios[1].IncomeTotal != 9000 || *got.Scenarios[2].IncomeDaily != 150 || got.Disclaimer != forecast.Disclaimer {
		t.Fatalf("forecast: balance %v, scenarios %v", got.BalanceKopecks, len(got.Scenarios))
	}
	if len(got.History) != reports.HistoryDays+1 || got.History[0].Date != "2026-08-16" || got.History[reports.HistoryDays].Date != "2026-09-30" ||
		got.History[reports.HistoryDays].Balance != 2030 || got.History[0].Balance != 2016 {
		t.Fatalf("history: %d points, first %+v, last %+v", len(got.History), got.History[0], got.History[len(got.History)-1])
	}
	if got.ReceiptsWindow == nil || *got.ReceiptsWindow != 2800 || got.Verdict == nil || got.Verdict.Kind != forecast.VerdictUnreliable { // истории для проверки задним числом нет: «Денег хватает» заменено на «ненадёжен»
		t.Fatalf("window %v, verdict %+v", got.ReceiptsWindow, got.Verdict)
	}
	flow, err := svc.MoneyFlow(ctx, c.ID, "this_month")
	if err != nil {
		t.Fatal(err)
	}
	if flow.OpeningKopecks == nil || *flow.OpeningKopecks != 2031 || *flow.ClosingKopecks != 2030 ||
		*flow.ReceiptsKopecks != 3000 || *flow.PaymentsKopecks != 120 || *flow.ProfitKopecks != 45000 || *flow.ChangeKopecks != -1 {
		t.Fatalf("flow: %+v", flow)
	}
	months := []models.DebtHistory{
		{ClientID: c.ID, Side: models.DebtSideSupplier, Counterparty: "Поставщик 001", Month: time.Date(date.Year(), time.August, 1, 0, 0, 0, 0, time.UTC), AmountKopecks: 850},
		{ClientID: other.ID, Side: models.DebtSideCustomer, Counterparty: "Покупатель 002", Month: time.Date(date.Year(), time.August, 1, 0, 0, 0, 0, time.UTC), AmountKopecks: 950},
	}
	if err := db.Create(&months).Error; err != nil {
		t.Fatal(err)
	}
	for _, period := range []string{"last_month", "year"} {
		r, err := svc.MoneyFlow(ctx, c.ID, period)
		if err != nil || r.Period == nil || r.ClosingKopecks == nil || r.Period.Key != period {
			t.Fatalf("%s: %+v / %v", period, r, err)
		}
		if period == "last_month" && (r.PayablesKopecks == nil || *r.PayablesKopecks != 850 || r.ReceivablesKopecks != nil) {
			t.Fatalf("historical debt: %+v", r)
		}
	}
	legacy, err := svc.Forecast(ctx, other.ID, 30)
	if err != nil || *legacy.BalanceKopecks != 99_000 || legacy.Scenarios[1].IncomeTotal != nil {
		t.Fatalf("legacy %v", err)
	}
	empty, err := svc.Forecast(ctx, uuid.New(), 30)
	if err != nil || empty.AsOf != nil || empty.BalanceKopecks != nil || empty.Message == "" || len(empty.Scenarios) != 0 {
		t.Fatalf("empty: %+v / %v", empty, err)
	}
}

func TestForecastRunwayEqualsRuleOnDemoAndSynthetic(t *testing.T) {
	db := testutil.NewDB(t)
	ctx := context.Background()
	ds := demodata.Generate()
	if _, err := demodata.Seed(db, ds, false); err != nil {
		t.Fatal(err)
	}
	var demo models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&demo).Error; err != nil {
		t.Fatal(err)
	}
	synthetic := models.Client{Name: "Синтетический запас хода"}
	if err := db.Create(&synthetic).Error; err != nil {
		t.Fatal(err)
	}
	asOf := demodata.AnchorToday
	balances := []models.BalanceSnapshot{
		{ClientID: synthetic.ID, Date: asOf.AddDate(0, -4, 0), BalanceKopecks: 12_000},
		{ClientID: synthetic.ID, Date: asOf.AddDate(0, 0, -30), BalanceKopecks: 8_000},
		{ClientID: synthetic.ID, Date: asOf, BalanceKopecks: 1_000},
	}
	if err := db.Create(&balances).Error; err != nil {
		t.Fatal(err)
	}
	for month := time.June; month <= time.August; month++ {
		e := models.Expense{ClientID: synthetic.ID, Category: "Материалы", AmountKopecks: 30_000, Date: time.Date(asOf.Year(), month, 10, 0, 0, 0, 0, time.UTC)}
		if err := db.Create(&e).Error; err != nil {
			t.Fatal(err)
		}
	}
	s := &reports.Service{DB: db}
	for _, id := range []uuid.UUID{demo.ID, synthetic.ID} {
		b, e := s.Balance(ctx, id)
		if e != nil {
			t.Fatal(e)
		}
		p, e := s.Profit(ctx, id, "this_month")
		if e != nil {
			t.Fatal(e)
		}
		r, e := s.Forecast(ctx, id, 30)
		if e != nil {
			t.Fatal(e)
		}
		basis, ok := reports.RunwayBasis(p)
		if !ok {
			t.Fatal("missing basis")
		}
		want := basis.RunwayDays(b.BalanceKopecks)
		if r.RunwayDays == nil || *r.RunwayDays != want {
			t.Fatalf("forecast %v, want %d", r.RunwayDays, want)
		}
		if alerts := insights.Runway(b, p).Flags; len(alerts) > 0 && alerts[0].Facts.(insights.RunwayFacts).Days != want {
			t.Fatalf("rule and forecast differ: %+v", alerts)
		}
		if id == synthetic.ID && (want != 1 || len(insights.Runway(b, p).Flags) != 1) {
			t.Fatalf("synthetic runway %d", want)
		}
	}
}

// The regular payments are read by category name: every name must be a category the loader really writes.
func TestRegularCategoriesAreLoaderCategories(t *testing.T) {
	known := map[string]bool{}
	for _, c := range import1c.ExpenseCategories {
		known[c] = true
	}
	for _, c := range forecast.RegularCategories {
		if !known[c] {
			t.Fatalf("%q is not an expense category of the loader", c)
		}
	}
}

// Known payments of the demo forecast against the dataset generator, not against the report code: every overdue debt is paid
// within two weeks after the data date, the sum of known events equals the debts and taxes of the horizon.
func TestForecastKnownEventsMatchDemoDataset(t *testing.T) {
	db := testutil.NewDB(t)
	ds := demodata.Generate()
	if _, err := demodata.Seed(db, ds, false); err != nil {
		t.Fatal(err)
	}
	var demo models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&demo).Error; err != nil {
		t.Fatal(err)
	}
	asOf := demodata.AnchorToday
	end := asOf.AddDate(0, 0, 30)
	var wantOverdue, wantKnown int64
	for _, p := range ds.Payables {
		switch due := *p.DueDate; {
		case due.Before(asOf):
			wantOverdue += p.AmountKopecks
			wantKnown += p.AmountKopecks
		case !due.After(end):
			wantKnown += p.AmountKopecks
		}
	}
	for _, d := range ds.Deadlines {
		if d.AmountKopecks != nil && !d.DueDate.Before(asOf) && !d.DueDate.After(end) {
			wantKnown += *d.AmountKopecks
		}
	}
	r, err := (&reports.Service{DB: db}).Forecast(context.Background(), demo.ID, 30)
	if err != nil {
		t.Fatal(err)
	}
	var gotOverdue, gotKnown int64
	for _, e := range r.Events {
		if e.Kind == forecast.KindRegular {
			continue
		}
		gotKnown += e.Amount
		if e.Kind == forecast.KindOverdue {
			gotOverdue += e.Amount
			if e.Date <= asOf.Format(time.DateOnly) || e.Date > asOf.AddDate(0, 0, forecast.OverdueSpreadDays).Format(time.DateOnly) {
				t.Fatalf("overdue event outside the next two weeks: %+v", e)
			}
		}
	}
	if gotOverdue != wantOverdue || gotKnown != wantKnown {
		t.Fatalf("overdue %d/%d, known %d/%d", gotOverdue, wantOverdue, gotKnown, wantKnown)
	}
	if r.Verdict == nil || r.Verdict.Amount != r.Scenarios[0].MinBalance {
		t.Fatalf("verdict %+v", r.Verdict)
	}
}

// Overdue debts from the database: the pilot has them, the demo has none. Each is paid within the next two weeks, the oldest first.
func TestForecastSpreadsOverdueDebtsFromDatabase(t *testing.T) {
	db := testutil.NewDB(t)
	asOf := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)
	c := models.Client{Name: "Синтетика долгов"}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: asOf, BalanceKopecks: 1_000_000}).Error; err != nil {
		t.Fatal(err)
	}
	var total int64
	for i := 0; i < 4; i++ {
		due := asOf.AddDate(0, 0, -(40 - 10*i))
		amount := int64(100_000 * (i + 1))
		total += amount
		p := models.Payable{ClientID: c.ID, CounterpartyName: "Поставщик " + string(rune('A'+i)), AmountKopecks: amount, DueDate: &due}
		if err := db.Create(&p).Error; err != nil {
			t.Fatal(err)
		}
	}
	r, err := (&reports.Service{DB: db}).Forecast(context.Background(), c.ID, 30)
	if err != nil {
		t.Fatal(err)
	}
	// 4 debts: days 1, 4, 8, 11 (1 + i*14/4), the oldest first
	want := []string{"2026-10-01", "2026-10-04", "2026-10-08", "2026-10-11"}
	if len(r.Events) != 4 {
		t.Fatalf("events: %+v", r.Events)
	}
	for i, e := range r.Events {
		if e.Kind != forecast.KindOverdue || e.Date != want[i] || e.Label != "Поставщик "+string(rune('A'+i)) {
			t.Fatalf("event %d: %+v", i, e)
		}
	}
	if end := r.Scenarios[1].Series[30].Balance; end != 1_000_000-total {
		t.Fatalf("no receipts window: end balance %d", end)
	}
}

// Regular payments of the demo against the generator: the average of three completed months, the median day of the month.
func TestForecastRegularPaymentsMatchDemoDataset(t *testing.T) {
	db := testutil.NewDB(t)
	ds := demodata.Generate()
	if _, err := demodata.Seed(db, ds, false); err != nil {
		t.Fatal(err)
	}
	var demo models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&demo).Error; err != nil {
		t.Fatal(err)
	}
	asOf := demodata.AnchorToday
	first, last := forecast.RegularWindow(asOf)
	r, err := (&reports.Service{DB: db}).Forecast(context.Background(), demo.ID, 60)
	if err != nil {
		t.Fatal(err)
	}
	for _, category := range []string{"Аренда", "Зарплата"} {
		var total int64
		var dayNumbers []int
		for _, e := range ds.Expenses {
			if e.Category == category && !e.Date.Before(first) && !e.Date.After(last) {
				total += e.AmountKopecks
				dayNumbers = append(dayNumbers, e.Date.Day())
			}
		}
		sort.Ints(dayNumbers)
		median := (dayNumbers[(len(dayNumbers)-1)/2] + dayNumbers[len(dayNumbers)/2]) / 2
		count := 0
		for _, e := range r.Events {
			if e.Kind == forecast.KindRegular && e.Label == category {
				count++
				if e.Amount != total/3 || !e.Estimated || e.Date <= asOf.Format(time.DateOnly) {
					t.Fatalf("%s: %+v, want amount %d", category, e, total/3)
				}
				if got, _ := time.Parse(time.DateOnly, e.Date); got.Day() != median {
					t.Fatalf("%s: day %d, want %d", category, got.Day(), median)
				}
			}
		}
		if total == 0 || count < 2 {
			t.Fatalf("%s: %d events for total %d over 60 days", category, count, total)
		}
	}
}

// The balance identity of the flow screen: change = profit + other movements − growth of the cash desk, the rest is shown as unexplained.
func TestMoneyFlowIdentityAndOpeningBalance(t *testing.T) {
	db := testutil.NewDB(t)
	ctx := context.Background()
	asOf := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)
	c := models.Client{Name: "Синтетика потока"}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	snap := func(d time.Time, balance, in, out int64) models.BalanceSnapshot {
		return models.BalanceSnapshot{ClientID: c.ID, Date: d, BalanceKopecks: balance, AccountReceiptsKopecks: &in, AccountPaymentsKopecks: &out}
	}
	august31 := time.Date(2026, 8, 31, 0, 0, 0, 0, time.UTC)
	rows := []models.BalanceSnapshot{snap(august31, 1_000_000, 0, 0), snap(asOf, 1_300_000, 900_000, 600_000)}
	if err := db.Create(&rows).Error; err != nil {
		t.Fatal(err)
	}
	month := time.Date(2026, 9, 1, 0, 0, 0, 0, time.UTC)
	for _, row := range []models.CashWithdrawal{
		{ClientID: c.ID, Month: month, Kind: models.WithdrawalCashNotBooked, AmountKopecks: 50_000},
		{ClientID: c.ID, Month: month, Kind: models.WithdrawalOwnerPayout, AmountKopecks: 70_000},
		{ClientID: c.ID, Month: month, Kind: models.WithdrawalOtherMovement, AmountKopecks: 20_000},
	} {
		if err := db.Create(&row).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, in := range []models.Income{{ClientID: c.ID, AmountKopecks: 800_000, Date: asOf, Category: "Розничная торговля"}} {
		if err := db.Create(&in).Error; err != nil {
			t.Fatal(err)
		}
	}
	if err := db.Create(&models.Expense{ClientID: c.ID, AmountKopecks: 450_000, Category: "Материалы", Date: asOf}).Error; err != nil {
		t.Fatal(err)
	}
	f, err := (&reports.Service{DB: db}).MoneyFlow(ctx, c.ID, "this_month")
	if err != nil {
		t.Fatal(err)
	}
	// profit 350000; other = 20000 - 70000 (owner payout) = -50000; cash growth 50000; withdrawals 50000 + 70000
	// explained change: 350000 - 50000 - 50000 = 250000; actual change 300000; unexplained 50000
	check := func(name string, got *int64, want int64) {
		if got == nil || *got != want {
			t.Fatalf("%s: %v, want %d", name, got, want)
		}
	}
	check("profit", f.ProfitKopecks, 350_000)
	check("other", f.OtherMovementsKopecks, -50_000)
	check("cash growth", f.CashGrowthKopecks, 50_000)
	check("withdrawals", f.WithdrawalsKopecks, 120_000)
	check("change", f.ChangeKopecks, 300_000)
	check("unexplained", f.UnexplainedKopecks, 50_000)
	check("opening", f.OpeningKopecks, 1_000_000)
	// two snapshots do not cover the month: the totals of receipts and payments are unknown, not zero
	if f.ReceiptsKopecks != nil || f.PaymentsKopecks != nil {
		t.Fatalf("incomplete month: %v %v", f.ReceiptsKopecks, f.PaymentsKopecks)
	}
}

// At the first day of the data there is no earlier snapshot: the opening balance is the closing one of that day minus its receipts plus its payments.
func TestMoneyFlowOpeningBalanceOfTheFirstDay(t *testing.T) {
	db := testutil.NewDB(t)
	c := models.Client{Name: "Синтетика первого дня"}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	first := time.Date(2026, 9, 1, 0, 0, 0, 0, time.UTC)
	asOf := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)
	var rows []models.BalanceSnapshot
	for d := first; !d.After(asOf); d = d.AddDate(0, 0, 1) {
		in, out, balance := int64(0), int64(0), int64(1_050_000)
		if d.Equal(first) {
			in, out = 200_000, 150_000
		}
		rows = append(rows, models.BalanceSnapshot{ClientID: c.ID, Date: d, BalanceKopecks: balance, AccountReceiptsKopecks: &in, AccountPaymentsKopecks: &out})
	}
	if err := db.Create(&rows).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Income{ClientID: c.ID, AmountKopecks: 200_000, Date: first}).Error; err != nil {
		t.Fatal(err)
	}
	f, err := (&reports.Service{DB: db}).MoneyFlow(context.Background(), c.ID, "this_month")
	if err != nil {
		t.Fatal(err)
	}
	if f.OpeningKopecks == nil || *f.OpeningKopecks != 1_000_000 || f.ClosingKopecks == nil || *f.ClosingKopecks != 1_050_000 ||
		f.ReceiptsKopecks == nil || *f.ReceiptsKopecks != 200_000 || f.PaymentsKopecks == nil || *f.PaymentsKopecks != 150_000 {
		t.Fatalf("flow: %+v", f)
	}
	if f.ChangeKopecks == nil || *f.ChangeKopecks != 50_000 {
		t.Fatalf("change: %v", f.ChangeKopecks)
	}
}

// Признак «срок принят по умолчанию» доходит из кредиторки до события прогноза.
func TestForecastMarksAssumedTermPayables(t *testing.T) {
	db := testutil.NewDB(t)
	asOf := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)
	c := models.Client{Name: "Синтетика сроков"}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: asOf, BalanceKopecks: 1_000_000}).Error; err != nil {
		t.Fatal(err)
	}
	for i, assumed := range []bool{false, true} {
		due := asOf.AddDate(0, 0, 3+i)
		p := models.Payable{ClientID: c.ID, CounterpartyName: "Поставщик " + string(rune('A'+i)), AmountKopecks: 100_000, DueDate: &due, TermAssumed: assumed}
		if err := db.Create(&p).Error; err != nil {
			t.Fatal(err)
		}
	}
	r, err := (&reports.Service{DB: db}).Forecast(context.Background(), c.ID, 30)
	if err != nil || len(r.Events) != 2 {
		t.Fatalf("%v %+v", err, r.Events)
	}
	if r.Events[0].Estimated || !r.Events[1].Estimated || r.Events[0].Kind != forecast.KindPayable {
		t.Fatalf("events: %+v", r.Events)
	}
}

// Демо: выплата собственнику записана прочим движением, поэтому «Движение денег» сходится без невязки за месяц, прошлый месяц и год;
// прочие движения периода равны числу выплат в нём (25-е число каждого месяца до даты данных) на 350 000 ₽ со знаком «минус».
func TestMoneyFlowOnDemoHasNoUnexplainedDifference(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatal(err)
	}
	var demo models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&demo).Error; err != nil {
		t.Fatal(err)
	}
	svc := &reports.Service{DB: db}
	for period, draws := range map[string]int64{"this_month": 1, "last_month": 1, "year": 9} {
		f, err := svc.MoneyFlow(context.Background(), demo.ID, period)
		if err != nil {
			t.Fatal(err)
		}
		if f.UnexplainedKopecks == nil || *f.UnexplainedKopecks != 0 {
			t.Errorf("%s: невязка %v", period, f.UnexplainedKopecks)
		}
		if f.OtherMovementsKopecks == nil || *f.OtherMovementsKopecks != -draws*35_000_000 {
			t.Errorf("%s: прочие движения %v, ожидалось %d выплат", period, f.OtherMovementsKopecks, draws)
		}
	}
}

// Деньги по картам в пути объясняют часть изменения остатка (деньги пришли, доход будет на дату поступления на счёт), но изъятием не являются и
// показываются отдельным полем, а не в «прочих движениях».
func TestMoneyFlowCountsCardsInTransitAsExplainedAndNotAsAWithdrawal(t *testing.T) {
	db := testutil.NewDB(t)
	asOf := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)
	c := models.Client{Name: "Синтетика карт в пути"}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&[]models.BalanceSnapshot{
		{ClientID: c.ID, Date: time.Date(2026, 8, 31, 0, 0, 0, 0, time.UTC), BalanceKopecks: 1_000_000},
		{ClientID: c.ID, Date: asOf, BalanceKopecks: 1_500_000},
	}).Error; err != nil {
		t.Fatal(err)
	}
	month := time.Date(2026, 9, 1, 0, 0, 0, 0, time.UTC)
	if err := db.Create(&models.CashWithdrawal{ClientID: c.ID, Month: month, Kind: models.WithdrawalCardTransit, AmountKopecks: 200_000}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Income{ClientID: c.ID, AmountKopecks: 800_000, Date: asOf, Category: "Розничная торговля"}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Expense{ClientID: c.ID, AmountKopecks: 500_000, Category: "Материалы", Date: asOf}).Error; err != nil {
		t.Fatal(err)
	}
	f, err := (&reports.Service{DB: db}).MoneyFlow(context.Background(), c.ID, "this_month")
	if err != nil {
		t.Fatal(err)
	}
	// прибыль 300 000 плюс деньги в пути 200 000 равны изменению 500 000: нераспознанного остатка нет, изъятий нет, прочих движений нет
	if f.CardTransitKopecks == nil || *f.CardTransitKopecks != 200_000 || f.OtherMovementsKopecks == nil || *f.OtherMovementsKopecks != 0 ||
		f.WithdrawalsKopecks == nil || *f.WithdrawalsKopecks != 0 || f.UnexplainedKopecks == nil || *f.UnexplainedKopecks != 0 {
		t.Errorf("в пути %v, прочие %v, изъято %v, нераспознано %v", f.CardTransitKopecks, f.OtherMovementsKopecks, f.WithdrawalsKopecks, f.UnexplainedKopecks)
	}
}

// Деньги в пути, прочие движения и ушедшие в кассу живут рядом: у каждого своя строка, сумма всех трёх с прибылью равна изменению остатка.
func TestMoneyFlowKeepsCardsInTransitSeparateFromOtherMovementsAndCash(t *testing.T) {
	db := testutil.NewDB(t)
	asOf := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)
	c := models.Client{Name: "Синтетика карт, прочих и кассы"}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	// прибыль 300 000, в пути −50 000 (продажи по картам дошли до счёта), прочие +120 000, ушло в кассу 40 000: изменение 300 000 − 50 000 + 120 000 − 40 000
	if err := db.Create(&[]models.BalanceSnapshot{
		{ClientID: c.ID, Date: time.Date(2026, 8, 31, 0, 0, 0, 0, time.UTC), BalanceKopecks: 1_000_000},
		{ClientID: c.ID, Date: asOf, BalanceKopecks: 1_330_000},
	}).Error; err != nil {
		t.Fatal(err)
	}
	month := time.Date(2026, 9, 1, 0, 0, 0, 0, time.UTC)
	for _, w := range []models.CashWithdrawal{
		{ClientID: c.ID, Month: month, Kind: models.WithdrawalCardTransit, AmountKopecks: -50_000},
		{ClientID: c.ID, Month: month, Kind: models.WithdrawalOtherMovement, AmountKopecks: 120_000},
		{ClientID: c.ID, Month: month, Kind: models.WithdrawalCashNotBooked, AmountKopecks: 40_000},
	} {
		if err := db.Create(&w).Error; err != nil {
			t.Fatal(err)
		}
	}
	if err := db.Create(&models.Income{ClientID: c.ID, AmountKopecks: 800_000, Date: asOf, Category: "Розничная торговля"}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Expense{ClientID: c.ID, AmountKopecks: 500_000, Category: "Материалы", Date: asOf}).Error; err != nil {
		t.Fatal(err)
	}
	f, err := (&reports.Service{DB: db}).MoneyFlow(context.Background(), c.ID, "this_month")
	if err != nil {
		t.Fatal(err)
	}
	if f.CardTransitKopecks == nil || *f.CardTransitKopecks != -50_000 || f.OtherMovementsKopecks == nil || *f.OtherMovementsKopecks != 120_000 ||
		f.CashGrowthKopecks == nil || *f.CashGrowthKopecks != 40_000 || f.UnexplainedKopecks == nil || *f.UnexplainedKopecks != 0 {
		t.Errorf("в пути %v, прочие %v, касса %v, нераспознано %v", f.CardTransitKopecks, f.OtherMovementsKopecks, f.CashGrowthKopecks, f.UnexplainedKopecks)
	}
}

// Деньги в пути за год складываются по месяцам (по одной строке на месяц и вид), а не берутся из последней строки.
func TestMoneyFlowSumsCardsInTransitAcrossMonths(t *testing.T) {
	db := testutil.NewDB(t)
	asOf := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)
	c := models.Client{Name: "Синтетика карт по месяцам"}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	// прибыль 300 000, в пути за март −50 000 и за сентябрь +20 000: изменение 300 000 − 50 000 + 20 000
	if err := db.Create(&[]models.BalanceSnapshot{
		{ClientID: c.ID, Date: time.Date(2025, 12, 31, 0, 0, 0, 0, time.UTC), BalanceKopecks: 1_000_000},
		{ClientID: c.ID, Date: asOf, BalanceKopecks: 1_270_000},
	}).Error; err != nil {
		t.Fatal(err)
	}
	for _, w := range []models.CashWithdrawal{
		{ClientID: c.ID, Month: time.Date(2026, 3, 1, 0, 0, 0, 0, time.UTC), Kind: models.WithdrawalCardTransit, AmountKopecks: -50_000},
		{ClientID: c.ID, Month: time.Date(2026, 9, 1, 0, 0, 0, 0, time.UTC), Kind: models.WithdrawalCardTransit, AmountKopecks: 20_000},
	} {
		if err := db.Create(&w).Error; err != nil {
			t.Fatal(err)
		}
	}
	if err := db.Create(&models.Income{ClientID: c.ID, AmountKopecks: 800_000, Date: asOf, Category: "Розничная торговля"}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Expense{ClientID: c.ID, AmountKopecks: 500_000, Category: "Материалы", Date: asOf}).Error; err != nil {
		t.Fatal(err)
	}
	f, err := (&reports.Service{DB: db}).MoneyFlow(context.Background(), c.ID, "year")
	if err != nil {
		t.Fatal(err)
	}
	if f.CardTransitKopecks == nil || *f.CardTransitKopecks != -30_000 || f.UnexplainedKopecks == nil || *f.UnexplainedKopecks != 0 {
		t.Errorf("в пути %v, нераспознано %v (ожидалось −30 000 и 0)", f.CardTransitKopecks, f.UnexplainedKopecks)
	}
}
