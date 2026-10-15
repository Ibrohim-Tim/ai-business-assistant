package insights

import (
	"strconv"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/reports"
)

// Падежи месяцев выписаны литералами независимо от кода (nb — неразрывный пробел, dash — en dash).
var (
	noteNominative   = [12]string{"январь", "февраль", "март", "апрель", "май", "июнь", "июль", "август", "сентябрь", "октябрь", "ноябрь", "декабрь"}
	noteGenitive     = [12]string{"января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября", "ноября", "декабря"}
	noteInstrumental = [12]string{"январём", "февралём", "мартом", "апрелем", "маем", "июнем", "июлем", "августом", "сентябрём", "октябрём", "ноябрём", "декабрём"}
)

const (
	nb   = "\u00a0"
	dash = "\u2013"
)

func nd(y int, m time.Month, d int) reports.Date {
	return reports.Date(time.Date(y, m, d, 0, 0, 0, 0, time.UTC))
}

func view(y int, m time.Month, toDay int, partial bool) reports.PeriodView {
	return reports.PeriodView{From: nd(y, m, 1), To: nd(y, m, toDay), Partial: partial}
}

// previousOf — месяц перед (y, m): январь смотрит в декабрь прошлого года.
func previousOf(y int, m time.Month) (int, time.Month) {
	if m == time.January {
		return y - 1, time.December
	}
	return y, m - 1
}

func comparisonView(y int, m time.Month) reports.PeriodView {
	py, pm := previousOf(y, m)
	return reports.PeriodView{From: nd(py, pm, 1), To: nd(py, pm, 28)}
}

func lastDay(y int, m time.Month) int { return time.Date(y, m+1, 0, 0, 0, 0, 0, time.UTC).Day() }

// 12 месяцев × три падежа и три вида периода; ожидания собираются из литеральных таблиц.
func TestPeriodNoteEveryMonth(t *testing.T) {
	for i := 0; i < 12; i++ {
		m := time.Month(i + 1)
		py, pm := previousOf(2026, m)
		prev := noteInstrumental[pm-1] + nb + strconv.Itoa(py)

		complete := "Период: " + noteNominative[i] + nb + "2026 (весь месяц); сравнение с " + prev + "."
		if got := periodNote(view(2026, m, lastDay(2026, m), false), comparisonView(2026, m)); got != complete {
			t.Errorf("целый %s: %q, ожидалось %q", noteNominative[i], got, complete)
		}

		partial := "Период: 1" + dash + "15" + nb + noteGenitive[i] + nb + "2026, месяц не закончен; сравнение с полным " + prev + "."
		if got := periodNote(view(2026, m, 15, true), comparisonView(2026, m)); got != partial {
			t.Errorf("неполный %s: %q, ожидалось %q", noteGenitive[i], got, partial)
		}

		first := "Период: 1" + nb + noteGenitive[i] + nb + "2026, месяц только начался; сравнение с полным " + prev + "."
		if got := periodNote(view(2026, m, 1, true), comparisonView(2026, m)); got != first {
			t.Errorf("1-е число %s: %q, ожидалось %q", noteGenitive[i], got, first)
		}
	}
}

// Конкретные строки целиком: сентябрь 2026, январь (год меняется), високосный февраль.
func TestPeriodNoteExactStrings(t *testing.T) {
	cases := []struct {
		name string
		got  string
		want string
	}{
		{"сентябрь целый", periodNote(view(2026, time.September, 30, false), comparisonView(2026, time.September)),
			"Период: сентябрь" + nb + "2026 (весь месяц); сравнение с августом" + nb + "2026."},
		{"сентябрь на 29-е", periodNote(view(2026, time.September, 29, true), comparisonView(2026, time.September)),
			"Период: 1" + dash + "29" + nb + "сентября" + nb + "2026, месяц не закончен; сравнение с полным августом" + nb + "2026."},
		{"1 сентября", periodNote(view(2026, time.September, 1, true), comparisonView(2026, time.September)),
			"Период: 1" + nb + "сентября" + nb + "2026, месяц только начался; сравнение с полным августом" + nb + "2026."},
		{"январь целый", periodNote(view(2026, time.January, 31, false), comparisonView(2026, time.January)),
			"Период: январь" + nb + "2026 (весь месяц); сравнение с декабрём" + nb + "2025."},
		{"январь на 15-е", periodNote(view(2026, time.January, 15, true), comparisonView(2026, time.January)),
			"Период: 1" + dash + "15" + nb + "января" + nb + "2026, месяц не закончен; сравнение с полным декабрём" + nb + "2025."},
		{"февраль 2028 целый", periodNote(view(2028, time.February, 29, false), comparisonView(2028, time.February)),
			"Период: февраль" + nb + "2028 (весь месяц); сравнение с январём" + nb + "2028."},
		{"февраль 2028 на 28-е", periodNote(view(2028, time.February, 28, true), comparisonView(2028, time.February)),
			"Период: 1" + dash + "28" + nb + "февраля" + nb + "2028, месяц не закончен; сравнение с полным январём" + nb + "2028."},
		{"март с февралём", periodNote(view(2026, time.March, 10, true), comparisonView(2026, time.March)),
			"Период: 1" + dash + "10" + nb + "марта" + nb + "2026, месяц не закончен; сравнение с полным февралём" + nb + "2026."},
	}
	for _, c := range cases {
		if c.got != c.want {
			t.Errorf("%s: %q, ожидалось %q", c.name, c.got, c.want)
		}
	}
}

