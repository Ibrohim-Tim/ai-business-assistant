package forecast_test

import (
	"encoding/json"
	"slices"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/forecast"
	"assistant-backend/internal/reports"
)

func day(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 0, 0, 0, 0, time.UTC) }

func TestForecastDailyScenarios(t *testing.T) {
	asOf := day(2026, 9, 30)
	receipt, tax := int64(28_000), int64(2_000)
	for _, h := range []int{30, 60, 90} {
		in := forecast.Input{
			AsOf: asOf, Horizon: h, Balance: 5_000, Receipts: &receipt,
			Payables: []forecast.Payable{
				{Supplier: "Поставщик 002", Amount: 500, Due: asOf},
				{Supplier: "Неизвестный срок", Amount: 90_000},
				{Supplier: "После горизонта", Amount: 9_000, Due: asOf.AddDate(0, 0, h+1)},
			},
			Deadlines: []forecast.Deadline{{Due: asOf, Label: "Налог", Amount: &tax}, {Due: asOf, Label: "Отчётность"}},
		}
		got, err := forecast.Run(in)
		if err != nil {
			t.Fatal(err)
		}
		for i, rate := range []int64{800, 1000, 1200} {
			s := got.Scenarios[i]
			// day 0 pays the tax and the supplier due today: 5000 - 2000 - 500
			if len(s.Series) != h+1 || s.MinBalance != 2_500 || s.MinBalanceDate != "2026-09-30" || s.FirstNegativeDate != nil ||
				*s.IncomeDaily != rate || *s.IncomeTotal != int64(h)*rate || s.TaxTotal != tax || s.OutflowTotal != 2_500 {
				t.Fatalf("h=%d, scenario=%+v", h, s)
			}
			for d, point := range s.Series {
				if want := 2_500 + int64(d)*rate; point.Balance != want || point.Date != asOf.AddDate(0, 0, d).Format(time.DateOnly) {
					t.Fatalf("day %d, got %+v want %d", d, point, want)
				}
			}
		}
		for i, kind := range []string{forecast.KindPayable, forecast.KindTax} {
			if got.Events[i].Kind != kind {
				t.Fatalf("events: %+v", got.Events)
			}
		}
	}
}

func TestOverdueDebtsAreSpreadOverTwoWeeksOldestFirst(t *testing.T) {
	asOf := day(2026, 9, 30)
	var payables []forecast.Payable
	for i := 0; i < 5; i++ {
		// ages 50, 40, 30, 20, 10 days; amounts differ so that the order is visible
		payables = append(payables, forecast.Payable{Supplier: "П" + string(rune('1'+i)), Amount: int64(100 * (i + 1)), Due: asOf.AddDate(0, 0, -(50 - 10*i))})
	}
	// a single overdue debt goes to day 1, not to day 0
	one, err := forecast.Run(forecast.Input{AsOf: asOf, Horizon: 30, Balance: 1_000, Payables: payables[:1]})
	if err != nil || len(one.Events) != 1 || one.Events[0].Date != "2026-10-01" || !one.Events[0].Estimated || one.Events[0].Kind != forecast.KindOverdue {
		t.Fatalf("single overdue: %+v %v", one.Events, err)
	}
	got, err := forecast.Run(forecast.Input{AsOf: asOf, Horizon: 30, Balance: 1_000, Payables: payables})
	if err != nil {
		t.Fatal(err)
	}
	// day = 1 + i*14/5: 1, 3, 6, 9, 12; the oldest debt first
	wantDays := []string{"2026-10-01", "2026-10-03", "2026-10-06", "2026-10-09", "2026-10-12"}
	var sum int64
	for i, e := range got.Events {
		if e.Date != wantDays[i] || e.Label != payables[i].Supplier || e.Kind != forecast.KindOverdue {
			t.Fatalf("event %d: %+v", i, e)
		}
		sum += e.Amount
	}
	if sum != 1_500 || got.Scenarios[1].OutflowTotal != 1_500 {
		t.Fatalf("overdue total: %d, scenario %d", sum, got.Scenarios[1].OutflowTotal)
	}
	// no event lies in the past or on the data date
	for _, e := range got.Events {
		if e.Date <= "2026-09-30" {
			t.Fatalf("overdue event not in the future: %+v", e)
		}
	}
}

// Same payments in every scenario, only the receipts differ: low <= expected <= high on each day, and each step of
// the balance equals receipts of the day minus the events of the day.
func TestScenarioOrderAndStepsEqualEvents(t *testing.T) {
	asOf := day(2026, 9, 30)
	for _, receipts := range []int64{-500_000, 0, 3_700_001} {
		r := receipts
		in := forecast.Input{
			AsOf: asOf, Horizon: 90, Balance: 10_000, Receipts: &r,
			Payables: []forecast.Payable{
				{Supplier: "А", Amount: 4_000, Due: asOf.AddDate(0, 0, 3)},
				{Supplier: "Б", Amount: 2_500, Due: asOf.AddDate(0, 0, -9)},
			},
		}
		got, err := forecast.Run(in)
		if err != nil {
			t.Fatal(err)
		}
		low, mid, high := got.Scenarios[0], got.Scenarios[1], got.Scenarios[2]
		perDay := map[string]int64{}
		for _, e := range got.Events {
			perDay[e.Date] += e.Amount
		}
		for d := range mid.Series {
			if low.Series[d].Balance > mid.Series[d].Balance || mid.Series[d].Balance > high.Series[d].Balance {
				t.Fatalf("receipts %d day %d: %d %d %d", receipts, d, low.Series[d].Balance, mid.Series[d].Balance, high.Series[d].Balance)
			}
		}
		for _, s := range got.Scenarios {
			prev := in.Balance
			for d, p := range s.Series {
				income := int64(0)
				if d > 0 {
					income = *s.IncomeDaily
				}
				if p.Balance != prev+income-perDay[p.Date] {
					t.Fatalf("receipts %d %s day %d: step %d, want %d", receipts, s.Key, d, p.Balance-prev, income-perDay[p.Date])
				}
				prev = p.Balance
			}
		}
		if receipts < 0 && (*low.IncomeDaily != 0 || *high.IncomeDaily != 0 || got.ReceiptsWindow == nil || *got.ReceiptsWindow != 0) {
			t.Fatalf("negative window must count as zero: %+v", low)
		}
	}
}

