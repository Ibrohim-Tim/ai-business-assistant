package middleware

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
)

// Заголовки стоят у любого ответа маршрута, в том числе у ответа, который дал сам обработчик с ошибкой,
// и у ответа, прерванного более поздним middleware.
func TestNoStoreSetsHeadersOnEveryStatus(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	abort := func(c *gin.Context) { c.AbortWithStatus(http.StatusTooManyRequests) }
	r.GET("/ok", NoStore(), func(c *gin.Context) { c.Status(http.StatusOK) })
	r.GET("/bad", NoStore(), func(c *gin.Context) { c.Status(http.StatusBadRequest) })
	r.GET("/err", NoStore(), func(c *gin.Context) { c.Status(http.StatusInternalServerError) })
	r.GET("/aborted", NoStore(), abort, func(c *gin.Context) { c.Status(http.StatusOK) })

	for path, code := range map[string]int{"/ok": 200, "/bad": 400, "/err": 500, "/aborted": 429} {
		req := httptest.NewRequest(http.MethodGet, path, nil)
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		if w.Code != code {
			t.Errorf("%s: код %d, ожидался %d", path, w.Code, code)
		}
		if got := w.Header().Get("Cache-Control"); got != "no-store" {
			t.Errorf("%s: Cache-Control = %q", path, got)
		}
		if got := w.Header().Get("Pragma"); got != "no-cache" {
			t.Errorf("%s: Pragma = %q", path, got)
		}
	}
}
