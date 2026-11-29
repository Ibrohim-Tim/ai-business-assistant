package chat

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

func TestРасходыЗаМесяц(t *testing.T) {
	a := ask(t, spendReports(), "Расходы за месяц", todayDate)
	if a.Status != AnswerOK || a.Intent != ExpensesTotal || a.Period != PeriodThisMonth {
		t.Fatalf("%+v", a)
	}
	if a.Title != "Показываю: расходы за этот месяц" {
		t.Errorf("заголовок %q", a.Title)
	}
	// фактический период назван в подписи главной цифры: месяц ещё идёт
	sameHeadline(t, a.Headline, "Расходы с 1 по 29 сентября", nb("200 000 ₽"))
	sameNotes(t, a.Notes)
	sameItems(t, a.Items,
		Item{"Аренда", "40% расходов", nb("80 000 ₽")},
		Item{"Зарплата", "35% расходов", nb("70 000 ₽")},
		Item{"Материалы", "15% расходов", nb("30 000 ₽")},
	)
	if a.DataLine != "Данные на "+nb("29 сентября 2026 года") {
		t.Errorf("строка данных %q", a.DataLine)
	}
}

func TestРасходыЗаПрошлыйИДругойМесяц(t *testing.T) {
	f := spendReports()
	a := ask(t, f, "Расходы за прошлый месяц", todayDate)
	if a.Title != "Показываю: расходы за прошлый месяц" || a.Period != PeriodLastMonth {
		t.Errorf("заголовок %q, период %q", a.Title, a.Period)
	}
	sameHeadline(t, a.Headline, "Расходы за август 2026", nb("180 000 ₽"))
	// месяц названным словом: ключ YYYY-MM
	b := ask(t, f, "Расходы в июле", todayDate)
	if b.Title != "Показываю: расходы за июль 2026" || b.Period != "2026-07" {
		t.Errorf("заголовок %q, период %q", b.Title, b.Period)
	}
	sameHeadline(t, b.Headline, "Расходы за июль 2026", nb("170 000 ₽"))
	if got := f.calls[len(f.calls)-1]; got != "expenses:2026-07" {
		t.Errorf("запрошен период %q", got)
	}
}

func TestНаЧтоУходятДеньги(t *testing.T) {
	a := ask(t, spendReports(), "Куда уходят деньги?", todayDate)
	if a.Intent != ExpensesTop || a.Title != "Показываю: на что уходят деньги за этот месяц" {
		t.Errorf("%s %q", a.Intent, a.Title)
	}
	sameHeadline(t, a.Headline, "Расходы с 1 по 29 сентября", nb("200 000 ₽"))
	sameItems(t, a.Items,
		Item{"Аренда", "40% расходов", nb("80 000 ₽")},
		Item{"Зарплата", "35% расходов", nb("70 000 ₽")},
		Item{"Материалы", "15% расходов", nb("30 000 ₽")},
		Item{"Реклама", "6% расходов", nb("12 000 ₽")},
		Item{"Транспорт", "3% расходов", nb("5 000 ₽")},
	)
	// исчезнувшая статья (ноль в периоде) в список не входит; статей с расходом шесть
	sameNotes(t, a.Notes, "Показаны первые 5 статей из 6.")
}

func TestКакИзменилисьРасходы(t *testing.T) {
	a := ask(t, spendReports(), "Как изменились расходы?", todayDate)
	sameHeadline(t, a.Headline, "Расходы с 1 по 29 сентября", nb("200 000 ₽"))
	sameNotes(t, a.Notes,
		"В предыдущем периоде (с 1 по 29 августа): "+nb("160 000 ₽")+".",
		"Расходы выросли на "+nb("40 000 ₽")+" (+25%).")
	sameItems(t, a.Items,
		Item{"Зарплата", "было " + nb("45 000 ₽") + ", стало " + nb("70 000 ₽"), "+" + nb("25 000 ₽")},
		Item{"Материалы", "было " + nb("10 000 ₽") + ", стало " + nb("30 000 ₽"), "+" + nb("20 000 ₽")},
	)
}

