package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/chat"
	"assistant-backend/internal/chatllm"
	"assistant-backend/internal/insights"
	"assistant-backend/internal/subscription"
)

// maxChatBody — предел тела POST /assistant/chat: вопрос до 300 знаков (до четырёх байт на знак), до двух прошлых вопросов
// контекста по 300 знаков и прошлый план (до четырёх вызовов), служебные поля. Без контекста хватало 4 КиБ, с ним 8.
const maxChatBody = 8 << 10

// chatSource — откуда ответ: в версии 1 только шаблоны (модели в чате нет).
const chatSource = "template"

// ChatHandler — POST /v1/assistant/chat: вопрос текстом или готовый вопрос-чип; роутер без модели, ответ собирает код из отчётов
// (пакет chat). Клиент берётся только из токена. Текст вопроса нигде не сохраняется и не пишется в журнал.
type ChatHandler struct {
	Reports insights.Reports
	// Model — свободные вопросы с моделью (планировщик и составитель); пусто — модели нет, неузнанный вопрос получает «не понял».
	// Роутер идёт первым: известные вопросы и чипы модель не вызывают.
	Model *chatllm.Service
	// Answerer собирает ответ; пусто — chat.NewAssembler(Reports). Подставляется в тестах (сбой проверки чисел).
	Answerer ChatAnswerer
	// Now — источник времени для признака устаревших данных (сегодняшняя дата по Москве); пусто — time.Now.
	Now func() time.Time
}

// ChatAnswerer — сборка ответа по результату роутера (chat.Assembler).
type ChatAnswerer interface {
	Answer(ctx context.Context, clientID uuid.UUID, r chat.Result, today time.Time) (chat.Answer, error)
}

// chatRequest — тело запроса: ровно одно из полей. Неизвестные поля (в том числе history) отвергаются.
type chatRequest struct {
	Question *string          `json:"question"`
	Chip     *chatChipRequest `json:"chip"`
	// Context — память диалога для уточнений («а за прошлый?»): прошлый план и прошлые вопросы; только вместе с вопросом текстом.
	Context *chatllm.Context `json:"context"`
}

type chatChipRequest struct {
	Intent string `json:"intent"`
	Period string `json:"period"`
}

// ChatResponse — ответ чата: готовые тексты и закрытые списки. Сумм, имён и дат отдельными полями нет, кроме as_of.
type ChatResponse struct {
	Disclaimer  string        `json:"disclaimer,omitempty"`
	Status      string        `json:"status"`
	Intent      string        `json:"intent"`
	Period      *string       `json:"period"`
	Title       string        `json:"title"`
	Headline    *ChatHeadline `json:"headline"`
	Notes       []string      `json:"notes"`
	Items       []ChatItem    `json:"items"`
	Message     string        `json:"message"`
	AsOf        *string       `json:"as_of"`
	DataLine    string        `json:"data_line"`
	Stale       bool          `json:"stale"`
	Suggestions []ChatChip    `json:"suggestions"`
	Source      string        `json:"source"`
	// Дополнительные поля ответа на свободный вопрос (старое приложение их не читает): блоки кода, проверенный текст модели и
	// память диалога для следующего вопроса.
	Blocks   []chatllm.Block  `json:"blocks,omitempty"`
	Analysis *string          `json:"analysis,omitempty"`
	Context  *chatllm.Context `json:"context,omitempty"`
}

// ChatHeadline — главная цифра: подпись без двоеточия и значение.
type ChatHeadline struct {
	Label string `json:"label"`
	Value string `json:"value"`
}

// ChatItem — строка списка (контрагент, срок, статья расходов).
type ChatItem struct {
	Name   string `json:"name"`
	Detail string `json:"detail"`
	Amount string `json:"amount"`
}

// ChatChip — чип-продолжение: клиент присылает его обратно как {"chip":{"intent","period"}}.
type ChatChip struct {
	Label  string  `json:"label"`
	Intent string  `json:"intent"`
	Period *string `json:"period"`
}

// decodeChatRequest строго разбирает тело: один объект, только известные поля, не больше maxChatBody.
func decodeChatRequest(c *gin.Context) (chatRequest, error) {
	var req chatRequest
	dec := json.NewDecoder(http.MaxBytesReader(c.Writer, c.Request.Body, maxChatBody))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		return chatRequest{}, badRequest("invalid_request")
	}
	if _, err := dec.Token(); !errors.Is(err, io.EOF) {
		return chatRequest{}, badRequest("invalid_request")
	}
	return req, nil
}

