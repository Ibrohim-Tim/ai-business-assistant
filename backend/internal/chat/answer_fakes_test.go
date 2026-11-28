package chat

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

// Подставные отчёты для тестов сборки ответов без базы. Все данные вымышленные.

var _ insights.Reports = (*fakeReports)(nil)

type fakeReports struct {
	bal  reports.BalanceReport
	rec  reports.ReceivablesReport
	pay  reports.PayablesReport
	dl   reports.DeadlinesReport
	exp  map[string]reports.ExpensesReport // по ключу периода роутера; нет ключа — ErrInvalidPeriod
	prof map[string]reports.ProfitReport
	err  error
	// чужой клиент: отчёты другого клиента отдаются только ему
	other     uuid.UUID
	otherBal  reports.BalanceReport
	calls     []string
	lastAsked uuid.UUID
}

func (f *fakeReports) note(name string, id uuid.UUID) error {
	f.calls = append(f.calls, name)
	f.lastAsked = id
	return f.err
}

func (f *fakeReports) Balance(_ context.Context, id uuid.UUID) (reports.BalanceReport, error) {
	if err := f.note("balance", id); err != nil {
		return reports.BalanceReport{}, err
	}
	if f.other != uuid.Nil && id == f.other {
		return f.otherBal, nil
	}
	return f.bal, nil
}

func (f *fakeReports) Receivables(_ context.Context, id uuid.UUID) (reports.ReceivablesReport, error) {
	return f.rec, f.note("receivables", id)
}

func (f *fakeReports) Payables(_ context.Context, id uuid.UUID) (reports.PayablesReport, error) {
	return f.pay, f.note("payables", id)
}

func (f *fakeReports) Deadlines(_ context.Context, id uuid.UUID) (reports.DeadlinesReport, error) {
	return f.dl, f.note("deadlines", id)
}

func (f *fakeReports) Expenses(_ context.Context, id uuid.UUID, period string) (reports.ExpensesReport, error) {
	if err := f.note("expenses:"+period, id); err != nil {
		return reports.ExpensesReport{}, err
	}
	if rep, ok := f.exp[period]; ok {
		return rep, nil
	}
	return reports.ExpensesReport{}, reports.ErrInvalidPeriod
}

func (f *fakeReports) Profit(_ context.Context, id uuid.UUID, period string) (reports.ProfitReport, error) {
	if err := f.note("profit:"+period, id); err != nil {
		return reports.ProfitReport{}, err
	}
	if rep, ok := f.prof[period]; ok {
		return rep, nil
	}
	return reports.ProfitReport{}, reports.ErrInvalidPeriod
}

var (
	testClient = uuid.MustParse("11111111-1111-1111-1111-111111111111")
	// сегодня тестов: дата данных 29 сентября 2026 и следующий день
	asOfDate  = time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC)
	todayDate = time.Date(2026, time.September, 30, 12, 0, 0, 0, time.UTC)
)

// nb заменяет обычные пробелы на неразрывные там, где их ставит format: «412 300 ₽» → «412 300 ₽», «через 3 дня» → «через 3 дня».
func nb(s string) string { return strings.ReplaceAll(s, " ", "\u00a0") }

func rd(y int, m time.Month, d int) *reports.Date {
	v := reports.Date(time.Date(y, m, d, 0, 0, 0, 0, time.UTC))
	return &v
}

func i64(v int64) *int64 { return &v }
func ip(v int) *int      { return &v }

// route разбирает вопрос так же, как это делает боевой путь, и собирает ответ.
func ask(t *testing.T, f *fakeReports, question string, today time.Time) Answer {
	t.Helper()
	r := Route(question, asOfDate)
	if r.Status != StatusRouted {
		t.Fatalf("«%s»: роутер дал %s %s", question, r.Status, r.Intent)
	}
	return answerFor(t, f, r, today)
}

