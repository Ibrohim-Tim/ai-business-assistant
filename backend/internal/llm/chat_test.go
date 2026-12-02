package llm

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/config"
)

const chatOK = `{"choices":[{"message":{"role":"assistant","content":"{\"kind\":\"clarify\"}"},"finish_reason":"stop"}],"usage":{"prompt_tokens":120,"completion_tokens":15}}`

func chatReq(clientData bool) ChatRequest {
	return ChatRequest{
		Messages:   []Message{{Role: "system", Content: "система"}, {Role: "user", Content: "вопрос"}},
		Schema:     &JSONSchema{Name: "plan", Schema: map[string]any{"type": "object"}},
		MaxTokens:  150,
		ClientData: clientData,
	}
}

// Заголовок x-data-logging-enabled: false уходит с каждым запросом клиента: Formulate, Chat и Raw.
func TestКаждыйЗапросНесётЗаголовокЛогирования(t *testing.T) {
	srv, got := serve(t, 200, chatOK)
	c := newClient(t, srv.URL, func(cfg *Config) { cfg.DataMode = DataModeFull })
	calls := map[string]func() error{
		"Formulate": func() error { _, err := c.Formulate(context.Background(), testRequest); return err },
		"Chat":      func() error { _, err := c.Chat(context.Background(), chatReq(true)); return err },
		"Raw": func() error {
			_, err := c.Raw(context.Background(), map[string]any{"messages": []any{}}, nil)
			return err
		},
	}
	for name, call := range calls {
		got.hits = 0
		_ = call()
		if got.hits != 1 {
			t.Fatalf("%s: запрос не дошёл до сервера (%d)", name, got.hits)
		}
		if h := got.header.Get(LoggingHeader); h != "false" {
			t.Errorf("%s: заголовок %s = %q, ожидалось false", name, LoggingHeader, h)
		}
	}
}

// Запрос без заголовка до сети не доходит: защита стоит на транспорте, а не только в сборщике запроса.
func TestЗапросБезЗаголовкаНеУходитВСеть(t *testing.T) {
	srv, got := serve(t, 200, chatOK)
	c := newClient(t, srv.URL)
	req, _ := http.NewRequest(http.MethodPost, c.endpoint, strings.NewReader("{}"))
	req.Header.Set("Authorization", "Bearer "+testKey)
	if _, err := c.http.Do(req); !errors.Is(err, ErrLoggingHeader) {
		t.Fatalf("ошибка %v, ожидалась ErrLoggingHeader", err)
	}
	req.Header.Set(LoggingHeader, "true")
	if _, err := c.http.Do(req); !errors.Is(err, ErrLoggingHeader) {
		t.Fatalf("значение true: ошибка %v", err)
	}
	if got.hits != 0 {
		t.Errorf("до сервера дошло %d запросов без заголовка", got.hits)
	}
}

func TestRawНеДаётВключитьЛогирование(t *testing.T) {
	srv, got := serve(t, 200, chatOK)
	c := newClient(t, srv.URL)
	if _, err := c.Raw(context.Background(), map[string]any{}, map[string]string{LoggingHeader: "true"}); !errors.Is(err, ErrLoggingHeader) {
		t.Fatalf("ошибка %v", err)
	}
	if got.hits != 0 {
		t.Error("запрос с включённым логированием дошёл до сервера")
	}
	if _, err := c.Raw(context.Background(), map[string]any{}, map[string]string{LoggingHeader: "false"}); err != nil {
		t.Fatalf("false разрешён: %v", err)
	}
	if got.header.Get(LoggingHeader) != "false" {
		t.Error("заголовок пропал")
	}
}

func TestРежимPlannerНеОтправляетДанныеКлиента(t *testing.T) {
	srv, got := serve(t, 200, chatOK)
	for _, mode := range []string{"", DataModePlanner} {
		c := newClient(t, srv.URL, func(cfg *Config) { cfg.DataMode = mode })
		if _, err := c.Chat(context.Background(), chatReq(true)); !errors.Is(err, ErrDataNotAllowed) {
			t.Fatalf("режим %q: ошибка %v", mode, err)
		}
	}
	if got.hits != 0 {
		t.Errorf("в режиме planner на сервер ушло %d запросов с данными клиента", got.hits)
	}
	c := newClient(t, srv.URL) // по умолчанию planner: запрос без данных клиента уходит
	if _, err := c.Chat(context.Background(), chatReq(false)); err != nil {
		t.Fatalf("запрос без данных клиента в planner: %v", err)
	}
	full := newClient(t, srv.URL, func(cfg *Config) { cfg.DataMode = DataModeFull })
	if _, err := full.Chat(context.Background(), chatReq(true)); err != nil {
		t.Fatalf("full: %v", err)
	}
}

func TestНеверныйРежимДанныхЭтоОшибка(t *testing.T) {
	if _, err := New(Config{BaseURL: "https://example.test/v1", APIKey: testKey, Model: testModel, Timeout: 1, DataMode: "everything"}); err == nil {
		t.Error("неизвестный режим должен быть ошибкой")
	}
}

