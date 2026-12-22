package tax_test

import (
	"slices"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/models"
	"assistant-backend/internal/tax"
)

// НДС в доходе: плательщик НДС (по профилю на дату поступления) получает доход без НДС, остальные как в учёте. Суммы выдуманные.

func vatBook(t *testing.T, payer *bool, incomes ...tax.Income) tax.Book {
	t.Helper()
	p := period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, 600, 0)
	p.VATPayer = payer
	return tax.Book{Periods: mustTimeline(t, p), AsOf: day(2026, time.December, 14), Incomes: incomes}
}

func TestVATIsTakenOutOfTheIncomeOfAPayer(t *testing.T) {
	b := vatBook(t, yes(), tax.Income{Date: day(2026, time.February, 1), Amount: 105_000, VAT: 5_000}, tax.Income{Date: day(2026, time.March, 1), Amount: 50_000})
	c := b.Compute(2026, tax.PeriodYear)
	if c.Income != 150_000 || c.IncomeWithVAT != 155_000 || c.VATExcluded != 5_000 {
		t.Errorf("доход %d, с НДС %d, НДС %d", c.Income, c.IncomeWithVAT, c.VATExcluded)
	}
	if c.Tax != 9_000 || c.Base != 150_000 { // 6% от 150 000 без НДС
		t.Errorf("налог %d, база %d", c.Tax, c.Base)
	}
}

func TestVATStaysInTheIncomeOfANonPayerAndOfAnUnknownStatus(t *testing.T) {
	for name, payer := range map[string]*bool{"не плательщик": no(), "статус неизвестен": nil} {
		c := vatBook(t, payer, tax.Income{Date: day(2026, time.February, 1), Amount: 105_000, VAT: 5_000}).Compute(2026, tax.PeriodYear)
		if c.Income != 105_000 || c.IncomeWithVAT != 105_000 || c.VATExcluded != 0 {
			t.Errorf("%s: доход %d, с НДС %d, НДС %d", name, c.Income, c.IncomeWithVAT, c.VATExcluded)
		}
	}
}

func TestVATStatusFollowsTheReceiptDate(t *testing.T) {
	first := period(day(2026, time.January, 1), models.TaxRegimeUSNIncome, 600, 0)
	first.VATPayer = no()
	second := period(day(2026, time.October, 1), models.TaxRegimeUSNIncome, 600, 0)
	second.VATPayer = yes()
	b := tax.Book{Periods: mustTimeline(t, first, second), AsOf: day(2026, time.December, 14), Incomes: []tax.Income{
		{Date: day(2026, time.September, 30), Amount: 10_500, VAT: 500},
		{Date: day(2026, time.October, 1), Amount: 21_000, VAT: 1_000},
		{Date: day(2026, time.November, 5), Amount: 21_000, VAT: 1_000},
	}}
	c := b.Compute(2026, tax.PeriodYear)
	if c.VATExcluded != 2_000 || c.Income != 50_500 || c.IncomeWithVAT != 52_500 {
		t.Errorf("НДС до перехода остаётся в доходе, с 1 октября (включительно) вычитается: НДС %d, доход %d, с НДС %d", c.VATExcluded, c.Income, c.IncomeWithVAT)
	}
	m9 := b.Compute(2026, tax.PeriodM9)
	if m9.VATExcluded != 0 || m9.Income != 10_500 {
		t.Errorf("девять месяцев: %+v", m9)
	}
}

func TestVATOfReceiptsAfterTheDataDateIsNotCounted(t *testing.T) {
	b := vatBook(t, yes(), tax.Income{Date: day(2026, time.December, 15), Amount: 10_500, VAT: 500}, tax.Income{Date: day(2026, time.December, 14), Amount: 10_500, VAT: 500})
	c := b.Compute(2026, tax.PeriodYear)
	if c.VATExcluded != 500 || c.Income != 10_000 || c.IncomeWithVAT != 10_500 {
		t.Errorf("в расчёт идёт только день данных и раньше: %+v", c)
	}
}