// Порог «существенно не изменилось» — 15%: ровно 15% ещё не изменение, 15,01% уже изменение.
func TestПорогИзмененияРасходов(t *testing.T) {
	if expensesNoChangeBps != 1500 || profitNoChangeBps != 1500 {
		t.Fatalf("пороги %d и %d б.п., по ТЗ 1500", expensesNoChangeBps, profitNoChangeBps)
	}
	cases := []struct {
		change int64
		bps    int
		want   string
	}{
		{800_000, 500, "Расходы существенно не изменились: +" + nb("8 000 ₽") + " (+5%)."},
		{2_400_000, 1500, "Расходы существенно не изменились: +" + nb("24 000 ₽") + " (+15%)."},
		{2_401_600, 1501, "Расходы выросли на " + nb("24 016 ₽") + " (+15%)."},
		{-2_401_600, -1501, "Расходы снизились на " + nb("24 016 ₽") + " (\u221215%)."},
		{-2_400_000, -1500, "Расходы существенно не изменились: \u2212" + nb("24 000 ₽") + " (\u221215%)."},
	}
	for _, c := range cases {
		f := spendReports()
		rep := f.exp[PeriodThisMonth]
		cmp := *rep.Comparison
		cmp.ChangeKopecks, cmp.ChangeBps = c.change, ip(c.bps)
		cmp.TotalKopecks = *rep.TotalKopecks - c.change
		rep.Comparison = &cmp
		f.exp[PeriodThisMonth] = rep
		a := ask(t, f, "Как изменились расходы?", todayDate)
		if len(a.Notes) < 2 || a.Notes[1] != c.want {
			t.Errorf("%d б.п.: заметки %q, ждали вторую %q", c.bps, a.Notes, c.want)
		}
	}
}

func TestИзменениеРасходовГраничныеСлучаи(t *testing.T) {
	// раньше расходов не было
	f := spendReports()
	rep := f.exp[PeriodThisMonth]
	cmp := *rep.Comparison
	cmp.TotalKopecks, cmp.ChangeKopecks, cmp.ChangeBps = 0, 20_000_000, nil
	rep.Comparison = &cmp
	f.exp[PeriodThisMonth] = rep
	a := ask(t, f, "Как изменились расходы?", todayDate)
	sameNotes(t, a.Notes[:2], "В предыдущем периоде (с 1 по 29 августа): "+nb("0 ₽")+".", "Раньше расходов не было, поэтому процент изменения не считается.")
	// сравнивать не с чем
	g := spendReports()
	rep = g.exp[PeriodThisMonth]
	rep.Comparison = nil
	g.exp[PeriodThisMonth] = rep
	a = ask(t, g, "Как изменились расходы?", todayDate)
	sameNotes(t, a.Notes, "Сравнить не с чем: данных за предыдущий период нет.")
	if len(a.Items) != 0 {
		t.Errorf("без сравнения строки изменений не нужны: %+v", a.Items)
	}
	// прошлый период начинается раньше данных
	h := spendReports()
	rep = h.exp[PeriodThisMonth]
	rep.DataFrom = rd(2026, time.August, 10)
	h.exp[PeriodThisMonth] = rep
	a = ask(t, h, "Как изменились расходы?", todayDate)
	last := a.Notes[len(a.Notes)-1]
	if last != "Данные начинаются с "+nb("10 августа 2026 года")+", поэтому сравнение может быть неполным." {
		t.Errorf("заметка про данные: %q", a.Notes)
	}
}

func TestРасходыГраничныеСлучаи(t *testing.T) {
	// первое число месяца: период — один день, и это сказано
	f := spendReports()
	rep := f.exp[PeriodThisMonth]
	one := view("2026-09", 2026, 9, 1, 2026, 9, 1, true)
	rep.Period = &one
	rep.AsOf = rd(2026, time.September, 1)
	f.exp[PeriodThisMonth] = rep
	f.bal.AsOf = rd(2026, time.September, 1)
	a := ask(t, f, "Расходы за месяц", todayDate)
	sameHeadline(t, a.Headline, "Расходы за "+nb("1 сентября"), nb("200 000 ₽"))

	// расходов за период нет: слова, а не «0 ₽»
	g := spendReports()
	rep = g.exp[PeriodThisMonth]
	rep.TotalKopecks = i64(0)
	g.exp[PeriodThisMonth] = rep
	a = ask(t, g, "Расходы за месяц", todayDate)
	if a.Status != AnswerOK || a.Headline != nil || a.Message != "Расходов с "+"1 по 29 сентября нет." || a.AsOf == nil {
		t.Errorf("нет расходов: %+v", a)
	}

	// период начинается с данных: итог может быть неполным
	h := spendReports()
	rep = h.exp[PeriodThisMonth]
	rep.DataFrom = rd(2026, time.September, 10)
	h.exp[PeriodThisMonth] = rep
	a = ask(t, h, "Расходы за месяц", todayDate)
	sameNotes(t, a.Notes, "Данные начинаются с "+nb("10 сентября 2026 года")+", поэтому итог может быть неполным.")

	// период целиком раньше первого дня данных
	k := spendReports()
	rep = k.exp[PeriodLastMonth]
	rep.DataFrom = rd(2026, time.September, 10)
	k.exp[PeriodLastMonth] = rep
	a = ask(t, k, "Расходы за прошлый месяц", todayDate)
	if a.Headline != nil || a.Message != "Данные начинаются с "+nb("10 сентября 2026 года")+", за этот период их нет." {
		t.Errorf("до начала данных: %+v", a)
	}

	// месяц позже последних данных: отчёт отвечает ErrInvalidPeriod
	a = ask(t, spendReports(), "Расходы в мае", todayDate)
	if a.Status != AnswerNoData || a.Message != "Данных за этот период пока нет." || a.Headline != nil {
		t.Errorf("период без отчёта: %+v", a)
	}
}

