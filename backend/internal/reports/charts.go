package reports

import (
	"context"
	"errors"
	"sort"
	"time"

	"github.com/google/uuid"
)

// Графики (`GET /v1/charts/series`): ряды для раздела «Графики» приложения. Те же правила, что у отчётов: «сегодня» — as_of
// (дата последнего снимка остатка), деньги целыми копейками, неизвестное — null, а не 0, весь ответ считается в одной
// read-only транзакции REPEATABLE READ (as_of, data_from и суммы из одного среза БД), клиент только из токена. Модель не
// вызывается; строки `summary_text` и `speech_text` собирает код (charts_text.go) только из фактов ряда.

// Метрики `metric`.
const (
	ChartBalance            = "balance"              // остаток на конец месяца
	ChartCashflow           = "cashflow"             // доходы, расходы и прибыль по месяцам
	ChartExpensesByCategory = "expenses_by_category" // расходы месяца по статьям
	ChartReceivablesAging   = "receivables_aging"    // возраст дебиторки
	ChartPayments30d        = "payments_30d"         // известные платежи на 30 дней по неделям
)

// ChartMetrics — допустимые значения `metric`.
var ChartMetrics = []string{ChartBalance, ChartCashflow, ChartExpensesByCategory, ChartReceivablesAging, ChartPayments30d, ChartReceivablesDebtors}

// ValidChartMetric сообщает, известна ли метрика.
func ValidChartMetric(metric string) bool {
	for _, m := range ChartMetrics {
		if m == metric {
			return true
		}
	}
	return false
}

// Границы параметров.
const (
	ChartDefaultMonths = 6
	ChartMaxMonths     = 24 // два года: больше история клиента не нужна (ТЗ)
	ChartDefaultTop    = 6
	ChartMaxTop        = 10

	// ChartKindFact — тип точки: факт. Прогнозных точек (`forecast`) пока нет, поле задано заранее, чтобы формат не менялся.
	ChartKindFact = "fact"

	// OtherCategoryName — название свёрнутых статей расходов; NoCategoryName — подпись пустой статьи.
	OtherCategoryName = "Остальные статьи"
	NoCategoryName    = "Без статьи"

	paymentsWeekDays = 7
)

var (
	// ErrInvalidMonths — months не число от 1 до ChartMaxMonths.
	ErrInvalidMonths = errors.New("invalid months")
	// ErrInvalidTop — top не число от 1 до ChartMaxTop.
	ErrInvalidTop = errors.New("invalid top")
)

func checkMonths(n int) error {
	if n < 1 || n > ChartMaxMonths {
		return ErrInvalidMonths
	}
	return nil
}

func checkTop(n int) error {
	if n < 1 || n > ChartMaxTop {
		return ErrInvalidTop
	}
	return nil
}

// ---- остаток на конец месяца

// BalanceChartPoint — точка ряда остатка: остаток на последний снимок месяца. Значения нет (null), если месяц целиком до
// первого снимка или в нём нет ни одного снимка.
type BalanceChartPoint struct {
	Key     string `json:"key"`   // "2026-09"
	Label   string `json:"label"` // "Сен" (год в key)
	Partial bool   `json:"partial"`
	Kind    string `json:"kind"`
	// Date — дата снимка, по которому взято значение (у неполного месяца это as_of); null без значения.
	Date         *Date  `json:"date"`
	ValueKopecks *int64 `json:"value_kopecks"`
}

