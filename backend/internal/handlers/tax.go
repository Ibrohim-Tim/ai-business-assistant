package handlers

import (
	"context"
	"errors"
	"net/http"
	"strconv"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

// TaxHandler — «Налоги»: обзор, расчёт УСН и налоговый календарь. Клиент только из токена; нет профиля — 404 no_tax_profile, режим не поддерживается — 422 tax_regime_unsupported.
type TaxHandler struct{ Service *reports.Service }

// taxError переводит ошибки отчёта в ответы запроса.
func taxError(err error) error {
	switch {
	case errors.Is(err, reports.ErrNoTaxProfile):
		return &requestError{status: http.StatusNotFound, code: "no_tax_profile"}
	case errors.Is(err, reports.ErrTaxRegimeUnsupported):
		return &requestError{status: http.StatusUnprocessableEntity, code: "tax_regime_unsupported"}
	case errors.Is(err, reports.ErrInvalidPeriod):
		return badRequest("invalid_period")
	case errors.Is(err, reports.ErrInvalidTaxYear):
		return badRequest("invalid_year")
	}
	return err
}

func (h TaxHandler) Overview(c *gin.Context) {
	serve(c, "tax_overview", func(ctx context.Context, id uuid.UUID) (reports.TaxOverviewReport, error) {
		r, err := h.Service.TaxOverview(ctx, id)
		return r, taxError(err)
	})
}

func (h TaxHandler) Usn(c *gin.Context) {
	serve(c, "tax_usn", func(ctx context.Context, id uuid.UUID) (reports.TaxUsnReport, error) {
		year := 0
		if raw := c.Query("year"); raw != "" {
			y, err := strconv.Atoi(raw)
			if err != nil || strconv.Itoa(y) != raw {
				return reports.TaxUsnReport{}, badRequest("invalid_year")
			}
			year = y
		}
		r, err := h.Service.TaxUsn(ctx, id, c.DefaultQuery("period", "year"), year)
		return r, taxError(err)
	})
}

func (h TaxHandler) Calendar(c *gin.Context) {
	serve(c, "tax_calendar", func(ctx context.Context, id uuid.UUID) (reports.TaxCalendarReport, error) {
		r, err := h.Service.TaxCalendar(ctx, id, c.Query("filter"))
		return r, taxError(err)
	})
}
