package handlers

import (
	"context"
	"errors"
	"log"
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/middleware"
	"assistant-backend/internal/reports"
)

// ReportsHandler — HTTP-слой шести отчётов (GET /v1/reports/...). Тонкий:
// вся логика в reports.Service, а общий каркас — serve.
type ReportsHandler struct {
	Service *reports.Service
}

// serve — единственное место, где для отчётов:
//   - достаётся client_id аутентифицированного клиента (только из контекста,
//     который заполнил middleware.RequireAuth, никогда из запроса);
//   - ErrInvalidPeriod превращается в 400, а любая другая ошибка — в 500
//     без текста ошибки (подробности только в серверный лог);
//   - ставится Cache-Control: no-store: финансовые данные клиента не должны
//     оседать в кэшах — и на успехе, и на ошибках.
//
// Все шесть хендлеров идут через serve, поэтому расходиться по мелочам им
// не в чем.
func serve[T any](c *gin.Context, name string, compute func(ctx context.Context, clientID uuid.UUID) (T, error)) {
	c.Header("Cache-Control", "no-store")

	// Недостижимо, пока маршрут в группе protected (RequireAuth прерывает
	// цепочку при любом отказе). Если маршрут по ошибке зарегистрирован вне
	// группы — закрываемся: это неверно настроенный сервер (500), а не
	// неавторизованный клиент (401). uuid.Nil отвергаем так же: ClientIDFrom
	// проверяет только тип значения.
	clientID, ok := middleware.ClientIDFrom(c)
	if !ok || clientID == uuid.Nil {
		log.Printf("reports %s: client id отсутствует в контексте (маршрут вне группы protected?)", name)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}

	report, err := compute(c.Request.Context(), clientID)
	if err != nil {
		var bad *requestError
		if errors.As(err, &bad) {
			c.JSON(bad.status, gin.H{"error": bad.code})
			return
		}
		if errors.Is(err, reports.ErrInvalidPeriod) {
			c.JSON(http.StatusBadRequest, gin.H{"error": "invalid_period"})
			return
		}
		log.Printf("reports %s: %v", name, err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}

	c.JSON(http.StatusOK, report)
}

// requestError — ошибка в запросе клиента: serve отвечает статусом и кодом без
// подробностей. Так тело запроса разбирается внутри compute, уже после проверки
// клиента из токена.
type requestError struct {
	status int
	code   string
}

func (e *requestError) Error() string { return e.code }

// Balance — GET /v1/reports/balance.
func (h *ReportsHandler) Balance(c *gin.Context) {
	serve(c, "balance", h.Service.Balance)
}

// Receivables — GET /v1/reports/receivables.
func (h *ReportsHandler) Receivables(c *gin.Context) {
	serve(c, "receivables", h.Service.Receivables)
}

// Payables — GET /v1/reports/payables.
func (h *ReportsHandler) Payables(c *gin.Context) {
	serve(c, "payables", h.Service.Payables)
}

// Deadlines — GET /v1/reports/deadlines.
func (h *ReportsHandler) Deadlines(c *gin.Context) {
	serve(c, "deadlines", h.Service.Deadlines)
}

// Expenses — GET /v1/reports/expenses?period=... Параметр period (this_month,
// last_month, YYYY-MM) передаётся как есть: пустой или отсутствующий —
// дефолт this_month внутри reports.ParsePeriod, хендлер ничего не подставляет.
func (h *ReportsHandler) Expenses(c *gin.Context) {
	period := c.Query("period")
	serve(c, "expenses", func(ctx context.Context, clientID uuid.UUID) (reports.ExpensesReport, error) {
		return h.Service.Expenses(ctx, clientID, period)
	})
}

// Withdrawals — GET /v1/reports/withdrawals?period=... (period как у Expenses): изъятия из кассы за месяц и за три месяца.
func (h *ReportsHandler) Withdrawals(c *gin.Context) {
	period := c.Query("period")
	serve(c, "withdrawals", func(ctx context.Context, clientID uuid.UUID) (reports.WithdrawalsReport, error) {
		return h.Service.Withdrawals(ctx, clientID, period)
	})
}

// Profit — GET /v1/reports/profit?period=... (period как у Expenses).
func (h *ReportsHandler) Profit(c *gin.Context) {
	period := c.Query("period")
	serve(c, "profit", func(ctx context.Context, clientID uuid.UUID) (reports.ProfitReport, error) {
		return h.Service.Profit(ctx, clientID, period)
	})
}
