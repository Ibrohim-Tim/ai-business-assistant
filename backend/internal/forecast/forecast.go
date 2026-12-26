// Package forecast projects a daily balance from already collected accounting data.
//
// The package is deterministic and pure: no database, no network, no clock. Every number the user sees comes from Run.
package forecast

import (
	"errors"
	"slices"
	"sort"
	"strconv"
	"time"
	"unicode"
	"unicode/utf8"

	"assistant-backend/internal/format"
)

const (
	// Disclaimer is shown next to every forecast; the code adds it as a separate field, never inside report data.
	Disclaimer = "Это оценка, а не обещание: ассистент может ошибаться, проверьте у финансового специалиста."
	// ReceiptDays is the window of the average daily receipts.
	ReceiptDays = 28
	// RegularMonths is the number of completed months behind a regular payment.
	RegularMonths = 3
	// OverdueSpreadDays is the span over which overdue supplier debts are expected to be paid: not all in one day.
	OverdueSpreadDays = 14
)

// Verdict kinds.
const (
	VerdictEnough      = "enough"       // the lowest scenario never goes below zero
	VerdictGap         = "gap"          // the expected scenario goes below zero (so does the lowest one)
	VerdictGapCautious = "gap_cautious" // only the lowest (cautious) scenario goes below zero
	// VerdictUnreliable replaces VerdictEnough when the back-test says the forecast of this client can not be trusted: too few past months
	// to check it, or it missed the real balance by too much. A gap is never softened this way: a warning stays a warning.
	VerdictUnreliable = "unreliable"
)

// Reliability limits (decision of the owner, 2026-12-26): the forecast is «ненадёжен» when fewer than BacktestMinMonths past months could
// be checked, or the median miss is above BacktestMedianBps, or any single month missed by more than BacktestMaxBps (basis points).
const (
	BacktestMinMonths = 3
	BacktestMedianBps = 2_500
	BacktestMaxBps    = 5_000
)

// Backtest is the summary of the forecasts made at the ends of past months against the real balance 30 days later.
type Backtest struct {
	Months       int   // months that could be checked
	MedianAbsBps int64 // median of the absolute misses
	MaxAbsBps    int64 // the largest absolute miss
}

// NewBacktest summarises the misses (basis points, forecast minus fact over the base; the sign does not matter).
func NewBacktest(misses []int64) Backtest {
	abs := make([]int64, 0, len(misses))
	for _, m := range misses {
		abs = append(abs, max(m, -m))
	}
	slices.Sort(abs)
	b := Backtest{Months: len(abs)}
	if n := len(abs); n > 0 {
		b.MedianAbsBps = (abs[(n-1)/2] + abs[n/2]) / 2
		b.MaxAbsBps = abs[n-1]
	}
	return b
}

// Unreliable returns the reason in words (with the figures of the check) when the forecast can not be trusted.
func (b Backtest) Unreliable() (string, bool) {
	percent := func(v int64) string { return strconv.FormatInt((v+50)/100, 10) + nbsp + "%" }
	switch {
	case b.Months < BacktestMinMonths:
		return "истории мало: прошлых месяцев для проверки " + strconv.Itoa(b.Months) + " из " + strconv.Itoa(BacktestMinMonths), true
	case b.MedianAbsBps > BacktestMedianBps:
		return "по прошлым месяцам он расходился с фактом в среднем на " + percent(b.MedianAbsBps), true
	case b.MaxAbsBps > BacktestMaxBps:
		return "в одном из прошлых месяцев он расходился с фактом на " + percent(b.MaxAbsBps), true
	}
	return "", false
}

var nbsp = string(rune(0xA0))

// capitalize makes the first letter a capital (by letter, not by byte: the text is Russian).
func capitalize(s string) string {
	r, n := utf8.DecodeRuneInString(s)
	return string(unicode.ToUpper(r)) + s[n:]
}

