package reports

import (
	"context"
	"sort"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/forecast"
	"assistant-backend/internal/models"
)

// GoodsMonths is how many completed months of payments to goods suppliers stand behind the expected purchases (three, like the regular
// payments). The back-test below compares three and six months; the constant changes only after that comparison.
const GoodsMonths = 3

// BacktestHorizon is the horizon of the back-test: the forecast of 30 days made at the end of a past month against the real balance.
const BacktestHorizon = 30

// ReliabilityMonths is how many past months the verdict «ненадёжен» looks at.
const ReliabilityMonths = 6

// ForecastOptions chooses the variant of the forecast that the back-test compares. The zero value is the forecast of the screen.
type ForecastOptions struct {
	// GoodsMonths is the window of the purchases (3 or 6); zero means GoodsMonths.
	GoodsMonths int
	// NoGoods drops the purchases (the forecast as it was before they were counted).
	NoGoods bool
	// GoodsOnly counts only the regular categories and the goods purchases as the payments of the horizon (the forecast before the whole
	// account payments became the basis); the default takes the average of all the account payments.
	GoodsOnly bool
	// Receipts28Days takes the receipts from the last 28 days (the way the forecast was before) instead of the three completed months.
	Receipts28Days bool
}

type datedAmount struct {
	Date   time.Time
	Amount int64
}

// history is the data of one client that a forecast needs, read once and cut by the date of the forecast: the back-test makes dozens of
// forecasts for past dates, the data are the same rows the screen reads, so a past forecast sees what the client's data said that day.
// Known debts and tax dates are not rebuilt for a past day: the tables hold only the current state, so the past forecast has none.
type history struct {
	dataFrom time.Time
	hasFrom  bool
	latest   time.Time
	snaps    map[time.Time]models.BalanceSnapshot
	regular  []forecast.RegularPayment
	goods    []datedAmount
}

// loadHistory reads the snapshots and the payments of regular categories and of the goods category from `since` on.
func (s *Service) loadHistory(ctx context.Context, id uuid.UUID, since time.Time) (*history, error) {
	h := &history{snaps: map[time.Time]models.BalanceSnapshot{}}
	var err error
	if h.dataFrom, h.hasFrom, err = s.DataFrom(ctx, id); err != nil {
		return nil, err
	}
	var rows []models.BalanceSnapshot
	if err := s.DB.WithContext(ctx).Where("client_id = ? AND date >= ?", id, since).Order("date").Find(&rows).Error; err != nil {
		return nil, err
	}
	for _, r := range rows {
		d := day(r.Date)
		h.snaps[d] = r
		if d.After(h.latest) {
			h.latest = d
		}
	}
	if err := s.DB.WithContext(ctx).Raw(`
		SELECT category, counterparty AS supplier, payroll_part, date, amount_kopecks AS amount
		FROM `+EffectiveExpensesSQL+` AS e
		WHERE date >= ? AND category IN ?
	`, id, since, forecast.RegularCategories).Scan(&h.regular).Error; err != nil {
		return nil, err
	}
	err = s.DB.WithContext(ctx).Raw(`SELECT date, amount_kopecks AS amount FROM `+EffectiveExpensesSQL+` AS e WHERE date >= ? AND category = ?`,
		id, since, GoodsCategory).Scan(&h.goods).Error
	return h, err
}

func (h *history) sumGoods(first, last time.Time) int64 {
	var total int64
	for _, g := range h.goods {
		if d := day(g.Date); !d.Before(first) && !d.After(last) {
			total += g.Amount
		}
	}
	return total
}

// receipts is the total of the account receipts over first..last when every day of the window has the figure.
func (h *history) receipts(first, last time.Time) (total int64, days int, ok bool) {
	return receiptsOver(h.snaps, first, last)
}

// ScaleReceipts turns the receipts of days days into the figure per forecast.ReceiptDays days (the total is cut toward zero, like the daily figure).
func ScaleReceipts(total int64, days int) *int64 {
	v := total * forecast.ReceiptDays / int64(days)
	return &v
}

// receiptsOver is the shared sum of the account receipts over first..last: every day of the window must be present with the figure.
func receiptsOver(snaps map[time.Time]models.BalanceSnapshot, first, last time.Time) (total int64, days int, ok bool) {
	return flowOver(snaps, first, last, func(r models.BalanceSnapshot) *int64 { return r.AccountReceiptsKopecks })
}

// paymentsOver is the same for the account payments (moves between the own accounts are not in the figure).
func paymentsOver(snaps map[time.Time]models.BalanceSnapshot, first, last time.Time) (total int64, days int, ok bool) {
	return flowOver(snaps, first, last, func(r models.BalanceSnapshot) *int64 { return r.AccountPaymentsKopecks })
}

func flowOver(snaps map[time.Time]models.BalanceSnapshot, first, last time.Time, pick func(models.BalanceSnapshot) *int64) (total int64, days int, ok bool) {
	for d := first; !d.After(last); d = d.AddDate(0, 0, 1) {
		row, found := snaps[d]
		if !found || pick(row) == nil {
			return 0, 0, false
		}
		total += *pick(row)
		days++
	}
	return total, days, true
}