func TestВыручка(t *testing.T) {
	a := ask(t, spendReports(), "Какая выручка?", todayDate)
	if a.Intent != IncomeTotal || a.Title != "Показываю: выручка за этот месяц" {
		t.Errorf("%s %q", a.Intent, a.Title)
	}
	sameHeadline(t, a.Headline, "Выручка с 1 по 29 сентября", nb("450 000 ₽"))
	sameNotes(t, a.Notes, "Расходы за это время: "+nb("200 000 ₽")+".")
	b := ask(t, spendReports(), "Выручка в августе", todayDate)
	sameHeadline(t, b.Headline, "Выручка за август 2026", nb("300 000 ₽"))

	f := spendReports()
	rep := f.prof[PeriodThisMonth]
	rep.IncomeKopecks = i64(0)
	f.prof[PeriodThisMonth] = rep
	a = ask(t, f, "Какая выручка?", todayDate)
	if a.Headline != nil || a.Message != "Поступлений с 1 по 29 сентября нет." {
		t.Errorf("нет выручки: %+v", a)
	}
}

func TestПрибыль(t *testing.T) {
	a := ask(t, spendReports(), "Прибыль за месяц", todayDate)
	if a.Title != "Показываю: прибыль за этот месяц" {
		t.Errorf("заголовок %q", a.Title)
	}
	sameHeadline(t, a.Headline, "Прибыль с 1 по 29 сентября", nb("250 000 ₽"))
	sameNotes(t, a.Notes, "Доходы: "+nb("450 000 ₽")+", расходы: "+nb("200 000 ₽")+".", "Рентабельность: 56%.")

	// убыток: подпись «Убыток», сумма по модулю, рентабельности нет
	f := spendReports()
	rep := f.prof[PeriodThisMonth]
	rep.IncomeKopecks, rep.ExpenseKopecks, rep.ProfitKopecks, rep.MarginBps = i64(10_000_000), i64(31_400_000), i64(-21_400_000), ip(-21400)
	f.prof[PeriodThisMonth] = rep
	a = ask(t, f, "Прибыль за месяц", todayDate)
	sameHeadline(t, a.Headline, "Убыток с 1 по 29 сентября", nb("214 000 ₽"))
	sameNotes(t, a.Notes, "Доходы: "+nb("100 000 ₽")+", расходы: "+nb("314 000 ₽")+".")

	// ни доходов, ни расходов за период
	g := spendReports()
	rep = g.prof[PeriodThisMonth]
	rep.IncomeKopecks, rep.ExpenseKopecks, rep.ProfitKopecks = i64(0), i64(0), i64(0)
	g.prof[PeriodThisMonth] = rep
	a = ask(t, g, "Прибыль за месяц", todayDate)
	if a.Headline != nil || a.Message != "Поступлений и расходов с 1 по 29 сентября нет." {
		t.Errorf("пустой период: %+v", a)
	}
	// доходы равны расходам: настоящий нуль прибыли показывается числом
	h := spendReports()
	rep = h.prof[PeriodThisMonth]
	rep.IncomeKopecks, rep.ExpenseKopecks, rep.ProfitKopecks = i64(5_000_000), i64(5_000_000), i64(0)
	h.prof[PeriodThisMonth] = rep
	a = ask(t, h, "Прибыль за месяц", todayDate)
	sameHeadline(t, a.Headline, "Прибыль с 1 по 29 сентября", nb("0 ₽"))
}

