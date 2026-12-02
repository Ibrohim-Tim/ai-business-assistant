package llm

import (
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httptest"
	neturl "net/url"
	"os"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"
	"unicode"

	"assistant-backend/internal/config"
	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

const (
	testKey     = "СЕКРЕТНЫЙ-КЛЮЧ-xyz"
	testProject = "b1gtestfolder"
	testModel   = "gpt://b1gtestfolder/aliceai-llm"
)

var testRequest = insights.LLMRequest{
	System: "системная инструкция",
	User:   `{"rule":"runway","tone":"notice","base":"Денег хватит {days}.","keep":["{days}"]}`,
}

// captured — что сервер увидел в запросе.
type captured struct {
	mu     sync.Mutex
	method string
	path   string
	header http.Header
	body   []byte
	hits   int
}

func (c *captured) record(r *http.Request) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.method, c.path, c.header = r.Method, r.URL.Path, r.Header.Clone()
	c.body, _ = io.ReadAll(r.Body)
	c.hits++
}

func okBody(content, finish string) string {
	b, _ := json.Marshal(map[string]any{
		"choices": []any{map[string]any{"message": map[string]any{"role": "assistant", "content": content}, "finish_reason": finish}},
	})
	return string(b)
}

func newClient(t *testing.T, baseURL string, mutate ...func(*Config)) *Client {
	t.Helper()
	cfg := Config{BaseURL: baseURL, APIKey: testKey, Model: testModel, Project: testProject, Timeout: 2 * time.Second}
	for _, m := range mutate {
		m(&cfg)
	}
	c, err := New(cfg)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	return c
}

// serve поднимает сервер, который записывает запрос и отвечает заданным статусом и телом.
func serve(t *testing.T, status int, body string) (*httptest.Server, *captured) {
	t.Helper()
	got := &captured{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got.record(r)
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		_, _ = io.WriteString(w, body)
	}))
	t.Cleanup(srv.Close)
	return srv, got
}

// assertSafeError: в ошибке нет ключа, тел запроса и ответа.
func assertSafeError(t *testing.T, name string, err error, forbidden ...string) {
	t.Helper()
	if err == nil {
		t.Errorf("%s: ожидалась ошибка", name)
		return
	}
	text := err.Error()
	for _, bad := range append([]string{testKey, testRequest.System, testRequest.User, "gpt://"}, forbidden...) {
		if strings.Contains(text, bad) {
			t.Errorf("%s: в тексте ошибки %q есть %q", name, text, bad)
		}
	}
}

// --- успех, запрос и заголовки ---

func TestFormulateSuccessAndRequestShape(t *testing.T) {
	srv, got := serve(t, 200, okBody("Готовая формулировка {days}.", "stop"))
	c := newClient(t, srv.URL+"/v1")

	text, err := c.Formulate(context.Background(), testRequest)
	if err != nil || text != "Готовая формулировка {days}." {
		t.Fatalf("результат %q, ошибка %v", text, err)
	}
	if got.method != "POST" || got.path != "/v1/chat/completions" {
		t.Errorf("запрос %s %s", got.method, got.path)
	}
	for header, want := range map[string]string{
		"Authorization":  "Bearer " + testKey,
		"OpenAI-Project": testProject,
		"Content-Type":   "application/json",
	} {
		if v := got.header.Get(header); v != want {
			t.Errorf("заголовок %s = %q, ожидалось %q", header, v, want)
		}
	}

	// В теле ровно четыре поля: model, messages, temperature, max_tokens.
	var body map[string]json.RawMessage
	if err := json.Unmarshal(got.body, &body); err != nil {
		t.Fatalf("тело запроса: %v", err)
	}
	if len(body) != 4 {
		t.Errorf("в теле запроса %d полей, ожидалось 4: %s", len(body), got.body)
	}
	for _, field := range []string{"model", "messages", "temperature", "max_tokens"} {
		if _, ok := body[field]; !ok {
			t.Errorf("в теле запроса нет поля %s: %s", field, got.body)
		}
	}
	var parsed struct {
		Model       string
		Messages    []struct{ Role, Content string }
		Temperature float64
		MaxTokens   int `json:"max_tokens"`
	}
	_ = json.Unmarshal(got.body, &parsed)
	if parsed.Model != testModel || parsed.Temperature != 0 || parsed.MaxTokens != 200 {
		t.Errorf("значения полей: %+v", parsed)
	}
	if len(parsed.Messages) != 2 ||
		parsed.Messages[0].Role != "system" || parsed.Messages[0].Content != testRequest.System ||
		parsed.Messages[1].Role != "user" || parsed.Messages[1].Content != testRequest.User {
		t.Errorf("сообщения: %+v", parsed.Messages)
	}
}