func TestVerdict(t *testing.T) {
	asOf := day(2026, 9, 30)
	receipts := int64(28_000) // daily 800 / 1000 / 1200
	cases := []struct {
		name    string
		balance int64
		pay     int64 // paid on day 5
		kind    string
		date    string
		amount  int64
		text    string
	}{
		{"enough: the minimum is today", 5_000, 2_000, forecast.VerdictEnough, "2026-09-30", 5_000,
			"Денег хватает на весь период. Минимум: 50{nb}{rub} (сегодня)."},
		{"enough: the minimum is after a payment", 3_000, 6_000, forecast.VerdictEnough, "2026-10-05", 1_000,
			"Денег хватает на весь период. Минимум: 10{nb}{rub} (5{nb}октября)."},
		{"gap in the expected scenario too", 1_000, 50_000, forecast.VerdictGap, "2026-10-05", -45_000,
			"Возможен кассовый разрыв с 5{nb}октября, до {minus}450{nb}{rub}."},
		{"gap only in the cautious scenario", 0, 4_500, forecast.VerdictGapCautious, "2026-10-05", -500,
			"В осторожном сценарии возможен кассовый разрыв с 5{nb}октября, до {minus}5{nb}{rub}. В ожидаемом денег хватает."},
	}
	for _, c := range cases {
		in := forecast.Input{AsOf: asOf, Horizon: 30, Balance: c.balance, Receipts: &receipts,
			Payables: []forecast.Payable{{Supplier: "А", Amount: c.pay, Due: asOf.AddDate(0, 0, 5)}}}
		got, err := forecast.Run(in)
		if err != nil || got.Verdict == nil {
			t.Fatalf("%s: %v %+v", c.name, err, got.Verdict)
		}
		text := strings.NewReplacer("{nb}", "\u00a0", "{rub}", "\u20bd", "{minus}", "\u2212").Replace(c.text)
		if v := *got.Verdict; v.Kind != c.kind || v.Date != c.date || v.Amount != c.amount || v.Text != text {
			t.Fatalf("%s: %+v, want %s %s %d %q", c.name, v, c.kind, c.date, c.amount, text)
		}
	}
}

func TestRegularMedianAndInvoiceDeduplication(t *testing.T) {
	asOf := day(2026, 9, 30)
	in := forecast.Input{AsOf: asOf, Horizon: 60, RegularHistory: true}
	for i, d := range []int{8, 11, 9} {
		for _, row := range []struct {
			category, supplier, part string
			day                      int
			amount                   int64
		}{
			{"Аренда", "Поставщик 001", "", d, 10_000},
			{"Зарплата", "", "advance", 25, 4_000},
			{"Зарплата", "", "settlement", 10, 6_000},
		} {
			in.RegularPayments = append(in.RegularPayments, forecast.RegularPayment{
				Category: row.category, Supplier: row.supplier, PayrollPart: row.part,
				Date: day(2026, time.Month(7+i), row.day), Amount: row.amount,
			})
		}
	}
	in.Payables = []forecast.Payable{{Supplier: "Поставщик 001", Due: asOf.AddDate(0, 0, 9), Amount: 10_500}}
	got, err := forecast.Run(in)
	if err != nil {
		t.Fatal(err)
	}
	if len(got.Events) != 6 || got.Events[0].Kind != forecast.KindPayable || got.Events[1].Amount != 6_000 ||
		got.Events[2].Amount != 4_000 || got.Events[3].Date != "2026-11-09" || got.Events[3].Amount != 10_000 {
		t.Fatalf("events: %+v", got.Events)
	}
	in.RegularPayments[1].PayrollPart = ""
	got, err = forecast.Run(in)
	if err != nil {
		t.Fatal(err)
	}
	if len(got.Events) != 4 || got.Events[1].Label != "Зарплата" || got.Events[1].Amount != 10_000 {
		t.Fatalf("combined payroll: %+v", got.Events)
	}
}

// Without overdue debts, receipts and regular payments the series is the known payments of the «Платежи на 30 дней» chart
// (reports.CollectKnownPayments, an independent day-by-day collector): the same balance on every day.
func TestKnownPaymentsMatchTheChartCollector(t *testing.T) {
	asOf := day(2026, 10, 1)
	d1, d2 := reports.NewDate(asOf.AddDate(0, 0, 1)), reports.NewDate(asOf.AddDate(0, 0, 2))
	anchor := reports.NewDate(asOf)
	balance := int64(1000)
	tax := int64(600)
	pay := reports.PayablesReport{AsOf: &anchor, Items: []reports.PayableItem{{DueDate: &d1, AmountKopecks: 700}}}
	dl := reports.DeadlinesReport{AsOf: &anchor, Items: []reports.DeadlineItem{{DueDate: d2, AmountKopecks: &tax}}}
	ref := reports.CollectKnownPayments(asOf, pay, dl)
	in := forecast.Input{AsOf: asOf, Balance: balance, Horizon: 30,
		Payables: []forecast.Payable{{Due: d1.Time(), Amount: 700}}, Deadlines: []forecast.Deadline{{Due: d2.Time(), Amount: &tax}}}
	got, err := forecast.Run(in)
	if err != nil {
		t.Fatal(err)
	}
	s := got.Scenarios[1]
	var min int64
	first := ""
	for d, item := range s.Series {
		balance -= ref.Outflows[d]
		if item.Balance != balance {
			t.Fatalf("day %d: %d != %d", d, item.Balance, balance)
		}
		if d == 0 || balance < min {
			min = balance
		}
		if balance < 0 && first == "" {
			first = item.Date
		}
	}
	if s.MinBalance != min || s.FirstNegativeDate == nil || *s.FirstNegativeDate != first || first != "2026-10-03" {
		t.Fatalf("%+v: min %d first %q", s, min, first)
	}
}

func TestSameDayEventsSortByKindAmountAndName(t *testing.T) {
	d := day(2026, 9, 29)
	p := forecast.Input{AsOf: d, Horizon: 30, Payables: []forecast.Payable{
		{Supplier: "Б", Amount: 100, Due: d}, {Supplier: "А", Amount: 100, Due: d},
		{Supplier: "В", Amount: 110, Due: d}, {Supplier: "Г", Amount: 10, Due: d.AddDate(0, 0, -1)},
	}}
	got, err := forecast.Run(p)
	if err != nil {
		t.Fatal(err)
	}
	for i, want := range []string{"В", "А", "Б", "Г"} {
		if got.Events[i].Label != want {
			t.Fatalf("order: %+v", got.Events)
		}
	}
}

func TestForecastEmptyInputAndBadArguments(t *testing.T) {
	r, err := forecast.Run(forecast.Input{Horizon: 30})
	if err != nil || len(r.Scenarios) != 0 || len(r.Events) != 0 || r.Verdict != nil {
		t.Fatalf("empty input: %+v, %v", r, err)
	}
	if _, err := forecast.Run(forecast.Input{AsOf: day(2026, 9, 1), Horizon: 45}); err != forecast.ErrHorizon {
		t.Fatalf("horizon: %v", err)
	}
	if _, err := forecast.Run(forecast.Input{AsOf: day(2026, 9, 1), Horizon: 30, Multipliers: forecast.Multipliers{1200, 1000, 800}}); err != forecast.ErrMultipliers {
		t.Fatalf("multipliers: %v", err)
	}
}

