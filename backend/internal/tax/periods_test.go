package tax_test

import (
	"errors"
	"reflect"
	"slices"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/models"
	"assistant-backend/internal/tax"
)

func yes() *bool { v := true; return &v }
func no() *bool  { v := false; return &v }

func period(from time.Time, regime string, rate, minTax int64) tax.ProfilePeriod {
	return tax.ProfilePeriod{From: from, Regime: regime, RateBps: rate, MinTaxBps: minTax}
}

func mustTimeline(t *testing.T, ps ...tax.ProfilePeriod) tax.Timeline {
	t.Helper()
	tl, err := tax.NewTimeline(ps)
	if err != nil {
		t.Fatal(err)
	}
	return tl
}

func TestNewTimelineSortsAndRejects(t *testing.T) {
	a := period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, 100, 0)
	b := period(day(2027, time.January, 1), models.TaxRegimeUSNIncomeExpense, 1500, 100)
	tl := mustTimeline(t, b, a)
	if !tl[0].From.Equal(a.From) || !tl[1].From.Equal(b.From) {
		t.Errorf("не отсортировано: %v", tl)
	}
	if _, err := tax.NewTimeline(nil); !errors.Is(err, tax.ErrNoPeriods) {
		t.Errorf("пустой список: %v", err)
	}
	if _, err := tax.NewTimeline([]tax.ProfilePeriod{a, a}); !errors.Is(err, tax.ErrDuplicateFrom) {
		t.Errorf("повтор даты: %v", err)
	}
	in := []tax.ProfilePeriod{b, a}
	if _, err := tax.NewTimeline(in); err != nil || !in[0].From.Equal(b.From) {
		t.Error("входной список изменён сортировкой")
	}
}

// Дата начала включительно: в день From действует новый период, накануне старый; до начала первого действует первый.
func TestAtDateBoundaries(t *testing.T) {
	old := period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, 100, 0)
	neu := period(day(2027, time.January, 1), models.TaxRegimeUSNIncomeExpense, 1500, 100)
	tl := mustTimeline(t, old, neu)
	for _, c := range []struct {
		d    time.Time
		want tax.ProfilePeriod
	}{
		{day(2025, time.June, 1), old},
		{day(2026, time.January, 1), old},
		{day(2026, time.December, 31), old},
		{day(2027, time.January, 1), neu},
		{day(2030, time.May, 5), neu},
	} {
		if got := tl.At(c.d); !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s: период %+v, ожидался %+v", c.d.Format("2006-01-02"), got, c.want)
		}
	}
}

func TestSegmentsCutTheWindow(t *testing.T) {
	a := period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, 100, 0)
	b := period(day(2026, time.July, 1), models.TaxRegimeUSNIncome, 600, 0)
	c := period(day(2026, time.October, 1), models.TaxRegimeUSNIncomeExpense, 1500, 100)
	tl := mustTimeline(t, a, b, c)
	type span struct {
		from, to time.Time
		rate     int64
	}
	get := func(from, to time.Time) []span {
		var out []span
		for _, s := range tl.Segments(from, to) {
			out = append(out, span{s.From, s.To, s.RateBps})
		}
		return out
	}
	year := get(day(2026, time.January, 1), day(2026, time.December, 31))
	want := []span{
		{day(2026, time.January, 1), day(2026, time.June, 30), 100},
		{day(2026, time.July, 1), day(2026, time.September, 30), 600},
		{day(2026, time.October, 1), day(2026, time.December, 31), 1500},
	}
	if !reflect.DeepEqual(year, want) {
		t.Errorf("год: %v", year)
	}
	// окно, оканчивающееся накануне смены, и окно, оканчивающееся в её день
	if got := get(day(2026, time.January, 1), day(2026, time.June, 30)); len(got) != 1 || got[0].rate != 100 {
		t.Errorf("окно до 30 июня: %v", got)
	}
	if got := get(day(2026, time.January, 1), day(2026, time.July, 1)); len(got) != 2 || !got[1].from.Equal(day(2026, time.July, 1)) || !got[1].to.Equal(day(2026, time.July, 1)) {
		t.Errorf("окно до 1 июля: %v", got)
	}
	// окно целиком внутри одного периода
	if got := get(day(2026, time.August, 1), day(2026, time.August, 31)); len(got) != 1 || got[0].rate != 600 {
		t.Errorf("август: %v", got)
	}
	// окно начинается в день смены
	if got := get(day(2026, time.July, 1), day(2026, time.July, 31)); len(got) != 1 || got[0].rate != 600 {
		t.Errorf("окно с 1 июля: %v", got)
	}
	if got := tl.Segments(day(2026, time.March, 1), day(2026, time.February, 1)); got != nil {
		t.Errorf("окно без дней: %v", got)
	}
	// первый период действует и до своей даты
	if got := get(day(2025, time.January, 1), day(2025, time.December, 31)); len(got) != 1 || got[0].rate != 100 || !got[0].from.Equal(day(2025, time.January, 1)) {
		t.Errorf("до начала первого периода: %v", got)
	}
}

