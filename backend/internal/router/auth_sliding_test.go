package router_test

import (
	"net/http"
	"sync"
	"testing"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/testutil"
)

// Скользящий срок через настоящий роутер: токен выдан обменом кода, моменты «перематываются» в базе.

func slidingEnv(t *testing.T) (db *gorm.DB, token, tokenHash string, clientName string, r http.Handler) {
	t.Helper()
	db = testutil.NewDB(t)
	r = activateRouter(db) // TTL роутера 90 дней
	c := testutil.CreateClient(t, db, "Клиент скользящий", "")
	token = tokenOf(t, activate(r, codeBody(newCode(t, db, c.ID))))
	return db, token, "", c.Name, r
}

func rewind(t *testing.T, db *gorm.DB, set string) {
	t.Helper()
	if err := db.Exec("UPDATE auth_tokens SET " + set).Error; err != nil {
		t.Fatalf("перемотка: %v", err)
	}
}

func boolQ(t *testing.T, db *gorm.DB, q string) bool {
	t.Helper()
	var v bool
	if err := db.Raw(q).Scan(&v).Error; err != nil {
		t.Fatalf("%s: %v", q, err)
	}
	return v
}

// Через сутки после последнего использования обращение продлевает срок до now()+90 дней и обновляет last_used_at.
func TestSlidingTokenIsExtendedOnUse(t *testing.T) {
	db, token, _, _, r := slidingEnv(t)
	rewind(t, db, "last_used_at = now() - interval '2 days', expires_at = now() + interval '40 days'")

	if w := do(r, http.MethodGet, "/v1/me", bearer(token)); w.Code != http.StatusOK {
		t.Fatalf("/me: код %d, тело %s", w.Code, w.Body.String())
	}
	if !boolQ(t, db, `SELECT expires_at > now() + interval '89 days 23 hours' AND expires_at <= now() + interval '90 days'
		AND last_used_at > now() - interval '1 minute' FROM auth_tokens`) {
		t.Error("срок не продлён до 90 дней или last_used_at не обновлён")
	}
}

// В пределах суток повторные обращения ничего не пишут.
func TestSlidingTokenIsNotWrittenMoreThanOncePerDay(t *testing.T) {
	db, token, _, _, r := slidingEnv(t)
	if w := do(r, http.MethodGet, "/v1/me", bearer(token)); w.Code != http.StatusOK {
		t.Fatalf("первое обращение: %d", w.Code)
	}
	var first struct {
		LastUsedAt, ExpiresAt, UpdatedAt time.Time
	}
	db.Raw("SELECT last_used_at, expires_at, updated_at FROM auth_tokens").Scan(&first)
	if first.LastUsedAt.IsZero() {
		t.Fatal("после первого обращения last_used_at не задан")
	}
	for i := 0; i < 5; i++ {
		if w := do(r, http.MethodGet, "/v1/me", bearer(token)); w.Code != http.StatusOK {
			t.Fatalf("обращение %d: %d", i+2, w.Code)
		}
	}
	var next struct {
		LastUsedAt, ExpiresAt, UpdatedAt time.Time
	}
	db.Raw("SELECT last_used_at, expires_at, updated_at FROM auth_tokens").Scan(&next)
	if !next.LastUsedAt.Equal(first.LastUsedAt) || !next.ExpiresAt.Equal(first.ExpiresAt) || !next.UpdatedAt.Equal(first.UpdatedAt) {
		t.Errorf("строка токена менялась в пределах суток: было %+v, стало %+v", first, next)
	}
}

// Потолок: срок продлевается только до absolute_expires_at, после потолка токен перестаёт работать.
func TestSlidingTokenStopsAtTheCeiling(t *testing.T) {
	db, token, _, _, r := slidingEnv(t)
	rewind(t, db, "last_used_at = now() - interval '2 days', expires_at = now() + interval '1 day', absolute_expires_at = now() + interval '5 days'")
	if w := do(r, http.MethodGet, "/v1/me", bearer(token)); w.Code != http.StatusOK {
		t.Fatalf("до потолка: код %d", w.Code)
	}
	if !boolQ(t, db, "SELECT expires_at = absolute_expires_at FROM auth_tokens") {
		t.Error("срок вышел за потолок или не дошёл до него")
	}

	rewind(t, db, "last_used_at = now() - interval '2 days', expires_at = now() - interval '1 second', absolute_expires_at = now() - interval '1 second'")
	if w := do(r, http.MethodGet, "/v1/me", bearer(token)); w.Code != http.StatusUnauthorized || w.Body.String() != unauthorizedBody {
		t.Errorf("после потолка: код %d, тело %s", w.Code, w.Body.String())
	}
	if !boolQ(t, db, "SELECT expires_at = absolute_expires_at AND last_used_at < now() - interval '1 day' FROM auth_tokens") {
		t.Error("просроченный токен был изменён")
	}
}

// Просроченный и отозванный токены не продлеваются и не принимаются.
func TestSlidingTokenNeverRevivesExpiredOrRevoked(t *testing.T) {
	db, token, _, _, r := slidingEnv(t)
	rewind(t, db, "last_used_at = now() - interval '5 days', expires_at = now() - interval '1 second'")
	if w := do(r, http.MethodGet, "/v1/me", bearer(token)); w.Code != http.StatusUnauthorized {
		t.Errorf("просроченный: код %d", w.Code)
	}
	if !boolQ(t, db, "SELECT expires_at < now() FROM auth_tokens") {
		t.Error("просроченный токен продлён")
	}

	rewind(t, db, "expires_at = now() + interval '30 days', revoked_at = now()")
	if w := do(r, http.MethodGet, "/v1/me", bearer(token)); w.Code != http.StatusUnauthorized {
		t.Errorf("отозванный: код %d", w.Code)
	}
}

// Пятьдесят параллельных обращений с одним токеном: все успешны, срок в итоге продлён один раз.
func TestSlidingTokenParallelRequests(t *testing.T) {
	db, token, _, _, r := slidingEnv(t)
	rewind(t, db, "last_used_at = now() - interval '3 days', expires_at = now() + interval '10 days'")

	const workers = 50
	codes := make([]int, workers)
	var wg sync.WaitGroup
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			codes[i] = do(r, http.MethodGet, "/v1/me", bearer(token)).Code
		}()
	}
	wg.Wait()
	for i, c := range codes {
		if c != http.StatusOK {
			t.Errorf("запрос %d: код %d", i, c)
		}
	}
	if !boolQ(t, db, `SELECT expires_at > now() + interval '89 days' AND last_used_at > now() - interval '1 minute' FROM auth_tokens`) {
		t.Error("срок не продлён")
	}
}

// Logout по-прежнему отзывает токен, выданный обменом кода и продлённый.
func TestSlidingTokenLogoutStillRevokes(t *testing.T) {
	db, token, _, _, r := slidingEnv(t)
	rewind(t, db, "last_used_at = now() - interval '2 days'")
	if w := do(r, http.MethodGet, "/v1/me", bearer(token)); w.Code != http.StatusOK {
		t.Fatalf("/me: %d", w.Code)
	}
	if w := do(r, http.MethodPost, "/v1/auth/logout", bearer(token)); w.Code != http.StatusNoContent {
		t.Fatalf("logout: %d", w.Code)
	}
	if w := do(r, http.MethodGet, "/v1/me", bearer(token)); w.Code != http.StatusUnauthorized {
		t.Errorf("после logout: %d", w.Code)
	}
}
