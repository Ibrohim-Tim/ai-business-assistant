package format

import (
	"strconv"
	"strings"
	"testing"
	"time"
)

// LongDate — дата в читаемом виде с годом: «20 августа 2026 года» (день, месяц в родительном падеже, год),
// между частями неразрывные пробелы. Ожидания записаны с «~» вместо неразрывного пробела.

// longDateWant подставляет неразрывный пробел вместо «~».
func longDateWant(s string) string { return strings.ReplaceAll(s, "~", nbsp) }

// Спецификация месяцев записана здесь отдельно от кода: родительный падеж, как в «20 августа».
var longDateMonths = [12]string{
	"января", "февраля", "марта", "апреля", "мая", "июня",
	"июля", "августа", "сентября", "октября", "ноября", "декабря",
}

func TestLongDateEveryMonth(t *testing.T) {
	for i, name := range longDateMonths {
		month := time.Month(i + 1)
		// Первое число и последний день месяца (в феврале 2028 — високосный 29-й).
		first := time.Date(2026, month, 1, 0, 0, 0, 0, time.UTC)
		last := first.AddDate(0, 1, -1)
		wantFirst := longDateWant("1~" + name + "~2026~года")
		wantLast := longDateWant(strings.Join([]string{strconv.Itoa(last.Day()), name, "2026", "года"}, "~"))
		if got := LongDate(first); got != wantFirst {
			t.Errorf("%s, 1-е число: %q, ожидалось %q", name, got, wantFirst)
		}
		if got := LongDate(last); got != wantLast {
			t.Errorf("%s, последний день: %q, ожидалось %q", name, got, wantLast)
		}
	}
}

func TestLongDate(t *testing.T) {
	cases := []struct {
		name string
		date time.Time
		want string
	}{
		{"обычный день", time.Date(2026, time.August, 20, 0, 0, 0, 0, time.UTC), "20~августа~2026~года"},
		{"29 февраля", time.Date(2028, time.February, 29, 0, 0, 0, 0, time.UTC), "29~февраля~2028~года"},
		{"время суток не важно", time.Date(2026, time.September, 10, 23, 59, 59, 0, time.UTC), "10~сентября~2026~года"},
		{"другой год", time.Date(2031, time.May, 5, 0, 0, 0, 0, time.UTC), "5~мая~2031~года"},
	}
	for _, c := range cases {
		if got, want := LongDate(c.date), longDateWant(c.want); got != want {
			t.Errorf("%s: LongDate(%s) = %q, ожидалось %q", c.name, c.date.Format("2006-01-02"), got, want)
		}
	}
}

// Дата не сдвигается из-за часового пояса: берётся календарный день, который записан в самом значении,
// а не пересчитанный в UTC.
func TestLongDateDoesNotShiftAcrossTimeZones(t *testing.T) {
	moscow := time.FixedZone("MSK", 3*3600)
	pacific := time.FixedZone("PST", -8*3600)
	cases := []struct {
		name string
		date time.Time
		want string
	}{
		// 10 сентября 01:00 по Москве — это ещё 9 сентября по UTC.
		{"Москва, ночью (в UTC накануне)", time.Date(2026, time.September, 10, 1, 0, 0, 0, moscow), "10~сентября~2026~года"},
		{"Москва, полночь", time.Date(2026, time.September, 10, 0, 0, 0, 0, moscow), "10~сентября~2026~года"},
		{"Москва, вечером", time.Date(2026, time.September, 10, 23, 30, 0, 0, moscow), "10~сентября~2026~года"},
		// 10 сентября 20:00 по Тихому океану — это уже 11 сентября по UTC.
		{"Запад, вечером (в UTC на следующий день)", time.Date(2026, time.September, 10, 20, 0, 0, 0, pacific), "10~сентября~2026~года"},
		// Граница года: 1 января 00:30 по Москве — 31 декабря по UTC.
		{"Москва, Новый год", time.Date(2027, time.January, 1, 0, 30, 0, 0, moscow), "1~января~2027~года"},
	}
	for _, c := range cases {
		if got, want := LongDate(c.date), longDateWant(c.want); got != want {
			t.Errorf("%s: %q, ожидалось %q", c.name, got, want)
		}
	}
}

