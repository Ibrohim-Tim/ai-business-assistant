package chatllm

import (
	"context"
	"errors"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/google/uuid"

	"assistant-backend/internal/chat"
)

// Режимы данных: planner — модели уходят только вопрос и закрытый каталог; full — ещё и результаты инструментов.
const (
	ModePlanner = "planner"
	ModeFull    = "full"
)

// Таймауты шагов и ограничения запроса.
const (
	plannerTimeout  = 5 * time.Second
	composerTimeout = 6 * time.Second
	// minComposerLeft — если до общего срока осталось меньше, составитель не вызывается (ответом остаются блоки кода).
	minComposerLeft  = 2 * time.Second
	plannerMaxTokens = 300
	composerMaxToken = 400
)

// Причины журнала (закрытый список; текст вопроса и ответа в журнал не попадает).
const (
	LogBudget       = "budget"
	LogQuota        = "quota"
	LogBusy         = "busy"
	LogModelError   = "model_error"
	LogPlanInvalid  = "plan_invalid"
	LogClarify      = "clarify"
	LogRefused      = "refused"
	LogFuture       = "future_period"
	LogAnalysisOK   = "ok"
	LogAnalysisOff  = "off"
	LogNoData       = "no_data"
	LogLate         = "deadline"
	LogComposeError = "compose_error"
	LogConsent      = "consent_unavailable"
)

// Config — настройки сервиса.
type Config struct {
	Mode          string // ModePlanner (по умолчанию) или ModeFull
	PlannerModel  string
	ComposerModel string
	Deadline      time.Duration
	DailyLimit    int
	BudgetTokens  int64
	MaxParallel   int // сколько вызовов модели одновременно на процесс; 0 — 4
}

// Outcome — результат вопроса. Fixed задан, когда ответом служит фиксированный текст (отказ или «не понял»): handler отдаёт его
// существующим сборщиком. Иначе Outputs содержит результаты инструментов, а Analysis (может быть пустым) проверенный текст модели.
type Outcome struct {
	Fixed    *chat.Result
	Outputs  []Output
	Analysis string
	Plan     []Call
	Log      Log
}

// Log — закрытые значения для журнала.
type Log struct {
	Reason   string   // причина фиксированного ответа или пусто
	Tools    []string // имена инструментов плана
	Analysis string   // ok, off, no_data, deadline, compose_error или причина отказа проверки
	Tokens   int
}

// Service — свободные вопросы с моделью.
type Service struct {
	cfg          Config
	exec         *Executor
	model        Model
	limits       *Limits
	budget       *Budget
	sem          chan struct{}
	checkConsent func(context.Context, uuid.UUID) (bool, error)
	// Now — источник времени для суток (по Москве); пусто — time.Now.
	Now func() time.Time
}

// NewService создаёт сервис. Режим по умолчанию planner: данных клиента модели нет.
func NewService(b Backend, m Model, cfg Config, checkConsent func(context.Context, uuid.UUID) (bool, error)) *Service {
	if cfg.Mode != ModeFull {
		cfg.Mode = ModePlanner
	}
	if cfg.MaxParallel <= 0 {
		cfg.MaxParallel = 4
	}
	if cfg.Deadline <= 0 {
		cfg.Deadline = 12 * time.Second
	}
	return &Service{cfg: cfg, exec: NewExecutor(b), model: m, limits: NewLimits(cfg.DailyLimit), budget: NewBudget(cfg.BudgetTokens), sem: make(chan struct{}, cfg.MaxParallel), checkConsent: checkConsent}
}

// WithMessages подключает реестр сообщений для инструмента get_messages и возвращает сервис.
func (s *Service) WithMessages(src MessageSource) *Service {
	s.exec.Messages = src
	return s
}

func (s *Service) hasConsent(ctx context.Context, clientID uuid.UUID) bool {
	if s.checkConsent == nil || clientID == uuid.Nil || ctx.Err() != nil {
		return false
	}
	allowed, err := s.checkConsent(ctx, clientID)
	return err == nil && allowed && ctx.Err() == nil
}

func (s *Service) now() time.Time {
	if s.Now != nil {
		return s.Now()
	}
	return time.Now()
}

func unclearFixed() *chat.Result {
	return &chat.Result{Status: chat.StatusUnclear, Intent: chat.Unclear, Reason: chat.ReasonNoMatch, Suggestions: chat.Chips()}
}

func refusalFixed(i chat.Intent) *chat.Result {
	return &chat.Result{Status: chat.StatusRefusal, Intent: i, Suggestions: chat.Chips()}
}

func fixed(r *chat.Result, reason string, calls []string, tokens int) Outcome {
	return Outcome{Fixed: r, Log: Log{Reason: reason, Tools: calls, Tokens: tokens}}
}

// call делает один вызов модели: общий потолок токенов, не больше MaxParallel одновременно, свой срок, учёт расхода.
func (s *Service) call(ctx context.Context, timeout time.Duration, r Request, tokens *int) (Reply, string) {
	now := s.now()
	if s.budget.Left(now) <= 0 {
		return Reply{}, LogBudget
	}
	select {
	case s.sem <- struct{}{}:
		defer func() { <-s.sem }()
	default:
		return Reply{}, LogBusy
	}
	cctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	reply, err := s.model.Chat(cctx, r)
	spent := reply.Tokens
	if spent == 0 {
		spent = estimateTokens(r, reply.Text)
	}
	s.budget.Spend(now, spent)
	*tokens += spent
	if err != nil {
		return Reply{}, LogModelError
	}
	return reply, ""
}

