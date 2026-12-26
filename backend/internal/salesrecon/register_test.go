package salesrecon_test

import (
	"reflect"
	"testing"
	"time"

	"assistant-backend/internal/salesrecon"
)

func rd(m time.Month, day int) time.Time { return time.Date(2026, m, day, 0, 0, 0, 0, time.UTC) }

// Порог дня: разница не меньше 1% выручки по кассе и не меньше 1 000 ₽, оба условия сразу.
func TestRegisterDayMismatchNeedsBothThresholds(t *testing.T) {
	for name, c := range map[string]struct {
		register, sales int64
		want            bool
	}{
		"ровно 1 000 ₽ и больше 1%":              {5_000_000, 5_100_000, true},
		"на копейку меньше 1 000 ₽":              {5_000_000, 5_099_999, false},
		"1 000 ₽ при выручке 200 000 ₽ это 0,5%": {20_000_000, 20_100_000, false},
		"ровно 1% и больше 1 000 ₽":              {20_000_000, 20_200_000, true},
		"на копейку меньше 1%":                   {20_000_000, 20_199_999, false},
		"сторона не важна: касса больше":         {5_100_000, 5_000_000, true},
		"касса ноль, продажи есть":               {0, 100_000, true},
		"продажи ноль, касса есть":               {100_000, 0, true},
		"обе ноль": {0, 0, false},
		"совпали":  {123_456, 123_456, false},
	} {
		if got := salesrecon.RegisterDayMismatch(c.register, c.sales); got != c.want {
			t.Errorf("%s: %d против %d даёт %v", name, c.register, c.sales, got)
		}
	}
}

func TestCompareRegisterCountsOnlyCommonDaysAndSplitsByMonth(t *testing.T) {
	register := map[time.Time]int64{
		rd(time.January, 30): 5_000_000, // совпадает
		rd(time.January, 31): 5_000_000, // касса больше на 2 000 ₽
		rd(time.February, 1): 5_000_000, // продаж за день нет: покрытие, не расхождение
		rd(time.February, 2): 0,         // касса 0, продажи 1 500 ₽
		rd(time.February, 3): 4_000_000, // касса меньше на 1 000 ₽ (25%)
	}
	sales := map[time.Time]int64{
		rd(time.January, 29): 9_999_999, // кассы за день нет: покрытие, не расхождение
		rd(time.January, 30): 5_000_000,
		rd(time.January, 31): 4_800_000,
		rd(time.February, 2): 150_000,
		rd(time.February, 3): 4_100_000,
	}
	got := salesrecon.CompareRegister(register, sales)
	want := []salesrecon.RegisterMonth{
		{Month: "2026-01", CommonDays: 2, MismatchDays: 1, RegisterKopecks: 5_000_000, SalesKopecks: 4_800_000, DiffKopecks: 200_000, AbsDiffKopecks: 200_000},
		{Month: "2026-02", CommonDays: 2, MismatchDays: 2, RegisterKopecks: 4_000_000, SalesKopecks: 4_250_000, DiffKopecks: -250_000, AbsDiffKopecks: 250_000},
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("месяцы:\n%+v\nнужно\n%+v", got, want)
	}
}

func TestCompareRegisterKeepsTheSignPerDayAndSumsModuli(t *testing.T) {
	register := map[time.Time]int64{rd(time.March, 1): 5_000_000, rd(time.March, 2): 5_000_000}
	sales := map[time.Time]int64{rd(time.March, 1): 4_800_000, rd(time.March, 2): 5_200_000}
	m := salesrecon.CompareRegister(register, sales)
	if len(m) != 1 || m[0].MismatchDays != 2 || m[0].DiffKopecks != 0 || m[0].AbsDiffKopecks != 400_000 {
		t.Errorf("противоположные разницы гасятся в знаке, но не в модулях: %+v", m)
	}
}

func TestCompareRegisterOfNothingIsEmptyAndMonthsAreAscending(t *testing.T) {
	if got := salesrecon.CompareRegister(nil, nil); len(got) != 0 {
		t.Errorf("пусто: %+v", got)
	}
	if got := salesrecon.CompareRegister(map[time.Time]int64{rd(time.May, 1): 1}, map[time.Time]int64{rd(time.June, 1): 1}); len(got) != 0 {
		t.Errorf("общих дней нет: %+v", got)
	}
	register := map[time.Time]int64{rd(time.April, 1): 1, rd(time.March, 1): 1, rd(time.May, 1): 1}
	got := salesrecon.CompareRegister(register, register)
	if len(got) != 3 || got[0].Month != "2026-03" || got[1].Month != "2026-04" || got[2].Month != "2026-05" {
		t.Errorf("по возрастанию: %+v", got)
	}
}
