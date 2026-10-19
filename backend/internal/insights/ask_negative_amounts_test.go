package insights

import (
	"context"
	"fmt"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

// Суммы расходов в БД могут быть отрицательными (возвраты), ограничения на колонке нет. Итог периода тогда
// бывает нулевым или отрицательным при положительных статьях; деление на такой итог («Прочее» считает долю)
// не должно ни паниковать, ни давать долю от нулевого или отрицательного итога.

// noPanic выполняет fn и превращает панику в ошибку теста: падение одного случая не должно рвать весь пакет.
func noPanic(t *testing.T, label string, fn func()) {
	t.Helper()
	defer func() {
		if r := recover(); r != nil {
			t.Errorf("%s: паника: %v", label, r)
		}
	}()
	fn()
}

func TestExpensesOtherShareIsNeverBuiltWithoutPositiveTotal(t *testing.T) {
	for _, c := range []struct {
		name  string
		cats  []reports.ExpenseCategory
		total int64
		want  bool // ожидается ли находка «Прочее»
	}{
		{"итог 0: возврат гасит остальное", []reports.ExpenseCategory{cat("Прочее", 10_000_000, 0), cat("Аренда", 5_000_000, 0), cat("Возврат", -15_000_000, 0)}, 0, false},
		{"итог отрицательный", []reports.ExpenseCategory{cat("Прочее", 10_000_000, 0), cat("Аренда", 5_000_000, 0), cat("Возврат", -30_000_000, 0)}, -15_000_000, false},
		{"итог положительный (контроль)", []reports.ExpenseCategory{cat("Прочее", 30_000_000, 0), cat("Аренда", 70_000_000, 0)}, 100_000_000, true},
	} {
		noPanic(t, c.name, func() {
			got := otherShareFinding(reports.ExpensesReport{Categories: c.cats}, c.total)
			if (len(got) == 1) != c.want {
				t.Errorf("%s: находок «Прочее» %d, ожидалась %v", c.name, len(got), c.want)
			}
		})
	}

	// Итог 0 в ответе /ask: ветка «база неполна» (данные с 10 июля) считает «Прочее» от нулевого итога.
	refunds := []reports.ExpenseCategory{cat("Прочее", 10_000_000, 0), cat("Аренда", 5_000_000, 0), cat("Возврат", -15_000_000, 0)}
	noPanic(t, "ветка «база неполна», итог 0", func() {
		txCaptureLog(t)
		a, err := NewNarrator(nil).Ask(context.Background(), dfComplete(dfPtr(2026, time.July, 10), refunds...), uuid.New(), ReportExpenses, "last_month", time.Second)
		if err != nil {
			t.Fatalf("ошибка: %v", err)
		}
		for _, k := range exKinds(a) {
			if k == "expenses_other_share" {
				t.Errorf("при нулевом итоге построена находка «Прочее»: %q", exKinds(a))
			}
		}
	})
}

// Сетка: три статьи с суммами из {−3,−2,−1,0,1,2} млн коп. во всех ветках ответа по расходам (отрицательный итог
// при двух положительных статьях возможен). Ни паники, ни ошибки, от одной до трёх находок, а при итоге не больше
// нуля находки «Прочее» нет. Контроль: во всех ветках, где «Прочее» вообще строится, оно хоть раз встретилось
// (иначе проверка «Прочее нет при итоге не больше нуля» ничего бы не доказывала).
func TestExpensesNegativeAmountGrid(t *testing.T) {
	amounts := []int64{-3_000_000, -2_000_000, -1_000_000, 0, 1_000_000, 2_000_000}
	names := [3]string{"Прочее", "Аренда", "Налоги"}
	august := []reports.ExpenseCategory{cat("Прочее", 1_000_000, 0), cat("Аренда", 1_000_000, 0), cat("Налоги", 1_000_000, 0)}
	old := dfPtr(2020, time.January, 1)

	type scenario struct {
		name   string
		period string
		prev   int64 // сумма «прошлого периода» у каждой статьи (0 — база пуста)
		share  bool  // строится ли в этой ветке «Прочее» вообще
		build  func(cats []reports.ExpenseCategory) *exFake
	}
	scenarios := []scenario{
		{"обычный путь", "last_month", 1_000_000, true, func(c []reports.ExpenseCategory) *exFake { return dfComplete(old, c...) }},
		{"период неполный", "this_month", 0, true, func(c []reports.ExpenseCategory) *exFake { return dfPartial(old, c, august) }},
		{"база неполна", "last_month", 1_000_000, true, func(c []reports.ExpenseCategory) *exFake { return dfComplete(dfPtr(2026, time.July, 10), c...) }},
		{"база до данных", "last_month", 1_000_000, true, func(c []reports.ExpenseCategory) *exFake { return dfComplete(dfPtr(2026, time.August, 1), c...) }},
		{"база пуста", "last_month", 0, true, func(c []reports.ExpenseCategory) *exFake { return dfComplete(old, c...) }},
		{"начало данных неизвестно", "last_month", 1_000_000, false, func(c []reports.ExpenseCategory) *exFake { return dfComplete(nil, c...) }},
	}
	txCaptureLog(t)
	seenShare := map[string]int{}
	for _, sc := range scenarios {
		for _, a0 := range amounts {
			for _, a1 := range amounts {
				for _, a2 := range amounts {
					cur := [3]int64{a0, a1, a2}
					var cats []reports.ExpenseCategory
					var total int64
					for i, v := range cur {
						cats = append(cats, cat(names[i], v, sc.prev))
						total += v
					}
					label := fmt.Sprintf("%s, суммы статей %d/%d/%d млн коп.", sc.name, a0/1_000_000, a1/1_000_000, a2/1_000_000)
					noPanic(t, label, func() {
						a, err := NewNarrator(nil).Ask(context.Background(), sc.build(cats), uuid.New(), ReportExpenses, sc.period, time.Second)
						if err != nil {
							t.Errorf("%s: ошибка %v", label, err)
							return
						}
						if n := len(a.Findings); n < 1 || n > 3 {
							t.Errorf("%s: находок %d, ожидалось от 1 до 3", label, n)
						}
						for _, k := range exKinds(a) {
							if k != "expenses_other_share" {
								continue
							}
							seenShare[sc.name]++
							if total <= 0 {
								t.Errorf("%s: итог %d, а «Прочее» построено", label, total)
							}
						}
					})
				}
			}
		}
	}
	for _, sc := range scenarios {
		if sc.share && seenShare[sc.name] == 0 {
			t.Errorf("%s: «Прочее» не встретилось ни разу, проверка при итоге не больше нуля ничего не доказывает", sc.name)
		}
	}
}
