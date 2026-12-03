package import1c

import (
	"strings"
	"testing"

	"assistant-backend/internal/models"
)

// Расходы по одному платежу (docs/design/expenses.md): поставщик псевдонимом, вид документа из закрытого списка, стабильный ключ платежа.

func TestDocKindKeepsOnlyKnownKindsAndNeverNamesOrNumbers(t *testing.T) {
	cases := []struct{ doc, want string }{
		{"Списание с расчетного счета 0000123 от 11.03.2023 12:00:00", "Списание с расчетного счета"},
		{"Списание с расчётного счёта №5", "Списание с расчетного счета"},
		{"Поступление (акт, накладная, УПД) 17 от 02.02.2023", "Поступление (акт, накладная, УПД)"},
		{"Зарплата (ЗУП 3.1) 4 от 01.01.2023", "Зарплата (ЗУП)"},
		{"Операция 000012 от 03.03.2023", "Операция"},
		{"ИВАНОВ ИВАН ИВАНОВИЧ 77 от 01.01.2023", "Документ"},
		{"Платёж ООО Ромашка по договору 5", "Документ"},
		{"", "Документ"},
		{"Операция для Иванова", "Документ"},
	}
	for _, c := range cases {
		doc := c.doc
		if got := DocKind(&doc); got != c.want {
			t.Errorf("%q: %q, ожидалось %q", c.doc, got, c.want)
		}
	}
	if got := DocKind(nil); got != "Документ" {
		t.Errorf("нет документа: %q", got)
	}
}

func paymentsEnts() []ent {
	return []ent{
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(50000)},
		ent{date: "2023-01-05", dt: "44.01", kt: "60.01", kop: rub(400), sd: [3]string{"Аренда"}, sk: [3]string{supB, "Д", "П2"}, doc: "Поступление (акт, накладная, УПД) 5 от 05.01.2023"},
		ent{date: "2023-01-10", dt: "60.01", kt: "51", kop: rub(150), sd: [3]string{supB, "Д", "С2"}, doc: "Списание с расчетного счета 11 от 10.01.2023"},
		ent{date: "2023-01-20", dt: "60.01", kt: "51", kop: rub(150), sd: [3]string{supB, "Д", "С2"}, doc: "Списание с расчетного счета 12 от 20.01.2023"},
		ent{date: "2023-02-03", dt: "60.01", kt: "51", kop: rub(100), sd: [3]string{supB, "Д", "С2"}, doc: "Списание с расчетного счета 13 от 03.02.2023"},
		ent{date: "2023-02-04", dt: "70", kt: "51", kop: rub(70), sd: [3]string{"Сотрудник 1"}, doc: "Списание с расчетного счета 14 от 04.02.2023"},
	}
}

func paymentsWorld() []Entry { return book(paymentsEnts()...) }

func buildPayments(t *testing.T, es []Entry) (Rows, *Aliases) {
	t.Helper()
	o := testOpts
	o.Cutoff = Day(2023, 3, 31)
	r := mustRun(t, es, o)
	al := NewAliases()
	al.Assign(r)
	return BuildRows(r, al), al
}

func TestExpenseRowsAreOnePerPaymentWithSupplierAndKey(t *testing.T) {
	rows, _ := buildPayments(t, paymentsWorld())
	if len(rows.Expenses) != 4 {
		t.Fatalf("строк расходов %d, ожидалось 4 (три платежа аренды и зарплата): %+v", len(rows.Expenses), rows.Expenses)
	}
	seen := map[string]bool{}
	var rent, salary int64
	for _, e := range rows.Expenses {
		if e.ExternalKey == "" || len(e.ExternalKey) != 64 || seen[e.ExternalKey] {
			t.Errorf("ключ платежа пуст, не 64 знака или повторяется: %q", e.ExternalKey)
		}
		seen[e.ExternalKey] = true
		switch e.Category {
		case CatRent:
			rent += e.AmountKopecks
			if e.Counterparty != "Поставщик 001" || e.DocKind != "Списание с расчетного счета" {
				t.Errorf("платёж аренды: поставщик %q, документ %q", e.Counterparty, e.DocKind)
			}
		case CatSalary:
			salary += e.AmountKopecks
			if e.Counterparty != "" {
				t.Errorf("зарплата без поставщика, а не %q", e.Counterparty)
			}
		}
		if strings.Contains(e.Counterparty, "Бета") || strings.ContainsAny(e.DocKind, "0123456789№") {
			t.Errorf("в строку попали имя или цифры: %+v", e)
		}
	}
	if rent != rub(400) || salary != rub(70) {
		t.Errorf("аренда %d, зарплата %d", rent, salary)
	}
}

