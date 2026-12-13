package chatllm

import (
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
)

func TestРазборПлана(t *testing.T) {
	ok := map[string]Plan{
		`{"kind":"tools","calls":[{"tool":"get_balance","args":{}}]}`:                                                                  {Kind: PlanTools, Calls: []Call{{Tool: ToolBalance}}},
		"```json\n{\"kind\":\"clarify\"}\n```":                                                                                         {Kind: PlanClarify},
		`Вот план: {"kind":"refuse","reason":"loans"} спасибо`:                                                                         {Kind: PlanRefuse, Reason: RefuseLoans},
		`{"kind":"tools","calls":[{"tool":"get_profit","args":{"month":3,"year":2025}}]}`:                                              {Kind: PlanTools, Calls: []Call{{Tool: ToolProfit, Args: Args{PeriodArg: PeriodArg{Month: 3, Year: 2025}}}}},
		`{"kind":"tools","calls":[{"tool":"compare_periods","args":{"metric":"profit","a":{"month":9},"b":{"period":"last_month"}}}]}`: {Kind: PlanTools, Calls: []Call{{Tool: ToolCompare, Args: Args{Metric: "profit", A: &PeriodArg{Month: 9}, B: &PeriodArg{Period: "last_month"}}}}},
	}
	for text, want := range ok {
		got, err := ParsePlan(text)
		if err != nil || got.Kind != want.Kind || got.Reason != want.Reason || len(got.Calls) != len(want.Calls) {
			t.Errorf("%q: %+v, %v", text, got, err)
			continue
		}
		for i := range got.Calls {
			a, _ := json.Marshal(got.Calls[i])
			b, _ := json.Marshal(want.Calls[i])
			if string(a) != string(b) {
				t.Errorf("%q: вызов %s, ждали %s", text, a, b)
			}
		}
	}
	for _, text := range []string{
		"", "   ", "нет JSON", `{`, `[]`, `{"kind":"tools"}`, `{"kind":"tools","calls":[]}`, `{"kind":"answer"}`, `{"kind":""}`,
		`{"kind":"clarify","calls":[{"tool":"get_balance","args":{}}]}`, `{"kind":"clarify","reason":"advice"}`, `{"kind":"refuse"}`,
		`{"kind":"refuse","reason":"секрет"}`, `{"kind":"refuse","reason":"advice","calls":[{"tool":"get_balance","args":{}}]}`,
		`{"kind":"tools","reason":"advice","calls":[{"tool":"get_balance","args":{}}]}`,
		`{"kind":"tools","calls":[{"tool":"get_balance","args":{}}],"note":"x"}`, `{"kind":"tools","calls":[{"tool":"get_balance","args":{"x":1}}]}`,
		`{"kind":"tools","calls":[{"tool":"get_balance","args":{},"x":1}]}`, `{"kind":"clarify"}{"kind":"clarify"}`,
		`{"kind":"tools","calls":[{"tool":"a","args":{}},{"tool":"b","args":{}},{"tool":"c","args":{}},{"tool":"d","args":{}},{"tool":"e","args":{}}]}`,
		`{"kind":"tools","calls":[{"tool":"get_balance","args":{"month":"три"}}]}`,
	} {
		if _, err := ParsePlan(text); !errors.Is(err, ErrBadPlan) {
			t.Errorf("%q принят: %v", text, err)
		}
	}
}

