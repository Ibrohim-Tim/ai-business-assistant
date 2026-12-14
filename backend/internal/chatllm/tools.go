package chatllm

import (
	"errors"
	"strconv"
	"strings"
	"time"

	"assistant-backend/internal/reports"
)

// Каталог инструментов: 14 штук, все только читают данные клиента из существующих отчётов. Клиент берётся из токена вызывающего,
// ни одного аргумента с именем клиента, контрагента или идентификатором нет.

// Имена инструментов.
const (
	ToolBalance       = "get_balance"
	ToolBalanceSeries = "get_balance_series"
	ToolCashflow      = "get_cashflow"
	ToolExpenses      = "get_expenses"
	ToolIncome        = "get_income"
	ToolProfit        = "get_profit"
	ToolReceivables   = "get_receivables"
	ToolPayables      = "get_payables"
	ToolDeadlines     = "get_deadlines"
	ToolRunway        = "get_runway"
	ToolForecast      = "get_forecast"
	ToolOverview      = "get_overview"
	ToolCompare       = "compare_periods"
	ToolChart         = "show_chart"
	ToolWithdrawals   = "get_withdrawals"
	ToolMessages      = "get_messages"
)

// Tool — описание инструмента для планировщика.
type Tool struct {
	Name        string
	Description string
}

var catalogTools = []Tool{
	{ToolBalance, "сколько денег на счетах сейчас и как остаток изменился за 30 дней"},
	{ToolBalanceSeries, "остаток на счетах по месяцам (аргументы: period или month, months 1-24)"},
	{ToolCashflow, "доходы, расходы и прибыль по месяцам (аргументы: period или month, months 1-24)"},
	{ToolExpenses, "расходы за месяц по статьям и сравнение с прошлым периодом (аргументы: period или month; category: название статьи из данных, чтобы узнать расходы по одной статье)"},
	{ToolIncome, "выручка (поступления) за месяц (аргументы: period или month)"},
	{ToolProfit, "доходы, расходы, прибыль за месяц и сравнение с прошлым периодом (аргументы: period или month)"},
	{ToolReceivables, "кто и сколько должен компании, просрочка клиентов (аргумент focus: all или overdue)"},
	{ToolPayables, "что и кому должна компания, просроченные платежи, платежи на ближайшую неделю (аргумент focus: all, overdue или due_week)"},
	{ToolDeadlines, "ближайшие сроки налогов, отчётности и платежей"},
	{ToolForecast, "прогноз остатка на счетах (horizon: 30, 60 или 90 дней; scenario: conservative, expected или optimistic, без аргумента весь диапазон)"},
	{ToolRunway, "на сколько дней хватит денег при нынешних расходах и есть ли кассовый разрыв по известным платежам"},
	{ToolOverview, "общая картина: что важно сейчас (карточка «Обзора»)"},
	{ToolCompare, "сравнить два месяца по расходам, выручке или прибыли (metric: expenses, income, profit; a и b: периоды)"},
	{ToolWithdrawals, "изъято из кассы за месяц: деньги, которые поступили в кассу и не дошли до остатка на счетах, это не расход (аргументы: period или month)"},
	{ToolMessages, "что требует внимания: замечания по учёту из реестра сообщений (кассовый разрыв, расходы без категории), без аргументов"},
	{ToolChart, "показать график (metric: balance, cashflow, expenses_by_category, receivables_aging, payments_30d, receivables_debtors; параметры как у метрики)"},
}

// Tools возвращает каталог инструментов (копия).
func Tools() []Tool { return append([]Tool(nil), catalogTools...) }

// ToolNames — имена инструментов в порядке каталога.
func ToolNames() []string {
	out := make([]string, len(catalogTools))
	for i, t := range catalogTools {
		out[i] = t.Name
	}
	return out
}

// Ошибки разбора вызова.
var (
	ErrUnknownTool  = errors.New("chatllm: неизвестный инструмент")
	ErrBadArgs      = errors.New("chatllm: аргументы не подходят инструменту")
	ErrFuturePeriod = errors.New("chatllm: период в будущем")
)

// MaxCalls — сколько инструментов за один вопрос.
const MaxCalls = 4

