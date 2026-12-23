package import1c

import (
	"strings"
	"testing"
)

// Выдуманная книга: розничная выручка с видом деятельности без слова «розн», бензин по трём путям (прямая оплата, начисление поставщику, возврат),
// статья с общим правилом («Аренда») и статья, которой нет нигде («Сувениры»).
func rulesBook() []Entry {
	return book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(100000)},
		ent{date: "2023-01-10", dt: "50.01", kt: "90.01.1", kop: rub(300), sk: [3]string{"Торговля товарами"}},
		ent{date: "2023-01-11", dt: "50.01", kt: "90.01.1", kop: rub(200), sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-02-01", dt: "44.01", kt: "51", kop: rub(50), sd: [3]string{"Бензин АИ-92"}},
		ent{date: "2023-02-02", dt: "44.01", kt: "51", kop: rub(60), sd: [3]string{"бензин"}},
		ent{date: "2023-02-03", dt: "44.01", kt: "51", kop: rub(70), sd: [3]string{"Аренда помещения"}},
		ent{date: "2023-02-04", dt: "44.01", kt: "51", kop: rub(80), sd: [3]string{"Сувениры"}},
		ent{date: "2023-02-05", dt: "44.01", kt: "51", kop: rub(90), sd: [3]string{"Сувениры"}},
		// начисление поставщику по статье «Бензин», затем оплата со счёта 60
		ent{date: "2023-02-06", dt: "44.01", kt: "60.01", kop: rub(40), sd: [3]string{"Бензин оптом"}, sk: [3]string{supA, "Д", "П1"}},
		ent{date: "2023-02-07", dt: "60.01", kt: "51", kop: rub(40), sd: [3]string{supA, "Д", "П1"}},
		// возврат по статье «Бензин» (сторнирующая проводка: Дт 51, Кт 44)
		ent{date: "2023-02-08", dt: "51", kt: "44.01", kop: rub(5), sk: [3]string{"Бензин АИ-92"}},
	)
}

const fuelRules = `{"version":1,"categories":[{"name":"Топливо","deductible":"yes"}],
 "expense_articles":[{"contains":"бензин","category":"Топливо"}],
 "income_activities":[{"contains":"торговля товарами","category":"Розничная торговля"}]}`

func sumsByCategory(r *Result, income bool) map[string]int64 {
	m := map[string]int64{}
	for _, f := range r.Flows {
		if f.Income == income {
			m[f.Category] += f.Amount
		}
	}
	return m
}

func runRules(t *testing.T, rules string) *Result {
	t.Helper()
	o := testOpts
	o.ShiftYears = 0
	if rules != "" {
		o.Rules = mustParse(t, rules)
	}
	return mustRun(t, rulesBook(), o)
}

func TestWithoutClientRulesRetailRevenueWithoutTheWordFallsToOtherAndFuelNeedsReview(t *testing.T) {
	r := runRules(t, "")
	in, ex := sumsByCategory(r, true), sumsByCategory(r, false)
	if in[IncOther] != rub(300) || in[IncRetail] != rub(200) {
		t.Errorf("доходы без правил клиента: %v", in)
	}
	if ex[CatCheck] != rub(50+60+80+90+40-5) || ex[CatRent] != rub(70) || ex["Топливо"] != 0 {
		t.Errorf("расходы без правил клиента: %v", ex)
	}
}

func TestClientRulesMoveRetailRevenueAndFuelOutOfOtherAndReview(t *testing.T) {
	r := runRules(t, fuelRules)
	in, ex := sumsByCategory(r, true), sumsByCategory(r, false)
	if in[IncRetail] != rub(500) || in[IncOther] != 0 {
		t.Errorf("доходы с правилами клиента: %v", in)
	}
	// прямые оплаты (50+60), оплата поставщику (40) и возврат (−5) идут в «Топливо»; «Аренда» остаётся по общему правилу, «Сувениры» в проверке
	if ex["Топливо"] != rub(50+60+40-5) {
		t.Errorf("топливо: %v", ex)
	}
	if ex[CatRent] != rub(70) || ex[CatCheck] != rub(80+90) {
		t.Errorf("общие правила и остаток: %v", ex)
	}
}