func TestКакИзмениласьПрибыль(t *testing.T) {
	a := ask(t, spendReports(), "Как изменилась прибыль?", todayDate)
	sameHeadline(t, a.Headline, "Прибыль с 1 по 29 сентября", nb("250 000 ₽"))
	sameNotes(t, a.Notes,
		"Доходы: "+nb("450 000 ₽")+", расходы: "+nb("200 000 ₽")+".",
		"Рентабельность: 56%.",
		"В предыдущем периоде (с 1 по 29 августа): прибыль "+nb("240 000 ₽")+".",
		"Прибыль существенно не изменилась: +"+nb("10 000 ₽")+" (+4%).",
		"Доходы: "+nb("450 000 ₽")+" против "+nb("400 000 ₽")+".",
		"Расходы: "+nb("200 000 ₽")+" против "+nb("160 000 ₽")+".")

	set := func(f *fakeReports, change int64, bps *int, prev int64) {
		rep := f.prof[PeriodThisMonth]
		cmp := *rep.Comparison
		cmp.ProfitChangeKopecks, cmp.ProfitChangeBps, cmp.ProfitKopecks = change, bps, prev
		rep.Comparison = &cmp
		f.prof[PeriodThisMonth] = rep
	}
	f := spendReports()
	set(f, 12_000_000, ip(10000), 12_000_000)
	a = ask(t, f, "Как изменилась прибыль?", todayDate)
	if got := a.Notes[3]; got != "Результат вырос на "+nb("120 000 ₽")+" (+100%)." {
		t.Errorf("рост: %q", a.Notes)
	}
	f = spendReports()
	set(f, -8_000_000, ip(-3333), 24_000_000)
	a = ask(t, f, "Как изменилась прибыль?", todayDate)
	if got := a.Notes[3]; got != "Результат снизился на "+nb("80 000 ₽")+" (\u221233%)." {
		t.Errorf("снижение: %q", a.Notes)
	}
	// прошлый период — убыток: слово «убыток», модуль суммы
	f = spendReports()
	set(f, 46_400_000, ip(21667), -21_400_000)
	a = ask(t, f, "Как изменилась прибыль?", todayDate)
	if got := a.Notes[2]; got != "В предыдущем периоде (с 1 по 29 августа): убыток "+nb("214 000 ₽")+"." {
		t.Errorf("прошлый убыток: %q", got)
	}
	// прошлая прибыль равна нулю: процента нет
	f = spendReports()
	set(f, 25_000_000, nil, 0)
	a = ask(t, f, "Как изменилась прибыль?", todayDate)
	if got := a.Notes[3]; got != "Прошлая прибыль равна нулю, поэтому процент изменения не считается; изменение: +"+nb("250 000 ₽")+"." {
		t.Errorf("нулевая прошлая: %q", got)
	}
	// сравнивать не с чем
	f = spendReports()
	rep := f.prof[PeriodThisMonth]
	rep.Comparison = nil
	f.prof[PeriodThisMonth] = rep
	a = ask(t, f, "Как изменилась прибыль?", todayDate)
	if got := a.Notes[len(a.Notes)-1]; got != "Сравнить не с чем: данных за предыдущий период нет." {
		t.Errorf("без сравнения: %q", got)
	}
}

func TestНаСколькоХватитДенег(t *testing.T) {
	a := ask(t, spendReports(), "На сколько хватит денег?", todayDate)
	if a.Title != "Показываю: на сколько хватит денег" {
		t.Errorf("заголовок %q", a.Title)
	}
	// остаток 412 300 ₽, средние расходы июня–августа 27,6 млн коп. за 92 дня = 3 000 ₽ в день, 137 дней
	sameHeadline(t, a.Headline, "Денег хватит примерно на", nb("137 дней"))
	sameNotes(t, a.Notes,
		"Остаток "+nb("412 300 ₽")+", средние расходы за три последних месяца "+nb("3 000 ₽")+" в день.",
		"Поступления не учитываются, выплаты собственнику и налоги в расходы не входят.",
		"По известным платежам на 30 дней кассового разрыва нет; регулярные расходы и продажи в эту проверку не входят.")
	if a.AsOf == nil || a.DataLine == "" {
		t.Errorf("нет даты данных")
	}
}

func TestЗапасХодаСклоняетДни(t *testing.T) {
	for _, c := range []struct {
		balance int64
		want    string
	}{
		{300_000 * 21, nb("21 день")},
		{300_000 * 22, nb("22 дня")},
		{300_000 * 25, nb("25 дней")},
		{300_000 * 1, nb("1 день")},
		{300_000*11 + 1, nb("11 дней")},
	} {
		f := spendReports()
		f.bal.BalanceKopecks = c.balance
		a := ask(t, f, "На сколько хватит денег?", todayDate)
		if a.Headline == nil || a.Headline.Value != c.want {
			t.Errorf("остаток %d коп.: %+v, ждали %s", c.balance, a.Headline, c.want)
		}
	}
}

