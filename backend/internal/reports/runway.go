package reports

import "time"

const RunwayMonths = 3

type RunwayInputs struct {
	Days     int
	Expenses int64
	Profit   int64
}

func (r RunwayInputs) RunwayDays(balance int64) int {
	return int(max(balance, 0) * int64(r.Days) / r.Expenses)
}

// RunwayBasis selects consecutive, completed months and leaves the alert policy
// (falling balance, loss and warning thresholds) to the caller.
func RunwayBasis(profit ProfitReport) (RunwayInputs, bool) {
	var r RunwayInputs
	var newer time.Time
	count := 0
	for i := len(profit.Months) - 1; i >= 0 && count < RunwayMonths; i-- {
		m := profit.Months[i]
		if m.Partial {
			continue
		}
		if m.ProfitKopecks == nil || m.ExpenseKopecks == nil {
			break
		}
		start, err := time.Parse("2006-01", m.Key)
		if err != nil || !newer.IsZero() && !start.AddDate(0, 1, 0).Equal(newer) {
			break
		}
		end := start.AddDate(0, 1, 0)
		r.Days += DaysBetween(start, end)
		r.Expenses += *m.ExpenseKopecks
		r.Profit += *m.ProfitKopecks
		count++
		newer = start
	}
	return r, count == RunwayMonths && r.Expenses > 0
}
