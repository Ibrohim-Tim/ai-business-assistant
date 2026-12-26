package control

import (
	"context"
	"fmt"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/format"
	"assistant-backend/internal/salesrecon"
)

// RegisterReconMonths — сколько последних месяцев с расхождением по каждому магазину показывается находками (старые остаются в «Качестве данных»).
// RegisterReconImportantPct — доля расходящихся дней от сверенных за месяц, с которой находка становится «Важно».
const (
	RegisterReconMonths       = 6
	RegisterReconImportantPct = 30
)

// registerDays — выручка по смене связанных касс по дням: код магазина → день → сумма. Касса без связки с магазином сюда не попадает (связку подтверждает
// владелец при загрузке), так что сверка идёт только по подтверждённым парам.
func registerDays(ctx context.Context, tx *gorm.DB, clientID uuid.UUID) (map[string]map[time.Time]int64, error) {
	var rows []struct {
		Code  string
		Day   time.Time
		Total int64
	}
	if err := tx.WithContext(ctx).Raw(`SELECT s.code AS code, d.day AS day, CAST(SUM(d.total_kopecks) AS bigint) AS total
		FROM shift_daily d
		JOIN register_bindings b ON b.client_id = d.client_id AND b.store_id = d.store_id AND b.key_hash = d.key_hash
		JOIN stores s ON s.id = d.store_id AND s.client_id = d.client_id
		WHERE d.client_id = ? GROUP BY s.code, d.day`, clientID).Scan(&rows).Error; err != nil {
		return nil, err
	}
	out := map[string]map[time.Time]int64{}
	for _, r := range rows {
		if out[r.Code] == nil {
			out[r.Code] = map[time.Time]int64{}
		}
		out[r.Code][day(r.Day)] = r.Total
	}
	return out, nil
}

// registerStoreMonth — итог сверки одного магазина за месяц.
type registerStoreMonth struct {
	Store salesStore
	salesrecon.RegisterMonth
}

// compareRegisters сверяет по каждому магазину источника выручку связанных касс с продажами базы (с вычтенными подтверждёнными исключениями); магазин без
// связанной кассы пропускается; bound — есть ли хотя бы один магазин источника со связанной кассой (без неё у клиента нет ни находок, ни строки проверки).
func compareRegisters(ctx context.Context, tx *gorm.DB, id uuid.UUID) (out []registerStoreMonth, bound bool, err error) {
	data, ok, err := loadSalesData(ctx, tx, id)
	if err != nil || !ok {
		return nil, false, err
	}
	reg, err := registerDays(ctx, tx, id)
	if err != nil {
		return nil, false, err
	}
	for _, s := range data.Stores {
		days, has := reg[s.Code]
		if !has {
			continue
		}
		bound = true
		for _, m := range salesrecon.CompareRegister(days, s.Days) {
			out = append(out, registerStoreMonth{Store: s, RegisterMonth: m})
		}
	}
	return out, bound, nil
}

// registerVsSales — находки «Касса ОФД и продажи магазина расходятся» (S6 плана shift-revenue.md): по магазину и месяцу, где есть дни, в которых разница
// выручки по кассе и продаж базы не меньше 1% и 1 000 ₽. Дни без смены или без продаж сюда не попадают: это покрытие, а не расхождение. Главной остаётся
// выручка по кассе ОФД, расхождение не скрывается.
func registerVsSales(ctx context.Context, tx *gorm.DB, id uuid.UUID, _ time.Time, _ Config) ([]Finding, error) {
	months, _, err := compareRegisters(ctx, tx, id)
	if err != nil {
		return nil, err
	}
	perStore := map[string][]registerStoreMonth{}
	var order []string
	for _, m := range months {
		if m.MismatchDays == 0 {
			continue
		}
		if _, seen := perStore[m.Store.Code]; !seen {
			order = append(order, m.Store.Code)
		}
		perStore[m.Store.Code] = append(perStore[m.Store.Code], m)
	}
	var out []Finding
	for _, code := range order {
		list := perStore[code]
		if len(list) > RegisterReconMonths {
			list = list[len(list)-RegisterReconMonths:]
		}
		for _, m := range list {
			imp := Attention
			if m.MismatchDays*100 >= m.CommonDays*RegisterReconImportantPct {
				imp = Important
			}
			label := monthLabel(monthOf(m.Month))
			side := "в сумме по этим дням равна нулю"
			switch {
			case m.DiffKopecks > 0:
				side = "касса больше продаж на " + format.Rubles(m.DiffKopecks)
			case m.DiffKopecks < 0:
				side = "касса меньше продаж на " + format.Rubles(-m.DiffKopecks)
			}
			out = append(out, Finding{
				ID: RuleRegisterVsSales, Key: keyOf(RuleRegisterVsSales, m.Store.Code, m.Month), Importance: imp, Title: "Касса ОФД и продажи магазина расходятся",
				Headline: fmt.Sprintf("«%s», %s: касса и продажи по базе разошлись в %s из %s", m.Store.Name, label, format.Days(m.MismatchDays), format.Days(m.CommonDays)),
				Facts: []Fact{
					{"Магазин", m.Store.Name},
					{"Месяц", label},
					{"Дней сверено", format.Days(m.CommonDays)},
					{"Дней с расхождением", format.Days(m.MismatchDays)},
					{"Выручка по кассе ОФД за эти дни", format.Rubles(m.RegisterKopecks)},
					{"Продажи по базе за эти дни", format.Rubles(m.SalesKopecks)},
					{"Итоговая разница", side},
					{"Сумма расхождений по дням", format.Rubles(m.AbsDiffKopecks)},
					{"Что считается главным", "выручка по кассе ОФД, расхождение не скрывается"},
					{"Порог расхождения дня", fmt.Sprintf("от %d%% выручки кассы за день и не меньше %s", salesrecon.RegisterDayPercent, format.Rubles(salesrecon.RegisterDayKopecks))},
				},
				amount: m.AbsDiffKopecks,
			})
		}
	}
	return out, nil
}

// registerChecks — строка «Качества данных» по сверке кассы с продажами: одна на клиента.
func registerChecks(ctx context.Context, tx *gorm.DB, id uuid.UUID) ([]Check, error) {
	months, bound, err := compareRegisters(ctx, tx, id)
	if err != nil || !bound {
		return nil, err
	}
	c := Check{ID: "register_recon", Label: "Касса ОФД и продажи магазинов"}
	common, diffs := 0, 0
	for _, m := range months {
		common += m.CommonDays
		diffs += m.MismatchDays
	}
	if common == 0 {
		c.Result, c.Detail = "not_run", "Сверка не проводилась: нет дней, у которых есть и смена связанной кассы, и продажи базы"
		return []Check{c}, nil
	}
	c.Result = "ok"
	if diffs > 0 {
		c.Result = "issues"
	}
	c.Detail = fmt.Sprintf("Сверено дней: %d, расхождений: %d", common, diffs)
	return []Check{c}, nil
}
