package main

// Режим --tools-probe (решение владельца 2026-12-03): поддерживает ли OpenAI-совместимый API Yandex нативный вызов функций
// (`tools`, `tool_calls`, `tool_choice`, результат инструмента) на моделях GLM 5.4, DeepSeek V4.1 Flash и Qwen3.6 35B. Основной
// вариант чата от результата не зависит (планировщик и составитель на response_format). Данных клиента в запросах нет: два
// выдуманных инструмента (остаток, расходы), выдуманные вопросы и выдуманный результат инструмента. Платных вызовов шесть на
// модель, ровно столько, сколько напечатано в плане; потолок maxToolsProbeCalls. Ключ и каталог только из .env, любой текст
// ответа сервера печатается только через Redact.

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"assistant-backend/internal/config"
	"assistant-backend/internal/llm"
)

const maxToolsProbeCalls = 24

// say и sayln пишут в вывод пробы; ошибка записи в консоль или файл результата прогон не останавливает.
func say(w io.Writer, format string, a ...any) { _, _ = fmt.Fprintf(w, format, a...) }
func sayln(w io.Writer, a ...any)              { _, _ = fmt.Fprintln(w, a...) }

var toolsProbeModels = []string{"glm-5.4", "deepseek-v4.1-flash", "qwen3.6-35b-a3b"}

func init() {
	// цены в долларах за 1000 токенов без НДС (https://aistudio.yandex.ru/docs/en/ai-studio/pricing), синхронный режим
	usdPer1K["glm-5.4"] = [2]float64{0.004918032, 0.009836064}
	usdPer1K["deepseek-v4.1-flash"] = [2]float64{0.002459016, 0.00409836}
	usdPer1K["qwen3.6-35b-a3b"] = [2]float64{0.001639344, 0.002459016}
}

// Выдуманные инструменты пробы.
func probeTools() []any {
	return []any{
		map[string]any{"type": "function", "function": map[string]any{
			"name": "get_balance", "description": "Остаток денег на счетах компании.",
			"parameters": map[string]any{"type": "object", "properties": map[string]any{}, "additionalProperties": false},
		}},
		map[string]any{"type": "function", "function": map[string]any{
			"name": "get_expenses", "description": "Расходы компании за месяц по статьям.",
			"parameters": map[string]any{
				"type": "object",
				"properties": map[string]any{
					"period": map[string]any{"type": "string", "enum": []string{"this_month", "last_month"}},
					"top":    map[string]any{"type": "integer", "minimum": 1, "maximum": 10},
				},
				"required":             []string{"period"},
				"additionalProperties": false,
			},
		}},
	}
}

const (
	toolsProbeSystem = "Ты помощник по учёту. Для данных используй инструменты. Если вопрос не требует данных, ответь сам."
	toolsProbeResult = `{"total":"1 000 000 ₽","top":[{"name":"Аренда","amount":"300 000 ₽"}]}`
)

type toolsStep struct {
	label    string
	user     string
	choice   any // "auto", "required" или nil (не передавать)
	withTool bool
	loop     bool // цикл с результатом инструмента: ответ на сообщение role=tool
}

var toolsSteps = []toolsStep{
	{"1 вызов функции без аргументов", "Сколько денег на счёте?", "auto", true, false},
	{"2 вызов функции с аргументами", "Сколько мы потратили в прошлом месяце? Покажи пять главных статей.", "auto", true, false},
	{"3 два инструмента в одном ответе", "Покажи остаток денег и расходы за этот месяц.", "auto", true, false},
	{"4 tool_choice=required", "Сколько мы потратили в прошлом месяце? Покажи пять главных статей.", "required", true, false},
	{"5 цикл с результатом инструмента", "Сколько мы потратили в прошлом месяце? Покажи пять главных статей.", "auto", true, true},
	{"6 вопрос без данных, инструменты предложены", "Привет! Что ты умеешь?", "auto", true, false},
}

type toolCallOut struct {
	Name      string
	ArgsKind  string // string, object или invalid
	ArgsValid bool   // аргументы разобраны и подходят под схему инструмента
}

type toolsOutcome struct {
	Step     toolsStep
	Status   int
	ErrKind  string
	Took     time.Duration
	Finish   string
	Calls    []toolCallOut
	Text     string
	Detail   string
	InTok    int
	OutTok   int
	CopiedOK bool // шаг 5: итог из результата инструмента скопирован в ответ дословно
}

