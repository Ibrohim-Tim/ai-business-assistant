package middleware

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
)

// Три заголовка (значения записаны здесь отдельно от кода: тест, берущий их из кода, не заметил бы порчи значения).
var wantSecureHeaders = map[string]string{
	"Cache-Control":          "no-store",
	"Pragma":                 "no-cache",
	"X-Content-Type-Options": "nosniff",
}

func requireSecureHeaders(t *testing.T, label string, w *httptest.ResponseRecorder) {
	t.Helper()
	for name, want := range wantSecureHeaders {
		// Result().Header — заголовки, ушедшие вместе со статусом; w.Header() живая карта, и заголовок, поставленный уже
		// после ответа, в ней был бы виден, хотя клиент его не получил.
		if got := w.Result().Header.Get(name); got != want {
			t.Errorf("%s: %s = %q, ожидалось %q", label, name, got, want)
		}
	}
}

// Заголовки стоят у любого ответа: успех, ошибка обработчика, ответ, прерванный более поздним middleware, паника
// после recover, несуществующий маршрут и чужой метод (405 есть только при HandleMethodNotAllowed).
func TestSecureHeadersOnEveryStatus(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.HandleMethodNotAllowed = true
	r.Use(SecureHeaders(), gin.Recovery())
	abort := func(c *gin.Context) { c.AbortWithStatus(http.StatusTooManyRequests) }
	r.GET("/ok", func(c *gin.Context) { c.Status(http.StatusOK) })
	r.GET("/bad", func(c *gin.Context) { c.Status(http.StatusBadRequest) })
	r.GET("/err", func(c *gin.Context) { c.Status(http.StatusInternalServerError) })
	r.GET("/aborted", abort, func(c *gin.Context) { c.Status(http.StatusOK) })
	r.GET("/denied", func(c *gin.Context) { c.AbortWithStatus(http.StatusUnauthorized) })
	r.GET("/forbidden", func(c *gin.Context) { c.AbortWithStatus(http.StatusForbidden) })
	r.GET("/panic", func(c *gin.Context) { panic("сбой обработчика") })
	r.POST("/post-only", func(c *gin.Context) { c.Status(http.StatusOK) })

	cases := []struct {
		method, path string
		code         int
	}{
		{http.MethodGet, "/ok", 200}, {http.MethodGet, "/bad", 400}, {http.MethodGet, "/err", 500},
		{http.MethodGet, "/aborted", 429}, {http.MethodGet, "/denied", 401}, {http.MethodGet, "/forbidden", 403},
		{http.MethodGet, "/panic", 500}, {http.MethodGet, "/nothing", 404}, {http.MethodGet, "/post-only", 405},
	}
	for _, tc := range cases {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(tc.method, tc.path, nil))
		if w.Code != tc.code {
			t.Errorf("%s %s: код %d, ожидался %d", tc.method, tc.path, w.Code, tc.code)
		}
		requireSecureHeaders(t, tc.method+" "+tc.path, w)
	}
}

// Зачем заголовки стоят первыми: middleware, прервавший цепочку раньше них (отказ в доступе, лимит), оставил бы
// ответ без заголовков. Со SecureHeaders впереди они есть; контроль показывает, что в обратном порядке их нет.
func TestSecureHeadersMustPrecedeMiddlewareThatAborts(t *testing.T) {
	gin.SetMode(gin.TestMode)
	deny := func(c *gin.Context) { c.AbortWithStatus(http.StatusUnauthorized) }
	get := func(r *gin.Engine) *httptest.ResponseRecorder {
		r.GET("/x", func(c *gin.Context) { c.Status(http.StatusOK) })
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/x", nil))
		return w
	}

	first := gin.New()
	first.Use(SecureHeaders(), deny)
	w := get(first)
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("код %d, ожидался 401", w.Code)
	}
	requireSecureHeaders(t, "заголовки первыми", w)

	late := gin.New()
	late.Use(deny, SecureHeaders())
	if got := get(late).Result().Header.Get("Cache-Control"); got != "" {
		t.Errorf("контроль не сработал: Cache-Control %q при заголовках после отказа", got)
	}
}