func TestФормаЗапросаЧата(t *testing.T) {
	srv, got := serve(t, 200, chatOK)
	c := newClient(t, srv.URL)
	req := chatReq(false)
	req.Model = "gpt://b1gtestfolder/aliceai-llm-flash"
	reply, err := c.Chat(context.Background(), req)
	if err != nil {
		t.Fatal(err)
	}
	if reply.Text != `{"kind":"clarify"}` || reply.PromptTokens != 120 || reply.CompletionTokens != 15 || reply.Total() != 135 {
		t.Errorf("ответ %+v", reply)
	}
	var body map[string]any
	if err := json.Unmarshal(got.body, &body); err != nil {
		t.Fatal(err)
	}
	if body["model"] != req.Model || body["max_tokens"] != float64(150) || body["temperature"] != float64(0) {
		t.Errorf("тело: %v", body)
	}
	if _, has := body["tools"]; has {
		t.Error("поле tools не используется")
	}
	rf, _ := body["response_format"].(map[string]any)
	js, _ := rf["json_schema"].(map[string]any)
	if rf["type"] != "json_schema" || js["name"] != "plan" || js["schema"] == nil {
		t.Errorf("response_format: %v", rf)
	}
	for k := range body {
		switch k {
		case "model", "messages", "temperature", "max_tokens", "response_format":
		default:
			t.Errorf("лишнее поле %q", k)
		}
	}
	if got.header.Get("Authorization") != "Bearer "+testKey || got.header.Get("OpenAI-Project") != testProject {
		t.Error("ключ или каталог не в заголовках")
	}
}

func TestМодельПоУмолчаниюИБезСхемы(t *testing.T) {
	srv, got := serve(t, 200, chatOK)
	c := newClient(t, srv.URL)
	req := chatReq(false)
	req.Schema = nil
	if _, err := c.Chat(context.Background(), req); err != nil {
		t.Fatal(err)
	}
	var body map[string]any
	_ = json.Unmarshal(got.body, &body)
	if body["model"] != testModel {
		t.Errorf("модель %v", body["model"])
	}
	if _, has := body["response_format"]; has {
		t.Error("без схемы поля response_format быть не должно")
	}
}

func TestОшибкиЧатаБезПодробностей(t *testing.T) {
	cases := map[string]struct {
		status int
		body   string
		want   error
	}{
		"401":        {401, `{"error":{"code":"unauthorized","message":"` + testKey + `"}}`, ErrAuth},
		"нет выбора": {200, `{"choices":[]}`, ErrNoChoices},
		"оборван":    {200, `{"choices":[{"message":{"content":"{"},"finish_reason":"length"}]}`, ErrLength},
		"пустой":     {200, `{"choices":[{"message":{"content":"  "},"finish_reason":"stop"}]}`, ErrEmpty},
		"не JSON":    {200, `<html>`, ErrBadResponse},
	}
	for name, tc := range cases {
		srv, _ := serve(t, tc.status, tc.body)
		c := newClient(t, srv.URL)
		_, err := c.Chat(context.Background(), chatReq(false))
		if !errors.Is(err, tc.want) {
			t.Errorf("%s: ошибка %v, ожидалась %v", name, err, tc.want)
			continue
		}
		if strings.Contains(err.Error(), testKey) {
			t.Errorf("%s: ключ в тексте ошибки", name)
		}
	}
}

func TestЗапросЧатаБезСообщенийИлиПредела(t *testing.T) {
	srv, got := serve(t, 200, chatOK)
	c := newClient(t, srv.URL)
	if _, err := c.Chat(context.Background(), ChatRequest{MaxTokens: 10}); err == nil {
		t.Error("без сообщений должна быть ошибка")
	}
	if _, err := c.Chat(context.Background(), ChatRequest{Messages: []Message{{Role: "user", Content: "x"}}}); err == nil {
		t.Error("без предела токенов должна быть ошибка")
	}
	if got.hits != 0 {
		t.Error("неверный запрос ушёл в сеть")
	}
}

// Режим из конфигурации доходит до клиента: full пропускает данные клиента, planner (и значение по умолчанию) нет.
func TestFromConfigПередаётРежимДанных(t *testing.T) {
	srv, got := serve(t, 200, chatOK)
	for mode, wantSent := range map[string]bool{config.DataModeFull: true, config.DataModePlanner: false, "": false} {
		got.hits = 0
		f, err := FromConfig(config.LLMConfig{
			Provider: config.ProviderOpenAICompat, APIKey: testKey, BaseURL: srv.URL, Model: testModel, Project: testProject,
			AuthScheme: "Bearer", Timeout: 2 * time.Second, DataMode: mode,
		})
		if err != nil {
			t.Fatal(err)
		}
		_, err = f.(*Client).Chat(context.Background(), chatReq(true))
		if wantSent != (err == nil) || wantSent != (got.hits == 1) {
			t.Errorf("режим %q: ошибка %v, запросов %d", mode, err, got.hits)
		}
	}
}
