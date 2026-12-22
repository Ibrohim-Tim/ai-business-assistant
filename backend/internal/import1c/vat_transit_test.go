package import1c

import (
	"testing"
	"time"

	"assistant-backend/internal/models"
)

// Спецификация НДС дохода и дохода по картам (оплата картой признаётся доходом, когда деньги дошли до расчётного счёта). Названия и суммы
// выдуманные, ожидаемые значения посчитаны вручную.

const (
	shop  = "Магазин А"
	doc1  = "Отчёт о розничных продажах 1 от 02.05.2023"
	doc2  = "Отчёт о розничных продажах 2 от 03.05.2023"
	bank  = "Банк А"
	retSk = "Розничная торговля"
)

// retailDoc — розничный документ: выручка, оплата наличными и картой, НДС отдельной строкой в конце (как в журнале).
func retailDoc(date, doc string, rev, cash, card, vat int64) []ent {
	es := []ent{{date: date, dt: "62.Р", kt: "90.01.1", kop: rev, sd: [3]string{shop}, sk: [3]string{retSk}, doc: doc}}
	if cash > 0 {
		es = append(es, ent{date: date, dt: "50.01", kt: "62.Р", kop: cash, sk: [3]string{shop}, doc: doc})
	}
	if card > 0 {
		es = append(es, ent{date: date, dt: "57.03", kt: "62.Р", kop: card, sd: [3]string{bank}, sk: [3]string{shop}, doc: doc})
	}
	if vat > 0 {
		es = append(es, ent{date: date, dt: "90.03", kt: "68.02", kop: vat, doc: doc})
	}
	return es
}

func incomes(r *Result) []Flow {
	var out []Flow
	for _, f := range r.Flows {
		if f.Income {
			out = append(out, f)
		}
	}
	return out
}

func incomeOn(r *Result, day time.Time) (amt, vat int64) {
	for _, f := range incomes(r) {
		if f.Date.Equal(day) {
			amt += f.Amount
			vat += f.VAT
		}
	}
	return
}

func totals(r *Result) (amt, vat int64) {
	for _, f := range incomes(r) {
		amt += f.Amount
		vat += f.VAT
	}
	return
}

func TestRetailVATIsSplitBetweenCashAndCardAndSumsToTheDocument(t *testing.T) {
	es := retailDoc("2023-05-02", doc1, 10500, 6000, 4500, 500)
	es = append(es, ent{date: "2023-05-05", dt: "51", kt: "57.03", kop: 4410, sd: [3]string{bank}, sk: [3]string{bank}}, ent{date: "2023-05-05", dt: "91.02", kt: "57.03", kop: 90})
	r := mustRun(t, book(es...), testOpts)
	cash, cashVAT := incomeOn(r, Day(2023, 5, 2))
	card, cardVAT := incomeOn(r, Day(2023, 5, 5))
	if cash != 6000 || cashVAT != 286 { // 6000 * 500 / 10500 = 285,71
		t.Errorf("наличные в день продажи: %d, НДС %d", cash, cashVAT)
	}
	if card != 4500 || cardVAT != 214 { // остаток НДС документа: 500 - 286
		t.Errorf("карты в день поступления: %d, НДС %d", card, cardVAT)
	}
	if amt, vat := totals(r); amt != 10500 || vat != 500 {
		t.Errorf("итог документа %d, НДС %d: должны сойтись с выручкой и НДС документа", amt, vat)
	}
}

