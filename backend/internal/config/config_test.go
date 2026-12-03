package config

import (
	"fmt"
	"os"
	"strings"
	"testing"
	"time"
)

// testDSN — выдуманная строка подключения для тестов: настоящих значений в тестах нет.
// wantDatabaseURLError — точный текст ошибки при пустом DATABASE_URL: значение переменной в него не входит.
const wantDatabaseURLError = "DATABASE_URL не задан (см. backend/.env.example)"

const testDSN = "host=db.example.test user=u password=synthetic-test-pass dbname=d port=5432 sslmode=disable"

// setEnv задаёт минимально нужное окружение и очищает все LLM_* переменные.
func setEnv(t *testing.T, llm map[string]string) {
	t.Helper()
	t.Setenv("AUTH_HASH_PEPPER", strings.Repeat("p", 32))
	t.Setenv("DATABASE_URL", testDSN)
	for _, name := range []string{"LLM_PROVIDER", "LLM_API_KEY", "LLM_BASE_URL", "LLM_MODEL", "LLM_PROJECT", "LLM_AUTH_SCHEME", "LLM_TIMEOUT", "LLM_DATA_MODE", "CHAT_LLM_PLANNER_MODEL", "CHAT_LLM_COMPOSER_MODEL", "CHAT_LLM_DAILY_LIMIT", "CHAT_LLM_BUDGET_DAILY_TOKENS", "CHAT_LLM_DEADLINE", "PAYMENT_SBP_PHONE", "PAYMENT_AMOUNT_RUB", "PAYMENT_SUPPORT_CONTACT"} {
		t.Setenv(name, "")
	}
	for k, v := range llm {
		t.Setenv(k, v)
	}
}

func load(t *testing.T, llm map[string]string) LLMConfig {
	t.Helper()
	setEnv(t, llm)
	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	return cfg.LLM
}

func loadErr(t *testing.T, llm map[string]string) error {
	t.Helper()
	setEnv(t, llm)
	_, err := Load()
	return err
}

// Без настроек модель выключена: режим «только шаблоны», значения по умолчанию на месте.
func TestLLMDefaultsToTemplatesOnly(t *testing.T) {
	c := load(t, nil)
	if c.Enabled() || c.Provider != ProviderNone {
		t.Errorf("без настроек модель должна быть выключена: %+v", c)
	}
	if c.BaseURL != "https://ai.api.cloud.yandex.net/v1" || c.AuthScheme != "Bearer" || c.Timeout != 15*time.Second {
		t.Errorf("значения по умолчанию: %v", c)
	}
}

func TestLLMEnabledByKey(t *testing.T) {
	// Ключ есть, провайдер не указан — openai_compat.
	c := load(t, map[string]string{"LLM_API_KEY": "k", "LLM_MODEL": "gpt://f/aliceai-llm"})
	if !c.Enabled() || c.Provider != ProviderOpenAICompat || c.Model != "gpt://f/aliceai-llm" {
		t.Errorf("ключ + модель: %v", c)
	}

	// Ключа нет — только шаблоны, и это не ошибка (даже при openai_compat и без модели).
	c = load(t, map[string]string{"LLM_PROVIDER": "openai_compat"})
	if c.Enabled() {
		t.Errorf("без ключа модель не должна включаться: %v", c)
	}

	// Провайдер none выключает модель, даже если ключ задан.
	c = load(t, map[string]string{"LLM_PROVIDER": "none", "LLM_API_KEY": "k"})
	if c.Enabled() {
		t.Errorf("none при ключе: %v", c)
	}
}

