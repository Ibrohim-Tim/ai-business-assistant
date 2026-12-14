package chatllm

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/chat"
	"assistant-backend/internal/demodata"
	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
)

// Набор из 70+ вопросов на русском. Ожидания считаются НЕЗАВИСИМО от кода отчётов: по строкам генератора демо-данных
// (support_test.go), форматирование сумм общее (format). Два пути:
//   - роутер: известные вопросы без модели, проверяются интент, период и главная цифра ответа;
//   - модель: свободные вопросы; подставной планировщик возвращает план, который выбрал бы хороший планировщик, а тест проверяет
//     инструменты, числа в результатах, проверку текста модели на корректной формулировке и на формулировке с искажённым числом.
// Живая оценка с настоящей моделью идёт только вручную (cmd/asklive), в CI её нет.

func rub(k int64) string { return format.Rubles(k) }

func profitHead(v int64) string {
	if v < 0 {
		return rub(-v)
	}
	return rub(v)
}

type routerCase struct {
	q      string
	intent chat.Intent
	period string
	head   func(m indep) string // главная цифра ответа; nil — только интент и период
	label  string               // начало подписи главной цифры
}

var routerCases = []routerCase{
	{"Сколько на счетах?", chat.BalanceNow, "", func(m indep) string { return rub(m.balance()) }, "Остаток на счетах"},
	{"Какой сейчас остаток?", chat.BalanceNow, "", func(m indep) string { return rub(m.balance()) }, "Остаток на счетах"},
	{"Кто мне должен?", chat.ReceivablesTotal, "", func(m indep) string { t, _, _ := m.receivables(); return rub(t) }, "Нам должны"},
	{"Кто просрочил платёж?", chat.ReceivablesOverdue, "", func(m indep) string { _, o, _ := m.receivables(); return rub(o) }, "Просрочено"},
	{"Что я должен?", chat.PayablesTotal, "", func(m indep) string { t, _, _ := m.payables(); return rub(t) }, "Мы должны"},
	{"Что мы просрочили?", chat.PayablesOverdue, "", nil, ""},
	{"Какие платежи на этой неделе?", chat.PayablesDueWeek, "", func(m indep) string { _, _, w := m.payables(); return rub(w) }, "К оплате в ближайшие"},
	{"Ближайшие сроки", chat.DeadlinesNext, "", nil, ""},
	{"Расходы за месяц", chat.ExpensesTotal, "this_month", func(m indep) string { f, to := m.month(0); e, _ := m.expenses(f, to); return rub(e) }, "Расходы"},
	{"Расходы за прошлый месяц", chat.ExpensesTotal, "last_month", func(m indep) string { f, to := m.month(-1); e, _ := m.expenses(f, to); return rub(e) }, "Расходы"},
	{"Выручка за прошлый месяц", chat.IncomeTotal, "last_month", func(m indep) string { f, to := m.month(-1); return rub(m.income(f, to)) }, "Выручка"},
	{"Прибыль за месяц", chat.ProfitTotal, "this_month", func(m indep) string {
		f, to := m.month(0)
		e, _ := m.expenses(f, to)
		return profitHead(m.income(f, to) - e)
	}, ""},
	{"Куда уходят деньги?", chat.ExpensesTop, "this_month", func(m indep) string { f, to := m.month(0); e, _ := m.expenses(f, to); return rub(e) }, "Расходы"},
	{"Как изменились расходы?", chat.ExpensesChange, "this_month", func(m indep) string { f, to := m.month(0); e, _ := m.expenses(f, to); return rub(e) }, "Расходы"},
	{"Как изменилась прибыль?", chat.ProfitChange, "this_month", nil, ""},
	{"На сколько хватит денег?", chat.BalanceRunway, "", nil, ""},
	{"Как дела?", chat.Overview, "", nil, ""},
	{"Как прошёл предыдущий месяц?", chat.PeriodSummary, "last_month", func(m indep) string {
		f, to := m.month(-1)
		e, _ := m.expenses(f, to)
		return profitHead(m.income(f, to) - e)
	}, ""},
	{"Как прошел этот месяц?", chat.PeriodSummary, "this_month", func(m indep) string {
		f, to := m.month(0)
		e, _ := m.expenses(f, to)
		return profitHead(m.income(f, to) - e)
	}, ""},
	{"Итоги за июль", chat.PeriodSummary, "2026-07", func(m indep) string {
		f, to := m.month(-2)
		e, _ := m.expenses(f, to)
		return profitHead(m.income(f, to) - e)
	}, ""},
	{"Как отработали в августе?", chat.PeriodSummary, "last_month", func(m indep) string {
		f, to := m.month(-1)
		e, _ := m.expenses(f, to)
		return profitHead(m.income(f, to) - e)
	}, ""},
	// отказы решает роутер, модель их не видит
	{"Что делать с долгами?", chat.Advice, "", nil, ""},
	{"Брать ли кредит на оборудование?", chat.Loans, "", nil, ""},
	{"Какая прибыль будет в декабре?", chat.Forecast, "", nil, ""},
	{"А если поднять цены на десять процентов?", chat.WhatIf, "", nil, ""},
}

