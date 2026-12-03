// Command asklive — живая проверка ответов модели по /ask и ежедневной находке на демо-данных.
//
// Запускается человеком через backend/tools/asklive/run.sh (там же проверка выходных файлов на ключ). Платные вызовы
// модели: перед стартом печатается план и грубая оценка, нужно подтверждение (y), число вызовов жёстко ограничено
// (-max-calls). Ключ берётся только из backend/.env (config.Load), нигде не печатается: ни на экран, ни в файл.
//
// Что делает:
//  1. Сквозной прогон на демо-клиенте: карточка «Обзора» и /ask по шести отчётам (balance, receivables, payables, deadlines,
//     expenses и profit за три периода), несколько раундов; в каждом раунде новый Narrator (кэш формулировок пуст), поэтому
//     повторы показывают разброс ответов модели. Дедлайн модели как в бою (-deadline, 5 с). Данные читаются только на
//     чтение, сервер и токены не нужны: вызываются те же insights.Evaluate, Narrator.Card и Narrator.Ask, что и в хендлерах.
//  2. Пробы фраз мимо Narrator (кэша нет, дедлайн -probe-deadline): «статья расходов исчезла», «дебитор больше 30 дней»,
//     «дебитор больше 60 дней», рост и снижение статьи. Нужны для решений по хвостам: TemplateOnly исчезнувшей статьи,
//     повторы «дней дней», склонение имени контрагента после предлога, слова направления «падают/убывают».
//
// Режим --chat-probe (этап 0 чата «Спросить у ИИ», chatprobe.go): без базы и без данных клиента проверяет на aliceai-llm и
// aliceai-llm-flash, как отвечает планировщик на вопросы через response_format json_schema (tools не проверяются: не работают) и
// принимается ли заголовок x-data-logging-enabled: false. Платных вызовов ровно 52 (потолок не больше 60). Занятое имя файла
// результата не перезаписывается: берётся следующее (_2, _3 …).
//
// В результат (файл и экран): на каждый вызов — вопрос, источник ответа, причина отказа проверки, задержка, ответ модели;
// в итоге — доля ответов модели против шаблона по каждому отчёту, причины отказов, повторы-огрехи, медиана и максимум задержки.
package main

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/config"
	"assistant-backend/internal/db"
	"assistant-backend/internal/format"
	"assistant-backend/internal/insights"
	"assistant-backend/internal/llm"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

type options struct {
	rounds        int
	maxCalls      int
	yes           bool
	ping          bool
	chatProbe     bool
	toolsProbe    bool
	chatEval      bool
	maxCallsSet   bool
	out           string
	deadline      time.Duration
	probeDeadline time.Duration
	probeScale    float64
	pricePer1K    float64
}

// progress — по точке на каждый выполненный запрос или пробу (на экран; в файл результата не пишется).
var progress io.Writer = io.Discard

func main() { os.Exit(run(os.Args[1:], os.Stdin, os.Stdout, os.Stderr)) }

func run(args []string, in io.Reader, stdout, stderr io.Writer) int {
	opt, err := parseOptions(args)
	if err != nil {
		fmt.Fprintln(stderr, "ошибка:", err)
		return 2
	}
	cfg, err := config.Load()
	if err != nil {
		fmt.Fprintln(stderr, "конфигурация:", err) // текст ошибки Load не содержит значений
		return 1
	}
	client, err := llm.FromConfig(cfg.LLM)
	if err != nil {
		fmt.Fprintln(stderr, "LLM:", err)
		return 1
	}
	if client == nil {
		fmt.Fprintln(stderr, "LLM выключена (нет ключа или провайдер none в backend/.env): проверять нечего")
		return 1
	}
	if opt.chatProbe {
		return runChatProbeMode(opt, cfg.LLM, in, stdout, stderr)
	}
	if opt.toolsProbe {
		return runToolsProbeMode(opt, cfg.LLM, in, stdout, stderr)
	}
	if opt.chatEval {
		return runChatEvalMode(opt, cfg, in, stdout, stderr)
	}
	rec := &recorder{inner: client, max: opt.maxCalls}
	log.SetOutput(io.Discard) // Narrator пишет в журнал причины сам; здесь они в файле результата
	progress = stdout

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	if opt.ping {
		return ping(ctx, rec, stdout)
	}

	gdb, err := db.Connect(cfg.DatabaseDSN)
	if err != nil {
		fmt.Fprintln(stderr, "не удалось подключиться к базе")
		return 1
	}
	clientID, err := demoClient(gdb)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}

	plan := buildPlan(opt)
	printPlan(stdout, opt, plan, modelLabel(cfg.LLM))
	if plan.maxCalls > opt.maxCalls {
		fmt.Fprintf(stderr, "потолок вызовов %d меньше плана %d: увеличьте -max-calls или уменьшите -rounds\n", opt.maxCalls, plan.maxCalls)
		return 2
	}
	if !opt.yes && !confirm(in, stdout) {
		fmt.Fprintln(stdout, "отменено, вызовов модели не было")
		return 0
	}

	outFile, outPath, err := openOutput(opt.out, "ask_live_")
	if err != nil {
		fmt.Fprintln(stderr, "не удалось создать файл результата:", err)
		return 1
	}
	defer outFile.Close()
	w := io.MultiWriter(stdout, outFile)
	fileOnly := outFile

	res := &results{}
	fmt.Fprintf(fileOnly, "# ask_live %s, модель %s, раундов %d, потолок вызовов %d\n", time.Now().Format("2006-01-02 15:04:05"), modelLabel(cfg.LLM), opt.rounds, opt.maxCalls)
	svc := &reports.Service{DB: gdb}
	runEndToEnd(ctx, fileOnly, res, rec, svc, clientID, opt)
	runProbes(ctx, fileOnly, res, rec, opt)
	res.calls = rec.snapshot()
	fmt.Fprintln(stdout)
	summarize(w, res, opt, plan)
	fmt.Fprintf(stdout, "\nрезультат: %s\n", outPath)
	if ctx.Err() != nil {
		fmt.Fprintln(stdout, "прервано: итог по тому, что успело выполниться")
	}
	return 0
}

