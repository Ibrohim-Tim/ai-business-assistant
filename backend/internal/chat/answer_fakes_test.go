package chat

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/forecast"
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
	// backtest — проверка прогноза на прошлых месяцах (сервер передаёт её движку); nil — не оценивалась
	backtest *forecast.Backtest
	// lenient: неизвестный период даёт пустой отчёт, а не ErrInvalidPeriod (так читает отчёты Evaluate для карточки «Обзора»)
	lenient bool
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
	if f.lenient {
		return reports.ExpensesReport{Categories: []reports.ExpenseCategory{}}, nil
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
	if f.lenient {
		return reports.ProfitReport{Months: []reports.ProfitMonth{}}, nil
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

func view(key string, fy int, fm time.Month, fd int, ty int, tm time.Month, td int, partial bool) reports.PeriodView {
	return reports.PeriodView{Key: key, From: *rd(fy, fm, fd), To: *rd(ty, tm, td), Partial: partial}
}

func cat(name string, amount, prev int64, shareBps int, changeBps *int) reports.ExpenseCategory {
	return reports.ExpenseCategory{
		Category: name, AmountKopecks: amount, ShareBps: shareBps, PreviousAmountKopecks: prev,
		ChangeKopecks: amount - prev, ChangeBps: changeBps,
	}
}

// spendReports — demoReports плюс расходы и прибыль за этот месяц (с 1 по 29 сентября), прошлый месяц и июль.
//
// Расходы этого месяца 200 000 ₽ против 160 000 ₽ за срез прошлого месяца (с 1 по 29 августа): рост на 40 000 ₽ (+25%).
// Доходы 450 000 ₽, прибыль 250 000 ₽ против 240 000 ₽ (+4%). Месяцы для запаса хода: июнь, июль, август по 90–93 тыс. ₽.
func spendReports() *fakeReports {
	f := demoReports()
	asOf := rd(2026, time.September, 29)
	sep := view("2026-09", 2026, 9, 1, 2026, 9, 29, true)
	augSlice := view("2026-08", 2026, 8, 1, 2026, 8, 29, false)
	aug := view("2026-08", 2026, 8, 1, 2026, 8, 31, false)
	jul := view("2026-07", 2026, 7, 1, 2026, 7, 31, false)
	dataFrom := rd(2024, time.December, 1)
	f.exp = map[string]reports.ExpensesReport{
		PeriodThisMonth: {
			AsOf: asOf, Period: &sep, TotalKopecks: i64(20_000_000), DataFrom: dataFrom,
			Categories: []reports.ExpenseCategory{
				cat("Аренда", 8_000_000, 8_000_000, 4000, ip(0)),
				cat("Зарплата", 7_000_000, 4_500_000, 3500, ip(5555)),
				cat("Материалы", 3_000_000, 1_000_000, 1500, ip(20000)),
				cat("Реклама", 1_200_000, 1_500_000, 600, ip(-2000)),
				cat("Транспорт", 500_000, 500_000, 250, ip(0)),
				cat("Прочее", 300_000, 0, 150, nil),
				cat("Командировки", 0, 500_000, 0, ip(-10000)),
			},
			Comparison: &reports.ExpensesComparison{Period: augSlice, TotalKopecks: 16_000_000, ChangeKopecks: 4_000_000, ChangeBps: ip(2500)},
		},
		PeriodLastMonth: {
			AsOf: asOf, Period: &aug, TotalKopecks: i64(18_000_000), DataFrom: dataFrom,
			Categories: []reports.ExpenseCategory{cat("Аренда", 8_000_000, 8_000_000, 4444, ip(0)), cat("Зарплата", 10_000_000, 9_000_000, 5556, ip(1111))},
			Comparison: &reports.ExpensesComparison{Period: jul, TotalKopecks: 17_000_000, ChangeKopecks: 1_000_000, ChangeBps: ip(588)},
		},
		"2026-07": {
			AsOf: asOf, Period: &jul, TotalKopecks: i64(17_000_000), DataFrom: dataFrom,
			Categories: []reports.ExpenseCategory{cat("Аренда", 8_000_000, 8_000_000, 4706, ip(0))},
		},
	}
	months := []reports.ProfitMonth{
		{Key: "2026-04", IncomeKopecks: i64(30_000_000), ExpenseKopecks: i64(9_000_000), ProfitKopecks: i64(21_000_000)},
		{Key: "2026-05", IncomeKopecks: i64(30_000_000), ExpenseKopecks: i64(9_000_000), ProfitKopecks: i64(21_000_000)},
		{Key: "2026-06", IncomeKopecks: i64(30_000_000), ExpenseKopecks: i64(9_000_000), ProfitKopecks: i64(21_000_000)},
		{Key: "2026-07", IncomeKopecks: i64(30_000_000), ExpenseKopecks: i64(9_300_000), ProfitKopecks: i64(20_700_000)},
		{Key: "2026-08", IncomeKopecks: i64(30_000_000), ExpenseKopecks: i64(9_300_000), ProfitKopecks: i64(20_700_000)},
		{Key: "2026-09", Partial: true, IncomeKopecks: i64(45_000_000), ExpenseKopecks: i64(20_000_000), ProfitKopecks: i64(25_000_000)},
	}
	f.prof = map[string]reports.ProfitReport{
		PeriodThisMonth: {
			AsOf: asOf, Period: &sep, IncomeKopecks: i64(45_000_000), ExpenseKopecks: i64(20_000_000), ProfitKopecks: i64(25_000_000),
			MarginBps: ip(5556), DataFrom: dataFrom, Months: months,
			Comparison: &reports.ProfitComparison{
				Period: augSlice, IncomeKopecks: 40_000_000, ExpenseKopecks: 16_000_000, ProfitKopecks: 24_000_000,
				ProfitChangeKopecks: 1_000_000, ProfitChangeBps: ip(417),
			},
		},
		PeriodLastMonth: {
			AsOf: asOf, Period: &aug, IncomeKopecks: i64(30_000_000), ExpenseKopecks: i64(9_300_000), ProfitKopecks: i64(20_700_000),
			MarginBps: ip(6900), DataFrom: dataFrom, Months: months[:5],
		},
	}
	return f
}

func (f *fakeReports) Forecast(_ context.Context, _ uuid.UUID, horizon int) (reports.ForecastReport, error) {
	p := reports.ForecastReport{AsOf: f.bal.AsOf, Horizon: horizon, Disclaimer: forecast.Disclaimer, Message: noDataText}
	if f.bal.AsOf == nil || f.err != nil {
		return p, f.err
	}
	// как сервер, но без поступлений и регулярных платежей: известные долги и налоги фикстуры
	in := forecast.Input{AsOf: f.bal.AsOf.Time(), Balance: f.bal.BalanceKopecks, Horizon: horizon, Backtest: f.backtest}
	for _, it := range f.pay.Items {
		pp := forecast.Payable{Supplier: it.Counterparty, Amount: it.AmountKopecks}
		if it.DueDate != nil {
			pp.Due = it.DueDate.Time()
		}
		in.Payables = append(in.Payables, pp)
	}
	for _, d := range f.dl.Items {
		in.Deadlines = append(in.Deadlines, forecast.Deadline{Label: d.Title, Due: d.DueDate.Time(), Amount: d.AmountKopecks})
	}
	result, err := forecast.Run(in)
	balance := f.bal.BalanceKopecks
	p.Result, p.Message, p.BalanceKopecks = result, "", &balance
	return p, err
}
