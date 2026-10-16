package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"log"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

func postAsk(r http.Handler, client uuid.UUID, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodPost, askPath, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	if client != uuid.Nil {
		req.Header.Set("X-Test-Client", client.String())
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func askHandler(db *gorm.DB, model insights.Formulator) *AssistantHandler {
	return &AssistantHandler{Reports: &reports.Service{DB: db}, Narrator: insights.NewNarrator(model), ModelDeadline: 2 * time.Second}
}

func decodeAsk(t *testing.T, w *httptest.ResponseRecorder) AskResponse {
	t.Helper()
	if w.Code != http.StatusOK {
		t.Fatalf("статус %d, ожидался 200; тело: %s", w.Code, w.Body.String())
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("Cache-Control %q, ожидался no-store", cc)
	}
	var resp AskResponse
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatalf("тело %q не разбирается: %v", w.Body.String(), err)
	}
	return resp
}

func TestAskRejectsBadRequests(t *testing.T) {
	db := testutil.NewDB(t)
	client := seedOverdueClient(t, db, "Первый", 640_000, 100)
	model := &fakeModel{out: "x"}
	r := assistantEngine(askHandler(db, model))

	tooBig := `{"report":"balance","period":"` + strings.Repeat("a", 2000) + `"}`
	cases := []struct {
		name, body string
		status     int
		code       string
	}{
		{"пустое тело", ``, 400, "invalid_request"},
		{"не JSON", `report=balance`, 400, "invalid_request"},
		{"массив", `["balance"]`, 400, "invalid_request"},
		{"строка вместо объекта", `"balance"`, 400, "invalid_request"},
		{"неверный тип поля", `{"report":5}`, 400, "invalid_request"},
		{"неизвестное поле", `{"report":"balance","client_id":"` + uuid.NewString() + `"}`, 400, "invalid_request"},
		{"два объекта", `{"report":"balance"}{"report":"receivables"}`, 400, "invalid_request"},
		{"мусор после объекта", `{"report":"balance"} x`, 400, "invalid_request"},
		{"тело больше килобайта", tooBig, 400, "invalid_request"},
		{"неверный отчёт важнее неверного периода", `{"report":"nope","period":"x"}`, 400, "invalid_report"},
		{"отчёта нет", `{}`, 400, "invalid_report"},
		{"пустой отчёт", `{"report":""}`, 400, "invalid_report"},
		{"неизвестный отчёт", `{"report":"cashflow"}`, 400, "invalid_report"},
		{"регистр имеет значение", `{"report":"Balance"}`, 400, "invalid_report"},
		{"пробелы вокруг имени", `{"report":" balance"}`, 400, "invalid_report"},
		{"period у отчёта без периода", `{"report":"balance","period":"this_month"}`, 400, "invalid_period"},
		{"period у дебиторки", `{"report":"receivables","period":"2026-09"}`, 400, "invalid_period"},
		{"период у кредиторки", `{"report":"payables","period":"this_month"}`, 400, "invalid_period"},
		{"прибыль ещё не реализована", `{"report":"profit"}`, 501, "not_implemented"},
		{"период у сроков", `{"report":"deadlines","period":"this_month"}`, 400, "invalid_period"},
	}
	for _, c := range cases {
		w := postAsk(r, client, c.body)
		want := `{"error":"` + c.code + `"}`
		if w.Code != c.status || w.Body.String() != want {
			t.Errorf("%s: статус %d, тело %q; ожидались %d и %s", c.name, w.Code, w.Body.String(), c.status, want)
		}
		if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
			t.Errorf("%s: Cache-Control %q, ожидался no-store", c.name, cc)
		}
	}
	if model.callCount() != 0 {
		t.Errorf("модель вызвана %d раз на отклонённых запросах", model.callCount())
	}
}

