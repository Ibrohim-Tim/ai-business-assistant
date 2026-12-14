package handlers

import (
	"context"

	"github.com/google/uuid"

	"assistant-backend/internal/chatllm"
	"assistant-backend/internal/forecast"
	"assistant-backend/internal/messages"
	"assistant-backend/internal/reports"
)

// ChatMessageSource отдаёт чату сработавшие сообщения реестра, допущенные в чат (признак Chat записи): кассовый разрыв и расходы без
// категории. Находки «Контроля» и налоговые допущения сюда не входят: в них бывают названия контрагентов, которых у фактов чата быть не
// должно. Тексты берутся из реестра как есть: чат их показывает слово в слово, модель не переписывает.
type ChatMessageSource struct{ Reports *reports.Service }

var _ chatllm.MessageSource = ChatMessageSource{}

// ChatMessages — сообщения экранов «Расходы» (период по умолчанию) и «Деньги» (прогноз на 30 дней), допущенные в чат, по важности.
func (s ChatMessageSource) ChatMessages(ctx context.Context, clientID uuid.UUID) ([]chatllm.ChatMessage, error) {
	var f messages.Facts
	o, err := s.Reports.ExpensesOverview(ctx, clientID, "", "")
	if err != nil {
		return nil, mapExpenseErr(err)
	}
	if o.Uncategorized != nil {
		f.Expenses = &messages.ExpensesFacts{Period: o.Range + "/" + o.PeriodLabel, ShareBps: o.Uncategorized.ShareBps, TotalKopecks: o.Uncategorized.TotalKopecks}
	}
	fr, err := s.Reports.Forecast(ctx, clientID, 30)
	if err != nil {
		return nil, err
	}
	f.CashGap = cashGapOf(fr.Verdict)
	all := messages.Dedup(append(messages.Compute(messages.ScreenMoney, f), messages.Compute(messages.ScreenExpenses, f)...))
	var out []chatllm.ChatMessage
	for _, m := range messages.ChatFacts(messages.Sort(all)) {
		out = append(out, chatllm.ChatMessage{ID: m.ID, Importance: string(m.Importance), Text: m.Text})
	}
	return out, nil
}

// cashGapOf — факт кассового разрыва из вердикта прогноза: и «разрыв», и «разрыв только в осторожном сценарии» это разрыв; «денег хватает»
// и отсутствие вердикта это отсутствие факта.
func cashGapOf(v *forecast.Verdict) *messages.CashGapFacts {
	if v == nil || (v.Kind != forecast.VerdictGap && v.Kind != forecast.VerdictGapCautious) {
		return nil
	}
	return &messages.CashGapFacts{Gap: true, Text: v.Text, Sum: -v.Amount}
}
