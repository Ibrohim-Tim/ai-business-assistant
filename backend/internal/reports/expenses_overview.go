package reports

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
)

// Блок «Расходы» (docs/design/expenses.md): экран «Расходы» (кольцо долей и список статей за месяц, год или всё время), экран статьи
// (12 месяцев и разбивка по поставщикам или платежам) и список «Требует проверки». Все числа, доли и фразы считает сервер; категории
// берутся через EffectiveExpensesSQL, то есть с решениями пользователя.

// Диапазоны экрана «Расходы».
const (
	RangeMonth = "month"
	RangeYear  = "year"
	RangeAll   = "all"
)

// ErrInvalidRange — параметр range не из закрытого списка.
var ErrInvalidRange = errors.New("invalid range")

const (
	// OverviewTopCategories — сколько статей показывается отдельными строками; остальные сворачиваются в «Остальное».
	OverviewTopCategories = 6
	// stableChangePercent — изменение до этого порога включительно (по точным копейкам) читается как «существенно не изменились».
	stableChangePercent = 15
	// categoryItemsLimit — не больше платежей в списке «По платежам».
	categoryItemsLimit = 200
	// reviewMaxLimit — не больше платежей на страницу «Требует проверки».
	reviewMaxLimit = 100
	// uncategorizedMinBps — плашка «без категории» показывается от этой доли расходов (1%).
	uncategorizedMinBps = 100
	// maxCategoryNameRunes — длина названия статьи в запросе.
	maxCategoryNameRunes = 120

	// NoSupplierName — подпись платежей без поставщика в разбивке по поставщикам.
	NoSupplierName = "Без поставщика"

	categoryNote = "Расходы считаются по дате оплаты (кассовый метод)."
)

// window — окно расчёта: календарный месяц, год до as_of или всё время.
type window struct {
	Key     string
	Label   string
	From    time.Time
	To      time.Time
	Partial bool
	// PrevLabel — как называется предыдущее окно в фразе сравнения («в октябре», «за тот же срок 2025 года»).
	PrevLabel string
}

func (w window) view() PeriodView {
	return PeriodView{Key: w.Key, From: newDate(w.From), To: newDate(w.To), Partial: w.Partial}
}

func capitalize(s string) string {
	r := []rune(s)
	if len(r) == 0 {
		return s
	}
	return strings.ToUpper(string(r[:1])) + string(r[1:])
}

// windowFor строит окно диапазона и окно сравнения (nil у «Всё»). raw: месяц YYYY-MM, this_month, last_month, год YYYY или пусто.
func (s *Service) windowFor(ctx context.Context, clientID uuid.UUID, rng, raw string, asOf time.Time) (cur window, prev *window, err error) {
	switch rng {
	case "", RangeMonth:
		p, err := ParsePeriod(raw, asOf)
		if err != nil {
			return window{}, nil, err
		}
		pp := p.Previous()
		label := "в " + format.MonthPrepositional(pp.From.Month())
		if p.Partial {
			label = "за такой же срок " + format.MonthGenitive(pp.From.Month())
		}
		cur = window{Key: p.Key, Label: capitalize(monthWithYear(p.From)), From: p.From, To: p.To, Partial: p.Partial}
		return cur, &window{Key: pp.Key, Label: monthWithYear(pp.From), From: pp.From, To: pp.To, PrevLabel: label}, nil
	case RangeYear:
		year := asOf.Year()
		if raw != "" {
			y, convErr := strconv.Atoi(raw)
			if convErr != nil || len(raw) != 4 || y < minPeriodYear || y > asOf.Year() {
				return window{}, nil, ErrInvalidPeriod
			}
			year = y
		}
		from := date(year, time.January, 1)
		end := date(year, time.December, 31)
		to := end
		if to.After(asOf) {
			to = asOf
		}
		cur = window{Key: strconv.Itoa(year), Label: fmt.Sprintf("%d год", year), From: from, To: to, Partial: to.Before(end)}
		pFrom := date(year-1, time.January, 1)
		pTo := date(year-1, time.December, 31)
		label := fmt.Sprintf("в %d году", year-1)
		if cur.Partial {
			pTo = date(year-1, to.Month(), to.Day())
			if to.Month() == time.February && to.Day() == 29 {
				pTo = date(year-1, time.February, 28)
			}
			label = fmt.Sprintf("за такой же срок %d года", year-1)
		}
		return cur, &window{Key: strconv.Itoa(year - 1), Label: fmt.Sprintf("%d год", year-1), From: pFrom, To: pTo, PrevLabel: label}, nil
	case RangeAll:
		if raw != "" {
			return window{}, nil, ErrInvalidPeriod
		}
		from := asOf
		var first sql.NullTime // MIN по пустому набору это NULL
		if err := s.DB.WithContext(ctx).Raw(`SELECT MIN(date) FROM expenses WHERE client_id = ?`, clientID).Scan(&first).Error; err != nil {
			return window{}, nil, err
		}
		if first.Valid && first.Time.Before(from) {
			from = day(first.Time)
		}
		return window{Key: "all", Label: "Всё время", From: from, To: asOf}, nil, nil
	}
	return window{}, nil, ErrInvalidRange
}

