package control

import (
	"context"
	"database/sql"
	"fmt"
	"sort"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

// Fact — строка «подпись: значение» в находке.
type Fact struct {
	Label string `json:"label"`
	Value string `json:"value"`
}

// ChartPoint — столбец графика находки (сумма за месяц или остаток на конец месяца).
type ChartPoint struct {
	Label        string `json:"label"`
	ValueKopecks int64  `json:"value_kopecks"`
}

// Chart — столбики находки с подписью для чтения с экрана.
type Chart struct {
	Title  string       `json:"title"`
	Points []ChartPoint `json:"points"`
	Speech string       `json:"speech"`
}

// Finding — находка. AmountKopecks нужен для сортировки внутри важности и в ответ не идёт.
type Finding struct {
	ID         string `json:"id"`
	Key        string `json:"key"`
	Importance string `json:"importance"`
	Title      string `json:"title"`
	Headline   string `json:"headline"`
	Facts      []Fact `json:"facts"`
	Chart      *Chart `json:"chart"`
	Question   string `json:"question"`
	Status     string `json:"status"`
	AsOf       string `json:"as_of"`
	amount     int64
}

// Amount — сумма находки в копейках: ею упорядочиваются находки одной важности (в ответ клиенту не идёт).
func (f Finding) Amount() int64 { return f.amount }

// Counts — число открытых находок по важности.
type Counts struct {
	Important int `json:"important"`
	Attention int `json:"attention"`
	Info      int `json:"info"`
}

// List — ответ GET /v1/control/findings: открытые находки по важности (внутри группы по убыванию суммы) и число решённых.
type List struct {
	AsOf          *reports.Date `json:"as_of"`
	Counts        Counts        `json:"counts"`
	Findings      []Finding     `json:"findings"`
	ResolvedCount int           `json:"resolved_count"`
	Resolved      []Finding     `json:"resolved"`
}

// Config — настройки правил: долги меньше MinDebtKopecks не дают отдельной находки (группируются) и не определяют возраст просрочки.
type Config struct{ MinDebtKopecks int64 }

// Service считает находки по таблицам клиента.
type Service struct {
	DB     *gorm.DB
	Config Config
}

// Findings возвращает находки клиента. Скрытые и проверенные в Findings не входят, их число в ResolvedCount; с includeResolved они есть в
// Resolved. Список полный, графика и фактов в нём нет (их читает Finding по ключу).
func (s *Service) Findings(ctx context.Context, clientID uuid.UUID, includeResolved bool) (List, error) {
	out := List{Findings: []Finding{}, Resolved: []Finding{}}
	err := s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		asOf, all, err := compute(ctx, tx, clientID, s.Config)
		if err != nil {
			return err
		}
		if asOf != nil {
			out.AsOf = asOf
		}
		states, err := statesOf(tx, clientID)
		if err != nil {
			return err
		}
		for _, f := range all {
			f.Status = StatusOpen
			if st, ok := states[f.Key]; ok {
				f.Status = st
			}
			short := f
			short.Facts, short.Chart = nil, nil
			if f.Status == StatusOpen {
				out.Findings = append(out.Findings, short)
				switch f.Importance {
				case Important:
					out.Counts.Important++
				case Attention:
					out.Counts.Attention++
				default:
					out.Counts.Info++
				}
				continue
			}
			out.ResolvedCount++
			if includeResolved {
				out.Resolved = append(out.Resolved, short)
			}
		}
		return nil
	}, readOnlySnapshot)
	return out, err
}

// Finding возвращает одну находку целиком; ErrNotFound, если такого ключа у клиента нет.
func (s *Service) Finding(ctx context.Context, clientID uuid.UUID, key string) (Finding, error) {
	var out Finding
	found := false
	err := s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		_, all, err := compute(ctx, tx, clientID, s.Config)
		if err != nil {
			return err
		}
		states, err := statesOf(tx, clientID)
		if err != nil {
			return err
		}
		for _, f := range all {
			if f.Key == key {
				f.Status = StatusOpen
				if st, ok := states[f.Key]; ok {
					f.Status = st
				}
				out, found = f, true
			}
		}
		return nil
	}, readOnlySnapshot)
	if err != nil {
		return Finding{}, err
	}
	if !found {
		return Finding{}, ErrNotFound
	}
	return out, nil
}

