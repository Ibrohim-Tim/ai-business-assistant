package chat

import (
	"errors"
	"regexp"
	"strconv"
)

// Intent — ключ интента из закрытого каталога.
type Intent string

// Интенты с данными: у каждого есть источник среди существующих отчётов и рядов (Info.Sources, сверяется тестом с кодом
// `insights`). Интент без источника не заводится.
const (
	BalanceNow         Intent = "balance_now"         // сколько денег на счетах
	BalanceChange      Intent = "balance_change"      // как изменился остаток за 30 дней
	BalanceRunway      Intent = "balance_runway"      // на сколько хватит денег (запас хода и кассовый разрыв)
	ReceivablesTotal   Intent = "receivables_total"   // кто и сколько нам должен
	ReceivablesOverdue Intent = "receivables_overdue" // у кого просрочена оплата нам
	PayablesTotal      Intent = "payables_total"      // что и кому должны мы
	PayablesOverdue    Intent = "payables_overdue"    // что мы просрочили
	PayablesDueWeek    Intent = "payables_due_week"   // платежи на ближайшие 7 дней
	DeadlinesNext      Intent = "deadlines_next"      // ближайшие сроки отчётности и налогов
	ExpensesTotal      Intent = "expenses_total"      // расходы за период
	ExpensesChange     Intent = "expenses_change"     // изменение расходов к прошлому периоду
	ExpensesTop        Intent = "expenses_top"        // на что уходят деньги (статьи расходов)
	IncomeTotal        Intent = "income_total"        // выручка за период
	ProfitTotal        Intent = "profit_total"        // прибыль за период
	ProfitChange       Intent = "profit_change"       // изменение прибыли к прошлому периоду
	Overview           Intent = "overview"            // «как дела» (карточка «Обзора»)
	PeriodSummary      Intent = "period_summary"      // «как прошёл (период)»: итоги периода (доходы, расходы, прибыль, остаток, главное изменение)
)

// Служебные интенты: ответа по данным нет, текст фиксированный (FixedText).
const (
	Advice          Intent = "advice"   // совет («что делать», «стоит ли»)
	Loans           Intent = "loans"    // кредиты и займы
	WhatIf          Intent = "whatif"   // расчёты «что если»
	Forecast        Intent = "forecast" // неподдерживаемый прогноз метрики
	BalanceForecast Intent = "balance_forecast"
	Unclear         Intent = "unclear" // не понял
)

// Group — раздел каталога (для вариантов чипов).
type Group string

const (
	GroupMoney       Group = "money"
	GroupReceivables Group = "receivables"
	GroupPayables    Group = "payables"
	GroupDeadlines   Group = "deadlines"
	GroupExpenses    Group = "expenses"
	GroupProfit      Group = "profit"
	GroupOverview    Group = "overview"
	GroupService     Group = "service"
)

// Source — откуда берётся ответ. Значения report-источников совпадают с `insights.AskReport`, rule — с `insights.Rule`.
type Source string

const (
	SourceBalance     Source = "balance"     // отчёт balance (остаток, изменение за 30 дней)
	SourceReceivables Source = "receivables" // отчёт receivables
	SourcePayables    Source = "payables"    // отчёт payables (в том числе платежи на 7 дней)
	SourceDeadlines   Source = "deadlines"   // отчёт deadlines
	SourceExpenses    Source = "expenses"    // отчёт expenses (период, статьи, сравнение)
	SourceProfit      Source = "profit"      // отчёт profit (доходы, расходы, прибыль, сравнение)
	SourceForecast    Source = "forecast"
	SourceRunway      Source = "runway"        // правило runway (запас хода) и cash_gap_30d
	SourceCard        Source = "daily_insight" // карточка «Обзора» (находки правил)
)

// Info — описание интента.
type Info struct {
	Intent    Intent
	Group     Group
	Sources   []Source
	HasPeriod bool // принимает период: this_month, last_month, YYYY-MM (как у отчётов expenses и profit)
}

var catalog = []Info{
	{BalanceNow, GroupMoney, []Source{SourceBalance}, false},
	{BalanceChange, GroupMoney, []Source{SourceBalance}, false},
	{BalanceRunway, GroupMoney, []Source{SourceRunway}, false},
	{BalanceForecast, GroupMoney, []Source{SourceForecast}, false},
	{ReceivablesTotal, GroupReceivables, []Source{SourceReceivables}, false},
	{ReceivablesOverdue, GroupReceivables, []Source{SourceReceivables}, false},
	{PayablesTotal, GroupPayables, []Source{SourcePayables}, false},
	{PayablesOverdue, GroupPayables, []Source{SourcePayables}, false},
	{PayablesDueWeek, GroupPayables, []Source{SourcePayables}, false},
	{DeadlinesNext, GroupDeadlines, []Source{SourceDeadlines}, false},
	{ExpensesTotal, GroupExpenses, []Source{SourceExpenses}, true},
	{ExpensesChange, GroupExpenses, []Source{SourceExpenses}, true},
	{ExpensesTop, GroupExpenses, []Source{SourceExpenses}, true},
	{IncomeTotal, GroupProfit, []Source{SourceProfit}, true},
	{ProfitTotal, GroupProfit, []Source{SourceProfit}, true},
	{ProfitChange, GroupProfit, []Source{SourceProfit}, true},
	{Overview, GroupOverview, []Source{SourceCard}, false},
	{PeriodSummary, GroupProfit, []Source{SourceProfit, SourceBalance, SourceExpenses}, true},
}

