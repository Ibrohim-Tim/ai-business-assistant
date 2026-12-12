package handlers

import (
	"bytes"
	"context"
	"errors"
	"log"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/chat"
	"assistant-backend/internal/chatllm"
	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// Свободные вопросы с моделью в обработчике: подставная модель и подставные отчёты (вымышленные данные), без базы.

// chatBackend — подставные отчёты чата плюс пустые ряды графиков: удовлетворяет chatllm.Backend.
type chatBackend struct{ *chatFake }

func (chatBackend) ChartBalanceSeries(context.Context, uuid.UUID, string, int) (reports.BalanceChart, error) {
	return reports.BalanceChart{}, nil
}
func (chatBackend) ChartCashflowSeries(context.Context, uuid.UUID, string, int) (reports.CashflowChart, error) {
	return reports.CashflowChart{}, nil
}
func (chatBackend) ChartExpensesByCategorySeries(context.Context, uuid.UUID, string, int) (reports.ExpensesChart, error) {
	return reports.ExpensesChart{}, nil
}
func (chatBackend) ChartReceivablesAgingSeries(context.Context, uuid.UUID) (reports.AgingChart, error) {
	return reports.AgingChart{}, nil
}
func (chatBackend) ChartPayments30dSeries(context.Context, uuid.UUID) (reports.PaymentsChart, error) {
	return reports.PaymentsChart{}, nil
}
func (chatBackend) Withdrawals(context.Context, uuid.UUID, string) (reports.WithdrawalsReport, error) {
	return reports.WithdrawalsReport{}, nil
}
func (chatBackend) ChartReceivablesDebtorsSeries(context.Context, uuid.UUID, string) (reports.DebtorsChart, error) {
	return reports.DebtorsChart{}, nil
}

type scriptModel struct {
	mu    sync.Mutex
	calls []chatllm.Request
	fn    func(n int, r chatllm.Request) (chatllm.Reply, error)
}

func (m *scriptModel) Chat(_ context.Context, r chatllm.Request) (chatllm.Reply, error) {
	m.mu.Lock()
	n := len(m.calls)
	m.calls = append(m.calls, r)
	m.mu.Unlock()
	return m.fn(n, r)
}

func (m *scriptModel) count() int { m.mu.Lock(); defer m.mu.Unlock(); return len(m.calls) }

func replies(texts ...string) *scriptModel {
	return &scriptModel{fn: func(n int, _ chatllm.Request) (chatllm.Reply, error) {
		if n < len(texts) {
			return chatllm.Reply{Text: texts[n], Tokens: 50}, nil
		}
		return chatllm.Reply{}, errors.New("сценарий закончился")
	}}
}

const (
	freeQuestion = "Объясни мне цифры компании простыми словами"
	planBalance  = `{"kind":"tools","calls":[{"tool":"get_balance","args":{}}]}`
)

// Свободный вопрос тестов не узнаётся словарным роутером: только тогда в дело идёт модель.
func TestСвободныйВопросТестовНеУзнаётсяРоутером(t *testing.T) {
	if r := chat.Route(freeQuestion, time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)); r.Status != chat.StatusUnclear || r.Reason != chat.ReasonNoMatch {
		t.Fatalf("роутер понял вопрос: %+v", r)
	}
}

func modelHandler(fake *chatFake, m chatllm.Model, mode string) *ChatHandler {
	svc := chatllm.NewService(chatBackend{fake}, m, chatllm.Config{Mode: mode, PlannerModel: "p", ComposerModel: "c", DailyLimit: 50, BudgetTokens: 1_000_000}, func(context.Context, uuid.UUID) (bool, error) { return true, nil })
	svc.Now = clockAt(chatNoon)
	return &ChatHandler{Reports: fake, Now: clockAt(chatNoon), Model: svc}
}

type revokeWhileReadingBalance struct {
	chatBackend
	revoke func()
}

func (b revokeWhileReadingBalance) Balance(ctx context.Context, id uuid.UUID) (reports.BalanceReport, error) {
	b.revoke()
	return b.chatBackend.Balance(ctx, id)
}

func TestChatRevokedAfterPlanningKeepsComputedAnswer(t *testing.T) {
	fake := newChatFake()
	given := true
	m := replies(planBalance)
	executorBackend := revokeWhileReadingBalance{chatBackend{fake}, func() { given = false }}
	svc := chatllm.NewService(executorBackend, m,
		chatllm.Config{Mode: chatllm.ModeFull, DailyLimit: 1, BudgetTokens: 1000},
		func(context.Context, uuid.UUID) (bool, error) { return given, nil })
	r := chatEngine(&ChatHandler{Reports: fake, Now: clockAt(chatNoon), Model: svc})
	resp := decodeChat(t, postChat(r, chatClientA, `{"question":"`+freeQuestion+`"}`))
	if resp.Status != "ok" || resp.Source != "tools" || resp.Analysis != nil ||
		resp.Headline == nil || resp.Headline.Value != format.Rubles(41_230_000) || len(resp.Blocks) == 0 || m.count() != 1 {
		t.Fatalf("ответ %+v, вызовов модели %d", resp, m.count())
	}
}