func TestCardSaleIsIncomeOnTheBankDateGrossOfTheCommission(t *testing.T) {
	es := retailDoc("2023-05-02", doc1, 10000, 0, 10000, 0)
	es = append(es, ent{date: "2023-05-04", dt: "51", kt: "57.03", kop: 9800, sd: [3]string{bank}, sk: [3]string{bank}}, ent{date: "2023-05-04", dt: "91.02", kt: "57.03", kop: 200,
		sd: [3]string{"Расходы на услуги банков"}})
	r := mustRun(t, book(es...), testOpts)
	if a, _ := incomeOn(r, Day(2023, 5, 2)); a != 0 {
		t.Errorf("в день продажи по карте дохода нет: %d", a)
	}
	if a, _ := incomeOn(r, Day(2023, 5, 4)); a != 10000 {
		t.Errorf("доход на дату поступления %d, ожидалось 10000 (нетто 9800 плюс комиссия 200)", a)
	}
	var expense int64
	for _, f := range r.Flows {
		if !f.Income {
			expense += f.Amount
		}
	}
	if expense != 200 {
		t.Errorf("комиссия остаётся расходом: %d", expense)
	}
	if got := sums(r)["доход "+IncRetail]; got != 10000 {
		t.Errorf("категория дохода: %v", sums(r))
	}
}

func TestCardSaleOfTheLastDayOfTheMonthIsIncomeOfTheNextMonth(t *testing.T) {
	es := retailDoc("2023-05-31", doc1, 7000, 0, 7000, 0)
	es = append(es, ent{date: "2023-06-02", dt: "51", kt: "57.03", kop: 7000, sd: [3]string{bank}})
	r := mustRun(t, book(es...), testOpts)
	if a, _ := incomeOn(r, Day(2023, 5, 31)); a != 0 {
		t.Errorf("май: %d", a)
	}
	if a, _ := incomeOn(r, Day(2023, 6, 2)); a != 7000 {
		t.Errorf("июнь: %d", a)
	}
}

func TestCardSaleWithoutAReceiptIsNotIncomeAtTheCutoff(t *testing.T) {
	r := mustRun(t, book(retailDoc("2023-12-30", doc1, 5000, 0, 5000, 0)...), testOpts)
	if a, _ := totals(r); a != 0 {
		t.Errorf("деньги в пути на отсечку не доход: %d", a)
	}
	r = mustRun(t, book(retailDoc("2023-12-30", doc1, 5000, 2000, 3000, 0)...), testOpts)
	if a, _ := totals(r); a != 2000 {
		t.Errorf("наличная часть признана, карта нет: %d", a)
	}
}

func TestPartialReceiptsReleaseTheOldestSalesFirstWithTheirVAT(t *testing.T) {
	es := retailDoc("2023-05-02", doc1, 10500, 0, 10500, 500)
	es = append(es, retailDoc("2023-05-03", doc2, 21000, 0, 21000, 1000)...)
	es = append(es, ent{date: "2023-05-06", dt: "51", kt: "57.03", kop: 15750, sd: [3]string{bank}})
	r := mustRun(t, book(es...), testOpts)
	// 10500 первого документа (НДС 500) и 5250 второго (половина по 21000 при НДС 1000 даёт 500 / 21000 * 5250 = 250 -> 1000*5250/21000)
	amt, vat := incomeOn(r, Day(2023, 5, 6))
	if amt != 15750 || vat != 750 {
		t.Errorf("поступление %d, НДС %d: 500 за первый документ и 250 за четверть второго", amt, vat)
	}
}

func TestReceiptWithoutASaleInTransitIsRetailIncomeWithoutVAT(t *testing.T) {
	es := retailDoc("2023-05-02", doc1, 1000, 0, 1000, 0)
	es = append(es, ent{date: "2023-05-05", dt: "51", kt: "57.03", kop: 1500, sd: [3]string{bank}})
	r := mustRun(t, book(es...), testOpts)
	if a, v := totals(r); a != 1500 || v != 0 {
		t.Errorf("доход %d, НДС %d: превышение над продажами в пути это доход розницы без НДС", a, v)
	}
}

