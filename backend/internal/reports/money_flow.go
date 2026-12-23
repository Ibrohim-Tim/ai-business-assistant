package reports

import (
	"context"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/models"
)

const MoneyYear = "year"

type MoneyFlowReport struct {
	AsOf                  *Date       `json:"as_of"`
	Period                *PeriodView `json:"period"`
	OpeningKopecks        *int64      `json:"opening_kopecks"`
	ClosingKopecks        *int64      `json:"closing_kopecks"`
	ReceiptsKopecks       *int64      `json:"receipts_kopecks"`
	PaymentsKopecks       *int64      `json:"payments_kopecks"`
	IncomeKopecks         *int64      `json:"income_kopecks"`
	ExpenseKopecks        *int64      `json:"expense_kopecks"`
	ProfitKopecks         *int64      `json:"profit_kopecks"`
	WithdrawalsKopecks    *int64      `json:"withdrawals_kopecks"`
	CashGrowthKopecks     *int64      `json:"cash_growth_kopecks"`
	OtherMovementsKopecks *int64      `json:"other_movements_kopecks"`
	// CardTransitKopecks — оплаты картами, уже проданные, но ещё не поступившие на расчётный счёт: изменение «денег в пути» (57) за период, со
	// знаком. Не входит в «прочие движения» и не даёт «разницы без расшифровки».
	CardTransitKopecks *int64 `json:"card_transit_kopecks"`
	ChangeKopecks      *int64 `json:"change_kopecks"`
	UnexplainedKopecks *int64 `json:"unexplained_kopecks"`
	ReceivablesKopecks *int64 `json:"receivables_kopecks"`
	PayablesKopecks    *int64 `json:"payables_kopecks"`
	Message            string `json:"message,omitempty"`
}

func (s *Service) MoneyFlow(ctx context.Context, id uuid.UUID, period string) (MoneyFlowReport, error) {
	if period == "" {
		period = PeriodThisMonth
	}
	if period != PeriodThisMonth && period != PeriodLastMonth && period != MoneyYear {
		return MoneyFlowReport{}, ErrInvalidPeriod
	}
	return readSnapshot(ctx, s, func(tx *Service) (MoneyFlowReport, error) { return tx.moneyFlow(ctx, id, period) })
}

func (s *Service) moneyFlow(ctx context.Context, id uuid.UUID, key string) (MoneyFlowReport, error) {
	var r MoneyFlowReport
	asOf, ok, err := s.AsOf(ctx, id)
	if err != nil {
		return r, err
	}
	if !ok {
		r.Message = noMoneyData
		return r, nil
	}
	r.AsOf = datePtr(asOf)
	p := monthPeriod(monthStart(asOf), asOf)
	switch key {
	case PeriodLastMonth:
		p = monthPeriod(p.From.AddDate(0, -1, 0), asOf)
	case MoneyYear:
		p = Period{Key: key, From: date(asOf.Year(), time.January, 1), To: asOf, Partial: asOf.Month() != time.December || asOf.Day() != 31}
	}
	p.Key = key
	view := p.View()
	r.Period = &view
	dataFrom, _, err := s.DataFrom(ctx, id)
	if err != nil {
		return r, err
	}
	if p.To.Before(dataFrom) {
		r.Message = noMoneyData
		return r, nil
	}

	prev := p.From.AddDate(0, 0, -1)
	rows, err := s.moneySnapshots(ctx, id, prev, p.To)
	if err != nil {
		return r, err
	}
	if len(rows) > 0 && day(rows[0].Date).Equal(prev) {
		r.OpeningKopecks = &rows[0].BalanceKopecks
		rows = rows[1:]
	}
	if len(rows) > 0 && day(rows[len(rows)-1].Date).Equal(p.To) {
		r.ClosingKopecks = &rows[len(rows)-1].BalanceKopecks
	}
	if r.OpeningKopecks == nil && p.From.Equal(dataFrom) && len(rows) > 0 && day(rows[0].Date).Equal(p.From) {
		first := rows[0]
		if first.AccountReceiptsKopecks != nil && first.AccountPaymentsKopecks != nil {
			opening := first.BalanceKopecks - *first.AccountReceiptsKopecks + *first.AccountPaymentsKopecks
			r.OpeningKopecks = &opening
		}
	}
	if r.OpeningKopecks != nil && r.ClosingKopecks != nil {
		change := *r.ClosingKopecks - *r.OpeningKopecks
		r.ChangeKopecks = &change
	}
	if !p.From.Before(dataFrom) {
		r.ReceiptsKopecks, r.PaymentsKopecks = accountTotals(rows, DaysBetween(p.From, p.To)+1)
		if err := s.flowAccounting(ctx, id, p, &r); err != nil {
			return r, err
		}
	} else {
		r.Period.Partial = true
	}
	if p.To.Equal(asOf) {
		rec, err := s.Receivables(ctx, id)
		if err != nil {
			return r, err
		}
		pay, err := s.Payables(ctx, id)
		if err != nil {
			return r, err
		}
		r.ReceivablesKopecks, r.PayablesKopecks = &rec.TotalKopecks, &pay.TotalKopecks
	} else if err := s.flowHistoricalDebt(ctx, id, p.To, &r); err != nil {
		return r, err
	}
	return r, nil
}

func (s *Service) flowHistoricalDebt(ctx context.Context, id uuid.UUID, end time.Time, r *MoneyFlowReport) error {
	var rows []struct {
		Side   string
		Amount int64
	}
	err := s.DB.WithContext(ctx).Model(&models.DebtHistory{}).
		Select("side, CAST(SUM(amount_kopecks) AS bigint) AS amount").
		Where("client_id = ? AND month = ?", id, monthStart(end)).
		Group("side").Scan(&rows).Error
	if err != nil {
		return err
	}
	for _, row := range rows {
		switch row.Side {
		case models.DebtSideCustomer:
			r.ReceivablesKopecks = &row.Amount
		case models.DebtSideSupplier:
			r.PayablesKopecks = &row.Amount
		}
	}
	return nil
}

func (s *Service) flowAccounting(ctx context.Context, id uuid.UUID, p Period, r *MoneyFlowReport) error {
	in, out, err := s.periodSums(ctx, id, p, p)
	if err != nil {
		return err
	}
	profit := in.cur - out.cur
	r.IncomeKopecks, r.ExpenseKopecks, r.ProfitKopecks = &in.cur, &out.cur, &profit
	var movements []models.CashWithdrawal
	if err := s.DB.WithContext(ctx).Where("client_id = ? AND month BETWEEN ? AND ?", id, p.From, monthStart(p.To)).Find(&movements).Error; err != nil {
		return err
	}
	var cash, owner, other, transit int64
	for _, m := range movements {
		switch m.Kind {
		case models.WithdrawalCashNotBooked:
			cash += m.AmountKopecks
		case models.WithdrawalOwnerPayout:
			owner += m.AmountKopecks
		case models.WithdrawalOtherMovement:
			other += m.AmountKopecks
		case models.WithdrawalCardTransit:
			transit += m.AmountKopecks
		}
	}
	withdrawals := cash + owner
	netOther := other - owner
	r.WithdrawalsKopecks, r.CashGrowthKopecks, r.OtherMovementsKopecks, r.CardTransitKopecks = &withdrawals, &cash, &netOther, &transit
	if r.ChangeKopecks != nil {
		residual := *r.ChangeKopecks - (profit + netOther + transit - cash)
		r.UnexplainedKopecks = &residual
	}
	return nil
}