func parseOptions(args []string) (options, error) {
	o := options{rounds: 3, maxCalls: 120, deadline: 5 * time.Second, probeDeadline: 20 * time.Second, probeScale: 1, pricePer1K: 1.0}
	for i := 0; i < len(args); i++ {
		next := func() string {
			if i+1 >= len(args) {
				return ""
			}
			i++
			return args[i]
		}
		switch args[i] {
		case "-yes", "--yes":
			o.yes = true
		case "-ping", "--ping":
			o.ping = true
		case "-rounds", "--rounds":
			fmt.Sscan(next(), &o.rounds)
		case "-max-calls", "--max-calls":
			fmt.Sscan(next(), &o.maxCalls)
			o.maxCallsSet = true
		case "-chat-probe", "--chat-probe":
			o.chatProbe = true
		case "-tools-probe", "--tools-probe":
			o.toolsProbe = true
		case "-chat-eval", "--chat-eval":
			o.chatEval = true
		case "-out", "--out":
			o.out = next()
		case "-deadline", "--deadline":
			d, err := time.ParseDuration(next())
			if err != nil {
				return o, errors.New("-deadline: неверная длительность")
			}
			o.deadline = d
		case "-probe-deadline", "--probe-deadline":
			d, err := time.ParseDuration(next())
			if err != nil {
				return o, errors.New("-probe-deadline: неверная длительность")
			}
			o.probeDeadline = d
		case "-probe-scale", "--probe-scale":
			fmt.Sscan(next(), &o.probeScale)
		case "-price-per-1k", "--price-per-1k":
			fmt.Sscan(next(), &o.pricePer1K)
		default:
			return o, fmt.Errorf("неизвестный аргумент %q", args[i])
		}
	}
	if o.rounds < 1 || o.rounds > 20 || o.maxCalls < 1 || o.probeScale < 0 || o.probeScale > 5 || o.deadline <= 0 || o.probeDeadline <= 0 {
		return o, errors.New("значения вне допустимых пределов (раундов 1–20, probe-scale 0–5, потолок вызовов > 0)")
	}
	return o, nil
}

// --- запись вызовов модели ---

type callRecord struct {
	at      time.Time
	took    time.Duration
	raw     string
	errKind string // пусто, если ответ получен
}

// recorder — обёртка над клиентом модели: считает вызовы (потолок -max-calls), хранит задержку, сырой ответ и вид ошибки.
// Тексты ошибок клиента не хранятся: только вид из закрытого списка.
type recorder struct {
	inner insights.Formulator
	max   int

	mu    sync.Mutex
	calls []callRecord
}

var errCap = errors.New("asklive: достигнут потолок вызовов")

func (r *recorder) Formulate(ctx context.Context, req insights.LLMRequest) (string, error) {
	r.mu.Lock()
	if len(r.calls) >= r.max {
		r.mu.Unlock()
		return "", errCap
	}
	idx := len(r.calls)
	r.calls = append(r.calls, callRecord{at: time.Now()})
	r.mu.Unlock()

	started := time.Now()
	out, err := r.inner.Formulate(ctx, req)
	rec := callRecord{at: started, took: time.Since(started), raw: out, errKind: errKind(err)}
	r.mu.Lock()
	r.calls[idx] = rec
	r.mu.Unlock()
	return out, err
}

