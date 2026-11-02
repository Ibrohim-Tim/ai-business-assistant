package config

import (
	"errors"
	"fmt"
	"net"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/joho/godotenv"
)

const minPepperLength = 32

// MaxAuthTokenLifetimeDays — потолок жизни токена устройства от выдачи (AbsoluteExpiresAt) и верхняя граница
// для AUTH_TOKEN_TTL_DAYS: скользящий срок не может быть длиннее потолка.
const MaxAuthTokenLifetimeDays = 365

// DefaultListenHost — адрес, на котором сервер слушает, если LISTEN_HOST не задан: только этот
// компьютер. Все интерфейсы (0.0.0.0) включаются только явно.
const DefaultListenHost = "127.0.0.1"

type Config struct {
	DatabaseDSN    string
	Port           string
	ListenHost     string // IP-адрес, на котором слушает сервер; пусто читается как DefaultListenHost
	AuthHashPepper string
	AuthTokenTTL   time.Duration
	LLM            LLMConfig
}

// host — адрес прослушивания; пустое значение (конфигурация собрана руками, не через Load)
// читается как DefaultListenHost, а не как «все интерфейсы».
func (c Config) host() string {
	if c.ListenHost == "" {
		return DefaultListenHost
	}
	return c.ListenHost
}

// Addr — адрес для http-сервера: host:port, IPv6 в квадратных скобках.
func (c Config) Addr() string {
	return net.JoinHostPort(c.host(), c.Port)
}

// ListensBeyondLoopback — сервер слушает не только loopback (0.0.0.0, `::`, адрес сетевой
// карты). Нераспознанный адрес считается «шире loopback»: ошибиться в сторону предупреждения.
func (c Config) ListensBeyondLoopback() bool {
	ip := net.ParseIP(c.host())
	return ip == nil || !ip.IsLoopback()
}

// parseListenHost разбирает LISTEN_HOST: пустое значение — DefaultListenHost, иначе только
// IP-адрес (имя хоста не разрешается, чтобы адрес не зависел от DNS). Возвращает каноничную запись.
func parseListenHost(raw string) (string, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return DefaultListenHost, nil
	}
	ip := net.ParseIP(raw)
	if ip == nil {
		return "", fmt.Errorf("LISTEN_HOST должен быть IP-адресом (например, 127.0.0.1 или 0.0.0.0), получено %q", raw)
	}
	return ip.String(), nil
}

// Провайдеры LLM.
const (
	ProviderNone         = "none"          // только шаблоны
	ProviderOpenAICompat = "openai_compat" // OpenAI-совместимый API: Yandex AI Studio, Ollama

	defaultLLMBaseURL = "https://ai.api.cloud.yandex.net/v1"
	// Имя модели «Алиса AI» из списка моделей Yandex AI Studio; для имени по
	// умолчанию к нему добавляется gpt://<идентификатор каталога>/.
	defaultLLMModelName = "aliceai-llm"
	defaultLLMTimeout   = 15 * time.Second
	maxLLMTimeout       = 2 * time.Minute
)

// LLMConfig — настройки языковой модели. Без ключа (или с провайдером none) модель
// выключена и работает режим «только шаблоны». Ключ нигде не печатается: см. String.
type LLMConfig struct {
	Provider   string
	APIKey     string
	BaseURL    string
	Model      string
	Project    string // идентификатор каталога Yandex Cloud; для Ollama пусто
	AuthScheme string // Bearer или Api-Key
	Timeout    time.Duration
}

// Enabled — модель включена: провайдер openai_compat и есть ключ. Для Ollama,
// которому ключ не нужен, задаётся любое непустое значение (сервер его игнорирует).
func (c LLMConfig) Enabled() bool { return c.Provider == ProviderOpenAICompat && c.APIKey != "" }

// String печатает настройки без ключа.
func (c LLMConfig) String() string {
	key := "нет"
	if c.APIKey != "" {
		key = "***"
	}
	return fmt.Sprintf("LLMConfig{Provider: %s, BaseURL: %s, Model: %s, Project: %s, AuthScheme: %s, Timeout: %s, APIKey: %s}",
		c.Provider, c.BaseURL, c.Model, c.Project, c.AuthScheme, c.Timeout, key)
}

// GoString — то же для %#v.
func (c LLMConfig) GoString() string { return c.String() }

