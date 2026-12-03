package reports

import (
	"context"
	"sort"

	"github.com/google/uuid"
)

type ExpenseCategory struct {
	Category      string `json:"category"`
	AmountKopecks int64  `json:"amount_kopecks"`
	// ShareBps — доля категории в итоге СВОЕГО периода, в базисных пунктах.
	// Из-за округления сумма долей может отличаться от 10 000 на единицы.
	// Долей для предыдущего периода нет: у сравнения только суммы.
	ShareBps              int   `json:"share_bps"`
	PreviousAmountKopecks int64 `json:"previous_amount_kopecks"`
	// ChangeKopecks — сумма в периоде минус сумма в предыдущем периоде.
	ChangeKopecks int64 `json:"change_kopecks"`
	// ChangeBps — изменение к предыдущему периоду в базисных пунктах
	// (3333 = +33,33%, −10000 = расход исчез); nil, если раньше было 0.
	ChangeBps *int `json:"change_bps"`
}

// ExpensesComparison — предыдущий период ТОЙ ЖЕ длины (см. Period.Previous):
// для неполного месяца это срез прошлого месяца с 1-го по то же число, а не
// целый прошлый месяц. Его итог поэтому отличается от last_month.
type ExpensesComparison struct {
	Period        PeriodView `json:"period"`
	TotalKopecks  int64      `json:"total_kopecks"`
	ChangeKopecks int64      `json:"change_kopecks"`
	ChangeBps     *int       `json:"change_bps"`
}

// ExpensesReport — расходы за период по категориям со сравнением. Пока as_of
// неизвестен (нет снимков остатка), период не определить: as_of, period,
// total_kopecks и comparison равны nil, categories пуст — «неизвестно» не
// должно выглядеть как «расходов не было».
type ExpensesReport struct {
	AsOf         *Date               `json:"as_of"`
	Period       *PeriodView         `json:"period"`
	TotalKopecks *int64              `json:"total_kopecks"`
	Categories   []ExpenseCategory   `json:"categories"`
	Comparison   *ExpensesComparison `json:"comparison"`
	// DataFrom — первый день данных клиента (дата первого снимка остатка); null, пока снимков нет.
	DataFrom *Date `json:"data_from"`
}

// Expenses считает отчёт «расходы по категориям». period: "" и "this_month",
// "last_month" или "YYYY-MM"; иначе ErrInvalidPeriod (в том числе когда as_of
// ещё неизвестен — неверный параметр это ошибка клиента, а не отсутствие
// данных). Категории — объединение двух периодов: исчезнувшая категория
// остаётся в списке с нулевой суммой. Сортировка: сумма периода по убыванию,
// затем предыдущего, затем имя.
//
// Весь отчёт — as_of, первый день данных, суммы обоих периодов — считается в одной read-only
// транзакции REPEATABLE READ (readSnapshot), то есть из одного снимка БД. Суммы обоих периодов
// считает один запрос с условными SUM(CASE WHEN ...).
func (s *Service) Expenses(ctx context.Context, clientID uuid.UUID, rawPeriod string) (ExpensesReport, error) {
	if err := CheckPeriodSyntax(rawPeriod); err != nil {
		return ExpensesReport{}, err
	}
	return readSnapshot(ctx, s, func(tx *Service) (ExpensesReport, error) {
		return tx.expenses(ctx, clientID, rawPeriod)
	})
}