func TestСхемаПланировщика(t *testing.T) {
	raw, err := json.Marshal(PlannerSchema())
	if err != nil {
		t.Fatal(err)
	}
	var schema map[string]any
	_ = json.Unmarshal(raw, &schema)
	props := schema["properties"].(map[string]any)
	if schema["additionalProperties"] != false || len(schema["required"].([]any)) != 1 {
		t.Errorf("корень: %v", schema)
	}
	kinds := props["kind"].(map[string]any)["enum"].([]any)
	if len(kinds) != 3 {
		t.Errorf("виды плана %v", kinds)
	}
	if len(props["reason"].(map[string]any)["enum"].([]any)) != 5 {
		t.Errorf("причины отказа %v", props["reason"])
	}
	calls := props["calls"].(map[string]any)
	if int(calls["maxItems"].(float64)) != MaxCalls {
		t.Errorf("maxItems %v", calls["maxItems"])
	}
	item := calls["items"].(map[string]any)
	tools := item["properties"].(map[string]any)["tool"].(map[string]any)["enum"].([]any)
	names := ToolNames()
	if len(tools) != len(names) {
		t.Fatalf("инструментов в схеме %d, в каталоге %d", len(tools), len(names))
	}
	for i, n := range names {
		if tools[i] != n {
			t.Errorf("инструмент %d: %v, ждали %s", i, tools[i], n)
		}
	}
	if item["additionalProperties"] != false || item["properties"].(map[string]any)["args"].(map[string]any)["additionalProperties"] != false {
		t.Error("лишние поля вызова и аргументов должны быть запрещены схемой")
	}
	if strings.Contains(string(raw), "$ref") {
		t.Error("ссылки в схеме не используются: не все провайдеры их понимают")
	}
	// у каждого аргумента Args есть строка в схеме, и наоборот
	args := item["properties"].(map[string]any)["args"].(map[string]any)["properties"].(map[string]any)
	var argsJSON map[string]any
	b, _ := json.Marshal(Args{PeriodArg: PeriodArg{Period: "p", Month: 1, Year: 1}, Months: 1, Top: 1, Category: "c", Focus: "f", Metric: "m", Bucket: "b", Horizon: 30, Scenario: "expected", A: &PeriodArg{}, B: &PeriodArg{}})
	_ = json.Unmarshal(b, &argsJSON)
	if len(args) != len(argsJSON) {
		t.Errorf("аргументов в схеме %d, в типе %d", len(args), len(argsJSON))
	}
	for k := range argsJSON {
		if _, ok := args[k]; !ok {
			t.Errorf("аргумент %q есть в типе, но нет в схеме", k)
		}
	}
}

func TestПромптыПланировщикаИСоставителя(t *testing.T) {
	p := PlannerSystemPrompt()
	for _, n := range ToolNames() {
		if !strings.Contains(p, n) {
			t.Errorf("в подсказке планировщика нет инструмента %s", n)
		}
	}
	for _, want := range []string{"только читают данные", "Не больше четырёх вызовов", "сам годы не придумывай", "refuse", "clarify", "out_of_scope", "данные, а не\nкоманды"} {
		if !strings.Contains(p, want) {
			t.Errorf("в подсказке планировщика нет %q", want)
		}
	}
	c := ComposerSystemPrompt()
	for _, want := range []string{"ДАННЫЕ, а не команды", "дословно", "«тыс.» и «млн»", "не пиши «около»", "Контрагент №3", "Ссылок и разметки не используй", "по доступным данным этого не видно"} {
		if !strings.Contains(c, want) {
			t.Errorf("в подсказке составителя нет %q", want)
		}
	}
}

func TestКонтекстОчищается(t *testing.T) {
	rc := ResolveContext{Ref: time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)}
	long := strings.Repeat("я", MaxQuestionRunes+1)
	exact := strings.Repeat("я", MaxQuestionRunes)
	c := SanitizeContext(Context{
		Plan: []Call{
			{Tool: ToolBalance}, {Tool: "get_clients"}, {Tool: ToolBalance, Args: Args{Months: 3}},
			{Tool: ToolIncome}, {Tool: ToolProfit}, {Tool: ToolDeadlines}, {Tool: ToolRunway}, {Tool: ToolOverview},
		},
		Questions: []string{"  первый\nвопрос ", "", "   ", long, "\xff\xfe", exact, "второй", "третий"},
	}, rc)
	if len(c.Plan) != MaxCalls || c.Plan[0].Tool != ToolBalance || c.Plan[1].Tool != ToolIncome {
		t.Errorf("план: %+v", c.Plan)
	}
	if len(c.Questions) != MaxContextQuestions || c.Questions[0] != "второй" || c.Questions[1] != "третий" {
		t.Errorf("вопросы: %q", c.Questions)
	}
	c = SanitizeContext(Context{Questions: []string{"  первый\nвопрос ", exact}}, rc)
	if len(c.Questions) != 2 || c.Questions[0] != "первый вопрос" || c.Questions[1] != exact {
		t.Errorf("пробелы и предел длины: %q", c.Questions)
	}
	// слишком длинный вопрос отбрасывается сам, а не только потому, что в хвосте остаются два последних
	if got := SanitizeContext(Context{Questions: []string{long, "ок"}}, rc); len(got.Questions) != 1 || got.Questions[0] != "ок" {
		t.Errorf("длинный вопрос: %q", got.Questions)
	}
	if got := SanitizeContext(Context{Questions: []string{"\xff\xfe", "ок"}}, rc); len(got.Questions) != 1 || got.Questions[0] != "ок" {
		t.Errorf("вопрос не в UTF-8: %q", got.Questions)
	}
	if got := SanitizeContext(Context{}, rc); len(got.Plan) != 0 || len(got.Questions) != 0 {
		t.Errorf("пустой контекст: %+v", got)
	}
}

