package llm

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"regexp"
	"strings"
)

// RawResponse — ответ сервера как есть: статус и тело (не больше maxResponseBytes).
type RawResponse struct {
	Status int
	Body   []byte
}

// Raw отправляет произвольное тело Chat Completions и возвращает статус и тело ответа, в том числе для не-2xx. Нужен
// только инструментам проверки (cmd/asklive --chat-probe): посмотреть, принимает ли API поля `tools`, `response_format` и
// заголовок. Сервер его не использует. Защита та же, что у Formulate: ключ только в заголовке Authorization, без
// перенаправлений, системная TLS, общий таймаут и таймаут заголовков. Заголовки Authorization, OpenAI-Project и
// Content-Type переопределить нельзя. Тело ответа может содержать любые слова сервера: вызывающий печатает его только
// через Redact. Если "model" в теле нет, подставляется модель клиента.
func (c *Client) Raw(ctx context.Context, payload map[string]any, extraHeaders map[string]string) (RawResponse, error) {
	body := make(map[string]any, len(payload)+1)
	for k, v := range payload {
		body[k] = v
	}
	if _, ok := body["model"]; !ok {
		body["model"] = c.cfg.Model
	}
	raw, err := json.Marshal(body)
	if err != nil {
		return RawResponse{}, ErrBadResponse
	}
	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, c.endpoint, bytes.NewReader(raw))
	if err != nil {
		return RawResponse{}, ErrNetwork
	}
	for name, value := range extraHeaders {
		switch strings.ToLower(name) {
		case "authorization", "openai-project", "content-type":
			return RawResponse{}, errors.New("llm: этот заголовок задаёт клиент")
		}
		httpReq.Header.Set(name, value)
	}
	httpReq.Header.Set("Content-Type", "application/json")
	httpReq.Header.Set("Accept", "application/json")
	httpReq.Header.Set("Authorization", c.cfg.AuthScheme+" "+c.cfg.APIKey)
	if c.cfg.Project != "" {
		httpReq.Header.Set("OpenAI-Project", c.cfg.Project)
	}

	resp, err := c.http.Do(httpReq)
	if err != nil {
		return RawResponse{}, transportError(err)
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxResponseBytes+1))
	if err != nil {
		return RawResponse{}, transportError(err)
	}
	if len(data) > maxResponseBytes {
		data = data[:maxResponseBytes]
	}
	return RawResponse{Status: resp.StatusCode, Body: data}, nil
}

var modelURI = regexp.MustCompile(`gpt://[^/\s"'<>]+/`)

// Redact убирает из текста ключ, идентификатор каталога и каталог в адресах моделей (`gpt://<каталог>/…`): печатать текст
// ответа сервера можно только после этого.
func (c *Client) Redact(text string) string {
	for _, secret := range []string{c.cfg.APIKey, c.cfg.Project} {
		if secret != "" {
			text = strings.ReplaceAll(text, secret, "[скрыто]")
		}
	}
	return modelURI.ReplaceAllString(text, "gpt://[каталог]/")
}
