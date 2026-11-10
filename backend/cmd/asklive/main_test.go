package main

import (
	"bytes"
	"context"
	"errors"
	"io"
	"log"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/config"
	"assistant-backend/internal/insights"
	"assistant-backend/internal/llm"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

type fakeInner struct {
	mu    sync.Mutex
	calls int
	out   string
	err   error
}

func (f *fakeInner) Formulate(ctx context.Context, req insights.LLMRequest) (string, error) {
	f.mu.Lock()
	f.calls++
	f.mu.Unlock()
	return f.out, f.err
}

func TestHasStutter(t *testing.T) {
	for text, want := range map[string]bool{
		"Долг 35 дней дней": true, "просрочено 35 дней дней.": true, "(дней) дней": true, "просрочено 640 тыс. тыс. ₽": true, "платит платит": true, "Дней ДНЕЙ": true,
		"Долг 35 дней, а не дней": false, "обычный текст без повторов": false, "в в": false, "": false,
	} {
		if got := hasStutter(text); got != want {
			t.Errorf("hasStutter(%q) = %v", text, got)
		}
	}
}

func TestAnalyzeObservations(t *testing.T) {
	up := insights.Phrase{Meaning: insights.Meaning{Direction: insights.DirectionUp}}
	down := insights.Phrase{Meaning: insights.Meaning{Direction: insights.DirectionDown}}
	has := func(flags []string, part string) bool {
		for _, f := range flags {
			if strings.Contains(f, part) {
				return true
			}
		}
		return false
	}
	if !has(analyze("долг от {counterparty} просрочен", "", up), "предлог") {
		t.Error("предлог перед {counterparty} не замечен")
	}
	if has(analyze("{counterparty} не платит {days}", "", up), "предлог") {
		t.Error("предлог замечен там, где его нет")
	}
	if !has(analyze("расходы падают", "расходы падают", up), "убывания") {
		t.Error("«падают» у направления «вверх» принятым текстом не замечено")
	}
	if has(analyze("расходы падают", "", up), "убывания") {
		t.Error("наблюдение про направление у отклонённого текста")
	}
	if !has(analyze("расходы растут", "расходы растут", down), "роста") {
		t.Error("«растут» у направления «вниз» не замечено")
	}
	if !has(analyze("долг {days} дней", "долг 35 дней дней", up), "повтор слова") {
		t.Error("повтор после подстановки не замечен")
	}
}

func TestRecorderEnforcesTheCapAndKeepsNoErrorText(t *testing.T) {
	inner := &fakeInner{out: "ответ"}
	rec := &recorder{inner: inner, max: 2}
	for i := 0; i < 2; i++ {
		if out, err := rec.Formulate(context.Background(), insights.LLMRequest{}); err != nil || out != "ответ" {
			t.Fatalf("вызов %d: %q, %v", i, out, err)
		}
	}
	if _, err := rec.Formulate(context.Background(), insights.LLMRequest{}); !errors.Is(err, errCap) {
		t.Errorf("третий вызов: %v, ожидался потолок", err)
	}
	if inner.calls != 2 || rec.count() != 2 {
		t.Errorf("к модели ушло %d вызовов, записано %d, потолок 2", inner.calls, rec.count())
	}
	if got := rec.snapshot()[0]; got.raw != "ответ" || got.errKind != "" || got.took < 0 {
		t.Errorf("запись вызова %+v", got)
	}
}

func TestErrKindIsAClosedList(t *testing.T) {
	cases := map[string]error{
		"":              nil,
		"auth(401/403)": &llm.StatusError{Status: 401},
		"timeout":       llm.ErrTimeout,
		"canceled":      llm.ErrCanceled,
		"network":       llm.ErrDNS,
		"status_500":    &llm.StatusError{Status: 500},
		"cap":           errCap,
		"other":         errors.New("секретный текст ошибки"),
	}
	for want, err := range cases {
		if got := errKind(err); got != want {
			t.Errorf("errKind(%v) = %q, ожидалось %q", err, got, want)
		}
	}
	if k := errKind(&llm.StatusError{Status: 403}); k != "auth(401/403)" {
		t.Errorf("403: %q", k)
	}
}

func TestParseOptions(t *testing.T) {
	o, err := parseOptions(nil)
	if err != nil || o.rounds != 3 || o.maxCalls != 120 || o.deadline != 5*time.Second || o.yes || o.ping {
		t.Errorf("умолчания: %+v, %v", o, err)
	}
	o, err = parseOptions([]string{"-rounds", "2", "-max-calls", "40", "-yes", "-deadline", "7s", "-probe-scale", "0.5"})
	if err != nil || o.rounds != 2 || o.maxCalls != 40 || !o.yes || o.deadline != 7*time.Second || o.probeScale != 0.5 {
		t.Errorf("заданные: %+v, %v", o, err)
	}
	for _, bad := range [][]string{{"-rounds", "0"}, {"-rounds", "99"}, {"-max-calls", "0"}, {"-deadline", "abc"}, {"-nope"}, {"-probe-scale", "9"}} {
		if _, err := parseOptions(bad); err == nil {
			t.Errorf("%v принято", bad)
		}
	}
}

func TestPlanCountsEveryPaidCall(t *testing.T) {
	o, _ := parseOptions(nil)
	p := buildPlan(o)
	wantE2E := o.rounds * (1 + len(askPlan))
	if p.e2eRequests != wantE2E || len(askPlan) != 10 {
		t.Errorf("запросов %d, ожидалось %d", p.e2eRequests, wantE2E)
	}
	repeats := 0
	for _, pr := range p.probes {
		repeats += pr.repeats
		if pr.phrase.TemplateOnly {
			t.Errorf("проба %q идёт с TemplateOnly: модель не вызвалась бы", pr.name)
		}
	}
	if repeats != 20+16+8+12+12 || p.maxCalls != wantE2E+repeats || p.tokens <= 0 {
		t.Errorf("повторов проб %d, потолок плана %d, токенов %d", repeats, p.maxCalls, p.tokens)
	}
	if p.maxCalls > o.maxCalls {
		t.Errorf("план %d не помещается в потолок по умолчанию %d", p.maxCalls, o.maxCalls)
	}
	half, _ := parseOptions([]string{"-probe-scale", "0.5"})
	if buildPlan(half).maxCalls >= p.maxCalls {
		t.Error("-probe-scale 0.5 не уменьшил план")
	}
}

// Идентификатор каталога считается секретом и в результат не попадает: печатается только имя модели.
func TestModelLabelHidesTheProject(t *testing.T) {
	for in, want := range map[string]string{"gpt://b1gsecretfolder/aliceai-llm": "aliceai-llm", "aliceai-llm": "aliceai-llm", "qwen2.5": "qwen2.5"} {
		got := modelLabel(config.LLMConfig{Model: in})
		if got != want || strings.Contains(got, "b1gsecretfolder") {
			t.Errorf("modelLabel(%q) = %q", in, got)
		}
	}
}

func TestConfirmNeedsAnExplicitYes(t *testing.T) {
	for in, want := range map[string]bool{"y\n": true, "Y\n": true, "да\n": true, "\n": false, "n\n": false, "": false, "yes please\n": false} {
		if got := confirm(strings.NewReader(in), &bytes.Buffer{}); got != want {
			t.Errorf("confirm(%q) = %v", in, got)
		}
	}
}

func TestOpenOutputIsPrivateAndNeverOverwrites(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "ask_live_test.txt")
	f, p1, err := openOutput(path, "ask_live_")
	if err != nil || p1 != path {
		t.Fatalf("%v %q", err, p1)
	}
	_, _ = f.WriteString("первый")
	f.Close()
	if st, _ := os.Stat(path); st.Mode().Perm() != 0o600 {
		t.Errorf("права %v, ожидались 0600", st.Mode().Perm())
	}
	f2, p2, err := openOutput(path, "ask_live_")
	if err != nil || p2 != strings.TrimSuffix(path, ".txt")+"_2.txt" {
		t.Fatalf("существующий файл перезаписан или взято не следующее имя: %v %q", err, p2)
	}
	f2.Close()
	if data, _ := os.ReadFile(path); string(data) != "первый" {
		t.Errorf("первый файл изменён: %q", data)
	}
}

