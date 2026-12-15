package handlers

import (
	"context"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

// Общий разбор фильтра магазинов для всех маршрутов с `store_id` / `store_ids` (отчёты, графики, «Обзор», сообщения, «Магазины»): один
// источник правил набора (вынесено из expenses.go по аудиту 2026-12-15).

// storeParams читает из запроса оба параметра магазина: прежний `store_id` и набор `store_ids`.
func storeParams(c *gin.Context) (one, many string) {
	return c.Query("store_id"), c.Query("store_ids")
}

// StoreChecker отдаёт магазины клиента: ими проверяется набор из запроса и распознаётся полный набор.
type StoreChecker interface {
	ClientStoreIDs(ctx context.Context, clientID uuid.UUID) ([]uuid.UUID, error)
}

// maxStoreSet — сколько магазинов можно назвать в одном запросе (набор длиннее клиенту не нужен).
const maxStoreSet = 50

// parseStoreSet читает набор магазинов из `store_ids` (идентификаторы через запятую) или одного `store_id` (прежний параметр): оба сразу,
// пустой элемент, повтор, не канонический uuid и набор длиннее maxStoreSet это 400 invalid_store.
func parseStoreSet(one, many string) ([]uuid.UUID, error) {
	if one != "" && many != "" {
		return nil, badRequest("invalid_store")
	}
	raw := many
	if one != "" {
		raw = one
	}
	if raw == "" {
		return nil, nil
	}
	parts := strings.Split(raw, ",")
	if len(parts) > maxStoreSet {
		return nil, badRequest("invalid_store")
	}
	seen := map[uuid.UUID]bool{}
	out := make([]uuid.UUID, 0, len(parts))
	for _, p := range parts {
		id, err := uuid.Parse(p)
		if err != nil || id.String() != p || seen[id] {
			return nil, badRequest("invalid_store")
		}
		seen[id] = true
		out = append(out, id)
	}
	return out, nil
}

// scopeStore читает необязательные параметры `store_id` / `store_ids` (магазины тестовой разбивки): пусто — все магазины; не uuid, повтор,
// оба параметра сразу — 400 invalid_store; чужой или неизвестный магазин — 404 unknown_store (чужие данные не раскрываются). Набор, в который
// вошли все магазины клиента, это «Все магазины»: контекст не меняется, ответ прежний побайтно.
func scopeStore(ctx context.Context, checker StoreChecker, clientID uuid.UUID, one, many string) (context.Context, error) {
	ids, err := parseStoreSet(one, many)
	if err != nil || len(ids) == 0 {
		return ctx, err
	}
	all, err := checker.ClientStoreIDs(ctx, clientID)
	if err != nil {
		return ctx, err
	}
	mine := make(map[uuid.UUID]bool, len(all))
	for _, id := range all {
		mine[id] = true
	}
	for _, id := range ids {
		if !mine[id] {
			return ctx, &requestError{status: http.StatusNotFound, code: "unknown_store"}
		}
	}
	if len(ids) == len(mine) {
		return ctx, nil
	}
	return reports.WithStores(ctx, ids), nil
}