func (r *recorder) count() int {
	r.mu.Lock()
	defer r.mu.Unlock()
	return len(r.calls)
}

func (r *recorder) since(n int) []callRecord {
	r.mu.Lock()
	defer r.mu.Unlock()
	return append([]callRecord(nil), r.calls[n:]...)
}

func (r *recorder) snapshot() []callRecord { return r.since(0) }

func errKind(err error) string {
	var se *llm.StatusError
	switch {
	case err == nil:
		return ""
	case errors.Is(err, llm.ErrAuth):
		return "auth(401/403)"
	case errors.Is(err, llm.ErrTimeout):
		return "timeout"
	case errors.Is(err, llm.ErrCanceled):
		return "canceled"
	case errors.Is(err, llm.ErrNetwork):
		return "network"
	case errors.As(err, &se):
		return fmt.Sprintf("status_%d", se.Status)
	case errors.Is(err, errCap):
		return "cap"
	}
	return "other"
}

func ping(ctx context.Context, rec *recorder, out io.Writer) int {
	p := insights.PhraseFor(overdueFlag(insights.TierOver60, 62))
	req := insights.BuildRequest(p.Meaning, p.Template, p.Anchors)
	started := time.Now()
	text, err := rec.Formulate(ctx, req)
	_ = text
	if err != nil {
		fmt.Fprintf(out, "ping: ошибка вида %s за %v\n", errKind(err), time.Since(started).Round(time.Millisecond))
		return 1
	}
	fmt.Fprintf(out, "ping: ответ получен за %v (1 платный вызов)\n", time.Since(started).Round(time.Millisecond))
	return 0
}

// --- план ---

type asked struct {
	report insights.AskReport
	period string
}

var askPlan = []asked{
	{insights.ReportBalance, ""},
	{insights.ReportReceivables, ""},
	{insights.ReportPayables, ""},
	{insights.ReportDeadlines, ""},
	{insights.ReportExpenses, "this_month"},
	{insights.ReportExpenses, "last_month"},
	{insights.ReportExpenses, "2025-10"},
	{insights.ReportProfit, "this_month"},
	{insights.ReportProfit, "last_month"},
	{insights.ReportProfit, "2026-01"},
}

type plannedProbe struct {
	name    string
	phrase  insights.Phrase
	repeats int
}

type plan struct {
	e2eRequests int
	probes      []plannedProbe
	maxCalls    int // верхняя граница платных вызовов
	tokens      int
}

func buildPlan(opt options) plan {
	p := plan{e2eRequests: opt.rounds * (1 + len(askPlan))}
	p.probes = probes(opt.probeScale)
	calls := p.e2eRequests
	for _, pr := range p.probes {
		calls += pr.repeats
	}
	p.maxCalls = calls
	// Грубая оценка токенов: запрос по длине настоящего запроса (≈2,5 знака кириллицы на токен), ответ до 80 токенов.
	sample := insights.PhraseFor(overdueFlag(insights.TierOver60, 62))
	req := insights.BuildRequest(sample.Meaning, sample.Template, sample.Anchors)
	perCall := int(float64(len([]rune(req.System+req.User)))/2.5) + 80
	p.tokens = perCall * calls
	return p
}

func printPlan(w io.Writer, opt options, p plan, model string) {
	fmt.Fprintln(w, "=== Живая проверка ответов модели по /ask (демо-клиент)")
	fmt.Fprintf(w, "модель: %s\n", model)
	fmt.Fprintf(w, "сквозной прогон: %d раунд(а) × (карточка + %d запросов /ask) = %d запросов; вызов модели делает только тот, у кого первая находка не из шаблона и нет кэша\n", opt.rounds, len(askPlan), p.e2eRequests)
	fmt.Fprintf(w, "пробы фраз мимо Narrator: %d вызовов\n", p.maxCalls-p.e2eRequests)
	fmt.Fprintf(w, "ПЛАТНЫХ ВЫЗОВОВ НЕ БОЛЬШЕ: %d (потолок -max-calls %d; сверх потолка вызовы не уходят)\n", p.maxCalls, opt.maxCalls)
	fmt.Fprintf(w, "оценка токенов сверху: ≈ %d; при ориентире %.2f ₽ за 1000 токенов ≈ %.1f ₽ (ориентир, не тариф: сверьте со счётом в консоли Yandex Cloud)\n",
		p.tokens, opt.pricePer1K, float64(p.tokens)/1000*opt.pricePer1K)
}

