package chatllm

import (
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"

	"assistant-backend/internal/insights"
)

// Проверка текста модели. Текст допускается к показу, только если каждое число, дата, месяц, год и имя в нём следуют из результатов
// инструментов этого ответа, нет совета, нет разметки и ссылок. Любое нарушение отбрасывает ВЕСЬ текст: пользователь видит блоки
// кода. Причина возвращается закрытым кодом (в журнал идёт он, а не текст).

// Reason — причина отказа из закрытого списка.
type Reason string

const (
	ReasonNone      Reason = ""
	ReasonEmpty     Reason = "empty"
	ReasonLength    Reason = "length"
	ReasonMarkup    Reason = "markup"
	ReasonLanguage  Reason = "language"
	ReasonSelf      Reason = "self_reference"
	ReasonToken     Reason = "unknown_token"
	ReasonScale     Reason = "scale_word"
	ReasonApprox    Reason = "approximate"
	ReasonSpelled   Reason = "spelled_number"
	ReasonAdvice    Reason = "advice"
	ReasonNumber    Reason = "number"
	ReasonDate      Reason = "date"
	ReasonDirection Reason = "direction"
)

// MaxAnalysisRunes — предел длины текста модели.
const MaxAnalysisRunes = 700

// Verdict — исход проверки.
type Verdict struct {
	OK     bool
	Reason Reason
}

func fail(r Reason) Verdict { return Verdict{Reason: r} }

// wordList собирает регулярное выражение «целое слово из списка» (границы по буквам, без учёта регистра).
func wordList(words ...string) *regexp.Regexp {
	return regexp.MustCompile(`(?i)(?:^|[^\p{L}])(?:` + strings.Join(words, "|") + `)(?:[^\p{L}]|$)`)
}

var (
	scaleRe  = wordList(`тыс`, `тысяч\p{L}*`, `тыщ\p{L}*`, `млн`, `миллион\p{L}*`, `млрд`, `миллиард\p{L}*`)
	approxRe = wordList(`около`, `примерно`, `приблизительно`, `порядка`, `почти`, `ориентировочно`, `где-то`, `плюс-минус`)
	// числа прописью: нуль, один…девять, десять…двадцать, десятки, сотни, «полтора», «половина»
	spelledRe = wordList(`ноль`, `нуль`, `один`, `одна`, `одно`, `одни`, `одного`, `одной`, `одним`, `одному`, `двух`, `два`, `две`, `двум`, `двумя`,
		`три`, `трёх`, `трех`, `трем`, `тремя`, `четыре`, `четырёх`, `четырех`, `четырем`, `пять`, `пяти`, `шесть`, `шести`, `семь`, `семи`,
		`восемь`, `восьми`, `девять`, `девяти`, `десять`, `десяти`, `одиннадцать`, `двенадцать`, `тринадцать`, `четырнадцать`, `пятнадцать`,
		`шестнадцать`, `семнадцать`, `восемнадцать`, `девятнадцать`, `двадцать`, `тридцать`, `сорок`, `пятьдесят`, `шестьдесят`, `семьдесят`,
		`восемьдесят`, `девяносто`, `сто`, `двести`, `триста`, `четыреста`, `пятьсот`, `шестьсот`, `семьсот`, `восемьсот`, `девятьсот`,
		`полтора`, `полторы`, `половина`, `половину`, `половины`, `сотня`, `сотни`, `десяток`)
	adviceExactRe = wordList(`стоит`, `следует`, `нужно`, `необходимо`, `надо`, `советую`, `предлагаю`, `пора`, `советуем`, `рекомендую`)
	selfRe        = regexp.MustCompile(`(?i)языков|нейросет|искусственн|chatgpt|gigachat|yandexgpt`)
	markupRe      = regexp.MustCompile("(?i)https?:|www\\.|\\]\\(|<|>|```|\\*\\*|__|~~|\\||@|^\\s*[#*•>-]|\\n\\s*[#*•>-]|&[a-z]+;")
	upRe          = regexp.MustCompile(`(?i)(?:^|[^\p{L}])(?:вырос|выраст|рост|растут|растет|растёт|увелич|подорож|повыс|взлет|скач)`)
	downRe        = regexp.MustCompile(`(?i)(?:^|[^\p{L}])(?:снизил|сниж|упал|упад|падени|падает|сократ|уменьш|дешевл|спад|провал)`)
	signUpRe      = regexp.MustCompile(`\+\s?\d`)
	signDownRe    = regexp.MustCompile(`\x{2212}\s?\d`)
)

// Verify проверяет текст модели с токенами по фактам ответа. Токены имён вырезаются до поиска чисел и должны быть из таблицы nm.
func Verify(text string, facts *FactSet, nm *Namer) Verdict {
	trimmed := strings.TrimSpace(text)
	switch {
	case trimmed == "":
		return fail(ReasonEmpty)
	case utf8.RuneCountInString(trimmed) > MaxAnalysisRunes:
		return fail(ReasonLength)
	case markupRe.MatchString(trimmed):
		return fail(ReasonMarkup)
	case !mostlyCyrillic(trimmed):
		return fail(ReasonLanguage)
	case selfRe.MatchString(trimmed):
		return fail(ReasonSelf)
	}
	stripped, _, err := nm.Strip(trimmed)
	if err != nil {
		return fail(ReasonToken)
	}
	switch {
	case scaleRe.MatchString(stripped):
		return fail(ReasonScale)
	case approxRe.MatchString(stripped):
		return fail(ReasonApprox)
	case spelledRe.MatchString(stripped):
		return fail(ReasonSpelled)
	case hasAdvice(stripped):
		return fail(ReasonAdvice)
	}
	for _, m := range Scan(stripped) {
		if !facts.Has(m) {
			if m.Kind == MNumber {
				return fail(ReasonNumber)
			}
			return fail(ReasonDate)
		}
	}
	if upRe.MatchString(stripped) && !facts.up || downRe.MatchString(stripped) && !facts.down {
		return fail(ReasonDirection)
	}
	return Verdict{OK: true}
}

// Finalize проверяет текст с токенами и только после успеха подставляет настоящие имена (имя с цифрами вроде «Склад 77» не должно
// ни пройти, ни провалить проверку чисел). Возвращает текст с настоящими именами.
func Finalize(text string, facts *FactSet, nm *Namer) (string, Verdict) {
	v := Verify(text, facts, nm)
	if !v.OK {
		return "", v
	}
	restored, err := nm.Restore(strings.TrimSpace(text))
	if err != nil {
		return "", fail(ReasonToken)
	}
	return restored, v
}

func hasAdvice(text string) bool {
	low := strings.ToLower(strings.ReplaceAll(text, "ё", "е"))
	for _, stem := range insights.AdviceStems() {
		if strings.Contains(low, strings.ReplaceAll(stem, "ё", "е")) {
			return true
		}
	}
	return adviceExactRe.MatchString(text)
}

// mostlyCyrillic: латиница не больше десятой части букв (названия клиента с латиницей уходят токенами, а не в текст модели).
func mostlyCyrillic(s string) bool {
	var letters, latin int
	for _, r := range s {
		if unicode.IsLetter(r) {
			letters++
			if r < 0x250 {
				latin++
			}
		}
	}
	return letters == 0 || latin*10 <= letters
}

// Направление: по словам и знакам результатов («вырос», «+25 000 \u20bd»).
func (f *FactSet) addDirection(text string) {
	if upRe.MatchString(text) || signUpRe.MatchString(text) {
		f.up = true
	}
	if downRe.MatchString(text) || signDownRe.MatchString(text) {
		f.down = true
	}
}
