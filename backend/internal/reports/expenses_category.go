package reports

import (
	"context"
	"errors"
	"sort"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
)

// Экран статьи: 12 месяцев и разбивка по поставщикам или платежам. Платежи и поставщики видны только как псевдонимы («Поставщик 017»).

// Ошибки параметров экранов расходов (клиент прислал неверное значение).
var (
	ErrInvalidBy       = errors.New("invalid by")
	ErrInvalidCategory = errors.New("invalid category")
	ErrInvalidPage     = errors.New("invalid page")
)

// Разбивка списка статьи.
const (
	ByPayments  = "payments"
	BySuppliers = "suppliers"
)

// CategoryMonth — столбец месяца; Selected у месяцев внутри выбранного окна.
type CategoryMonth struct {
	Key           string `json:"key"`
	Label         string `json:"label"`
	AmountKopecks int64  `json:"amount_kopecks"`
	Selected      bool   `json:"selected"`
	Partial       bool   `json:"partial"`
}

// SupplierItem — строка «По поставщикам».
type SupplierItem struct {
	Counterparty  string `json:"counterparty"`
	AmountKopecks int64  `json:"amount_kopecks"`
	ShareBps      int    `json:"share_bps"`
}

// PaymentItem — строка «По платежам».
type PaymentItem struct {
	Key           string `json:"key,omitempty"`
	Date          Date   `json:"date"`
	Counterparty  string `json:"counterparty"`
	DocKind       string `json:"doc_kind"`
	AmountKopecks int64  `json:"amount_kopecks"`
}

// ExpensesCategory — ответ GET /v1/reports/expenses/category.
type ExpensesCategory struct {
	AsOf         *Date               `json:"as_of"`
	Name         string              `json:"name"`
	By           string              `json:"by"`
	Range        string              `json:"range"`
	Period       *PeriodView         `json:"period"`
	PeriodLabel  string              `json:"period_label"`
	TotalKopecks int64               `json:"total_kopecks"`
	Comparison   *OverviewComparison `json:"comparison"`
	Months       []CategoryMonth     `json:"months"`
	Suppliers    []SupplierItem      `json:"suppliers"`
	Payments     []PaymentItem       `json:"payments"`
	PaymentCount int                 `json:"payment_count"`
	Truncated    bool                `json:"truncated"`
	Note         string              `json:"note"`
	SummaryText  string              `json:"summary_text"`
}

// ExpensesCategory строит экран статьи name за окно (range и period как у обзора); by: suppliers (по умолчанию) или payments. Неизвестное
// название даёт пустой результат с нулевой суммой.
func (s *Service) ExpensesCategory(ctx context.Context, clientID uuid.UUID, name, rng, rawPeriod, by string) (ExpensesCategory, error) {
	if rng == "" {
		rng = RangeMonth
	}
	if rng != RangeMonth && rng != RangeYear && rng != RangeAll {
		return ExpensesCategory{}, ErrInvalidRange
	}
	if by == "" {
		by = BySuppliers
	}
	if by != BySuppliers && by != ByPayments {
		return ExpensesCategory{}, ErrInvalidBy
	}
	name = strings.TrimSpace(name)
	if name == "" || utf8.RuneCountInString(name) > maxCategoryNameRunes {
		return ExpensesCategory{}, ErrInvalidCategory
	}
	return readSnapshot(ctx, s, func(tx *Service) (ExpensesCategory, error) {
		return tx.expensesCategory(ctx, clientID, name, rng, rawPeriod, by)
	})
}

// categoryMatch — условие по названию статьи: «Требует проверки» и «Без статьи» это платежи без категории.
func categoryMatch(name string) (cond string, args []any) {
	if name == models.ExpenseNeedsReview || name == NoCategoryName {
		return "(x.category = ? OR x.category = '')", []any{models.ExpenseNeedsReview}
	}
	return "x.category = ?", []any{name}
}

