package import1c

import "testing"

func TestAccountFlowsForecastSources(t *testing.T) {
	input := book(
		ent{date: "2023-01-01", dt: "51", kt: "00", kop: 1_000},
		ent{date: "2023-01-08", dt: "50", kt: "90", kop: 2_000},
		ent{date: "2023-01-08", dt: "57", kt: "62", kop: 3_000},
		ent{date: "2023-01-09", dt: "51", kt: "57", kop: 3_000},
		ent{date: "2023-01-10", dt: "51", kt: "50", kop: 2_000},
		ent{date: "2023-01-10", dt: "70", kt: "51", kop: 500, doc: "Списание с расчетного счета, аванс"},
		ent{date: "2023-01-12", dt: "70", kt: "51", kop: 600, doc: "Списание с расчетного счета, окончательный расчёт"},
	)
	// The balancing opening code is deliberately excluded from forecast receipts.
	input[0].KtKind = KindOpening
	res, err := Run(input, testOpts)
	if err != nil {
		t.Fatal(err)
	}
	aliases := &Aliases{}
	rows := BuildRows(res, aliases)
	for day, amounts := range map[int][2]int64{1: {0, 0}, 8: {3000, 0}, 9: {0, 0}, 10: {2000, 500}, 12: {0, 600}} {
		r := rows.Balances[day-1]
		if *r.AccountReceiptsKopecks != amounts[0] || *r.AccountPaymentsKopecks != amounts[1] {
			t.Fatalf("day %d -> %+v", day, r)
		}
	}
	if len(rows.Expenses) != 2 || rows.Expenses[0].PayrollPart != "advance" || rows.Expenses[1].PayrollPart != "settlement" {
		t.Fatalf("payroll: %+v", rows.Expenses)
	}
}
