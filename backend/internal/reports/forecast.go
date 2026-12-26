package reports

import (
	"context"
	"fmt"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/forecast"
	"assistant-backend/internal/models"
)

const noMoneyData = "Данных пока нет"

type ForecastReport struct {
	AsOf             *Date  `json:"as_of"`
	Horizon          int    `json:"horizon"`
	BalanceKopecks   *int64 `json:"balance_kopecks"`
	Change30dKopecks *int64 `json:"change_30d_kopecks"`
	RunwayDays       *int   `json:"runway_days"`
	Withdrawals30d   *int64 `json:"withdrawals_30d"`
	Disclaimer       string `json:"disclaimer"`
	Message          string `json:"message,omitempty"`
	// History — остаток по дням до даты данных (до HistoryDays дней), от старых к новым: серая линия слева от прогноза.
	History []forecast.Point `json:"history"`
	forecast.Result
}

// HistoryDays — сколько дней остатка до даты данных отдаётся для графика.
const HistoryDays = 45

func (s *Service) Forecast(ctx context.Context, id uuid.UUID, horizon int) (ForecastReport, error) {
	if !forecast.ValidHorizon(horizon) {
		return ForecastReport{}, forecast.ErrHorizon
	}
	return readSnapshot(ctx, s, func(tx *Service) (ForecastReport, error) {
		return tx.forecast(ctx, id, horizon)
	})
}

func (s *Service) forecast(ctx context.Context, id uuid.UUID, horizon int) (ForecastReport, error) {
	r := ForecastReport{Horizon: horizon, Disclaimer: forecast.Disclaimer}
	bal, err := s.Balance(ctx, id)
	if err != nil {
		return r, err
	}
	if bal.AsOf == nil {
		r.Message = noMoneyData
		return r, nil
	}
	r.AsOf, r.BalanceKopecks, r.Change30dKopecks = bal.AsOf, &bal.BalanceKopecks, bal.Change30dKopecks
	asOf := bal.AsOf.Time()
	profit, err := s.profit(ctx, id, PeriodThisMonth)
	if err != nil {
		return r, err
	}
	if basis, ok := RunwayBasis(profit); ok {
		days := basis.RunwayDays(bal.BalanceKopecks)
		r.RunwayDays = &days
	}
	var snapshots []models.BalanceSnapshot
	if err := s.DB.WithContext(ctx).Where("client_id = ? AND date BETWEEN ? AND ?", id, asOf.AddDate(0, 0, -HistoryDays), asOf).Order("date").Find(&snapshots).Error; err != nil {
		return r, err
	}
	r.History = []forecast.Point{}
	var window []models.BalanceSnapshot
	windowFrom := asOf.AddDate(0, 0, -(forecast.ReceiptDays - 1))
	for _, row := range snapshots {
		r.History = append(r.History, forecast.Point{Date: day(row.Date).Format(time.DateOnly), Balance: row.BalanceKopecks})
		if !day(row.Date).Before(windowFrom) {
			window = append(window, row)
		}
	}
	in := forecast.Input{AsOf: asOf, Balance: bal.BalanceKopecks, Horizon: horizon, Multipliers: s.ForecastMultipliers}
	receipts, _ := accountTotals(window, forecast.ReceiptDays)
	in.Receipts = receipts

	from, lastComplete := forecast.RegularWindow(asOf)
	in.RegularHistory = profit.DataFrom != nil && !profit.DataFrom.Time().After(from)
	// поступления по среднему за те же три месяца, что и регулярные платежи (проверка задним числом показала, что так точнее); если по
	// какому-то дню окна нет цифры по счетам, остаётся окно в 28 дней
	three, err := s.threeMonthFlows(ctx, id, from, lastComplete)
	if err != nil {
		return r, err
	}
	if three.receipts != nil {
		in.Receipts, in.ReceiptsThreeMonths = three.receipts, true
	}
	in.PaymentsPaid, in.PaymentsDays = three.payments, three.days
	if in.RegularHistory {
		if err := s.DB.WithContext(ctx).Raw(`
			SELECT category, counterparty AS supplier, payroll_part, date, amount_kopecks AS amount
			FROM `+EffectiveExpensesSQL+` AS e
			WHERE date BETWEEN ? AND ? AND category IN ?
		`, id, from, lastComplete, forecast.RegularCategories).
			Scan(&in.RegularPayments).Error; err != nil {
			return r, err
		}
		paid, err := s.goodsPaid(ctx, id, from, lastComplete)
		if err != nil {
			return r, err
		}
		in.GoodsPaid, in.GoodsDays = &paid, int(lastComplete.Sub(from)/(24*time.Hour))+1
	}
	goods, err := s.goodsSuppliers(ctx, id, asOf)
	if err != nil {
		return r, err
	}
	pay, err := s.Payables(ctx, id)
	if err != nil {
		return r, err
	}
	dl, err := s.Deadlines(ctx, id)
	if err != nil {
		return r, err
	}
	for _, p := range pay.Items {
		it := forecast.Payable{Supplier: p.Counterparty, Amount: p.AmountKopecks, TermAssumed: p.TermAssumed, Goods: goods[p.Counterparty]}
		if p.DueDate != nil {
			it.Due = p.DueDate.Time()
		}
		in.Payables = append(in.Payables, it)
	}
	for _, d := range dl.Items {
		in.Deadlines = append(in.Deadlines, forecast.Deadline{Due: d.DueDate.Time(), Label: d.Title, Amount: d.AmountKopecks, Estimated: d.Estimated})
	}
	// проверка прогноза на прошлых месяцах: при малой истории или больших промахах «Денег хватает» заменяется словом «ненадёжен»
	bt, err := s.BacktestSummary(ctx, id, ReliabilityMonths)
	if err != nil {
		return r, err
	}
	in.Backtest = &bt
	r.Result, err = forecast.Run(in)
	if err != nil {
		return r, err
	}
	r.Withdrawals30d, err = s.withdrawals30d(ctx, id, asOf)
	return r, err
}

