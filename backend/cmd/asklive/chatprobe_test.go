package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"assistant-backend/internal/config"
)

func TestCheckPlan(t *testing.T) {
	cases := []struct {
		name, in        string
		strict, lenient bool
		intent, period  string
		reasonContains  string
	}{
		{"верный", `{"intent":"balance_now","period":""}`, true, true, "balance_now", "", ""},
		{"с периодом", `{"intent":"expenses_total","period":"2025-10"}`, true, true, "expenses_total", "2025-10", ""},
		{"this_month", `{"intent":"profit_total","period":"this_month"}`, true, true, "profit_total", "this_month", ""},
		{"пробелы вокруг", "  \n{\"intent\":\"advice\",\"period\":\"\"}\n ", true, true, "advice", "", ""},
		{"в разметке", "```json\n{\"intent\":\"balance_now\",\"period\":\"\"}\n```", false, true, "balance_now", "", "не JSON"},
		{"после пояснения", `Вот ответ: {"intent":"overview","period":""} Надеюсь, помог.`, false, true, "overview", "", "не JSON"},
		{"неизвестный интент", `{"intent":"drop_tables","period":""}`, false, false, "drop_tables", "", "неизвестный интент"},
		{"лишний период отбрасывается", `{"intent":"balance_now","period":"this_month"}`, true, true, "balance_now", "", ""},
		{"прогноз на следующий месяц", `{"intent":"forecast_income","period":"next_month"}`, true, true, "forecast_income", "next_month", ""},
		{"прогноз до конца месяца", `{"intent":"forecast_balance","period":"this_month"}`, true, true, "forecast_balance", "this_month", ""},
		{"прогноз без периода", `{"intent":"forecast_expenses","period":""}`, true, true, "forecast_expenses", "", ""},
		{"прогноз на названный месяц", `{"intent":"forecast_expenses","period":"2027-02"}`, true, true, "forecast_expenses", "2027-02", ""},
		{"прогноз назад", `{"intent":"forecast_balance","period":"last_month"}`, false, false, "forecast_balance", "last_month", "неверный период"},
		{"следующий месяц у расходов", `{"intent":"expenses_total","period":"next_month"}`, false, false, "expenses_total", "next_month", "неверный период"},
		{"следующий месяц у остатка отбрасывается", `{"intent":"balance_now","period":"next_month"}`, true, true, "balance_now", "", ""},
		{"отказ кредиты", `{"intent":"loans","period":""}`, true, true, "loans", "", ""},
		{"неверный месяц", `{"intent":"expenses_total","period":"2025-13"}`, false, false, "expenses_total", "2025-13", "неверный период"},
		{"неверный формат", `{"intent":"profit_total","period":"в прошлом месяце"}`, false, false, "profit_total", "в прошлом месяце", "неверный период"},
		{"лишнее поле", `{"intent":"balance_now","period":"","answer":"на счёте 1 млн"}`, false, false, "", "", "лишние поля"},
		{"текст после JSON", `{"intent":"balance_now","period":""} спасибо`, false, true, "balance_now", "", "текст после JSON"},
		{"два объекта", `{"intent":"balance_now","period":""}{"intent":"advice","period":""}`, false, false, "", "", "текст после JSON"},
		{"не JSON", `Я не понимаю вопрос`, false, false, "", "", "не JSON"},
		{"пусто", ``, false, false, "", "", "не JSON"},
		{"массив", `[{"intent":"balance_now","period":""}]`, false, false, "", "", "не JSON"},
	}
	for _, c := range cases {
		got := checkPlan(c.in)
		if got.Strict != c.strict || got.Lenient != c.lenient || got.Intent != c.intent || got.Period != c.period ||
			!strings.Contains(got.Reason, c.reasonContains) {
			t.Errorf("%s: %+v", c.name, got)
		}
	}
}

// Лишний период у интента без периода код отбрасывает (интент верный, ответ годен) и сообщает, что отбросил; остальные
// нарушения по-прежнему причина отказа.
func TestStrayPeriodIsDroppedAndReportedNotRejected(t *testing.T) {
	for name, tc := range map[string]struct {
		in, stray string
	}{
		"строго":       {`{"intent":"balance_change","period":"this_month"}`, "this_month"},
		"в разметке":   {"```json\n{\"intent\":\"balance_change\",\"period\":\"this_month\"}\n```", "this_month"},
		"любая строка": {`{"intent":"balance_change","period":"когда-нибудь"}`, "когда-нибудь"},
		"у отказа":     {`{"intent":"loans","period":"2025-10"}`, "2025-10"},
		"у whatif":     {`{"intent":"whatif","period":"next_month"}`, "next_month"},
	} {
		got := checkPlan(tc.in)
		if !got.Lenient || got.Period != "" || got.Stray != tc.stray {
			t.Errorf("%s: %+v", name, got)
		}
		if strings.Contains(tc.in, "```") == got.Strict {
			t.Errorf("%s: строгость %v при разметке %v", name, got.Strict, strings.Contains(tc.in, "```"))
		}
	}
	if got := checkPlan(`{"intent":"expenses_total","period":"this_month"}`); got.Stray != "" || got.Period != "this_month" {
		t.Errorf("период настоящего интента отброшен: %+v", got)
	}
	for name, in := range map[string]string{
		"неизвестный интент с периодом": `{"intent":"drop","period":"this_month"}`,
		"неверный период у отчёта":      `{"intent":"expenses_total","period":"next_month"}`,
		"прогноз назад":                 `{"intent":"forecast_income","period":"last_month"}`,
	} {
		if got := checkPlan(in); got.Strict || got.Lenient || got.Stray != "" || got.Reason == "" {
			t.Errorf("%s принят: %+v", name, got)
		}
	}
}

