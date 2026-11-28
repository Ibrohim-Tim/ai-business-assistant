package router_test

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/testutil"
)

// Имена только выдуманные.
const (
	testFirstName = "Алексей"
	otherName     = "Зоэ"
)

// Имя из кода: ответ активации содержит first_name ровно с этим именем, остальные поля прежние.
func TestActivateReturnsFirstNameFromTheCode(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "ООО «Тёплый Дом»", "")
	plain := testutil.CreateActivationCodeWithName(t, db, c.ID, "директор", testFirstName, time.Now().Add(24*time.Hour))

	w := activate(r, codeBody(plain))
	if w.Code != http.StatusOK {
		t.Fatalf("код %d, тело %s", w.Code, w.Body.String())
	}
	var body map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if len(body) != 4 || body["first_name"] != testFirstName || body["client_id"] != c.ID.String() || body["token"] == nil || body["expires_at"] == nil {
		t.Fatalf("тело должно содержать token, client_id, expires_at и first_name: %v", body)
	}
}

// Без имени поле first_name в ответе отсутствует вовсе (не пустая строка и не null).
func TestActivateOmitsFirstNameWhenNotGiven(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "Клиент", "")
	plain := testutil.CreateActivationCode(t, db, c.ID, "директор", time.Now().Add(24*time.Hour))

	w := activate(r, codeBody(plain))
	if w.Code != http.StatusOK {
		t.Fatalf("код %d, тело %s", w.Code, w.Body.String())
	}
	if strings.Contains(w.Body.String(), "first_name") {
		t.Errorf("в ответе без имени есть first_name: %s", w.Body.String())
	}
	var body map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if _, ok := body["first_name"]; ok || len(body) != 3 {
		t.Errorf("тело: %v", body)
	}
}

// Имя отдаётся один раз: код одноразовый, повторная активация тем же кодом остаётся 401 и имени не раскрывает.
func TestActivateFirstNameIsGivenOnceAndNotOnReuse(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "Клиент", "")
	plain := testutil.CreateActivationCodeWithName(t, db, c.ID, "директор", testFirstName, time.Now().Add(24*time.Hour))

	if w := activate(r, codeBody(plain)); w.Code != http.StatusOK || !strings.Contains(w.Body.String(), testFirstName) {
		t.Fatalf("первая активация: код %d, тело %s", w.Code, w.Body.String())
	}
	w := activate(r, codeBody(plain))
	if w.Code != http.StatusUnauthorized || strings.TrimSpace(w.Body.String()) != invalidCode {
		t.Errorf("повторно: код %d, тело %s", w.Code, w.Body.String())
	}
	if strings.Contains(w.Body.String(), testFirstName) {
		t.Error("повторная попытка раскрыла имя")
	}
}

// Неудачные попытки (неизвестный, использованный, просроченный, отозванный коды) имени не раскрывают и отвечают одинаково.
func TestActivateRefusalsNeverRevealTheName(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "Клиент", "")

	expired := testutil.CreateActivationCodeWithName(t, db, c.ID, "директор", testFirstName, time.Now().Add(-time.Hour))
	revoked := testutil.CreateActivationCodeWithName(t, db, c.ID, "директор", testFirstName, time.Now().Add(24*time.Hour))
	if err := db.Exec("UPDATE activation_codes SET revoked_at = now() WHERE code_hash = ?", codeHashOf(revoked)).Error; err != nil {
		t.Fatal(err)
	}
	used := testutil.CreateActivationCodeWithName(t, db, c.ID, "директор", testFirstName, time.Now().Add(24*time.Hour))
	if w := activate(r, codeBody(used)); w.Code != http.StatusOK {
		t.Fatalf("погашение кода: %d", w.Code)
	}
	for name, code := range map[string]string{
		"неизвестный":     strings.Repeat("Z", 4) + "-" + strings.Repeat("Z", 4) + "-" + strings.Repeat("Z", 4),
		"просроченный":    expired,
		"отозванный":      revoked,
		"использованный":  used,
		"неверный формат": "мусор",
	} {
		w := activate(r, codeBody(code))
		if w.Code != http.StatusUnauthorized || strings.TrimSpace(w.Body.String()) != invalidCode {
			t.Errorf("%s: код %d, тело %s", name, w.Code, w.Body.String())
		}
		if strings.Contains(w.Body.String(), testFirstName) || strings.Contains(w.Body.String(), "first_name") {
			t.Errorf("%s: имя раскрыто: %s", name, w.Body.String())
		}
	}
}