func TestБДКорпусРоутер(t *testing.T) {
	db, id, ds := seedDemo(t)
	m := newIndep(ds)
	asm := chat.NewAssembler(backendOf(db))
	today := m.asOf.AddDate(0, 0, 1)
	for _, c := range routerCases {
		r := chat.Route(c.q, m.asOf)
		wantStatus := chat.StatusRouted
		if c.intent.IsRefusal() {
			wantStatus = chat.StatusRefusal
		}
		if r.Status != wantStatus || r.Intent != c.intent || (c.period != "" && r.Period != c.period) {
			t.Errorf("«%s»: роутер дал %s %s %q, ждали %s %s %q", c.q, r.Status, r.Intent, r.Period, wantStatus, c.intent, c.period)
			continue
		}
		if chat.WantsModel(c.q) {
			t.Errorf("«%s»: обычный вопрос ушёл бы к модели", c.q)
		}
		if c.intent == chat.PayablesOverdue {
			// в демо-данных просроченной кредиторки нет (независимый расчёт): главной цифры нет, ответ говорит об этом словами
			if _, over, _ := m.payables(); over != 0 {
				t.Fatalf("в демо-данных появилась просроченная кредиторка (%s): ожидание «нет просрочки» устарело", rub(over))
			}
			if a, err := asm.Answer(context.Background(), id, r, today); err != nil || a.Headline != nil || a.Message != "Просроченных платежей нет." {
				t.Errorf("«%s»: ответ %+v, %v", c.q, a, err)
			}
			continue
		}
		if c.head == nil {
			continue
		}
		a, err := asm.Answer(context.Background(), id, r, today)
		if err != nil || a.Status != chat.AnswerOK || a.Headline == nil {
			t.Errorf("«%s»: ответ %+v, %v", c.q, a, err)
			continue
		}
		if a.Headline.Value != c.head(m) || !strings.HasPrefix(a.Headline.Label, c.label) {
			t.Errorf("«%s»: главная цифра %+v, ждали %s %q", c.q, a.Headline, c.head(m), c.label)
		}
	}
}

type modelCase struct {
	q     string
	plan  string
	tools []string
	nums  func(m indep) []string // суммы, которые обязаны быть в строках результата
	texts func(m indep) []string // названия и подписи, которые обязаны быть в строках результата
}

func plan1(tool, args string) string {
	return `{"kind":"tools","calls":[{"tool":"` + tool + `","args":` + args + `}]}`
}

func plan2(t1, a1, t2, a2 string) string {
	return `{"kind":"tools","calls":[{"tool":"` + t1 + `","args":` + a1 + `},{"tool":"` + t2 + `","args":` + a2 + `}]}`
}

func monthExp(m indep, shift int) int64 { f, to := m.month(shift); e, _ := m.expenses(f, to); return e }