// ---- экран «Расходы»

// OverviewComparison — сравнение с предыдущим окном той же длины.
type OverviewComparison struct {
	Label         string `json:"label"`
	TotalKopecks  int64  `json:"total_kopecks"`
	ChangeKopecks int64  `json:"change_kopecks"`
	ChangeBps     *int   `json:"change_bps"`
	Phrase        string `json:"phrase"`
}

// OverviewCategory — строка списка статей.
type OverviewCategory struct {
	Name          string `json:"name"`
	ColorRank     int    `json:"color_rank"`
	NeedsReview   bool   `json:"needs_review"`
	AmountKopecks int64  `json:"amount_kopecks"`
	ShareBps      int    `json:"share_bps"`
	// ChangeKopecks и ChangeBps: nil у «Всё» (сравнения нет); ChangeBps nil, если раньше было 0.
	ChangeKopecks *int64 `json:"change_kopecks"`
	ChangeBps     *int   `json:"change_bps"`
	// Direction: up, down, flat (изменения нет), new (раньше было 0), none (сравнения нет).
	Direction string `json:"direction"`
}

// OverviewOther — свёрнутые мелкие статьи («Остальное (N)»).
type OverviewOther struct {
	Count         int   `json:"count"`
	AmountKopecks int64 `json:"amount_kopecks"`
	ShareBps      int   `json:"share_bps"`
}

// Uncategorized — расходы без категории: плашка «N% расходов без категории».
type Uncategorized struct {
	ShareBps     int   `json:"share_bps"`
	TotalKopecks int64 `json:"total_kopecks"`
}

// ExpensesOverview — ответ GET /v1/reports/expenses/overview. Пока снимков остатка нет, as_of, period и total_kopecks равны null.
type ExpensesOverview struct {
	AsOf        *Date       `json:"as_of"`
	Range       string      `json:"range"`
	Period      *PeriodView `json:"period"`
	PeriodLabel string      `json:"period_label"`
	// PeriodLine — период словами из дат окна (у «Всё»: «Данные с …»); пусто, пока снимков нет.
	PeriodLine    string              `json:"period_line"`
	TotalKopecks  *int64              `json:"total_kopecks"`
	Comparison    *OverviewComparison `json:"comparison"`
	Categories    []OverviewCategory  `json:"categories"`
	Other         *OverviewOther      `json:"other"`
	Uncategorized *Uncategorized      `json:"uncategorized"`
	SummaryText   string              `json:"summary_text"`
	SpeechText    string              `json:"speech_text"`
}

type categorySums struct {
	Category string
	Cur      int64
	Prev     int64
}

// sumsByCategory — суммы по эффективным категориям за два окна (prev может быть пустым: тогда его сумма нулевая).
func (s *Service) sumsByCategory(ctx context.Context, clientID uuid.UUID, cur window, prev *window) ([]categorySums, error) {
	from, to := cur.From, cur.To
	pFrom, pTo := time.Time{}, time.Time{}
	if prev != nil {
		pFrom, pTo = prev.From, prev.To
		if pFrom.Before(from) {
			from = pFrom
		}
	}
	var rows []categorySums
	err := s.DB.WithContext(ctx).Raw(`
		SELECT category,
		       CAST(COALESCE(SUM(CASE WHEN date >= ? AND date <= ? THEN amount_kopecks ELSE 0 END), 0) AS bigint) AS cur,
		       CAST(COALESCE(SUM(CASE WHEN ? AND date >= ? AND date <= ? THEN amount_kopecks ELSE 0 END), 0) AS bigint) AS prev
		FROM `+effectiveSQL(ctx)+` x
		WHERE x.date >= ? AND x.date <= ?
		GROUP BY category`,
		cur.From, cur.To, prev != nil, pFrom, pTo, clientID, from, to,
	).Scan(&rows).Error
	return rows, err
}

func isReview(name string) bool { return name == models.ExpenseNeedsReview || name == "" }