func confirm(in io.Reader, out io.Writer) bool {
	fmt.Fprint(out, "Продолжить и тратить платные вызовы? [y/N] ")
	line, _ := bufio.NewReader(in).ReadString('\n')
	ans := strings.ToLower(strings.TrimSpace(line))
	return ans == "y" || ans == "yes" || ans == "д" || ans == "да"
}

// modelLabel — имя модели без идентификатора каталога (он считается секретом): после последней «/».
func modelLabel(c config.LLMConfig) string {
	m := c.Model
	if i := strings.LastIndex(m, "/"); i >= 0 {
		m = m[i+1:]
	}
	return m
}

func demoClient(gdb *gorm.DB) (uuid.UUID, error) {
	var found []models.Client
	if err := gdb.Where("name LIKE ?", "%Тёплый Дом%").Limit(2).Find(&found).Error; err != nil {
		return uuid.Nil, errors.New("не удалось прочитать клиента из базы")
	}
	if len(found) != 1 {
		return uuid.Nil, fmt.Errorf("демо-клиент (Тёплый Дом) найден в количестве %d, ожидался один: выполните seeddemo", len(found))
	}
	return found[0].ID, nil
}

// maxOutputSuffix — сколько файлов результата с одним именем можно завести за день (_2 … _99), дальше остановка.
const maxOutputSuffix = 99

// resolveOutputPath выбирает имя файла результата, не создавая его. Имя по умолчанию Desktop/<prefix><дата>.txt; занятое имя
// (своё или заданное через -out) никогда не перезаписывается: берётся следующее свободное <имя>_2.txt, _3 … до _99, после чего
// ошибка с понятным текстом. renamed — имя занято, взято следующее.
func resolveOutputPath(path, prefix string) (resolved string, renamed bool, err error) {
	if path == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", false, err
		}
		path = filepath.Join(home, "Desktop", prefix+time.Now().Format("20060102")+".txt")
	}
	exists := func(p string) bool { _, err := os.Lstat(p); return err == nil }
	if !exists(path) {
		return path, false, nil
	}
	base := strings.TrimSuffix(path, ".txt")
	for n := 2; n <= maxOutputSuffix; n++ {
		if candidate := fmt.Sprintf("%s_%d.txt", base, n); !exists(candidate) {
			return candidate, true, nil
		}
	}
	return "", false, fmt.Errorf("файл %s и его варианты до _%d уже заняты: удалите лишние результаты или задайте другое имя через -out", path, maxOutputSuffix)
}

// openOutput создаёт файл результата (права 600) под именем из resolveOutputPath; существующий файл не трогается.
func openOutput(path, prefix string) (*os.File, string, error) {
	resolved, _, err := resolveOutputPath(path, prefix)
	if err != nil {
		return nil, "", err
	}
	f, err := os.OpenFile(resolved, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return nil, "", fmt.Errorf("не удалось создать %s (файл занят другим запуском?): %w", resolved, err)
	}
	return f, resolved, nil
}

// --- результаты ---

type requestResult struct {
	round     int
	kind      string // card или ask
	report    string
	period    string
	status    string
	source    string
	text      string
	calls     []callRecord
	rejects   []string // строки llm_reject
	total     time.Duration
	err       string
	stutter   bool
	hasFinal  bool
	findings  int
	cacheHit  bool
	modelUsed bool
}

type probeResult struct {
	name     string
	i        int
	raw      string
	errKind  string
	took     time.Duration
	reason   string // причина отказа проверки, пусто — принят
	accepted string // принятый текст после подстановки
	flags    []string
}

type results struct {
	requests []requestResult
	probes   []probeResult
	calls    []callRecord
}

// --- сквозной прогон ---

func runEndToEnd(ctx context.Context, out io.Writer, res *results, rec *recorder, svc *reports.Service, clientID uuid.UUID, opt options) {
	fmt.Fprintln(out, "\n## Сквозной прогон")
	for round := 1; round <= opt.rounds && ctx.Err() == nil; round++ {
		narrator := insights.NewNarrator(rec) // новый кэш: каждый раунд заново спрашивает модель
		r := requestResult{round: round, kind: "card", report: "daily-insight"}
		res.add(out, askCard(ctx, narrator, rec, svc, clientID, opt.deadline, r))
		for _, a := range askPlan {
			if ctx.Err() != nil {
				return
			}
			res.add(out, askOne(ctx, narrator, rec, svc, clientID, opt.deadline, requestResult{round: round, kind: "ask", report: string(a.report), period: a.period}, a))
		}
	}
}

func (res *results) add(out io.Writer, r requestResult) {
	res.requests = append(res.requests, r)
	writeRequest(out, r)
	fmt.Fprint(progress, ".")
}

