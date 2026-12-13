package chat

import (
	"testing"

	"assistant-backend/internal/insights"
)

// Источники ответов привязаны к существующему коду: report-источник — один из шести отчётов `insights.AskReport`, правило —
// `insights.Rule`. Интент без источника не заводится.
var reportSources = map[Source]bool{
	SourceBalance: true, SourceReceivables: true, SourcePayables: true, SourceDeadlines: true, SourceExpenses: true, SourceProfit: true,
}

// связь с кодом на этапе компиляции: правило запаса хода и карточка «Обзора» существуют
var (
	_ = insights.RuleRunway
	_ = (*insights.Narrator).Card
)

func TestКаталогПривязанКОтчётам(t *testing.T) {
	if len(catalog) != 18 {
		t.Errorf("интентов с данными %d, ждали 18", len(catalog))
	}
	seen := map[Intent]bool{}
	for _, in := range Catalog() {
		if seen[in.Intent] {
			t.Errorf("интент %s объявлен дважды", in.Intent)
		}
		seen[in.Intent] = true
		if len(in.Sources) == 0 {
			t.Errorf("%s: нет источника", in.Intent)
		}
		if in.Group == "" || in.Group == GroupService {
			t.Errorf("%s: нет раздела каталога", in.Intent)
		}
		hasPeriod := false
		for _, src := range in.Sources {
			switch {
			case reportSources[src]:
				ask := insights.AskReport(src)
				if !ask.Valid() {
					t.Errorf("%s: источник %q не отчёт insights.AskReport", in.Intent, src)
				}
				hasPeriod = hasPeriod || ask.HasPeriod()
			case src == SourceRunway:
				if string(src) != string(insights.RuleRunway) {
					t.Errorf("%s: источник %q не совпал с insights.RuleRunway", in.Intent, src)
				}
			case src == SourceCard, src == SourceForecast:
			default:
				t.Errorf("%s: неизвестный источник %q", in.Intent, src)
			}
		}
		// период есть ровно у интентов по отчётам расходов и прибыли (как у /assistant/ask)
		if in.HasPeriod != hasPeriod {
			t.Errorf("%s: HasPeriod=%v, а у источников период %v", in.Intent, in.HasPeriod, hasPeriod)
		}
	}
	for _, i := range ServiceIntents() {
		if i.IsData() || infoOf(i).Intent != "" {
			t.Errorf("служебный интент %s не должен быть в каталоге данных", i)
		}
	}
	if got := len(ServiceIntents()); got != 5 {
		t.Errorf("служебных интентов %d, ждали 5", got)
	}
}

func TestКаталогОтдаётКопию(t *testing.T) {
	c := Catalog()
	c[0].Intent = "испорчено"
	c[0].Sources[0] = "испорчено"
	if Catalog()[0].Intent != BalanceNow || Catalog()[0].Sources[0] != SourceBalance {
		t.Errorf("Catalog() делит память с каталогом")
	}
	s := ServiceIntents()
	s[0] = "испорчено"
	if ServiceIntents()[0] != Advice {
		t.Errorf("ServiceIntents() делит память")
	}
}

func TestДесятьЧиповВладельца(t *testing.T) {
	want := []Chip{
		{"Сколько на счетах?", BalanceNow, ""},
		{"На сколько хватит денег?", BalanceRunway, ""},
		{"Кто мне должен?", ReceivablesTotal, ""},
		{"Кто просрочил платёж?", ReceivablesOverdue, ""},
		{"Что я должен?", PayablesTotal, ""},
		{"Расходы за месяц", ExpensesTotal, PeriodThisMonth},
		{"Куда уходят деньги?", ExpensesTop, PeriodThisMonth},
		{"Прибыль за месяц", ProfitTotal, PeriodThisMonth},
		{"Ближайшие сроки", DeadlinesNext, ""},
		{"Какие платежи на этой неделе?", PayablesDueWeek, ""},
	}
	got := Chips()
	if len(got) != len(want) {
		t.Fatalf("чипов %d, ждали %d", len(got), len(want))
	}
	for i := range want {
		if got[i] != want[i] {
			t.Errorf("чип %d: %+v, ждали %+v", i, got[i], want[i])
		}
	}
	got[0].Label = "испорчено"
	if Chips()[0].Label == "испорчено" {
		t.Errorf("Chips() делит память")
	}
}