// Keys возвращает ключи всех находок клиента (открытых и решённых): по ним проверяется, что статус ставят существующей находке.
func (s *Service) Keys(ctx context.Context, clientID uuid.UUID) (map[string]bool, error) {
	keys := map[string]bool{}
	err := s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		_, all, err := compute(ctx, tx, clientID, s.Config)
		for _, f := range all {
			keys[f.Key] = true
		}
		return err
	}, readOnlySnapshot)
	return keys, err
}

// Summary — число открытых важных находок для карточки «Обзора».
func (s *Service) Summary(ctx context.Context, clientID uuid.UUID) (int, error) {
	l, err := s.Findings(ctx, clientID, false)
	return l.Counts.Important, err
}

func statesOf(tx *gorm.DB, clientID uuid.UUID) (map[string]string, error) {
	var rows []models.FindingState
	if err := tx.Where("client_id = ?", clientID).Find(&rows).Error; err != nil {
		return nil, err
	}
	out := make(map[string]string, len(rows))
	for _, r := range rows {
		out[r.Key] = r.Status
	}
	return out, nil
}

// ---- расчёт

func keyOf(rule, subject, period string) string { return rule + "|" + subject + "|" + period }

func day(t time.Time) time.Time { return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC) }

// lastCompletedMonth — первое число последнего завершённого месяца: месяц as_of, если as_of его последний день, иначе предыдущий.
func lastCompletedMonth(asOf time.Time) time.Time {
	first := time.Date(asOf.Year(), asOf.Month(), 1, 0, 0, 0, 0, time.UTC)
	if asOf.Equal(time.Date(asOf.Year(), asOf.Month()+1, 0, 0, 0, 0, 0, time.UTC)) {
		return first
	}
	return first.AddDate(0, -1, 0)
}

func monthLabel(t time.Time) string {
	return fmt.Sprintf("%s %d", format.MonthNominative(t.Month()), t.Year())
}

func windowText(first, last time.Time) string {
	if first.Equal(last) {
		return monthLabel(last)
	}
	return monthLabel(first) + " — " + monthLabel(last)
}

func pct(part, whole int64) string {
	if whole == 0 {
		return "—"
	}
	return format.Percent(int((part*10_000 + whole/2) / whole))
}

// pct1 — доля с одним знаком после запятой («9,8%»): для сравнения долей разных периодов целого процента мало (9,8% и 10% читаются как разные числа).
func pct1(part, whole int64) string {
	if whole == 0 {
		return "—"
	}
	tenths := (part*1000 + whole/2) / whole
	return fmt.Sprintf("%d,%d%%", tenths/10, tenths%10)
}

func compute(ctx context.Context, tx *gorm.DB, clientID uuid.UUID, cfg Config) (*reports.Date, []Finding, error) {
	var latest sql.NullTime // MAX по пустому набору это NULL
	if err := tx.WithContext(ctx).Raw(`SELECT MAX(date) FROM balance_snapshots WHERE client_id = ?`, clientID).Scan(&latest).Error; err != nil {
		return nil, nil, err
	}
	if !latest.Valid {
		return nil, []Finding{}, nil
	}
	asOf := day(latest.Time)
	asOfDate := reports.NewDate(asOf)
	var all []Finding
	for _, rule := range []func(context.Context, *gorm.DB, uuid.UUID, time.Time, Config) ([]Finding, error){
		cashAccumulates, overduePayables, uncategorized, supplierAdvances, oldReceivables, negativeBalance, duplicateEntries, reconGaps, salesRecon, salesSourceGap, registerVsSales,
	} {
		fs, err := rule(ctx, tx, clientID, asOf, cfg)
		if err != nil {
			return nil, nil, err
		}
		all = append(all, fs...)
	}
	for i := range all {
		all[i].AsOf = asOf.Format("2006-01-02")
		all[i].Question = Question(all[i].ID)
		if all[i].Facts == nil {
			all[i].Facts = []Fact{}
		}
	}
	sort.SliceStable(all, func(a, b int) bool {
		if ra, rb := importanceRank(all[a].Importance), importanceRank(all[b].Importance); ra != rb {
			return ra < rb
		}
		if all[a].amount != all[b].amount {
			return all[a].amount > all[b].amount
		}
		return all[a].Key < all[b].Key
	})
	return &asOfDate, all, nil
}

