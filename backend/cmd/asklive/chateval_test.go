package main

import (
	"bytes"
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"assistant-backend/internal/chatllm"
	"assistant-backend/internal/config"
	"assistant-backend/internal/consent"
	"assistant-backend/internal/demodata"
	"assistant-backend/internal/import1c"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// evalModel — подставная модель: планировщик отдаёт get_balance (отказ для вопросов без ответа данными), составитель пишет текст, а у
// каждого пятого вопроса ещё и выдуманную сумму, которую проверка должна отбросить.
type evalModel struct {
	mu    sync.Mutex
	calls int
	asked []string
}

func questionOf(r chatllm.Request) string {
	u := r.Messages[len(r.Messages)-1].Content
	if i := strings.Index(u, "<<<\n"); i >= 0 {
		if j := strings.Index(u[i:], "\n>>>"); j > 0 {
			return u[i+4 : i+j]
		}
	}
	return ""
}

func (m *evalModel) Chat(_ context.Context, r chatllm.Request) (chatllm.Reply, error) {
	m.mu.Lock()
	m.calls++
	m.mu.Unlock()
	if r.Schema != nil { // планировщик
		q := questionOf(r)
		m.mu.Lock()
		m.asked = append(m.asked, q)
		m.mu.Unlock()
		for _, c := range chatllm.EvalCases {
			if c.Q == q && c.Fixed {
				return chatllm.Reply{Text: `{"kind":"refuse","reason":"out_of_scope"}`, Tokens: 40}, nil
			}
		}
		return chatllm.Reply{Text: `{"kind":"tools","calls":[{"tool":"get_balance","args":{}}]}`, Tokens: 100}, nil
	}
	m.mu.Lock()
	n := len(m.asked)
	m.mu.Unlock()
	if n%5 == 0 {
		return chatllm.Reply{Text: "Остаток 999 999 999 \u20bd.", Tokens: 60}, nil
	}
	return chatllm.Reply{Text: "Секретный-текст-модели без чисел.", Tokens: 60}, nil
}

func pilotDeps(t *testing.T, m chatllm.Model, mode string, cap int) evalDeps {
	t.Helper()
	db := testutil.NewDB(t)
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatal(err)
	}
	if err := db.Exec("UPDATE clients SET name = ? WHERE name = ?", import1c.ClientName, demodata.ClientName).Error; err != nil {
		t.Fatal(err)
	}
	var client models.Client
	if err := db.Where("name = ?", import1c.ClientName).First(&client).Error; err != nil {
		t.Fatal(err)
	}
	if err := (&consent.Service{DB: db}).SetCloud(context.Background(), client.ID, true, consent.CloudTextVersion); err != nil {
		t.Fatal(err)
	}
	return evalDeps{gdb: db, model: m, mode: mode, planner: "p", comp: "c", budget: 10_000_000, limit: 1000, cap: cap, dead: 10 * time.Second}
}

func TestChatEvalAggregatesOnAFakeModel(t *testing.T) {
	m := &evalModel{}
	d := pilotDeps(t, m, chatllm.ModeFull, 200)
	var details, summary bytes.Buffer
	rows := runEval(context.Background(), d, &details)
	if len(rows) != 76 {
		t.Fatalf("строк %d, ждали 76", len(rows))
	}
	summarizeEval(&summary, rows, chatllm.ModeFull, m.calls, d.cap)
	writeEvalDetails(&details, rows)
	out := summary.String()

	wantBalancePlans := 0
	for _, c := range chatllm.EvalCases {
		if c.Path == chatllm.EvalModel && !c.Fixed && len(c.Tools) == 1 && c.Tools[0] == chatllm.ToolBalance {
			wantBalancePlans++
		}
	}
	for _, want := range []string{
		"режим данных full", "вопросов обработано 76 из 76", "Вопросы роутера: интент и период верны 25 из 25 (100%)",
		"план с ожидаемым набором инструментов: " + pct(wantBalancePlans, 47),
		"фиксированный ответ вместо данных (откат): 0 из 47 (0%)",
		"планировщик отказал или попросил уточнить: 4 из 4 (100%)", "причина number",
	} {
		if !strings.Contains(out, want) {
			t.Errorf("в итоге нет %q\n%s", want, out)
		}
	}
	// ровно по два вызова на вопрос с данными и один на отказ
	if m.calls != 47*2+4 {
		t.Errorf("вызовов модели %d, ждали %d", m.calls, 47*2+4)
	}
	// тексты ответов только в подробностях, не в итоге
	if strings.Contains(out, "Секретный-текст") || strings.Contains(out, "Остаток 999") {
		t.Errorf("в итоге есть текст ответа модели:\n%s", out)
	}
	for _, c := range chatllm.EvalCases[:3] {
		if strings.Contains(out, c.Q) {
			t.Errorf("в итоге есть текст вопроса %q", c.Q)
		}
	}
	if !strings.Contains(details.String(), "Секретный-текст-модели без чисел.") {
		t.Error("в подробностях нет текста ответа")
	}
	// принято и отброшено в сумме дают все вопросы с данными
	accepted, rejected := 0, 0
	for _, r := range rows {
		switch r.analysis {
		case chatllm.LogAnalysisOK:
			accepted++
		case "number":
			rejected++
		}
	}
	if accepted+rejected != 47 || rejected == 0 || accepted == 0 {
		t.Errorf("принято %d, отброшено %d", accepted, rejected)
	}
}

