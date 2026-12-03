package import1c

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// Синтетическая книга проводок: выдуманные поставщики, покупатели, статьи и суммы. Реальных данных нет.

type ent struct {
	date, dt, kt string
	kop          int64
	sd, sk       [3]string
	doc          string
}

func kindOf(code string) string {
	switch {
	case code == "":
		return KindEmpty
	case code == "000":
		return KindOpening
	case strings.HasPrefix(code, "МЦ."):
		return KindOffBalance
	}
	return KindBalance
}

func opt(s string) *string {
	if s == "" {
		return nil
	}
	return &s
}

func book(es ...ent) []Entry {
	out := make([]Entry, len(es))
	for i, x := range es {
		d, _ := time.Parse("2006-01-02", x.date)
		a := x.kop
		e := Entry{Seq: i + 1, Date: x.date, Day: d, Dt: opt(x.dt), Kt: opt(x.kt), DtKind: kindOf(x.dt), KtKind: kindOf(x.kt), Amount: &a, Doc: opt(x.doc)}
		for j := 0; j < 3; j++ {
			e.SDt[j], e.SKt[j] = opt(x.sd[j]), opt(x.sk[j])
		}
		out[i] = e
	}
	return out
}

func rub(r int64) int64 { return r * 100 }

var testOpts = Options{WindowStart: Day(2023, 1, 1), Cutoff: Day(2023, 12, 31), ShiftYears: 2, DebtTermDays: 14}

const (
	supA = `ООО "Альфа"`
	supB = `ООО "Бета"`
	cust = "Гамма"
)

func mustRun(t *testing.T, es []Entry, o Options) *Result {
	t.Helper()
	r, err := Run(es, o)
	if err != nil {
		t.Fatal(err)
	}
	return r
}

// sums возвращает суммы потоков по (вид, категория).
func sums(r *Result) map[string]int64 {
	m := map[string]int64{}
	for _, f := range r.Flows {
		k := "расход " + f.Category
		if f.Income {
			k = "доход " + f.Category
		}
		m[k] += f.Amount
	}
	return m
}

func excl(r *Result) map[string]int64 {
	m := map[string]int64{}
	for _, x := range r.Excluded {
		m[x.Class] += x.Effect
	}
	return m
}

func eq(t *testing.T, name string, got, want map[string]int64) {
	t.Helper()
	for k, v := range want {
		if got[k] != v {
			t.Errorf("%s: %q = %d, ожидалось %d (все: %v)", name, k, got[k], v, got)
		}
	}
	for k, v := range got {
		if _, ok := want[k]; !ok && v != 0 {
			t.Errorf("%s: лишняя строка %q = %d", name, k, v)
		}
	}
}

// ---------------------------------------------------------------- даты ---------------------------------------------------

func TestShiftDate(t *testing.T) {
	cases := []struct{ in, want string }{
		{"2023-01-01", "2025-01-01"}, {"2024-02-28", "2026-02-28"}, {"2024-02-29", "2026-02-28"}, {"2024-03-01", "2026-03-01"},
		{"2024-12-31", "2026-12-31"}, {"2020-02-29", "2022-02-28"},
	}
	for _, c := range cases {
		d, _ := time.Parse("2006-01-02", c.in)
		if got := ShiftDate(d, 2).Format("2006-01-02"); got != c.want {
			t.Errorf("сдвиг %s: %s, ожидалось %s", c.in, got, c.want)
		}
	}
	d, _ := time.Parse("2006-01-02", "2024-02-29")
	if got := ShiftDate(d, 4).Format("2006-01-02"); got != "2028-02-29" {
		t.Errorf("високосный в високосный: %s", got)
	}
}

func TestDefaultCutoff(t *testing.T) {
	for in, want := range map[string]string{"2026-12-02": "2024-12-02", "2028-02-29": "2026-02-28", "2026-03-01": "2024-03-01"} {
		d, _ := time.Parse("2006-01-02", in)
		if got := DefaultCutoff(d, 2).Format("2006-01-02"); got != want {
			t.Errorf("отсечка для %s: %s, ожидалось %s", in, got, want)
		}
	}
}

func TestNextWorkday(t *testing.T) {
	for in, want := range map[string]string{"2026-12-26": "2026-12-28", "2026-12-27": "2026-12-28", "2026-12-28": "2026-12-28"} {
		d, _ := time.Parse("2006-01-02", in)
		if got := NextWorkday(d).Format("2006-01-02"); got != want {
			t.Errorf("%s -> %s, ожидалось %s", in, got, want)
		}
	}
}

// ---------------------------------------------------------------- остаток -------------------------------------------------

func TestBalanceSeries(t *testing.T) {
	es := book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(1000)},
		ent{date: "2022-12-31", dt: "50.01", kt: "000", kop: rub(500)},
		ent{date: "2023-01-03", dt: "51", kt: "90.01.1", kop: rub(100), sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-01-03", dt: "50.01", kt: "90.01.1", kop: rub(70), sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-01-04", dt: "51", kt: "50.01", kop: rub(30)},
		ent{date: "2023-01-05", dt: "57.03", kt: "62.Р", kop: rub(10), sd: [3]string{}, sk: [3]string{"Розничный покупатель"}},
		ent{date: "2023-01-06", dt: "91.02", kt: "51", kop: rub(5)},
		ent{date: "2024-01-01", dt: "51", kt: "90.01.1", kop: rub(999)}, // после отсечки
	)
	o := testOpts
	o.Cutoff = Day(2023, 1, 6)
	r := mustRun(t, es, o)
	if len(r.Balances) != 6 {
		t.Fatalf("дней в окне %d, ожидалось 6", len(r.Balances))
	}
	want := []struct{ money, cash int64 }{{rub(1000), rub(500)}, {rub(1000), rub(500)}, {rub(1100), rub(570)}, {rub(1130), rub(540)}, {rub(1140), rub(540)}, {rub(1135), rub(540)}}
	for i, w := range want {
		b := r.Balances[i]
		if b.Money != w.money || b.Cash50 != w.cash {
			t.Errorf("день %s: 51+57 = %d, касса %d; ожидалось %d и %d", b.Date.Format("2006-01-02"), b.Money, b.Cash50, w.money, w.cash)
		}
	}
	if !r.Balances[0].Date.Equal(Day(2023, 1, 1)) || !r.Balances[5].Date.Equal(Day(2023, 1, 6)) {
		t.Errorf("границы окна: %v … %v", r.Balances[0].Date, r.Balances[5].Date)
	}
}