func TestAuthSchemeAndProjectHeader(t *testing.T) {
	srv, got := serve(t, 200, okBody("ок", "stop"))

	c := newClient(t, srv.URL, func(c *Config) { c.AuthScheme = AuthAPIKey })
	if _, err := c.Formulate(context.Background(), testRequest); err != nil {
		t.Fatal(err)
	}
	if v := got.header.Get("Authorization"); v != "Api-Key "+testKey {
		t.Errorf("Authorization = %q", v)
	}

	// Без проекта (Ollama) заголовка OpenAI-Project нет вовсе.
	c = newClient(t, srv.URL, func(c *Config) { c.Project = "" })
	if _, err := c.Formulate(context.Background(), testRequest); err != nil {
		t.Fatal(err)
	}
	if len(got.header.Values("OpenAI-Project")) != 0 {
		t.Errorf("заголовок OpenAI-Project не должен отправляться: %v", got.header)
	}
	if v := got.header.Get("Authorization"); v != "Bearer "+testKey {
		t.Errorf("схема по умолчанию: %q", v)
	}
}

func TestBaseURLWithTrailingSlash(t *testing.T) {
	srv, got := serve(t, 200, okBody("ок", "stop"))
	if _, err := newClient(t, srv.URL+"/v1/").Formulate(context.Background(), testRequest); err != nil {
		t.Fatal(err)
	}
	if got.path != "/v1/chat/completions" {
		t.Errorf("путь %q", got.path)
	}
}

// --- ошибки ---

func TestNon2xxIsAStatusErrorWithoutBodies(t *testing.T) {
	const secretMessage = "МОЙ-ПРИВАТНЫЙ-ТЕКСТ-ОШИБКИ"
	cases := []struct {
		name       string
		status     int
		body       string
		wantStatus int
		wantCode   string
	}{
		{"401 с кодом", 401, `{"error":{"message":"` + secretMessage + `","type":"auth","code":"invalid_api_key"}}`, 401, "invalid_api_key"},
		{"429 с числовым кодом", 429, `{"code":8,"message":"` + secretMessage + `"}`, 429, "8"},
		{"500 с html", 500, "<html>" + secretMessage + "</html>", 500, ""},
		{"400 с небезопасным кодом", 400, `{"error":{"code":"ключ: ` + testKey + `","message":"` + secretMessage + `"}}`, 400, ""},
		{"404 пусто", 404, "", 404, ""},
	}
	for _, c := range cases {
		srv, _ := serve(t, c.status, c.body)
		_, err := newClient(t, srv.URL).Formulate(context.Background(), testRequest)
		var se *StatusError
		if !errors.As(err, &se) || se.Status != c.wantStatus || se.Code != c.wantCode {
			t.Errorf("%s: ошибка %v", c.name, err)
			continue
		}
		assertSafeError(t, c.name, err, secretMessage, "<html>")
	}
}

// 401 и 403 — отдельная ошибка ErrAuth: не таймаут и не сетевой сбой; текст без ключа, без тела и без запроса.
func TestAuthRefusalIsASeparateError(t *testing.T) {
	const secretMessage = "МОЙ-ПРИВАТНЫЙ-ТЕКСТ-ОТКАЗА"
	for _, status := range []int{401, 403} {
		for _, body := range []string{
			`{"error":{"message":"` + secretMessage + `","code":"invalid_api_key"}}`,
			`{"error":{"code":"ключ: ` + testKey + `","message":"` + secretMessage + `"}}`, // небезопасный код не показывается
			"",
		} {
			name := fmt.Sprintf("статус %d, тело %.20q", status, body)
			srv, _ := serve(t, status, body)
			_, err := newClient(t, srv.URL).Formulate(context.Background(), testRequest)
			if !errors.Is(err, ErrAuth) {
				t.Errorf("%s: ошибка %v не относится к ErrAuth", name, err)
				continue
			}
			if errors.Is(err, ErrTimeout) || errors.Is(err, ErrNetwork) || errors.Is(err, ErrBadResponse) {
				t.Errorf("%s: отказ авторизации принят за другую ошибку: %v", name, err)
			}
			var se *StatusError
			if !errors.As(err, &se) || se.Status != status {
				t.Errorf("%s: нет StatusError со статусом %d: %v", name, status, err)
			}
			if !strings.Contains(err.Error(), ErrAuth.Error()) || !strings.Contains(err.Error(), fmt.Sprint(status)) {
				t.Errorf("%s: текст ошибки %q не называет причину и статус", name, err.Error())
			}
			assertSafeError(t, name, err, secretMessage)
		}
	}
}

// Остальные статусы не становятся ErrAuth.
func TestOnlyTheAuthStatusesAreAuthErrors(t *testing.T) {
	for _, status := range []int{400, 402, 404, 407, 408, 429, 500, 502, 503, 307} {
		srv, _ := serve(t, status, "")
		_, err := newClient(t, srv.URL).Formulate(context.Background(), testRequest)
		var se *StatusError
		if !errors.As(err, &se) || se.Status != status {
			t.Errorf("статус %d: %v", status, err)
			continue
		}
		if errors.Is(err, ErrAuth) {
			t.Errorf("статус %d принят за отказ авторизации: %v", status, err)
		}
	}
}