func TestChatEvalPlannerModeNeverCallsTheComposer(t *testing.T) {
	m := &evalModel{}
	d := pilotDeps(t, m, chatllm.ModePlanner, 200)
	var details, summary bytes.Buffer
	rows := runEval(context.Background(), d, &details)
	summarizeEval(&summary, rows, chatllm.ModePlanner, m.calls, d.cap)
	if m.calls != 51 {
		t.Errorf("вызовов %d, в режиме planner по одному на вопрос к модели (51)", m.calls)
	}
	if !strings.Contains(summary.String(), "режим planner: составитель не вызывается") {
		t.Errorf("итог:\n%s", summary.String())
	}
	if _, n := plannedCalls(chatllm.ModePlanner); n != 51 {
		t.Errorf("план planner %d", n)
	}
	if _, n := plannedCalls(chatllm.ModeFull); n != 102 {
		t.Errorf("план full %d", n)
	}
}

func TestChatEvalCapStopsTheCalls(t *testing.T) {
	m := &evalModel{}
	d := pilotDeps(t, m, chatllm.ModeFull, 10)
	var buf bytes.Buffer
	rows := runEval(context.Background(), d, &buf)
	if m.calls != 10 {
		t.Errorf("при потолке 10 вызовов %d", m.calls)
	}
	var summary bytes.Buffer
	summarizeEval(&summary, rows, chatllm.ModeFull, m.calls, d.cap)
	if !strings.Contains(summary.String(), "model_error") {
		t.Errorf("вопросы сверх потолка должны уйти в откат с причиной model_error:\n%s", summary.String())
	}
	if !errors.Is(errEvalCap, errEvalCap) {
		t.Fatal()
	}
}

func TestChatEvalWithoutThePilotClient(t *testing.T) {
	db := testutil.NewDB(t)
	var buf bytes.Buffer
	if rows := runEval(context.Background(), evalDeps{gdb: db, model: &evalModel{}, mode: chatllm.ModeFull, cap: 5, budget: 1000, limit: 5, dead: time.Second}, &buf); rows != nil || !strings.Contains(buf.String(), "клиент пилота не найден") {
		t.Errorf("%v %q", rows, buf.String())
	}
}

