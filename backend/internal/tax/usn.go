// Package tax estimates the simplified tax (УСН «доходы минус расходы» and УСН «доходы») from accounting data. The package is deterministic and pure: no
// database, no network, no clock. Everything here is an estimate; the accountant confirms rates and deductible expenses.
package tax

import (
	"sort"
	"time"

	"assistant-backend/internal/models"
)

// Disclaimer is shown on every tax screen; the code sends it as a separate field.
const Disclaimer = "Оценка по данным учёта. Ставки и состав принимаемых расходов подтверждает бухгалтер."

// ReviewCategory is the category of a payment the loader could not classify: it is never deductible.
const ReviewCategory = models.ExpenseNeedsReview

// DeductibleCategories is the closed table of expense categories counted as deductible. It is an assumption for checking the
// mechanics, not a tax decision: the accountant confirms it. The categories are the loader's own names.
var DeductibleCategories = []string{
	"Закупка товара", "Материалы", "Аренда", "Зарплата", "Налоги и взносы", "Коммунальные услуги", "Связь и ПО", "Реклама",
	"Транспорт и логистика", "Банк и эквайринг", "Профессиональные услуги", "Прочее",
}

// Profile is the client's tax profile in basis points.
type Profile struct {
	RateBps   int64
	MinTaxBps int64
}

// DefaultProfile is 5% of the base and a 1% minimum tax.
func DefaultProfile() Profile {
	return Profile{RateBps: models.DefaultTaxRateBps, MinTaxBps: models.DefaultMinTaxBps}
}

// Income is one receipt (cash method, by the date of payment).
type Income struct {
	Date   time.Time
	Amount int64
	// VAT is the part of Amount that is VAT (from the postings of the output VAT of the sale); zero when the data has none. It is
	// left out of the income of a client that is a VAT payer on the date of the receipt (НК РФ, ст. 346.15, 248).
	VAT int64
}

// Expense is one payment with its effective category.
type Expense struct {
	Date     time.Time
	Category string
	Amount   int64
}

// Period keys.
const (
	PeriodQ1   = "q1"
	PeriodH1   = "h1"
	PeriodM9   = "m9"
	PeriodYear = "year"
)

// PeriodKeys in calendar order.
var PeriodKeys = []string{PeriodQ1, PeriodH1, PeriodM9, PeriodYear}

var periodLabels = map[string]string{PeriodQ1: "1 квартал", PeriodH1: "Полугодие", PeriodM9: "9 месяцев", PeriodYear: "Год"}

// ValidPeriod reports whether key is one of the four cumulative periods.
func ValidPeriod(key string) bool { _, ok := periodLabels[key]; return ok }

// Line is an amount by category.
type Line struct {
	Category string
	Amount   int64
}

// Calc is the cumulative calculation from 1 January of the year to the end of the period.
type Calc struct {
	Key   string
	Label string
	Year  int
	From  time.Time
	To    time.Time
	// Partial: the data ends before the end of the period.
	Partial bool
	// Income is the income of the base: the receipts of the window without the VAT of a client that is a VAT payer on the receipt date.
	Income int64
	// IncomeWithVAT is the receipts of the window as they are in the data (with VAT); VATExcluded is the VAT taken out of them, so
	// Income = IncomeWithVAT - VATExcluded.
	IncomeWithVAT int64
	VATExcluded   int64
	ExpensesTotal int64
	Accepted      int64
	Included      []Line
	Excluded      []Line
	Base          int64
	Tax           int64
	MinTax        int64
	ToPay         int64
	MinApplies    bool
	// Terms of the last segment of the window (the profile in force at the end of the calculated days): regime, rates, VAT status.
	Regime    string
	RateBps   int64
	MinTaxBps int64
	VATPayer  bool
	// Segments is the number of profile periods the window was cut into; more than one means the terms changed inside the period.
	Segments int
	// Unsupported: some segment has a regime the package does not calculate; its tax is not in the figures and the caller must not
	// show them.
	Unsupported bool
}

// Book is everything the estimate reads.
type Book struct {
	// Profile is the terms for the whole history when Periods is empty (УСН «доходы минус расходы»).
	Profile Profile
	// Periods is the history of the profile «from a date»; when set, it replaces Profile and the calculation is cut by its dates.
	Periods  Timeline
	AsOf     time.Time
	Incomes  []Income
	Expenses []Expense
	// Movements are the monthly sums of money that is not an expense (other movements, owner payouts); they only feed the questions
	// list «К проверке у бухгалтера» and never the calculation.
	Movements []Movement
	// Deductible overrides DeductibleCategories (a test or a changed table); nil uses the default table.
	Deductible []string
	// Undecided are the client's own categories with the flag «ask»: not deductible until the accountant confirms; the list of questions names their sum.
	Undecided []string
}

// vatPayerAt reports whether the client is a known VAT payer on the date d (the status follows the dates of the profile).
func (b Book) vatPayerAt(d time.Time) bool {
	if len(b.Periods) == 0 {
		return false
	}
	p := b.Periods.At(d)
	return p.VATPayer != nil && *p.VATPayer
}

