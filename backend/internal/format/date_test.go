package format

import (
	"strings"
	"testing"
	"time"
)

// plain заменяет неразрывный пробел обычным, чтобы ожидания читались глазами.
func plain(s string) string { return strings.ReplaceAll(s, nbsp, " ") }

func TestMonthForms(t *testing.T) {
	want := []struct{ in, to, genitive string }{
		{"январе", "январю", "января"},
		{"феврале", "февралю", "февраля"},
		{"марте", "марту", "марта"},
		{"апреле", "апрелю", "апреля"},
		{"мае", "маю", "мая"},
		{"июне", "июню", "июня"},
		{"июле", "июлю", "июля"},
		{"августе", "августу", "августа"},
		{"сентябре", "сентябрю", "сентября"},
		{"октябре", "октябрю", "октября"},
		{"ноябре", "ноябрю", "ноября"},
		{"декабре", "декабрю", "декабря"},
	}
	for i, w := range want {
		m := time.Month(i + 1)
		if got := MonthPrepositional(m); got != w.in {
			t.Errorf("MonthPrepositional(%d) = %q, ожидалось %q", m, got, w.in)
		}
		if got := MonthDative(m); got != w.to {
			t.Errorf("MonthDative(%d) = %q, ожидалось %q", m, got, w.to)
		}
		if got := plain(DayMonth(time.Date(2026, m, 7, 0, 0, 0, 0, time.UTC))); got != "7 "+w.genitive {
			t.Errorf("DayMonth(%d) = %q, ожидалось %q", m, got, "7 "+w.genitive)
		}
	}
}

// День и месяц связаны неразрывным пробелом: «10» не остаётся в конце строки.
// Голые падежи месяца — одно слово, без пробелов и предлогов.
func TestMonthFormsSpacing(t *testing.T) {
	d := DayMonth(time.Date(2026, time.October, 10, 0, 0, 0, 0, time.UTC))
	if !strings.Contains(d, nbsp) || strings.Contains(d, " ") {
		t.Errorf("DayMonth = %q: нужен неразрывный пробел и никакого обычного", d)
	}
	for m := time.January; m <= time.December; m++ {
		for name, s := range map[string]string{"MonthPrepositional": MonthPrepositional(m), "MonthDative": MonthDative(m)} {
			if strings.ContainsAny(s, " "+nbsp) {
				t.Errorf("%s(%d) = %q: должно быть одно слово без предлога", name, m, s)
			}
		}
	}
	if got := plain(DayMonth(time.Date(2026, time.October, 10, 0, 0, 0, 0, time.UTC))); got != "10 октября" {
		t.Errorf("DayMonth = %q", got)
	}
}

func TestMonthFormsPanicOutOfRange(t *testing.T) {
	for _, m := range []time.Month{0, 13, -1} {
		for name, f := range map[string]func(){
			"MonthPrepositional": func() { MonthPrepositional(m) },
			"MonthDative":        func() { MonthDative(m) },
		} {
			func() {
				defer func() {
					if recover() == nil {
						t.Errorf("%s(%d): паники не было", name, m)
					}
				}()
				f()
			}()
		}
	}
}

func TestPeriodWords(t *testing.T) {
	d := func(y int, m time.Month, day int) time.Time { return time.Date(y, m, day, 0, 0, 0, 0, time.UTC) }
	cases := []struct {
		name     string
		from, to time.Time
		want     string
	}{
		{"один месяц", d(2026, 12, 1), d(2026, 12, 14), "С 1 по 14~декабря~2026"},
		{"месяц целиком", d(2026, 10, 1), d(2026, 10, 31), "С 1 по 31~октября~2026"},
		{"один год", d(2026, 1, 1), d(2026, 12, 14), "С 1~января по 14~декабря~2026"},
		{"год целиком", d(2025, 1, 1), d(2025, 12, 31), "С 1~января по 31~декабря~2025"},
		{"разные годы", d(2024, 3, 5), d(2026, 12, 14), "С 5~марта~2024 по 14~декабря~2026"},
		{"соседние годы, декабрь и январь", d(2025, 12, 20), d(2026, 1, 3), "С 20~декабря~2025 по 3~января~2026"},
		{"один день", d(2026, 12, 14), d(2026, 12, 14), "14~декабря~2026"},
	}
	for _, c := range cases {
		got := PeriodWords(c.from, c.to)
		// «~» в ожидании это неразрывный пробел: число с месяцем и месяц с годом не рвутся при переносе строки
		if got != strings.ReplaceAll(c.want, "~", nbsp) {
			t.Errorf("%s: %q, ждали %q", c.name, plain(got), c.want)
		}
		// число и месяц склеены неразрывным пробелом, год к месяцу тоже: строка рвётся только на «С», «по» и между датами
		if strings.Contains(got, "  ") || strings.Contains(plain(got), "  ") {
			t.Errorf("%s: двойной пробел в %q", c.name, got)
		}
	}
	if got := PeriodWords(d0(2026, 12, 1), d0(2026, 12, 14)); !strings.Contains(got, nbsp) {
		t.Errorf("нет неразрывных пробелов: %q", got)
	}
}

func d0(y int, m time.Month, day int) time.Time { return time.Date(y, m, day, 0, 0, 0, 0, time.UTC) }

func TestDataFromWords(t *testing.T) {
	if got := DataFromWords(d0(2024, 3, 5)); got != "Данные с 5"+nbsp+"марта"+nbsp+"2024" {
		t.Errorf("%q", got)
	}
	if got := DataFromWords(d0(2026, 1, 31)); got != "Данные с 31"+nbsp+"января"+nbsp+"2026" {
		t.Errorf("%q", got)
	}
}
