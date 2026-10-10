package middleware

import (
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/ratelimit"
)

// engine строит маршрут за подставным «RequireAuth»: клиент берётся из заголовка
// X-Test-Client (пусто — клиента в контексте нет), статус ответа — из X-Test-Status.
func engine(l *ratelimit.WindowLimiter) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		if raw := c.GetHeader("X-Test-Client"); raw != "" {
			c.Set(ctxClientID, uuid.MustParse(raw))
		}
		c.Next()
	})
	r.GET("/limited", RateLimitPerClient(l), func(c *gin.Context) {
		status := http.StatusOK
		if raw := c.GetHeader("X-Test-Status"); raw != "" {
			status, _ = strconv.Atoi(raw)
		}
		c.JSON(status, gin.H{"ok": status == http.StatusOK})
	})
	return r
}

func call(r http.Handler, client uuid.UUID, remoteAddr, status string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodGet, "/limited", nil)
	req.RemoteAddr = remoteAddr
	if client != uuid.Nil {
		req.Header.Set("X-Test-Client", client.String())
	}
	if status != "" {
		req.Header.Set("X-Test-Status", status)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func TestRateLimitPerClientAnswers429WithRetryAfter(t *testing.T) {
	r := engine(ratelimit.NewWindowLimiter(3, time.Hour))
	client := uuid.New()
	for i := 1; i <= 3; i++ {
		if w := call(r, client, "10.0.0.1:1", ""); w.Code != http.StatusOK {
			t.Fatalf("запрос %d из 3: статус %d", i, w.Code)
		}
	}
	w := call(r, client, "10.0.0.1:1", "")
	if w.Code != http.StatusTooManyRequests || w.Body.String() != `{"error":"rate_limited"}` {
		t.Fatalf("четвёртый запрос: статус %d, тело %q", w.Code, w.Body.String())
	}
	if secs, err := strconv.Atoi(w.Header().Get("Retry-After")); err != nil || secs < 1 || secs > 3600 {
		t.Errorf("Retry-After = %q, ожидалось целое от 1 до 3600", w.Header().Get("Retry-After"))
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("Cache-Control %q на 429, ожидался no-store", cc)
	}
}

// Ключ квоты — клиент, а не адрес: у другого клиента с того же IP своя квота, а
// один клиент с разных IP делит одну.
func TestRateLimitIsPerClientNotPerIP(t *testing.T) {
	r := engine(ratelimit.NewWindowLimiter(2, time.Hour))
	a, b := uuid.New(), uuid.New()

	call(r, a, "10.0.0.1:1", "")
	call(r, a, "10.0.0.2:1", "") // тот же клиент с другого адреса
	if w := call(r, a, "10.0.0.3:1", ""); w.Code != http.StatusTooManyRequests {
		t.Errorf("клиент обошёл квоту сменой адреса: статус %d", w.Code)
	}
	if w := call(r, b, "10.0.0.1:1", ""); w.Code != http.StatusOK {
		t.Errorf("квота другого клиента с того же адреса занята: статус %d", w.Code)
	}
}

// Упавшие запросы считаются, отказ 429 в квоту не идёт.
func TestRateLimitCountsFailedRequests(t *testing.T) {
	r := engine(ratelimit.NewWindowLimiter(2, time.Hour))
	client := uuid.New()
	for i := 0; i < 2; i++ {
		if w := call(r, client, "10.0.0.1:1", "500"); w.Code != http.StatusInternalServerError {
			t.Fatalf("упавший запрос %d: статус %d", i, w.Code)
		}
	}
	if w := call(r, client, "10.0.0.1:1", ""); w.Code != http.StatusTooManyRequests {
		t.Errorf("упавшие запросы не попали в квоту: статус %d", w.Code)
	}
}

// Без клиента в контексте — закрываемся 500, а не пропускаем без лимита.
func TestRateLimitFailsClosedWithoutClient(t *testing.T) {
	r := engine(ratelimit.NewWindowLimiter(10, time.Hour))
	w := call(r, uuid.Nil, "10.0.0.1:1", "")
	if w.Code != http.StatusInternalServerError || w.Body.String() != `{"error":"internal_error"}` {
		t.Errorf("без клиента: статус %d, тело %q", w.Code, w.Body.String())
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("Cache-Control %q, ожидался no-store", cc)
	}
}

// Retry-After округляется вверх: при округлении вниз клиент вернулся бы на секунду
// раньше срока и снова получил 429. Окно 2,5 с: сразу после первого запроса до
// освобождения остаётся чуть меньше 2,5 с, то есть ровно 3 после округления вверх.
func TestRateLimitRetryAfterRoundsUp(t *testing.T) {
	r := engine(ratelimit.NewWindowLimiter(1, 2500*time.Millisecond))
	client := uuid.New()
	call(r, client, "10.0.0.1:1", "")

	w := call(r, client, "10.0.0.1:1", "")
	if w.Code != http.StatusTooManyRequests || w.Header().Get("Retry-After") != "3" {
		t.Errorf("статус %d, Retry-After %q; ожидались 429 и 3", w.Code, w.Header().Get("Retry-After"))
	}
}