func (s *Service) expensesCategory(ctx context.Context, clientID uuid.UUID, name, rng, rawPeriod, by string) (ExpensesCategory, error) {
	out := ExpensesCategory{Name: name, By: by, Range: rng, Months: []CategoryMonth{}, Suppliers: []SupplierItem{}, Payments: []PaymentItem{}, Note: categoryNote}
	asOf, ok, err := s.AsOf(ctx, clientID)
	if err != nil {
		return ExpensesCategory{}, err
	}
	if !ok {
		if err := checkRangePeriodSyntax(rng, rawPeriod); err != nil {
			return ExpensesCategory{}, err
		}
		out.SummaryText = chartNoDataText
		return out, nil
	}
	cur, prev, err := s.windowFor(ctx, clientID, rng, rawPeriod, asOf)
	if err != nil {
		return ExpensesCategory{}, err
	}
	cond, args := categoryMatch(name)

	// суммы статьи в окне и в окне сравнения
	var sums struct{ Cur, Prev int64 }
	pFrom, pTo := time.Time{}, time.Time{}
	if prev != nil {
		pFrom, pTo = prev.From, prev.To
	}
	q := `SELECT CAST(COALESCE(SUM(CASE WHEN x.date >= ? AND x.date <= ? THEN x.amount_kopecks ELSE 0 END), 0) AS bigint) AS cur,
	             CAST(COALESCE(SUM(CASE WHEN ? AND x.date >= ? AND x.date <= ? THEN x.amount_kopecks ELSE 0 END), 0) AS bigint) AS prev
	      FROM ` + effectiveExpensesSQL + ` x WHERE ` + cond
	if err := s.DB.WithContext(ctx).Raw(q, append([]any{cur.From, cur.To, prev != nil, pFrom, pTo, clientID}, args...)...).Scan(&sums).Error; err != nil {
		return ExpensesCategory{}, err
	}
	out.TotalKopecks = sums.Cur
	view := cur.view()
	out.AsOf, out.Period, out.PeriodLabel = datePtr(asOf), &view, cur.Label
	if prev != nil {
		ch := sums.Cur - sums.Prev
		out.Comparison = &OverviewComparison{Label: prev.Label, TotalKopecks: sums.Prev, ChangeKopecks: ch, ChangeBps: changeBps(ch, sums.Prev), Phrase: changePhrase(ch, sums.Prev, prev.PrevLabel)}
	}

	// двенадцать месяцев, последний месяц окна справа
	end := monthStart(cur.To)
	first := end.AddDate(0, -11, 0)
	var monthRows []struct {
		Month  string
		Amount int64
	}
	mq := `SELECT to_char(x.date, 'YYYY-MM') AS month, CAST(COALESCE(SUM(x.amount_kopecks), 0) AS bigint) AS amount
	       FROM ` + effectiveExpensesSQL + ` x WHERE x.date >= ? AND x.date <= ? AND ` + cond + ` GROUP BY 1`
	if err := s.DB.WithContext(ctx).Raw(mq, append([]any{clientID, first, lastOfMonth(end)}, args...)...).Scan(&monthRows).Error; err != nil {
		return ExpensesCategory{}, err
	}
	byMonth := map[string]int64{}
	for _, r := range monthRows {
		byMonth[r.Month] = r.Amount
	}
	for i := 0; i < 12; i++ {
		m := first.AddDate(0, i, 0)
		key := m.Format("2006-01")
		out.Months = append(out.Months, CategoryMonth{
			Key: key, Label: chartMonthLabel(m), AmountKopecks: byMonth[key],
			Selected: !lastOfMonth(m).Before(cur.From) && !m.After(cur.To),
			Partial:  m.Equal(monthStart(asOf)) && asOf.Before(lastOfMonth(asOf)),
		})
	}

	// разбивка по окну
	if by == BySuppliers {
		var rows []struct {
			Counterparty string
			Amount       int64
		}
		sq := `SELECT x.counterparty AS counterparty, CAST(SUM(x.amount_kopecks) AS bigint) AS amount
		       FROM ` + effectiveExpensesSQL + ` x WHERE x.date >= ? AND x.date <= ? AND ` + cond + ` GROUP BY x.counterparty HAVING SUM(x.amount_kopecks) <> 0`
		if err := s.DB.WithContext(ctx).Raw(sq, append([]any{clientID, cur.From, cur.To}, args...)...).Scan(&rows).Error; err != nil {
			return ExpensesCategory{}, err
		}
		sort.SliceStable(rows, func(a, b int) bool {
			if rows[a].Amount != rows[b].Amount {
				return rows[a].Amount > rows[b].Amount
			}
			return rows[a].Counterparty < rows[b].Counterparty
		})
		amounts := make([]int64, len(rows))
		for i, r := range rows {
			amounts[i] = r.Amount
		}
		shares := apportion(amounts, sums.Cur)
		for i, r := range rows {
			n := r.Counterparty
			if n == "" {
				n = NoSupplierName
			}
			out.Suppliers = append(out.Suppliers, SupplierItem{Counterparty: n, AmountKopecks: r.Amount, ShareBps: shares[i]})
		}
	} else {
		var rows []struct {
			Key          string
			Date         time.Time
			Counterparty string
			DocKind      string
			Amount       int64
		}
		pq := `SELECT x.external_key AS key, x.date AS date, x.counterparty AS counterparty, x.doc_kind AS doc_kind, x.amount_kopecks AS amount
		       FROM ` + effectiveExpensesSQL + ` x WHERE x.date >= ? AND x.date <= ? AND ` + cond + ` ORDER BY x.date DESC, x.amount_kopecks DESC, x.id LIMIT ?`
		if err := s.DB.WithContext(ctx).Raw(pq, append(append([]any{clientID, cur.From, cur.To}, args...), categoryItemsLimit+1)...).Scan(&rows).Error; err != nil {
			return ExpensesCategory{}, err
		}
		if len(rows) > categoryItemsLimit {
			rows, out.Truncated = rows[:categoryItemsLimit], true
		}
		for _, r := range rows {
			n := r.Counterparty
			if n == "" {
				n = NoSupplierName
			}
			out.Payments = append(out.Payments, PaymentItem{Key: r.Key, Date: newDate(r.Date), Counterparty: n, DocKind: r.DocKind, AmountKopecks: r.Amount})
		}
	}
	var count int64
	cq := `SELECT COUNT(*) FROM ` + effectiveExpensesSQL + ` x WHERE x.date >= ? AND x.date <= ? AND ` + cond
	if err := s.DB.WithContext(ctx).Raw(cq, append([]any{clientID, cur.From, cur.To}, args...)...).Scan(&count).Error; err != nil {
		return ExpensesCategory{}, err
	}
	out.PaymentCount = int(count)
	label := name
	if isReview(name) || name == NoCategoryName {
		label = "Без категории"
	}
	out.SummaryText = label + ", " + strings.ToLower(cur.Label) + ": " + format.Rubles(sums.Cur) + "."
	if out.Comparison != nil && out.Comparison.Phrase != "" {
		out.SummaryText += " " + out.Comparison.Phrase + "."
	}
	return out, nil
}

