package handlers

import (
	"context"
	"strconv"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/control"
	"assistant-backend/internal/forecast"
	"assistant-backend/internal/messages"
	"assistant-backend/internal/reports"
)

// MessagesHandler — GET /v1/messages?screen=<экран>: сообщения экрана из реестра (docs/design/messages.md). Клиент только из токена;
// маршрут на закрытой группе за подпиской, как отчёты.
type MessagesHandler struct {
	Reports      *reports.Service
	Control      *control.Service
	StoreChecker StoreChecker
}

// MessagesReply — ответ: не больше трёх сообщений экрана и сколько скрыто; all=1 отдаёт все.
type MessagesReply struct {
	Screen string             `json:"screen"`
	Items  []messages.Message `json:"items"`
	More   int                `json:"more"`
}

// Get — GET /v1/messages?screen=tax|tax_usn|expenses|control|money|overview[&period=…][&year=…][&range=…][&store_id=…][&all=1].
func (h *MessagesHandler) Get(c *gin.Context) {
	screen, period, year, rng, storeRaw, all := c.Query("screen"), c.Query("period"), c.Query("year"), c.Query("range"), c.Query("store_id"), c.Query("all")
	serve(c, "messages", func(ctx context.Context, id uuid.UUID) (MessagesReply, error) {
		if !messages.ValidScreen(screen) {
			return MessagesReply{}, badRequest("invalid_screen")
		}
		if all != "" && all != "1" {
			return MessagesReply{}, badRequest("invalid_all")
		}
		var f messages.Facts
		switch screen {
		case messages.ScreenTax, messages.ScreenTaxUsn:
			y := 0
			if screen == messages.ScreenTaxUsn && year != "" {
				v, err := parseYear(year)
				if err != nil {
					return MessagesReply{}, err
				}
				y = v
			}
			if screen == messages.ScreenTax {
				period = "year"
			}
			qs, err := h.Reports.TaxQuestions(ctx, id, period, y)
			if err != nil {
				return MessagesReply{}, taxError(err)
			}
			f.TaxPeriod, f.TaxQuestions = periodOrYear(period), qs
		case messages.ScreenExpenses:
			ctx, err := scopeStore(ctx, h.StoreChecker, id, storeRaw)
			if err != nil {
				return MessagesReply{}, err
			}
			o, err := h.Reports.ExpensesOverview(ctx, id, rng, period)
			if err != nil {
				return MessagesReply{}, mapExpenseErr(err)
			}
			if o.Uncategorized != nil {
				f.Expenses = &messages.ExpensesFacts{Period: o.Range + "/" + o.PeriodLabel, ShareBps: o.Uncategorized.ShareBps, TotalKopecks: o.Uncategorized.TotalKopecks}
			}
		case messages.ScreenControl:
			l, err := h.Control.Findings(ctx, id, false)
			if err != nil {
				return MessagesReply{}, err
			}
			f.Findings = l.Findings
		case messages.ScreenMoney, messages.ScreenOverview:
			r, err := h.Reports.Forecast(ctx, id, 30)
			if err != nil {
				return MessagesReply{}, err
			}
			if v := r.Verdict; v != nil && (v.Kind == forecast.VerdictGap || v.Kind == forecast.VerdictGapCautious) {
				f.CashGap = &messages.CashGapFacts{Gap: true, Text: v.Text, Sum: -v.Amount}
			}
		}
		items := messages.Compute(screen, f)
		more := 0
		if all != "1" {
			items, more = messages.Limit(items, messages.DefaultLimit)
		}
		if items == nil {
			items = []messages.Message{}
		}
		return MessagesReply{Screen: screen, Items: items, More: more}, nil
	})
}

func periodOrYear(p string) string {
	if p == "" {
		return "year"
	}
	return p
}

// parseYear читает год запроса строго: только цифры без знака и нулей впереди.
func parseYear(raw string) (int, error) {
	y, err := strconv.Atoi(raw)
	if err != nil || strconv.Itoa(y) != raw {
		return 0, badRequest("invalid_year")
	}
	return y, nil
}
