package demodata

import (
	"sort"
	"time"
)

// DebtSideReference describes the current synthetic dataset. Its documents have
// contractual due dates and no document dates or monthly snapshots.
type DebtSideReference struct {
	Total        int64                `json:"total"`
	Overdue      int64                `json:"overdue"`
	OverdueCount int                  `json:"overdue_count"`
	Buckets      []DebtAgeReference   `json:"buckets"`
	Items        []DebtItemReference  `json:"items"`
	History      []DebtMonthReference `json:"history"`
}

type DebtAgeReference struct {
	Key    string `json:"key"`
	Amount int64  `json:"amount"`
	Count  int    `json:"count"`
}

type DebtItemReference struct {
	Name        string `json:"name"`
	Amount      int64  `json:"amount"`
	Due         string `json:"due"`
	DaysOverdue int    `json:"days_overdue"`
	Age         int    `json:"age"`
}

type DebtMonthReference struct {
	Month  string `json:"month"`
	Amount int64  `json:"amount"`
}

func referenceDebts(ds Dataset, asOf time.Time) map[string]DebtSideReference {
	sides := map[string][]DebtItemReference{"customers": {}, "suppliers": {}}
	add := func(side, name string, amount int64, due time.Time) {
		delta := int(asOf.Sub(due) / (24 * time.Hour))
		// Demo rows have no document date. The agreed fallback is due date
		// minus the default 14 calendar days, with future ages set to zero.
		sides[side] = append(sides[side], DebtItemReference{
			Name: name, Amount: amount, Due: due.Format("2006-01-02"),
			DaysOverdue: max(delta, 0), Age: max(delta+14, 0),
		})
	}
	for _, r := range ds.Receivables {
		add("customers", r.CounterpartyName, r.AmountKopecks, *r.DueDate)
	}
	for _, r := range ds.Payables {
		add("suppliers", r.CounterpartyName, r.AmountKopecks, *r.DueDate)
	}
	out := make(map[string]DebtSideReference, len(sides))
	for side, items := range sides {
		sort.Slice(items, func(i, j int) bool {
			if items[i].Amount != items[j].Amount {
				return items[i].Amount > items[j].Amount
			}
			return items[i].Name < items[j].Name
		})
		ref := DebtSideReference{
			Items: items, History: []DebtMonthReference{},
			Buckets: []DebtAgeReference{
				{Key: "0_30"}, {Key: "31_60"}, {Key: "61_90"},
				{Key: "91_180"}, {Key: "181_365"}, {Key: "365_plus"},
			},
		}
		// There is one open synthetic invoice per counterparty.
		for _, item := range items {
			ref.Total += item.Amount
			if item.DaysOverdue > 0 {
				ref.Overdue += item.Amount
				ref.OverdueCount++
			}
			index := sort.SearchInts([]int{30, 60, 90, 180, 365}, item.Age)
			ref.Buckets[index].Amount += item.Amount
			ref.Buckets[index].Count++
		}
		out[side] = ref
	}
	return out
}