func TestBoundariesOfHorizonAndZero(t *testing.T) {
	asOf := day(2026, 9, 30)
	receipts := int64(0)
	in := forecast.Input{AsOf: asOf, Horizon: 30, Balance: 100, Receipts: &receipts, Payables: []forecast.Payable{
		{Supplier: "Последний день", Amount: 40, Due: asOf.AddDate(0, 0, 30)},
		{Supplier: "За горизонтом", Amount: 1_000, Due: asOf.AddDate(0, 0, 31)},
		{Supplier: "Ровно в ноль", Amount: 60, Due: asOf.AddDate(0, 0, 10)},
	}}
	got, err := forecast.Run(in)
	if err != nil || len(got.Events) != 2 || got.Events[1].Label != "Последний день" {
		t.Fatalf("events: %+v %v", got.Events, err)
	}
	s := got.Scenarios[1]
	// 100 -60 = 40 on day 10, 0 on day 30: zero is not a gap
	if s.MinBalance != 0 || s.MinBalanceDate != "2026-10-30" || s.FirstNegativeDate != nil || got.Verdict.Kind != forecast.VerdictEnough {
		t.Fatalf("zero is not a gap: %+v verdict %+v", s, got.Verdict)
	}
	// a flat series: the minimum is on the first day
	flat, _ := forecast.Run(forecast.Input{AsOf: asOf, Horizon: 30, Balance: 500, Receipts: &receipts})
	if flat.Scenarios[0].MinBalanceDate != "2026-09-30" || flat.Scenarios[0].MinBalance != 500 {
		t.Fatalf("flat: %+v", flat.Scenarios[0])
	}
}

func TestRegularPaymentsNeedThreeMonthsAndStayInTheFuture(t *testing.T) {
	asOf := day(2026, 9, 20)
	in := forecast.Input{AsOf: asOf, Horizon: 30, RegularHistory: true}
	add := func(cat, supplier string, m time.Month, d int, amount int64) {
		in.RegularPayments = append(in.RegularPayments, forecast.RegularPayment{Category: cat, Supplier: supplier, Date: day(2026, m, d), Amount: amount})
	}
	// asOf is not the last day of September: the window is June, July, August
	for _, m := range []time.Month{6, 7, 8} {
		add("Связь и ПО", "", m, 20, 3_000) // the day of the data date: the payment of today is already in the balance
		add("Аренда", "Поставщик 001", m, 5, 9_000)
	}
	add("Коммунальные услуги", "", 7, 12, 2_000) // two months only: not regular
	add("Коммунальные услуги", "", 8, 12, 2_000)
	got, err := forecast.Run(in)
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range got.Events {
		if e.Date <= "2026-09-20" || e.Kind != forecast.KindRegular || !e.Estimated || e.Label == "Коммунальные услуги" {
			t.Fatalf("unexpected event: %+v", e)
		}
	}
	// rent on October 5 and the communication on October 20; the one of September 20 is today and is skipped
	if len(got.Events) != 2 || got.Events[0].Date != "2026-10-05" || got.Events[0].Amount != 9_000 || got.Events[1].Date != "2026-10-20" || got.Events[1].Amount != 3_000 {
		t.Fatalf("events: %+v", got.Events)
	}
}

func TestInvoiceMatchingToleranceIsFivePercent(t *testing.T) {
	asOf := day(2026, 9, 30)
	for _, c := range []struct {
		amount int64
		merged bool
	}{{10_500, true}, {9_500, true}, {10_501, false}, {9_499, false}} {
		in := forecast.Input{AsOf: asOf, Horizon: 30, RegularHistory: true,
			Payables: []forecast.Payable{{Supplier: "Поставщик 001", Amount: c.amount, Due: day(2026, 10, 9)}}}
		for _, m := range []time.Month{7, 8, 9} {
			in.RegularPayments = append(in.RegularPayments, forecast.RegularPayment{Category: "Аренда", Supplier: "Поставщик 001", Date: day(2026, m, 9), Amount: 10_000})
		}
		got, err := forecast.Run(in)
		if err != nil {
			t.Fatal(err)
		}
		wantEvents := 2
		if c.merged {
			wantEvents = 1
		}
		if len(got.Events) != wantEvents {
			t.Fatalf("amount %d: %+v", c.amount, got.Events)
		}
	}
}

func TestMultipliersMustStayInRange(t *testing.T) {
	for _, m := range []forecast.Multipliers{{99, 1000, 1200}, {800, 1000, 3001}, {800, 700, 1200}, {800, 1300, 1200}} {
		if _, err := forecast.Run(forecast.Input{AsOf: day(2026, 9, 1), Horizon: 30, Multipliers: m}); err != forecast.ErrMultipliers {
			t.Fatalf("%v accepted", m)
		}
	}
	if _, err := forecast.Run(forecast.Input{AsOf: day(2026, 9, 1), Horizon: 30, Multipliers: forecast.Multipliers{100, 100, 3000}}); err != nil {
		t.Fatal(err)
	}
}

// Срок оплаты, принятый по умолчанию (в договоре его нет), делает дату оценочной; срок из данных остаётся известным.
func TestAssumedTermPayablesAreEstimates(t *testing.T) {
	asOf := day(2026, 9, 30)
	got, err := forecast.Run(forecast.Input{AsOf: asOf, Horizon: 30, Balance: 1_000, Payables: []forecast.Payable{
		{Supplier: "Из договора", Amount: 100, Due: asOf.AddDate(0, 0, 3)},
		{Supplier: "По умолчанию", Amount: 100, Due: asOf.AddDate(0, 0, 4), TermAssumed: true},
	}})
	if err != nil || len(got.Events) != 2 {
		t.Fatalf("%v %+v", err, got.Events)
	}
	if got.Events[0].Label != "Из договора" || got.Events[0].Estimated || got.Events[1].Label != "По умолчанию" || !got.Events[1].Estimated {
		t.Fatalf("events: %+v", got.Events)
	}
}

// Тот же вход даёт тот же результат, в каком бы порядке ни пришли долги, сроки и платежи; событий в прошлом нет.
func TestResultDoesNotDependOnInputOrder(t *testing.T) {
	asOf := day(2026, 9, 30)
	receipts := int64(28_000_000)
	tax := int64(3_000)
	build := func(reverse bool) forecast.Input {
		in := forecast.Input{AsOf: asOf, Horizon: 60, Balance: 90_000, Receipts: &receipts, RegularHistory: true}
		in.Payables = []forecast.Payable{
			{Supplier: "А", Amount: 4_000, Due: asOf.AddDate(0, 0, -20)},
			{Supplier: "Б", Amount: 4_000, Due: asOf.AddDate(0, 0, -20)},
			{Supplier: "В", Amount: 7_000, Due: asOf.AddDate(0, 0, -3)},
			{Supplier: "Г", Amount: 1_500, Due: asOf.AddDate(0, 0, 12)},
			{Supplier: "Д", Amount: 1_500, Due: asOf.AddDate(0, 0, 12)},
		}
		in.Deadlines = []forecast.Deadline{{Due: asOf.AddDate(0, 0, 5), Label: "Налог", Amount: &tax}, {Due: asOf.AddDate(0, 0, 5), Label: "Взносы", Amount: &tax}}
		for _, m := range []time.Month{7, 8, 9} {
			in.RegularPayments = append(in.RegularPayments,
				forecast.RegularPayment{Category: "Аренда", Supplier: "Е", Date: day(2026, m, 7), Amount: 9_000},
				forecast.RegularPayment{Category: "Связь и ПО", Date: day(2026, m, 15), Amount: 2_000},
				forecast.RegularPayment{Category: "Зарплата", Date: day(2026, m, 10), Amount: 20_000})
		}
		if reverse {
			slices.Reverse(in.Payables)
			slices.Reverse(in.Deadlines)
			slices.Reverse(in.RegularPayments)
		}
		return in
	}
	a, err := forecast.Run(build(false))
	if err != nil {
		t.Fatal(err)
	}
	b, err := forecast.Run(build(true))
	if err != nil {
		t.Fatal(err)
	}
	ja, _ := json.Marshal(a)
	jb, _ := json.Marshal(b)
	if string(ja) != string(jb) {
		t.Fatalf("порядок входа меняет результат:\n%s\n%s", ja, jb)
	}
	again, _ := forecast.Run(build(false))
	if ja2, _ := json.Marshal(again); string(ja2) != string(ja) {
		t.Fatal("повторный расчёт даёт другой результат")
	}
	if len(a.Events) < 10 {
		t.Fatalf("мало событий для проверки: %d", len(a.Events))
	}
	for _, e := range a.Events {
		if e.Date < "2026-09-30" {
			t.Fatalf("событие в прошлом: %+v", e)
		}
	}
}

