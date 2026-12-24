package control

import (
	"context"
	"fmt"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/salesrecon"
)

// SalesLagDays — магазин, у которого продажи кончаются раньше последнего дня выручки в учёте больше чем на это число дней, получает находку
// «База отстаёт». SalesReconMonths — сколько последних сравниваемых месяцев с расхождением показывается находками (старые остаются в «Качестве данных»).
const (
	SalesLagDays     = 14
	SalesReconMonths = 6
)

// salesStore — магазин источника с названием, которое задал владелец.
type salesStore struct {
	salesrecon.Store
	Name string
}

// salesData — всё, что нужно сверкам С3 и С4 по клиенту: ряды магазинов (после исключения подтверждённых отгрузок юрлицам), месячная выручка учёта,
// последний закрытый месяц и последний день выручки в учёте; excluded — подтверждённые исключения по месяцам (число и сумма).
type salesData struct {
	Stores        []salesStore
	Books         map[string]int64
	BooksLast     time.Time
	ClosedThrough string
	Excluded      map[string]excludedSum
}

type excludedSum struct {
	Count  int
	Amount int64
}

// loadSalesData читает данные сверок; для клиента без магазинов источника возвращает ok=false: сверок нет, находок и проверок тоже.
func loadSalesData(ctx context.Context, tx *gorm.DB, clientID uuid.UUID) (salesData, bool, error) {
	var out salesData
	var stores []models.Store
	if err := tx.WithContext(ctx).Where("client_id = ? AND origin = ?", clientID, models.OriginSource).Order("code").Find(&stores).Error; err != nil {
		return out, false, err
	}
	if len(stores) == 0 {
		return out, false, nil
	}
	index := map[uuid.UUID]int{}
	for i, s := range stores {
		index[s.ID] = i
		out.Stores = append(out.Stores, salesStore{Store: salesrecon.Store{Code: s.Code, OpenedOn: day(s.OpenedOn), Days: map[time.Time]int64{}}, Name: s.Name})
		if s.ClosedOn != nil {
			c := day(*s.ClosedOn)
			out.Stores[i].ClosedOn = &c
		}
	}
	var days []struct {
		StoreID uuid.UUID
		Day     time.Time
		Revenue int64
	}
	if err := tx.WithContext(ctx).Raw(`SELECT store_id, day, revenue_kopecks AS revenue FROM sales_daily WHERE client_id = ?`, clientID).Scan(&days).Error; err != nil {
		return out, false, err
	}
	for _, r := range days {
		if i, ok := index[r.StoreID]; ok {
			out.Stores[i].Days[day(r.Day)] = r.Revenue
		}
	}
	var excl []struct {
		StoreID uuid.UUID
		Day     time.Time
		Amount  int64
	}
	if err := tx.WithContext(ctx).Raw(`SELECT store_id, day, amount_kopecks AS amount FROM sales_exclusions WHERE client_id = ? AND state = ?`, clientID, models.ExclusionMatched).Scan(&excl).Error; err != nil {
		return out, false, err
	}
	out.Excluded = map[string]excludedSum{}
	for _, e := range excl {
		i, ok := index[e.StoreID]
		if !ok {
			continue
		}
		d := day(e.Day)
		if _, has := out.Stores[i].Days[d]; !has {
			continue
		}
		out.Stores[i].Days[d] -= e.Amount
		m := d.Format("2006-01")
		x := out.Excluded[m]
		x.Count++
		x.Amount += e.Amount
		out.Excluded[m] = x
	}
	var books []struct {
		Month  string
		Amount int64
	}
	if err := tx.WithContext(ctx).Raw(`SELECT to_char(date, 'YYYY-MM') AS month, CAST(SUM(amount_kopecks) AS bigint) AS amount FROM incomes WHERE client_id = ? GROUP BY 1`, clientID).Scan(&books).Error; err != nil {
		return out, false, err
	}
	out.Books = map[string]int64{}
	for _, b := range books {
		out.Books[b.Month] = b.Amount
	}
	var last []struct{ Last *time.Time }
	if err := tx.WithContext(ctx).Raw(`SELECT MAX(date) AS last FROM incomes WHERE client_id = ?`, clientID).Scan(&last).Error; err != nil {
		return out, false, err
	}
	if len(last) == 1 && last[0].Last != nil {
		out.BooksLast = day(*last[0].Last)
	}
	var closed []string
	if err := tx.WithContext(ctx).Raw(`SELECT closed_through FROM load_runs WHERE client_id = ? AND closed_through <> '' ORDER BY created_at DESC LIMIT 1`, clientID).Scan(&closed).Error; err != nil {
		return out, false, err
	}
	if len(closed) == 1 {
		out.ClosedThrough = closed[0]
	}
	return out, true, nil
}

