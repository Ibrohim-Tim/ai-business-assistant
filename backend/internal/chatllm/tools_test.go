package chatllm

import (
	"errors"
	"testing"
	"time"
)

var rc = ResolveContext{Ref: time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC), Text: "как прошёл август?"}

func TestШестнадцатьИнструментов(t *testing.T) {
	names := ToolNames()
	if len(names) != 16 {
		t.Fatalf("инструментов %d, ждали 16", len(names))
	}
	seen := map[string]bool{}
	for _, tl := range Tools() {
		if seen[tl.Name] || tl.Description == "" {
			t.Errorf("инструмент %q: дубль или нет описания", tl.Name)
		}
		seen[tl.Name] = true
	}
	for _, banned := range []string{"forecast"} {
		if seen[banned] {
			t.Errorf("инструмент %q в этой версии не входит", banned)
		}
	}
}

// Каждый инструмент каталога принимается проверкой с типичными аргументами (проверка и каталог не расходятся).
func TestКаждыйИнструментКаталогаРазбирается(t *testing.T) {
	typical := map[string]Args{
		ToolBalance: {}, ToolForecast: {Horizon: 60, Scenario: "expected"}, ToolDeadlines: {}, ToolRunway: {}, ToolOverview: {},
		ToolBalanceSeries: {Months: 6}, ToolCashflow: {Months: 12}, ToolExpenses: {PeriodArg: PeriodArg{Period: "last_month"}},
		ToolIncome: {}, ToolProfit: {}, ToolReceivables: {Focus: "overdue"}, ToolPayables: {Focus: "due_week"},
		ToolCompare:     {Metric: "expenses", A: &PeriodArg{Period: "this_month"}, B: &PeriodArg{Period: "last_month"}},
		ToolChart:       {Metric: "cashflow"},
		ToolWithdrawals: {PeriodArg: PeriodArg{Period: "last_month"}},
		ToolMessages:    {},
	}
	for _, name := range ToolNames() {
		args, ok := typical[name]
		if !ok {
			t.Fatalf("нет типичных аргументов для %s", name)
		}
		if _, err := Resolve(Call{Tool: name, Args: args}, rc); err != nil {
			t.Errorf("%s: %v", name, err)
		}
	}
	if _, err := Resolve(Call{Tool: "get_clients"}, rc); !errors.Is(err, ErrUnknownTool) {
		t.Errorf("неизвестный инструмент: %v", err)
	}
	if _, err := Resolve(Call{Tool: ""}, rc); !errors.Is(err, ErrUnknownTool) {
		t.Errorf("пустое имя: %v", err)
	}
}

func TestПериодыАргументов(t *testing.T) {
	ctx := func(text string) ResolveContext { return ResolveContext{Ref: rc.Ref, Text: text} }
	cases := []struct {
		name string
		p    PeriodArg
		text string
		want string
		err  error
	}{
		{"пусто", PeriodArg{}, "", "this_month", nil},
		{"этот месяц", PeriodArg{Period: "this_month"}, "", "this_month", nil},
		{"прошлый месяц", PeriodArg{Period: "last_month"}, "", "last_month", nil},
		{"месяц ссылкой на текущий", PeriodArg{Month: 9}, "", "this_month", nil},
		{"август как прошлый", PeriodArg{Month: 8}, "", "last_month", nil},
		{"июль прошлого года не нужен: июль этого года", PeriodArg{Month: 7}, "", "2026-07", nil},
		{"октябрь это прошлый год", PeriodArg{Month: 10}, "", "2025-10", nil},
		{"декабрь прошлый год", PeriodArg{Month: 12}, "", "2025-12", nil},
		{"год назван в вопросе", PeriodArg{Month: 3, Year: 2025}, "выручка за март 2025", "2025-03", nil},
		{"год не назван: отбрасывается", PeriodArg{Month: 3, Year: 2023}, "выручка за март", "2026-03", nil},
		{"год назван, месяц текущий", PeriodArg{Month: 9, Year: 2026}, "сентябрь 2026", "this_month", nil},
		{"месяц будущий этого года по названному году", PeriodArg{Month: 11, Year: 2026}, "ноябрь 2026", "", ErrFuturePeriod},
		{"будущий год", PeriodArg{Month: 1, Year: 2027}, "январь 2027", "", ErrFuturePeriod},
		{"месяц 13", PeriodArg{Month: 13}, "", "", ErrBadArgs},
		{"месяц 0 с годом", PeriodArg{Year: 2026}, "2026", "", ErrBadArgs},
		{"период и месяц вместе", PeriodArg{Period: "this_month", Month: 8}, "", "", ErrBadArgs},
		{"период и год", PeriodArg{Period: "last_month", Year: 2026}, "2026", "", ErrBadArgs},
		{"чужой период", PeriodArg{Period: "next_month"}, "", "", ErrBadArgs},
		{"ключ вместо слов", PeriodArg{Period: "2026-08"}, "", "", ErrBadArgs},
		{"год вне диапазона", PeriodArg{Month: 5, Year: 1999}, "1999", "", ErrBadArgs},
	}
	for _, c := range cases {
		got, err := ResolvePeriod(c.p, ctx(c.text))
		if !errors.Is(err, c.err) || got != c.want {
			t.Errorf("%s: %q, %v; ждали %q, %v", c.name, got, err, c.want, c.err)
		}
	}
}

