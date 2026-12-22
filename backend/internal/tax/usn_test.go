package tax_test

import (
	"testing"
	"time"

	"assistant-backend/internal/tax"
)

func rub(v int64) int64 { return v * 100 }

func day(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 0, 0, 0, 0, time.UTC) }

// Книга с известным ответом: цифры в комментариях посчитаны руками.
func book() tax.Book {
	return tax.Book{
		Profile: tax.DefaultProfile(),
		AsOf:    day(2026, time.December, 14),
		Incomes: []tax.Income{
			{Date: day(2026, time.January, 10), Amount: rub(1_000_000)},
			{Date: day(2026, time.April, 5), Amount: rub(2_000_000)},
			{Date: day(2026, time.July, 7), Amount: rub(1_500_000)},
			{Date: day(2026, time.October, 9), Amount: rub(500_000)},
			{Date: day(2025, time.December, 30), Amount: rub(9_999_999)}, // прошлый год не входит
			{Date: day(2026, time.December, 20), Amount: rub(8_888_888)}, // позже даты данных не входит
		},
		Expenses: []tax.Expense{
			{day(2025, time.December, 31), "Аренда", rub(8_000_000)}, // прошлый год не входит
			{day(2026, time.January, 12), "Аренда", rub(300_000)},
			{day(2026, time.January, 15), "Закупка товара", rub(400_000)},
			{day(2026, time.January, 20), "Требует проверки", rub(50_000)},
			{day(2026, time.January, 21), "Основные средства", rub(70_000)}, // нет в таблице допустимости
			{day(2026, time.April, 10), "Зарплата", rub(600_000)},
			{day(2026, time.July, 12), "Реклама", rub(100_000)},
			{day(2026, time.October, 12), "Аренда", rub(200_000)},
		},
	}
}

func TestCumulativeQuarters(t *testing.T) {
	rows := book().Year(2026)
	want := []struct {
		key                          string
		income, accepted, base, taxv int64
		min, pay, inc                int64
		status                       string
	}{
		// 1 кв.: доходы 1 000 000, принято 300 000 + 400 000, база 300 000, 5% = 15 000, минимум 1% = 10 000
		{tax.PeriodQ1, rub(1_000_000), rub(700_000), rub(300_000), rub(15_000), rub(10_000), rub(15_000), rub(15_000), tax.StatusClosed},
		// полугодие: доходы 3 000 000, принято 1 300 000, база 1 700 000, 85 000; аванс — разница с первым кварталом
		{tax.PeriodH1, rub(3_000_000), rub(1_300_000), rub(1_700_000), rub(85_000), rub(30_000), rub(85_000), rub(70_000), tax.StatusClosed},
		// 9 месяцев: доходы 4 500 000, принято 1 400 000, база 3 100 000, 155 000
		{tax.PeriodM9, rub(4_500_000), rub(1_400_000), rub(3_100_000), rub(155_000), rub(45_000), rub(155_000), rub(70_000), tax.StatusClosed},
		// год по данным на 14 декабря: доходы 5 000 000, принято 1 600 000, база 3 400 000, 170 000
		{tax.PeriodYear, rub(5_000_000), rub(1_600_000), rub(3_400_000), rub(170_000), rub(50_000), rub(170_000), rub(15_000), tax.StatusPartial},
	}
	if len(rows) != len(want) {
		t.Fatalf("строк %d", len(rows))
	}
	for i, w := range want {
		g := rows[i]
		if g.Key != w.key || g.Income != w.income || g.Accepted != w.accepted || g.Base != w.base || g.Tax != w.taxv || g.MinTax != w.min ||
			g.ToPay != w.pay || g.Increment != w.inc || g.Status != w.status || g.MinApplies {
			t.Errorf("%s: %+v", w.key, g)
		}
	}
	if !rows[3].Partial || rows[0].Partial {
		t.Errorf("неполный только год: %v %v", rows[0].Partial, rows[3].Partial)
	}
}