func TestAdvancesAreCalculatedFromTheIncomeWithoutVAT(t *testing.T) {
	b := vatBook(t, yes(),
		tax.Income{Date: day(2026, time.February, 1), Amount: 106_000, VAT: 6_000},
		tax.Income{Date: day(2026, time.May, 1), Amount: 53_000, VAT: 3_000})
	rows := b.Year(2026)
	if rows[0].Increment != 6_000 || rows[1].Increment != 3_000 { // 6% от 100 000 и от 50 000
		t.Errorf("авансы %d и %d", rows[0].Increment, rows[1].Increment)
	}
	if rows[1].Income != 150_000 || rows[1].IncomeWithVAT != 159_000 {
		t.Errorf("полугодие: %+v", rows[1].Calc)
	}
}

func TestIncomeExpenseRegimeAlsoTakesVATOut(t *testing.T) {
	p := period(day(2026, time.January, 1), models.TaxRegimeUSNIncomeExpense, 1500, 100)
	p.VATPayer = yes()
	b := tax.Book{Periods: mustTimeline(t, p), AsOf: day(2026, time.December, 14),
		Incomes: []tax.Income{{Date: day(2026, time.February, 1), Amount: 122_000, VAT: 22_000}}}
	c := b.Compute(2026, tax.PeriodYear)
	if c.Income != 100_000 || c.MinTax != 1_000 || c.Tax != 15_000 {
		t.Errorf("доход %d, минимальный налог %d, налог %d", c.Income, c.MinTax, c.Tax)
	}
}

func TestVATQuestionNamesTheExcludedSum(t *testing.T) {
	b := vatBook(t, yes(), tax.Income{Date: day(2026, time.February, 1), Amount: 105_000, VAT: 5_000})
	q := tax.Questions(b.QuestionFacts(b.Compute(2026, tax.PeriodYear)))
	var ids []string
	for _, x := range q {
		ids = append(ids, x.ID)
		if x.ID == tax.QVATExcluded && (!strings.Contains(x.Text, "50") || x.Amount != 5_000) {
			t.Errorf("текст %q, сумма %d", x.Text, x.Amount)
		}
	}
	if !slices.Contains(ids, tax.QVATExcluded) || slices.Contains(ids, tax.QVATIncluded) {
		t.Errorf("вопросы %v: исключённый НДС называется, предупреждения «НДС включён» нет", ids)
	}
}

func TestVATQuestionWarnsOnlyWhenAPayerHasNoVATInTheData(t *testing.T) {
	b := vatBook(t, yes(), tax.Income{Date: day(2026, time.February, 1), Amount: 105_000})
	var ids []string
	for _, x := range tax.Questions(b.QuestionFacts(b.Compute(2026, tax.PeriodYear))) {
		ids = append(ids, x.ID)
	}
	if !slices.Contains(ids, tax.QVATIncluded) || slices.Contains(ids, tax.QVATExcluded) {
		t.Errorf("вопросы %v", ids)
	}
	b = vatBook(t, no(), tax.Income{Date: day(2026, time.February, 1), Amount: 105_000, VAT: 5_000})
	for _, x := range tax.Questions(b.QuestionFacts(b.Compute(2026, tax.PeriodYear))) {
		if x.ID == tax.QVATIncluded || x.ID == tax.QVATExcluded {
			t.Errorf("не плательщику строка про НДС не нужна: %v", x.ID)
		}
	}
}

func TestWithoutAPeriodHistoryVATStaysInTheIncome(t *testing.T) { // TV5
	b := tax.Book{Profile: tax.Profile{RateBps: 500, MinTaxBps: 100}, AsOf: day(2026, time.December, 14),
		Incomes: []tax.Income{{Date: day(2026, time.February, 1), Amount: 105_000, VAT: 5_000}}}
	c := b.Compute(2026, tax.PeriodYear)
	if c.Income != 105_000 || c.VATExcluded != 0 {
		t.Errorf("статус НДС неизвестен: доход %d, НДС %d", c.Income, c.VATExcluded)
	}
}