// estimateTokens — грубая оценка расхода, когда провайдер не сообщил число токенов: знаков на токен около трёх.
func estimateTokens(r Request, reply string) int {
	n := utf8.RuneCountInString(reply)
	for _, m := range r.Messages {
		n += utf8.RuneCountInString(m.Content)
	}
	return n/3 + 1
}

// Ask отвечает на свободный вопрос. clientID берётся только из токена вызывающего. ref — опорная дата для месяцев без года (as_of
// клиента, а без данных сегодняшняя), today — сегодняшняя дата по Москве. Ошибка возвращается только при сбое чтения отчётов; любой
// сбой модели это фиксированный ответ, а не ошибка.
func (s *Service) Ask(ctx context.Context, clientID uuid.UUID, question string, qc Context, ref, today time.Time) (Outcome, error) {
	started := time.Now()
	if !s.hasConsent(ctx, clientID) {
		return fixed(unclearFixed(), LogConsent, nil, 0), nil
	}
	now := s.now()
	if s.budget.Left(now) <= 0 {
		return fixed(unclearFixed(), LogBudget, nil, 0), nil
	}
	if !s.limits.Allow(clientID, now) {
		return fixed(unclearFixed(), LogQuota, nil, 0), nil
	}
	rc := ResolveContext{Ref: ref, Text: question + " " + strings.Join(qc.Questions, " ")}
	qc = SanitizeContext(qc, rc)
	tokens := 0

	reply, reason := s.call(ctx, plannerTimeout, Request{
		Model: s.cfg.PlannerModel, MaxTokens: plannerMaxTokens,
		Messages: []Message{{Role: "system", Content: PlannerSystemPrompt()}, {Role: "user", Content: PlannerUser(question, qc)}},
		Schema:   &Schema{Name: "plan", Body: PlannerSchema()},
	}, &tokens)
	if reason != "" {
		return fixed(unclearFixed(), reason, nil, tokens), nil
	}
	plan, err := ParsePlan(reply.Text)
	if err != nil {
		return fixed(unclearFixed(), LogPlanInvalid, nil, tokens), nil
	}
	switch plan.Kind {
	case PlanClarify:
		return fixed(unclearFixed(), LogClarify, nil, tokens), nil
	case PlanRefuse:
		return fixed(refusalOf(plan.Reason), LogRefused, nil, tokens), nil
	}

	var resolved []Resolved
	var calls []Call
	var names []string
	seen := map[Resolved]bool{}
	for _, c := range plan.Calls {
		r, err := Resolve(c, rc)
		switch {
		case errors.Is(err, ErrFuturePeriod):
			return fixed(refusalFixed(chat.Forecast), LogFuture, names, tokens), nil
		case err != nil:
			return fixed(unclearFixed(), LogPlanInvalid, names, tokens), nil
		}
		if seen[r] {
			continue
		}
		seen[r] = true
		resolved, calls, names = append(resolved, r), append(calls, c), append(names, c.Tool)
	}

	full := s.cfg.Mode == ModeFull
	nm := NewNamer()
	outs, err := s.exec.Run(ctx, clientID, resolved, nm, full, today)
	if err != nil {
		return Outcome{}, err
	}
	out := Outcome{Outputs: outs, Plan: calls, Log: Log{Tools: names, Tokens: tokens, Analysis: LogAnalysisOff}}
	if !full {
		return out, nil
	}
	nonEmpty := false
	for _, o := range outs {
		nonEmpty = nonEmpty || !o.Empty
	}
	switch {
	case !nonEmpty:
		out.Log.Analysis = LogNoData
		return out, nil
	case time.Since(started) > s.cfg.Deadline-minComposerLeft:
		out.Log.Analysis = LogLate
		return out, nil
	}
	if !s.hasConsent(ctx, clientID) {
		out.Log.Analysis = LogConsent
		return out, nil
	}
	left := min(composerTimeout, s.cfg.Deadline-time.Since(started))
	creply, reason := s.call(ctx, left, Request{
		Model: s.cfg.ComposerModel, MaxTokens: composerMaxToken, ClientData: true,
		Messages: []Message{{Role: "system", Content: ComposerSystemPrompt()}, {Role: "user", Content: ComposerUser(question, outs)}},
	}, &tokens)
	out.Log.Tokens = tokens
	if reason != "" {
		out.Log.Analysis = reason
		if reason == LogModelError {
			out.Log.Analysis = LogComposeError
		}
		return out, nil
	}
	text, v := Finalize(creply.Text, FactsOf(outs), nm)
	if !v.OK {
		out.Log.Analysis = string(v.Reason)
		return out, nil
	}
	out.Analysis, out.Log.Analysis = text, LogAnalysisOK
	return out, nil
}

func refusalOf(reason string) *chat.Result {
	switch reason {
	case RefuseAdvice:
		return refusalFixed(chat.Advice)
	case RefuseLoans:
		return refusalFixed(chat.Loans)
	case RefuseForecast:
		return refusalFixed(chat.Forecast)
	case RefuseWhatIf:
		return refusalFixed(chat.WhatIf)
	}
	return unclearFixed()
}
