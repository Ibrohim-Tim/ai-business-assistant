package handlers

import (
	"context"
	"errors"
	"net/http"
	"strconv"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/debts"
	"assistant-backend/internal/models"
)

// DebtsHandler — экран «Долги»: список, карточка контрагента, срок оплаты контрагента. Клиент только из токена.
type DebtsHandler struct {
	Service *debts.Service
	DB      *gorm.DB
}

// sideOf переводит сторону запроса (customers | suppliers) в сторону данных.
func sideOf(s string) (string, bool) {
	switch s {
	case "customers":
		return models.DebtSideCustomer, true
	case "suppliers":
		return models.DebtSideSupplier, true
	}
	return "", false
}

func flag(c *gin.Context, name string) (bool, bool) {
	switch c.Query(name) {
	case "", "0":
		return false, true
	case "1":
		return true, true
	}
	return false, false
}

func queryInt(c *gin.Context, name string) (int, bool) {
	v := c.Query(name)
	if v == "" {
		return 0, true
	}
	n, err := strconv.Atoi(v)
	return n, err == nil && n >= 0 && n <= 1_000_000
}

// List — GET /v1/debts?side=customers|suppliers&sort=&filter=&hide_small=&hide_advances=&q=&limit=&offset=.
func (h *DebtsHandler) List(c *gin.Context) {
	serve(c, "debts", func(ctx context.Context, id uuid.UUID) (debts.Overview, error) {
		side, ok := sideOf(c.Query("side"))
		if !ok {
			return debts.Overview{}, badRequest("invalid_side")
		}
		hideSmall, ok1 := flag(c, "hide_small")
		hideAdv, ok2 := flag(c, "hide_advances")
		limit, ok3 := queryInt(c, "limit")
		offset, ok4 := queryInt(c, "offset")
		if !ok1 || !ok2 || !ok3 || !ok4 {
			return debts.Overview{}, badRequest("invalid_request")
		}
		p := debts.Params{Side: side, Sort: c.Query("sort"), Filter: c.Query("filter"), Bucket: c.Query("bucket"), HideSmall: hideSmall, HideAdvances: hideAdv, Query: c.Query("q"), Limit: limit, Offset: offset}
		if !p.Normalize() {
			return debts.Overview{}, badRequest("invalid_request")
		}
		return h.Service.Overview(ctx, id, p)
	})
}

// Counterparty — GET /v1/debts/counterparty?side=&name=: карточка; неизвестный контрагент клиента — 404.
func (h *DebtsHandler) Counterparty(c *gin.Context) {
	serve(c, "debts_counterparty", func(ctx context.Context, id uuid.UUID) (debts.Card, error) {
		side, ok := sideOf(c.Query("side"))
		name := c.Query("name")
		if !ok || name == "" || len([]rune(name)) > 255 {
			return debts.Card{}, badRequest("invalid_request")
		}
		card, err := h.Service.Counterparty(ctx, id, side, name)
		return card, mapDebtErr(err)
	})
}

type termBody struct {
	Side         string `json:"side"`
	Counterparty string `json:"counterparty"`
	Days         *int   `json:"days"`
}

// SetTerm — PUT /v1/debts/term {"side","counterparty","days"}: срок оплаты контрагента (0…365 дней), пересчёт сроков; ответ — карточка.
func (h *DebtsHandler) SetTerm(c *gin.Context) {
	var in termBody
	bodyErr := strictBody(c, maxSettingsBody, &in)
	serve(c, "debts_term_put", func(ctx context.Context, id uuid.UUID) (debts.Card, error) {
		side, ok := sideOf(in.Side)
		if bodyErr != nil || !ok || in.Counterparty == "" || len([]rune(in.Counterparty)) > 255 || in.Days == nil {
			return debts.Card{}, badRequest("invalid_request")
		}
		if err := debts.SetTerm(h.DB.WithContext(ctx), id, side, in.Counterparty, *in.Days); err != nil {
			return debts.Card{}, mapDebtErr(err)
		}
		card, err := h.Service.Counterparty(ctx, id, side, in.Counterparty)
		return card, mapDebtErr(err)
	})
}

// ClearTerm — DELETE /v1/debts/term?side=&name=: возврат контрагента к сроку клиента; ответ — карточка.
func (h *DebtsHandler) ClearTerm(c *gin.Context) {
	serve(c, "debts_term_delete", func(ctx context.Context, id uuid.UUID) (debts.Card, error) {
		side, ok := sideOf(c.Query("side"))
		name := c.Query("name")
		if !ok || name == "" || len([]rune(name)) > 255 {
			return debts.Card{}, badRequest("invalid_request")
		}
		if err := debts.ClearTerm(h.DB.WithContext(ctx), id, side, name); err != nil {
			return debts.Card{}, mapDebtErr(err)
		}
		card, err := h.Service.Counterparty(ctx, id, side, name)
		return card, mapDebtErr(err)
	})
}

func mapDebtErr(err error) error {
	switch {
	case err == nil:
		return nil
	case errors.Is(err, gorm.ErrRecordNotFound):
		return &requestError{status: http.StatusNotFound, code: "not_found"}
	case errors.Is(err, debts.ErrBadTerm):
		return badRequest("invalid_term")
	}
	return err
}
