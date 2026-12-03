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
	ChatLLM        ChatLLMConfig
	Control        ControlConfig
	Payment        PaymentConfig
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

// PaymentConfig — реквизиты оплаты подписки, которые приложение показывает на экране «Оплата истекла» и в «Ещё»
// (ТЗ, «Биллинг»). Все поля необязательны: значение, которого нет, в ответ /v1/me не попадает. Реквизиты нигде не
// печатаются: String и GoString показывают только, какие поля заданы.
type PaymentConfig struct {
	SBPPhone       string // PAYMENT_SBP_PHONE: номер для оплаты по СБП
	AmountRub      int    // PAYMENT_AMOUNT_RUB: сумма в рублях за период, 0 — не задана
	SupportContact string // PAYMENT_SUPPORT_CONTACT: куда писать по оплате
}

// String печатает только наличие полей, без значений.
func (p PaymentConfig) String() string {
	has := func(b bool) string {
		if b {
			return "задан"
		}
		return "нет"
	}
	return fmt.Sprintf("PaymentConfig{SBPPhone: %s, AmountRub: %s, SupportContact: %s}",
		has(p.SBPPhone != ""), has(p.AmountRub > 0), has(p.SupportContact != ""))
}

// GoString — то же для %#v.
func (p PaymentConfig) GoString() string { return p.String() }

// loadPayment читает PAYMENT_SBP_PHONE, PAYMENT_AMOUNT_RUB и PAYMENT_SUPPORT_CONTACT. Сумма — положительное целое;
// текст ошибки значения не содержит.
func loadPayment() (PaymentConfig, error) {
	get := func(name string) string { return strings.TrimSpace(os.Getenv(name)) }
	p := PaymentConfig{SBPPhone: get("PAYMENT_SBP_PHONE"), SupportContact: get("PAYMENT_SUPPORT_CONTACT")}
	if raw := get("PAYMENT_AMOUNT_RUB"); raw != "" {
		amount, err := strconv.Atoi(raw)
		if err != nil || amount <= 0 {
			return PaymentConfig{}, errors.New("PAYMENT_AMOUNT_RUB должен быть положительным целым числом рублей")
		}
		p.AmountRub = amount
	}
	return p, nil
}

