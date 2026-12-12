package router_test

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"assistant-backend/internal/consent"
	"assistant-backend/internal/models"
	"assistant-backend/internal/subscription"
	"assistant-backend/internal/testutil"
)

// Настройки клиента (срок оплаты по умолчанию) и согласие на облако: строгий разбор, границы, изоляция клиентов, замок подписки.

const (
	settingsURL = "/v1/me/settings"
	consentsURL = "/v1/me/consents"
	cloudURL    = "/v1/me/consents/cloud_llm"
)

func patch(t *testing.T, r http.Handler, path, body, token string) *httptest.ResponseRecorder {
	t.Helper()
	return call(t, r, http.MethodPatch, path, body, token)
}

func TestMeSettings_DefaultsAndPatch(t *testing.T) {
	db := testutil.NewDB(t)
	_, tokenA := controlClient(t, db, "Срок А")
	_, tokenB := controlClient(t, db, "Срок Б")
	r := newRouter(db)

	me := mustOK(t, get(t, r, "/v1/me", tokenA), "me")
	st := me["settings"].(map[string]any)
	if num(t, st, "payment_term_suppliers_days") != 14 || num(t, st, "payment_term_customers_days") != 14 {
		t.Fatalf("по умолчанию 14 и 14: %v", st)
	}
	// одно поле: второе не трогается
	w := patch(t, r, settingsURL, `{"payment_term_suppliers_days":30}`, tokenA)
	if w.Code != http.StatusOK || num(t, decode(t, w.Body.String()), "payment_term_suppliers_days") != 30 || num(t, decode(t, w.Body.String()), "payment_term_customers_days") != 14 {
		t.Fatalf("одно поле: %d %s", w.Code, w.Body.String())
	}
	if w.Header().Get("Cache-Control") != "no-store" {
		t.Errorf("Cache-Control %q", w.Header().Get("Cache-Control"))
	}
	// оба поля, границы включительно (0 и 365)
	w = patch(t, r, settingsURL, `{"payment_term_suppliers_days":0,"payment_term_customers_days":365}`, tokenA)
	d := decode(t, w.Body.String())
	if w.Code != http.StatusOK || num(t, d, "payment_term_suppliers_days") != 0 || num(t, d, "payment_term_customers_days") != 365 {
		t.Fatalf("границы 0 и 365: %d %s", w.Code, w.Body.String())
	}
	me = mustOK(t, get(t, r, "/v1/me", tokenA), "me")
	if st := me["settings"].(map[string]any); num(t, st, "payment_term_suppliers_days") != 0 || num(t, st, "payment_term_customers_days") != 365 {
		t.Errorf("/me после записи: %v", st)
	}
	// клиент Б не затронут
	me = mustOK(t, get(t, r, "/v1/me", tokenB), "me")
	if st := me["settings"].(map[string]any); num(t, st, "payment_term_suppliers_days") != 14 || num(t, st, "payment_term_customers_days") != 14 {
		t.Errorf("настройка клиента А изменила клиента Б: %v", st)
	}
}

func TestMeSettings_RejectsBadBodies(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := controlClient(t, db, "Плохие тела")
	r := newRouter(db)
	for _, c := range []struct{ body, code string }{
		{`{"payment_term_suppliers_days":-1}`, "invalid_term"},
		{`{"payment_term_suppliers_days":366}`, "invalid_term"},
		{`{"payment_term_customers_days":9999}`, "invalid_term"},
		{`{}`, "invalid_request"},
		{``, "invalid_request"},
		{`{"payment_term_suppliers_days":"много"}`, "invalid_request"},
		{`{"payment_term_suppliers_days":10.5}`, "invalid_request"},
		{`{"payment_term_suppliers_days":10,"extra":1}`, "invalid_request"},
		{`{"payment_term_suppliers_days":10} {}`, "invalid_request"},
		{`{"name":"Чужое имя"}`, "invalid_request"},
	} {
		w := patch(t, r, settingsURL, c.body, token)
		if w.Code != http.StatusBadRequest || decode(t, w.Body.String())["error"] != c.code {
			t.Errorf("%.50s: %d %s, ожидался 400 %s", c.body, w.Code, w.Body.String(), c.code)
		}
	}
	me := mustOK(t, get(t, r, "/v1/me", token), "me")
	if st := me["settings"].(map[string]any); num(t, st, "payment_term_suppliers_days") != 14 {
		t.Errorf("после отказов значение изменилось: %v", st)
	}
}

