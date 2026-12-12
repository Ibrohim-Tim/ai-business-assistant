package main

// Режим --chat-eval: живая оценка чата с моделью набором из 76 вопросов (chatllm.EvalCases) на пилотной базе assistant_pilot. Запускается
// только вручную владельцем: платные вызовы, подтверждение, потолок вызовов. Ключ и настройки только из окружения и .env
// (config.Load), как у сервера: `set -a; . ~/ClientData/work/pilot.env; set +a; DATABASE_URL="$PILOT_DATABASE_URL" go run ./cmd/asklive --chat-eval`.
//
// На экран и в итог попадают только агрегаты: доля текстов модели, принятых проверкой, доля откатов на блоки кода и на фиксированный
// ответ, причины отбраковки по видам, точность плана (набор инструментов), задержка и расход токенов. Тексты ответов (они содержат данные
// пилота) пишутся только в файл с правами 600 внутри ~/ClientData, в репозиторий и чат не выводятся.

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"sort"
	"strings"
	"syscall"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/chat"
	"assistant-backend/internal/chatllm"
	"assistant-backend/internal/config"
	"assistant-backend/internal/consent"
	"assistant-backend/internal/db"
	"assistant-backend/internal/import1c"
	"assistant-backend/internal/llm"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

// cappedModel считает вызовы модели и не пускает больше потолка: сверх потолка вызов возвращает ошибку без обращения к сети.
type cappedModel struct {
	inner chatllm.Model
	max   int
	calls int
}

var errEvalCap = errors.New("потолок вызовов оценки исчерпан")

func (m *cappedModel) Chat(ctx context.Context, r chatllm.Request) (chatllm.Reply, error) {
	if m.calls >= m.max {
		return chatllm.Reply{}, errEvalCap
	}
	m.calls++
	return m.inner.Chat(ctx, r)
}

// evalRow — итог одного вопроса.
type evalRow struct {
	n        int
	c        chatllm.EvalCase
	routed   bool   // ответил роутер, модель не вызывалась
	routeOK  bool   // роутер дал ожидаемый интент и период (у вопросов роутера)
	toModel  bool   // вопрос ушёл к модели
	fixed    string // причина фиксированного ответа (если он был)
	tools    []string
	planOK   bool // набор инструментов плана совпал с ожидаемым
	analysis string
	text     string
	tokens   int
	took     time.Duration
}

func sameSet(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	x, y := append([]string(nil), a...), append([]string(nil), b...)
	sort.Strings(x)
	sort.Strings(y)
	return strings.Join(x, ",") == strings.Join(y, ",")
}

// evalDeps — всё, что нужно прогону; в тестах подставляются база и модель.
type evalDeps struct {
	gdb     *gorm.DB
	model   chatllm.Model
	mode    string
	planner string
	comp    string
	budget  int64
	limit   int
	cap     int
	dead    time.Duration
}

func plannedCalls(mode string) (modelQuestions, calls int) {
	for _, c := range chatllm.EvalCases {
		if c.Path == chatllm.EvalModel {
			modelQuestions++
		}
	}
	calls = modelQuestions * 2
	if mode != chatllm.ModeFull {
		calls = modelQuestions
	}
	return modelQuestions, calls
}

// runEval прогоняет набор по порядку и возвращает строки итога.
func runEval(ctx context.Context, d evalDeps, w io.Writer) []evalRow {
	var c models.Client
	if err := d.gdb.Where("name = ?", import1c.ClientName).First(&c).Error; err != nil {
		say(w, "клиент пилота не найден: загрузите данные (go run ./cmd/import1c)\n")
		return nil
	}
	consentSvc := &consent.Service{DB: d.gdb}
	if !consent.Check(consentSvc.Given).Allows(ctx, c.ID) {
		say(w, "действующее согласие клиента пилота не подтверждено\n")
		return nil
	}
	capped := &cappedModel{inner: d.model, max: d.cap}
	svc := chatllm.NewService(&reports.Service{DB: d.gdb}, capped, chatllm.Config{
		Mode: d.mode, PlannerModel: d.planner, ComposerModel: d.comp, Deadline: d.dead, DailyLimit: d.limit, BudgetTokens: d.budget,
	}, consentSvc.Given)
	rep := &reports.Service{DB: d.gdb}
	asm := chat.NewAssembler(rep)
	today := time.Now()
	ref := today
	if bal, err := rep.Balance(ctx, c.ID); err == nil && bal.AsOf != nil {
		ref = bal.AsOf.Time()
	}
	var rows []evalRow
	for i, ec := range chatllm.EvalCases {
		if ctx.Err() != nil {
			break
		}
		row := evalRow{n: i + 1, c: ec}
		r := chat.Route(ec.Q, ref)
		row.toModel = chat.NeedsModel(r, ec.Q)
		switch {
		case ec.Path == chatllm.EvalRouter:
			row.routed = !row.toModel
			row.routeOK = row.routed && string(r.Intent) == ec.Intent && (ec.Period == "" || r.Period == ec.Period)
			if row.routed {
				a, err := asm.Answer(ctx, c.ID, r, today)
				row.analysis = "router:" + string(a.Status)
				if err != nil && !errors.Is(err, chat.ErrUnverified) {
					row.analysis = "router:error"
				}
			}
		case !row.toModel:
			row.routed = true // роутер ответил вместо модели: вопрос набора не дошёл до модели
			row.analysis = "router:" + string(r.Status)
		default:
			started := time.Now()
			out, err := svc.Ask(ctx, c.ID, ec.Q, chatllm.Context{}, ref, today)
			row.took = time.Since(started)
			if err != nil {
				row.analysis = "error"
				break
			}
			row.tokens, row.tools = out.Log.Tokens, out.Log.Tools
			switch {
			case out.Fixed != nil:
				row.fixed = out.Log.Reason
			default:
				row.analysis, row.text = out.Log.Analysis, out.Analysis
				row.planOK = sameSet(out.Log.Tools, ec.Tools)
			}
		}
		rows = append(rows, row)
		say(progress, ".")
	}
	return rows
}

