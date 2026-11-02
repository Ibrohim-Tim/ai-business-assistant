package models

import (
	"errors"
	"strings"
	"unicode"
	"unicode/utf8"
)

// MaxLabelLength — предельная длина метки (роли человека, названия устройства) в символах.
const MaxLabelLength = 64

// NormalizeLabel убирает пробелы по краям и проверяет метку: не длиннее MaxLabelLength символов и только
// печатные символы (unicode.IsPrint: буквы, цифры, знаки, обычный пробел). Отклоняются управляющие символы
// (в том числе перевод строки и табуляция), невидимые символы форматирования (U+200B, U+202E и подобные) и
// все пробелы, кроме обычного, например неразрывный; такие пробелы по краям не ошибка, а обрезаются, как и
// любые другие. Пустая метка допустима только при allowEmpty (название устройства необязательно, роль в
// коде активации обязательна).
func NormalizeLabel(raw string, allowEmpty bool) (string, error) {
	label := strings.TrimSpace(raw)
	if !utf8.ValidString(label) {
		return "", errors.New("метка не в UTF-8")
	}
	if label == "" && !allowEmpty {
		return "", errors.New("метка не может быть пустой")
	}
	if utf8.RuneCountInString(label) > MaxLabelLength {
		return "", errors.New("метка длиннее 64 символов")
	}
	for _, r := range label {
		if !unicode.IsPrint(r) {
			return "", errors.New("метка содержит недопустимые символы (управляющие, невидимые или нестандартные пробелы)")
		}
	}
	return label, nil
}