// Быстрый 401 при коротком таймауте клиента остаётся отказом авторизации, а не «превышено время ожидания».
func TestFastAuthRefusalIsNotATimeout(t *testing.T) {
	srv, _ := serve(t, 401, `{"error":{"code":"invalid_api_key"}}`)
	started := time.Now()
	_, err := newClient(t, srv.URL, func(c *Config) { c.Timeout = 300 * time.Millisecond }).Formulate(context.Background(), testRequest)
	if !errors.Is(err, ErrAuth) || errors.Is(err, ErrTimeout) || time.Since(started) > 250*time.Millisecond {
		t.Errorf("быстрый 401: %v за %v", err, time.Since(started))
	}
}

// Ожидание заголовков ответа короче общего таймаута: сервер, который молчит, даёт ErrTimeout вскоре
// после HeaderTimeout, а не после общего Timeout. Тот же медленный 401 остаётся таймаутом: ответа в срок
// нет, и это известный предел клиента (провайдер отвечает на неверный ключ через десятки секунд).
func TestHeaderTimeoutIsShorterThanTheTotalTimeout(t *testing.T) {
	for _, status := range []int{200, 401} {
		status := status
		slow := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			select {
			case <-time.After(600 * time.Millisecond):
			case <-r.Context().Done():
				return
			}
			w.WriteHeader(status)
			_, _ = w.Write([]byte(okBody("ок", "stop")))
		}))
		t.Cleanup(slow.Close)

		started := time.Now()
		_, err := newClient(t, slow.URL, func(c *Config) {
			c.Timeout = 5 * time.Second
			c.HeaderTimeout = 80 * time.Millisecond
		}).Formulate(context.Background(), testRequest)
		took := time.Since(started)
		if !errors.Is(err, ErrTimeout) || errors.Is(err, ErrAuth) || took > 400*time.Millisecond {
			t.Errorf("статус %d: молчащий сервер: %v за %v", status, err, took)
		}
		assertSafeError(t, "заголовки", err, slow.URL)
	}
}

// Срок ожидания заголовков: по умолчанию 8 с, настраивается, но не больше общего таймаута.
func TestHeaderTimeoutValue(t *testing.T) {
	cases := []struct {
		name                     string
		timeout, header, wantHdr time.Duration
	}{
		{"по умолчанию", 15 * time.Second, 0, 8 * time.Second},
		{"общий таймаут короче умолчания", 3 * time.Second, 0, 3 * time.Second},
		{"задан", 15 * time.Second, time.Second, time.Second},
		{"больше общего", 15 * time.Second, 20 * time.Second, 15 * time.Second},
	}
	for _, c := range cases {
		client := newClient(t, "https://example.test/v1", func(cfg *Config) {
			cfg.Timeout, cfg.HeaderTimeout = c.timeout, c.header
		})
		got := baseTransport(client).ResponseHeaderTimeout
		if got != c.wantHdr {
			t.Errorf("%s: ResponseHeaderTimeout %v, ожидалось %v", c.name, got, c.wantHdr)
		}
	}
}

func TestBadResponses(t *testing.T) {
	huge := `{"choices":[{"message":{"content":"` + strings.Repeat("а", maxResponseBytes) + `"}}]}`
	cases := []struct {
		name string
		body string
		want error
	}{
		{"пустой content", okBody("", "stop"), ErrEmpty},
		{"content из пробелов", okBody("  \n\t ", "stop"), ErrEmpty},
		{"content null", `{"choices":[{"message":{"content":null},"finish_reason":"stop"}]}`, ErrEmpty},
		{"нет content", `{"choices":[{"message":{},"finish_reason":"stop"}]}`, ErrEmpty},
		{"нет choices", `{"choices":[]}`, ErrNoChoices},
		{"поля choices нет", `{"id":"x"}`, ErrNoChoices},
		{"оборван по длине", okBody("Начало формулировки без конца", "length"), ErrLength},
		{"оборван и пустой", okBody("", "length"), ErrLength},
		{"не JSON", "это не JSON, а секретный текст", ErrBadResponse},
		{"content не строка", `{"choices":[{"message":{"content":["a"]}}]}`, ErrBadResponse},
		{"слишком большой ответ", huge, ErrBadResponse},
		// Валидный JSON, за которым идёт мегабайт пробелов: без проверки размера
		// такой ответ принялся бы, обрезанный JSON ошибкой был бы сам по себе.
		{"валидный JSON и лишний мегабайт", okBody("ок", "stop") + strings.Repeat(" ", maxResponseBytes), ErrBadResponse},
	}
	for _, c := range cases {
		srv, _ := serve(t, 200, c.body)
		_, err := newClient(t, srv.URL, func(cfg *Config) { cfg.Timeout = 10 * time.Second }).Formulate(context.Background(), testRequest)
		if !errors.Is(err, c.want) {
			t.Errorf("%s: ошибка %v, ожидалась %v", c.name, err, c.want)
			continue
		}
		assertSafeError(t, c.name, err, "секретный текст", "Начало формулировки")
	}

	// Другие причины остановки сами по себе ошибкой не являются.
	for _, finish := range []string{"stop", "", "content_filter"} {
		srv, _ := serve(t, 200, okBody("ок", finish))
		if text, err := newClient(t, srv.URL).Formulate(context.Background(), testRequest); err != nil || text != "ок" {
			t.Errorf("finish_reason=%q: %q, %v", finish, text, err)
		}
	}
}