// Event kinds.
const (
	KindOverdue = "overdue"
	KindPayable = "payable"
	KindTax     = "tax"
	KindRegular = "regular"
)

var ErrHorizon = errors.New("forecast: horizon must be 30, 60 or 90")
var ErrMultipliers = errors.New("forecast: multipliers must be ordered within 0.1–3.0")

// Multipliers are stored as thousandths to keep daily arithmetic in kopecks.
type Multipliers [3]int64

func DefaultMultipliers() Multipliers { return Multipliers{800, 1000, 1200} }

func (m Multipliers) Valid() bool {
	return m[0] >= 100 && m[0] <= m[1] && m[1] <= m[2] && m[2] <= 3000
}

func ValidHorizon(days int) bool { return days == 30 || days == 60 || days == 90 }

type Payable struct {
	Supplier string
	Amount   int64
	Due      time.Time
	// TermAssumed — срок оплаты принят по умолчанию (в договоре не указан): дата оценочная, событие помечается оценкой.
	TermAssumed bool
	// Goods — the supplier is a goods supplier (its payments are expenses of the category «Закупка товара»): the debt is a known part
	// of the expected purchases and is not counted twice.
	Goods bool
}

type Deadline struct {
	Label     string
	Amount    *int64
	Due       time.Time
	Estimated bool
}

type RegularPayment struct {
	Category    string
	Supplier    string
	PayrollPart string
	Date        time.Time
	Amount      int64
}

type Input struct {
	AsOf            time.Time
	Balance         int64
	Payables        []Payable
	Deadlines       []Deadline
	RegularPayments []RegularPayment
	RegularHistory  bool
	// Receipts is the account receipts per ReceiptDays days: the total of the last ReceiptDays days, or, when ReceiptsThreeMonths is set, the
	// average of the three completed months scaled to ReceiptDays days; nil when the window is incomplete.
	Receipts *int64
	// ReceiptsThreeMonths says that Receipts comes from the three completed months (the same window as the regular payments); only the words differ.
	ReceiptsThreeMonths bool
	// Backtest is the check of the forecast on the client's past months; nil means «not assessed» (the back-test itself and the tests of the
	// pieces): the verdict then never says «ненадёжен».
	Backtest *Backtest
	// GoodsPaid is what was paid to goods suppliers over the GoodsDays days of the three completed months (the window of the regular
	// payments); nil when there is no three-month history. Purchases are the same in all scenarios, like the other payments.
	GoodsPaid *int64
	GoodsDays int
	// PaymentsPaid is everything paid from the accounts (moves between own accounts excluded) over the PaymentsDays days of the three
	// completed months; nil when some day of the window has no figure. With it the expected payments are the whole average of the window:
	// the payments that already stand on their dates (debts, taxes, regular payments) are taken out of it, the rest is spread by days,
	// and the goods purchases are not added separately (they are part of the average).
	PaymentsPaid *int64
	PaymentsDays int
	Horizon      int
	Multipliers  Multipliers
}

type Point struct {
	Date    string `json:"date"`
	Balance int64  `json:"balance_kopecks"`
}

type Event struct {
	Date      string `json:"date"`
	Kind      string `json:"kind"`
	Label     string `json:"label"`
	Amount    int64  `json:"amount_kopecks"`
	Estimated bool   `json:"estimated"`
	day       int
	order     int
}

type Scenario struct {
	Key               string  `json:"key"`
	Label             string  `json:"label"`
	Multiplier        float64 `json:"multiplier"`
	Series            []Point `json:"series"`
	MinBalance        int64   `json:"min_balance_kopecks"`
	MinBalanceDate    string  `json:"min_balance_date"`
	FirstNegativeDate *string `json:"first_negative_date"`
	IncomeDaily       *int64  `json:"income_daily_kopecks"`
	IncomeTotal       *int64  `json:"income_total"`
	OutflowTotal      int64   `json:"outflow_total"` // Includes TaxTotal and PurchasesTotal.
	TaxTotal          int64   `json:"tax_total"`
	// PurchasesTotal is the expected purchases from goods suppliers over the horizon beyond the known debts, spread evenly by days.
	PurchasesTotal int64 `json:"purchases_total"`
	// OtherTotal is the payments beyond the dated ones, from the average of all account payments, spread evenly by days (zero without PaymentsPaid).
	OtherTotal int64 `json:"other_total"`
}

