package models_test

import (
	"encoding/json"
	"errors"
	"strings"
	"testing"

	"assistant-backend/internal/models"
)

func TestNormalizeFirstNameValid(t *testing.T) {
	cases := []struct{ name, in, want string }{
		{"кириллица", "Алексей", "Алексей"},
		{"двойное имя через дефис", "Анна-Мария", "Анна-Мария"},
		{"апостроф прямой", "О'Нил", "О'Нил"},
		{"апостроф typographic", "О\u2019Нил", "О\u2019Нил"},
		{"диакритика", "Zoë", "Zoë"},
		{"мусульманское имя", "Мухаммад", "Мухаммад"},
		{"пробелы по краям и внутри", " Иван  ", "Иван"},
		{"несколько пробелов внутри схлопываются", "Анна   Мария", "Анна Мария"},
		{"пробелы и нестандартные пробелы по краям обрезаются", "\u00a0 Иван \u2003", "Иван"},
		{"первая буква заглавная", "иван", "Иван"},
		{"первая заглавная, остальное как введено", "иВАН", "ИВАН"[:0] + "ИВАН"},
		{"латиница строчная", "zoë", "Zoë"},
		{"китайский", "李", "李"},
		{"арабский", "محمد", "محمد"},
		{"сочетаемый знак", "Jose\u0301", "Jose\u0301"},
		{"одна буква", "Я", "Я"},
		{"греческий", "Ελένη", "Ελένη"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			got, err := models.NormalizeFirstName(c.in)
			if err != nil {
				t.Fatalf("ошибка: %v", err)
			}
			if got != c.want {
				t.Errorf("получено %q, ожидалось %q", got, c.want)
			}
		})
	}
}

func TestNormalizeFirstNameInvalid(t *testing.T) {
	cases := []struct {
		name string
		in   string
		want models.FirstNameProblem
	}{
		{"пусто", "", models.FirstNameEmpty},
		{"только пробелы", "   ", models.FirstNameEmpty},
		{"только нестандартные пробелы", "\u00a0\u2003", models.FirstNameEmpty},
		{"цифры", "123", models.FirstNameBadCharacter},
		// Свойства, на которых держатся защитные проверки: невалидный UTF-8 превращается в U+FFFD (не буква) и отвергается и в начале, и внутри;
		// невидимая «буква» отвергается в начале (цикл проходит и по первой руне) так же, как внутри.
		{"невалидный UTF-8 в начале", "\xff\xfeИван", models.FirstNameBadCharacter},
		{"невалидный UTF-8 один", "\xff", models.FirstNameBadCharacter},
		{"невидимая буква в начале", "\u3164Иван", models.FirstNameBadCharacter},
		{"хангыль-заполнитель в начале", "\u115fИван", models.FirstNameBadCharacter},
		{"буква и цифра", "Иван1", models.FirstNameBadCharacter},
		{"эмодзи", "Иван\U0001f600", models.FirstNameBadCharacter},
		{"эмодзи отдельно", "\U0001f600", models.FirstNameBadCharacter},
		{"bidi RLO", "Иван\u202e", models.FirstNameBadCharacter},
		{"bidi LRE", "\u202aИван", models.FirstNameBadCharacter},
		{"bidi LRI", "Ив\u2066ан", models.FirstNameBadCharacter},
		{"bidi PDI", "Ив\u2069ан", models.FirstNameBadCharacter},
		{"zero-width space", "Ив\u200bан", models.FirstNameBadCharacter},
		{"zero-width joiner", "Ив\u200dан", models.FirstNameBadCharacter},
		{"zero-width в конце", "Иван\u200b", models.FirstNameBadCharacter},
		{"BOM", "\ufeffИван", models.FirstNameBadCharacter},
		{"управляющий символ", "Ив\x01ан", models.FirstNameBadCharacter},
		{"NUL", "Ив\x00ан", models.FirstNameBadCharacter},
		{"табуляция внутри", "Ив\tан", models.FirstNameBadCharacter},
		{"перевод строки внутри", "Ив\nан", models.FirstNameBadCharacter},
		{"неразрывный пробел внутри", "Ив\u00a0ан", models.FirstNameBadCharacter},
		{"html", "<script>", models.FirstNameBadCharacter},
		{"амперсанд", "Иван&", models.FirstNameBadCharacter},
		{"кавычка", "Ив\"ан", models.FirstNameBadCharacter},
		{"слэш", "Иван/Петр", models.FirstNameBadCharacter},
		{"обратный слэш", "Иван\\Петр", models.FirstNameBadCharacter},
		{"запятая", "Иван, Петр", models.FirstNameBadCharacter},
		{"точка", "Иван.", models.FirstNameBadCharacter},
		{"символ валюты", "Иван$", models.FirstNameBadCharacter},
		{"не с буквы: дефис", "-Иван", models.FirstNameBadCharacter},
		{"не с буквы: апостроф", "'Иван", models.FirstNameBadCharacter},
		{"только дефис", "-", models.FirstNameBadCharacter},
		{"начинается со знака", "\u0301Иван", models.FirstNameBadCharacter},
		{"невидимая буква: заполнитель хангыля", "Ив\u3164ан", models.FirstNameBadCharacter},
		{"невидимый вариативный селектор", "Ив\ufe0fан", models.FirstNameBadCharacter},
		{"невидимый соединитель графем", "Ив\u034fан", models.FirstNameBadCharacter},
		{"не UTF-8", "Ив\xffан", models.FirstNameBadCharacter},
		{"символ замены", "Ив\ufffdан", models.FirstNameBadCharacter},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			got, err := models.NormalizeFirstName(c.in)
			if err == nil {
				t.Fatalf("принято %q", got)
			}
			var fe *models.FirstNameError
			if !errors.As(err, &fe) {
				t.Fatalf("ошибка не *FirstNameError: %T", err)
			}
			if fe.Problem != c.want {
				t.Errorf("причина %d, ожидалась %d", fe.Problem, c.want)
			}
			if got != "" {
				t.Errorf("при ошибке возвращено значение %q", got)
			}
			// в тексте ошибки значения имени нет
			for _, part := range []string{strings.TrimSpace(c.in)} {
				if len(part) >= 2 && strings.Contains(err.Error(), part) {
					t.Errorf("в тексте ошибки есть значение: %q", err.Error())
				}
			}
		})
	}
}

