package import1c

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Выдуманный клиент без проводок 000: книга начинается с первого дня окна, начальные остатки приходят отдельным файлом.

func openingFile(t *testing.T, body string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "opening.json")
	if err := os.WriteFile(p, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

const openingOK = `{"version":1,"date":"2023-01-01","balances":{"50":50000,"51":100000,"57":2500}}`

func TestReadOpeningTakesThreeAccountsAndHashesTheFile(t *testing.T) {
	o, err := ReadOpening(openingFile(t, openingOK))
	if err != nil {
		t.Fatal(err)
	}
	if !o.Date.Equal(Day(2023, 1, 1)) || o.Cash50 != 50000 || o.Account51 != 100000 || o.Transit57 != 2500 {
		t.Errorf("прочитано %+v", o)
	}
	if o.Money() != 102500 {
		t.Errorf("остаток приложения 51+57 = %d, ожидалось 102500", o.Money())
	}
	if len(o.SHA) != 64 {
		t.Errorf("отпечаток %q", o.SHA)
	}
	o2, _ := ReadOpening(openingFile(t, strings.Replace(openingOK, "100000", "100001", 1)))
	if o2.SHA == o.SHA {
		t.Error("другой файл дал тот же отпечаток")
	}
	zero, err := ReadOpening(openingFile(t, `{"version":1,"date":"2023-01-01","balances":{"50":0,"51":0,"57":0}}`))
	if err != nil || zero.Money() != 0 || zero.Cash50 != 0 {
		t.Errorf("нулевые остатки допустимы: %+v %v", zero, err)
	}
	only, err := ReadOpening(openingFile(t, `{"version":1,"date":"2023-01-01","balances":{"50":7}}`))
	if err != nil || only.Cash50 != 7 || only.Money() != 0 {
		t.Errorf("только касса: %+v %v", only, err)
	}
}

func TestReadOpeningRefusesBadFiles(t *testing.T) {
	cases := map[string]string{
		"версия":        `{"version":2,"date":"2023-01-01","balances":{"51":1}}`,
		"нет версии":    `{"date":"2023-01-01","balances":{"51":1}}`,
		"дата":          `{"version":1,"date":"01.01.2023","balances":{"51":1}}`,
		"нет даты":      `{"version":1,"balances":{"51":1}}`,
		"чужой счёт":    `{"version":1,"date":"2023-01-01","balances":{"60":1}}`,
		"отрицательное": `{"version":1,"date":"2023-01-01","balances":{"51":-1}}`,
		"лишнее поле":   `{"version":1,"date":"2023-01-01","balances":{"51":1},"note":"x"}`,
		"не число":      `{"version":1,"date":"2023-01-01","balances":{"51":"1"}}`,
		"не json":       `не json`,
	}
	for name, body := range cases {
		_, err := ReadOpening(openingFile(t, body))
		if !errors.Is(err, ErrOpening) {
			t.Errorf("%s: ошибка %v", name, err)
		}
	}
	if _, err := ReadOpening(filepath.Join(t.TempDir(), "нет.json")); !errors.Is(err, ErrOpening) {
		t.Errorf("нет файла: %v", err)
	}
	if _, err := ReadOpening(openingFile(t, `{"version":1,"date":"2023-01-01","balances":{"51":-5}}`)); err != nil && strings.Contains(err.Error(), "-5") {
		t.Errorf("в тексте ошибки значение: %v", err)
	}
}

func TestCombineSHAKeepsTheRulesHashWithoutOpening(t *testing.T) {
	if got := CombineSHA("abc", nil); got != "abc" {
		t.Errorf("без остатков отпечаток правил должен остаться тем же: %q", got)
	}
	o, _ := ReadOpening(openingFile(t, openingOK))
	a, b := CombineSHA("abc", o), CombineSHA("abd", o)
	if len(a) != 64 || a == "abc" || a == b {
		t.Errorf("отпечаток с остатками: %q, %q", a, b)
	}
	o2, _ := ReadOpening(openingFile(t, strings.Replace(openingOK, "2500", "2501", 1)))
	if CombineSHA("abc", o2) == a {
		t.Error("другие остатки дали тот же отпечаток")
	}
	if CombineSHA("abc", o) != a {
		t.Error("отпечаток не стабилен")
	}
}

func openingBook() []Entry {
	return book(
		ent{date: "2023-01-03", dt: "51", kt: "90.01.1", kop: rub(100), sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-01-03", dt: "50.01", kt: "90.01.1", kop: rub(70), sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-01-04", dt: "51", kt: "50.01", kop: rub(30)},
		ent{date: "2023-01-05", dt: "57.03", kt: "62.Р", kop: rub(10), sk: [3]string{"Розничный покупатель"}},
		ent{date: "2023-01-06", dt: "51", kt: "57.03", kop: rub(10)},
		ent{date: "2023-01-06", dt: "91.02", kt: "51", kop: rub(5)},
	)
}

func TestOpeningBalancesShiftEveryDayByTheSameAmount(t *testing.T) {
	o := testOpts
	o.Cutoff = Day(2023, 1, 6)
	base := mustRun(t, openingBook(), o)
	o.Opening = &Opening{Date: Day(2023, 1, 1), Cash50: rub(500), Account51: rub(1000), Transit57: rub(20)}
	with := mustRun(t, openingBook(), o)
	if len(base.Balances) != 6 || len(with.Balances) != 6 {
		t.Fatalf("дней %d и %d", len(base.Balances), len(with.Balances))
	}
	for i := range base.Balances {
		if with.Balances[i].Money-base.Balances[i].Money != rub(1020) || with.Balances[i].Cash50-base.Balances[i].Cash50 != rub(500) {
			t.Errorf("день %d: сдвиг остатка %d и кассы %d", i, with.Balances[i].Money-base.Balances[i].Money, with.Balances[i].Cash50-base.Balances[i].Cash50)
		}
		if with.Balances[i].Receipts != base.Balances[i].Receipts || with.Balances[i].Payments != base.Balances[i].Payments {
			t.Errorf("день %d: потоки по счетам изменились из-за остатков", i)
		}
	}
	if with.OpeningMoney != rub(1020) || with.OpeningCash50 != rub(500) {
		t.Errorf("остатки перед окном: %d и %d", with.OpeningMoney, with.OpeningCash50)
	}
	if base.OpeningMoney != 0 || base.OpeningCash50 != 0 {
		t.Errorf("без файла остатки перед окном не ноль: %d и %d", base.OpeningMoney, base.OpeningCash50)
	}
	// переводы 57 → 51 не меняют сумму остатка, комиссия уменьшает её один раз: суммы потоков те же, что без остатков
	if sums(with)["расход/Банк и эквайринг"] != sums(base)["расход/Банк и эквайринг"] {
		t.Error("начальные остатки изменили расходы")
	}
}

func TestOpeningDateMustBeTheFirstDayOfTheWindow(t *testing.T) {
	o := testOpts
	o.Opening = &Opening{Date: Day(2022, 12, 31), Account51: 1}
	if _, err := Run(openingBook(), o); !errors.Is(err, ErrOpening) {
		t.Errorf("дата на день раньше окна: %v", err)
	}
	o.Opening = &Opening{Date: Day(2023, 1, 2), Account51: 1}
	if _, err := Run(openingBook(), o); !errors.Is(err, ErrOpening) {
		t.Errorf("дата на день позже начала окна: %v", err)
	}
	o.Opening = &Opening{Date: Day(2023, 1, 1), Account51: 1}
	if _, err := Run(openingBook(), o); err != nil {
		t.Errorf("верная дата: %v", err)
	}
}

func TestControlCountsTheOpeningBalancesAndCatchesTheirLoss(t *testing.T) {
	o := testOpts
	o.Cutoff = Day(2023, 1, 6)
	o.Opening = &Opening{Date: Day(2023, 1, 1), Cash50: rub(500), Account51: rub(1000), Transit57: rub(20)}
	es := openingBook()
	r := mustRun(t, es, o)
	al := NewAliases()
	al.Assign(r)
	rows := BuildRows(r, al)
	c := Control(es, o, r, al, rows)
	if controlHas(c, "С6") {
		t.Fatalf("контроль с остатками нашёл расхождение С6: %v", c.Findings)
	}
	if c.Compared["С6"] != 6 {
		t.Errorf("С6 сравнил %d дней", c.Compared["С6"])
	}
	// строки базы построены с остатками, а контролю остатки не переданы: расхождение обязано найтись
	lost := o
	lost.Opening = nil
	if c2 := Control(es, lost, r, al, rows); !controlHas(c2, "С6") {
		t.Error("контроль без остатков не заметил, что база их содержит")
	}
}

func TestWithoutOpeningTheRowsAreTheSameAsBefore(t *testing.T) {
	o := testOpts
	o.Cutoff = Day(2023, 1, 6)
	a := mustRun(t, openingBook(), o)
	o.Opening = nil
	b := mustRun(t, openingBook(), o)
	al := NewAliases()
	al.Assign(a)
	ra := BuildRows(a, al)
	al2 := NewAliases()
	al2.Assign(b)
	rb := BuildRows(b, al2)
	if len(ra.Balances) != len(rb.Balances) {
		t.Fatal("число снимков")
	}
	for i := range ra.Balances {
		if ra.Balances[i].BalanceKopecks != rb.Balances[i].BalanceKopecks || *ra.Balances[i].CashBalanceKopecks != *rb.Balances[i].CashBalanceKopecks {
			t.Errorf("снимок %d изменился без файла остатков", i)
		}
	}
	if a.Balances[0].Money != 0 || a.Balances[0].Cash50 != 0 {
		t.Errorf("без остатков первый день не с нуля: %d %d", a.Balances[0].Money, a.Balances[0].Cash50)
	}
}

func TestOpeningFileIsRefusedWhenTheBookAlreadyHasOpeningEntries(t *testing.T) {
	o := testOpts
	o.Opening = &Opening{Date: Day(2023, 1, 1), Account51: rub(1)}
	es := book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(1000)},
		ent{date: "2023-01-03", dt: "51", kt: "90.01.1", kop: rub(100), sk: [3]string{"Розничная торговля"}},
	)
	if _, err := Run(es, o); !errors.Is(err, ErrOpening) {
		t.Errorf("остатки в файле и в книге: %v", err)
	}
	// остаток по другому счёту (товары) в книге не мешает: начальные остатки задаются только для 50, 51 и 57
	es = book(
		ent{date: "2022-12-31", dt: "41.01", kt: "000", kop: rub(1000)},
		ent{date: "2023-01-03", dt: "51", kt: "90.01.1", kop: rub(100), sk: [3]string{"Розничная торговля"}},
	)
	if _, err := Run(es, o); err != nil {
		t.Errorf("проводка 000 по товарам: %v", err)
	}
	o.Opening = nil
	if _, err := Run(book(ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(1000)}), o); err != nil {
		t.Errorf("без файла остатков проводки 000 как раньше: %v", err)
	}
}
