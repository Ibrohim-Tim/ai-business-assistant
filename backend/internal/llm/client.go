// Package llm — клиент OpenAI-совместимого Chat Completions API (Yandex AI Studio
// сейчас, свой сервер с Ollama позже). Реализует insights.Formulator.
//
// Клиент получает уже готовый запрос insights.LLMRequest: в нём нет ни чисел, ни
// имён клиента (это гарантирует построитель запроса). Сам клиент ничего не
// пишет в лог, а ошибки содержат только статус и короткий код: ни ключа, ни
// тела запроса, ни тела ответа в них нет.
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
	"net"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"syscall"
	"time"

	"assistant-backend/internal/config"
	"assistant-backend/internal/insights"
)

// Схемы заголовка Authorization. В curl-примерах Yandex AI Studio для ключа API
// указан Api-Key (Bearer там для IAM-токена), а Python-пример идёт через OpenAI
// SDK, который шлёт Bearer; Ollama и другие совместимые серверы ждут Bearer.
const (
	AuthBearer = "Bearer"
	AuthAPIKey = "Api-Key"
)

const (
	// maxTokens — запас на одно-два предложения карточки (до 300 знаков).
	maxTokens         = 200
	maxResponseBytes  = 1 << 20
	maxErrorBodyBytes = 64 << 10
)

// Ошибки без подробностей: тексты фиксированы и не содержат ни запроса, ни ответа.
var (
	ErrTimeout     = errors.New("llm: превышено время ожидания")
	ErrCanceled    = errors.New("llm: запрос отменён")
	ErrNetwork     = errors.New("llm: сетевая ошибка")
	ErrBadResponse = errors.New("llm: некорректный ответ")
	// ErrAuth — сервер ответил 401 или 403: ключ или доступ не приняты. Это отдельная ошибка, а не
	// таймаут и не сетевой сбой: errors.Is(err, ErrAuth) верно для StatusError со статусом 401 и 403.
	// Если провайдер отвечает на неверный ключ медленнее таймаута (Yandex: 27–29 с), отказ виден как
	// ErrTimeout, потому что ответа в срок нет: клиент этого изменить не может.
	ErrAuth      = errors.New("llm: ключ API или доступ не приняты")
	ErrNoChoices = errors.New("llm: в ответе нет choices")
	ErrEmpty     = errors.New("llm: пустой ответ")
	ErrLength    = errors.New("llm: ответ оборван по длине (finish_reason=length)")
)

// Подвиды сетевой ошибки. Каждый оборачивает ErrNetwork, поэтому
// errors.Is(err, ErrNetwork) верно для любого из них, а errors.Is(err, ErrDNS)
// различает причину. Тексты фиксированы и не содержат ни адреса, ни слов
// исходной ошибки: в них были бы адрес запроса и имя хоста.
var (
	ErrDNS         = fmt.Errorf("%w: не найден адрес сервера (dns)", ErrNetwork)
	ErrConnRefused = fmt.Errorf("%w: соединение отклонено", ErrNetwork)
	ErrTLS         = fmt.Errorf("%w: ошибка TLS (сертификат или рукопожатие)", ErrNetwork)
	ErrConnReset   = fmt.Errorf("%w: соединение сброшено или оборвано", ErrNetwork)
)

// StatusError — сервер ответил не 2xx. Только статус и короткий код ошибки (если
// сервер его прислал в безопасном виде); текст сообщения и тело ответа не хранятся.
type StatusError struct {
	Status int
	Code   string
}

func (e *StatusError) Error() string {
	if e.isAuth() {
		if e.Code != "" {
			return fmt.Sprintf("%s (статус %d, код %s)", ErrAuth.Error(), e.Status, e.Code)
		}
		return fmt.Sprintf("%s (статус %d)", ErrAuth.Error(), e.Status)
	}
	if e.Code != "" {
		return fmt.Sprintf("llm: статус %d (код %s)", e.Status, e.Code)
	}
	return fmt.Sprintf("llm: статус %d", e.Status)
}

func (e *StatusError) isAuth() bool {
	return e.Status == http.StatusUnauthorized || e.Status == http.StatusForbidden
}

// Is делает 401 и 403 отдельной ошибкой ErrAuth (errors.Is), не меняя остальные статусы.
func (e *StatusError) Is(target error) bool { return target == ErrAuth && e.isAuth() }

// defaultHeaderTimeout — сколько клиент ждёт заголовки ответа. Ответы модели в замерах приходили не
// дольше 5 с; зависшее соединение без заголовков не должно держать запрос до общего таймаута.
const defaultHeaderTimeout = 8 * time.Second

