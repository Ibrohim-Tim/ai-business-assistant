package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

// defaultModelDeadline — сколько карточка ждёт модель, если дедлайн не задан.
const defaultModelDeadline = 5 * time.Second

// AssistantHandler — HTTP-слой ассистента (GET /v1/assistant/...). Тонкий: расчёт
// инсайтов в insights.Evaluate, тексты в insights.Narrator, общий каркас в serve.
type AssistantHandler struct {
	Reports insights.Reports
	// Narrator держит кэш формулировок модели. Ключ кэша состоит из смысла флага и
	// шаблона и ничего клиентского не содержит, поэтому кэш один на всех клиентов.
	Narrator *insights.Narrator
	// HighlightSource — источник плиток (GET /v1/assistant/highlights): отчёты и поступления за окно. Модель не нужна.
	HighlightSource insights.HighlightReports

	// StoreChecker проверяет магазин из параметра store_id плиток; nil: параметр не принимается.
	StoreChecker StoreChecker
	// ModelDeadline — сколько этот маршрут ждёт модель. Короче клиентского таймаута
	// (там верхняя граница для остальных маршрутов): по истечении берётся шаблон.
	ModelDeadline time.Duration
	// WithdrawalSource — источник строки «Изъято из кассы» в ответе highlights; nil: строки нет. Сбой чтения строку убирает, плитки остаются.
	WithdrawalSource WithdrawalSource
}

// WithdrawalSource читает отчёт об изъятиях из кассы.
type WithdrawalSource interface {
	Withdrawals(ctx context.Context, clientID uuid.UUID, period string) (reports.WithdrawalsReport, error)
}

// DailyInsightResponse — карточка «Обзора». Только готовые тексты и закрытые
// списки (status, variant, rule, tone, source): клиент ничего не пересчитывает и не
// получает сумм, имён и дат отдельными полями. as_of — единственная дата, нужная для
// подписи «актуально на…»; null, пока данных нет.
type DailyInsightResponse struct {
	Status  string   `json:"status"`
	Variant string   `json:"variant"`
	Rule    string   `json:"rule"`
	Tone    string   `json:"tone"`
	Main    string   `json:"main"`
	Source  string   `json:"source"`
	Notes   []string `json:"notes"`
	Others  []string `json:"others"`
	AsOf    *string  `json:"as_of"`
}

// DailyInsight — GET /v1/assistant/daily-insight.
//
// Отчёты читаются из БД при каждом запросе, карточка не кэшируется: в течение дня
// данные меняются, а расход на модель ограничен кэшем формулировок у Narrator.
// Одновременные «холодные» запросы с одним смыслом могут вызвать модель каждый
// сам: общего ожидания (singleflight) здесь нет сознательно. Цена дубля ограничена
// (после перезапуска каждый смысл формулируется заново, различных смыслов около
// двадцати, клиентов немного, а запросы клиента ограничены по частоте), а общий
// вызов потребовал бы делить контекст между ожидающими с разными дедлайнами и
// отменой. Если клиентов станет много, вернуться к этому.
func (h *AssistantHandler) DailyInsight(c *gin.Context) {
	serve(c, "daily-insight", func(ctx context.Context, clientID uuid.UUID) (DailyInsightResponse, error) {
		// Отказы проверки ответа модели за этот запрос пишутся в журнал одной строкой на причину (insights.RejectLog).
		ctx, rejects := insights.WithRejectLog(ctx)
		defer rejects.Flush()
		// Отчёты на контексте запроса: медленная БД даёт 500, а не тихий шаблон.
		ev, err := insights.Evaluate(ctx, h.Reports, clientID)
		if err != nil {
			return DailyInsightResponse{}, err
		}

		deadline := h.ModelDeadline
		if deadline <= 0 {
			deadline = defaultModelDeadline
		}
		modelCtx, cancel := context.WithTimeout(ctx, deadline)
		defer cancel()
		card := h.Narrator.CardForClient(modelCtx, clientID, ev)

		resp := DailyInsightResponse{
			Status:  string(card.Status),
			Variant: string(card.Variant),
			Rule:    string(card.Rule),
			Tone:    string(card.Tone),
			Main:    card.Main,
			Source:  string(card.Source),
			Notes:   nonNil(card.Notes),
			Others:  nonNil(card.Others),
		}
		if ev.AsOf != nil {
			asOf := ev.AsOf.Time().Format("2006-01-02")
			resp.AsOf = &asOf
		}
		return resp, nil
	})
}

