package models

import (
	"strings"
	"testing"
)

func TestNormalizeLabel(t *testing.T) {
	cyr64 := strings.Repeat("я", 64) // 128 байт, 64 символа: длина считается в символах
	cases := []struct {
		name       string
		in         string
		allowEmpty bool
		want       string
		wantErr    bool
	}{
		{"обычная роль", "директор", false, "директор", false},
		{"пробелы по краям убираются", "  главный бухгалтер \t", false, "главный бухгалтер", false},
		{"внутренние пробелы сохраняются", "финансовый  директор", false, "финансовый  директор", false},
		{"ровно 64 символа", cyr64, false, cyr64, false},
		{"65 символов", cyr64 + "я", false, "", true},
		{"пустая при обязательной", "", false, "", true},
		{"одни пробелы при обязательной", " \t ", false, "", true},
		{"пустая при необязательной", "", true, "", false},
		{"одни пробелы при необязательной", "   ", true, "", false},
		{"перевод строки внутри", "ди\nректор", false, "", true},
		{"табуляция внутри", "ди\tректор", false, "", true},
		{"нулевой байт", "ди\x00ректор", true, "", true},
		{"недопустимый UTF-8", "ди\xffректор", false, "", true},
		{"U+202E (переключатель направления) внутри", "ди\u202eректор", false, "", true},
		{"U+202E в конце", "директор\u202e", false, "", true},
		{"U+200B (пробел нулевой ширины) внутри", "ди\u200bректор", false, "", true},
		{"одна U+200B при необязательной метке", "\u200b", true, "", true},
		{"неразрывный пробел внутри", "главный\u00a0бухгалтер", false, "", true},
		{"неразрывный пробел по краям обрезается", "\u00a0директор\u00a0", false, "директор", false},
		{"U+00AD (мягкий перенос) внутри", "ди\u00adректор", false, "", true},
		{"U+FEFF (метка порядка байтов) в начале", "\ufeffдиректор", false, "", true},
		{"кириллица, цифры, пробел и дефис проходят", "Директор-2 отдела 3", false, "Директор-2 отдела 3", false},
		{"латиница и точка проходят", "CFO, North Region.", false, "CFO, North Region.", false},
		{"65 символов после обрезки пробелов", " " + cyr64 + "я ", false, "", true},
		{"64 символа после обрезки пробелов", " " + cyr64 + " ", false, cyr64, false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			got, err := NormalizeLabel(c.in, c.allowEmpty)
			if (err != nil) != c.wantErr {
				t.Fatalf("ошибка %v, ожидалась ошибка: %v", err, c.wantErr)
			}
			if got != c.want {
				t.Errorf("получено %q, ожидалось %q", got, c.want)
			}
		})
	}
	if MaxLabelLength != 64 {
		t.Errorf("MaxLabelLength = %d, по ТЗ 64", MaxLabelLength)
	}
}
