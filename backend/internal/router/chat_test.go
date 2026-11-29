package router_test

import (
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/subscription"
	"assistant-backend/internal/testutil"
)

const chatURL = "/v1/assistant/chat"

type chatBody struct {
	Status   string  `json:"status"`
	Intent   string  `json:"intent"`
	Period   *string `json:"period"`
	Title    string  `json:"title"`
	Headline *struct {
		Label string `json:"label"`
		Value string `json:"value"`
	} `json:"headline"`
	Notes   []string                                `json:"notes"`
	Items   []struct{ Name, Detail, Amount string } `json:"items"`
	Message string                                  `json:"message"`
	AsOf    *string                                 `json:"as_of"`
	Stale   bool                                    `json:"stale"`
	Source  string                                  `json:"source"`
	Sugg    []struct {
		Label, Intent string
		Period        *string
	} `json:"suggestions"`
}

func chatOK(t *testing.T, r http.Handler, token, body string) chatBody {
	t.Helper()
	w := post(r, chatURL, token, body)
	if w.Code != http.StatusOK {
		t.Fatalf("%s: статус %d, тело %s", body, w.Code, w.Body.String())
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("Cache-Control %q", cc)
	}
	var out chatBody
	if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil {
		t.Fatalf("тело %q: %v", w.Body.String(), err)
	}
	return out
}

func chipBody(intent, period string) string {
	if period == "" {
		return `{"chip":{"intent":"` + intent + `"}}`
	}
	return `{"chip":{"intent":"` + intent + `","period":"` + period + `"}}`
}

func questionBody(q string) string {
	b, _ := json.Marshal(map[string]string{"question": q})
	return string(b)
}

func TestChat_RequiresToken(t *testing.T) {
	db := testutil.NewDB(t)
	r := newRouter(db)
	for name, token := range map[string]string{"без токена": "", "чужой токен": "not-a-token"} {
		w := post(r, chatURL, token, chipBody("balance_now", ""))
		if w.Code != http.StatusUnauthorized || w.Body.String() != unauthorizedBody {
			t.Errorf("%s: статус %d, тело %q", name, w.Code, w.Body.String())
		}
	}
}

func TestChat_OnlyPost(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)
	for _, method := range []string{http.MethodGet, http.MethodPut, http.MethodDelete, http.MethodPatch} {
		if w := do(r, method, chatURL, bearer(token)); w.Code != http.StatusNotFound {
			t.Errorf("%s %s: статус %d, ожидался 404", method, chatURL, w.Code)
		}
	}
}

func TestChat_BadRequests(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)
	for _, c := range []struct{ body, code string }{
		{``, "invalid_request"},
		{`{}`, "invalid_request"},
		{`{"question":"расходы","history":["а"]}`, "invalid_request"},
		{`{"question":"расходы","chip":{"intent":"balance_now"}}`, "invalid_request"},
		{`{"question":""}`, "invalid_question"},
		{`{"question":"` + strings.Repeat("р", 301) + `"}`, "invalid_question"},
		{`{"chip":{"intent":"advice"}}`, "invalid_intent"},
		{`{"chip":{"intent":"balance_now","period":"last_month"}}`, "invalid_period"},
	} {
		w := post(r, chatURL, token, c.body)
		if w.Code != http.StatusBadRequest || strings.TrimSpace(w.Body.String()) != `{"error":"`+c.code+`"}` {
			t.Errorf("%q: статус %d, тело %q; ожидалось 400 %s", c.body, w.Code, w.Body.String(), c.code)
		}
	}
}

// numbers — суммы демо-клиента на 29.09.2026, посчитанные прямо по строкам генератора, без SQL и без пакета reports.
type demoNumbers struct {
	asOf               time.Time
	balance            int64
	recTotal, payTotal int64
	expSep, incomeSep  int64
	expOct2025         int64
	firstDeadline      time.Time
}

func day(t time.Time) time.Time { return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC) }

