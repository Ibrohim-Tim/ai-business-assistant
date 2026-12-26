package stores

import (
	"context"
	"sort"
	"time"

	"github.com/google/uuid"
)

// Выручка магазина по кассе ОФД (docs/design/shift-revenue.md, шаг S4): суммы смен по дням из `shift_daily`, только у касс, связь которых с магазином
// подтверждена владельцем (`register_bindings`; без связи выручка кассы не показывается нигде). Это вторая выручка рядом с выручкой по продажам:
// они не складываются и не подгоняются друг под друга, сверка между ними отдельная (control). Числа чеков и смен на экран не выводятся.

// RegisterView — выручка магазина по кассе за окно.
type RegisterView struct {
	CashKopecks  int64 `json:"cash_kopecks"`
	CardKopecks  int64 `json:"card_kopecks"`
	TotalKopecks int64 `json:"total_kopecks"`
	// DataUntil — последний день смен кассы, если он раньше конца окна (данные кончаются раньше других); иначе null.
	DataUntil *Date `json:"data_until"`
	// SalesMissing — в окне есть выручка по кассе, а загруженных товарных продаж магазина нет: прибыль не считается, подпись «товарных продаж нет».
	SalesMissing bool `json:"sales_missing"`
}

// RegisterTotals — выручка по кассе у показанных магазинов (итог списка).
type RegisterTotals struct {
	CashKopecks  int64 `json:"cash_kopecks"`
	CardKopecks  int64 `json:"card_kopecks"`
	TotalKopecks int64 `json:"total_kopecks"`
}

// RegisterMonth — выручка магазина по кассе за месяц; карточка магазина показывает месяцы окна, в том числе без товарных продаж.
type RegisterMonth struct {
	Month        string `json:"month"`
	CashKopecks  int64  `json:"cash_kopecks"`
	CardKopecks  int64  `json:"card_kopecks"`
	TotalKopecks int64  `json:"total_kopecks"`
	// SalesMissing — у магазина за этот месяц нет загруженных товарных продаж.
	SalesMissing bool `json:"sales_missing"`
}

type registerSum struct {
	StoreID uuid.UUID
	Cash    int64
	Card    int64
	Total   int64
}

// boundShiftDays — дни смен, чья касса связана с магазином (связь подтверждает владелец при загрузке).
const boundShiftDays = `shift_daily d JOIN register_bindings b ON b.client_id = d.client_id AND b.store_id = d.store_id AND b.key_hash = d.key_hash`

// registerSums — суммы смен связанных касс по магазинам за окно.
func (s *Service) registerSums(ctx context.Context, clientID uuid.UUID, from, to time.Time) (map[uuid.UUID]registerSum, error) {
	var rows []registerSum
	if err := s.DB.WithContext(ctx).Raw(`SELECT d.store_id AS store_id, CAST(SUM(d.cash_kopecks) AS bigint) AS cash, CAST(SUM(d.card_kopecks) AS bigint) AS card,
		CAST(SUM(d.total_kopecks) AS bigint) AS total FROM `+boundShiftDays+` WHERE d.client_id = ? AND d.day >= ? AND d.day <= ? GROUP BY d.store_id`,
		clientID, from, to).Scan(&rows).Error; err != nil {
		return nil, err
	}
	out := make(map[uuid.UUID]registerSum, len(rows))
	for _, r := range rows {
		out[r.StoreID] = r
	}
	return out, nil
}

// registerUntil — последний день смен связанных касс по магазинам на конец окна включительно.
func (s *Service) registerUntil(ctx context.Context, clientID uuid.UUID, to time.Time) (map[uuid.UUID]time.Time, error) {
	var rows []struct {
		StoreID uuid.UUID
		Last    time.Time
	}
	if err := s.DB.WithContext(ctx).Raw(`SELECT d.store_id AS store_id, MAX(d.day) AS last FROM `+boundShiftDays+` WHERE d.client_id = ? AND d.day <= ? GROUP BY d.store_id`,
		clientID, to).Scan(&rows).Error; err != nil {
		return nil, err
	}
	out := make(map[uuid.UUID]time.Time, len(rows))
	for _, r := range rows {
		out[r.StoreID] = r.Last
	}
	return out, nil
}

