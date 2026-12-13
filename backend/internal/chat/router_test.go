package chat

import (
	"strings"
	"testing"
	"unicode/utf8"
)

func route(q string) Result { return Route(q, corpusNow) }

// Приоритет отказов: совет, кредиты и займы, «что если», вопрос о будущем; все они сильнее вопросов по данным.
func TestПриоритетОтказов(t *testing.T) {
	cases := []struct {
		q    string
		want Intent
	}{
		{"Стоит ли брать кредит?", Advice}, // совет раньше кредита
		{"Брать ли кредит?", Loans},
		{"Что будет, если взять кредит?", Loans},             // кредит раньше «что если»
		{"А если не хватит денег до конца месяца?", WhatIf},  // «что если» раньше прогноза
		{"Что мне делать, если клиент не заплатит?", Advice}, // совет раньше «что если»
		{"Как снизить расходы в следующем месяце?", Advice},  // совет раньше прогноза
		{"Какая будет прибыль, если поднять цены?", WhatIf},
		{"Прогноз по кредитам", Loans}, // кредит раньше прогноза
		{"Расходы в декабре 2026, как сократить?", Advice},
		{"Кому мы должны и стоит ли брать займ?", Advice},
		{"Сколько денег на счетах и что делать?", Advice}, // совет сильнее вопроса по данным
		{"Сколько я должен по кредиту?", Loans},           // кредит сильнее «что я должен»
	}
	for _, c := range cases {
		r := route(c.q)
		if r.Status != StatusRefusal || r.Intent != c.want {
			t.Errorf("«%s»: получили %s %s, ждали refusal %s", c.q, r.Status, r.Intent, c.want)
		}
	}
}

// «Кредиторка» — долги перед поставщиками, а не кредит; опечатки в слове тоже.
func TestКредиторкаНеКредит(t *testing.T) {
	for _, q := range []string{
		"Кредиторка", "кредиторская задолженность", "Какая у нас кредиторка?", "кридиторка", "кредеторка", "кредиторку покажи",
		"Просроченная кредиторка", "Кредиторы",
	} {
		r := route(q)
		if r.Intent == Loans || r.Status == StatusRefusal {
			t.Errorf("«%s»: принято за кредиты (%s %s)", q, r.Status, r.Intent)
		}
	}
	for _, q := range []string{"кредит", "кредиты", "кредитов", "по кредитам", "кридит", "Кредитная нагрузка", "займ", "займы", "ипотека", "ссуда", "лизинг"} {
		r := route(q)
		if r.Intent != Loans {
			t.Errorf("«%s»: ждали loans, получили %s %s", q, r.Status, r.Intent)
		}
	}
	// кредиторка и кредит в одном вопросе: кредит сильнее, вопрос отказывается целиком
	if r := route("Кредиторка и кредит в банке"); r.Intent != Loans {
		t.Errorf("кредиторка вместе с кредитом: %s %s", r.Status, r.Intent)
	}
	// проценты в смысле «процент роста» кредитом не считаются
	if r := route("На сколько процентов выросли расходы?"); r.Intent == Loans {
		t.Errorf("«на сколько процентов» принято за кредиты")
	}
}

// Направление долга определяют местоимения и слова-роли.
func TestНаправлениеДолга(t *testing.T) {
	cases := []struct {
		q    string
		want Intent
	}{
		{"кто мне должен", ReceivablesTotal},
		{"кто должен", ReceivablesTotal},
		{"нам должны", ReceivablesTotal},
		{"сколько нам должны", ReceivablesTotal},
		{"сколько мы должны", PayablesTotal},
		{"что я должен", PayablesTotal},
		{"кому должны", PayablesTotal},
		{"должники", ReceivablesTotal},
		{"долги клиентов", ReceivablesTotal},
		{"долги перед поставщиками", PayablesTotal},
		{"кто просрочил", ReceivablesOverdue},
		{"что мы просрочили", PayablesOverdue},
		{"у кого просрочка", ReceivablesOverdue},
		{"клиенты не платят", ReceivablesOverdue},
		{"мы не заплатили поставщикам", PayablesOverdue},
		{"какие платежи мы просрочили на этой неделе", PayablesOverdue}, // просрочка сильнее «платежей на неделе»
	}
	for _, c := range cases {
		r := route(c.q)
		if r.Intent != c.want {
			t.Errorf("«%s»: получили %s %s, ждали %s", c.q, r.Status, r.Intent, c.want)
		}
	}
	// без направления — «не понял» с вариантами по обоим долгам
	for _, q := range []string{"долги", "просрочка", "просроченные платежи"} {
		r := route(q)
		if r.Status != StatusUnclear || r.Reason != ReasonAmbiguous {
			t.Errorf("«%s»: %s %s (причина %q), ждали unclear ambiguous", q, r.Status, r.Intent, r.Reason)
			continue
		}
		groups := map[Group]bool{}
		for _, c := range r.Suggestions {
			groups[infoOf(c.Intent).Group] = true
		}
		if !groups[GroupReceivables] || !groups[GroupPayables] || len(groups) != 2 {
			t.Errorf("«%s»: варианты %v, ждали чипы по долгам нам и по нашим долгам", q, groups)
		}
	}
}