func TestЗапасХодаГраничныеСлучаи(t *testing.T) {
	// остаток нулевой и отрицательный: слова, а не «0 дней»
	for _, bal := range []int64{0, -500_000} {
		f := spendReports()
		f.bal.BalanceKopecks = bal
		a := ask(t, f, "На сколько хватит денег?", todayDate)
		if a.Headline != nil || a.Message != "Денег на счетах нет: остаток нулевой или отрицательный." {
			t.Errorf("остаток %d: %+v", bal, a)
		}
	}
	// истории не хватает: двух завершённых месяцев мало, неполный месяц не считается
	f := spendReports()
	rep := f.prof[PeriodThisMonth]
	rep.Months = rep.Months[len(rep.Months)-3:] // июль, август, неполный сентябрь
	f.prof[PeriodThisMonth] = rep
	a := ask(t, f, "На сколько хватит денег?", todayDate)
	if a.Headline != nil || len(a.Notes) == 0 || a.Notes[0] != "Не хватает истории: нужны три завершённых месяца подряд с известными расходами." {
		t.Errorf("мало истории: %+v", a)
	}
	// пропуск месяца обрывает цепочку
	g := spendReports()
	rep = g.prof[PeriodThisMonth]
	rep.Months = append([]reports.ProfitMonth(nil), rep.Months...)
	rep.Months[3].ExpenseKopecks, rep.Months[3].ProfitKopecks = nil, nil // июль неизвестен
	g.prof[PeriodThisMonth] = rep
	a = ask(t, g, "На сколько хватит денег?", todayDate)
	if a.Headline != nil {
		t.Errorf("пропущенный месяц: %+v", a.Headline)
	}
	// расходов за три месяца не было
	h := spendReports()
	rep = h.prof[PeriodThisMonth]
	rep.Months = append([]reports.ProfitMonth(nil), rep.Months...)
	for i := 2; i <= 4; i++ {
		rep.Months[i].ExpenseKopecks = i64(0)
	}
	h.prof[PeriodThisMonth] = rep
	if a = ask(t, h, "На сколько хватит денег?", todayDate); a.Headline != nil {
		t.Errorf("нулевые расходы: %+v", a.Headline)
	}
	// отчёт прибыли за период недоступен (месяц позже данных): ответ без запаса, кассовый разрыв всё равно считается
	k := spendReports()
	delete(k.prof, PeriodThisMonth)
	if a = ask(t, k, "На сколько хватит денег?", todayDate); a.Headline != nil || a.Status != AnswerOK {
		t.Errorf("без отчёта прибыли: %+v", a)
	}
}

// Кассовый разрыв по известным платежам называет дату и минимум; без долгов клиентов и с ними текст разный.
func TestЗапасХодаКассовыйРазрыв(t *testing.T) {
	asOf := rd(2026, time.September, 29)
	gap := func(rec []reports.ReceivableItem, payAmount int64) *fakeReports {
		f := spendReports()
		f.bal.BalanceKopecks = 1_000_000
		f.rec = reports.ReceivablesReport{AsOf: asOf, Items: rec}
		f.pay = reports.PayablesReport{AsOf: asOf, Items: []reports.PayableItem{{Counterparty: "Омега", AmountKopecks: payAmount, DueDate: rd(2026, time.October, 4), DaysUntilDue: ip(5)}}}
		f.dl = reports.DeadlinesReport{AsOf: asOf}
		return f
	}
	// долг вернут — разрыва с ним нет, без него есть
	f := gap([]reports.ReceivableItem{{Counterparty: "Альфа", AmountKopecks: 3_000_000, DueDate: rd(2026, time.October, 2), DaysOverdue: ip(0)}}, 2_000_000)
	a := ask(t, f, "На сколько хватит денег?", todayDate)
	want := "Если долги не вернут, по известным платежам на 30 дней остаток уйдёт в минус " + nb("4 октября 2026 года") + ", минимум: \u2212" + nb("10 000 ₽") + "."
	if got := a.Notes[len(a.Notes)-1]; got != want {
		t.Errorf("без долгов: %q", got)
	}
	// разрыв остаётся и с долгами
	f = gap([]reports.ReceivableItem{{Counterparty: "Альфа", AmountKopecks: 1_000_000, DueDate: rd(2026, time.October, 2), DaysOverdue: ip(0)}}, 5_000_000)
	a = ask(t, f, "На сколько хватит денег?", todayDate)
	want = "По известным платежам и ожидаемым поступлениям на 30 дней остаток уйдёт в минус " + nb("4 октября 2026 года") + ", минимум: \u2212" + nb("30 000 ₽") + "."
	if got := a.Notes[len(a.Notes)-1]; got != want {
		t.Errorf("с долгами: %q", got)
	}
}

