package messages_test

import (
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/control"
	"assistant-backend/internal/format"
	"assistant-backend/internal/messages"
	"assistant-backend/internal/tax"
)

func d(m time.Month, day int) time.Time { return time.Date(2026, m, day, 0, 0, 0, 0, time.UTC) }

type company struct {
	name     string
	book     tax.Book
	period   string
	expenses *messages.ExpensesFacts
	// wantTax — ожидаемый набор налоговых сообщений (по порядку показа); wantExpenses — есть ли баннер «без категории».
	wantTax      []string
	wantExpenses bool
	// mustContain и mustNot — подстроки, которые обязаны быть (или не должны) в тексте всех сообщений клиента вместе.
	mustContain []string
	mustNot     []string
}

func spend(cat string, amount int64) tax.Expense {
	return tax.Expense{Date: d(time.February, 10), Category: cat, Amount: amount}
}

func baseBook(rate, min int64, exp ...tax.Expense) tax.Book {
	return tax.Book{
		Profile: tax.Profile{RateBps: rate, MinTaxBps: min}, AsOf: d(time.June, 20),
		Incomes:  []tax.Income{{Date: d(time.February, 1), Amount: 900_000_00}, {Date: d(time.May, 3), Amount: 300_000_00}},
		Expenses: exp,
	}
}

var companies = []company{
	{
		name:    "услуги: без товара, без кассы, без платежей без категории",
		book:    baseBook(500, 100, spend("Аренда", 60_000_00), spend("Зарплата", 200_000_00)),
		period:  tax.PeriodYear,
		wantTax: []string{"tax.rate_basis", "tax.previous_losses", "tax.advances"},
		mustNot: []string{"Закупка товара", "Налоги и взносы", "без категории", "Прочие движения", "Выплаты собственнику"},
	},
	{
		name:    "торговля: закупка товара есть",
		book:    baseBook(500, 100, spend("Закупка товара", 400_000_00), spend("Аренда", 60_000_00)),
		period:  tax.PeriodYear,
		wantTax: []string{"tax.goods_purchase", "tax.rate_basis", "tax.previous_losses", "tax.advances"},
		mustNot: []string{"без категории"},
	},
	{
		name:        "ставка 6% и минимальный налог 2%",
		book:        baseBook(600, 200, spend("Аренда", 10_000_00)),
		period:      tax.PeriodYear,
		wantTax:     []string{"tax.rate_basis", "tax.previous_losses", "tax.advances"},
		mustContain: []string{"Ставка 6% и минимальный налог 2%"},
		mustNot:     []string{"5%", "1%"},
	},
	{
		name:        "дробная ставка 7,5%",
		book:        baseBook(750, 100, spend("Аренда", 10_000_00)),
		period:      tax.PeriodYear,
		wantTax:     []string{"tax.rate_basis", "tax.previous_losses", "tax.advances"},
		mustContain: []string{"Ставка 7,5% и минимальный налог 1%"},
	},
	{
		name:         "платежи без категории: строка налогов и баннер «Расходов»",
		book:         baseBook(500, 100, spend("Аренда", 60_000_00), spend(tax.ReviewCategory, 150_000_00)),
		period:       tax.PeriodYear,
		expenses:     &messages.ExpensesFacts{Period: "all", ShareBps: 4150, TotalKopecks: 150_000_00},
		wantTax:      []string{"tax.review_payments", "tax.rate_basis", "tax.previous_losses", "tax.advances"},
		wantExpenses: true,
		mustContain:  []string{"Платежи без категории на " + format.Rubles(150_000_00) + " не приняты в расходы.", "42% расходов без категории"},
	},
	{
		name:     "платежи без категории меньше порога баннера (0,5%): баннера нет, строка налогов есть",
		book:     baseBook(500, 100, spend("Аренда", 6_000_000_00), spend("", 1_00)),
		period:   tax.PeriodYear,
		expenses: &messages.ExpensesFacts{Period: "all", ShareBps: 50, TotalKopecks: 1_00},
		wantTax:  []string{"tax.review_payments", "tax.rate_basis", "tax.previous_losses", "tax.advances"},
	},
	{
		name:    "налоги и взносы единым платежом",
		book:    baseBook(500, 100, spend("Налоги и взносы", 30_000_00)),
		period:  tax.PeriodYear,
		wantTax: []string{"tax.taxes_and_dues", "tax.rate_basis", "tax.previous_losses", "tax.advances"},
	},
	{
		name: "займы и выплаты собственнику",
		book: func() tax.Book {
			b := baseBook(500, 100, spend("Аренда", 60_000_00))
			b.Movements = []tax.Movement{{Month: d(time.March, 1), Kind: tax.MovementOther, Amount: 1_000_00}, {Month: d(time.April, 1), Kind: tax.MovementOwnerPayout, Amount: 2_000_00}}
			return b
		}(),
		period:      tax.PeriodYear,
		wantTax:     []string{"tax.rate_basis", "tax.other_movements", "tax.previous_losses", "tax.advances"},
		mustContain: []string{"Прочие движения денег (займы, взносы собственника, основные средства) и выплаты собственнику в расходы не приняты."},
	},
	{
		name: "несколько счетов и магазинов: набор тот же, что у услуг (счета и магазины в факты не входят)",
		book: func() tax.Book {
			b := baseBook(500, 100, spend("Аренда", 60_000_00))
			b.Incomes = append(b.Incomes, tax.Income{Date: d(time.March, 3), Amount: 10_000_00}, tax.Income{Date: d(time.March, 4), Amount: 20_000_00})
			return b
		}(),
		period:  tax.PeriodYear,
		wantTax: []string{"tax.rate_basis", "tax.previous_losses", "tax.advances"},
	},
	{
		name: "период 1 квартал: май не входит, платежи без категории мая не попадают",
		book: func() tax.Book {
			b := baseBook(500, 100, spend("Аренда", 60_000_00))
			b.Expenses = append(b.Expenses, tax.Expense{Date: d(time.May, 5), Category: tax.ReviewCategory, Amount: 999_00})
			return b
		}(),
		period:  tax.PeriodQ1,
		wantTax: []string{"tax.rate_basis", "tax.previous_losses", "tax.advances"},
		mustNot: []string{"без категории"},
	},
}

