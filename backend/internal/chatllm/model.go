package chatllm

import (
	"context"
	"errors"
)

// Модель для пакета: тонкий интерфейс над клиентом языковой модели (адаптер лежит в пакете llm), чтобы в тестах подставлять
// поддельную модель без сети.

// Message — реплика запроса.
type Message struct{ Role, Content string }

// Schema — схема ответа модели (JSON Schema).
type Schema struct {
	Name string
	Body map[string]any
}

// Request — запрос к модели. ClientData=true означает «в запросе есть результаты инструментов»: в режиме planner такой запрос
// клиент не отправляет, а сам сервис его и не собирает.
type Request struct {
	Model      string
	Messages   []Message
	Schema     *Schema
	MaxTokens  int
	ClientData bool
}

// Reply — ответ модели: текст и число израсходованных токенов (0, если провайдер не сообщил).
type Reply struct {
	Text   string
	Tokens int
}

// Model — клиент модели.
type Model interface {
	Chat(ctx context.Context, r Request) (Reply, error)
}

// ErrDataNotAllowed — запрос с данными клиента в режиме planner (клиент не отправляет).
var ErrDataNotAllowed = errors.New("chatllm: данные клиента в режиме planner не отправляются")