func TestCashEncashmentThroughATransitAccountIsNotIncome(t *testing.T) {
	es := retailDoc("2023-05-02", doc1, 8000, 8000, 0, 0)
	es = append(es, ent{date: "2023-05-03", dt: "57.01", kt: "50.01", kop: 8000}, ent{date: "2023-05-04", dt: "51", kt: "57.01", kop: 8000})
	r := mustRun(t, book(es...), testOpts)
	if a, _ := totals(r); a != 8000 {
		t.Errorf("инкассация не доход: %d", a)
	}
	if a, _ := incomeOn(r, Day(2023, 5, 2)); a != 8000 {
		t.Errorf("наличные в день продажи: %d", a)
	}
}

func TestTransferToTheBankFromANonCardTransitAccountMakesNoIncome(t *testing.T) {
	// продаж картой нет, счёт 57.03 не счёт эквайринга: перевод с него на расчётный счёт не доход
	r := mustRun(t, book(ent{date: "2023-05-04", dt: "51", kt: "57.03", kop: 5000}), testOpts)
	if a, _ := totals(r); a != 0 {
		t.Errorf("доход %d", a)
	}
}

func TestRefundOfACardPaymentStillInTransitReducesTheHeldSale(t *testing.T) {
	es := retailDoc("2023-05-02", doc1, 10000, 0, 10000, 0)
	es = append(es, ent{date: "2023-05-03", dt: "62.Р", kt: "57.03", kop: 3000, sd: [3]string{shop}, sk: [3]string{bank}},
		ent{date: "2023-05-05", dt: "51", kt: "57.03", kop: 7000, sd: [3]string{bank}})
	r := mustRun(t, book(es...), testOpts)
	if a, _ := totals(r); a != 7000 {
		t.Errorf("доход %d: возврат до поступления уменьшает продажу в пути, а не даёт минус", a)
	}
	for _, f := range incomes(r) {
		if f.Amount < 0 {
			t.Errorf("отрицательная строка дохода: %+v", f)
		}
	}
}

func TestCreditSaleVATFollowsThePayments(t *testing.T) {
	es := book(
		ent{date: "2023-05-02", dt: "62.01", kt: "90.01.1", kop: 12000, sd: [3]string{cust}, sk: [3]string{retSk}, doc: "Реализация 1"},
		ent{date: "2023-05-02", dt: "90.03", kt: "68.02", kop: 2000, doc: "Реализация 1"},
		ent{date: "2023-05-10", dt: "51", kt: "62.01", kop: 3000, sk: [3]string{cust}},
		ent{date: "2023-05-20", dt: "51", kt: "62.01", kop: 9000, sk: [3]string{cust}},
	)
	r := mustRun(t, es, testOpts)
	if a, v := incomeOn(r, Day(2023, 5, 10)); a != 3000 || v != 500 {
		t.Errorf("первая оплата %d, НДС %d", a, v)
	}
	if a, v := incomeOn(r, Day(2023, 5, 20)); a != 9000 || v != 1500 {
		t.Errorf("вторая оплата %d, НДС %d", a, v)
	}
	if a, v := incomeOn(r, Day(2023, 5, 2)); a != 0 || v != 0 {
		t.Errorf("отгрузка в долг дохода не даёт: %d %d", a, v)
	}
}

func TestAdvanceGetsTheVATOfTheSaleItIsOffsetAgainst(t *testing.T) {
	es := book(
		ent{date: "2023-05-02", dt: "51", kt: "62.02", kop: 6000, sk: [3]string{cust}},
		ent{date: "2023-05-09", dt: "62.01", kt: "90.01.1", kop: 12000, sd: [3]string{cust}, sk: [3]string{retSk}, doc: "Реализация 2"},
		ent{date: "2023-05-09", dt: "90.03", kt: "68.02", kop: 2000, doc: "Реализация 2"},
	)
	r := mustRun(t, es, testOpts)
	if a, v := incomeOn(r, Day(2023, 5, 2)); a != 6000 || v != 1000 {
		t.Errorf("аванс признан в день получения, НДС от реализации: %d, %d", a, v)
	}
}

