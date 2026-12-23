package reports

import (
	"context"
	"errors"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/models"
	"assistant-backend/internal/tax"
)

// ErrNoTaxProfile — у клиента нет налогового профиля: блок «Налоги» ему не показывается.
var ErrNoTaxProfile = errors.New("reports: у клиента нет налогового профиля")

// ErrTaxRegimeUnsupported — режим налогового профиля клиента не поддерживается расчётом (поддерживается только УСН «доходы минус расходы»):
// ответа с цифрами нет вовсе, блок «Налоги» клиенту не показывается.
var ErrTaxRegimeUnsupported = errors.New("reports: налоговый режим клиента не поддерживается")

// ErrInvalidTaxYear — год расчёта вне окна «текущий и прошлый».
var ErrInvalidTaxYear = errors.New("reports: год расчёта УСН вне окна")

// TaxCalendarMonths — окно налогового календаря в месяцах от даты данных.
const TaxCalendarMonths = 6

// TaxProfileView — профиль клиента.
type TaxProfileView struct {
	Regime    string `json:"regime"`
	RateBps   int    `json:"rate_bps"`
	MinTaxBps int    `json:"min_tax_bps"`
}

// TaxPayment — ближайший налоговый платёж календаря.
type TaxPayment struct {
	Title         string `json:"title"`
	DueDate       Date   `json:"due_date"`
	AmountKopecks *int64 `json:"amount_kopecks"`
	AmountTag     string `json:"amount_tag"`
}

// TaxQuarter — строка года: нарастающий итог периода, оценка аванса и статус.
type TaxQuarter struct {
	Key    string `json:"key"`
	Label  string `json:"label"`
	Status string `json:"status"`
	// IncomeKopecks — доход базы (без НДС плательщика НДС); IncomeWithVATKopecks — поступления как в учёте, VATInIncomeKopecks — НДС,
	// убранный из них (доход с НДС = доход базы + НДС).
	IncomeKopecks        int64 `json:"income_kopecks"`
	IncomeWithVATKopecks int64 `json:"income_with_vat_kopecks"`
	VATInIncomeKopecks   int64 `json:"vat_in_income_kopecks"`
	AcceptedKopecks      int64 `json:"accepted_kopecks"`
	BaseKopecks          int64 `json:"base_kopecks"`
	TaxKopecks           int64 `json:"tax_kopecks"`
	MinTaxKopecks        int64 `json:"min_tax_kopecks"`
	ToPayKopecks         int64 `json:"to_pay_kopecks"`
	IncrementKopecks     int64 `json:"increment_kopecks"`
	// OverpaidKopecks — на сколько ранее исчисленные авансы превышают налог этого периода: аванс тогда ноль, излишек засчитывается.
	OverpaidKopecks int64 `json:"overpaid_kopecks"`
	MinApplies      bool  `json:"min_applies"`
}

// TaxOverviewReport — экран «Налоги».
type TaxOverviewReport struct {
	AsOf        *Date          `json:"as_of"`
	Year        int            `json:"year"`
	Profile     TaxProfileView `json:"profile"`
	NextPayment *TaxPayment    `json:"next_payment"`
	Quarters    []TaxQuarter   `json:"quarters"`
	// YearEstimate — оценка налога за год по данным на дату: к уплате и доплата после уплаты авансов к сроку в марте.
	YearEstimateKopecks int64 `json:"year_estimate_kopecks"`
	YearMinTaxApplies   bool  `json:"year_min_tax_applies"`
	YearExtraKopecks    int64 `json:"year_extra_kopecks"`
	// YearOverpaidKopecks — излишек авансов над налогом года (доплаты нет, излишек засчитывается).
	YearOverpaidKopecks int64  `json:"year_overpaid_kopecks"`
	YearDueDate         Date   `json:"year_due_date"`
	PaidNote            string `json:"paid_note"`
	Disclaimer          string `json:"disclaimer"`
	Message             string `json:"message,omitempty"`
}

