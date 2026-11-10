package middleware

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/testutil"
)

// Клиент токена, которого нет в базе (в живой базе невозможно: FK CASCADE), и контекст без клиента закрываются, а не
// открываются. Сам RequireAuth здесь заменён заглушкой, которая кладёт client id в контекст.
func TestRequireSubscriptionFailsClosedWithoutAClient(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testutil.NewDB(t)
	handled := false
	run := func(set func(*gin.Context)) *httptest.ResponseRecorder {
		r := gin.New()
		r.GET("/x", func(c *gin.Context) { set(c) }, RequireSubscription(db, time.Now), func(c *gin.Context) {
			handled = true
			c.Status(http.StatusOK)
		})
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/x", nil))
		return w
	}

	w := run(func(c *gin.Context) { c.Set(ctxClientID, uuid.New()) })
	if w.Code != http.StatusServiceUnavailable || w.Header().Get("Cache-Control") != "no-store" {
		t.Errorf("клиента нет в базе: %d, Cache-Control %q", w.Code, w.Header().Get("Cache-Control"))
	}
	w = run(func(c *gin.Context) {})
	if w.Code != http.StatusInternalServerError || w.Header().Get("Cache-Control") != "no-store" {
		t.Errorf("client id нет в контексте: %d, Cache-Control %q", w.Code, w.Header().Get("Cache-Control"))
	}
	w = run(func(c *gin.Context) { c.Set(ctxClientID, uuid.Nil) })
	if w.Code != http.StatusInternalServerError {
		t.Errorf("нулевой client id: %d", w.Code)
	}
	if handled {
		t.Error("обработчик выполнен при закрытом доступе")
	}
}