// Verdict is the one-sentence answer: enough money for the whole period, or a possible gap. Text is the sentence itself: the
// screen, the «Обзор» card and the chat show these very words, so the date and the amount can not differ between them.
type Verdict struct {
	Kind   string `json:"kind"`
	Date   string `json:"date"`
	Amount int64  `json:"amount_kopecks"`
	Text   string `json:"text"`
	// MinDate is the day of the lowest balance of the lowest scenario (Amount is its value); at a gap Date is the first negative day.
	MinDate string `json:"min_date"`
	// Headline and Detail are the words of the plate on the screen «Деньги на счёте» (amounts in millions with two digits): the
	// same date and amount as Text, shown in a plate instead of one sentence. Headline is empty when there is no gap.
	Headline string `json:"headline"`
	Detail   string `json:"detail"`
	// Reason names the cause when it is the overdue supplier debts that exceed the balance; empty otherwise (the cause is computed from
	// the data, not guessed by the screen).
	Reason string `json:"reason"`
}

type Result struct {
	Scenarios []Scenario `json:"scenarios"`
	Verdict   *Verdict   `json:"verdict"`
	// ReceiptsWindow is the 28-day total behind the daily receipts, nil when unknown.
	ReceiptsWindow *int64 `json:"receipts_window_kopecks"`
	// Purchases explains the expected purchases: nil when the client has no goods purchases in the three completed months.
	Purchases *Purchases `json:"purchases"`
	// OtherPayments explains the payments beyond the dated ones when the whole account payments are the basis; nil otherwise.
	OtherPayments *OtherPayments `json:"other_payments"`
	Events        []Event        `json:"events"`
	Included      []string       `json:"included"`
	Excluded      []string       `json:"excluded"`
}

// Purchases is how the expected purchases of the horizon were found: the average over the three completed months for the horizon,
// minus the debts to goods suppliers that already stand as dated payments (so no debt is counted twice).
type Purchases struct {
	Expected int64 `json:"expected_kopecks"` // average daily payments to goods suppliers × horizon days
	Known    int64 `json:"known_kopecks"`    // goods suppliers' debts due within the horizon or overdue (already in the events)
	Added    int64 `json:"added_kopecks"`    // max(0, Expected - Known): spread evenly over the days of the horizon
}

// OtherPayments is how the payments beyond the dated ones were found: the average of all account payments of the three completed months
// for the horizon, minus what already stands as dated events (debts, taxes with an amount, regular payments), so nothing is counted twice.
type OtherPayments struct {
	Expected  int64 `json:"expected_kopecks"`  // average daily payments from the accounts × horizon days
	Scheduled int64 `json:"scheduled_kopecks"` // the dated events of the horizon
	Added     int64 `json:"added_kopecks"`     // max(0, Expected - Scheduled): spread evenly over the days of the horizon
}

// allPayments says that the whole account payments are the basis of the payments of the horizon.
func allPayments(in Input) bool {
	return in.RegularHistory && in.PaymentsPaid != nil && in.PaymentsDays > 0 && *in.PaymentsPaid > 0
}

func otherPayments(in Input, events []Event) *OtherPayments {
	if !allPayments(in) {
		return nil
	}
	o := &OtherPayments{Expected: *in.PaymentsPaid * int64(in.Horizon) / int64(in.PaymentsDays)}
	for _, e := range events {
		o.Scheduled += e.Amount
	}
	o.Added = max(0, o.Expected-o.Scheduled)
	return o
}