func TestCutoffBoundaryDayIsIncluded(t *testing.T) {
	es := book(ent{date: "2023-06-30", dt: "51", kt: "90.01.1", kop: rub(100), sk: [3]string{"Розничная торговля"}}, ent{date: "2023-07-01", dt: "51", kt: "90.01.1", kop: rub(7), sk: [3]string{"Розничная торговля"}})
	o := testOpts
	o.Cutoff = Day(2023, 6, 30)
	r := mustRun(t, es, o)
	if got := sums(r)["доход Розничная торговля"]; got != rub(100) {
		t.Errorf("доход %d, ожидалось %d (день отсечки входит, следующий нет)", got, rub(100))
	}
	if r.Balances[len(r.Balances)-1].Money != rub(100) || !r.Balances[len(r.Balances)-1].Date.Equal(Day(2023, 6, 30)) {
		t.Errorf("последний день %v: %d", r.Balances[len(r.Balances)-1].Date, r.Balances[len(r.Balances)-1].Money)
	}
}

func TestWindowRejectsReversedDates(t *testing.T) {
	o := testOpts
	o.Cutoff = Day(2022, 1, 1)
	if _, err := Run(nil, o); err == nil {
		t.Error("отсечка раньше начала окна должна быть ошибкой")
	}
}

// ---------------------------------------------------------------- доходы и расходы ----------------------------------------

func TestCashIncomeFromSalesAndCustomers(t *testing.T) {
	es := book(
		ent{date: "2023-02-01", dt: "50.01", kt: "90.01.1", kop: rub(300), sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-02-02", dt: "62.Р", kt: "90.01.1", kop: rub(150), sd: [3]string{"Розничный покупатель"}, sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-02-03", dt: "57.03", kt: "62.Р", kop: rub(150), sd: [3]string{}, sk: [3]string{"Розничный покупатель"}},
		ent{date: "2023-02-04", dt: "51", kt: "57.03", kop: rub(147)},                         // перевод между денежными счетами
		ent{date: "2023-02-05", dt: "91.02", kt: "57.03", kop: rub(3), sd: [3]string{"Банк"}}, // комиссия: расход
		ent{date: "2023-03-01", dt: "62.01", kt: "90.01.2", kop: rub(500), sd: [3]string{cust}, sk: [3]string{"Аренда"}},
		ent{date: "2023-03-20", dt: "51", kt: "62.01", kop: rub(200), sk: [3]string{cust}},
	)
	r := mustRun(t, es, testOpts)
	eq(t, "потоки", sums(r), map[string]int64{"доход Розничная торговля": rub(450), "доход Аренда": rub(200), "расход Банк и эквайринг": rub(3)})
	if len(r.Receivables) != 1 || r.Receivables[0].Amount != rub(300) || !r.Receivables[0].Date.Equal(Day(2023, 3, 1)) {
		t.Errorf("дебиторка: %+v", r.Receivables)
	}
}

func TestSupplierPaymentCategoryFollowsTheInvoiceAccount(t *testing.T) {
	es := book(
		ent{date: "2023-01-10", dt: "41.01", kt: "60.01", kop: rub(100), sk: [3]string{supA, "Договор", "Поступление 1"}},
		ent{date: "2023-01-12", dt: "44.01", kt: "60.01", kop: rub(50), sd: [3]string{"Аренда помещения"}, sk: [3]string{supA, "Договор", "Поступление 2"}},
		ent{date: "2023-01-15", dt: "44.01", kt: "60.01", kop: rub(40), sd: [3]string{"Реклама в сети"}, sk: [3]string{supB, "Договор", "Поступление 3"}},
		ent{date: "2023-01-20", dt: "60.01", kt: "51", kop: rub(120), sd: [3]string{supA, "Договор", "Списание 1"}}, // 100 товар (старый счёт), 20 аренда
		ent{date: "2023-01-21", dt: "60.01", kt: "51", kop: rub(40), sd: [3]string{supB, "Договор", "Списание 2"}},
	)
	r := mustRun(t, es, testOpts)
	eq(t, "категории", sums(r), map[string]int64{"расход Закупка товара": rub(100), "расход Аренда": rub(20), "расход Реклама": rub(40)})
	if len(r.Payables) != 1 || r.Payables[0].Amount != rub(30) || !r.Payables[0].Date.Equal(Day(2023, 1, 12)) {
		t.Errorf("остаток кредиторки: %+v (ожидалось 30 по счёту от 12 января)", r.Payables)
	}
}