func TestUnsupportedIn(t *testing.T) {
	tl := mustTimeline(t,
		period(day(2026, time.January, 1), models.TaxRegimeOSNO, 0, 0),
		period(day(2027, time.January, 1), models.TaxRegimeUSNIncome, 100, 0))
	if !tl.UnsupportedIn(day(2026, time.January, 1), day(2026, time.December, 31)) {
		t.Error("2026: ОСНО должен быть неподдерживаемым")
	}
	if tl.UnsupportedIn(day(2027, time.January, 1), day(2027, time.June, 30)) {
		t.Error("2027: УСН «доходы» поддерживается")
	}
	if !tl.UnsupportedIn(day(2026, time.December, 31), day(2027, time.January, 1)) {
		t.Error("окно с переходом: неподдерживаемый отрезок есть")
	}
	for _, r := range []string{models.TaxRegimeUSNIncome, models.TaxRegimeUSNIncomeExpense} {
		if !tax.Supports(r) {
			t.Errorf("%s должен поддерживаться", r)
		}
	}
	for _, r := range []string{models.TaxRegimeOSNO, models.TaxRegimePatent, models.TaxRegimeNPD, ""} {
		if tax.Supports(r) {
			t.Errorf("%q не должен поддерживаться", r)
		}
	}
}

func TestIncomeRegimeUsesTheRateFromData(t *testing.T) {
	for _, rate := range []int64{0, 100, 600} {
		b := tax.Book{
			Periods: mustTimeline(t, period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, rate, 0)),
			AsOf:    day(2026, time.December, 14),
			Incomes: []tax.Income{{Date: day(2026, time.February, 1), Amount: rub(1_000_000)}},
			Expenses: []tax.Expense{{day(2026, time.February, 2), "Аренда", rub(400_000)},
				{day(2026, time.February, 3), "Закупка товара", rub(100_000)}},
		}
		c := b.Compute(2026, tax.PeriodYear)
		want := rub(1_000_000) * rate / 10000
		if c.Tax != want || c.ToPay != want || c.MinTax != 0 || c.MinApplies {
			t.Errorf("ставка %d: налог %d, к уплате %d, минимальный %d, ожидался %d без минимального", rate, c.Tax, c.ToPay, c.MinTax, want)
		}
		if c.Base != rub(1_000_000) || c.Accepted != 0 || len(c.Included) != 0 {
			t.Errorf("ставка %d: база %d, принято %d: расходы не уменьшают налог при «доходах»", rate, c.Base, c.Accepted)
		}
		if c.ExpensesTotal != rub(500_000) || len(c.Excluded) != 2 {
			t.Errorf("расходы для справки потеряны: %+v", c)
		}
		if c.Regime != models.TaxRegimeUSNIncome || c.RateBps != rate || c.Segments != 1 || c.Unsupported {
			t.Errorf("условия окна: %+v", c)
		}
	}
}