func (b Book) deductible() map[string]bool {
	list := b.Deductible
	if list == nil {
		list = DeductibleCategories
	}
	m := make(map[string]bool, len(list))
	for _, c := range list {
		m[c] = true
	}
	return m
}

// PeriodEnd is the last day of the cumulative period of the year.
func PeriodEnd(year int, key string) time.Time {
	switch key {
	case PeriodQ1:
		return time.Date(year, time.March, 31, 0, 0, 0, 0, time.UTC)
	case PeriodH1:
		return time.Date(year, time.June, 30, 0, 0, 0, 0, time.UTC)
	case PeriodM9:
		return time.Date(year, time.September, 30, 0, 0, 0, 0, time.UTC)
	}
	return time.Date(year, time.December, 31, 0, 0, 0, 0, time.UTC)
}

// roundHalf returns value*bps/10000 rounded half up (value is not negative).
func roundHalf(value, bps int64) int64 { return (value*bps + 5000) / 10000 }

// segments cuts the window [from, last] by the dates of profile changes; without Periods it is one segment of Profile.
func (b Book) segments(from, last time.Time) []Segment {
	if len(b.Periods) == 0 {
		if last.Before(from) {
			return nil
		}
		return []Segment{{From: from, To: last, ProfilePeriod: ProfilePeriod{
			Regime: models.TaxRegimeUSNIncomeExpense, RateBps: b.Profile.RateBps, MinTaxBps: b.Profile.MinTaxBps}}}
	}
	return b.Periods.Segments(from, last)
}

// Compute calculates the cumulative tax of the period of the year. Income and expenses are counted from 1 January up to the end of
// the period and not later than AsOf; the tax of the period is calculated from the cumulative figures, not as a sum of quarters.
// The tax period is the calendar year (НК РФ, ст. 346.19): the object, the rate and the minimum tax rate are those in force on the last
// day of the calculated window and apply to the whole cumulative base; the advances of the earlier quarters are not recalculated here
// (Year credits them). A change of the object inside the year is not possible (ст. 346.14, п. 2), so a history that has one, or a
// regime without a calculation anywhere in the window, makes the period Unsupported. Only the VAT status follows the dates.
func (b Book) Compute(year int, key string) Calc {
	end := PeriodEnd(year, key)
	from := time.Date(year, time.January, 1, 0, 0, 0, 0, time.UTC)
	last := end
	if b.AsOf.Before(last) {
		last = b.AsOf
	}
	c := Calc{Key: key, Label: periodLabels[key], Year: year, From: from, To: end, Partial: b.AsOf.Before(end),
		Regime: models.TaxRegimeUSNIncomeExpense, RateBps: b.Profile.RateBps, MinTaxBps: b.Profile.MinTaxBps}
	segs := b.segments(from, last)
	c.Segments = len(segs)
	if len(segs) == 0 {
		return b.fill(c, from, last, false)
	}
	terms := segs[len(segs)-1]
	c.Regime, c.RateBps, c.MinTaxBps, c.VATPayer = terms.Regime, terms.RateBps, terms.MinTaxBps, terms.VATPayer != nil && *terms.VATPayer
	for _, seg := range segs {
		if !Supports(seg.Regime) || seg.Regime != terms.Regime {
			c.Unsupported = true
			return c
		}
	}
	return b.fill(c, from, last, terms.Regime == models.TaxRegimeUSNIncome)
}

// fill adds the sums of the window [from, last] and the tax under the terms already set in c.
func (b Book) fill(c Calc, from, last time.Time, incomeOnly bool) Calc {
	ded := b.deductible()
	included, excluded := map[string]int64{}, map[string]int64{}
	var accepted int64
	byCat := map[string]int64{}
	for _, in := range b.Incomes {
		if !in.Date.Before(from) && !in.Date.After(last) {
			c.IncomeWithVAT += in.Amount
			if in.VAT > 0 && b.vatPayerAt(in.Date) {
				c.VATExcluded += in.VAT
			}
		}
	}
	c.Income = c.IncomeWithVAT - c.VATExcluded
	for _, e := range b.Expenses {
		if !e.Date.Before(from) && !e.Date.After(last) {
			c.ExpensesTotal += e.Amount
			cat := e.Category
			if cat == "" {
				cat = ReviewCategory // платёж без статьи — то же, что «Требует проверки»
			}
			byCat[cat] += e.Amount
		}
	}
	for cat, amount := range byCat {
		if !incomeOnly && ded[cat] && cat != ReviewCategory {
			accepted += amount
			included[cat] += amount
		} else {
			excluded[cat] += amount
		}
	}
	c.Accepted = accepted
	c.Base = max(0, c.Income-accepted)
	c.Tax = roundHalf(c.Base, c.RateBps)
	if !incomeOnly {
		c.MinTax = roundHalf(max(0, c.Income), c.MinTaxBps)
	}
	c.ToPay = max(c.Tax, c.MinTax)
	c.MinApplies = c.MinTax > c.Tax
	for cat, amount := range included {
		c.Included = append(c.Included, Line{Category: cat, Amount: amount})
	}
	for cat, amount := range excluded {
		c.Excluded = append(c.Excluded, Line{Category: cat, Amount: amount})
	}
	sortLines(c.Included)
	sortLines(c.Excluded)
	return c
}