func TestClientRuleBeatsTheCommonRuleForTheSameText(t *testing.T) {
	r := runRules(t, `{"version":1,"categories":[{"name":"Склад"}],"expense_articles":[{"contains":"аренда помещения","category":"Склад"}]}`)
	ex := sumsByCategory(r, false)
	if ex["Склад"] != rub(70) || ex[CatRent] != 0 {
		t.Errorf("правило клиента раньше общего: %v", ex)
	}
}

func TestRulesAreAppliedInTheBuiltRowsAndThroughTheShares(t *testing.T) {
	o := testOpts
	o.ShiftYears = 0
	before := mustRun(t, rulesBook(), o)
	o.Rules = mustParse(t, fuelRules)
	after := mustRun(t, rulesBook(), o)
	build := func(r *Result) Shares {
		al := NewAliases()
		al.Assign(r)
		return SharesOf(BuildRows(r, al))
	}
	b, a := build(before), build(after)
	if b.IncomeOther != rub(300) || a.IncomeOther != 0 || b.IncomeTotal != a.IncomeTotal {
		t.Errorf("доли дохода: до %+v, после %+v", b, a)
	}
	if b.ExpenseCheck <= a.ExpenseCheck || b.ExpenseTotal != a.ExpenseTotal {
		t.Errorf("доли расходов: до %+v, после %+v", b, a)
	}
}

func TestSharesStringAndPercent(t *testing.T) {
	s := Shares{ExpenseTotal: 1000, ExpenseCheck: 96, ExpenseOther: 173, IncomeTotal: 3, IncomeOther: 1}
	want := "расходы: «Требует проверки» 9,6%, «Прочее» 17,3%; доходы: «Прочее» 33,3%"
	if got := s.String(); got != want {
		t.Errorf("%q, ожидалось %q", got, want)
	}
	if got := (Shares{}).String(); got != "расходы: «Требует проверки» 0,0%, «Прочее» 0,0%; доходы: «Прочее» 0,0%" {
		t.Errorf("пустой набор: %q", got)
	}
	if percentTenths(1, 3) != 333 || percentTenths(2, 3) != 667 || percentTenths(5, 0) != 0 || percentTenths(5, -1) != 0 || percentTenths(1, 2000) != 1 || percentTenths(1, 3000) != 0 {
		t.Error("округление долей к ближайшей десятой процента")
	}
}

func TestSharesOfCountsOnlyTheNamedCategories(t *testing.T) {
	o := testOpts
	o.ShiftYears = 0
	r := mustRun(t, rulesBook(), o)
	al := NewAliases()
	al.Assign(r)
	rows := BuildRows(r, al)
	s := SharesOf(rows)
	var exp, inc int64
	for _, e := range rows.Expenses {
		exp += e.AmountKopecks
	}
	for _, i := range rows.Incomes {
		inc += i.AmountKopecks
	}
	if s.ExpenseTotal != exp || s.IncomeTotal != inc || s.ExpenseCheck != rub(50+60+80+90+40-5) || s.ExpenseOther != 0 || s.IncomeOther != rub(300) {
		t.Errorf("доли: %+v (расходы %d, доходы %d)", s, exp, inc)
	}
}