// Запас хода чата считается так же, как правило insights.Runway: везде, где правило ставит флаг, дни и расходы в день те же.
func TestЗапасХодаСовпадаетСПравилом(t *testing.T) {
	f := spendReports()
	prof := f.prof[PeriodThisMonth]
	checked := 0
	for _, balance := range []int64{1, 300_000, 3_000_000, 4_200_000, 4_199_999, 8_000_000, 8_700_000, 8_999_999, 9_000_000} {
		for _, falling := range []bool{true, false} {
			bal := f.bal
			bal.BalanceKopecks = balance
			change := int64(-1)
			if !falling {
				change = 1
			}
			bal.Change30dKopecks = &change
			// убыток нужен правилу, когда остаток растёт: считаем расходы больше доходов
			p := prof
			p.Months = append([]reports.ProfitMonth(nil), prof.Months...)
			if !falling {
				for i := 2; i <= 4; i++ {
					p.Months[i].ProfitKopecks = i64(-1_000_000)
				}
			}
			res := insights.Runway(bal, p)
			if len(res.Flags) == 0 {
				continue
			}
			facts := res.Flags[0].Facts.(insights.RunwayFacts)
			est, ok := estimateRunway(bal, p)
			if !ok || est.days != facts.Days || est.daily != facts.DailyExpenseKopecks {
				t.Errorf("остаток %d (падает %v): чат %v/%v/%v, правило %d дней, %d в день", balance, falling, est.days, est.daily, ok, facts.Days, facts.DailyExpenseKopecks)
			}
			checked++
		}
	}
	if checked < 8 {
		t.Errorf("сверено всего %d сочетаний, ждали не меньше 8", checked)
	}
	// нулевой и отрицательный остаток: правило ставит critical с нулём дней, чат даёт ноль дней и «денег нет»
	bal := f.bal
	bal.BalanceKopecks = 0
	res := insights.Runway(bal, prof)
	if len(res.Flags) == 0 || res.Flags[0].Facts.(insights.RunwayFacts).Days != 0 {
		t.Fatalf("правило при нулевом остатке: %+v", res)
	}
	if est, ok := estimateRunway(bal, prof); !ok || est.days != 0 {
		t.Errorf("чат при нулевом остатке: %+v %v", est, ok)
	}
}

func TestКакДела(t *testing.T) {
	f := spendReports()
	f.lenient = true
	a := ask(t, f, "Как дела?", todayDate)
	if a.Title != "Показываю: как у вас дела" || a.Status != AnswerOK || a.Headline != nil {
		t.Fatalf("%+v", a)
	}
	// текст — карточка «Обзора» существующего кода, без модели
	ev, err := insights.Evaluate(context.Background(), f, testClient)
	if err != nil {
		t.Fatal(err)
	}
	card := insights.NewNarrator(nil).Card(context.Background(), ev)
	if a.Message != card.Main || a.Message == "" {
		t.Errorf("главная фраза %q, карточка %q", a.Message, card.Main)
	}
	want := append(append([]string(nil), card.Notes...), card.Others...)
	sameNotes(t, a.Notes, want...)
	if a.AsOf == nil || !a.AsOf.Equal(asOfDate) || a.DataLine == "" {
		t.Errorf("дата данных %v", a.AsOf)
	}
	// без данных: «данных пока нет», не карточка
	b := answerFor(t, &fakeReports{lenient: true}, Result{Status: StatusRouted, Intent: Overview}, todayDate)
	if b.Status != AnswerNoData || b.Message != noDataText {
		t.Errorf("пустая база: %+v", b)
	}
}

// Пустая база для интентов 3б: «данных пока нет», без нулей, главной цифры и строк.
func TestПустаяБазаДляРасходовИПрибыли(t *testing.T) {
	f := &fakeReports{
		exp:     map[string]reports.ExpensesReport{PeriodThisMonth: {Categories: []reports.ExpenseCategory{}}},
		prof:    map[string]reports.ProfitReport{PeriodThisMonth: {Months: []reports.ProfitMonth{}}},
		lenient: true,
	}
	for _, in := range []Intent{ExpensesTotal, ExpensesChange, ExpensesTop, IncomeTotal, ProfitTotal, ProfitChange, BalanceRunway, Overview} {
		r := Result{Status: StatusRouted, Intent: in}
		if infoOf(in).HasPeriod {
			r.Period = PeriodThisMonth
		}
		a := answerFor(t, f, r, todayDate)
		if a.Status != AnswerNoData || a.Headline != nil || len(a.Items) != 0 || a.AsOf != nil || a.Message != noDataText {
			t.Errorf("%s: %+v", in, a)
		}
		if strings.ContainsAny(a.Message, "0123456789") {
			t.Errorf("%s: цифры в тексте «данных нет»", in)
		}
	}
}