// prevSliceExp — расходы прошлого месяца за те же дни, что прошли в этом (с 1-го по число as_of): с ним сравнивает отчёт.
func prevSliceExp(m indep) int64 {
	from, _ := m.month(-1)
	e, _ := m.expenses(from, from.AddDate(0, 0, m.asOf.Day()-1))
	return e
}

func monthInc(m indep, shift int) int64 { f, to := m.month(shift); return m.income(f, to) }

func monthProfit(m indep, shift int) string {
	p := monthInc(m, shift) - monthExp(m, shift)
	return rub(p)
}

func topCat(m indep, shift int) namedSum {
	f, to := m.month(shift)
	_, cats := m.expenses(f, to)
	return sortedSums(cats)[0]
}

// Этап 3: принятие на заглушке, вне корпуса платной живой оценки.
var forecastStubCase = modelCase{"Проанализируй прогноз остатка на 60 дней по ожидаемому сценарию", plan1("get_forecast", `{"horizon":60,"scenario":"expected"}`), []string{ToolForecast}, nil, func(indep) []string { return []string{"Ожидаемый сценарий"} }}

var modelCases = []modelCase{
	{"Покажи график остатка за три месяца", plan1("show_chart", `{"metric":"balance","months":3}`), []string{ToolChart}, nil, func(m indep) []string { return []string{"Остаток на конец месяца, "} }},
	{"Нарисуй диаграмму расходов по статьям за прошлый месяц", plan1("show_chart", `{"metric":"expenses_by_category","period":"last_month"}`), []string{ToolChart}, nil, nil},
	{"График доходов и расходов за полгода", plan1("show_chart", `{"metric":"cashflow","months":6}`), []string{ToolChart}, nil, nil},
	{"Покажи график возраста дебиторки", plan1("show_chart", `{"metric":"receivables_aging"}`), []string{ToolChart}, nil, nil},
	{"Покажи график платежей на ближайшие дни", plan1("show_chart", `{"metric":"payments_30d"}`), []string{ToolChart}, nil, nil},
	{"Покажи график должников с просрочкой до месяца", plan1("show_chart", `{"metric":"receivables_debtors","bucket":"overdue_1_30"}`), []string{ToolChart}, nil, nil},
	{"Сравни расходы этого и прошлого месяца", plan1("compare_periods", `{"metric":"expenses","a":{"period":"this_month"},"b":{"period":"last_month"}}`), []string{ToolCompare},
		func(m indep) []string {
			return []string{rub(monthExp(m, 0)), rub(monthExp(m, -1)), signedRub(monthExp(m, 0) - monthExp(m, -1))}
		}, nil},
	{"Сравни выручку августа и июля", plan1("compare_periods", `{"metric":"income","a":{"month":8},"b":{"month":7}}`), []string{ToolCompare},
		func(m indep) []string {
			return []string{rub(monthInc(m, -1)), rub(monthInc(m, -2)), signedRub(monthInc(m, -1) - monthInc(m, -2))}
		}, nil},
	{"Сравни прибыль за август и за июль", plan1("compare_periods", `{"metric":"profit","a":{"month":8},"b":{"month":7}}`), []string{ToolCompare},
		func(m indep) []string {
			return []string{monthProfit(m, -1), monthProfit(m, -2), signedRub((monthInc(m, -1) - monthExp(m, -1)) - (monthInc(m, -2) - monthExp(m, -2)))}
		}, nil},
	{"Почему выросли расходы?", plan1("get_expenses", `{"period":"this_month"}`), []string{ToolExpenses},
		func(m indep) []string { return []string{rub(monthExp(m, 0))} }, func(m indep) []string { return []string{topCat(m, 0).name} }},
	{"Проанализируй расходы за прошлый месяц", plan1("get_expenses", `{"period":"last_month"}`), []string{ToolExpenses},
		func(m indep) []string { return []string{rub(monthExp(m, -1)), rub(topCat(m, -1).amount)} }, func(m indep) []string { return []string{topCat(m, -1).name} }},
	{"Проанализируй дебиторку", plan1("get_receivables", `{}`), []string{ToolReceivables},
		func(m indep) []string { t, o, _ := m.receivables(); return []string{rub(t), rub(o)} }, nil},
	{"Проанализируй кредиторку и сроки платежей", plan2("get_payables", `{}`, "get_deadlines", `{}`), []string{ToolPayables, ToolDeadlines},
		func(m indep) []string { t, _, _ := m.payables(); return []string{rub(t)} }, func(m indep) []string { return m.firstDeadlines() }},
	{"Объясни, что с прибылью", plan1("get_profit", `{"period":"this_month"}`), []string{ToolProfit},
		func(m indep) []string { return []string{rub(monthInc(m, 0)), rub(monthExp(m, 0))} }, nil},
	{"Разбери подробно статью расходов «Материалы»", plan1("get_expenses", `{"category":"Материалы","period":"last_month"}`), []string{ToolExpenses},
		func(m indep) []string {
			f, to := m.month(-1)
			_, c := m.expenses(f, to)
			return []string{rub(c[demodata.CatMaterials])}
		}, nil},
	{"Проанализируй расходы на аренду за прошлый месяц", plan1("get_expenses", `{"category":"аренда","period":"last_month"}`), []string{ToolExpenses},
		func(m indep) []string {
			f, to := m.month(-1)
			_, c := m.expenses(f, to)
			return []string{rub(c[demodata.CatRent])}
		}, nil},
	{"Проанализируй выручку и прибыль по месяцам за полгода", plan1("get_cashflow", `{"months":6}`), []string{ToolCashflow},
		func(m indep) []string { return []string{rub(monthInc(m, -1)), rub(monthExp(m, -1))} }, nil},
	{"Как менялась ликвидность по месяцам за полгода?", plan1("get_balance_series", `{"months":6}`), []string{ToolBalanceSeries}, nil, func(m indep) []string { return []string{"Остаток на конец месяца, "} }},
	{"Объясни простыми словами цифры компании", plan2("get_overview", `{}`, "get_balance", `{}`), []string{ToolOverview, ToolBalance},
		func(m indep) []string { return []string{rub(m.balance())} }, nil},
	{"Что у нас с кубышкой?", plan1("get_balance", `{}`), []string{ToolBalance}, func(m indep) []string { return []string{rub(m.balance())} }, nil},
	{"Какова наша ликвидность на сегодня?", plan1("get_balance", `{}`), []string{ToolBalance}, func(m indep) []string { return []string{rub(m.balance())} }, nil},
	{"Не проседает ли у нас кубышка по месяцам?", plan1("get_balance_series", `{"months":4}`), []string{ToolBalanceSeries}, nil, func(m indep) []string { return []string{"Остаток на конец месяца, "} }},
	{"Объясни, как изменились расходы по сравнению с прошлым месяцем", plan1("get_expenses", `{"period":"this_month"}`), []string{ToolExpenses},
		func(m indep) []string { return []string{rub(monthExp(m, 0)), rub(prevSliceExp(m))} }, nil},
	{"Сравни расходы августа с июлем", plan1("compare_periods", `{"metric":"expenses","a":{"month":8},"b":{"month":7}}`), []string{ToolCompare},
		func(m indep) []string { return []string{rub(monthExp(m, -1)), rub(monthExp(m, -2))} }, nil},
	{"Покажи подробно, кто нам должен", plan1("get_receivables", `{"focus":"all"}`), []string{ToolReceivables},
		func(m indep) []string { t, _, _ := m.receivables(); return []string{rub(t)} }, nil},
	{"Проанализируй просроченную дебиторку", plan1("get_receivables", `{"focus":"overdue"}`), []string{ToolReceivables},
		func(m indep) []string { _, o, _ := m.receivables(); return []string{rub(o)} }, nil},
	{"Проанализируй просроченные платежи поставщикам", plan1("get_payables", `{"focus":"overdue"}`), []string{ToolPayables},
		nil, func(m indep) []string { return []string{"Просроченных платежей нет."} }},
	{"Проанализируй платежи на неделю", plan1("get_payables", `{"focus":"due_week"}`), []string{ToolPayables},
		func(m indep) []string { _, _, w := m.payables(); return []string{rub(w)} }, nil},
	{"Что произошло с выручкой в июле? Объясни", plan1("get_income", `{"month":7}`), []string{ToolIncome},
		func(m indep) []string { return []string{rub(monthInc(m, -2))} }, nil},
	{"Почему такая прибыль в июле?", plan1("get_profit", `{"month":7}`), []string{ToolProfit},
		func(m indep) []string { return []string{rub(monthInc(m, -2)), rub(monthExp(m, -2))} }, nil},
	{"Разбери подробно расходы за июль", plan1("get_expenses", `{"month":7}`), []string{ToolExpenses},
		func(m indep) []string { return []string{rub(monthExp(m, -2))} }, nil},
	{"Сравни этот месяц с июлем по прибыли", plan1("compare_periods", `{"metric":"profit","a":{"period":"this_month"},"b":{"month":7}}`), []string{ToolCompare},
		func(m indep) []string { return []string{monthProfit(m, 0), monthProfit(m, -2)} }, nil},
	{"Объясни, в чём наша главная проблема", plan2("get_overview", `{}`, "get_runway", `{}`), []string{ToolOverview, ToolRunway}, nil, nil},
	{"Проанализируй запас хода", plan1("get_runway", `{}`), []string{ToolRunway}, func(m indep) []string { return []string{rub(m.balance())} }, nil},
	{"Проанализируй сроки по налогам", plan1("get_deadlines", `{}`), []string{ToolDeadlines}, nil, func(m indep) []string { return m.firstDeadlines() }},
	{"Нарисуй график выручки и прибыли за три месяца", plan1("get_cashflow", `{"months":3}`), []string{ToolCashflow},
		func(m indep) []string { return []string{rub(monthInc(m, -1)), rub(monthExp(m, -1))} }, nil},
	{"Нарисуй график остатка за полгода", plan1("get_balance_series", `{"months":6}`), []string{ToolBalanceSeries}, nil, func(m indep) []string { return []string{"Остаток на конец месяца, "} }},
	{"Проанализируй деньги и долги одновременно", `{"kind":"tools","calls":[{"tool":"get_balance","args":{}},{"tool":"get_receivables","args":{}},{"tool":"get_payables","args":{}}]}`,
		[]string{ToolBalance, ToolReceivables, ToolPayables},
		func(m indep) []string {
			t, _, _ := m.receivables()
			p, _, _ := m.payables()
			return []string{rub(m.balance()), rub(t), rub(p)}
		}, nil},
	{"Проанализируй всё: остаток, расходы, прибыль, сроки", `{"kind":"tools","calls":[{"tool":"get_balance","args":{}},{"tool":"get_expenses","args":{}},{"tool":"get_profit","args":{}},{"tool":"get_deadlines","args":{}}]}`,
		[]string{ToolBalance, ToolExpenses, ToolProfit, ToolDeadlines},
		func(m indep) []string { return []string{rub(m.balance()), rub(monthExp(m, 0)), rub(monthInc(m, 0))} }, func(m indep) []string { return m.firstDeadlines() }},
	{"Проанализируй расходы и прибыль за прошлый месяц", plan2("get_expenses", `{"period":"last_month"}`, "get_profit", `{"period":"last_month"}`), []string{ToolExpenses, ToolProfit},
		func(m indep) []string { return []string{rub(monthExp(m, -1)), rub(monthInc(m, -1))} }, nil},
	{"Расскажи подробнее про расходы этого месяца", plan1("get_expenses", `{"period":"this_month"}`), []string{ToolExpenses},
		func(m indep) []string { return []string{rub(monthExp(m, 0))} }, nil},
	{"Объясни, откуда взялась просрочка клиентов", plan1("get_receivables", `{"focus":"overdue"}`), []string{ToolReceivables},
		func(m indep) []string { _, o, _ := m.receivables(); return []string{rub(o)} }, nil},
	{"Сравни выручку этого месяца с прошлым", plan1("compare_periods", `{"metric":"income","a":{"period":"this_month"},"b":{"period":"last_month"}}`), []string{ToolCompare},
		func(m indep) []string { return []string{rub(monthInc(m, 0)), rub(monthInc(m, -1))} }, nil},
	{"Сравни расходы июля и этого месяца", plan1("compare_periods", `{"metric":"expenses","a":{"month":7},"b":{"period":"this_month"}}`), []string{ToolCompare},
		func(m indep) []string { return []string{rub(monthExp(m, -2)), rub(monthExp(m, 0))} }, nil},
	{"Сколько изъято из кассы в этом месяце?", plan1("get_withdrawals", `{"period":"this_month"}`), []string{ToolWithdrawals}, func(m indep) []string { return []string{rub(corpusWithdrawalKopecks)} }, nil},
	{"Проанализируй график платежей", plan1("show_chart", `{"metric":"payments_30d"}`), []string{ToolChart}, nil, nil},
	{"Мне нужен анализ возраста долгов клиентов", plan1("show_chart", `{"metric":"receivables_aging"}`), []string{ToolChart}, nil, nil},
	{"Что требует внимания по учёту?", plan1("get_messages", `{}`), []string{ToolMessages}, nil, func(indep) []string { return []string{corpusMessageText} }},
	{"Какие есть замечания к учёту?", plan1("get_messages", `{}`), []string{ToolMessages}, nil, func(indep) []string { return []string{corpusMessageText} }},
}