func TestIncomeRegimeRounding(t *testing.T) {
	b := tax.Book{Periods: mustTimeline(t, period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, 100, 0)),
		AsOf: day(2026, time.December, 14), Incomes: []tax.Income{{Date: day(2026, time.February, 1), Amount: 1050}}}
	if got := b.Compute(2026, tax.PeriodYear).Tax; got != 11 { // 10,5 копейки округляются вверх
		t.Errorf("налог %d, ожидалось 11", got)
	}
	b.Incomes = []tax.Income{{Date: day(2026, time.February, 1), Amount: 1049}}
	if got := b.Compute(2026, tax.PeriodYear).Tax; got != 10 {
		t.Errorf("налог %d, ожидалось 10", got)
	}
}

// Налоговый период год: ставка на конец окна применяется ко всей накопленной базе, а не к отрезкам; аванс прошлого квартала по новой ставке
// не пересчитывается, а засчитывается. Доход в день смены ставки и накануне попадает в одну базу.
func TestRateChangeAppliesToTheWholeCumulativeBase(t *testing.T) {
	b := tax.Book{
		Periods: mustTimeline(t,
			period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, 100, 0),
			period(day(2026, time.April, 1), models.TaxRegimeUSNIncome, 600, 0)),
		AsOf: day(2026, time.December, 14),
		Incomes: []tax.Income{
			{Date: day(2026, time.March, 31), Amount: rub(1_000_000)},
			{Date: day(2026, time.April, 1), Amount: rub(1_000_000)},
			{Date: day(2026, time.May, 20), Amount: rub(500_000)},
		},
	}
	q1 := b.Compute(2026, tax.PeriodQ1)
	if q1.Tax != rub(10_000) || q1.Segments != 1 || q1.RateBps != 100 { // 1% от 1 000 000: на конец квартала действует 1%
		t.Errorf("1 квартал: %+v", q1)
	}
	h1 := b.Compute(2026, tax.PeriodH1)
	if h1.Tax != rub(150_000) || h1.Income != rub(2_500_000) || h1.Segments != 2 || h1.RateBps != 600 { // 6% от всех 2 500 000
		t.Errorf("полугодие: налог %d, доход %d, частей %d, ставка %d", h1.Tax, h1.Income, h1.Segments, h1.RateBps)
	}
	rows := b.Year(2026)
	if rows[0].Increment != rub(10_000) || rows[1].Increment != rub(140_000) || rows[1].Overpaid != 0 { // 150 000 минус аванс квартала 10 000
		t.Errorf("авансы: %d и %d, переплата %d", rows[0].Increment, rows[1].Increment, rows[1].Overpaid)
	}
	if y := b.Compute(2026, tax.PeriodYear); y.Tax != rub(150_000) {
		t.Errorf("год: %+v", y)
	}
}

// Ставка снижена с 1 июля: авансы засчитываются нарастающим итогом, аванс не отрицательный, а излишек показан как переплата.
func TestAdvancesAreCreditedCumulativelyAndOverpaymentIsShown(t *testing.T) {
	b := tax.Book{
		Periods: mustTimeline(t,
			period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, 600, 0),
			period(day(2026, time.July, 1), models.TaxRegimeUSNIncome, 100, 0)),
		AsOf: day(2026, time.December, 14),
		Incomes: []tax.Income{
			{Date: day(2026, time.February, 1), Amount: rub(1_000_000)}, // 1 кв.: 6% = 60 000
			{Date: day(2026, time.May, 1), Amount: rub(1_000_000)},      // полугодие: 6% от 2 000 000 = 120 000, аванс 60 000
			{Date: day(2026, time.August, 1), Amount: rub(1_000_000)},   // 9 месяцев: 1% от 3 000 000 = 30 000 меньше уже исчисленных 120 000
		},
	}
	rows := b.Year(2026)
	wantInc := []int64{rub(60_000), rub(60_000), 0, 0}
	wantOver := []int64{0, 0, rub(90_000), rub(90_000)}
	wantTax := []int64{rub(60_000), rub(120_000), rub(30_000), rub(30_000)}
	for i, r := range rows {
		if r.Tax != wantTax[i] || r.Increment != wantInc[i] || r.Overpaid != wantOver[i] {
			t.Errorf("строка %s: налог %d, аванс %d, переплата %d", r.Key, r.Tax, r.Increment, r.Overpaid)
		}
	}
}