func TestAskResponseShape(t *testing.T) {
	db := testutil.NewDB(t)
	client := seedOverdueClient(t, db, "Первый", 640_000, 100)
	r := assistantEngine(askHandler(db, nil))

	w := postAsk(r, client, `{"report":"receivables"}`)
	resp := decodeAsk(t, w)

	var raw map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &raw)
	var keys []string
	for k := range raw {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	if want := []string{"as_of", "findings", "notes", "report", "source", "status"}; !reflect.DeepEqual(keys, want) {
		t.Errorf("поля ответа %v, ожидались %v", keys, want)
	}
	if resp.Status != "ok" || resp.Report != "receivables" || resp.Source != "template" || resp.AsOf == nil || *resp.AsOf != "2026-09-29" {
		t.Errorf("ответ %+v", resp)
	}
	if len(resp.Findings) != 1 || resp.Findings[0].Kind != "receivable_overdue" ||
		norm(resp.Findings[0].Text) != "Дебитор Первый не платит уже 100 дней — просрочено 640 тыс. ₽." {
		t.Errorf("находки %+v", resp.Findings)
	}
	if _, ok := raw["notes"].([]any); !ok {
		t.Errorf("notes = %v, ожидался пустой список, а не null", raw["notes"])
	}

	// period при отчёте без периода пустая строка допустима: поле просто не задано.
	if w := postAsk(r, client, `{"report":"balance","period":""}`); w.Code != http.StatusOK {
		t.Errorf("пустой period: статус %d, тело %s", w.Code, w.Body.String())
	}
}

func TestAskBalanceWithShortHistory(t *testing.T) {
	db := testutil.NewDB(t)
	client := testutil.CreateClient(t, db, "Клиент", "Тест").ID
	asOf := time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC)
	for i, v := range []int64{150, 120, 90} {
		row := &models.BalanceSnapshot{ClientID: client, Date: asOf.AddDate(0, 0, i-2), BalanceKopecks: v * 100_000}
		if err := db.Create(row).Error; err != nil {
			t.Fatal(err)
		}
	}
	r := assistantEngine(askHandler(db, nil))
	resp := decodeAsk(t, postAsk(r, client, `{"report":"balance"}`))
	if resp.Status != "ok" || len(resp.Findings) != 2 || resp.Findings[0].Kind != "balance_change" || resp.Findings[1].Kind != "balance_low" {
		t.Fatalf("ответ %+v", resp)
	}
	if got := norm(resp.Findings[0].Text); got != "Изменение остатка за месяц неизвестно: нет данных на дату месяц назад. Сейчас 90 тыс. ₽." {
		t.Errorf("текст %q", got)
	}
}

func TestAskNoDataClient(t *testing.T) {
	db := testutil.NewDB(t)
	client := testutil.CreateClient(t, db, "Пустой", "Тест").ID
	r := assistantEngine(askHandler(db, &fakeModel{out: "x"}))
	for _, report := range []string{"balance", "receivables"} {
		w := postAsk(r, client, `{"report":"`+report+`"}`)
		resp := decodeAsk(t, w)
		if resp.Status != "no_data" || resp.AsOf != nil || len(resp.Findings) != 1 || resp.Findings[0].Kind != "no_data" ||
			resp.Findings[0].Text != "Данных пока нет: синхронизация ещё не прошла." || resp.Source != "template" {
			t.Errorf("%s: %+v", report, resp)
		}
		if !strings.Contains(w.Body.String(), `"as_of":null`) || !strings.Contains(w.Body.String(), `"notes":[]`) {
			t.Errorf("%s: тело %s", report, w.Body.String())
		}
	}
}

// Два клиента с одним смыслом: модель вызвана один раз, имена и суммы у каждого свои.
func TestAskSameMeaningOneModelCallOwnNumbers(t *testing.T) {
	db := testutil.NewDB(t)
	a := seedOverdueClient(t, db, "Первый", 640_000, 100)
	b := seedOverdueClient(t, db, "Второй", 12_000, 91)
	model := &fakeModel{out: "{counterparty} не платит уже {days}, а это {amount} просрочки."}
	r := assistantEngine(askHandler(db, model))

	respA := decodeAsk(t, postAsk(r, a, `{"report":"receivables"}`))
	respB := decodeAsk(t, postAsk(r, b, `{"report":"receivables"}`))

	if got := norm(respA.Findings[0].Text); got != "Первый не платит уже 100 дней, а это 640 тыс. ₽ просрочки." {
		t.Errorf("клиент A: %q", got)
	}
	if got := norm(respB.Findings[0].Text); got != "Второй не платит уже 91 день, а это 12 тыс. ₽ просрочки." {
		t.Errorf("клиент B: %q", got)
	}
	if model.callCount() != 1 {
		t.Errorf("модель вызвана %d раз, ожидался один", model.callCount())
	}
	if respA.Source != "llm" || respB.Source != "llm" {
		t.Errorf("source: %q и %q", respA.Source, respB.Source)
	}
	for _, leak := range []string{"Первый", "640"} {
		if strings.Contains(respB.Findings[0].Text, leak) {
			t.Errorf("данные клиента A в ответе клиента B: %q", respB.Findings[0].Text)
		}
	}
}