func TestPrepaymentTakesTheClassOfTheLaterInvoiceAtThePaymentDate(t *testing.T) {
	es := book(
		ent{date: "2023-03-01", dt: "60.02", kt: "51", kop: rub(100), sd: [3]string{supA, "Договор", "Списание 1"}},
		ent{date: "2023-04-01", dt: "44.01", kt: "60.01", kop: rub(100), sd: [3]string{"Аренда помещения"}, sk: [3]string{supA, "Договор", "Поступление 1"}},
		ent{date: "2023-04-01", dt: "60.01", kt: "60.02", kop: rub(100), sd: [3]string{supA}, sk: [3]string{supA}}, // зачёт аванса: нейтрален
		ent{date: "2023-05-01", dt: "60.02", kt: "51", kop: rub(30), sd: [3]string{supB, "Договор", "Списание 2"}}, // аванс без счёта до конца окна
	)
	r := mustRun(t, es, testOpts)
	eq(t, "категории", sums(r), map[string]int64{"расход Аренда": rub(100), "расход Требует проверки": rub(30)})
	for _, f := range r.Flows {
		if f.Category == CatRent && !f.Date.Equal(Day(2023, 3, 1)) {
			t.Errorf("расход «Аренда» стоит на дате %v, а платёж был 1 марта", f.Date)
		}
	}
	if r.Unrecognized["аванс поставщику без счёта"] != rub(30) {
		t.Errorf("аванс без счёта не в списке: %v", r.Unrecognized)
	}
	if r.AdvancePaid[NormName(supB)] != rub(30) || len(r.Payables) != 0 {
		t.Errorf("аванс %v, кредиторка %v", r.AdvancePaid, r.Payables)
	}
}

func TestStornoInvoiceAndPaymentOrder(t *testing.T) {
	es := book(
		ent{date: "2023-01-10", dt: "41.01", kt: "60.01", kop: rub(100), sk: [3]string{supA}},
		ent{date: "2023-01-11", dt: "41.01", kt: "60.01", kop: -rub(40), sk: [3]string{supA}}, // сторно счёта
		ent{date: "2023-01-12", dt: "60.01", kt: "51", kop: rub(60), sd: [3]string{supA}},
	)
	r := mustRun(t, es, testOpts)
	eq(t, "потоки", sums(r), map[string]int64{"расход Закупка товара": rub(60)})
	if len(r.Payables) != 0 || len(r.AdvancePaid) != 0 {
		t.Errorf("после сторно долга нет: %v %v", r.Payables, r.AdvancePaid)
	}
}

func TestSupplierReturnsAndRefunds(t *testing.T) {
	es := book(
		ent{date: "2023-01-10", dt: "41.01", kt: "60.01", kop: rub(100), sk: [3]string{supA}},
		ent{date: "2023-01-11", dt: "60.01", kt: "51", kop: rub(100), sd: [3]string{supA}},   // оплата: расход «Закупка товара» 100
		ent{date: "2023-02-01", dt: "60.01", kt: "41.01", kop: rub(30), sd: [3]string{supA}}, // возврат товара документом
		ent{date: "2023-02-05", dt: "51", kt: "60.01", kop: rub(30), sk: [3]string{supA}},    // деньги вернулись: расход уменьшается
	)
	r := mustRun(t, es, testOpts)
	eq(t, "потоки", sums(r), map[string]int64{"расход Закупка товара": rub(70)})
	if len(r.Payables) != 0 || len(r.AdvancePaid) != 0 {
		t.Errorf("долг и аванс должны сойтись к нулю: %v %v", r.Payables, r.AdvancePaid)
	}
	// возврат денег без возврата документом увеличивает долг, как в книге (Кт 60)
	es = book(
		ent{date: "2023-01-10", dt: "41.01", kt: "60.01", kop: rub(100), sk: [3]string{supA}},
		ent{date: "2023-01-11", dt: "60.01", kt: "51", kop: rub(100), sd: [3]string{supA}},
		ent{date: "2023-02-05", dt: "51", kt: "60.01", kop: rub(30), sk: [3]string{supA}},
	)
	r = mustRun(t, es, testOpts)
	eq(t, "потоки без документа", sums(r), map[string]int64{"расход Закупка товара": rub(70)})
	if len(r.Payables) != 1 || r.Payables[0].Amount != rub(30) {
		t.Errorf("долг по возврату денег: %+v", r.Payables)
	}
}

func TestRefundOfAnAdvanceKeepsBothMonths(t *testing.T) {
	es := book(
		ent{date: "2023-03-01", dt: "60.02", kt: "51", kop: rub(100), sd: [3]string{supA}},
		ent{date: "2023-04-05", dt: "51", kt: "60.02", kop: rub(40), sk: [3]string{supA}}, // часть аванса вернули до счёта
	)
	o := testOpts
	r := mustRun(t, es, o)
	var march, april int64
	for _, f := range r.Flows {
		switch f.Date.Month() {
		case time.March:
			march += f.Amount
		case time.April:
			april += f.Amount
		}
	}
	if march != rub(100) || april != -rub(40) || r.AdvancePaid[NormName(supA)] != rub(60) {
		t.Errorf("платёж марта %d, возврат апреля %d, аванс %d: деньги каждого месяца должны остаться в своём месяце", march, april, r.AdvancePaid[NormName(supA)])
	}
	al := NewAliases()
	al.Assign(r)
	if c := Control(es, o, r, al, BuildRows(r, al)); len(c.Findings) != 0 {
		t.Errorf("контроль: %v", c.Findings)
	}
}