// Config — параметры клиента.
type Config struct {
	BaseURL    string
	APIKey     string
	Model      string
	Project    string // OpenAI-Project (для Yandex — идентификатор каталога); пусто — заголовка нет
	AuthScheme string // AuthBearer (по умолчанию) или AuthAPIKey
	Timeout    time.Duration
	// HeaderTimeout — сколько ждать заголовки ответа; 0 — defaultHeaderTimeout. Больше общего Timeout не бывает.
	HeaderTimeout time.Duration
	// DataMode — разрешено ли отправлять данные клиента: DataModePlanner (по умолчанию, в том числе при пустом значении) или
	// DataModeFull. Запрос с данными клиента в режиме planner клиент не отправляет (ErrDataNotAllowed).
	DataMode string
}

// Режимы данных (LLM_DATA_MODE): planner — модели уходят только вопрос и закрытый каталог; full — ещё и результаты инструментов.
const (
	DataModePlanner = config.DataModePlanner
	DataModeFull    = config.DataModeFull
)

// LoggingHeader — заголовок, выключающий логирование запросов у Yandex AI Studio. Он уходит с КАЖДЫМ запросом клиента.
const LoggingHeader = "x-data-logging-enabled"

// ErrLoggingHeader — запрос без заголовка LoggingHeader не отправляется (защита в точке отправки).
var ErrLoggingHeader = errors.New("llm: запрос без заголовка x-data-logging-enabled: false не отправляется")

// ErrDataNotAllowed — запрос с данными клиента в режиме planner: не отправляется.
var ErrDataNotAllowed = errors.New("llm: данные клиента в режиме planner не отправляются")

// headerGuard — последний рубеж перед сетью: любой запрос через этот транспорт обязан нести LoggingHeader со значением false.
type headerGuard struct{ next http.RoundTripper }

func (g headerGuard) RoundTrip(r *http.Request) (*http.Response, error) {
	if r.Header.Get(LoggingHeader) != "false" {
		if r.Body != nil {
			_ = r.Body.Close()
		}
		return nil, ErrLoggingHeader
	}
	return g.next.RoundTrip(r)
}

// String не показывает ключ: конфигурацию безопасно печатать в лог.
func (c Config) String() string {
	return fmt.Sprintf("llm.Config{BaseURL: %s, Model: %s, Project: %s, AuthScheme: %s, Timeout: %s, APIKey: ***}",
		c.BaseURL, c.Model, c.Project, c.AuthScheme, c.Timeout)
}

// GoString — то же для %#v.
func (c Config) GoString() string { return c.String() }

// Client — клиент Chat Completions.
type Client struct {
	endpoint string
	cfg      Config
	http     *http.Client
}

var _ insights.Formulator = (*Client)(nil)

// String не показывает ключ. Без этого fmt печатал бы приватное поле cfg рефлексией,
// не вызывая Config.String, и ключ попал бы в лог через любой %v клиента.
func (c *Client) String() string { return "llm.Client{" + c.endpoint + ", " + c.cfg.String() + "}" }

// GoString — то же для %#v.
func (c *Client) GoString() string { return c.String() }

// FromConfig создаёт клиента по настройкам окружения. Если LLM выключена (нет
// ключа или провайдер none), возвращает nil, nil: Narrator с nil работает в
// режиме «только шаблоны». Возвращается именно nil-интерфейс, а не типизированный
// nil-указатель, иначе проверка на nil у Narrator не сработала бы.
func FromConfig(c config.LLMConfig) (insights.Formulator, error) {
	if !c.Enabled() {
		return nil, nil
	}
	client, err := New(Config{
		BaseURL: c.BaseURL, APIKey: c.APIKey, Model: c.Model, Project: c.Project,
		AuthScheme: c.AuthScheme, Timeout: c.Timeout, DataMode: c.DataMode,
	})
	if err != nil {
		return nil, err
	}
	return client, nil
}

// New проверяет настройки и создаёт клиента. Системная TLS (без
// InsecureSkipVerify), редиректы не выполняются: ключ нельзя отправлять туда, куда
// сервер перенаправил запрос.
func New(cfg Config) (*Client, error) {
	if cfg.AuthScheme == "" {
		cfg.AuthScheme = AuthBearer
	}
	switch {
	case cfg.APIKey == "":
		return nil, errors.New("llm: не задан ключ API")
	case cfg.Model == "":
		return nil, errors.New("llm: не задана модель")
	case cfg.Timeout <= 0:
		return nil, errors.New("llm: таймаут должен быть положительным")
	case cfg.AuthScheme != AuthBearer && cfg.AuthScheme != AuthAPIKey:
		return nil, errors.New("llm: схема авторизации должна быть Bearer или Api-Key")
	}
	if err := CheckBaseURL(cfg.BaseURL); err != nil {
		return nil, err
	}

	if cfg.DataMode == "" {
		cfg.DataMode = DataModePlanner
	}
	if cfg.DataMode != DataModePlanner && cfg.DataMode != DataModeFull {
		return nil, errors.New("llm: режим данных должен быть planner или full")
	}
	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.ResponseHeaderTimeout = headerTimeout(cfg)
	return &Client{
		endpoint: strings.TrimRight(cfg.BaseURL, "/") + "/chat/completions",
		cfg:      cfg,
		http: &http.Client{
			Timeout:   cfg.Timeout,
			Transport: headerGuard{next: transport},
			CheckRedirect: func(*http.Request, []*http.Request) error {
				return http.ErrUseLastResponse
			},
		},
	}, nil
}

