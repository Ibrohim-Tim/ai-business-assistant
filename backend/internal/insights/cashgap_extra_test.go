package insights

import (
	"testing"

	"assistant-backend/internal/reports"
)

// Тесты, добавленные по итогам группы мутантов cashgap (cashgap.go до неё не мутировал никто).

// runCashGap возвращает самый низкий остаток на конец дня и тогда, когда он положителен: это контракт функции, хотя
// CashGap читает min, только когда разрыв есть.
func TestRunCashGapMinIsTheLowestEndOfDayBalanceEvenWhenPositive(t *testing.T) {
	var out, in [cashGapWindowDays + 1]int64
	out[3], in[5] = rub(60), rub(10)
	s := runCashGap(rub(100), &out, &in)
	if s.min != rub(40) || s.firstGap != -1 {
		t.Errorf("min %d, firstGap %d; ожидалось 4000 и -1 (остаток 100 → 40 в день 3 → 50 в день 5)", s.min, s.firstGap)
	}
	// самый низкий остаток в день 0
	out = [cashGapWindowDays + 1]int64{}
	in = [cashGapWindowDays + 1]int64{}
	out[0], in[1] = rub(30), rub(5)
	if s := runCashGap(rub(100), &out, &in); s.min != rub(70) {
		t.Errorf("минимум в день 0: %d, ожидалось 7000", s.min)
	}
	// минимум в последний день окна
	out = [cashGapWindowDays + 1]int64{}
	in = [cashGapWindowDays + 1]int64{}
	out[cashGapWindowDays] = rub(100)
	if s := runCashGap(rub(100), &out, &in); s.min != 0 || s.firstGap != -1 {
		t.Errorf("остаток ровно ноль в последний день: min %d, firstGap %d; ожидалось 0 и -1", s.min, s.firstGap)
	}
}

// Дебиторка без срока складывается: число и сумма в оговорке.
func TestCashGapSumsSeveralReceivablesWithoutDueDate(t *testing.T) {
	res := cgRun(rub(1000), nil, nil, []reports.ReceivableItem{cgReceivableNoDate(rub(7)), cgReceivableNoDate(rub(5)), cgReceivableNoDate(rub(1))})
	if len(res.Caveats) != 1 {
		t.Fatalf("оговорок %d, ожидалась одна: %+v", len(res.Caveats), res)
	}
	got := res.Caveats[0].Facts.(IncompleteCashGapFacts)
	if got.UndatedReceivablesCount != 3 || got.UndatedReceivablesKopecks != rub(13) {
		t.Errorf("дебиторка без срока: %d на %d, ожидалось 3 на 1300", got.UndatedReceivablesCount, got.UndatedReceivablesKopecks)
	}
}

// Дебиторка со сроком в последний день окна учитывается: платёж того же дня ею покрыт, разрыв остаётся только без дебиторки.
func TestCashGapReceivableOnTheLastWindowDayCoversTheSameDayPayment(t *testing.T) {
	res := cgRun(rub(10), []reports.PayableItem{cgPayable(rub(100), 30)}, nil, []reports.ReceivableItem{cgReceivable(rub(100), 30)})
	wantGap(t, "день 30", res, TierWithoutReceivables, -rub(90), 30, rub(100), 0)
	// за окном (день 31) поступление не учитывается
	res = cgRun(rub(10), []reports.PayableItem{cgPayable(rub(100), 30)}, nil, []reports.ReceivableItem{cgReceivable(rub(100), 31)})
	wantGap(t, "день 31", res, TierWithReceivables, -rub(90), 30, rub(100), 0) // поступление за окном не учтено: разрыв и «с дебиторкой»
}

// Факты флага целиком: остаток, платежи, поступления, минимум, дата, окно, пробелы данных.
func TestCashGapFlagFactsAreComplete(t *testing.T) {
	res := cgRun(rub(50),
		[]reports.PayableItem{cgPayable(rub(80), 5), cgPayableNoDate(rub(3))},
		[]reports.DeadlineItem{cgDeadline(nil, 9)},
		[]reports.ReceivableItem{cgReceivable(rub(20), 2), cgReceivableNoDate(rub(4))})
	facts := wantGap(t, "факты", res, TierWithReceivables, -rub(10), 5, rub(80), rub(20))
	want := CashGapFacts{
		WindowDays: 30, BalanceKopecks: rub(50), OutflowsKopecks: rub(80), InflowsKopecks: rub(20),
		MinBalanceKopecks: -rub(10), FirstGapDate: plus(5),
		Incomplete: IncompleteCashGapFacts{UnknownAmountDeadlines: 1, UndatedPayablesCount: 1, UndatedPayablesKopecks: rub(3), UndatedReceivablesCount: 1, UndatedReceivablesKopecks: rub(4)},
	}
	if facts != want {
		t.Errorf("факты флага:\n%+v\nожидалось:\n%+v", facts, want)
	}
}
