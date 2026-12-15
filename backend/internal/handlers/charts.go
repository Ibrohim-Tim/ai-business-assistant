package handlers

import (
	"context"
	"errors"
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

// ChartsHandler — раздел «Графики»: ряды из тех же данных, что отчёты.
type ChartsHandler struct {
	Service *reports.Service
}

// Series — GET /v1/charts/series?metric=…
//
//	metric=balance|cashflow         period (как у отчётов: "", this_month, last_month, YYYY-MM — последний месяц ряда),
//	                                months (1–24, по умолчанию 6)
//	metric=expenses_by_category     period (месяц), top (1–10, по умолчанию 6)
//	                                store_id (необязательно, только cashflow и expenses_by_category): ряд по магазину тестовой разбивки;
//	                                у остальных метрик параметр не используется (баланс, долги и платежи по магазинам не делятся)
//	metric=receivables_aging|payments_30d  без параметров
//	metric=receivables_debtors      bucket (обязателен: current, overdue_1_30, overdue_31_60, overdue_60_plus, no_due_date, unknown)
//
// Параметры, не относящиеся к метрике, проверяются на синтаксис, если заданы, и не используются (bucket — на допустимое
// значение). Неизвестная или отсутствующая метрика — 400 invalid_metric, неверные параметры — 400 invalid_period,
// invalid_months, invalid_top, invalid_bucket (в том числе когда у receivables_debtors корзины нет). Ответ
// собирается через serve: клиент только из токена, Cache-Control: no-store, сбой БД — 500 без подробностей. Подписка
// проверяется до обработчика (группа /v1/charts за RequireSubscription).
func (h *ChartsHandler) Series(c *gin.Context) {
	metric, period, storeOne, storeMany := c.Query("metric"), c.Query("period"), c.Query("store_id"), c.Query("store_ids")
	monthsRaw, topRaw, bucket := c.Query("months"), c.Query("top"), c.Query("bucket")

	// Параметры разбираются внутри compute, уже после проверки клиента из токена (как тело запроса у /ask).
	params := func() (months, top int, err error) {
		if months, err = intParam(monthsRaw, reports.ChartDefaultMonths, "invalid_months"); err != nil {
			return 0, 0, err
		}
		if top, err = intParam(topRaw, reports.ChartDefaultTop, "invalid_top"); err != nil {
			return 0, 0, err
		}
		if err = reports.CheckPeriodSyntax(period); err != nil {
			return 0, 0, err
		}
		if bucket != "" && !reports.ValidAgingBucket(bucket) {
			return 0, 0, &requestError{status: http.StatusBadRequest, code: "invalid_bucket"}
		}
		return months, top, nil
	}

	switch metric {
	case reports.ChartBalance:
		serve(c, "charts balance", func(ctx context.Context, id uuid.UUID) (reports.BalanceChart, error) {
			months, _, err := params()
			if err != nil {
				return reports.BalanceChart{}, err
			}
			out, err := h.Service.ChartBalanceSeries(ctx, id, period, months)
			return out, chartError(err)
		})
	case reports.ChartCashflow:
		serve(c, "charts cashflow", func(ctx context.Context, id uuid.UUID) (reports.CashflowChart, error) {
			months, _, err := params()
			if err != nil {
				return reports.CashflowChart{}, err
			}
			if ctx, err = scopeStore(ctx, h.Service, id, storeOne, storeMany); err != nil {
				return reports.CashflowChart{}, err
			}
			out, err := h.Service.ChartCashflowSeries(ctx, id, period, months)
			return out, chartError(err)
		})
	case reports.ChartExpensesByCategory:
		serve(c, "charts expenses_by_category", func(ctx context.Context, id uuid.UUID) (reports.ExpensesChart, error) {
			_, top, err := params()
			if err != nil {
				return reports.ExpensesChart{}, err
			}
			if ctx, err = scopeStore(ctx, h.Service, id, storeOne, storeMany); err != nil {
				return reports.ExpensesChart{}, err
			}
			out, err := h.Service.ChartExpensesByCategorySeries(ctx, id, period, top)
			return out, chartError(err)
		})
	case reports.ChartReceivablesAging:
		serve(c, "charts receivables_aging", func(ctx context.Context, id uuid.UUID) (reports.AgingChart, error) {
			if _, _, err := params(); err != nil {
				return reports.AgingChart{}, err
			}
			return h.Service.ChartReceivablesAgingSeries(ctx, id)
		})
	case reports.ChartPayments30d:
		serve(c, "charts payments_30d", func(ctx context.Context, id uuid.UUID) (reports.PaymentsChart, error) {
			if _, _, err := params(); err != nil {
				return reports.PaymentsChart{}, err
			}
			return h.Service.ChartPayments30dSeries(ctx, id)
		})
	case reports.ChartReceivablesDebtors:
		serve(c, "charts receivables_debtors", func(ctx context.Context, id uuid.UUID) (reports.DebtorsChart, error) {
			if _, _, err := params(); err != nil {
				return reports.DebtorsChart{}, err
			}
			out, err := h.Service.ChartReceivablesDebtorsSeries(ctx, id, bucket)
			return out, chartError(err)
		})
	default:
		serve(c, "charts", func(context.Context, uuid.UUID) (struct{}, error) {
			return struct{}{}, &requestError{status: http.StatusBadRequest, code: "invalid_metric"}
		})
	}
}

// intParam разбирает целый параметр запроса: пусто — def, только цифры (без знака и пробелов), не больше 3 знаков.
func intParam(raw string, def int, code string) (int, error) {
	if raw == "" {
		return def, nil
	}
	if len(raw) > 3 {
		return 0, &requestError{status: http.StatusBadRequest, code: code}
	}
	n := 0
	for _, r := range raw {
		if r < '0' || r > '9' {
			return 0, &requestError{status: http.StatusBadRequest, code: code}
		}
		n = n*10 + int(r-'0')
	}
	return n, nil
}

// chartError переводит ошибки параметров построителя в 400; остальное (сбой БД) оставляет как есть: serve ответит 500.
func chartError(err error) error {
	switch {
	case errors.Is(err, reports.ErrInvalidMonths):
		return &requestError{status: http.StatusBadRequest, code: "invalid_months"}
	case errors.Is(err, reports.ErrInvalidTop):
		return &requestError{status: http.StatusBadRequest, code: "invalid_top"}
	case errors.Is(err, reports.ErrInvalidBucket):
		return &requestError{status: http.StatusBadRequest, code: "invalid_bucket"}
	}
	return err
}