func TestSuggestionsRankByAmountAndSkipRareAndReasonKeys(t *testing.T) {
	r := runRules(t, "")
	list := Suggestions(r, 1)
	if len(list) < 2 || list[0].Amount < list[1].Amount {
		t.Fatalf("порядок по убыванию суммы: %+v", list)
	}
	byKey := map[string]Suggestion{}
	for _, s := range list {
		byKey[s.Key] = s
	}
	if s := byKey["Сувениры"]; s.Count != 2 || s.Amount != rub(80+90) {
		t.Errorf("статья без правил: %+v", s)
	}
	if _, ok := byKey["Аренда помещения"]; ok {
		t.Error("статья с общим правилом не кандидат")
	}
	if got := Suggestions(r, 2); len(got) != 1 || got[0].Key != "Сувениры" {
		t.Errorf("порог по числу платежей: %+v", got)
	}
	// после правил клиента «Бензин» уходит из кандидатов
	after := Suggestions(runRules(t, fuelRules), 1)
	for _, s := range after {
		if s.Key == "Бензин АИ-92" || s.Key == "бензин" {
			t.Errorf("правило закрыло статью, а она в подсказках: %+v", s)
		}
	}
	// ключи-причины в скобках в подсказки не попадают
	r.Unrecognized["(счёт 71)"] = rub(1000)
	r.UnrecognizedCount["(счёт 71)"] = 9
	for _, s := range Suggestions(r, 1) {
		if s.Key == "(счёт 71)" {
			t.Error("причина в скобках не статья")
		}
	}
}

// Путь через счёт 62 (продажа в долг), общие статьи с основанием платежа и банковские услуги по счёту 91: правила клиента действуют и тут.
func creditBook() []Entry {
	return book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(100000)},
		ent{date: "2023-01-12", dt: "62.01", kt: "90.01.2", kop: rub(400), sd: [3]string{cust}, sk: [3]string{"Торговля товарами"}},
		ent{date: "2023-01-20", dt: "51", kt: "62.01", kop: rub(400), sk: [3]string{cust}},
		// общая статья «Розничная торговля» без сути: категорию определяет основание платежа (второе субконто кредита)
		ent{date: "2023-02-01", dt: "44.01", kt: "51", kop: rub(30), sd: [3]string{"Розничная торговля"}, sk: [3]string{"", "Бензин АИ-95"}},
		ent{date: "2023-02-02", dt: "91.02", kt: "51", kop: rub(7), sd: [3]string{"Услуги Ларёк-Х"}},
	)
}

func TestClientRulesWorkOnTheCreditSaleThePaymentBasisAndTheBankCharge(t *testing.T) {
	o := testOpts
	o.ShiftYears = 0
	r := mustRun(t, creditBook(), o)
	in, ex := sumsByCategory(r, true), sumsByCategory(r, false)
	if in[IncOther] != rub(400) || ex[CatCheck] != rub(30) || ex[CatOther] != rub(7) {
		t.Fatalf("без правил: доходы %v, расходы %v", in, ex)
	}
	o.Rules = mustParse(t, `{"version":1,"categories":[{"name":"Топливо"}],
	 "expense_articles":[{"contains":"бензин","category":"Топливо"},{"contains":"ларёк","category":"Банк и эквайринг"}],
	 "income_activities":[{"contains":"торговля товарами","category":"Розничная торговля"}]}`)
	r = mustRun(t, creditBook(), o)
	in, ex = sumsByCategory(r, true), sumsByCategory(r, false)
	if in[IncRetail] != rub(400) || in[IncOther] != 0 {
		t.Errorf("продажа в долг по правилу дохода: %v", in)
	}
	if ex["Топливо"] != rub(30) || ex[CatCheck] != 0 {
		t.Errorf("основание платежа общей статьи по правилу клиента: %v", ex)
	}
	if ex[CatBank] != rub(7) || ex[CatOther] != 0 {
		t.Errorf("банковская услуга по правилу клиента: %v", ex)
	}
}

func TestSuggestionsWithEqualAmountsAreOrderedByKey(t *testing.T) {
	r := &Result{
		Unrecognized:      map[string]int64{"Б": rub(100), "А": rub(100), "В": rub(100), "Г": rub(200)},
		UnrecognizedCount: map[string]int{"Б": 3, "А": 3, "В": 3, "Г": 3},
	}
	var keys []string
	for _, s := range Suggestions(r, 3) {
		keys = append(keys, s.Key)
	}
	if got := strings.Join(keys, ","); got != "Г,А,Б,В" {
		t.Errorf("порядок: %s, ожидалось Г,А,Б,В (сумма по убыванию, при равенстве ключ по возрастанию)", got)
	}
}