func askCard(ctx context.Context, n *insights.Narrator, rec *recorder, svc *reports.Service, id uuid.UUID, deadline time.Duration, r requestResult) requestResult {
	started := time.Now()
	before := rec.count()
	ctx, rl := insights.WithRejectLog(ctx)
	ev, err := insights.Evaluate(ctx, svc, id)
	if err != nil {
		r.err = "ошибка отчётов"
		r.total = time.Since(started)
		return r
	}
	mctx, cancel := context.WithTimeout(ctx, deadline)
	card := n.Card(mctx, ev)
	cancel()
	r.status, r.source, r.text = string(card.Status), string(card.Source), card.Main
	r.hasFinal = true
	return finish(r, rec, before, rl, started)
}

func askOne(ctx context.Context, n *insights.Narrator, rec *recorder, svc *reports.Service, id uuid.UUID, deadline time.Duration, r requestResult, a asked) requestResult {
	started := time.Now()
	before := rec.count()
	ctx, rl := insights.WithRejectLog(ctx)
	ans, err := n.Ask(ctx, svc, id, a.report, a.period, deadline)
	if err != nil {
		r.err = "ошибка ответа"
		if errors.Is(err, reports.ErrInvalidPeriod) {
			r.err = "период отвергнут отчётом"
		}
		r.total = time.Since(started)
		return finish(r, rec, before, rl, started)
	}
	r.status, r.source = string(ans.Status), string(ans.Source)
	var parts []string
	for _, f := range ans.Findings {
		parts = append(parts, string(f.Kind)+": "+f.Text)
	}
	r.text = strings.Join(parts, " | ")
	r.findings = len(ans.Findings)
	r.hasFinal = true
	return finish(r, rec, before, rl, started)
}

func finish(r requestResult, rec *recorder, before int, rl *insights.RejectLog, started time.Time) requestResult {
	r.calls = rec.since(before)
	r.rejects = rl.Lines()
	r.total = time.Since(started)
	r.modelUsed = len(r.calls) > 0
	r.cacheHit = r.source == "llm" && !r.modelUsed
	r.stutter = hasStutter(r.text)
	return r
}

// hasStutter — в тексте два одинаковых слова подряд («35 дней дней», «тыс. тыс.»); слова сравниваются без регистра и точки.
func hasStutter(text string) bool {
	words := strings.Fields(strings.ToLower(text))
	for i := 1; i < len(words); i++ {
		a := strings.Trim(words[i-1], ".,;:!?—-«»()")
		b := strings.Trim(words[i], ".,;:!?—-«»()")
		if len([]rune(a)) >= 2 && a == b {
			return true
		}
	}
	return false
}

func writeRequest(out io.Writer, r requestResult) {
	q := fmt.Sprintf("%s report=%s", r.kind, r.report)
	if r.period != "" {
		q += " period=" + r.period
	}
	src := r.source
	switch {
	case r.err != "":
		src = "ошибка: " + r.err
	case r.cacheHit:
		src = "llm(кэш раунда)"
	}
	fmt.Fprintf(out, "\n[раунд %d] %s | статус=%s источник=%s | задержка запроса=%v\n", r.round, q, orDash(r.status), orDash(src), r.total.Round(time.Millisecond))
	if r.text != "" {
		fmt.Fprintf(out, "  ответ: %s\n", r.text)
	}
	for i, c := range r.calls {
		kind := "ответ получен"
		if c.errKind != "" {
			kind = "сбой вызова: " + c.errKind
		}
		fmt.Fprintf(out, "  вызов модели %d: %s, %v\n", i+1, kind, c.took.Round(time.Millisecond))
		if c.raw != "" {
			fmt.Fprintf(out, "  ответ модели: %s\n", oneLine(c.raw))
		}
	}
	for _, line := range r.rejects {
		fmt.Fprintf(out, "  отказ проверки: %s\n", line)
	}
	if r.stutter {
		fmt.Fprintln(out, "  ОГРЕХ: в тексте ответа повтор слова подряд")
	}
}

func orDash(s string) string {
	if s == "" {
		return "—"
	}
	return s
}

func oneLine(s string) string { return strings.Join(strings.Fields(s), " ") }

// --- пробы фраз ---

func ptrInt(n int) *int { return &n }

func overdueFlag(tier insights.Tier, days int) insights.Flag {
	return insights.NewFlag(insights.RuleReceivableOverdue, tier, "ООО «Тест»", 1,
		insights.ReceivableOverdueFacts{AmountKopecks: 64_000_000, MaxDaysOverdue: days, InvoicesCount: 1})
}

func categoryFlag(tier insights.Tier, facts insights.CategoryChangeFacts) insights.Flag {
	facts.Kind = format.KindRent
	return insights.NewFlag(insights.RuleCategoryChange, tier, "Аренда", 1, facts)
}