func fact(tx *gorm.DB, clientID uuid.UUID, key string) (models.DataFact, bool, error) {
	var rows []models.DataFact
	if err := tx.Where("client_id = ? AND key = ?", clientID, key).Limit(1).Find(&rows).Error; err != nil {
		return models.DataFact{}, false, err
	}
	if len(rows) == 0 {
		return models.DataFact{}, false, nil
	}
	return rows[0], true, nil
}

// sumByMonth возвращает суммы по месяцам окна (ключ ГГГГ-ММ) для запроса вида SELECT month, SUM ... GROUP BY month.
func windowMonths(asOf time.Time) (first, last time.Time) {
	last = lastCompletedMonth(asOf)
	return last.AddDate(0, -(WindowMonths - 1), 0), last
}

func cashAccumulates(ctx context.Context, tx *gorm.DB, id uuid.UUID, asOf time.Time, cfg Config) ([]Finding, error) {
	first, last := windowMonths(asOf)
	var cash int64
	if err := tx.WithContext(ctx).Raw(`SELECT CAST(COALESCE(SUM(amount_kopecks), 0) AS bigint) FROM cash_withdrawals WHERE client_id = ? AND kind = ? AND month >= ? AND month <= ?`,
		id, models.WithdrawalCashNotBooked, first, last).Scan(&cash).Error; err != nil {
		return nil, err
	}
	if cash <= 0 {
		return nil, nil
	}
	var income int64
	if err := tx.WithContext(ctx).Raw(`SELECT CAST(COALESCE(SUM(amount_kopecks), 0) AS bigint) FROM incomes WHERE client_id = ? AND date >= ? AND date <= ?`,
		id, first, time.Date(last.Year(), last.Month()+1, 0, 0, 0, 0, 0, time.UTC)).Scan(&income).Error; err != nil {
		return nil, err
	}
	if income > 0 && cash*100 < income*CashShareAttentionPct {
		return nil, nil
	}
	imp := Attention
	if income <= 0 || cash*100 >= income*CashShareImportantPct {
		imp = Important
	}
	// столбики: прирост кассы за последние шесть завершённых месяцев
	from := last.AddDate(0, -5, 0)
	var rows []struct {
		Month  time.Time
		Amount int64
	}
	if err := tx.WithContext(ctx).Raw(`SELECT month, CAST(SUM(amount_kopecks) AS bigint) AS amount FROM cash_withdrawals WHERE client_id = ? AND kind = ? AND month >= ? AND month <= ? GROUP BY month`,
		id, models.WithdrawalCashNotBooked, from, last).Scan(&rows).Error; err != nil {
		return nil, err
	}
	byMonth := map[string]int64{}
	for _, r := range rows {
		byMonth[r.Month.Format("2006-01")] = r.Amount
	}
	chart := &Chart{Title: "Прирост кассы по месяцам"}
	var speech []string
	for i := 0; i < 6; i++ {
		m := from.AddDate(0, i, 0)
		v := byMonth[m.Format("2006-01")]
		chart.Points = append(chart.Points, ChartPoint{Label: monthLabel(m), ValueKopecks: v})
		speech = append(speech, monthLabel(m)+": "+format.Rubles(v))
	}
	chart.Speech = chart.Title + ". " + strings.Join(speech, "; ") + "."
	share := pct(cash, income)
	return []Finding{{
		ID: RuleCashAccumulates, Key: keyOf(RuleCashAccumulates, "cash", last.Format("2006-01")), Importance: imp,
		Title:    "Касса копится",
		Headline: "Прирост кассы за 3 месяца: " + format.Rubles(cash) + ", " + share + " выручки",
		Facts: []Fact{
			{"Период", windowText(first, last)},
			{"Прирост кассы", format.Rubles(cash)},
			{"Выручка за период", format.Rubles(income)},
			{"Доля выручки", share},
		},
		Chart: chart, amount: cash,
	}}, nil
}

