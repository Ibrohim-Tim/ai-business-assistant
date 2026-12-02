package chatllm

import (
	"regexp"
	"strconv"
	"strings"
	"time"
)

// Факты ответа и разбор чисел и дат в тексте. Факты собираются из строк результатов инструментов (то, что видела модель), а
// проверка текста модели сравнивает с ними каждое число, дату, месяц и год. Знак числа не учитывается (направление проверяется
// словами), масштабные слова и числа прописью не принимаются вовсе (verify.go).

// Unit — единица рядом с числом.
type Unit string

const (
	UnitNone Unit = ""
	UnitRub  Unit = "rub"
	UnitPct  Unit = "pct"
	UnitDay  Unit = "day"
)

// Mention — число, дата, месяц или год, найденные в тексте.
type Mention struct {
	Kind  MentionKind
	Text  string
	Value string // число без разделителей, точка как десятичный разделитель
	Unit  Unit
	Day   int
	Month time.Month
	Year  int
}

// MentionKind — вид упоминания.
type MentionKind int

const (
	MNumber    MentionKind = iota // число, возможно с единицей
	MFullDate                     // «29 сентября 2026»
	MDayMonth                     // «29 сентября»
	MMonthYear                    // «август 2026»
	MYear                         // «2026»
	MMonth                        // «августе»
)

// Регулярные выражения: разделители разрядов (обычный, неразрывный, узкий пробел), десятичная запятая или точка, знак рубля.
var (
	numRe  = regexp.MustCompile(`\d{1,3}(?:[\x{00a0}\x{202f}\x{2009} ]\d{3})+(?:[.,]\d+)?|\d+(?:[.,]\d+)?`)
	wordRe = regexp.MustCompile(`\p{L}+`)
)

// monthStems: основы названий месяцев; май распознаётся только целыми формами (иначе «мая» совпало бы с чужими словами).
var monthStems = []struct {
	stem  string
	month time.Month
}{
	{"январ", time.January}, {"феврал", time.February}, {"март", time.March}, {"апрел", time.April},
	{"июн", time.June}, {"июл", time.July}, {"август", time.August}, {"сентябр", time.September},
	{"октябр", time.October}, {"ноябр", time.November}, {"декабр", time.December},
}

var mayForms = map[string]bool{"май": true, "мая": true, "мае": true, "маю": true, "маем": true}

// monthOf — месяц по слову в любом падеже (нижний регистр).
func monthOf(word string) (time.Month, bool) {
	w := strings.ToLower(word)
	if mayForms[w] {
		return time.May, true
	}
	for _, m := range monthStems {
		if strings.HasPrefix(w, m.stem) && len([]rune(w))-len([]rune(m.stem)) <= 3 {
			return m.month, true
		}
	}
	return 0, false
}

func normalizeNumber(s string) string {
	s = strings.NewReplacer("\u00a0", "", "\u202f", "", "\u2009", "", " ", "", ",", ".").Replace(s)
	if strings.Contains(s, ".") {
		s = strings.TrimRight(strings.TrimRight(s, "0"), ".")
	}
	return s
}

type span struct{ start, end int }

// Scan находит в тексте даты, месяцы, годы и числа. Числа, вошедшие в дату или год, отдельными числами не считаются.
func Scan(text string) []Mention {
	var out []Mention
	used := make([]bool, len(text)+1)
	mark := func(s span) {
		for i := s.start; i < s.end && i < len(used); i++ {
			used[i] = true
		}
	}
	free := func(s span) bool {
		for i := s.start; i < s.end; i++ {
			if used[i] {
				return false
			}
		}
		return true
	}
	type word struct {
		sp    span
		month time.Month
		isMon bool
	}
	var words []word
	for _, loc := range wordRe.FindAllStringIndex(text, -1) {
		w := word{sp: span{loc[0], loc[1]}}
		w.month, w.isMon = monthOf(text[loc[0]:loc[1]])
		words = append(words, w)
	}
	nums := numRe.FindAllStringIndex(text, -1)

	// «29 сентября 2026», «29 сентября»: число 1–31, пробел, название месяца, необязательный год
	// «август 2026»: месяц и четыре цифры года
	for _, w := range words {
		if !w.isMon || !free(w.sp) {
			continue
		}
		year := 0
		yearSpan := span{}
		for _, nl := range nums {
			if nl[0] > w.sp.end && isSpacesOnly(text[w.sp.end:nl[0]]) && nl[1]-nl[0] == 4 {
				if y, err := strconv.Atoi(text[nl[0]:nl[1]]); err == nil && y >= 2000 && y <= 2099 {
					year, yearSpan = y, span{nl[0], nl[1]}
				}
			}
		}
		dayFound := false
		for _, nl := range nums {
			if nl[1] <= w.sp.start && isSpacesOnly(text[nl[1]:w.sp.start]) && w.sp.start > nl[1] && nl[1]-nl[0] <= 2 {
				if d, err := strconv.Atoi(text[nl[0]:nl[1]]); err == nil && d >= 1 && d <= 31 && free(span{nl[0], nl[1]}) {
					dayFound = true
					full := span{nl[0], w.sp.end}
					m := Mention{Kind: MDayMonth, Day: d, Month: w.month}
					if year != 0 {
						m.Kind, m.Year = MFullDate, year
						full.end = yearSpan.end
						mark(yearSpan)
					}
					m.Text = text[full.start:full.end]
					mark(full)
					out = append(out, m)
					break
				}
			}
		}
		if !dayFound {
			if year != 0 {
				full := span{w.sp.start, yearSpan.end}
				out = append(out, Mention{Kind: MMonthYear, Month: w.month, Year: year, Text: text[full.start:full.end]})
				mark(full)
			} else {
				out = append(out, Mention{Kind: MMonth, Month: w.month, Text: text[w.sp.start:w.sp.end]})
				mark(w.sp)
			}
		}
	}

	// числа и годы
	for _, nl := range nums {
		s := span{nl[0], nl[1]}
		if !free(s) {
			continue
		}
		raw := text[nl[0]:nl[1]]
		if len(raw) == 4 {
			if y, err := strconv.Atoi(raw); err == nil && y >= 2000 && y <= 2099 {
				out = append(out, Mention{Kind: MYear, Year: y, Text: raw})
				mark(s)
				continue
			}
		}
		out = append(out, Mention{Kind: MNumber, Text: raw, Value: normalizeNumber(raw), Unit: unitAfter(text[nl[1]:])})
		mark(s)
	}
	return out
}