// ---- «Требует проверки»

// ReviewItem — платёж без категории.
type ReviewItem struct {
	Key           string `json:"key"`
	Date          Date   `json:"date"`
	Counterparty  string `json:"counterparty"`
	DocKind       string `json:"doc_kind"`
	AmountKopecks int64  `json:"amount_kopecks"`
}

// ExpensesReview — ответ GET /v1/reports/expenses/review.
type ExpensesReview struct {
	AsOf         *Date        `json:"as_of"`
	TotalCount   int          `json:"total_count"`
	TotalKopecks int64        `json:"total_kopecks"`
	Offset       int          `json:"offset"`
	Items        []ReviewItem `json:"items"`
	Categories   []string     `json:"categories"`
}

// ExpenseCategoryChoices — статьи, из которых пользователь выбирает категорию платежа: все категории клиента, кроме «без категории».
func (s *Service) ExpenseCategoryChoices(ctx context.Context, clientID uuid.UUID) ([]string, error) {
	var names []string
	err := s.DB.WithContext(ctx).Raw(`
		SELECT DISTINCT category FROM (
			SELECT category FROM expenses WHERE client_id = ?
			UNION SELECT category FROM expense_fixes WHERE client_id = ?
			UNION SELECT category FROM expense_rules WHERE client_id = ?
		) c WHERE category <> '' AND category <> ? ORDER BY category`,
		clientID, clientID, clientID, models.ExpenseNeedsReview).Scan(&names).Error
	if names == nil {
		names = []string{}
	}
	return names, err
}

// ExpensesReview возвращает страницу платежей без категории (новые сверху) и список статей для выбора. limit 1…100, по умолчанию 50.
func (s *Service) ExpensesReview(ctx context.Context, clientID uuid.UUID, offset, limit int) (ExpensesReview, error) {
	if offset < 0 || limit < 0 || limit > reviewMaxLimit {
		return ExpensesReview{}, ErrInvalidPage
	}
	if limit == 0 {
		limit = 50
	}
	return readSnapshot(ctx, s, func(tx *Service) (ExpensesReview, error) {
		out := ExpensesReview{Offset: offset, Items: []ReviewItem{}}
		asOf, ok, err := tx.AsOf(ctx, clientID)
		if err != nil {
			return ExpensesReview{}, err
		}
		if ok {
			out.AsOf = datePtr(asOf)
		}
		var tot struct {
			N   int
			Sum int64
		}
		if err := tx.DB.WithContext(ctx).Raw(`
			SELECT COUNT(*) AS n, CAST(COALESCE(SUM(x.amount_kopecks), 0) AS bigint) AS sum
			FROM `+effectiveExpensesSQL+` x WHERE x.category = ? OR x.category = ''`, clientID, models.ExpenseNeedsReview).Scan(&tot).Error; err != nil {
			return ExpensesReview{}, err
		}
		out.TotalCount, out.TotalKopecks = tot.N, tot.Sum
		var rows []struct {
			Key          string
			Date         time.Time
			Counterparty string
			DocKind      string
			Amount       int64
		}
		if err := tx.DB.WithContext(ctx).Raw(`
			SELECT x.external_key AS key, x.date AS date, x.counterparty AS counterparty, x.doc_kind AS doc_kind, x.amount_kopecks AS amount
			FROM `+effectiveExpensesSQL+` x WHERE x.category = ? OR x.category = ''
			ORDER BY x.date DESC, x.amount_kopecks DESC, x.id LIMIT ? OFFSET ?`, clientID, models.ExpenseNeedsReview, limit, offset).Scan(&rows).Error; err != nil {
			return ExpensesReview{}, err
		}
		for _, r := range rows {
			n := r.Counterparty
			if n == "" {
				n = NoSupplierName
			}
			out.Items = append(out.Items, ReviewItem{Key: r.Key, Date: newDate(r.Date), Counterparty: n, DocKind: r.DocKind, AmountKopecks: r.Amount})
		}
		out.Categories, err = tx.ExpenseCategoryChoices(ctx, clientID)
		return out, err
	})
}