// Load читает .env (если есть) и переменные окружения. Возвращает ошибку,
// если AUTH_HASH_PEPPER пустой или короче 32 символов — короткий/пустой
// pepper обесценивает защиту хэшей кода и токена от офлайн-перебора при
// утечке БД, поэтому дефолт или мягкое предупреждение здесь неуместны.
//
// DATABASE_URL обязателен и значения по умолчанию не имеет: пароль базы не должен жить в коде.
// Текст ошибки не содержит значения DSN.
func Load() (Config, error) {
	_ = godotenv.Load()

	pepper := os.Getenv("AUTH_HASH_PEPPER")
	if len(pepper) < minPepperLength {
		return Config{}, errors.New("AUTH_HASH_PEPPER не задан или короче 32 символов")
	}

	ttlDays := 90
	if raw := os.Getenv("AUTH_TOKEN_TTL_DAYS"); raw != "" {
		parsed, err := strconv.Atoi(raw)
		if err != nil || parsed <= 0 {
			return Config{}, errors.New("AUTH_TOKEN_TTL_DAYS должен быть положительным целым числом")
		}
		if parsed > MaxAuthTokenLifetimeDays {
			return Config{}, fmt.Errorf("AUTH_TOKEN_TTL_DAYS не может быть больше %d (потолок жизни токена)", MaxAuthTokenLifetimeDays)
		}
		ttlDays = parsed
	}

	dsn := strings.TrimSpace(os.Getenv("DATABASE_URL"))
	if dsn == "" {
		return Config{}, errors.New("DATABASE_URL не задан (см. backend/.env.example)")
	}

	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}

	listenHost, err := parseListenHost(os.Getenv("LISTEN_HOST"))
	if err != nil {
		return Config{}, err
	}

	llm, err := loadLLM()
	if err != nil {
		return Config{}, err
	}

	return Config{
		DatabaseDSN:    dsn,
		Port:           port,
		ListenHost:     listenHost,
		AuthHashPepper: pepper,
		AuthTokenTTL:   time.Duration(ttlDays) * 24 * time.Hour,
		LLM:            llm,
	}, nil
}

// loadLLM читает LLM_PROVIDER, LLM_API_KEY, LLM_BASE_URL, LLM_MODEL, LLM_PROJECT,
// LLM_AUTH_SCHEME и LLM_TIMEOUT. Адрес (правило про http) проверяет клиент при
// создании, чтобы правило жило в одном месте.
func loadLLM() (LLMConfig, error) {
	get := func(name string) string { return strings.TrimSpace(os.Getenv(name)) }

	c := LLMConfig{
		Provider:   get("LLM_PROVIDER"),
		APIKey:     get("LLM_API_KEY"),
		BaseURL:    get("LLM_BASE_URL"),
		Model:      get("LLM_MODEL"),
		Project:    get("LLM_PROJECT"),
		AuthScheme: "Bearer",
		Timeout:    defaultLLMTimeout,
	}

	if c.Provider == "" {
		c.Provider = ProviderNone
		if c.APIKey != "" {
			c.Provider = ProviderOpenAICompat
		}
	}
	if c.Provider != ProviderNone && c.Provider != ProviderOpenAICompat {
		return LLMConfig{}, errors.New("LLM_PROVIDER должен быть openai_compat или none")
	}

	if c.BaseURL == "" {
		c.BaseURL = defaultLLMBaseURL
	}
	if c.Model == "" && c.Project != "" {
		c.Model = "gpt://" + c.Project + "/" + defaultLLMModelName
	}

	switch scheme := strings.ToLower(get("LLM_AUTH_SCHEME")); scheme {
	case "":
	case "bearer":
		c.AuthScheme = "Bearer"
	case "api-key":
		c.AuthScheme = "Api-Key"
	default:
		return LLMConfig{}, errors.New("LLM_AUTH_SCHEME должен быть Bearer или Api-Key")
	}

	if raw := get("LLM_TIMEOUT"); raw != "" {
		d, err := time.ParseDuration(raw)
		if err != nil || d <= 0 || d > maxLLMTimeout {
			return LLMConfig{}, errors.New("LLM_TIMEOUT должен быть длительностью от 1ms до 2m, например 15s")
		}
		c.Timeout = d
	}

	if c.Enabled() && c.Model == "" {
		return LLMConfig{}, errors.New("LLM_MODEL не задан (и нет LLM_PROJECT, из которого можно собрать имя по умолчанию)")
	}
	return c, nil
}

// LoadDatabaseDSN читает только DATABASE_URL (и .env): служебным командам, которым нужна одна база, не нужны
// pepper и настройки модели. Значения по умолчанию нет; текст ошибки не содержит значения DSN.
func LoadDatabaseDSN() (string, error) {
	_ = godotenv.Load()
	dsn := strings.TrimSpace(os.Getenv("DATABASE_URL"))
	if dsn == "" {
		return "", errors.New("DATABASE_URL не задан (см. backend/.env.example)")
	}
	return dsn, nil
}
