package llm

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestRawReturnsStatusAndBodyForAnyStatus(t *testing.T) {
	for _, status := range []int{200, 400, 401, 404, 500} {
		srv, _ := serve(t, status, `{"x":"тело `+strings.Repeat("я", 5)+`"}`)
		got, err := newClient(t, srv.URL).Raw(context.Background(), map[string]any{"messages": []any{}}, nil)
		if err != nil || got.Status != status || !strings.Contains(string(got.Body), "тело") {
			t.Errorf("статус %d: %+v, %v", status, got, err)
		}
	}
}

func TestRawSendsTheFieldsHeadersAndKeyOnlyInAuthorization(t *testing.T) {
	srv, got := serve(t, 200, "{}")
	payload := map[string]any{
		"messages":        []any{map[string]any{"role": "user", "content": "привет"}},
		"tools":           []any{map[string]any{"type": "function"}},
		"response_format": map[string]any{"type": "json_schema"},
	}
	headers := map[string]string{"x-data-logging-enabled": "false"}
	if _, err := newClient(t, srv.URL).Raw(context.Background(), payload, headers); err != nil {
		t.Fatal(err)
	}
	got.mu.Lock()
	defer got.mu.Unlock()
	if got.header.Get("x-data-logging-enabled") != "false" {
		t.Errorf("заголовок логирования не ушёл: %v", got.header)
	}
	if got.header.Get("Authorization") != "Bearer "+testKey || got.header.Get("OpenAI-Project") != testProject {
		t.Errorf("заголовки авторизации: %v", got.header)
	}
	var sent map[string]any
	if err := json.Unmarshal(got.body, &sent); err != nil {
		t.Fatal(err)
	}
	for _, key := range []string{"tools", "response_format", "messages"} {
		if _, ok := sent[key]; !ok {
			t.Errorf("в теле нет поля %q: %s", key, got.body)
		}
	}
	if sent["model"] != testModel {
		t.Errorf("модель %v, ожидалась модель клиента", sent["model"])
	}
	if strings.Contains(string(got.body), testKey) {
		t.Errorf("ключ попал в тело запроса")
	}
}

func TestRawExplicitModelWins(t *testing.T) {
	srv, got := serve(t, 200, "{}")
	if _, err := newClient(t, srv.URL).Raw(context.Background(), map[string]any{"model": "gpt://other/aliceai-llm-flash"}, nil); err != nil {
		t.Fatal(err)
	}
	got.mu.Lock()
	defer got.mu.Unlock()
	if !strings.Contains(string(got.body), `"gpt://other/aliceai-llm-flash"`) {
		t.Errorf("модель из тела не сохранена: %s", got.body)
	}
}

func TestRawRefusesToOverrideTheClientsHeaders(t *testing.T) {
	for _, name := range []string{"Authorization", "authorization", "OpenAI-Project", "openai-project", "Content-Type", "CONTENT-TYPE"} {
		srv, got := serve(t, 200, "{}")
		_, err := newClient(t, srv.URL).Raw(context.Background(), map[string]any{}, map[string]string{name: "подмена"})
		if err == nil {
			t.Errorf("заголовок %q принят", name)
		}
		if got.hits != 0 {
			t.Errorf("заголовок %q: запрос ушёл на сервер", name)
		}
	}
}

func TestRawDoesNotFollowRedirects(t *testing.T) {
	target, targetGot := serve(t, 200, "{}")
	redirector := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, target.URL, http.StatusTemporaryRedirect)
	}))
	t.Cleanup(redirector.Close)
	got, err := newClient(t, redirector.URL).Raw(context.Background(), map[string]any{}, nil)
	if err != nil || got.Status != http.StatusTemporaryRedirect || targetGot.hits != 0 {
		t.Errorf("%+v, %v, запросов на адрес перенаправления: %d", got, err, targetGot.hits)
	}
}

func TestRawCapsTheBodyAndClassifiesTransportErrors(t *testing.T) {
	srv, _ := serve(t, 200, strings.Repeat("а", maxResponseBytes+500))
	got, err := newClient(t, srv.URL, func(c *Config) { c.Timeout = 10 * time.Second }).Raw(context.Background(), map[string]any{}, nil)
	if err != nil || len(got.Body) != maxResponseBytes {
		t.Errorf("длина тела %d, ошибка %v", len(got.Body), err)
	}

	slow := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		select {
		case <-time.After(400 * time.Millisecond):
		case <-r.Context().Done():
		}
	}))
	t.Cleanup(slow.Close)
	_, err = newClient(t, slow.URL, func(c *Config) { c.Timeout = 80 * time.Millisecond }).Raw(context.Background(), map[string]any{}, nil)
	if !errors.Is(err, ErrTimeout) {
		t.Errorf("таймаут: %v", err)
	}
	assertSafeError(t, "Raw", err, slow.URL)
}

func TestRedactRemovesTheKeyTheProjectAndModelFolders(t *testing.T) {
	c := newClient(t, "https://example.test/v1")
	in := "ошибка: ключ " + testKey + ", каталог " + testProject + ", модель gpt://" + testProject + "/aliceai-llm и gpt://b1gdruoy/aliceai-llm-flash; обычный текст"
	got := c.Redact(in)
	for _, secret := range []string{testKey, testProject, "b1gdruoy"} {
		if strings.Contains(got, secret) {
			t.Errorf("в тексте остался %q: %s", secret, got)
		}
	}
	if !strings.Contains(got, "gpt://[каталог]/aliceai-llm") || !strings.Contains(got, "обычный текст") {
		t.Errorf("лишнее удалено или каталог не помечен: %s", got)
	}
	// без идентификатора каталога замена пустой строки не портит текст
	noProject := newClient(t, "https://example.test/v1", func(c *Config) { c.Project = "" })
	if text := "без секретов"; noProject.Redact(text) != text {
		t.Errorf("текст изменён: %q", noProject.Redact(text))
	}
}
