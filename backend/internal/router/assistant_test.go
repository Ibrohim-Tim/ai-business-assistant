package router_test

import (
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"assistant-backend/internal/config"
	"assistant-backend/internal/router"
	"assistant-backend/internal/testutil"
)

const insightURL = "/v1/assistant/daily-insight"

func plainSpaces(s string) string { return strings.ReplaceAll(s, string(rune(0xA0)), " ") }

func TestDailyInsight_RequiresToken(t *testing.T) {
	db := testutil.NewDB(t)
	r := newRouter(db)

	for name, header := range map[string]string{"без токена": "", "чужой токен": bearer("not-a-token")} {
		w := do(r, http.MethodGet, insightURL, header)
		if w.Code != http.StatusUnauthorized || w.Body.String() != unauthorizedBody {
			t.Errorf("%s: статус %d, тело %q", name, w.Code, w.Body.String())
		}
	}
}

// Карточка демо-клиента на 29.09.2026 без модели (режим шаблонов): флаг, оговорка
// «что не учтено» не нужна, но есть оговорка про срок без суммы, остальные флаги по приоритету.
func TestDailyInsight_DemoClient(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)

	got := mustOK(t, get(t, newRouter(db), insightURL, token), insightURL)

	for key, want := range map[string]string{
		"status": "flag", "variant": "alert", "rule": "receivable_overdue", "tone": "alarm",
		"source": "template", "as_of": "2026-09-29",
		"main": "Дебитор ООО «СтройАльянс» не платит уже 62 дня — просрочено 640 тыс. ₽.",
	} {
		value, _ := got[key].(string)
		if plainSpaces(value) != want {
			t.Errorf("%s = %q, ожидалось %q", key, value, want)
		}
	}
	notes, _ := got["notes"].([]any)
	others, _ := got["others"].([]any)
	if len(notes) != 1 || !strings.Contains(plainSpaces(notes[0].(string)), "1 срок платежа без известной суммы") {
		t.Errorf("пояснения: %v", got["notes"])
	}
	if len(others) != 4 {
		t.Errorf("остальных флагов %d, ожидалось 4: %v", len(others), got["others"])
	}
	if len(got) != 9 {
		t.Errorf("в ответе %d полей, ожидалось 9: %v", len(got), got)
	}
}

// 30 запросов в час на клиента из токена; 31-й — 429 с Retry-After и no-store;
// квота другого клиента не затронута.
func TestDailyInsight_RateLimitPerClient(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	other := testutil.CreateClient(t, db, "Другой клиент", "Тест")
	otherToken := testutil.CreateToken(t, db, other.ID, time.Now().Add(time.Hour), false)
	r := newRouter(db)

	for i := 1; i <= 30; i++ {
		if w := get(t, r, insightURL, token); w.Code != http.StatusOK {
			t.Fatalf("запрос %d из 30: статус %d, тело %s", i, w.Code, w.Body.String())
		}
	}
	w := get(t, r, insightURL, token)
	if w.Code != http.StatusTooManyRequests || w.Body.String() != `{"error":"rate_limited"}` {
		t.Fatalf("31-й запрос: статус %d, тело %q", w.Code, w.Body.String())
	}
	// Окно часовое: до освобождения первого места остаётся почти час.
	if secs, err := strconv.Atoi(w.Header().Get("Retry-After")); err != nil || secs < 3500 || secs > 3600 {
		t.Errorf("Retry-After = %q, ожидалось число секунд, близкое к часу", w.Header().Get("Retry-After"))
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("Cache-Control на 429: %q", cc)
	}

	// Лимит относится только к ассистенту: отчёты того же клиента по-прежнему доступны.
	if w := get(t, r, reportPath("balance"), token); w.Code != http.StatusOK {
		t.Errorf("отчёт после исчерпания квоты ассистента: статус %d", w.Code)
	}
	if w := get(t, r, insightURL, otherToken); w.Code != http.StatusOK {
		t.Errorf("квота другого клиента исчерпана чужими запросами: статус %d", w.Code)
	}
}

func TestAssistant_ConsentBeforeWarmCache(t *testing.T) {
	for _, rt := range []struct {
		method, path, body string
		text               func(map[string]any) string
	}{
		{http.MethodGet, insightURL, "", func(a map[string]any) string { return a["main"].(string) }},
		{http.MethodPost, askURL, `{"report":"receivables"}`, func(a map[string]any) string {
			return a["findings"].([]any)[0].(map[string]any)["text"].(string)
		}},
	} {
		t.Run(rt.path, func(t *testing.T) {
			var calls atomic.Int32
			model := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				calls.Add(1)
				_, _ = io.WriteString(w, `{"choices":[{"message":{"content":"{counterparty} давно не платит: {days}, {amount}."},"finish_reason":"stop"}]}`)
			}))
			t.Cleanup(model.Close)
			db := testutil.NewDB(t)
			_, token := seedDemo(t, db)
			r := subRouter(db, newClock(noon).now, func(c *config.Config) {
				c.LLM = config.LLMConfig{
					Provider: config.ProviderOpenAICompat, APIKey: "k", BaseURL: model.URL + "/v1", Model: "m",
					AuthScheme: "Bearer", Timeout: 2 * time.Second,
				}
			})
			assertReply := func(source, text string, count int32) {
				t.Helper()
				a := mustOK(t, call(t, r, rt.method, rt.path, rt.body, token), rt.path)
				if a["source"] != source || plainSpaces(rt.text(a)) != text || calls.Load() != count {
					t.Fatalf("ответ %v, вызовов %d, ожидались %s, %q, %d", a, calls.Load(), source, text, count)
				}
			}
			const template = "Дебитор ООО «СтройАльянс» не платит уже 62 дня — просрочено 640 тыс. ₽."
			const rephrased = "ООО «СтройАльянс» давно не платит: 62 дня, 640 тыс. ₽."
			assertReply("template", template, 0)
			grantCloudConsent(t, r, token)
			assertReply("llm", rephrased, 1)
			assertReply("llm", rephrased, 1)
			mustOK(t, call(t, r, http.MethodPut, cloudURL, `{"given":false}`, token), "отзыв")
			assertReply("template", template, 1)
		})
	}
}

// Неверная настройка модели не доходит до роутера: main проверяет её при старте, а
// роутер при такой ошибке громко падает, а не молча работает без модели.
func TestRouterPanicsOnInvalidLLMConfig(t *testing.T) {
	db := testutil.NewDB(t)
	defer func() {
		if recover() == nil {
			t.Error("роутер принял http-адрес модели в интернете")
		}
	}()
	router.New(db, config.Config{
		AuthHashPepper: testutil.Pepper,
		AuthTokenTTL:   time.Hour,
		LLM: config.LLMConfig{
			Provider: config.ProviderOpenAICompat, APIKey: "k", BaseURL: "http://example.com/v1", Model: "m",
			AuthScheme: "Bearer", Timeout: time.Second,
		},
	})
}