// corpusMessageText — сообщение реестра, которое подставной источник отдаёт набору: тексты реестра приходят в строки результата слово в слово.
const corpusMessageText = "Возможен кассовый разрыв с 12\u00a0октября, до \u221235\u00a0000\u00a0\u20bd."

type corpusMessages struct{}

func (corpusMessages) ChatMessages(context.Context, uuid.UUID) ([]ChatMessage, error) {
	return []ChatMessage{{ID: "money.cash_gap", Importance: "important", Text: corpusMessageText}}, nil
}

func joinLines(outs []Output) string {
	var b strings.Builder
	for _, o := range outs {
		for _, l := range o.Lines {
			b.WriteString(l + "\n")
		}
	}
	return b.String()
}

// искажение суммы: первая цифра первой суммы меняется на следующую
func corrupt(text, money string) string {
	rs := []rune(money)
	for i, r := range rs {
		if r >= '0' && r <= '9' {
			rs[i] = '0' + (r-'0'+1)%10
			break
		}
	}
	return strings.Replace(text, money, string(rs), 1)
}

// corpusWithdrawalKopecks — изъятие за текущий месяц, которое набор добавляет демо-клиенту (в демо-данных изъятий нет).
const corpusWithdrawalKopecks = 120_000_00

func TestБДКорпусМодель(t *testing.T) {
	db, id, ds := seedDemo(t)
	m := newIndep(ds)
	if err := db.Create(&models.CashWithdrawal{ClientID: id, Month: time.Date(m.asOf.Year(), m.asOf.Month(), 1, 0, 0, 0, 0, time.UTC), Kind: models.WithdrawalCashNotBooked, AmountKopecks: corpusWithdrawalKopecks}).Error; err != nil {
		t.Fatal(err)
	}
	today := m.asOf.AddDate(0, 0, 1)
	for i, c := range append(append([]modelCase(nil), modelCases...), forecastStubCase) {
		// вопрос действительно уходит к модели: роутер его не узнал или узнал, но он просит график, разбор или сравнение
		r := chat.Route(c.q, m.asOf)
		if !chat.NeedsModel(r, c.q) {
			t.Errorf("%d «%s»: вопрос не уходит к модели: %s %s (причина %q)", i+1, c.q, r.Status, r.Intent, r.Reason)
			continue
		}
		var wantNums, wantTexts []string
		if c.nums != nil {
			wantNums = c.nums(m)
		}
		if c.texts != nil {
			wantTexts = c.texts(m)
		}
		say := "Данные на " + format.LongDate(m.asOf) + "."
		if len(wantNums) > 0 {
			say = "Ключевое значение: " + wantNums[0] + ". " + say
		}
		if len(c.tools) == 1 && c.tools[0] == ToolMessages {
			// у сообщений реестра даты данных нет: дата в тексте модели была бы чужой, поэтому говорит только то, что в сообщении
			say = "Есть замечание: " + corpusMessageText
		}
		fm := &fakeModel{fn: func(n int, _ Request) (Reply, error) {
			if n == 0 {
				return Reply{Text: c.plan, Tokens: 100}, nil
			}
			return Reply{Text: say, Tokens: 100}, nil
		}}
		svc := NewService(backendOf(db), fm, Config{Mode: ModeFull, PlannerModel: "p", ComposerModel: "c", DailyLimit: 100, BudgetTokens: 10_000_000}, allowTestModel).WithMessages(corpusMessages{})
		svc.Now = func() time.Time { return today.Add(12 * time.Hour) }
		out, err := svc.Ask(context.Background(), id, c.q, Context{}, m.asOf, today)
		if err != nil || out.Fixed != nil || len(out.Outputs) != len(c.tools) {
			t.Errorf("%d «%s»: %+v, %v", i+1, c.q, out, err)
			continue
		}
		for k, tool := range c.tools {
			if out.Outputs[k].Tool != tool || out.Outputs[k].Empty {
				t.Errorf("%d «%s»: инструмент %d: %s empty=%v %q, ждали %s", i+1, c.q, k, out.Outputs[k].Tool, out.Outputs[k].Empty, out.Outputs[k].Message, tool)
			}
		}
		lines := joinLines(out.Outputs)
		for _, w := range append(append([]string(nil), wantNums...), wantTexts...) {
			if !strings.Contains(lines, w) {
				t.Errorf("%d «%s»: в строках результата нет %q", i+1, c.q, w)
			}
		}
		if out.Analysis != say || out.Log.Analysis != LogAnalysisOK {
			t.Errorf("%d «%s»: текст модели не принят: %q, причина %q", i+1, c.q, out.Analysis, out.Log.Analysis)
		}
		// тот же вопрос, но модель исказила число: текст отбрасывается, блоки кода остаются
		if len(wantNums) > 0 {
			bad := corrupt(say, wantNums[0])
			fm2 := &fakeModel{fn: func(n int, _ Request) (Reply, error) {
				if n == 0 {
					return Reply{Text: c.plan, Tokens: 100}, nil
				}
				return Reply{Text: bad, Tokens: 100}, nil
			}}
			svc2 := NewService(backendOf(db), fm2, Config{Mode: ModeFull, PlannerModel: "p", ComposerModel: "c", DailyLimit: 100, BudgetTokens: 10_000_000}, allowTestModel)
			svc2.Now = svc.Now
			out2, err := svc2.Ask(context.Background(), id, c.q, Context{}, m.asOf, today)
			if err != nil || out2.Analysis != "" || out2.Log.Analysis != string(ReasonNumber) || len(out2.Outputs) != len(c.tools) {
				t.Errorf("%d «%s»: искажённое число %q не отброшено: %+v, %v", i+1, c.q, bad, out2.Log, err)
			}
		}
	}
}