// Клиент берётся только из токена: в теле его нет, а чужой идентификатор отвергается.
func TestAskIgnoresAnyClientInTheBody(t *testing.T) {
	db := testutil.NewDB(t)
	a := seedOverdueClient(t, db, "Первый", 640_000, 100)
	b := seedOverdueClient(t, db, "Второй", 12_000, 91)
	r := assistantEngine(askHandler(db, nil))

	w := postAsk(r, a, `{"report":"receivables","client_id":"`+b.String()+`"}`)
	if w.Code != http.StatusBadRequest || w.Body.String() != `{"error":"invalid_request"}` {
		t.Errorf("чужой client_id в теле: статус %d, тело %s", w.Code, w.Body.String())
	}
}

func TestAskErrorsAreInternalErrors(t *testing.T) {
	quietLog(t)
	r := assistantEngine(&AssistantHandler{Reports: failingReports{}, Narrator: insights.NewNarrator(nil)})

	assertInternalError(t, postAsk(r, uuid.New(), `{"report":"balance"}`))
	assertInternalError(t, postAsk(r, uuid.Nil, `{"report":"balance"}`)) // без клиента: закрываемся 500, тело не разбираем
	assertInternalError(t, postAsk(r, uuid.Nil, `мусор`))
}

func TestAskDefaultModelDeadline(t *testing.T) {
	quietLog(t)
	db := testutil.NewDB(t)
	a := seedOverdueClient(t, db, "Первый", 640_000, 100)
	h := askHandler(db, &fakeModel{block: true})
	h.ModelDeadline = 0
	r := assistantEngine(h)

	started := time.Now()
	resp := decodeAsk(t, postAsk(r, a, `{"report":"receivables"}`))
	if took := time.Since(started); took > defaultModelDeadline+time.Second {
		t.Errorf("ответ занял %v при дедлайне %v", took, defaultModelDeadline)
	}
	if resp.Source != "template" || len(resp.Findings) != 1 {
		t.Errorf("ответ %+v", resp)
	}
}

// Если дедлайн не задан, действует defaultModelDeadline (пять секунд), а не запасной
// секундный из insights: модель, ответившая за полторы секунды, успевает.
func TestAskUnsetModelDeadlineIsTheDefaultOne(t *testing.T) {
	db := testutil.NewDB(t)
	a := seedOverdueClient(t, db, "Первый", 640_000, 100)
	h := askHandler(db, &fakeModel{out: "{counterparty} не платит уже {days}, а это {amount} просрочки.", delay: 1500 * time.Millisecond})
	h.ModelDeadline = 0
	resp := decodeAsk(t, postAsk(assistantEngine(h), a, `{"report":"receivables"}`))
	if resp.Source != "llm" {
		t.Errorf("source %q: модель с задержкой 1,5 с не уложилась в дедлайн по умолчанию", resp.Source)
	}
}

// seedPayableClient — клиент с одной просроченной кредиторкой.
func seedPayableClient(t *testing.T, db *gorm.DB, name string, rubles int64, daysOverdue int) uuid.UUID {
	t.Helper()
	client := testutil.CreateClient(t, db, "Клиент "+name, "Тест")
	asOf := time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC)
	due := asOf.AddDate(0, 0, -daysOverdue)
	rows := []any{
		&models.BalanceSnapshot{ClientID: client.ID, Date: asOf, BalanceKopecks: 100_000_000},
		&models.Payable{ClientID: client.ID, CounterpartyName: name, AmountKopecks: rubles * 100, DueDate: &due},
	}
	for _, row := range rows {
		if err := db.Create(row).Error; err != nil {
			t.Fatalf("запись данных клиента: %v", err)
		}
	}
	return client.ID
}