func pct(n, d int) string {
	if d == 0 {
		return "нет вопросов"
	}
	return fmt.Sprintf("%d из %d (%.0f%%)", n, d, float64(n)*100/float64(d))
}

func evalPercentile(sorted []time.Duration, p float64) time.Duration {
	if len(sorted) == 0 {
		return 0
	}
	i := int(float64(len(sorted)-1) * p)
	return sorted[i]
}

// summarizeEval печатает только агрегаты (на экран и в файл результата).
func summarizeEval(w io.Writer, rows []evalRow, mode string, used, cap int) {
	var router, routerOK, modelQ, expectData, expectFixed, fixedOK, answered, plansOK, accepted, rejected, blocksOnly, fixedAny, offMode, routerInstead int
	reasons, fixedReasons := map[string]int{}, map[string]int{}
	var lat []time.Duration
	var tokens int
	for _, r := range rows {
		if r.c.Path == chatllm.EvalRouter {
			router++
			if r.routeOK {
				routerOK++
			}
			continue
		}
		if r.routed {
			routerInstead++
			continue
		}
		modelQ++
		lat = append(lat, r.took)
		tokens += r.tokens
		if r.c.Fixed {
			expectFixed++
			if r.fixed != "" {
				fixedOK++
			}
			continue
		}
		expectData++
		switch {
		case r.fixed != "":
			fixedAny++
			fixedReasons[r.fixed]++
		default:
			answered++
			if r.planOK {
				plansOK++
			}
			switch r.analysis {
			case chatllm.LogAnalysisOK:
				accepted++
			case chatllm.LogAnalysisOff:
				offMode++
				blocksOnly++
			default:
				rejected++
				blocksOnly++
				reasons[r.analysis]++
			}
		}
	}
	sort.Slice(lat, func(i, j int) bool { return lat[i] < lat[j] })
	say(w, "=== ИТОГ живой оценки чата (режим данных %s)\n", mode)
	say(w, "вопросов обработано %d из %d; вызовов модели %d (потолок %d); токенов %d", len(rows), len(chatllm.EvalCases), used, cap, tokens)
	if modelQ > 0 {
		say(w, ", в среднем %d на вопрос к модели", tokens/modelQ)
	}
	say(w, "\n\nВопросы роутера: интент и период верны %s\n", pct(routerOK, router))
	if routerInstead > 0 {
		say(w, "Вопросов набора для модели, на которые ответил роутер: %d\n", routerInstead)
	}
	say(w, "\nВопросы к модели с ответом данными (%d):\n", expectData)
	say(w, "  план с ожидаемым набором инструментов: %s\n", pct(plansOK, answered))
	say(w, "  фиксированный ответ вместо данных (откат): %s\n", pct(fixedAny, expectData))
	for _, k := range evalSortedKeys(fixedReasons) {
		say(w, "    причина %-14s %d\n", k, fixedReasons[k])
	}
	if mode == chatllm.ModeFull {
		say(w, "  текст модели принят проверкой: %s от всех, %s от составленных\n", pct(accepted, expectData), pct(accepted, accepted+rejected))
		say(w, "  откат на блоки кода (текст отброшен или не получен): %s\n", pct(blocksOnly, expectData))
		for _, k := range evalSortedKeys(reasons) {
			say(w, "    причина %-16s %d\n", k, reasons[k])
		}
	} else {
		say(w, "  режим planner: составитель не вызывается, ответом служат блоки кода (%d)\n", offMode)
	}
	if expectFixed > 0 {
		say(w, "\nВопросы без ответа данными (%d): планировщик отказал или попросил уточнить: %s\n", expectFixed, pct(fixedOK, expectFixed))
	}
	if len(lat) > 0 {
		say(w, "\nЗадержка вопроса к модели: p50 %v, p95 %v, максимум %v\n", evalPercentile(lat, 0.5).Round(time.Millisecond), evalPercentile(lat, 0.95).Round(time.Millisecond), lat[len(lat)-1].Round(time.Millisecond))
	}
}

func evalSortedKeys(m map[string]int) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