// TaxLine — сумма по статье.
type TaxLine struct {
	Category      string `json:"category"`
	AmountKopecks int64  `json:"amount_kopecks"`
}

// TaxUsnReport — «Расчёт УСН» по шагам.
type TaxUsnReport struct {
	AsOf *Date `json:"as_of"`
	// Regime — режим на конец периода расчёта; ставки ниже тоже на конец периода (внутри периода условия могли меняться).
	Regime               string    `json:"regime"`
	Period               string    `json:"period"`
	Label                string    `json:"label"`
	Year                 int       `json:"year"`
	From                 Date      `json:"from"`
	To                   Date      `json:"to"`
	Partial              bool      `json:"partial"`
	IncomeKopecks        int64     `json:"income_kopecks"`
	IncomeWithVATKopecks int64     `json:"income_with_vat_kopecks"`
	VATInIncomeKopecks   int64     `json:"vat_in_income_kopecks"`
	ExpensesKopecks      int64     `json:"expenses_kopecks"`
	AcceptedKopecks      int64     `json:"accepted_kopecks"`
	BaseKopecks          int64     `json:"base_kopecks"`
	TaxKopecks           int64     `json:"tax_kopecks"`
	MinTaxKopecks        int64     `json:"min_tax_kopecks"`
	ToPayKopecks         int64     `json:"to_pay_kopecks"`
	MinApplies           bool      `json:"min_applies"`
	IncrementKopecks     int64     `json:"increment_kopecks"`
	OverpaidKopecks      int64     `json:"overpaid_kopecks"`
	PaidNote             string    `json:"paid_note"`
	Included             []TaxLine `json:"included"`
	Excluded             []TaxLine `json:"excluded"`
	RateBps              int       `json:"rate_bps"`
	MinTaxBps            int       `json:"min_tax_bps"`
	Disclaimer           string    `json:"disclaimer"`
	Message              string    `json:"message,omitempty"`
}

// TaxCalendarItem — строка налогового календаря.
type TaxCalendarItem struct {
	Title         string `json:"title"`
	DueDate       Date   `json:"due_date"`
	Kind          string `json:"kind"`
	AmountKopecks *int64 `json:"amount_kopecks"`
	AmountTag     string `json:"amount_tag"`
	DaysUntilDue  int    `json:"days_until_due"`
}

// TaxCalendarReport — «Налоговый календарь» на шесть месяцев.
type TaxCalendarReport struct {
	AsOf       *Date             `json:"as_of"`
	Filter     string            `json:"filter"`
	To         Date              `json:"to"`
	Items      []TaxCalendarItem `json:"items"`
	Disclaimer string            `json:"disclaimer"`
	Message    string            `json:"message,omitempty"`
}

const paidNote = "Авансы по УСН в учёте не выделены: платёж идёт единым налоговым платежом. Аванс за период — оценка: налог нарастающим итогом минус налог прошлого периода, при условии что прежние авансы уплачены."