func TestDocumentWithoutVATGivesNoVAT(t *testing.T) {
	r := mustRun(t, book(retailDoc("2023-05-02", doc1, 4000, 4000, 0, 0)...), testOpts)
	if _, v := totals(r); v != 0 {
		t.Errorf("НДС %d у документа без проводки НДС", v)
	}
}

func TestTheSameVATTotalComesOutWhateverTheOrderOfPayments(t *testing.T) {
	es := retailDoc("2023-05-02", doc1, 9999, 3333, 6666, 476)
	es = append(es, ent{date: "2023-05-08", dt: "51", kt: "57.03", kop: 6666, sd: [3]string{bank}})
	r := mustRun(t, book(es...), testOpts)
	if a, v := totals(r); a != 9999 || v != 476 {
		t.Errorf("итог %d, НДС %d: НДС документа делится без потери копейки", a, v)
	}
}

func TestBuildRowsCarriesTheVATOfAnIncomeRow(t *testing.T) {
	es := retailDoc("2023-05-02", doc1, 10500, 10500, 0, 500)
	r := mustRun(t, book(es...), testOpts)
	rows := BuildRows(r, NewAliases())
	if len(rows.Incomes) != 1 || rows.Incomes[0].AmountKopecks != 10500 || rows.Incomes[0].VATKopecks != 500 {
		t.Errorf("строки дохода: %+v", rows.Incomes)
	}
}

// Тесты по итогам мутационного прогона `import1c_vat_cards`: каждый закрывает мутанты, которые первый набор пропустил.

func TestOtherTaxPostingsInTheDocumentAreNotItsOutputVAT(t *testing.T) { // VC4
	es := retailDoc("2023-05-02", doc1, 10500, 10500, 0, 500)
	es = append(es, ent{date: "2023-05-02", dt: "26", kt: "68.01", kop: 777, doc: doc1})
	if _, v := totals(mustRun(t, book(es...), testOpts)); v != 500 {
		t.Errorf("НДС %d: проводка налога не на 90.03 в НДС дохода не входит", v)
	}
}

func TestTwoVATLinesOfADocumentAreAdded(t *testing.T) { // VC5, VC8, VC9
	es := book(
		ent{date: "2023-05-02", dt: "62.Р", kt: "90.01.1", kop: 6000, sd: [3]string{shop}, sk: [3]string{retSk}, doc: doc1},
		ent{date: "2023-05-02", dt: "62.Р", kt: "90.01.1", kop: 4500, sd: [3]string{shop}, sk: [3]string{retSk}, doc: doc1},
		ent{date: "2023-05-02", dt: "50.01", kt: "62.Р", kop: 10500, sk: [3]string{shop}, doc: doc1},
		ent{date: "2023-05-02", dt: "90.03", kt: "68.02", kop: 300, doc: doc1}, // ставка 5% с первой строки
		ent{date: "2023-05-02", dt: "90.03", kt: "68.02", kop: 700, doc: doc1}, // ставка 10% со второй
	)
	r := mustRun(t, es, testOpts)
	if a, v := totals(r); a != 10500 || v != 1000 {
		t.Errorf("итог %d, НДС %d: две проводки НДС документа складываются, и каждая строка забирает свою долю без повторов", a, v)
	}
}

func TestDirectSaleToTheBankTakesTheVATOfItsDocument(t *testing.T) { // VC6, VC32
	es := book(
		ent{date: "2023-05-02", dt: "51", kt: "90.01.1", kop: 10500, sk: [3]string{retSk}, doc: doc1},
		ent{date: "2023-05-02", dt: "90.03", kt: "68.02", kop: 500, doc: doc1},
	)
	if a, v := totals(mustRun(t, es, testOpts)); a != 10500 || v != 500 {
		t.Errorf("доход %d, НДС %d: продажа прямо на счёт получает НДС документа", a, v)
	}
}