// Слова плашки на экране «Деньги на счёте»: заголовок, подробность, причина и день минимума считает сервер. Ожидаемые числа посчитаны
// вручную: осторожный сценарий берёт 800 ₽ в день, например 231 594 + 800 − 3 560 000 = −3 327 606 ₽ в первый день после просрочки.
func TestVerdictPlateWords(t *testing.T) {
	asOf := day(2026, 12, 14)
	receipts := int64(2_800_000) // 28 000 ₽ за 28 дней: по 1 000 ₽ в день
	repl := strings.NewReplacer("{nb}", "\u00a0", "{rub}", "\u20bd", "{minus}", "\u2212")
	type pay struct {
		amount int64
		due    time.Time
	}
	cases := []struct {
		name     string
		balance  int64
		pays     []pay
		kind     string
		minDate  string
		headline string
		detail   string
		reason   string
	}{
		{"денег хватает, минимум сегодня", 5_000_000, nil, forecast.VerdictEnough, "2026-12-14", "",
			"Денег хватает на весь период. Самый низкий остаток: 50{nb}тыс.{nb}{rub} (сегодня).", ""},
		{"денег хватает, минимум позже", 5_000_000, []pay{{4_000_000, asOf.AddDate(0, 0, 3)}}, forecast.VerdictEnough, "2026-12-17", "",
			"Денег хватает на весь период. Самый низкий остаток: 12{nb}тыс.{nb}{rub} (17{nb}декабря).", ""},
		{"разрыв из-за просрочки: причина названа", 23_159_400, []pay{{356_000_000, asOf.AddDate(0, 0, -20)}}, forecast.VerdictGap, "2026-12-15", "Возможен кассовый разрыв",
			"С 15{nb}декабря денег может не хватать. Самый низкий остаток: {minus}3,33{nb}млн{nb}{rub} (15{nb}декабря).",
			"Причина: просрочено 3,56{nb}млн{nb}{rub} поставщикам, а на счетах 232{nb}тыс.{nb}{rub}."},
		{"разрыв не из-за просрочки: причины нет", 1_000_000, []pay{{5_000_000, asOf.AddDate(0, 0, 5)}}, forecast.VerdictGap, "2026-12-19", "Возможен кассовый разрыв",
			"С 19{nb}декабря денег может не хватать. Самый низкий остаток: {minus}36{nb}тыс.{nb}{rub} (19{nb}декабря).", ""},
		{"минимум позже первого минуса: день минимума отдельно", 5_000_000, []pay{{6_000_000, asOf.AddDate(0, 0, 2)}, {3_000_000, asOf.AddDate(0, 0, 6)}}, forecast.VerdictGap, "2026-12-20", "Возможен кассовый разрыв",
			"С 16{nb}декабря денег может не хватать. Самый низкий остаток: {minus}35{nb}тыс.{nb}{rub} (20{nb}декабря).", ""},
		{"остаток уже отрицательный, просрочки нет: причины нет", -1_000_000, nil, forecast.VerdictGap, "2026-12-14", "Возможен кассовый разрыв",
			"Денег может не хватать уже сейчас. Самый низкий остаток: {minus}10{nb}тыс.{nb}{rub} (14{nb}декабря).", ""},
		{"просрочка ровно равна остатку: причины нет", 5_000_000, []pay{{5_000_000, asOf.AddDate(0, 0, -3)}, {20_000_000, asOf.AddDate(0, 0, 4)}}, forecast.VerdictGap, "2026-12-18", "Возможен кассовый разрыв",
			"С 18{nb}декабря денег может не хватать. Самый низкий остаток: {minus}197{nb}тыс.{nb}{rub} (18{nb}декабря).", ""},
	}
	for _, c := range cases {
		in := forecast.Input{AsOf: asOf, Horizon: 30, Balance: c.balance, Receipts: &receipts}
		for i, p := range c.pays {
			in.Payables = append(in.Payables, forecast.Payable{Supplier: "П" + string(rune('1'+i)), Amount: p.amount, Due: p.due})
		}
		got, err := forecast.Run(in)
		if err != nil || got.Verdict == nil {
			t.Fatalf("%s: %v", c.name, err)
		}
		v := *got.Verdict
		if v.Kind != c.kind || v.MinDate != c.minDate || v.Headline != c.headline || v.Detail != repl.Replace(c.detail) || v.Reason != repl.Replace(c.reason) {
			t.Errorf("%s:\n  вид %s, день минимума %s\n  заголовок %q\n  подробность %q\n  причина %q\nожидалось:\n  %s %s\n  %q\n  %q\n  %q", c.name, v.Kind, v.MinDate, v.Headline, v.Detail, v.Reason, c.kind, c.minDate, c.headline, repl.Replace(c.detail), repl.Replace(c.reason))
		}
	}
}

// Только в осторожном сценарии: заголовок и приписка про ожидаемый сценарий.
func TestVerdictPlateCautious(t *testing.T) {
	asOf := day(2026, 12, 14)
	receipts := int64(2_800_000)
	got, _ := forecast.Run(forecast.Input{AsOf: asOf, Horizon: 30, Balance: 0, Receipts: &receipts,
		Payables: []forecast.Payable{{Supplier: "А", Amount: 450_000, Due: asOf.AddDate(0, 0, 5)}}})
	v := *got.Verdict
	if v.Kind != forecast.VerdictGapCautious || v.Headline != "Только в осторожном сценарии" ||
		!strings.HasSuffix(v.Detail, " В ожидаемом сценарии денег хватает.") || !strings.HasPrefix(v.Detail, "С 19\u00a0декабря денег может не хватать.") || v.Reason != "" {
		t.Fatalf("%+v", v)
	}
}