func TestExcludedAreShownAndNeverAccepted(t *testing.T) {
	c := book().Compute(2026, tax.PeriodQ1)
	if len(c.Included) != 2 || c.Included[0].Category != "Закупка товара" || c.Included[1].Category != "Аренда" {
		t.Fatalf("принято: %+v", c.Included)
	}
	if len(c.Excluded) != 2 || c.Excluded[0].Category != "Основные средства" || c.Excluded[0].Amount != rub(70_000) ||
		c.Excluded[1].Category != "Требует проверки" || c.Excluded[1].Amount != rub(50_000) {
		t.Fatalf("не принято: %+v", c.Excluded)
	}
	if c.ExpensesTotal != rub(820_000) || c.ExpensesTotal != c.Accepted+rub(120_000) {
		t.Fatalf("всего %d, принято %d", c.ExpensesTotal, c.Accepted)
	}
	// «Требует проверки» не принимается, даже если её вписали в таблицу допустимости
	b := book()
	b.Deductible = []string{"Аренда", "Требует проверки"}
	c = b.Compute(2026, tax.PeriodQ1)
	if c.Accepted != rub(300_000) {
		t.Fatalf("принято %d: категория без статьи не должна приниматься", c.Accepted)
	}
	// платёж без категории показан как «Требует проверки»
	b = book()
	b.Expenses = append(b.Expenses, tax.Expense{Date: day(2026, time.February, 1), Category: "", Amount: rub(1_000)})
	c = b.Compute(2026, tax.PeriodQ1)
	found := false
	for _, l := range c.Excluded {
		found = found || (l.Category == "Требует проверки" && l.Amount == rub(51_000))
	}
	if !found {
		t.Fatalf("без категории: %+v", c.Excluded)
	}
}

// Налог периода считается от нарастающих итогов, а не суммой кварталов.
func TestTaxIsCumulativeNotSumOfQuarters(t *testing.T) {
	b := tax.Book{Profile: tax.DefaultProfile(), AsOf: day(2026, time.September, 30),
		Incomes: []tax.Income{{Date: day(2026, time.February, 1), Amount: rub(1_000_000)}},
		Expenses: []tax.Expense{
			{day(2026, time.February, 2), "Аренда", rub(500_000)}, // 1 кв.: база 500 000, налог 25 000
			{day(2026, time.May, 2), "Аренда", rub(400_000)},      // 2 кв. убыток: нарастающая база 100 000
		}}
	rows := b.Year(2026)
	q1, h1 := rows[0], rows[1]
	if q1.Tax != rub(25_000) || h1.Base != rub(100_000) || h1.Tax != rub(5_000) {
		t.Fatalf("q1 %+v, h1 %+v", q1.Calc, h1.Calc)
	}
	// минимальный налог за полугодие 1% × 1 000 000 = 10 000 больше расчётного 5 000
	if h1.MinTax != rub(10_000) || h1.ToPay != rub(10_000) || !h1.MinApplies {
		t.Fatalf("минимальный налог: %+v", h1.Calc)
	}
	// прирост не бывает отрицательным: к уплате за полугодие 10 000 меньше, чем за квартал (25 000)
	if h1.Increment != 0 {
		t.Fatalf("прирост %d", h1.Increment)
	}
}

func TestZeroBaseLossAndMinimumTax(t *testing.T) {
	// убыток: база ноль, налог ноль, платится минимальный
	b := tax.Book{Profile: tax.DefaultProfile(), AsOf: day(2026, time.March, 31),
		Incomes:  []tax.Income{{Date: day(2026, time.January, 5), Amount: rub(1_000_000)}},
		Expenses: []tax.Expense{{day(2026, time.January, 6), "Закупка товара", rub(2_000_000)}}}
	c := b.Compute(2026, tax.PeriodQ1)
	if c.Base != 0 || c.Tax != 0 || c.MinTax != rub(10_000) || c.ToPay != rub(10_000) || !c.MinApplies {
		t.Fatalf("убыток: %+v", c)
	}
	// минимальный налог меньше расчётного: платится расчётный, признака нет
	b.Expenses = []tax.Expense{{day(2026, time.January, 6), "Закупка товара", rub(100_000)}}
	c = b.Compute(2026, tax.PeriodQ1)
	if c.Tax != rub(45_000) || c.ToPay != rub(45_000) || c.MinApplies {
		t.Fatalf("обычный случай: %+v", c)
	}
	// ровно поровну: признака «минимальный больше» нет
	b.Profile = tax.Profile{RateBps: 100, MinTaxBps: 100}
	b.Expenses = nil
	c = b.Compute(2026, tax.PeriodQ1)
	if c.Tax != c.MinTax || c.MinApplies {
		t.Fatalf("равенство: %+v", c)
	}
	// пустой год
	empty := tax.Book{Profile: tax.DefaultProfile(), AsOf: day(2026, time.December, 14)}
	if c := empty.Compute(2026, tax.PeriodYear); c.Income != 0 || c.ToPay != 0 || c.MinApplies || len(c.Included) != 0 {
		t.Fatalf("пустой год: %+v", c)
	}
}