func TestCustomerRefundReducesIncome(t *testing.T) {
	es := book(
		ent{date: "2023-03-01", dt: "62.01", kt: "90.01.1", kop: rub(100), sd: [3]string{cust}, sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-03-02", dt: "51", kt: "62.01", kop: rub(100), sk: [3]string{cust}},
		ent{date: "2023-03-10", dt: "62.01", kt: "51", kop: rub(25), sd: [3]string{cust}}, // возврат покупателю
	)
	eq(t, "потоки", sums(mustRun(t, es, testOpts)), map[string]int64{"доход Розничная торговля": rub(75)})
}

func TestLoansOwnerAndCapexAreNotIncomeOrExpense(t *testing.T) {
	es := book(
		ent{date: "2023-01-05", dt: "51", kt: "66.03", kop: rub(1000)},
		ent{date: "2023-01-06", dt: "66.03", kt: "51", kop: rub(200)}, // основной долг
		ent{date: "2023-01-07", dt: "66.02", kt: "51", kop: rub(20)},  // проценты: расход
		ent{date: "2023-01-08", dt: "51", kt: "75.01", kop: rub(300)}, // взнос собственника
		ent{date: "2023-01-09", dt: "08.04", kt: "60.01", kop: rub(500), sk: [3]string{supA}},
		ent{date: "2023-01-10", dt: "60.01", kt: "51", kop: rub(500), sd: [3]string{supA}}, // оплата основных средств
		ent{date: "2023-01-11", dt: "44.01", kt: "02", kop: rub(77), sd: [3]string{"Амортизация"}},
	)
	r := mustRun(t, es, testOpts)
	eq(t, "потоки", sums(r), map[string]int64{"расход Прочее": rub(20)})
	eq(t, "не доход и не расход", excl(r), map[string]int64{ExLoanIn: rub(1000), ExLoanOut: -rub(200), ExOwnerIn: rub(300), ExCapex: -rub(500)})
	if r.Amortization != rub(77) {
		t.Errorf("амортизация %d, ожидалось %d (не платёж, в базу не идёт)", r.Amortization, rub(77))
	}
}

func TestSalaryTaxesAndUnknownDebits(t *testing.T) {
	es := book(
		ent{date: "2023-01-05", dt: "70", kt: "51", kop: rub(100), sd: [3]string{"Сотрудник 1"}},
		ent{date: "2023-01-06", dt: "68.01", kt: "51", kop: rub(13)},
		ent{date: "2023-01-07", dt: "69.09", kt: "51", kop: rub(30)},
		ent{date: "2023-01-08", dt: "71.01", kt: "51", kop: rub(5)},
		ent{date: "2023-01-09", dt: "51", kt: "70", kop: rub(1)},
		ent{date: "2023-01-10", dt: "73.01", kt: "51", kop: rub(2)},
	)
	r := mustRun(t, es, testOpts)
	eq(t, "потоки", sums(r), map[string]int64{"расход Зарплата": rub(99), "расход Налоги и взносы": rub(43), "расход Требует проверки": rub(7)})
}

func TestNewCategoriesAreListedAndBankFeesGoToBank(t *testing.T) {
	want := map[string]bool{CatProfessional: false, CatBank: false, CatUtilities: false}
	seen := map[string]bool{}
	for _, c := range ExpenseCategories {
		if seen[c] {
			t.Errorf("категория %q в списке дважды", c)
		}
		seen[c] = true
		if _, ok := want[c]; ok {
			want[c] = true
		}
	}
	for c, ok := range want {
		if !ok {
			t.Errorf("категории %q нет в списке", c)
		}
	}
	if len(ExpenseCategories) != 13 {
		t.Errorf("категорий %d, ожидалось 13 (8 демо, «Закупка товара», «Требует проверки» и три новые)", len(ExpenseCategories))
	}
	es := book(
		ent{date: "2023-01-05", dt: "91.02", kt: "51", kop: rub(7), sd: [3]string{"Расходы на услуги банков"}},
		ent{date: "2023-01-06", dt: "91.02", kt: "51", kop: rub(5), sd: [3]string{"Штрафы, пени и неустойки"}},
		ent{date: "2023-01-07", dt: "91.02", kt: "57.03", kop: rub(2), sd: [3]string{"Расходы на услуги банков"}},
	)
	eq(t, "расходы по счёту 91", sums(mustRun(t, es, testOpts)), map[string]int64{"расход Банк и эквайринг": rub(9), "расход Прочее": rub(5)})
}

func TestArticleRulesAndGenericArticle(t *testing.T) {
	es := book(
		ent{date: "2023-01-10", dt: "44.01", kt: "60.01", kop: rub(100), sd: [3]string{"Розничная торговля"}, sk: [3]string{supA, "Договор аренды помещения", ""}},
		ent{date: "2023-01-10", dt: "44.01", kt: "60.01", kop: rub(60), sd: [3]string{"Розничная торговля"}, sk: [3]string{supB, "Основной договор", ""}},
		ent{date: "2023-01-10", dt: "44.01", kt: "60.01", kop: rub(25), sd: [3]string{"Диковинная статья"}, sk: [3]string{supB, "Основной договор", ""}},
		ent{date: "2023-01-10", dt: "44.01", kt: "60.01", kop: rub(10), sd: [3]string{"Услуги по вывозу ТКО"}, sk: [3]string{supB}},
		ent{date: "2023-01-10", dt: "20.01", kt: "60.01", kop: rub(8), sd: [3]string{"Субаренда", "Электроэнергия"}, sk: [3]string{supB}},
		ent{date: "2023-01-20", dt: "60.01", kt: "51", kop: rub(100), sd: [3]string{supA}},
		ent{date: "2023-01-21", dt: "60.01", kt: "51", kop: rub(103), sd: [3]string{supB}},
	)
	r := mustRun(t, es, testOpts)
	eq(t, "потоки", sums(r), map[string]int64{"расход Аренда": rub(100), "расход Коммунальные услуги": rub(18), "расход Требует проверки": rub(85)})
	if r.Unrecognized["Диковинная статья"] != rub(25) || r.Unrecognized["Розничная торговля (основание не определено)"] != rub(60) {
		t.Errorf("нераспознанные статьи: %v", r.Unrecognized)
	}
}

func TestCategoryOfText(t *testing.T) {
	cases := map[string]string{
		"Оплата труда": CatSalary, "Страховые взносы": CatTaxes, "Расходы на рекламу (нормируемые)": CatAds, "Транспортные расходы": CatTransport,
		"Информационные услуги": CatSoftware, "Материальные расходы": CatMaterials, "Услуги по охране объектов": CatOther, "": "", "Амортизация": "",
		"Электроэнергия": CatUtilities, "Услуги по вывозу ТКО": CatUtilities, "Услуги бухучета": CatProfessional, "юридические услуги": CatProfessional,
		"Расходы на услуги банков": CatBank, "Право на пользование Kaspersky Security на 1 год": CatSoftware, "Аренда помещения": CatRent,
	}
	for in, want := range cases {
		if got := CategoryByText(in); got != want {
			t.Errorf("статья %q: %q, ожидалось %q", in, got, want)
		}
	}
	if IncomeCategory("Розничная торговля") != IncRetail || IncomeCategory("Аренда") != IncRent || IncomeCategory("что-то") != IncOther {
		t.Error("категории доходов")
	}
}

// ---------------------------------------------------------------- долги, возраст -----------------------------------------

func TestFIFOAgeAndDueDates(t *testing.T) {
	es := book(
		ent{date: "2023-01-10", dt: "41.01", kt: "60.01", kop: rub(100), sk: [3]string{supA}},
		ent{date: "2023-02-10", dt: "41.01", kt: "60.01", kop: rub(200), sk: [3]string{supA}},
		ent{date: "2023-03-10", dt: "41.01", kt: "60.01", kop: rub(300), sk: [3]string{supA}},
		ent{date: "2023-03-15", dt: "60.01", kt: "51", kop: rub(150), sd: [3]string{supA}}, // закрывает январь и 50 из февраля
	)
	r := mustRun(t, es, testOpts)
	if len(r.Payables) != 2 || r.Payables[0].Amount != rub(150) || !r.Payables[0].Date.Equal(Day(2023, 2, 10)) || r.Payables[1].Amount != rub(300) {
		t.Fatalf("открытые счета по FIFO: %+v", r.Payables)
	}
	al := NewAliases()
	al.Assign(r)
	rows := BuildRows(r, al)
	if len(rows.Payables) != 2 {
		t.Fatalf("строк кредиторки %d", len(rows.Payables))
	}
	if got := rows.Payables[0].DueDate.Format("2006-01-02"); got != "2025-02-24" {
		t.Errorf("срок: %s, ожидалось 2025-02-24 (дата счёта + 2 года + 14 дней)", got)
	}
	if rows.Payables[0].CounterpartyName != "Поставщик 001" {
		t.Errorf("имя %q (подписи о сроке больше нет: смысл перешёл в term_assumed)", rows.Payables[0].CounterpartyName)
	}
	if p := rows.Payables[0]; !p.TermAssumed || p.DocumentDate == nil || p.DocumentDate.Format("2006-01-02") != "2025-02-10" {
		t.Errorf("срок взят по умолчанию и дата документа сдвинута: %+v", p)
	}
}

func TestAliasesAreStableAndHideNames(t *testing.T) {
	es := book(
		ent{date: "2023-01-10", dt: "41.01", kt: "60.01", kop: rub(100), sk: [3]string{supA}},
		ent{date: "2023-01-11", dt: "41.01", kt: "60.01", kop: rub(100), sk: [3]string{supB}},
		ent{date: "2023-01-12", dt: "62.01", kt: "90.01.1", kop: rub(100), sd: [3]string{cust}, sk: [3]string{"Розничная торговля"}},
	)
	r := mustRun(t, es, testOpts)
	al := NewAliases()
	al.Assign(r)
	path := filepath.Join(t.TempDir(), "a.json")
	if err := al.Save(path); err != nil {
		t.Fatal(err)
	}
	if st, _ := os.Stat(path); st.Mode().Perm() != 0o600 {
		t.Errorf("права таблицы псевдонимов %v", st.Mode().Perm())
	}
	again, _ := LoadAliases(path)
	more := append(book(ent{date: "2023-01-09", dt: "41.01", kt: "60.01", kop: rub(1), sk: [3]string{`ООО "Дельта"`}}), es...)
	for i := range more {
		more[i].Seq = i + 1
	}
	r2 := mustRun(t, more, testOpts)
	again.Assign(r2)
	if again.PayableName(NormName(supA)) != al.PayableName(NormName(supA)) || again.PayableName(NormName(`ООО "Дельта"`)) != "Поставщик 003" {
		t.Errorf("нумерация не стабильна: %v", again.Payables)
	}
	rows := BuildRows(r, al)
	text := ""
	for _, p := range rows.Payables {
		text += p.CounterpartyName
	}
	for _, p := range rows.Receivables {
		text += p.CounterpartyName
	}
	for _, name := range []string{"Альфа", "Бета", cust} {
		if strings.Contains(text, name) {
			t.Errorf("в строках базы есть настоящее имя %q", name)
		}
	}
}

// ---------------------------------------------------------------- сдвиг и 29 февраля ----------------------------------------

func TestFeb29(t *testing.T) {
	es := book(
		ent{date: "2024-02-28", dt: "51", kt: "90.01.1", kop: rub(100), sk: [3]string{"Розничная торговля"}},
		ent{date: "2024-02-29", dt: "51", kt: "90.01.1", kop: rub(50), sk: [3]string{"Розничная торговля"}},
		ent{date: "2024-03-01", dt: "51", kt: "90.01.1", kop: rub(7), sk: [3]string{"Розничная торговля"}},
	)
	o := Options{WindowStart: Day(2024, 2, 27), Cutoff: Day(2024, 3, 1), ShiftYears: 2, DebtTermDays: 14}
	r := mustRun(t, es, o)
	rows := BuildRows(r, NewAliases())
	// 28 и 29 февраля оригинала дают одну дату 2026-02-28: строка одна, остаток по концу 29 февраля
	var feb []string
	for _, b := range rows.Balances {
		feb = append(feb, b.Date.Format("2006-01-02")+":"+Rub(b.BalanceKopecks))
	}
	want := []string{"2026-02-27:0.00", "2026-02-28:150.00", "2026-03-01:157.00"}
	if strings.Join(feb, " ") != strings.Join(want, " ") {
		t.Errorf("остатки %v, ожидалось %v", feb, want)
	}
	if len(rows.Incomes) != 2 || rows.Incomes[0].AmountKopecks != rub(150) || rows.Incomes[0].Date.Format("2006-01-02") != "2026-02-28" {
		t.Errorf("доходы 28 и 29 февраля складываются на одну дату: %+v", rows.Incomes)
	}
}

// ---------------------------------------------------------------- сроки -------------------------------------------------

func TestDeadlines(t *testing.T) {
	asOf := Day(2026, 12, 2)
	tax := map[string]int64{"68.90": rub(5000), "68.12": -rub(10)}
	dl := BuildDeadlines(asOf, tax)
	if len(dl) == 0 {
		t.Fatal("сроков нет")
	}
	first, ensAmounts := dl[0], 0
	if first.DueDate.Before(asOf) {
		t.Errorf("срок раньше as_of: %v", first.DueDate)
	}
	for i, d := range dl {
		if d.DueDate.Weekday() == time.Saturday || d.DueDate.Weekday() == time.Sunday {
			t.Errorf("срок %q на выходной: %v", d.Title, d.DueDate)
		}
		if d.DueDate.After(asOf.AddDate(0, 0, 120)) {
			t.Errorf("срок за окном: %v", d.DueDate)
		}
		if i > 0 && d.DueDate.Before(dl[i-1].DueDate) {
			t.Errorf("не по порядку")
		}
		if d.Title == "Единый налоговый платёж" && d.AmountKopecks != nil {
			ensAmounts++
			if *d.AmountKopecks != rub(5000) {
				t.Errorf("сумма ЕНС %d", *d.AmountKopecks)
			}
		}
		if d.Title == "Аванс по УСН" && d.AmountKopecks != nil {
			t.Errorf("остаток 68.12 не положителен: суммы быть не должно")
		}
	}
	if ensAmounts != 1 {
		t.Errorf("сумма ЕНС только у ближайшего срока, а у %d", ensAmounts)
	}
	for _, d := range BuildDeadlines(asOf, nil) {
		if d.AmountKopecks != nil {
			t.Errorf("без остатков сумм быть не должно: %q", d.Title)
		}
	}
}

// ---------------------------------------------------------------- шлюз ---------------------------------------------------

func TestGate(t *testing.T) {
	sha := strings.Repeat("a", 64)
	good := "Книга проводок: sha256 " + sha + ", строк 5\n\n## Принятые исключения (1)\n- [ИСКЛЮЧЕНИЕ] С1 | 41\n\nИТОГ: сошлось (расхождения только из файла исключений)\n"
	cases := []struct {
		name, text string
		ok         bool
	}{
		{"чистый", good, true},
		{"непринятое расхождение", strings.Replace(good, "ИТОГ", "- [РАСХОЖДЕНИЕ] С1 | 41\n\nИТОГ", 1), false},
		{"несработавшее исключение", strings.Replace(good, "ИТОГ", "- [НЕ СРАБОТАЛО] С1\n\nИТОГ", 1), false},
		{"нет итога", strings.Replace(good, "ИТОГ: сошлось", "ИТОГ: НЕ СОШЛОСЬ", 1), false},
		{"другая книга", strings.Replace(good, sha, strings.Repeat("b", 64), 1), false},
		{"нет отпечатка", strings.Replace(good, "Книга проводок: sha256 "+sha+", строк 5", "", 1), false},
	}
	for _, c := range cases {
		p := filepath.Join(t.TempDir(), "r.md")
		if err := os.WriteFile(p, []byte(c.text), 0o600); err != nil {
			t.Fatal(err)
		}
		err := CheckGate(p, sha)
		if (err == nil) != c.ok {
			t.Errorf("%s: ошибка %v, ожидалось успех=%v", c.name, err, c.ok)
		}
	}
	if CheckGate(filepath.Join(t.TempDir(), "нет.md"), sha) == nil {
		t.Error("нет файла отчёта: загрузка запрещена")
	}
}

func TestTargetCheck(t *testing.T) {
	ok := "host=127.0.0.1 user=u password=SYNTHETIC-pw-1 dbname=assistant_pilot port=5432 sslmode=disable"
	if _, err := CheckTarget(ok, false); err != nil {
		t.Errorf("пилотная база отвергнута: %v", err)
	}
	for _, dsn := range []string{
		"host=127.0.0.1 user=u password=SYNTHETIC-pw-1 dbname=assistant port=5432",
		"host=127.0.0.1 user=u password=SYNTHETIC-pw-1 dbname=assistant_test port=5432",
		"host=db.example.test user=u password=SYNTHETIC-pw-1 dbname=assistant_pilot port=5432",
		"postgres://u:SYNTHETIC-pw-1@127.0.0.1:5432/assistant_pilot_x",
		"host=127.0.0.1 password=SYNTHETIC-pw-1 ===",
	} {
		_, err := CheckTarget(dsn, false)
		if err == nil {
			t.Errorf("DSN должен быть отвергнут: %s", strings.Replace(dsn, "SYNTHETIC-pw-1", "***", 1))
			continue
		}
		if strings.Contains(err.Error(), "SYNTHETIC-pw-1") {
			t.Errorf("в тексте ошибки есть пароль: %v", err)
		}
	}
	if _, err := CheckTarget("host=db.example.test user=u password=x dbname=assistant_pilot", true); err != nil {
		t.Errorf("с --allow-remote пилотная база на другом хосте допустима: %v", err)
	}
}

func TestLedgerParsing(t *testing.T) {
	good := `{"seq":1,"n":"1","date":"2023-01-05","doc":"Операция","dt":"41.01","kt":"60.01","dt_kind":"balance","kt_kind":"balance","amount":12345,"sub_dt":null,"sub_kt":null,"s_dt":[null,null,null],"s_kt":["ООО Альфа","Основной договор",null],"qty_dt":null,"qty_kt":null,"note":null}` + "\n"
	es, err := ParseLedger(strings.NewReader(good))
	if err != nil || len(es) != 1 || es[0].Amt() != 12345 || es[0].DtAcc() != "41" || es[0].Sub('k', 0) != "ООО Альфа" || !es[0].Day.Equal(Day(2023, 1, 5)) {
		t.Fatalf("разбор: %v %+v", err, es)
	}
	for name, bad := range map[string]string{
		"не JSON": "{нет\n", "дата": strings.Replace(good, "2023-01-05", "05.01.2023", 1), "класс": strings.Replace(good, `"dt_kind":"balance"`, `"dt_kind":"unparsed"`, 1),
	} {
		_, err := ParseLedger(strings.NewReader(bad))
		if err == nil {
			t.Errorf("%s: ошибки нет", name)
		} else if strings.Contains(err.Error(), "Альфа") {
			t.Errorf("%s: в ошибке есть содержимое строки", name)
		}
	}
	if FirstLevel(opt("62.Р"), KindBalance) != "62" || FirstLevel(opt("МЦ.04"), KindOffBalance) != "" || FirstLevel(opt("000"), KindOpening) != "" {
		t.Error("первый уровень счёта")
	}
}

// ---------------------------------------------------------------- контроль и мутации --------------------------------------

func world() []Entry {
	return book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(5000)},
		ent{date: "2022-12-20", dt: "41.01", kt: "60.01", kop: rub(1000), sk: [3]string{supA, "Д", "П1"}},
		ent{date: "2023-01-10", dt: "50.01", kt: "90.01.1", kop: rub(300), sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-01-15", dt: "62.Р", kt: "90.01.1", kop: rub(150), sd: [3]string{"Розничный покупатель"}, sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-01-16", dt: "57.03", kt: "62.Р", kop: rub(150), sk: [3]string{"Розничный покупатель"}},
		ent{date: "2023-01-20", dt: "51", kt: "57.03", kop: rub(147)},
		ent{date: "2023-01-20", dt: "91.02", kt: "57.03", kop: rub(3), sd: [3]string{"Банк"}},
		ent{date: "2023-02-03", dt: "60.01", kt: "51", kop: rub(1000), sd: [3]string{supA, "Д", "С1"}},
		ent{date: "2023-02-10", dt: "44.01", kt: "60.01", kop: rub(400), sd: [3]string{"Аренда"}, sk: [3]string{supB, "Д", "П2"}},
		ent{date: "2023-02-11", dt: "60.01", kt: "51", kop: rub(250), sd: [3]string{supB, "Д", "С2"}},
		ent{date: "2023-02-12", dt: "90.02.1", kt: "41.01", kop: rub(800), sk: [3]string{"Товары"}},
		ent{date: "2023-02-20", dt: "70", kt: "51", kop: rub(250), sd: [3]string{"Сотрудник 1"}},
		ent{date: "2023-03-05", dt: "60.01", kt: "41.01", kop: rub(100), sd: [3]string{supA}},
		ent{date: "2023-03-12", dt: "62.01", kt: "90.01.2", kop: rub(500), sd: [3]string{cust}, sk: [3]string{"Аренда"}},
		ent{date: "2023-03-20", dt: "51", kt: "62.01", kop: rub(300), sk: [3]string{cust}},
		ent{date: "2023-03-25", dt: "51", kt: "66.03", kop: rub(900)},
		ent{date: "2023-01-31", dt: "90.01.1", kt: "90.09", kop: rub(450)}, ent{date: "2023-01-31", dt: "90.09", kt: "99.01.1", kop: rub(450)},
		ent{date: "2023-02-28", dt: "90.09", kt: "90.02.1", kop: rub(800)}, ent{date: "2023-02-28", dt: "99.01.1", kt: "90.09", kop: rub(800)},
		ent{date: "2023-03-31", dt: "90.01.2", kt: "90.09", kop: rub(500)}, ent{date: "2023-03-31", dt: "90.09", kt: "99.01.1", kop: rub(500)},
		ent{date: "2023-04-02", dt: "50.01", kt: "90.01.1", kop: rub(10), sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-04-30", dt: "90.01.1", kt: "90.09", kop: rub(10)}, ent{date: "2023-04-30", dt: "90.09", kt: "99.01.1", kop: rub(10)},
	)
}