// «Что учтено» и «Не учтено»: строки о данных клиента появляются только при таких данных за горизонт; строки о способе расчёта
// остаются всегда.
func TestCoverageLinesFollowTheClientsData(t *testing.T) {
	asOf := day(2026, time.December, 14)
	day := func(d int) time.Time { return asOf.AddDate(0, 0, d) }
	amount := int64(500)
	run := func(in forecast.Input) forecast.Result {
		in.AsOf, in.Horizon = asOf, 30
		r, err := forecast.Run(in)
		if err != nil {
			t.Fatal(err)
		}
		return r
	}
	has := func(lines []string, prefix string) bool {
		for _, l := range lines {
			if strings.HasPrefix(l, prefix) {
				return true
			}
		}
		return false
	}
	const method1, method2 = "Закупки сверх известных счетов", "Оплата долгов покупателями"

	empty := run(forecast.Input{})
	if has(empty.Included, "Долги поставщикам") || has(empty.Included, "Налоги и взносы") {
		t.Errorf("без долгов и налогов строки о них есть: %v", empty.Included)
	}
	if has(empty.Excluded, "Налоги и взносы") || has(empty.Excluded, "Долги поставщикам") {
		t.Errorf("без долгов и налогов в «Не учтено» есть строки о них: %v", empty.Excluded)
	}
	if !has(empty.Excluded, method1) || !has(empty.Excluded, method2) {
		t.Errorf("строки о способе расчёта должны быть всегда: %v", empty.Excluded)
	}
	if empty.Included == nil {
		t.Error("список «Что учтено» не должен быть null")
	}

	dated := run(forecast.Input{Payables: []forecast.Payable{{Supplier: "A", Amount: 10, Due: day(5)}}})
	if !has(dated.Included, "Долги поставщикам со сроком оплаты") || strings.Contains(strings.Join(dated.Included, "|"), "оценка") {
		t.Errorf("срок из договора: %v", dated.Included)
	}
	assumed := run(forecast.Input{Payables: []forecast.Payable{{Supplier: "A", Amount: 10, Due: day(5), TermAssumed: true}}})
	if !strings.Contains(strings.Join(assumed.Included, "|"), "помечены «оценка»") {
		t.Errorf("срок по умолчанию: %v", assumed.Included)
	}
	overdue := run(forecast.Input{Payables: []forecast.Payable{{Supplier: "A", Amount: 10, Due: day(-3)}}})
	if !strings.Contains(strings.Join(overdue.Included, "|"), "помечены «оценка»") {
		t.Errorf("просрочка тоже оценка: %v", overdue.Included)
	}
	// срок после горизонта строку не включает
	if far := run(forecast.Input{Payables: []forecast.Payable{{Supplier: "A", Amount: 10, Due: day(31)}}}); has(far.Included, "Долги поставщикам") {
		t.Errorf("долг после горизонта: %v", far.Included)
	}
	// горизонт включает последний день: ровно 30-й день
	if edge := run(forecast.Input{Payables: []forecast.Payable{{Supplier: "A", Amount: 10, Due: day(30)}}}); !has(edge.Included, "Долги поставщикам") {
		t.Errorf("долг в последний день: %v", edge.Included)
	}
	noTerm := run(forecast.Input{Payables: []forecast.Payable{{Supplier: "A", Amount: 10}}})
	if !has(noTerm.Excluded, "Долги поставщикам без срока оплаты") || has(noTerm.Included, "Долги поставщикам") {
		t.Errorf("долг без срока: %v / %v", noTerm.Included, noTerm.Excluded)
	}

	taxKnown := run(forecast.Input{Deadlines: []forecast.Deadline{{Label: "Налог", Amount: &amount, Due: day(0)}}})
	if !has(taxKnown.Included, "Налоги и взносы с известной суммой") || has(taxKnown.Excluded, "Налоги и взносы") {
		t.Errorf("налог с суммой: %v / %v", taxKnown.Included, taxKnown.Excluded)
	}
	taxUnknown := run(forecast.Input{Deadlines: []forecast.Deadline{{Label: "Налог", Due: day(30)}}})
	if !has(taxUnknown.Excluded, "Налоги и взносы без известной суммы") || has(taxUnknown.Included, "Налоги и взносы") {
		t.Errorf("налог без суммы: %v / %v", taxUnknown.Included, taxUnknown.Excluded)
	}
	// срок налога вне окна (прошёл вчера или после горизонта) строк не даёт
	for _, d := range []int{-1, 31} {
		out := run(forecast.Input{Deadlines: []forecast.Deadline{{Label: "Налог", Amount: &amount, Due: day(d)}, {Label: "Отчёт", Due: day(d)}}})
		if has(out.Included, "Налоги") || has(out.Excluded, "Налоги") {
			t.Errorf("налог вне окна (день %d): %v / %v", d, out.Included, out.Excluded)
		}
	}
}

// Разрыв с даты данных называется «уже сейчас», а не «с <сегодняшней даты>»; со следующего дня остаются прежние слова. Относится к
// плашке и к тексту вердикта (его читают «Обзор» и чат).
func TestGapFromTheDataDateReadsAsRightNow(t *testing.T) {
	asOf := day(2026, time.December, 14)
	run := func(balance int64, receipts int64) *forecast.Verdict {
		r, err := forecast.Run(forecast.Input{AsOf: asOf, Horizon: 30, Balance: balance, Receipts: &receipts})
		if err != nil {
			t.Fatal(err)
		}
		return r.Verdict
	}
	// остаток уже отрицательный: разрыв с дня данных
	v := run(-5_000_00, 0)
	if v.Kind != forecast.VerdictGap || v.Date != "2026-12-14" || !strings.HasPrefix(v.Text, "Возможен кассовый разрыв уже сейчас, до ") || strings.Contains(v.Text, "с 14") {
		t.Errorf("отрицательный остаток: %+v", v)
	}
	if !strings.HasPrefix(v.Detail, "Денег может не хватать уже сейчас. Самый низкий остаток: ") {
		t.Errorf("плашка: %q", v.Detail)
	}
	// остаток положительный, минус со следующего дня: прежние слова с датой
	payables := []forecast.Payable{{Supplier: "A", Amount: 10_000_00, Due: asOf.AddDate(0, 0, 1)}}
	r, err := forecast.Run(forecast.Input{AsOf: asOf, Horizon: 30, Balance: 5_000_00, Payables: payables})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(r.Verdict.Text, "Возможен кассовый разрыв с 15\u00a0декабря, до ") || !strings.HasPrefix(r.Verdict.Detail, "С 15\u00a0декабря денег может не хватать.") {
		t.Errorf("со следующего дня: %q / %q", r.Verdict.Text, r.Verdict.Detail)
	}
	// день данных у всех сценариев одинаков (поступления начинаются со следующего дня), поэтому «уже сейчас» бывает только у вердикта gap,
	// а в осторожном сценарии разрыв всегда со следующего дня или позже

}

// Выдуманный торговый клиент: поступления 10 000 в день, закупки у поставщиков в среднем 11 000 в день (по трём полным месяцам, 92 дня),
// остаток 20 000. Без учёта закупок денег «хватает» с запасом, с учётом закупок ожидаемый сценарий уходит в минус. Этот тест падает,
// если закупки из прогноза убрать (тот самый завышенный остаток у торговли).
func tradingInput(goodsPaid *int64) forecast.Input {
	receipts := int64(28 * 10_000)
	return forecast.Input{
		AsOf: day(2026, time.September, 30), Horizon: 30, Balance: 20_000, Receipts: &receipts,
		RegularHistory: true, GoodsPaid: goodsPaid, GoodsDays: 92,
	}
}

