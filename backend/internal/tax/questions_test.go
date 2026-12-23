package tax_test

import (
	"regexp"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/tax"
)

func ids(qs []tax.Question) []string {
	out := make([]string, len(qs))
	for i, q := range qs {
		out[i] = q.ID
	}
	return out
}

func has(qs []tax.Question, id string) *tax.Question {
	for i := range qs {
		if qs[i].ID == id {
			return &qs[i]
		}
	}
	return nil
}

func TestQuestionsMinimalClientHasRateLossesAndAdvances(t *testing.T) {
	qs := tax.Questions(tax.QuestionFacts{RateBps: 500, MinTaxBps: 100})
	if got := strings.Join(ids(qs), ","); got != "rate_basis,previous_losses,advances" {
		t.Fatalf("список: %s", got)
	}
	for i, q := range qs {
		if q.Order != i {
			t.Errorf("порядок %s = %d, ждали %d", q.ID, q.Order, i)
		}
	}
}

func TestQuestionRateComesFromTheProfile(t *testing.T) {
	cases := []struct {
		rate, min int64
		want      string
	}{
		{500, 100, "Ставка 5% и минимальный налог 1% взяты из профиля клиента, региональная ставка не проверялась."},
		{600, 200, "Ставка 6% и минимальный налог 2% взяты из профиля клиента, региональная ставка не проверялась."},
		{750, 100, "Ставка 7,5% и минимальный налог 1% взяты из профиля клиента, региональная ставка не проверялась."},
	}
	for _, c := range cases {
		q := has(tax.Questions(tax.QuestionFacts{RateBps: c.rate, MinTaxBps: c.min}), tax.QRateBasis)
		if q == nil || q.Text != c.want {
			t.Errorf("ставка %d/%d: %+v", c.rate, c.min, q)
		}
	}
}

// Условия каждой строки: ровно на границе «сумма больше нуля» строка включается, при нуле нет.
func TestQuestionConditionsAndBoundaries(t *testing.T) {
	base := tax.QuestionFacts{RateBps: 500, MinTaxBps: 100}
	type step struct {
		name string
		set  func(f *tax.QuestionFacts, on bool)
		id   string
	}
	steps := []step{
		{"без категории", func(f *tax.QuestionFacts, on bool) { f.ReviewKopecks = map[bool]int64{true: 1, false: 0}[on] }, tax.QReviewPayments},
		{"категории «спросить»", func(f *tax.QuestionFacts, on bool) { f.UndecidedKopecks = map[bool]int64{true: 1, false: 0}[on] }, tax.QUndecided},
		{"товар", func(f *tax.QuestionFacts, on bool) { f.GoodsKopecks = map[bool]int64{true: 1, false: 0}[on] }, tax.QGoodsPurchase},
		{"налоги и взносы", func(f *tax.QuestionFacts, on bool) { f.DuesKopecks = map[bool]int64{true: 1, false: 0}[on] }, tax.QTaxesAndDues},
		{"прочие движения", func(f *tax.QuestionFacts, on bool) { f.OtherMovements = on }, tax.QOtherMovements},
		{"выплаты собственнику", func(f *tax.QuestionFacts, on bool) { f.OwnerPayouts = on }, tax.QOtherMovements},
	}
	for _, s := range steps {
		off, on := base, base
		s.set(&off, false)
		s.set(&on, true)
		if has(tax.Questions(off), s.id) != nil {
			t.Errorf("%s: строка есть без причины", s.name)
		}
		if has(tax.Questions(on), s.id) == nil {
			t.Errorf("%s: строки нет при причине", s.name)
		}
	}
}

func TestQuestionReviewPaymentsNamesTheSum(t *testing.T) {
	q := has(tax.Questions(tax.QuestionFacts{RateBps: 500, MinTaxBps: 100, ReviewKopecks: 123_456_00}), tax.QReviewPayments)
	if q == nil || q.Text != "Платежи без категории на "+format.Rubles(123_456_00)+" не приняты в расходы." || q.Amount != 123_456_00 || q.Importance != tax.ImportanceAttention {
		t.Fatalf("строка: %+v", q)
	}
}

func TestQuestionOtherMovementsNamesOnlyWhatThereIs(t *testing.T) {
	f := tax.QuestionFacts{RateBps: 500, MinTaxBps: 100}
	f.OtherMovements = true
	a := has(tax.Questions(f), tax.QOtherMovements).Text
	f.OwnerPayouts = true
	b := has(tax.Questions(f), tax.QOtherMovements).Text
	f.OtherMovements = false
	c := has(tax.Questions(f), tax.QOtherMovements).Text
	if !strings.HasPrefix(a, "Прочие движения денег (займы, взносы собственника, основные средства) в расходы") || strings.Contains(a, "выплаты") {
		t.Errorf("только прочие: %q", a)
	}
	if !strings.Contains(b, "Прочие движения денег") || !strings.Contains(b, "и выплаты собственнику в расходы не приняты") {
		t.Errorf("обе: %q", b)
	}
	if c != "Выплаты собственнику в расходы не приняты." {
		t.Errorf("только выплаты: %q", c)
	}
}

// Пустой список бывает только у вспомогательной функции: в продукте всегда есть строки про ставку, убытки и авансы.
func TestNoQuestionsHelper(t *testing.T) {
	q := tax.NoQuestions()
	if len(q) != 1 || q[0].Text != "Допущений для проверки не выявлено." || q[0].ID != tax.QNothingToVerify {
		t.Fatalf("%+v", q)
	}
	if len(tax.QuestionsOrNone(tax.QuestionFacts{})) == 0 {
		t.Fatal("в продукте список не бывает пустым")
	}
	for _, f := range []tax.QuestionFacts{{}, {RateBps: 500}, {ReviewKopecks: 1, GoodsKopecks: 1, DuesKopecks: 1, OtherMovements: true, OwnerPayouts: true}} {
		if has(tax.QuestionsOrNone(f), tax.QNothingToVerify) != nil {
			t.Errorf("строка пустого списка попала в продукт: %+v", f)
		}
	}
}

