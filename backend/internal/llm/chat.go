package llm

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"strings"
)

// Метод чата: запрос со схемой ответа (response_format json_schema) и учётом токенов. Formulate (карточки и /ask, 200 токенов, без
// схемы) не меняется. Отправка идёт через общую точку send, поэтому заголовок LoggingHeader есть у каждого запроса.

// Message — реплика запроса (system, user или assistant).
type Message struct {
	Role    string
	Content string
}

// JSONSchema — схема ответа модели: Name (латиница, цифры, подчёркивание) и сама схема. Пусто — ответ свободным текстом.
type JSONSchema struct {
	Name   string
	Schema map[string]any
}

// ChatRequest — запрос чата.
type ChatRequest struct {
	// Model — модель этого запроса (gpt://<каталог>/<имя>); пусто — модель клиента.
	Model    string
	Messages []Message
	Schema   *JSONSchema
	// MaxTokens — предел выхода; обязателен (больше нуля).
	MaxTokens int
	// ClientData — в запросе есть данные клиента (результаты инструментов): в режиме planner клиент такой запрос не отправляет.
	ClientData bool
}

// ChatReply — ответ чата: текст первого варианта и расход токенов (0, если сервер не сообщил).
type ChatReply struct {
	Text             string
	PromptTokens     int
	CompletionTokens int
}

// Total — токены запроса и ответа вместе.
func (r ChatReply) Total() int { return r.PromptTokens + r.CompletionTokens }

type chatBody struct {
	Model          string        `json:"model"`
	Messages       []chatMessage `json:"messages"`
	Temperature    float64       `json:"temperature"`
	MaxTokens      int           `json:"max_tokens"`
	ResponseFormat *responseFmt  `json:"response_format,omitempty"`
}

type responseFmt struct {
	Type       string `json:"type"`
	JSONSchema struct {
		Name   string         `json:"name"`
		Schema map[string]any `json:"schema"`
	} `json:"json_schema"`
}

type chatReplyBody struct {
	Choices []struct {
		Message struct {
			Content string `json:"content"`
		} `json:"message"`
		FinishReason string `json:"finish_reason"`
	} `json:"choices"`
	Usage struct {
		PromptTokens     int `json:"prompt_tokens"`
		CompletionTokens int `json:"completion_tokens"`
	} `json:"usage"`
}

// Chat отправляет запрос чата. Ошибки те же, что у Formulate (ErrTimeout, ErrAuth, StatusError, ErrLength, ErrEmpty и так далее).
// Запрос с ClientData в режиме planner не уходит в сеть вообще (ErrDataNotAllowed).
func (c *Client) Chat(ctx context.Context, req ChatRequest) (ChatReply, error) {
	if req.ClientData && c.cfg.DataMode != DataModeFull {
		return ChatReply{}, ErrDataNotAllowed
	}
	if req.MaxTokens <= 0 || len(req.Messages) == 0 {
		return ChatReply{}, errors.New("llm: запрос чата без сообщений или без предела токенов")
	}
	model := req.Model
	if model == "" {
		model = c.cfg.Model
	}
	body := chatBody{Model: model, Temperature: 0, MaxTokens: req.MaxTokens}
	for _, m := range req.Messages {
		body.Messages = append(body.Messages, chatMessage(m))
	}
	if req.Schema != nil {
		rf := &responseFmt{Type: "json_schema"}
		rf.JSONSchema.Name, rf.JSONSchema.Schema = req.Schema.Name, req.Schema.Schema
		body.ResponseFormat = rf
	}
	payload, err := json.Marshal(body)
	if err != nil {
		return ChatReply{}, ErrBadResponse
	}
	resp, err := c.send(ctx, payload, nil)
	if err != nil {
		return ChatReply{}, err
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		return ChatReply{}, &StatusError{Status: resp.StatusCode, Code: errorCode(resp.Body)}
	}
	raw, err := io.ReadAll(io.LimitReader(resp.Body, maxResponseBytes+1))
	if err != nil {
		return ChatReply{}, transportError(err)
	}
	if len(raw) > maxResponseBytes {
		return ChatReply{}, ErrBadResponse
	}
	var parsed chatReplyBody
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return ChatReply{}, ErrBadResponse
	}
	if len(parsed.Choices) == 0 {
		return ChatReply{}, ErrNoChoices
	}
	reply := ChatReply{PromptTokens: parsed.Usage.PromptTokens, CompletionTokens: parsed.Usage.CompletionTokens}
	choice := parsed.Choices[0]
	if choice.FinishReason == "length" {
		return reply, ErrLength
	}
	if strings.TrimSpace(choice.Message.Content) == "" {
		return reply, ErrEmpty
	}
	reply.Text = choice.Message.Content
	return reply, nil
}
