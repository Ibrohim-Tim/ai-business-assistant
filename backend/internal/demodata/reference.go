package demodata

import (
	"sort"
	"time"
)

// ChartReference — эталонные значения графиков «Деньги на счёте» и «Доходы и расходы» для демо-датасета, посчитанные
// прямо по строкам генератора, без SQL и без пакета reports. Нужны живой проверке `run_all.sh` (cmd/chartref): ответ
// `/v1/charts/series` демо-клиента сверяется с этими числами, а не с самим собой.
type ChartReference struct {
	AsOf     string               `json:"as_of"`
	DataFrom string               `json:"data_from"`
	Balance  []ChartReferenceBal  `json:"balance"`
	Cashflow []ChartReferenceFlow `json:"cashflow"`
}

// ChartReferenceBal — остаток на последний снимок месяца и дата этого снимка.
type ChartReferenceBal struct {
	Key          string `json:"key"`
	Date         string `json:"date"`
	ValueKopecks int64  `json:"value_kopecks"`
	Partial      bool   `json:"partial"`
}

// ChartReferenceFlow — доходы, расходы и прибыль месяца (для неполного месяца — по as_of включительно).
type ChartReferenceFlow struct {
	Key            string `json:"key"`
	IncomeKopecks  int64  `json:"income_kopecks"`
	ExpenseKopecks int64  `json:"expense_kopecks"`
	ProfitKopecks  int64  `json:"profit_kopecks"`
	Partial        bool   `json:"partial"`
}

// ChartReferenceFor считает эталон для months последних месяцев, заканчивающихся месяцем asOf (as_of — последний снимок).
func ChartReferenceFor(ds Dataset, months int) ChartReference {
	asOf, dataFrom := ds.Balances[0].Date, ds.Balances[0].Date
	for _, b := range ds.Balances {
		if b.Date.After(asOf) {
			asOf = b.Date
		}
		if b.Date.Before(dataFrom) {
			dataFrom = b.Date
		}
	}
	ref := ChartReference{AsOf: asOf.Format("2006-01-02"), DataFrom: dataFrom.Format("2006-01-02")}

	// месяцы по возрастанию, последний — месяц asOf
	first := time.Date(asOf.Year(), asOf.Month(), 1, 0, 0, 0, 0, time.UTC)
	for i := months - 1; i >= 0; i-- {
		start := first.AddDate(0, -i, 0)
		end := time.Date(start.Year(), start.Month()+1, 0, 0, 0, 0, 0, time.UTC)
		partial := end.After(asOf)
		if partial {
			end = asOf
		}
		key := start.Format("2006-01")

		// остаток: снимок с наибольшей датой внутри месяца
		var snaps []int
		for j, b := range ds.Balances {
			if !b.Date.Before(start) && !b.Date.After(end) {
				snaps = append(snaps, j)
			}
		}
		if len(snaps) > 0 {
			sort.Slice(snaps, func(a, b int) bool { return ds.Balances[snaps[a]].Date.Before(ds.Balances[snaps[b]].Date) })
			last := ds.Balances[snaps[len(snaps)-1]]
			ref.Balance = append(ref.Balance, ChartReferenceBal{
				Key: key, Date: last.Date.Format("2006-01-02"), ValueKopecks: last.BalanceKopecks, Partial: partial,
			})
		}

		var income, expense int64
		for _, r := range ds.Incomes {
			if !r.Date.Before(start) && !r.Date.After(end) {
				income += r.AmountKopecks
			}
		}
		for _, r := range ds.Expenses {
			if !r.Date.Before(start) && !r.Date.After(end) {
				expense += r.AmountKopecks
			}
		}
		ref.Cashflow = append(ref.Cashflow, ChartReferenceFlow{
			Key: key, IncomeKopecks: income, ExpenseKopecks: expense, ProfitKopecks: income - expense, Partial: partial,
		})
	}
	return ref
}
