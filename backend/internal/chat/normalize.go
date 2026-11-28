package chat

import (
	"regexp"
	"strings"
	"unicode"
)

// MaxQuestionRunes — предел длины вопроса (знаков): длиннее роутер не разбирает (причина ReasonTooLong).
const MaxQuestionRunes = 300

// maxTokens — сколько слов разбирается; лишние отбрасываются (защита от длинного мусора).
const maxTokens = 64

var explicitMonthRe = regexp.MustCompile(`(?:^|[^0-9])(20[0-9]{2})-(0[1-9]|1[0-2])(?:$|[^0-9])`)

// latinLookalikes — латинские буквы, похожие на русские: в слове, где есть кириллица, их заменяют (опечатка раскладкой).
var latinLookalikes = map[rune]rune{
	'a': 'а', 'c': 'с', 'e': 'е', 'o': 'о', 'p': 'р', 'x': 'х', 'y': 'у', 'k': 'к', 'm': 'м', 't': 'т', 'h': 'н',
}

// normalize превращает вопрос в слова: нижний регистр, «ё» как «е», всё кроме букв и цифр — пробел, повтор одной буквы три
// раза и больше сжимается до одной («скооолько»), латинские двойники в русском слове заменяются.
func normalize(s string) []string {
	s = strings.ToLower(strings.ToValidUTF8(s, " "))
	var b strings.Builder
	for _, r := range s {
		switch {
		case r == 'ё':
			b.WriteRune('е')
		case unicode.IsLetter(r) || unicode.IsDigit(r):
			b.WriteRune(r)
		default:
			b.WriteRune(' ')
		}
	}
	fields := strings.Fields(b.String())
	if len(fields) > maxTokens {
		fields = fields[:maxTokens]
	}
	for i, w := range fields {
		fields[i] = collapseRuns(fixLookalikes(w))
	}
	return fields
}

func fixLookalikes(w string) string {
	hasCyr := false
	for _, r := range w {
		if r >= 'а' && r <= 'я' {
			hasCyr = true
			break
		}
	}
	if !hasCyr {
		return w
	}
	return strings.Map(func(r rune) rune {
		if c, ok := latinLookalikes[r]; ok {
			return c
		}
		return r
	}, w)
}

// collapseRuns сжимает три и больше одинаковых БУКВЫ подряд до одной (цифры не трогает).
func collapseRuns(w string) string {
	rs := []rune(w)
	out := make([]rune, 0, len(rs))
	for i := 0; i < len(rs); {
		j := i
		for j < len(rs) && rs[j] == rs[i] {
			j++
		}
		if j-i >= 3 && unicode.IsLetter(rs[i]) {
			out = append(out, rs[i])
		} else {
			out = append(out, rs[i:j]...)
		}
		i = j
	}
	return string(out)
}

// explicitMonth находит в вопросе месяц, записанный как YYYY-MM («расходы 2026-03»).
func explicitMonth(question string) (year, month int, ok bool) {
	m := explicitMonthRe.FindStringSubmatch(question)
	if m == nil {
		return 0, 0, false
	}
	year = atoi(m[1])
	month = atoi(m[2])
	return year, month, true
}

func atoi(s string) int {
	n := 0
	for _, r := range s {
		n = n*10 + int(r-'0')
	}
	return n
}