func overduePayables(ctx context.Context, tx *gorm.DB, id uuid.UUID, asOf time.Time, cfg Config) ([]Finding, error) {
	var r struct {
		Overdue int64
		Count   int
		Total   int64
	}
	if err := tx.WithContext(ctx).Raw(`
		SELECT CAST(COALESCE(SUM(CASE WHEN due_date < ? THEN amount_kopecks ELSE 0 END), 0) AS bigint) AS overdue,
		       CAST(COALESCE(SUM(CASE WHEN due_date < ? THEN 1 ELSE 0 END), 0) AS int) AS count,
		       CAST(COALESCE(SUM(amount_kopecks), 0) AS bigint) AS total
		FROM payables WHERE client_id = ? AND amount_kopecks > 0`, asOf, asOf, id).Scan(&r).Error; err != nil {
		return nil, err
	}
	if r.Overdue <= 0 {
		return nil, nil
	}
	// самый старый просроченный платёж берётся среди платежей не меньше минимума: возраст копеечного хвоста заголовок не определяет, а в
	// заголовке возраст всегда с суммой этого платежа
	var oldest []struct {
		Due    time.Time
		Amount int64
	}
	if err := tx.WithContext(ctx).Raw(`
		SELECT due_date AS due, amount_kopecks AS amount FROM payables
		WHERE client_id = ? AND amount_kopecks >= ? AND amount_kopecks > 0 AND due_date < ?
		ORDER BY due_date, amount_kopecks DESC LIMIT 1`, id, cfg.MinDebtKopecks, asOf).Scan(&oldest).Error; err != nil {
		return nil, err
	}
	imp := Attention
	if r.Overdue*100 >= r.Total*OverduePayablesImportantPct {
		imp = Important
	}
	headline := "Просрочено: " + format.Rubles(r.Overdue) + ", платежей " + fmt.Sprint(r.Count)
	facts := []Fact{
		{"Просрочено", format.Rubles(r.Overdue)},
		{"Платежей с просрочкой", fmt.Sprint(r.Count)},
		{"Доля всей кредиторки", pct(r.Overdue, r.Total)},
	}
	if len(oldest) == 1 {
		days := reports.DaysBetween(oldest[0].Due, asOf)
		if days > OverduePayablesImportantDays {
			imp = Important
		}
		age := fmt.Sprintf("%s, %s", format.Rubles(oldest[0].Amount), format.Days(days))
		headline += "; самый старый платёж " + age
		facts = append(facts, Fact{"Самый старый платёж (сумма, просрочка)", age})
	} else if cfg.MinDebtKopecks > 0 {
		facts = append(facts, Fact{"Платежей не меньше " + format.Rubles(cfg.MinDebtKopecks), "нет"})
	}
	return []Finding{{
		ID: RuleOverduePayables, Key: keyOf(RuleOverduePayables, "payables", asOf.Format("2006-01")), Importance: imp,
		Title: "Просроченная кредиторка", Headline: headline, Facts: facts, amount: r.Overdue,
	}}, nil
}

func uncategorized(ctx context.Context, tx *gorm.DB, id uuid.UUID, asOf time.Time, cfg Config) ([]Finding, error) {
	first, last := windowMonths(asOf)
	end := time.Date(last.Year(), last.Month()+1, 0, 0, 0, 0, 0, time.UTC)
	var r struct{ Review, Total int64 }
	if err := tx.WithContext(ctx).Raw(`
		SELECT CAST(COALESCE(SUM(CASE WHEN x.category = ? OR x.category = '' THEN x.amount_kopecks ELSE 0 END), 0) AS bigint) AS review,
		       CAST(COALESCE(SUM(x.amount_kopecks), 0) AS bigint) AS total
		FROM `+reports.EffectiveExpensesSQL+` x WHERE x.date >= ? AND x.date <= ?`,
		models.ExpenseNeedsReview, id, first, end).Scan(&r).Error; err != nil {
		return nil, err
	}
	if r.Review <= 0 || r.Total <= 0 || r.Review*100 < r.Total*UncategorizedAttentionPct {
		return nil, nil
	}
	imp := Attention
	if r.Review*100 >= r.Total*UncategorizedImportantPct {
		imp = Important
	}
	// те же расходы за всё время: это число видно на экране «Расходы» («Всё»), без него 33% за три месяца читаются как доля всех расходов
	var all struct{ Review, Total int64 }
	if err := tx.WithContext(ctx).Raw(`
		SELECT CAST(COALESCE(SUM(CASE WHEN x.category = ? OR x.category = '' THEN x.amount_kopecks ELSE 0 END), 0) AS bigint) AS review,
		       CAST(COALESCE(SUM(x.amount_kopecks), 0) AS bigint) AS total
		FROM `+reports.EffectiveExpensesSQL+` x`, models.ExpenseNeedsReview, id).Scan(&all).Error; err != nil {
		return nil, err
	}
	var rows []struct {
		Month  string
		Amount int64
	}
	from := last.AddDate(0, -5, 0)
	if err := tx.WithContext(ctx).Raw(`
		SELECT to_char(x.date, 'YYYY-MM') AS month, CAST(SUM(x.amount_kopecks) AS bigint) AS amount
		FROM `+reports.EffectiveExpensesSQL+` x WHERE (x.category = ? OR x.category = '') AND x.date >= ? AND x.date <= ? GROUP BY 1`,
		id, models.ExpenseNeedsReview, from, end).Scan(&rows).Error; err != nil {
		return nil, err
	}
	byMonth := map[string]int64{}
	for _, r := range rows {
		byMonth[r.Month] = r.Amount
	}
	chart := &Chart{Title: "Расходы без категории по месяцам"}
	var speech []string
	for i := 0; i < 6; i++ {
		m := from.AddDate(0, i, 0)
		v := byMonth[m.Format("2006-01")]
		chart.Points = append(chart.Points, ChartPoint{Label: monthLabel(m), ValueKopecks: v})
		speech = append(speech, monthLabel(m)+": "+format.Rubles(v))
	}
	chart.Speech = chart.Title + ". " + strings.Join(speech, "; ") + "."
	share := pct(r.Review, r.Total)
	period := windowText(first, last)
	return []Finding{{
		ID: RuleUncategorized, Key: keyOf(RuleUncategorized, "expenses", last.Format("2006-01")), Importance: imp,
		Title:    "Расходы без категории",
		Headline: share + " расходов за " + period + ": " + format.Rubles(r.Review),
		Facts: []Fact{
			{"Период", period + " (три последних завершённых месяца)"},
			{"Без категории за период", format.Rubles(r.Review)},
			{"Все расходы за период", format.Rubles(r.Total)},
			{"Доля расходов за период", share},
			{"Доля за всё время (экран «Расходы», «Всё»)", pct1(all.Review, all.Total) + ": " + format.Rubles(all.Review) + " из " + format.Rubles(all.Total)},
		},
		Chart: chart, amount: r.Review,
	}}, nil
}