func newWorld(t *testing.T) (Options, *Result, *Aliases, Rows) {
	o := testOpts
	o.Cutoff = Day(2023, 4, 30)
	es := world()
	r := mustRun(t, es, o)
	al := NewAliases()
	al.Assign(r)
	return o, r, al, BuildRows(r, al)
}

func TestControlIsCleanOnTheSyntheticWorld(t *testing.T) {
	o, r, al, rows := newWorld(t)
	c := Control(world(), o, r, al, rows)
	if len(c.Findings) != 0 {
		t.Fatalf("контроль нашёл расхождения: %v", c.Findings)
	}
	for _, check := range []string{"С6", "С7а доходы: база и расчёт", "С7б сохранение денег за месяц", "С7г кредиторка (счёт 60)", "С7г дебиторка (счёт 62)", "С8 счёт 90: результат оборотов и закрытие 90→99"} {
		if c.Compared[check] == 0 {
			t.Errorf("проверка %q ничего не сравнила", check)
		}
	}
}

func controlHas(c ControlResult, check string) bool {
	for _, f := range c.Findings {
		if strings.HasPrefix(f.Check, check) {
			return true
		}
	}
	return false
}

func TestMutationsAreCaughtByTheControl(t *testing.T) {
	t.Run("подмена суммы месяца", func(t *testing.T) {
		o, r, al, rows := newWorld(t)
		rows.Incomes[0].AmountKopecks++
		if c := Control(world(), o, r, al, rows); !controlHas(c, "С7") {
			t.Errorf("не поймано: %v", c.Findings)
		}
	})
	t.Run("подмена остатка", func(t *testing.T) {
		o, r, al, rows := newWorld(t)
		rows.Balances[40].BalanceKopecks += 100
		if c := Control(world(), o, r, al, rows); !controlHas(c, "С6") {
			t.Errorf("не поймано: %v", c.Findings)
		}
	})
	t.Run("пропуск проводки", func(t *testing.T) {
		o := testOpts
		o.Cutoff = Day(2023, 4, 30)
		full := world()
		var cut []Entry
		for _, e := range full {
			if e.Date != "2023-02-20" { // платёж зарплаты пропущен при расчёте
				cut = append(cut, e)
			}
		}
		r := mustRun(t, cut, o)
		al := NewAliases()
		al.Assign(r)
		rows := BuildRows(r, al)
		c := Control(full, o, r, al, rows)
		if !controlHas(c, "С6") || !controlHas(c, "С7б") || !controlHas(c, "С7в зарплата") {
			t.Errorf("пропуск проводки не пойман полностью: %v", c.Findings)
		}
	})
	t.Run("неверная категория", func(t *testing.T) {
		o, r, al, rows := newWorld(t)
		for i := range rows.Expenses {
			if rows.Expenses[i].Category == CatSalary {
				rows.Expenses[i].Category = CatOther
			}
		}
		c := Control(world(), o, r, al, rows)
		if !controlHas(c, "С7а") || !controlHas(c, "С7в зарплата") {
			t.Errorf("не поймано: %v", c.Findings)
		}
	})
	t.Run("неверный сдвиг", func(t *testing.T) {
		o, r, al, _ := newWorld(t)
		wrong := r.Opts
		wrong.ShiftYears = 1
		rows := BuildRows(&Result{Opts: wrong, Balances: r.Balances, Flows: r.Flows, Excluded: r.Excluded, Payables: r.Payables, Receivables: r.Receivables, TaxCredit: r.TaxCredit}, al)
		if c := Control(world(), o, r, al, rows); !controlHas(c, "С6") {
			t.Errorf("не поймано: %v", c.Findings)
		}
	})
	t.Run("неверная отсечка", func(t *testing.T) {
		o := testOpts
		o.Cutoff = Day(2023, 4, 30)
		bad := o
		bad.Cutoff = Day(2023, 4, 1) // 2 апреля (доход 10) отсечён
		r := mustRun(t, world(), bad)
		al := NewAliases()
		al.Assign(r)
		rows := BuildRows(r, al)
		c := Control(world(), o, r, al, rows)
		if !controlHas(c, "С6") || !controlHas(c, "С7б") {
			t.Errorf("не поймано: %v", c.Findings)
		}
	})
	t.Run("потеря долга", func(t *testing.T) {
		o, r, al, rows := newWorld(t)
		rows.Payables = nil
		if c := Control(world(), o, r, al, rows); !controlHas(c, "С7г кредиторка") {
			t.Errorf("не поймано: %v", c.Findings)
		}
	})
	t.Run("подмена результата 90→99", func(t *testing.T) {
		o, r, al, rows := newWorld(t)
		es := world()
		for i := range es {
			if es[i].KtCode() == "99.01.1" {
				a := es[i].Amt() + 1
				es[i].Amount = &a
			}
		}
		if c := Control(es, o, r, al, rows); !controlHas(c, "С8") {
			t.Errorf("не поймано: %v", c.Findings)
		}
	})
}