// BalanceChart — ряд «Деньги на счёте».
type BalanceChart struct {
	Metric string      `json:"metric"`
	AsOf   *Date       `json:"as_of"`
	Period *PeriodView `json:"period"` // последний месяц ряда
	// BalanceKopecks — остаток на as_of.
	BalanceKopecks *int64              `json:"balance_kopecks"`
	DataFrom       *Date               `json:"data_from"`
	Points         []BalanceChartPoint `json:"points"`
	SummaryText    string              `json:"summary_text"`
	SpeechText     string              `json:"speech_text"`
	// WithdrawalsNote — изъятия из кассы за месяцы ряда и пояснение, почему прибыль и остаток различаются; ключа нет при нулевой сумме.
	WithdrawalsNote *WithdrawalsNote `json:"withdrawals_note,omitempty"`
	// Breakdown — состав остатка и касса отдельно; ключа нет, пока показывать нечего (состава нет и в кассах пусто).
	Breakdown *MoneyBreakdown `json:"breakdown,omitempty"`
}

// MoneyBreakdown — остаток на as_of по составу. Главная цифра остатка (счета 51 и 57) от него не меняется. Расчётный счёт и деньги в пути
// даются только вместе и только когда их сумма равна остатку (иначе состав недостоверен и не показывается); касса (счёт 50) в остаток не
// входит и отдаётся отдельно вместе с суммой «с кассами». Нулевые части не отдаются: «в пути ноль» и «в кассах ноль» ничего не сообщают.
type MoneyBreakdown struct {
	AccountKopecks *int64 `json:"account_kopecks,omitempty"`
	TransitKopecks *int64 `json:"transit_kopecks,omitempty"`
	CashKopecks    *int64 `json:"cash_kopecks,omitempty"`
	// WithCashKopecks — остаток вместе с кассой (51 + 57 + 50); есть только при ненулевой кассе.
	WithCashKopecks *int64 `json:"with_cash_kopecks,omitempty"`
}

// breakdownOf собирает состав остатка последнего снимка; nil — показывать нечего.
func breakdownOf(balance int64, account, transit, cash *int64) *MoneyBreakdown {
	var b MoneyBreakdown
	if account != nil && transit != nil && *account+*transit == balance && *transit != 0 {
		a, t := *account, *transit
		b.AccountKopecks, b.TransitKopecks = &a, &t
	}
	if cash != nil && *cash != 0 {
		c, w := *cash, balance+*cash
		b.CashKopecks, b.WithCashKopecks = &c, &w
	}
	if b == (MoneyBreakdown{}) {
		return nil
	}
	return &b
}

// ChartBalanceSeries считает ряд остатка на конец каждого из months месяцев, заканчивающийся на period (как у отчётов:
// "", "this_month", "last_month" или "YYYY-MM").
func (s *Service) ChartBalanceSeries(ctx context.Context, clientID uuid.UUID, period string, months int) (BalanceChart, error) {
	if err := CheckPeriodSyntax(period); err != nil {
		return BalanceChart{}, err
	}
	if err := checkMonths(months); err != nil {
		return BalanceChart{}, err
	}
	return readSnapshot(ctx, s, func(tx *Service) (BalanceChart, error) {
		return tx.chartBalance(ctx, clientID, period, months)
	})
}