func supplierAdvances(ctx context.Context, tx *gorm.DB, id uuid.UUID, asOf time.Time, cfg Config) ([]Finding, error) {
	f, ok, err := fact(tx.WithContext(ctx), id, models.FactSupplierAdvances)
	if err != nil || !ok || f.Count <= 0 || f.AmountKopecks <= 0 {
		return nil, err
	}
	return []Finding{{
		ID: RuleSupplierAdvances, Key: keyOf(RuleSupplierAdvances, "payables", asOf.Format("2006-01")), Importance: Attention,
		Title:    "Авансы поставщикам не закрыты",
		Headline: fmt.Sprintf("%d %s, %s", f.Count, pluralSuppliers(f.Count), format.Rubles(f.AmountKopecks)),
		Facts: []Fact{
			{"Поставщиков с неотработанным авансом", fmt.Sprint(f.Count)},
			{"Сумма авансов", format.Rubles(f.AmountKopecks)},
		},
		amount: f.AmountKopecks,
	}}, nil
}

func pluralSuppliers(n int) string {
	switch {
	case n%100 >= 11 && n%100 <= 14:
		return "поставщиков"
	case n%10 == 1:
		return "поставщик"
	case n%10 >= 2 && n%10 <= 4:
		return "поставщика"
	}
	return "поставщиков"
}