func sortLines(lines []Line) {
	sort.Slice(lines, func(i, j int) bool {
		if lines[i].Amount != lines[j].Amount {
			return lines[i].Amount > lines[j].Amount
		}
		return lines[i].Category < lines[j].Category
	})
}

// Quarter is a row of the year table: the cumulative calculation and the increment over the previous period.
type Quarter struct {
	Calc
	// Increment is the estimate of the advance for this period: the tax of the period minus the advances already calculated for the
	// earlier periods of the year (ст. 346.21: earlier advances are credited, not recalculated by a new rate), assuming they were paid
	// (payments of УСН are not separated in the accounting data). It is never negative.
	Increment int64
	// Overpaid is the part of the earlier advances that exceeds the tax of this period: the advance is then zero and the excess is
	// credited, not paid back as a negative amount «to pay». Zero when the tax of the period is not below the earlier advances.
	Overpaid int64
	// Status: closed (the period ended, data is final), partial (the data ends inside the period), future (the period has not started).
	Status string
}

// Quarter statuses.
const (
	StatusClosed  = "closed"
	StatusPartial = "partial"
	StatusFuture  = "future"
)

// Year builds the four cumulative rows of the year. The advances are credited cumulatively: the advance of a period is the tax of the
// period minus the sum of the advances already calculated, never below zero; what is left over is shown as Overpaid. A period that has
// not started or has no calculation changes nothing.
func (b Book) Year(year int) []Quarter {
	rows := make([]Quarter, 0, len(PeriodKeys))
	var credited int64
	for _, key := range PeriodKeys {
		c := b.Compute(year, key)
		status := StatusClosed
		switch {
		case b.AsOf.Before(c.From):
			status = StatusFuture
		case c.Partial:
			status = StatusPartial
		}
		q := Quarter{Calc: c, Status: status}
		if status != StatusFuture && !c.Unsupported {
			q.Increment = max(0, c.ToPay-credited)
			q.Overpaid = max(0, credited-c.ToPay)
			credited += q.Increment
		}
		rows = append(rows, q)
	}
	return rows
}

// Titles of the calendar rows the estimate fills in; they are the loader's own titles.
const (
	TitleAdvance = "Аванс по УСН"
	TitleYear    = "Налог по УСН за год и декларация"
)

// Estimate returns the estimated amount for a calendar row titled TitleAdvance or TitleYear due on the given date, and whether the
// estimate exists. The advance of April, July and October covers the first quarter, half-year and nine months of the due year, and
// only when that period is closed (otherwise the amount is unknown, not zero). The payment of March covers the previous year: the
// tax of the year minus the tax of nine months; it is an estimate by the data to the date even if the year is not over yet.
func (b Book) Estimate(title string, due time.Time) (amount int64, ok bool) {
	switch title {
	case TitleAdvance:
		var key string
		switch due.Month() {
		case time.April:
			key = PeriodQ1
		case time.July:
			key = PeriodH1
		case time.October:
			key = PeriodM9
		default:
			return 0, false
		}
		if b.AsOf.Before(PeriodEnd(due.Year(), key)) {
			return 0, false
		}
		for _, q := range b.Year(due.Year()) {
			if q.Key == key {
				return q.Increment, !q.Unsupported
			}
		}
	case TitleYear:
		year := due.Year() - 1
		if due.Month() != time.March || b.AsOf.Before(time.Date(year, time.January, 1, 0, 0, 0, 0, time.UTC)) {
			return 0, false
		}
		for _, q := range b.Year(year) {
			if q.Key == PeriodYear {
				return q.Increment, !q.Unsupported
			}
		}
	}
	return 0, false
}

// Calendar row kinds.
const (
	KindPayment = "payment"
	KindReport  = "report"
)

// KindOf classifies a calendar row by its title: payments of taxes and contributions or reports and notifications. The annual УСН
// row is both a declaration and a payment; it is shown as a payment because it carries the sum.
func KindOf(title string) string {
	switch title {
	case "Единый налоговый платёж", TitleAdvance, TitleYear:
		return KindPayment
	}
	return KindReport
}

// KindOfRow classifies a calendar row by its title and its sum: a row with a known sum is a payment whatever its title (reports and
// notifications have no sum), a row without a sum is classified by its title.
func KindOfRow(title string, hasAmount bool) string {
	if hasAmount {
		return KindPayment
	}
	return KindOf(title)
}

// Amount tags of a calendar row.
const (
	TagKnown    = "known"    // the amount is known from the accounting data
	TagEstimate = "estimate" // the amount is an estimate of this package
	TagUnknown  = "unknown"  // the amount is not known
)