func (s *Service) chartBalance(ctx context.Context, clientID uuid.UUID, rawPeriod string, n int) (BalanceChart, error) {
	chart := BalanceChart{Metric: ChartBalance, Points: []BalanceChartPoint{}}

	asOf, hasAsOf, err := s.AsOf(ctx, clientID)
	if err != nil {
		return BalanceChart{}, err
	}
	if !hasAsOf {
		chart.SummaryText, chart.SpeechText = chartNoDataText, chartNoDataText
		return chart, nil
	}
	period, err := ParsePeriod(rawPeriod, asOf)
	if err != nil {
		return BalanceChart{}, err
	}
	dataFrom, hasDataFrom, err := s.DataFrom(ctx, clientID)
	if err != nil {
		return BalanceChart{}, err
	}
	months := MonthsEndingAt(period, asOf, n)

	// Последний снимок каждого месяца окна: DISTINCT ON по месяцу при сортировке по дате по убыванию.
	var rows []struct {
		Month          string
		Date           time.Time
		BalanceKopecks int64
	}
	err = s.DB.WithContext(ctx).Raw(`
		SELECT DISTINCT ON (to_char(date, 'YYYY-MM')) to_char(date, 'YYYY-MM') AS month, date, balance_kopecks
		FROM balance_snapshots
		WHERE client_id = ? AND date >= ? AND date <= ?
		ORDER BY to_char(date, 'YYYY-MM'), date DESC`,
		clientID, months[0].From, months[len(months)-1].To,
	).Scan(&rows).Error
	if err != nil {
		return BalanceChart{}, err
	}
	byMonth := make(map[string]int, len(rows))
	for i, r := range rows {
		byMonth[r.Month] = i
	}

	// Остаток на as_of — последний снимок клиента (as_of по определению его дата): явный порядок вместо `date = as_of`,
	// чтобы результат не зависел от порядка строк, который выбирает планировщик.
	var last struct {
		BalanceKopecks        int64
		AccountBalanceKopecks *int64
		TransitBalanceKopecks *int64
		CashBalanceKopecks    *int64
	}
	err = s.DB.WithContext(ctx).Raw(
		`SELECT balance_kopecks, account_balance_kopecks, transit_balance_kopecks, cash_balance_kopecks
		 FROM balance_snapshots WHERE client_id = ? ORDER BY date DESC LIMIT 1`, clientID,
	).Scan(&last).Error
	if err != nil {
		return BalanceChart{}, err
	}
	current := last.BalanceKopecks

	for _, m := range months {
		point := BalanceChartPoint{Key: m.Key, Label: chartMonthLabel(m.From), Partial: m.Partial, Kind: ChartKindFact}
		if i, ok := byMonth[m.Key]; ok {
			v := rows[i].BalanceKopecks
			point.ValueKopecks = &v
			point.Date = datePtr(rows[i].Date)
		}
		chart.Points = append(chart.Points, point)
	}

	view := period.View()
	chart.AsOf = datePtr(asOf)
	chart.Period = &view
	chart.BalanceKopecks = &current
	chart.Breakdown = breakdownOf(current, last.AccountBalanceKopecks, last.TransitBalanceKopecks, last.CashBalanceKopecks)
	if hasDataFrom {
		chart.DataFrom = datePtr(dataFrom)
	}
	chart.SummaryText, chart.SpeechText = balanceChartTexts(chart, months)
	net, err := s.withdrawalsNetBetween(ctx, clientID, months[0].From, months[len(months)-1].From)
	if err != nil {
		return BalanceChart{}, err
	}
	if net != 0 {
		chart.WithdrawalsNote = &WithdrawalsNote{TotalKopecks: net, Text: withdrawalsHeadline(net, "за период ряда") + ". " + WithdrawalsExplanation}
	}
	return chart, nil
}

// ---- доходы, расходы и прибыль по месяцам

// CashflowChartPoint — точка ряда: суммы за месяц. Все суммы null для месяцев целиком до первого снимка остатка («данных
// ещё не было» не должно выглядеть как «0»); месяц с данными и без операций — нули.
type CashflowChartPoint struct {
	Key            string `json:"key"`
	Label          string `json:"label"`
	Partial        bool   `json:"partial"`
	Kind           string `json:"kind"`
	IncomeKopecks  *int64 `json:"income_kopecks"`
	ExpenseKopecks *int64 `json:"expense_kopecks"`
	ProfitKopecks  *int64 `json:"profit_kopecks"`
}

// CashflowChart — ряды «Доходы и расходы» и «Прибыль» одним ответом: прибыль каждого месяца равна доходам минус расходам
// того же снимка БД (кассовый метод, как у отчёта «прибыль»; выплаты собственнику не расход).
type CashflowChart struct {
	Metric      string               `json:"metric"`
	AsOf        *Date                `json:"as_of"`
	Period      *PeriodView          `json:"period"`
	DataFrom    *Date                `json:"data_from"`
	Points      []CashflowChartPoint `json:"points"`
	SummaryText string               `json:"summary_text"`
	SpeechText  string               `json:"speech_text"`
}

