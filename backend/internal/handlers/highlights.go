package handlers

import (
	"context"
	"errors"
	"log"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/insights"
)

// TrendReply — изменение плитки: направление из закрытого списка (up, down, flat) и готовый текст.
type TrendReply struct {
	Direction string `json:"direction"`
	Text      string `json:"text"`
}

// TileReply — одна плитка карточки наверху «Обзора». Только готовые строки и закрытые списки (id, tone, target): суммы, имена и
// даты отдельными полями не идут, клиент ничего не считает и не форматирует. Незнакомые значения id, tone и target клиент обязан
// переживать (список расширяется без смены контракта). trend необязателен: ключа нет, пока изменения нет.
type TileReply struct {
	ID      string      `json:"id"`
	Value   string      `json:"value"`
	Caption string      `json:"caption"`
	Trend   *TrendReply `json:"trend,omitempty"`
	Tone    string      `json:"tone"`
	Target  string      `json:"target"`
	// Scope — по чему посчитана плитка: store (выбран магазин и плитка делится по магазинам) или company.
	Scope string `json:"scope"`
}

// HighlightsResponse — ответ GET /v1/assistant/highlights. as_of — дата самых старых данных среди показанных плиток (null, если
// плиток нет); tiles — от 2 до 4 плиток в порядке приоритета или пустой список (в JSON всегда [], не null).
type HighlightsResponse struct {
	AsOf  *string     `json:"as_of"`
	Tiles []TileReply `json:"tiles"`
	// Withdrawals — строка «Изъято из кассы» под карточкой; ключа нет, пока сумма за три месяца равна нулю (docs/design/cash-withdrawals.md).
	Withdrawals *WithdrawalsLine `json:"withdrawals,omitempty"`
}

// WithdrawalsLine — готовая строка и пояснение; нажатие ведёт на «Остаток» (target из закрытого списка плиток).
type WithdrawalsLine struct {
	Headline    string `json:"headline"`
	Explanation string `json:"explanation"`
	Target      string `json:"target"`
}

// Highlights — GET /v1/assistant/highlights. Модель не вызывается: плитки строит код по тем же отчётам, что daily-insight. Клиент
// только из токена (serve); ответ не кэшируется (no-store), данные читаются из БД при каждом запросе.
func (h *AssistantHandler) Highlights(c *gin.Context) {
	storeOne, storeMany := c.Query("store_id"), c.Query("store_ids")
	serve(c, "highlights", func(ctx context.Context, clientID uuid.UUID) (HighlightsResponse, error) {
		if h.HighlightSource == nil {
			return HighlightsResponse{}, errors.New("highlights: источник плиток не задан")
		}
		if h.StoreChecker != nil {
			var err error
			if ctx, err = scopeStore(ctx, h.StoreChecker, clientID, storeOne, storeMany); err != nil {
				return HighlightsResponse{}, err
			}
		} else if storeOne != "" || storeMany != "" {
			return HighlightsResponse{}, badRequest("invalid_store")
		}
		hl, err := insights.BuildHighlights(ctx, h.HighlightSource, clientID)
		if err != nil {
			return HighlightsResponse{}, err
		}
		resp := highlightsResponseOf(hl)
		if h.WithdrawalSource != nil {
			rep, err := h.WithdrawalSource.Withdrawals(ctx, clientID, "")
			switch {
			case err != nil:
				log.Printf("highlights: строка изъятий не прочитана: %v", err)
			case rep.Shown:
				resp.Withdrawals = &WithdrawalsLine{Headline: rep.Headline, Explanation: rep.Explanation, Target: string(insights.TargetBalance)}
			}
		}
		return resp, nil
	})
}

// highlightsResponseOf собирает тело ответа.
func highlightsResponseOf(hl insights.Highlights) HighlightsResponse {
	resp := HighlightsResponse{Tiles: make([]TileReply, 0, len(hl.Tiles))}
	for _, t := range hl.Tiles {
		reply := TileReply{
			ID: string(t.ID), Value: t.Value, Caption: t.Caption, Tone: string(t.Tone), Target: string(t.Target), Scope: string(t.Scope),
		}
		if t.Trend != nil {
			reply.Trend = &TrendReply{Direction: string(t.Trend.Direction), Text: t.Trend.Text}
		}
		resp.Tiles = append(resp.Tiles, reply)
	}
	if hl.AsOf != nil {
		asOf := hl.AsOf.Time().Format("2006-01-02")
		resp.AsOf = &asOf
	}
	return resp
}
