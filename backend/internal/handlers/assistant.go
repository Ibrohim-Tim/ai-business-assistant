package handlers

import (
	"context"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/insights"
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
	// ModelDeadline — сколько этот маршрут ждёт модель. Короче клиентского таймаута
	// (там верхняя граница для остальных маршрутов): по истечении берётся шаблон.
	ModelDeadline time.Duration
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
		card := h.Narrator.Card(modelCtx, ev)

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
