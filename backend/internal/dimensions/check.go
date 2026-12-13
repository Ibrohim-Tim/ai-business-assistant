package dimensions

import (
	"fmt"
	"time"
)

// Check verifies the invariants of a split against the real rows it was made from: the shares of every row add up to the row to the
// kopeck, no share belongs to a store that is closed (or not yet open) on the date of the row, no money goes to an employee outside
// the period of work, and every reference points to a known store, department or employee. The loader runs it in the same transaction
// as the write: a failed check rolls the load back.
func Check(res Result, incomes []IncomeRow, expenses []ExpenseRow) error {
	stores := map[string]Store{}
	for _, s := range res.Stores {
		stores[s.Code] = s
	}
	depts := map[string]Department{}
	for _, d := range res.Departments {
		depts[d.Code] = d
	}
	inRange := func(d time.Time, from time.Time, to *time.Time) bool {
		return !d.Before(from) && (to == nil || !d.After(*to))
	}
	inc := map[string]IncomeRow{}
	for _, r := range incomes {
		inc[r.Key] = r
	}
	sums := map[string]int64{}
	for _, sh := range res.IncomeShares {
		row, ok := inc[sh.Key]
		if !ok {
			return fmt.Errorf("доля дохода ссылается на неизвестную строку %s", sh.Key)
		}
		st, ok := stores[sh.Store]
		if !ok {
			return fmt.Errorf("доля дохода %s: неизвестный магазин %q", sh.Key, sh.Store)
		}
		if !inRange(row.Date, st.OpenedOn, st.ClosedOn) {
			return fmt.Errorf("доля дохода %s на %s у магазина %s вне его работы", sh.Key, row.Date.Format(time.DateOnly), st.Code)
		}
		sums[sh.Key] += sh.Amount
	}
	for _, r := range incomes {
		if sums[r.Key] != r.Amount {
			return fmt.Errorf("доходы %s: сумма долей %d, строка %d", r.Key, sums[r.Key], r.Amount)
		}
	}
	exp := map[string]ExpenseRow{}
	for _, r := range expenses {
		exp[r.Key] = r
	}
	sums = map[string]int64{}
	for _, sh := range res.ExpenseShares {
		row, ok := exp[sh.Key]
		if !ok {
			return fmt.Errorf("доля расхода ссылается на неизвестную строку %s", sh.Key)
		}
		d, ok := depts[sh.Dept]
		if !ok {
			return fmt.Errorf("доля расхода %s: неизвестный отдел %q", sh.Key, sh.Dept)
		}
		if sh.Store != d.StoreCode {
			return fmt.Errorf("доля расхода %s: магазин %q не совпадает с отделом %q", sh.Key, sh.Store, sh.Dept)
		}
		if sh.Store != "" {
			st, ok := stores[sh.Store]
			if !ok {
				return fmt.Errorf("доля расхода %s: неизвестный магазин %q", sh.Key, sh.Store)
			}
			if !inRange(row.Date, st.OpenedOn, st.ClosedOn) {
				return fmt.Errorf("доля расхода %s на %s у магазина %s вне его работы", sh.Key, row.Date.Format(time.DateOnly), st.Code)
			}
		}
		if sh.Employee >= 0 {
			if sh.Employee >= len(res.Employees) {
				return fmt.Errorf("доля расхода %s: неизвестный сотрудник %d", sh.Key, sh.Employee)
			}
			e := res.Employees[sh.Employee]
			if e.DeptCode != sh.Dept || !inRange(row.Date, e.HiredOn, e.FiredOn) {
				return fmt.Errorf("доля расхода %s на %s у сотрудника %d вне его работы или отдела", sh.Key, row.Date.Format(time.DateOnly), sh.Employee)
			}
		}
		sums[sh.Key] += sh.Amount
	}
	for _, r := range expenses {
		if sums[r.Key] != r.Amount {
			return fmt.Errorf("расходы %s: сумма долей %d, строка %d", r.Key, sums[r.Key], r.Amount)
		}
	}
	return nil
}
