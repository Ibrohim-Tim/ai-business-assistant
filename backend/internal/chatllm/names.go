package chatllm

import (
	"errors"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"unicode"
)

// Токены вместо имён. Контрагенты, подразделения и ФИО уходят модели только токенами «Контрагент №3», обратная подстановка
// делается на сервере после проверки текста. Таблица соответствия живёт только в памяти одного запроса.

// Kind — вид имени.
type Kind string

const (
	KindCounterparty Kind = "Контрагент"
	KindEmployee     Kind = "Сотрудник"
	KindDepartment   Kind = "Подразделение"
)

// ErrUnknownToken — в тексте токен, которого не было в данных этого запроса.
var ErrUnknownToken = errors.New("chatllm: неизвестный токен имени")

// tokenRe находит токен в любой форме падежа: «Контрагент №3», «Контрагента №3», «Контрагентом № 3».
var tokenRe = regexp.MustCompile(`(Контрагент|Сотрудник|Подразделение)(?:а|у|ом|е|ы|ов|ам|ами|ах)?\s?№\s?(\d+)`)

// Namer — таблица имён одного запроса.
type Namer struct {
	tokens map[string]string // настоящее имя → токен
	names  map[string]string // токен → настоящее имя
	counts map[Kind]int
}

// NewNamer создаёт пустую таблицу.
func NewNamer() *Namer {
	return &Namer{tokens: map[string]string{}, names: map[string]string{}, counts: map[Kind]int{}}
}

// Token возвращает токен имени (создаёт при первом обращении). Пустое имя токена не получает.
func (n *Namer) Token(kind Kind, raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	if t, ok := n.tokens[raw]; ok {
		return t
	}
	n.counts[kind]++
	t := string(kind) + " №" + strconv.Itoa(n.counts[kind])
	n.tokens[raw] = t
	n.names[t] = raw
	return t
}

// Known — токен есть в таблице.
func (n *Namer) Known(token string) bool { _, ok := n.names[token]; return ok }

// Mask заменяет в тексте все известные настоящие имена токенами (длинные имена раньше коротких, по границам слов).
func (n *Namer) Mask(text string) string {
	raws := make([]string, 0, len(n.tokens))
	for raw := range n.tokens {
		raws = append(raws, raw)
	}
	sort.Slice(raws, func(i, j int) bool {
		if len([]rune(raws[i])) != len([]rune(raws[j])) {
			return len([]rune(raws[i])) > len([]rune(raws[j]))
		}
		return raws[i] < raws[j]
	})
	for _, raw := range raws {
		text = replaceWord(text, raw, n.tokens[raw])
	}
	return text
}

// replaceWord заменяет вхождения name целыми словами: слева и справа не буква и не цифра.
func replaceWord(text, name, with string) string {
	if name == "" {
		return text
	}
	var out strings.Builder
	rest := text
	for {
		i := strings.Index(rest, name)
		if i < 0 {
			out.WriteString(rest)
			return out.String()
		}
		before := []rune(rest[:i])
		after := []rune(rest[i+len(name):])
		okLeft := len(before) == 0 || !isWordRune(before[len(before)-1])
		okRight := len(after) == 0 || !isWordRune(after[0])
		out.WriteString(rest[:i])
		if okLeft && okRight {
			out.WriteString(with)
		} else {
			out.WriteString(name)
		}
		rest = rest[i+len(name):]
	}
}

func isWordRune(r rune) bool { return unicode.IsLetter(r) || unicode.IsDigit(r) }

// Strip вырезает токены из текста (для поиска чисел: «3» в «№3» не число ответа) и возвращает текст без них и найденные токены
// в нормальной форме. Токен в тексте, которого нет в таблице, — ErrUnknownToken.
func (n *Namer) Strip(text string) (string, []string, error) {
	var found []string
	var bad bool
	out := tokenRe.ReplaceAllStringFunc(text, func(m string) string {
		sub := tokenRe.FindStringSubmatch(m)
		token := sub[1] + " №" + sub[2]
		if !n.Known(token) {
			bad = true
		}
		found = append(found, token)
		return " "
	})
	if bad {
		return out, found, ErrUnknownToken
	}
	return out, found, nil
}

// Restore подставляет настоящие имена вместо токенов (любой падеж токена заменяется именем как есть). Неизвестный токен — ошибка.
func (n *Namer) Restore(text string) (string, error) {
	var bad bool
	out := tokenRe.ReplaceAllStringFunc(text, func(m string) string {
		sub := tokenRe.FindStringSubmatch(m)
		raw, ok := n.names[sub[1]+" №"+sub[2]]
		if !ok {
			bad = true
			return m
		}
		return raw
	})
	if bad {
		return "", ErrUnknownToken
	}
	return out, nil
}
