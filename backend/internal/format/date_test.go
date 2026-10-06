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
		{"в январе", "к январю", "января"},
		{"в феврале", "к февралю", "февраля"},
		{"в марте", "к марту", "марта"},
		{"в апреле", "к апрелю", "апреля"},
		{"в мае", "к маю", "мая"},
		{"в июне", "к июню", "июня"},
		{"в июле", "к июлю", "июля"},
		{"в августе", "к августу", "августа"},
		{"в сентябре", "к сентябрю", "сентября"},
		{"в октябре", "к октябрю", "октября"},
		{"в ноябре", "к ноябрю", "ноября"},
		{"в декабре", "к декабрю", "декабря"},
	}
	for i, w := range want {
		m := time.Month(i + 1)
		if got := plain(MonthIn(m)); got != w.in {
			t.Errorf("MonthIn(%d) = %q, ожидалось %q", m, got, w.in)
		}
		if got := plain(MonthTo(m)); got != w.to {
			t.Errorf("MonthTo(%d) = %q, ожидалось %q", m, got, w.to)
		}
		if got := plain(DayMonth(time.Date(2026, m, 7, 0, 0, 0, 0, time.UTC))); got != "7 "+w.genitive {
			t.Errorf("DayMonth(%d) = %q, ожидалось %q", m, got, "7 "+w.genitive)
		}
	}
}

// Предлог и день связаны неразрывным пробелом: «в» и «10» не остаются в конце строки.
func TestMonthFormsUseNonBreakingSpace(t *testing.T) {
	for name, s := range map[string]string{
		"MonthIn":  MonthIn(time.April),
		"MonthTo":  MonthTo(time.April),
		"DayMonth": DayMonth(time.Date(2026, time.October, 10, 0, 0, 0, 0, time.UTC)),
	} {
		if !strings.Contains(s, nbsp) || strings.Contains(s, " ") {
			t.Errorf("%s = %q: нужен неразрывный пробел и никакого обычного", name, s)
		}
	}
	if got := plain(DayMonth(time.Date(2026, time.October, 10, 0, 0, 0, 0, time.UTC))); got != "10 октября" {
		t.Errorf("DayMonth = %q", got)
	}
}

func TestMonthFormsPanicOutOfRange(t *testing.T) {
	for _, m := range []time.Month{0, 13, -1} {
		for name, f := range map[string]func(){
			"MonthIn": func() { MonthIn(m) },
			"MonthTo": func() { MonthTo(m) },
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