func oldReceivables(ctx context.Context, tx *gorm.DB, id uuid.UUID, asOf time.Time, cfg Config) ([]Finding, error) {
	limit := asOf.AddDate(0, 0, -OldReceivableDays)
	var total int64
	if err := tx.WithContext(ctx).Raw(`SELECT CAST(COALESCE(SUM(amount_kopecks), 0) AS bigint) FROM receivables WHERE client_id = ? AND amount_kopecks > 0`, id).Scan(&total).Error; err != nil {
		return nil, err
	}
	// старые счета покупателей по строкам: сумма покупателя и его самый старый счёт (сумма и срок вместе)
	var lines []struct {
		Name   string
		Amount int64
		Due    time.Time
	}
	if err := tx.WithContext(ctx).Raw(`
		SELECT counterparty_name AS name, amount_kopecks AS amount, due_date AS due
		FROM receivables WHERE client_id = ? AND amount_kopecks > 0 AND due_date < ?
		ORDER BY counterparty_name, due_date, amount_kopecks DESC`, id, limit).Scan(&lines).Error; err != nil {
		return nil, err
	}
	type debt struct {
		name   string
		sum    int64
		oldAmt int64
		oldDue time.Time
		hasOld bool
	}
	var order []string
	byName := map[string]*debt{}
	for _, l := range lines {
		name := l.Name
		d, ok := byName[name]
		if !ok {
			d = &debt{name: name}
			byName[name] = d
			order = append(order, name)
		}
		d.sum += l.Amount
		if !d.hasOld { // строки идут от самого старого срока
			d.oldAmt, d.oldDue, d.hasOld = l.Amount, l.Due, true
		}
	}
	var out []Finding
	var smallCount int
	var smallSum int64
	var smallOld *debt
	for _, name := range order {
		d := byName[name]
		if d.sum < cfg.MinDebtKopecks {
			smallCount++
			smallSum += d.sum
			if smallOld == nil || d.oldDue.Before(smallOld.oldDue) {
				smallOld = d
			}
			continue
		}
		imp := Attention
		if d.sum*100 >= total*OldReceivableImportantPct {
			imp = Important
		}
		days := reports.DaysBetween(d.oldDue, asOf)
		age := format.Rubles(d.oldAmt) + ", " + format.Days(days)
		out = append(out, Finding{
			ID: RuleOldReceivable, Key: keyOf(RuleOldReceivable, d.name, ""), Importance: imp,
			Title:    "Старый долг покупателя",
			Headline: d.name + ": " + format.Rubles(d.sum) + "; самый старый счёт " + age,
			Facts: []Fact{
				{"Покупатель", d.name},
				{"Долг старше " + format.Days(OldReceivableDays), format.Rubles(d.sum)},
				{"Самый старый счёт (сумма, просрочка)", age},
				{"Доля всей дебиторки", pct(d.sum, total)},
			},
			amount: d.sum,
		})
	}
	if smallCount > 0 {
		days := reports.DaysBetween(smallOld.oldDue, asOf)
		age := format.Rubles(smallOld.oldAmt) + ", " + format.Days(days)
		out = append(out, Finding{
			ID: RuleOldReceivable, Key: keyOf(RuleOldReceivable, "small", ""), Importance: Info,
			Title:    "Мелкие старые долги покупателей",
			Headline: fmt.Sprintf("Ещё %d %s на %s", smallCount, pluralSmallDebts(smallCount), format.Rubles(smallSum)),
			Facts: []Fact{
				{"Мелких долгов старше " + format.Days(OldReceivableDays), fmt.Sprint(smallCount)},
				{"Сумма мелких долгов", format.Rubles(smallSum)},
				{"Порог мелкого долга", "меньше " + format.Rubles(cfg.MinDebtKopecks) + " у покупателя"},
				{"Самый старый из них (сумма, просрочка)", age},
			},
			amount: smallSum,
		})
	}
	return out, nil
}

func pluralSmallDebts(n int) string {
	switch {
	case n%100 >= 11 && n%100 <= 14:
		return "мелких долгов"
	case n%10 == 1:
		return "мелкий долг"
	case n%10 >= 2 && n%10 <= 4:
		return "мелких долга"
	}
	return "мелких долгов"
}

func negativeBalance(ctx context.Context, tx *gorm.DB, id uuid.UUID, asOf time.Time, cfg Config) ([]Finding, error) {
	from := asOf.AddDate(0, -NegativeBalanceMonths, 0)
	var r struct {
		Min   int64
		Days  int
		Month string
		Date  time.Time
	}
	var rows []struct {
		Date    time.Time
		Balance int64
	}
	if err := tx.WithContext(ctx).Raw(`SELECT date, balance_kopecks AS balance FROM balance_snapshots WHERE client_id = ? AND date > ? AND balance_kopecks < 0 ORDER BY balance_kopecks, date`, id, from).Scan(&rows).Error; err != nil {
		return nil, err
	}
	if len(rows) == 0 {
		return nil, nil
	}
	r.Min, r.Date, r.Days, r.Month = rows[0].Balance, rows[0].Date, len(rows), rows[0].Date.Format("2006-01")
	// столбики: остаток на конец каждого из последних 12 месяцев
	var series []struct {
		Month   string
		Balance int64
	}
	if err := tx.WithContext(ctx).Raw(`
		SELECT DISTINCT ON (to_char(date, 'YYYY-MM')) to_char(date, 'YYYY-MM') AS month, balance_kopecks AS balance
		FROM balance_snapshots WHERE client_id = ? AND date > ? AND date <= ?
		ORDER BY to_char(date, 'YYYY-MM'), date DESC`, id, from, asOf).Scan(&series).Error; err != nil {
		return nil, err
	}
	chart := &Chart{Title: "Остаток на конец месяца"}
	var speech []string
	for _, p := range series {
		t, _ := time.Parse("2006-01", p.Month)
		chart.Points = append(chart.Points, ChartPoint{Label: monthLabel(t), ValueKopecks: p.Balance})
		speech = append(speech, monthLabel(t)+": "+format.Rubles(p.Balance))
	}
	chart.Speech = chart.Title + ". " + strings.Join(speech, "; ") + "."
	return []Finding{{
		ID: RuleNegativeBalance, Key: keyOf(RuleNegativeBalance, "balance", r.Month), Importance: Important,
		Title:    "Остаток уходил в минус",
		Headline: "Минимум " + format.Rubles(r.Min) + ", " + format.LongDate(r.Date),
		Facts: []Fact{
			{"Самый низкий остаток", format.Rubles(r.Min)},
			{"Дата", format.LongDate(r.Date)},
			{"Дней с отрицательным остатком", fmt.Sprint(r.Days)},
		},
		Chart: chart, amount: -r.Min,
	}}, nil
}

