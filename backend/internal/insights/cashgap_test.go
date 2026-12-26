package insights

import (
	"context"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/forecast"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// Правило «кассовый разрыв» читает вердикт прогноза: дата, сумма и фраза те же, что на экране «Деньги».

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

// cgForecast строит прогноз на 30 дней тем же движком, что сервер: известные долги и налоги и, если задано, поступления за 28 дней.
func cgForecast(t *testing.T, balance int64, pays []reports.PayableItem, dls []reports.DeadlineItem, receipts *int64) reports.ForecastReport {
	t.Helper()
	asOf := time.Time(testAsOf)
	in := forecast.Input{AsOf: asOf, Balance: balance, Horizon: 30, Receipts: receipts}
	for _, p := range pays {
		pp := forecast.Payable{Supplier: p.Counterparty, Amount: p.AmountKopecks}
		if p.DueDate != nil {
			pp.Due = p.DueDate.Time()
		}
		in.Payables = append(in.Payables, pp)
	}
	for _, d := range dls {
		in.Deadlines = append(in.Deadlines, forecast.Deadline{Label: d.Title, Due: d.DueDate.Time(), Amount: d.AmountKopecks})
	}
	res, err := forecast.Run(in)
	if err != nil {
		t.Fatal(err)
	}
	a := testAsOf
	return reports.ForecastReport{AsOf: &a, Horizon: 30, BalanceKopecks: &balance, Result: res}
}

func cgReports(pays []reports.PayableItem, dls []reports.DeadlineItem) (reports.PayablesReport, reports.DeadlinesReport) {
	a2, a3 := testAsOf, testAsOf
	return reports.PayablesReport{AsOf: &a2, Items: pays}, reports.DeadlinesReport{AsOf: &a3, Items: dls}
}

func cgRun(t *testing.T, balance int64, pays []reports.PayableItem, dls []reports.DeadlineItem, receipts *int64) (Result, reports.ForecastReport) {
	t.Helper()
	fc := cgForecast(t, balance, pays, dls, receipts)
	pay, dl := cgReports(pays, dls)
	return CashGap(fc, pay, dl), fc
}

func TestCashGapTierByVerdict(t *testing.T) {
	cases := []struct {
		name     string
		balance  int64
		pay      int64
		receipts *int64 // за 28 дней: 28 000 коп. = 1 000 коп. в день ожидаемо, 800 осторожно
		tier     Tier
	}{
		{"минус и в ожидаемом сценарии", 1_000, 50_000, ptrK(28_000), TierGap},
		{"минус только в осторожном", 0, 4_500, ptrK(28_000), TierGapCautious},
		{"минус без данных о поступлениях", 1_000, 5_000, nil, TierGap},
	}
	for _, c := range cases {
		res, fc := cgRun(t, c.balance, []reports.PayableItem{cgPayable(c.pay, 5)}, nil, c.receipts)
		if !res.Evaluated || len(res.Flags) != 1 {
			t.Fatalf("%s: %+v", c.name, res)
		}
		f := res.Flags[0]
		facts := f.Facts.(CashGapFacts)
		v := fc.Verdict
		if f.Rule != RuleCashGap || f.Tier != c.tier {
			t.Errorf("%s: правило %s, уровень %s", c.name, f.Rule, f.Tier)
		}
		// дата, сумма и фраза — вердикт прогноза без пересчёта; вес — размер нехватки
		if facts.MinBalanceKopecks != v.Amount || facts.FirstGapDate.Time().Format(time.DateOnly) != v.Date || facts.Text != v.Text {
			t.Errorf("%s: факты %+v против вердикта %+v", c.name, facts, v)
		}
		if f.Weight != -v.Amount || facts.WindowDays != 30 || facts.BalanceKopecks != c.balance {
			t.Errorf("%s: вес %d, окно %d, остаток %d", c.name, f.Weight, facts.WindowDays, facts.BalanceKopecks)
		}
		if facts.OutflowsKopecks != fc.Scenarios[0].OutflowTotal {
			t.Errorf("%s: платежи %d, в прогнозе %d", c.name, facts.OutflowsKopecks, fc.Scenarios[0].OutflowTotal)
		}
		// карточка и «остальное» называют ту же фразу слово в слово
		if got := PhraseFor(f).Text(); got != v.Text {
			t.Errorf("%s: фраза карточки %q, вердикт %q", c.name, got, v.Text)
		}
		if !PhraseFor(f).TemplateOnly {
			t.Errorf("%s: фраза вердикта должна идти без модели", c.name)
		}
	}
}

func TestCashGapNoGapIsEvaluatedWithoutFlag(t *testing.T) {
	res, _ := cgRun(t, rub(100), []reports.PayableItem{cgPayable(rub(10), 5)}, nil, nil)
	if !res.Evaluated || len(res.Flags) != 0 {
		t.Fatalf("%+v", res)
	}
}

// Ровно ноль — не разрыв.
func TestCashGapZeroIsNotAGap(t *testing.T) {
	res, _ := cgRun(t, rub(100), []reports.PayableItem{cgPayable(rub(100), 5)}, nil, nil)
	if !res.Evaluated || len(res.Flags) != 0 {
		t.Fatalf("%+v", res)
	}
	res, _ = cgRun(t, rub(100), []reports.PayableItem{cgPayable(rub(100)+1, 5)}, nil, nil)
	if len(res.Flags) != 1 || res.Flags[0].Facts.(CashGapFacts).MinBalanceKopecks != -1 {
		t.Fatalf("минус одна копейка: %+v", res)
	}
}

// Просрочка не падает в день данных: дата разрыва — день, когда она, по правилу прогноза, оплачена, а не сегодня.
func TestCashGapOverdueIsNotPutOnTheDataDate(t *testing.T) {
	res, fc := cgRun(t, rub(10), []reports.PayableItem{cgPayable(rub(1000), -30)}, nil, nil)
	f := res.Flags[0].Facts.(CashGapFacts)
	if f.FirstGapDate.Time().Equal(time.Time(testAsOf)) || f.FirstGapDate.Time().Format(time.DateOnly) != fc.Verdict.Date {
		t.Fatalf("дата разрыва %s, вердикт %s", f.FirstGapDate.Time().Format(time.DateOnly), fc.Verdict.Date)
	}
	if want := time.Time(testAsOf).AddDate(0, 0, 1); !f.FirstGapDate.Time().Equal(want) {
		t.Fatalf("одна просрочка оплачивается на следующий день: %s", f.FirstGapDate.Time().Format(time.DateOnly))
	}
}

func TestCashGapIncompleteInputsAreCaveatsWithOrWithoutFlag(t *testing.T) {
	// без флага: пробелы всё равно названы
	res, _ := cgRun(t, rub(100), []reports.PayableItem{cgPayableNoDate(rub(7))}, []reports.DeadlineItem{cgDeadline(nil, 3), cgDeadline(nil, 4)}, nil)
	if !res.Evaluated || len(res.Flags) != 0 || len(res.Caveats) != 1 {
		t.Fatalf("%+v", res)
	}
	g := res.Caveats[0].Facts.(IncompleteCashGapFacts)
	if g.UnknownAmountDeadlines != 2 || g.UndatedPayablesCount != 1 || g.UndatedPayablesKopecks != rub(7) {
		t.Fatalf("пробелы: %+v", g)
	}
	// с флагом: те же числа продублированы во флаге
	res, _ = cgRun(t, 0, []reports.PayableItem{cgPayable(rub(5), 2), cgPayableNoDate(rub(7))}, nil, nil)
	if len(res.Flags) != 1 || res.Flags[0].Facts.(CashGapFacts).Incomplete.UndatedPayablesCount != 1 {
		t.Fatalf("%+v", res)
	}
	lines := CaveatLines(res.Caveats[0])
	if len(lines) != 1 {
		t.Fatalf("строки оговорки: %q", lines)
	}
}

func TestCashGapNotEvaluated(t *testing.T) {
	good, fc := cgRun(t, 0, []reports.PayableItem{cgPayable(rub(5), 2)}, nil, nil)
	if !good.Evaluated {
		t.Fatal("база проверки: правило должно оцениваться")
	}
	pay, dl := cgReports([]reports.PayableItem{cgPayable(rub(5), 2)}, nil)
	skew := reports.Date(time.Time(testAsOf).AddDate(0, 0, 1))
	nilAsOf := fc
	nilAsOf.AsOf = nil
	noVerdict := fc
	noVerdict.Verdict = nil
	wrongHorizon := fc
	wrongHorizon.Horizon = 60
	skewedPay, skewedDl := pay, dl
	skewedPay.AsOf, skewedDl.AsOf = &skew, &skew
	noPayAsOf := pay
	noPayAsOf.AsOf = nil
	for name, res := range map[string]Result{
		"нет даты прогноза":         CashGap(nilAsOf, pay, dl),
		"нет вердикта":              CashGap(noVerdict, pay, dl),
		"горизонт не 30 дней":       CashGap(wrongHorizon, pay, dl),
		"кредиторка на другую дату": CashGap(fc, skewedPay, dl),
		"сроки на другую дату":      CashGap(fc, pay, skewedDl),
		"кредиторки нет":            CashGap(fc, noPayAsOf, dl),
		"пустой прогноз":            CashGap(reports.ForecastReport{}, pay, dl),
	} {
		if res.Evaluated || len(res.Flags) != 0 || len(res.Caveats) != 0 {
			t.Errorf("%s: %+v", name, res)
		}
	}
}

// Источник отчётов без прогноза: правило не оценивается и не придумывает разрыв.
func TestEvaluateWithoutForecastSourceDoesNotEvaluateCashGap(t *testing.T) {
	f := evHealthy(testAsOf)
	f.payables.Items = []reports.PayableItem{cgPayable(rub(50_000_000), 2)}
	// с прогнозом разрыв есть: база проверки
	with, err := Evaluate(context.Background(), f, uuid.New())
	if err != nil || len(with.allFlags()) == 0 {
		t.Fatalf("с прогнозом разрыва нет: %+v %v", with, err)
	}
	ev, err := Evaluate(context.Background(), withoutForecast{f}, uuid.New())
	if err != nil {
		t.Fatal(err)
	}
	for _, r := range ev.Evaluated {
		if r == RuleCashGap {
			t.Fatalf("правило оценено без прогноза: %+v", ev)
		}
	}
	found := false
	for _, r := range ev.NotEvaluated {
		found = found || r == RuleCashGap
	}
	if !found {
		t.Fatalf("правило должно быть в «не оценено»: %+v", ev.NotEvaluated)
	}
}

// withoutForecast — те же отчёты без способности считать прогноз.
type withoutForecast struct{ f *evFake }

func (w withoutForecast) Balance(ctx context.Context, id uuid.UUID) (reports.BalanceReport, error) {
	return w.f.Balance(ctx, id)
}
func (w withoutForecast) Receivables(ctx context.Context, id uuid.UUID) (reports.ReceivablesReport, error) {
	return w.f.Receivables(ctx, id)
}
func (w withoutForecast) Payables(ctx context.Context, id uuid.UUID) (reports.PayablesReport, error) {
	return w.f.Payables(ctx, id)
}
func (w withoutForecast) Deadlines(ctx context.Context, id uuid.UUID) (reports.DeadlinesReport, error) {
	return w.f.Deadlines(ctx, id)
}
func (w withoutForecast) Expenses(ctx context.Context, id uuid.UUID, p string) (reports.ExpensesReport, error) {
	return w.f.Expenses(ctx, id, p)
}
func (w withoutForecast) Profit(ctx context.Context, id uuid.UUID, p string) (reports.ProfitReport, error) {
	return w.f.Profit(ctx, id, p)
}

// «Обзор» и «Деньги» называют одну дату, одну сумму и одну фразу: на синтетике с разрывом (по базе, через настоящие отчёты) и на демо.
func TestBDCashGapMatchesTheForecastVerdictOnDatabase(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	asOf := time.Time(testAsOf)

	gap := testutil.CreateClient(t, db, "Разрыв", "")
	if err := db.Create(&models.BalanceSnapshot{ClientID: gap.ID, Date: asOf, BalanceKopecks: rub(1_000)}).Error; err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 4; i++ {
		due := asOf.AddDate(0, 0, -(10 + i))
		p := models.Payable{ClientID: gap.ID, CounterpartyName: "Поставщик " + string(rune('A'+i)), AmountKopecks: rub(5_000), DueDate: &due}
		if err := db.Create(&p).Error; err != nil {
			t.Fatal(err)
		}
	}
	fine := testutil.CreateClient(t, db, "Без разрыва", "")
	if err := db.Create(&models.BalanceSnapshot{ClientID: fine.ID, Date: asOf, BalanceKopecks: rub(1_000_000)}).Error; err != nil {
		t.Fatal(err)
	}

	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatal(err)
	}
	var demo models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&demo).Error; err != nil {
		t.Fatal(err)
	}
	demoFC, err := svc.Forecast(context.Background(), demo.ID, 30)
	if err != nil || demoFC.Verdict == nil {
		t.Fatalf("демо: %v", err)
	}

	for name, want := range map[string]struct {
		id  uuid.UUID
		gap bool
	}{"с разрывом": {gap.ID, true}, "без разрыва": {fine.ID, false}, "демо": {demo.ID, demoFC.Verdict.Kind == forecast.VerdictGap || demoFC.Verdict.Kind == forecast.VerdictGapCautious}} {
		fc, err := svc.Forecast(context.Background(), want.id, 30)
		if err != nil || fc.Verdict == nil {
			t.Fatalf("%s: %v %+v", name, err, fc.Verdict)
		}
		ev, err := Evaluate(context.Background(), svc, want.id)
		if err != nil {
			t.Fatal(err)
		}
		flags := ev.allFlags()
		var gapFlag *Flag
		for i := range flags {
			if flags[i].Rule == RuleCashGap {
				gapFlag = &flags[i]
			}
		}
		if !want.gap {
			if gapFlag != nil || fc.Verdict.Kind == forecast.VerdictGap || fc.Verdict.Kind == forecast.VerdictGapCautious { // на короткой истории вместо «enough» вердикт «unreliable»: разрыва в нём нет
				t.Fatalf("%s: флаг %+v, вердикт %+v", name, gapFlag, fc.Verdict)
			}
			continue
		}
		if gapFlag == nil {
			t.Fatalf("%s: флага нет, вердикт %+v", name, fc.Verdict)
		}
		facts := gapFlag.Facts.(CashGapFacts)
		if facts.FirstGapDate.Time().Format(time.DateOnly) != fc.Verdict.Date || facts.MinBalanceKopecks != fc.Verdict.Amount ||
			facts.Text != fc.Verdict.Text || PhraseFor(*gapFlag).Text() != fc.Verdict.Text {
			t.Fatalf("%s: «Обзор» %+v расходится с «Деньги» %+v", name, facts, fc.Verdict)
		}
	}
}
