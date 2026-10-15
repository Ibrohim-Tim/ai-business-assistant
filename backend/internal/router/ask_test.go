package router_test

import (
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/testutil"
)

const askURL = "/v1/assistant/ask"

func post(r http.Handler, target, token, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodPost, target, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", bearer(token))
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func TestAsk_RequiresToken(t *testing.T) {
	db := testutil.NewDB(t)
	r := newRouter(db)
	for name, token := range map[string]string{"без токена": "", "чужой токен": "not-a-token"} {
		w := post(r, askURL, token, `{"report":"balance"}`)
		if w.Code != http.StatusUnauthorized || w.Body.String() != unauthorizedBody {
			t.Errorf("%s: статус %d, тело %q", name, w.Code, w.Body.String())
		}
	}
}

// Маршрут только POST: GET и остальные методы не доходят до обработчика.
func TestAsk_OnlyPost(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)
	for _, method := range []string{http.MethodGet, http.MethodPut, http.MethodDelete, http.MethodPatch} {
		// gin без HandleMethodNotAllowed отвечает на чужой метод как на несуществующий маршрут.
		if w := do(r, method, askURL, bearer(token)); w.Code != http.StatusNotFound {
			t.Errorf("%s %s: статус %d, ожидался 404", method, askURL, w.Code)
		}
	}
}

// Дебиторка демо-клиента на 29.09.2026 — тот же дебитор, что в карточке «Обзора».
func TestAsk_DemoClient(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)

	w := post(r, askURL, token, `{"report":"receivables"}`)
	if w.Code != http.StatusOK {
		t.Fatalf("статус %d, тело %s", w.Code, w.Body.String())
	}
	body := plainSpaces(w.Body.String())
	for _, want := range []string{
		`"status":"ok"`, `"report":"receivables"`, `"as_of":"2026-09-29"`, `"source":"template"`,
		`"kind":"receivable_overdue"`, `Дебитор ООО «СтройАльянс» не платит уже 62 дня — просрочено 640 тыс. ₽.`,
	} {
		if !strings.Contains(body, want) {
			t.Errorf("в ответе нет %q: %s", want, body)
		}
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("Cache-Control %q", cc)
	}
}

// У каждого маршрута ассистента своя корзина: исчерпанная у /ask не блокирует
// daily-insight, и наоборот; 31-й запрос — 429 с Retry-After около часа; другой
// клиент не затронут; квота считает и отклонённые запросы (400), но не 429.
func TestAsk_RateLimitIsPerRouteAndPerClient(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	other := testutil.CreateClient(t, db, "Другой клиент", "Тест")
	otherToken := testutil.CreateToken(t, db, other.ID, time.Now().Add(time.Hour), false)
	r := newRouter(db)

	for i := 1; i <= 30; i++ {
		body := `{"report":"balance"}`
		if i%2 == 0 {
			body = `{"report":"nope"}` // 400 тоже расходует квоту
		}
		if w := post(r, askURL, token, body); w.Code != http.StatusOK && w.Code != http.StatusBadRequest {
			t.Fatalf("запрос %d из 30: статус %d, тело %s", i, w.Code, w.Body.String())
		}
	}
	w := post(r, askURL, token, `{"report":"balance"}`)
	if w.Code != http.StatusTooManyRequests || w.Body.String() != `{"error":"rate_limited"}` {
		t.Fatalf("31-й запрос: статус %d, тело %q", w.Code, w.Body.String())
	}
	if secs, err := strconv.Atoi(w.Header().Get("Retry-After")); err != nil || secs < 3500 || secs > 3600 {
		t.Errorf("Retry-After = %q, ожидалось близкое к часу", w.Header().Get("Retry-After"))
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("Cache-Control на 429: %q", cc)
	}

	// Другая корзина: daily-insight того же клиента свободен.
	if w := get(t, r, insightURL, token); w.Code != http.StatusOK {
		t.Errorf("daily-insight после исчерпания /ask: статус %d", w.Code)
	}
	if w := post(r, askURL, otherToken, `{"report":"balance"}`); w.Code != http.StatusOK {
		t.Errorf("квота другого клиента исчерпана чужими запросами: статус %d", w.Code)
	}
	if w := get(t, r, reportPath("balance"), token); w.Code != http.StatusOK {
		t.Errorf("отчёт после исчерпания квоты ассистента: статус %d", w.Code)
	}
}

