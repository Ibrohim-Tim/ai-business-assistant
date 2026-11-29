package chat

import (
	"context"
	"errors"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

func sameHeadline(t *testing.T, got *Headline, label, value string) {
	t.Helper()
	if got == nil || got.Label != label || got.Value != value {
		t.Errorf("главная цифра: %+v, ждали {%q %q}", got, label, value)
	}
}

func sameNotes(t *testing.T, got []string, want ...string) {
	t.Helper()
	if len(got) == 0 && len(want) == 0 {
		return
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("заметки:\n  получили %q\n  ждали    %q", got, want)
	}
}

func sameItems(t *testing.T, got []Item, want ...Item) {
	t.Helper()
	if len(got) == 0 && len(want) == 0 {
		return
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("строки списка:\n  получили %q\n  ждали    %q", got, want)
	}
}

func TestОстатокНаСчетах(t *testing.T) {
	a := ask(t, demoReports(), "Сколько на счетах?", todayDate)
	if a.Status != AnswerOK || a.Intent != BalanceNow || a.Period != "" {
		t.Fatalf("статус и интент: %+v", a)
	}
	if a.Title != "Показываю: остаток на счетах" {
		t.Errorf("заголовок %q", a.Title)
	}
	sameHeadline(t, a.Headline, "Остаток на счетах", nb("412 300 ₽"))
	sameNotes(t, a.Notes)
	if a.DataLine != "Данные на "+nb("29 сентября 2026 года") {
		t.Errorf("строка данных %q", a.DataLine)
	}
	if a.AsOf == nil || !a.AsOf.Equal(asOfDate) || a.Stale {
		t.Errorf("дата данных %v, устарели %v", a.AsOf, a.Stale)
	}
	if len(a.Suggestions) < 3 {
		t.Errorf("чипов-продолжений %d, ждали не меньше трёх", len(a.Suggestions))
	}
}

func TestОстатокНулевойИОтрицательный(t *testing.T) {
	for _, c := range []struct {
		kop  int64
		want string
	}{{0, nb("0 ₽")}, {-125_000, "\u22121\u00a0250\u00a0₽"}} {
		f := demoReports()
		f.bal.BalanceKopecks = c.kop
		a := ask(t, f, "Сколько на счетах?", todayDate)
		sameHeadline(t, a.Headline, "Остаток на счетах", c.want)
		sameNotes(t, a.Notes, "Остаток нулевой или отрицательный.")
	}
}

func TestИзменениеОстатка(t *testing.T) {
	cases := []struct {
		change *int64
		value  string
		notes  []string
	}{
		{i64(1_500_000), "+" + nb("15 000 ₽"), []string{"Остаток вырос.", "Сейчас на счетах: " + nb("412 300 ₽") + ".", "30 дней назад было: " + nb("397 300 ₽") + "."}},
		{i64(-4_000_000), "\u2212" + nb("40 000 ₽"), []string{"Остаток снизился.", "Сейчас на счетах: " + nb("412 300 ₽") + ".", "30 дней назад было: " + nb("452 300 ₽") + "."}},
		{i64(0), "без изменений", []string{"Остаток не изменился.", "Сейчас на счетах: " + nb("412 300 ₽") + ".", "30 дней назад было: " + nb("412 300 ₽") + "."}},
	}
	for _, c := range cases {
		f := demoReports()
		f.bal.Change30dKopecks = c.change
		a := ask(t, f, "Как изменился остаток за месяц?", todayDate)
		if a.Title != "Показываю: изменение остатка за 30 дней" {
			t.Errorf("заголовок %q", a.Title)
		}
		sameHeadline(t, a.Headline, "Изменение остатка за 30 дней", c.value)
		sameNotes(t, a.Notes, c.notes...)
	}
	// изменение неизвестно: остаток есть, нулей нет
	f := demoReports()
	f.bal.Change30dKopecks = nil
	a := ask(t, f, "Как изменился остаток за месяц?", todayDate)
	sameHeadline(t, a.Headline, "Остаток на счетах", nb("412 300 ₽"))
	sameNotes(t, a.Notes, "Изменение за 30 дней неизвестно: данных за этот срок пока нет.")
}

func TestКтоНамДолжен(t *testing.T) {
	a := ask(t, demoReports(), "Кто мне должен?", todayDate)
	if a.Title != "Показываю: кто нам должен" {
		t.Errorf("заголовок %q", a.Title)
	}
	sameHeadline(t, a.Headline, "Нам должны", nb("300 000 ₽"))
	sameNotes(t, a.Notes,
		"Должников: 7.",
		"Из них просрочено: "+nb("180 000 ₽")+".",
		"Долгов без срока оплаты: 1, просрочку по ним посчитать нельзя.",
		"Показаны первые 5 из 7.")
	sameItems(t, a.Items,
		Item{"Альфа", "просрочено на " + nb("71 день") + " (больше 60 дней: " + nb("70 000 ₽") + ")", nb("120 000 ₽")},
		Item{"Бета", "просрочено на " + nb("28 дней"), nb("60 000 ₽")},
		Item{"Гамма", "срок " + nb("10 октября"), nb("40 000 ₽")},
		Item{"Дельта", "срок оплаты не указан", nb("30 000 ₽")},
		Item{"Эпсилон", "срок " + nb("25 октября"), nb("20 000 ₽")},
	)
}

func TestКтоПросрочилОплату(t *testing.T) {
	a := ask(t, demoReports(), "Кто просрочил платёж?", todayDate)
	sameHeadline(t, a.Headline, "Просрочено", nb("180 000 ₽"))
	sameNotes(t, a.Notes,
		"Просрочено больше 30 дней: "+nb("120 000 ₽")+".",
		"Просрочено больше 60 дней: "+nb("50 000 ₽")+".",
		"Долгов без срока оплаты: 1, просрочку по ним посчитать нельзя.")
	sameItems(t, a.Items,
		Item{"Альфа", "просрочено на " + nb("71 день") + " (больше 60 дней: " + nb("70 000 ₽") + ")", nb("120 000 ₽")},
		Item{"Бета", "просрочено на " + nb("28 дней"), nb("60 000 ₽")},
	)
	// «в день срока долг ещё не просрочен»: ни одного долга с просрочкой нет — не нули, а ответ словами
	f := demoReports()
	f.rec.OverdueKopecks = i64(0)
	f.rec.Overdue30Kopecks = i64(0)
	f.rec.Overdue60Kopecks = i64(0)
	for i := range f.rec.Items {
		f.rec.Items[i].DaysOverdue = ip(0)
	}
	a = ask(t, f, "Кто просрочил платёж?", todayDate)
	if a.Status != AnswerOK || a.Headline != nil || a.Message != "Просроченных долгов нет." || len(a.Items) != 0 {
		t.Errorf("нет просрочки: %+v", a)
	}
	if a.DataLine == "" || a.AsOf == nil {
		t.Errorf("у ответа «просрочки нет» должна быть дата данных")
	}
}

func TestПросрочкаДнейСклоняется(t *testing.T) {
	f := demoReports()
	f.rec.Items = nil
	for i, d := range []int{1, 2, 5, 11, 21, 22, 100} {
		f.rec.Items = append(f.rec.Items, reports.ReceivableItem{
			Counterparty: "К" + string(rune('а'+i)), AmountKopecks: int64(100-i) * 100_000, DueDate: rd(2026, time.August, 1), DaysOverdue: ip(d),
		})
	}
	f.rec.OverdueKopecks = i64(1)
	a := ask(t, f, "Кто просрочил платёж?", todayDate)
	var got []string
	for _, it := range a.Items {
		got = append(got, it.Detail)
	}
	want := []string{
		"просрочено на " + nb("1 день"), "просрочено на " + nb("2 дня"), "просрочено на " + nb("5 дней"),
		"просрочено на " + nb("11 дней"), "просрочено на " + nb("21 день"),
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("склонения: %q, ждали %q", got, want)
	}
	for _, c := range []struct {
		n    int
		want string
	}{{22, nb("22 дня")}, {100, nb("100 дней")}} {
		f2 := demoReports()
		f2.rec.Items = []reports.ReceivableItem{{Counterparty: "К", AmountKopecks: 100_000, DueDate: rd(2026, time.August, 1), DaysOverdue: ip(c.n)}}
		f2.rec.OverdueKopecks = i64(100_000)
		a2 := ask(t, f2, "Кто просрочил платёж?", todayDate)
		want := "просрочено на " + c.want
		if c.n > 60 {
			want += " (больше 60 дней: " + nb("1 000 ₽") + ")"
		}
		if len(a2.Items) != 1 || a2.Items[0].Detail != want {
			t.Errorf("%d дней: %+v", c.n, a2.Items)
		}
	}
}

func TestЧтоМыДолжны(t *testing.T) {
	a := ask(t, demoReports(), "Что я должен?", todayDate)
	sameHeadline(t, a.Headline, "Мы должны", nb("200 000 ₽"))
	sameNotes(t, a.Notes,
		"Кредиторов: 6.",
		"Из них просрочено: "+nb("20 000 ₽")+".",
		"К оплате в ближайшие 7 дней, не считая просроченных: "+nb("55 000 ₽")+".",
		"Долгов без срока оплаты: 1.",
		"Показаны первые 5 из 6.")
	sameItems(t, a.Items,
		Item{"Фи", "срок " + nb("7 октября") + ", через " + nb("8 дней"), nb("95 000 ₽")},
		Item{"Сигма", "срок " + nb("29 сентября") + ", сегодня", nb("30 000 ₽")},
		Item{"Хи", "срок оплаты не указан", nb("30 000 ₽")},
		Item{"Омега", "просрочено на " + nb("4 дня"), nb("20 000 ₽")},
		Item{"Тау", "срок " + nb("1 октября") + ", через " + nb("2 дня"), nb("15 000 ₽")},
	)
}

func TestЧтоМыПросрочили(t *testing.T) {
	a := ask(t, demoReports(), "Что мы просрочили?", todayDate)
	sameHeadline(t, a.Headline, "Просрочено", nb("20 000 ₽"))
	sameItems(t, a.Items, Item{"Омега", "просрочено на " + nb("4 дня"), nb("20 000 ₽")})
	f := demoReports()
	f.pay.OverdueKopecks = i64(0)
	a = ask(t, f, "Что мы просрочили?", todayDate)
	if a.Headline != nil || a.Message != "Просроченных платежей нет." {
		t.Errorf("нет просрочки: %+v", a)
	}
}

// Окно «на ближайшие 7 дней»: от сегодняшнего дня (0) до семи включительно; просрочка и срок через восемь дней не входят.
func TestПлатежиНаНеделю(t *testing.T) {
	a := ask(t, demoReports(), "Какие платежи на этой неделе?", todayDate)
	if a.Title != "Показываю: платежи на ближайшие 7 дней" {
		t.Errorf("заголовок %q", a.Title)
	}
	sameHeadline(t, a.Headline, "К оплате в ближайшие 7 дней, не считая просроченных", nb("55 000 ₽"))
	sameNotes(t, a.Notes, "Просрочено отдельно: "+nb("20 000 ₽")+".", "Налоги и отчётность смотрите в «Ближайших сроках».")
	sameItems(t, a.Items,
		Item{"Сигма", "срок " + nb("29 сентября") + ", сегодня", nb("30 000 ₽")},
		Item{"Тау", "срок " + nb("1 октября") + ", через " + nb("2 дня"), nb("15 000 ₽")},
		Item{"Ипсилон", "срок " + nb("6 октября") + ", через " + nb("7 дней"), nb("10 000 ₽")},
	)
	// на неделю ничего нет
	f := demoReports()
	f.pay.DueWithin7dKopecks = i64(0)
	f.pay.Items = f.pay.Items[:1] // только просроченный
	a = ask(t, f, "Какие платежи на этой неделе?", todayDate)
	if a.Headline != nil || a.Message != "На ближайшие 7 дней платежей поставщикам нет, просроченные не считаются." {
		t.Errorf("пустая неделя: %+v", a)
	}
	sameNotes(t, a.Notes, "Просрочено отдельно: "+nb("20 000 ₽")+".")
	// просрочки нет совсем: об этом сказано, итог ничем не дополнен
	g := demoReports()
	g.pay.OverdueKopecks = i64(0)
	g.pay.Items = g.pay.Items[1:]
	a = ask(t, g, "Какие платежи на этой неделе?", todayDate)
	sameHeadline(t, a.Headline, "К оплате в ближайшие 7 дней, не считая просроченных", nb("55 000 ₽"))
	sameNotes(t, a.Notes, "Просроченных платежей нет.", "Налоги и отчётность смотрите в «Ближайших сроках».")
}

func TestБлижайшиеСроки(t *testing.T) {
	a := ask(t, demoReports(), "Ближайшие сроки", todayDate)
	if a.Title != "Показываю: ближайшие сроки" {
		t.Errorf("заголовок %q", a.Title)
	}
	sameHeadline(t, a.Headline, "Ближайший срок", nb("25 октября")+", через "+nb("26 дней"))
	sameItems(t, a.Items,
		Item{"НДС за III квартал", nb("25 октября") + ", через " + nb("26 дней"), nb("112 000 ₽")},
		Item{"Страховые взносы", nb("30 октября") + ", через " + nb("31 день"), "сумма пока неизвестна"},
		Item{"Налог на прибыль", nb("28 ноября") + ", через " + nb("60 дней"), nb("80 000 ₽")},
	)
	f := demoReports()
	f.dl.Items = nil
	a = ask(t, f, "Ближайшие сроки", todayDate)
	if a.Headline != nil || a.Message != "Ближайших сроков нет." || len(a.Items) != 0 {
		t.Errorf("сроков нет: %+v", a)
	}
}

// Пустая база (нет снимков остатка): ответ «данных пока нет», без нулей и без главной цифры, для каждого интента.
func TestПустаяБазаДаётНеНули(t *testing.T) {
	f := &fakeReports{} // все отчёты без as_of
	for _, in := range []Intent{BalanceNow, BalanceChange, ReceivablesTotal, ReceivablesOverdue, PayablesTotal, PayablesOverdue, PayablesDueWeek, DeadlinesNext} {
		r := Result{Status: StatusRouted, Intent: in}
		a := answerFor(t, f, r, todayDate)
		if a.Status != AnswerNoData || a.Headline != nil || len(a.Items) != 0 || a.AsOf != nil || a.DataLine != "" {
			t.Errorf("%s: %+v", in, a)
		}
		if a.Message != "Данных пока нет: синхронизация с учётом ещё не прошла." {
			t.Errorf("%s: текст %q", in, a.Message)
		}
		if strings.ContainsAny(a.Message, "0123456789") {
			t.Errorf("%s: в тексте «данных нет» есть цифры: %q", in, a.Message)
		}
		if len(a.Suggestions) < 3 {
			t.Errorf("%s: нет чипов-продолжений", in)
		}
	}
}

// Устарели данные старше трёх суток; ровно три ещё свежие.
func TestДанныеУстарели(t *testing.T) {
	for _, c := range []struct {
		today time.Time
		stale bool
	}{
		{asOfDate, false},
		{asOfDate.AddDate(0, 0, 1), false},
		{asOfDate.AddDate(0, 0, 3), false},
		{asOfDate.AddDate(0, 0, 4), true},
		{asOfDate.AddDate(0, 1, 0), true},
		{asOfDate.AddDate(0, 0, -1), false}, // «сегодня» раньше данных (сдвиг часов): не устарели
	} {
		a := ask(t, demoReports(), "Сколько на счетах?", c.today)
		if a.Stale != c.stale {
			t.Errorf("сегодня %s: устарели %v, ждали %v", c.today.Format("2006-01-02"), a.Stale, c.stale)
		}
	}
	if StaleAfterDays != 3 {
		t.Errorf("порог устаревания %d суток, по правилу приложения три", StaleAfterDays)
	}
}

func TestПериодИзВопросаНеУчтён(t *testing.T) {
	f := demoReports()
	r := Route("Кто мне должен в августе?", asOfDate)
	if !r.PeriodIgnored {
		t.Fatalf("роутер не пометил PeriodIgnored: %+v", r)
	}
	a := answerFor(t, f, r, todayDate)
	if len(a.Notes) == 0 || a.Notes[0] != "Этот вопрос про состояние на сегодня, поэтому период из вопроса не учтён: показываю данные на "+nb("29 сентября 2026 года")+"." {
		t.Errorf("первая заметка: %q", a.Notes)
	}
	// без пометки такой заметки нет
	b := answerFor(t, f, Route("Кто мне должен?", asOfDate), todayDate)
	for _, n := range b.Notes {
		if strings.Contains(n, "период из вопроса") {
			t.Errorf("заметка про период без PeriodIgnored: %q", n)
		}
	}
}

func TestОтказыИНепонятноеБезОтчётов(t *testing.T) {
	f := demoReports()
	for q, want := range map[string]struct {
		status AnswerStatus
		text   string
	}{
		"Что делать?":                {AnswerRefusal, AdviceText},
		"Брать ли кредит?":           {AnswerRefusal, LoansText},
		"А если клиент не заплатит?": {AnswerRefusal, NotYetText},
		"Прогноз на месяц":           {AnswerRefusal, NotYetText},
		"Привет":                     {AnswerUnclear, UnclearText},
	} {
		a, err := NewAssembler(f).Answer(context.Background(), testClient, Route(q, asOfDate), todayDate)
		if err != nil || a.Status != want.status || a.Message != want.text || a.Headline != nil || len(a.Suggestions) == 0 {
			t.Errorf("«%s»: %+v, %v", q, a, err)
		}
	}
	if len(f.calls) != 0 {
		t.Errorf("отказ и «не понял» обращались к отчётам: %v", f.calls)
	}
}

func TestНеЗапутанныйРезультатРоутера(t *testing.T) {
	a := NewAssembler(demoReports())
	for _, r := range []Result{{}, {Status: "что-то"}, {Status: StatusRouted, Intent: "nope"}, {Status: StatusRouted, Intent: Advice}, {Status: StatusRouted}} {
		if _, err := a.Answer(context.Background(), testClient, r, todayDate); !errors.Is(err, ErrNotRouted) {
			t.Errorf("%+v: ошибка %v, ждали ErrNotRouted", r, err)
		}
	}
}

func TestОшибкаОтчётаВозвращается(t *testing.T) {
	boom := errors.New("сбой базы")
	f := demoReports()
	f.err = boom
	for _, in := range []Intent{BalanceNow, ReceivablesTotal, PayablesTotal, DeadlinesNext} {
		_, err := NewAssembler(f).Answer(context.Background(), testClient, Result{Status: StatusRouted, Intent: in}, todayDate)
		if !errors.Is(err, boom) {
			t.Errorf("%s: ошибка %v", in, err)
		}
	}
}

// Клиент берётся только из аргумента, ответ собирается из отчётов именно этого клиента.
func TestИзоляцияКлиентов(t *testing.T) {
	other := uuid.MustParse("22222222-2222-2222-2222-222222222222")
	f := demoReports()
	f.other = other
	f.otherBal = reports.BalanceReport{AsOf: rd(2026, time.September, 29), BalanceKopecks: 99_900}
	asm := NewAssembler(f)
	mine, _ := asm.Answer(context.Background(), testClient, Result{Status: StatusRouted, Intent: BalanceNow}, todayDate)
	theirs, _ := asm.Answer(context.Background(), other, Result{Status: StatusRouted, Intent: BalanceNow}, todayDate)
	if mine.Headline.Value != nb("412 300 ₽") || theirs.Headline.Value != nb("999 ₽") {
		t.Errorf("остатки: %q и %q", mine.Headline.Value, theirs.Headline.Value)
	}
	if f.lastAsked != other {
		t.Errorf("последний запрос ушёл за клиентом %v", f.lastAsked)
	}
}

func TestЧипыПродолжения(t *testing.T) {
	for _, in := range catalog {
		got := followUps(in.Intent)
		if len(got) < 3 {
			t.Errorf("%s: продолжений %d", in.Intent, len(got))
		}
		seen := map[Intent]bool{}
		for _, c := range got {
			if c.Intent == in.Intent {
				t.Errorf("%s: в продолжениях он сам", in.Intent)
			}
			if seen[c.Intent] {
				t.Errorf("%s: дубль %s", in.Intent, c.Intent)
			}
			seen[c.Intent] = true
			if _, err := FromChip(string(c.Intent), c.Period); err != nil {
				t.Errorf("%s: чип %q: %v", in.Intent, c.Label, err)
			}
		}
	}
}

func TestПроверкаЧиселПоФактам(t *testing.T) {
	b := newBuilder()
	good := Answer{
		Title:    "Показываю: остаток",
		Headline: &Headline{Label: "Остаток", Value: b.rub(41_230_000)},
		Notes:    []string{"Было " + b.rub(39_730_000) + ".", "За " + b.lit("30") + " дней."},
		Items:    []Item{{Name: "ООО «Ромашка-2»", Detail: "срок " + b.dayMonth(asOfDate), Amount: b.rub(100_000)}}, // цифры в имени не проверяются
		DataLine: "Данные на " + b.date(asOfDate),
	}
	if err := b.verify(good); err != nil {
		t.Errorf("верный ответ не прошёл: %v", err)
	}
	for name, mutate := range map[string]func(a *Answer){
		"число в заметке без факта":     func(a *Answer) { a.Notes = append(a.Notes, "Просрочка 45 дней.") },
		"число в заголовке без факта":   func(a *Answer) { a.Title += " за 12 месяцев" },
		"подменённая сумма":             func(a *Answer) { a.Headline.Value = nb("412 301 ₽") },
		"подменённая дата":              func(a *Answer) { a.DataLine = "Данные на 28 сентября 2026 года" },
		"число в тексте сообщения":      func(a *Answer) { a.Message = "Должны 5 клиентов" },
		"число в подписи главной цифры": func(a *Answer) { a.Headline.Label = "Остаток за 31 день" },
		"число в подробностях строки":   func(a *Answer) { a.Items[0].Detail = "через 77 дней" },
		"число в сумме строки":          func(a *Answer) { a.Items[0].Amount = nb("5 ₽") },
	} {
		a := good
		a.Notes = append([]string(nil), good.Notes...)
		a.Items = append([]Item(nil), good.Items...)
		h := *good.Headline
		a.Headline = &h
		mutate(&a)
		if err := b.verify(a); !errors.Is(err, ErrUnverified) {
			t.Errorf("%s: проверка пропустила (%v)", name, err)
		}
	}
}

func TestЧислаТекстаВНормальномВиде(t *testing.T) {
	cases := map[string][]string{
		nb("412 300 ₽"):      {"412300"},
		"+" + nb("15 000 ₽"): {"15000"},
		"с 1 по 29 сентября": {"1", "29"},
		nb("1 234 567 ₽"):    {"1234567"},
		"1,5 млн":            {"1.5"},
		"Данные на " + nb("29 сентября 2026 года"): {"29", "2026"},
		"Показаны первые 5 из 7.":                  {"5", "7"},
		"без чисел": nil,
		"5 123":     {"5", "123"}, // обычный пробел число не склеивает
	}
	for in, want := range cases {
		got := digitRuns(in)
		if len(got) == 0 && len(want) == 0 {
			continue
		}
		if !reflect.DeepEqual(got, want) {
			t.Errorf("digitRuns(%q) = %q, ждали %q", in, got, want)
		}
	}
}

func TestФактическийПериод(t *testing.T) {
	b := newBuilder()
	v := func(fy, fm, fd, ty, tm, td int, partial bool) reports.PeriodView {
		return reports.PeriodView{
			From:    reports.Date(time.Date(fy, time.Month(fm), fd, 0, 0, 0, 0, time.UTC)),
			To:      reports.Date(time.Date(ty, time.Month(tm), td, 0, 0, 0, 0, time.UTC)),
			Partial: partial,
		}
	}
	if got := b.actualPeriod(v(2026, 9, 1, 2026, 9, 29, true)); got != "с 1 по 29 сентября" {
		t.Errorf("середина месяца: %q", got)
	}
	if got := b.actualPeriod(v(2026, 9, 1, 2026, 9, 1, true)); got != "за "+nb("1 сентября") {
		t.Errorf("первый день месяца: %q", got)
	}
	if got := b.actualPeriod(v(2026, 8, 1, 2026, 8, 31, false)); got != "за август 2026" {
		t.Errorf("целый месяц: %q", got)
	}
	if got := b.actualPeriod(v(2026, 9, 1, 2026, 9, 30, false)); got != "за сентябрь 2026" {
		t.Errorf("месяц, закончившийся as_of: %q", got)
	}
	if got := b.actualPeriod(v(2026, 2, 1, 2026, 2, 28, false)); got != "за февраль 2026" {
		t.Errorf("февраль: %q", got)
	}
}

// Ответ с числом, которого нет среди фактов, заменяется безопасным: без цифр, с вариантами вопросов, и сборщик сообщает ErrUnverified.
func TestЧужоеЧислоЗаменяетОтвет(t *testing.T) {
	for name, tamper := range map[string]func(*Answer){
		"в заметке":       func(a *Answer) { a.Notes = append(a.Notes, "Просрочка 45 дней.") },
		"в главной цифре": func(a *Answer) { a.Headline.Value = nb("412 301 ₽") },
		"в заголовке":     func(a *Answer) { a.Title += " 12" },
	} {
		asm := NewAssembler(demoReports())
		asm.tamper = tamper
		a, err := asm.Answer(context.Background(), testClient, Result{Status: StatusRouted, Intent: BalanceNow}, todayDate)
		if !errors.Is(err, ErrUnverified) {
			t.Errorf("%s: ошибка %v, ждали ErrUnverified", name, err)
		}
		if a.Status != AnswerFailed || a.Headline != nil || len(a.Notes) != 0 || len(a.Items) != 0 || a.AsOf != nil || a.DataLine != "" {
			t.Errorf("%s: безопасный ответ не безопасен: %+v", name, a)
		}
		if strings.ContainsAny(a.Message, "0123456789") || a.Message == "" {
			t.Errorf("%s: текст безопасного ответа %q", name, a.Message)
		}
		if a.Intent != BalanceNow || len(a.Suggestions) != len(chips) {
			t.Errorf("%s: интент %s, чипов %d", name, a.Intent, len(a.Suggestions))
		}
	}
	// без вмешательства тот же вопрос проходит
	if _, err := NewAssembler(demoReports()).Answer(context.Background(), testClient, Result{Status: StatusRouted, Intent: BalanceNow}, todayDate); err != nil {
		t.Errorf("без вмешательства: %v", err)
	}
}

// У контрагента с несколькими долгами показывается наибольшая просрочка (у кредиторки — ближайший срок), в каком бы порядке
// строки ни пришли.
func TestНесколькоДолговОдногоКонтрагента(t *testing.T) {
	f := demoReports()
	f.rec.Items = []reports.ReceivableItem{
		{Counterparty: "Альфа", AmountKopecks: 5_000_000, DueDate: rd(2026, time.September, 20), DaysOverdue: ip(9)},
		{Counterparty: "Альфа", AmountKopecks: 7_000_000, DueDate: rd(2026, time.July, 20), DaysOverdue: ip(71)},
		{Counterparty: "Альфа", AmountKopecks: 1_000_000, DueDate: rd(2026, time.September, 1), DaysOverdue: ip(28)},
	}
	f.rec.OverdueKopecks = i64(13_000_000)
	a := ask(t, f, "Кто просрочил платёж?", todayDate)
	sameItems(t, a.Items, Item{"Альфа", "просрочено на " + nb("71 день") + " (больше 60 дней: " + nb("70 000 ₽") + ")", nb("130 000 ₽")})

	g := demoReports()
	g.pay.Items = []reports.PayableItem{
		{Counterparty: "Омега", AmountKopecks: 1_000_000, DueDate: rd(2026, time.October, 5), DaysUntilDue: ip(6)},
		{Counterparty: "Омега", AmountKopecks: 1_000_000, DueDate: rd(2026, time.October, 1), DaysUntilDue: ip(2)},
		{Counterparty: "Омега", AmountKopecks: 1_000_000, DueDate: rd(2026, time.October, 3), DaysUntilDue: ip(4)},
	}
	g.pay.TotalKopecks = 3_000_000
	a = ask(t, g, "Что я должен?", todayDate)
	if len(a.Items) != 1 || a.Items[0].Detail != "срок "+nb("1 октября")+", через "+nb("2 дня") || a.Items[0].Amount != nb("30 000 ₽") {
		t.Errorf("кредиторка одного контрагента: %+v", a.Items)
	}
}

func TestДолговНет(t *testing.T) {
	f := demoReports()
	f.rec = reports.ReceivablesReport{AsOf: rd(2026, time.September, 29), OverdueKopecks: i64(0), Overdue30Kopecks: i64(0), Overdue60Kopecks: i64(0)}
	a := ask(t, f, "Кто мне должен?", todayDate)
	if a.Status != AnswerOK || a.Headline != nil || a.Message != "Сейчас вам никто не должен." || a.AsOf == nil {
		t.Errorf("дебиторки нет: %+v", a)
	}
	f.pay = reports.PayablesReport{AsOf: rd(2026, time.September, 29), OverdueKopecks: i64(0), DueWithin7dKopecks: i64(0), DueWithin30dKopecks: i64(0)}
	a = ask(t, f, "Что я должен?", todayDate)
	if a.Status != AnswerOK || a.Headline != nil || a.Message != "Сейчас вы никому не должны." {
		t.Errorf("кредиторки нет: %+v", a)
	}
}