// GoodsCategory is the expense category of payments to goods suppliers (the loader's own name).
const GoodsCategory = "Закупка товара"

// goodsPaid is the sum of the payments to goods suppliers over the days first..last (effective category, so the user's fixes and rules count).
func (s *Service) goodsPaid(ctx context.Context, id uuid.UUID, first, last time.Time) (int64, error) {
	var total int64
	err := s.DB.WithContext(ctx).Raw(`SELECT COALESCE(SUM(e.amount_kopecks), 0) FROM `+EffectiveExpensesSQL+` AS e WHERE e.date BETWEEN ? AND ? AND e.category = ?`,
		id, first, last, GoodsCategory).Scan(&total).Error
	return total, err
}

// goodsSuppliers is the set of the counterparties that got payments of the goods category up to the data date: their debts are goods debts.
func (s *Service) goodsSuppliers(ctx context.Context, id uuid.UUID, asOf time.Time) (map[string]bool, error) {
	var names []string
	err := s.DB.WithContext(ctx).Raw(`SELECT DISTINCT e.counterparty FROM `+EffectiveExpensesSQL+` AS e WHERE e.date <= ? AND e.category = ? AND e.counterparty <> ''`,
		id, asOf, GoodsCategory).Scan(&names).Error
	set := make(map[string]bool, len(names))
	for _, n := range names {
		set[n] = true
	}
	return set, err
}

func accountTotals(rows []models.BalanceSnapshot, days int) (receipts, payments *int64) {
	if len(rows) != days {
		return nil, nil
	}
	var in, out int64
	knownIn, knownOut := true, true
	for _, row := range rows {
		if row.AccountReceiptsKopecks == nil {
			knownIn = false
		} else {
			in += *row.AccountReceiptsKopecks
		}
		if row.AccountPaymentsKopecks == nil {
			knownOut = false
		} else {
			out += *row.AccountPaymentsKopecks
		}
	}
	if knownIn {
		receipts = &in
	}
	if knownOut {
		payments = &out
	}
	return receipts, payments
}

func (s *Service) moneySnapshots(ctx context.Context, id uuid.UUID, from, to time.Time) ([]models.BalanceSnapshot, error) {
	var rows []models.BalanceSnapshot
	err := s.DB.WithContext(ctx).Where("client_id = ? AND date BETWEEN ? AND ?", id, from, to).Order("date").Find(&rows).Error
	if err != nil {
		return nil, fmt.Errorf("money snapshots: %w", err)
	}
	return rows, nil
}

// withdrawals30d uses actual end-of-day cash snapshots. Monthly owner payouts
// can be added only when the full month is inside the window.
func (s *Service) withdrawals30d(ctx context.Context, id uuid.UUID, asOf time.Time) (*int64, error) {
	before := asOf.AddDate(0, 0, -30)
	var ends []models.BalanceSnapshot
	if err := s.DB.WithContext(ctx).Where("client_id = ? AND date IN ?", id, []time.Time{before, asOf}).Order("date").Find(&ends).Error; err != nil {
		return nil, err
	}
	if len(ends) != 2 || ends[0].CashBalanceKopecks == nil || ends[1].CashBalanceKopecks == nil {
		return nil, nil
	}
	total := *ends[1].CashBalanceKopecks - *ends[0].CashBalanceKopecks
	from := before.AddDate(0, 0, 1)
	var owner []models.CashWithdrawal
	if err := s.DB.WithContext(ctx).Where("client_id = ? AND kind = ? AND month BETWEEN ? AND ?", id, models.WithdrawalOwnerPayout, monthStart(from), monthStart(asOf)).Find(&owner).Error; err != nil {
		return nil, err
	}
	for _, row := range owner {
		if day(row.Month).Before(from) || lastOfMonth(row.Month).After(asOf) {
			return nil, nil
		}
		total += row.AmountKopecks
	}
	if total == 0 {
		return nil, nil
	}
	return &total, nil
}

// threeFlows are the account flows of the three completed months: the receipts scaled to ReceiptDays days and the total of the payments with
// the number of days; each is nil when some day of the window has no figure.
type threeFlows struct {
	receipts *int64
	payments *int64
	days     int
}

func (s *Service) threeMonthFlows(ctx context.Context, id uuid.UUID, first, last time.Time) (threeFlows, error) {
	var out threeFlows
	var rows []models.BalanceSnapshot
	if err := s.DB.WithContext(ctx).Where("client_id = ? AND date BETWEEN ? AND ?", id, first, last).Find(&rows).Error; err != nil {
		return out, err
	}
	byDay := make(map[time.Time]models.BalanceSnapshot, len(rows))
	for _, m := range rows {
		byDay[day(m.Date)] = m
	}
	if total, n, ok := receiptsOver(byDay, first, last); ok && n > 0 {
		out.receipts = ScaleReceipts(total, n)
	}
	if total, n, ok := paymentsOver(byDay, first, last); ok && n > 0 {
		out.payments, out.days = &total, n
	}
	return out, nil
}