func TestExpenseKeysAreStableAndIndependentOfRowNumbers(t *testing.T) {
	a, _ := buildPayments(t, paymentsWorld())
	b, _ := buildPayments(t, paymentsWorld())
	if len(a.Expenses) != len(b.Expenses) {
		t.Fatal("число строк разное")
	}
	for i := range a.Expenses {
		if a.Expenses[i].ExternalKey != b.Expenses[i].ExternalKey {
			t.Errorf("ключ %d изменился при повторной сборке", i)
		}
	}
	// в выгрузке появилась лишняя строка в начале: номера строк сдвинулись, ключи прежних платежей остались
	extra := book(append([]ent{{date: "2022-12-30", dt: "51", kt: "000", kop: rub(1)}}, paymentsEnts()...)...) // book нумерует строки заново: все номера сдвинулись на один
	c, _ := buildPayments(t, extra)
	keys := map[string]bool{}
	for _, e := range c.Expenses {
		keys[e.ExternalKey] = true
	}
	for _, e := range a.Expenses {
		if !keys[e.ExternalKey] {
			t.Errorf("ключ платежа %s %d пропал после сдвига номеров строк", e.Date.Format("2006-01-02"), e.AmountKopecks)
		}
	}
}

func TestIdenticalPaymentsGetDifferentKeys(t *testing.T) {
	es := book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(50000)},
		ent{date: "2023-01-10", dt: "44.01", kt: "51", kop: rub(30), sd: [3]string{"Аренда"}, doc: "Списание с расчетного счета 1 от 10.01.2023"},
		ent{date: "2023-01-10", dt: "44.01", kt: "51", kop: rub(30), sd: [3]string{"Аренда"}, doc: "Списание с расчетного счета 1 от 10.01.2023"},
	)
	rows, _ := buildPayments(t, es)
	if len(rows.Expenses) != 2 || rows.Expenses[0].ExternalKey == rows.Expenses[1].ExternalKey {
		t.Errorf("два одинаковых платежа должны иметь разные ключи: %+v", rows.Expenses)
	}
}

func TestExpenseSumsAreUnchangedByPerPaymentRows(t *testing.T) {
	o := testOpts
	o.Cutoff = Day(2023, 4, 30)
	r := mustRun(t, world(), o)
	al := NewAliases()
	al.Assign(r)
	rows := BuildRows(r, al)
	var got int64
	for _, e := range rows.Expenses {
		got += e.AmountKopecks
	}
	var want int64
	for _, f := range r.Flows {
		if !f.Income {
			want += f.Amount
		}
	}
	if got != want {
		t.Errorf("сумма расходов %d, потоков движка %d", got, want)
	}
	_ = models.Expense{}
}

// Платёж поставщику до его счёта (аванс): расход появляется на дату платежа, а поставщик, вид документа и ключ остаются от платежа.
func TestAdvancePaymentKeepsItsOrigin(t *testing.T) {
	es := book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(50000)},
		ent{date: "2023-01-10", dt: "60.01", kt: "51", kop: rub(200), sd: [3]string{supB, "Д", "С2"}, doc: "Списание с расчетного счета 21 от 10.01.2023"},
		ent{date: "2023-02-05", dt: "44.01", kt: "60.01", kop: rub(200), sd: [3]string{"Аренда"}, sk: [3]string{supB, "Д", "П2"}, doc: "Поступление (акт, накладная, УПД) 9 от 05.02.2023"},
	)
	rows, _ := buildPayments(t, es)
	if len(rows.Expenses) != 1 {
		t.Fatalf("строк %d: %+v", len(rows.Expenses), rows.Expenses)
	}
	e := rows.Expenses[0]
	if e.Category != CatRent || e.Date != Day(2025, 1, 10) || e.Counterparty != "Поставщик 001" || e.DocKind != "Списание с расчетного счета" || len(e.ExternalKey) != 64 {
		t.Errorf("расход по авансу: %+v", e)
	}
}