func TestЧатСвободныйВопросСТекстомМодели(t *testing.T) {
	fake := newChatFake()
	valid := "На счетах " + format.Rubles(41_230_000) + ", данные на " + format.LongDate(time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)) + "."
	m := replies(planBalance, valid)
	r := chatEngine(modelHandler(fake, m, chatllm.ModeFull))
	resp := decodeChat(t, postChat(r, chatClientA, `{"question":"`+freeQuestion+`"}`))
	if resp.Status != "ok" || resp.Source != "model" || resp.Analysis == nil || *resp.Analysis != valid {
		t.Fatalf("%+v", resp)
	}
	if len(resp.Notes) == 0 || resp.Notes[0] != valid {
		t.Errorf("текст модели должен идти первой заметкой, чтобы его показало текущее приложение: %q", resp.Notes)
	}
	if resp.Headline == nil || resp.Headline.Label != "Остаток на счетах" || resp.Headline.Value != format.Rubles(41_230_000) {
		t.Errorf("главная цифра: %+v", resp.Headline)
	}
	if resp.Title == "" || resp.AsOf == nil || *resp.AsOf != "2026-09-29" || !resp.Stale || resp.DataLine == "" || len(resp.Suggestions) == 0 {
		t.Errorf("заголовок и данные: %+v", resp)
	}
	if len(resp.Blocks) == 0 || resp.Blocks[0].Tool != chatllm.ToolBalance {
		t.Errorf("блоки: %+v", resp.Blocks)
	}
	if resp.Context == nil || len(resp.Context.Plan) != 1 || resp.Context.Plan[0].Tool != chatllm.ToolBalance {
		t.Errorf("память диалога: %+v", resp.Context)
	}
	if m.count() != 2 {
		t.Errorf("вызовов модели %d", m.count())
	}
}

func TestЧатСвободныйВопросРежимPlannerБезТекстаМодели(t *testing.T) {
	m := replies(planBalance, "не должен быть запрошен")
	r := chatEngine(modelHandler(newChatFake(), m, chatllm.ModePlanner))
	resp := decodeChat(t, postChat(r, chatClientA, `{"question":"`+freeQuestion+`"}`))
	if resp.Status != "ok" || resp.Source != "tools" || resp.Analysis != nil || resp.Headline == nil || m.count() != 1 {
		t.Errorf("%+v, вызовов %d", resp, m.count())
	}
	if m.calls[0].ClientData {
		t.Error("в режиме planner данные клиента ушли модели")
	}
}

func TestЧатИзвестныеВопросыИЧипыМодельНеВызывают(t *testing.T) {
	m := replies(planBalance)
	r := chatEngine(modelHandler(newChatFake(), m, chatllm.ModeFull))
	for _, body := range []string{
		`{"question":"Сколько на счетах?"}`, `{"question":"Кто мне должен?"}`, `{"question":"Как прошёл предыдущий месяц?"}`,
		`{"question":"брать ли кредит"}`, `{"question":"что делать с долгами"}`, `{"chip":{"intent":"balance_now"}}`,
		`{"question":"расходы за прошлый год"}`, // период, которого нет: модель тоже не знает годов
	} {
		if resp := decodeChat(t, postChat(r, chatClientA, body)); resp.Source != "template" {
			t.Errorf("%s: источник %q", body, resp.Source)
		}
	}
	if m.count() != 0 {
		t.Errorf("известные вопросы вызвали модель %d раз", m.count())
	}
}

func TestЧатБезМоделиНеузнанныйВопросНеПонял(t *testing.T) {
	r := chatEngine(&ChatHandler{Reports: newChatFake(), Now: clockAt(chatNoon)})
	resp := decodeChat(t, postChat(r, chatClientA, `{"question":"`+freeQuestion+`"}`))
	if resp.Status != "unclear" || resp.Source != "template" || resp.Message != chat.UnclearText || resp.Blocks != nil || resp.Context != nil {
		t.Errorf("%+v", resp)
	}
}