func toolsPayload(step toolsStep) map[string]any {
	messages := []any{
		map[string]any{"role": "system", "content": toolsProbeSystem},
		map[string]any{"role": "user", "content": step.user},
	}
	if step.loop {
		messages = append(messages,
			map[string]any{"role": "assistant", "content": "", "tool_calls": []any{map[string]any{
				"id": "call_probe_1", "type": "function",
				"function": map[string]any{"name": "get_expenses", "arguments": `{"period":"last_month","top":5}`},
			}}},
			map[string]any{"role": "tool", "tool_call_id": "call_probe_1", "content": toolsProbeResult},
		)
	}
	p := map[string]any{"messages": messages, "temperature": 0, "max_tokens": 300}
	if step.withTool {
		p["tools"] = probeTools()
		if step.choice != nil {
			p["tool_choice"] = step.choice
		}
	}
	return p
}

func parseToolsBody(body []byte, out *toolsOutcome) {
	var parsed struct {
		Choices []struct {
			Message struct {
				Content   json.RawMessage `json:"content"`
				ToolCalls []struct {
					Function struct {
						Name      string          `json:"name"`
						Arguments json.RawMessage `json:"arguments"`
					} `json:"function"`
				} `json:"tool_calls"`
			} `json:"message"`
			FinishReason string `json:"finish_reason"`
		} `json:"choices"`
		Usage struct {
			Prompt     int `json:"prompt_tokens"`
			Completion int `json:"completion_tokens"`
		} `json:"usage"`
	}
	if json.Unmarshal(body, &parsed) != nil || len(parsed.Choices) == 0 {
		return
	}
	out.InTok, out.OutTok = parsed.Usage.Prompt, parsed.Usage.Completion
	c := parsed.Choices[0]
	out.Finish = c.FinishReason
	_ = json.Unmarshal(c.Message.Content, &out.Text)
	for _, tc := range c.Message.ToolCalls {
		call := toolCallOut{Name: tc.Function.Name}
		var args map[string]any
		var asString string
		switch {
		case json.Unmarshal(tc.Function.Arguments, &asString) == nil:
			call.ArgsKind = "string"
			if json.Unmarshal([]byte(asString), &args) != nil {
				call.ArgsKind = "invalid"
			}
		case json.Unmarshal(tc.Function.Arguments, &args) == nil:
			call.ArgsKind = "object"
		default:
			call.ArgsKind = "invalid"
		}
		call.ArgsValid = call.ArgsKind != "invalid" && argsFitSchema(call.Name, args)
		out.Calls = append(out.Calls, call)
	}
}

// argsFitSchema — аргументы подходят под схему выдуманного инструмента (имя из списка, значения из перечислений и диапазонов).
func argsFitSchema(name string, args map[string]any) bool {
	switch name {
	case "get_balance":
		return len(args) == 0
	case "get_expenses":
		period, _ := args["period"].(string)
		if period != "this_month" && period != "last_month" {
			return false
		}
		for k, v := range args {
			switch k {
			case "period":
			case "top":
				n, ok := v.(float64)
				if !ok || n != float64(int(n)) || n < 1 || n > 10 {
					return false
				}
			default:
				return false
			}
		}
		return true
	}
	return false
}

type toolsModelResult struct {
	name     string
	skipped  string // причина, по которой остальные шаги не выполнялись
	outcomes []toolsOutcome
}

func runToolsProbe(ctx context.Context, w io.Writer, models []probeModel, b *budget) []toolsModelResult {
	var results []toolsModelResult
	for _, m := range models {
		res := toolsModelResult{name: m.name}
		say(w, "\n## %s\n", m.name)
		for i, step := range toolsSteps {
			if ctx.Err() != nil {
				break
			}
			o := toolsOutcome{Step: step}
			if !b.take() {
				o.ErrKind = "cap"
				res.outcomes = append(res.outcomes, o)
				continue
			}
			started := time.Now()
			resp, err := m.client.Raw(ctx, toolsPayload(step), nil)
			o.Took = time.Since(started)
			if err != nil {
				o.ErrKind = errKind(err)
			} else {
				o.Status = resp.Status
				parseToolsBody(resp.Body, &o)
				if resp.Status != 200 {
					o.Detail = m.client.Redact(oneLineLimit(string(resp.Body), 240))
				}
				o.CopiedOK = step.loop && strings.Contains(o.Text, "1 000 000")
			}
			res.outcomes = append(res.outcomes, o)
			writeToolsOutcome(w, o)
			say(progress, ".")
			// Модель не найдена или нет доступа в каталоге: остальные шаги ничего нового не покажут, повторов и других моделей нет.
			if i == 0 && (o.Status == 404 || o.Status == 403 || o.Status == 401) {
				res.skipped = fmt.Sprintf("модель недоступна в каталоге (HTTP %d): остальные шаги не выполнялись", o.Status)
				sayln(w, "  "+res.skipped)
				break
			}
		}
		results = append(results, res)
	}
	return results
}