func (d salesData) stores() []salesrecon.Store {
	out := make([]salesrecon.Store, len(d.Stores))
	for i, s := range d.Stores {
		out[i] = s.Store
	}
	return out
}

func (d salesData) compare() []salesrecon.Month {
	return salesrecon.Compare(salesrecon.Input{Stores: d.stores(), Books: d.Books, ClosedThrough: d.ClosedThrough})
}

// upperFirst — строка с заглавной первой буквой: подпись месяца в начале заголовка.
func upperFirst(s string) string {
	r, n := utf8.DecodeRuneInString(s)
	if n == 0 {
		return s
	}
	return string(unicode.ToUpper(r)) + s[n:]
}

func monthOf(m string) time.Time {
	t, _ := time.Parse("2006-01", m)
	return t
}

// salesRecon — находки «Выручка в бухгалтерии не сходится с продажами магазинов» по закрытым месяцам (С3); сверка идёт по всем доходам учёта клиента:
// выручка розницы в учёте отдельно не выделяется, это сказано в фактах находки.
func salesRecon(ctx context.Context, tx *gorm.DB, id uuid.UUID, _ time.Time, _ Config) ([]Finding, error) {
	data, ok, err := loadSalesData(ctx, tx, id)
	if err != nil || !ok {
		return nil, err
	}
	var diffs []salesrecon.Month
	for _, m := range data.compare() {
		if m.Compared && m.Severity != salesrecon.SeverityNone {
			diffs = append(diffs, m)
		}
	}
	if len(diffs) > SalesReconMonths {
		diffs = diffs[len(diffs)-SalesReconMonths:]
	}
	var out []Finding
	for _, m := range diffs {
		imp := Attention
		if m.Severity == salesrecon.SeverityImportant {
			imp = Important
		}
		label := monthLabel(monthOf(m.Month))
		direction := "больше"
		if m.DiffKopecks < 0 {
			direction = "меньше"
		}
		abs := m.DiffKopecks
		if abs < 0 {
			abs = -abs
		}
		cause := "по данным причину определить нельзя"
		if m.Cause == salesrecon.CauseDayShift {
			cause = "разница равна продажам одного дня на границе месяцев: возможно, документ учёта проведён соседним месяцем"
		}
		facts := []Fact{
			{"Месяц", label},
			{"Продажи по базам магазинов", format.Rubles(m.SalesKopecks)},
			{"Выручка в учёте", format.Rubles(m.BooksKopecks)},
			{"Разница", direction + " на " + format.Rubles(abs)},
			{"Доля разницы", format.Percent(m.PercentBps)},
			{"Возможная причина", cause},
			{"Состав выручки в учёте", "все доходы клиента: розница отдельно не выделена"},
		}
		if x, has := data.Excluded[m.Month]; has {
			facts = append(facts, Fact{"Исключено отгрузок юрлицам", fmt.Sprintf("%d на %s", x.Count, format.Rubles(x.Amount))})
		}
		out = append(out, Finding{
			ID: RuleSalesRecon, Key: keyOf(RuleSalesRecon, "network", m.Month), Importance: imp, Title: "Выручка в учёте и продажи магазинов",
			Headline: fmt.Sprintf("%s: продажи по базам %s выручки в учёте на %s (%s)", upperFirst(label), direction, format.Rubles(abs), format.Percent(m.PercentBps)),
			Facts:    facts, amount: abs,
		})
	}
	return out, nil
}