func TestMeSettingsAndConsents_RequireTokenAndSubscription(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)
	routes := []struct {
		method, path, body string
		inactiveStatus     int
	}{
		{http.MethodPatch, settingsURL, `{"payment_term_suppliers_days":20}`, http.StatusForbidden},
		{http.MethodGet, consentsURL, "", http.StatusOK},
		{http.MethodPut, cloudURL, `{"given":false}`, http.StatusOK},
		{http.MethodPut, cloudURL, `{"given":true,"text_version":"` + consent.CloudTextVersion + `"}`, http.StatusForbidden},
	}
	for _, rt := range routes {
		if w := call(t, r, rt.method, rt.path, rt.body, ""); w.Code != http.StatusUnauthorized {
			t.Errorf("%s %s без токена: %d", rt.method, rt.path, w.Code)
		}
	}
	for name, paid := range map[string]*subscription.Date{"вчера": date("2026-11-09"), "нет": nil} {
		testutil.SetPaidUntil(t, db, client.ID, date("2026-11-10"))
		grantCloudConsent(t, r, token)
		testutil.SetPaidUntil(t, db, client.ID, paid)
		for _, rt := range routes {
			w := call(t, r, rt.method, rt.path, rt.body, token)
			if w.Code != rt.inactiveStatus || w.Header().Get("Cache-Control") != "no-store" {
				t.Errorf("подписка %s, %s %s %s: %d %s", name, rt.method, rt.path, rt.body, w.Code, w.Body.String())
			}
		}
		got := mustOK(t, get(t, r, consentsURL, token), "согласие после отзыва")
		if got["cloud_llm"].(map[string]any)["given"] != false {
			t.Errorf("согласие осталось после отзыва: %v", got)
		}
	}
	var cl models.Client
	db.First(&cl, "id = ?", client.ID)
	if cl.PaymentTermSuppliersDays != 14 {
		t.Errorf("запись при закрытой подписке изменила срок: %d", cl.PaymentTermSuppliersDays)
	}
}

func TestConsents_CloudFlow(t *testing.T) {
	db := testutil.NewDB(t)
	_, tokenA := controlClient(t, db, "Согласие А")
	_, tokenB := controlClient(t, db, "Согласие Б")
	r := newRouter(db)
	cloud := func(token string) map[string]any {
		t.Helper()
		return mustOK(t, get(t, r, consentsURL, token), "consents")["cloud_llm"].(map[string]any)
	}
	st := cloud(tokenA)
	if st["given"] != false || st["required_version"] != consent.CloudTextVersion || st["changed_at"] != nil {
		t.Fatalf("по умолчанию не дано: %v", st)
	}
	for _, c := range []struct {
		body, code string
		status     int
	}{
		{`{"given":true,"text_version":"устаревшая"}`, "version_mismatch", 409},
		{`{"given":true}`, "version_mismatch", 409},
		{`{"text_version":"` + consent.CloudTextVersion + `"}`, "invalid_request", 400},
		{`{"given":"да"}`, "invalid_request", 400},
		{`{"given":true,"text_version":"` + consent.CloudTextVersion + `","extra":1}`, "invalid_request", 400},
		{``, "invalid_request", 400},
	} {
		w := call(t, r, http.MethodPut, cloudURL, c.body, tokenA)
		if w.Code != c.status || decode(t, w.Body.String())["error"] != c.code {
			t.Errorf("%.60s: %d %s, ожидался %d %s", c.body, w.Code, w.Body.String(), c.status, c.code)
		}
	}
	if cloud(tokenA)["given"] != false {
		t.Fatal("после отказов согласие появилось")
	}
	w := call(t, r, http.MethodPut, cloudURL, `{"given":true,"text_version":"`+consent.CloudTextVersion+`"}`, tokenA)
	if w.Code != http.StatusOK || decode(t, w.Body.String())["given"] != true {
		t.Fatalf("дача согласия: %d %s", w.Code, w.Body.String())
	}
	if cloud(tokenA)["given"] != true || cloud(tokenA)["changed_at"] == nil || cloud(tokenB)["given"] != false {
		t.Errorf("согласие клиента А видно клиенту Б или не записалось")
	}
	// отзыв без версии, повторный отзыв и повторная дача безопасны
	for i := 0; i < 2; i++ {
		if w := call(t, r, http.MethodPut, cloudURL, `{"given":false}`, tokenA); w.Code != http.StatusOK || decode(t, w.Body.String())["given"] != false {
			t.Fatalf("отзыв: %d %s", w.Code, w.Body.String())
		}
	}
	var n int64
	db.Model(&models.ClientConsent{}).Count(&n)
	if n != 1 {
		t.Errorf("строк согласий %d, ожидалась одна (запись заменяется)", n)
	}
	// согласие на другую версию текста не считается данным
	db.Model(&models.ClientConsent{}).Where("1 = 1").Updates(map[string]any{"given": true, "text_version": "старая-версия"})
	if cloud(tokenA)["given"] != false {
		t.Error("согласие на старую версию текста считается данным")
	}
}