func TestЧатОтказыМоделиИСбоиДаютФиксированныйОтвет(t *testing.T) {
	for name, tc := range map[string]struct {
		m      *scriptModel
		status string
		text   string
	}{
		"совет":    {replies(`{"kind":"refuse","reason":"advice"}`), "refusal", chat.AdviceText},
		"кредиты":  {replies(`{"kind":"refuse","reason":"loans"}`), "refusal", chat.LoansText},
		"прогноз":  {replies(`{"kind":"refuse","reason":"forecast"}`), "refusal", chat.NotYetText},
		"уточнить": {replies(`{"kind":"clarify"}`), "unclear", chat.UnclearText},
		"сбой":     {&scriptModel{fn: func(int, chatllm.Request) (chatllm.Reply, error) { return chatllm.Reply{}, errors.New("сеть") }}, "unclear", chat.UnclearText},
		"мусор":    {replies("Давайте посмотрим остаток"), "unclear", chat.UnclearText},
	} {
		r := chatEngine(modelHandler(newChatFake(), tc.m, chatllm.ModeFull))
		resp := decodeChat(t, postChat(r, chatClientA, `{"question":"`+freeQuestion+`"}`))
		if resp.Status != tc.status || resp.Message != tc.text || resp.Source != "template" || len(resp.Suggestions) == 0 {
			t.Errorf("%s: %+v", name, resp)
		}
	}
}

func TestЧатВыдуманноеЧислоВТекстеМоделиОтбрасывается(t *testing.T) {
	m := replies(planBalance, "Остаток "+format.Rubles(77_700_000)+".")
	r := chatEngine(modelHandler(newChatFake(), m, chatllm.ModeFull))
	resp := decodeChat(t, postChat(r, chatClientA, `{"question":"`+freeQuestion+`"}`))
	if resp.Status != "ok" || resp.Analysis != nil || resp.Source != "tools" || resp.Headline == nil || resp.Headline.Value != format.Rubles(41_230_000) {
		t.Errorf("%+v", resp)
	}
	for _, n := range resp.Notes {
		if strings.Contains(n, format.Rubles(77_700_000)) {
			t.Errorf("выдуманное число показано: %q", n)
		}
	}
}

func TestЧатКлиентБезДанныхИДругойКлиент(t *testing.T) {
	m := replies(planBalance, planBalance, planBalance, "Остаток есть.")
	r := chatEngine(modelHandler(newChatFake(), m, chatllm.ModePlanner))
	if resp := decodeChat(t, postChat(r, chatClientN, `{"question":"`+freeQuestion+`"}`)); resp.Status != "no_data" || resp.Message == "" || resp.Headline != nil || len(resp.Blocks) == 0 {
		t.Errorf("клиент без данных: %+v", resp)
	}
	if resp := decodeChat(t, postChat(r, chatClientB, `{"question":"`+freeQuestion+`"}`)); resp.Headline == nil || resp.Headline.Value != format.Rubles(99_900) {
		t.Errorf("другой клиент: %+v", resp.Headline)
	}
}

func TestЧатКонтекстДиалога(t *testing.T) {
	m := replies(`{"kind":"tools","calls":[{"tool":"get_income","args":{"period":"last_month"}}]}`)
	r := chatEngine(modelHandler(newChatFake(), m, chatllm.ModePlanner))
	body := `{"question":"` + freeQuestion + `","context":{"plan":[{"tool":"get_income","args":{"period":"this_month"}}],"questions":["Какая выручка?"]}}`
	resp := decodeChat(t, postChat(r, chatClientA, body))
	if resp.Context == nil || len(resp.Context.Plan) != 1 || resp.Context.Plan[0].Args.Period != "last_month" {
		t.Errorf("план ответа: %+v", resp.Context)
	}
	user := m.calls[0].Messages[1].Content
	if !strings.Contains(user, "Какая выручка?") || !strings.Contains(user, `"period":"this_month"`) {
		t.Errorf("контекст не дошёл до планировщика: %q", user)
	}
	// чип с контекстом, неизвестные поля контекста и история не принимаются
	for name, body := range map[string]string{
		"чип с контекстом":        `{"chip":{"intent":"balance_now"},"context":{}}`,
		"лишнее поле контекста":   `{"question":"привет","context":{"history":["x"]}}`,
		"лишнее поле вызова":      `{"question":"привет","context":{"plan":[{"tool":"get_balance","args":{},"x":1}]}}`,
		"контекст не объект":      `{"question":"привет","context":"x"}`,
		"история по-прежнему нет": `{"question":"привет","history":["x"]}`,
	} {
		if w := postChat(r, chatClientA, body); w.Code != http.StatusBadRequest || strings.TrimSpace(w.Body.String()) != `{"error":"invalid_request"}` {
			t.Errorf("%s: %d %s", name, w.Code, w.Body.String())
		}
	}
	// контекст без вопроса-текста у известного вопроса допустим и ничего не меняет
	if resp := decodeChat(t, postChat(r, chatClientA, `{"question":"Сколько на счетах?","context":{"questions":["а"]}}`)); resp.Source != "template" {
		t.Errorf("известный вопрос с контекстом: %+v", resp)
	}
}