func TestTimeoutAndCancel(t *testing.T) {
	slow := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		select {
		case <-time.After(400 * time.Millisecond):
		case <-r.Context().Done():
		}
	}))
	t.Cleanup(slow.Close)

	started := time.Now()
	_, err := newClient(t, slow.URL, func(c *Config) { c.Timeout = 80 * time.Millisecond }).Formulate(context.Background(), testRequest)
	if !errors.Is(err, ErrTimeout) || time.Since(started) > time.Second {
		t.Errorf("таймаут клиента: %v за %v", err, time.Since(started))
	}
	assertSafeError(t, "таймаут", err, slow.URL)

	// Дедлайн контекста вызывающего тоже таймаут, явная отмена — отмена.
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Millisecond)
	defer cancel()
	_, err = newClient(t, slow.URL).Formulate(ctx, testRequest)
	if !errors.Is(err, ErrTimeout) {
		t.Errorf("дедлайн контекста: %v", err)
	}
	ctx2, cancel2 := context.WithCancel(context.Background())
	go func() { time.Sleep(60 * time.Millisecond); cancel2() }()
	_, err = newClient(t, slow.URL).Formulate(ctx2, testRequest)
	if !errors.Is(err, ErrCanceled) {
		t.Errorf("отмена: %v", err)
	}
}

func TestNetworkErrorHidesTheAddress(t *testing.T) {
	srv := httptest.NewServer(http.NotFoundHandler())
	url := srv.URL
	srv.Close() // порт больше никто не слушает
	_, err := newClient(t, url).Formulate(context.Background(), testRequest)
	if !errors.Is(err, ErrConnRefused) || !errors.Is(err, ErrNetwork) {
		t.Fatalf("ошибка %v, ожидался отказ в соединении", err)
	}
	assertSafeError(t, "сеть", err, url, "127.0.0.1")
}

// Редиректы не выполняются: ключ не уходит на другой адрес.
func TestRedirectIsNotFollowed(t *testing.T) {
	target, targetGot := serve(t, 200, okBody("ок", "stop"))
	redirector := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, target.URL+"/v1/chat/completions", http.StatusTemporaryRedirect)
	}))
	t.Cleanup(redirector.Close)

	_, err := newClient(t, redirector.URL).Formulate(context.Background(), testRequest)
	var se *StatusError
	if !errors.As(err, &se) || se.Status != http.StatusTemporaryRedirect {
		t.Errorf("ошибка %v", err)
	}
	if targetGot.hits != 0 {
		t.Errorf("на адрес перенаправления ушло %d запросов с ключом", targetGot.hits)
	}
}

// --- TLS ---

// Системная проверка сертификатов: самоподписанный сервер не принимается, а в
// транспорте нет InsecureSkipVerify.
func TestTLSUsesSystemVerification(t *testing.T) {
	tlsSrv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, okBody("ок", "stop"))
	}))
	t.Cleanup(tlsSrv.Close)

	c := newClient(t, tlsSrv.URL)
	if tr := baseTransport(c); tr == nil || (tr.TLSClientConfig != nil && tr.TLSClientConfig.InsecureSkipVerify) {
		t.Fatalf("транспорт клиента: %#v", c.http.Transport)
	}
	if _, err := c.Formulate(context.Background(), testRequest); !errors.Is(err, ErrTLS) {
		t.Errorf("сертификат тестового сервера не должен приниматься системой: %v", err)
	}

	// С доверенным сертификатом тот же сервер работает: дело именно в проверке.
	c.http = tlsSrv.Client()
	if text, err := c.Formulate(context.Background(), testRequest); err != nil || text != "ок" {
		t.Errorf("доверенный сертификат: %q, %v", text, err)
	}
}

// --- правило про http ---