// Resolved — вызов после проверки: все аргументы приведены к ключам отчётов.
type Resolved struct {
	Horizon  int
	Scenario string
	Tool     string
	Period   string // this_month, last_month или YYYY-MM
	Months   int
	Top      int
	Category string
	Focus    string
	Metric   string
	Bucket   string
	PeriodA  string
	PeriodB  string
}

// ResolveContext — всё, от чего зависит приведение аргументов: опорная дата (as_of клиента или сегодня) и текст вопроса и контекста
// (год принимается только если его цифры названы в нём).
type ResolveContext struct {
	Ref  time.Time
	Text string
}

// argField — какие аргументы заданы у вызова (имена как в JSON).
func argFields(a Args) map[string]bool {
	set := map[string]bool{}
	for name, on := range map[string]bool{
		"horizon": a.Horizon != 0, "scenario": a.Scenario != "", "period": a.Period != "", "month": a.Month != 0, "year": a.Year != 0, "months": a.Months != 0, "top": a.Top != 0,
		"category": a.Category != "", "focus": a.Focus != "", "metric": a.Metric != "", "bucket": a.Bucket != "", "a": a.A != nil, "b": a.B != nil,
	} {
		if on {
			set[name] = true
		}
	}
	return set
}

func onlyArgs(a Args, allowed ...string) error {
	ok := map[string]bool{}
	for _, n := range allowed {
		ok[n] = true
	}
	for n := range argFields(a) {
		if !ok[n] {
			return ErrBadArgs
		}
	}
	return nil
}

// ResolvePeriod приводит период аргумента к ключу отчёта. Пусто — this_month. `period` допускает this_month и last_month и не
// сочетается с month и year. Месяц без года это ближайший прошедший такой месяц (текущий — this_month). Год принимается, только
// если его четыре цифры есть в тексте; иначе он отбрасывается. Месяц позже текущего это ErrFuturePeriod.
func ResolvePeriod(p PeriodArg, rc ResolveContext) (string, error) {
	switch {
	case p.Period != "":
		if p.Month != 0 || p.Year != 0 || (p.Period != "this_month" && p.Period != "last_month") {
			return "", ErrBadArgs
		}
		return p.Period, nil
	case p.Month == 0:
		if p.Year != 0 {
			return "", ErrBadArgs
		}
		return "this_month", nil
	}
	if p.Month < 1 || p.Month > 12 {
		return "", ErrBadArgs
	}
	ref := time.Date(rc.Ref.Year(), rc.Ref.Month(), 1, 0, 0, 0, 0, time.UTC)
	year := ref.Year()
	if p.Month > int(ref.Month()) {
		year--
	}
	if p.Year != 0 {
		if p.Year < 2000 || p.Year > 2099 {
			return "", ErrBadArgs
		}
		if strings.Contains(rc.Text, strconv.Itoa(p.Year)) {
			year = p.Year
		}
	}
	target := time.Date(year, time.Month(p.Month), 1, 0, 0, 0, 0, time.UTC)
	switch {
	case target.After(ref):
		return "", ErrFuturePeriod
	case target.Equal(ref):
		return "this_month", nil
	case target.Equal(ref.AddDate(0, -1, 0)):
		return "last_month", nil
	}
	return target.Format("2006-01"), nil
}

var chartMetrics = map[string]bool{
	reports.ChartBalance: true, reports.ChartCashflow: true, reports.ChartExpensesByCategory: true,
	reports.ChartReceivablesAging: true, reports.ChartPayments30d: true, reports.ChartReceivablesDebtors: true,
}

