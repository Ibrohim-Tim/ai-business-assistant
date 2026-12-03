package router_test

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"assistant-backend/internal/config"
	"assistant-backend/internal/consent"
	"assistant-backend/internal/demodata"
	"assistant-backend/internal/format"
	"assistant-backend/internal/testutil"
)

// Чат со свободным вопросом через весь роутер: настоящий клиент модели, подставной сервер провайдера, демо-данные в базе.

type provider struct {
	mu      sync.Mutex
	bodies  []map[string]any
	headers []http.Header
	analyse string
}

func (p *provider) handler(w http.ResponseWriter, r *http.Request) {
	raw, _ := io.ReadAll(r.Body)
	var body map[string]any
	_ = json.Unmarshal(raw, &body)
	p.mu.Lock()
	n := len(p.bodies)
	p.bodies = append(p.bodies, body)
	p.headers = append(p.headers, r.Header.Clone())
	p.mu.Unlock()
	content := `{"kind":"tools","calls":[{"tool":"get_balance","args":{}}]}`
	if n > 0 {
		content = p.analyse
	}
	reply, _ := json.Marshal(map[string]any{
		"choices": []any{map[string]any{"message": map[string]any{"role": "assistant", "content": content}, "finish_reason": "stop"}},
		"usage":   map[string]any{"prompt_tokens": 300, "completion_tokens": 40},
	})
	w.Header().Set("Content-Type", "application/json")
	_, _ = w.Write(reply)
}

func (p *provider) count() int { p.mu.Lock(); defer p.mu.Unlock(); return len(p.bodies) }

type modelChatBody struct {
	Status   string `json:"status"`
	Source   string `json:"source"`
	Message  string `json:"message"`
	Headline *struct {
		Label string `json:"label"`
		Value string `json:"value"`
	} `json:"headline"`
	Notes    []string `json:"notes"`
	Analysis *string  `json:"analysis"`
	Blocks   []struct {
		Tool string `json:"tool"`
		Type string `json:"type"`
	} `json:"blocks"`
	Context *struct {
		Plan []struct {
			Tool string `json:"tool"`
		} `json:"plan"`
	} `json:"context"`
}

func askFree(t *testing.T, cfg func(*config.Config), analyse string, question string) (modelChatBody, *provider, demodata.Dataset) {
	t.Helper()
	p := &provider{analyse: analyse}
	srv := httptest.NewServer(http.HandlerFunc(p.handler))
	t.Cleanup(srv.Close)
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, func(c *config.Config) {
		c.LLM = config.LLMConfig{
			Provider: config.ProviderOpenAICompat, APIKey: "ключ-проверки-1234", BaseURL: srv.URL + "/v1", Model: "gpt://folder/aliceai-llm", Project: "folder",
			AuthScheme: "Bearer", Timeout: 3 * time.Second, DataMode: config.DataModeFull,
		}
		c.ChatLLM = config.ChatLLMConfig{DailyLimit: 20, BudgetTokens: 100_000, Deadline: 10 * time.Second, PlannerModel: "aliceai-llm-flash"}
		if cfg != nil {
			cfg(c)
		}
	})
	w := post(r, chatURL, token, questionBody(question))
	if w.Code != http.StatusOK {
		t.Fatalf("статус %d, тело %s", w.Code, w.Body.String())
	}
	var out modelChatBody
	if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	return out, p, demodata.Generate()
}

const freeQuestion = "Объясни мне цифры компании простыми словами"

