package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/decisions"
	"assistant-backend/internal/reports"
)

// ExpensesOverview — GET /v1/reports/expenses/overview?range=month|year|all&period=… (экран «Расходы»).
func (h *ReportsHandler) ExpensesOverview(c *gin.Context) {
	rng, period, storeOne, storeMany := c.Query("range"), c.Query("period"), c.Query("store_id"), c.Query("store_ids")
	serve(c, "expenses_overview", func(ctx context.Context, id uuid.UUID) (reports.ExpensesOverview, error) {
		ctx, err := h.scopeToStore(ctx, id, storeOne, storeMany)
		if err != nil {
			return reports.ExpensesOverview{}, err
		}
		out, err := h.Service.ExpensesOverview(ctx, id, rng, period)
		return out, mapExpenseErr(err)
	})
}

// ExpensesCategory — GET /v1/reports/expenses/category?name=…&range=…&period=…&by=suppliers|payments (экран статьи).
func (h *ReportsHandler) ExpensesCategory(c *gin.Context) {
	name, rng, period, by, storeOne, storeMany := c.Query("name"), c.Query("range"), c.Query("period"), c.Query("by"), c.Query("store_id"), c.Query("store_ids")
	serve(c, "expenses_category", func(ctx context.Context, id uuid.UUID) (reports.ExpensesCategory, error) {
		ctx, err := h.scopeToStore(ctx, id, storeOne, storeMany)
		if err != nil {
			return reports.ExpensesCategory{}, err
		}
		out, err := h.Service.ExpensesCategory(ctx, id, name, rng, period, by)
		return out, mapExpenseErr(err)
	})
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

// scopeToStore — для отчётов «Расходы».
func (h *ReportsHandler) scopeToStore(ctx context.Context, clientID uuid.UUID, one, many string) (context.Context, error) {
	return scopeStore(ctx, h.Service, clientID, one, many)
}

// ExpensesReview — GET /v1/reports/expenses/review?offset=&limit= (платежи без категории).
func (h *ReportsHandler) ExpensesReview(c *gin.Context) {
	offset, errO := pageParam(c, "offset")
	limit, errL := pageParam(c, "limit")
	serve(c, "expenses_review", func(ctx context.Context, id uuid.UUID) (reports.ExpensesReview, error) {
		if errO != nil || errL != nil {
			return reports.ExpensesReview{}, badRequest("invalid_page")
		}
		out, err := h.Service.ExpensesReview(ctx, id, offset, limit)
		return out, mapExpenseErr(err)
	})
}

// pageParam читает необязательный неотрицательный целый параметр запроса; пусто это 0.
func pageParam(c *gin.Context, name string) (int, error) {
	raw := c.Query(name)
	if raw == "" {
		return 0, nil
	}
	n, err := strconv.Atoi(raw)
	if err != nil || n < 0 {
		return 0, errors.New("bad")
	}
	return n, nil
}

func mapExpenseErr(err error) error {
	switch {
	case errors.Is(err, reports.ErrInvalidRange):
		return badRequest("invalid_range")
	case errors.Is(err, reports.ErrInvalidBy):
		return badRequest("invalid_by")
	case errors.Is(err, reports.ErrInvalidCategory):
		return badRequest("invalid_category")
	case errors.Is(err, reports.ErrInvalidPage):
		return badRequest("invalid_page")
	}
	return err
}

// maxDecisionBody — тело записи решения: ключ платежа и название статьи, килобайт с запасом.
const maxDecisionBody = 4 << 10

// DecisionsHandler — запись решений пользователя (POST /v1/expenses/category).
type DecisionsHandler struct{ Service *decisions.Service }

type expenseCategoryRequest struct {
	Key      string `json:"key"`
	Category string `json:"category"`
	Remember bool   `json:"remember"`
}

// ExpenseCategory — POST /v1/expenses/category. Тело {"key","category","remember"}, неизвестные поля и лишний текст отвергаются (400
// invalid_request); неизвестная статья 400 invalid_category, чужой или неизвестный платёж 404 not_found. Клиент только из токена.
func (h *DecisionsHandler) ExpenseCategory(c *gin.Context) {
	dec := json.NewDecoder(http.MaxBytesReader(c.Writer, c.Request.Body, maxDecisionBody))
	dec.DisallowUnknownFields()
	serve(c, "expense_category", func(ctx context.Context, id uuid.UUID) (decisions.ExpenseResult, error) {
		var req expenseCategoryRequest
		if err := dec.Decode(&req); err != nil || dec.More() || req.Key == "" || req.Category == "" {
			return decisions.ExpenseResult{}, badRequest("invalid_request")
		}
		res, err := h.Service.SetExpenseCategory(ctx, id, req.Key, req.Category, req.Remember)
		switch {
		case errors.Is(err, decisions.ErrNotFound):
			return decisions.ExpenseResult{}, &requestError{status: http.StatusNotFound, code: "not_found"}
		case errors.Is(err, decisions.ErrInvalidCategory):
			return decisions.ExpenseResult{}, badRequest("invalid_category")
		}
		return res, err
	})
}