// Кредиторка: два клиента с одним смыслом получают одну формулировку модели (один
// вызов), каждый со своей суммой и без чужих имён; имя контрагента в ответ не попадает.
// Смысл «срок в ближайшую неделю»: просрочка идёт только по шаблону и модель не вызывает.
func TestAskPayablesSameMeaningOneModelCallOwnAmounts(t *testing.T) {
	db := testutil.NewDB(t)
	a := seedPayableClient(t, db, "Первый", 640_000, -5)
	b := seedPayableClient(t, db, "Второй", 12_000, -3)
	model := &fakeModel{out: "На ближайшую неделю запланированы платежи контрагентам на {amount}."}
	r := assistantEngine(askHandler(db, model))

	respA := decodeAsk(t, postAsk(r, a, `{"report":"payables"}`))
	respB := decodeAsk(t, postAsk(r, b, `{"report":"payables"}`))

	if got := norm(respA.Findings[0].Text); got != "На ближайшую неделю запланированы платежи контрагентам на 640 тыс. ₽." {
		t.Errorf("клиент A: %q", got)
	}
	if got := norm(respB.Findings[0].Text); got != "На ближайшую неделю запланированы платежи контрагентам на 12 тыс. ₽." {
		t.Errorf("клиент B: %q", got)
	}
	if model.callCount() != 1 || respA.Source != "llm" || respB.Source != "llm" {
		t.Errorf("вызовов модели %d, source %q и %q", model.callCount(), respA.Source, respB.Source)
	}
	if respA.Report != "payables" || respA.Findings[0].Kind != "payables_due_soon" || respA.AsOf == nil || *respA.AsOf != "2026-09-29" {
		t.Errorf("ответ %+v", respA)
	}
	for _, leak := range []string{"Первый", "Второй", "640"} {
		if strings.Contains(respB.Findings[0].Text, leak) {
			t.Errorf("данные клиента A в ответе клиента B: %q", respB.Findings[0].Text)
		}
	}
}

// Модель ответила «вам должны»: отказ валидатора, берётся шаблон с правильным направлением.
func TestAskPayablesFlippedModelAnswerFallsBackToTemplate(t *testing.T) {
	quietLog(t)
	db := testutil.NewDB(t)
	a := seedPayableClient(t, db, "Первый", 640_000, -5)
	r := assistantEngine(askHandler(db, &fakeModel{out: "Вам должны {amount}, контрагентам платежи на неделю."}))

	resp := decodeAsk(t, postAsk(r, a, `{"report":"payables"}`))
	if resp.Source != "template" || norm(resp.Findings[0].Text) != "В ближайшую неделю предстоят платежи контрагентам: 640 тыс. ₽." {
		t.Errorf("ответ %+v", resp)
	}
}

// seedDeadlineClient — клиент с одним сроком; название пишет клиент.
func seedDeadlineClient(t *testing.T, db *gorm.DB, title string, daysAhead int, rubles *int64) uuid.UUID {
	t.Helper()
	client := testutil.CreateClient(t, db, "Клиент "+title, "Тест")
	asOf := time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC)
	due := asOf.AddDate(0, 0, daysAhead)
	var amount *int64
	if rubles != nil {
		v := *rubles * 100
		amount = &v
	}
	rows := []any{
		&models.BalanceSnapshot{ClientID: client.ID, Date: asOf, BalanceKopecks: 100_000_000},
		&models.Deadline{ClientID: client.ID, Title: title, DueDate: due, AmountKopecks: amount},
	}
	for _, row := range rows {
		if err := db.Create(row).Error; err != nil {
			t.Fatalf("запись данных клиента: %v", err)
		}
	}
	return client.ID
}