// Налог периода падает ниже одного из прошлых, потом растёт: аванс считается от суммы уже исчисленных, а не от налога прошлой строки.
func TestAdvanceAfterAnOverpaymentCreditsTheLargestEarlierTax(t *testing.T) {
	b := tax.Book{
		Periods: mustTimeline(t,
			period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, 1000, 0),
			period(day(2026, time.April, 1), models.TaxRegimeUSNIncome, 100, 0),
			period(day(2026, time.July, 1), models.TaxRegimeUSNIncome, 1500, 0)),
		AsOf: day(2026, time.December, 14),
		Incomes: []tax.Income{
			{Date: day(2026, time.February, 1), Amount: rub(1_000_000)}, // 1 кв.: 10% = 100 000
			{Date: day(2026, time.May, 1), Amount: rub(100_000)},        // полугодие: 1% от 1 100 000 = 11 000 (меньше 100 000)
			{Date: day(2026, time.August, 1), Amount: rub(1_000_000)},   // 9 месяцев: 15% от 2 100 000 = 315 000, аванс 315 000 − 100 000 = 215 000, не 315 000 − 11 000
		},
	}
	rows := b.Year(2026)
	if rows[1].Increment != 0 || rows[1].Overpaid != rub(89_000) {
		t.Errorf("полугодие: аванс %d, переплата %d", rows[1].Increment, rows[1].Overpaid)
	}
	if rows[2].Increment != rub(215_000) || rows[2].Overpaid != 0 {
		t.Errorf("9 месяцев: аванс %d, переплата %d", rows[2].Increment, rows[2].Overpaid)
	}
}

// Объект налогообложения за год один: история, в которой он меняется внутри года (запись такой отвергается), расчёт не даёт; периоды до
// смены считаются.
func TestObjectChangeInsideTheYearClosesThePeriodsAfterIt(t *testing.T) {
	b := tax.Book{
		Periods: mustTimeline(t,
			period(day(2026, time.January, 1), models.TaxRegimeUSNIncomeExpense, 500, 100),
			period(day(2026, time.July, 1), models.TaxRegimeUSNIncome, 100, 0)),
		AsOf: day(2026, time.December, 14),
		Incomes: []tax.Income{
			{Date: day(2026, time.February, 1), Amount: rub(2_000_000)},
			{Date: day(2026, time.August, 1), Amount: rub(1_000_000)},
		},
		Expenses: []tax.Expense{{day(2026, time.February, 2), "Аренда", rub(500_000)}},
	}
	h1 := b.Compute(2026, tax.PeriodH1)
	if h1.Unsupported || h1.Tax != rub(75_000) { // база 1 500 000 × 5%
		t.Errorf("полугодие целиком до смены: %+v", h1)
	}
	for _, key := range []string{tax.PeriodM9, tax.PeriodYear} {
		if c := b.Compute(2026, key); !c.Unsupported || c.Tax != 0 || c.Income != 0 {
			t.Errorf("%s: смена объекта внутри года, расчёта быть не должно: %+v", key, c)
		}
	}
	if err := tax.CheckObjectPerYear(b.Periods); err == nil {
		t.Error("проверка истории должна отвергать смену объекта внутри года")
	}
	// строки года: закрытые периоды не меняют зачёт авансов, у них нет ни аванса, ни переплаты
	rows := b.Year(2026)
	got := []int64{rows[0].Increment, rows[1].Increment, rows[2].Increment, rows[2].Overpaid, rows[3].Increment, rows[3].Overpaid}
	if want := []int64{rub(75_000), 0, 0, 0, 0, 0}; !slices.Equal(got, want) { // аванс квартала 75 000; полугодие того же налога; неподдерживаемые строки ничего не зачитывают
		t.Errorf("аванс, переплата строк года: %v, ожидалось %v", got, want)
	}
}

