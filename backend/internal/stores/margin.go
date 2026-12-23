package stores

import (
	"context"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/margin"
)

// Виды находок по строкам продаж (docs/design/profit-margin.md, раздел 3).
const (
	FindingCostAbovePrice    = "cost_above_price"    // себестоимость выше цены: строки в марже, сумма это превышение
	FindingCostProbableError = "cost_probable_error" // себестоимость более чем в K раз выше цены: строки не в марже, сумма это их себестоимость
)

// MarginFinding — находка по строкам продаж: вид, число строк и сумма. Названий позиций нет.
type MarginFinding struct {
	Kind          string `json:"kind"`
	Lines         int    `json:"lines"`
	AmountKopecks int64  `json:"amount_kopecks"`
}

// MarginView — валовая прибыль магазина (или набора магазинов, или месяца). Все проценты считает сервер, в базисных пунктах; nil, когда базы для
// процента нет. Выручка без себестоимости и выручка вероятных ошибок в маржу не входят и показываются отдельно.
type MarginView struct {
	RevenueCostedKopecks  int64           `json:"revenue_costed_kopecks"`
	CostKopecks           int64           `json:"cost_kopecks"`
	GrossProfitKopecks    int64           `json:"gross_profit_kopecks"`
	MarginBps             *int            `json:"margin_bps"`
	MarkupBps             *int            `json:"markup_bps"`
	NoCostRevenueKopecks  int64           `json:"no_cost_revenue_kopecks"`
	SuspectRevenueKopecks int64           `json:"suspect_revenue_kopecks"`
	Findings              []MarginFinding `json:"findings"`
	// From и To — покрытие: первый и последний день со свёрткой продаж в окне (у месяца не задаются).
	From *Date `json:"from"`
	To   *Date `json:"to"`
}

// MarginMonth — валовая прибыль магазина за месяц.
type MarginMonth struct {
	Month string `json:"month"`
	MarginView
}

func marginViewOf(d margin.Day, from, to *time.Time) MarginView {
	v := MarginView{
		RevenueCostedKopecks: d.RevenueCostedKopecks, CostKopecks: d.CostKopecks, GrossProfitKopecks: d.GrossProfitKopecks(),
		MarginBps: d.MarginBps(), MarkupBps: d.MarkupBps(),
		NoCostRevenueKopecks: d.RevenueNoCostKopecks, SuspectRevenueKopecks: d.RevenueSuspectKopecks,
		Findings: []MarginFinding{},
	}
	if d.LossLines > 0 {
		v.Findings = append(v.Findings, MarginFinding{Kind: FindingCostAbovePrice, Lines: d.LossLines, AmountKopecks: d.LossKopecks})
	}
	if d.SuspectLines > 0 {
		v.Findings = append(v.Findings, MarginFinding{Kind: FindingCostProbableError, Lines: d.SuspectLines, AmountKopecks: d.CostSuspectKopecks})
	}
	if from != nil {
		v.From = datePtrOf(*from)
	}
	if to != nil {
		v.To = datePtrOf(*to)
	}
	return v
}

// marginAgg — строка запроса: сумма свёрток и покрытие.
type marginAgg struct {
	StoreID               uuid.UUID
	Month                 string
	First, Last           time.Time
	Lines                 int
	RevenueCostedKopecks  int64
	CostKopecks           int64
	RevenueNoCostKopecks  int64
	RevenueSuspectKopecks int64
	CostSuspectKopecks    int64
	LossLines             int
	LossKopecks           int64
	SuspectLines          int
	NoCostLines           int
}

func (a marginAgg) day() margin.Day {
	return margin.Day{Lines: a.Lines, RevenueCostedKopecks: a.RevenueCostedKopecks, CostKopecks: a.CostKopecks, RevenueNoCostKopecks: a.RevenueNoCostKopecks,
		RevenueSuspectKopecks: a.RevenueSuspectKopecks, CostSuspectKopecks: a.CostSuspectKopecks, LossLines: a.LossLines, LossKopecks: a.LossKopecks,
		SuspectLines: a.SuspectLines, NoCostLines: a.NoCostLines}
}