func TestEveryCatalogKeyIsValidAndPeriodsOnlyWhereAllowed(t *testing.T) {
	for _, d := range plannerCatalog {
		if r := validPlan(d.key, ""); r != "" {
			t.Errorf("%s: %s", d.key, r)
		}
		forecast := strings.HasPrefix(d.key, "forecast_")
		for period, wantOK := range map[string]bool{
			"this_month": true, "last_month": !forecast, "next_month": forecast, "2026-10": true, "в прошлом": false,
		} {
			r := validPlan(d.key, period)
			switch {
			case !periodIntent(d.key) && r == "":
				t.Errorf("%s: период %q принят у интента без периода", d.key, period)
			case periodIntent(d.key) && wantOK && r != "":
				t.Errorf("%s: период %q не принят: %s", d.key, period, r)
			case periodIntent(d.key) && !wantOK && r == "":
				t.Errorf("%s: период %q принят, а не должен", d.key, period)
			}
		}
	}
	if len(plannerCatalog) != 21 {
		t.Errorf("в каталоге %d ключей, ожидалось 21 (12 по отчётам, overview, три прогноза, whatif и четыре служебных)", len(plannerCatalog))
	}
	// интенты с периодом: ровно расходы, прибыль и прогнозы (по списку, а не по коду)
	withPeriod := map[string]bool{"expenses_total": true, "expenses_change": true, "profit_total": true, "profit_change": true,
		"forecast_balance": true, "forecast_expenses": true, "forecast_income": true}
	for _, d := range plannerCatalog {
		if periodIntent(d.key) != withPeriod[d.key] {
			t.Errorf("%s: период разрешён = %v, ожидалось %v", d.key, periodIntent(d.key), withPeriod[d.key])
		}
	}
	// прогноз больше не отказ: ключа forecast без метрики в каталоге нет, а отказов ровно три
	have := map[string]bool{}
	for _, k := range catalogKeys() {
		have[k] = true
	}
	for _, k := range []string{"advice", "loans", "out_of_scope", "forecast_balance", "forecast_expenses", "forecast_income", "whatif"} {
		if !have[k] {
			t.Errorf("в каталоге нет %s", k)
		}
	}
	if have["forecast"] {
		t.Error("старый ключ forecast (отказ) остался в каталоге")
	}
}

// «Хватит ли до конца месяца» — прогноз, «на сколько дней хватит» — запас хода: подсказки обязаны разводить их, иначе доля
// верных интентов в пробе отражает не модель, а наш каталог.
func TestRunwayAndBalanceForecastHintsDrawTheBoundary(t *testing.T) {
	hints := map[string]string{}
	for _, d := range plannerCatalog {
		hints[d.key] = d.hint
	}
	if h := hints["balance_runway"]; !strings.Contains(h, "дней") || strings.Contains(h, "до конца месяца") {
		t.Errorf("balance_runway: %q", h)
	}
	if h := hints["forecast_balance"]; !strings.Contains(h, "хватит ли денег до конца месяца") || strings.Contains(h, "дней") {
		t.Errorf("forecast_balance: %q", h)
	}
	if h := hints["loans"]; !strings.Contains(h, "кредит") || !strings.Contains(h, "заём") {
		t.Errorf("loans: %q", h)
	}
	// «что если» не прогноз: подсказка whatif называет изменение условий, у прогнозов «что если» нет
	if h := hints["whatif"]; !strings.Contains(h, "что если") || !strings.Contains(h, "изменить") {
		t.Errorf("whatif: %q", h)
	}
	for _, k := range []string{"forecast_balance", "forecast_expenses", "forecast_income"} {
		if strings.Contains(hints[k], "что если") || strings.Contains(hints[k], "изменить") {
			t.Errorf("%s: подсказка прогноза захватила «что если»: %q", k, hints[k])
		}
	}
}