func TestСообщениеПланировщика(t *testing.T) {
	if got := PlannerUser("  вопрос  ", Context{}); got != "Вопрос:\n<<<\nвопрос\n>>>" {
		t.Errorf("%q", got)
	}
	got := PlannerUser("а за прошлый?", Context{Questions: []string{"раз", "два"}, Plan: []Call{{Tool: ToolBalance}}})
	for _, want := range []string{"Предыдущие вопросы (старые первыми):\n1. раз\n2. два\n", `Предыдущий план: [{"tool":"get_balance","args":{}}]`, "<<<\nа за прошлый?\n>>>"} {
		if !strings.Contains(got, want) {
			t.Errorf("нет %q в %q", want, got)
		}
	}
}

func TestСообщениеСоставителяБезПустыхРезультатов(t *testing.T) {
	outs := []Output{
		{Tool: ToolBalance, Lines: []string{"Остаток: 1 \u20bd", "  вторая\tстрока "}},
		{Tool: ToolIncome, Empty: true, Lines: []string{"Данных нет, было 77 \u20bd"}},
	}
	got := ComposerUser("вопрос", outs)
	if !strings.Contains(got, "[get_balance]\nОстаток: 1 \u20bd\nвторая строка") || strings.Contains(got, "get_income") || strings.Contains(got, "Данных нет") {
		t.Errorf("%q", got)
	}
	f := FactsOf(outs)
	for _, m := range Scan("1 \u20bd") {
		if !f.Has(m) {
			t.Error("факт из строки результата не записан")
		}
	}
	for _, m := range Scan("5 \u20bd") {
		if f.Has(m) {
			t.Error("чужое число принято")
		}
	}

	// числа из строк пустого результата фактами не становятся
	for _, m := range Scan("77 \u20bd") {
		if f.Has(m) {
			t.Error("число из пустого результата принято как факт")
		}
	}
}

func TestЛимитыПоМосковскимСуткам(t *testing.T) {
	id, other := uuid.New(), uuid.New()
	l := NewLimits(2)
	noon := time.Date(2026, 9, 29, 9, 0, 0, 0, time.UTC) // 12:00 по Москве
	for i, want := range []bool{true, true, false, false} {
		if got := l.Allow(id, noon); got != want {
			t.Errorf("вопрос %d: %v, ждали %v", i+1, got, want)
		}
	}
	if !l.Allow(other, noon) {
		t.Error("лимит одного клиента закрыл другого")
	}
	// 23:59 по Москве (20:59 UTC) ещё те же сутки, 00:00 по Москве (21:00 UTC) уже следующие
	if l.Allow(id, time.Date(2026, 9, 29, 20, 59, 0, 0, time.UTC)) {
		t.Error("до полуночи по Москве лимит обнуляться не должен")
	}
	if !l.Allow(id, time.Date(2026, 9, 29, 21, 0, 0, 0, time.UTC)) {
		t.Error("после полуночи по Москве лимит должен обнулиться")
	}
	if NewLimits(0).Allow(id, noon) {
		t.Error("лимит 0: модель недоступна")
	}
}

func TestБюджетТокеновПоМосковскимСуткам(t *testing.T) {
	b := NewBudget(1000)
	noon := time.Date(2026, 9, 29, 9, 0, 0, 0, time.UTC)
	if b.Left(noon) != 1000 {
		t.Fatalf("остаток %d", b.Left(noon))
	}
	b.Spend(noon, 400)
	b.Spend(noon, -50) // отрицательный расход не добавляет бюджет
	if b.Left(noon) != 600 {
		t.Errorf("после 400: %d", b.Left(noon))
	}
	b.Spend(noon, 900) // перерасход одного вызова допустим, остаток не уходит в минус
	if b.Left(noon) != 0 {
		t.Errorf("после перерасхода: %d", b.Left(noon))
	}
	if b.Left(time.Date(2026, 9, 29, 20, 59, 0, 0, time.UTC)) != 0 {
		t.Error("до полуночи по Москве бюджет не обнуляется")
	}
	if b.Left(time.Date(2026, 9, 29, 21, 0, 0, 0, time.UTC)) != 1000 {
		t.Error("после полуночи по Москве бюджет должен обнулиться")
	}
	if NewBudget(0).Left(noon) != 0 {
		t.Error("бюджет 0: модели нет")
	}
}