func answerFor(t *testing.T, f *fakeReports, r Result, today time.Time) Answer {
	t.Helper()
	ans, err := NewAssembler(f).Answer(context.Background(), testClient, r, today)
	if err != nil {
		t.Fatalf("%s: ошибка сборки: %v", r.Intent, err)
	}
	return ans
}

// demoReports — «живые» вымышленные отчёты на 29 сентября 2026: остаток 412 300 ₽, долги и сроки.
func demoReports() *fakeReports {
	asOf := rd(2026, time.September, 29)
	return &fakeReports{
		bal: reports.BalanceReport{AsOf: asOf, BalanceKopecks: 41_230_000, Change30dKopecks: i64(1_500_000)},
		rec: reports.ReceivablesReport{
			AsOf: asOf, TotalKopecks: 30_000_000,
			OverdueKopecks: i64(18_000_000), Overdue30Kopecks: i64(12_000_000), Overdue60Kopecks: i64(5_000_000),
			Items: []reports.ReceivableItem{
				{Counterparty: "Альфа", AmountKopecks: 7_000_000, DueDate: rd(2026, time.July, 20), DaysOverdue: ip(71)},
				{Counterparty: "Бета", AmountKopecks: 6_000_000, DueDate: rd(2026, time.September, 1), DaysOverdue: ip(28)},
				{Counterparty: "Альфа", AmountKopecks: 5_000_000, DueDate: rd(2026, time.September, 20), DaysOverdue: ip(9)},
				{Counterparty: "Гамма", AmountKopecks: 4_000_000, DueDate: rd(2026, time.October, 10), DaysOverdue: ip(0)},
				{Counterparty: "Дельта", AmountKopecks: 3_000_000, DueDate: nil, DaysOverdue: nil},
				{Counterparty: "Эпсилон", AmountKopecks: 2_000_000, DueDate: rd(2026, time.October, 25), DaysOverdue: ip(0)},
				{Counterparty: "Зета", AmountKopecks: 1_500_000, DueDate: rd(2026, time.October, 28), DaysOverdue: ip(0)},
				{Counterparty: "Эта", AmountKopecks: 1_500_000, DueDate: rd(2026, time.November, 2), DaysOverdue: ip(0)},
			},
		},
		pay: reports.PayablesReport{
			AsOf: asOf, TotalKopecks: 20_000_000,
			OverdueKopecks: i64(2_000_000), DueWithin7dKopecks: i64(5_500_000), DueWithin30dKopecks: i64(15_000_000),
			Items: []reports.PayableItem{
				{Counterparty: "Омега", AmountKopecks: 2_000_000, DueDate: rd(2026, time.September, 25), DaysUntilDue: ip(-4)},
				{Counterparty: "Сигма", AmountKopecks: 3_000_000, DueDate: rd(2026, time.September, 29), DaysUntilDue: ip(0)},
				{Counterparty: "Тау", AmountKopecks: 1_500_000, DueDate: rd(2026, time.October, 1), DaysUntilDue: ip(2)},
				{Counterparty: "Ипсилон", AmountKopecks: 1_000_000, DueDate: rd(2026, time.October, 6), DaysUntilDue: ip(7)},
				{Counterparty: "Фи", AmountKopecks: 9_500_000, DueDate: rd(2026, time.October, 7), DaysUntilDue: ip(8)},
				{Counterparty: "Хи", AmountKopecks: 3_000_000, DueDate: nil, DaysUntilDue: nil},
			},
		},
		dl: reports.DeadlinesReport{
			AsOf: asOf,
			Items: []reports.DeadlineItem{
				{Title: "НДС за III квартал", DueDate: *rd(2026, time.October, 25), AmountKopecks: i64(11_200_000), DaysUntilDue: ip(26), IsNearest: true},
				{Title: "Страховые взносы", DueDate: *rd(2026, time.October, 30), AmountKopecks: nil, DaysUntilDue: ip(31)},
				{Title: "Налог на прибыль", DueDate: *rd(2026, time.November, 28), AmountKopecks: i64(8_000_000), DaysUntilDue: ip(60)},
			},
		},
	}
}