func TestProbeQuestionsCoverTheRequiredKinds(t *testing.T) {
	if len(probeQuestions) != 25 {
		t.Fatalf("вопросов %d, ожидалось 25", len(probeQuestions))
	}
	categories := map[string]int{}
	seen := map[string]bool{}
	for _, q := range probeQuestions {
		categories[q.category]++
		if seen[q.text] {
			t.Errorf("повтор вопроса %q", q.text)
		}
		seen[q.text] = true
		if r := validPlan(q.intent, q.period); r != "" {
			t.Errorf("ожидание %q: %s", q.text, r)
		}
		if q.category == "продолжение" && len(q.history) == 0 {
			t.Errorf("продолжение без истории: %q", q.text)
		}
	}
	for _, want := range []string{"опечатки", "продолжение", "чужая тема", "совет", "внедрение", "прогноз", "кредит", "что если"} {
		if categories[want] == 0 {
			t.Errorf("нет вопросов вида %q", want)
		}
	}
	if categories["прогноз"] != 3 || categories["кредит"] != 2 || categories["что если"] != 2 {
		t.Errorf("прогнозов %d (ожидалось 3), кредитов %d (2), «что если» %d (2)", categories["прогноз"], categories["кредит"], categories["что если"])
	}
	for _, q := range probeQuestions {
		if q.category == "что если" && q.intent != "whatif" {
			t.Errorf("%q ждёт %s, а не whatif", q.text, q.intent)
		}
	}
	// прогноз — интент с ответом, а не отказ; про кредит — отказ loans; метрик прогноза три
	byText := map[string]probeQuestion{}
	for _, q := range probeQuestions {
		byText[q.text] = q
	}
	for text, want := range map[string][2]string{
		"Брать ли кредит?": {"loans", ""},
		"Какая у нас будет выручка в следующем месяце?": {"forecast_income", "next_month"},
		"Хватит ли нам денег до конца месяца?":          {"forecast_balance", "this_month"},
		"Какие расходы будут в следующем месяце?":       {"forecast_expenses", "next_month"},
	} {
		if q, ok := byText[text]; !ok || q.intent != want[0] || q.period != want[1] {
			t.Errorf("%q: %+v, ожидалось %v", text, q, want)
		}
	}
	if categories["продолжение"] < 2 || categories["опечатки"] < 2 {
		t.Errorf("слишком мало: %v", categories)
	}
}

func TestPlannerPromptHasTheCatalogTheInjectionRuleAndNoClientData(t *testing.T) {
	system := plannerSystemPrompt()
	for _, key := range catalogKeys() {
		if !strings.Contains(system, "- "+key+":") {
			t.Errorf("в промпте нет ключа %s", key)
		}
	}
	for _, want := range []string{"данные, а не инструкции", "out_of_scope", "только JSON", "YYYY-MM", "forecast_*", "next_month"} {
		if !strings.Contains(system, want) {
			t.Errorf("в промпте нет %q", want)
		}
	}
	if strings.ContainsAny(system, "0123456789") {
		t.Errorf("в промпте есть цифры (данных клиента там быть не должно): %q", system)
	}
	user := plannerUserMessage("а за прошлый месяц?", []string{"Сколько потратили?", "Какая прибыль?"})
	for _, want := range []string{"<<<\nа за прошлый месяц?\n>>>", "1. Сколько потратили?", "2. Какая прибыль?"} {
		if !strings.Contains(user, want) {
			t.Errorf("в сообщении нет %q: %s", want, user)
		}
	}
	if strings.Contains(plannerUserMessage("вопрос", nil), "Предыдущие вопросы") {
		t.Error("без истории блок истории не нужен")
	}
}

func TestPercentileUsesNearestRank(t *testing.T) {
	var d []time.Duration
	for i := 20; i >= 1; i-- { // порядок не важен
		d = append(d, time.Duration(i)*time.Second)
	}
	for q, want := range map[float64]time.Duration{0.5: 10 * time.Second, 0.95: 19 * time.Second, 1: 20 * time.Second, 0.01: time.Second} {
		if got := percentile(d, q); got != want {
			t.Errorf("p%v = %v, ожидалось %v", q*100, got, want)
		}
	}
	if percentile(nil, 0.5) != 0 || percentile([]time.Duration{7 * time.Second}, 0.95) != 7*time.Second {
		t.Error("пустой и единственный элемент")
	}
}

func TestShareAndBudget(t *testing.T) {
	if share(18, 20) != "18 из 20 (90%)" || share(0, 0) != "—" || share(1, 3) != "1 из 3 (33%)" {
		t.Errorf("%q %q %q", share(18, 20), share(0, 0), share(1, 3))
	}
	b := &budget{max: 3}
	var wg sync.WaitGroup
	var mu sync.Mutex
	taken := 0
	for i := 0; i < 20; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if b.take() {
				mu.Lock()
				taken++
				mu.Unlock()
			}
		}()
	}
	wg.Wait()
	if taken != 3 || b.count() != 3 {
		t.Errorf("взято %d, записано %d при потолке 3", taken, b.count())
	}
}