// Имя модели: явное или «Алиса AI» из LLM_PROJECT; без обоих при включённой модели — ошибка.
func TestLLMModelName(t *testing.T) {
	c := load(t, map[string]string{"LLM_API_KEY": "k", "LLM_PROJECT": "b1gfolder"})
	if c.Model != "gpt://b1gfolder/aliceai-llm" || c.Project != "b1gfolder" {
		t.Errorf("имя по умолчанию: %v", c)
	}
	c = load(t, map[string]string{"LLM_API_KEY": "k", "LLM_PROJECT": "b1gfolder", "LLM_MODEL": "gpt://b1gfolder/yandexgpt/latest"})
	if c.Model != "gpt://b1gfolder/yandexgpt/latest" {
		t.Errorf("явная модель не должна заменяться: %v", c)
	}
	// Ollama: проекта нет, модель задана явно.
	c = load(t, map[string]string{"LLM_API_KEY": "ollama", "LLM_BASE_URL": "http://127.0.0.1:11434/v1", "LLM_MODEL": "qwen3"})
	if c.Project != "" || c.Model != "qwen3" || c.BaseURL != "http://127.0.0.1:11434/v1" {
		t.Errorf("Ollama: %v", c)
	}
	if err := loadErr(t, map[string]string{"LLM_API_KEY": "k"}); err == nil {
		t.Error("включённая модель без LLM_MODEL и LLM_PROJECT должна давать ошибку")
	}
}

func TestLLMAuthSchemeAndTimeout(t *testing.T) {
	for in, want := range map[string]string{"Bearer": "Bearer", "bearer": "Bearer", "Api-Key": "Api-Key", "API-KEY": "Api-Key"} {
		if c := load(t, map[string]string{"LLM_AUTH_SCHEME": in}); c.AuthScheme != want {
			t.Errorf("схема %q → %q, ожидалось %q", in, c.AuthScheme, want)
		}
	}
	if c := load(t, map[string]string{"LLM_TIMEOUT": "30s"}); c.Timeout != 30*time.Second {
		t.Errorf("таймаут: %v", c.Timeout)
	}
	for name, env := range map[string]map[string]string{
		"провайдер":      {"LLM_PROVIDER": "gigachat"},
		"схема":          {"LLM_AUTH_SCHEME": "Basic"},
		"таймаут":        {"LLM_TIMEOUT": "быстро"},
		"нулевой":        {"LLM_TIMEOUT": "0s"},
		"отрицательный":  {"LLM_TIMEOUT": "-5s"},
		"слишком долгий": {"LLM_TIMEOUT": "10m"},
	} {
		if err := loadErr(t, env); err == nil {
			t.Errorf("%s: ожидалась ошибка", name)
		}
	}
}

// Ключ не попадает в печать настроек ни в одном формате и ни в самом Config.
func TestLLMKeyIsNeverPrinted(t *testing.T) {
	const key = "СЕКРЕТНЫЙ-КЛЮЧ-xyz"
	setEnv(t, map[string]string{"LLM_API_KEY": key, "LLM_MODEL": "m"})
	cfg, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	for _, out := range []string{
		fmt.Sprintf("%v", cfg.LLM), fmt.Sprintf("%+v", cfg.LLM), fmt.Sprintf("%#v", cfg.LLM), fmt.Sprintf("%s", cfg.LLM),
		fmt.Sprintf("%v", cfg), fmt.Sprintf("%+v", cfg),
	} {
		if strings.Contains(out, key) {
			t.Errorf("ключ попал в печать: %s", out)
		}
	}
	if s := cfg.LLM.String(); !strings.Contains(s, "***") {
		t.Errorf("печать должна показывать, что ключ задан: %s", s)
	}
}

// DATABASE_URL обязателен: значения по умолчанию нет, пустое и из одних пробелов значение отвергается, а текст ошибки
// не содержит ни DSN, ни пароля.
func TestLoadRequiresDatabaseURL(t *testing.T) {
	for name, value := range map[string]string{"пусто": "", "пробелы": "  \t "} {
		setEnv(t, nil)
		t.Setenv("DATABASE_URL", value)
		cfg, err := Load()
		if err == nil {
			t.Fatalf("%s: ожидалась ошибка, получен DSN длиной %d", name, len(cfg.DatabaseDSN))
		}
		if err.Error() != wantDatabaseURLError {
			t.Errorf("%s: текст ошибки изменился (в него не должно попадать значение переменной): %q", name, err.Error())
		}
		if !strings.Contains(err.Error(), "DATABASE_URL") {
			t.Errorf("%s: в ошибке нет имени переменной: %v", name, err)
		}
		if strings.Contains(err.Error(), "password") || strings.Contains(err.Error(), "host=") {
			t.Errorf("%s: в ошибке есть часть DSN", name)
		}
		if cfg != (Config{}) {
			t.Errorf("%s: при ошибке конфигурация должна быть пустой", name)
		}
	}
}

