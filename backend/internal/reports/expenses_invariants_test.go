package reports

import (
	"context"
	"testing"
	"time"

	"assistant-backend/internal/testutil"
)

// Итог периода равен сумме сумм статей, итог сравнения — сумме прошлых сумм статей, в том числе при возвратах
// и статьях только одного периода. На этом держится, что отрицательный итог означает отрицательную статью.
// Comparison.Period — месяц, непосредственно предшествующий Period.
func TestExpensesTotalsEqualSumOfCategories(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 15), 1_000)
	expense(t, db, c.ID, "Реклама", 100, date(2026, time.August, 10))
	expense(t, db, c.ID, "Реклама", -30, date(2026, time.August, 12)) // возврат в прошлом периоде
	expense(t, db, c.ID, "Аренда", 200, date(2026, time.July, 5))
	expense(t, db, c.ID, "Аренда", 250, date(2026, time.September, 2))
	expense(t, db, c.ID, "Возврат", -40, date(2026, time.September, 9)) // статья только с возвратом
	expense(t, db, c.ID, "Нетто ноль", 50, date(2026, time.September, 3))
	expense(t, db, c.ID, "Нетто ноль", -50, date(2026, time.September, 4))
	svc := &Service{DB: db}
	for _, key := range []string{"this_month", "last_month", "2026-08", "2026-07", "2026-01"} {
		r, err := svc.Expenses(context.Background(), c.ID, key)
		if err != nil {
			t.Fatalf("%s: %v", key, err)
		}
		if r.Period == nil || r.Comparison == nil || r.TotalKopecks == nil {
			t.Fatalf("%s: отчёт без периода, сравнения или итога: %+v", key, r)
		}
		var cur, prev int64
		for _, cat := range r.Categories {
			cur += cat.AmountKopecks
			prev += cat.PreviousAmountKopecks
		}
		if *r.TotalKopecks != cur || r.Comparison.TotalKopecks != prev {
			t.Errorf("%s: итог %d и итог сравнения %d, а сумма статей %d и %d", key, *r.TotalKopecks, r.Comparison.TotalKopecks, cur, prev)
		}
		month, err := time.Parse("2006-01", r.Period.Key)
		if err != nil {
			t.Fatalf("%s: ключ периода %q не разобран: %v", key, r.Period.Key, err)
		}
		if want := month.AddDate(0, -1, 0).Format("2006-01"); r.Comparison.Period.Key != want {
			t.Errorf("%s: период %s сравнивается с %s, ожидался месяц %s", key, r.Period.Key, r.Comparison.Period.Key, want)
		}
	}
}

// Previous() — месяц, непосредственно предшествующий периоду: ключ, первое число и конец в том же месяце, для
// всех видов ключей и граничных дат (граница года, високосный февраль, 31-е число).
func TestPreviousIsImmediatelyPrecedingMonth(t *testing.T) {
	asOfs := []time.Time{date(2026, time.January, 10), date(2026, time.March, 31), date(2028, time.March, 30),
		date(2026, time.September, 29), date(2026, time.December, 31)}
	for _, asOf := range asOfs {
		keys := []string{"", PeriodThisMonth, PeriodLastMonth}
		for m := date(asOf.Year()-3, asOf.Month(), 1); !m.After(asOf); m = m.AddDate(0, 1, 0) {
			keys = append(keys, m.Format("2006-01"))
		}
		for _, key := range keys {
			p, err := ParsePeriod(key, asOf)
			if err != nil {
				t.Fatalf("as_of %s, ключ %q: %v", asOf.Format("2006-01-02"), key, err)
			}
			month, err := time.Parse("2006-01", p.Key)
			if err != nil {
				t.Fatalf("as_of %s, ключ %q: ключ периода %q не разобран", asOf.Format("2006-01-02"), key, p.Key)
			}
			want := month.AddDate(0, -1, 0)
			prev := p.Previous()
			if prev.Key != want.Format("2006-01") || !prev.From.Equal(want) ||
				prev.To.Year() != want.Year() || prev.To.Month() != want.Month() {
				t.Errorf("as_of %s, ключ %q: предыдущий %s (%s..%s), ожидался месяц %s",
					asOf.Format("2006-01-02"), key, prev.Key, prev.From.Format("2006-01-02"), prev.To.Format("2006-01-02"), want.Format("2006-01"))
			}
		}
	}
}
