package chat

import "sort"

// Словарь сопоставляет слово вопроса с «лексемой»: приставка-корень (с одной опечаткой, если корень не короче пяти знаков),
// точное слово, исключения. Правила роутера опираются на лексемы (lexicon.go), а не на строки.

type lexName string

type lexeme struct {
	roots [][]rune // слово начинается с корня; корень от пяти знаков допускает одну опечатку (вставка, пропуск, замена, перестановка)
	exact [][]rune // слово целиком
	not   [][]rune // слово, которое начинается с такого корня (по тем же правилам), в лексему не входит
}

func runes(ss []string) [][]rune {
	out := make([][]rune, len(ss))
	for i, s := range ss {
		out[i] = []rune(s)
	}
	return out
}

// roots создаёт лексему из корней.
func roots(ss ...string) lexeme { return lexeme{roots: runes(ss)} }

// words создаёт лексему из точных слов.
func words(ss ...string) lexeme { return lexeme{exact: runes(ss)} }

func (l lexeme) and(w ...string) lexeme {
	l.exact = append(l.exact, runes(w)...)
	return l
}

func (l lexeme) rts(r ...string) lexeme {
	l.roots = append(l.roots, runes(r)...)
	return l
}

func (l lexeme) except(r ...string) lexeme {
	l.not = append(l.not, runes(r)...)
	return l
}

// match: слово принадлежит лексеме. fuzzy включает опечатку в корнях (и в исключениях).
func (l lexeme) match(tok []rune, fuzzy bool) bool {
	for _, n := range l.not {
		if prefixMatch(tok, n, fuzzy) {
			return false
		}
	}
	for _, e := range l.exact {
		if equalRunes(tok, e) {
			return true
		}
	}
	for _, r := range l.roots {
		if prefixMatch(tok, r, fuzzy) {
			return true
		}
	}
	return false
}

func equalRunes(a, b []rune) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

// fuzzyMinRoot — с какой длины корня допускается опечатка: короткие корни совпадают только точно.
const fuzzyMinRoot = 5

// prefixMatch — слово начинается с корня; при fuzzy корень от fuzzyMinRoot знаков допускает ровно одну опечатку в начале слова
// (первая буква при этом должна совпасть).
func prefixMatch(tok, root []rune, fuzzy bool) bool {
	n := len(root)
	if len(tok) >= n && equalRunes(tok[:n], root) {
		return true
	}
	if !fuzzy || n < fuzzyMinRoot || len(tok) == 0 || tok[0] != root[0] {
		return false
	}
	for _, l := range [3]int{n - 1, n, n + 1} {
		if l > len(tok) {
			l = len(tok)
		}
		if l < n-1 {
			continue
		}
		if osa(tok[:l], root) <= 1 {
			return true
		}
	}
	return false
}

// osa — расстояние Дамерау–Левенштейна (с перестановкой соседних, без повторных правок одного места).
func osa(a, b []rune) int {
	la, lb := len(a), len(b)
	d := make([][]int, la+1)
	for i := range d {
		d[i] = make([]int, lb+1)
		d[i][0] = i
	}
	for j := 0; j <= lb; j++ {
		d[0][j] = j
	}
	for i := 1; i <= la; i++ {
		for j := 1; j <= lb; j++ {
			cost := 1
			if a[i-1] == b[j-1] {
				cost = 0
			}
			d[i][j] = min3(d[i-1][j]+1, d[i][j-1]+1, d[i-1][j-1]+cost)
			if i > 1 && j > 1 && a[i-1] == b[j-2] && a[i-2] == b[j-1] {
				if v := d[i-2][j-2] + 1; v < d[i][j] {
					d[i][j] = v
				}
			}
		}
	}
	return d[la][lb]
}

func min3(a, b, c int) int {
	m := a
	if b < m {
		m = b
	}
	if c < m {
		m = c
	}
	return m
}

// feats — какие лексемы нашлись в каких словах вопроса.
type feats struct {
	n   int
	pos map[lexName][]int
}

// newFeats: слово сначала сверяется точно (слово или начало слова); опечатки допускаются только для слова, которое не узнала ни
// одна лексема. Так слово другой лексемы («день», «против», «оборот») не принимается за опечатку чужого корня.
func newFeats(tokens []string) *feats {
	f := &feats{n: len(tokens), pos: map[lexName][]int{}}
	for i, t := range tokens {
		r := []rune(t)
		found := false
		for name, lx := range lexicon {
			if lx.match(r, false) {
				f.pos[name] = append(f.pos[name], i)
				found = true
			}
		}
		if found {
			continue
		}
		for name, lx := range lexicon {
			if lx.match(r, true) {
				f.pos[name] = append(f.pos[name], i)
			}
		}
	}
	for _, ps := range f.pos {
		sort.Ints(ps)
	}
	return f
}

func (f *feats) check(n lexName) {
	if _, ok := lexicon[n]; !ok {
		panic("chat: неизвестная лексема " + string(n))
	}
}

// has — лексема встретилась хотя бы в одном слове.
func (f *feats) has(n lexName) bool {
	f.check(n)
	return len(f.pos[n]) > 0
}

func (f *feats) any(ns ...lexName) bool {
	for _, n := range ns {
		if f.has(n) {
			return true
		}
	}
	return false
}

// seq — лексемы идут по порядку, между соседними не больше gap слов (gap 0 — подряд).
func (f *feats) seq(gap int, ns ...lexName) bool {
	for _, n := range ns {
		f.check(n)
	}
	var walk func(i, from int) bool
	walk = func(i, from int) bool {
		if i == len(ns) {
			return true
		}
		for _, p := range f.pos[ns[i]] {
			if p >= from && (i == 0 || p <= from+gap) && walk(i+1, p+1) {
				return true
			}
		}
		return false
	}
	return walk(0, 0)
}