// headerTimeout — короткий срок на получение заголовков ответа: HeaderTimeout или defaultHeaderTimeout, но не больше
// общего Timeout (иначе он был бы бесполезен).
func headerTimeout(cfg Config) time.Duration {
	d := cfg.HeaderTimeout
	if d <= 0 {
		d = defaultHeaderTimeout
	}
	if d > cfg.Timeout {
		d = cfg.Timeout
	}
	return d
}

// CheckBaseURL: https для любых хостов; обычный http только для loopback и
// адресов домашней сети (127.*, 10.*, 192.168.*, 172.16–31.*), а также имени
// localhost. Адрес с логином, запросом или фрагментом не принимается. Текст
// ошибки адрес не повторяет: в нём могут быть учётные данные.
func CheckBaseURL(raw string) error {
	u, err := url.Parse(raw)
	if err != nil || u.Hostname() == "" {
		return errors.New("llm: некорректный LLM_BASE_URL")
	}
	if u.User != nil || u.RawQuery != "" || u.ForceQuery || u.Fragment != "" {
		return errors.New("llm: LLM_BASE_URL не должен содержать логин, запрос или фрагмент")
	}
	switch u.Scheme {
	case "https":
		return nil
	case "http":
		if isLocalHost(u.Hostname()) {
			return nil
		}
		return errors.New("llm: http разрешён только для loopback и адресов домашней сети, для остальных нужен https")
	}
	return errors.New("llm: LLM_BASE_URL должен начинаться с https:// (или http:// для локальной сети)")
}

func isLocalHost(host string) bool {
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip := net.ParseIP(host)
	if ip == nil {
		return false
	}
	if ip.IsLoopback() {
		return true
	}
	v4 := ip.To4()
	if v4 == nil {
		return false
	}
	switch {
	case v4[0] == 10:
		return true
	case v4[0] == 192 && v4[1] == 168:
		return true
	case v4[0] == 172 && v4[1] >= 16 && v4[1] <= 31:
		return true
	}
	return false
}

// В теле запроса только эти поля: Yandex в режиме совместимости других не принимает.
type chatRequest struct {
	Model       string        `json:"model"`
	Messages    []chatMessage `json:"messages"`
	Temperature float64       `json:"temperature"`
	MaxTokens   int           `json:"max_tokens"`
}

type chatMessage struct {
	Role    string `json:"role"`
	Content string `json:"content"`
}

type chatResponse struct {
	Choices []struct {
		Message struct {
			Content string `json:"content"`
		} `json:"message"`
		FinishReason string `json:"finish_reason"`
	} `json:"choices"`
}

// Formulate отправляет запрос и возвращает текст choices[0].message.content.
// Пустой ответ, отсутствие choices и finish_reason=length — ошибки: Narrator в
// этом случае берёт шаблон.
func (c *Client) Formulate(ctx context.Context, req insights.LLMRequest) (string, error) {
	payload, err := json.Marshal(chatRequest{
		Model: c.cfg.Model,
		Messages: []chatMessage{
			{Role: "system", Content: req.System},
			{Role: "user", Content: req.User},
		},
		Temperature: 0,
		MaxTokens:   maxTokens,
	})
	if err != nil {
		return "", ErrBadResponse // строки и числа: недостижимо, но ошибку возвращаем без деталей
	}
	resp, err := c.send(ctx, payload, nil)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()

	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		return "", &StatusError{Status: resp.StatusCode, Code: errorCode(resp.Body)}
	}

	raw, err := io.ReadAll(io.LimitReader(resp.Body, maxResponseBytes+1))
	if err != nil {
		return "", transportError(err)
	}
	if len(raw) > maxResponseBytes {
		return "", ErrBadResponse
	}
	var parsed chatResponse
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return "", ErrBadResponse
	}
	if len(parsed.Choices) == 0 {
		return "", ErrNoChoices
	}
	choice := parsed.Choices[0]
	if choice.FinishReason == "length" {
		return "", ErrLength
	}
	if strings.TrimSpace(choice.Message.Content) == "" {
		return "", ErrEmpty
	}
	return choice.Message.Content, nil
}

