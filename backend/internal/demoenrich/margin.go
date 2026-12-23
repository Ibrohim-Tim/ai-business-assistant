package demoenrich

import (
	"fmt"
	"hash/fnv"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/margin"
	"assistant-backend/internal/models"
)

// Демо-свёртка продаж для валовой прибыли (docs/design/profit-margin.md): выдуманные строки продаж по долям выручки магазинов. Для каждого магазина и дня
// выручка делится на несколько строк, к каждой подбирается себестоимость по доле магазина; изредка строка без себестоимости, «себестоимость выше цены» и
// вероятная ошибка, чтобы экраны показывали находки. Всё детерминировано: хэш кода магазина и даты, случайных чисел нет, результат одинаков на любой машине.

// baseCostShare — доля себестоимости в выручке по магазинам, в процентах (по порядку кодов магазинов; для остальных берётся последняя).
var baseCostShare = []int64{46, 52, 58, 49}

func costShare(storeIdx int) int64 {
	if storeIdx >= len(baseCostShare) {
		return baseCostShare[len(baseCostShare)-1]
	}
	return baseCostShare[storeIdx]
}

// h — хэш (FNV-1a) строки из кода магазина, даты и номера строки.
func h(parts ...any) uint32 {
	f := fnv.New32a()
	_, _ = fmt.Fprint(f, parts...)
	return f.Sum32()
}

// demoLines делит выручку дня на выдуманные строки продаж. Сумма выручки строк равна выручке дня до копейки (последняя строка забирает остаток).
func demoLines(storeIdx int, code string, day time.Time, revenue int64) []margin.Line {
	date := day.Format("2006-01-02")
	if revenue <= 0 {
		return []margin.Line{{RevenueKopecks: revenue, CostKopecks: revenue * costShare(storeIdx) / 100}}
	}
	n := 5 + int(h(code, date, "n")%4)
	weights := make([]int64, n)
	var wsum int64
	for i := range weights {
		weights[i] = 1 + int64(h(code, date, "w", i)%9)
		wsum += weights[i]
	}
	lines := make([]margin.Line, n)
	left := revenue
	for i := 0; i < n; i++ {
		r := revenue * weights[i] / wsum
		if i == n-1 {
			r = left
		}
		left -= r
		share := costShare(storeIdx) - 4 + int64(h(code, date, "s", i)%9) // ±4 п.п. вокруг базовой доли магазина
		lines[i] = margin.Line{RevenueKopecks: r, CostKopecks: r * share / 100}
	}
	// редкие особые строки: без себестоимости (примерно каждая сороковая), «себестоимость выше цены» (раз в два месяца), вероятная ошибка (раз в квартал)
	for i := range lines {
		if h(code, date, "z", i)%40 == 0 {
			lines[i].CostKopecks = 0
		}
	}
	if h(code, date, "loss")%61 == 0 {
		lines[0].CostKopecks = lines[0].RevenueKopecks * 14 / 10
	}
	if h(code, date, "err")%173 == 0 {
		lines[n-1].CostKopecks = lines[n-1].RevenueKopecks * 7
	}
	return lines
}

// addMargin строит демо-свёртку продаж, если у клиента её ещё нет; готовую не трогает. Возвращает число записанных дней магазинов.
func addMargin(tx *gorm.DB, clientID uuid.UUID, th margin.Thresholds) (int, error) {
	if err := th.Validate(); err != nil {
		return 0, err
	}
	var have int64
	if err := tx.Model(&models.StoreMarginDay{}).Where("client_id = ?", clientID).Count(&have).Error; err != nil {
		return 0, err
	}
	if have > 0 {
		return 0, nil
	}
	var stores []models.Store
	if err := tx.Where("client_id = ?", clientID).Order("code").Find(&stores).Error; err != nil {
		return 0, err
	}
	idx := map[uuid.UUID]int{}
	code := map[uuid.UUID]string{}
	for i, s := range stores {
		idx[s.ID], code[s.ID] = i, s.Code
	}
	var rev []struct {
		StoreID uuid.UUID
		Date    time.Time
		Amount  int64
	}
	if err := tx.Raw(`SELECT a.store_id AS store_id, i.date AS date, CAST(SUM(a.amount_kopecks) AS bigint) AS amount FROM income_allocations a
		JOIN incomes i ON i.id = a.income_id WHERE a.client_id = ? GROUP BY a.store_id, i.date ORDER BY i.date, a.store_id`, clientID).Scan(&rev).Error; err != nil {
		return 0, err
	}
	rows := make([]models.StoreMarginDay, 0, len(rev))
	for _, r := range rev {
		d := th.Aggregate(demoLines(idx[r.StoreID], code[r.StoreID], r.Date, r.Amount))
		rows = append(rows, models.StoreMarginDay{ClientID: clientID, StoreID: r.StoreID, Date: r.Date, Lines: d.Lines,
			RevenueCostedKopecks: d.RevenueCostedKopecks, CostKopecks: d.CostKopecks, RevenueNoCostKopecks: d.RevenueNoCostKopecks,
			RevenueSuspectKopecks: d.RevenueSuspectKopecks, CostSuspectKopecks: d.CostSuspectKopecks, LossLines: d.LossLines, LossKopecks: d.LossKopecks,
			SuspectLines: d.SuspectLines, NoCostLines: d.NoCostLines, Origin: models.OriginInvented})
	}
	if len(rows) == 0 {
		return 0, nil
	}
	if err := tx.CreateInBatches(rows, 500).Error; err != nil {
		return 0, err
	}
	return len(rows), nil
}