// ChartCashflowSeries считает доходы, расходы и прибыль по каждому из months месяцев, заканчивающихся на period.
func (s *Service) ChartCashflowSeries(ctx context.Context, clientID uuid.UUID, period string, months int) (CashflowChart, error) {
	if err := CheckPeriodSyntax(period); err != nil {
		return CashflowChart{}, err
	}
	if err := checkMonths(months); err != nil {
		return CashflowChart{}, err
	}
	return readSnapshot(ctx, s, func(tx *Service) (CashflowChart, error) {
		return tx.chartCashflow(ctx, clientID, period, months)
	})
}

func (s *Service) chartCashflow(ctx context.Context, clientID uuid.UUID, rawPeriod string, n int) (CashflowChart, error) {
	chart := CashflowChart{Metric: ChartCashflow, Points: []CashflowChartPoint{}}

	asOf, hasAsOf, err := s.AsOf(ctx, clientID)
	if err != nil {
		return CashflowChart{}, err
	}
	if !hasAsOf {
		chart.SummaryText, chart.SpeechText = chartNoDataText, chartNoDataText
		return chart, nil
	}
	period, err := ParsePeriod(rawPeriod, asOf)
	if err != nil {
		return CashflowChart{}, err
	}
	dataFrom, hasDataFrom, err := s.DataFrom(ctx, clientID)
	if err != nil {
		return CashflowChart{}, err
	}
	months := MonthsEndingAt(period, asOf, n)
	rows, err := s.profitMonths(ctx, clientID, months, dataFrom)
	if err != nil {
		return CashflowChart{}, err
	}
	for i, r := range rows {
		chart.Points = append(chart.Points, CashflowChartPoint{
			Key: r.Key, Label: chartMonthLabel(months[i].From), Partial: r.Partial, Kind: ChartKindFact,
			IncomeKopecks: r.IncomeKopecks, ExpenseKopecks: r.ExpenseKopecks, ProfitKopecks: r.ProfitKopecks,
		})
	}

	view := period.View()
	chart.AsOf = datePtr(asOf)
	chart.Period = &view
	if hasDataFrom {
		chart.DataFrom = datePtr(dataFrom)
	}
	chart.SummaryText, chart.SpeechText = cashflowChartTexts(chart, months)
	return chart, nil
}

// ---- расходы по статьям

// ExpensesChartItem — статья расходов выбранного месяца. У свёрнутых статей Other == true, Count — сколько их.
type ExpensesChartItem struct {
	Category              string `json:"category"`
	Other                 bool   `json:"other"`
	Count                 int    `json:"count"`
	AmountKopecks         int64  `json:"amount_kopecks"`
	ShareBps              int    `json:"share_bps"`
	PreviousAmountKopecks int64  `json:"previous_amount_kopecks"`
	ChangeKopecks         int64  `json:"change_kopecks"`
	ChangeBps             *int   `json:"change_bps"`
}

// ExpensesChart — расходы месяца по статьям с сравнением с предыдущим периодом той же длины (как отчёт «расходы»).
type ExpensesChart struct {
	Metric       string              `json:"metric"`
	AsOf         *Date               `json:"as_of"`
	Period       *PeriodView         `json:"period"`
	DataFrom     *Date               `json:"data_from"`
	TotalKopecks *int64              `json:"total_kopecks"`
	Previous     *ExpensesComparison `json:"previous"`
	Items        []ExpensesChartItem `json:"items"`
	SummaryText  string              `json:"summary_text"`
	SpeechText   string              `json:"speech_text"`
}

