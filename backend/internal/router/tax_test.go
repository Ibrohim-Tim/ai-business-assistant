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
	// у демо профиль есть: УСН «доходы минус расходы», 5% и 1%
	if tp, ok := me()["tax_profile"].(map[string]any); !ok || tp["regime"] != models.TaxRegimeUSNIncomeExpense || tp["rate_bps"] != float64(500) || tp["min_tax_bps"] != float64(100) {
		t.Fatalf("профиль демо: %v", me()["tax_profile"])
	}
	// клиент без профиля: в /me пусто, маршруты 404 no_tax_profile
	if err := db.Where("client_id = ?", client.ID).Delete(&models.TaxProfile{}).Error; err != nil {
		t.Fatal(err)
	}
	if me()["tax_profile"] != nil {
		t.Fatalf("профиль удалён, а /me отдаёт %v", me()["tax_profile"])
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
		Quarters   []struct{} `json:"quarters"`
	}
	w := call(t, r, http.MethodGet, "/v1/tax/overview", "", token)
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &got) != nil || got.Year != 2026 || got.Disclaimer != tax.Disclaimer || len(got.Quarters) != 4 {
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

// Демо-клиент видит «Налоги» из коробки, и суммы экранов сходятся: аванс календаря за 9 месяцев равен приросту «Расчёта УСН» за те же
// девять месяцев, строки с суммой в календаре платежи, а минимальный налог больше расчётного (1% от доходов против 5% от базы).
func TestDemoTaxScreensAreCoherent(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)

	var cal struct {
		Items []struct {
			Title     string `json:"title"`
			Kind      string `json:"kind"`
			Amount    *int64 `json:"amount_kopecks"`
			AmountTag string `json:"amount_tag"`
		} `json:"items"`
	}
	if w := call(t, r, http.MethodGet, "/v1/tax/calendar?filter=payments", "", token); w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &cal) != nil {
		t.Fatalf("календарь: %d %s", w.Code, w.Body.String())
	}
	if len(cal.Items) != 4 {
		t.Fatalf("платежей в календаре демо %d, ждали 4 (аванс УСН и три ЕНП): %+v", len(cal.Items), cal.Items)
	}
	var advance int64
	for _, it := range cal.Items {
		if it.Kind != tax.KindPayment || it.Amount == nil || it.AmountTag != tax.TagKnown {
			t.Errorf("строка календаря: %+v", it)
		}
		if strings.HasPrefix(it.Title, "Авансовый платёж по УСН") {
			advance = *it.Amount
		}
	}
	if w := call(t, r, http.MethodGet, "/v1/tax/calendar?filter=reports", "", token); w.Code != 200 || !strings.Contains(w.Body.String(), "РСВ и 6-НДФЛ") || strings.Contains(w.Body.String(), "ЕНП") {
		t.Errorf("отчёты в календаре: %d %s", w.Code, w.Body.String())
	}
	var usn struct {
		IncrementKopecks int64 `json:"increment_kopecks"`
		MinApplies       bool  `json:"min_applies"`
		TaxKopecks       int64 `json:"tax_kopecks"`
		MinTaxKopecks    int64 `json:"min_tax_kopecks"`
	}
	if w := call(t, r, http.MethodGet, "/v1/tax/usn?period=m9", "", token); w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &usn) != nil {
		t.Fatalf("расчёт УСН: %d", w.Code)
	}
	if advance != 75_000_00 || usn.IncrementKopecks != advance {
		t.Errorf("аванс календаря %d, прирост «Расчёта УСН» %d: должны совпасть и равняться 75 000 ₽", advance, usn.IncrementKopecks)
	}
	if !usn.MinApplies || usn.MinTaxKopecks <= usn.TaxKopecks {
		t.Errorf("минимальный налог демо должен быть больше расчётного: %+v", usn)
	}
	var ov struct {
		NextPayment *struct {
			Title     string `json:"title"`
			AmountTag string `json:"amount_tag"`
		} `json:"next_payment"`
	}
	if w := call(t, r, http.MethodGet, "/v1/tax/overview", "", token); w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &ov) != nil || ov.NextPayment == nil || !strings.HasPrefix(ov.NextPayment.Title, "Авансовый платёж по УСН") {
		t.Errorf("ближайший платёж: %d %s", w.Code, w.Body.String())
	}
}
