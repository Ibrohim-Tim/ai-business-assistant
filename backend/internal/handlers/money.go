package handlers

import (
	"context"
	"strconv"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/forecast"
	"assistant-backend/internal/reports"
)

type MoneyHandler struct{ Service *reports.Service }

func (h MoneyHandler) Forecast(c *gin.Context) {
	serve(c, "forecast", func(ctx context.Context, id uuid.UUID) (reports.ForecastReport, error) {
		raw := c.DefaultQuery("horizon", "30")
		days, err := strconv.Atoi(raw)
		if err != nil || strconv.Itoa(days) != raw || !forecast.ValidHorizon(days) {
			return reports.ForecastReport{}, badRequest("invalid_horizon")
		}
		return h.Service.Forecast(ctx, id, days)
	})
}

func (h MoneyHandler) Flow(c *gin.Context) {
	serve(c, "money_flow", func(ctx context.Context, id uuid.UUID) (reports.MoneyFlowReport, error) {
		r, err := h.Service.MoneyFlow(ctx, id, c.Query("period"))
		if err == reports.ErrInvalidPeriod {
			return r, badRequest("invalid_period")
		}
		return r, err
	})
}