func TestRefundBeyondTheHeldSalesLowersTheIncome(t *testing.T) { // VC12, VC13
	// продажа картой уже получена на счёт (в пути пусто), потом возврат: доход уменьшается обычной отрицательной строкой
	es := retailDoc("2023-05-02", doc1, 5000, 0, 5000, 0)
	es = append(es, ent{date: "2023-05-04", dt: "51", kt: "57.03", kop: 5000, sd: [3]string{bank}},
		ent{date: "2023-05-06", dt: "62.Р", kt: "57.03", kop: 1000, sd: [3]string{shop}, sk: [3]string{bank}})
	if a, _ := totals(mustRun(t, book(es...), testOpts)); a != 4000 {
		t.Errorf("доход %d: возврат после поступления уменьшает доход", a)
	}
}

func TestRefundOfAHeldSaleTakesTheLatestSaleFirst(t *testing.T) { // VC12
	es := retailDoc("2023-05-02", doc1, 5000, 0, 5000, 500)
	es = append(es, retailDoc("2023-05-03", doc2, 3000, 0, 3000, 0)...)
	es = append(es, ent{date: "2023-05-04", dt: "62.Р", kt: "57.03", kop: 3000, sd: [3]string{shop}, sk: [3]string{bank}},
		ent{date: "2023-05-06", dt: "51", kt: "57.03", kop: 5000, sd: [3]string{bank}})
	a, v := incomeOn(mustRun(t, book(es...), testOpts), Day(2023, 5, 6))
	if a != 5000 || v != 500 {
		t.Errorf("поступление %d, НДС %d: возврат снимает последнюю продажу в пути (без НДС), НДС первой остаётся", a, v)
	}
}

func TestReceiptsReleaseTheEarliestSaleFirst(t *testing.T) { // VC16
	es := retailDoc("2023-05-02", doc1, 5000, 0, 5000, 500)
	es = append(es, retailDoc("2023-05-03", doc2, 8000, 0, 8000, 0)...)
	es = append(es, ent{date: "2023-05-06", dt: "51", kt: "57.03", kop: 5000, sd: [3]string{bank}})
	if a, v := incomeOn(mustRun(t, book(es...), testOpts), Day(2023, 5, 6)); a != 5000 || v != 500 {
		t.Errorf("поступление %d, НДС %d: сначала признаётся самая ранняя продажа в пути", a, v)
	}
}

func TestPrepaymentByCardIsIncomeWhenTheMoneyArrives(t *testing.T) { // VC26, VC30
	es := book(
		ent{date: "2023-05-02", dt: "57.03", kt: "62.02", kop: 6000, sd: [3]string{bank}, sk: [3]string{cust}},
		ent{date: "2023-05-09", dt: "62.01", kt: "90.01.1", kop: 6000, sd: [3]string{cust}, sk: [3]string{retSk}, doc: "Реализация 3"},
		ent{date: "2023-05-09", dt: "90.03", kt: "68.02", kop: 1000, doc: "Реализация 3"},
		ent{date: "2023-05-12", dt: "51", kt: "57.03", kop: 6000, sd: [3]string{bank}},
	)
	r := mustRun(t, es, testOpts)
	if a, _ := incomeOn(r, Day(2023, 5, 2)); a != 0 {
		t.Errorf("аванс картой в день получения не доход, деньги ещё в пути: %d", a)
	}
	if a, v := incomeOn(r, Day(2023, 5, 12)); a != 6000 || v != 1000 {
		t.Errorf("поступление %d, НДС %d", a, v)
	}
}

func TestPrepaymentByCardStillInTransitAtTheCutoffIsNotIncome(t *testing.T) { // VC31
	es := book(ent{date: "2023-12-20", dt: "57.03", kt: "62.02", kop: 3000, sd: [3]string{bank}, sk: [3]string{cust}},
		ent{date: "2023-12-21", dt: "57.03", kt: "62.Р", kop: 1000, sd: [3]string{bank}, sk: [3]string{shop}})
	if a, _ := totals(mustRun(t, es, testOpts)); a != 0 {
		t.Errorf("доход %d: аванс в пути на отсечку не доход", a)
	}
}