func TestChatModel_FreeQuestionEndToEnd(t *testing.T) {
	n := independentDemo()
	text := "На счетах " + format.Rubles(n.balance) + ", данные на " + format.LongDate(time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)) + "."
	out, p, ds := askFree(t, nil, text, freeQuestion)
	if out.Status != "ok" || out.Source != "model" || out.Analysis == nil || *out.Analysis != text || len(out.Notes) == 0 || out.Notes[0] != text {
		t.Fatalf("%+v", out)
	}
	if out.Headline == nil || out.Headline.Value != format.Rubles(n.balance) {
		t.Errorf("остаток: %+v, ждали %s", out.Headline, format.Rubles(n.balance))
	}
	if len(out.Blocks) == 0 || out.Blocks[0].Tool != "get_balance" || out.Context == nil || out.Context.Plan[0].Tool != "get_balance" {
		t.Errorf("блоки и память диалога: %+v %+v", out.Blocks, out.Context)
	}
	if p.count() != 2 {
		t.Fatalf("запросов к провайдеру %d, ждали 2 (планировщик и составитель)", p.count())
	}
	for i, h := range p.headers {
		if h.Get("x-data-logging-enabled") != "false" {
			t.Errorf("запрос %d: заголовок логирования %q", i, h.Get("x-data-logging-enabled"))
		}
		if h.Get("Authorization") != "Bearer ключ-проверки-1234" || h.Get("OpenAI-Project") != "folder" {
			t.Errorf("запрос %d: заголовки авторизации", i)
		}
	}
	// модели: планировщик из настройки (короткое имя превращено в адрес), составитель по умолчанию
	if p.bodies[0]["model"] != "gpt://folder/aliceai-llm-flash" || p.bodies[1]["model"] != "gpt://folder/aliceai-llm" {
		t.Errorf("модели: %v, %v", p.bodies[0]["model"], p.bodies[1]["model"])
	}
	if p.bodies[0]["response_format"] == nil || p.bodies[1]["response_format"] != nil || p.bodies[0]["tools"] != nil {
		t.Error("схема только у планировщика, нативных инструментов нет")
	}
	// планировщику не уходит ничего из данных клиента, составителю уходят результаты без имён контрагентов
	plan, _ := json.Marshal(p.bodies[0])
	comp, _ := json.Marshal(p.bodies[1])
	if strings.Contains(string(plan), "₽") || strings.Contains(string(plan), format.Rubles(n.balance)) {
		t.Errorf("в запросе планировщика данные клиента")
	}
	if !strings.Contains(string(comp), "Остаток на счетах") {
		t.Errorf("в запросе составителя нет результатов инструмента")
	}
	for _, r := range ds.Receivables {
		if strings.Contains(string(plan), r.CounterpartyName) || strings.Contains(string(comp), r.CounterpartyName) {
			t.Errorf("имя контрагента %q ушло провайдеру", r.CounterpartyName)
		}
	}
}

func TestChatModel_PlannerModeSendsNoClientData(t *testing.T) {
	out, p, _ := askFree(t, func(c *config.Config) { c.LLM.DataMode = config.DataModePlanner }, "не нужен", freeQuestion)
	if out.Status != "ok" || out.Source != "tools" || out.Analysis != nil || out.Headline == nil {
		t.Errorf("%+v", out)
	}
	if p.count() != 1 {
		t.Errorf("в режиме planner к провайдеру один запрос, а их %d", p.count())
	}
	body, _ := json.Marshal(p.bodies[0])
	if strings.Contains(string(body), "₽") {
		t.Error("в запросе планировщика суммы клиента")
	}
}

func TestChat_FreeQuestionWithoutModelOrWithZeroLimits(t *testing.T) {
	// без ключа модели: «не понял», шаблонный источник; нулевой суточный лимит или нулевой бюджет: модели тоже нет
	for name, mutate := range map[string]func(*config.Config){
		"без ключа": func(c *config.Config) { c.LLM = config.LLMConfig{} },
		"лимит 0":   func(c *config.Config) { c.ChatLLM.DailyLimit = 0 },
		"бюджет 0":  func(c *config.Config) { c.ChatLLM.BudgetTokens = 0 },
	} {
		t.Run(name, func(t *testing.T) {
			out, p, _ := askFree(t, mutate, "", freeQuestion)
			if out.Status != "unclear" || out.Source != "template" || p.count() != 0 {
				t.Errorf("%+v, обращений %d", out, p.count())
			}
		})
	}
}

func TestChat_ModelErrorsAreNeverServerErrors(t *testing.T) {
	// провайдер недоступен: ответ 200 «не понял»
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(http.StatusBadGateway) }))
	t.Cleanup(srv.Close)
	r := subRouter(db, newClock(noon).now, func(c *config.Config) {
		c.LLM = config.LLMConfig{Provider: config.ProviderOpenAICompat, APIKey: "k", BaseURL: srv.URL + "/v1", Model: "m", AuthScheme: "Bearer", Timeout: time.Second, DataMode: config.DataModeFull}
		c.ChatLLM = config.ChatLLMConfig{DailyLimit: 5, BudgetTokens: 10_000, Deadline: 5 * time.Second}
	})
	if a := chatOK(t, r, token, questionBody(freeQuestion)); a.Status != "unclear" || a.Source != "template" {
		t.Errorf("%+v", a)
	}
	// известный вопрос провайдера не трогает
	if a := chatOK(t, r, token, questionBody("Сколько денег на счетах?")); a.Intent != "balance_now" || a.Source != "template" {
		t.Errorf("известный вопрос: %+v", a)
	}
}