func TestCheckBaseURL(t *testing.T) {
	accept := []string{
		"https://ai.api.cloud.yandex.net/v1", "https://example.com", "https://8.8.8.8/v1",
		"http://127.0.0.1:11434/v1", "http://127.5.4.3", "http://localhost:11434/v1", "http://LOCALHOST/v1", "http://[::1]:8080/v1",
		"http://10.0.0.5/v1", "http://10.255.255.255", "http://192.168.1.5:8000/v1",
		"http://172.16.0.1", "http://172.20.1.1", "http://172.31.255.255",
	}
	for _, u := range accept {
		if err := CheckBaseURL(u); err != nil {
			t.Errorf("%s: ожидалось разрешено, ошибка %v", u, err)
		}
	}
	reject := []string{
		"http://example.com/v1", "http://ai.api.cloud.yandex.net/v1", "http://8.8.8.8", "http://11.0.0.1",
		"http://172.15.255.255", "http://172.32.0.1", "http://192.169.0.1", "http://192.167.0.1", "http://9.255.255.255",
		"http://169.254.169.254/v1", "http://[fc00::1]/v1", "http://[2001:db8::1]/v1", "http://home.local/v1",
		"ftp://127.0.0.1", "ws://127.0.0.1", "127.0.0.1:11434/v1", "", "https://", "http://",
		"https://user:pass@example.com/v1", "https://example.com/v1?key=1", "https://example.com/v1#frag", "https://example.com/v1?",
		"not a url",
	}
	for _, u := range reject {
		if err := CheckBaseURL(u); err == nil {
			t.Errorf("%s: ожидалась ошибка", u)
		}
	}
	// Текст ошибки не повторяет адрес: в нём могут быть учётные данные.
	if err := CheckBaseURL("https://user:SECRETPASS@example.com/v1"); err == nil || strings.Contains(err.Error(), "SECRETPASS") {
		t.Errorf("ошибка выдаёт пароль из адреса: %v", err)
	}
}

func TestNewValidatesTheConfig(t *testing.T) {
	good := Config{BaseURL: "https://ai.api.cloud.yandex.net/v1", APIKey: "k", Model: "m", Timeout: time.Second}
	if _, err := New(good); err != nil {
		t.Fatalf("корректный конфиг: %v", err)
	}
	for name, mutate := range map[string]func(*Config){
		"нет ключа":       func(c *Config) { c.APIKey = "" },
		"нет модели":      func(c *Config) { c.Model = "" },
		"нулевой таймаут": func(c *Config) { c.Timeout = 0 },
		"плохая схема":    func(c *Config) { c.AuthScheme = "Basic" },
		"http в интернет": func(c *Config) { c.BaseURL = "http://example.com/v1" },
		"плохой адрес":    func(c *Config) { c.BaseURL = "ftp://x" },
	} {
		cfg := good
		mutate(&cfg)
		if _, err := New(cfg); err == nil {
			t.Errorf("%s: ожидалась ошибка", name)
		}
	}
}

func TestConfigNeverPrintsTheKey(t *testing.T) {
	cfg := Config{BaseURL: "https://x.test/v1", APIKey: testKey, Model: "m", Timeout: time.Second}
	for _, out := range []string{cfg.String(), cfg.GoString()} {
		if strings.Contains(out, testKey) || !strings.Contains(out, "***") {
			t.Errorf("печать конфигурации: %s", out)
		}
	}
}

// Ключ не попадает в печать ни одним fmt-глаголом: ни у Config, ни у самого клиента
// (fmt печатает приватные поля рефлексией, не вызывая String, поэтому клиенту нужны
// свои String и GoString), ни у клиента внутри интерфейса и вложенной структуры.
func TestKeyIsNeverPrintedByFmt(t *testing.T) {
	cfg := Config{BaseURL: "https://x.test/v1", APIKey: testKey, Model: "m", Timeout: time.Second}
	client, err := New(cfg)
	if err != nil {
		t.Fatal(err)
	}
	var viaInterface insights.Formulator = client
	wrapped := struct{ C *Client }{client}

	values := map[string]any{"Config": cfg, "*Config": &cfg, "*Client": client, "Formulator": viaInterface, "struct{*Client}": wrapped}
	for name, v := range values {
		for _, verb := range []string{"%v", "%+v", "%#v", "%s"} {
			if out := fmt.Sprintf(verb, v); strings.Contains(out, testKey) {
				t.Errorf("%s %s: ключ попал в печать: %s", name, verb, out)
			}
		}
	}
	stringer, ok := any(client).(fmt.Stringer)
	if !ok {
		t.Fatal("у *Client нет String")
	}
	if out := stringer.String(); !strings.Contains(out, "***") || !strings.Contains(out, "x.test") {
		t.Errorf("печать клиента: %s", out)
	}
}

// --- подключение к окружению ---

func TestFromConfig(t *testing.T) {
	// Выключена: возвращается именно nil-интерфейс, иначе Narrator не перешёл бы в режим шаблонов.
	f, err := FromConfig(config.LLMConfig{Provider: config.ProviderNone, APIKey: "k"})
	if err != nil || f != nil {
		t.Errorf("none: %v, %v", f, err)
	}
	f, err = FromConfig(config.LLMConfig{Provider: config.ProviderOpenAICompat})
	if err != nil || f != nil {
		t.Errorf("без ключа: %v, %v", f, err)
	}

	f, err = FromConfig(config.LLMConfig{
		Provider: config.ProviderOpenAICompat, APIKey: "k", BaseURL: "https://ai.api.cloud.yandex.net/v1",
		Model: "m", AuthScheme: "Api-Key", Timeout: time.Second,
	})
	if err != nil || f == nil {
		t.Fatalf("включена: %v, %v", f, err)
	}
	if c := f.(*Client); c.cfg.AuthScheme != AuthAPIKey || c.endpoint != "https://ai.api.cloud.yandex.net/v1/chat/completions" {
		t.Errorf("клиент: %+v", c)
	}

	if _, err := FromConfig(config.LLMConfig{Provider: config.ProviderOpenAICompat, APIKey: "k", BaseURL: "http://example.com/v1", Model: "m", Timeout: time.Second}); err == nil {
		t.Error("http в интернет должен отвергаться при создании клиента")
	}
}