// apportion делит 100% (10 000 б. п.) между суммами методом наибольших остатков: сумма долей всегда ровно 10 000, если итог не нулевой.
func apportion(amounts []int64, total int64) []int {
	out := make([]int, len(amounts))
	if total == 0 {
		return out
	}
	type rem struct {
		i int
		r int64
	}
	var rems []rem
	assigned := 0
	for i, a := range amounts {
		n := a * 10_000
		q := n / total
		r := n % total
		if r != 0 && (r < 0) != (total < 0) { // деление к минус бесконечности
			q--
			r += total
		}
		out[i] = int(q)
		assigned += int(q)
		rems = append(rems, rem{i, abs64(r)})
	}
	sort.SliceStable(rems, func(a, b int) bool { return rems[a].r > rems[b].r })
	for k := 0; assigned < 10_000 && k < len(rems); k++ {
		out[rems[k].i]++
		assigned++
	}
	return out
}

// ExpensesOverview строит экран «Расходы». range: month (по умолчанию), year, all; period: месяц YYYY-MM, this_month, last_month или год YYYY.
func (s *Service) ExpensesOverview(ctx context.Context, clientID uuid.UUID, rng, rawPeriod string) (ExpensesOverview, error) {
	if rng == "" {
		rng = RangeMonth
	}
	if rng != RangeMonth && rng != RangeYear && rng != RangeAll {
		return ExpensesOverview{}, ErrInvalidRange
	}
	return readSnapshot(ctx, s, func(tx *Service) (ExpensesOverview, error) {
		return tx.expensesOverview(ctx, clientID, rng, rawPeriod)
	})
}

func (s *Service) expensesOverview(ctx context.Context, clientID uuid.UUID, rng, rawPeriod string) (ExpensesOverview, error) {
	out := ExpensesOverview{Range: rng, Categories: []OverviewCategory{}}
	asOf, ok, err := s.AsOf(ctx, clientID)
	if err != nil {
		return ExpensesOverview{}, err
	}
	if !ok {
		if err := checkRangePeriodSyntax(rng, rawPeriod); err != nil {
			return ExpensesOverview{}, err
		}
		out.SummaryText, out.SpeechText = chartNoDataText, chartNoDataText
		return out, nil
	}
	cur, prev, err := s.windowFor(ctx, clientID, rng, rawPeriod, asOf)
	if err != nil {
		return ExpensesOverview{}, err
	}
	if rng == RangeYear && prev != nil {
		// год сравнивается с прошлым годом, только если прошлый срок целиком лежит в данных: иначе «больше» или «раньше не было»
		// это утверждение о неполных данных (месяц сравнивается по-прежнему)
		dataFrom, has, err := s.DataFrom(ctx, clientID)
		if err != nil {
			return ExpensesOverview{}, err
		}
		if !has || prev.From.Before(dataFrom) {
			prev = nil
		}
	}
	sums, err := s.sumsByCategory(ctx, clientID, cur, prev)
	if err != nil {
		return ExpensesOverview{}, err
	}
	// пустое название и «Требует проверки» это одна строка «без категории»
	merged := map[string]*categorySums{}
	var order []string
	for _, r := range sums {
		if r.Cur == 0 && r.Prev == 0 {
			continue
		}
		name := r.Category
		if isReview(name) {
			name = models.ExpenseNeedsReview
		}
		m, ok := merged[name]
		if !ok {
			m = &categorySums{Category: name}
			merged[name] = m
			order = append(order, name)
		}
		m.Cur += r.Cur
		m.Prev += r.Prev
	}
	list := make([]categorySums, 0, len(order))
	var total, prevTotal int64
	for _, n := range order {
		list = append(list, *merged[n])
		total += merged[n].Cur
		prevTotal += merged[n].Prev
	}
	sort.SliceStable(list, func(a, b int) bool {
		if list[a].Cur != list[b].Cur {
			return list[a].Cur > list[b].Cur
		}
		if list[a].Prev != list[b].Prev {
			return list[a].Prev > list[b].Prev
		}
		return list[a].Category < list[b].Category
	})
	// статьи без суммы в периоде (были только раньше) в список не идут: на экране периода их нет
	shown := list[:0:0]
	for _, c := range list {
		if c.Cur != 0 {
			shown = append(shown, c)
		}
	}
	top := shown
	var rest []categorySums
	if len(top) > OverviewTopCategories {
		top, rest = shown[:OverviewTopCategories], shown[OverviewTopCategories:]
	}
	amounts := make([]int64, 0, len(top)+1)
	for _, c := range top {
		amounts = append(amounts, c.Cur)
	}
	var restSum int64
	for _, c := range rest {
		restSum += c.Cur
	}
	if len(rest) > 0 {
		amounts = append(amounts, restSum)
	}
	shares := apportion(amounts, total)
	for i, c := range top {
		oc := OverviewCategory{Name: c.Category, ColorRank: i, NeedsReview: isReview(c.Category), AmountKopecks: c.Cur, ShareBps: shares[i], Direction: "none"}
		if prev != nil {
			ch := c.Cur - c.Prev
			oc.ChangeKopecks, oc.ChangeBps, oc.Direction = &ch, changeBps(ch, c.Prev), direction(ch, c.Prev)
		}
		out.Categories = append(out.Categories, oc)
	}
	if len(rest) > 0 {
		out.Other = &OverviewOther{Count: len(rest), AmountKopecks: restSum, ShareBps: shares[len(shares)-1]}
	}
	if m, ok := merged[models.ExpenseNeedsReview]; ok && m.Cur > 0 && total > 0 {
		// порог по точным копейкам: доля, округлённая до 1%, ещё не повод для плашки
		if m.Cur*10_000 >= int64(uncategorizedMinBps)*total {
			out.Uncategorized = &Uncategorized{ShareBps: shareBps(m.Cur, total), TotalKopecks: m.Cur}
		}
	}
	view := cur.view()
	out.AsOf, out.Period, out.PeriodLabel, out.TotalKopecks = datePtr(asOf), &view, cur.Label, &total
	if rng == RangeAll {
		out.PeriodLine = format.DataFromWords(cur.From)
	} else {
		out.PeriodLine = format.PeriodWords(cur.From, cur.To)
	}
	if prev != nil {
		ch := total - prevTotal
		out.Comparison = &OverviewComparison{Label: prev.Label, TotalKopecks: prevTotal, ChangeKopecks: ch, ChangeBps: changeBps(ch, prevTotal), Phrase: changePhrase(ch, prevTotal, prev.PrevLabel)}
	}
	out.SummaryText, out.SpeechText = overviewTexts(out, shown)
	return out, nil
}