// Заданный DATABASE_URL попадает в конфигурацию как есть.
func TestLoadUsesDatabaseURL(t *testing.T) {
	setEnv(t, nil)
	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.DatabaseDSN != testDSN {
		t.Errorf("DSN в конфигурации отличается от заданного: длина %d, ожидалось %d", len(cfg.DatabaseDSN), len(testDSN))
	}
}

// Пробелы и перевод строки по краям значения отбрасываются (типичный след копирования в .env).
func TestLoadTrimsDatabaseURL(t *testing.T) {
	setEnv(t, nil)
	t.Setenv("DATABASE_URL", "  "+testDSN+"\n")
	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if cfg.DatabaseDSN != testDSN {
		t.Errorf("пробелы по краям не отброшены: длина %d, ожидалось %d", len(cfg.DatabaseDSN), len(testDSN))
	}
}

// Пароль базы не должен вернуться в код: в config.go нет строки подключения с паролем.
func TestConfigSourceHasNoDatabasePasswordLiteral(t *testing.T) {
	src, err := os.ReadFile("config.go")
	if err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{"password=", "user=assistant", "dbname=assistant"} {
		if strings.Contains(string(src), bad) {
			t.Errorf("в config.go осталась часть строки подключения: %q", bad)
		}
	}
}

// Режим данных: по умолчанию planner (модель не видит данных клиента), full только явно, неизвестное значение останавливает запуск.
func TestLLMDataMode(t *testing.T) {
	if c := load(t, nil); c.DataMode != DataModePlanner {
		t.Errorf("по умолчанию %q, ожидался planner", c.DataMode)
	}
	if c := load(t, map[string]string{"LLM_API_KEY": "k", "LLM_PROJECT": "p"}); c.DataMode != DataModePlanner {
		t.Errorf("ключ без режима: %q, ожидался planner", c.DataMode)
	}
	for in, want := range map[string]string{"full": "full", "FULL": "full", " Planner ": "planner"} {
		if c := load(t, map[string]string{"LLM_DATA_MODE": in}); c.DataMode != want {
			t.Errorf("режим %q → %q, ожидалось %q", in, c.DataMode, want)
		}
	}
	for _, bad := range []string{"all", "off", "true", "1"} {
		if err := loadErr(t, map[string]string{"LLM_DATA_MODE": bad}); err == nil {
			t.Errorf("режим %q должен быть ошибкой запуска", bad)
		}
	}
}

func loadChat(t *testing.T, env map[string]string) ChatLLMConfig {
	t.Helper()
	setEnv(t, env)
	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	return cfg.ChatLLM
}

func TestChatLLMDefaultsAndValues(t *testing.T) {
	c := loadChat(t, nil)
	if c.DailyLimit != 100 || c.BudgetTokens != 1_000_000 || c.Deadline != 12*time.Second || c.PlannerModel != "" || c.ComposerModel != "" {
		t.Errorf("по умолчанию: %+v", c)
	}
	c = loadChat(t, map[string]string{
		"CHAT_LLM_PLANNER_MODEL": "aliceai-llm-flash", "CHAT_LLM_COMPOSER_MODEL": "gpt://x/aliceai-llm", "CHAT_LLM_DAILY_LIMIT": "0",
		"CHAT_LLM_BUDGET_DAILY_TOKENS": "5000", "CHAT_LLM_DEADLINE": "15s",
	})
	if c.DailyLimit != 0 || c.BudgetTokens != 5000 || c.Deadline != 15*time.Second || c.PlannerModel != "aliceai-llm-flash" || c.ComposerModel != "gpt://x/aliceai-llm" {
		t.Errorf("значения: %+v", c)
	}
	for name, env := range map[string]map[string]string{
		"лимит не число":       {"CHAT_LLM_DAILY_LIMIT": "много"},
		"лимит отрицателен":    {"CHAT_LLM_DAILY_LIMIT": "-1"},
		"лимит слишком велик":  {"CHAT_LLM_DAILY_LIMIT": "100001"},
		"бюджет не число":      {"CHAT_LLM_BUDGET_DAILY_TOKENS": "x"},
		"бюджет отрицателен":   {"CHAT_LLM_BUDGET_DAILY_TOKENS": "-5"},
		"срок короткий":        {"CHAT_LLM_DEADLINE": "500ms"},
		"срок длиннее 15 с":    {"CHAT_LLM_DEADLINE": "16s"},
		"срок не длительность": {"CHAT_LLM_DEADLINE": "быстро"},
	} {
		if err := loadErr(t, env); err == nil {
			t.Errorf("%s: ожидалась ошибка", name)
		}
	}
	if MaxChatLLMDeadline != 15*time.Second {
		t.Errorf("предел срока %v", MaxChatLLMDeadline)
	}
}