func TestRoundingHalfUp(t *testing.T) {
	// база 333,33 ₽: 5% = 16,6665 ₽ = 1666,65 коп. → 1667 коп.; доходы 333,30 ₽, расходов нет: база 333,30 ₽, 5% = 1666,5 коп. → 1667
	for amount, want := range map[int64]int64{33_333: 1667, 33_330: 1667, 33_329: 1666} {
		b := tax.Book{Profile: tax.Profile{RateBps: 500, MinTaxBps: 0}, AsOf: day(2026, time.March, 31),
			Incomes: []tax.Income{{Date: day(2026, time.January, 5), Amount: amount}}}
		if got := b.Compute(2026, tax.PeriodQ1).Tax; got != want {
			t.Errorf("доход %d коп.: налог %d, ожидалось %d", amount, got, want)
		}
	}
}

func TestPeriodBoundariesAndReturns(t *testing.T) {
	b := tax.Book{Profile: tax.DefaultProfile(), AsOf: day(2026, time.December, 31),
		Incomes: []tax.Income{
			{Date: day(2026, time.March, 31), Amount: rub(100)}, // последний день 1 кв.
			{Date: day(2026, time.April, 1), Amount: rub(200)},  // первый день 2 кв.
			{Date: day(2026, time.January, 1), Amount: rub(10)}, // первый день года
		},
		Expenses: []tax.Expense{
			{day(2026, time.March, 31), "Аренда", rub(50)},
			{day(2026, time.March, 31), "Аренда", -rub(20)}, // возврат уменьшает принятое
		}}
	q1, h1 := b.Compute(2026, tax.PeriodQ1), b.Compute(2026, tax.PeriodH1)
	if q1.Income != rub(110) || h1.Income != rub(310) || q1.Accepted != rub(30) {
		t.Fatalf("q1 %+v, h1 %+v", q1, h1)
	}
	if got := tax.PeriodEnd(2026, tax.PeriodM9); !got.Equal(day(2026, time.September, 30)) {
		t.Fatalf("конец 9 месяцев %v", got)
	}
}

func TestStatuses(t *testing.T) {
	b := book()
	b.AsOf = day(2026, time.May, 15)
	got := []string{}
	for _, q := range b.Year(2026) {
		got = append(got, q.Status)
	}
	if got[0] != tax.StatusClosed || got[1] != tax.StatusPartial || got[2] != tax.StatusPartial || got[3] != tax.StatusPartial {
		t.Fatalf("статусы в мае: %v", got)
	}
	// следующий год ещё не начался
	for _, q := range b.Year(2027) {
		if q.Status != tax.StatusFuture || q.Increment != 0 {
			t.Fatalf("2027: %+v", q)
		}
	}
}

func TestEstimateForCalendarRows(t *testing.T) {
	b := book() // данные на 14 декабря 2026
	cases := []struct {
		name  string
		title string
		due   time.Time
		want  int64
		ok    bool
	}{
		{"аванс за 9 месяцев (октябрь, период закрыт)", tax.TitleAdvance, day(2026, time.October, 28), rub(70_000), true},
		{"аванс за полугодие", tax.TitleAdvance, day(2026, time.July, 28), rub(70_000), true},
		{"аванс за 1 квартал", tax.TitleAdvance, day(2026, time.April, 28), rub(15_000), true},
		{"аванс 2027: квартал ещё не закрыт — суммы нет", tax.TitleAdvance, day(2027, time.April, 28), 0, false},
		{"налог за год в марте: по данным на дату", tax.TitleYear, day(2027, time.March, 25), rub(15_000), true},
		{"неизвестный месяц аванса", tax.TitleAdvance, day(2026, time.May, 28), 0, false},
		{"чужое название", "Единый налоговый платёж", day(2026, time.October, 28), 0, false},
		{"год не в марте", tax.TitleYear, day(2027, time.April, 25), 0, false},
	}
	for _, c := range cases {
		got, ok := b.Estimate(c.title, c.due)
		if got != c.want || ok != c.ok {
			t.Errorf("%s: %d %v, ожидалось %d %v", c.name, got, ok, c.want, c.ok)
		}
	}
}

func TestTable(t *testing.T) {
	// таблица допустимости записана отдельно от кода: ровно эти двенадцать статей, без «Требует проверки»
	want := map[string]bool{"Закупка товара": true, "Материалы": true, "Аренда": true, "Зарплата": true, "Налоги и взносы": true,
		"Коммунальные услуги": true, "Связь и ПО": true, "Реклама": true, "Транспорт и логистика": true, "Банк и эквайринг": true,
		"Профессиональные услуги": true, "Прочее": true}
	if len(tax.DeductibleCategories) != len(want) {
		t.Fatalf("статей %d", len(tax.DeductibleCategories))
	}
	for _, c := range tax.DeductibleCategories {
		if !want[c] {
			t.Errorf("лишняя статья %q", c)
		}
	}
	if tax.Disclaimer == "" || !tax.ValidPeriod("h1") || tax.ValidPeriod("q2") {
		t.Fatalf("оговорка %q", tax.Disclaimer)
	}
}