// taxBook собирает книгу для расчёта: историю налогового профиля клиента, доходы и принимаемые по категориям расходы за прошлый и
// текущий год до даты данных. Режим, действующий на дату данных (без данных — последний заданный), должен поддерживаться расчётом, иначе
// ErrTaxRegimeUnsupported: блок «Налоги» клиенту не показывается. Периоды расчёта, захватывающие неподдерживаемый режим прошлого,
// проверяют сами отчёты по признаку Calc.Unsupported.
func (s *Service) taxBook(ctx context.Context, id uuid.UUID) (tax.Book, TaxProfileView, bool, error) {
	tl, hasProfile, err := clientprofile.TaxTimeline(s.DB.WithContext(ctx), id)
	if err != nil {
		return tax.Book{}, TaxProfileView{}, false, err
	}
	if !hasProfile {
		return tax.Book{}, TaxProfileView{}, false, ErrNoTaxProfile
	}
	asOf, ok, err := s.AsOf(ctx, id)
	if err != nil {
		return tax.Book{}, TaxProfileView{}, false, err
	}
	cur := tl[len(tl)-1]
	if ok {
		cur = tl.At(asOf)
	}
	if !tax.Supports(cur.Regime) {
		return tax.Book{}, TaxProfileView{}, false, ErrTaxRegimeUnsupported
	}
	view := TaxProfileView{Regime: cur.Regime, RateBps: int(cur.RateBps), MinTaxBps: int(cur.MinTaxBps)}
	if !ok {
		return tax.Book{}, view, false, nil
	}
	b := tax.Book{Periods: tl, AsOf: asOf}
	from := time.Date(asOf.Year()-1, time.January, 1, 0, 0, 0, 0, time.UTC)
	var incomes []models.Income
	if err := s.DB.WithContext(ctx).Where("client_id = ? AND date BETWEEN ? AND ?", id, from, asOf).Find(&incomes).Error; err != nil {
		return b, view, false, err
	}
	for _, in := range incomes {
		b.Incomes = append(b.Incomes, tax.Income{Date: day(in.Date), Amount: in.AmountKopecks, VAT: in.VATKopecks})
	}
	var settings []models.ExpenseCategorySetting
	if err := s.DB.WithContext(ctx).Where("client_id = ?", id).Order("category").Find(&settings).Error; err != nil {
		return b, view, false, err
	}
	if len(settings) > 0 {
		b.Deductible = append([]string{}, tax.DeductibleCategories...)
		for _, st := range settings {
			switch st.Deductible {
			case models.DeductibleYes:
				b.Deductible = append(b.Deductible, st.Category)
			case models.DeductibleAsk:
				b.Undecided = append(b.Undecided, st.Category)
			}
		}
	}
	var rows []struct {
		Date     time.Time
		Category string
		Amount   int64
	}
	if err := s.DB.WithContext(ctx).Raw(`SELECT date, category, amount_kopecks AS amount FROM `+EffectiveExpensesSQL+` AS e WHERE date BETWEEN ? AND ?`, id, from, asOf).
		Scan(&rows).Error; err != nil {
		return b, view, false, err
	}
	for _, r := range rows {
		b.Expenses = append(b.Expenses, tax.Expense{Date: day(r.Date), Category: r.Category, Amount: r.Amount})
	}
	var moves []models.CashWithdrawal
	if err := s.DB.WithContext(ctx).Where("client_id = ? AND month BETWEEN ? AND ? AND kind IN ?", id, from, asOf,
		[]string{models.WithdrawalOtherMovement, models.WithdrawalOwnerPayout}).Find(&moves).Error; err != nil {
		return b, view, false, err
	}
	for _, m := range moves {
		b.Movements = append(b.Movements, tax.Movement{Month: day(m.Month), Kind: m.Kind, Amount: m.AmountKopecks})
	}
	return b, view, true, nil
}

func toQuarter(q tax.Quarter) TaxQuarter {
	return TaxQuarter{Key: q.Key, Label: q.Label, Status: q.Status, IncomeKopecks: q.Income, IncomeWithVATKopecks: q.IncomeWithVAT, VATInIncomeKopecks: q.VATExcluded, AcceptedKopecks: q.Accepted, BaseKopecks: q.Base,
		TaxKopecks: q.Tax, MinTaxKopecks: q.MinTax, ToPayKopecks: q.ToPay, IncrementKopecks: q.Increment, OverpaidKopecks: q.Overpaid, MinApplies: q.MinApplies}
}

