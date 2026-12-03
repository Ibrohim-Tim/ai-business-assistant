package reports

import (
	"context"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
)

// Изъятия из кассы (docs/design/cash-withdrawals.md): не расход и не часть прибыли, показываются только при ненулевой сумме. Строки таблицы
// месячные: период отчёта это календарный месяц (как у расходов), окно «за 3 месяца» заканчивается на нём.

const (
	// WithdrawalsWindowMonths — окно строки на «Обзоре»: последние три месяца, включая период отчёта.
	WithdrawalsWindowMonths = 3
	withdrawalsSeriesMonths = 12

	// withdrawalsWindowSpan — «за 3 месяца» с неразрывным пробелом после числа.
	withdrawalsWindowSpan = "за 3\u00a0месяца"

	// WithdrawalsExplanation — фиксированное пояснение (без совета), почему прибыль и остаток различаются.
	WithdrawalsExplanation = "Прибыль и остаток различаются: часть выручки поступила в кассу и в остаток на счетах не вошла."
)

// shownWithdrawalKinds — виды, которые видны на экранах (прочие движения нужны только контролю загрузчика).
var shownWithdrawalKinds = []string{models.WithdrawalCashNotBooked, models.WithdrawalOwnerPayout}

var withdrawalKindLabels = map[string]string{
	models.WithdrawalCashNotBooked: "Касса, не оформлено",
	models.WithdrawalOwnerPayout:   "Выплата собственнику",
}

// WithdrawalKindAmount — сумма вида за период.
type WithdrawalKindAmount struct {
	Kind          string `json:"kind"`
	Label         string `json:"label"`
	AmountKopecks int64  `json:"amount_kopecks"`
}

// WithdrawalMonth — сумма видимых видов за месяц ряда.
type WithdrawalMonth struct {
	Key           string `json:"key"`
	AmountKopecks int64  `json:"amount_kopecks"`
}

// WithdrawalsReport — отчёт «Изъято из кассы». Суммы со знаком: плюс «изъято», минус «внесено в кассу» (нетто за период).
// Shown false, пока сумма окна равна нулю или данных нет: клиент тогда ничего не рисует.
type WithdrawalsReport struct {
	AsOf               *Date                  `json:"as_of"`
	Period             *PeriodView            `json:"period"`
	TotalKopecks       int64                  `json:"total_kopecks"`
	Kinds              []WithdrawalKindAmount `json:"kinds"`
	Months             []WithdrawalMonth      `json:"months"`
	WindowMonths       int                    `json:"window_months"`
	WindowTotalKopecks int64                  `json:"window_total_kopecks"`
	Shown              bool                   `json:"shown"`
	Headline           string                 `json:"headline"`
	Explanation        string                 `json:"explanation"`
}

// Withdrawals считает отчёт за месяц period (как у расходов: "", this_month, last_month, YYYY-MM) в одной read-only транзакции.
func (s *Service) Withdrawals(ctx context.Context, clientID uuid.UUID, rawPeriod string) (WithdrawalsReport, error) {
	if err := CheckPeriodSyntax(rawPeriod); err != nil {
		return WithdrawalsReport{}, err
	}
	return readSnapshot(ctx, s, func(tx *Service) (WithdrawalsReport, error) {
		return tx.withdrawals(ctx, clientID, rawPeriod)
	})
}

func (s *Service) withdrawals(ctx context.Context, clientID uuid.UUID, rawPeriod string) (WithdrawalsReport, error) {
	rep := WithdrawalsReport{Kinds: []WithdrawalKindAmount{}, Months: []WithdrawalMonth{}, WindowMonths: WithdrawalsWindowMonths, Explanation: WithdrawalsExplanation}
	asOf, ok, err := s.AsOf(ctx, clientID)
	if err != nil {
		return WithdrawalsReport{}, err
	}
	if !ok {
		return rep, nil
	}
	period, err := ParsePeriod(rawPeriod, asOf)
	if err != nil {
		return WithdrawalsReport{}, err
	}
	months := MonthsEndingAt(period, asOf, withdrawalsSeriesMonths)

	var rows []struct {
		Month         time.Time
		Kind          string
		AmountKopecks int64
	}
	err = s.DB.WithContext(ctx).Raw(`
		SELECT month, kind, amount_kopecks
		FROM cash_withdrawals
		WHERE client_id = ? AND kind IN ? AND month >= ? AND month <= ?`,
		clientID, shownWithdrawalKinds, months[0].From, period.From,
	).Scan(&rows).Error
	if err != nil {
		return WithdrawalsReport{}, err
	}
	perMonth := map[string]int64{}
	perKind := map[string]int64{}
	for _, r := range rows {
		key := r.Month.Format("2006-01")
		perMonth[key] += r.AmountKopecks
		if key == period.Key {
			perKind[r.Kind] += r.AmountKopecks
		}
	}
	for _, m := range months {
		rep.Months = append(rep.Months, WithdrawalMonth{Key: m.Key, AmountKopecks: perMonth[m.Key]})
	}
	for _, k := range shownWithdrawalKinds {
		if v := perKind[k]; v != 0 {
			rep.Kinds = append(rep.Kinds, WithdrawalKindAmount{Kind: k, Label: withdrawalKindLabels[k], AmountKopecks: v})
			rep.TotalKopecks += v
		}
	}
	for _, m := range months[len(months)-WithdrawalsWindowMonths:] {
		rep.WindowTotalKopecks += perMonth[m.Key]
	}
	view := period.View()
	rep.AsOf, rep.Period = datePtr(asOf), &view
	rep.Shown = rep.WindowTotalKopecks != 0
	if rep.Shown {
		rep.Headline = withdrawalsHeadline(rep.WindowTotalKopecks, withdrawalsWindowSpan)
	}
	return rep, nil
}

// withdrawalsHeadline — «Изъято из кассы за 3 месяца: 1,2 млн ₽» или «Внесено в кассу …», если нетто отрицательное.
func withdrawalsHeadline(net int64, span string) string {
	if net < 0 {
		return "Внесено в кассу " + span + ": " + format.RublesShort(-net)
	}
	return "Изъято из кассы " + span + ": " + format.RublesShort(net)
}

// withdrawalsNetBetween — нетто видимых видов за месяцы от from до to включительно (месяц строки — первое число).
func (s *Service) withdrawalsNetBetween(ctx context.Context, clientID uuid.UUID, from, to time.Time) (int64, error) {
	var sum int64
	err := s.DB.WithContext(ctx).Raw(`
		SELECT CAST(COALESCE(SUM(amount_kopecks), 0) AS bigint)
		FROM cash_withdrawals
		WHERE client_id = ? AND kind IN ? AND month >= ? AND month <= ?`,
		clientID, shownWithdrawalKinds, monthStart(from), to,
	).Scan(&sum).Error
	return sum, err
}

// WithdrawalsNote — пояснение к ряду остатка: сумма изъятий за месяцы ряда. Ключа нет в ответе, пока сумма равна нулю.
type WithdrawalsNote struct {
	TotalKopecks int64  `json:"total_kopecks"`
	Text         string `json:"text"`
}