func TestCreditNoteLowersTheVATOfTheDebt(t *testing.T) { // VC27
	es := book(
		ent{date: "2023-05-02", dt: "62.01", kt: "90.01.1", kop: 12000, sd: [3]string{cust}, sk: [3]string{retSk}, doc: "Реализация 4"},
		ent{date: "2023-05-02", dt: "90.03", kt: "68.02", kop: 2000, doc: "Реализация 4"},
		ent{date: "2023-05-05", dt: "90.01.1", kt: "62.01", kop: 6000, sk: [3]string{cust}}, // уменьшение долга покупателя
		ent{date: "2023-05-10", dt: "51", kt: "62.01", kop: 6000, sk: [3]string{cust}},
	)
	if a, v := incomeOn(mustRun(t, es, testOpts), Day(2023, 5, 10)); a != 6000 || v != 1000 {
		t.Errorf("оплата %d, НДС %d: НДС долга уменьшается вместе с суммой", a, v)
	}
}

func TestBuildRowsAddsTheVATOfTwoFlowsOfTheSameDay(t *testing.T) { // VC34
	es := retailDoc("2023-05-02", doc1, 10500, 10500, 0, 500)
	es = append(es, retailDoc("2023-05-02", doc2, 6300, 6300, 0, 300)...)
	rows := BuildRows(mustRun(t, book(es...), testOpts), NewAliases())
	if len(rows.Incomes) != 1 || rows.Incomes[0].AmountKopecks != 16800 || rows.Incomes[0].VATKopecks != 800 {
		t.Errorf("строки дохода: %+v", rows.Incomes)
	}
}

// Деньги по картам в пути: пришли на счёт 57 до признания дохода. Движение денег за месяц и сходимость контроля сходятся, а в базу идёт
// отдельный вид движения card_transit (не «прочие движения» и не «изъято»).

func controlFindings(t *testing.T, es []Entry, o Options) []string {
	t.Helper()
	r := mustRun(t, es, o)
	al := NewAliases()
	al.Assign(r)
	rows := BuildRows(r, al)
	var out []string
	for _, f := range Control(es, o, r, al, rows).Findings {
		out = append(out, f.String())
	}
	return out
}

func TestControlConvergesWithCardsInTransitAcrossMonths(t *testing.T) {
	es := retailDoc("2023-05-30", doc1, 10500, 4500, 6000, 500)
	es = append(es, ent{date: "2023-06-02", dt: "51", kt: "57.03", kop: 5880, sd: [3]string{bank}}, ent{date: "2023-06-02", dt: "91.02", kt: "57.03", kop: 120})
	es = append(es, retailDoc("2023-06-29", doc2, 3000, 0, 3000, 0)...)
	es = append(es, ent{date: "2023-06-30", dt: "62.Р", kt: "57.03", kop: 1000, sd: [3]string{shop}, sk: [3]string{bank}})
	es = append(es, ent{date: "2023-07-03", dt: "51", kt: "57.03", kop: 2000, sd: [3]string{bank}},
		// закрытие счёта 90 по месяцам: выручка без НДС
		ent{date: "2023-05-31", dt: "90.09", kt: "99.01.1", kop: 10000}, ent{date: "2023-06-30", dt: "90.09", kt: "99.01.1", kop: 3000})
	if f := controlFindings(t, book(es...), testOpts); len(f) != 0 {
		t.Errorf("контроль нашёл расхождения: %v", f)
	}
}