// ChartExpensesByCategorySeries строит расходы месяца period по статьям: не больше top статей, остальные свёрнуты в одну
// «Остальные статьи» (сумма статей всегда равна итогу), пустая статья называется «Без статьи».
func (s *Service) ChartExpensesByCategorySeries(ctx context.Context, clientID uuid.UUID, period string, top int) (ExpensesChart, error) {
	if err := CheckPeriodSyntax(period); err != nil {
		return ExpensesChart{}, err
	}
	if err := checkTop(top); err != nil {
		return ExpensesChart{}, err
	}
	return readSnapshot(ctx, s, func(tx *Service) (ExpensesChart, error) {
		report, err := tx.expenses(ctx, clientID, period)
		if err != nil {
			return ExpensesChart{}, err
		}
		return expensesChartFrom(report, top), nil
	})
}

func expensesChartFrom(report ExpensesReport, top int) ExpensesChart {
	chart := ExpensesChart{
		Metric: ChartExpensesByCategory, AsOf: report.AsOf, Period: report.Period, DataFrom: report.DataFrom,
		TotalKopecks: report.TotalKopecks, Previous: report.Comparison, Items: []ExpensesChartItem{},
	}
	if report.AsOf == nil {
		chart.SummaryText, chart.SpeechText = chartNoDataText, chartNoDataText
		return chart
	}

	// Пустое название — «Без статьи»; если такая статья уже есть в данных, суммы складываются.
	merged := make(map[string]*ExpensesChartItem, len(report.Categories))
	var order []string
	for _, c := range report.Categories {
		name := c.Category
		if name == "" {
			name = NoCategoryName
		}
		item, ok := merged[name]
		if !ok {
			item = &ExpensesChartItem{Category: name, Count: 1}
			merged[name] = item
			order = append(order, name)
		}
		item.AmountKopecks += c.AmountKopecks
		item.PreviousAmountKopecks += c.PreviousAmountKopecks
	}
	items := make([]ExpensesChartItem, 0, len(order))
	var total int64
	if report.TotalKopecks != nil {
		total = *report.TotalKopecks
	}
	for _, name := range order {
		it := merged[name]
		it.ChangeKopecks = it.AmountKopecks - it.PreviousAmountKopecks
		it.ChangeBps = changeBps(it.ChangeKopecks, it.PreviousAmountKopecks)
		it.ShareBps = shareBps(it.AmountKopecks, total)
		items = append(items, *it)
	}
	sort.SliceStable(items, func(a, b int) bool {
		x, y := items[a], items[b]
		if x.AmountKopecks != y.AmountKopecks {
			return x.AmountKopecks > y.AmountKopecks
		}
		if x.PreviousAmountKopecks != y.PreviousAmountKopecks {
			return x.PreviousAmountKopecks > y.PreviousAmountKopecks
		}
		return x.Category < y.Category
	})

	if len(items) > top {
		rest := ExpensesChartItem{Category: OtherCategoryName, Other: true}
		for _, it := range items[top:] {
			rest.Count++
			rest.AmountKopecks += it.AmountKopecks
			rest.PreviousAmountKopecks += it.PreviousAmountKopecks
		}
		rest.ChangeKopecks = rest.AmountKopecks - rest.PreviousAmountKopecks
		rest.ChangeBps = changeBps(rest.ChangeKopecks, rest.PreviousAmountKopecks)
		rest.ShareBps = shareBps(rest.AmountKopecks, total)
		items = append(items[:top:top], rest)
	}
	chart.Items = items
	chart.SummaryText, chart.SpeechText = expensesChartTexts(chart)
	return chart
}

// ---- возраст дебиторки

// Корзины возраста дебиторки в порядке показа: от свежих к старым, затем без срока и неизвестные.
var agingBucketOrder = []string{BucketCurrent, BucketOverdue1to30, BucketOverdue31to60, BucketOverdue60Plus, BucketNoDueDate, BucketUnknown}