// input builds the input of the forecast made at the end of day d (without the known debts and tax dates); false when there is no balance.
func (h *history) input(d time.Time, horizon int, o ForecastOptions) (forecast.Input, bool) {
	row, found := h.snaps[d]
	if !found {
		return forecast.Input{}, false
	}
	in := forecast.Input{AsOf: d, Balance: row.BalanceKopecks, Horizon: horizon}
	from, last := forecast.RegularWindow(d)
	in.RegularHistory = h.hasFrom && !h.dataFrom.After(from)
	if !o.Receipts28Days {
		if total, n, ok := h.receipts(from, last); ok && n > 0 {
			in.Receipts, in.ReceiptsThreeMonths = ScaleReceipts(total, n), true
		}
	}
	if in.Receipts == nil {
		if total, _, ok := h.receipts(d.AddDate(0, 0, -(forecast.ReceiptDays-1)), d); ok {
			in.Receipts = &total
		}
	}
	if !o.GoodsOnly {
		if total, n, ok := paymentsOver(h.snaps, from, last); ok && n > 0 {
			in.PaymentsPaid, in.PaymentsDays = &total, n
		}
	}
	if in.RegularHistory {
		for _, p := range h.regular {
			if pd := day(p.Date); !pd.Before(from) && !pd.After(last) {
				in.RegularPayments = append(in.RegularPayments, p)
			}
		}
		if !o.NoGoods {
			months := o.GoodsMonths
			if months == 0 {
				months = GoodsMonths
			}
			goodsFrom := from.AddDate(0, -(months - forecast.RegularMonths), 0)
			if !h.dataFrom.After(goodsFrom) {
				paid := h.sumGoods(goodsFrom, last)
				in.GoodsPaid, in.GoodsDays = &paid, int(last.Sub(goodsFrom)/(24*time.Hour))+1
			}
		}
	}
	return in, true
}

// BacktestRow is one past month end: how far each estimate was from what happened in the next 30 days. A deviation is in basis points,
// forecast minus fact over the base; nil when the month can not be checked (no data, zero base). Dates and amounts are not part of it.
type BacktestRow struct {
	Month string // «2026-06»
	// ReceiptsBps compares the receipts estimate (average of 28 days, or of three months) with the real receipts of the next 30 days.
	Receipts28Bps *int64
	Receipts3mBps *int64
	// GoodsBps compares the purchases estimate of the window of 3 or 6 months with the real payments to goods suppliers.
	Goods3mBps *int64
	Goods6mBps *int64
	// BalanceBps compares the balance of the expected scenario on day 30 with the real balance, over max(real balance, monthly payments).
	BalanceBps        *int64 // the forecast of the screen (purchases of GoodsMonths)
	Balance3mBps      *int64
	Balance6mBps      *int64
	BalanceNoGoodsBps *int64
}

func deviationBps(forecastValue, fact, base int64) *int64 {
	if base <= 0 {
		return nil
	}
	v := (forecastValue - fact) * 10_000 / base
	return &v
}

// monthEnds lists the last days of the months whose 30 days are fully inside the data, newest first, up to `limit`.
func monthEnds(latest time.Time, horizon, limit int) []time.Time {
	var out []time.Time
	for m := time.Date(latest.Year(), latest.Month(), 1, 0, 0, 0, 0, time.UTC); len(out) < limit && m.Year() > 2000; m = m.AddDate(0, -1, 0) {
		end := m.AddDate(0, 1, -1)
		if !end.AddDate(0, 0, horizon).After(latest) {
			out = append(out, end)
		}
	}
	return out
}

// Backtest makes the forecast at the end of each of the last `months` completed months and compares it with the real next 30 days. The
// forecast of a past day is built from the data of that day without known debts and tax dates (they are not kept by date), so the
// result says how good the forecast is on the history alone.
func (s *Service) Backtest(ctx context.Context, id uuid.UUID, months int) ([]BacktestRow, error) {
	latest, ok, err := s.AsOf(ctx, id)
	if err != nil || !ok {
		return nil, err
	}
	h, err := s.loadHistory(ctx, id, latest.AddDate(-1, -(months+7), 0))
	if err != nil {
		return nil, err
	}
	return h.backtest(latest, months, true), nil
}

// backtest lists the rows; with full false only the balance of the screen's forecast is checked (what the verdict needs).
func (h *history) backtest(latest time.Time, months int, full bool) []BacktestRow {
	var rows []BacktestRow
	for _, d := range monthEnds(latest, BacktestHorizon, months) {
		if _, ok := h.snaps[d]; ok {
			rows = append(rows, h.backtestRow(d, full))
		}
	}
	sort.Slice(rows, func(i, j int) bool { return rows[i].Month < rows[j].Month })
	return rows
}