func scaled(n int, k float64) int {
	v := int(float64(n)*k + 0.5)
	if v < 0 {
		return 0
	}
	return v
}

func probes(scale float64) []plannedProbe {
	notTemplateOnly := func(p insights.Phrase) insights.Phrase { p.TemplateOnly = false; return p }
	return []plannedProbe{
		{"статья расходов исчезла (в коде TemplateOnly)", notTemplateOnly(insights.PhraseFor(categoryFlag(insights.TierSpike, insights.CategoryChangeFacts{PreviousKopecks: 5_000_000, Gone: true}))), scaled(20, scale)},
		{"дебитор больше 30 дней (в коде TemplateOnly)", notTemplateOnly(insights.PhraseFor(overdueFlag(insights.TierOver30, 35))), scaled(16, scale)},
		{"дебитор больше 60 дней", notTemplateOnly(insights.PhraseFor(overdueFlag(insights.TierOver60, 62))), scaled(8, scale)},
		{"категория: рост", notTemplateOnly(insights.PhraseFor(categoryFlag(insights.TierChange, insights.CategoryChangeFacts{CurrentKopecks: 13_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(3000)}))), scaled(12, scale)},
		{"категория: снижение", notTemplateOnly(insights.PhraseFor(categoryFlag(insights.TierChange, insights.CategoryChangeFacts{CurrentKopecks: 7_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(-3000)}))), scaled(12, scale)},
	}
}

var (
	prepositionRe = regexp.MustCompile(`(?i)(?:^|[^\p{L}])(от|у|для|с|со|по|на|к|ко|о|об|из|за|перед|после|без|до|при|про|над|под)\s+\{counterparty\}`)
	upEscapeRe    = regexp.MustCompile(`(?i)пада|убыва|убыл|уменьш|сокращ|сниж`)
	downEscapeRe  = regexp.MustCompile(`(?i)раст|рос[тл]|выро|увелич|возраст|подорож`)
)

func runProbes(ctx context.Context, out io.Writer, res *results, rec *recorder, opt options) {
	fmt.Fprintln(out, "\n## Пробы фраз мимо Narrator (кэша нет, платные вызовы)")
	for _, pr := range probes(opt.probeScale) {
		fmt.Fprintf(out, "\n### %s ×%d\n", pr.name, pr.repeats)
		req := insights.BuildRequest(pr.phrase.Meaning, pr.phrase.Template, pr.phrase.Anchors)
		for i := 1; i <= pr.repeats && ctx.Err() == nil; i++ {
			pctx, cancel := context.WithTimeout(ctx, opt.probeDeadline)
			started := time.Now()
			raw, err := rec.Formulate(pctx, req)
			cancel()
			r := probeResult{name: pr.name, i: i, raw: raw, errKind: errKind(err), took: time.Since(started)}
			if err == nil {
				valid, verr := insights.ValidateOutput(raw, pr.phrase)
				if verr != nil {
					var rej insights.Rejection
					if errors.As(verr, &rej) {
						r.reason = string(rej)
					} else {
						r.reason = "other"
					}
				} else {
					r.accepted = substitute(valid, pr.phrase.Values)
				}
				r.flags = analyze(raw, r.accepted, pr.phrase)
			}
			res.probes = append(res.probes, r)
			writeProbe(out, r)
			fmt.Fprint(progress, "+")
		}
	}
}

func substitute(text string, values map[string]string) string {
	for k, v := range values {
		text = strings.ReplaceAll(text, k, v)
	}
	return text
}

// analyze — наблюдения по сырому ответу модели: предлог перед {counterparty}, повтор слова после подстановки и слова
// направления, которых проверка не ловит (только у принятого текста: у отклонённого они ничего не решают).
func analyze(raw, accepted string, p insights.Phrase) []string {
	var flags []string
	if prepositionRe.MatchString(raw) {
		flags = append(flags, "предлог перед {counterparty}")
	}
	if accepted == "" {
		return flags
	}
	if hasStutter(accepted) {
		flags = append(flags, "повтор слова подряд после подстановки")
	}
	switch p.Meaning.Direction {
	case insights.DirectionUp:
		if upEscapeRe.MatchString(strings.ToLower(raw)) {
			flags = append(flags, "принят текст со словами убывания при направлении «вверх»")
		}
	case insights.DirectionDown:
		if downEscapeRe.MatchString(strings.ToLower(raw)) {
			flags = append(flags, "принят текст со словами роста при направлении «вниз»")
		}
	}
	return flags
}