// salesSourceGap — находки «База магазина отстаёт от учёта» (С4): последний день продаж раньше последнего дня выручки в учёте больше чем на SalesLagDays.
// Закрытый магазин не проверяется.
func salesSourceGap(ctx context.Context, tx *gorm.DB, id uuid.UUID, _ time.Time, _ Config) ([]Finding, error) {
	data, ok, err := loadSalesData(ctx, tx, id)
	if err != nil || !ok || data.BooksLast.IsZero() {
		return nil, err
	}
	var out []Finding
	for _, s := range data.Stores {
		last := salesrecon.LastDay(s.Store)
		if last.IsZero() || s.ClosedOn != nil {
			continue
		}
		lag := salesrecon.Lag(last, data.BooksLast)
		if lag < SalesLagDays {
			continue
		}
		out = append(out, Finding{
			ID: RuleSalesSourceGap, Key: keyOf(RuleSalesSourceGap, s.Code, last.Format("2006-01-02")), Importance: Attention, Title: "База магазина отстаёт от учёта",
			Headline: fmt.Sprintf("«%s»: продажи по %s, выручка в учёте по %s", s.Name, format.LongDate(last), format.LongDate(data.BooksLast)),
			Facts: []Fact{
				{"Магазин", s.Name},
				{"Последний день продаж", format.LongDate(last)},
				{"Последний день выручки в учёте", format.LongDate(data.BooksLast)},
				{"Отставание", format.Days(lag)},
			},
			amount: int64(lag),
		})
	}
	return out, nil
}

// salesChecks — проверки «Качества данных» по источникам продаж: по одной на магазин (покрытие и отставание) и одна на сверку с учётом.
func salesChecks(ctx context.Context, tx *gorm.DB, id uuid.UUID) ([]Check, error) {
	data, ok, err := loadSalesData(ctx, tx, id)
	if err != nil || !ok {
		return nil, err
	}
	var out []Check
	for _, s := range data.Stores {
		first, last := time.Time{}, salesrecon.LastDay(s.Store)
		for d := range s.Days {
			if first.IsZero() || d.Before(first) {
				first = d
			}
		}
		c := Check{ID: "sales_source_" + strings.ToLower(s.Code), Label: "Продажи магазина «" + s.Name + "»"}
		if last.IsZero() {
			c.Result, c.Detail = "not_run", "Продаж из баз магазина нет"
			out = append(out, c)
			continue
		}
		gaps := salesrecon.GapSeries(s.Store)
		lag := 0
		if !data.BooksLast.IsZero() && s.ClosedOn == nil {
			lag = salesrecon.Lag(last, data.BooksLast)
		}
		c.Result = "ok"
		if gaps > 0 || lag >= SalesLagDays {
			c.Result = "issues"
		}
		c.Detail = fmt.Sprintf("Продажи с %s по %s", format.LongDate(first), format.LongDate(last))
		if !data.BooksLast.IsZero() {
			c.Detail += ", выручка в учёте по " + format.LongDate(data.BooksLast)
		}
		c.Detail += fmt.Sprintf("; серий пропусков (%s подряд и больше): %d", format.Days(salesrecon.MinGapDays), gaps)
		out = append(out, c)
	}
	recon := Check{ID: "sales_recon", Label: "Продажи магазинов и выручка в учёте"}
	months := data.compare()
	compared, diffs := 0, 0
	for _, m := range months {
		if m.Compared {
			compared++
			if m.Severity != salesrecon.SeverityNone {
				diffs++
			}
		}
	}
	switch {
	case data.ClosedThrough == "":
		recon.Result, recon.Detail = "not_run", "Сверка не проводилась: не задан последний закрытый месяц"
	case compared == 0:
		recon.Result, recon.Detail = "not_run", "Сверка не проводилась: нет месяцев, у которых есть закрытые данные учёта и полные продажи"
	default:
		recon.Result = "ok"
		if diffs > 0 {
			recon.Result = "issues"
		}
		recon.Detail = fmt.Sprintf("Сверено месяцев: %d, расхождений: %d", compared, diffs)
	}
	out = append(out, recon)
	return out, nil
}
