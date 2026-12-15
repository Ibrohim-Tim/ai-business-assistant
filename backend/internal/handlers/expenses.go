package handlers

import (
	"context"
	"errors"
	"net/http"
	"strconv"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/decisions"
	"assistant-backend/internal/reports"
)

// ExpensesOverview — GET /v1/reports/expenses/overview?range=month|year|all&period=… (экран «Расходы»).
func (h *ReportsHandler) ExpensesOverview(c *gin.Context) {
	rng, period := c.Query("range"), c.Query("period")
	storeOne, storeMany := storeParams(c)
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
	name, rng, period, by := c.Query("name"), c.Query("range"), c.Query("period"), c.Query("by")
	storeOne, storeMany := storeParams(c)
	serve(c, "expenses_category", func(ctx context.Context, id uuid.UUID) (reports.ExpensesCategory, error) {
		ctx, err := h.scopeToStore(ctx, id, storeOne, storeMany)
		if err != nil {
			return reports.ExpensesCategory{}, err
		}
		out, err := h.Service.ExpensesCategory(ctx, id, name, rng, period, by)
		return out, mapExpenseErr(err)
	})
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
	serve(c, "expense_category", func(ctx context.Context, id uuid.UUID) (decisions.ExpenseResult, error) {
		var req expenseCategoryRequest
		if err := strictBody(c, maxDecisionBody, &req); err != nil || req.Key == "" || req.Category == "" {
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