func TestC8SkipsAPartialLastMonthButChecksFullOnes(t *testing.T) {
	o := testOpts
	o.Cutoff = Day(2023, 4, 15) // закрытие апреля (30 апреля) ещё не наступило
	var es []Entry
	for _, e := range world() {
		if e.Date != "2023-04-30" {
			es = append(es, e)
		}
	}
	r := mustRun(t, es, o)
	al := NewAliases()
	al.Assign(r)
	c := Control(es, o, r, al, BuildRows(r, al))
	if len(c.Findings) != 0 {
		t.Errorf("неполный месяц не должен сверяться по закрытию 90→99: %v", c.Findings)
	}
	if c.Compared["С8 счёт 90: результат оборотов и закрытие 90→99"] != 3 {
		t.Errorf("полных месяцев сверено %d, ожидалось 3 (январь, февраль, март)", c.Compared["С8 счёт 90: результат оборотов и закрытие 90→99"])
	}
}

func TestReportHasNoNamesAndHasTheDisclaimer(t *testing.T) {
	o, r, al, rows := newWorld(t)
	c := Control(world(), o, r, al, rows)
	text := Report(ReportInput{Run: Day(2026, 12, 2), LedgerRows: 20, LedgerSHA: strings.Repeat("c", 64), Res: r, Rows: rows, Counts: CountsOf(rows), Control: c})
	if !strings.Contains(text, Disclaimer) || !strings.Contains(text, "ИТОГ КОНТРОЛЯ: сошлось") {
		t.Errorf("в отчёте нет оговорки или итога:\n%s", text)
	}
	for _, name := range []string{"Альфа", "Бета", cust, "Сотрудник"} {
		if strings.Contains(text, name) {
			t.Errorf("в отчёте есть имя %q", name)
		}
	}
}
