package demodata

import (
	"sort"
	"strings"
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
	// Receivables — список должников по шести корзинам «Кто должен» (метрика receivables_debtors), в порядке показа.
	Receivables []ChartReferenceBucket       `json:"receivables"`
	Debts       map[string]DebtSideReference `json:"debts"`
}

// ChartReferenceDebtor — должник корзины: все его долги корзины сложены. Срок — самый ранний, просрочка — наибольшая; у корзины
// без срока оба пусты.
type ChartReferenceDebtor struct {
	Name          string  `json:"name"`
	AmountKopecks int64   `json:"amount_kopecks"`
	DueDate       *string `json:"due_date"`
	DaysOverdue   *int    `json:"days_overdue"`
}

// ChartReferenceBucket — корзина дебиторки: итог, число долгов и должников, первые refDebtorsTop должников и остаток.
type ChartReferenceBucket struct {
	Key          string                 `json:"key"`
	TotalKopecks int64                  `json:"total_kopecks"`
	DebtsCount   int                    `json:"debts_count"`
	DebtorsCount int                    `json:"debtors_count"`
	Items        []ChartReferenceDebtor `json:"items"`
	MoreCount    int                    `json:"more_count"`
	MoreKopecks  int64                  `json:"more_kopecks"`
}

// refDebtorsTop — сколько должников показывается строками (как DebtorsTop в пакете reports; здесь число записано отдельно,
// пакет reports эталон не импортирует).
const refDebtorsTop = 20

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
	ref.Receivables = referenceDebtors(ds, asOf)
	ref.Debts = referenceDebts(ds, asOf)
	return ref
}

// referenceDebtors считает корзины и должников прямо по строкам генератора: дни просрочки — разница календарных дат, корзины —
// 0 и меньше, 1–30, 31–60, больше 60, без срока. Правила записаны здесь заново, а не взяты из пакета reports.
func referenceDebtors(ds Dataset, asOf time.Time) []ChartReferenceBucket {
	keys := []string{"current", "overdue_1_30", "overdue_31_60", "overdue_60_plus", "no_due_date", "unknown"}
	type agg struct {
		amount int64
		due    *time.Time
		days   int
		hasDue bool
	}
	type bucket struct {
		total  int64
		debts  int
		byName map[string]*agg
	}
	buckets := map[string]*bucket{}
	for _, k := range keys {
		buckets[k] = &bucket{byName: map[string]*agg{}}
	}
	for _, r := range ds.Receivables {
		key, days := "no_due_date", 0
		if r.DueDate != nil {
			days = int(asOf.Sub(*r.DueDate).Hours() / 24)
			switch {
			case days <= 0:
				key, days = "current", 0
			case days <= 30:
				key = "overdue_1_30"
			case days <= 60:
				key = "overdue_31_60"
			default:
				key = "overdue_60_plus"
			}
		}
		b := buckets[key]
		b.total += r.AmountKopecks
		b.debts++
		name := strings.Join(strings.Fields(r.CounterpartyName), " ")
		a := b.byName[name]
		if a == nil {
			a = &agg{}
			b.byName[name] = a
		}
		a.amount += r.AmountKopecks
		if r.DueDate != nil {
			if !a.hasDue || r.DueDate.Before(*a.due) {
				a.due = r.DueDate
			}
			a.days = max(a.days, days)
			a.hasDue = true
		}
	}

	out := make([]ChartReferenceBucket, 0, len(keys))
	for _, k := range keys {
		b := buckets[k]
		names := make([]string, 0, len(b.byName))
		for n := range b.byName {
			names = append(names, n)
		}
		sort.Slice(names, func(i, j int) bool {
			x, y := b.byName[names[i]], b.byName[names[j]]
			if x.amount != y.amount {
				return x.amount > y.amount
			}
			if x.days != y.days {
				return x.days > y.days
			}
			return names[i] < names[j]
		})
		cb := ChartReferenceBucket{Key: k, TotalKopecks: b.total, DebtsCount: b.debts, DebtorsCount: len(names), Items: []ChartReferenceDebtor{}}
		for i, n := range names {
			a := b.byName[n]
			if i >= refDebtorsTop {
				cb.MoreCount++
				cb.MoreKopecks += a.amount
				continue
			}
			d := ChartReferenceDebtor{Name: n, AmountKopecks: a.amount}
			if a.hasDue {
				due, days := a.due.Format("2006-01-02"), a.days
				d.DueDate, d.DaysOverdue = &due, &days
			}
			cb.Items = append(cb.Items, d)
		}
		out = append(out, cb)
	}
	return out
}