// Названия срока в ответ идут как есть (после очистки), в модель не уходят; два клиента
// с одним смыслом делят одну формулировку модели, но не названия.
func TestAskDeadlinesTitlesStayWithTheClient(t *testing.T) {
	db := testutil.NewDB(t)
	sum := int64(120_000)
	a := seedDeadlineClient(t, db, "Аванс Яблонеград\n1 раз", 0, &sum)
	b := seedDeadlineClient(t, db, "РСВ Грушевка", 0, nil)
	model := &fakeModel{out: "Сегодня истекает срок: {title}."}
	r := assistantEngine(askHandler(db, model))

	respA := decodeAsk(t, postAsk(r, a, `{"report":"deadlines"}`))
	respB := decodeAsk(t, postAsk(r, b, `{"report":"deadlines"}`))

	if got := norm(respA.Findings[0].Text); got != "Сегодня истекает срок: Аванс Яблонеград 1 раз." {
		t.Errorf("клиент A: %q", got)
	}
	if got := norm(respB.Findings[0].Text); got != "Сегодня истекает срок: РСВ Грушевка." {
		t.Errorf("клиент B: %q", got)
	}
	if model.callCount() != 1 || respA.Source != "llm" {
		t.Errorf("вызовов модели %d, source %q", model.callCount(), respA.Source)
	}
	if len(respA.Findings) != 2 || respA.Findings[1].Kind != "deadline_amount" || norm(respA.Findings[1].Text) != "К этой дате нужно заплатить 120 тыс. ₽." {
		t.Errorf("сумма: %+v", respA.Findings)
	}
	if len(respB.Findings) != 2 || respB.Findings[1].Kind != "deadline_amount_unknown" {
		t.Errorf("неизвестная сумма: %+v", respB.Findings)
	}
	for _, resp := range []AskResponse{respA, respB} {
		if len(resp.Notes) == 0 || resp.Notes[len(resp.Notes)-1] != "Прошедшие сроки в этот отчёт не входят." {
			t.Errorf("нет постоянной оговорки: %q", resp.Notes)
		}
	}
	if strings.Contains(respB.Findings[0].Text, "Яблонеград") {
		t.Errorf("название клиента A в ответе клиента B: %q", respB.Findings[0].Text)
	}
}

// Таблица периодов (ТЗ, план expenses): формат period проверяется до обращения к данным;
// верный период у ещё не реализованных отчётов даёт 501, неверный — 400 invalid_period;
// у отчётов без периода любой непустой period — 400 invalid_period. Порядок проверок:
// тело, report, period.
func TestAskPeriodValidationTable(t *testing.T) {
	db := testutil.NewDB(t)
	client := seedOverdueClient(t, db, "Первый", 640_000, 100)
	model := &fakeModel{out: "x"}
	r := assistantEngine(askHandler(db, model))

	const (
		notImplemented = 501
		bad            = 400
	)
	type c struct {
		name, body string
		status     int
		code       string
	}
	var cases []c
	for _, report := range []string{"expenses", "profit"} {
		for _, p := range []string{
			``, `"period":""`, `"period":"this_month"`, `"period":"last_month"`, `"period":"2026-09"`, `"period":"2026-01"`,
			`"period":"2000-01"`, `"period":"2031-01"`, `"period":"9999-12"`,
		} {
			body := `{"report":"` + report + `"`
			if p != `` {
				body += `,` + p
			}
			body += `}`
			switch {
			case report == "profit":
				cases = append(cases, c{report + " " + p, body, notImplemented, "not_implemented"})
			case p == `"period":"2031-01"` || p == `"period":"9999-12"`:
				// формат верен, но месяц позже as_of: отвергает сам отчёт
				cases = append(cases, c{report + " " + p, body, bad, "invalid_period"})
			default:
				cases = append(cases, c{report + " " + p, body, 200, ""})
			}
		}
		for _, p := range []string{
			"2026-9", "2026-13", "2026-00", "26-09", "09-2026", "2026-09-01", "2026/09", "202609",
			" 2026-09", "2026-09 ", "this_month ", " this_month", "THIS_MONTH", "This_Month", "LAST_MONTH",
			"last-month", "this month", "next_month", "garbage", "null", "-", "1999-12", "0000-01", "10000-01", "+2026-09",
		} {
			cases = append(cases, c{report + " период " + p, `{"report":"` + report + `","period":"` + p + `"}`, bad, "invalid_period"})
		}
		cases = append(cases, c{report + " период с переводом строки", `{"report":"` + report + `","period":"2026-09\n"}`, bad, "invalid_period"})
	}
	for _, report := range []string{"balance", "receivables", "payables", "deadlines"} {
		for _, p := range []string{"this_month", "last_month", "2026-09", "2026-13", "garbage", " "} {
			cases = append(cases, c{report + " период " + p, `{"report":"` + report + `","period":"` + p + `"}`, bad, "invalid_period"})
		}
	}
	// Порядок: тело, затем report, затем period.
	cases = append(cases,
		c{"неверный report важнее неверного period", `{"report":"nope","period":"garbage"}`, bad, "invalid_report"},
		c{"пустой report важнее period", `{"report":"","period":"garbage"}`, bad, "invalid_report"},
		c{"неверное тело важнее неверного report", `{"report":5,"period":"garbage"}`, bad, "invalid_request"},
		c{"неизвестное поле важнее period", `{"report":"expenses","period":"garbage","x":1}`, bad, "invalid_request"},
		c{"period не строка", `{"report":"expenses","period":5}`, bad, "invalid_request"},
		c{"period null как отсутствующий", `{"report":"expenses","period":null}`, 200, ""},
		c{"period null у отчёта без периода — отсутствует", `{"report":"balance","period":null}`, 200, ""},
	)
	for _, tc := range cases {
		w := postAsk(r, client, tc.body)
		if w.Code != tc.status {
			t.Errorf("%s: статус %d, тело %s; ожидался %d", tc.name, w.Code, w.Body.String(), tc.status)
			continue
		}
		if tc.code != "" && w.Body.String() != `{"error":"`+tc.code+`"}` {
			t.Errorf("%s: тело %q, ожидалось код %s", tc.name, w.Body.String(), tc.code)
		}
		if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
			t.Errorf("%s: Cache-Control %q", tc.name, cc)
		}
	}
	if model.callCount() != 0 {
		t.Errorf("модель вызвана %d раз на запросах с периодом", model.callCount())
	}
}

