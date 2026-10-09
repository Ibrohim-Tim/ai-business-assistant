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