// Последний день месяца: что период неполный, решает флаг Partial, а не даты. Отчёт при as_of в
// последний день сам ставит Partial = false (тогда «весь месяц»); при Partial = true строка
// остаётся «неполной» даже на последнем дне (30 сентября, 31 января, 29 февраля 2028).
func TestPeriodNoteLastDayOfMonthFollowsTheFlag(t *testing.T) {
	cases := []struct {
		y        int
		m        time.Month
		day      int
		partial  string
		complete string
	}{
		{2026, time.September, 30,
			"Период: 1" + dash + "30" + nb + "сентября" + nb + "2026, месяц не закончен; сравнение с полным августом" + nb + "2026.",
			"Период: сентябрь" + nb + "2026 (весь месяц); сравнение с августом" + nb + "2026."},
		{2026, time.January, 31,
			"Период: 1" + dash + "31" + nb + "января" + nb + "2026, месяц не закончен; сравнение с полным декабрём" + nb + "2025.",
			"Период: январь" + nb + "2026 (весь месяц); сравнение с декабрём" + nb + "2025."},
		{2028, time.February, 29,
			"Период: 1" + dash + "29" + nb + "февраля" + nb + "2028, месяц не закончен; сравнение с полным январём" + nb + "2028.",
			"Период: февраль" + nb + "2028 (весь месяц); сравнение с январём" + nb + "2028."},
	}
	for _, c := range cases {
		if got := periodNote(view(c.y, c.m, c.day, true), comparisonView(c.y, c.m)); got != c.partial {
			t.Errorf("%d-%02d-%d, Partial=true: %q, ожидалось %q", c.y, c.m, c.day, got, c.partial)
		}
		if got := periodNote(view(c.y, c.m, c.day, false), comparisonView(c.y, c.m)); got != c.complete {
			t.Errorf("%d-%02d-%d, Partial=false: %q, ожидалось %q", c.y, c.m, c.day, got, c.complete)
		}
	}
}

// В строке нет обычных пробелов между числом, месяцем и годом: переноса посреди даты не будет.
func TestPeriodNoteUsesNonBreakingSpaces(t *testing.T) {
	got := periodNote(view(2026, time.September, 29, true), comparisonView(2026, time.September))
	for _, bad := range []string{"29 сентября", "сентября 2026", "августом 2026", "1 29"} {
		if strings.Contains(got, bad) {
			t.Errorf("в строке обычный пробел в %q: %q", bad, got)
		}
	}
	if !strings.Contains(got, "29"+nb+"сентября"+nb+"2026") {
		t.Errorf("нет неразрывных пробелов в дате: %q", got)
	}
}

func TestCleanCategoryName(t *testing.T) {
	long60 := strings.Repeat("а", 60)
	cases := []struct {
		name, in, want string
		truncated      bool
	}{
		{"обычное", "Аренда", "Аренда", false},
		{"ровно предел", long60, long60, false},
		{"на руну больше", long60 + "б", strings.Repeat("а", 59) + "…", true},
		{"длинное", strings.Repeat("в", 200), strings.Repeat("в", 59) + "…", true},
		{"перевод строки и табы", "Транспорт\nи\tлогистика", "Транспорт и логистика", false},
		{"нулевой пробел и RLO", "Ар\u200bенда\u202e", "Аренда", false},
		{"пустое", "", "без названия", false},
		{"пробелы", " \n\t ", "без названия", false},
		{"только невидимые", "\u200b\u202e", "без названия", false},
		{"кавычки сохраняются", "ООО «Ромашка» и \"Груша\"", "ООО «Ромашка» и \"Груша\"", false},
		{"эмодзи по рунам", strings.Repeat("💰", 61), strings.Repeat("💰", 59) + "…", true},
	}
	for _, c := range cases {
		got, trunc := cleanCategoryName(c.in)
		if got != c.want || trunc != c.truncated {
			t.Errorf("%s: %q (усечено=%v), ожидалось %q (усечено=%v)", c.name, got, trunc, c.want, c.truncated)
		}
	}
	if categoryNameRunes != 60 || categoryNoName != "без названия" {
		t.Errorf("константы: %d и %q, ожидались 60 и «без названия»", categoryNameRunes, categoryNoName)
	}
}