// nonNil: в JSON пустой список должен быть [], а не null.
func nonNil(s []string) []string {
	if s == nil {
		return []string{}
	}
	return s
}

// maxAskBody — предел тела POST /assistant/ask: в нём два короткие поля.
const maxAskBody = 1 << 10

// askRequest — тело POST /assistant/ask. Неизвестные поля отвергаются.
type askRequest struct {
	Report string `json:"report"`
	Period string `json:"period"`
}

// AskResponse — ответ ассистента на вопрос к отчёту: готовые тексты и закрытые
// списки, сумм, имён и дат отдельными полями нет (as_of — единственная дата).
type AskResponse struct {
	Status   string            `json:"status"`
	Report   string            `json:"report"`
	Findings []AskFindingReply `json:"findings"`
	Source   string            `json:"source"`
	Notes    []string          `json:"notes"`
	AsOf     *string           `json:"as_of"`
}

// AskFindingReply — одна находка: вид из закрытого списка и текст.
type AskFindingReply struct {
	Kind string `json:"kind"`
	Text string `json:"text"`
}

func badRequest(code string) error { return &requestError{status: http.StatusBadRequest, code: code} }

// decodeAskRequest строго разбирает тело: один объект, только известные поля, не
// больше maxAskBody. Любая неисправность — invalid_request, без подробностей.
func decodeAskRequest(c *gin.Context) (askRequest, error) {
	var req askRequest
	dec := json.NewDecoder(http.MaxBytesReader(c.Writer, c.Request.Body, maxAskBody))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		return askRequest{}, badRequest("invalid_request")
	}
	if _, err := dec.Token(); !errors.Is(err, io.EOF) { // после объекта ничего нет
		return askRequest{}, badRequest("invalid_request")
	}
	return req, nil
}

// Ask — POST /v1/assistant/ask. Тело только {report, period}; клиент берётся из токена.
// Находки считает код, модель формулирует только главную (первую); остальные — шаблоны.
func (h *AssistantHandler) Ask(c *gin.Context) {
	serve(c, "ask", func(ctx context.Context, clientID uuid.UUID) (AskResponse, error) {
		ctx, rejects := insights.WithRejectLog(ctx)
		defer rejects.Flush()
		req, err := decodeAskRequest(c)
		if err != nil {
			return AskResponse{}, err
		}
		report := insights.AskReport(req.Report)
		switch {
		case !report.Valid():
			return AskResponse{}, badRequest("invalid_report")
		case !report.HasPeriod() && req.Period != "":
			return AskResponse{}, badRequest("invalid_period")
		case report.HasPeriod() && reports.CheckPeriodSyntax(req.Period) != nil:
			// Формат проверяется до обращения к данным; месяц позже as_of отвергнет сам отчёт.
			return AskResponse{}, badRequest("invalid_period")
		}

		return h.answer(ctx, clientID, report, req.Period)
	})
}

// answer вызывает Narrator.Ask и собирает ответ. Report и period вызывающий уже проверил;
// ErrBadAskArguments отсюда с клиента не достижим, но если случится, serve ответит на него
// как на любую внутреннюю ошибку (500 без подробностей), а текст уйдёт только в лог.
func (h *AssistantHandler) answer(ctx context.Context, clientID uuid.UUID, report insights.AskReport, period string) (AskResponse, error) {
	deadline := h.ModelDeadline
	if deadline <= 0 {
		deadline = defaultModelDeadline
	}
	answer, err := h.Narrator.Ask(ctx, h.Reports, clientID, report, period, deadline)
	if err != nil {
		return AskResponse{}, err
	}

	return askResponseOf(answer), nil
}

// askResponseOf собирает тело ответа из ответа Narrator.Ask. В JSON списки notes и findings
// всегда [], а не null, даже если пришли пустыми или nil.
func askResponseOf(answer insights.Answer) AskResponse {
	resp := AskResponse{
		Status:   string(answer.Status),
		Report:   string(answer.Report),
		Findings: make([]AskFindingReply, 0, len(answer.Findings)),
		Source:   string(answer.Source),
		Notes:    nonNil(answer.Notes),
	}
	for _, f := range answer.Findings {
		resp.Findings = append(resp.Findings, AskFindingReply{Kind: string(f.Kind), Text: f.Text})
	}
	if answer.AsOf != nil {
		asOf := answer.AsOf.Time().Format("2006-01-02")
		resp.AsOf = &asOf
	}
	return resp
}