func TestChatEvalOutputPathStaysInsideClientData(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	now := time.Date(2026, 12, 3, 0, 0, 0, 0, time.UTC)
	got, err := evalOutputPath("", now)
	if want := filepath.Join(home, "ClientData", "work", "chat_eval_20261203.txt"); err != nil || got != want {
		t.Errorf("по умолчанию %q, %v; ждали %q", got, err, want)
	}
	for _, bad := range []string{filepath.Join(home, "Desktop", "x.txt"), filepath.Join(home, "ClientData", "..", "x.txt"), "/tmp/x.txt", filepath.Join(home, "ClientDataX", "x.txt")} {
		if _, err := evalOutputPath(bad, now); err == nil {
			t.Errorf("путь %q принят", bad)
		}
	}
	// занятое имя не перезаписывается
	if err := os.MkdirAll(filepath.Dir(got), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(got, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	if again, err := evalOutputPath("", now); err != nil || again == got || !strings.HasSuffix(again, "_2.txt") {
		t.Errorf("занятое имя: %q %v", again, err)
	}
	f, p, err := openOutput(filepath.Join(home, "ClientData", "work", "new.txt"), "chat_eval_")
	if err != nil {
		t.Fatal(err)
	}
	_ = f.Close()
	if st, _ := os.Stat(p); st.Mode().Perm() != 0o600 {
		t.Errorf("права %v", st.Mode().Perm())
	}
}

func TestChatEvalRefusesOtherDatabasesAndAsksForConfirmation(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	cfg := config.Config{
		DatabaseDSN: "host=127.0.0.1 user=u password=SYNTHETIC-pw dbname=assistant port=5432 sslmode=disable",
		LLM:         config.LLMConfig{Provider: config.ProviderOpenAICompat, APIKey: "k", BaseURL: "https://example.test/v1", Model: "m", AuthScheme: "Bearer", Timeout: time.Second, DataMode: config.DataModeFull},
		ChatLLM:     config.ChatLLMConfig{DailyLimit: 100, BudgetTokens: 1000, Deadline: time.Second},
	}
	var stdout, stderr bytes.Buffer
	if rc := runChatEvalMode(options{yes: true}, cfg, strings.NewReader(""), &stdout, &stderr); rc != 2 || strings.Contains(stderr.String()+stdout.String(), "SYNTHETIC-pw") || !strings.Contains(stderr.String(), "пилотной базе") {
		t.Errorf("чужая база: код %d, %q", rc, stderr.String())
	}
	cfg.DatabaseDSN = strings.Replace(cfg.DatabaseDSN, "dbname=assistant ", "dbname=assistant_pilot ", 1)
	stdout.Reset()
	stderr.Reset()
	if rc := runChatEvalMode(options{}, cfg, strings.NewReader("n\n"), &stdout, &stderr); rc != 0 || !strings.Contains(stdout.String(), "ПЛАТНЫХ ВЫЗОВОВ НЕ БОЛЬШЕ: 102") || !strings.Contains(stdout.String(), "отменено") || !strings.Contains(stdout.String(), "ВНИМАНИЕ: в облако") {
		t.Errorf("без подтверждения: код %d\n%s%s", rc, stdout.String(), stderr.String())
	}
	if rc := runChatEvalMode(options{maxCalls: 51, maxCallsSet: true, yes: true}, cfg, strings.NewReader(""), &stdout, &stderr); rc != 2 {
		t.Errorf("потолок меньше плана: код %d", rc)
	}
	cfg.LLM.APIKey = ""
	if rc := runChatEvalMode(options{yes: true}, cfg, strings.NewReader(""), &stdout, &stderr); rc != 1 {
		t.Errorf("без ключа: код %d", rc)
	}
	if _, err := os.Stat(filepath.Join(home, "ClientData")); err == nil {
		t.Error("до подтверждения файл или каталог результата создан")
	}
}

func TestSameSetIgnoresOrderButNotContent(t *testing.T) {
	if !sameSet([]string{"a", "b"}, []string{"b", "a"}) || !sameSet(nil, nil) {
		t.Error("порядок не должен иметь значения")
	}
	for _, c := range [][2][]string{{{"a"}, {"b"}}, {{"a"}, {"a", "a"}}, {{"a", "b"}, {"a"}}, {{"a", "b"}, {"a", "c"}}} {
		if sameSet(c[0], c[1]) {
			t.Errorf("%v и %v приняты за одинаковые", c[0], c[1])
		}
	}
}

func TestChatEvalPercentilesInTheSummary(t *testing.T) {
	var rows []evalRow
	for i := 1; i <= 20; i++ {
		rows = append(rows, evalRow{n: i, c: chatllm.EvalCase{Path: chatllm.EvalModel, Tools: []string{"get_balance"}}, toModel: true, took: time.Duration(i) * time.Millisecond, analysis: "ok", tokens: 100})
	}
	var out bytes.Buffer
	summarizeEval(&out, rows, chatllm.ModeFull, 40, 100)
	if !strings.Contains(out.String(), "p50 10ms, p95 19ms, максимум 20ms") {
		t.Errorf("задержки:\n%s", out.String())
	}
	if evalPercentile(nil, 0.5) != 0 {
		t.Error("пустой набор")
	}
}

// Вопрос роутера с неверным ожидаемым интентом или периодом не засчитывается.
func TestChatEvalCountsRouterMismatches(t *testing.T) {
	saved := chatllm.EvalCases
	t.Cleanup(func() { chatllm.EvalCases = saved })
	chatllm.EvalCases = []chatllm.EvalCase{
		{Q: "Сколько на счетах?", Path: chatllm.EvalRouter, Intent: "balance_now"},
		{Q: "Сколько на счетах?", Path: chatllm.EvalRouter, Intent: "receivables_total"},
		{Q: "Расходы за прошлый месяц", Path: chatllm.EvalRouter, Intent: "expenses_total", Period: "this_month"},
		{Q: "Расходы за прошлый месяц", Path: chatllm.EvalRouter, Intent: "expenses_total", Period: "last_month"},
	}
	d := pilotDeps(t, &evalModel{}, chatllm.ModeFull, 10)
	var details, out bytes.Buffer
	rows := runEval(context.Background(), d, &details)
	summarizeEval(&out, rows, chatllm.ModeFull, 0, 10)
	if !strings.Contains(out.String(), "интент и период верны 2 из 4 (50%)") {
		t.Errorf("%s", out.String())
	}
}
