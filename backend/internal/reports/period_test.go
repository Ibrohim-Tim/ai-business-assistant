package reports

import (
	"encoding/json"
	"errors"
	"reflect"
	"testing"
	"time"
)

func TestParsePeriodValid(t *testing.T) {
	cases := []struct {
		name    string
		raw     string
		asOf    time.Time
		key     string
		from    time.Time
		to      time.Time
		partial bool
	}{
		{"пусто = текущий месяц", "", date(2026, time.September, 29), "2026-09", date(2026, time.September, 1), date(2026, time.September, 29), true},
		{"this_month", "this_month", date(2026, time.September, 29), "2026-09", date(2026, time.September, 1), date(2026, time.September, 29), true},
		{"last_month", "last_month", date(2026, time.September, 29), "2026-08", date(2026, time.August, 1), date(2026, time.August, 31), false},
		{"конкретный прошлый месяц", "2026-07", date(2026, time.September, 29), "2026-07", date(2026, time.July, 1), date(2026, time.July, 31), false},
		{"YYYY-MM текущего месяца = this_month", "2026-09", date(2026, time.September, 29), "2026-09", date(2026, time.September, 1), date(2026, time.September, 29), true},
		{"последний день месяца — уже не partial", "this_month", date(2026, time.September, 30), "2026-09", date(2026, time.September, 1), date(2026, time.September, 30), false},
		{"last_month через границу года", "last_month", date(2026, time.January, 15), "2025-12", date(2025, time.December, 1), date(2025, time.December, 31), false},
		{"високосный февраль", "2028-02", date(2028, time.September, 1), "2028-02", date(2028, time.February, 1), date(2028, time.February, 29), false},
		{"время в as_of отбрасывается", "this_month", time.Date(2026, time.September, 29, 23, 59, 0, 0, time.UTC), "2026-09", date(2026, time.September, 1), date(2026, time.September, 29), true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, err := ParsePeriod(tc.raw, tc.asOf)
			if err != nil {
				t.Fatalf("неожиданная ошибка: %v", err)
			}
			if got.Key != tc.key || !got.From.Equal(tc.from) || !got.To.Equal(tc.to) || got.Partial != tc.partial {
				t.Fatalf("получено %+v, ожидалось key=%s %v…%v partial=%v", got, tc.key, tc.from, tc.to, tc.partial)
			}
		})
	}
}

func TestParsePeriodInvalid(t *testing.T) {
	asOf := date(2026, time.September, 29)
	for _, raw := range []string{
		"2026-10",     // будущий месяц
		"2027-01",     // будущий год
		"2026-13",     // нет такого месяца
		"2026-9",      // без ведущего нуля
		"09-2026",     // другой порядок
		"garbage",     //
		" 2026-09",    // пробел
		"2026-09-01",  // дата, а не месяц
		"1999-12",     // раньше допустимого года
		"THIS_MONTH",  // регистр значим
		"last-month",  //
		"this_month ", //
	} {
		t.Run(raw, func(t *testing.T) {
			if _, err := ParsePeriod(raw, asOf); !errors.Is(err, ErrInvalidPeriod) {
				t.Fatalf("period=%q: ожидалась ErrInvalidPeriod, получено %v", raw, err)
			}
		})
	}
}

func TestPreviousHasTheSameLength(t *testing.T) {
	cases := []struct {
		name    string
		raw     string
		asOf    time.Time
		key     string
		from    time.Time
		to      time.Time
		partial bool
	}{
		{"срез текущего месяца сравнивается со срезом прошлого", "this_month", date(2026, time.September, 29),
			"2026-08", date(2026, time.August, 1), date(2026, time.August, 29), true},
		{"целый месяц — с целым прошлым", "last_month", date(2026, time.September, 29),
			"2026-07", date(2026, time.July, 1), date(2026, time.July, 31), false},
		{"последний день месяца — целый прошлый", "this_month", date(2026, time.September, 30),
			"2026-08", date(2026, time.August, 1), date(2026, time.August, 31), false},
		{"31 марта → февраль обрезается по его последнему дню", "this_month", date(2026, time.March, 31),
			"2026-02", date(2026, time.February, 1), date(2026, time.February, 28), false},
		{"30 марта в високосный год → 29 февраля", "this_month", date(2028, time.March, 30),
			"2028-02", date(2028, time.February, 1), date(2028, time.February, 29), false},
		{"границей года", "this_month", date(2026, time.January, 10),
			"2025-12", date(2025, time.December, 1), date(2025, time.December, 10), true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			p, err := ParsePeriod(tc.raw, tc.asOf)
			if err != nil {
				t.Fatalf("ParsePeriod: %v", err)
			}
			got := p.Previous()
			if got.Key != tc.key || !got.From.Equal(tc.from) || !got.To.Equal(tc.to) || got.Partial != tc.partial {
				t.Fatalf("получено %+v, ожидалось key=%s %v…%v partial=%v", got, tc.key, tc.from, tc.to, tc.partial)
			}
		})
	}
}