// expenses — тело отчёта; s.DB здесь уже транзакция со снимком БД.
func (s *Service) expenses(ctx context.Context, clientID uuid.UUID, rawPeriod string) (ExpensesReport, error) {
	report := ExpensesReport{Categories: []ExpenseCategory{}}

	asOf, hasAsOf, err := s.AsOf(ctx, clientID)
	if err != nil {
		return ExpensesReport{}, err
	}
	if !hasAsOf {
		return report, nil
	}

	period, err := ParsePeriod(rawPeriod, asOf)
	if err != nil {
		return ExpensesReport{}, err
	}
	previous := period.Previous()

	dataFrom, hasDataFrom, err := s.DataFrom(ctx, clientID)
	if err != nil {
		return ExpensesReport{}, err
	}

	// Условия дат — одним параметром типа time.Time, тип date выводится из
	// сравнения с колонкой. Окно WHERE покрывает оба периода, а суммы
	// разделяют CASE: дни между периодами не попадают ни в один из них.
	var rows []struct {
		Category        string
		CurrentKopecks  int64
		PreviousKopecks int64
	}
	err = s.DB.WithContext(ctx).Raw(`
		SELECT category,
		       CAST(COALESCE(SUM(CASE WHEN date >= ? AND date <= ? THEN amount_kopecks ELSE 0 END), 0) AS bigint) AS current_kopecks,
		       CAST(COALESCE(SUM(CASE WHEN date >= ? AND date <= ? THEN amount_kopecks ELSE 0 END), 0) AS bigint) AS previous_kopecks
		FROM `+effectiveExpensesSQL+` x
		WHERE x.date >= ? AND x.date <= ?
		GROUP BY category`,
		period.From, period.To,
		previous.From, previous.To,
		clientID, previous.From, period.To,
	).Scan(&rows).Error
	if err != nil {
		return ExpensesReport{}, err
	}

	var total, previousTotal int64
	for _, r := range rows {
		if r.CurrentKopecks == 0 && r.PreviousKopecks == 0 {
			continue // расходы только в днях между периодами
		}
		total += r.CurrentKopecks
		previousTotal += r.PreviousKopecks
		report.Categories = append(report.Categories, ExpenseCategory{
			Category:              r.Category,
			AmountKopecks:         r.CurrentKopecks,
			PreviousAmountKopecks: r.PreviousKopecks,
			ChangeKopecks:         r.CurrentKopecks - r.PreviousKopecks,
			ChangeBps:             changeBps(r.CurrentKopecks-r.PreviousKopecks, r.PreviousKopecks),
		})
	}
	for i := range report.Categories {
		report.Categories[i].ShareBps = shareBps(report.Categories[i].AmountKopecks, total)
	}
	sort.SliceStable(report.Categories, func(a, b int) bool {
		ca, cb := report.Categories[a], report.Categories[b]
		if ca.AmountKopecks != cb.AmountKopecks {
			return ca.AmountKopecks > cb.AmountKopecks
		}
		if ca.PreviousAmountKopecks != cb.PreviousAmountKopecks {
			return ca.PreviousAmountKopecks > cb.PreviousAmountKopecks
		}
		return ca.Category < cb.Category
	})

	view := period.View()
	report.AsOf = datePtr(asOf)
	report.Period = &view
	report.TotalKopecks = &total
	if hasDataFrom {
		report.DataFrom = datePtr(dataFrom)
	}
	report.Comparison = &ExpensesComparison{
		Period:        previous.View(),
		TotalKopecks:  previousTotal,
		ChangeKopecks: total - previousTotal,
		ChangeBps:     changeBps(total-previousTotal, previousTotal),
	}
	return report, nil
}

// ratioBps — отношение num к den в базисных пунктах, целыми. Половины
// округляются ОТ нуля симметрично для положительных и отрицательных значений
// (+312,5 → 313, −312,5 → −313). Знак результата — знак num/den, при
// отрицательном den он переворачивается. nil, если den == 0: отношение не
// определено. Эта проверка живёт здесь, в ядре, поэтому защищает всех, кто
// зовёт ratioBps напрямую (маржа в profit), и changeBps тоже.
func ratioBps(num, den int64) *int {
	if den == 0 {
		return nil
	}
	n, d := num*10_000, den
	if d < 0 {
		n, d = -n, -d
	}
	q, r := n/d, n%d // деление в Go усекает к нулю, остаток — знака n
	if r < 0 {
		r = -r
	}
	if r*2 >= d {
		if n >= 0 {
			q++
		} else {
			q--
		}
	}
	out := int(q)
	return &out
}

// changeBps — изменение change относительно base в базисных пунктах
// (3333 = +33,33%); nil, если base == 0 (процент не определён).
func changeBps(change, base int64) *int {
	return ratioBps(change, base)
}