func TestTradingClientForecastCountsPurchases(t *testing.T) {
	without, err := forecast.Run(tradingInput(nil))
	if err != nil {
		t.Fatal(err)
	}
	if without.Verdict.Kind != forecast.VerdictEnough || without.Purchases != nil {
		t.Fatalf("без закупок денег хватает: %+v %+v", without.Verdict, without.Purchases)
	}
	paid := int64(92 * 11_000)
	got, err := forecast.Run(tradingInput(&paid))
	if err != nil {
		t.Fatal(err)
	}
	if got.Verdict.Kind != forecast.VerdictGap {
		t.Fatalf("с закупками ожидаемый сценарий уходит в минус: %+v", got.Verdict)
	}
	if got.Purchases == nil || *got.Purchases != (forecast.Purchases{Expected: 330_000, Known: 0, Added: 330_000}) {
		t.Fatalf("закупки: %+v", got.Purchases)
	}
	for i, rate := range []int64{8_000, 10_000, 12_000} {
		s := got.Scenarios[i]
		if s.PurchasesTotal != 330_000 || s.OutflowTotal != 330_000 {
			t.Fatalf("сценарий %d: закупки %d, платежи %d", i, s.PurchasesTotal, s.OutflowTotal)
		}
		// 30 дней: 20 000 + 30 × поступления − 330 000
		if want := 20_000 + 30*rate - 330_000; s.Series[30].Balance != want {
			t.Errorf("сценарий %d: остаток на 30-й день %d, ожидалось %d", i, s.Series[30].Balance, want)
		}
	}
	if got.Scenarios[1].FirstNegativeDate == nil || *got.Scenarios[1].FirstNegativeDate != "2026-10-21" {
		t.Errorf("первый минус ожидаемого сценария: %v", got.Scenarios[1].FirstNegativeDate)
	}
	if !slices.Contains(got.Included, "Закупки товара у поставщиков по среднему за три полных месяца, за вычетом уже известных долгов поставщикам") {
		t.Errorf("в «Как посчитано» нет строки о закупках: %v", got.Included)
	}
	if slices.Contains(got.Excluded, "Закупки сверх известных счетов, разовые расходы и сезонность") {
		t.Errorf("«Не учтено» всё ещё говорит, что закупки не учтены: %v", got.Excluded)
	}
	if !slices.Contains(got.Excluded, "Разовые расходы и сезонность") {
		t.Errorf("в «Не учтено» нет строки о разовых расходах: %v", got.Excluded)
	}
}

// Известные долги поставщикам товара не считаются дважды: они вычитаются из ожидаемых закупок. Долг не поставщику товара, долг без срока и
// долг после горизонта в вычитание не входят; просроченный долг поставщику товара входит.
func TestKnownGoodsDebtsAreNotCountedTwice(t *testing.T) {
	paid := int64(92 * 11_000)
	in := tradingInput(&paid)
	asOf := in.AsOf
	in.Payables = []forecast.Payable{
		{Supplier: "Товар 1", Amount: 100_000, Due: asOf.AddDate(0, 0, 5), Goods: true},
		{Supplier: "Товар 2", Amount: 50_000, Due: asOf.AddDate(0, 0, -3), Goods: true},
		{Supplier: "Услуги", Amount: 70_000, Due: asOf.AddDate(0, 0, 7)},
		{Supplier: "Товар 3", Amount: 999_999, Due: asOf.AddDate(0, 0, 31), Goods: true},
		{Supplier: "Товар 4", Amount: 888_888, Goods: true},
	}
	got, err := forecast.Run(in)
	if err != nil {
		t.Fatal(err)
	}
	if *got.Purchases != (forecast.Purchases{Expected: 330_000, Known: 150_000, Added: 180_000}) {
		t.Fatalf("закупки: %+v", got.Purchases)
	}
	// платежи: три известных долга (100 000 + 50 000 + 70 000) и добавленные закупки 180 000
	if s := got.Scenarios[1]; s.OutflowTotal != 400_000 || s.PurchasesTotal != 180_000 {
		t.Fatalf("платежи %d, закупки %d", s.OutflowTotal, s.PurchasesTotal)
	}
	// известные долги больше ожидаемого: закупки не уходят в минус и не добавляют поступлений
	in.Payables = []forecast.Payable{{Supplier: "Товар 1", Amount: 500_000, Due: asOf.AddDate(0, 0, 5), Goods: true}}
	got, err = forecast.Run(in)
	if err != nil {
		t.Fatal(err)
	}
	if *got.Purchases != (forecast.Purchases{Expected: 330_000, Known: 500_000, Added: 0}) || got.Scenarios[1].PurchasesTotal != 0 || got.Scenarios[1].OutflowTotal != 500_000 {
		t.Fatalf("долги больше ожидаемого: %+v %+v", got.Purchases, got.Scenarios[1])
	}
	// долг ровно в последний день горизонта входит, на следующий день не входит
	in.Payables = []forecast.Payable{{Supplier: "Товар 1", Amount: 10_000, Due: asOf.AddDate(0, 0, 30), Goods: true}}
	if got, _ = forecast.Run(in); got.Purchases.Known != 10_000 {
		t.Errorf("долг в последний день горизонта: %+v", got.Purchases)
	}
	in.Payables = []forecast.Payable{{Supplier: "Товар 1", Amount: 10_000, Due: asOf.AddDate(0, 0, 31), Goods: true}}
	if got, _ = forecast.Run(in); got.Purchases.Known != 0 {
		t.Errorf("долг после горизонта: %+v", got.Purchases)
	}
}

// Закупки идут равномерно по дням, остаток от деления уходит на последний день, итог точный; сумма от горизонта зависит пропорционально.
func TestPurchasesAreEvenByDaysWithExactTotal(t *testing.T) {
	paid := int64(92 * 11_000)
	for _, h := range []int{30, 60, 90} {
		in := tradingInput(&paid)
		in.Horizon = h
		got, err := forecast.Run(in)
		if err != nil {
			t.Fatal(err)
		}
		if want := paid * int64(h) / 92; got.Purchases.Expected != want || got.Purchases.Added != want {
			t.Fatalf("h=%d: %+v, ожидалось %d", h, got.Purchases, want)
		}
		s := got.Scenarios[1]
		if s.PurchasesTotal != got.Purchases.Added {
			t.Fatalf("h=%d: сумма по дням %d, нужно %d", h, s.PurchasesTotal, got.Purchases.Added)
		}
		daily := got.Purchases.Added / int64(h)
		rest := got.Purchases.Added % int64(h)
		for d := 1; d <= h; d++ {
			step := s.Series[d-1].Balance - s.Series[d].Balance + *s.IncomeDaily
			want := daily
			if d == h {
				want += rest
			}
			if step != want {
				t.Fatalf("h=%d день %d: закупки %d, ожидалось %d", h, d, step, want)
			}
		}
	}
	// остаток от деления: 100 на 30 дней = по 3, последний день 13
	small := int64(307) // 307 × 30 / 92 = 100 (остаток от деления на 30 дней: 10)
	in := tradingInput(&small)
	got, _ := forecast.Run(in)
	if got.Purchases.Added != 100 || got.Scenarios[1].Series[1].Balance != 20_000+10_000-3 || got.Scenarios[1].Series[30].Balance-got.Scenarios[1].Series[29].Balance != 10_000-13 {
		t.Fatalf("остаток от деления: %+v %+v", got.Purchases, got.Scenarios[1].Series[28:])
	}
}