func (h *history) backtestRow(d time.Time, full bool) BacktestRow {
	row := BacktestRow{Month: d.Format("2006-01")}
	next := d.AddDate(0, 0, 1)
	end := d.AddDate(0, 0, BacktestHorizon)
	actual, found := h.snaps[end]
	factReceipts, _, receiptsOK := h.receipts(next, end)
	factGoods := h.sumGoods(next, end)
	// base of the balance deviation: the larger of the real balance and a month of payments (so a near-zero balance does not blow up the percent)
	base := actual.BalanceKopecks
	if p, ok := h.payments28(d); ok && p*30/forecast.ReceiptDays > base {
		base = p * 30 / forecast.ReceiptDays
	}
	run := func(o ForecastOptions) (forecast.Result, forecast.Input, bool) {
		in, ok := h.input(d, BacktestHorizon, o)
		if !ok {
			return forecast.Result{}, in, false
		}
		res, err := forecast.Run(in)
		return res, in, err == nil && len(res.Scenarios) == 3
	}
	balance := func(o ForecastOptions) *int64 {
		res, in, ok := run(o)
		if !ok || !found || in.Receipts == nil || !in.RegularHistory {
			return nil
		}
		return deviationBps(res.Scenarios[1].Series[BacktestHorizon].Balance, actual.BalanceKopecks, base)
	}
	receipts := func(o ForecastOptions) *int64 {
		in, ok := h.input(d, BacktestHorizon, o)
		if !ok || in.Receipts == nil || !receiptsOK {
			return nil
		}
		return deviationBps(*in.Receipts*BacktestHorizon/forecast.ReceiptDays, factReceipts, factReceipts)
	}
	goods := func(months int) *int64 {
		in, ok := h.input(d, BacktestHorizon, ForecastOptions{GoodsMonths: months, GoodsOnly: true})
		if !ok {
			return nil
		}
		p := forecastPurchases(in)
		if p == nil {
			return nil
		}
		return deviationBps(p.Expected, factGoods, factGoods)
	}
	row.BalanceBps = balance(ForecastOptions{})
	if !full {
		return row
	}
	row.Receipts28Bps = receipts(ForecastOptions{Receipts28Days: true})
	row.Receipts3mBps = receipts(ForecastOptions{})
	row.Goods3mBps, row.Goods6mBps = goods(3), goods(6)
	row.Balance3mBps = balance(ForecastOptions{GoodsMonths: 3, GoodsOnly: true})
	row.Balance6mBps = balance(ForecastOptions{GoodsMonths: 6, GoodsOnly: true})
	row.BalanceNoGoodsBps = balance(ForecastOptions{NoGoods: true, GoodsOnly: true})
	return row
}

// payments28 is the total of the account payments of the 28 days up to d.
func (h *history) payments28(d time.Time) (int64, bool) {
	var total int64
	for i := 0; i < forecast.ReceiptDays; i++ {
		row, ok := h.snaps[d.AddDate(0, 0, -i)]
		if !ok || row.AccountPaymentsKopecks == nil {
			return 0, false
		}
		total += *row.AccountPaymentsKopecks
	}
	return total, true
}

// forecastPurchases is the purchases estimate of the input (the forecast package computes it inside Run; the back-test reads the same figure).
func forecastPurchases(in forecast.Input) *forecast.Purchases {
	res, err := forecast.Run(in)
	if err != nil {
		return nil
	}
	return res.Purchases
}

// ForecastAt is the forecast the screen would have shown at the end of day d on the data of that day (without the known debts and tax
// dates). false when the client has no balance for that day. The back-test and the consistency test read the same function.
func (s *Service) ForecastAt(ctx context.Context, id uuid.UUID, d time.Time, horizon int, o ForecastOptions) (forecast.Result, bool, error) {
	if !forecast.ValidHorizon(horizon) {
		return forecast.Result{}, false, forecast.ErrHorizon
	}
	d = day(d)
	h, err := s.loadHistory(ctx, id, d.AddDate(0, -(forecast.RegularMonths+3), -31))
	if err != nil {
		return forecast.Result{}, false, err
	}
	in, ok := h.input(d, horizon, o)
	if !ok {
		return forecast.Result{}, false, nil
	}
	res, err := forecast.Run(in)
	return res, err == nil, err
}

// BacktestSummary is what the verdict needs: the misses of the forecast of the screen over the last `months` past months. Months that could
// not be checked (not enough history at that day) are not counted: with few of them the forecast is «ненадёжен».
func (s *Service) BacktestSummary(ctx context.Context, id uuid.UUID, months int) (forecast.Backtest, error) {
	latest, ok, err := s.AsOf(ctx, id)
	if err != nil || !ok {
		return forecast.Backtest{}, err
	}
	h, err := s.loadHistory(ctx, id, latest.AddDate(-1, -(months+7), 0))
	if err != nil {
		return forecast.Backtest{}, err
	}
	rows := h.backtest(latest, months, false)
	var misses []int64
	for _, r := range rows {
		if r.BalanceBps != nil {
			misses = append(misses, *r.BalanceBps)
		}
	}
	return forecast.NewBacktest(misses), nil
}