// Chat — POST /v1/assistant/chat. Тело: {"question": "..."} или {"chip": {"intent": "...", "period": "..."}}, ровно одно.
//
// Коды: 400 invalid_request (форма тела, оба поля или ни одного, неизвестное поле), invalid_question (пустой, длиннее 300
// знаков или не UTF-8), invalid_intent и invalid_period (чип); 401, 403, 503 и 429 отвечают маршрутные слои (токен, подписка,
// лимит); 500 internal_error. Отказ, «не понял» и данных нет — это 200 с соответствующим status.
func (h *ChatHandler) Chat(c *gin.Context) {
	serve(c, "chat", func(ctx context.Context, clientID uuid.UUID) (ChatResponse, error) {
		req, err := decodeChatRequest(c)
		if err != nil {
			return ChatResponse{}, err
		}
		now := time.Now
		if h.Now != nil {
			now = h.Now
		}
		today := subscription.Today(now()).Time()

		var result chat.Result
		via := "chip"
		switch {
		case req.Question != nil && req.Chip != nil, req.Question == nil && req.Chip == nil:
			return ChatResponse{}, badRequest("invalid_request")
		case req.Chip != nil && req.Context != nil:
			return ChatResponse{}, badRequest("invalid_request")
		case req.Chip != nil:
			result, err = chat.FromChip(req.Chip.Intent, req.Chip.Period)
			switch {
			case errors.Is(err, chat.ErrInvalidIntent):
				return ChatResponse{}, badRequest("invalid_intent")
			case errors.Is(err, chat.ErrInvalidPeriod):
				return ChatResponse{}, badRequest("invalid_period")
			case err != nil:
				return ChatResponse{}, err
			}
		default:
			via = "question"
			q := *req.Question
			if !utf8.ValidString(q) || strings.TrimSpace(q) == "" || utf8.RuneCountInString(q) > chat.MaxQuestionRunes {
				return ChatResponse{}, badRequest("invalid_question")
			}
			// Опорная дата роутера — as_of клиента, как у /ask и карточек: отчёты тоже считают «этот месяц» от последнего снимка
			// остатка, поэтому месяц без года в вопросе разбирается в тот же календарь. Данных нет — сегодняшняя дата.
			ref := today
			bal, err := h.Reports.Balance(ctx, clientID)
			if err != nil {
				return ChatResponse{}, err
			}
			if bal.AsOf != nil {
				ref = bal.AsOf.Time()
			}
			result = chat.Route(q, ref)
			if h.Model != nil && chat.NeedsModel(result, q) {
				var qc chatllm.Context
				if req.Context != nil {
					qc = *req.Context
				}
				out, err := h.Model.Ask(ctx, clientID, q, qc, ref, today)
				if err != nil {
					return ChatResponse{}, err
				}
				// В журнал только закрытые значения: способ, инструменты, причина, итог проверки текста и число токенов.
				log.Printf("chat: via=model tools=%s reason=%s analysis=%s tokens=%d", strings.Join(out.Log.Tools, ","), out.Log.Reason, out.Log.Analysis, out.Log.Tokens)
				if out.Fixed == nil {
					return chatResponseOfOutcome(out), nil
				}
				// Отказ модели действует всегда. «Не понял» от модели заменяет только «не понял» роутера: понятый роутером вопрос
				// (график, разбор, сравнение при недоступной модели) остаётся с ответом роутера.
				if out.Fixed.Status == chat.StatusRefusal || result.Status == chat.StatusUnclear {
					result = *out.Fixed
				}
			}
		}

		var answerer ChatAnswerer = chat.NewAssembler(h.Reports)
		if h.Answerer != nil {
			answerer = h.Answerer
		}
		ans, err := answerer.Answer(ctx, clientID, result, today)
		if err != nil && !errors.Is(err, chat.ErrUnverified) {
			return ChatResponse{}, err
		}
		// В журнал только способ, интент, статус и причина: текста вопроса и ответа там нет.
		log.Printf("chat: via=%s intent=%s status=%s reason=%s", via, result.Intent, ans.Status, result.Reason)
		return chatResponseOf(ans), nil
	})
}

// chatResponseOf переводит ответ пакета chat в JSON: списки всегда [], а не null.
func chatResponseOf(a chat.Answer) ChatResponse {
	resp := ChatResponse{
		Status:      string(a.Status),
		Disclaimer:  a.Disclaimer,
		Intent:      string(a.Intent),
		Title:       a.Title,
		Notes:       nonNil(a.Notes),
		Items:       make([]ChatItem, 0, len(a.Items)),
		Message:     a.Message,
		DataLine:    a.DataLine,
		Stale:       a.Stale,
		Suggestions: make([]ChatChip, 0, len(a.Suggestions)),
		Source:      chatSource,
	}
	if a.Period != "" {
		p := a.Period
		resp.Period = &p
	}
	if a.Headline != nil {
		resp.Headline = &ChatHeadline{Label: a.Headline.Label, Value: a.Headline.Value}
	}
	for _, it := range a.Items {
		resp.Items = append(resp.Items, ChatItem{Name: it.Name, Detail: it.Detail, Amount: it.Amount})
	}
	if a.AsOf != nil {
		asOf := a.AsOf.Format("2006-01-02")
		resp.AsOf = &asOf
	}
	for _, s := range a.Suggestions {
		chip := ChatChip{Label: s.Label, Intent: string(s.Intent)}
		if s.Period != "" {
			p := s.Period
			chip.Period = &p
		}
		resp.Suggestions = append(resp.Suggestions, chip)
	}
	return resp
}