// AgingBucket — корзина дебиторки. Все шесть корзин есть в ответе всегда (в том числе пустые): сумма корзин равна итогу.
type AgingBucket struct {
	Key           string `json:"key"`
	AmountKopecks int64  `json:"amount_kopecks"`
	Count         int    `json:"count"`
}

// AgingChart — «Кто должен»: долги клиентов по возрасту просрочки на as_of.
type AgingChart struct {
	Metric       string        `json:"metric"`
	AsOf         *Date         `json:"as_of"`
	TotalKopecks int64         `json:"total_kopecks"`
	Buckets      []AgingBucket `json:"buckets"`
	// Просроченное (срок раньше as_of), больше 30 и больше 60 дней; null, пока as_of неизвестен.
	OverdueKopecks   *int64 `json:"overdue_kopecks"`
	Overdue30Kopecks *int64 `json:"overdue_30_kopecks"`
	Overdue60Kopecks *int64 `json:"overdue_60_kopecks"`
	SummaryText      string `json:"summary_text"`
	SpeechText       string `json:"speech_text"`
}

// ChartReceivablesAgingSeries считает возраст дебиторки. Если подключён подсчёт «Долгов» (AgingByAge), корзины те же, что на экране
// «Долги» (возраст счёта: 0–30, 31–60 … старше года); без него суммы и число долгов берутся по корзинам просрочки отчёта о дебиторке.
func (s *Service) ChartReceivablesAgingSeries(ctx context.Context, clientID uuid.UUID) (AgingChart, error) {
	if s.AgingByAge != nil {
		return s.AgingByAge(ctx, clientID)
	}
	return readSnapshot(ctx, s, func(tx *Service) (AgingChart, error) {
		report, err := tx.Receivables(ctx, clientID)
		if err != nil {
			return AgingChart{}, err
		}
		return agingChartFrom(report), nil
	})
}

// AgingChartByAge собирает карточку по корзинам возраста счетов («Долги»): [total] — сумма корзин, [overdue] — просроченное (nil, пока
// дата данных неизвестна). Корзины приходят в порядке показа, пустые тоже.
func AgingChartByAge(asOf *Date, total int64, overdue *int64, buckets []AgingBucket) AgingChart {
	chart := AgingChart{Metric: ChartReceivablesAging, AsOf: asOf, TotalKopecks: total, OverdueKopecks: overdue, Buckets: buckets}
	chart.SummaryText, chart.SpeechText = agingChartTexts(chart)
	return chart
}

func agingChartFrom(report ReceivablesReport) AgingChart {
	chart := AgingChart{
		Metric: ChartReceivablesAging, AsOf: report.AsOf, TotalKopecks: report.TotalKopecks,
		OverdueKopecks: report.OverdueKopecks, Overdue30Kopecks: report.Overdue30Kopecks, Overdue60Kopecks: report.Overdue60Kopecks,
	}
	index := make(map[string]int, len(agingBucketOrder))
	for i, key := range agingBucketOrder {
		index[key] = i
		chart.Buckets = append(chart.Buckets, AgingBucket{Key: key})
	}
	for _, it := range report.Items {
		if i, ok := index[it.Bucket]; ok {
			chart.Buckets[i].AmountKopecks += it.AmountKopecks
			chart.Buckets[i].Count++
		}
	}
	chart.SummaryText, chart.SpeechText = agingChartTexts(chart)
	return chart
}

// ---- платежи на 30 дней

// PaymentsWeek — неделя окна: семь дней с From (последняя неделя короче, до конца окна). Суммы — только известные платежи
// без просроченных; UnknownAmountCount — сроки отчётности и налогов этой недели без известной суммы.
type PaymentsWeek struct {
	From               Date  `json:"from"`
	To                 Date  `json:"to"`
	Days               int   `json:"days"`
	AmountKopecks      int64 `json:"amount_kopecks"`
	UnknownAmountCount int   `json:"unknown_amount_count"`
}

