package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"assistant-backend/internal/config"
)

// fakeTools — подставной API: glm вызывает функции (аргументы строкой), deepseek отвечает текстом и не вызывает функций, а qwen
// «не найден в каталоге» (404). Ключ и каталог попадают в тексты ошибок: в выводе их быть не должно.
type fakeTools struct {
	mu      sync.Mutex
	calls   []map[string]any
	headers []string
	secret  string
}

func (f *fakeTools) handler() http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		model, _ := body["model"].(string)
		name := model[strings.LastIndex(model, "/")+1:]
		f.mu.Lock()
		f.calls = append(f.calls, body)
		f.headers = append(f.headers, r.Header.Get("x-data-logging-enabled"))
		f.mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		msgs, _ := body["messages"].([]any)
		last, _ := msgs[len(msgs)-1].(map[string]any)
		userText := ""
		for _, m := range msgs {
			if mm, ok := m.(map[string]any); ok && mm["role"] == "user" {
				userText, _ = mm["content"].(string)
			}
		}
		reply := func(msg map[string]any, finish string) {
			_ = json.NewEncoder(w).Encode(map[string]any{
				"choices": []any{map[string]any{"message": msg, "finish_reason": finish}},
				"usage":   map[string]any{"prompt_tokens": 100, "completion_tokens": 20},
			})
		}
		call := func(fn, args string) map[string]any {
			return map[string]any{"id": "c1", "type": "function", "function": map[string]any{"name": fn, "arguments": args}}
		}
		switch name {
		case "qwen3.6-35b-a3b":
			w.WriteHeader(404)
			_, _ = w.Write([]byte(`{"error":{"message":"model ` + model + ` not found for key ` + f.secret + `","code":"not_found"}}`))
		case "deepseek-v4.1-flash":
			if last["role"] == "tool" {
				reply(map[string]any{"role": "assistant", "content": "Расходы большие."}, "stop")
				return
			}
			reply(map[string]any{"role": "assistant", "content": "Остаток могу показать, но функции не вызываю."}, "stop")
		default: // glm
			switch {
			case last["role"] == "tool":
				reply(map[string]any{"role": "assistant", "content": "Расходы: 1 000 000 ₽."}, "stop")
			case strings.Contains(userText, "Привет"):
				reply(map[string]any{"role": "assistant", "content": "Я помогу с учётом."}, "stop")
			case strings.Contains(userText, "остаток денег и расходы"):
				reply(map[string]any{"role": "assistant", "content": "", "tool_calls": []any{call("get_balance", "{}"), call("get_expenses", `{"period":"this_month"}`)}}, "tool_calls")
			case strings.Contains(userText, "Сколько денег"):
				reply(map[string]any{"role": "assistant", "content": "", "tool_calls": []any{call("get_balance", "{}")}}, "tool_calls")
			default:
				reply(map[string]any{"role": "assistant", "content": "", "tool_calls": []any{call("get_expenses", `{"period":"last_month","top":5}`)}}, "tool_calls")
			}
		}
	}
}

func toolsEnv(t *testing.T, fake *httptest.Server) (key, project string) {
	return setupChatEnv(t, fake)
}

