package salesrecon

import (
	"sort"
	"time"
)

// Пороги сверки «касса ОФД против продаж магазина» по дням (решение владельца 2026-12-26, docs/design/shift-revenue.md, раздел 8, п. 5): день считается
// расхождением, когда разница не меньше 1% выручки по кассе этого дня И не меньше 1 000 ₽ (оба условия сразу). Базой процента взята выручка по кассе:
// при расхождении приоритет у ОФД (multi-source.md, решение 1). Меняются здесь и в документах одновременно.
const (
	RegisterDayPercent       = 1
	RegisterDayKopecks int64 = 100_000
)

// RegisterMonth — итог сверки магазина за месяц по дням, у которых есть и смена связанной кассы, и продажи базы. Дни, где есть только одно из двух, сюда
// не попадают: это вопрос покрытия данных, а не расхождение.
type RegisterMonth struct {
	Month string
	// CommonDays — дни с обеими выручками; MismatchDays — из них расходящиеся по порогу.
	CommonDays, MismatchDays int
	// RegisterKopecks и SalesKopecks — суммы по расходящимся дням; DiffKopecks — касса минус продажи по ним же (знак показывает сторону),
	// AbsDiffKopecks — сумма модулей разниц этих дней.
	RegisterKopecks, SalesKopecks int64
	DiffKopecks, AbsDiffKopecks   int64
}

// RegisterDayMismatch — расходятся ли выручка кассы и продажи одного дня по порогам.
func RegisterDayMismatch(register, sales int64) bool {
	diff := abs(register - sales)
	return diff >= RegisterDayKopecks && diff*100 >= register*RegisterDayPercent
}

// CompareRegister сравнивает по дням выручку кассы и продажи магазина и возвращает месяцы, в которых есть хотя бы один общий день, по возрастанию.
// Присутствие дня в карте (в том числе с нулём) означает, что данные за день есть.
func CompareRegister(register, sales map[time.Time]int64) []RegisterMonth {
	by := map[string]*RegisterMonth{}
	for d, r := range register {
		s, ok := sales[d]
		if !ok {
			continue
		}
		key := dayOf(d).Format("2006-01")
		m := by[key]
		if m == nil {
			m = &RegisterMonth{Month: key}
			by[key] = m
		}
		m.CommonDays++
		if !RegisterDayMismatch(r, s) {
			continue
		}
		m.MismatchDays++
		m.RegisterKopecks += r
		m.SalesKopecks += s
		m.DiffKopecks += r - s
		m.AbsDiffKopecks += abs(r - s)
	}
	out := make([]RegisterMonth, 0, len(by))
	for _, m := range by {
		out = append(out, *m)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Month < out[j].Month })
	return out
}