// purchases returns the estimate, or nil when there is no basis (no history, no goods payments) or the whole payments are the basis.
func purchases(in Input) *Purchases {
	if !in.RegularHistory || in.GoodsPaid == nil || in.GoodsDays <= 0 || *in.GoodsPaid <= 0 || allPayments(in) {
		return nil
	}
	p := &Purchases{Expected: *in.GoodsPaid * int64(in.Horizon) / int64(in.GoodsDays)}
	for _, d := range in.Payables {
		if d.Goods && !d.Due.IsZero() && days(in.AsOf, d.Due) <= in.Horizon {
			p.Known += d.Amount
		}
	}
	p.Added = max(0, p.Expected-p.Known)
	return p
}

// Run builds the three scenarios. Payments are the same in all of them: scenarios differ only in the receipts multiplier.
func Run(in Input) (Result, error) {
	if !ValidHorizon(in.Horizon) {
		return Result{}, ErrHorizon
	}
	if in.Multipliers == (Multipliers{}) {
		in.Multipliers = DefaultMultipliers()
	}
	if !in.Multipliers.Valid() {
		return Result{}, ErrMultipliers
	}
	if in.AsOf.IsZero() {
		return Result{}, nil
	}
	in.AsOf = date(in.AsOf)
	if in.Receipts != nil && *in.Receipts < 0 {
		// Storno can make a window negative; a negative base would reverse the order of the scenarios.
		zero := int64(0)
		in.Receipts = &zero
	}
	res := Result{
		Events:         []Event{},
		ReceiptsWindow: in.Receipts,
	}
	res.Included, res.Excluded = baseCoverage(in)
	var overdue []Payable
	for _, p := range in.Payables {
		if p.Due.IsZero() {
			continue
		}
		d := days(in.AsOf, p.Due)
		switch {
		case d > in.Horizon:
		case d < 0:
			overdue = append(overdue, p)
		default:
			res.Events = append(res.Events, event(in.AsOf, d, 1, KindPayable, p.Supplier, p.Amount, p.TermAssumed))
		}
	}
	res.addOverdue(in.AsOf, overdue)
	for _, t := range in.Deadlines {
		d := days(in.AsOf, t.Due)
		if t.Amount != nil && d >= 0 && d <= in.Horizon {
			res.Events = append(res.Events, event(in.AsOf, d, 2, KindTax, t.Label, *t.Amount, t.Estimated))
		}
	}
	res.addEstimates(in)
	res.Purchases = purchases(in)
	res.OtherPayments = otherPayments(in, res.Events)
	sort.SliceStable(res.Events, func(i, j int) bool {
		a, b := res.Events[i], res.Events[j]
		if a.day != b.day {
			return a.day < b.day
		}
		if a.order != b.order {
			return a.order < b.order
		}
		if a.Amount != b.Amount {
			return a.Amount > b.Amount
		}
		return a.Label < b.Label
	})
	labels := [3]string{"Осторожный", "Ожидаемый", "Оптимистичный"}
	keys := [3]string{"conservative", "expected", "optimistic"}
	for i, m := range in.Multipliers {
		res.Scenarios = append(res.Scenarios, project(in, res.Events, res.Purchases, res.OtherPayments, keys[i], labels[i], m))
	}
	var overdueTotal int64
	for _, p := range overdue {
		overdueTotal += p.Amount
	}
	res.Verdict = verdict(res.Scenarios, in.AsOf)
	if in.Backtest != nil && res.Verdict.Kind == VerdictEnough {
		if reason, bad := in.Backtest.Unreliable(); bad {
			res.Verdict.Kind = VerdictUnreliable
			res.Verdict.Text = "Прогноз ненадёжен: " + reason + "."
			res.Verdict.Headline = "Прогноз ненадёжен"
			res.Verdict.Detail = capitalize(reason) + "."
		}
	}
	res.Verdict.addPlate(in.AsOf, in.Balance, overdueTotal)
	return res, nil
}