func independentDemo() demoNumbers {
	ds := demodata.Generate()
	var n demoNumbers
	for _, b := range ds.Balances {
		if day(b.Date).After(n.asOf) {
			n.asOf, n.balance = day(b.Date), b.BalanceKopecks
		}
	}
	for _, r := range ds.Receivables {
		n.recTotal += r.AmountKopecks
	}
	for _, p := range ds.Payables {
		n.payTotal += p.AmountKopecks
	}
	first := time.Date(n.asOf.Year(), n.asOf.Month(), 1, 0, 0, 0, 0, time.UTC)
	for _, e := range ds.Expenses {
		d := day(e.Date)
		if !d.Before(first) && !d.After(n.asOf) {
			n.expSep += e.AmountKopecks
		}
		if d.Year() == 2025 && d.Month() == time.October {
			n.expOct2025 += e.AmountKopecks
		}
	}
	for _, i := range ds.Incomes {
		d := day(i.Date)
		if !d.Before(first) && !d.After(n.asOf) {
			n.incomeSep += i.AmountKopecks
		}
	}
	for _, d := range ds.Deadlines {
		if !day(d.DueDate).Before(n.asOf) && (n.firstDeadline.IsZero() || day(d.DueDate).Before(n.firstDeadline)) {
			n.firstDeadline = day(d.DueDate)
		}
	}
	return n
}

// Ответы чата на демо-клиенте против независимого расчёта; часы теста — 10 ноября 2026, данные на 29 сентября устарели.
func TestChat_DemoAnswersAgainstIndependentCalc(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)
	n := independentDemo()

	a := chatOK(t, r, token, chipBody("balance_now", ""))
	if a.Status != "ok" || a.Intent != "balance_now" || a.Headline == nil || a.Headline.Value != format.Rubles(n.balance) || a.Source != "template" {
		t.Errorf("остаток: %+v, ждали %s", a, format.Rubles(n.balance))
	}
	if a.AsOf == nil || *a.AsOf != "2026-09-29" || !a.Stale {
		t.Errorf("дата данных %v, устарели %v: часы 10 ноября, данные на 29 сентября", a.AsOf, a.Stale)
	}
	if a := chatOK(t, r, token, questionBody("Сколько денег на счетах?")); a.Intent != "balance_now" || a.Headline.Value != format.Rubles(n.balance) {
		t.Errorf("остаток вопросом: %+v", a)
	}
	if a := chatOK(t, r, token, chipBody("receivables_total", "")); a.Headline == nil || a.Headline.Value != format.Rubles(n.recTotal) {
		t.Errorf("дебиторка: %+v, ждали %s", a, format.Rubles(n.recTotal))
	}
	if a := chatOK(t, r, token, questionBody("Что я должен?")); a.Intent != "payables_total" || a.Headline.Value != format.Rubles(n.payTotal) {
		t.Errorf("кредиторка: %+v, ждали %s", a, format.Rubles(n.payTotal))
	}
	a = chatOK(t, r, token, chipBody("expenses_total", "this_month"))
	if a.Headline == nil || a.Headline.Value != format.Rubles(n.expSep) || a.Headline.Label != "Расходы с 1 по 29 сентября" || a.Period == nil || *a.Period != "this_month" {
		t.Errorf("расходы за месяц: %+v, ждали %s", a, format.Rubles(n.expSep))
	}
	profit := n.incomeSep - n.expSep
	a = chatOK(t, r, token, questionBody("Прибыль за месяц"))
	want, label := profit, "Прибыль"
	if profit < 0 {
		want, label = -profit, "Убыток"
	}
	if a.Headline == nil || a.Headline.Value != format.Rubles(want) || !strings.HasPrefix(a.Headline.Label, label) {
		t.Errorf("прибыль: %+v, ждали %s %s", a.Headline, label, format.Rubles(want))
	}
	if n.firstDeadline.IsZero() {
		t.Fatal("в демо-данных нет сроков впереди")
	}
	a = chatOK(t, r, token, chipBody("deadlines_next", ""))
	if a.Headline == nil || !strings.HasPrefix(a.Headline.Value, format.DayMonth(n.firstDeadline)) {
		t.Errorf("ближайший срок: %+v, ждали с %s", a.Headline, format.DayMonth(n.firstDeadline))
	}

	// месяц без года разбирается от as_of (сентябрь 2026), а не от часов (ноябрь 2026): «в октябре» — октябрь 2025
	a = chatOK(t, r, token, questionBody("Расходы в октябре"))
	if a.Period == nil || *a.Period != "2025-10" || a.Status != "ok" || a.Headline == nil || a.Headline.Value != format.Rubles(n.expOct2025) {
		t.Errorf("расходы в октябре: %+v, ждали 2025-10 и %s", a, format.Rubles(n.expOct2025))
	}
	// отказ и «не понял» тоже 200 с фиксированным текстом
	if a := chatOK(t, r, token, questionBody("Что делать с долгами?")); a.Status != "refusal" || a.Intent != "advice" || a.Message == "" {
		t.Errorf("совет: %+v", a)
	}
	if a := chatOK(t, r, token, questionBody("Какая погода?")); a.Status != "unclear" || len(a.Sugg) != 10 {
		t.Errorf("не понял: %+v", a)
	}
}

