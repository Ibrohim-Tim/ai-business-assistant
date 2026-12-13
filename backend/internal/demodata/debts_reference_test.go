package demodata

import (
	"reflect"
	"testing"
)

func TestDebtsReference(t *testing.T) {
	ref := ChartReferenceFor(Generate(), 6).Debts
	customers, suppliers := ref["customers"], ref["suppliers"]
	if customers.Total != 180_000_000 || customers.Overdue != 92_000_000 ||
		customers.OverdueCount != 3 || len(customers.Items) != 6 {
		t.Fatalf("customer totals: %+v", customers)
	}
	if suppliers.Total != 86_500_000 || suppliers.Overdue != 0 ||
		suppliers.OverdueCount != 0 || len(suppliers.Items) != 5 {
		t.Fatalf("supplier totals: %+v", suppliers)
	}
	want := []DebtAgeReference{
		{"0_30", 97_500_000, 4}, {"31_60", 18_500_000, 1}, {"61_90", 64_000_000, 1},
		{"91_180", 0, 0}, {"181_365", 0, 0}, {"365_plus", 0, 0},
	}
	if !reflect.DeepEqual(customers.Buckets, want) ||
		suppliers.Buckets[0].Amount != suppliers.Total || suppliers.Buckets[0].Count != 5 {
		t.Fatal("incorrect age buckets")
	}
	selected := customers.Items[0]
	if selected.Name != "ООО «СтройАльянс»" || selected.Amount != 64_000_000 ||
		selected.Due != "2026-07-29" || selected.DaysOverdue != 62 || selected.Age != 76 ||
		len(customers.History) != 0 {
		t.Fatalf("incorrect card reference: %+v", selected)
	}
}
