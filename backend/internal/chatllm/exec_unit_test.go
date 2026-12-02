package chatllm

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// stubProfit — исполнитель с подставными отчётами прибыли: крайние случаи сравнения периодов без базы.
type stubProfit struct {
	Backend
	prof map[string]reports.ProfitReport
}

func (s stubProfit) Profit(_ context.Context, _ uuid.UUID, period string) (reports.ProfitReport, error) {
	if rep, ok := s.prof[period]; ok {
		return rep, nil
	}
	return reports.ProfitReport{}, reports.ErrInvalidPeriod
}

func (s stubProfit) Receivables(context.Context, uuid.UUID) (reports.ReceivablesReport, error) {
	return reports.ReceivablesReport{}, nil
}

func (s stubProfit) Payables(context.Context, uuid.UUID) (reports.PayablesReport, error) {
	return reports.PayablesReport{}, nil
}

func rdate(y int, m time.Month, d int) *reports.Date {
	v := reports.Date(time.Date(y, m, d, 0, 0, 0, 0, time.UTC))
	return &v
}

func i64(v int64) *int64 { return &v }

func profitRep(partial bool, income, expense int64) reports.ProfitReport {
	view := reports.PeriodView{Key: "2026-08", From: *rdate(2026, 8, 1), To: *rdate(2026, 8, 31), Partial: partial}
	return reports.ProfitReport{AsOf: rdate(2026, 9, 29), Period: &view, IncomeKopecks: i64(income), ExpenseKopecks: i64(expense), ProfitKopecks: i64(income - expense)}
}

func compareOutput(t *testing.T, metric string, a, b reports.ProfitReport) Output {
	t.Helper()
	ex := NewExecutor(stubProfit{prof: map[string]reports.ProfitReport{"this_month": a, "last_month": b}})
	outs, err := ex.Run(context.Background(), uuid.New(), []Resolved{{Tool: ToolCompare, Metric: metric, PeriodA: "this_month", PeriodB: "last_month"}}, NewNamer(), true, time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC))
	if err != nil || len(outs) != 1 {
		t.Fatal(outs, err)
	}
	return outs[0]
}

func TestСравнениеКрайниеСлучаи(t *testing.T) {
	// ноль в базе: процент не считается
	o := compareOutput(t, "income", profitRep(false, 500_000, 0), profitRep(false, 0, 0))
	if !lineWith(o, "Процент не считается") || lineWith(o, "%") {
		t.Errorf("нулевая база: %q", o.Lines)
	}
	// база 1 копейка: процент считается (граница «ноль» строгая)
	o = compareOutput(t, "income", profitRep(false, 500_000, 0), profitRep(false, 1, 0))
	if lineWith(o, "Процент не считается") || !lineWith(o, "%") {
		t.Errorf("база в одну копейку: %q", o.Lines)
	}
	// значения совпадают
	o = compareOutput(t, "expenses", profitRep(false, 0, 700_000), profitRep(false, 0, 700_000))
	if !lineWith(o, "Значения совпадают.") || lineWith(o, "%") {
		t.Errorf("равные значения: %q", o.Lines)
	}
	// отрицательная база (убыток прошлого месяца): процент от модуля базы, знак по разнице
	o = compareOutput(t, "profit", profitRep(false, 300_000, 100_000), profitRep(false, 100_000, 300_000))
	pct, _ := format.WholePercent(int((200_000 + 200_000) * 10000 / 200_000))
	if !lineWith(o, signedRub(400_000)+" ("+pct+")") {
		t.Errorf("убыток в базе: ждали %s (%s) в %q", signedRub(400_000), pct, o.Lines)
	}
	// падение: знак минус и отрицательный процент
	o = compareOutput(t, "income", profitRep(false, 100_000, 0), profitRep(false, 400_000, 0))
	pct, _ = format.WholePercent(int(-300_000 * 10000 / 400_000))
	if !lineWith(o, signedRub(-300_000)+" ("+pct+")") {
		t.Errorf("падение: %q", o.Lines)
	}
	// неполные периоды: замечание есть; у законченных его нет
	if o := compareOutput(t, "income", profitRep(true, 1, 0), profitRep(false, 2, 0)); !lineWith(o, "ещё не закончился") {
		t.Errorf("неполный период без замечания: %q", o.Lines)
	}
	if o := compareOutput(t, "income", profitRep(false, 1, 0), profitRep(false, 2, 0)); lineWith(o, "ещё не закончился") {
		t.Errorf("замечание у законченных периодов: %q", o.Lines)
	}
	// у одного из периодов нет данных
	empty := reports.ProfitReport{}
	if o := compareOutput(t, "income", empty, profitRep(false, 2, 0)); !o.Empty || o.Message != noDataMessage {
		t.Errorf("нет данных: %+v", o)
	}
}

func TestПризнакУстаревшихДанныхЗаТриДня(t *testing.T) {
	today := time.Date(2026, 9, 30, 12, 0, 0, 0, time.UTC)
	for _, c := range []struct {
		asOf  *reports.Date
		stale bool
	}{
		{rdate(2026, 9, 30), false}, {rdate(2026, 9, 27), false}, {rdate(2026, 9, 26), true}, {rdate(2026, 9, 1), true},
	} {
		var o Output
		dataInfo(&o, c.asOf, today)
		if o.Stale != c.stale || o.AsOf == nil || !strings.HasPrefix(o.DataLine, "Данные на ") {
			t.Errorf("%v: %+v", c.asOf.Time(), o)
		}
	}
	var o Output
	dataInfo(&o, nil, today)
	if o.AsOf != nil || o.DataLine != "" || o.Stale {
		t.Errorf("без даты: %+v", o)
	}
}

func TestГодыИзОтдельногоУпоминания(t *testing.T) {
	f := NewFactSet()
	f.Add("в 2026 году")
	for _, m := range Scan("за 2026") {
		if !f.Has(m) {
			t.Error("год из отдельного упоминания не стал фактом")
		}
	}
	for _, m := range Scan("за 2025") {
		if f.Has(m) {
			t.Error("чужой год принят")
		}
	}
}