// Проверка объекта по годам: разные годы не мешают друг другу, граница года точная, режим без расчёта объектом не считается.
func TestCheckObjectPerYear(t *testing.T) {
	ie, inc := models.TaxRegimeUSNIncomeExpense, models.TaxRegimeUSNIncome
	ok := func(name string, ps ...tax.ProfilePeriod) {
		t.Helper()
		if err := tax.CheckObjectPerYear(mustTimeline(t, ps...)); err != nil {
			t.Errorf("%s: %v", name, err)
		}
	}
	bad := func(name string, year int, ps ...tax.ProfilePeriod) {
		t.Helper()
		err := tax.CheckObjectPerYear(mustTimeline(t, ps...))
		var oc tax.ObjectChangeError
		if !errors.As(err, &oc) || oc.Year != year {
			t.Errorf("%s: ожидалась смена объекта в %d году, получено %v", name, year, err)
		}
	}
	ok("один период", period(day(2026, time.January, 1), ie, 500, 100))
	ok("смена с 1 января", period(day(2026, time.January, 1), ie, 500, 100), period(day(2027, time.January, 1), inc, 100, 0))
	ok("ставка внутри года", period(day(2026, time.January, 1), inc, 100, 0), period(day(2026, time.July, 1), inc, 300, 0))
	ok("режим без расчёта внутри года", period(day(2026, time.January, 1), ie, 500, 100), period(day(2026, time.July, 1), models.TaxRegimeOSNO, 0, 0))
	bad("смена 1 июля", 2026, period(day(2026, time.January, 1), ie, 500, 100), period(day(2026, time.July, 1), inc, 100, 0))
	bad("смена 2 января", 2026, period(day(2026, time.January, 1), ie, 500, 100), period(day(2026, time.January, 2), inc, 100, 0))
	bad("смена 31 декабря", 2026, period(day(2026, time.January, 1), ie, 500, 100), period(day(2026, time.December, 31), inc, 100, 0))
	// конфликт в раннем году при последнем периоде в позднем
	bad("ранний год", 2026, period(day(2026, time.January, 1), ie, 500, 100), period(day(2026, time.July, 1), inc, 100, 0), period(day(2028, time.January, 1), ie, 500, 100))
	// между сменами объекта лежит режим без расчёта: объект до и после него в одном году один и тот же только если совпадает
	bad("объект вернулся через режим без расчёта", 2026, period(day(2026, time.January, 1), ie, 500, 100), period(day(2026, time.April, 1), models.TaxRegimeOSNO, 0, 0), period(day(2026, time.July, 1), inc, 100, 0))
}

func TestMinTaxAppliesPerSegment(t *testing.T) {
	b := tax.Book{
		Periods:  mustTimeline(t, period(day(2026, time.January, 1), models.TaxRegimeUSNIncomeExpense, 500, 100)),
		AsOf:     day(2026, time.December, 14),
		Incomes:  []tax.Income{{Date: day(2026, time.February, 1), Amount: rub(1_000_000)}},
		Expenses: []tax.Expense{{day(2026, time.February, 2), "Аренда", rub(995_000)}},
	}
	c := b.Compute(2026, tax.PeriodYear)
	if c.Tax != rub(250) || c.MinTax != rub(10_000) || c.ToPay != rub(10_000) || !c.MinApplies {
		t.Errorf("минимальный налог: %+v", c)
	}
}