// Имя результата: занятое не перезаписывается и не пересоздаётся, берётся следующее свободное; resolveOutputPath ничего не создаёт.
func TestResolveOutputPathTakesTheNextFreeNameAndCreatesNothing(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "r.txt")
	got, renamed, err := resolveOutputPath(path, "x_")
	if err != nil || got != path || renamed {
		t.Fatalf("свободное имя: %q %v %v", got, renamed, err)
	}
	if _, err := os.Stat(path); err == nil {
		t.Fatal("resolveOutputPath создал файл")
	}
	for i, want := range []string{path, filepath.Join(dir, "r_2.txt"), filepath.Join(dir, "r_3.txt")} {
		got, renamed, err := resolveOutputPath(path, "x_")
		if err != nil || got != want || renamed != (i > 0) {
			t.Fatalf("шаг %d: %q %v %v, ожидалось %q", i, got, renamed, err, want)
		}
		if err := os.WriteFile(got, []byte("результат "+want), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	for _, name := range []string{"r.txt", "r_2.txt", "r_3.txt"} {
		if data, _ := os.ReadFile(filepath.Join(dir, name)); string(data) != "результат "+filepath.Join(dir, name) {
			t.Errorf("%s изменён: %q", name, data)
		}
	}
}

func TestResolveOutputPathStopsWithAClearMessageWhenAllNamesAreTaken(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "r.txt")
	if err := os.WriteFile(path, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	for n := 2; n <= 99; n++ {
		if err := os.WriteFile(filepath.Join(dir, "r_"+strconv.Itoa(n)+".txt"), nil, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	_, _, err := resolveOutputPath(path, "x_")
	if err == nil || !strings.Contains(err.Error(), "заняты") || !strings.Contains(err.Error(), "-out") || !strings.Contains(err.Error(), "_99") {
		t.Fatalf("ошибка: %v", err)
	}
	if _, _, err := openOutput(path, "x_"); err == nil {
		t.Error("openOutput при занятых именах не остановился")
	}
	// сотый файл не создан
	if _, err := os.Stat(filepath.Join(dir, "r_100.txt")); err == nil {
		t.Error("создан файл сверх предела")
	}
}

// Граница: последнее допустимое имя _99 свободно — оно берётся; занято — остановка (проверяет предыдущий тест).
func TestResolveOutputPathUsesTheLastAllowedSuffix(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "r.txt")
	if err := os.WriteFile(path, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	for n := 2; n <= 98; n++ {
		if err := os.WriteFile(filepath.Join(dir, "r_"+strconv.Itoa(n)+".txt"), nil, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	got, renamed, err := resolveOutputPath(path, "x_")
	if err != nil || !renamed || got != filepath.Join(dir, "r_99.txt") {
		t.Fatalf("%q %v %v", got, renamed, err)
	}
}

func TestMedianAndMax(t *testing.T) {
	d := []time.Duration{3 * time.Second, time.Second, 2 * time.Second, 10 * time.Second}
	if median(d) != 2500*time.Millisecond || maxDur(d) != 10*time.Second || median(nil) != 0 || maxDur(nil) != 0 {
		t.Errorf("медиана %v, максимум %v", median(d), maxDur(d))
	}
	if median(d[:3]) != 2*time.Second {
		t.Errorf("медиана нечётного числа: %v", median(d[:3]))
	}
}

func seedOverdue(t *testing.T, db *gorm.DB) uuid.UUID {
	t.Helper()
	client := testutil.CreateClient(t, db, "Клиент Тёплый Дом (проверка)", "Тест")
	asOf := time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC)
	due := asOf.AddDate(0, 0, -100)
	for _, row := range []any{
		&models.BalanceSnapshot{ClientID: client.ID, Date: asOf, BalanceKopecks: 100_000_000},
		&models.Receivable{ClientID: client.ID, CounterpartyName: "Первый", AmountKopecks: 64_000_000, DueDate: &due},
	} {
		if err := db.Create(row).Error; err != nil {
			t.Fatalf("запись: %v", err)
		}
	}
	return client.ID
}

// Сквозной прогон на тестовой базе: источник, причина отказа, повтор слова и потолок вызовов видны в результате.
func TestEndToEndRoundReportsSourcesReasonsAndTheCap(t *testing.T) {
	db := testutil.NewDB(t)
	id := seedOverdue(t, db)
	svc := &reports.Service{DB: db}

	run := func(out string, max int) (*results, string, *recorder) {
		rec := &recorder{inner: &fakeInner{out: out}, max: max}
		res := &results{}
		var buf bytes.Buffer
		opt := options{rounds: 1, deadline: time.Second}
		runEndToEnd(context.Background(), &buf, res, rec, svc, id, opt)
		return res, buf.String(), rec
	}

	// принятый ответ: карточка вызвала модель, а ответ /ask с тем же смыслом взят из кэша раунда; строк отказа нет
	res, text, _ := run("{counterparty} не платит уже {days}, а это {amount} просрочки.", 50)
	var card, recv *requestResult
	for i := range res.requests {
		switch res.requests[i].report {
		case "daily-insight":
			card = &res.requests[i]
		case "receivables":
			recv = &res.requests[i]
		}
	}
	if card == nil || card.source != "llm" || !card.modelUsed || card.cacheHit || len(card.rejects) != 0 || !strings.Contains(text, "ответ модели:") {
		t.Fatalf("карточка: %+v\n%s", card, text)
	}
	if recv == nil || recv.source != "llm" || recv.modelUsed || !recv.cacheHit || !strings.Contains(text, "llm(кэш раунда)") {
		t.Fatalf("receivables: %+v\n%s", recv, text)
	}

	// отклонённый ответ: шаблон, причина в строке, сырой текст модели в результате
	res, text, _ = run("Counterparty не платит", 50)
	found := false
	for _, r := range res.requests {
		if r.report == "receivables" {
			found = true
			if r.source != "template" || len(r.rejects) != 1 || r.rejects[0] != "llm_reject reason=latin count=1" {
				t.Errorf("отклонённый ответ: %+v", r)
			}
		}
	}
	if !found || !strings.Contains(text, "отказ проверки: llm_reject reason=latin count=1") || !strings.Contains(text, "ответ модели: Counterparty не платит") {
		t.Errorf("в результате нет причины или ответа модели:\n%s", text)
	}

	// потолок: при нуле разрешённых вызовов модель не вызывается вовсе, ответы по шаблону
	res, _, rec := run("{counterparty} не платит уже {days}, а это {amount} просрочки.", 0)
	if rec.count() != 0 {
		t.Errorf("при потолке 0 записано %d вызовов", rec.count())
	}
	for _, r := range res.requests {
		if r.source == "llm" {
			t.Errorf("при потолке 0 ответ от модели: %+v", r)
		}
	}
}

func TestSummaryShowsShareReasonsStuttersAndLatency(t *testing.T) {
	res := &results{
		requests: []requestResult{
			{round: 1, kind: "ask", report: "receivables", source: "llm", modelUsed: true, total: time.Second},
			{round: 1, kind: "ask", report: "receivables", source: "llm", cacheHit: true, total: time.Millisecond},
			{round: 1, kind: "ask", report: "balance", source: "template", rejects: []string{"llm_reject reason=advice count=1"}, total: 2 * time.Second},
			{round: 1, kind: "ask", report: "balance", source: "template", stutter: true, total: 3 * time.Second},
		},
		probes: []probeResult{
			{name: "фраза", i: 1, accepted: "а", flags: []string{"повтор слова подряд после подстановки"}},
			{name: "фраза", i: 2, reason: "stutter"},
			{name: "фраза", i: 3, errKind: "timeout"},
		},
		calls: []callRecord{{took: time.Second}, {took: 3 * time.Second, errKind: "timeout"}},
	}
	var buf bytes.Buffer
	opt, _ := parseOptions(nil)
	summarize(&buf, res, opt, buildPlan(opt))
	got := buf.String()
	for _, want := range []string{
		"receivables", "модель  2 (из них из кэша раунда 1)", "balance", "шаблон  2",
		"принято 1 из 3 (сбоев вызова 1)", "отказ stutter: 1", "llm_reject reason=advice count=1",
		"в итоговых ответах сквозного прогона 1", "отклонено проверкой (stutter, doubled_unit) в пробах 1",
		"Платных вызовов выполнено: 2", "сбои: timeout=1", "медиана 2s, максимум 3s",
	} {
		if !strings.Contains(got, want) {
			t.Errorf("в итоге нет %q:\n%s", want, got)
		}
	}
}

// Весь прогон run() на фейковом сервере модели и тестовой базе (платных вызовов нет): план, подтверждение, файл результата с
// правами 600, сводка, и главное: ключ и идентификатор каталога нигде не печатаются (экран, файл результата).
func TestRunEndToEndNeverPrintsTheKeyOrTheProject(t *testing.T) {
	const fakeKey = "ключ-проверки-LIVE-0123456789abcdef"
	const fakeProject = "b1gfakeprojectid987"
	var hits int
	var mu sync.Mutex
	fake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		hits++
		mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"choices":[{"message":{"content":"{counterparty} не платит уже {days}, а это {amount} просрочки."},"finish_reason":"stop"}]}`))
	}))
	defer fake.Close()

	db := testutil.NewDB(t)
	seedOverdue(t, db)
	t.Setenv("AUTH_HASH_PEPPER", strings.Repeat("p", 40))
	t.Setenv("DATABASE_URL", os.Getenv("TEST_DATABASE_URL"))
	t.Setenv("LLM_PROVIDER", "openai_compat")
	t.Setenv("LLM_API_KEY", fakeKey)
	t.Setenv("LLM_BASE_URL", fake.URL)
	t.Setenv("LLM_MODEL", "gpt://"+fakeProject+"/aliceai-llm")
	t.Setenv("LLM_PROJECT", fakeProject)

	out := filepath.Join(t.TempDir(), "ask_live.txt")
	var stdout, stderr bytes.Buffer
	t.Cleanup(func() { log.SetOutput(os.Stderr) })
	rc := run([]string{"-rounds", "1", "-probe-scale", "0.1", "-max-calls", "60", "-out", out}, strings.NewReader("y\n"), &stdout, &stderr)
	if rc != 0 {
		t.Fatalf("код возврата %d; stderr: %s", rc, stderr.String())
	}
	if log.Writer() != io.Discard {
		t.Errorf("журнал Narrator не заглушен: его строки засоряли бы экран")
	}
	file, err := os.ReadFile(out)
	if err != nil {
		t.Fatal(err)
	}
	if st, _ := os.Stat(out); st.Mode().Perm() != 0o600 {
		t.Errorf("права файла результата %v", st.Mode().Perm())
	}
	for name, text := range map[string]string{"экран": stdout.String(), "stderr": stderr.String(), "файл": string(file)} {
		for _, secret := range []string{fakeKey, fakeProject, "gpt://"} {
			if strings.Contains(text, secret) {
				t.Errorf("%s: напечатан секрет %q", name, secret)
			}
		}
	}
	for _, want := range []string{"ПЛАТНЫХ ВЫЗОВОВ НЕ БОЛЬШЕ", "модель: aliceai-llm", "=== ИТОГ", "Доля ответов модели против шаблона", "медиана"} {
		if !strings.Contains(stdout.String(), want) {
			t.Errorf("на экране нет %q:\n%s", want, stdout.String())
		}
	}
	if !strings.Contains(string(file), "## Сквозной прогон") || !strings.Contains(string(file), "## Пробы фраз мимо Narrator") || !strings.Contains(string(file), "ответ модели:") {
		t.Errorf("в файле результата нет разделов или ответов модели")
	}
	mu.Lock()
	defer mu.Unlock()
	if hits == 0 || hits > 60 {
		t.Errorf("к фейковой модели ушло %d вызовов при потолке 60", hits)
	}
}

// Без подтверждения вызовов модели нет; потолок меньше плана отклоняется до первого вызова.
func TestRunNeedsConfirmationAndRespectsTheCapBeforeAnyCall(t *testing.T) {
	var hits int
	var mu sync.Mutex
	fake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		hits++
		mu.Unlock()
		w.WriteHeader(500)
	}))
	defer fake.Close()
	db := testutil.NewDB(t)
	seedOverdue(t, db)
	t.Setenv("AUTH_HASH_PEPPER", strings.Repeat("p", 40))
	t.Setenv("DATABASE_URL", os.Getenv("TEST_DATABASE_URL"))
	t.Setenv("LLM_PROVIDER", "openai_compat")
	t.Setenv("LLM_API_KEY", "тест-ключ-xxxxxxxx")
	t.Setenv("LLM_BASE_URL", fake.URL)
	t.Setenv("LLM_MODEL", "aliceai-llm")

	for name, tc := range map[string]struct {
		args  []string
		stdin string
		rc    int
	}{
		"нет подтверждения":    {[]string{"-rounds", "1", "-out", filepath.Join(t.TempDir(), "a.txt")}, "n\n", 0},
		"пустой ввод":          {[]string{"-rounds", "1", "-out", filepath.Join(t.TempDir(), "b.txt")}, "", 0},
		"потолок меньше плана": {[]string{"-rounds", "1", "-max-calls", "5", "-yes", "-out", filepath.Join(t.TempDir(), "c.txt")}, "", 2},
	} {
		var stdout, stderr bytes.Buffer
		if rc := run(tc.args, strings.NewReader(tc.stdin), &stdout, &stderr); rc != tc.rc {
			t.Errorf("%s: код возврата %d, ожидался %d (%s)", name, rc, tc.rc, stderr.String())
		}
	}
	mu.Lock()
	defer mu.Unlock()
	if hits != 0 {
		t.Errorf("без подтверждения или при малом потолке к модели ушло %d вызовов", hits)
	}
}

func TestRunWithoutAKeyChecksNothing(t *testing.T) {
	t.Setenv("AUTH_HASH_PEPPER", strings.Repeat("p", 40))
	t.Setenv("DATABASE_URL", "postgres://x")
	t.Setenv("LLM_PROVIDER", "none")
	t.Setenv("LLM_API_KEY", "")
	var stdout, stderr bytes.Buffer
	if rc := run([]string{"-yes"}, strings.NewReader(""), &stdout, &stderr); rc != 1 || !strings.Contains(stderr.String(), "LLM выключена") {
		t.Errorf("код %d, stderr %q", rc, stderr.String())
	}
}