func duplicateEntries(ctx context.Context, tx *gorm.DB, id uuid.UUID, asOf time.Time, cfg Config) ([]Finding, error) {
	f, ok, err := fact(tx.WithContext(ctx), id, models.FactDuplicateEntries)
	if err != nil || !ok || f.Count <= 0 {
		return nil, err
	}
	return []Finding{{
		ID: RuleDuplicateEntries, Key: keyOf(RuleDuplicateEntries, "ledger", asOf.Format("2006-01")), Importance: Info,
		Title:    "Возможные дубли проводок",
		Headline: fmt.Sprintf("%d %s на %s", f.Count, pluralCopies(f.Count), format.Rubles(f.AmountKopecks)),
		Facts: []Fact{
			{"Лишних копий проводок", fmt.Sprint(f.Count)},
			{"Сумма копий", format.Rubles(f.AmountKopecks)},
		},
		amount: f.AmountKopecks,
	}}, nil
}

func pluralCopies(n int) string {
	switch {
	case n%100 >= 11 && n%100 <= 14:
		return "копий"
	case n%10 == 1:
		return "копия"
	case n%10 >= 2 && n%10 <= 4:
		return "копии"
	}
	return "копий"
}

// reconGaps — расхождения сверки загрузчика с отчётами 1С (оборотная ведомость, выписки банка, карточка и анализ счетов): сколько их и
// сколько из них разобрано вручную. Находка «к сведению»: пока расхождения есть, их видно, даже если все разобраны.
func reconGaps(ctx context.Context, tx *gorm.DB, id uuid.UUID, asOf time.Time, cfg Config) ([]Finding, error) {
	var compared, gaps int64
	for _, k := range reconKeys {
		f, ok, err := fact(tx.WithContext(ctx), id, k)
		if err != nil {
			return nil, err
		}
		if ok {
			compared += int64(f.Count)
			gaps += f.AmountKopecks
		}
	}
	if gaps <= 0 {
		return nil, nil
	}
	manual, hasManual, err := fact(tx.WithContext(ctx), id, models.FactReconManual)
	if err != nil {
		return nil, err
	}
	headline := fmt.Sprintf("Расхождений со сверкой: %d из %d сверенных значений", gaps, compared)
	facts := []Fact{
		{"Сверено значений", fmt.Sprint(compared)},
		{"Расхождений", fmt.Sprint(gaps)},
	}
	if hasManual {
		headline += fmt.Sprintf(", разобрано вручную %d", manual.Count)
		facts = append(facts, Fact{"Разобрано вручную", fmt.Sprintf("%d из %d", manual.Count, gaps)})
	}
	return []Finding{{
		ID: RuleReconGaps, Key: keyOf(RuleReconGaps, "recon", asOf.Format("2006-01")), Importance: Info,
		Title: "Расхождения сверки", Headline: headline, Facts: facts, amount: gaps,
	}}, nil
}

// reconKeys — сведения о сверках с отчётами 1С; у каждого Count это сколько значений сверено, AmountKopecks сколько расхождений.
var reconKeys = []string{models.FactReconOSV, models.FactReconBank, models.FactReconReports}
