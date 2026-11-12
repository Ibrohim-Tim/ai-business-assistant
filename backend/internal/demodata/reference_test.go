package demodata

import "testing"

// Эталон графиков сам привязан к известным числам демо-датасета (они же в TestBalanceDemoDataset и в макете «Графики»), а
// не только к согласию с SQL-запросами пакета reports.
func TestChartReferenceAnchors(t *testing.T) {
	ref := ChartReferenceFor(Generate(), 6)
	if ref.AsOf != "2026-09-29" || ref.DataFrom != "2024-12-01" {
		t.Fatalf("as_of %s, data_from %s", ref.AsOf, ref.DataFrom)
	}
	if len(ref.Balance) != 6 || len(ref.Cashflow) != 6 {
		t.Fatalf("точек: остаток %d, поток %d", len(ref.Balance), len(ref.Cashflow))
	}
	last := ref.Balance[5]
	if last.Key != "2026-09" || last.Date != "2026-09-29" || last.ValueKopecks != 152_948_200 || !last.Partial {
		t.Errorf("остаток на сегодня: %+v", last)
	}
	if ref.Balance[4].Key != "2026-08" || ref.Balance[4].Date != "2026-08-31" || ref.Balance[4].ValueKopecks != 162_106_800 || ref.Balance[4].Partial {
		t.Errorf("остаток на конец августа: %+v", ref.Balance[4])
	}
	aug := ref.Cashflow[4]
	if aug.Key != "2026-08" || aug.IncomeKopecks != 250_200_000 || aug.ExpenseKopecks != 215_895_200 || aug.ProfitKopecks != 34_304_800 || aug.Partial {
		t.Errorf("август: %+v", aug)
	}
	for _, c := range ref.Cashflow {
		if c.ProfitKopecks != c.IncomeKopecks-c.ExpenseKopecks {
			t.Errorf("%s: прибыль %d ≠ доходы − расходы", c.Key, c.ProfitKopecks)
		}
	}
	// 24 месяца: месяцы до первого снимка остаются без остатка (в эталоне их нет), поток считается по операциям
	long := ChartReferenceFor(Generate(), 24)
	if len(long.Balance) != 22 || len(long.Cashflow) != 24 || long.Balance[0].Key != "2024-12" {
		t.Errorf("24 месяца: остаток %d точек с %s, поток %d", len(long.Balance), long.Balance[0].Key, len(long.Cashflow))
	}
}