// Где в прошлом месяце есть такое число, длина периодов совпадает день в день.
func TestPreviousLengthMatchesWhenDayExists(t *testing.T) {
	for d := 1; d <= 28; d++ {
		asOf := date(2026, time.September, d)
		p, err := ParsePeriod("this_month", asOf)
		if err != nil {
			t.Fatalf("ParsePeriod: %v", err)
		}
		prev := p.Previous()
		if DaysBetween(p.From, p.To) != DaysBetween(prev.From, prev.To) {
			t.Errorf("as_of=%v: длины различаются: %d и %d дн.", asOf, DaysBetween(p.From, p.To), DaysBetween(prev.From, prev.To))
		}
	}
}

func TestPeriodViewJSON(t *testing.T) {
	p, err := ParsePeriod("this_month", date(2026, time.September, 29))
	if err != nil {
		t.Fatalf("ParsePeriod: %v", err)
	}

	raw, err := json.Marshal(p.View())
	if err != nil {
		t.Fatalf("Marshal: %v", err)
	}
	want := `{"key":"2026-09","from":"2026-09-01","to":"2026-09-29","partial":true}`
	if string(raw) != want {
		t.Fatalf("период в JSON:\n%s\nожидалось:\n%s", raw, want)
	}

	raw, err = json.Marshal(p.Previous().View())
	if err != nil {
		t.Fatalf("Marshal: %v", err)
	}
	want = `{"key":"2026-08","from":"2026-08-01","to":"2026-08-29","partial":true}`
	if string(raw) != want {
		t.Fatalf("предыдущий период в JSON:\n%s\nожидалось:\n%s", raw, want)
	}
}

func TestTrailingMonths(t *testing.T) {
	t.Run("шесть месяцев до сентября", func(t *testing.T) {
		got := TrailingMonths(date(2026, time.September, 29), 6)
		wantKeys := []string{"2026-04", "2026-05", "2026-06", "2026-07", "2026-08", "2026-09"}
		if len(got) != len(wantKeys) {
			t.Fatalf("получено %d периодов, ожидалось %d", len(got), len(wantKeys))
		}
		for i, p := range got {
			if p.Key != wantKeys[i] {
				t.Errorf("период %d: %s, ожидался %s", i, p.Key, wantKeys[i])
			}
			wantPartial := i == len(got)-1
			if p.Partial != wantPartial {
				t.Errorf("%s: partial=%v, ожидалось %v", p.Key, p.Partial, wantPartial)
			}
		}
		last := got[len(got)-1]
		if !last.To.Equal(date(2026, time.September, 29)) {
			t.Errorf("последний месяц должен заканчиваться на as_of, получено %v", last.To)
		}
		if !got[0].To.Equal(date(2026, time.April, 30)) {
			t.Errorf("завершённый месяц должен быть целым, получено %v", got[0].To)
		}
	})

	t.Run("через границу года", func(t *testing.T) {
		got := TrailingMonths(date(2026, time.February, 10), 4)
		wantKeys := []string{"2025-11", "2025-12", "2026-01", "2026-02"}
		for i, p := range got {
			if p.Key != wantKeys[i] {
				t.Errorf("период %d: %s, ожидался %s", i, p.Key, wantKeys[i])
			}
		}
	})

	t.Run("месяцы идут подряд без пропусков", func(t *testing.T) {
		got := TrailingMonths(date(2026, time.September, 29), 22)
		for i := 1; i < len(got); i++ {
			if want := got[i-1].From.AddDate(0, 1, 0); !got[i].From.Equal(want) {
				t.Errorf("между %s и %s разрыв", got[i-1].Key, got[i].Key)
			}
		}
	})
}