func TestDailyInsight_ExhaustedQuotaDoesNotBlockAsk(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)

	for i := 1; i <= 30; i++ {
		if w := get(t, r, insightURL, token); w.Code != http.StatusOK {
			t.Fatalf("запрос %d: статус %d", i, w.Code)
		}
	}
	if w := get(t, r, insightURL, token); w.Code != http.StatusTooManyRequests {
		t.Fatalf("31-й daily-insight: статус %d", w.Code)
	}
	if w := post(r, askURL, token, `{"report":"balance"}`); w.Code != http.StatusOK {
		t.Errorf("/ask после исчерпания daily-insight: статус %d, тело %s", w.Code, w.Body.String())
	}
}

// Кредиторка демо-клиента на 29.09.2026: по шаблонам, без имён контрагентов в ответе.
func TestAsk_DemoClientPayables(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	w := post(newRouter(db), askURL, token, `{"report":"payables"}`)
	const want = `{"status":"ok","report":"payables","findings":[{"kind":"payables_due_soon","text":"В ближайшую неделю предстоят платежи контрагентам: 380 тыс. ₽."}],"source":"template","notes":[],"as_of":"2026-09-29"}`
	if got := plainSpaces(w.Body.String()); w.Code != http.StatusOK || got != want {
		t.Errorf("статус %d, тело %s", w.Code, got)
	}
}

// Сроки демо-клиента на 29.09.2026: ближайший дальше недели, сумма неизвестна.
func TestAsk_DemoClientDeadlines(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	w := post(newRouter(db), askURL, token, `{"report":"deadlines"}`)
	// Независимая сверка по сид-данным: ближайший срок 2026-10-26 (+27 дней), сумма не указана.
	const want = `{"status":"ok","report":"deadlines","findings":[{"kind":"deadline_far","text":"В ближайшую неделю сроков из вашего списка нет, ближайший — РСВ и 6-НДФЛ за 9 месяцев (25.10 — воскресенье), 26 октября."},{"kind":"deadline_amount_unknown","text":"Сумма платежа пока неизвестна."}],"source":"template","notes":["Прошедшие сроки в этот отчёт не входят."],"as_of":"2026-09-29"}`
	if got := plainSpaces(w.Body.String()); w.Code != http.StatusOK || got != want {
		t.Errorf("статус %d, тело %s", w.Code, got)
	}
}

// Период проверяется под токеном и до данных: верный даёт 501, неверный 400; запрос без
// токена до проверки периода не доходит.
func TestAsk_PeriodValidation(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)

	for _, c := range []struct {
		body   string
		status int
		want   string
	}{
		{`{"report":"expenses","period":"2026-10"}`, 400, `{"error":"invalid_period"}`}, // месяц позже as_of (29.09.2026)
		{`{"report":"expenses","period":"2027-01"}`, 400, `{"error":"invalid_period"}`},
		{`{"report":"profit","period":"last_month"}`, 501, `{"error":"not_implemented"}`},
		{`{"report":"profit"}`, 501, `{"error":"not_implemented"}`},
		{`{"report":"expenses","period":"2026-13"}`, 400, `{"error":"invalid_period"}`},
		{`{"report":"profit","period":"THIS_MONTH"}`, 400, `{"error":"invalid_period"}`},
		{`{"report":"expenses","period":"this_month "}`, 400, `{"error":"invalid_period"}`},
		{`{"report":"balance","period":"this_month"}`, 400, `{"error":"invalid_period"}`},
		{`{"report":"nope","period":"garbage"}`, 400, `{"error":"invalid_report"}`},
	} {
		w := post(r, askURL, token, c.body)
		if w.Code != c.status || w.Body.String() != c.want {
			t.Errorf("%s: статус %d, тело %q; ожидалось %d %s", c.body, w.Code, w.Body.String(), c.status, c.want)
		}
	}
	// Верный период у expenses отвечает находками (демо-клиент, as_of 29.09.2026).
	for _, period := range []string{"this_month", "last_month", "2026-07", "2026-09"} {
		w := post(r, askURL, token, `{"report":"expenses","period":"`+period+`"}`)
		if w.Code != 200 || !strings.Contains(w.Body.String(), `"report":"expenses"`) || !strings.Contains(w.Body.String(), `"status":"ok"`) {
			t.Errorf("expenses/%s: статус %d, тело %s", period, w.Code, w.Body.String())
		}
	}
	if w := post(r, askURL, "", `{"report":"expenses","period":"garbage"}`); w.Code != 401 {
		t.Errorf("без токена: статус %d, ожидался 401 до проверки периода", w.Code)
	}
}
