package router_test

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"assistant-backend/internal/config"
	"assistant-backend/internal/models"
	"assistant-backend/internal/router"
	"assistant-backend/internal/security"
	"assistant-backend/internal/testutil"
)

const unauthorizedBody = `{"error":"unauthorized"}`

func newRouter(db *gorm.DB) *gin.Engine {
	gin.SetMode(gin.TestMode)
	return router.New(db, config.Config{
		AuthHashPepper: testutil.Pepper,
		AuthTokenTTL:   time.Hour,
	})
}

func do(r http.Handler, method, path, authHeader string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, nil)
	if authHeader != "" {
		req.Header.Set("Authorization", authHeader)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func bearer(token string) string { return "Bearer " + token }

type meBody struct {
	Name     string `json:"name"`
	Industry string `json:"industry"`
}

func decodeMe(t *testing.T, w *httptest.ResponseRecorder) meBody {
	t.Helper()
	var got meBody
	if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil {
		t.Fatalf("разбор тела ответа %q: %v", w.Body.String(), err)
	}
	return got
}

func TestMe_ValidToken(t *testing.T) {
	db := testutil.NewDB(t)
	client := testutil.CreateClient(t, db, "ООО Ромашка", "Розничная торговля")
	token := testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), false)

	w := do(newRouter(db), http.MethodGet, "/v1/me", bearer(token))

	if w.Code != http.StatusOK {
		t.Fatalf("ожидался 200, получен %d, тело: %s", w.Code, w.Body.String())
	}
	got := decodeMe(t, w)
	if got.Name != "ООО Ромашка" || got.Industry != "Розничная торговля" {
		t.Fatalf("неверные данные клиента: %+v", got)
	}
}

func TestMe_RejectedTokens(t *testing.T) {
	db := testutil.NewDB(t)
	client := testutil.CreateClient(t, db, "ООО Ромашка", "Розничная торговля")
	valid := testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), false)
	expired := testutil.CreateToken(t, db, client.ID, time.Now().Add(-time.Hour), false)
	revoked := testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), true)

	cases := []struct {
		name   string
		header string
	}{
		{"просроченный токен", bearer(expired)},
		{"отозванный токен", bearer(revoked)},
		{"нет заголовка", ""},
		{"чужая схема", "Basic " + valid},
		{"схема без токена", "Bearer"},
		{"пустой токен", "Bearer    "},
		{"неизвестный токен", bearer("no-such-token")},
	}

	r := newRouter(db)
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			w := do(r, http.MethodGet, "/v1/me", tc.header)

			if w.Code != http.StatusUnauthorized {
				t.Fatalf("ожидался 401, получен %d", w.Code)
			}
			// Причина отказа не раскрывается: тело одинаково во всех случаях.
			if body := strings.TrimSpace(w.Body.String()); body != unauthorizedBody {
				t.Fatalf("ожидалось тело %s, получено %s", unauthorizedBody, body)
			}
		})
	}
}

func TestMe_BearerSchemeCaseInsensitive(t *testing.T) {
	db := testutil.NewDB(t)
	client := testutil.CreateClient(t, db, "ООО Ромашка", "Розничная торговля")
	token := testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), false)

	w := do(newRouter(db), http.MethodGet, "/v1/me", "bearer "+token)

	if w.Code != http.StatusOK {
		t.Fatalf("ожидался 200, получен %d", w.Code)
	}
}

// Токен клиента B даёт данные только B и никогда данные A — и наоборот.
func TestMe_TokenOfOtherClientDoesNotExposeFirstClientData(t *testing.T) {
	db := testutil.NewDB(t)
	clientA := testutil.CreateClient(t, db, "Клиент А", "Сфера А")
	clientB := testutil.CreateClient(t, db, "Клиент Б", "Сфера Б")
	tokenA := testutil.CreateToken(t, db, clientA.ID, time.Now().Add(time.Hour), false)
	tokenB := testutil.CreateToken(t, db, clientB.ID, time.Now().Add(time.Hour), false)
	r := newRouter(db)

	wB := do(r, http.MethodGet, "/v1/me", bearer(tokenB))
	if wB.Code != http.StatusOK {
		t.Fatalf("ожидался 200 для B, получен %d", wB.Code)
	}
	if strings.Contains(wB.Body.String(), "Клиент А") || strings.Contains(wB.Body.String(), "Сфера А") {
		t.Fatalf("ответ для токена B содержит данные A: %s", wB.Body.String())
	}
	if got := decodeMe(t, wB); got.Name != "Клиент Б" || got.Industry != "Сфера Б" {
		t.Fatalf("токен B вернул неверные данные: %+v", got)
	}

	wA := do(r, http.MethodGet, "/v1/me", bearer(tokenA))
	if got := decodeMe(t, wA); got.Name != "Клиент А" || got.Industry != "Сфера А" {
		t.Fatalf("токен A вернул неверные данные: %+v", got)
	}
}