func writeProbe(out io.Writer, r probeResult) {
	status := "принят"
	switch {
	case r.errKind != "":
		status = "сбой вызова: " + r.errKind
	case r.reason != "":
		status = "отказ проверки: " + r.reason
	}
	fmt.Fprintf(out, "  #%d %s, %v\n", r.i, status, r.took.Round(time.Millisecond))
	if r.raw != "" {
		fmt.Fprintf(out, "     ответ модели: %s\n", oneLine(r.raw))
	}
	if r.accepted != "" {
		fmt.Fprintf(out, "     после подстановки: %s\n", oneLine(r.accepted))
	}
	for _, f := range r.flags {
		fmt.Fprintf(out, "     НАБЛЮДЕНИЕ: %s\n", f)
	}
}

// --- итог ---

func summarize(w io.Writer, res *results, opt options, p plan) {
	fmt.Fprintln(w, "\n=== ИТОГ")

	type agg struct{ total, llmN, cache, tmpl, errs, stutter int }
	byReport := map[string]*agg{}
	var order []string
	reasons := map[string]int{}
	var lat, reqLat []time.Duration
	modelCalls, failed := 0, map[string]int{}
	for _, r := range res.requests {
		a := byReport[r.report]
		if a == nil {
			a = &agg{}
			byReport[r.report] = a
			order = append(order, r.report)
		}
		a.total++
		switch {
		case r.err != "":
			a.errs++
		case r.source == "llm" && r.cacheHit:
			a.llmN++
			a.cache++
		case r.source == "llm":
			a.llmN++
		default:
			a.tmpl++
		}
		if r.stutter {
			a.stutter++
		}
		for _, line := range r.rejects {
			reasons["сквозной: "+line]++
		}
		reqLat = append(reqLat, r.total)
	}
	for _, c := range res.calls {
		modelCalls++
		lat = append(lat, c.took)
		if c.errKind != "" {
			failed[c.errKind]++
		}
	}

	fmt.Fprintln(w, "\nДоля ответов модели против шаблона по отчётам (сквозной прогон):")
	for _, rep := range order {
		a := byReport[rep]
		fmt.Fprintf(w, "  %-14s запросов %2d: модель %2d (из них из кэша раунда %d), шаблон %2d, ошибок %d, повторов слова %d\n", rep, a.total, a.llmN, a.cache, a.tmpl, a.errs, a.stutter)
	}

	fmt.Fprintln(w, "\nПробы фраз мимо Narrator:")
	names := probeNames(res)
	topProbeReasons := map[string]int{}
	totalStutterProbes := 0
	for _, n := range names {
		var total, accepted, errs int
		reasonCount := map[string]int{}
		flagCount := map[string]int{}
		unique := map[string]bool{}
		for _, pr := range res.probes {
			if pr.name != n {
				continue
			}
			total++
			switch {
			case pr.errKind != "":
				errs++
			case pr.reason != "":
				reasonCount[pr.reason]++
				topProbeReasons[pr.reason]++
				if pr.reason == "stutter" || pr.reason == "doubled_unit" {
					totalStutterProbes++
				}
			default:
				accepted++
				unique[pr.accepted] = true
			}
			for _, f := range pr.flags {
				flagCount[f]++
			}
		}
		fmt.Fprintf(w, "  %s: принято %d из %d (сбоев вызова %d), разных принятых текстов %d\n", n, accepted, total, errs, len(unique))
		for _, k := range sortedKeys(reasonCount) {
			fmt.Fprintf(w, "      отказ %s: %d\n", k, reasonCount[k])
		}
		for _, k := range sortedKeys(flagCount) {
			fmt.Fprintf(w, "      наблюдение «%s»: %d\n", k, flagCount[k])
		}
	}

	fmt.Fprintln(w, "\nТоп причин отказа проверки:")
	all := map[string]int{}
	for k, v := range reasons {
		all[k] += v
	}
	for k, v := range topProbeReasons {
		all["пробы: reason="+k] += v
	}
	if len(all) == 0 {
		fmt.Fprintln(w, "  отказов проверки нет")
	}
	type kv struct {
		k string
		v int
	}
	var list []kv
	for k, v := range all {
		list = append(list, kv{k, v})
	}
	sort.Slice(list, func(i, j int) bool { return list[i].v > list[j].v || list[i].v == list[j].v && list[i].k < list[j].k })
	for i, e := range list {
		if i >= 8 {
			break
		}
		fmt.Fprintf(w, "  %3d  %s\n", e.v, e.k)
	}

	stutterFinal := 0
	for _, r := range res.requests {
		if r.stutter {
			stutterFinal++
		}
	}
	stutterObs := 0
	for _, pr := range res.probes {
		for _, f := range pr.flags {
			if strings.HasPrefix(f, "повтор слова") {
				stutterObs++
			}
		}
	}
	fmt.Fprintf(w, "\nПовторы-огрехи («дней дней» и подобное): в итоговых ответах сквозного прогона %d; в принятых текстах проб после подстановки %d; отклонено проверкой (stutter, doubled_unit) в пробах %d\n", stutterFinal, stutterObs, totalStutterProbes)

	fmt.Fprintf(w, "\nПлатных вызовов выполнено: %d из потолка %d (по плану не больше %d)", modelCalls, opt.maxCalls, p.maxCalls)
	if len(failed) > 0 {
		fmt.Fprint(w, "; сбои:")
		for _, k := range sortedKeys(failed) {
			fmt.Fprintf(w, " %s=%d", k, failed[k])
		}
	}
	fmt.Fprintln(w)
	fmt.Fprintf(w, "Задержка вызова модели: медиана %v, максимум %v (по %d вызовам)\n", median(lat).Round(time.Millisecond), maxDur(lat).Round(time.Millisecond), len(lat))
	fmt.Fprintf(w, "Задержка запроса целиком (сквозной прогон, с БД): медиана %v, максимум %v\n", median(reqLat).Round(time.Millisecond), maxDur(reqLat).Round(time.Millisecond))
}