// Счёт 91 (прочие расходы): правило клиента задаёт любую категорию, общие правила на этом счёте знают только банк; остальное «Прочее»
// и попадает в подсказки.
func otherBook() []Entry {
	return book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(100000)},
		ent{date: "2023-02-01", dt: "91.02", kt: "51", kop: rub(11), sd: [3]string{"Сувениры для гостей"}},
		ent{date: "2023-02-02", dt: "91.02", kt: "51", kop: rub(13), sd: [3]string{"Сувениры для гостей"}},
		ent{date: "2023-02-03", dt: "91.02", kt: "51", kop: rub(17), sd: [3]string{"Банковское обслуживание"}},
		ent{date: "2023-02-04", dt: "91.02", kt: "51", kop: rub(19), sd: [3]string{"Реклама в газете"}},
		ent{date: "2023-02-05", dt: "91.02", kt: "51", kop: rub(23)},
	)
}

func TestAccount91WithoutRulesKeepsOnlyTheBankAndListsTheRestAsOther(t *testing.T) {
	o := testOpts
	o.ShiftYears = 0
	r := mustRun(t, otherBook(), o)
	ex := sumsByCategory(r, false)
	if ex[CatBank] != rub(17) || ex[CatOther] != rub(11+13+19+23) {
		t.Fatalf("расходы счёта 91 без правил: %v", ex)
	}
	if got := r.OtherArticles["Сувениры для гостей"]; got != rub(24) || r.OtherCount["Сувениры для гостей"] != 2 {
		t.Errorf("сувениры: сумма %d, платежей %d", got, r.OtherCount["Сувениры для гостей"])
	}
	if _, ok := r.OtherArticles["Банковское обслуживание"]; ok {
		t.Error("банк не «Прочее»: в подсказки не идёт")
	}
	if r.OtherArticles["(статья не указана, счёт 91)"] != rub(23) {
		t.Errorf("платёж без статьи: %v", r.OtherArticles)
	}
}

func TestAccount91ClientRuleSetsAnyCategoryAndTakesTheArticleOutOfOther(t *testing.T) {
	o := testOpts
	o.ShiftYears = 0
	o.Rules = mustParse(t, `{"version":1,"categories":[{"name":"Подарки"}],
	 "expense_articles":[{"contains":"сувениры","category":"Подарки"},{"contains":"банковское","category":"Подарки"}]}`)
	r := mustRun(t, otherBook(), o)
	ex := sumsByCategory(r, false)
	if ex["Подарки"] != rub(11+13+17) {
		t.Errorf("правило клиента на счёте 91: %v", ex)
	}
	// правило клиента сильнее общего правила банка
	if ex[CatBank] != 0 {
		t.Errorf("банк по общему правилу не должен перебивать правило клиента: %v", ex)
	}
	if _, ok := r.OtherArticles["Сувениры для гостей"]; ok {
		t.Error("статья с правилом не должна оставаться в подсказках «Прочее»")
	}
	if ex[CatOther] != rub(19+23) {
		t.Errorf("остальное по-прежнему «Прочее»: %v", ex)
	}
}

func TestOtherSuggestionsRankByAmountSkipRareAndReasonKeys(t *testing.T) {
	r := mustRun(t, otherBook(), func() Options { o := testOpts; o.ShiftYears = 0; return o }())
	got := OtherSuggestions(r, 2)
	if len(got) != 1 || got[0].Key != "Сувениры для гостей" || got[0].Count != 2 || got[0].Amount != rub(24) {
		t.Fatalf("при пороге 2: %+v", got)
	}
	for _, s := range OtherSuggestions(r, 1) {
		if strings.HasPrefix(s.Key, "(") {
			t.Errorf("причина в скобках не статья: %q", s.Key)
		}
	}
	if n := len(OtherSuggestions(r, 1)); n != 2 {
		t.Errorf("при пороге 1 две статьи (сувениры и реклама), получено %d", n)
	}
}

