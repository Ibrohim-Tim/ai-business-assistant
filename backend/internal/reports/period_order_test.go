package reports

import (
	"fmt"
	"testing"
	"time"
)

// У любого периода отчётов и у предыдущего периода From не позже To. На этом держится periodCoverage в
// insights: условия «весь период раньше data_from» (To < data_from) и «весь период не раньше data_from»
// (From >= data_from) при From <= To не пересекаются, поэтому порядок двух проверок значения не имеет.

func TestPeriodFromIsNeverAfterTo(t *testing.T) {
	asOfs := []time.Time{
		date(2026, time.January, 1),   // граница года, 1-е число
		date(2026, time.March, 1),     // 1-е число, прошлый месяц короче
		date(2026, time.March, 31),    // 31-е: в феврале такого числа нет
		date(2026, time.May, 31),      // 31-е, в апреле 30 дней
		date(2028, time.February, 29), // високосный год, последний день
		date(2028, time.March, 1),     // следом за 29 февраля
		date(2028, time.March, 30),    // 30-е при високосном феврале
		date(2026, time.December, 31), // последний день года
		date(2026, time.September, 29),
	}
	for _, asOf := range asOfs {
		// все виды ключей: пустой, this_month, last_month и каждый месяц за три года до as_of
		keys := []string{"", PeriodThisMonth, PeriodLastMonth}
		for m := date(asOf.Year()-3, asOf.Month(), 1); !m.After(asOf); m = m.AddDate(0, 1, 0) {
			keys = append(keys, m.Format("2006-01"))
		}
		for _, key := range keys {
			p, err := ParsePeriod(key, asOf)
			if err != nil {
				t.Fatalf("as_of %s, ключ %q: %v", asOf.Format("2006-01-02"), key, err)
			}
			label := fmt.Sprintf("as_of %s, ключ %q", asOf.Format("2006-01-02"), key)
			checkOrdered(t, label+", период", p)
			prev := p.Previous()
			checkOrdered(t, label+", предыдущий", prev)
			if !prev.To.Before(p.From) {
				t.Errorf("%s: предыдущий период (%s..%s) не заканчивается до начала периода (%s)",
					label, prev.From.Format("2006-01-02"), prev.To.Format("2006-01-02"), p.From.Format("2006-01-02"))
			}
			for i, m := range MonthsEndingAt(p, asOf, 6) {
				checkOrdered(t, fmt.Sprintf("%s, месяц ряда %d", label, i), m)
			}
		}
	}
}

// checkOrdered: From не позже To и в виде для JSON тоже; период целиком внутри одного месяца.
func checkOrdered(t *testing.T, label string, p Period) {
	t.Helper()
	if p.From.After(p.To) {
		t.Errorf("%s: From %s позже To %s", label, p.From.Format("2006-01-02"), p.To.Format("2006-01-02"))
	}
	if v := p.View(); v.From.Time().After(v.To.Time()) {
		t.Errorf("%s: в PeriodView From %s позже To %s", label, v.From.Time().Format("2006-01-02"), v.To.Time().Format("2006-01-02"))
	}
	if p.From.Day() != 1 || p.From.Month() != p.To.Month() || p.From.Year() != p.To.Year() {
		t.Errorf("%s: период %s..%s выходит за один календарный месяц или начинается не с 1-го", label,
			p.From.Format("2006-01-02"), p.To.Format("2006-01-02"))
	}
}