func TestToolsProbeEndToEndOnAFakeServer(t *testing.T) {
	f := &fakeTools{}
	fake := httptest.NewServer(f.handler())
	defer fake.Close()
	key, project := toolsEnv(t, fake)
	f.secret = key
	out := filepath.Join(t.TempDir(), "tools.txt")
	var stdout, stderr bytes.Buffer
	rc := run([]string{"-tools-probe", "-out", out}, strings.NewReader("y\n"), &stdout, &stderr)
	if rc != 0 {
		t.Fatalf("код %d; stderr: %s\nstdout: %s", rc, stderr.String(), stdout.String())
	}
	if st, _ := os.Stat(out); st.Mode().Perm() != 0o600 {
		t.Errorf("права файла %v", st.Mode().Perm())
	}
	file, _ := os.ReadFile(out)

	// glm: 6 шагов, deepseek: 6 шагов, qwen: один (404), остальные не выполняются
	if len(f.calls) != 13 {
		t.Fatalf("вызовов %d, ожидалось 13", len(f.calls))
	}
	for i, h := range f.headers {
		if h != "false" {
			t.Errorf("вызов %d: заголовок логирования %q", i, h)
		}
	}
	for _, c := range f.calls {
		msgs, _ := json.Marshal(c["messages"])
		for _, bad := range []string{"Тёплый Дом", "client_id", "UUID"} {
			if strings.Contains(string(msgs), bad) {
				t.Errorf("в запросе пробы есть %q", bad)
			}
		}
	}
	text := stdout.String() + string(file)
	for _, want := range []string{
		"поле tools принято, функция вызвана",
		"поле tools принято, но функция НЕ вызвана",
		"два инструмента: вызвано функций 2",
		"цикл с результатом инструмента: ответ текстом получен, итог скопирован дословно: true",
		"цикл с результатом инструмента: ответ текстом получен, итог скопирован дословно: false",
		"вопрос без данных: лишних вызовов функций 0",
		"модель недоступна в каталоге (HTTP 404)",
		"формат аргументов [string]",
	} {
		if !strings.Contains(text, want) {
			t.Errorf("в итоге нет %q\n%s", want, text)
		}
	}
	for _, secret := range []string{key, project} {
		if strings.Contains(text, secret) || strings.Contains(stderr.String(), secret) {
			t.Error("ключ или каталог попал в вывод")
		}
	}
	// инструменты и выбор инструмента уходят в каждом из шести шагов: первые шесть вызовов принадлежат модели glm
	wantChoice := []string{"auto", "auto", "auto", "required", "auto", "auto"}
	for i, want := range wantChoice {
		c := f.calls[i]
		if tools, _ := c["tools"].([]any); len(tools) != 2 {
			t.Errorf("шаг %d: инструментов %d, ожидалось 2", i+1, len(tools))
		}
		if c["tool_choice"] != want {
			t.Errorf("шаг %d: tool_choice %v, ожидалось %s", i+1, c["tool_choice"], want)
		}
	}
	// в запросе шага с результатом: сообщение role=tool и tool_call_id
	foundLoop := false
	for _, c := range f.calls {
		for _, m := range c["messages"].([]any) {
			if mm := m.(map[string]any); mm["role"] == "tool" && mm["tool_call_id"] == "call_probe_1" {
				foundLoop = true
			}
		}
	}
	if !foundLoop {
		t.Error("шаг с результатом инструмента не отправлен")
	}
}

func TestToolsProbeNeedsConfirmationAndNeverExceedsTheCap(t *testing.T) {
	f := &fakeTools{}
	fake := httptest.NewServer(f.handler())
	defer fake.Close()
	toolsEnv(t, fake)
	dir := t.TempDir()
	for name, tc := range map[string]struct {
		args  []string
		stdin string
		rc    int
	}{
		"нет подтверждения":    {[]string{"-tools-probe", "-out", filepath.Join(dir, "a.txt")}, "n\n", 0},
		"пустой ввод":          {[]string{"-tools-probe", "-out", filepath.Join(dir, "b.txt")}, "", 0},
		"потолок больше 24":    {[]string{"-tools-probe", "-max-calls", "25", "-yes", "-out", filepath.Join(dir, "c.txt")}, "", 2},
		"потолок меньше плана": {[]string{"-tools-probe", "-max-calls", "17", "-yes", "-out", filepath.Join(dir, "d.txt")}, "", 2},
	} {
		var stdout, stderr bytes.Buffer
		if rc := run(tc.args, strings.NewReader(tc.stdin), &stdout, &stderr); rc != tc.rc {
			t.Errorf("%s: код %d, ожидался %d (%s)", name, rc, tc.rc, stderr.String())
		}
	}
	if len(f.calls) != 0 {
		t.Errorf("до подтверждения или при неверном потолке на сервер ушло %d вызовов", len(f.calls))
	}
	var stdout, stderr bytes.Buffer
	if rc := run([]string{"-tools-probe", "-max-calls", "18", "-yes", "-out", filepath.Join(dir, "ok.txt")}, strings.NewReader(""), &stdout, &stderr); rc != 0 {
		t.Fatalf("код %d (%s)", rc, stderr.String())
	}
	if len(f.calls) > 18 {
		t.Errorf("при потолке 18 ушло %d вызовов", len(f.calls))
	}
}