// Нет основы для закупок (нет истории, нет оплат поставщикам, нет окна): прогноз прежний, строк о закупках нет.
func TestNoPurchasesWithoutABasis(t *testing.T) {
	base, _ := forecast.Run(tradingInput(nil))
	zero, negative, paid := int64(0), int64(-5), int64(92*11_000)
	cases := map[string]forecast.Input{}
	for name, mod := range map[string]func(*forecast.Input){
		"нет оплат":    func(in *forecast.Input) { in.GoodsPaid = &zero },
		"отрицательно": func(in *forecast.Input) { in.GoodsPaid = &negative },
		"нет истории":  func(in *forecast.Input) { in.GoodsPaid, in.RegularHistory = &paid, false },
		"нет окна":     func(in *forecast.Input) { in.GoodsPaid, in.GoodsDays = &paid, 0 },
	} {
		in := tradingInput(nil)
		mod(&in)
		cases[name] = in
	}
	for name, in := range cases {
		got, err := forecast.Run(in)
		if err != nil {
			t.Fatal(err)
		}
		if got.Purchases != nil || got.Scenarios[1].PurchasesTotal != 0 || got.Scenarios[1].Series[30].Balance != base.Scenarios[1].Series[30].Balance {
			t.Errorf("%s: закупки не должны учитываться: %+v", name, got.Purchases)
		}
		for _, l := range got.Included {
			if strings.HasPrefix(l, "Закупки товара") {
				t.Errorf("%s: лишняя строка «Что учтено»: %q", name, l)
			}
		}
	}
}

// Проверка прогноза задним числом: «Денег хватает» заменяется словом «ненадёжен», если проверенных месяцев меньше трёх, если медианный
// промах выше 25 % или любой промах выше 50 %. Разрыв не смягчается никогда. Без проверки (nil) прогноз как раньше.
func TestUnreliableForecastReplacesEnough(t *testing.T) {
	nbsp := string(rune(0xA0))
	cases := []struct {
		name   string
		misses []int64
		reason string
		detail string
	}{
		{"два месяца", []int64{100, -100}, "истории мало: прошлых месяцев для проверки 2 из 3", "Истории мало: прошлых месяцев для проверки 2 из 3."},
		{"нет месяцев", nil, "истории мало: прошлых месяцев для проверки 0 из 3", "Истории мало: прошлых месяцев для проверки 0 из 3."},
		{"медиана выше предела", []int64{2_650, -2_650, 100, 2_700}, "по прошлым месяцам он расходился с фактом в среднем на 27" + nbsp + "%", "По прошлым месяцам он расходился с фактом в среднем на 27" + nbsp + "%."},
		{"один сильный промах", []int64{100, 200, -5_100}, "в одном из прошлых месяцев он расходился с фактом на 51" + nbsp + "%", "В одном из прошлых месяцев он расходился с фактом на 51" + nbsp + "%."},
	}
	for _, c := range cases {
		in := tradingInput(nil)
		bt := forecast.NewBacktest(c.misses)
		in.Backtest = &bt
		got, err := forecast.Run(in)
		if err != nil {
			t.Fatal(err)
		}
		v := got.Verdict
		if v.Kind != forecast.VerdictUnreliable || v.Text != "Прогноз ненадёжен: "+c.reason+"." || v.Headline != "Прогноз ненадёжен" || v.Detail != c.detail {
			t.Errorf("%s: %+v", c.name, v)
		}
		if strings.Contains(v.Text, "Денег хватает") || v.Reason != "" {
			t.Errorf("%s: слова «Денег хватает» остались: %+v", c.name, v)
		}
	}
}

func TestReliableBoundariesAndWhatStaysUntouched(t *testing.T) {
	ok := func(misses []int64) forecast.Verdict {
		in := tradingInput(nil)
		bt := forecast.NewBacktest(misses)
		in.Backtest = &bt
		got, err := forecast.Run(in)
		if err != nil {
			t.Fatal(err)
		}
		return *got.Verdict
	}
	// ровно на пределах: три месяца, медиана 25 %, наибольший 50 % — прогноз надёжен
	if v := ok([]int64{2_500, -2_500, 2_500}); v.Kind != forecast.VerdictEnough {
		t.Errorf("на пределе медианы: %+v", v)
	}
	if v := ok([]int64{100, 100, -5_000}); v.Kind != forecast.VerdictEnough {
		t.Errorf("на пределе наибольшего промаха: %+v", v)
	}
	// на копейку выше предела — уже нет
	if v := ok([]int64{2_501, 2_501, 2_501}); v.Kind != forecast.VerdictUnreliable {
		t.Errorf("выше предела медианы: %+v", v)
	}
	if v := ok([]int64{100, 100, 5_001}); v.Kind != forecast.VerdictUnreliable {
		t.Errorf("выше предела наибольшего: %+v", v)
	}
	// знак промаха не важен
	if a, b := ok([]int64{3_000, 3_000, 3_000}), ok([]int64{-3_000, -3_000, -3_000}); a.Kind != b.Kind || a.Text != b.Text {
		t.Errorf("знак промаха: %+v %+v", a, b)
	}
	// без проверки (nil) слова прежние
	if got, _ := forecast.Run(tradingInput(nil)); got.Verdict.Kind != forecast.VerdictEnough || strings.Contains(got.Verdict.Text, "ненадёжен") {
		t.Errorf("без проверки: %+v", got.Verdict)
	}
	// разрыв не смягчается: ненадёжный прогноз с разрывом остаётся разрывом
	paid := int64(92 * 11_000)
	in := tradingInput(&paid)
	bt := forecast.NewBacktest(nil)
	in.Backtest = &bt
	if got, _ := forecast.Run(in); got.Verdict.Kind != forecast.VerdictGap || !strings.Contains(got.Verdict.Text, "кассовый разрыв") {
		t.Errorf("разрыв при ненадёжной проверке: %+v", got.Verdict)
	}
}

func TestBacktestMedianAndMax(t *testing.T) {
	b := forecast.NewBacktest([]int64{-300, 100, 500, -200})
	if b.Months != 4 || b.MedianAbsBps != 250 || b.MaxAbsBps != 500 { // модули 100, 200, 300, 500: медиана (200+300)/2
		t.Errorf("%+v", b)
	}
	if b := forecast.NewBacktest([]int64{900, -100, 400}); b.MedianAbsBps != 400 || b.MaxAbsBps != 900 {
		t.Errorf("%+v", b)
	}
	if b := forecast.NewBacktest(nil); b != (forecast.Backtest{}) {
		t.Errorf("пусто: %+v", b)
	}
}