func TestModelFor(t *testing.T) {
	c := LLMConfig{Model: "gpt://b1g/aliceai-llm", Project: "b1g"}
	for in, want := range map[string]string{
		"": "gpt://b1g/aliceai-llm", "  ": "gpt://b1g/aliceai-llm", "aliceai-llm-flash": "gpt://b1g/aliceai-llm-flash",
		"gpt://other/glm-5.4": "gpt://other/glm-5.4", "http://127.0.0.1:11434/v1": "http://127.0.0.1:11434/v1",
	} {
		if got := c.ModelFor(in); got != want {
			t.Errorf("%q → %q, ждали %q", in, got, want)
		}
	}
	if got := (LLMConfig{Model: "qwen3"}).ModelFor("llama3"); got != "llama3" {
		t.Errorf("без каталога имя остаётся как есть: %q", got)
	}
}

func TestControlMinDebtDefaultsAndValues(t *testing.T) {
	load := func(env map[string]string) ControlConfig {
		t.Helper()
		setEnv(t, env)
		cfg, err := Load()
		if err != nil {
			t.Fatalf("Load: %v", err)
		}
		return cfg.Control
	}
	if c := load(nil); c.MinDebtKopecks != 1000*100 {
		t.Errorf("по умолчанию 1000 ₽: %+v", c)
	}
	if c := load(map[string]string{"CONTROL_MIN_DEBT_RUB": "2500"}); c.MinDebtKopecks != 2500*100 {
		t.Errorf("значение: %+v", c)
	}
	if c := load(map[string]string{"CONTROL_MIN_DEBT_RUB": "0"}); c.MinDebtKopecks != 0 {
		t.Errorf("ноль это без минимума: %+v", c)
	}
	for name, v := range map[string]string{"не число": "много", "отрицательное": "-1", "слишком большое": "1000000001", "дробное": "10.5"} {
		err := loadErr(t, map[string]string{"CONTROL_MIN_DEBT_RUB": v})
		if err == nil {
			t.Errorf("%s: ожидалась ошибка", name)
		} else if strings.Contains(err.Error(), v) && v != "" {
			t.Errorf("%s: в тексте ошибки значение %q", name, v)
		}
	}
}

func TestChatLLMConsentRequired(t *testing.T) {
	if c := loadChat(t, nil); !c.ConsentRequired {
		t.Error("по умолчанию согласие нужно")
	}
	if c := loadChat(t, map[string]string{"CHAT_LLM_CONSENT_REQUIRED": "false"}); c.ConsentRequired {
		t.Error("false выключает требование")
	}
	if c := loadChat(t, map[string]string{"CHAT_LLM_CONSENT_REQUIRED": "TRUE"}); !c.ConsentRequired {
		t.Error("TRUE оставляет требование")
	}
	if err := loadErr(t, map[string]string{"CHAT_LLM_CONSENT_REQUIRED": "может"}); err == nil {
		t.Error("непонятное значение: ожидалась ошибка")
	}
}