func TestОшибкиОтчётовРасходовИПрибыли(t *testing.T) {
	boom := errors.New("сбой базы")
	f := spendReports()
	f.err = boom
	for _, in := range []Intent{ExpensesTotal, IncomeTotal, ProfitChange, BalanceRunway, Overview} {
		r := Result{Status: StatusRouted, Intent: in}
		if infoOf(in).HasPeriod {
			r.Period = PeriodThisMonth
		}
		if _, err := NewAssembler(f).Answer(context.Background(), testClient, r, todayDate); !errors.Is(err, boom) {
			t.Errorf("%s: ошибка %v", in, err)
		}
	}
}

// Каждый интент каталога собирается без ошибки на данных, и заголовок каждого называет понятый вопрос.
func TestВсеИнтентыКаталогаСобираются(t *testing.T) {
	f := spendReports()
	f.lenient = true
	for _, in := range catalog {
		r := Result{Status: StatusRouted, Intent: in.Intent}
		if in.HasPeriod {
			r.Period = PeriodThisMonth
		}
		a := answerFor(t, f, r, todayDate)
		if a.Status != AnswerOK || !strings.HasPrefix(a.Title, "Показываю: ") || len(a.Suggestions) < 3 {
			t.Errorf("%s: %+v", in.Intent, a)
		}
		if a.Headline == nil && a.Message == "" {
			t.Errorf("%s: нет ни цифры, ни текста", in.Intent)
		}
		if in.HasPeriod && !strings.Contains(a.Title, "за этот месяц") {
			t.Errorf("%s: в заголовке нет периода: %q", in.Intent, a.Title)
		}
		if a.Headline != nil && strings.HasSuffix(strings.TrimSpace(a.Headline.Label), ":") {
			t.Errorf("%s: подпись главной цифры кончается двоеточием: %q", in.Intent, a.Headline.Label)
		}
	}
}

// Порог «существенно не изменилась» у прибыли: ровно 15% ещё не изменение, 15,01% уже изменение, знак важен.
func TestПорогИзмененияПрибыли(t *testing.T) {
	cases := []struct {
		change int64
		bps    int
		want   string
	}{
		{1_000_000, 417, "Прибыль существенно не изменилась: +" + nb("10 000 ₽") + " (+4%)."},
		{3_600_000, 1500, "Прибыль существенно не изменилась: +" + nb("36 000 ₽") + " (+15%)."},
		{3_602_400, 1501, "Результат вырос на " + nb("36 024 ₽") + " (+15%)."},
		{-3_602_400, -1501, "Результат снизился на " + nb("36 024 ₽") + " (\u221215%)."},
		{-3_600_000, -1500, "Прибыль существенно не изменилась: \u2212" + nb("36 000 ₽") + " (\u221215%)."},
	}
	for _, c := range cases {
		f := spendReports()
		rep := f.prof[PeriodThisMonth]
		cmp := *rep.Comparison
		cmp.ProfitChangeKopecks, cmp.ProfitChangeBps = c.change, ip(c.bps)
		rep.Comparison = &cmp
		f.prof[PeriodThisMonth] = rep
		a := ask(t, f, "Как изменилась прибыль?", todayDate)
		if len(a.Notes) < 4 || a.Notes[3] != c.want {
			t.Errorf("%d б.п.: заметки %q, ждали четвёртую %q", c.bps, a.Notes, c.want)
		}
	}
}

func TestПрибыльЗаПериодБезОтчёта(t *testing.T) {
	a := ask(t, spendReports(), "Прибыль в мае", todayDate)
	if a.Status != AnswerNoData || a.Message != "Данных за этот период пока нет." || a.Headline != nil {
		t.Errorf("период без отчёта: %+v", a)
	}
	b := ask(t, spendReports(), "Выручка в мае", todayDate)
	if b.Status != AnswerNoData || b.Headline != nil {
		t.Errorf("выручка за период без отчёта: %+v", b)
	}
}

// Статьи, которые изменились сильнее всего: исчезнувшая и новая называются словами, а не двумя суммами.
func TestИсчезнувшаяИНоваяСтатья(t *testing.T) {
	f := spendReports()
	rep := f.exp[PeriodThisMonth]
	rep.Categories = []reports.ExpenseCategory{
		cat("Аренда", 8_000_000, 8_000_000, 4000, ip(0)),
		cat("Подарки", 3_000_000, 0, 1500, nil),          // новая
		cat("Командировки", 0, 5_000_000, 0, ip(-10000)), // исчезла
	}
	f.exp[PeriodThisMonth] = rep
	a := ask(t, f, "Как изменились расходы?", todayDate)
	sameItems(t, a.Items,
		Item{"Командировки", "статьи больше нет, было " + nb("50 000 ₽"), "\u2212" + nb("50 000 ₽")},
		Item{"Подарки", "новая статья, стало " + nb("30 000 ₽"), "+" + nb("30 000 ₽")},
	)
}