// Имя не уходит в токен и не отдаётся другими маршрутами: /me, отчёт и logout не содержат ни имени, ни first_name; в auth_tokens имени нет.
func TestFirstNameStaysOutOfTokenAndOtherEndpoints(t *testing.T) {
	db := testutil.NewDB(t)
	r := activateRouter(db)
	c := testutil.CreateClient(t, db, "ООО «Тёплый Дом»", "торговля")
	plain := testutil.CreateActivationCodeWithName(t, db, c.ID, "директор", testFirstName, time.Now().Add(24*time.Hour))
	token := tokenOf(t, activate(r, codeBody(plain)))

	for _, path := range []string{"/v1/me", "/v1/reports/balance", "/v1/reports/receivables", "/v1/reports/deadlines", "/v1/charts/balance"} {
		w := do(r, http.MethodGet, path, bearer(token))
		if strings.Contains(w.Body.String(), testFirstName) || strings.Contains(w.Body.String(), "first_name") {
			t.Errorf("%s: в ответе имя: %s", path, w.Body.String())
		}
	}
	var tokenRow string
	if err := db.Raw("SELECT row_to_json(t)::text FROM auth_tokens t WHERE client_id = ?", c.ID).Scan(&tokenRow).Error; err != nil {
		t.Fatal(err)
	}
	if strings.Contains(tokenRow, testFirstName) || strings.Contains(tokenRow, "first_name") {
		t.Errorf("имя в записи токена: %s", tokenRow)
	}
	var cols int64
	if err := db.Raw("SELECT count(*) FROM information_schema.columns WHERE table_name = 'auth_tokens' AND column_name = 'first_name'").Scan(&cols).Error; err != nil || cols != 0 {
		t.Errorf("в auth_tokens появилась колонка first_name: %d %v", cols, err)
	}
	// имя остаётся на погашенном коде
	var stored string
	if err := db.Raw("SELECT first_name FROM activation_codes WHERE code_hash = ?", codeHashOf(plain)).Scan(&stored).Error; err != nil || stored != testFirstName {
		t.Errorf("на коде имя %q %v", stored, err)
	}
	if out := do(r, http.MethodPost, "/v1/auth/logout", bearer(token)); strings.Contains(out.Body.String(), testFirstName) {
		t.Error("имя в ответе logout")
	}
}

// Имя не попадает в журнал: ни в штатные строки, ни в журнал GORM, ни при отказах и сбое.
func TestActivateLogsNeverContainTheFirstName(t *testing.T) {
	db := testutil.NewDB(t)
	logged, buf := captureLogs(t, db)
	r := activateRouter(logged)
	c := testutil.CreateClient(t, db, "Клиент", "")

	good := testutil.CreateActivationCodeWithName(t, db, c.ID, "директор", testFirstName, time.Now().Add(24*time.Hour))
	token := tokenOf(t, activate(r, codeBody(good)))
	activate(r, codeBody(good)) // повторно: отказ
	for i := 0; i < 9; i++ {
		testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
	}
	limited := testutil.CreateActivationCodeWithName(t, db, c.ID, "директор", otherName, time.Now().Add(24*time.Hour))
	activate(r, codeBody(limited)) // отказ по лимиту
	do(r, http.MethodGet, "/v1/me", bearer(token))

	text := buf.String()
	if text == "" {
		t.Fatal("журнал пуст: проверка ничего бы не доказала")
	}
	for name, v := range map[string]string{"имя": testFirstName, "второе имя": otherName, "строчное имя": strings.ToLower(testFirstName)} {
		if strings.Contains(text, v) {
			t.Errorf("в журнале есть %s (%q):\n%s", name, v, text)
		}
	}
}