// writeEvalDetails пишет подробности по вопросам, в том числе тексты ответов модели с данными пилота. Только в файл.
func writeEvalDetails(w io.Writer, rows []evalRow) {
	for _, r := range rows {
		path := r.c.Path
		say(w, "\n[%d] %s: %s\n", r.n, path, r.c.Q)
		say(w, "  к модели: %v, ответил роутер: %v, инструменты плана: %v, ожидались: %v, план совпал: %v\n", r.toModel, r.routed, r.tools, r.c.Tools, r.planOK)
		say(w, "  итог: %s, фиксированный ответ: %q, токенов %d, задержка %v\n", r.analysis, r.fixed, r.tokens, r.took.Round(time.Millisecond))
		if r.text != "" {
			say(w, "  текст модели: %s\n", r.text)
		}
	}
}

// evalOutputPath — файл результата: только внутри ~/ClientData (там данные пилота), права 600.
func evalOutputPath(out string, now time.Time) (string, error) {
	home, err := os.UserHomeDir()
	if err != nil {
		return "", err
	}
	root := filepath.Join(home, "ClientData")
	if out == "" {
		out = filepath.Join(root, "work", "chat_eval_"+now.Format("20060102")+".txt")
	}
	abs, err := filepath.Abs(out)
	if err != nil || !strings.HasPrefix(abs, root+string(filepath.Separator)) {
		return "", fmt.Errorf("файл результата должен лежать внутри %s (в нём тексты ответов с данными пилота)", root)
	}
	resolved, _, err := resolveOutputPath(abs, "chat_eval_")
	return resolved, err
}

// runChatEvalMode — режим --chat-eval.
func runChatEvalMode(opt options, cfg config.Config, in io.Reader, stdout, stderr io.Writer) int {
	if _, err := import1c.CheckTarget(cfg.DatabaseDSN, false); err != nil {
		say(stderr, "оценка идёт только на пилотной базе (данные не должны уходить из другой базы): %v\n", err)
		return 2
	}
	client, err := llm.ClientFromConfig(cfg.LLM)
	if err != nil || client == nil {
		say(stderr, "LLM выключена или настроена неверно (нужны LLM_API_KEY и LLM_PROJECT)\n")
		return 1
	}
	mode := cfg.LLM.DataMode
	questions, planned := plannedCalls(mode)
	capCalls := planned
	if opt.maxCallsSet {
		if opt.maxCalls < planned {
			say(stderr, "потолок вызовов %d меньше плана %d\n", opt.maxCalls, planned)
			return 2
		}
		capCalls = opt.maxCalls
	}
	resultPath, err := evalOutputPath(opt.out, time.Now())
	if err != nil {
		say(stderr, "файл результата: %v\n", err)
		return 2
	}
	say(stdout, "=== Живая оценка чата с моделью: %d вопросов (%d роутера без модели, %d к модели)\n", len(chatllm.EvalCases), len(chatllm.EvalCases)-questions, questions)
	say(stdout, "режим данных %s; ПЛАТНЫХ ВЫЗОВОВ НЕ БОЛЬШЕ: %d (потолок %d)\n", mode, planned, capCalls)
	if mode == chatllm.ModeFull {
		say(stdout, "ВНИМАНИЕ: в облако Яндекса уйдут результаты расчётов пилота (суммы, даты, названия статей; контрагенты токенами)\n")
	}
	say(stdout, "тексты ответов будут записаны только в %s (права 600)\n", resultPath)
	if !opt.yes && !confirm(in, stdout) {
		say(stdout, "отменено, вызовов модели не было\n")
		return 0
	}
	gdb, err := db.Connect(cfg.DatabaseDSN)
	if err != nil {
		say(stderr, "не удалось подключиться к базе\n")
		return 1
	}
	outFile, outPath, err := openOutput(resultPath, "chat_eval_")
	if err != nil {
		say(stderr, "не удалось создать файл результата: %v\n", err)
		return 1
	}
	defer func() { _ = outFile.Close() }()
	log.SetOutput(io.Discard)
	progress = stdout

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	deps := evalDeps{
		gdb: gdb, model: llm.ChatModel{C: client}, mode: mode,
		planner: cfg.LLM.ModelFor(cfg.ChatLLM.PlannerModel), comp: cfg.LLM.ModelFor(cfg.ChatLLM.ComposerModel),
		budget: cfg.ChatLLM.BudgetTokens, limit: 1000, cap: capCalls, dead: cfg.ChatLLM.Deadline,
	}
	say(outFile, "# chat_eval %s, режим %s\n", time.Now().Format("2006-01-02 15:04:05"), mode)
	rows := runEval(ctx, deps, outFile)
	if rows == nil {
		say(stderr, "оценка не началась, подробности: %s\n", outPath)
		return 1
	}
	say(stdout, "\n")
	used := 0
	for _, r := range rows {
		if r.toModel && !r.routed {
			used++
		}
	}
	summarizeEval(io.MultiWriter(stdout, outFile), rows, mode, used, capCalls)
	writeEvalDetails(outFile, rows)
	say(stdout, "\nрезультат: %s\n", outPath)
	return 0
}