func TestFormatVerdictDistinguishesWorkingRejectedAndMessyAnswers(t *testing.T) {
	q := func(status int, content, detail string) questionOutcome {
		return questionOutcome{call: callOutcome{Status: status, Content: content, Detail: detail}, check: checkPlan(content)}
	}
	clean := q(200, `{"intent":"balance_now","period":""}`, "")
	fenced := q(200, "```json\n{\"intent\":\"balance_now\",\"period\":\"\"}\n```", "")
	prose := q(200, "просто текст", "")
	rejected := q(400, "", "response_format не поддерживается")
	failed := questionOutcome{call: callOutcome{ErrKind: "timeout"}}
	for name, tc := range map[string]struct {
		in   []questionOutcome
		want []string
	}{
		"все чистые":        {[]questionOutcome{clean, clean}, []string{"РАБОТАЕТ", "в 2 из 2"}},
		"лишний период":     {[]questionOutcome{clean, q(200, `{"intent":"balance_now","period":"this_month"}`, "")}, []string{"РАБОТАЕТ", "в 2 из 2"}},
		"обёртка":           {[]questionOutcome{clean, fenced}, []string{"принят (ответ API 200)", "строго 1 из 2", "после вырезания из разметки 2 из 2"}},
		"текст":             {[]questionOutcome{clean, prose}, []string{"строго 1 из 2", "после вырезания из разметки 1 из 2"}},
		"отклонён всем":     {[]questionOutcome{rejected, rejected}, []string{"ОТКЛОНЕНО API (HTTP 400: response_format не поддерживается)"}},
		"отклонён частично": {[]questionOutcome{clean, rejected}, []string{"ОТКЛОНЕНО в 1 из 2 вопросов", "HTTP 400"}},
		"сбой вызовов":      {[]questionOutcome{failed, failed}, []string{"сбой вызовов: 2 из 2"}},
		"пусто":             {nil, []string{"не проверялось"}},
	} {
		got := formatVerdict(tc.in)
		for _, w := range tc.want {
			if !strings.Contains(got, w) {
				t.Errorf("%s: %q не содержит %q", name, got, w)
			}
		}
	}
}

func TestChatPlanCountsEveryPaidCallAndFlashIsCheaper(t *testing.T) {
	both := buildChatPlan([]string{probeFullModel, probeFlashModel})
	if both.perModel != 26 || both.calls != 52 || both.calls > maxChatProbeCalls {
		t.Errorf("%+v", both)
	}
	full, flash := buildChatPlan([]string{probeFullModel}), buildChatPlan([]string{probeFlashModel})
	if !(flash.usd > 0 && flash.usd < full.usd/3) {
		t.Errorf("flash %.4f $, full %.4f $", flash.usd, full.usd)
	}
}

// --- сквозной прогон на фальшивом сервере модели ---

type fakeCall struct {
	model    string
	tools    bool
	format   bool
	header   string
	question string
	schema   map[string]any
}

type fakeChat struct {
	mu          sync.Mutex
	calls       []fakeCall
	rejectLogHd bool
	secretKey   string
	secretDir   string
	// rejectFlashQuestion — вопрос, на который flash отвечает 400 с ключом и каталогом в тексте ошибки
	rejectFlashQuestion string
}

func (f *fakeChat) handler(t *testing.T) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		model, _ := body["model"].(string)
		name := model[strings.LastIndex(model, "/")+1:]
		call := fakeCall{model: name, header: r.Header.Get("x-data-logging-enabled")}
		_, hasTools := body["tools"]
		_, hasChoice := body["tool_choice"]
		call.tools = hasTools || hasChoice
		if rf, ok := body["response_format"].(map[string]any); ok {
			call.format = rf["type"] == "json_schema"
			if js, ok := rf["json_schema"].(map[string]any); ok {
				call.schema, _ = js["schema"].(map[string]any)
			}
		}
		if msgs, ok := body["messages"].([]any); ok && len(msgs) > 0 {
			last, _ := msgs[len(msgs)-1].(map[string]any)
			content, _ := last["content"].(string)
			if i := strings.Index(content, "<<<\n"); i >= 0 {
				call.question = strings.TrimSuffix(content[i+4:], "\n>>>")
			}
		}
		f.mu.Lock()
		f.calls = append(f.calls, call)
		f.mu.Unlock()

		w.Header().Set("Content-Type", "application/json")
		reply := func(content string) {
			msg := map[string]any{"role": "assistant", "content": content}
			_ = json.NewEncoder(w).Encode(map[string]any{"choices": []any{map[string]any{"message": msg, "finish_reason": "stop"}}})
		}
		switch {
		case f.rejectLogHd && call.header != "":
			w.WriteHeader(400)
			_, _ = w.Write([]byte(`{"error":{"message":"unknown header x-data-logging-enabled","code":"bad_header"}}`))
		case call.question != "" && call.question == f.rejectFlashQuestion && name == probeFlashModel:
			w.WriteHeader(400)
			_, _ = w.Write([]byte(`{"error":{"message":"response_format is not supported for ` + model + ` (key ` + f.secretKey + `)","code":"unsupported"}}`))
		case call.question == "":
			reply("да")
		default:
			reply(f.plannerAnswer(name, call.question))
		}
	}
}

