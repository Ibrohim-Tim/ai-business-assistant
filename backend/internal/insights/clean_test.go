package insights

import (
	"strings"
	"testing"
	"unicode/utf8"
)

// cleanClientText параметризован пределом и заменой пустого текста: пределы и замена для
// сроков (80, «без названия») проверяются в тестах сроков, здесь — другие значения.
func TestCleanClientTextHonoursItsParameters(t *testing.T) {
	cases := []struct {
		name      string
		in        string
		max       int
		fallback  string
		want      string
		truncated bool
	}{
		{"короткий предел", "Транспорт и логистика", 10, "—", "Транспорт…", true},
		{"ровно предел", "Транспорт", 9, "—", "Транспорт", false},
		{"на руну больше", "Транспорт1", 9, "—", "Транспор…", true},
		{"предел два", "абв", 2, "—", "а…", true},
		{"предел два, помещается", "аб", 2, "—", "аб", false},
		{"своя замена пустого", "  \n ", 10, "без категории", "без категории", false},
		{"своя замена из невидимых", "\u200b\u202e", 10, "без категории", "без категории", false},
		{"замена не усекается", "", 2, "длиннее предела", "длиннее предела", false},
		{"пробел перед многоточием срезается", "аб вгд", 4, "—", "аб…", true},
		{"эмодзи по рунам", strings.Repeat("💰", 6), 4, "—", "💰💰💰…", true},
	}
	for _, c := range cases {
		got, trunc := cleanClientText(c.in, c.max, c.fallback)
		if got != c.want || trunc != c.truncated {
			t.Errorf("%s: %q (усечено=%v), ожидалось %q (усечено=%v)", c.name, got, trunc, c.want, c.truncated)
		}
		if got != c.fallback && utf8.RuneCountInString(got) > c.max {
			t.Errorf("%s: %q длиннее предела %d", c.name, got, c.max)
		}
	}
}

// Предел меньше двух — ошибка вызова, а не молчаливое «…».
func TestCleanClientTextPanicsOnTooSmallLimit(t *testing.T) {
	for _, limit := range []int{1, 0, -5} {
		txPanics(t, "предел", func() { cleanClientText("текст", limit, "—") })
	}
}