// LongDateBreakable — дата для текстов графиков: неразрывные пробелы внутри «20 августа» и внутри «2026 года», между ними обычный
// пробел, чтобы цепочка не превышала MaxNoBreakRun. Ожидания: «~» — неразрывный пробел, остальные пробелы обычные.

func TestLongDateBreakableEveryMonth(t *testing.T) {
	for i, name := range longDateMonths {
		month := time.Month(i + 1)
		first := time.Date(2026, month, 1, 0, 0, 0, 0, time.UTC)
		last := first.AddDate(0, 1, -1)
		wantFirst := longDateWant("1~" + name + " 2026~года")
		wantLast := longDateWant(strconv.Itoa(last.Day()) + "~" + name + " 2026~года")
		if got := LongDateBreakable(first); got != wantFirst {
			t.Errorf("%s, 1-е число: %q, ожидалось %q", name, got, wantFirst)
		}
		if got := LongDateBreakable(last); got != wantLast {
			t.Errorf("%s, последний день: %q, ожидалось %q", name, got, wantLast)
		}
	}
}

func TestLongDateBreakableBytes(t *testing.T) {
	got := LongDateBreakable(time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC))
	want := "29 сентября 2026 года"
	if got != want {
		t.Fatalf("%q, ожидалось %q", got, want)
	}
	// ровно два неразрывных пробела внутри частей и один обычный между ними
	if n := strings.Count(got, nbsp); n != 2 {
		t.Errorf("неразрывных пробелов %d, ожидалось 2", n)
	}
	if n := strings.Count(got, " "); n != 1 {
		t.Errorf("обычных пробелов %d, ожидалось 1", n)
	}
}

// Самая длинная цепочка без обычного пробела не больше порога при любом дне и месяце (с двоеточием или точкой после даты).
func TestLongDateBreakableRunsWithinThreshold(t *testing.T) {
	run := func(s string) int {
		best := 0
		for _, w := range strings.FieldsFunc(s, func(r rune) bool { return r == ' ' }) { // только обычный пробел (Fields делил бы и по неразрывному)
			if n := len([]rune(w)); n > best {
				best = n
			}
		}
		return best
	}
	for _, year := range []int{2026, 2028, 2031} {
		for month := time.January; month <= time.December; month++ {
			for _, day := range []int{1, 9, 10, 28, 29} {
				if month == time.February && day > 28 && year != 2028 {
					continue
				}
				d := time.Date(year, month, day, 0, 0, 0, 0, time.UTC)
				for _, tail := range []string{"", ":", ".", ","} {
					if n := run(LongDateBreakable(d) + tail); n > MaxNoBreakRun {
						t.Errorf("%s%s: цепочка %d знаков, больше %d", d.Format("2006-01-02"), tail, n, MaxNoBreakRun)
					}
				}
				// положительный контроль: у прежней даты цепочка длиннее порога
				if n := run(LongDate(d)); n <= MaxNoBreakRun {
					t.Errorf("%s: прежняя дата %d знаков, ожидалось больше %d", d.Format("2006-01-02"), n, MaxNoBreakRun)
				}
			}
		}
	}
}

func TestLongDateBreakableDoesNotShiftAcrossTimeZones(t *testing.T) {
	moscow := time.FixedZone("MSK", 3*3600)
	d := time.Date(2026, time.September, 10, 1, 0, 0, 0, moscow)
	if got, want := LongDateBreakable(d), longDateWant("10~сентября 2026~года"); got != want {
		t.Errorf("%q, ожидалось %q", got, want)
	}
}