// TaxOverview — экран «Налоги»: ближайший платёж, четыре строки года и оценка за год.
func (s *Service) TaxOverview(ctx context.Context, id uuid.UUID) (TaxOverviewReport, error) {
	return readSnapshot(ctx, s, func(tx *Service) (TaxOverviewReport, error) {
		b, view, ok, err := tx.taxBook(ctx, id)
		r := TaxOverviewReport{Profile: view, Disclaimer: tax.Disclaimer, PaidNote: paidNote, Quarters: []TaxQuarter{}}
		if err != nil {
			return r, err
		}
		if !ok {
			r.Message = noMoneyData
			return r, nil
		}
		r.AsOf, r.Year = datePtr(b.AsOf), b.AsOf.Year()
		for _, q := range b.Year(r.Year) {
			if q.Unsupported {
				return TaxOverviewReport{}, ErrTaxRegimeUnsupported
			}
			r.Quarters = append(r.Quarters, toQuarter(q))
			if q.Key == tax.PeriodYear {
				r.YearEstimateKopecks, r.YearMinTaxApplies, r.YearExtraKopecks, r.YearOverpaidKopecks = q.ToPay, q.MinApplies, q.Increment, q.Overpaid
			}
		}
		r.YearDueDate = newDate(time.Date(r.Year+1, time.March, 25, 0, 0, 0, 0, time.UTC))
		cal, err := tx.taxCalendar(ctx, id, b, "payments")
		if err != nil {
			return r, err
		}
		if len(cal) > 0 {
			first := cal[0]
			r.NextPayment = &TaxPayment{Title: first.Title, DueDate: first.DueDate, AmountKopecks: first.AmountKopecks, AmountTag: first.AmountTag}
		}
		return r, nil
	})
}

// TaxUsn — «Расчёт УСН» за период нарастающим итогом.
func (s *Service) TaxUsn(ctx context.Context, id uuid.UUID, period string, year int) (TaxUsnReport, error) {
	if !tax.ValidPeriod(period) {
		return TaxUsnReport{}, ErrInvalidPeriod
	}
	return readSnapshot(ctx, s, func(tx *Service) (TaxUsnReport, error) {
		b, view, ok, err := tx.taxBook(ctx, id)
		r := TaxUsnReport{Period: period, Disclaimer: tax.Disclaimer, PaidNote: paidNote, Included: []TaxLine{}, Excluded: []TaxLine{},
			Regime: view.Regime, RateBps: view.RateBps, MinTaxBps: view.MinTaxBps}
		if err != nil {
			return r, err
		}
		if !ok {
			r.Message = noMoneyData
			return r, nil
		}
		if year == 0 {
			year = b.AsOf.Year()
		}
		if year != b.AsOf.Year() && year != b.AsOf.Year()-1 {
			return r, ErrInvalidTaxYear
		}
		c := b.Compute(year, period)
		if c.Unsupported {
			return TaxUsnReport{}, ErrTaxRegimeUnsupported
		}
		var inc, over int64
		for _, q := range b.Year(year) {
			if q.Key == period {
				inc, over = q.Increment, q.Overpaid
			}
		}
		r.AsOf, r.Label, r.Year, r.From, r.To, r.Partial = datePtr(b.AsOf), c.Label, year, newDate(c.From), newDate(c.To), c.Partial
		r.Regime, r.RateBps, r.MinTaxBps = c.Regime, int(c.RateBps), int(c.MinTaxBps)
		r.IncomeKopecks, r.IncomeWithVATKopecks, r.VATInIncomeKopecks, r.ExpensesKopecks, r.AcceptedKopecks = c.Income, c.IncomeWithVAT, c.VATExcluded, c.ExpensesTotal, c.Accepted
		r.BaseKopecks, r.TaxKopecks, r.MinTaxKopecks, r.ToPayKopecks, r.MinApplies, r.IncrementKopecks, r.OverpaidKopecks = c.Base, c.Tax, c.MinTax, c.ToPay, c.MinApplies, inc, over
		for _, l := range c.Included {
			r.Included = append(r.Included, TaxLine{Category: l.Category, AmountKopecks: l.Amount})
		}
		for _, l := range c.Excluded {
			r.Excluded = append(r.Excluded, TaxLine{Category: l.Category, AmountKopecks: l.Amount})
		}
		return r, nil
	})
}