func TestЧатОшибкаОтчётовПриСвободномВопросеЭто500(t *testing.T) {
	fake := newChatFake()
	// отчёты ломаются после ответа планировщика: роутер уже прочитал остаток для опорной даты, ошибка случается в исполнителе
	m := &scriptModel{fn: func(n int, _ chatllm.Request) (chatllm.Reply, error) {
		fake.mu.Lock()
		fake.err = errors.New("база недоступна")
		fake.mu.Unlock()
		return chatllm.Reply{Text: planBalance, Tokens: 10}, nil
	}}
	h := modelHandler(fake, m, chatllm.ModePlanner)
	w := postChat(chatEngine(h), chatClientA, `{"question":"`+freeQuestion+`"}`)
	if w.Code != http.StatusInternalServerError || strings.Contains(w.Body.String(), "база") || m.count() != 1 {
		t.Errorf("%d %s, вызовов модели %d", w.Code, w.Body.String(), m.count())
	}
}

// Журнал: способ, инструменты, причина, итог проверки текста и число токенов; ни вопроса, ни текста модели, ни результатов.
func TestЧатСвободныйВопросЖурналБезТекстов(t *testing.T) {
	var logs bytes.Buffer
	old, flags := log.Writer(), log.Flags()
	log.SetOutput(&logs)
	t.Cleanup(func() { log.SetOutput(old); log.SetFlags(flags) })
	marker := "Метка-свободного-вопроса-7777"
	secretText := "Секретный-текст-модели-8888 " + format.Rubles(41_230_000)
	m := replies(planBalance, secretText, `{"kind":"clarify"}`)
	r := chatEngine(modelHandler(newChatFake(), m, chatllm.ModeFull))
	postChat(r, chatClientA, `{"question":"`+marker+` `+freeQuestion+`"}`)
	postChat(r, chatClientA, `{"question":"`+marker+` `+freeQuestion+` ещё раз"}`)
	out := logs.String()
	for _, bad := range []string{marker, "Секретный-текст", "8888", "412", "Остаток на счетах"} {
		if strings.Contains(out, bad) {
			t.Errorf("в журнале %q:\n%s", bad, out)
		}
	}
	for _, want := range []string{"chat: via=model tools=get_balance reason= analysis=", "chat: via=model tools= reason=clarify analysis= tokens="} {
		if !strings.Contains(out, want) {
			t.Errorf("в журнале нет %q:\n%s", want, out)
		}
	}
}

// Вопрос с графиком, сравнением или разбором причин роутер узнаёт грубо (итог без графика): при включённой модели он идёт к ней,
// без модели (или при её отказе «не понял») остаётся ответ роутера; отказы роутера модель не перехватывает.
func TestЧатВопросыПроГрафикИСравнениеИдутКМодели(t *testing.T) {
	const q = "Покажи график расходов за прошлый месяц"
	if r := chat.Route(q, time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)); r.Status != chat.StatusRouted || r.Intent != chat.ExpensesTotal {
		t.Fatalf("роутер без модели отвечает итогом: %+v", r)
	}
	plan := `{"kind":"tools","calls":[{"tool":"show_chart","args":{"metric":"expenses_by_category","period":"last_month"}}]}`
	m := replies(plan)
	r := chatEngine(modelHandler(newChatFake(), m, chatllm.ModePlanner))
	resp := decodeChat(t, postChat(r, chatClientA, `{"question":"`+q+`"}`))
	if m.count() != 1 || resp.Source != "tools" || resp.Intent != chatllm.ToolChart {
		t.Errorf("к модели не ушёл: %+v, вызовов %d", resp, m.count())
	}
	// модель не поняла (уточнение) или недоступна: остаётся ответ роутера
	for name, mm := range map[string]*scriptModel{
		"уточнение": replies(`{"kind":"clarify"}`),
		"сбой":      {fn: func(int, chatllm.Request) (chatllm.Reply, error) { return chatllm.Reply{}, errors.New("сеть") }},
	} {
		r := chatEngine(modelHandler(newChatFake(), mm, chatllm.ModePlanner))
		resp := decodeChat(t, postChat(r, chatClientA, `{"question":"`+q+`"}`))
		if resp.Source != "template" || resp.Intent != "expenses_total" || resp.Status == "unclear" {
			t.Errorf("%s: %+v", name, resp)
		}
	}
	// отказ модели по совету действует и для вопроса, который роутер понял
	r = chatEngine(modelHandler(newChatFake(), replies(`{"kind":"refuse","reason":"advice"}`), chatllm.ModePlanner))
	if resp := decodeChat(t, postChat(r, chatClientA, `{"question":"`+q+`"}`)); resp.Status != "refusal" || resp.Message != chat.AdviceText {
		t.Errorf("отказ модели: %+v", resp)
	}
	// отказ роутера модель не перехватывает: «что делать» остаётся фиксированным ответом без обращения к модели
	m2 := replies(planBalance)
	r = chatEngine(modelHandler(newChatFake(), m2, chatllm.ModePlanner))
	if resp := decodeChat(t, postChat(r, chatClientA, `{"question":"Почему падают расходы, что делать?"}`)); resp.Status != "refusal" || m2.count() != 0 {
		t.Errorf("отказ роутера: %+v, вызовов модели %d", resp, m2.count())
	}
	// без модели ответ роутера как раньше
	r = chatEngine(&ChatHandler{Reports: newChatFake(), Now: clockAt(chatNoon)})
	if resp := decodeChat(t, postChat(r, chatClientA, `{"question":"`+q+`"}`)); resp.Source != "template" || resp.Intent != "expenses_total" {
		t.Errorf("без модели: %+v", resp)
	}
}