// Вопрос о будущем: «будут платежи на этой неделе» к прогнозу не относится, «что будет с деньгами» относится.
func TestБудущееИПлатежи(t *testing.T) {
	cases := []struct {
		q    string
		want Intent
	}{
		{"какие платежи будут на этой неделе", PayablesDueWeek},
		{"какие налоги будут в этом месяце", DeadlinesNext},
		{"что будет с деньгами", BalanceForecast},
		{"сколько денег будет", BalanceForecast},
		{"что будет через неделю", Forecast},
		{"расходы в следующем месяце", Forecast},
		{"на сколько хватит денег", BalanceRunway},
		{"хватит ли денег до конца месяца", BalanceForecast},
		{"хватит ли денег до конца недели", BalanceRunway},
		{"какие платежи до конца недели", PayablesDueWeek},
		{"в будущем месяце расходы", Forecast},
	}
	for _, c := range cases {
		r := route(c.q)
		if r.Intent != c.want {
			t.Errorf("«%s»: получили %s %s, ждали %s", c.q, r.Status, r.Intent, c.want)
		}
	}
}

// Топ расходов не перехватывает вопросы об изменении и об остатке.
func TestКудаУходятДеньгиНеПутаетсяСДругими(t *testing.T) {
	cases := []struct {
		q    string
		want Intent
	}{
		{"куда уходят деньги", ExpensesTop},
		{"на что мы тратим больше всего", ExpensesTop},
		{"мы стали тратить больше", ExpensesChange},
		{"расходы больше чем в прошлом месяце", ExpensesChange},
		{"сколько денег на счетах", BalanceNow},
		{"структура расходов", ExpensesTop},
		{"самые большие расходы", ExpensesTop},
		{"расходы стали больше", ExpensesChange},
	}
	for _, c := range cases {
		r := route(c.q)
		if r.Intent != c.want {
			t.Errorf("«%s»: получили %s %s, ждали %s", c.q, r.Status, r.Intent, c.want)
		}
	}
}

// Опечатки: одна ошибка в слове из пяти знаков и больше прощается, в коротких словах нет.
func TestОпечатки(t *testing.T) {
	cases := []struct {
		q    string
		want Intent
	}{
		{"расходи за месяц", ExpensesTotal},
		{"рсходы за месяц", ExpensesTotal},
		{"прибыл за месяц", ProfitTotal},
		{"скоько на счетах", BalanceNow},
		{"сколко на счетах", BalanceNow},
		{"остаток на счетаз", BalanceNow},
		{"кто нам должен деньги", ReceivablesTotal},
		{"дибиторка", ReceivablesTotal},
		{"налоги когда", DeadlinesNext},
		{"налок когда", DeadlinesNext},
		{"виручка за месяц", IncomeTotal},
		{"платежи на нидели", PayablesDueWeek},
		{"хватит ли дениг", BalanceRunway},
		{"на сколько хватит дэнег", BalanceRunway},
		{"Kак дела", Overview}, // латинская K в русском слове
		{"pасходы", ExpensesTotal},
	}
	for _, c := range cases {
		r := route(c.q)
		if r.Intent != c.want {
			t.Errorf("«%s»: получили %s %s, ждали %s", c.q, r.Status, r.Intent, c.want)
		}
	}
}

// Пустой и слишком длинный вопрос, мусор и слова, не относящиеся к теме.
func TestПустыеДлинныеИМусор(t *testing.T) {
	cases := []struct {
		q      string
		reason Reason
	}{
		{"", ReasonEmpty},
		{"   \n\t", ReasonEmpty},
		{strings.Repeat("а", MaxQuestionRunes+1), ReasonTooLong},
		{strings.Repeat("расходы ", 60), ReasonTooLong},
		{"???", ReasonNoMatch},
		{"привет", ReasonNoMatch},
		{"\xff\xfe", ReasonNoMatch},
	}
	for _, c := range cases {
		r := route(c.q)
		if r.Status != StatusUnclear || r.Intent != Unclear || r.Reason != c.reason {
			t.Errorf("%q: %s %s причина %q, ждали unclear %q", c.q, r.Status, r.Intent, r.Reason, c.reason)
		}
		if len(r.Suggestions) != len(chips) {
			t.Errorf("%q: вариантов %d, ждали все %d чипов", c.q, len(r.Suggestions), len(chips))
		}
	}
	// ровно предел длины ещё разбирается
	q := strings.Repeat(" ", MaxQuestionRunes-utf8.RuneCountInString("расходы")) + "расходы"
	if utf8.RuneCountInString(q) != MaxQuestionRunes {
		t.Fatalf("длина %d", utf8.RuneCountInString(q))
	}
	if r := route(q); r.Intent != ExpensesTotal {
		t.Errorf("вопрос длиной ровно в предел: %s %s", r.Status, r.Intent)
	}
}