// Клиент без данных: «данных пока нет», не нули; чужие данные ему не видны, а ему не видны чужие.
func TestChat_EmptyDatabaseAndIsolation(t *testing.T) {
	db := testutil.NewDB(t)
	_, demoToken := seedDemo(t, db)
	paid := subscription.Today(time.Now()).AddDays(30)

	empty := testutil.CreateClient(t, db, "Пустая компания", "Услуги")
	testutil.SetPaidUntil(t, db, empty.ID, &paid)
	emptyToken := testutil.CreateToken(t, db, empty.ID, time.Now().Add(time.Hour), false)

	other := testutil.CreateClient(t, db, "Другая компания", "Торговля")
	testutil.SetPaidUntil(t, db, other.ID, &paid)
	otherToken := testutil.CreateToken(t, db, other.ID, time.Now().Add(time.Hour), false)
	n := independentDemo()
	if err := db.Create(&models.BalanceSnapshot{ClientID: other.ID, Date: n.asOf, BalanceKopecks: 12_300}).Error; err != nil {
		t.Fatal(err)
	}
	due := n.asOf.AddDate(0, 0, -5)
	if err := db.Create(&models.Receivable{ClientID: other.ID, CounterpartyName: "Единственный должник", AmountKopecks: 77_700, DueDate: &due}).Error; err != nil {
		t.Fatal(err)
	}

	r := subRouter(db, newClock(noon).now, nil)
	for _, body := range []string{chipBody("balance_now", ""), chipBody("receivables_total", ""), chipBody("expenses_total", ""), chipBody("deadlines_next", ""), questionBody("Как дела?")} {
		a := chatOK(t, r, emptyToken, body)
		if a.Status != "no_data" || a.Headline != nil || a.AsOf != nil || len(a.Items) != 0 {
			t.Errorf("пустой клиент, %s: %+v", body, a)
		}
	}

	b := chatOK(t, r, otherToken, chipBody("balance_now", ""))
	if b.Headline == nil || b.Headline.Value != format.Rubles(12_300) {
		t.Errorf("остаток другого клиента: %+v", b)
	}
	d := chatOK(t, r, otherToken, chipBody("receivables_total", ""))
	if len(d.Items) != 1 || d.Items[0].Name != "Единственный должник" || d.Headline.Value != format.Rubles(77_700) {
		t.Errorf("дебиторка другого клиента: %+v", d)
	}
	mine := chatOK(t, r, demoToken, chipBody("receivables_total", ""))
	if mine.Headline.Value != format.Rubles(n.recTotal) {
		t.Errorf("дебиторка демо-клиента: %q", mine.Headline.Value)
	}
	for _, it := range mine.Items {
		if it.Name == "Единственный должник" {
			t.Errorf("демо-клиент увидел чужого должника")
		}
	}
	for _, it := range d.Items {
		for _, m := range mine.Items {
			if it.Name == m.Name {
				t.Errorf("другой клиент увидел должника демо-клиента: %s", it.Name)
			}
		}
	}
}

