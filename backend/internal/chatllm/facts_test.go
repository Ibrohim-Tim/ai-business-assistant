package chatllm

import (
	"testing"
	"time"

	"assistant-backend/internal/format"
)

const (
	nbsp = "\u00a0"
	thin = "\u202f"
)

func mentions(text string) map[MentionKind][]Mention {
	out := map[MentionKind][]Mention{}
	for _, m := range Scan(text) {
		out[m.Kind] = append(out[m.Kind], m)
	}
	return out
}

func TestЧислаСРазнымиРазделителями(t *testing.T) {
	for _, text := range []string{
		"412" + nbsp + "300" + nbsp + "\u20bd", "412 300 \u20bd", "412" + thin + "300 \u20bd", "412\u2009300 \u20bd",
	} {
		ms := mentions(text)[MNumber]
		if len(ms) != 1 || ms[0].Value != "412300" || ms[0].Unit != UnitRub {
			t.Errorf("%q: %+v", text, ms)
		}
	}
	ms := mentions("доля 12,5% и 3.0 пункта")[MNumber]
	if len(ms) != 2 || ms[0].Value != "12.5" || ms[0].Unit != UnitPct || ms[1].Value != "3" {
		t.Errorf("десятичные: %+v", ms)
	}
	if ms := mentions("0 \u20bd")[MNumber]; len(ms) != 1 || ms[0].Value != "0" {
		t.Errorf("нуль: %+v", ms)
	}
}

func TestЕдиницыЧисел(t *testing.T) {
	cases := map[string]Unit{
		"5 дней": UnitDay, "1 день": UnitDay, "через 3 дня": UnitDay, "18%": UnitPct, "18 %": UnitNone,
		"7 руб.": UnitRub, "5 должников": UnitNone, "12 000" + nbsp + "\u20bd": UnitRub, "100": UnitNone,
	}
	for text, want := range cases {
		ms := mentions(text)[MNumber]
		if len(ms) == 0 || ms[len(ms)-1].Unit != want {
			t.Errorf("%q: %+v, ждали единицу %q", text, ms, want)
		}
	}
}

func TestДатыИПериоды(t *testing.T) {
	ms := mentions("Данные на 29" + nbsp + "сентября" + nbsp + "2026" + nbsp + "года")
	if len(ms[MFullDate]) != 1 || ms[MFullDate][0].Day != 29 || ms[MFullDate][0].Month != time.September || ms[MFullDate][0].Year != 2026 {
		t.Fatalf("полная дата: %+v", ms)
	}
	if len(ms[MNumber]) != 0 || len(ms[MYear]) != 0 {
		t.Errorf("числа даты считаются отдельными: %+v", ms)
	}
	ms = mentions("с 1 по 29 сентября")
	if len(ms[MDayMonth]) != 1 || ms[MDayMonth][0].Day != 29 || len(ms[MNumber]) != 1 || ms[MNumber][0].Value != "1" {
		t.Errorf("диапазон: %+v", ms)
	}
	ms = mentions("за август 2026 и в июле")
	if len(ms[MMonthYear]) != 1 || ms[MMonthYear][0].Month != time.August || ms[MMonthYear][0].Year != 2026 || len(ms[MMonth]) != 1 || ms[MMonth][0].Month != time.July {
		t.Errorf("месяц с годом и без: %+v", ms)
	}
	if ms := mentions("в 2026 году")[MYear]; len(ms) != 1 || ms[0].Year != 2026 {
		t.Errorf("год: %+v", ms)
	}
	// 4 цифры вне 2000–2099 это число
	if ms := mentions("1500 штук")[MNumber]; len(ms) != 1 || ms[0].Value != "1500" {
		t.Errorf("число из четырёх цифр: %+v", ms)
	}
	if ms := mentions("31 декабря")[MDayMonth]; len(ms) != 1 || ms[0].Day != 31 {
		t.Errorf("31 декабря: %+v", ms)
	}
	// «32 мая» не дата: число и месяц
	ms = mentions("32 мая")
	if len(ms[MDayMonth]) != 0 || len(ms[MNumber]) != 1 || len(ms[MMonth]) != 1 {
		t.Errorf("32 мая: %+v", ms)
	}
}

func TestМесяцыВоВсехПадежах(t *testing.T) {
	for word, want := range map[string]time.Month{
		"январь": time.January, "января": time.January, "феврале": time.February, "март": time.March, "марта": time.March,
		"апрелем": time.April, "май": time.May, "мая": time.May, "маем": time.May, "июне": time.June, "июль": time.July,
		"августа": time.August, "сентябрю": time.September, "октябре": time.October, "ноябрь": time.November, "декабрём": time.December,
	} {
		if m, ok := monthOf(word); !ok || m != want {
			t.Errorf("%q: %v %v", word, m, ok)
		}
	}
	for _, word := range []string{"марафон", "майонез", "мартышка", "сентябрьский" + "ого", "дело", "маяк"} {
		if _, ok := monthOf(word); ok {
			t.Errorf("%q не месяц", word)
		}
	}
}

func TestФактыИПроверкаУпоминаний(t *testing.T) {
	f := NewFactSet()
	f.Add("Остаток на счетах: " + format.Rubles(41_230_000))
	f.Add("Данные на 29 сентября 2026 года")
	f.Add("Просрочено: " + format.Days(5) + ", доля 18%")
	f.Add("за август 2026")
	f.Add("Должников: 3")
	has := func(text string) bool {
		for _, m := range Scan(text) {
			if !f.Has(m) {
				return false
			}
		}
		return true
	}
	for text, want := range map[string]bool{
		"412 300 \u20bd":       true,
		"412 301 \u20bd":       false,
		"412 300 ":             true, // число без единицы: подходит факт с любой единицей
		"18%":                  true,
		"18 \u20bd":            false, // 18 есть только как процент
		"5 дней":               true,
		"5 \u20bd":             false,
		"3 должника":           true,
		"29 сентября 2026":     true,
		"29 сентября":          true,
		"28 сентября":          false,
		"29 августа":           false,
		"сентябрь 2026":        true, // месяц и год из полной даты
		"август 2026":          true,
		"август 2025":          false,
		"в августе":            true,
		"в октябре":            false,
		"2026 год":             true,
		"2025 год":             false,
		"29 сентября 2025":     false,
		"в сентябре 2026 года": true,
	} {
		if got := has(text); got != want {
			t.Errorf("%q: %v, ждали %v", text, got, want)
		}
	}
}
