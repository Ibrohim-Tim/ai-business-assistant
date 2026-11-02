package router

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"assistant-backend/internal/ratelimit"
)

// Лимит неудач входа сохранён для обмена кода активации (он подключится на следующем этапе): сам
// middleware и числа живут в router.go, пока маршрута нет, их держит этот тест.
func TestAuthFailureLimitSettings(t *testing.T) {
	// ТЗ, «Отказы и лимиты активации»: 10 неудач за 15 минут, затем блок на 15 минут.
	if authFailureLimitMax != 10 || authFailureLimitWindow != 15*time.Minute || authFailureLimitBlockFor != 15*time.Minute {
		t.Errorf("лимит: %d за %v, блок %v", authFailureLimitMax, authFailureLimitWindow, authFailureLimitBlockFor)
	}
}

func limitedEngine() *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	_ = r.SetTrustedProxies(nil) // как в router.New: заголовкам X-Forwarded-For не верим
	limiter := ratelimit.NewFailureLimiter(authFailureLimitMax, authFailureLimitWindow, authFailureLimitBlockFor)
	r.POST("/x", rateLimitAuthFailures(limiter), func(c *gin.Context) {
		if c.Query("ok") == "1" {
			c.Status(http.StatusOK)
			return
		}
		c.JSON(http.StatusUnauthorized, gin.H{"error": "invalid_code"})
	})
	return r
}

func hit(r *gin.Engine, ip, query string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodPost, "/x"+query, nil)
	req.RemoteAddr = ip + ":4000"
	req.Header.Set("X-Forwarded-For", "203.0.113.99") // подделка не должна менять ключ лимита
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

// Десять неудач с одного IP — следующий запрос 429, даже верный; другой IP не затронут.
func TestRateLimitAuthFailuresBlocksAfterTenFailures(t *testing.T) {
	r := limitedEngine()
	for i := 1; i <= authFailureLimitMax; i++ {
		if w := hit(r, "192.0.2.1", ""); w.Code != http.StatusUnauthorized {
			t.Fatalf("неудача %d: код %d, ожидался 401", i, w.Code)
		}
	}
	w := hit(r, "192.0.2.1", "?ok=1")
	if w.Code != http.StatusTooManyRequests || w.Body.String() != `{"error":"too_many_attempts"}` {
		t.Errorf("после %d неудач: код %d, тело %s", authFailureLimitMax, w.Code, w.Body.String())
	}
	if w := hit(r, "192.0.2.2", ""); w.Code != http.StatusUnauthorized {
		t.Errorf("другой IP: код %d, ожидался 401 (блокировка чужая)", w.Code)
	}
}

// Девять неудач ещё не блокируют, а успешные запросы в счёт не идут.
func TestRateLimitAuthFailuresCountsOnlyFailures(t *testing.T) {
	r := limitedEngine()
	for i := 0; i < authFailureLimitMax-1; i++ {
		hit(r, "192.0.2.1", "")
	}
	for i := 0; i < 30; i++ {
		if w := hit(r, "192.0.2.1", "?ok=1"); w.Code != http.StatusOK {
			t.Fatalf("успешный запрос %d: код %d (успехи не должны считаться)", i+1, w.Code)
		}
	}
	if w := hit(r, "192.0.2.1", ""); w.Code != http.StatusUnauthorized {
		t.Fatalf("десятая неудача: код %d, ожидался 401", w.Code)
	}
	if w := hit(r, "192.0.2.1", ""); w.Code != http.StatusTooManyRequests {
		t.Errorf("после десяти неудач: код %d, ожидался 429", w.Code)
	}
}