// Слова «Как посчитано» о поступлениях: три полных месяца, 28 дней или «нет данных» (флаг трёх месяцев без цифры ничего не говорит).
func TestReceiptsWordsFollowTheirBasis(t *testing.T) {
	asOf := day(2026, 9, 30)
	r := int64(28_000)
	for name, c := range map[string]struct {
		in       forecast.Input
		included string
		excluded string
	}{
		"три месяца": {forecast.Input{Receipts: &r, ReceiptsThreeMonths: true}, "Поступления на расчётные счета по среднему за три полных месяца (в пересчёте на 28 дней)", ""},
		"28 дней":    {forecast.Input{Receipts: &r}, "Поступления на расчётные счета по среднему за последние 28 дней", ""},
		"нет данных": {forecast.Input{ReceiptsThreeMonths: true}, "", "Поступления: нет полных данных о движении по счетам за последние 28 дней"},
	} {
		c.in.AsOf, c.in.Horizon, c.in.Balance = asOf, 30, 1_000
		got, err := forecast.Run(c.in)
		if err != nil {
			t.Fatal(err)
		}
		if c.included != "" && !slices.Contains(got.Included, c.included) {
			t.Errorf("%s: в учтённом нет %q: %q", name, c.included, got.Included)
		}
		if c.excluded != "" && !slices.Contains(got.Excluded, c.excluded) {
			t.Errorf("%s: в неучтённом нет %q: %q", name, c.excluded, got.Excluded)
		}
		for _, w := range got.Included {
			if strings.HasPrefix(w, "Поступления") && w != c.included {
				t.Errorf("%s: лишнее слово %q", name, w)
			}
		}
	}
}

func allPaymentsInput(paid int64) forecast.Input {
	in := tradingInput(nil)
	in.PaymentsPaid, in.PaymentsDays = &paid, 92
	return in
}

// Платежи по всем списаниям: за 92 дня оплачено 92 × 20 000, на 30 дней 600 000; уже стоящие на датах платежи вычитаются из этой суммы, а не
// прибавляются, остаток делится по дням ровно. Закупки отдельно не добавляются.
func TestAllPaymentsAreTheAverageMinusWhatStandsOnDates(t *testing.T) {
	asOf := day(2026, time.September, 30)
	tax := int64(50_000)
	in := allPaymentsInput(92 * 20_000)
	in.GoodsPaid = ptr(int64(92 * 11_000))
	in.Payables = []forecast.Payable{{Supplier: "Поставщик", Amount: 100_000, Due: asOf.AddDate(0, 0, 5), Goods: true}}
	in.Deadlines = []forecast.Deadline{{Due: asOf.AddDate(0, 0, 9), Label: "Налог", Amount: &tax}}
	got, err := forecast.Run(in)
	if err != nil {
		t.Fatal(err)
	}
	// ожидаемое 600 000, стоит на датах 150 000, остаётся 450 000
	if got.OtherPayments == nil || *got.OtherPayments != (forecast.OtherPayments{Expected: 600_000, Scheduled: 150_000, Added: 450_000}) {
		t.Fatalf("прочие платежи: %+v", got.OtherPayments)
	}
	if got.Purchases != nil {
		t.Fatalf("закупки отдельно не считаются: %+v", got.Purchases)
	}
	for i, s := range got.Scenarios {
		if s.OtherTotal != 450_000 || s.PurchasesTotal != 0 || s.OutflowTotal != 600_000 || s.TaxTotal != 50_000 {
			t.Fatalf("сценарий %d: прочие %d, закупки %d, платежи %d, налоги %d", i, s.OtherTotal, s.PurchasesTotal, s.OutflowTotal, s.TaxTotal)
		}
	}
	// 20 000 + 30 × 10 000 (ожидаемый сценарий) − 600 000
	if s := got.Scenarios[1]; s.Series[30].Balance != 20_000+30*10_000-600_000 {
		t.Fatalf("остаток на 30-й день %d", s.Series[30].Balance)
	}
	if !slices.Contains(got.Included, "Прочие платежи со счетов (материалы, реклама, транспорт, налоги, выплаты собственнику и другое) по среднему за три полных месяца, за вычетом платежей, уже стоящих на своих датах") {
		t.Fatalf("в учтённом нет прочих платежей: %q", got.Included)
	}
	if slices.Contains(got.Included, "Закупки товара у поставщиков по среднему за три полных месяца, за вычетом уже известных долгов поставщикам") {
		t.Fatalf("в учтённом остались закупки отдельно: %q", got.Included)
	}
}

// Платежи на датах больше среднего: прочих платежей нет (не отрицательные), даты остаются.
func TestScheduledPaymentsAboveTheAverageLeaveNothingExtra(t *testing.T) {
	asOf := day(2026, time.September, 30)
	in := allPaymentsInput(92 * 1_000) // на 30 дней 30 000
	in.Payables = []forecast.Payable{{Supplier: "Поставщик", Amount: 100_000, Due: asOf.AddDate(0, 0, 5)}}
	got, err := forecast.Run(in)
	if err != nil {
		t.Fatal(err)
	}
	if got.OtherPayments == nil || got.OtherPayments.Added != 0 || got.OtherPayments.Scheduled != 100_000 || got.Scenarios[1].OtherTotal != 0 || got.Scenarios[1].OutflowTotal != 100_000 {
		t.Fatalf("%+v %d", got.OtherPayments, got.Scenarios[1].OutflowTotal)
	}
}

// Без трёх месяцев данных, без платежей по счетам или с нулевой суммой платежи считаются прежним способом (регулярные категории и закупки).
func TestAllPaymentsNeedACompleteBasis(t *testing.T) {
	zero := int64(0)
	for name, mutate := range map[string]func(*forecast.Input){
		"нет истории":   func(in *forecast.Input) { in.RegularHistory = false },
		"нет суммы":     func(in *forecast.Input) { in.PaymentsPaid = nil },
		"нет дней":      func(in *forecast.Input) { in.PaymentsDays = 0 },
		"нулевая сумма": func(in *forecast.Input) { in.PaymentsPaid = &zero },
	} {
		in := allPaymentsInput(92 * 20_000)
		in.GoodsPaid = ptr(int64(92 * 11_000))
		mutate(&in)
		got, err := forecast.Run(in)
		if err != nil {
			t.Fatal(err)
		}
		if got.OtherPayments != nil || got.Scenarios[1].OtherTotal != 0 {
			t.Errorf("%s: прочие платежи %+v", name, got.OtherPayments)
		}
	}
}

// Делится по дням ровно: остаток от деления на последний день, сумма точная при любом горизонте.
func TestOtherPaymentsAreEvenByDaysWithExactTotal(t *testing.T) {
	for _, h := range []int{30, 60, 90} {
		in := allPaymentsInput(92*20_000 + 17)
		in.Horizon = h
		got, err := forecast.Run(in)
		if err != nil {
			t.Fatal(err)
		}
		want := (92*20_000 + 17) * int64(h) / 92
		if got.OtherPayments.Added != want || got.Scenarios[1].OtherTotal != want {
			t.Fatalf("h=%d: %d и %d, нужно %d", h, got.OtherPayments.Added, got.Scenarios[1].OtherTotal, want)
		}
	}
}

func ptr[T any](v T) *T { return &v }