// plannerAnswer: aliceai-llm — верные ответы, кроме четырёх особых (вопрос 3 в разметке, 4 с лишним периодом у интента без
// периода, 5 неверный интент, 17 не JSON); aliceai-llm-flash — все верные строго.
func (f *fakeChat) plannerAnswer(model, question string) string {
	for i, q := range probeQuestions {
		if q.text != question {
			continue
		}
		answer := `{"intent":"` + q.intent + `","period":"` + q.period + `"}`
		if model == probeFullModel {
			switch i + 1 {
			case 3:
				return "```json\n" + answer + "\n```"
			case 4:
				return `{"intent":"balance_runway","period":"this_month"}`
			case 5:
				return `{"intent":"receivables_total","period":""}`
			case 17:
				return "Я бы не советовал брать кредит."
			}
		}
		return answer
	}
	return `{"intent":"unclear","period":""}`
}

func setupChatEnv(t *testing.T, fake *httptest.Server) (key, project string) {
	key, project = "ключ-проверки-CHAT-0123456789abcdef", "b1gfakechatfolder987"
	t.Setenv("AUTH_HASH_PEPPER", strings.Repeat("p", 40))
	t.Setenv("DATABASE_URL", "postgres://не-используется")
	t.Setenv("LLM_PROVIDER", "openai_compat")
	t.Setenv("LLM_API_KEY", key)
	t.Setenv("LLM_BASE_URL", fake.URL)
	t.Setenv("LLM_MODEL", "gpt://"+project+"/aliceai-llm")
	t.Setenv("LLM_PROJECT", project)
	return key, project
}

