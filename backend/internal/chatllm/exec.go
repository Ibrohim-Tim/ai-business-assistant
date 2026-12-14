package chatllm

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/chat"
	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

// Backend — всё, что читают инструменты: шесть отчётов, изъятия из кассы и ряды графиков. *reports.Service удовлетворяет интерфейсу целиком.
type Backend interface {
	insights.Reports
	ChartBalanceSeries(ctx context.Context, clientID uuid.UUID, period string, months int) (reports.BalanceChart, error)
	ChartCashflowSeries(ctx context.Context, clientID uuid.UUID, period string, months int) (reports.CashflowChart, error)
	ChartExpensesByCategorySeries(ctx context.Context, clientID uuid.UUID, period string, top int) (reports.ExpensesChart, error)
	ChartReceivablesAgingSeries(ctx context.Context, clientID uuid.UUID) (reports.AgingChart, error)
	ChartPayments30dSeries(ctx context.Context, clientID uuid.UUID) (reports.PaymentsChart, error)
	ChartReceivablesDebtorsSeries(ctx context.Context, clientID uuid.UUID, bucket string) (reports.DebtorsChart, error)
	Withdrawals(ctx context.Context, clientID uuid.UUID, period string) (reports.WithdrawalsReport, error)
}

var _ Backend = (*reports.Service)(nil)

// Executor выполняет вызовы инструментов. Только чтение: ни одного метода записи у Backend нет.
type Executor struct {
	B   Backend
	asm *chat.Assembler
	// Messages — источник сообщений реестра для инструмента get_messages; nil — реестр не подключён.
	Messages MessageSource
}

// NewExecutor создаёт исполнитель.
func NewExecutor(b Backend) *Executor { return &Executor{B: b, asm: chat.NewAssembler(b)} }

// Run выполняет вызовы по порядку. Namer общий для запроса: токены сквозные. lines — строить ли тексты для модели (в режиме
// planner они не нужны, и контрагентов в таблицу имён читать не нужно). Ошибка отчёта возвращается как есть.
func (e *Executor) Run(ctx context.Context, clientID uuid.UUID, calls []Resolved, nm *Namer, lines bool, today time.Time) ([]Output, error) {
	if lines {
		if err := e.learnCounterparties(ctx, clientID, nm); err != nil {
			return nil, err
		}
	}
	outs := make([]Output, 0, len(calls))
	for _, c := range calls {
		o, err := e.one(ctx, clientID, c, nm, lines, today)
		if err != nil {
			return nil, err
		}
		for i := range o.Blocks {
			o.Blocks[i].Tool = c.Tool
		}
		outs = append(outs, o)
	}
	return outs, nil
}

// learnCounterparties запоминает имена всех контрагентов клиента (дебиторка и кредиторка) в порядке отчётов, чтобы любой текст
// результата (карточка «Обзора», подписи графиков) можно было очистить от настоящих имён.
func (e *Executor) learnCounterparties(ctx context.Context, clientID uuid.UUID, nm *Namer) error {
	rec, err := e.B.Receivables(ctx, clientID)
	if err != nil {
		return err
	}
	for _, it := range rec.Items {
		nm.Token(KindCounterparty, it.Counterparty)
	}
	pay, err := e.B.Payables(ctx, clientID)
	if err != nil {
		return err
	}
	for _, it := range pay.Items {
		nm.Token(KindCounterparty, it.Counterparty)
	}
	return nil
}

func (e *Executor) one(ctx context.Context, id uuid.UUID, c Resolved, nm *Namer, lines bool, today time.Time) (Output, error) {
	route := func(i chat.Intent, period string) chat.Result {
		return chat.Result{Status: chat.StatusRouted, Intent: i, Period: period}
	}
	switch c.Tool {
	case ToolBalance:
		return e.viaChat(ctx, id, c.Tool, []chat.Result{route(chat.BalanceNow, ""), route(chat.BalanceChange, "")}, nm, lines, false, today)
	case ToolExpenses:
		if c.Category != "" {
			return e.category(ctx, id, c, nm, lines, today)
		}
		return e.viaChat(ctx, id, c.Tool, []chat.Result{route(chat.ExpensesTop, c.Period), route(chat.ExpensesChange, c.Period)}, nm, lines, false, today)
	case ToolIncome:
		return e.viaChat(ctx, id, c.Tool, []chat.Result{route(chat.IncomeTotal, c.Period)}, nm, lines, false, today)
	case ToolProfit:
		return e.viaChat(ctx, id, c.Tool, []chat.Result{route(chat.ProfitChange, c.Period)}, nm, lines, false, today)
	case ToolReceivables:
		i := chat.ReceivablesTotal
		if c.Focus == "overdue" {
			i = chat.ReceivablesOverdue
		}
		return e.viaChat(ctx, id, c.Tool, []chat.Result{route(i, "")}, nm, lines, true, today)
	case ToolPayables:
		i := chat.PayablesTotal
		switch c.Focus {
		case "overdue":
			i = chat.PayablesOverdue
		case "due_week":
			i = chat.PayablesDueWeek
		}
		return e.viaChat(ctx, id, c.Tool, []chat.Result{route(i, "")}, nm, lines, true, today)
	case ToolDeadlines:
		return e.viaChat(ctx, id, c.Tool, []chat.Result{route(chat.DeadlinesNext, "")}, nm, lines, false, today)
	case ToolForecast:
		r := route(chat.BalanceForecast, "")
		r.Horizon, r.Scenario = c.Horizon, c.Scenario
		return e.viaChat(ctx, id, c.Tool, []chat.Result{r}, nm, lines, false, today)
	case ToolRunway:
		return e.viaChat(ctx, id, c.Tool, []chat.Result{route(chat.BalanceRunway, "")}, nm, lines, false, today)
	case ToolOverview:
		return e.viaChat(ctx, id, c.Tool, []chat.Result{route(chat.Overview, "")}, nm, lines, false, today)
	case ToolWithdrawals:
		return e.withdrawals(ctx, id, c, nm, lines, today)
	case ToolMessages:
		return e.attention(ctx, id, c, nm, lines)
	case ToolBalanceSeries, ToolCashflow, ToolChart:
		return e.chart(ctx, id, c, nm, lines, today)
	case ToolCompare:
		return e.compare(ctx, id, c, nm, lines, today)
	}
	return Output{}, ErrUnknownTool
}

