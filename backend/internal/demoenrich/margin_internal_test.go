package demoenrich

import (
	"testing"
	"time"

	"assistant-backend/internal/margin"
)

var testDay = time.Date(2026, 3, 14, 0, 0, 0, 0, time.UTC)

func TestDemoLinesSumToTheRevenueOfTheDayExactly(t *testing.T) {
	for _, rev := range []int64{1, 2, 7, 99, 100, 12_345, 1_000_001, 987_654_321, 5_000_000_000} {
		for idx, code := range []string{"S1", "S2", "S3", "S4", "S9"} {
			var sum int64
			lines := demoLines(idx, code, testDay, rev)
			if len(lines) < 5 || len(lines) > 8 {
				t.Errorf("выручка %d, магазин %s: строк %d (ожидалось 5–8)", rev, code, len(lines))
			}
			for _, l := range lines {
				sum += l.RevenueKopecks
			}
			if sum != rev {
				t.Errorf("выручка %d, магазин %s: сумма строк %d", rev, code, sum)
			}
		}
	}
}

func TestDemoLinesOfAZeroOrNegativeDayStayOneLine(t *testing.T) {
	for _, rev := range []int64{0, -500, -123_456} {
		lines := demoLines(0, "S1", testDay, rev)
		if len(lines) != 1 || lines[0].RevenueKopecks != rev {
			t.Errorf("выручка %d: %+v", rev, lines)
		}
		if rev < 0 && lines[0].CostKopecks > 0 {
			t.Errorf("возврат должен иметь неположительную себестоимость: %+v", lines[0])
		}
	}
}

func TestDemoLinesAreDeterministicAndDependOnTheStoreAndTheDay(t *testing.T) {
	a := demoLines(1, "S2", testDay, 5_000_000)
	b := demoLines(1, "S2", testDay, 5_000_000)
	if len(a) != len(b) {
		t.Fatal("разное число строк при одинаковых входах")
	}
	for i := range a {
		if a[i] != b[i] {
			t.Errorf("строка %d: %+v и %+v", i, a[i], b[i])
		}
	}
	c := demoLines(1, "S2", testDay.AddDate(0, 0, 1), 5_000_000)
	d := demoLines(2, "S3", testDay, 5_000_000)
	same := func(x, y []margin.Line) bool {
		if len(x) != len(y) {
			return false
		}
		for i := range x {
			if x[i] != y[i] {
				return false
			}
		}
		return true
	}
	if same(a, c) || same(a, d) {
		t.Error("строки не зависят от дня и магазина")
	}
}

func TestCostShareFallsBackToTheLastStore(t *testing.T) {
	if costShare(0) != 46 || costShare(1) != 52 || costShare(2) != 58 || costShare(3) != 49 {
		t.Errorf("доли по магазинам: %d %d %d %d", costShare(0), costShare(1), costShare(2), costShare(3))
	}
	if costShare(4) != 49 || costShare(100) != 49 {
		t.Errorf("для остальных магазинов берётся последняя доля: %d %d", costShare(4), costShare(100))
	}
}

func TestSpecialLinesAreRareButPresentAcrossAYear(t *testing.T) {
	th := margin.Default()
	var noCost, loss, suspect, lines int
	for idx, code := range []string{"S1", "S2", "S3", "S4"} {
		for d := 0; d < 365; d++ {
			day := time.Date(2025, 1, 1, 0, 0, 0, 0, time.UTC).AddDate(0, 0, d)
			agg := th.Aggregate(demoLines(idx, code, day, 4_000_000))
			noCost += agg.NoCostLines
			loss += agg.LossLines
			suspect += agg.SuspectLines
			lines += agg.Lines
		}
	}
	if noCost == 0 || loss == 0 || suspect == 0 {
		t.Fatalf("за год у четырёх магазинов нет особых строк: без себестоимости %d, выше цены %d, ошибка %d", noCost, loss, suspect)
	}
	if noCost*100 > lines*5 || loss*100 > lines || suspect*100 > lines {
		t.Errorf("особых строк слишком много (из %d): %d, %d, %d", lines, noCost, loss, suspect)
	}
}