func TestQuestionFactsReadThePeriod(t *testing.T) {
	d := func(m time.Month, day int) time.Time { return time.Date(2026, m, day, 0, 0, 0, 0, time.UTC) }
	b := tax.Book{
		Profile: tax.Profile{RateBps: 600, MinTaxBps: 200},
		AsOf:    d(time.June, 15),
		Incomes: []tax.Income{{Date: d(time.February, 1), Amount: 1_000_000_00}},
		Expenses: []tax.Expense{
			{Date: d(time.February, 2), Category: "Закупка товара", Amount: 100},
			{Date: d(time.February, 3), Category: "Налоги и взносы", Amount: 200},
			{Date: d(time.February, 4), Category: "", Amount: 300},
			{Date: d(time.February, 5), Category: tax.ReviewCategory, Amount: 400},
			{Date: d(time.May, 5), Category: "Аренда", Amount: 50},
		},
		Movements: []tax.Movement{
			{Month: d(time.April, 1), Kind: tax.MovementOther, Amount: 5},
			{Month: d(time.April, 1), Kind: tax.MovementOwnerPayout, Amount: 0},
			{Month: d(time.July, 1), Kind: tax.MovementOwnerPayout, Amount: 9},
		},
	}
	// платёж категории «Основные средства» не расход режима: это тоже причина строки про прочие движения
	fa := tax.Book{AsOf: d(time.June, 1), Expenses: []tax.Expense{{Date: d(time.February, 1), Category: tax.CategoryFixedAssets, Amount: 100}}}
	if f := fa.QuestionFacts(fa.Compute(2026, tax.PeriodQ1)); !f.OtherMovements || f.OwnerPayouts {
		t.Errorf("основные средства: %+v", f)
	}
	q1 := b.QuestionFacts(b.Compute(2026, tax.PeriodQ1))
	if q1.GoodsKopecks != 100 || q1.DuesKopecks != 200 || q1.ReviewKopecks != 700 || q1.OtherMovements || q1.OwnerPayouts {
		t.Errorf("1 квартал: %+v", q1)
	}
	h1 := b.QuestionFacts(b.Compute(2026, tax.PeriodH1))
	if !h1.OtherMovements || h1.OwnerPayouts || h1.RateBps != 600 || h1.MinTaxBps != 200 {
		t.Errorf("полугодие: %+v", h1)
	}
	// выплата в июле лежит после даты данных (15 июня) и после конца полугодия: в год она не попадает до даты данных
	year := b.QuestionFacts(b.Compute(2026, tax.PeriodYear))
	if year.OwnerPayouts {
		t.Errorf("движение после даты данных попало в расчёт: %+v", year)
	}
	// нулевая сумма движения не считается движением
	zero := tax.Book{AsOf: d(time.June, 1), Movements: []tax.Movement{{Month: d(time.January, 1), Kind: tax.MovementOwnerPayout}}}
	if zero.QuestionFacts(zero.Compute(2026, tax.PeriodQ1)).OwnerPayouts {
		t.Error("нулевое движение сработало")
	}
}

// В шаблонах нет вписанных цифр: числа приходят только подстановкой.
func TestQuestionTemplatesHaveNoLiteralNumbers(t *testing.T) {
	digit := regexp.MustCompile(`[0-9]`)
	for id, text := range tax.QuestionTemplates() {
		if digit.MatchString(text) {
			t.Errorf("%s: в шаблоне вписана цифра: %q", id, text)
		}
	}
	for _, id := range []string{tax.QRateBasis, tax.QReviewPayments, tax.QOtherMovements} {
		if !strings.Contains(tax.QuestionTemplates()[id], "{") {
			t.Errorf("%s: у шаблона нет подстановки", id)
		}
	}
}

// Вопрос про смену условий говорит правду о правиле расчёта: налоговый период год, условия на конец периода, авансы засчитываются; старого
// «посчитан по частям» в тексте нет.
func TestProfileChangedQuestionDescribesTheYearRule(t *testing.T) {
	text := tax.QuestionTemplates()[tax.QProfileChanged]
	for _, want := range []string{"налоговый период это год", "на конец периода", "авансы прошлых кварталов по новой ставке не пересчитываются", "засчитываются"} {
		if !strings.Contains(text, want) {
			t.Errorf("в тексте нет %q: %s", want, text)
		}
	}
	for _, old := range []string{"по частям", "убытки между частями"} {
		if strings.Contains(text, old) {
			t.Errorf("в тексте осталось прежнее правило %q: %s", old, text)
		}
	}
}

func TestQuestionUndecidedNamesTheSumAndIsAnAttentionLine(t *testing.T) {
	q := has(tax.Questions(tax.QuestionFacts{RateBps: 500, MinTaxBps: 100, UndecidedKopecks: 42_000_00}), tax.QUndecided)
	if q == nil || q.Text != "Платежи категорий, принятие которых в расходы не решено, на "+format.Rubles(42_000_00)+" в расходы не приняты: подтвердите у бухгалтера." ||
		q.Amount != 42_000_00 || q.Importance != tax.ImportanceAttention {
		t.Fatalf("строка: %+v", q)
	}
	// у режима «доходы» расходы налог не уменьшают, строки про категории расходов нет
	if has(tax.Questions(tax.QuestionFacts{Regime: models.TaxRegimeUSNIncome, RateBps: 600, UndecidedKopecks: 42_000_00}), tax.QUndecided) != nil {
		t.Error("у «доходов» строки про расходы нет")
	}
}