func TestСмещениеГодаНаГраницеГода(t *testing.T) {
	jan := ResolveContext{Ref: time.Date(2026, time.January, 15, 0, 0, 0, 0, time.UTC)}
	for month, want := range map[int]string{1: "this_month", 12: "last_month", 11: "2025-11", 2: "2025-02"} {
		if got, err := ResolvePeriod(PeriodArg{Month: month}, jan); err != nil || got != want {
			t.Errorf("месяц %d в январе: %q, %v; ждали %q", month, got, err, want)
		}
	}
}

func TestАргументыИнструментов(t *testing.T) {
	bad := []struct {
		name string
		c    Call
	}{
		{"лишний аргумент у баланса", Call{Tool: ToolBalance, Args: Args{Months: 3}}},
		{"период у сроков", Call{Tool: ToolDeadlines, Args: Args{PeriodArg: PeriodArg{Period: "this_month"}}}},
		{"месяцев 0 допустимо, 25 нет", Call{Tool: ToolCashflow, Args: Args{Months: 25}}},
		{"месяцев отрицательно", Call{Tool: ToolBalanceSeries, Args: Args{Months: -1}}},
		{"статья длиннее предела", Call{Tool: ToolExpenses, Args: Args{Category: string(make([]byte, 200))}}},
		{"top у расходов", Call{Tool: ToolExpenses, Args: Args{Top: 3}}},
		{"focus дебиторки", Call{Tool: ToolReceivables, Args: Args{Focus: "due_week"}}},
		{"focus кредиторки", Call{Tool: ToolPayables, Args: Args{Focus: "weird"}}},
		{"период у дебиторки", Call{Tool: ToolReceivables, Args: Args{PeriodArg: PeriodArg{Period: "this_month"}}}},
		{"сравнение без a", Call{Tool: ToolCompare, Args: Args{Metric: "expenses", B: &PeriodArg{Period: "last_month"}}}},
		{"сравнение без b", Call{Tool: ToolCompare, Args: Args{Metric: "expenses", A: &PeriodArg{Period: "last_month"}}}},
		{"сравнение метрики баланса", Call{Tool: ToolCompare, Args: Args{Metric: "balance", A: &PeriodArg{Period: "this_month"}, B: &PeriodArg{Period: "last_month"}}}},
		{"сравнение одного периода с собой", Call{Tool: ToolCompare, Args: Args{Metric: "profit", A: &PeriodArg{Period: "last_month"}, B: &PeriodArg{Month: 8}}}},
		{"график без метрики", Call{Tool: ToolChart, Args: Args{}}},
		{"график неизвестной метрики", Call{Tool: ToolChart, Args: Args{Metric: "pie"}}},
		{"корзина вне списка", Call{Tool: ToolChart, Args: Args{Metric: "receivables_debtors", Bucket: "all"}}},
		{"корзина без метрики должников", Call{Tool: ToolChart, Args: Args{Metric: "balance", Bucket: "overdue_1_30"}}},
		{"top у баланса", Call{Tool: ToolChart, Args: Args{Metric: "balance", Top: 3}}},
		{"top больше 10", Call{Tool: ToolChart, Args: Args{Metric: "expenses_by_category", Top: 11}}},
		{"график платежей с периодом", Call{Tool: ToolChart, Args: Args{Metric: "payments_30d", PeriodArg: PeriodArg{Period: "this_month"}}}},
	}
	for _, b := range bad {
		if _, err := Resolve(b.c, rc); err == nil {
			t.Errorf("%s: вызов принят", b.name)
		}
	}
	// будущий месяц при названном годе: ошибка периода, а не отчёт за несуществующий месяц
	future := ResolveContext{Ref: rc.Ref, Text: "ноябрь 2026"}
	if _, err := Resolve(Call{Tool: ToolCompare, Args: Args{Metric: "profit", A: &PeriodArg{Period: "last_month"}, B: &PeriodArg{Month: 11, Year: 2026}}}, future); !errors.Is(err, ErrFuturePeriod) {
		t.Errorf("сравнение с будущим: %v", err)
	}
	// значения по умолчанию и приведение
	r, err := Resolve(Call{Tool: ToolCashflow, Args: Args{}}, rc)
	if err != nil || r.Months != 6 || r.Period != "this_month" {
		t.Errorf("значения по умолчанию: %+v %v", r, err)
	}
	r, err = Resolve(Call{Tool: ToolChart, Args: Args{Metric: "expenses_by_category", PeriodArg: PeriodArg{Month: 8}}}, rc)
	if err != nil || r.Top != 6 || r.Period != "last_month" || r.Metric != "expenses_by_category" {
		t.Errorf("график расходов: %+v %v", r, err)
	}
	r, err = Resolve(Call{Tool: ToolCompare, Args: Args{Metric: "income", A: &PeriodArg{Month: 9}, B: &PeriodArg{Month: 8}}}, rc)
	if err != nil || r.PeriodA != "this_month" || r.PeriodB != "last_month" {
		t.Errorf("сравнение: %+v %v", r, err)
	}
	r, err = Resolve(Call{Tool: ToolExpenses, Args: Args{Category: "  Аренда "}}, rc)
	if err != nil || r.Category != "Аренда" {
		t.Errorf("статья: %+v %v", r, err)
	}
	if _, err := Resolve(Call{Tool: ToolChart, Args: Args{Metric: "receivables_debtors", Bucket: "overdue_1_30"}}, rc); err != nil {
		t.Errorf("должники корзины: %v", err)
	}
	if MaxCalls != 4 {
		t.Errorf("не больше четырёх вызовов за вопрос, а в коде %d", MaxCalls)
	}
}