func TestArgsFitSchema(t *testing.T) {
	cases := []struct {
		name string
		args map[string]any
		want bool
	}{
		{"get_balance", map[string]any{}, true},
		{"get_balance", map[string]any{"x": 1.0}, false},
		{"get_expenses", map[string]any{"period": "last_month", "top": 5.0}, true},
		{"get_expenses", map[string]any{"period": "last_month"}, true},
		{"get_expenses", map[string]any{"period": "2026-10"}, false},
		{"get_expenses", map[string]any{"period": "this_month", "top": 11.0}, false},
		{"get_expenses", map[string]any{"period": "this_month", "top": 0.0}, false},
		{"get_expenses", map[string]any{"period": "this_month", "top": 10.0}, true},
		{"get_expenses", map[string]any{"period": "this_month", "top": 1.0}, true},
		{"get_expenses", map[string]any{"period": "this_month", "top": 2.5}, false},
		{"get_expenses", map[string]any{"period": "this_month", "extra": true}, false},
		{"get_expenses", map[string]any{"top": 3.0}, false},
		{"unknown", map[string]any{}, false},
	}
	for _, c := range cases {
		if got := argsFitSchema(c.name, c.args); got != c.want {
			t.Errorf("%s %v: %v, ожидалось %v", c.name, c.args, got, c.want)
		}
	}
}

func TestParseToolsBodyArgumentFormats(t *testing.T) {
	body := func(args string) []byte {
		return []byte(`{"choices":[{"message":{"content":null,"tool_calls":[{"function":{"name":"get_expenses","arguments":` + args + `}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":7,"completion_tokens":3}}`)
	}
	cases := map[string]struct {
		args      string
		kind      string
		wantValid bool
	}{
		"строка JSON":       {`"{\"period\":\"last_month\",\"top\":5}"`, "string", true},
		"объект":            {`{"period":"this_month"}`, "object", true},
		"строка не JSON":    {`"period=last_month"`, "invalid", false},
		"число":             {`42`, "invalid", false},
		"неверное значение": {`"{\"period\":\"next_year\"}"`, "string", false},
	}
	for name, c := range cases {
		var o toolsOutcome
		parseToolsBody(body(c.args), &o)
		if len(o.Calls) != 1 || o.Calls[0].ArgsKind != c.kind || o.Calls[0].ArgsValid != c.wantValid || o.Finish != "tool_calls" || o.InTok != 7 || o.OutTok != 3 {
			t.Errorf("%s: %+v", name, o)
		}
	}
}

// Потолок вызовов действует и во время прогона: сверх него вызовы на сервер не уходят.
func TestToolsProbeStopsAtTheBudget(t *testing.T) {
	f := &fakeTools{}
	fake := httptest.NewServer(f.handler())
	defer fake.Close()
	toolsEnv(t, fake)
	cfg := probeConfigFor(t)
	models, err := newToolsProbeModels(cfg)
	if err != nil {
		t.Fatal(err)
	}
	b := &budget{max: 5}
	var out bytes.Buffer
	results := runToolsProbe(t.Context(), &out, models, b)
	if len(f.calls) != 5 || b.count() != 5 {
		t.Fatalf("ушло вызовов %d, учтено %d, ожидалось 5", len(f.calls), b.count())
	}
	capped := 0
	for _, r := range results {
		for _, o := range r.outcomes {
			if o.ErrKind == "cap" {
				capped++
			}
		}
	}
	if capped == 0 {
		t.Error("шаги сверх потолка не помечены")
	}
}

func probeConfigFor(t *testing.T) config.LLMConfig {
	t.Helper()
	cfg, err := config.Load()
	if err != nil {
		t.Fatal(err)
	}
	return cfg.LLM
}