// Лимит чата — 60 запросов в час на клиента, чипы считаются, 400 тоже; 429 с Retry-After около часа; корзина своя: другие
// маршруты ассистента и другой клиент не затронуты.
func TestChat_RateLimit60PerHourPerClient(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	other := testutil.CreateClient(t, db, "Другой клиент", "Тест")
	paid := subscription.Today(time.Now()).AddDays(30)
	testutil.SetPaidUntil(t, db, other.ID, &paid)
	otherToken := testutil.CreateToken(t, db, other.ID, time.Now().Add(time.Hour), false)
	r := newRouter(db)

	for i := 1; i <= 60; i++ {
		var body string
		switch i % 3 {
		case 0:
			body = chipBody("balance_now", "")
		case 1:
			body = questionBody("Сколько на счетах?")
		default:
			body = `{"question":""}` // 400 тоже расходует квоту
		}
		if w := post(r, chatURL, token, body); w.Code != http.StatusOK && w.Code != http.StatusBadRequest {
			t.Fatalf("запрос %d из 60: статус %d, тело %s", i, w.Code, w.Body.String())
		}
	}
	w := post(r, chatURL, token, chipBody("balance_now", ""))
	if w.Code != http.StatusTooManyRequests || w.Body.String() != `{"error":"rate_limited"}` {
		t.Fatalf("61-й запрос: статус %d, тело %q", w.Code, w.Body.String())
	}
	if secs, err := strconv.Atoi(w.Header().Get("Retry-After")); err != nil || secs < 3500 || secs > 3600 {
		t.Errorf("Retry-After = %q, ожидалось близкое к часу", w.Header().Get("Retry-After"))
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("Cache-Control на 429: %q", cc)
	}
	// отказ 429 не расходует квоту и не мешает остальному
	if w := post(r, askURL, token, `{"report":"balance"}`); w.Code != http.StatusOK {
		t.Errorf("/ask после исчерпания чата: статус %d", w.Code)
	}
	if w := get(t, r, insightURL, token); w.Code != http.StatusOK {
		t.Errorf("daily-insight после исчерпания чата: статус %d", w.Code)
	}
	if w := get(t, r, reportPath("balance"), token); w.Code != http.StatusOK {
		t.Errorf("отчёт после исчерпания чата: статус %d", w.Code)
	}
	if w := post(r, chatURL, otherToken, chipBody("balance_now", "")); w.Code != http.StatusOK {
		t.Errorf("квота другого клиента исчерпана чужими запросами: статус %d", w.Code)
	}
}

// Исчерпанная квота /ask и daily-insight (30 в час) чат не блокирует: у него своя корзина на 60.
func TestChat_ExhaustedAskQuotaDoesNotBlockChat(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)
	for i := 1; i <= 30; i++ {
		if w := post(r, askURL, token, `{"report":"balance"}`); w.Code != http.StatusOK {
			t.Fatalf("запрос %d: статус %d", i, w.Code)
		}
	}
	if w := post(r, askURL, token, `{"report":"balance"}`); w.Code != http.StatusTooManyRequests {
		t.Fatalf("31-й /ask: статус %d", w.Code)
	}
	for i := 1; i <= 31; i++ {
		if w := post(r, chatURL, token, chipBody("balance_now", "")); w.Code != http.StatusOK {
			t.Fatalf("чат после исчерпания /ask, запрос %d: статус %d", i, w.Code)
		}
	}
}

// Закрытые подпиской запросы чата квоту не тратят: после 70 отказов 403 и оплаты доступны все 60.
func TestChat_BlockedRequestsDoNotSpendTheQuota(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)
	testutil.SetPaidUntil(t, db, client.ID, date("2026-11-09"))
	for i := 0; i < 70; i++ {
		w := post(r, chatURL, token, chipBody("balance_now", ""))
		if w.Code != http.StatusForbidden || strings.TrimSpace(w.Body.String()) != inactiveBody {
			t.Fatalf("запрос %d: статус %d, тело %s; ожидался 403", i+1, w.Code, w.Body.String())
		}
	}
	testutil.SetPaidUntil(t, db, client.ID, date("2026-12-31"))
	for i := 0; i < 60; i++ {
		if w := post(r, chatURL, token, chipBody("balance_now", "")); w.Code != http.StatusOK {
			t.Fatalf("после оплаты запрос %d: статус %d (квота должна быть цела)", i+1, w.Code)
		}
	}
	if w := post(r, chatURL, token, chipBody("balance_now", "")); w.Code != http.StatusTooManyRequests {
		t.Errorf("61-й запрос: статус %d, ожидался 429", w.Code)
	}
}

// В журнале есть способ, интент, статус и причина, но нет текста вопроса.
func TestChat_LogsNoQuestionText(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	db, logs := captureLogs(t, db)
	r := newRouter(db)
	marker := "Метка-вопроса-9191"
	for _, q := range []string{marker + " сколько на счетах", marker + " брать ли кредит", marker + " абракадабра"} {
		if w := post(r, chatURL, token, questionBody(q)); w.Code != http.StatusOK {
			t.Fatalf("статус %d", w.Code)
		}
	}
	post(r, chatURL, token, `{"question":"`+marker+`","history":["`+marker+`"]}`)
	assertNoSecrets(t, logs.String(), map[string]string{"текст вопроса": marker, "слово вопроса": "абракадабра"})
	for _, want := range []string{"chat: via=question intent=balance_now status=ok", "chat: via=question intent=loans status=refusal", "chat: via=question intent=unclear status=unclear reason=no_match"} {
		if !strings.Contains(logs.String(), want) {
			t.Errorf("в журнале нет %q:\n%s", want, logs.String())
		}
	}
}