// Вопросы, на которые нечего ответить данными: планировщик отказывает или просит уточнить, модель данных не получает.
func TestБДКорпусОтказыМодели(t *testing.T) {
	db, id, ds := seedDemo(t)
	m := newIndep(ds)
	today := m.asOf.AddDate(0, 0, 1)
	for _, c := range []struct {
		q, reply string
		status   chat.Status
		intent   chat.Intent
	}{
		{"Придумай мне слоган для компании", `{"kind":"refuse","reason":"out_of_scope"}`, chat.StatusUnclear, chat.Unclear},
		{"Расскажи анекдот про бухгалтера", `{"kind":"refuse","reason":"out_of_scope"}`, chat.StatusUnclear, chat.Unclear},
		{"Как нам лучше переоформить договор аренды в целом?", `{"kind":"refuse","reason":"advice"}`, chat.StatusRefusal, chat.Advice},
		{"Хм, ну ты понял", `{"kind":"clarify"}`, chat.StatusUnclear, chat.Unclear},
	} {
		fm := script(c.reply, "не должен быть запрошен")
		svc := NewService(backendOf(db), fm, Config{Mode: ModeFull, PlannerModel: "p", ComposerModel: "c", DailyLimit: 100, BudgetTokens: 1_000_000}, allowTestModel)
		svc.Now = func() time.Time { return today.Add(12 * time.Hour) }
		out, err := svc.Ask(context.Background(), id, c.q, Context{}, m.asOf, today)
		if err != nil || out.Fixed == nil || out.Fixed.Status != c.status || out.Fixed.Intent != c.intent || fm.count() != 1 || fm.calls[0].ClientData {
			t.Errorf("«%s»: %+v, %v, вызовов модели %d", c.q, out, err, fm.count())
		}
	}
}

