package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"log"
	"net/http"
	"net/http/httptest"
	"reflect"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/chat"
	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

// Тесты обработчика чата без базы: подставные отчёты (вымышленные данные), клиент берётся из заголовка X-Test-Client вместо
// RequireAuth. Лимит, подписка и токен проверяются в тестах роутера (router/chat_test.go).

const chatPath = "/v1/assistant/chat"

var _ insights.Reports = (*chatFake)(nil)

// chatFake — отчёты по клиентам: у каждого клиента свои остаток и as_of; остальные отчёты у всех одинаковые и небольшие.
type chatFake struct {
	mu       sync.Mutex
	byClient map[uuid.UUID]reports.BalanceReport
	calls    []string
	err      error
}

func (f *chatFake) rec(name string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = append(f.calls, name)
	return f.err
}

func (f *chatFake) reset() {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = nil
}

func (f *chatFake) called() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string(nil), f.calls...)
}

func (f *chatFake) Balance(_ context.Context, id uuid.UUID) (reports.BalanceReport, error) {
	return f.byClient[id], f.rec("balance")
}

func (f *chatFake) Receivables(_ context.Context, id uuid.UUID) (reports.ReceivablesReport, error) {
	return reports.ReceivablesReport{Items: []reports.ReceivableItem{}}, f.rec("receivables")
}

func (f *chatFake) Payables(_ context.Context, id uuid.UUID) (reports.PayablesReport, error) {
	return reports.PayablesReport{Items: []reports.PayableItem{}}, f.rec("payables")
}

func (f *chatFake) Deadlines(_ context.Context, id uuid.UUID) (reports.DeadlinesReport, error) {
	return reports.DeadlinesReport{Items: []reports.DeadlineItem{}}, f.rec("deadlines")
}

func (f *chatFake) Expenses(_ context.Context, id uuid.UUID, period string) (reports.ExpensesReport, error) {
	return reports.ExpensesReport{Categories: []reports.ExpenseCategory{}}, f.rec("expenses:" + period)
}

func (f *chatFake) Profit(_ context.Context, id uuid.UUID, period string) (reports.ProfitReport, error) {
	return reports.ProfitReport{Months: []reports.ProfitMonth{}}, f.rec("profit:" + period)
}

var (
	chatClientA = uuid.MustParse("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")
	chatClientB = uuid.MustParse("bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")
	chatClientN = uuid.MustParse("cccccccc-cccc-cccc-cccc-cccccccccccc") // без данных
)

func chatDate(y int, m time.Month, d int) *reports.Date {
	v := reports.Date(time.Date(y, m, d, 0, 0, 0, 0, time.UTC))
	return &v
}

func newChatFake() *chatFake {
	return &chatFake{byClient: map[uuid.UUID]reports.BalanceReport{
		chatClientA: {AsOf: chatDate(2026, time.September, 29), BalanceKopecks: 41_230_000},
		chatClientB: {AsOf: chatDate(2026, time.September, 29), BalanceKopecks: 99_900},
	}}
}

func chatEngine(h *ChatHandler) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		if raw := c.GetHeader("X-Test-Client"); raw != "" {
			c.Set(clientIDContextKey, uuid.MustParse(raw))
		}
		c.Next()
	})
	r.POST(chatPath, h.Chat)
	return r
}