// --- вместе с Narrator: что реально уходит по сети ---

func TestNarratorOverTheWire(t *testing.T) {
	const name = "Яблонеград"
	srv, got := serve(t, 200, okBody("{counterparty} не платит уже {days}, а это {amount} просрочки.", "stop"))
	narrator := insights.NewNarrator(newClient(t, srv.URL+"/v1"))

	asOf := reports.Date(time.Date(2026, time.September, 15, 0, 0, 0, 0, time.UTC))
	flag := insights.NewFlag(insights.RuleReceivableOverdue, insights.TierOver60, name, 64_000_000,
		insights.ReceivableOverdueFacts{AmountKopecks: 64_000_000, MaxDaysOverdue: 62, InvoicesCount: 1})
	card := narrator.Card(context.Background(), insights.Evaluation{AsOf: &asOf, Chosen: &flag})

	if card.Source != insights.SourceLLM || !strings.Contains(card.Main, name) || !strings.Contains(card.Main, "62") {
		t.Fatalf("карточка: %+v", card)
	}

	// По сети ушли смысл и шаблон: ни имени, ни сумм, ни чисел в сообщениях.
	var sent struct {
		Messages []struct{ Content string }
	}
	if err := json.Unmarshal(got.body, &sent); err != nil || len(sent.Messages) != 2 {
		t.Fatalf("тело запроса: %s", got.body)
	}
	for _, m := range sent.Messages {
		if strings.Contains(m.Content, name) {
			t.Errorf("в сообщении имя клиента: %s", m.Content)
		}
		for _, r := range m.Content {
			if unicode.IsDigit(r) {
				t.Errorf("в сообщении цифра: %s", m.Content)
				break
			}
		}
	}
}

// Сбой сети и ответа не ломает карточку: шаблон, и в лог не попадают ключ и тела.
func TestNarratorFallsBackWhenTheServiceFails(t *testing.T) {
	var buf bytes.Buffer
	log.SetOutput(&buf)
	t.Cleanup(func() { log.SetOutput(os.Stderr) })

	const secretBody = "ТЕЛО-ОТВЕТА-С-СЕКРЕТОМ"
	srv, _ := serve(t, 401, `{"error":{"code":"invalid_api_key","message":"`+secretBody+`"}}`)
	narrator := insights.NewNarrator(newClient(t, srv.URL))

	asOf := reports.Date(time.Date(2026, time.September, 15, 0, 0, 0, 0, time.UTC))
	flag := insights.NewFlag(insights.RuleReceivableOverdue, insights.TierOver60, "ООО «Тест»", 1,
		insights.ReceivableOverdueFacts{AmountKopecks: 64_000_000, MaxDaysOverdue: 62, InvoicesCount: 1})
	card := narrator.Card(context.Background(), insights.Evaluation{AsOf: &asOf, Chosen: &flag})

	if card.Source != insights.SourceTemplate || !strings.Contains(card.Main, "ООО «Тест»") {
		t.Errorf("карточка при сбое: %+v", card)
	}
	logged := buf.String()
	if !strings.Contains(logged, "401") || strings.Contains(logged, testKey) || strings.Contains(logged, secretBody) || strings.Contains(logged, "gpt://") {
		t.Errorf("лог при сбое: %q", logged)
	}
}

// Отказ авторизации не ломает карточку: шаблон, а в логе причина названа прямо (ключ или доступ не приняты, статус),
// без ключа и без тела ответа.
func TestNarratorLogNamesTheAuthRefusal(t *testing.T) {
	var buf bytes.Buffer
	log.SetOutput(&buf)
	t.Cleanup(func() { log.SetOutput(os.Stderr) })

	const secretBody = "ТЕЛО-ОТКАЗА-С-СЕКРЕТОМ"
	for _, status := range []int{401, 403} {
		buf.Reset()
		srv, _ := serve(t, status, `{"error":{"code":"invalid_api_key","message":"`+secretBody+`"}}`)
		narrator := insights.NewNarrator(newClient(t, srv.URL))
		asOf := reports.Date(time.Date(2026, time.September, 15, 0, 0, 0, 0, time.UTC))
		flag := insights.NewFlag(insights.RuleReceivableOverdue, insights.TierOver60, "ООО «Тест»", 1,
			insights.ReceivableOverdueFacts{AmountKopecks: 64_000_000, MaxDaysOverdue: 62, InvoicesCount: 1})
		card := narrator.Card(context.Background(), insights.Evaluation{AsOf: &asOf, Chosen: &flag})

		logged := buf.String()
		if card.Source != insights.SourceTemplate || !strings.Contains(card.Main, "ООО «Тест»") {
			t.Errorf("статус %d: карточка %+v", status, card)
		}
		if !strings.Contains(logged, ErrAuth.Error()) || !strings.Contains(logged, fmt.Sprint(status)) ||
			strings.Contains(logged, "превышено время") || strings.Contains(logged, testKey) || strings.Contains(logged, secretBody) {
			t.Errorf("статус %d: лог %q", status, logged)
		}
	}
}