// addOverdue places overdue debts on the next OverdueSpreadDays days, the oldest first, at even steps: the rule is
// «a debt that is already late is paid within two weeks», without piling every invoice on today. Each event keeps the
// full amount, so the sum of events is unchanged; the date is an estimate.
func (r *Result) addOverdue(asOf time.Time, overdue []Payable) {
	sort.SliceStable(overdue, func(i, j int) bool {
		a, b := overdue[i], overdue[j]
		if !a.Due.Equal(b.Due) {
			return a.Due.Before(b.Due)
		}
		if a.Amount != b.Amount {
			return a.Amount > b.Amount
		}
		return a.Supplier < b.Supplier
	})
	for i, p := range overdue {
		day := 1 + i*OverdueSpreadDays/len(overdue)
		r.Events = append(r.Events, event(asOf, day, 0, KindOverdue, p.Supplier, p.Amount, true))
	}
}

func (r *Result) addEstimates(in Input) {
	switch {
	case in.Receipts == nil:
		r.Excluded = append(r.Excluded, "Поступления: нет полных данных о движении по счетам за последние 28 дней")
	case in.ReceiptsThreeMonths:
		r.Included = append(r.Included, "Поступления на расчётные счета по среднему за три полных месяца (в пересчёте на 28 дней)")
	default:
		r.Included = append(r.Included, "Поступления на расчётные счета по среднему за последние 28 дней")
	}
	if !in.RegularHistory {
		r.Excluded = append(r.Excluded, "Зарплата, аренда, коммунальные услуги и связь: нет трёх полных месяцев данных")
		return
	}
	r.Included = append(r.Included, "Зарплата, аренда, коммунальные услуги и связь по среднему за три полных месяца")
	switch {
	case allPayments(in):
		r.Included = append(r.Included, coverOtherPayments)
	case purchases(in) != nil:
		r.Included = append(r.Included, coverPurchases)
	}
	items, salaryCombined := recurring(in)
	if salaryCombined {
		r.Excluded = append(r.Excluded, "Отдельные даты аванса и расчёта по зарплате: подтверждена только общая выплата")
	}
	sort.Slice(items, func(i, j int) bool {
		if items[i].day != items[j].day {
			return items[i].day < items[j].day
		}
		if items[i].amount != items[j].amount {
			return items[i].amount > items[j].amount
		}
		return items[i].label < items[j].label
	})
	used := make([]bool, len(in.Payables))
	for _, item := range items {
		for month := monthStart(in.AsOf); !month.After(in.AsOf.AddDate(0, 0, in.Horizon)); month = month.AddDate(0, 1, 0) {
			last := month.AddDate(0, 1, -1).Day()
			d := days(in.AsOf, month.AddDate(0, 0, min(item.day, last)-1))
			if d > 0 && d <= in.Horizon && !matchesKnown(in, item, month, used) {
				r.Events = append(r.Events, event(in.AsOf, d, 3, KindRegular, item.label, item.amount, true))
			}
		}
	}
}

func project(in Input, events []Event, pur *Purchases, other *OtherPayments, key, label string, multiplier int64) Scenario {
	s := Scenario{Key: key, Label: label, Multiplier: float64(multiplier) / 1000, Series: make([]Point, 0, in.Horizon+1)}
	var daily, receiptTotal int64
	if in.Receipts != nil {
		daily = *in.Receipts * multiplier / (ReceiptDays * 1000)
		s.IncomeDaily, s.IncomeTotal = &daily, &receiptTotal
	}
	balance, next := in.Balance, 0
	for d := 0; d <= in.Horizon; d++ {
		// Day zero starts at the closing balance of the data date.
		if d != 0 {
			balance += daily
			receiptTotal += daily
			if pur != nil && pur.Added > 0 {
				// even by days; the remainder of the division goes to the last day, so the total is exact
				buy := pur.Added / int64(in.Horizon)
				if d == in.Horizon {
					buy += pur.Added % int64(in.Horizon)
				}
				balance -= buy
				s.OutflowTotal += buy
				s.PurchasesTotal += buy
			}
			if other != nil && other.Added > 0 {
				rest := other.Added / int64(in.Horizon)
				if d == in.Horizon {
					rest += other.Added % int64(in.Horizon)
				}
				balance -= rest
				s.OutflowTotal += rest
				s.OtherTotal += rest
			}
		}
		for next < len(events) && events[next].day == d {
			e := events[next]
			balance -= e.Amount
			s.OutflowTotal += e.Amount
			if e.Kind == KindTax {
				s.TaxTotal += e.Amount
			}
			next++
		}
		day := in.AsOf.AddDate(0, 0, d).Format(time.DateOnly)
		s.Series = append(s.Series, Point{Date: day, Balance: balance})
		if d == 0 || balance < s.MinBalance {
			s.MinBalance, s.MinBalanceDate = balance, day
		}
		if balance < 0 && s.FirstNegativeDate == nil {
			s.FirstNegativeDate = &day
		}
	}
	return s
}