// TaxCalendar — календарь сроков на шесть месяцев с метками суммы: «известна» (из учёта), «оценка» (расчёт УСН), «без суммы».
func (s *Service) TaxCalendar(ctx context.Context, id uuid.UUID, filter string) (TaxCalendarReport, error) {
	switch filter {
	case "":
		filter = "all"
	case "all", "payments", "reports":
	default:
		return TaxCalendarReport{}, ErrInvalidPeriod
	}
	return readSnapshot(ctx, s, func(tx *Service) (TaxCalendarReport, error) {
		b, _, ok, err := tx.taxBook(ctx, id)
		r := TaxCalendarReport{Filter: filter, Disclaimer: tax.Disclaimer, Items: []TaxCalendarItem{}}
		if err != nil {
			return r, err
		}
		if !ok {
			r.Message = noMoneyData
			return r, nil
		}
		items, err := tx.taxCalendar(ctx, id, b, filter)
		if err != nil {
			return r, err
		}
		r.AsOf, r.To, r.Items = datePtr(b.AsOf), newDate(b.AsOf.AddDate(0, TaxCalendarMonths, 0)), items
		return r, nil
	})
}

func (s *Service) taxCalendar(ctx context.Context, id uuid.UUID, b tax.Book, filter string) ([]TaxCalendarItem, error) {
	end := b.AsOf.AddDate(0, TaxCalendarMonths, 0)
	var rows []models.Deadline
	if err := s.DB.WithContext(ctx).Where("client_id = ? AND due_date BETWEEN ? AND ?", id, b.AsOf, end).Find(&rows).Error; err != nil {
		return nil, err
	}
	items := []TaxCalendarItem{}
	for _, row := range rows {
		kind := tax.KindOfRow(row.Title, row.AmountKopecks != nil)
		if (filter == "payments" && kind != tax.KindPayment) || (filter == "reports" && kind != tax.KindReport) {
			continue
		}
		item := TaxCalendarItem{Title: row.Title, DueDate: newDate(row.DueDate), Kind: kind, AmountKopecks: row.AmountKopecks, AmountTag: tax.TagUnknown,
			DaysUntilDue: DaysBetween(b.AsOf, row.DueDate)}
		switch {
		case row.AmountKopecks != nil && row.Estimated:
			item.AmountTag = tax.TagEstimate
		case row.AmountKopecks != nil:
			item.AmountTag = tax.TagKnown
		default:
			if amount, est := b.Estimate(row.Title, row.DueDate); est {
				a := amount
				item.AmountKopecks, item.AmountTag = &a, tax.TagEstimate
			}
		}
		items = append(items, item)
	}
	sortTaxCalendar(items)
	return items, nil
}

func sortTaxCalendar(items []TaxCalendarItem) {
	for i := 1; i < len(items); i++ {
		for j := i; j > 0 && taxLess(items[j], items[j-1]); j-- {
			items[j], items[j-1] = items[j-1], items[j]
		}
	}
}

func taxLess(a, b TaxCalendarItem) bool {
	if !a.DueDate.Time().Equal(b.DueDate.Time()) {
		return a.DueDate.Time().Before(b.DueDate.Time())
	}
	return a.Title < b.Title
}

// TaxQuestions — список «К проверке у бухгалтера» за период года (по умолчанию год нарастающим итогом), вычисленный по данным клиента.
// Нет профиля — ErrNoTaxProfile; нет данных об остатке — пустой список без вывода (экран показывает сообщение «нет данных»).
func (s *Service) TaxQuestions(ctx context.Context, id uuid.UUID, period string, year int) ([]tax.Question, error) {
	if period == "" {
		period = tax.PeriodYear
	}
	if !tax.ValidPeriod(period) {
		return nil, ErrInvalidPeriod
	}
	qs, err := readSnapshot(ctx, s, func(tx *Service) ([]tax.Question, error) {
		b, _, ok, err := tx.taxBook(ctx, id)
		if err != nil || !ok {
			return nil, err
		}
		if year == 0 {
			year = b.AsOf.Year()
		}
		if year != b.AsOf.Year() && year != b.AsOf.Year()-1 {
			return nil, ErrInvalidTaxYear
		}
		c := b.Compute(year, period)
		if c.Unsupported {
			return nil, ErrTaxRegimeUnsupported
		}
		return tax.QuestionsOrNone(b.QuestionFacts(c)), nil
	})
	return qs, err
}