// Контекст диалога помещается в тело запроса: два вопроса по 300 знаков, вопрос в 300 знаков (четыре байта на знак) и план из четырёх вызовов: больше 4 КиБ, предел 8 КиБ.
func TestЧатТелоСКонтекстомВПределеРазмера(t *testing.T) {
	m := replies(`{"kind":"clarify"}`)
	r := chatEngine(modelHandler(newChatFake(), m, chatllm.ModePlanner))
	q := strings.Repeat("😀", chat.MaxQuestionRunes) // четыре байта на знак
	call := `{"tool":"get_expenses","args":{"category":"` + strings.Repeat("😀", 60) + `"}}`
	body := `{"question":"` + q + `","context":{"questions":["` + q + `","` + q + `"],"plan":[` + call + `,` + call + `,` + call + `,` + call + `]}}`
	if len(body) <= 4<<10 || len(body) > 8<<10 {
		t.Fatalf("размер тела %d вне проверяемого диапазона", len(body))
	}
	if w := postChat(r, chatClientA, body); w.Code != http.StatusOK {
		t.Errorf("статус %d: %s", w.Code, w.Body.String())
	}
	// больше 8 КиБ: тело отвергается как запрос (а не как слишком длинный вопрос, который разбирался бы при пределе побольше)
	if w := postChat(r, chatClientA, `{"question":"`+strings.Repeat("ё", 5000)+`"}`); w.Code != http.StatusBadRequest || strings.TrimSpace(w.Body.String()) != `{"error":"invalid_request"}` {
		t.Errorf("слишком большое тело: %d %s", w.Code, w.Body.String())
	}
}

// «За полгода» и два месяца в вопросе словарь не умеет (период не поддержан), но с просьбой о графике или сравнении вопрос идёт к модели;
// без такой просьбы («расходы за прошлый год») модель не вызывается.
func TestЧатПериодБезПоддержкиСПросьбойОГрафикеИдётКМодели(t *testing.T) {
	now := time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)
	for _, q := range []string{"График доходов и расходов за полгода", "Сравни выручку августа и июля"} {
		if r := chat.Route(q, now); r.Status != chat.StatusUnclear || r.Reason != chat.ReasonPeriod {
			t.Fatalf("«%s»: роутер дал %+v", q, r)
		}
		m := replies(`{"kind":"tools","calls":[{"tool":"get_cashflow","args":{"months":6}}]}`)
		r := chatEngine(modelHandler(newChatFake(), m, chatllm.ModePlanner))
		if resp := decodeChat(t, postChat(r, chatClientA, `{"question":"`+q+`"}`)); m.count() != 1 || resp.Source != "tools" {
			t.Errorf("«%s»: %+v, вызовов %d", q, resp, m.count())
		}
	}
	m := replies(planBalance)
	r := chatEngine(modelHandler(newChatFake(), m, chatllm.ModePlanner))
	if resp := decodeChat(t, postChat(r, chatClientA, `{"question":"Расходы за прошлый год"}`)); m.count() != 0 || resp.Status != "unclear" {
		t.Errorf("год без просьбы: %+v, вызовов %d", resp, m.count())
	}
}