// Длина считается в символах, а не в байтах: 40 букв кириллицы (80 байт) подходят, 41 нет.
func TestNormalizeFirstNameLengthInRunes(t *testing.T) {
	ok40 := strings.Repeat("я", 40)
	got, err := models.NormalizeFirstName(ok40)
	if err != nil {
		t.Fatalf("40 символов (80 байт): %v", err)
	}
	if len([]rune(got)) != 40 || got != "Я"+strings.Repeat("я", 39) {
		t.Errorf("получено %q", got)
	}
	_, err = models.NormalizeFirstName(strings.Repeat("я", 41))
	var fe *models.FirstNameError
	if !errors.As(err, &fe) || fe.Problem != models.FirstNameTooLong {
		t.Errorf("41 символ: %v", err)
	}
	// длина считается после нормализации: лишние пробелы не в счёт
	spaced := "Анна" + strings.Repeat(" ", 50) + "Мария"
	if _, err := models.NormalizeFirstName(spaced); err != nil {
		t.Errorf("пробелы схлопываются до проверки длины: %v", err)
	}
	// 40 символов латиницей и 40 с мульти-байтовыми буквами в одном имени
	mixed := strings.Repeat("a", 20) + strings.Repeat("ё", 20)
	if _, err := models.NormalizeFirstName(mixed); err != nil {
		t.Errorf("20 + 20: %v", err)
	}
	if models.MaxFirstNameLength != 40 {
		t.Errorf("предел %d", models.MaxFirstNameLength)
	}
}

// Ошибка не содержит значения и не меняется от того, что введено.
func TestFirstNameErrorHasNoValue(t *testing.T) {
	for _, in := range []string{"СекретноеИмя1", "СекретноеИмя" + strings.Repeat("я", 50), "СекретноеИмя<>", ""} {
		_, err := models.NormalizeFirstName(in)
		if err == nil {
			t.Fatalf("принято %q", in)
		}
		if strings.Contains(err.Error(), "Секретное") {
			t.Errorf("значение в тексте ошибки: %q", err.Error())
		}
		if !strings.HasPrefix(err.Error(), "некорректное имя") {
			t.Errorf("текст ошибки: %q", err.Error())
		}
	}
}

// Результат нормализации идемпотентен: повторный прогон ничего не меняет.
func TestNormalizeFirstNameIsIdempotent(t *testing.T) {
	for _, in := range []string{" иван  ", "О\u2019нил", "анна-мария", "Zoë"} {
		once, err := models.NormalizeFirstName(in)
		if err != nil {
			t.Fatal(err)
		}
		twice, err := models.NormalizeFirstName(once)
		if err != nil || twice != once {
			t.Errorf("%q \u2192 %q \u2192 %q (%v)", in, once, twice, err)
		}
	}
}

// Имя не сериализуется: модель кода при выводе в JSON имени не отдаёт (json:"-"), как и хэш.
func TestActivationCodeJSONHidesTheFirstName(t *testing.T) {
	code := models.ActivationCode{Label: "директор", FirstName: "Секретоимя", CodeHash: "hash"}
	data, err := json.Marshal(code)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(data), "Секретоимя") || strings.Contains(string(data), "first_name") || strings.Contains(string(data), "hash") {
		t.Errorf("в JSON кода есть имя или хэш: %s", data)
	}
	if !strings.Contains(string(data), "директор") {
		t.Errorf("метка пропала из JSON: %s", data)
	}
}