// checkRangePeriodSyntax проверяет параметры, не зная as_of (клиент без снимков): неверный параметр это ошибка клиента, а не «нет данных».
func checkRangePeriodSyntax(rng, raw string) error {
	far := date(9999, time.December, 31)
	switch rng {
	case RangeMonth:
		return CheckPeriodSyntax(raw)
	case RangeYear:
		if raw == "" {
			return nil
		}
		y, err := strconv.Atoi(raw)
		if err != nil || len(raw) != 4 || y < minPeriodYear || y > far.Year() {
			return ErrInvalidPeriod
		}
	case RangeAll:
		if raw != "" {
			return ErrInvalidPeriod
		}
	}
	return nil
}

func direction(change, prev int64) string {
	switch {
	case change == 0:
		return "flat"
	case prev == 0:
		return "new"
	case change > 0:
		return "up"
	}
	return "down"
}

// changePhrase — «на 9% меньше, чем в октябре». Изменение до 15% включительно (по точным копейкам) «существенно не изменились».
func changePhrase(change, prev int64, prevLabel string) string {
	switch {
	case prev == 0 && change == 0:
		return ""
	case prev == 0:
		return "Раньше за такой срок расходов не было"
	case change == 0:
		return "Расходы не изменились по сравнению с периодом " + prevLabel
	case abs64(change)*100 <= prev*stableChangePercent:
		return "Расходы существенно не изменились, " + prevLabel
	}
	pct := format.Percent(*changeBps(abs64(change), prev))
	if change > 0 {
		return "На " + pct + " больше, чем " + prevLabel
	}
	return "На " + pct + " меньше, чем " + prevLabel
}

func overviewTexts(o ExpensesOverview, shown []categorySums) (summary, speech string) {
	if o.TotalKopecks == nil {
		return chartNoDataText, chartNoDataText
	}
	if len(shown) == 0 {
		t := "Расходов за период нет."
		return t, t
	}
	summary = "Расходы, " + strings.ToLower(o.PeriodLabel) + ": " + format.Rubles(*o.TotalKopecks) + "."
	if o.Comparison != nil && o.Comparison.Phrase != "" {
		summary += " " + o.Comparison.Phrase + "."
	}
	parts := make([]string, 0, len(o.Categories)+1)
	for _, c := range o.Categories {
		name := c.Name
		if c.NeedsReview {
			name = "без категории"
		}
		parts = append(parts, fmt.Sprintf("%s: %s, %s", name, format.Rubles(c.AmountKopecks), format.Percent(c.ShareBps)))
	}
	if o.Other != nil {
		parts = append(parts, fmt.Sprintf("остальное, %d %s: %s, %s", o.Other.Count, pluralArticles(o.Other.Count), format.Rubles(o.Other.AmountKopecks), format.Percent(o.Other.ShareBps)))
	}
	speech = summary + " По статьям: " + strings.Join(parts, "; ") + "."
	if o.Uncategorized != nil {
		speech += " Без категории " + format.Percent(o.Uncategorized.ShareBps) + " расходов, нужна проверка."
	}
	return summary, speech
}

func pluralArticles(n int) string {
	switch {
	case n%100 >= 11 && n%100 <= 14:
		return "статей"
	case n%10 == 1:
		return "статья"
	case n%10 >= 2 && n%10 <= 4:
		return "статьи"
	}
	return "статей"
}