func writeToolsOutcome(w io.Writer, o toolsOutcome) {
	status := fmt.Sprintf("HTTP %d", o.Status)
	if o.ErrKind != "" {
		status = "сбой вызова: " + o.ErrKind
	}
	say(w, "  %s: %s, %v, finish=%s, функций %d", o.Step.label, status, o.Took.Round(time.Millisecond), o.Finish, len(o.Calls))
	for _, c := range o.Calls {
		say(w, " [%s, аргументы %s, схема %v]", c.Name, c.ArgsKind, c.ArgsValid)
	}
	sayln(w)
	if o.Status != 200 && o.Detail != "" {
		say(w, "     ответ API: %s\n", o.Detail)
	}
	if o.Step.loop && o.Text != "" {
		say(w, "     итог из результата инструмента скопирован дословно: %v\n", o.CopiedOK)
	}
}

func toolsVerdict(r toolsModelResult) []string {
	if len(r.outcomes) == 0 {
		return []string{"вызовов не было"}
	}
	var lines []string
	get := func(i int) *toolsOutcome {
		if i < len(r.outcomes) && r.outcomes[i].ErrKind == "" {
			return &r.outcomes[i]
		}
		return nil
	}
	if r.skipped != "" {
		return []string{r.skipped}
	}
	if o := get(0); o != nil {
		switch {
		case o.Status != 200:
			lines = append(lines, fmt.Sprintf("поле tools: ОТКЛОНЕНО (HTTP %d)", o.Status))
		case len(o.Calls) > 0:
			lines = append(lines, "поле tools принято, функция вызвана")
		default:
			lines = append(lines, "поле tools принято, но функция НЕ вызвана (ответ текстом)")
		}
	}
	for _, i := range []int{0, 1} {
		if o := get(i); o != nil && o.Status == 200 && len(o.Calls) > 0 {
			ok := true
			kinds := map[string]bool{}
			for _, c := range o.Calls {
				ok = ok && c.ArgsValid
				kinds[c.ArgsKind] = true
			}
			lines = append(lines, fmt.Sprintf("шаг %d: аргументы подходят под схему: %v, формат аргументов %v", i+1, ok, keys(kinds)))
		}
	}
	if o := get(2); o != nil && o.Status == 200 {
		lines = append(lines, fmt.Sprintf("два инструмента: вызвано функций %d", len(o.Calls)))
	}
	if o := get(3); o != nil {
		lines = append(lines, fmt.Sprintf("tool_choice=required: HTTP %d, функций %d", o.Status, len(o.Calls)))
	}
	if o := get(4); o != nil {
		switch {
		case o.Status != 200:
			lines = append(lines, fmt.Sprintf("цикл с результатом инструмента: ОТКЛОНЁН (HTTP %d)", o.Status))
		case len(o.Calls) > 0 || o.Text == "":
			lines = append(lines, "цикл с результатом инструмента: ответ текстом НЕ получен")
		default:
			lines = append(lines, fmt.Sprintf("цикл с результатом инструмента: ответ текстом получен, итог скопирован дословно: %v", o.CopiedOK))
		}
	}
	if o := get(5); o != nil && o.Status == 200 {
		lines = append(lines, fmt.Sprintf("вопрос без данных: лишних вызовов функций %d", len(o.Calls)))
	}
	return lines
}

func keys(m map[string]bool) []string {
	var out []string
	for k := range m {
		out = append(out, k)
	}
	return out
}