// Каждый чип — настоящий интент с данными, и его же текст роутер разбирает в тот же интент и период.
func TestЧипыКорректныИРазбираютсяСами(t *testing.T) {
	for _, c := range Chips() {
		if !c.Intent.IsData() {
			t.Errorf("чип «%s»: интент %s не из каталога данных", c.Label, c.Intent)
		}
		if infoOf(c.Intent).HasPeriod != (c.Period != "") {
			t.Errorf("чип «%s»: период %q не подходит интенту %s", c.Label, c.Period, c.Intent)
		}
		if _, err := FromChip(string(c.Intent), c.Period); err != nil {
			t.Errorf("чип «%s»: FromChip: %v", c.Label, err)
		}
		r := route(c.Label)
		if r.Status != StatusRouted || r.Intent != c.Intent || r.Period != c.Period {
			t.Errorf("чип «%s»: текст разобран как %s %s %q, ждали %s %q", c.Label, r.Status, r.Intent, r.Period, c.Intent, c.Period)
		}
	}
}

func TestРазборЧипа(t *testing.T) {
	ok := []struct {
		intent, period string
		want           Result
	}{
		{"balance_now", "", Result{Status: StatusRouted, Intent: BalanceNow}},
		{"expenses_total", "", Result{Status: StatusRouted, Intent: ExpensesTotal, Period: PeriodThisMonth}},
		{"expenses_total", "last_month", Result{Status: StatusRouted, Intent: ExpensesTotal, Period: PeriodLastMonth}},
		{"profit_total", "2026-03", Result{Status: StatusRouted, Intent: ProfitTotal, Period: "2026-03"}},
		{"income_total", "this_month", Result{Status: StatusRouted, Intent: IncomeTotal, Period: PeriodThisMonth}},
		{"overview", "", Result{Status: StatusRouted, Intent: Overview}},
	}
	for _, c := range ok {
		got, err := FromChip(c.intent, c.period)
		if err != nil || got.Status != c.want.Status || got.Intent != c.want.Intent || got.Period != c.want.Period {
			t.Errorf("FromChip(%q, %q) = %+v, %v; ждали %+v", c.intent, c.period, got, err, c.want)
		}
	}
	for _, intent := range []string{"", "nope", "advice", "loans", "whatif", "forecast", "unclear", "Balance_Now", " balance_now", "balance_now ", "balance-now"} {
		if _, err := FromChip(intent, ""); err != ErrInvalidIntent {
			t.Errorf("FromChip(%q): ошибка %v, ждали ErrInvalidIntent", intent, err)
		}
	}
	for _, c := range []struct{ intent, period string }{
		{"balance_now", "this_month"}, // у интента без периода период не разрешён
		{"deadlines_next", "last_month"},
		{"expenses_total", "next_month"},
		{"expenses_total", "2026-13"},
		{"expenses_total", "2026-00"},
		{"expenses_total", "2026-3"},
		{"expenses_total", "1999-05"},
		{"expenses_total", " this_month"},
		{"expenses_total", "THIS_MONTH"},
		{"profit_total", "2026-03-01"},
	} {
		if _, err := FromChip(c.intent, c.period); err != ErrInvalidPeriod {
			t.Errorf("FromChip(%q, %q): ошибка %v, ждали ErrInvalidPeriod", c.intent, c.period, err)
		}
	}
}

func TestДопустимыйПериод(t *testing.T) {
	for _, p := range []string{"this_month", "last_month", "2026-01", "2026-12", "2000-06", "2099-12"} {
		if !ValidPeriod(p) {
			t.Errorf("%q должен быть допустим", p)
		}
	}
	for _, p := range []string{"", "next_month", "2026-1", "2026-13", "2026-00", "1999-12", "2100-01", "2026-01-01", "2026/01", "this_month "} {
		if ValidPeriod(p) {
			t.Errorf("%q не должен быть допустим", p)
		}
	}
}

func TestФиксированныеТексты(t *testing.T) {
	want := map[Intent]string{
		Advice:   "Советов не даю, считаю только по вашим данным. Могу показать цифры.",
		Loans:    "Про кредиты и займы не консультирую. Могу показать ваши долги и сроки.",
		WhatIf:   "Прогнозы и расчёты «что если» пока не умею. Могу показать, как есть сейчас.",
		Forecast: "Прогнозы и расчёты «что если» пока не умею. Могу показать, как есть сейчас.",
		Unclear:  "Не понял вопрос. Выберите из списка",
	}
	for i, w := range want {
		got, ok := FixedText(i)
		if !ok || got != w {
			t.Errorf("FixedText(%s) = %q, %v; ждали %q", i, got, ok, w)
		}
	}
	if GreetingText != "Спросите про деньги, долги или сроки. Отвечаю по вашим данным." {
		t.Errorf("приветствие: %q", GreetingText)
	}
	for _, in := range Catalog() {
		if _, ok := FixedText(in.Intent); ok {
			t.Errorf("у интента с данными %s нет фиксированного текста", in.Intent)
		}
	}
	if _, ok := FixedText("nope"); ok {
		t.Errorf("текст неизвестного интента")
	}
}