// --- подвиды сетевой ошибки ---

// netSubtypes — все подвиды; ни один не равен общему классу и не вложен в другой.
var netSubtypes = []error{ErrDNS, ErrConnRefused, ErrTLS, ErrConnReset}

// assertSubtype: ошибка относится к классу ErrNetwork и ровно к одному подвиду
// (want == nil — «прочее»: класс есть, подвида нет).
func assertSubtype(t *testing.T, name string, got, want error) {
	t.Helper()
	if !errors.Is(got, ErrNetwork) {
		t.Errorf("%s: %v не относится к классу ErrNetwork", name, got)
		return
	}
	for _, sub := range netSubtypes {
		if is := errors.Is(got, sub); is != (sub == want) {
			t.Errorf("%s: errors.Is(%q, %q) = %v", name, got, sub, is)
		}
	}
}

// Классификация идёт по типам ошибок, а не по тексту: на входе синтетические
// ошибки с типами, как их отдаёт настоящий http.Client (внутри url.Error), с
// текстами, которые подсказали бы другую причину.
func TestTransportErrorSubtypes(t *testing.T) {
	wrap := func(inner error) error {
		return &neturl.Error{Op: "Post", URL: "https://secret-host.example/v1/chat/completions", Err: inner}
	}
	op := func(inner error) error { return &net.OpError{Op: "dial", Net: "tcp", Err: inner} }
	sys := func(call string, errno syscall.Errno) error { return &os.SyscallError{Syscall: call, Err: errno} }

	cases := []struct {
		name string
		err  error
		want error // nil — «прочее»
	}{
		{"dns: хост не найден", wrap(op(&net.DNSError{Err: "no such host", Name: "secret-host.example", IsNotFound: true})), ErrDNS},
		{"dns: временный сбой", wrap(op(&net.DNSError{Err: "server misbehaving", Name: "secret-host.example", IsTemporary: true})), ErrDNS},
		{"отказ в соединении", wrap(op(sys("connect", syscall.ECONNREFUSED))), ErrConnRefused},
		{"tls: неизвестный центр сертификации", wrap(&tls.CertificateVerificationError{Err: x509.UnknownAuthorityError{}}), ErrTLS},
		{"tls: имя хоста не совпало", wrap(&tls.CertificateVerificationError{Err: x509.HostnameError{Host: "secret-host.example"}}), ErrTLS},
		{"tls: сертификат просрочен", wrap(x509.CertificateInvalidError{Reason: x509.Expired}), ErrTLS},
		// Те же ошибки без обёртки CertificateVerificationError: у каждого типа своя ветка.
		// Проверка сертификата не прошла по причине, которой нет в нашем списке типов.
		{"tls: проверка сертификата, иная причина", wrap(&tls.CertificateVerificationError{Err: errors.New("причина вне списка")}), ErrTLS},
		{"tls: голый неизвестный центр", wrap(x509.UnknownAuthorityError{}), ErrTLS},
		{"tls: голое несовпадение имени", wrap(x509.HostnameError{Host: "secret-host.example"}), ErrTLS},
		{"tls: оповещение от сервера", wrap(op(tls.AlertError(42))), ErrTLS},
		{"tls: ответ не по протоколу TLS", wrap(tls.RecordHeaderError{Msg: "first record does not look like a TLS handshake"}), ErrTLS},
		{"сброс соединения", wrap(op(sys("read", syscall.ECONNRESET))), ErrConnReset},
		{"обрыв соединения при записи", wrap(op(sys("write", syscall.EPIPE))), ErrConnReset},
		{"соединение прервано", wrap(op(sys("read", syscall.ECONNABORTED))), ErrConnReset},
		{"закрыто без ответа (EOF)", wrap(io.EOF), ErrConnReset},
		{"обрыв тела (unexpected EOF)", io.ErrUnexpectedEOF, ErrConnReset},
		{"сеть недоступна: прочее", wrap(op(sys("connect", syscall.ENETUNREACH))), nil},
		{"хост недоступен: прочее", wrap(op(sys("connect", syscall.EHOSTUNREACH))), nil},
		{"неизвестная ошибка: прочее", wrap(errors.New("что-то совсем другое")), nil},
		// Текст не используется: слова про DNS в обычной ошибке не делают её DNS-ошибкой.
		{"текст про dns без типа: прочее", wrap(errors.New("lookup secret-host.example: no such host")), nil},
		{"текст про отказ без типа: прочее", wrap(errors.New("dial tcp 10.0.0.1:443: connect: connection refused")), nil},
	}
	for _, c := range cases {
		got := transportError(c.err)
		assertSubtype(t, c.name, got, c.want)
		assertSafeError(t, c.name, got, "secret-host", "dial", "lookup", "tcp", "10.0.0.1", "no such host", "connection refused")
	}

	// Отмена и таймаут идут раньше подвидов: таймаут DNS остаётся таймаутом.
	if got := transportError(wrap(op(&net.DNSError{Err: "i/o timeout", Name: "secret-host.example", IsTimeout: true}))); !errors.Is(got, ErrTimeout) || errors.Is(got, ErrNetwork) {
		t.Errorf("таймаут DNS: %v", got)
	}
	if got := transportError(wrap(context.Canceled)); !errors.Is(got, ErrCanceled) || errors.Is(got, ErrNetwork) {
		t.Errorf("отмена: %v", got)
	}
}