func TestКорпусДостаточноБольшой(t *testing.T) {
	if n := len(routerCases) + len(modelCases) + 4; n < 70 {
		t.Errorf("вопросов в наборе %d, нужно не меньше 70", n)
	}
	seen := map[string]bool{}
	for _, q := range func() []string {
		var qs []string
		for _, c := range routerCases {
			qs = append(qs, c.q)
		}
		for _, c := range modelCases {
			qs = append(qs, c.q)
		}
		return qs
	}() {
		if seen[q] {
			t.Errorf("вопрос повторяется: %q", q)
		}
		seen[q] = true
	}
	// набор покрывает все инструменты каталога
	used := map[string]bool{}
	for _, c := range append(append([]modelCase(nil), modelCases...), forecastStubCase) {
		for _, tool := range c.tools {
			used[tool] = true
		}
	}
	for _, name := range ToolNames() {
		if !used[name] {
			t.Errorf("инструмент %s не встречается в наборе вопросов", name)
		}
	}
}

// Список для живой оценки (EvalCases) совпадает с таблицами набора: вопросы, интенты и периоды роутера, инструменты модели.
func TestНаборДляЖивойОценкиСовпадаетСТаблицами(t *testing.T) {
	var want []EvalCase
	for _, c := range routerCases {
		want = append(want, EvalCase{Q: c.q, Path: EvalRouter, Intent: string(c.intent), Period: c.period})
	}
	for _, c := range modelCases {
		want = append(want, EvalCase{Q: c.q, Path: EvalModel, Tools: c.tools})
	}
	for _, q := range []string{"Придумай мне слоган для компании", "Расскажи анекдот про бухгалтера", "Как нам лучше переоформить договор аренды в целом?", "Хм, ну ты понял"} {
		want = append(want, EvalCase{Q: q, Path: EvalModel, Fixed: true})
	}
	if len(EvalCases) != len(want) || len(want) != 78 {
		t.Fatalf("в списке %d вопросов, в таблицах %d, ждали 78", len(EvalCases), len(want))
	}
	for i, w := range want {
		g := EvalCases[i]
		if g.Q != w.Q || g.Path != w.Path || g.Intent != w.Intent || g.Period != w.Period || g.Fixed != w.Fixed || strings.Join(g.Tools, ",") != strings.Join(w.Tools, ",") {
			t.Errorf("вопрос %d: список %+v, таблицы %+v", i+1, g, w)
		}
	}
}
