package router_test

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"assistant-backend/internal/models"
	"assistant-backend/internal/tax"
	"assistant-backend/internal/testutil"
)

// «Налоги» по HTTP: у демо профиля нет (404 no_tax_profile, /me отдаёт null), с профилем маршруты отвечают; запросы с плохими
// параметрами — 400; ответ несёт оговорку и список вопросов бухгалтеру.
func TestTaxContractAndProfileInMe(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)

	me := func() map[string]any {
		w := call(t, r, http.MethodGet, "/v1/me", "", token)
		var out map[string]any
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &out) != nil {
			t.Fatalf("/me: %d", w.Code)
		}
		return out
	}
	if me()["tax_profile"] != nil {
		t.Fatalf("у демо профиля быть не должно: %v", me()["tax_profile"])
	}
	for _, path := range []string{"/v1/tax/overview", "/v1/tax/usn?period=year", "/v1/tax/calendar"} {
		w := call(t, r, http.MethodGet, path, "", token)
		if w.Code != 404 || !strings.Contains(w.Body.String(), "no_tax_profile") || w.Header().Get("Cache-Control") != "no-store" {
			t.Errorf("%s без профиля: %d %s", path, w.Code, w.Body.String())
		}
	}

	if err := db.Create(&models.TaxProfile{ClientID: client.ID, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 500, MinTaxBps: 100}).Error; err != nil {
		t.Fatal(err)
	}
	tp, ok := me()["tax_profile"].(map[string]any)
	if !ok || tp["regime"] != models.TaxRegimeUSNIncomeExpense || tp["rate_bps"] != float64(500) || tp["min_tax_bps"] != float64(100) {
		t.Fatalf("профиль в /me: %v", me()["tax_profile"])
	}
	for _, path := range []string{"/v1/tax/usn?period=q2", "/v1/tax/usn?period=year&year=abc", "/v1/tax/usn?period=year&year=2019", "/v1/tax/usn?period=year&year=02026", "/v1/tax/calendar?filter=daily"} {
		if w := call(t, r, http.MethodGet, path, "", token); w.Code != 400 {
			t.Errorf("%s: %d", path, w.Code)
		}
	}
	var got struct {
		Year       int        `json:"year"`
		Disclaimer string     `json:"disclaimer"`
		Questions  []string   `json:"questions"`
		Quarters   []struct{} `json:"quarters"`
	}
	w := call(t, r, http.MethodGet, "/v1/tax/overview", "", token)
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &got) != nil || got.Year != 2026 || got.Disclaimer != tax.Disclaimer || len(got.Questions) != len(tax.Questions) || len(got.Quarters) != 4 {
		t.Fatalf("обзор: %d %s", w.Code, w.Body.String())
	}
	var usn struct {
		Period string `json:"period"`
	}
	if w := call(t, r, http.MethodGet, "/v1/tax/usn", "", token); w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &usn) != nil || usn.Period != "year" { // период по умолчанию — год
		t.Errorf("расчёт по умолчанию: %d, период %q", w.Code, usn.Period)
	}
	if w := call(t, r, http.MethodGet, "/v1/tax/calendar?filter=payments", "", token); w.Code != 200 {
		t.Errorf("календарь: %d", w.Code)
	}
}
