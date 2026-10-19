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