// transportError сводит ошибку сети к фиксированному тексту: исходная содержит
// адрес запроса и не нужна вызывающему. Причина определяется только по ТИПУ ошибки
// (errors.As и errors.Is), а не по её тексту. Порядок важен: отмена и таймаут
// раньше всего (таймаут DNS остаётся таймаутом), затем TLS (его ошибки приходят
// внутри общих сетевых), затем DNS, отказ в соединении и сброс.
func transportError(err error) error {
	var netErr net.Error
	switch {
	case errors.Is(err, context.Canceled):
		return ErrCanceled
	case errors.Is(err, context.DeadlineExceeded), errors.As(err, &netErr) && netErr.Timeout():
		return ErrTimeout
	case isTLSError(err):
		return ErrTLS
	case isDNSError(err):
		return ErrDNS
	case errors.Is(err, syscall.ECONNREFUSED):
		return ErrConnRefused
	case isResetError(err):
		return ErrConnReset
	}
	return ErrNetwork
}

func isDNSError(err error) bool {
	var dnsErr *net.DNSError
	return errors.As(err, &dnsErr)
}

// isTLSError — не принят сертификат или не удалось рукопожатие.
func isTLSError(err error) bool {
	var (
		verify  *tls.CertificateVerificationError
		unknown x509.UnknownAuthorityError
		host    x509.HostnameError
		invalid x509.CertificateInvalidError
		header  tls.RecordHeaderError
		alert   tls.AlertError
	)
	return errors.As(err, &verify) || errors.As(err, &unknown) || errors.As(err, &host) ||
		errors.As(err, &invalid) || errors.As(err, &header) || errors.As(err, &alert)
}

// isResetError — соединение закрыто или оборвано посреди обмена.
func isResetError(err error) bool {
	return errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) ||
		errors.Is(err, syscall.ECONNRESET) || errors.Is(err, syscall.ECONNABORTED) || errors.Is(err, syscall.EPIPE)
}

var safeCode = regexp.MustCompile(`^[A-Za-z0-9_.\-]{1,64}$`)

// errorCode достаёт из тела ошибки только короткий код (error.code или code), и
// только если он выглядит как идентификатор. Сообщение об ошибке и остальное тело
// не используются: в них может быть что угодно.
func errorCode(body io.Reader) string {
	raw, err := io.ReadAll(io.LimitReader(body, maxErrorBodyBytes))
	if err != nil {
		return ""
	}
	var parsed struct {
		Code  json.RawMessage `json:"code"`
		Error struct {
			Code json.RawMessage `json:"code"`
		} `json:"error"`
	}
	if json.Unmarshal(raw, &parsed) != nil {
		return ""
	}
	for _, candidate := range []json.RawMessage{parsed.Error.Code, parsed.Code} {
		var s string
		if json.Unmarshal(candidate, &s) == nil && safeCode.MatchString(s) {
			return s
		}
		var n int64
		if json.Unmarshal(candidate, &n) == nil {
			return fmt.Sprintf("%d", n)
		}
	}
	return ""
}

// send — единственная точка отправки запросов клиента (Formulate, Chat, Raw): собирает заголовки (ключ, каталог и обязательный
// LoggingHeader), проверяет, что LoggingHeader на месте, и только потом передаёт запрос транспорту (на нём стоит ещё headerGuard).
// Заголовки Authorization, OpenAI-Project, Content-Type и LoggingHeader переопределить нельзя.
func (c *Client) send(ctx context.Context, payload []byte, extra map[string]string) (*http.Response, error) {
	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, c.endpoint, bytes.NewReader(payload))
	if err != nil {
		return nil, ErrNetwork
	}
	for name, value := range extra {
		switch strings.ToLower(name) {
		case "authorization", "openai-project", "content-type":
			return nil, errors.New("llm: этот заголовок задаёт клиент")
		case LoggingHeader:
			if value != "false" {
				return nil, ErrLoggingHeader
			}
			continue
		}
		httpReq.Header.Set(name, value)
	}
	httpReq.Header.Set("Content-Type", "application/json")
	httpReq.Header.Set("Accept", "application/json")
	httpReq.Header.Set("Authorization", c.cfg.AuthScheme+" "+c.cfg.APIKey)
	httpReq.Header.Set(LoggingHeader, "false")
	if c.cfg.Project != "" {
		httpReq.Header.Set("OpenAI-Project", c.cfg.Project)
	}
	if httpReq.Header.Get(LoggingHeader) != "false" {
		return nil, ErrLoggingHeader
	}
	resp, err := c.http.Do(httpReq)
	if err != nil {
		if errors.Is(err, ErrLoggingHeader) {
			return nil, ErrLoggingHeader
		}
		return nil, transportError(err)
	}
	return resp, nil
}
