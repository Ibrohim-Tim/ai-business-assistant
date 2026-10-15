package format

import (
	"strings"
	"testing"
	"time"
)

// 12 месяцев × 3 падежа, выписанные литералами независимо от кода.
var (
	wantNominative   = [12]string{"январь", "февраль", "март", "апрель", "май", "июнь", "июль", "август", "сентябрь", "октябрь", "ноябрь", "декабрь"}
	wantGenitive     = [12]string{"января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября", "ноября", "декабря"}
	wantInstrumental = [12]string{"январём", "февралём", "мартом", "апрелем", "маем", "июнем", "июлем", "августом", "сентябрём", "октябрём", "ноябрём", "декабрём"}
)

func TestMonthCases(t *testing.T) {
	for i := 0; i < 12; i++ {
		m := time.Month(i + 1)
		if got := MonthNominative(m); got != wantNominative[i] {
			t.Errorf("MonthNominative(%d) = %q, ожидалось %q", m, got, wantNominative[i])
		}
		if got := MonthGenitive(m); got != wantGenitive[i] {
			t.Errorf("MonthGenitive(%d) = %q, ожидалось %q", m, got, wantGenitive[i])
		}
		if got := MonthInstrumental(m); got != wantInstrumental[i] {
			t.Errorf("MonthInstrumental(%d) = %q, ожидалось %q", m, got, wantInstrumental[i])
		}
	}
}

func TestMonthCasesHaveNoSpaces(t *testing.T) {
	for i := 0; i < 12; i++ {
		m := time.Month(i + 1)
		for _, got := range []string{MonthNominative(m), MonthGenitive(m), MonthInstrumental(m)} {
			if strings.ContainsAny(got, " \u00a0") || got == "" {
				t.Errorf("месяц %d: %q содержит пробел или пуст", m, got)
			}
		}
	}
}

func TestMonthCasesPanicOutOfRange(t *testing.T) {
	for _, f := range []struct {
		name string
		fn   func(time.Month) string
	}{{"MonthNominative", MonthNominative}, {"MonthGenitive", MonthGenitive}, {"MonthInstrumental", MonthInstrumental}} {
		for _, m := range []time.Month{0, 13, -1} {
			func() {
				defer func() {
					r := recover()
					if r == nil {
						t.Errorf("%s(%d): паники не было", f.name, m)
						return
					}
					// Сообщение от monthIndex, а не «index out of range» из рантайма.
					if msg, _ := r.(string); !strings.Contains(msg, "вне диапазона") {
						t.Errorf("%s(%d): паника %v, ожидалось сообщение про выход за диапазон", f.name, m, r)
					}
				}()
				f.fn(m)
			}()
		}
	}
}