// verdict reads the lowest scenario as the lower bound: a gap in the expected scenario is a gap; a gap only in the
// cautious one is reported as such.
func verdict(s []Scenario, asOf time.Time) *Verdict {
	low, expected := s[0], s[1]
	switch {
	case expected.FirstNegativeDate != nil:
		return gapVerdict(asOf, VerdictGap, *low.FirstNegativeDate, low.MinBalanceDate, low.MinBalance)
	case low.FirstNegativeDate != nil:
		return gapVerdict(asOf, VerdictGapCautious, *low.FirstNegativeDate, low.MinBalanceDate, low.MinBalance)
	}
	when := parseDay(low.MinBalanceDate)
	date := format.DayMonth(when)
	if when.Equal(asOf) {
		date = "сегодня"
	}
	return &Verdict{Kind: VerdictEnough, Date: low.MinBalanceDate, MinDate: low.MinBalanceDate, Amount: low.MinBalance,
		Text: "Денег хватает на весь период. Минимум: " + format.Rubles(low.MinBalance) + " (" + date + ")."}
}

// addPlate fills the words of the plate and the day of the lowest balance. The cause is named only for a gap and only when the
// overdue debts alone exceed the money on the accounts.
func (v *Verdict) addPlate(asOf time.Time, balance, overdue int64) {
	if v.Kind == VerdictUnreliable {
		return // the words are set where the verdict was replaced
	}
	lowest := v.MinDate
	when := parseDay(lowest)
	low := format.DayMonth(when)
	if v.Kind == VerdictEnough {
		if when.Equal(asOf) {
			low = "сегодня"
		}
		v.Detail = "Денег хватает на весь период. Самый низкий остаток: " + format.RublesCompact(v.Amount) + " (" + low + ")."
		return
	}
	v.Headline = "Возможен кассовый разрыв"
	if parseDay(v.Date).Equal(asOf) {
		v.Detail = "Денег может не хватать уже сейчас."
	} else {
		v.Detail = "С " + format.DayMonth(parseDay(v.Date)) + " денег может не хватать."
	}
	v.Detail += " Самый низкий остаток: " + format.RublesCompact(v.Amount) + " (" + low + ")."
	if v.Kind == VerdictGapCautious {
		v.Headline = "Только в осторожном сценарии"
		v.Detail += " В ожидаемом сценарии денег хватает."
	}
	if overdue > 0 && overdue > balance {
		v.Reason = "Причина: просрочено " + format.RublesCompact(overdue) + " поставщикам, а на счетах " + format.RublesCompact(balance) + "."
	}
}

// sinceWhen — с какого дня не хватает денег: «с 3 февраля», а когда это день данных, то «уже сейчас» (остаток отрицателен на дату данных,
// ждать нечего; «с <сегодняшняя дата>» читалось бы как будущее).
func sinceWhen(date string, asOf time.Time) string {
	if parseDay(date).Equal(asOf) {
		return "уже сейчас"
	}
	return "с " + format.DayMonth(parseDay(date))
}