// registerStores — магазины, у которых есть смены связанных касс (такой магазин показывается и без товарных продаж).
func (s *Service) registerStores(ctx context.Context, clientID uuid.UUID) (map[uuid.UUID]bool, error) {
	var ids []uuid.UUID
	if err := s.DB.WithContext(ctx).Raw(`SELECT DISTINCT d.store_id FROM `+boundShiftDays+` WHERE d.client_id = ?`, clientID).Scan(&ids).Error; err != nil {
		return nil, err
	}
	out := make(map[uuid.UUID]bool, len(ids))
	for _, id := range ids {
		out[id] = true
	}
	return out, nil
}

// registerMonths — выручка по кассе по месяцам: месяц → магазин → суммы.
func (s *Service) registerMonths(ctx context.Context, clientID uuid.UUID, from, to time.Time) (map[string]map[uuid.UUID]registerSum, error) {
	var rows []struct {
		Month   string
		StoreID uuid.UUID
		Cash    int64
		Card    int64
		Total   int64
	}
	if err := s.DB.WithContext(ctx).Raw(`SELECT to_char(d.day, 'YYYY-MM') AS month, d.store_id AS store_id, CAST(SUM(d.cash_kopecks) AS bigint) AS cash,
		CAST(SUM(d.card_kopecks) AS bigint) AS card, CAST(SUM(d.total_kopecks) AS bigint) AS total FROM `+boundShiftDays+`
		WHERE d.client_id = ? AND d.day >= ? AND d.day <= ? GROUP BY 1, 2`, clientID, from, to).Scan(&rows).Error; err != nil {
		return nil, err
	}
	out := map[string]map[uuid.UUID]registerSum{}
	for _, r := range rows {
		if out[r.Month] == nil {
			out[r.Month] = map[uuid.UUID]registerSum{}
		}
		out[r.Month][r.StoreID] = registerSum{StoreID: r.StoreID, Cash: r.Cash, Card: r.Card, Total: r.Total}
	}
	return out, nil
}

// salesMonthsOf — месяцы, в которых у магазина есть загруженные товарные продажи (хотя бы один день).
func (s *Service) salesMonthsOf(ctx context.Context, clientID, storeID uuid.UUID, from, to time.Time) (map[string]bool, error) {
	var months []string
	if err := s.DB.WithContext(ctx).Raw(`SELECT DISTINCT to_char(day, 'YYYY-MM') FROM sales_daily WHERE client_id = ? AND store_id = ? AND day >= ? AND day <= ?`,
		clientID, storeID, from, to).Scan(&months).Error; err != nil {
		return nil, err
	}
	out := make(map[string]bool, len(months))
	for _, m := range months {
		out[m] = true
	}
	return out, nil
}

// registerMonthsOf — месяцы окна магазина по кассе по возрастанию; пусто, если в окне смен нет.
func (s *Service) registerMonthsOf(ctx context.Context, clientID, storeID uuid.UUID, from, to time.Time) ([]RegisterMonth, error) {
	byMonth, err := s.registerMonths(ctx, clientID, from, to)
	if err != nil {
		return nil, err
	}
	withSales, err := s.salesMonthsOf(ctx, clientID, storeID, from, to)
	if err != nil {
		return nil, err
	}
	out := []RegisterMonth{}
	for m, stores := range byMonth {
		r, ok := stores[storeID]
		if !ok {
			continue
		}
		out = append(out, RegisterMonth{Month: m, CashKopecks: r.Cash, CardKopecks: r.Card, TotalKopecks: r.Total, SalesMissing: !withSales[m]})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Month < out[j].Month })
	return out, nil
}

// registerViewOf собирает выручку по кассе строки списка; nil, если в окне смен нет.
func registerViewOf(sum map[uuid.UUID]registerSum, until map[uuid.UUID]time.Time, id uuid.UUID, to time.Time, hasSales bool) *RegisterView {
	r, ok := sum[id]
	if !ok {
		return nil
	}
	return &RegisterView{CashKopecks: r.Cash, CardKopecks: r.Card, TotalKopecks: r.Total, DataUntil: dataUntilOf(until, id, to), SalesMissing: !hasSales}
}