func TestControlConvergesWhenAHeldPrepaymentIsReturnedOrStaysAtTheCutoff(t *testing.T) {
	es := book(
		ent{date: "2023-05-02", dt: "57.03", kt: "62.02", kop: 4000, sd: [3]string{bank}, sk: [3]string{cust}},
		ent{date: "2023-06-03", dt: "62.02", kt: "57.03", kop: 1500, sd: [3]string{cust}, sk: [3]string{bank}}, // возврат части аванса
		ent{date: "2023-06-10", dt: "57.03", kt: "62.02", kop: 700, sd: [3]string{bank}, sk: [3]string{cust}},  // остаётся до отсечки
	)
	if f := controlFindings(t, es, testOpts); len(f) != 0 {
		t.Errorf("контроль нашёл расхождения: %v", f)
	}
}

func TestCardTransitIsItsOwnWithdrawalKindAndNettsOutAfterTheReceipt(t *testing.T) {
	es := retailDoc("2023-05-30", doc1, 5000, 0, 5000, 0)
	es = append(es, ent{date: "2023-06-02", dt: "51", kt: "57.03", kop: 4900, sd: [3]string{bank}}, ent{date: "2023-06-02", dt: "91.02", kt: "57.03", kop: 100})
	r := mustRun(t, book(es...), testOpts)
	byKind := map[string]map[string]int64{}
	for _, w := range BuildWithdrawals(r) {
		if byKind[w.Kind] == nil {
			byKind[w.Kind] = map[string]int64{}
		}
		byKind[w.Kind][w.Month.Format("2006-01")] += w.AmountKopecks
	}
	// год сдвинут на ShiftYears: 2023 -> 2025
	if got := byKind[models.WithdrawalCardTransit]; got["2025-05"] != 5000 || got["2025-06"] != -5000 || len(got) != 2 {
		t.Errorf("деньги по картам в пути по месяцам: %v", got)
	}
	if len(byKind[models.WithdrawalOtherMovement]) != 0 {
		t.Errorf("деньги в пути не «прочие движения»: %v", byKind)
	}
	if (models.CashWithdrawal{Kind: models.WithdrawalCardTransit}).Shown() {
		t.Error("деньги в пути на экране изъятий не показываются")
	}
}

func TestCardTransitExcludedEffectsNetToZeroOverTheLifeOfASale(t *testing.T) {
	es := retailDoc("2023-05-02", doc1, 8000, 0, 8000, 0)
	es = append(es, ent{date: "2023-05-03", dt: "62.Р", kt: "57.03", kop: 1000, sd: [3]string{shop}, sk: [3]string{bank}},
		ent{date: "2023-05-05", dt: "51", kt: "57.03", kop: 6860, sd: [3]string{bank}}, ent{date: "2023-05-05", dt: "91.02", kt: "57.03", kop: 140})
	var sum int64
	for _, x := range mustRun(t, book(es...), testOpts).Excluded {
		if x.Class == ExCardTransit {
			sum += x.Effect
		}
	}
	if sum != 0 {
		t.Errorf("сумма движений денег в пути %d: после поступления остаток в пути ноль", sum)
	}
}

func TestMoveBetweenTransitAccountsIsNotAReceiptOnTheBankAccount(t *testing.T) { // VC38
	es := retailDoc("2023-05-02", doc1, 5000, 0, 5000, 0)
	es = append(es, ent{date: "2023-05-04", dt: "57.01", kt: "57.03", kop: 5000})
	if a, _ := totals(mustRun(t, book(es...), testOpts)); a != 0 {
		t.Errorf("доход %d: деньги переехали между счетами в пути, на расчётный счёт они не пришли", a)
	}
}

func TestReturnedPrepaymentByCardLeavesNoIncomeLines(t *testing.T) { // VC39
	es := book(
		ent{date: "2023-05-02", dt: "57.03", kt: "62.02", kop: 4000, sd: [3]string{bank}, sk: [3]string{cust}},
		ent{date: "2023-06-03", dt: "62.02", kt: "57.03", kop: 4000, sd: [3]string{cust}, sk: [3]string{bank}},
	)
	if inc := incomes(mustRun(t, es, testOpts)); len(inc) != 0 {
		t.Errorf("строки дохода %+v: аванс картой вернули до поступления на счёт, дохода не было", inc)
	}
}
