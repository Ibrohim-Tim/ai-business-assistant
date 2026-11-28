package models

import (
	"strings"
	"unicode"
	"unicode/utf8"
)

// MaxFirstNameLength — предельная длина имени (в символах, не в байтах) после нормализации.
const MaxFirstNameLength = 40

// FirstNameProblem — чем имя не подошло. Это причина вида «слишком длинное», само значение в ошибку не попадает никогда:
// имя нельзя печатать ни в сообщениях команд, ни в журналах.
type FirstNameProblem int

const (
	FirstNameEmpty        FirstNameProblem = iota // пусто после обрезки пробелов
	FirstNameTooLong                              // длиннее MaxFirstNameLength символов
	FirstNameBadCharacter                         // символы, которых в имени быть не должно, или имя не с буквы
)

// FirstNameError — типизированная ошибка проверки имени.
type FirstNameError struct{ Problem FirstNameProblem }

func (e *FirstNameError) Error() string {
	switch e.Problem {
	case FirstNameEmpty:
		return "некорректное имя (пустое)"
	case FirstNameTooLong:
		return "некорректное имя (слишком длинное)"
	default:
		return "некорректное имя (недопустимые символы)"
	}
}

// invisibleLetters — знаки категорий L и M, которые ничего не рисуют (заполнители хангыля, соединитель графем, вариативные
// селекторы, невидимые кхмерские гласные): имя из них выглядело бы пустым. Остальные невидимые знаки (форматирование,
// управляющие, нестандартные пробелы) категориями L и M не допускаются и так.
var invisibleLetters = &unicode.RangeTable{
	R16: []unicode.Range16{
		{Lo: 0x034F, Hi: 0x034F, Stride: 1},
		{Lo: 0x115F, Hi: 0x1160, Stride: 1},
		{Lo: 0x17B4, Hi: 0x17B5, Stride: 1},
		{Lo: 0x180B, Hi: 0x180D, Stride: 1},
		{Lo: 0x3164, Hi: 0x3164, Stride: 1},
		{Lo: 0xFE00, Hi: 0xFE0F, Stride: 1},
		{Lo: 0xFFA0, Hi: 0xFFA0, Stride: 1},
	},
	R32: []unicode.Range32{
		{Lo: 0xE0100, Hi: 0xE01EF, Stride: 1},
	},
}

// NormalizeFirstName проверяет и приводит к виду для хранения имя человека для приветствия.
//
//   - пробелы по краям обрезаются, подряд идущие обычные пробелы внутри схлопываются в один;
//   - пустое после обрезки имя ошибка: «имя не указано» команда выражает отсутствием флага, а не пустым значением;
//   - длина 1–MaxFirstNameLength символов (рун, не байт) после нормализации;
//   - разрешены буквы любых алфавитов (категория L), сочетаемые знаки (M), обычный пробел, дефис, апостроф ' и ’; имя начинается с
//     буквы. Отклоняются цифры, прочие знаки (< > & " / \ и подобные), эмодзи, управляющие символы (в том числе табуляция и
//     перевод строки внутри), символы форматирования (zero-width, bidi-управляющие U+202A–U+202E, U+2066–U+2069), нестандартные
//     пробелы внутри и невидимые «буквы» (invisibleLetters);
//   - первая буква приводится к заглавной, остальное как введено.
//
// Ошибка всегда *FirstNameError без значения имени.
func NormalizeFirstName(raw string) (string, error) {
	if !utf8.ValidString(raw) {
		return "", &FirstNameError{FirstNameBadCharacter}
	}
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return "", &FirstNameError{FirstNameEmpty}
	}
	// Схлопывание: только обычные пробелы подряд. Любой другой пробельный или управляющий знак внутри не схлопывается, а отклоняется ниже.
	var b strings.Builder
	prevSpace := false
	for _, r := range trimmed {
		if r == ' ' {
			if prevSpace {
				continue
			}
			prevSpace = true
		} else {
			prevSpace = false
		}
		b.WriteRune(r)
	}
	name := b.String()

	if utf8.RuneCountInString(name) > MaxFirstNameLength {
		return "", &FirstNameError{FirstNameTooLong}
	}
	first, _ := utf8.DecodeRuneInString(name)
	if !unicode.IsLetter(first) || unicode.Is(invisibleLetters, first) {
		return "", &FirstNameError{FirstNameBadCharacter}
	}
	for _, r := range name {
		switch {
		case r == ' ', r == '-', r == '\'', r == '\u2019':
		case unicode.Is(invisibleLetters, r):
			return "", &FirstNameError{FirstNameBadCharacter}
		case unicode.IsLetter(r), unicode.IsMark(r):
		default:
			return "", &FirstNameError{FirstNameBadCharacter}
		}
	}
	return string(unicode.ToUpper(first)) + name[utf8.RuneLen(first):], nil
}