// Набор «другая компания»: у каждой синтетической компании свой набор сообщений, и ни один текст не утверждает того, чего в её данных нет.
func TestOtherCompaniesGetTheirOwnMessages(t *testing.T) {
	for _, c := range companies {
		f := messages.Facts{TaxPeriod: c.period, Expenses: c.expenses}
		f.TaxQuestions = tax.QuestionsOrNone(c.book.QuestionFacts(c.book.Compute(2026, c.period)))
		gotTax := ids(messages.Compute(messages.ScreenTaxUsn, f))
		if strings.Join(gotTax, ",") != strings.Join(c.wantTax, ",") {
			t.Errorf("%s: налоги %v, ждали %v", c.name, gotTax, c.wantTax)
		}
		exp := messages.Compute(messages.ScreenExpenses, f)
		if (len(exp) > 0) != c.wantExpenses {
			t.Errorf("%s: баннер расходов %v, ждали %v", c.name, exp, c.wantExpenses)
		}
		var all []string
		for _, m := range append(messages.Compute(messages.ScreenTaxUsn, f), exp...) {
			all = append(all, m.Text)
		}
		text := strings.Join(all, "\n")
		for _, s := range c.mustContain {
			if !strings.Contains(text, s) {
				t.Errorf("%s: нет %q в\n%s", c.name, s, text)
			}
		}
		for _, s := range c.mustNot {
			if strings.Contains(text, s) {
				t.Errorf("%s: лишнее %q в\n%s", c.name, s, text)
			}
		}
	}
}

// Без данных ничего не утверждается: пустые факты дают пустые списки на всех экранах, кроме вопросов налогов (их строит профиль).
func TestNoFactsNoMessages(t *testing.T) {
	for _, s := range []string{messages.ScreenExpenses, messages.ScreenControl, messages.ScreenMoney, messages.ScreenOverview, messages.ScreenTax, messages.ScreenTaxUsn} {
		if got := messages.Compute(s, messages.Facts{}); len(got) != 0 {
			t.Errorf("%s: %+v", s, got)
		}
	}
}

// Факты чата у разных компаний: только сообщения с признаком Chat (кассовый разрыв, расходы без категории), по важности; налоговые
// допущения, находки «Контроля» и сроки в факты чата не входят, как бы много их ни было.
func TestChatFactsOfOtherCompanies(t *testing.T) {
	asOf := time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)
	gap := &messages.CashGapFacts{Gap: true, Text: "Возможен кассовый разрыв с 3 февраля, до −10 ₽.", Sum: 10}
	banner := &messages.ExpensesFacts{Period: "p", ShareBps: 450, TotalKopecks: 300_00}
	tiny := &messages.ExpensesFacts{Period: "p", ShareBps: 99, TotalKopecks: 1_00}
	qs := tax.Questions(tax.QuestionFacts{RateBps: 500, MinTaxBps: 100, ReviewKopecks: 1})
	cases := []struct {
		name  string
		facts messages.Facts
		want  []string
	}{
		{"разрыв и расходы без категории", messages.Facts{CashGap: gap, Expenses: banner}, []string{"money.cash_gap", "expenses.uncategorized"}},
		{"только расходы без категории", messages.Facts{Expenses: banner}, []string{"expenses.uncategorized"}},
		{"только разрыв", messages.Facts{CashGap: gap}, []string{"money.cash_gap"}},
		{"расходов без категории меньше порога", messages.Facts{Expenses: tiny}, nil},
		{"ничего не сработало", messages.Facts{}, nil},
		{
			"налоги, находки и сроки в чат не идут",
			messages.Facts{
				TaxQuestions: qs, TaxPeriod: "year", AsOf: asOf, Deadlines: []messages.DeadlineFact{{Title: "Срок", Due: asOf}},
				Findings: []control.Finding{{ID: "overdue_payables", Key: "k", Importance: "important", Title: "Т", Headline: "Г"}},
			},
			nil,
		},
	}
	screens := []string{messages.ScreenMoney, messages.ScreenExpenses, messages.ScreenTax, messages.ScreenTaxUsn, messages.ScreenControl, messages.ScreenDeadlines, messages.ScreenOverview}
	for _, c := range cases {
		var all []messages.Message
		for _, s := range screens {
			all = append(all, messages.Compute(s, c.facts)...)
		}
		got := ids(messages.ChatFacts(messages.Sort(messages.Dedup(all))))
		if strings.Join(got, ",") != strings.Join(c.want, ",") {
			t.Errorf("%s: факты чата %v, ждали %v", c.name, got, c.want)
		}
	}
}