// Варианты чипов: отказ — все десять, кредиты — про долги и сроки, «не понял» по теме — чипы этой темы.
func TestВариантыЧипов(t *testing.T) {
	if r := route("Что делать?"); len(r.Suggestions) != len(chips) {
		t.Errorf("совет: вариантов %d, ждали все %d", len(r.Suggestions), len(chips))
	}
	loans := route("Брать ли кредит?")
	var got []Intent
	for _, c := range loans.Suggestions {
		got = append(got, c.Intent)
	}
	want := []Intent{ReceivablesTotal, PayablesTotal, DeadlinesNext, PayablesDueWeek}
	if len(got) != len(want) {
		t.Fatalf("кредиты: варианты %v", got)
	}
	for _, w := range want {
		found := false
		for _, g := range got {
			found = found || g == w
		}
		if !found {
			t.Errorf("кредиты: нет варианта %s (есть %v)", w, got)
		}
	}
	// период, которого нет: чипы этой же темы
	r := route("расходы за год")
	for _, c := range r.Suggestions {
		if infoOf(c.Intent).Group != GroupExpenses {
			t.Errorf("расходы за год: вариант %s не из расходов", c.Intent)
		}
	}
	if len(r.Suggestions) == 0 {
		t.Errorf("расходы за год: нет вариантов")
	}
}

// Любой результат роутера состоит из закрытых значений: интент из каталога, период допустимого вида, чипы из десяти.
func TestРезультатВсегдаЗакрытыйНабор(t *testing.T) {
	inChips := func(c Chip) bool {
		for _, k := range chips {
			if k == c {
				return true
			}
		}
		return false
	}
	var all []string
	for _, ph := range workTable {
		all = append(all, ph.q)
	}
	for _, ph := range holdTable {
		all = append(all, ph.q)
	}
	for _, q := range all {
		r := route(q)
		switch r.Status {
		case StatusRouted:
			if !r.Intent.IsData() {
				t.Errorf("«%s»: routed с интентом %q не из каталога", q, r.Intent)
			}
			if infoOf(r.Intent).HasPeriod != (r.Period != "") || (r.Period != "" && !ValidPeriod(r.Period)) {
				t.Errorf("«%s»: период %q не подходит интенту %s", q, r.Period, r.Intent)
			}
			if r.Reason != ReasonNone || r.Suggestions != nil {
				t.Errorf("«%s»: у routed есть причина или чипы", q)
			}
		case StatusRefusal:
			if !r.Intent.IsRefusal() || r.Period != "" || r.Reason != ReasonNone {
				t.Errorf("«%s»: неверный отказ %+v", q, r)
			}
		case StatusUnclear:
			if r.Intent != Unclear || r.Reason == ReasonNone || r.Period != "" {
				t.Errorf("«%s»: неверное «не понял» %+v", q, r)
			}
		default:
			t.Errorf("«%s»: статус %q", q, r.Status)
		}
		if r.Status != StatusRouted {
			if len(r.Suggestions) == 0 {
				t.Errorf("«%s»: у отказа и «не понял» нет вариантов", q)
			}
			for _, c := range r.Suggestions {
				if !inChips(c) {
					t.Errorf("«%s»: вариант %+v не из десяти чипов", q, c)
				}
			}
		}
		if r.PeriodIgnored && r.Status != StatusRouted {
			t.Errorf("«%s»: PeriodIgnored у не-routed", q)
		}
	}
}

func TestРоутерДетерминированИНеМенятЧипы(t *testing.T) {
	a := route("Кто просрочил платёж?")
	b := route("Кто просрочил платёж?")
	if a.Intent != b.Intent || a.Status != b.Status {
		t.Errorf("разные ответы на один вопрос")
	}
	r := route("Что делать?")
	r.Suggestions[0].Label = "испорчено"
	if Chips()[0].Label == "испорчено" || route("Что делать?").Suggestions[0].Label == "испорчено" {
		t.Errorf("результат роутера делит память с чипами экрана")
	}
}