func postChat(r http.Handler, client uuid.UUID, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodPost, chatPath, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	if client != uuid.Nil {
		req.Header.Set("X-Test-Client", client.String())
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func clockAt(t time.Time) func() time.Time { return func() time.Time { return t } }

// 3 октября 2026, полдень по Москве: данные на 29 сентября старше трёх суток.
var chatNoon = time.Date(2026, 10, 3, 9, 0, 0, 0, time.UTC)

func decodeChat(t *testing.T, w *httptest.ResponseRecorder) ChatResponse {
	t.Helper()
	if w.Code != http.StatusOK {
		t.Fatalf("статус %d, ожидался 200; тело: %s", w.Code, w.Body.String())
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("Cache-Control %q, ожидался no-store", cc)
	}
	var resp ChatResponse
	dec := json.NewDecoder(bytes.NewReader(w.Body.Bytes()))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&resp); err != nil {
		t.Fatalf("тело %q не разбирается: %v", w.Body.String(), err)
	}
	return resp
}

func nbsp(s string) string { return strings.ReplaceAll(s, " ", "\u00a0") }

func TestChatRejectsBadRequests(t *testing.T) {
	fake := newChatFake()
	r := chatEngine(&ChatHandler{Reports: fake, Now: clockAt(chatNoon)})
	long := strings.Repeat("р", chat.MaxQuestionRunes+1)
	cases := []struct {
		name, body string
		code       string
	}{
		{"пустое тело", ``, "invalid_request"},
		{"не JSON", `question=привет`, "invalid_request"},
		{"массив", `["привет"]`, "invalid_request"},
		{"строка вместо объекта", `"привет"`, "invalid_request"},
		{"пустой объект", `{}`, "invalid_request"},
		{"оба поля null", `{"question":null,"chip":null}`, "invalid_request"},
		{"вопрос и чип вместе", `{"question":"расходы","chip":{"intent":"balance_now"}}`, "invalid_request"},
		{"неверный тип вопроса", `{"question":5}`, "invalid_request"},
		{"неверный тип чипа", `{"chip":"balance_now"}`, "invalid_request"},
		{"история в версии 1 не принимается", `{"question":"расходы","history":["а за прошлый месяц?"]}`, "invalid_request"},
		{"неизвестное поле", `{"question":"расходы","client_id":"` + uuid.NewString() + `"}`, "invalid_request"},
		{"неизвестное поле чипа", `{"chip":{"intent":"balance_now","extra":1}}`, "invalid_request"},
		{"два объекта", `{"question":"расходы"}{"question":"прибыль"}`, "invalid_request"},
		{"мусор после объекта", `{"question":"расходы"} x`, "invalid_request"},
		{"тело больше четырёх килобайт", `{"question":"` + strings.Repeat("а", 5000) + `"}`, "invalid_request"},
		{"пустой вопрос", `{"question":""}`, "invalid_question"},
		{"вопрос из пробелов", `{"question":"   \n\t "}`, "invalid_question"},
		{"вопрос длиннее 300 знаков", `{"question":"` + long + `"}`, "invalid_question"},
		{"чип без интента", `{"chip":{}}`, "invalid_intent"},
		{"неизвестный интент", `{"chip":{"intent":"nope"}}`, "invalid_intent"},
		{"служебный интент не чип", `{"chip":{"intent":"advice"}}`, "invalid_intent"},
		{"unclear не чип", `{"chip":{"intent":"unclear"}}`, "invalid_intent"},
		{"регистр интента важен", `{"chip":{"intent":"Balance_Now"}}`, "invalid_intent"},
		{"период у интента без периода", `{"chip":{"intent":"balance_now","period":"this_month"}}`, "invalid_period"},
		{"неверный период", `{"chip":{"intent":"expenses_total","period":"next_month"}}`, "invalid_period"},
		{"месяц 13", `{"chip":{"intent":"expenses_total","period":"2026-13"}}`, "invalid_period"},
	}
	for _, c := range cases {
		fake.reset()
		w := postChat(r, chatClientA, c.body)
		want := `{"error":"` + c.code + `"}`
		if w.Code != http.StatusBadRequest || strings.TrimSpace(w.Body.String()) != want {
			t.Errorf("%s: статус %d, тело %q; ожидалось 400 %s", c.name, w.Code, w.Body.String(), want)
		}
		if got := w.Header().Get("Cache-Control"); got != "no-store" {
			t.Errorf("%s: Cache-Control %q", c.name, got)
		}
		if len(fake.called()) != 0 {
			t.Errorf("%s: плохой запрос дошёл до отчётов: %v", c.name, fake.called())
		}
	}
	// ровно 300 знаков ещё вопрос
	if w := postChat(r, chatClientA, `{"question":"`+strings.Repeat("р", chat.MaxQuestionRunes)+`"}`); w.Code != http.StatusOK {
		t.Errorf("вопрос из ровно 300 знаков: статус %d, тело %s", w.Code, w.Body.String())
	}
}

func TestChatNeedsClientInContext(t *testing.T) {
	r := chatEngine(&ChatHandler{Reports: newChatFake()})
	if w := postChat(r, uuid.Nil, `{"question":"сколько на счетах"}`); w.Code != http.StatusInternalServerError || strings.TrimSpace(w.Body.String()) != `{"error":"internal_error"}` {
		t.Errorf("без клиента в контексте: статус %d, тело %s", w.Code, w.Body.String())
	}
}

func TestChatAnswersQuestionAndChipTheSame(t *testing.T) {
	r := chatEngine(&ChatHandler{Reports: newChatFake(), Now: clockAt(time.Date(2026, 9, 30, 9, 0, 0, 0, time.UTC))})
	byQuestion := decodeChat(t, postChat(r, chatClientA, `{"question":"Сколько на счетах?"}`))
	byChip := decodeChat(t, postChat(r, chatClientA, `{"chip":{"intent":"balance_now"}}`))
	if !reflect.DeepEqual(byQuestion, byChip) {
		t.Errorf("вопрос и чип дали разное:\n%+v\n%+v", byQuestion, byChip)
	}
	a := byQuestion
	if a.Status != "ok" || a.Intent != "balance_now" || a.Period != nil || a.Source != "template" {
		t.Errorf("%+v", a)
	}
	if a.Title != "Показываю: остаток на счетах" || a.Headline == nil || a.Headline.Label != "Остаток на счетах" || a.Headline.Value != nbsp("412 300 ₽") {
		t.Errorf("заголовок и цифра: %q %+v", a.Title, a.Headline)
	}
	if a.AsOf == nil || *a.AsOf != "2026-09-29" || a.DataLine != "Данные на "+nbsp("29 сентября 2026 года") || a.Stale {
		t.Errorf("дата данных: %v %q %v", a.AsOf, a.DataLine, a.Stale)
	}
	if len(a.Suggestions) < 3 {
		t.Errorf("чипов-продолжений %d", len(a.Suggestions))
	}
	for _, s := range a.Suggestions {
		if s.Intent == "balance_now" || s.Label == "" || s.Period != nil {
			t.Errorf("продолжение %+v", s)
		}
	}
}

// Чип с периодом и без: пустой период у интента с периодом — этот месяц; период приходит в ответ.
func TestChatChipPeriod(t *testing.T) {
	fake := newChatFake()
	r := chatEngine(&ChatHandler{Reports: fake, Now: clockAt(chatNoon)})
	for _, c := range []struct{ body, want, call string }{
		{`{"chip":{"intent":"expenses_total"}}`, "this_month", "expenses:this_month"},
		{`{"chip":{"intent":"expenses_total","period":"last_month"}}`, "last_month", "expenses:last_month"},
		{`{"chip":{"intent":"profit_total","period":"2026-03"}}`, "2026-03", "profit:2026-03"},
	} {
		fake.reset()
		a := decodeChat(t, postChat(r, chatClientA, c.body))
		if a.Period == nil || *a.Period != c.want {
			t.Errorf("%s: период %v, ждали %s", c.body, a.Period, c.want)
		}
		if got := fake.called(); !contains(got, c.call) {
			t.Errorf("%s: запрошено %v, ждали %s", c.body, got, c.call)
		}
	}
}

func contains(ss []string, s string) bool {
	for _, x := range ss {
		if x == s {
			return true
		}
	}
	return false
}

// Опорная дата для месяца без года — as_of клиента (последний снимок остатка), как у /ask и карточек: отчёты считают «этот
// месяц» от as_of, а не от часов. Часы здесь 3 октября 2026, as_of 29 сентября 2026: «в октябре» — это прошлогодний октябрь.
func TestChatMonthWithoutYearUsesAsOf(t *testing.T) {
	fake := newChatFake()
	r := chatEngine(&ChatHandler{Reports: fake, Now: clockAt(chatNoon)})
	a := decodeChat(t, postChat(r, chatClientA, `{"question":"Расходы в октябре"}`))
	if a.Period == nil || *a.Period != "2025-10" {
		t.Errorf("период %v, ждали 2025-10 (по as_of; по часам было бы 2026-10, позже данных)", a.Period)
	}
	fake.reset()
	a = decodeChat(t, postChat(r, chatClientA, `{"question":"Расходы в сентябре"}`))
	if a.Period == nil || *a.Period != "this_month" || !contains(fake.called(), "expenses:this_month") {
		t.Errorf("месяц as_of: период %v, вызовы %v", a.Period, fake.called())
	}
	a = decodeChat(t, postChat(r, chatClientA, `{"question":"Расходы в августе"}`))
	if a.Period == nil || *a.Period != "last_month" {
		t.Errorf("месяц до as_of: период %v", a.Period)
	}
}

// Признак устаревших данных считается от реальных часов по московской дате: ровно три суток свежие, четвёртые уже нет.
func TestChatStaleFromRealClock(t *testing.T) {
	cases := []struct {
		name  string
		now   time.Time
		stale bool
	}{
		{"в день данных", time.Date(2026, 9, 29, 9, 0, 0, 0, time.UTC), false},
		{"ровно три дня", time.Date(2026, 10, 2, 9, 0, 0, 0, time.UTC), false},
		{"три дня и 23:59 по Москве", time.Date(2026, 10, 2, 20, 59, 0, 0, time.UTC), false},
		{"полночь по Москве, четвёртый день", time.Date(2026, 10, 2, 21, 0, 0, 0, time.UTC), true},
		{"неделя", time.Date(2026, 10, 6, 9, 0, 0, 0, time.UTC), true},
	}
	for _, c := range cases {
		r := chatEngine(&ChatHandler{Reports: newChatFake(), Now: clockAt(c.now)})
		for _, body := range []string{`{"question":"Сколько на счетах?"}`, `{"chip":{"intent":"balance_now"}}`} {
			if a := decodeChat(t, postChat(r, chatClientA, body)); a.Stale != c.stale {
				t.Errorf("%s (%s): stale=%v, ждали %v", c.name, body, a.Stale, c.stale)
			}
		}
	}
}

func TestChatEmptyDatabase(t *testing.T) {
	r := chatEngine(&ChatHandler{Reports: newChatFake(), Now: clockAt(chatNoon)})
	for _, body := range []string{`{"question":"Сколько на счетах?"}`, `{"chip":{"intent":"balance_now"}}`, `{"chip":{"intent":"expenses_total"}}`, `{"question":"Как дела?"}`} {
		a := decodeChat(t, postChat(r, chatClientN, body))
		if a.Status != "no_data" || a.Headline != nil || a.AsOf != nil || a.DataLine != "" || a.Stale || len(a.Items) != 0 {
			t.Errorf("%s: %+v", body, a)
		}
		if a.Message != "Данных пока нет: синхронизация с учётом ещё не прошла." {
			t.Errorf("%s: текст %q", body, a.Message)
		}
	}
}

func TestChatRefusalsAndUnclear(t *testing.T) {
	fake := newChatFake()
	r := chatEngine(&ChatHandler{Reports: fake, Now: clockAt(chatNoon)})
	for q, want := range map[string]struct{ status, message string }{
		"Что делать с долгами?":                   {"refusal", chat.AdviceText},
		"Брать ли кредит?":                        {"refusal", chat.LoansText},
		"А если клиент не заплатит?":              {"refusal", chat.NotYetText},
		"Какая будет прибыль в следующем месяце?": {"refusal", chat.NotYetText},
		"Какая погода?":                           {"unclear", chat.UnclearText},
		"Долги":                                   {"unclear", chat.UnclearText},
	} {
		fake.reset()
		body, _ := json.Marshal(map[string]string{"question": q})
		a := decodeChat(t, postChat(r, chatClientA, string(body)))
		if a.Status != want.status || a.Message != want.message || a.Headline != nil || len(a.Items) != 0 || a.Title != "" {
			t.Errorf("«%s»: %+v", q, a)
		}
		if len(a.Suggestions) < 2 {
			t.Errorf("«%s»: нет вариантов чипов", q)
		}
		// для отказа и «не понял» читается только остаток (опорная дата роутера), отчёты ответа не собираются
		if got := fake.called(); len(got) != 1 || got[0] != "balance" {
			t.Errorf("«%s»: обращения к отчётам %v", q, got)
		}
	}
}

func TestChatJSONShapeIsClosedAndListsAreNotNull(t *testing.T) {
	r := chatEngine(&ChatHandler{Reports: newChatFake(), Now: clockAt(chatNoon)})
	for _, body := range []string{`{"question":"Сколько на счетах?"}`, `{"question":"Привет"}`, `{"chip":{"intent":"deadlines_next"}}`} {
		w := postChat(r, chatClientA, body)
		var raw map[string]json.RawMessage
		if err := json.Unmarshal(w.Body.Bytes(), &raw); err != nil {
			t.Fatal(err)
		}
		var keys []string
		for k := range raw {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		want := []string{"as_of", "data_line", "headline", "intent", "items", "message", "notes", "period", "source", "stale", "status", "suggestions", "title"}
		if !reflect.DeepEqual(keys, want) {
			t.Errorf("%s: ключи %v, ждали %v", body, keys, want)
		}
		for _, k := range []string{"notes", "items", "suggestions"} {
			if strings.TrimSpace(string(raw[k])) == "null" {
				t.Errorf("%s: %s = null вместо []", body, k)
			}
		}
	}
}

// Клиент берётся только из контекста: ответ собирается из отчётов именно этого клиента.
func TestChatClientsAreIsolated(t *testing.T) {
	r := chatEngine(&ChatHandler{Reports: newChatFake(), Now: clockAt(chatNoon)})
	a := decodeChat(t, postChat(r, chatClientA, `{"chip":{"intent":"balance_now"}}`))
	b := decodeChat(t, postChat(r, chatClientB, `{"chip":{"intent":"balance_now"}}`))
	if a.Headline.Value != nbsp("412 300 ₽") || b.Headline.Value != nbsp("999 ₽") {
		t.Errorf("остатки: %q и %q", a.Headline.Value, b.Headline.Value)
	}
	// клиентский идентификатор в теле не принимается (неизвестное поле), и подмена невозможна
	if w := postChat(r, chatClientB, `{"chip":{"intent":"balance_now"},"client_id":"`+chatClientA.String()+`"}`); w.Code != http.StatusBadRequest {
		t.Errorf("client_id в теле: статус %d", w.Code)
	}
}

func TestChatReportErrorIsInternalAndLeaksNothing(t *testing.T) {
	fake := newChatFake()
	fake.err = context.DeadlineExceeded
	var logs bytes.Buffer
	old, flags := log.Writer(), log.Flags()
	log.SetOutput(&logs)
	t.Cleanup(func() { log.SetOutput(old); log.SetFlags(flags) })
	r := chatEngine(&ChatHandler{Reports: fake, Now: clockAt(chatNoon)})
	for _, body := range []string{`{"question":"Секретный-вопрос-777 сколько на счетах"}`, `{"chip":{"intent":"balance_now"}}`} {
		w := postChat(r, chatClientA, body)
		if w.Code != http.StatusInternalServerError || strings.TrimSpace(w.Body.String()) != `{"error":"internal_error"}` {
			t.Errorf("%s: статус %d, тело %s", body, w.Code, w.Body.String())
		}
	}
	if strings.Contains(logs.String(), "Секретный-вопрос-777") {
		t.Errorf("текст вопроса в журнале:\n%s", logs.String())
	}
}

// Журнал: способ, интент, статус и причина; текста вопроса нет ни при успехе, ни при «не понял», ни при отказе, ни при ошибке запроса.
func TestChatLogsNoQuestionText(t *testing.T) {
	var logs bytes.Buffer
	old, flags := log.Writer(), log.Flags()
	log.SetOutput(&logs)
	t.Cleanup(func() { log.SetOutput(old); log.SetFlags(flags) })
	r := chatEngine(&ChatHandler{Reports: newChatFake(), Now: clockAt(chatNoon)})

	marker := "Метка-вопроса-4242"
	for _, q := range []string{
		marker + " сколько на счетах", marker + " брать ли кредит", marker + " что делать", marker + " абракадабра", marker + " расходы за год",
	} {
		body, _ := json.Marshal(map[string]string{"question": q})
		if w := postChat(r, chatClientA, string(body)); w.Code != http.StatusOK {
			t.Fatalf("«%s»: статус %d", q, w.Code)
		}
	}
	postChat(r, chatClientA, `{"question":"`+marker+`","history":["`+marker+`"]}`) // 400
	postChat(r, chatClientA, `{"question":"`+strings.Repeat("р", 400)+marker+`"}`) // 400
	postChat(r, chatClientA, `{"chip":{"intent":"balance_now"}}`)

	out := logs.String()
	if strings.Contains(out, marker) || strings.Contains(out, "абракадабра") {
		t.Errorf("текст вопроса в журнале:\n%s", out)
	}
	for _, want := range []string{
		"chat: via=question intent=balance_now status=ok reason=",
		"chat: via=question intent=loans status=refusal reason=",
		"chat: via=question intent=advice status=refusal reason=",
		"chat: via=question intent=unclear status=unclear reason=no_match",
		"chat: via=question intent=unclear status=unclear reason=period_unsupported",
		"chat: via=chip intent=balance_now status=ok reason=",
	} {
		if !strings.Contains(out, want) {
			t.Errorf("в журнале нет %q:\n%s", want, out)
		}
	}
}

// Чип-продолжение с периодом отдаёт его, чип без периода даёт null: клиент присылает чип обратно как есть.
func TestChatSuggestionPeriods(t *testing.T) {
	r := chatEngine(&ChatHandler{Reports: newChatFake(), Now: clockAt(chatNoon)})
	a := decodeChat(t, postChat(r, chatClientA, `{"chip":{"intent":"expenses_total"}}`))
	found := false
	for _, s := range a.Suggestions {
		switch s.Intent {
		case "expenses_top":
			found = true
			if s.Period == nil || *s.Period != "this_month" {
				t.Errorf("чип %s: период %v, ждали this_month", s.Intent, s.Period)
			}
		default:
			if s.Period != nil && s.Intent != "profit_total" {
				t.Errorf("чип %s: период %v, ждали null", s.Intent, s.Period)
			}
		}
	}
	if !found {
		t.Errorf("среди продолжений расходов нет «Куда уходят деньги?»: %+v", a.Suggestions)
	}
}

type stubAnswerer struct {
	ans chat.Answer
	err error
}

func (s stubAnswerer) Answer(context.Context, uuid.UUID, chat.Result, time.Time) (chat.Answer, error) {
	return s.ans, s.err
}

// Ответ не прошёл проверку чисел: клиент получает безопасный ответ (200, status failed) с вариантами вопросов, в журнале статус;
// любая другая ошибка сборки — 500 без подробностей.
func TestChatUnverifiedAnswerIsSafeNotAnError(t *testing.T) {
	var logs bytes.Buffer
	old, flags := log.Writer(), log.Flags()
	log.SetOutput(&logs)
	t.Cleanup(func() { log.SetOutput(old); log.SetFlags(flags) })
	safe := chat.Answer{Status: chat.AnswerFailed, Intent: chat.BalanceNow, Message: "Не получилось собрать ответ. Выберите вопрос из списка.", Suggestions: chat.Chips()}
	r := chatEngine(&ChatHandler{Reports: newChatFake(), Now: clockAt(chatNoon), Answerer: stubAnswerer{ans: safe, err: chat.ErrUnverified}})
	a := decodeChat(t, postChat(r, chatClientA, `{"chip":{"intent":"balance_now"}}`))
	if a.Status != "failed" || a.Headline != nil || a.Message != safe.Message || len(a.Suggestions) != 10 {
		t.Errorf("безопасный ответ: %+v", a)
	}
	if !strings.Contains(logs.String(), "chat: via=chip intent=balance_now status=failed") {
		t.Errorf("в журнале нет статуса failed:\n%s", logs.String())
	}

	r = chatEngine(&ChatHandler{Reports: newChatFake(), Now: clockAt(chatNoon), Answerer: stubAnswerer{err: context.DeadlineExceeded}})
	if w := postChat(r, chatClientA, `{"chip":{"intent":"balance_now"}}`); w.Code != http.StatusInternalServerError || strings.TrimSpace(w.Body.String()) != `{"error":"internal_error"}` {
		t.Errorf("сбой сборки: статус %d, тело %s", w.Code, w.Body.String())
	}
}
