package reports

import (
	"context"
	"database/sql"
	"fmt"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// profitSeriesMonths — длина ряда для графика (ТЗ: «за последние месяцы»):
// шести хватает и для читаемого графика, и для правила «падает 3 периода
// подряд» с запасом.
const profitSeriesMonths = 6

// ProfitComparison — предыдущий период ТОЙ ЖЕ длины (см. Period.Previous).
type ProfitComparison struct {
	Period         PeriodView `json:"period"`
	IncomeKopecks  int64      `json:"income_kopecks"`
	ExpenseKopecks int64      `json:"expense_kopecks"`
	ProfitKopecks  int64      `json:"profit_kopecks"`
	MarginBps      *int       `json:"margin_bps"`
	// ProfitChangeKopecks — прибыль периода минус прибыль предыдущего.
	ProfitChangeKopecks int64 `json:"profit_change_kopecks"`
	// ProfitChangeBps — изменение прибыли относительно МОДУЛЯ прошлой
	// прибыли: убыток −200 → −100 это улучшение (+5000), а не −5000. nil,
	// если прошлая прибыль равна 0.
	ProfitChangeBps *int `json:"profit_change_bps"`
}

// ProfitMonth — точка ряда для графика. Суммы nil для месяцев, целиком
// предшествующих первому снимку остатка клиента: «данных ещё не было» не
// должно выглядеть как «прибыль 0».
type ProfitMonth struct {
	Key            string `json:"key"`
	Partial        bool   `json:"partial"`
	IncomeKopecks  *int64 `json:"income_kopecks"`
	ExpenseKopecks *int64 `json:"expense_kopecks"`
	ProfitKopecks  *int64 `json:"profit_kopecks"`
	MarginBps      *int   `json:"margin_bps"`
}

// ProfitReport — прибыль за период: доходы минус расходы по таблицам incomes
// и expenses (кассовый метод: Income — полученные деньги, долги в прибыль не
// входят, выплаты собственнику — не расход). Прибыль поэтому не равна
// изменению остатка. Пока as_of неизвестен (нет снимков остатка), всё nil, а
// months пуст: «неизвестно» не должно выглядеть как «ноль».
type ProfitReport struct {
	AsOf           *Date       `json:"as_of"`
	Period         *PeriodView `json:"period"`
	IncomeKopecks  *int64      `json:"income_kopecks"`
	ExpenseKopecks *int64      `json:"expense_kopecks"`
	ProfitKopecks  *int64      `json:"profit_kopecks"`
	// MarginBps — прибыль / доходы в базисных пунктах (отрицательная при
	// убытке); nil, если доходов нет.
	MarginBps  *int              `json:"margin_bps"`
	Comparison *ProfitComparison `json:"comparison"`
	// Months — ряд из шести месяцев, заканчивающийся на выбранном периоде.
	// Последняя точка помечена partial, пока месяц не закончился;
	// экстраполяции нет. Вердикта о тренде отчёт не выносит: правила («падает
	// N периодов подряд») — забота инсайтов и считаются по завершённым месяцам.
	Months []ProfitMonth `json:"months"`
}

// Profit считает отчёт «прибыль». period как в Expenses: "" и "this_month",
// "last_month" или "YYYY-MM"; иначе ErrInvalidPeriod (и при неизвестном
// as_of — неверный параметр это ошибка клиента, а не отсутствие данных).
//
// Весь отчёт — as_of, период, сравнение и ряд — считается в одной read-only
// транзакции REPEATABLE READ, то есть из одного снимка БД: несколько запросов
// не должны разойтись, если синхронизация запишет данные посередине.
func (s *Service) Profit(ctx context.Context, clientID uuid.UUID, rawPeriod string) (ProfitReport, error) {
	if err := checkPeriodSyntax(rawPeriod); err != nil {
		return ProfitReport{}, err
	}

	var report ProfitReport
	err := s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var err error
		report, err = (&Service{DB: tx}).profit(ctx, clientID, rawPeriod)
		return err
	}, &sql.TxOptions{Isolation: sql.LevelRepeatableRead, ReadOnly: true})
	if err != nil {
		return ProfitReport{}, err
	}
	return report, nil
}

