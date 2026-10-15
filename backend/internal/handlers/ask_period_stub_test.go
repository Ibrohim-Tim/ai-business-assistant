package handlers

import (
	"context"
	"testing"

	"github.com/google/uuid"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

// expensesOnlyStub отвечает на любой период «данных нет» и считает вызовы; другие отчёты не заданы
// (вызов упадёт паникой). Нужен, чтобы увидеть проверку формата периода в самом handler, а не в отчёте.
type expensesOnlyStub struct {
	insights.Reports
	periods []string
}

func (s *expensesOnlyStub) Expenses(_ context.Context, _ uuid.UUID, period string) (reports.ExpensesReport, error) {
	s.periods = append(s.periods, period)
	return reports.ExpensesReport{}, nil
}

// Неверный формат периода у expenses отвергает handler до обращения к данным; верный доходит до отчёта.
func TestAskExpensesPeriodSyntaxIsCheckedBeforeTheReport(t *testing.T) {
	stub := &expensesOnlyStub{}
	h := &AssistantHandler{Reports: stub, Narrator: insights.NewNarrator(nil)}
	r := assistantEngine(h)
	client := uuid.New()

	for _, p := range []string{"garbage", "2026-13", "2026-9", "THIS_MONTH", " 2026-09", "2026-09-01", "10000-01"} {
		w := postAsk(r, client, `{"report":"expenses","period":"`+p+`"}`)
		if w.Code != 400 || w.Body.String() != `{"error":"invalid_period"}` {
			t.Errorf("период %q: %d %s", p, w.Code, w.Body.String())
		}
	}
	if len(stub.periods) != 0 {
		t.Errorf("отчёт вызван для неверного формата: %v", stub.periods)
	}
	for _, p := range []string{"this_month", "last_month", "2026-09"} {
		if w := postAsk(r, client, `{"report":"expenses","period":"`+p+`"}`); w.Code != 200 {
			t.Errorf("период %q: %d %s", p, w.Code, w.Body.String())
		}
	}
	if len(stub.periods) != 3 {
		t.Errorf("вызовов отчёта %d, ожидалось 3: %v", len(stub.periods), stub.periods)
	}
}