func TestMonthsEndingAt(t *testing.T) {
	asOf := date(2026, time.September, 29)

	t.Run("прошлый месяц: все точки целые, ряд кончается на нём", func(t *testing.T) {
		end, err := ParsePeriod("2025-10", asOf)
		if err != nil {
			t.Fatalf("ParsePeriod: %v", err)
		}
		got := MonthsEndingAt(end, asOf, 6)
		wantKeys := []string{"2025-05", "2025-06", "2025-07", "2025-08", "2025-09", "2025-10"}
		if len(got) != len(wantKeys) {
			t.Fatalf("получено %d периодов, ожидалось %d", len(got), len(wantKeys))
		}
		for i, p := range got {
			if p.Key != wantKeys[i] || p.Partial {
				t.Errorf("период %d: %s partial=%v, ожидался %s и partial=false", i, p.Key, p.Partial, wantKeys[i])
			}
		}
		if last := got[len(got)-1]; !last.To.Equal(date(2025, time.October, 31)) {
			t.Errorf("последний месяц должен быть целым, получено %v", last.To)
		}
	})

	t.Run("текущий месяц: то же, что TrailingMonths", func(t *testing.T) {
		end, err := ParsePeriod("this_month", asOf)
		if err != nil {
			t.Fatalf("ParsePeriod: %v", err)
		}
		got := MonthsEndingAt(end, asOf, 6)
		if want := TrailingMonths(asOf, 6); !reflect.DeepEqual(got, want) {
			t.Fatalf("MonthsEndingAt(this_month) = %+v, TrailingMonths = %+v", got, want)
		}
		if last := got[5]; last.Key != "2026-09" || !last.Partial || !last.To.Equal(asOf) {
			t.Errorf("последний месяц %+v, ожидался 2026-09 partial до as_of", last)
		}
	})

	t.Run("через границу года", func(t *testing.T) {
		end, err := ParsePeriod("2026-02", date(2026, time.March, 10))
		if err != nil {
			t.Fatalf("ParsePeriod: %v", err)
		}
		got := MonthsEndingAt(end, date(2026, time.March, 10), 4)
		wantKeys := []string{"2025-11", "2025-12", "2026-01", "2026-02"}
		for i, p := range got {
			if p.Key != wantKeys[i] {
				t.Errorf("период %d: %s, ожидался %s", i, p.Key, wantKeys[i])
			}
		}
	})

	t.Run("n = 1 — только выбранный месяц, n = 0 — пусто", func(t *testing.T) {
		end, _ := ParsePeriod("last_month", asOf)
		if got := MonthsEndingAt(end, asOf, 1); len(got) != 1 || got[0].Key != "2026-08" {
			t.Errorf("n=1: %+v", got)
		}
		if got := MonthsEndingAt(end, asOf, 0); got == nil || len(got) != 0 {
			t.Errorf("n=0: %+v, ожидался пустой непустой-nil срез", got)
		}
	})
}

func TestDaysBetween(t *testing.T) {
	asOf := date(2026, time.September, 29)
	cases := []struct {
		name     string
		from, to time.Time
		want     int
	}{
		{"просрочка СтройАльянса", date(2026, time.July, 29), asOf, 62},
		{"просрочка ИП Крылова", date(2026, time.August, 25), asOf, 35},
		{"тот же день", asOf, asOf, 0},
		{"до срока оплаты", asOf, date(2026, time.October, 3), 4},
		{"срок в будущем для просрочки — отрицательное", date(2026, time.October, 10), asOf, -11},
		{"время суток не влияет", time.Date(2026, time.July, 29, 23, 0, 0, 0, time.UTC), time.Date(2026, time.September, 29, 1, 0, 0, 0, time.UTC), 62},
		{"через границу года", date(2025, time.December, 31), date(2026, time.January, 2), 2},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := DaysBetween(tc.from, tc.to); got != tc.want {
				t.Fatalf("DaysBetween = %d, ожидалось %d", got, tc.want)
			}
		})
	}
}