// viaChat собирает результат существующим сборщиком ответов чата (его тексты уже проверены по фактам), переводит ответ в блоки
// экрана и строки для модели. counterparties — имена в списке это контрагенты: в строках для модели они заменяются токенами.
func (e *Executor) viaChat(ctx context.Context, id uuid.UUID, tool string, rs []chat.Result, nm *Namer, lines, counterparties bool, today time.Time) (Output, error) {
	out := Output{Tool: tool}
	for k, r := range rs {
		ans, err := e.asm.Answer(ctx, id, r, today)
		if err != nil && !errors.Is(err, chat.ErrUnverified) {
			return Output{}, err
		}
		if k == 0 {
			out.Title, out.AsOf, out.DataLine, out.Stale, out.Suggestions = ans.Title, ans.AsOf, ans.DataLine, ans.Stale, ans.Suggestions
		}
		out.Disclaimer = ans.Disclaimer
		if ans.Status == chat.AnswerNoData || ans.Status == chat.AnswerFailed || ans.Status == chat.AnswerUnclear || ans.Status == chat.AnswerRefusal {
			out.Empty, out.Message = true, ans.Message
			out.Blocks = []Block{{Type: "notes", Notes: []string{ans.Message}}}
			out.Lines = maskLines(nm, []string{ans.Message}, lines)
			return out, nil
		}
		appendAnswer(&out, ans, nm, lines, counterparties)
	}
	if lines && out.DataLine != "" {
		out.Lines = append(out.Lines, nm.Mask(out.DataLine))
	}
	return out, nil
}

func maskLines(nm *Namer, in []string, lines bool) []string {
	if !lines {
		return nil
	}
	out := make([]string, len(in))
	for i, l := range in {
		out[i] = nm.Mask(l)
	}
	return out
}

// appendAnswer добавляет блоки и строки одного ответа сборщика.
func appendAnswer(out *Output, a chat.Answer, nm *Namer, lines, counterparties bool) {
	if a.Headline != nil {
		out.Blocks = append(out.Blocks, Block{Type: "headline", Label: a.Headline.Label, Value: a.Headline.Value})
		if lines {
			out.Lines = append(out.Lines, nm.Mask(a.Headline.Label+": "+a.Headline.Value))
		}
	}
	if len(a.Notes) > 0 {
		out.Blocks = append(out.Blocks, Block{Type: "notes", Notes: append([]string(nil), a.Notes...)})
		out.Lines = append(out.Lines, maskLines(nm, a.Notes, lines)...)
	}
	if a.Message != "" {
		out.Blocks = append(out.Blocks, Block{Type: "notes", Notes: []string{a.Message}})
		out.Lines = append(out.Lines, maskLines(nm, []string{a.Message}, lines)...)
	}
	if len(a.Items) > 0 {
		items := make([]Item, len(a.Items))
		for i, it := range a.Items {
			items[i] = Item{Name: it.Name, Detail: it.Detail, Amount: it.Amount}
			if lines {
				name := it.Name
				if counterparties {
					name = nm.Token(KindCounterparty, it.Name)
				}
				out.Lines = append(out.Lines, nm.Mask(name+" — "+it.Detail+" — "+it.Amount))
			}
		}
		out.Blocks = append(out.Blocks, Block{Type: "items", Items: items})
	}
}

// findCategory — статья из данных клиента по названию без учёта регистра и пробелов по краям.
func findCategory(cats []reports.ExpenseCategory, name string) (reports.ExpenseCategory, bool) {
	name = strings.ToLower(strings.TrimSpace(name))
	for _, c := range cats {
		if strings.ToLower(strings.TrimSpace(c.Category)) == name {
			return c, true
		}
	}
	return reports.ExpenseCategory{}, false
}