// Запас хода берётся только из трёх завершённых месяцев ПОДРЯД: неизвестный последний месяц и дыра в ряду его не дают.
func TestЗапасХодаЦепочкаМесяцев(t *testing.T) {
	f := spendReports()
	bal := f.bal
	months := func() []reports.ProfitMonth {
		return append([]reports.ProfitMonth(nil), f.prof[PeriodThisMonth].Months...)
	}
	profWith := func(ms []reports.ProfitMonth) reports.ProfitReport {
		p := f.prof[PeriodThisMonth]
		p.Months = ms
		return p
	}
	if _, ok := estimateRunway(bal, profWith(months())); !ok {
		t.Fatalf("исходный ряд должен считаться")
	}
	// последний завершённый месяц (август) неизвестен: раньше трёх подряд нет
	ms := months()
	ms[4].ExpenseKopecks, ms[4].ProfitKopecks = nil, nil
	if _, ok := estimateRunway(bal, profWith(ms)); ok {
		t.Errorf("август неизвестен, а запас хода посчитан по апрелю–июлю")
	}
	// в ряду нет июля: июнь и август не соседи
	ms = months()
	ms = append(ms[:3], ms[4:]...)
	if _, ok := estimateRunway(bal, profWith(ms)); ok {
		t.Errorf("в ряду нет июля, а запас хода посчитан")
	}
	// as_of отчётов разные: сверять нечего
	p := profWith(months())
	p.AsOf = rd(2026, time.September, 28)
	if _, ok := estimateRunway(bal, p); ok {
		t.Errorf("as_of баланса и прибыли разные, а запас хода посчитан")
	}
	bal.AsOf = nil
	if _, ok := estimateRunway(bal, profWith(months())); ok {
		t.Errorf("as_of баланса неизвестен, а запас хода посчитан")
	}
}

// «Как дела» собирает карточку целиком: главная фраза, оговорки и остальные находки (когда флагов несколько).
func TestКакДелаСОстальнымиНаходками(t *testing.T) {
	f := spendReports()
	f.lenient = true
	f.bal.BalanceKopecks = 1_000_000 // денег меньше, чем платёж через пять дней: кассовый разрыв и просроченная дебиторка вместе
	f.pay.Items = []reports.PayableItem{{Counterparty: "Омега", AmountKopecks: 2_000_000, DueDate: rd(2026, time.October, 4), DaysUntilDue: ip(5)}}
	f.dl = reports.DeadlinesReport{AsOf: rd(2026, time.September, 29)}
	ev, err := insights.Evaluate(context.Background(), f, testClient)
	if err != nil {
		t.Fatal(err)
	}
	card := insights.NewNarrator(nil).Card(context.Background(), ev)
	if len(card.Others) == 0 {
		t.Fatalf("фикстура не даёт двух находок: остальных нет (%+v)", card)
	}
	a := ask(t, f, "Как дела?", todayDate)
	want := append(append([]string(nil), card.Notes...), card.Others...)
	sameNotes(t, a.Notes, want...)
	if a.Message != card.Main {
		t.Errorf("главная фраза %q, карточка %q", a.Message, card.Main)
	}
}

// Печатает ответ каждого интента на вымышленных данных для просмотра глазами: go test -v -run TestПримерыОтветовДляПросмотра.
func TestПримерыОтветовДляПросмотра(t *testing.T) {
	f := spendReports()
	f.lenient = true
	for _, in := range catalog {
		r := Result{Status: StatusRouted, Intent: in.Intent}
		if in.HasPeriod {
			r.Period = PeriodThisMonth
		}
		a := answerFor(t, f, r, todayDate)
		var sb strings.Builder
		sb.WriteString("\n" + a.Title + "\n")
		if a.Headline != nil {
			sb.WriteString("  " + a.Headline.Label + "\n    " + a.Headline.Value + "\n")
		}
		if a.Message != "" {
			sb.WriteString("  " + a.Message + "\n")
		}
		for _, n := range a.Notes {
			sb.WriteString("  · " + n + "\n")
		}
		for _, it := range a.Items {
			sb.WriteString("  - " + it.Name + " | " + it.Detail + " | " + it.Amount + "\n")
		}
		sb.WriteString("  " + a.DataLine)
		t.Log(sb.String())
	}
}