func TestUnsupportedSegmentIsFlaggedAndNotCounted(t *testing.T) {
	b := tax.Book{
		Periods: mustTimeline(t,
			period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, 100, 0),
			period(day(2026, time.July, 1), models.TaxRegimeOSNO, 0, 0)),
		AsOf: day(2026, time.December, 14),
		Incomes: []tax.Income{
			{Date: day(2026, time.February, 1), Amount: rub(1_000_000)},
			{Date: day(2026, time.August, 1), Amount: rub(9_000_000)},
		},
	}
	h1 := b.Compute(2026, tax.PeriodH1)
	if h1.Unsupported || h1.Tax != rub(10_000) {
		t.Errorf("полугодие целиком в поддерживаемой части: %+v", h1)
	}
	year := b.Compute(2026, tax.PeriodYear)
	if !year.Unsupported || year.Tax != 0 || year.Income != 0 || year.ToPay != 0 {
		t.Errorf("год: неподдерживаемая часть должна быть помечена, цифр у такого периода нет: %+v", year)
	}
	// оценка строки календаря по такому периоду не даётся
	if _, ok := b.Estimate(tax.TitleYear, day(2027, time.March, 25)); ok {
		t.Error("оценка года с неподдерживаемой частью")
	}
	if _, ok := b.Estimate(tax.TitleAdvance, day(2026, time.October, 28)); ok {
		t.Error("оценка аванса с неподдерживаемой частью")
	}
	if _, ok := b.Estimate(tax.TitleAdvance, day(2026, time.July, 28)); !ok {
		t.Error("оценка аванса за полугодие целиком в поддерживаемой части должна быть")
	}
}

func TestVATStatusComesFromTheLastSegment(t *testing.T) {
	mk := func(first, second *bool) tax.Calc {
		a := period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, 100, 0)
		a.VATPayer = first
		b := period(day(2026, time.July, 1), models.TaxRegimeUSNIncome, 100, 0)
		b.VATPayer = second
		return tax.Book{Periods: mustTimeline(t, a, b), AsOf: day(2026, time.December, 14)}.Compute(2026, tax.PeriodYear)
	}
	if !mk(no(), yes()).VATPayer {
		t.Error("плательщик с июля: у года статус последней части")
	}
	if mk(yes(), no()).VATPayer {
		t.Error("не плательщик с июля")
	}
	if mk(yes(), nil).VATPayer {
		t.Error("неизвестный статус не равен «плательщик»")
	}
}

// Один период с теми же условиями даёт ровно тот же результат, что профиль без истории (опора против расхождения двух путей).
func TestSinglePeriodEqualsPlainProfile(t *testing.T) {
	plain := book()
	hist := book()
	hist.Periods = mustTimeline(t, period(day(2020, time.January, 1), models.TaxRegimeUSNIncomeExpense, plain.Profile.RateBps, plain.Profile.MinTaxBps))
	for _, key := range tax.PeriodKeys {
		if a, b := plain.Compute(2026, key), hist.Compute(2026, key); !reflect.DeepEqual(a, b) {
			t.Errorf("%s: %+v != %+v", key, a, b)
		}
	}
	if !reflect.DeepEqual(plain.Year(2026), hist.Year(2026)) {
		t.Error("год не совпал")
	}
}