// CheckPeriodSyntax отвергает только формат: будущий месяц ему не виден (as_of неизвестен).
func TestCheckPeriodSyntax(t *testing.T) {
	valid := []string{
		"", "this_month", "last_month", "2026-09", "2026-01", "2026-12", "2000-01", "2031-01",
		"9999-12", // синтаксис верен; «месяц позже as_of» решает отчёт, когда as_of известен
	}
	for _, raw := range valid {
		if err := CheckPeriodSyntax(raw); err != nil {
			t.Errorf("period=%q: ошибка %v, ожидалось принять", raw, err)
		}
	}
	invalid := []string{
		"2026-9", "2026-13", "2026-00", "26-09", "09-2026", "2026-09-01", "2026/09", "202609",
		" 2026-09", "2026-09 ", "2026-09\n", "this_month ", " this_month", "THIS_MONTH", "This_Month", "LAST_MONTH",
		"last-month", "this month", "next_month", "garbage", "-", "null",
		"1999-12", "1999-01", "0000-01", "0001-01", "10000-01", "+2026-09", "2026-+9",
	}
	for _, raw := range invalid {
		if err := CheckPeriodSyntax(raw); !errors.Is(err, ErrInvalidPeriod) {
			t.Errorf("period=%q: ошибка %v, ожидалась ErrInvalidPeriod", raw, err)
		}
	}
}

// Месяц позже месяца as_of синтаксис не отвергает, а ParsePeriod с реальным as_of отвергает:
// границы года и месяца.
func TestFutureMonthIsRejectedOnlyWithAsOf(t *testing.T) {
	asOf := date(2026, time.September, 29)
	cases := []struct {
		raw   string
		valid bool
	}{
		{"2026-09", true}, {"2026-10", false}, {"2026-12", false}, {"2027-01", false}, {"2026-08", true},
		{"2025-12", true}, {"2000-01", true},
	}
	for _, c := range cases {
		if err := CheckPeriodSyntax(c.raw); err != nil {
			t.Errorf("синтаксис %q отвергнут: %v", c.raw, err)
		}
		_, err := ParsePeriod(c.raw, asOf)
		if (err == nil) != c.valid {
			t.Errorf("ParsePeriod(%q, 2026-09-29): ошибка %v, ожидалось валидно=%v", c.raw, err, c.valid)
		}
	}
	// В январе as_of месяц этого же года, начиная с самого января, допустим, февраль нет.
	jan := date(2026, time.January, 3)
	if _, err := ParsePeriod("2026-01", jan); err != nil {
		t.Errorf("текущий январь отвергнут: %v", err)
	}
	if _, err := ParsePeriod("2026-02", jan); !errors.Is(err, ErrInvalidPeriod) {
		t.Errorf("февраль при as_of в январе принят: %v", err)
	}
	if p, err := ParsePeriod("last_month", jan); err != nil || p.Key != "2025-12" || p.Partial {
		t.Errorf("last_month в январе: %+v, %v", p, err)
	}
}

// last_month для каждого месяца года, как литералы (не вычисляются тем же кодом): важны
// марты, где «минус 30 дней» ушло бы в январь, и граница года.
func TestLastMonthForEveryMonth(t *testing.T) {
	cases := []struct {
		asOf time.Time
		key  string
	}{
		{date(2026, time.January, 15), "2025-12"},
		{date(2026, time.February, 15), "2026-01"},
		{date(2026, time.March, 1), "2026-02"},
		{date(2026, time.March, 31), "2026-02"},
		{date(2028, time.March, 1), "2028-02"}, // високосный: в феврале 29 дней
		{date(2026, time.April, 15), "2026-03"},
		{date(2026, time.May, 15), "2026-04"},
		{date(2026, time.June, 15), "2026-05"},
		{date(2026, time.July, 15), "2026-06"},
		{date(2026, time.August, 15), "2026-07"},
		{date(2026, time.September, 15), "2026-08"},
		{date(2026, time.October, 15), "2026-09"},
		{date(2026, time.November, 15), "2026-10"},
		{date(2026, time.December, 15), "2026-11"},
	}
	for _, c := range cases {
		p, err := ParsePeriod("last_month", c.asOf)
		if err != nil || p.Key != c.key || p.Partial {
			t.Errorf("last_month при as_of %s: %+v, %v; ожидался %s, целый месяц", c.asOf.Format("2006-01-02"), p, err, c.key)
		}
		// Тот же месяц, названный ключом, даёт тот же период.
		q, err := ParsePeriod(c.key, c.asOf)
		if err != nil || q.Key != p.Key || !q.From.Equal(p.From) || !q.To.Equal(p.To) {
			t.Errorf("ключ %s при as_of %s: %+v, %v; ожидалось как last_month %+v", c.key, c.asOf.Format("2006-01-02"), q, err, p)
		}
	}
}