func gapVerdict(asOf time.Time, kind, date, minDate string, amount int64) *Verdict {
	text := "Возможен кассовый разрыв " + sinceWhen(date, asOf) + ", до " + format.Rubles(amount) + "."
	if kind == VerdictGapCautious {
		text = "В осторожном сценарии возможен кассовый разрыв " + sinceWhen(date, asOf) + ", до " + format.Rubles(amount) + ". В ожидаемом денег хватает."
	}
	return &Verdict{Kind: kind, Date: date, MinDate: minDate, Amount: amount, Text: text}
}

func parseDay(s string) time.Time {
	t, _ := time.Parse(time.DateOnly, s)
	return t
}

func event(asOf time.Time, d, order int, kind, label string, amount int64, estimated bool) Event {
	return Event{Date: asOf.AddDate(0, 0, d).Format(time.DateOnly), Kind: kind, Label: label, Amount: amount, Estimated: estimated, day: d, order: order}
}

func date(d time.Time) time.Time {
	return time.Date(d.Year(), d.Month(), d.Day(), 0, 0, 0, 0, time.UTC)
}
func monthStart(d time.Time) time.Time {
	return time.Date(d.Year(), d.Month(), 1, 0, 0, 0, 0, time.UTC)
}
func days(from, to time.Time) int { return int(date(to).Sub(from) / (24 * time.Hour)) }

type regular struct {
	supplier, label string
	day             int
	amount          int64
}

// RegularCategories are the expense categories repeated every month; the names are the closed list of the loader.
var RegularCategories = []string{"Зарплата", "Аренда", "Коммунальные услуги", "Связь и ПО"}

// RegularWindow includes the month of asOf only when its final day is present.
func RegularWindow(asOf time.Time) (first, last time.Time) {
	next := monthStart(asOf)
	if date(asOf).Equal(next.AddDate(0, 1, -1)) {
		next = next.AddDate(0, 1, 0)
	}
	return next.AddDate(0, -RegularMonths, 0), next.AddDate(0, 0, -1)
}

func recurring(in Input) ([]regular, bool) {
	start, last := RegularWindow(in.AsOf)
	end := last.AddDate(0, 0, 1)
	groups := map[[3]string][]RegularPayment{}
	var salary []RegularPayment
	for _, p := range in.RegularPayments {
		d := date(p.Date)
		if d.Before(start) || !d.Before(end) {
			continue
		}
		if p.Category == "Зарплата" {
			salary = append(salary, p)
			continue
		}
		key := [3]string{p.Category, p.Supplier, ""}
		groups[key] = append(groups[key], p)
	}
	combined := groupSalary(groups, salary)
	var out []regular
	for k, rows := range groups {
		var total int64
		var due []int
		months := map[time.Time]int64{}
		for _, p := range rows {
			total += p.Amount
			months[monthStart(p.Date)] += p.Amount
			if p.Amount > 0 {
				due = append(due, p.Date.Day())
			}
		}
		if len(due) == 0 || total <= 0 {
			continue
		}
		paidMonths := 0
		for _, m := range months {
			if m > 0 {
				paidMonths++
			}
		}
		if k[0] != "Зарплата" && paidMonths < RegularMonths {
			continue
		}
		slices.Sort(due)
		label := k[0]
		if k[1] != "" {
			label += " · " + k[1]
		}
		switch k[2] {
		case "advance":
			label += " · аванс"
		case "settlement":
			label += " · расчёт"
		}
		out = append(out, regular{supplier: k[1], label: label, day: (due[(len(due)-1)/2] + due[len(due)/2]) / 2, amount: total / RegularMonths})
	}
	return out, combined
}