// Подвиды на настоящих сбоях сети. Ни в одном тексте нет адреса сервера, порта и
// слов исходной ошибки Go.
func TestRealNetworkFailuresAreClassifiedWithoutTheAddress(t *testing.T) {
	forbidden := []string{"127.0.0.1", "localhost", "dial", "lookup", "tcp", "connect:", "EOF", "refused"}

	// Порт, на котором никто не слушает.
	closed := httptest.NewServer(http.NotFoundHandler())
	closedURL := closed.URL
	closed.Close()

	// Сервер, закрывающий соединение без ответа.
	hangup := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		conn, _, _ := w.(http.Hijacker).Hijack()
		conn.Close()
	}))
	t.Cleanup(hangup.Close)

	// Сервер, обрывающий тело ответа 200 на середине.
	truncated := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Length", "1000")
		w.WriteHeader(http.StatusOK)
		_, _ = io.WriteString(w, `{"choices":[`)
	}))
	t.Cleanup(truncated.Close)

	// Сервер с сертификатом, которому системные корни не доверяют.
	selfSigned := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {}))
	t.Cleanup(selfSigned.Close)

	cases := []struct {
		name string
		url  string
		want error
	}{
		{"порт закрыт", closedURL, ErrConnRefused},
		{"закрыто без ответа", hangup.URL, ErrConnReset},
		{"тело оборвано", truncated.URL, ErrConnReset},
		{"сертификат не принят", selfSigned.URL, ErrTLS},
		// .invalid зарезервирован и никогда не разрешается; без сети результат может быть и таймаутом.
		{"имя не найдено", "https://secret-host.invalid", ErrDNS},
	}
	for _, c := range cases {
		client := newClient(t, c.url, func(cfg *Config) { cfg.Timeout = 3 * time.Second })
		_, err := client.Formulate(context.Background(), testRequest)
		if c.want == ErrDNS && errors.Is(err, ErrTimeout) {
			t.Logf("%s: в окружении нет DNS, получен таймаут вместо DNS-ошибки; случай проверен синтетически", c.name)
			continue
		}
		assertSubtype(t, c.name, err, c.want)
		assertSafeError(t, c.name, err, append(forbidden, "secret-host", "invalid")...)
	}
}

// В логе продакшена виден подвид, а не общая «сетевая ошибка»: именно так различают
// недоступный сервер, сломанный DNS и сертификат.
func TestNarratorLogShowsTheNetworkSubtype(t *testing.T) {
	var buf bytes.Buffer
	log.SetOutput(&buf)
	t.Cleanup(func() { log.SetOutput(os.Stderr) })

	closed := httptest.NewServer(http.NotFoundHandler())
	url := closed.URL
	closed.Close()
	narrator := insights.NewNarrator(newClient(t, url))

	asOf := reports.Date(time.Date(2026, time.September, 15, 0, 0, 0, 0, time.UTC))
	flag := insights.NewFlag(insights.RuleReceivableOverdue, insights.TierOver60, "ООО «Тест»", 1,
		insights.ReceivableOverdueFacts{AmountKopecks: 64_000_000, MaxDaysOverdue: 62, InvoicesCount: 1})
	card := narrator.Card(context.Background(), insights.Evaluation{AsOf: &asOf, Chosen: &flag})

	logged := buf.String()
	if card.Source != insights.SourceTemplate || !strings.Contains(logged, "соединение отклонено") ||
		strings.Contains(logged, "127.0.0.1") || strings.Contains(logged, testKey) {
		t.Errorf("карточка %q (%s), лог %q", card.Main, card.Source, logged)
	}
}

// baseTransport — настоящий транспорт под защитой headerGuard.
func baseTransport(c *Client) *http.Transport {
	g, ok := c.http.Transport.(headerGuard)
	if !ok {
		return nil
	}
	tr, _ := g.next.(*http.Transport)
	return tr
}