// profit — тело отчёта; s.DB здесь уже транзакция со снимком БД.
func (s *Service) profit(ctx context.Context, clientID uuid.UUID, rawPeriod string) (ProfitReport, error) {
	report := ProfitReport{Months: []ProfitMonth{}}

	asOf, hasAsOf, err := s.AsOf(ctx, clientID)
	if err != nil {
		return ProfitReport{}, err
	}
	if !hasAsOf {
		return report, nil
	}
	period, err := ParsePeriod(rawPeriod, asOf)
	if err != nil {
		return ProfitReport{}, err
	}
	previous := period.Previous()

	income, expense, err := s.periodSums(ctx, clientID, period, previous)
	if err != nil {
		return ProfitReport{}, err
	}

	// Первый снимок есть: as_of — максимум дат тех же снимков, видимых этой
	// транзакции. Если бы Valid был false, month-проверка ниже просто не
	// отсекала бы ни одного месяца.
	var firstSnapshot sql.NullTime
	err = s.DB.WithContext(ctx).
		Table("balance_snapshots").
		Where("client_id = ?", clientID).
		Select("MIN(date)").
		Scan(&firstSnapshot).Error
	if err != nil {
		return ProfitReport{}, err
	}

	months, err := s.profitMonths(ctx, clientID,
		MonthsEndingAt(period, asOf, profitSeriesMonths), day(firstSnapshot.Time))
	if err != nil {
		return ProfitReport{}, err
	}

	profit := income.cur - expense.cur
	previousProfit := income.prev - expense.prev
	profitChange := profit - previousProfit
	view := period.View()

	report.AsOf = datePtr(asOf)
	report.Period = &view
	report.IncomeKopecks = &income.cur
	report.ExpenseKopecks = &expense.cur
	report.ProfitKopecks = &profit
	report.MarginBps = ratioBps(profit, income.cur)
	report.Comparison = &ProfitComparison{
		Period:              previous.View(),
		IncomeKopecks:       income.prev,
		ExpenseKopecks:      expense.prev,
		ProfitKopecks:       previousProfit,
		MarginBps:           ratioBps(previousProfit, income.prev),
		ProfitChangeKopecks: profitChange,
		ProfitChangeBps:     changeBps(profitChange, abs64(previousProfit)),
	}
	report.Months = months
	return report, nil
}

// sums — сумма за период и за предыдущий период.
type sums struct{ cur, prev int64 }

// periodSums считает суммы доходов и расходов за период и за предыдущий
// период одним запросом: по строке на таблицу, условные SUM(CASE WHEN ...) —
// как в Expenses. Агрегат без GROUP BY возвращает ровно одну строку на
// таблицу, даже если строк нет.
func (s *Service) periodSums(ctx context.Context, clientID uuid.UUID, period, previous Period) (income, expense sums, err error) {
	const part = `
		SELECT '%s' AS kind,
		       CAST(COALESCE(SUM(CASE WHEN date >= ? AND date <= ? THEN amount_kopecks ELSE 0 END), 0) AS bigint) AS current_kopecks,
		       CAST(COALESCE(SUM(CASE WHEN date >= ? AND date <= ? THEN amount_kopecks ELSE 0 END), 0) AS bigint) AS previous_kopecks
		FROM %s
		WHERE client_id = ? AND date >= ? AND date <= ?`

	// Окно WHERE покрывает оба периода; суммы разделяют CASE, дни между
	// периодами не попадают ни в один из них.
	args := []any{
		period.From, period.To, previous.From, previous.To, clientID, previous.From, period.To,
	}
	query := fmt.Sprintf(part, "income", "incomes") + " UNION ALL " + fmt.Sprintf(part, "expense", "expenses")

	var rows []struct {
		Kind            string
		CurrentKopecks  int64
		PreviousKopecks int64
	}
	if err := s.DB.WithContext(ctx).Raw(query, append(args, args...)...).Scan(&rows).Error; err != nil {
		return sums{}, sums{}, err
	}
	for _, r := range rows {
		switch r.Kind {
		case "income":
			income = sums{cur: r.CurrentKopecks, prev: r.PreviousKopecks}
		case "expense":
			expense = sums{cur: r.CurrentKopecks, prev: r.PreviousKopecks}
		}
	}
	return income, expense, nil
}

// profitMonths считает точки ряда одним запросом по всему окну (оба
// источника — UNION ALL, группировка по месяцу). Месяцы, закончившиеся раньше
// первого снимка остатка (firstSnapshot), остаются без сумм (nil); месяц,
// в который попал первый снимок, считается. Месяц с данными, но без операций,
// — нули: синхронизация шла, операций не было.
func (s *Service) profitMonths(ctx context.Context, clientID uuid.UUID, months []Period, firstSnapshot time.Time) ([]ProfitMonth, error) {
	out := make([]ProfitMonth, 0, len(months))
	if len(months) == 0 {
		return out, nil
	}

	const part = `
		SELECT '%s' AS kind, to_char(date, 'YYYY-MM') AS month, CAST(SUM(amount_kopecks) AS bigint) AS total
		FROM %s
		WHERE client_id = ? AND date >= ? AND date <= ?
		GROUP BY to_char(date, 'YYYY-MM')`

	args := []any{clientID, months[0].From, months[len(months)-1].To}
	query := fmt.Sprintf(part, "income", "incomes") + " UNION ALL " + fmt.Sprintf(part, "expense", "expenses")

	var rows []struct {
		Kind  string
		Month string
		Total int64
	}
	if err := s.DB.WithContext(ctx).Raw(query, append(args, args...)...).Scan(&rows).Error; err != nil {
		return nil, err
	}
	totals := make(map[string]int64, len(rows))
	for _, r := range rows {
		totals[r.Kind+"|"+r.Month] = r.Total
	}

	for _, m := range months {
		point := ProfitMonth{Key: m.Key, Partial: m.Partial}
		if !m.To.Before(firstSnapshot) {
			income := totals["income|"+m.Key]
			expense := totals["expense|"+m.Key]
			profit := income - expense
			point.IncomeKopecks = &income
			point.ExpenseKopecks = &expense
			point.ProfitKopecks = &profit
			point.MarginBps = ratioBps(profit, income)
		}
		out = append(out, point)
	}
	return out, nil
}

func abs64(v int64) int64 {
	if v < 0 {
		return -v
	}
	return v
}