// Resolve проверяет вызов по схеме инструмента и приводит аргументы к ключам отчётов. Любое отклонение (неизвестный инструмент,
// лишний аргумент, значение вне допустимых) это ошибка, и вызов не исполняется.
func Resolve(c Call, rc ResolveContext) (Resolved, error) {
	a := c.Args
	r := Resolved{Tool: c.Tool}
	var err error
	period := func() error { r.Period, err = ResolvePeriod(a.PeriodArg, rc); return err }
	switch c.Tool {
	case ToolForecast:
		if err := onlyArgs(a, "horizon", "scenario"); err != nil {
			return r, err
		}
		r.Horizon, r.Scenario = a.Horizon, a.Scenario
		if r.Horizon == 0 {
			r.Horizon = 30
		}
		if r.Horizon != 30 && r.Horizon != 60 && r.Horizon != 90 {
			return r, ErrBadArgs
		}
		switch r.Scenario {
		case "", "conservative", "expected", "optimistic":
			return r, nil
		default:
			return r, ErrBadArgs
		}
	case ToolBalance, ToolDeadlines, ToolRunway, ToolOverview, ToolMessages:
		return r, onlyArgs(a)
	case ToolBalanceSeries, ToolCashflow:
		if err := onlyArgs(a, "period", "month", "year", "months"); err != nil {
			return r, err
		}
		r.Months = a.Months
		if r.Months == 0 {
			r.Months = reports.ChartDefaultMonths
		}
		if r.Months < 1 || r.Months > 24 {
			return r, ErrBadArgs
		}
		return r, period()
	case ToolExpenses:
		if err := onlyArgs(a, "period", "month", "year", "category"); err != nil {
			return r, err
		}
		if len([]rune(a.Category)) > 60 {
			return r, ErrBadArgs
		}
		r.Category = strings.TrimSpace(a.Category)
		return r, period()
	case ToolIncome, ToolProfit, ToolWithdrawals:
		if err := onlyArgs(a, "period", "month", "year"); err != nil {
			return r, err
		}
		return r, period()
	case ToolReceivables:
		if err := onlyArgs(a, "focus"); err != nil {
			return r, err
		}
		if a.Focus != "" && a.Focus != "all" && a.Focus != "overdue" {
			return r, ErrBadArgs
		}
		r.Focus = a.Focus
		return r, nil
	case ToolPayables:
		if err := onlyArgs(a, "focus"); err != nil {
			return r, err
		}
		if a.Focus != "" && a.Focus != "all" && a.Focus != "overdue" && a.Focus != "due_week" {
			return r, ErrBadArgs
		}
		r.Focus = a.Focus
		return r, nil
	case ToolCompare:
		if err := onlyArgs(a, "metric", "a", "b"); err != nil {
			return r, err
		}
		if a.Metric != "expenses" && a.Metric != "income" && a.Metric != "profit" || a.A == nil || a.B == nil {
			return r, ErrBadArgs
		}
		r.Metric = a.Metric
		if r.PeriodA, err = ResolvePeriod(*a.A, rc); err != nil {
			return r, err
		}
		if r.PeriodB, err = ResolvePeriod(*a.B, rc); err != nil {
			return r, err
		}
		if r.PeriodA == r.PeriodB {
			return r, ErrBadArgs
		}
		return r, nil
	case ToolChart:
		if !chartMetrics[a.Metric] {
			return r, ErrBadArgs
		}
		r.Metric = a.Metric
		switch a.Metric {
		case reports.ChartBalance, reports.ChartCashflow:
			if err := onlyArgs(a, "metric", "period", "month", "year", "months"); err != nil {
				return r, err
			}
			r.Months = a.Months
			if r.Months == 0 {
				r.Months = reports.ChartDefaultMonths
			}
			if r.Months < 1 || r.Months > 24 {
				return r, ErrBadArgs
			}
			return r, period()
		case reports.ChartExpensesByCategory:
			if err := onlyArgs(a, "metric", "period", "month", "year", "top"); err != nil {
				return r, err
			}
			r.Top = a.Top
			if r.Top == 0 {
				r.Top = reports.ChartDefaultTop
			}
			if r.Top < 1 || r.Top > 10 {
				return r, ErrBadArgs
			}
			return r, period()
		case reports.ChartReceivablesDebtors:
			if err := onlyArgs(a, "metric", "bucket"); err != nil {
				return r, err
			}
			if !reports.ValidAgingBucket(a.Bucket) {
				return r, ErrBadArgs
			}
			r.Bucket = a.Bucket
			return r, nil
		default:
			return r, onlyArgs(a, "metric")
		}
	}
	return r, ErrUnknownTool
}
