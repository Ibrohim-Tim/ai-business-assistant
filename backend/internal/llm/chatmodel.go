package llm

import (
	"context"
	"errors"

	"assistant-backend/internal/chatllm"
	"assistant-backend/internal/config"
)

// ChatModel — адаптер клиента к интерфейсу chatllm.Model.
type ChatModel struct{ C *Client }

var _ chatllm.Model = ChatModel{}

// Chat переводит запрос чата в запрос клиента. Запрос с данными клиента в режиме planner клиент не отправляет.
func (m ChatModel) Chat(ctx context.Context, r chatllm.Request) (chatllm.Reply, error) {
	req := ChatRequest{Model: r.Model, MaxTokens: r.MaxTokens, ClientData: r.ClientData}
	for _, msg := range r.Messages {
		req.Messages = append(req.Messages, Message{Role: msg.Role, Content: msg.Content})
	}
	if r.Schema != nil {
		req.Schema = &JSONSchema{Name: r.Schema.Name, Schema: r.Schema.Body}
	}
	reply, err := m.C.Chat(ctx, req)
	if errors.Is(err, ErrDataNotAllowed) {
		return chatllm.Reply{}, chatllm.ErrDataNotAllowed
	}
	return chatllm.Reply{Text: reply.Text, Tokens: reply.Total()}, err
}

// ClientFromConfig создаёт клиента по настройкам окружения для чата; nil, nil, если модель выключена (нет ключа или провайдер none).
func ClientFromConfig(c config.LLMConfig) (*Client, error) {
	if !c.Enabled() {
		return nil, nil
	}
	return New(Config{
		BaseURL: c.BaseURL, APIKey: c.APIKey, Model: c.Model, Project: c.Project,
		AuthScheme: c.AuthScheme, Timeout: c.Timeout, DataMode: c.DataMode,
	})
}