// Сведения загрузчика для «Контроля учёта»: источник, авансы поставщикам, дубли проводок.
func TestFactsOfTheLoader(t *testing.T) {
	es := book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(50000)},
		// аванс поставщику без счёта на отсечку
		ent{date: "2023-01-10", dt: "60.01", kt: "51", kop: rub(200), sd: [3]string{supB, "Д", "С2"}, doc: "Списание с расчетного счета 21 от 10.01.2023"},
		// точная копия проводки: лишняя запись
		ent{date: "2023-01-12", dt: "44.01", kt: "51", kop: rub(30), sd: [3]string{"Аренда"}, doc: "Списание с расчетного счета 22 от 12.01.2023"},
		ent{date: "2023-01-12", dt: "44.01", kt: "51", kop: rub(30), sd: [3]string{"Аренда"}, doc: "Списание с расчетного счета 22 от 12.01.2023"},
		// то же без документа: дублем не считается
		ent{date: "2023-01-13", dt: "44.01", kt: "51", kop: rub(40), sd: [3]string{"Аренда"}},
		ent{date: "2023-01-13", dt: "44.01", kt: "51", kop: rub(40), sd: [3]string{"Аренда"}},
		// та же сумма, другой номер документа: другая операция
		ent{date: "2023-01-14", dt: "44.01", kt: "51", kop: rub(50), sd: [3]string{"Аренда"}, doc: "Списание с расчетного счета 23 от 14.01.2023"},
		ent{date: "2023-01-14", dt: "44.01", kt: "51", kop: rub(50), sd: [3]string{"Аренда"}, doc: "Списание с расчетного счета 24 от 14.01.2023"},
	)
	rows, _ := buildPayments(t, es)
	got := map[string]models.DataFact{}
	for _, f := range rows.Facts {
		got[f.Key] = f
	}
	if f := got[models.FactSource]; f.Note != SourceNote {
		t.Errorf("источник: %+v", f)
	}
	if f := got[models.FactSupplierAdvances]; f.Count != 1 || f.AmountKopecks != rub(200) {
		t.Errorf("авансы поставщикам: %+v", f)
	}
	if f := got[models.FactDuplicateEntries]; f.Count != 1 || f.AmountKopecks != rub(30) {
		t.Errorf("дубли проводок: %+v, ожидалась одна копия на 30 ₽", f)
	}
	rows.Facts = WithLoadedAt(rows.Facts, Day(2026, 12, 3))
	rows.Facts = append(rows.Facts, ControlFact(ControlResult{Compared: map[string]int{"С6": 10, "С9": 3}, Findings: []Finding{{}}}))
	byKey := map[string]models.DataFact{}
	for _, f := range rows.Facts {
		byKey[f.Key] = f
	}
	if byKey[models.FactLoadedAt].Note != "2026-12-03" || byKey[models.FactLoaderControl].Count != 13 || byKey[models.FactLoaderControl].AmountKopecks != 1 {
		t.Errorf("дата загрузки и сверка: %+v %+v", byKey[models.FactLoadedAt], byKey[models.FactLoaderControl])
	}
}

func TestFactAdvancesCountOnlyPositiveBalances(t *testing.T) {
	f := BuildFacts(&Result{AdvancePaid: map[string]int64{"a": 0, "b": 500, "c": -5, "d": 300}})
	for _, x := range f {
		if x.Key == models.FactSupplierAdvances && (x.Count != 2 || x.AmountKopecks != 800) {
			t.Errorf("авансы: %+v, ожидалось 2 поставщика на 800", x)
		}
	}
}