func TestOtherArticlesOutsideTheWindowAreNotListed(t *testing.T) {
	o := testOpts
	o.ShiftYears = 0
	o.WindowStart = Day(2023, 2, 4)
	r := mustRun(t, otherBook(), o)
	if _, ok := r.OtherArticles["Сувениры для гостей"]; ok {
		t.Errorf("платежи до начала окна не входят в подсказки: %v", r.OtherArticles)
	}
	if r.OtherArticles["Реклама в газете"] != rub(19) {
		t.Errorf("платёж в окне должен остаться: %v", r.OtherArticles)
	}
}

// Ключ статьи: пробелы по краям не делают из одной статьи две; статья с нулевой или отрицательной суммой подсказкой не бывает.
func TestOtherArticlesMergeKeysThatDifferOnlyByEdgeSpaces(t *testing.T) {
	o := testOpts
	o.ShiftYears = 0
	r := mustRun(t, book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(100000)},
		ent{date: "2023-02-01", dt: "91.02", kt: "51", kop: rub(11), sd: [3]string{"  Подарки партнёрам "}},
		ent{date: "2023-02-02", dt: "91.02", kt: "51", kop: rub(13), sd: [3]string{"Подарки партнёрам"}},
	), o)
	if len(r.OtherArticles) != 1 || r.OtherArticles["Подарки партнёрам"] != rub(24) || r.OtherCount["Подарки партнёрам"] != 2 {
		t.Errorf("одна статья с двумя платежами: %v %v", r.OtherArticles, r.OtherCount)
	}
}

func TestOtherSuggestionsSkipArticlesWithoutPositiveAmount(t *testing.T) {
	r := &Result{
		OtherArticles: map[string]int64{"Нулевая": 0, "Минусовая": -rub(5), "Обычная": rub(7)},
		OtherCount:    map[string]int{"Нулевая": 3, "Минусовая": 3, "Обычная": 3},
	}
	got := OtherSuggestions(r, 1)
	if len(got) != 1 || got[0].Key != "Обычная" {
		t.Errorf("только статья с положительной суммой: %+v", got)
	}
}

// Авансы поставщикам без счёта на отсечку: без правила «Требует проверки» с подсказкой, с правилом клиента своя категория без подсказки.
func advanceBook() []Entry {
	return book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(100000)},
		ent{date: "2023-02-01", dt: "60.01", kt: "51", kop: rub(300), sd: [3]string{supB, "Д", "С2"}, doc: "Списание с расчетного счета 21 от 01.02.2023"},
		ent{date: "2023-02-03", dt: "44.01", kt: "51", kop: rub(30), sd: [3]string{"Аренда"}, doc: "Списание с расчетного счета 22 от 03.02.2023"},
	)
}

func TestOpenSupplierAdvanceStaysInTheCheckCategoryWithoutTheRule(t *testing.T) {
	o := testOpts
	o.ShiftYears = 0
	r := mustRun(t, advanceBook(), o)
	ex := sumsByCategory(r, false)
	if ex[CatCheck] != rub(300) || r.Unrecognized["аванс поставщику без счёта"] != rub(300) {
		t.Errorf("без правила: %v %v", ex, r.Unrecognized)
	}
}

func TestOpenSupplierAdvanceGoesToTheClientCategoryAndLeavesTheSuggestions(t *testing.T) {
	o := testOpts
	o.ShiftYears = 0
	o.Rules = mustParse(t, `{"version":1,"categories":[{"name":"Авансы поставщикам"}],"supplier_advances":"Авансы поставщикам"}`)
	r := mustRun(t, advanceBook(), o)
	ex := sumsByCategory(r, false)
	if ex["Авансы поставщикам"] != rub(300) || ex[CatCheck] != 0 || ex[CatRent] != rub(30) {
		t.Errorf("с правилом: %v", ex)
	}
	if _, ok := r.Unrecognized["аванс поставщику без счёта"]; ok {
		t.Errorf("аванс с категорией клиента не должен попадать в подсказки: %v", r.Unrecognized)
	}
	var paid int64
	for _, v := range r.AdvancePaid {
		paid += v
	}
	if paid != rub(300) {
		t.Errorf("сведения об авансе не должны исчезнуть: %v", r.AdvancePaid)
	}
}