// Концы периодов включаются, следующий день уже в следующий период: 30 июня и 30 сентября, как 31 марта.
func TestEveryPeriodEndIsInclusive(t *testing.T) {
	b := tax.Book{Profile: tax.DefaultProfile(), AsOf: day(2026, time.December, 31),
		Incomes: []tax.Income{
			{Date: day(2026, time.March, 31), Amount: rub(1)}, {Date: day(2026, time.April, 1), Amount: rub(10)},
			{Date: day(2026, time.June, 30), Amount: rub(100)}, {Date: day(2026, time.July, 1), Amount: rub(1_000)},
			{Date: day(2026, time.September, 30), Amount: rub(10_000)}, {Date: day(2026, time.October, 1), Amount: rub(100_000)},
			{Date: day(2026, time.December, 31), Amount: rub(1_000_000)},
		},
		Expenses: []tax.Expense{
			{day(2026, time.June, 30), "Аренда", rub(7)}, {day(2026, time.July, 1), "Аренда", rub(70)},
			{day(2026, time.September, 30), "Аренда", rub(700)}, {day(2026, time.October, 1), "Аренда", rub(7_000)},
		}}
	want := map[string][2]int64{
		tax.PeriodQ1: {rub(1), 0}, tax.PeriodH1: {rub(111), rub(7)}, tax.PeriodM9: {rub(11_111), rub(777)}, tax.PeriodYear: {rub(1_111_111), rub(7_777)},
	}
	for key, w := range want {
		c := b.Compute(2026, key)
		if c.Income != w[0] || c.Accepted != w[1] {
			t.Errorf("%s: доходы %d, принято %d; ожидалось %d и %d", key, c.Income, c.Accepted, w[0], w[1])
		}
	}
}

// Статьи с равной суммой идут по названию, большие суммы первыми.
func TestLinesOrder(t *testing.T) {
	b := tax.Book{Profile: tax.DefaultProfile(), AsOf: day(2026, time.March, 31),
		Expenses: []tax.Expense{
			{day(2026, time.January, 5), "Яблоки", rub(5)}, {day(2026, time.January, 5), "Арбузы", rub(5)},
			{day(2026, time.January, 5), "Бананы", rub(9)}, {day(2026, time.January, 5), "Аренда", rub(1)},
		}}
	c := b.Compute(2026, tax.PeriodQ1)
	got := []string{}
	for _, l := range c.Excluded {
		got = append(got, l.Category)
	}
	if len(got) != 3 || got[0] != "Бананы" || got[1] != "Арбузы" || got[2] != "Яблоки" {
		t.Fatalf("не принято: %v", got)
	}
	if len(c.Included) != 1 || c.Included[0].Category != "Аренда" {
		t.Fatalf("принято: %+v", c.Included)
	}
}

func TestKindOf(t *testing.T) {
	for title, want := range map[string]string{
		"Единый налоговый платёж": tax.KindPayment, "Аванс по УСН": tax.KindPayment, "Налог по УСН за год и декларация": tax.KindPayment,
		"Уведомление об исчисленных налогах и взносах": tax.KindReport, "6-НДФЛ и расчёт по страховым взносам": tax.KindReport, "что-то новое": tax.KindReport,
	} {
		if got := tax.KindOf(title); got != want {
			t.Errorf("%q: %s, ожидалось %s", title, got, want)
		}
	}
}

// Строка с известной суммой это платёж, как бы она ни называлась: у отчётов и уведомлений суммы нет; без суммы решает название.
func TestKindOfRow(t *testing.T) {
	cases := []struct {
		title string
		sum   bool
		want  string
	}{
		{"РСВ и 6-НДФЛ за 9 месяцев", false, tax.KindReport},
		{"ЕНП: НДФЛ и страховые взносы за сентябрь", true, tax.KindPayment},
		{"Авансовый платёж по УСН за 9 месяцев", true, tax.KindPayment},
		{tax.TitleAdvance, false, tax.KindPayment},
		{"Единый налоговый платёж", false, tax.KindPayment},
		{"Уведомление об исчисленных суммах", false, tax.KindReport},
	}
	for _, c := range cases {
		if got := tax.KindOfRow(c.title, c.sum); got != c.want {
			t.Errorf("%q (сумма %v): %s, ждали %s", c.title, c.sum, got, c.want)
		}
	}
}