// Срок на вопрос берётся из настройки CHAT_LLM_DEADLINE: при сроке в секунду составитель не вызывается (до срока меньше двух секунд),
// остаются планировщик и блоки кода.
func TestChatModel_DeadlineSettingIsHonored(t *testing.T) {
	out, p, _ := askFree(t, func(c *config.Config) { c.ChatLLM.Deadline = time.Second }, "не должен быть запрошен", freeQuestion)
	if out.Status != "ok" || out.Analysis != nil || out.Headline == nil || p.count() != 1 {
		t.Errorf("%+v, запросов к провайдеру %d", out, p.count())
	}
}

// Согласие на облако через весь роутер: при включённом требовании без согласия составитель не вызывается (данные клиента не уходят), после
// согласия вопрос идёт как в режиме full; отзыв закрывает снова.
func TestChatModel_ConsentGatesFullMode(t *testing.T) {
	n := independentDemo()
	text := "На счетах " + format.Rubles(n.balance) + ", данные на " + format.LongDate(time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)) + "."
	p := &provider{analyse: text}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// планировщик (запрос со схемой ответа) получает план, составитель текст: порядок вызовов не важен
		raw, _ := io.ReadAll(r.Body)
		var body map[string]any
		_ = json.Unmarshal(raw, &body)
		p.mu.Lock()
		p.bodies = append(p.bodies, body)
		p.mu.Unlock()
		content := text
		if body["response_format"] != nil {
			content = `{"kind":"tools","calls":[{"tool":"get_balance","args":{}}]}`
		}
		reply, _ := json.Marshal(map[string]any{
			"choices": []any{map[string]any{"message": map[string]any{"role": "assistant", "content": content}, "finish_reason": "stop"}},
			"usage":   map[string]any{"prompt_tokens": 300, "completion_tokens": 40},
		})
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write(reply)
	}))
	t.Cleanup(srv.Close)
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, func(c *config.Config) {
		c.LLM = config.LLMConfig{
			Provider: config.ProviderOpenAICompat, APIKey: "ключ-проверки-1234", BaseURL: srv.URL + "/v1", Model: "gpt://folder/aliceai-llm", Project: "folder",
			AuthScheme: "Bearer", Timeout: 3 * time.Second, DataMode: config.DataModeFull,
		}
		c.ChatLLM = config.ChatLLMConfig{DailyLimit: 20, BudgetTokens: 100_000, Deadline: 10 * time.Second, ConsentRequired: true}
	})
	ask := func() int {
		t.Helper()
		before := p.count()
		if w := post(r, chatURL, token, questionBody(freeQuestion)); w.Code != http.StatusOK {
			t.Fatalf("статус %d, тело %s", w.Code, w.Body.String())
		}
		return p.count() - before
	}
	if got := ask(); got != 1 {
		t.Fatalf("без согласия запросов к модели %d, ожидался один (планировщик без данных клиента)", got)
	}
	if w := call(t, r, http.MethodPut, "/v1/me/consents/cloud_llm", `{"given":true,"text_version":"`+consent.CloudTextVersion+`"}`, token); w.Code != http.StatusOK {
		t.Fatalf("согласие: %d %s", w.Code, w.Body.String())
	}
	if got := ask(); got != 2 {
		t.Errorf("с согласием запросов к модели %d, ожидалось два (планировщик и составитель)", got)
	}
	if w := call(t, r, http.MethodPut, "/v1/me/consents/cloud_llm", `{"given":false}`, token); w.Code != http.StatusOK {
		t.Fatalf("отзыв: %d", w.Code)
	}
	if got := ask(); got != 1 {
		t.Errorf("после отзыва запросов к модели %d, ожидался один", got)
	}
	composers := 0
	for _, b := range p.bodies {
		raw, _ := json.Marshal(b)
		if b["response_format"] != nil && strings.Contains(string(raw), "₽") {
			t.Error("в запросе планировщика данные клиента")
		}
		if b["response_format"] == nil {
			composers++
		}
	}
	if composers != 1 {
		t.Errorf("запросов составителя %d, ожидался один (только с согласием)", composers)
	}
}