func TestQuestionsForIncomeRegimeAndChangedProfile(t *testing.T) {
	ids := func(f tax.QuestionFacts) string {
		var out string
		for i, q := range tax.Questions(f) {
			if i > 0 {
				out += ","
			}
			out += q.ID
		}
		return out
	}
	income := tax.QuestionFacts{Regime: models.TaxRegimeUSNIncome, RateBps: 100, ReviewKopecks: 5, GoodsKopecks: 5, DuesKopecks: 5, OtherMovements: true}
	if got := ids(income); got != "rate_basis_income,contributions,advances" {
		t.Errorf("«доходы»: %s", got)
	}
	income.VATPayer, income.ProfileChanged = true, true
	if got := ids(income); got != "rate_basis_income,contributions,vat_included,profile_changed,advances" {
		t.Errorf("«доходы», НДС и смена: %s", got)
	}
	exp := tax.QuestionFacts{RateBps: 500, MinTaxBps: 100, VATPayer: true, ProfileChanged: true}
	if got := ids(exp); got != "rate_basis,vat_included,profile_changed,previous_losses,advances" {
		t.Errorf("«доходы минус расходы»: %s", got)
	}
	if got := ids(tax.QuestionFacts{RateBps: 500, MinTaxBps: 100}); got != "rate_basis,previous_losses,advances" {
		t.Errorf("прежний вид списка изменился: %s", got)
	}
	// ставка берётся из данных и показывается строкой «доходов»
	qs := tax.Questions(tax.QuestionFacts{Regime: models.TaxRegimeUSNIncome, RateBps: 150})
	if qs[0].Text == "" || !strings.Contains(qs[0].Text, "1,5%") {
		t.Errorf("ставка в строке: %q", qs[0].Text)
	}
}

func TestQuestionFactsFromTheCalc(t *testing.T) {
	a := period(day(2026, time.January, 1), models.TaxRegimeUSNIncomeExpense, 500, 100)
	b := period(day(2026, time.July, 1), models.TaxRegimeUSNIncome, 200, 0)
	b.VATPayer = yes()
	bk := tax.Book{Periods: mustTimeline(t, a, b), AsOf: day(2026, time.December, 14)}
	f := bk.QuestionFacts(bk.Compute(2026, tax.PeriodYear))
	if f.Regime != models.TaxRegimeUSNIncome || f.RateBps != 200 || f.MinTaxBps != 0 || !f.VATPayer || !f.ProfileChanged {
		t.Errorf("год: %+v", f)
	}
	f = bk.QuestionFacts(bk.Compute(2026, tax.PeriodQ1))
	if f.Regime != models.TaxRegimeUSNIncomeExpense || f.RateBps != 500 || f.MinTaxBps != 100 || f.VATPayer || f.ProfileChanged {
		t.Errorf("1 квартал: %+v", f)
	}
}

// Минимального налога у режима «доходы» нет, даже если в данных периода он почему-то задан: расчёт не должен его применить.
func TestIncomeRegimeIgnoresAStrayMinTax(t *testing.T) {
	b := tax.Book{
		Periods: mustTimeline(t, period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, 100, 500)),
		AsOf:    day(2026, time.December, 14),
		Incomes: []tax.Income{{Date: day(2026, time.February, 1), Amount: rub(1_000_000)}},
	}
	c := b.Compute(2026, tax.PeriodYear)
	if c.MinTax != 0 || c.MinApplies || c.ToPay != rub(1_000_000)/100 || c.Tax != c.ToPay {
		t.Errorf("минимальный налог у «доходов»: %+v", c)
	}
}

// Данные после даты данных в расчёт не входят: ни доходы, ни расходы, хотя период ещё не кончился.
func TestDataAfterTheDataDateIsNotCounted(t *testing.T) {
	b := tax.Book{
		Periods: mustTimeline(t, period(day(2026, time.January, 1), models.TaxRegimeUSNIncomeExpense, 500, 100)),
		AsOf:    day(2026, time.August, 15),
		Incomes: []tax.Income{
			{Date: day(2026, time.February, 1), Amount: rub(1_000_000)},
			{Date: day(2026, time.September, 10), Amount: rub(7_000_000)},
		},
		Expenses: []tax.Expense{
			{day(2026, time.March, 1), "Аренда", rub(200_000)},
			{day(2026, time.September, 12), "Аренда", rub(3_000_000)},
		},
	}
	c := b.Compute(2026, tax.PeriodM9)
	if !c.Partial || c.Income != rub(1_000_000) || c.ExpensesTotal != rub(200_000) || c.Accepted != rub(200_000) || c.Tax != rub(40_000) { // 5% от 800 000
		t.Errorf("девять месяцев на 15 августа: %+v", c)
	}
}
