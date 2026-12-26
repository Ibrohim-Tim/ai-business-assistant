package import1c

import (
	"testing"
)

// Остаток по дням раздельно: расчётный счёт 51, деньги в пути 57 и касса 50. Выдуманный клиент: продажа картой, поступление на счёт за вычетом комиссии.

func cardWeek() []Entry {
	return book(
		ent{date: "2023-01-02", dt: "57.03", kt: "62.Р", kop: rub(1000), sk: [3]string{"Розничный покупатель"}},
		ent{date: "2023-01-02", dt: "51", kt: "90.01.1", kop: rub(300), sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-01-04", dt: "51", kt: "57.03", kop: rub(980)},
		ent{date: "2023-01-04", dt: "91.02", kt: "57.03", kop: rub(20), sd: [3]string{"Комиссия банка за эквайринг"}},
		ent{date: "2023-01-05", dt: "50.01", kt: "51", kop: rub(100)},
	)
}

func splitOpts() Options {
	o := testOpts
	o.Cutoff = Day(2023, 1, 5)
	return o
}

func TestBalanceIsSplitBetweenAccount51TransitAndCash(t *testing.T) {
	r := mustRun(t, cardWeek(), splitOpts())
	want := []struct{ acc, transit, cash int64 }{
		{0, 0, 0},                                 // 1 января
		{rub(300), rub(1000), 0},                  // продажа картой: деньги в пути
		{rub(300), rub(1000), 0},                  // 3 января без движения
		{rub(300 + 980), rub(1000 - 980 - 20), 0}, // поступление и комиссия: путь пуст
		{rub(300 + 980 - 100), 0, rub(100)},       // взнос в кассу
	}
	if len(r.Balances) != len(want) {
		t.Fatalf("дней %d, ожидалось %d", len(r.Balances), len(want))
	}
	for i, w := range want {
		b := r.Balances[i]
		if b.Account51 != w.acc || b.Transit57 != w.transit || b.Cash50 != w.cash {
			t.Errorf("день %d: 51 = %d, 57 = %d, касса %d; ожидалось %d, %d, %d", i+1, b.Account51, b.Transit57, b.Cash50, w.acc, w.transit, w.cash)
		}
		if b.Money != b.Account51+b.Transit57 {
			t.Errorf("день %d: 51+57 = %d, а составляющие дают %d", i+1, b.Money, b.Account51+b.Transit57)
		}
	}
}

func TestAcquiringFeeReducesTheTransitOnceAndIsOneExpense(t *testing.T) {
	r := mustRun(t, cardWeek(), splitOpts())
	if got := sums(r)["расход "+CatBank]; got != rub(20) {
		t.Errorf("комиссия эквайринга в расходах: %d, ожидалось ровно одна комиссия %d", got, rub(20))
	}
	last := r.Balances[len(r.Balances)-1]
	if last.Transit57 != 0 {
		t.Errorf("деньги в пути после поступления и комиссии: %d, ожидался ноль (комиссия учтена дважды или ни разу)", last.Transit57)
	}
	var all int64
	for k, v := range sums(r) {
		if len(k) >= len("расход") && k[:len("расход")] == "расход" {
			all += v
		}
	}
	if all != rub(20) {
		t.Errorf("все расходы %d: перевод 57 → 51 и взнос в кассу не расходы, комиссия одна", all)
	}
	// продажа картой: доход признаётся по дате поступления в полной сумме (нетто плюс комиссия), а не вторым разом на комиссию
	if got := excl(r)[ExCardTransit]; got != 0 {
		t.Errorf("деньги в пути в исключениях на отсечку: %d, ожидался ноль", got)
	}
}

func TestOpeningBalancesStartTheComponentsToo(t *testing.T) {
	o := splitOpts()
	o.Opening = &Opening{Date: Day(2023, 1, 1), Cash50: rub(40), Account51: rub(5000), Transit57: rub(70)}
	r := mustRun(t, cardWeek(), o)
	first, last := r.Balances[0], r.Balances[len(r.Balances)-1]
	if first.Account51 != rub(5000) || first.Transit57 != rub(70) || first.Cash50 != rub(40) || first.Money != rub(5070) {
		t.Errorf("первый день: %d %d %d %d", first.Account51, first.Transit57, first.Cash50, first.Money)
	}
	if last.Account51 != rub(5000+300+980-100) || last.Transit57 != rub(70) || last.Cash50 != rub(140) {
		t.Errorf("последний день: 51 = %d, 57 = %d, касса %d", last.Account51, last.Transit57, last.Cash50)
	}
}

func TestRowsCarryTheComponentsAndTheyAddUpToTheBalance(t *testing.T) {
	o := splitOpts()
	o.Opening = &Opening{Date: Day(2023, 1, 1), Cash50: rub(40), Account51: rub(5000), Transit57: rub(70)}
	es := cardWeek()
	r := mustRun(t, es, o)
	al := NewAliases()
	al.Assign(r)
	rows := BuildRows(r, al)
	for i, b := range rows.Balances {
		if b.AccountBalanceKopecks == nil || b.TransitBalanceKopecks == nil || b.CashBalanceKopecks == nil {
			t.Fatalf("снимок %d: составляющие не записаны", i)
		}
		if *b.AccountBalanceKopecks+*b.TransitBalanceKopecks != b.BalanceKopecks {
			t.Errorf("снимок %d: составляющие дают %d, остаток %d", i, *b.AccountBalanceKopecks+*b.TransitBalanceKopecks, b.BalanceKopecks)
		}
		if *b.AccountBalanceKopecks != r.Balances[i].Account51 || *b.TransitBalanceKopecks != r.Balances[i].Transit57 {
			t.Errorf("снимок %d: составляющие не те, что у движка", i)
		}
	}
	if c := Control(es, o, r, al, rows); len(c.Findings) != 0 {
		t.Fatalf("контроль нашёл расхождения: %v", c.Findings)
	}
}

func TestControlCatchesAWrongOrMissingComponent(t *testing.T) {
	o := splitOpts()
	es := cardWeek()
	r := mustRun(t, es, o)
	al := NewAliases()
	al.Assign(r)
	cases := map[string]func(rows *Rows){
		"деньги в пути сдвинуты в расчётный счёт": func(rows *Rows) {
			for i := range rows.Balances {
				a, p := *rows.Balances[i].AccountBalanceKopecks+rub(1), *rows.Balances[i].TransitBalanceKopecks-rub(1)
				rows.Balances[i].AccountBalanceKopecks, rows.Balances[i].TransitBalanceKopecks = &a, &p
			}
		},
		"нет расчётного счёта": func(rows *Rows) { rows.Balances[2].AccountBalanceKopecks = nil },
		"нет денег в пути":     func(rows *Rows) { rows.Balances[2].TransitBalanceKopecks = nil },
		"нет кассы":            func(rows *Rows) { rows.Balances[2].CashBalanceKopecks = nil },
		"касса на копейку": func(rows *Rows) {
			c := *rows.Balances[3].CashBalanceKopecks + 1
			rows.Balances[3].CashBalanceKopecks = &c
		},
	}
	for name, mutate := range cases {
		rows := BuildRows(r, al)
		mutate(&rows)
		c := Control(es, o, r, al, rows)
		found := false
		for _, f := range c.Findings {
			if len(f.Check) >= len("С6 ") && f.Check[:len("С6 ")] == "С6 " {
				found = true
			}
		}
		if !found {
			t.Errorf("%s: контроль не заметил (находки: %v)", name, c.Findings)
		}
	}
}

func TestAnInternalTransferBetween57And51IsCountedByTheControlSeparately(t *testing.T) {
	// перевод 57 → 51 не меняет 51+57, но двигает составляющие: контроль обязан его видеть
	o := splitOpts()
	es := book(
		ent{date: "2023-01-02", dt: "57.03", kt: "62.Р", kop: rub(500), sk: [3]string{"Розничный покупатель"}},
		ent{date: "2023-01-03", dt: "51", kt: "57.03", kop: rub(500)},
	)
	r := mustRun(t, es, o)
	al := NewAliases()
	al.Assign(r)
	rows := BuildRows(r, al)
	if c := Control(es, o, r, al, rows); len(c.Findings) != 0 {
		t.Fatalf("контроль: %v", c.Findings)
	}
	if b := r.Balances[2]; b.Account51 != rub(500) || b.Transit57 != 0 || b.Money != rub(500) {
		t.Errorf("после перевода: 51 = %d, 57 = %d, 51+57 = %d", b.Account51, b.Transit57, b.Money)
	}
	if b := r.Balances[1]; b.Account51 != 0 || b.Transit57 != rub(500) || b.Money != rub(500) {
		t.Errorf("до перевода: 51 = %d, 57 = %d, 51+57 = %d", b.Account51, b.Transit57, b.Money)
	}
}

func TestMovementsBeforeTheWindowStartTheComponentsToo(t *testing.T) {
	es := book(
		ent{date: "2022-12-20", dt: "51", kt: "90.01.1", kop: rub(300), sk: [3]string{"Розничная торговля"}},
		ent{date: "2022-12-21", dt: "57.03", kt: "62.Р", kop: rub(70), sk: [3]string{"Розничный покупатель"}},
		ent{date: "2022-12-22", dt: "50.01", kt: "51", kop: rub(25)},
		ent{date: "2023-01-03", dt: "51", kt: "90.01.1", kop: rub(10), sk: [3]string{"Розничная торговля"}},
	)
	o := splitOpts()
	o.Opening = &Opening{Date: Day(2023, 1, 1), Account51: rub(1000), Transit57: rub(5), Cash50: rub(2)}
	r := mustRun(t, es, o)
	if r.OpeningMoney != rub(1000+5+300-25+70) || r.OpeningCash50 != rub(2+25) {
		t.Errorf("остатки перед окном: %d и %d", r.OpeningMoney, r.OpeningCash50)
	}
	first := r.Balances[0]
	if first.Account51 != rub(1000+300-25) || first.Transit57 != rub(5+70) || first.Cash50 != rub(27) {
		t.Errorf("первый день окна: 51 = %d, 57 = %d, касса %d", first.Account51, first.Transit57, first.Cash50)
	}
	if last := r.Balances[2]; last.Account51 != rub(1000+300-25+10) || last.Transit57 != rub(75) {
		t.Errorf("3 января: 51 = %d, 57 = %d", last.Account51, last.Transit57)
	}
}