// Ошибка вызова Ask (в handler с клиента недостижима) отвечается как внутренняя: 500 с общим
// телом, без подробностей и без значений из запроса; сам текст остаётся в логе serve.
func TestAskBadArgumentsAreInternalErrors(t *testing.T) {
	db := testutil.NewDB(t)
	client := seedOverdueClient(t, db, "Первый", 640_000, 100)
	h := askHandler(db, nil)

	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Set(clientIDContextKey, client)
		c.Next()
	})
	r.POST("/bad-report", func(c *gin.Context) {
		serve(c, "ask", func(ctx context.Context, id uuid.UUID) (AskResponse, error) {
			return h.answer(ctx, id, insights.AskReport("секретный-отчёт"), "")
		})
	})
	r.POST("/bad-period", func(c *gin.Context) {
		serve(c, "ask", func(ctx context.Context, id uuid.UUID) (AskResponse, error) {
			return h.answer(ctx, id, insights.ReportBalance, "секретный-период")
		})
	})

	for path, secret := range map[string]string{"/bad-report": "секретный-отчёт", "/bad-period": "секретный-период"} {
		var logged bytes.Buffer
		log.SetOutput(&logged)
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(http.MethodPost, path, nil))
		log.SetOutput(os.Stderr)

		if w.Code != http.StatusInternalServerError || w.Body.String() != `{"error":"internal_error"}` {
			t.Errorf("%s: статус %d, тело %q; ожидались 500 и общее тело", path, w.Code, w.Body.String())
		}
		if strings.Contains(w.Body.String(), secret) || strings.Contains(w.Body.String(), "аргумент") {
			t.Errorf("%s: в теле утекли подробности: %q", path, w.Body.String())
		}
		if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
			t.Errorf("%s: Cache-Control %q", path, cc)
		}
		if out := logged.String(); !strings.Contains(out, "reports ask:") || !strings.Contains(out, "неверные аргументы Ask") || !strings.Contains(out, secret) {
			t.Errorf("%s: в логе нет текста ошибки: %q", path, out)
		}
	}
}