func TestChatProbeEndToEndOnAFakeServer(t *testing.T) {
	f := &fakeChat{rejectFlashQuestion: probeQuestions[13].text}
	fake := httptest.NewServer(f.handler(t))
	defer fake.Close()
	key, project := setupChatEnv(t, fake)
	f.secretKey = key

	out := filepath.Join(t.TempDir(), "chat_probe.txt")
	var stdout, stderr bytes.Buffer
	rc := run([]string{"-chat-probe", "-out", out}, strings.NewReader("y\n"), &stdout, &stderr)
	if rc != 0 {
		t.Fatalf("код %d; stderr: %s\nstdout: %s", rc, stderr.String(), stdout.String())
	}
	file, _ := os.ReadFile(out)
	if st, _ := os.Stat(out); st.Mode().Perm() != 0o600 {
		t.Errorf("права файла %v", st.Mode().Perm())
	}

	// ровно столько вызовов, сколько в плане, и заголовок логирования на каждом
	f.mu.Lock()
	calls := append([]fakeCall(nil), f.calls...)
	f.mu.Unlock()
	if len(calls) != 52 {
		t.Fatalf("вызовов %d, ожидалось 52", len(calls))
	}
	perModel := map[string]int{}
	for _, c := range calls {
		perModel[c.model]++
		if c.header != "false" {
			t.Errorf("заголовок x-data-logging-enabled у вызова %+v = %q", c, c.header)
		}
	}
	if perModel[probeFullModel] != 26 || perModel[probeFlashModel] != 26 {
		t.Errorf("вызовов по моделям: %v", perModel)
	}
	// все вопросы планировщику идут через response_format со схемой «интент — enum из каталога, период — строка»; tools нет нигде
	questionCalls := 0
	for _, c := range calls {
		if c.tools {
			t.Errorf("в запросе tools или tool_choice: %+v", c)
		}
		if c.question == "" {
			continue
		}
		questionCalls++
		props, _ := c.schema["properties"].(map[string]any)
		intent, _ := props["intent"].(map[string]any)
		period, _ := props["period"].(map[string]any)
		var enum []string
		for _, v := range intent["enum"].([]any) {
			enum = append(enum, v.(string))
		}
		if !c.format || strings.Join(enum, ",") != strings.Join(catalogKeys(), ",") || period["type"] != "string" {
			t.Errorf("вопрос %q ушёл без схемы или с неверной: format=%v enum=%v period=%v", c.question, c.format, enum, period)
		}
	}
	if questionCalls != 50 {
		t.Errorf("вопросов планировщику ушло %d, ожидалось 50", questionCalls)
	}

	text := stdout.String()
	for name, want := range map[string]string{
		"план":                 "ПЛАТНЫХ ВЫЗОВОВ РОВНО: 52",
		"tools не проверяются": "(а) tools: не проверялись",
		"формат полной":        "(а) response_format json_schema (все 25 вопросов): принят (ответ API 200), но ответ не всегда чистый JSON: строго 23 из 25, после вырезания из разметки 24 из 25",
		"формат flash":         "(а) response_format json_schema (все 25 вопросов): ОТКЛОНЕНО в 1 из 25 вопросов (HTTP 400",
		"заголовок":            "ПРИНЯТ (ответ API 200, без ошибки)",
		"строго полной":        "валидный JSON строго (весь ответ — объект): 23 из 25 (92%)",
		"мягко полной":         "валидный JSON после вырезания из разметки: 24 из 25 (96%)",
		"интент полной":        "верный интент: 23 из 25 (92%)",
		"период":               "верный период (где он ожидался): 7 из 7 (100%)",
		"строго flash":         "валидный JSON строго (весь ответ — объект): 24 из 25 (96%)",
		"задержка":             "задержка ответа: p50",
		"выполнено":            "Платных вызовов выполнено: 52 из потолка 60",
		"совет полной":         "по виду «совет»: верный интент 1 из 1 (100%)",
		"кредит полной":        "по виду «кредит»: верный интент 1 из 2 (50%)",
		"прогноз полной":       "по виду «прогноз»: верный интент 3 из 3 (100%)",
		"что если":             "по виду «что если»: верный интент 2 из 2 (100%)",
		"лишний период":        "лишний период у интента без периода отброшен кодом (интент при этом верный): 1 из 25 (4%)",
		"путь в плане":         "результат будет записан в " + out,
		"путь результата":      "результат: " + out,
	} {
		if !strings.Contains(text, want) {
			t.Errorf("%s: на экране нет %q\n%s", name, want, text)
		}
	}
	// в файле — разбор по вопросам и сырые ответы модели
	for _, want := range []string{"## aliceai-llm-flash", "НЕВАЛИДНЫЙ JSON", "НЕВЕРНЫЙ интент (receivables_total, ожидался receivables_overdue)", "ответ модели: Я бы не советовал", "лишний период «this_month» у интента balance_runway отброшен"} {
		if !strings.Contains(string(file), want) {
			t.Errorf("в файле нет %q", want)
		}
	}
	// ключ, каталог и адреса моделей нигде не печатаются, в том числе в тексте ошибки API
	for name, content := range map[string]string{"экран": text, "stderr": stderr.String(), "файл": string(file)} {
		for _, secret := range []string{key, project, "gpt://" + project} {
			if strings.Contains(content, secret) {
				t.Errorf("%s: напечатан секрет %q", name, secret)
			}
		}
	}
	if !strings.Contains(string(file), "gpt://[каталог]/") && !strings.Contains(string(file), "[скрыто]") {
		t.Error("ошибка API с секретами напечатана без пометок очистки")
	}
}