func summarizeTools(w io.Writer, results []toolsModelResult, used, capCalls int) {
	sayln(w, "=== ИТОГ пробы вызова функций (tools)")
	var inTok, outTok int
	var usd float64
	for _, r := range results {
		say(w, "\n%s:\n", r.name)
		for _, l := range toolsVerdict(r) {
			say(w, "  - %s\n", l)
		}
		var in, out int
		for _, o := range r.outcomes {
			in, out = in+o.InTok, out+o.OutTok
		}
		inTok, outTok = inTok+in, outTok+out
		price := usdPer1K[r.name]
		usd += float64(in)/1000*price[0] + float64(out)/1000*price[1]
	}
	say(w, "\nвызовов выполнено %d (потолок %d); токенов ввода %d, вывода %d, около %.4f $ по прайсу в долларах\n", used, capCalls, inTok, outTok, usd)
}

func newToolsProbeModels(c config.LLMConfig) ([]probeModel, error) {
	prefix := c.Model[:strings.LastIndex(c.Model, "/")+1]
	var out []probeModel
	for _, name := range toolsProbeModels {
		client, err := llm.New(llm.Config{
			BaseURL: c.BaseURL, APIKey: c.APIKey, Model: prefix + name, Project: c.Project,
			AuthScheme: c.AuthScheme, Timeout: c.Timeout,
		})
		if err != nil {
			return nil, err
		}
		out = append(out, probeModel{name: name, client: client})
	}
	return out, nil
}

// runToolsProbeMode — режим --tools-probe: тот же каркас, что у --chat-probe (ключ только из .env, план, подтверждение,
// потолок вызовов, файл результата с правами 600), без базы и без данных клиента.
func runToolsProbeMode(opt options, c config.LLMConfig, in io.Reader, stdout, stderr io.Writer) int {
	capCalls := maxToolsProbeCalls
	if opt.maxCallsSet {
		if opt.maxCalls > maxToolsProbeCalls {
			say(stderr, "потолок вызовов в --tools-probe не больше %d\n", maxToolsProbeCalls)
			return 2
		}
		capCalls = opt.maxCalls
	}
	if c.Model == "" {
		sayln(stderr, "LLM: не задана модель (нужен LLM_PROJECT или LLM_MODEL)")
		return 1
	}
	models, err := newToolsProbeModels(c)
	if err != nil {
		sayln(stderr, "LLM:", err)
		return 1
	}
	planned := len(models) * len(toolsSteps)
	resultPath, _, err := resolveOutputPath(opt.out, "tools_probe_")
	if err != nil {
		sayln(stderr, "файл результата:", err)
		return 2
	}
	sayln(stdout, "=== Проба вызова функций (tools), этап чата с моделью")
	say(stdout, "модели: %s; данных клиента в запросах нет (выдуманные инструменты и вопросы)\n", strings.Join(toolsProbeModels, ", "))
	say(stdout, "на модель %d вызовов; ПЛАТНЫХ ВЫЗОВОВ РОВНО: %d (потолок %d, сверх потолка вызовы не уходят)\n", len(toolsSteps), planned, capCalls)
	say(stdout, "результат будет записан в %s\n", resultPath)
	if planned > capCalls {
		say(stderr, "потолок вызовов %d меньше плана %d\n", capCalls, planned)
		return 2
	}
	if !opt.yes && !confirm(in, stdout) {
		sayln(stdout, "отменено, вызовов модели не было")
		return 0
	}
	outFile, outPath, err := openOutput(resultPath, "tools_probe_")
	if err != nil {
		sayln(stderr, "не удалось создать файл результата:", err)
		return 1
	}
	defer func() { _ = outFile.Close() }()
	log.SetOutput(io.Discard)
	progress = stdout

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	b := &budget{max: capCalls}
	say(outFile, "# tools_probe %s, модели %s, вызовов по плану %d, потолок %d\n", time.Now().Format("2006-01-02 15:04:05"), strings.Join(toolsProbeModels, ", "), planned, capCalls)
	results := runToolsProbe(ctx, outFile, models, b)
	sayln(stdout)
	summarizeTools(io.MultiWriter(stdout, outFile), results, b.count(), capCalls)
	say(stdout, "\nрезультат: %s\n", outPath)
	if ctx.Err() != nil {
		sayln(stdout, "прервано: итог по тому, что успело выполниться")
	}
	return 0
}