func TestLogout_RevokesOnlyCurrentToken(t *testing.T) {
	db := testutil.NewDB(t)
	clientA := testutil.CreateClient(t, db, "Клиент А", "Сфера А")
	clientB := testutil.CreateClient(t, db, "Клиент Б", "Сфера Б")
	tokenA1 := testutil.CreateToken(t, db, clientA.ID, time.Now().Add(time.Hour), false)
	tokenA2 := testutil.CreateToken(t, db, clientA.ID, time.Now().Add(time.Hour), false)
	tokenB := testutil.CreateToken(t, db, clientB.ID, time.Now().Add(time.Hour), false)
	r := newRouter(db)

	w := do(r, http.MethodPost, "/v1/auth/logout", bearer(tokenA1))
	if w.Code != http.StatusNoContent {
		t.Fatalf("ожидался 204, получен %d, тело: %s", w.Code, w.Body.String())
	}

	var stored models.AuthToken
	if err := db.First(&stored, "token_hash = ?", security.Hash(tokenA1, testutil.Pepper)).Error; err != nil {
		t.Fatalf("токен не найден в БД: %v", err)
	}
	if stored.RevokedAt == nil {
		t.Fatal("после logout revoked_at должен быть заполнен")
	}

	// Отозванный токен больше не работает — в том числе для повторного logout.
	if w := do(r, http.MethodGet, "/v1/me", bearer(tokenA1)); w.Code != http.StatusUnauthorized {
		t.Fatalf("отозванный токен: ожидался 401, получен %d", w.Code)
	}
	if w := do(r, http.MethodPost, "/v1/auth/logout", bearer(tokenA1)); w.Code != http.StatusUnauthorized {
		t.Fatalf("повторный logout: ожидался 401, получен %d", w.Code)
	}

	// Другое устройство того же клиента и токен другого клиента не затронуты.
	if w := do(r, http.MethodGet, "/v1/me", bearer(tokenA2)); w.Code != http.StatusOK {
		t.Fatalf("второй токен клиента A: ожидался 200, получен %d", w.Code)
	}
	if w := do(r, http.MethodGet, "/v1/me", bearer(tokenB)); w.Code != http.StatusOK {
		t.Fatalf("токен клиента B: ожидался 200, получен %d", w.Code)
	}
}

func TestLogout_WithoutTokenIsUnauthorized(t *testing.T) {
	db := testutil.NewDB(t)

	w := do(newRouter(db), http.MethodPost, "/v1/auth/logout", "")

	if w.Code != http.StatusUnauthorized {
		t.Fatalf("ожидался 401, получен %d", w.Code)
	}
}

// Сбой БД — это 500, а не 401: клиент не должен разлогиниваться из-за
// проблем на стороне сервера.
func TestMe_DatabaseErrorIsInternalError(t *testing.T) {
	db := testutil.NewDB(t)
	client := testutil.CreateClient(t, db, "ООО Ромашка", "Розничная торговля")
	token := testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), false)
	r := newRouter(db)

	sqlDB, err := db.DB()
	if err != nil {
		t.Fatalf("sql.DB: %v", err)
	}
	if err := sqlDB.Close(); err != nil {
		t.Fatalf("закрытие соединения: %v", err)
	}

	w := do(r, http.MethodGet, "/v1/me", bearer(token))

	if w.Code != http.StatusInternalServerError {
		t.Fatalf("ожидался 500, получен %d, тело: %s", w.Code, w.Body.String())
	}
	if body := strings.TrimSpace(w.Body.String()); body != `{"error":"internal_error"}` {
		t.Fatalf("неожиданное тело ответа: %s", body)
	}
}