// Провайдеры LLM.
const (
	ProviderNone         = "none"          // только шаблоны
	ProviderOpenAICompat = "openai_compat" // OpenAI-совместимый API: Yandex AI Studio, Ollama

	// Режимы данных чата (LLM_DATA_MODE): planner — модель не видит данных клиента; full — получает результаты инструментов.
	DataModePlanner = "planner"
	DataModeFull    = "full"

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
	// DataMode — LLM_DATA_MODE: planner (по умолчанию) или full. Без значения planner: данные клиента модели не уходят.
	DataMode string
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
	return fmt.Sprintf("LLMConfig{Provider: %s, BaseURL: %s, Model: %s, Project: %s, AuthScheme: %s, Timeout: %s, DataMode: %s, APIKey: %s}",
		c.Provider, c.BaseURL, c.Model, c.Project, c.AuthScheme, c.Timeout, c.DataMode, key)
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
	chatLLM, err := loadChatLLM()
	if err != nil {
		return Config{}, err
	}

	control, err := loadControl()
	if err != nil {
		return Config{}, err
	}

	payment, err := loadPayment()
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
		ChatLLM:        chatLLM,
		Control:        control,
		Payment:        payment,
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
		DataMode:   DataModePlanner,
	}

	switch mode := strings.ToLower(get("LLM_DATA_MODE")); mode {
	case "":
	case DataModePlanner, DataModeFull:
		c.DataMode = mode
	default:
		return LLMConfig{}, errors.New("LLM_DATA_MODE должен быть planner или full")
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

// Предельные значения настроек чата с моделью.
const (
	defaultChatDailyLimit   = 100
	defaultChatBudgetTokens = 1_000_000
	defaultChatDeadline     = 12 * time.Second
	// MaxChatLLMDeadline — самый долгий допустимый общий срок на вопрос чата с моделью: от него считается допустимое время ответа
	// сервера (пакет server), и WriteTimeout обязан быть больше.
	MaxChatLLMDeadline = 15 * time.Second
	maxChatDailyLimit  = 100_000
	maxChatBudget      = 1_000_000_000
)

// ChatLLMConfig — настройки чата с языковой моделью. Все необязательны; без ключа модели (LLM_API_KEY) чат работает без модели.
type ChatLLMConfig struct {
	// PlannerModel и ComposerModel — модели планировщика и составителя: короткое имя (`aliceai-llm-flash`) превращается в
	// `gpt://<LLM_PROJECT>/<имя>`, полный адрес принимается как есть; пусто — LLM_MODEL.
	PlannerModel  string
	ComposerModel string
	// DailyLimit — сколько вопросов с моделью в сутки (по Москве) на клиента; 0 — модель клиентам не доступна.
	DailyLimit int
	// BudgetTokens — общий потолок токенов в сутки на процесс; 0 — модель выключена.
	BudgetTokens int64
	// Deadline — общий срок на вопрос с моделью.
	Deadline time.Duration
	// ConsentRequired — режим full включается для клиента только при его согласии на облако (по умолчанию да; выключатель нужен только для
	// пилота на тестовых данных, CHAT_LLM_CONSENT_REQUIRED=false).
	ConsentRequired bool
}

// ModelFor превращает имя модели из настроек чата в адрес для запроса: пусто — модель по умолчанию (LLM_MODEL), короткое имя —
// `gpt://<LLM_PROJECT>/<имя>` (без каталога остаётся как есть, для своего сервера), с «://» — как есть.
func (c LLMConfig) ModelFor(name string) string {
	name = strings.TrimSpace(name)
	switch {
	case name == "":
		return c.Model
	case strings.Contains(name, "://"), c.Project == "":
		return name
	}
	return "gpt://" + c.Project + "/" + name
}

// ControlConfig — настройки находок «Контроля учёта» (docs/design/control.md); пороги общие для всех клиентов.
type ControlConfig struct {
	// MinDebtKopecks — долг (покупателя или поставщика) меньше этой суммы не даёт отдельной находки и не определяет возраст просрочки
	// в заголовке: такие долги группируются строкой «ещё N мелких долгов на X ₽». 0 — без минимума.
	MinDebtKopecks int64
}

const (
	defaultControlMinDebtRub = 1000
	maxControlMinDebtRub     = 1_000_000_000
)

// loadControl читает CONTROL_MIN_DEBT_RUB (целые рубли, по умолчанию 1000). Текст ошибки значения не содержит.
func loadControl() (ControlConfig, error) {
	rub := int64(defaultControlMinDebtRub)
	if raw := strings.TrimSpace(os.Getenv("CONTROL_MIN_DEBT_RUB")); raw != "" {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || n < 0 || n > maxControlMinDebtRub {
			return ControlConfig{}, fmt.Errorf("CONTROL_MIN_DEBT_RUB должен быть целым числом рублей от 0 до %d", maxControlMinDebtRub)
		}
		rub = n
	}
	return ControlConfig{MinDebtKopecks: rub * 100}, nil
}

// loadChatLLM читает CHAT_LLM_PLANNER_MODEL, CHAT_LLM_COMPOSER_MODEL, CHAT_LLM_DAILY_LIMIT, CHAT_LLM_BUDGET_DAILY_TOKENS и
// CHAT_LLM_DEADLINE. Текст ошибки значений не содержит.
func loadChatLLM() (ChatLLMConfig, error) {
	get := func(name string) string { return strings.TrimSpace(os.Getenv(name)) }
	c := ChatLLMConfig{
		PlannerModel: get("CHAT_LLM_PLANNER_MODEL"), ComposerModel: get("CHAT_LLM_COMPOSER_MODEL"),
		DailyLimit: defaultChatDailyLimit, BudgetTokens: defaultChatBudgetTokens, Deadline: defaultChatDeadline, ConsentRequired: true,
	}
	switch strings.ToLower(get("CHAT_LLM_CONSENT_REQUIRED")) {
	case "", "true", "1":
	case "false", "0":
		c.ConsentRequired = false
	default:
		return ChatLLMConfig{}, errors.New("CHAT_LLM_CONSENT_REQUIRED должен быть true или false")
	}
	if raw := get("CHAT_LLM_DAILY_LIMIT"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 0 || n > maxChatDailyLimit {
			return ChatLLMConfig{}, fmt.Errorf("CHAT_LLM_DAILY_LIMIT должен быть целым числом от 0 до %d", maxChatDailyLimit)
		}
		c.DailyLimit = n
	}
	if raw := get("CHAT_LLM_BUDGET_DAILY_TOKENS"); raw != "" {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || n < 0 || n > maxChatBudget {
			return ChatLLMConfig{}, fmt.Errorf("CHAT_LLM_BUDGET_DAILY_TOKENS должен быть целым числом от 0 до %d", maxChatBudget)
		}
		c.BudgetTokens = n
	}
	if raw := get("CHAT_LLM_DEADLINE"); raw != "" {
		d, err := time.ParseDuration(raw)
		if err != nil || d < time.Second || d > MaxChatLLMDeadline {
			return ChatLLMConfig{}, fmt.Errorf("CHAT_LLM_DEADLINE должен быть длительностью от 1s до %s, например 12s", MaxChatLLMDeadline)
		}
		c.Deadline = d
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