func groupSalary(groups map[[3]string][]RegularPayment, salary []RegularPayment) bool {
	if len(salary) == 0 {
		return false
	}
	parts := map[string]map[time.Time]int64{"advance": {}, "settlement": {}}
	for _, row := range salary {
		months, known := parts[row.PayrollPart]
		if !known {
			groups[[3]string{"Зарплата", "", ""}] = salary
			return true
		}
		months[monthStart(row.Date)] += row.Amount
	}
	for _, months := range parts {
		if len(months) != RegularMonths {
			groups[[3]string{"Зарплата", "", ""}] = salary
			return true
		}
		for _, amount := range months {
			if amount <= 0 {
				groups[[3]string{"Зарплата", "", ""}] = salary
				return true
			}
		}
	}
	for _, row := range salary {
		key := [3]string{"Зарплата", "", row.PayrollPart}
		groups[key] = append(groups[key], row)
	}
	return false
}

func matchesKnown(in Input, r regular, month time.Time, used []bool) bool {
	if r.supplier == "" {
		return false
	}
	for i, p := range in.Payables {
		if used[i] || p.Supplier != r.supplier || p.Due.IsZero() {
			continue
		}
		dueMonth := monthStart(date(p.Due))
		if date(p.Due).Before(in.AsOf) {
			dueMonth = monthStart(in.AsOf)
		}
		if !dueMonth.Equal(month) {
			continue
		}
		difference := p.Amount - r.amount
		if difference >= -(r.amount/20) && difference <= r.amount/20 {
			used[i] = true
			return true
		}
	}
	return false
}

// Строки «Что учтено» и «Не учтено», зависящие от данных клиента: попадают в список только при наличии таких данных за горизонт.
// Строки о способе расчёта («закупки сверх известных счетов», «оплата долгов покупателями») верны для любого клиента и остаются всегда.
const (
	coverPayablesDated    = "Долги поставщикам со сроком оплаты"
	coverPayablesEstimate = " (из договора или принятым по умолчанию: такие платежи помечены «оценка»)"
	coverTaxKnown         = "Налоги и взносы с известной суммой"
	coverTaxUnknown       = "Налоги и взносы без известной суммы"
	coverPayablesNoTerm   = "Долги поставщикам без срока оплаты"
	coverOneOffs          = "Закупки сверх известных счетов, разовые расходы и сезонность"
	coverOneOffsNoBuying  = "Разовые расходы и сезонность"
	coverPurchases        = "Закупки товара у поставщиков по среднему за три полных месяца, за вычетом уже известных долгов поставщикам"
	coverOtherPayments    = "Прочие платежи со счетов (материалы, реклама, транспорт, налоги, выплаты собственнику и другое) по среднему за три полных месяца, за вычетом платежей, уже стоящих на своих датах"
	coverDebtorsPayments  = "Оплата долгов покупателями как отдельное поступление: она уже входит в среднее"
)

func baseCoverage(in Input) (included, excluded []string) {
	included = []string{}
	var dated, estimated, noTerm bool
	for _, p := range in.Payables {
		if p.Due.IsZero() {
			noTerm = true
			continue
		}
		if days(in.AsOf, p.Due) > in.Horizon {
			continue
		}
		dated = true
		if p.TermAssumed || p.Due.Before(in.AsOf) {
			estimated = true
		}
	}
	var taxKnown, taxUnknown bool
	for _, t := range in.Deadlines {
		d := days(in.AsOf, t.Due)
		if d < 0 || d > in.Horizon {
			continue
		}
		if t.Amount != nil {
			taxKnown = true
		} else {
			taxUnknown = true
		}
	}
	if dated {
		line := coverPayablesDated
		if estimated {
			line += coverPayablesEstimate
		}
		included = append(included, line)
	}
	if taxKnown {
		included = append(included, coverTaxKnown)
	}
	if taxUnknown {
		excluded = append(excluded, coverTaxUnknown)
	}
	if noTerm {
		excluded = append(excluded, coverPayablesNoTerm)
	}
	oneOffs := coverOneOffs
	if purchases(in) != nil || allPayments(in) {
		oneOffs = coverOneOffsNoBuying
	}
	return included, append(excluded, oneOffs, coverDebtorsPayments)
}
