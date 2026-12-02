package llm

import (
	"context"
	"encoding/json"
	"errors"
	"testing"
	"time"

	"assistant-backend/internal/chatllm"
	"assistant-backend/internal/config"
)

func TestАдаптерПереводитЗапросИСчитаетТокены(t *testing.T) {
	srv, got := serve(t, 200, chatOK)
	c := newClient(t, srv.URL, func(cfg *Config) { cfg.DataMode = DataModeFull })
	reply, err := ChatModel{C: c}.Chat(context.Background(), chatllm.Request{
		Model: "gpt://b1gtestfolder/glm-5.4", MaxTokens: 77, ClientData: true,
		Messages: []chatllm.Message{{Role: "system", Content: "с"}, {Role: "user", Content: "в"}},
		Schema:   &chatllm.Schema{Name: "plan", Body: map[string]any{"type": "object"}},
	})
	if err != nil || reply.Text != `{"kind":"clarify"}` || reply.Tokens != 135 {
		t.Fatalf("%+v %v", reply, err)
	}
	var body map[string]any
	_ = json.Unmarshal(got.body, &body)
	msgs, _ := body["messages"].([]any)
	if body["model"] != "gpt://b1gtestfolder/glm-5.4" || body["max_tokens"] != float64(77) || len(msgs) != 2 || body["response_format"] == nil {
		t.Errorf("тело запроса: %v", body)
	}
	if got.header.Get(LoggingHeader) != "false" {
		t.Error("заголовок логирования не ушёл")
	}
}

func TestАдаптерРежимPlannerНеОтправляетДанные(t *testing.T) {
	srv, got := serve(t, 200, chatOK)
	c := newClient(t, srv.URL) // planner по умолчанию
	_, err := ChatModel{C: c}.Chat(context.Background(), chatllm.Request{MaxTokens: 10, ClientData: true, Messages: []chatllm.Message{{Role: "user", Content: "в"}}})
	if !errors.Is(err, chatllm.ErrDataNotAllowed) || got.hits != 0 {
		t.Errorf("ошибка %v, запросов %d", err, got.hits)
	}
}

func TestКлиентЧатаИзКонфигурации(t *testing.T) {
	if c, err := ClientFromConfig(config.LLMConfig{}); c != nil || err != nil {
		t.Errorf("модель выключена: %v %v", c, err)
	}
	c, err := ClientFromConfig(config.LLMConfig{
		Provider: config.ProviderOpenAICompat, APIKey: testKey, BaseURL: "https://example.test/v1", Model: testModel,
		AuthScheme: "Bearer", Timeout: time.Second, DataMode: config.DataModeFull,
	})
	if err != nil || c == nil || c.cfg.DataMode != config.DataModeFull {
		t.Errorf("%v %v", c, err)
	}
}