var serviceIntents = []Intent{Advice, Loans, WhatIf, Forecast, Unclear}

// Catalog возвращает интенты с данными в порядке каталога (копия).
func Catalog() []Info {
	out := make([]Info, len(catalog))
	for i, in := range catalog {
		in.Sources = append([]Source(nil), in.Sources...)
		out[i] = in
	}
	return out
}

// ServiceIntents возвращает служебные интенты (копия).
func ServiceIntents() []Intent { return append([]Intent(nil), serviceIntents...) }

func infoOf(i Intent) Info {
	for _, in := range catalog {
		if in.Intent == i {
			return in
		}
	}
	return Info{}
}

// IsData сообщает, что интент — интент с данными (есть в каталоге).
func (i Intent) IsData() bool { return infoOf(i).Intent != "" }

// IsRefusal — служебный отказ: Advice, Loans, WhatIf, Forecast.
func (i Intent) IsRefusal() bool {
	return i == Advice || i == Loans || i == WhatIf || i == Forecast
}

// Периоды.
const (
	PeriodThisMonth = "this_month"
	PeriodLastMonth = "last_month"
)

var monthKeyRe = regexp.MustCompile(`^(20[0-9]{2})-(0[1-9]|1[0-2])$`)

// ValidPeriod — допустимый ключ периода: this_month, last_month или YYYY-MM (2000–2099).
func ValidPeriod(p string) bool {
	return p == PeriodThisMonth || p == PeriodLastMonth || monthKeyRe.MatchString(p)
}

// Chip — чип: готовый вопрос с ключом интента и периодом (если интент их принимает).
type Chip struct {
	Label  string
	Intent Intent
	Period string
}

// Десять чипов версии 1 в порядке экрана (решение владельца 2026-11-29); у каждого интент с источником из каталога.
var chips = []Chip{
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

// Chips возвращает чипы экрана (копия).
func Chips() []Chip { return append([]Chip(nil), chips...) }

func chipsOf(groups ...Group) []Chip {
	var out []Chip
	for _, c := range chips {
		for _, g := range groups {
			if infoOf(c.Intent).Group == g {
				out = append(out, c)
				break
			}
		}
	}
	return out
}

func chipsFor(intents ...Intent) []Chip {
	var out []Chip
	for _, want := range intents {
		for _, c := range chips {
			if c.Intent == want {
				out = append(out, c)
			}
		}
	}
	return out
}

// Фиксированные тексты (утверждены владельцем 2026-11-29). Текст вопроса пользователя в них не входит.
const (
	GreetingText = "Спросите про деньги, долги или сроки. Отвечаю по вашим данным."
	UnclearText  = "Не понял вопрос. Выберите из списка"
	AdviceText   = "Советов не даю, считаю только по вашим данным. Могу показать цифры."
	LoansText    = "Про кредиты и займы не консультирую. Могу показать ваши долги и сроки."
	NotYetText   = "Прогнозы и расчёты «что если» пока не умею. Могу показать, как есть сейчас."
)

// FixedText возвращает фиксированный текст служебного интента.
func FixedText(i Intent) (string, bool) {
	switch i {
	case Advice:
		return AdviceText, true
	case Loans:
		return LoansText, true
	case WhatIf, Forecast:
		return NotYetText, true
	case Unclear:
		return UnclearText, true
	}
	return "", false
}

// Ошибки разбора чипа (на уровне HTTP: 400 invalid_intent и invalid_period).
var (
	ErrInvalidIntent = errors.New("chat: неизвестный интент")
	ErrInvalidPeriod = errors.New("chat: неверный период")
)

// FromChip проверяет пару «интент, период» от чипа и возвращает результат так, будто вопрос разобран роутером. Служебные
// интенты чипом не приходят. Период разрешён только у интентов с периодом; пустой период у них — this_month.
func FromChip(intent, period string) (Result, error) {
	in := infoOf(Intent(intent))
	if in.Intent == "" {
		return Result{}, ErrInvalidIntent
	}
	if !in.HasPeriod {
		if period != "" {
			return Result{}, ErrInvalidPeriod
		}
		return Result{Status: StatusRouted, Intent: in.Intent}, nil
	}
	if period == "" {
		period = PeriodThisMonth
	}
	if !ValidPeriod(period) {
		return Result{}, ErrInvalidPeriod
	}
	return Result{Status: StatusRouted, Intent: in.Intent, Period: period}, nil
}

func monthKey(year int, month int) string {
	return strconv.Itoa(year) + "-" + pad2(month)
}

func pad2(n int) string {
	if n < 10 {
		return "0" + strconv.Itoa(n)
	}
	return strconv.Itoa(n)
}