const marginSums = `CAST(SUM(lines) AS bigint) AS lines, CAST(SUM(revenue_costed_kopecks) AS bigint) AS revenue_costed_kopecks, CAST(SUM(cost_kopecks) AS bigint) AS cost_kopecks,
	CAST(SUM(revenue_no_cost_kopecks) AS bigint) AS revenue_no_cost_kopecks, CAST(SUM(revenue_suspect_kopecks) AS bigint) AS revenue_suspect_kopecks,
	CAST(SUM(cost_suspect_kopecks) AS bigint) AS cost_suspect_kopecks, CAST(SUM(loss_lines) AS bigint) AS loss_lines, CAST(SUM(loss_kopecks) AS bigint) AS loss_kopecks,
	CAST(SUM(suspect_lines) AS bigint) AS suspect_lines, CAST(SUM(no_cost_lines) AS bigint) AS no_cost_lines`

// marginByStore — свёртка продаж по магазинам за окно [from, to]. Магазин без свёртки в окне в результате отсутствует.
func (s *Service) marginByStore(ctx context.Context, clientID uuid.UUID, from, to time.Time) (map[uuid.UUID]marginAgg, error) {
	var rows []marginAgg
	if err := s.DB.WithContext(ctx).Raw(`SELECT store_id AS store_id, MIN(date) AS first, MAX(date) AS last, `+marginSums+`
		FROM store_margin_days WHERE client_id = ? AND date >= ? AND date <= ? GROUP BY store_id`, clientID, from, to).Scan(&rows).Error; err != nil {
		return nil, err
	}
	out := make(map[uuid.UUID]marginAgg, len(rows))
	for _, r := range rows {
		out[r.StoreID] = r
	}
	return out, nil
}

// marginMonths — свёртка продаж одного магазина по месяцам окна [from, to], по возрастанию месяца.
func (s *Service) marginMonths(ctx context.Context, clientID, storeID uuid.UUID, from, to time.Time) ([]MarginMonth, error) {
	var rows []marginAgg
	if err := s.DB.WithContext(ctx).Raw(`SELECT to_char(date, 'YYYY-MM') AS month, `+marginSums+`
		FROM store_margin_days WHERE client_id = ? AND store_id = ? AND date >= ? AND date <= ? GROUP BY 1 ORDER BY 1`, clientID, storeID, from, to).Scan(&rows).Error; err != nil {
		return nil, err
	}
	out := make([]MarginMonth, 0, len(rows))
	for _, r := range rows {
		out = append(out, MarginMonth{Month: r.Month, MarginView: marginViewOf(r.day(), nil, nil)})
	}
	return out, nil
}

// attachMargin дописывает строкам магазинов и итогу отчёта валовую прибыль за окно. Магазины в строках уже отобраны фильтром набора, поэтому сумма
// строк это итог выбранного набора.
func (s *Service) attachMargin(ctx context.Context, clientID uuid.UUID, from, to time.Time, out *OverviewReport) error {
	agg, err := s.marginByStore(ctx, clientID, from, to)
	if err != nil || len(agg) == 0 {
		return err
	}
	var total margin.Day
	var first, last *time.Time
	for i := range out.Stores {
		a, ok := agg[out.Stores[i].ID]
		if !ok {
			continue
		}
		f, l := a.First, a.Last
		v := marginViewOf(a.day(), &f, &l)
		out.Stores[i].Margin = &v
		total = total.Add(a.day())
		if first == nil || f.Before(*first) {
			first = &f
		}
		if last == nil || l.After(*last) {
			last = &l
		}
	}
	if first == nil {
		return nil
	}
	v := marginViewOf(total, first, last)
	out.Margin = &v
	return nil
}