func isSpacesOnly(s string) bool {
	if s == "" {
		return false
	}
	for _, r := range s {
		if r != ' ' && r != 0x00a0 && r != 0x202f && r != 0x2009 {
			return false
		}
	}
	return true
}

// unitAfter определяет единицу по тому, что стоит сразу после числа: рубль, процент, дни.
func unitAfter(rest string) Unit {
	t := strings.TrimLeft(rest, " \u00a0\u202f\u2009")
	switch {
	case strings.HasPrefix(t, "\u20bd"), strings.HasPrefix(t, "руб"):
		return UnitRub
	case strings.HasPrefix(rest, "%"):
		return UnitPct
	}
	r := []rune(t)
	if len(r) >= 2 && strings.ToLower(string(r[:2])) == "дн" {
		return UnitDay
	}
	if strings.HasPrefix(strings.ToLower(t), "день") {
		return UnitDay
	}
	return UnitNone
}

// FactSet — факты одного ответа.
type FactSet struct {
	nums       map[string]bool // «значение|единица»
	numValues  map[string]bool // значение с любой единицей
	fullDates  map[[3]int]bool // год, месяц, день
	dayMonths  map[[2]int]bool // месяц, день
	monthYears map[[2]int]bool // год, месяц
	years      map[int]bool
	months     map[time.Month]bool
	up, down   bool // в результатах есть рост или снижение (слова и знаки): текст модели не может утверждать то, чего в данных нет
}

// NewFactSet создаёт пустой набор фактов.
func NewFactSet() *FactSet {
	return &FactSet{nums: map[string]bool{}, numValues: map[string]bool{}, fullDates: map[[3]int]bool{},
		dayMonths: map[[2]int]bool{}, monthYears: map[[2]int]bool{}, years: map[int]bool{}, months: map[time.Month]bool{}}
}

// Add записывает как факты все числа, даты, месяцы и годы текста.
func (f *FactSet) Add(text string) {
	f.addDirection(text)
	for _, m := range Scan(text) {
		switch m.Kind {
		case MNumber:
			f.nums[m.Value+"|"+string(m.Unit)] = true
			f.numValues[m.Value] = true
		case MFullDate:
			f.fullDates[[3]int{m.Year, int(m.Month), m.Day}] = true
			f.dayMonths[[2]int{int(m.Month), m.Day}] = true
			f.monthYears[[2]int{m.Year, int(m.Month)}] = true
			f.years[m.Year] = true
			f.months[m.Month] = true
		case MDayMonth:
			f.dayMonths[[2]int{int(m.Month), m.Day}] = true
			f.months[m.Month] = true
		case MMonthYear:
			f.monthYears[[2]int{m.Year, int(m.Month)}] = true
			f.years[m.Year] = true
			f.months[m.Month] = true
		case MYear:
			f.years[m.Year] = true
		case MMonth:
			f.months[m.Month] = true
		}
	}
}

// Has проверяет одно упоминание. Число с единицей (рубли, проценты, дни) обязано совпасть и по единице; число без единицы
// достаточно найти среди фактов с любой единицей.
func (f *FactSet) Has(m Mention) bool {
	switch m.Kind {
	case MNumber:
		if m.Unit == UnitNone {
			return f.numValues[m.Value]
		}
		return f.nums[m.Value+"|"+string(m.Unit)]
	case MFullDate:
		return f.fullDates[[3]int{m.Year, int(m.Month), m.Day}]
	case MDayMonth:
		return f.dayMonths[[2]int{int(m.Month), m.Day}]
	case MMonthYear:
		return f.monthYears[[2]int{m.Year, int(m.Month)}]
	case MYear:
		return f.years[m.Year]
	case MMonth:
		return f.months[m.Month]
	}
	return false
}