func probeNames(res *results) []string {
	var names []string
	seen := map[string]bool{}
	for _, p := range res.probes {
		if !seen[p.name] {
			seen[p.name] = true
			names = append(names, p.name)
		}
	}
	return names
}

func sortedKeys(m map[string]int) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

func median(d []time.Duration) time.Duration {
	if len(d) == 0 {
		return 0
	}
	s := append([]time.Duration(nil), d...)
	sort.Slice(s, func(i, j int) bool { return s[i] < s[j] })
	if len(s)%2 == 1 {
		return s[len(s)/2]
	}
	return (s[len(s)/2-1] + s[len(s)/2]) / 2
}

func maxDur(d []time.Duration) time.Duration {
	var m time.Duration
	for _, x := range d {
		if x > m {
			m = x
		}
	}
	return m
}

// runChatProbeMode — режим --chat-probe: тот же каркас, что у основного прогона (ключ только из .env, план и оценка,
// подтверждение, потолок вызовов, файл результата с правами 600), но без базы и без данных клиента.
func runChatProbeMode(opt options, c config.LLMConfig, in io.Reader, stdout, stderr io.Writer) int {
	capCalls := maxChatProbeCalls
	if opt.maxCallsSet {
		if opt.maxCalls > maxChatProbeCalls {
			fmt.Fprintf(stderr, "потолок вызовов в --chat-probe не больше %d\n", maxChatProbeCalls)
			return 2
		}
		capCalls = opt.maxCalls
	}
	models, err := newProbeModels(c)
	if err != nil {
		fmt.Fprintln(stderr, "LLM:", err)
		return 1
	}
	names := make([]string, 0, len(models))
	for _, m := range models {
		names = append(names, m.name)
	}
	resultPath, renamed, err := resolveOutputPath(opt.out, "chat_probe_")
	if err != nil {
		fmt.Fprintln(stderr, "файл результата:", err)
		return 2
	}
	plan := buildChatPlan(names)
	printChatPlan(stdout, plan, names, capCalls)
	if renamed {
		fmt.Fprintf(stdout, "результат будет записан в %s (прежнее имя занято, существующие файлы не трогаются)\n", resultPath)
	} else {
		fmt.Fprintf(stdout, "результат будет записан в %s\n", resultPath)
	}
	if plan.calls > capCalls {
		fmt.Fprintf(stderr, "потолок вызовов %d меньше плана %d\n", capCalls, plan.calls)
		return 2
	}
	if !opt.yes && !confirm(in, stdout) {
		fmt.Fprintln(stdout, "отменено, вызовов модели не было")
		return 0
	}
	outFile, outPath, err := openOutput(resultPath, "chat_probe_")
	if err != nil {
		fmt.Fprintln(stderr, "не удалось создать файл результата:", err)
		return 1
	}
	defer outFile.Close()
	log.SetOutput(io.Discard)
	progress = stdout

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	b := &budget{max: capCalls}
	fmt.Fprintf(outFile, "# chat_probe %s, модели %s, вызовов по плану %d, потолок %d\n", time.Now().Format("2006-01-02 15:04:05"), strings.Join(names, ", "), plan.calls, capCalls)
	results := runChatProbe(ctx, outFile, models, b)
	fmt.Fprintln(stdout)
	summarizeChat(io.MultiWriter(stdout, outFile), results, b.count(), capCalls)
	fmt.Fprintf(stdout, "\nрезультат: %s\n", outPath)
	if ctx.Err() != nil {
		fmt.Fprintln(stdout, "прервано: итог по тому, что успело выполниться")
	}
	return 0
}