// PaymentsChart — «Платежи на 30 дней»: окно от as_of до as_of+30 дней включительно, как у cash_gap_30d и due_within_30d.
// Просроченная кредиторка, кредиторка без срока и сроки без суммы в столбцы не входят и показываются отдельными числами.
type PaymentsChart struct {
	Metric string `json:"metric"`
	AsOf   *Date  `json:"as_of"`
	// WindowFrom и WindowTo — границы окна (включительно).
	WindowFrom *Date          `json:"window_from"`
	WindowTo   *Date          `json:"window_to"`
	Weeks      []PaymentsWeek `json:"weeks"`
	// TotalKopecks — сумма столбцов (известные платежи окна, без просроченных).
	TotalKopecks       *int64 `json:"total_kopecks"`
	UnknownAmountCount int    `json:"unknown_amount_count"`
	OverdueKopecks     *int64 `json:"overdue_kopecks"`
	OverdueCount       int    `json:"overdue_count"`
	UndatedKopecks     *int64 `json:"undated_kopecks"`
	UndatedCount       int    `json:"undated_count"`
	SummaryText        string `json:"summary_text"`
	SpeechText         string `json:"speech_text"`
}

// ChartPayments30dSeries собирает известные платежи (CollectKnownPayments, то же, что видит cash_gap_30d) по неделям окна.
func (s *Service) ChartPayments30dSeries(ctx context.Context, clientID uuid.UUID) (PaymentsChart, error) {
	return readSnapshot(ctx, s, func(tx *Service) (PaymentsChart, error) {
		pay, err := tx.Payables(ctx, clientID)
		if err != nil {
			return PaymentsChart{}, err
		}
		dl, err := tx.Deadlines(ctx, clientID)
		if err != nil {
			return PaymentsChart{}, err
		}
		return paymentsChartFrom(pay, dl), nil
	})
}

func paymentsChartFrom(pay PayablesReport, dl DeadlinesReport) PaymentsChart {
	chart := PaymentsChart{Metric: ChartPayments30d, Weeks: []PaymentsWeek{}}
	if pay.AsOf == nil || dl.AsOf == nil || !pay.AsOf.Time().Equal(dl.AsOf.Time()) {
		chart.SummaryText, chart.SpeechText = chartNoDataText, chartNoDataText
		return chart
	}
	asOf := pay.AsOf.Time()
	known := CollectKnownPayments(asOf, pay, dl)

	var total int64
	for from := 0; from <= KnownPaymentsWindowDays; from += paymentsWeekDays {
		to := min(from+paymentsWeekDays-1, KnownPaymentsWindowDays)
		week := PaymentsWeek{
			From: newDate(asOf.AddDate(0, 0, from)), To: newDate(asOf.AddDate(0, 0, to)), Days: to - from + 1,
		}
		for d := from; d <= to; d++ {
			week.AmountKopecks += known.Outflows[d]
			week.UnknownAmountCount += known.UnknownAmountByDay[d]
		}
		if from == 0 {
			week.AmountKopecks -= known.OverdueKopecks // просроченное лежит в дне 0 правила разрыва, в столбец оно не входит
		}
		total += week.AmountKopecks
		chart.Weeks = append(chart.Weeks, week)
	}
	overdue, undated := known.OverdueKopecks, known.UndatedPayablesKopecks
	chart.AsOf = datePtr(asOf)
	chart.WindowFrom = datePtr(asOf)
	chart.WindowTo = datePtr(asOf.AddDate(0, 0, KnownPaymentsWindowDays))
	chart.TotalKopecks = &total
	chart.UnknownAmountCount = known.UnknownAmountDeadlines
	chart.OverdueKopecks, chart.OverdueCount = &overdue, known.OverdueCount
	chart.UndatedKopecks, chart.UndatedCount = &undated, known.UndatedPayablesCount
	chart.SummaryText, chart.SpeechText = paymentsChartTexts(chart)
	return chart
}