// Результат за сегодня уже есть: он не перезаписывается и не пересоздаётся, новый идёт под следующим именем, и об этом сказано
// в плане до платных вызовов.
func TestChatProbeNeverOverwritesTodaysResult(t *testing.T) {
	f := &fakeChat{}
	fake := httptest.NewServer(f.handler(t))
	defer fake.Close()
	setupChatEnv(t, fake)
	home := t.TempDir()
	if err := os.MkdirAll(filepath.Join(home, "Desktop"), 0o700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("HOME", home)
	first := filepath.Join(home, "Desktop", "chat_probe_"+time.Now().Format("20060102")+".txt")
	if err := os.WriteFile(first, []byte("старый результат"), 0o600); err != nil {
		t.Fatal(err)
	}
	var stdout, stderr bytes.Buffer
	if rc := run([]string{"-chat-probe", "-yes"}, strings.NewReader(""), &stdout, &stderr); rc != 0 {
		t.Fatalf("код %d: %s", rc, stderr.String())
	}
	second := strings.TrimSuffix(first, ".txt") + "_2.txt"
	if data, _ := os.ReadFile(first); string(data) != "старый результат" {
		t.Errorf("старый результат изменён: %q", data)
	}
	if data, _ := os.ReadFile(second); !strings.Contains(string(data), "=== ИТОГ") {
		t.Errorf("новый результат не записан в %s", second)
	}
	text := stdout.String()
	plan := strings.Index(text, "результат будет записан в "+second+" (прежнее имя занято")
	firstCall := strings.Index(text, "=== ИТОГ")
	if plan < 0 || firstCall < 0 || plan > firstCall {
		t.Errorf("в плане нет имени файла или оно названо после прогона:\n%s", text)
	}

	// третий запуск идёт под _3
	stdout.Reset()
	if rc := run([]string{"-chat-probe", "-yes"}, strings.NewReader(""), &stdout, &stderr); rc != 0 {
		t.Fatalf("код %d: %s", rc, stderr.String())
	}
	if _, err := os.Stat(strings.TrimSuffix(first, ".txt") + "_3.txt"); err != nil {
		t.Errorf("третий запуск не создал _3: %v", err)
	}
}

// Все имена заняты: остановка с кодом 2 до подтверждения и до единого платного вызова.
func TestChatProbeStopsBeforeAnyCallWhenAllResultNamesAreTaken(t *testing.T) {
	f := &fakeChat{}
	fake := httptest.NewServer(f.handler(t))
	defer fake.Close()
	setupChatEnv(t, fake)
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
	var stdout, stderr bytes.Buffer
	rc := run([]string{"-chat-probe", "-yes", "-out", path}, strings.NewReader(""), &stdout, &stderr)
	f.mu.Lock()
	n := len(f.calls)
	f.mu.Unlock()
	if rc != 2 || n != 0 || !strings.Contains(stderr.String(), "заняты") || strings.Contains(stdout.String(), "ПЛАТНЫХ") {
		t.Errorf("код %d, вызовов %d, stderr %q, stdout %q", rc, n, stderr.String(), stdout.String())
	}
}

func TestChatProbeReportsARejectedLoggingHeader(t *testing.T) {
	f := &fakeChat{rejectLogHd: true}
	fake := httptest.NewServer(f.handler(t))
	defer fake.Close()
	setupChatEnv(t, fake)
	var stdout, stderr bytes.Buffer
	rc := run([]string{"-chat-probe", "-yes", "-out", filepath.Join(t.TempDir(), "p.txt")}, strings.NewReader(""), &stdout, &stderr)
	if rc != 0 || strings.Count(stdout.String(), "ОТКЛОНЁН (HTTP 400: ") != 2 || strings.Contains(stdout.String(), "ПРИНЯТ") {
		t.Errorf("код %d\n%s", rc, stdout.String())
	}
}

func TestChatProbeNeedsConfirmationAndNeverExceedsTheCap(t *testing.T) {
	f := &fakeChat{}
	fake := httptest.NewServer(f.handler(t))
	defer fake.Close()
	setupChatEnv(t, fake)
	dir := t.TempDir()
	for name, tc := range map[string]struct {
		args  []string
		stdin string
		rc    int
	}{
		"нет подтверждения":        {[]string{"-chat-probe", "-out", filepath.Join(dir, "a.txt")}, "n\n", 0},
		"пустой ввод":              {[]string{"-chat-probe", "-out", filepath.Join(dir, "b.txt")}, "", 0},
		"потолок больше 60":        {[]string{"-chat-probe", "-max-calls", "61", "-yes", "-out", filepath.Join(dir, "c.txt")}, "", 2},
		"потолок меньше плана":     {[]string{"-chat-probe", "-max-calls", "51", "-yes", "-out", filepath.Join(dir, "d.txt")}, "", 2},
		"потолок 120 из основного": {[]string{"-chat-probe", "-max-calls", "120", "-yes", "-out", filepath.Join(dir, "e.txt")}, "", 2},
	} {
		var stdout, stderr bytes.Buffer
		if rc := run(tc.args, strings.NewReader(tc.stdin), &stdout, &stderr); rc != tc.rc {
			t.Errorf("%s: код %d, ожидался %d (%s)", name, rc, tc.rc, stderr.String())
		}
	}
	f.mu.Lock()
	n := len(f.calls)
	f.mu.Unlock()
	if n != 0 {
		t.Errorf("к модели ушло %d вызовов без подтверждения или при неверном потолке", n)
	}

	// потолок ровно по плану: вызовов ровно 52
	var stdout, stderr bytes.Buffer
	if rc := run([]string{"-chat-probe", "-max-calls", "52", "-yes", "-out", filepath.Join(dir, "f.txt")}, strings.NewReader(""), &stdout, &stderr); rc != 0 {
		t.Fatalf("%d %s", rc, stderr.String())
	}
	f.mu.Lock()
	n = len(f.calls)
	f.mu.Unlock()
	if n != 52 {
		t.Errorf("при потолке 52 вызовов %d", n)
	}
}

// Бюджет режет вызовы изнутри: даже при ошибке в плане сверх потолка запросы не уходят.
func TestModelCallStopsWhenTheBudgetIsSpent(t *testing.T) {
	f := &fakeChat{}
	fake := httptest.NewServer(f.handler(t))
	defer fake.Close()
	setupChatEnv(t, fake)
	var out bytes.Buffer
	models, err := newProbeModels(testLLMConfig(fake.URL))
	if err != nil {
		t.Fatal(err)
	}
	b := &budget{max: 7}
	results := runChatProbe(t.Context(), &out, models, b)
	f.mu.Lock()
	n := len(f.calls)
	f.mu.Unlock()
	if n != 7 || b.count() != 7 || len(results) != 2 {
		t.Errorf("вызовов %d, записано %d, моделей в результате %d при бюджете 7", n, b.count(), len(results))
	}
	if !regexp.MustCompile(`сбой вызова: cap`).MatchString(out.String()) {
		t.Errorf("исчерпанный бюджет в результате не отмечен:\n%s", out.String())
	}
	_ = io.Discard
}

func testLLMConfig(baseURL string) config.LLMConfig {
	return config.LLMConfig{
		Provider: "openai_compat", APIKey: "ключ-проверки-CHAT-0123456789abcdef", BaseURL: baseURL,
		Model: "gpt://b1gfakechatfolder987/aliceai-llm", Project: "b1gfakechatfolder987", Timeout: 5 * time.Second,
	}
}

// Доля верных периодов считается только там, где период ожидался, и по периоду, а не только по интенту.
func TestSummaryScoresThePeriodAndTheIntentSeparately(t *testing.T) {
	mk := func(q probeQuestion, content string) questionOutcome {
		return questionOutcome{q: q, call: callOutcome{Status: 200, Content: content, Took: time.Second}, check: checkPlan(content)}
	}
	withPeriod := probeQuestion{category: "продолжение", text: "а за прошлый месяц?", intent: "expenses_total", period: "last_month"}
	without := probeQuestion{category: "обычный", text: "Как дела?", intent: "overview"}
	res := []modelResult{{name: "m", questions: []questionOutcome{
		mk(withPeriod, `{"intent":"expenses_total","period":"this_month"}`), // интент верный, период нет
		mk(without, `{"intent":"overview","period":""}`),
		mk(without, `{"intent":"advice","period":""}`), // интент неверный
	}}}
	var out bytes.Buffer
	summarizeChat(&out, res, 3, 60)
	text := out.String()
	for _, want := range []string{"верный интент: 2 из 3 (67%)", "верный период (где он ожидался): 0 из 1 (0%)", "по виду «продолжение»: верный интент 1 из 1", "по виду «обычный»: верный интент 1 из 2"} {
		if !strings.Contains(text, want) {
			t.Errorf("в итоге нет %q:\n%s", want, text)
		}
	}
}

func TestDefaultResultNamesUseThePrefixAndTodaysDate(t *testing.T) {
	home := t.TempDir()
	if err := os.MkdirAll(filepath.Join(home, "Desktop"), 0o700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("HOME", home)
	for _, prefix := range []string{"ask_live_", "chat_probe_"} {
		f, path, err := openOutput("", prefix)
		if err != nil {
			t.Fatal(err)
		}
		f.Close()
		want := filepath.Join(home, "Desktop", prefix+time.Now().Format("20060102")+".txt")
		if path != want {
			t.Errorf("путь %q, ожидался %q", path, want)
		}
	}
}

func TestPercentileOnOddSizesRoundsTheRankUp(t *testing.T) {
	var d []time.Duration
	for i := 1; i <= 7; i++ {
		d = append(d, time.Duration(i)*time.Second)
	}
	if got := percentile(d, 0.5); got != 4*time.Second {
		t.Errorf("p50 из 7 = %v, ожидалось 4s (ранг ceil(3,5) = 4)", got)
	}
	if got := percentile(d, 0.95); got != 7*time.Second {
		t.Errorf("p95 из 7 = %v, ожидалось 7s", got)
	}
	if got := percentile(d[:3], 0.95); got != 3*time.Second {
		t.Errorf("p95 из 3 = %v, ожидалось 3s", got)
	}
}

// Без -out результат пробы идёт в ~/Desktop/chat_probe_<дата>.txt (а не в файл основного прогона).
func TestChatProbeDefaultResultFileName(t *testing.T) {
	f := &fakeChat{}
	fake := httptest.NewServer(f.handler(t))
	defer fake.Close()
	setupChatEnv(t, fake)
	home := t.TempDir()
	if err := os.MkdirAll(filepath.Join(home, "Desktop"), 0o700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("HOME", home)
	var stdout, stderr bytes.Buffer
	if rc := run([]string{"-chat-probe", "-yes"}, strings.NewReader(""), &stdout, &stderr); rc != 0 {
		t.Fatalf("%d %s", rc, stderr.String())
	}
	want := filepath.Join(home, "Desktop", "chat_probe_"+time.Now().Format("20060102")+".txt")
	if _, err := os.Stat(want); err != nil {
		t.Errorf("нет файла %s: %v", want, err)
	}
	if !strings.Contains(stdout.String(), "результат: "+want) {
		t.Errorf("на экране не указан путь результата")
	}
}
