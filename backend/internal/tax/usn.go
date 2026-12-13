// Package tax estimates the simplified tax (УСН «доходы минус расходы») from accounting data. The package is deterministic and pure: no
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

// Questions is the list «К проверке у бухгалтера»: what the estimate assumes and can not know.
var Questions = []string{
	"Ставка и минимальный налог взяты из профиля клиента (5% и 1%), региональная ставка не проверялась.",
	"Закупка товара принята в расходы целиком; по правилам УСН товары принимаются, когда проданы, поэтому при товаре на остатке расходы могут быть завышены.",
	"Убытки прошлых лет и перенос убытка не учтены.",
	"«Налоги и взносы» в учёте идут единым платежом: доля страховых взносов, НДФЛ и самого налога УСН не разделена, расходы могут быть завышены.",
	"Платежи без категории («Требует проверки») в расходы не приняты.",
	"Основные средства, займы, взносы собственника и выплаты собственнику в расходы не приняты.",
	"Авансы по УСН в учёте не выделены: аванс за квартал считается как разница налога нарастающим итогом, при условии что прежние авансы уплачены.",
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
	Partial       bool
	Income        int64
	ExpensesTotal int64
	Accepted      int64
	Included      []Line
	Excluded      []Line
	Base          int64
	Tax           int64
	MinTax        int64
	ToPay         int64
	MinApplies    bool
}

// Book is everything the estimate reads.
type Book struct {
	Profile  Profile
	AsOf     time.Time
	Incomes  []Income
	Expenses []Expense
	// Deductible overrides DeductibleCategories (a test or a changed table); nil uses the default table.
	Deductible []string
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

// Compute calculates the cumulative tax of the period of the year. Income and expenses are counted from 1 January up to the end of
// the period and not later than AsOf; the tax of the period is calculated from the cumulative figures, not as a sum of quarters.
func (b Book) Compute(year int, key string) Calc {
	end := PeriodEnd(year, key)
	from := time.Date(year, time.January, 1, 0, 0, 0, 0, time.UTC)
	last := end
	if b.AsOf.Before(last) {
		last = b.AsOf
	}
	c := Calc{Key: key, Label: periodLabels[key], Year: year, From: from, To: end, Partial: b.AsOf.Before(end)}
	ded := b.deductible()
	for _, in := range b.Incomes {
		if !in.Date.Before(from) && !in.Date.After(last) {
			c.Income += in.Amount
		}
	}
	byCat := map[string]int64{}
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
		if ded[cat] && cat != ReviewCategory {
			c.Accepted += amount
			c.Included = append(c.Included, Line{Category: cat, Amount: amount})
		} else {
			c.Excluded = append(c.Excluded, Line{Category: cat, Amount: amount})
		}
	}
	sortLines(c.Included)
	sortLines(c.Excluded)
	c.Base = max(0, c.Income-c.Accepted)
	c.Tax = roundHalf(c.Base, b.Profile.RateBps)
	c.MinTax = roundHalf(max(0, c.Income), b.Profile.MinTaxBps)
	c.ToPay = max(c.Tax, c.MinTax)
	c.MinApplies = c.MinTax > c.Tax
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
	// Increment is the estimate of the advance for this period: the tax of the period minus the tax of the previous one, assuming the
	// earlier advances were paid (payments of УСН are not separated in the accounting data).
	Increment int64
	// Status: closed (the period ended, data is final), partial (the data ends inside the period), future (the period has not started).
	Status string
}

// Quarter statuses.
const (
	StatusClosed  = "closed"
	StatusPartial = "partial"
	StatusFuture  = "future"
)

// Year builds the four cumulative rows of the year.
func (b Book) Year(year int) []Quarter {
	rows := make([]Quarter, 0, len(PeriodKeys))
	var prev int64
	for _, key := range PeriodKeys {
		c := b.Compute(year, key)
		status := StatusClosed
		switch {
		case b.AsOf.Before(c.From):
			status = StatusFuture
		case c.Partial:
			status = StatusPartial
		}
		rows = append(rows, Quarter{Calc: c, Increment: max(0, c.ToPay-prev), Status: status})
		prev = c.ToPay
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
				return q.Increment, true
			}
		}
	case TitleYear:
		year := due.Year() - 1
		if due.Month() != time.March || b.AsOf.Before(time.Date(year, time.January, 1, 0, 0, 0, 0, time.UTC)) {
			return 0, false
		}
		for _, q := range b.Year(year) {
			if q.Key == PeriodYear {
				return q.Increment, true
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

// Amount tags of a calendar row.
const (
	TagKnown    = "known"    // the amount is known from the accounting data
	TagEstimate = "estimate" // the amount is an estimate of this package
	TagUnknown  = "unknown"  // the amount is not known
)
