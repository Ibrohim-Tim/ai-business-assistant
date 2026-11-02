package security

import (
	"regexp"
	"strings"
	"testing"
)

// Алфавит и формат записаны здесь отдельно от кода: тест, перебирающий список из кода, не заметит
// потерянного символа.
const specAlphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"

var codeFormat = regexp.MustCompile(`^[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}-[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}-[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}$`)

func TestGenerateActivationCodeFormat(t *testing.T) {
	seen := map[string]bool{}
	symbols := map[rune]bool{}
	for i := 0; i < 3000; i++ {
		code, err := GenerateActivationCode()
		if err != nil {
			t.Fatal(err)
		}
		if !codeFormat.MatchString(code) {
			t.Fatalf("формат XXXX-XXXX-XXXX нарушен: %q", code)
		}
		if seen[code] {
			t.Fatalf("код повторился за %d выдач: %q", i+1, code)
		}
		seen[code] = true
		for _, r := range code {
			symbols[r] = true
		}
	}
	// 36 000 символов на 32 буквы алфавита: каждая должна встретиться (потерянный символ или смещение).
	for _, r := range specAlphabet {
		if !symbols[r] {
			t.Errorf("символ %q ни разу не выпал", r)
		}
	}
	if symbols['-'] != true || len(symbols) != len(specAlphabet)+1 {
		t.Errorf("в кодах символов %d, ожидалось %d (алфавит и дефис)", len(symbols), len(specAlphabet)+1)
	}
}

func TestNormalizeActivationCode(t *testing.T) {
	const canon = "ABCDEFGHJKLM"
	cases := []struct{ name, in, want string }{
		{"с дефисами", "ABCD-EFGH-JKLM", canon},
		{"без дефисов", "ABCDEFGHJKLM", canon},
		{"нижний регистр", "abcd-efgh-jklm", canon},
		{"смешанный регистр без дефисов", "AbCdEfGhJkLm", canon},
		{"пробелы по краям", "  ABCD-EFGH-JKLM  ", canon},
		{"пробелы внутри", "ABCD EFGH JKLM", canon},
		{"табуляция и перевод строки", "ABCD\tEFGH\nJKLM\r\n", canon},
		{"неразрывный пробел", "ABCD\u00a0EFGH\u00a0JKLM", canon},
		{"пробелы вокруг дефисов", "ABCD - EFGH - JKLM", canon},
		{"лишние дефисы", "--ABCD--EFGH-JKLM-", canon},
		{"пустая строка", "", ""},
		{"только дефисы и пробелы", " - - ", ""},
		{"цифры сохраняются", "2345-6789-abcd", "23456789ABCD"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			if got := NormalizeActivationCode(c.in); got != c.want {
				t.Errorf("NormalizeActivationCode(%q) = %q, ожидалось %q", c.in, got, c.want)
			}
		})
	}

	// Другие тире (длинное, минус) не считаются дефисом: код с ними не совпадёт с выданным.
	if got := NormalizeActivationCode("ABCD\u2014EFGH"); got == "ABCDEFGH" {
		t.Error("длинное тире убрано как дефис")
	}
	// Нормализация идемпотентна и работает на сгенерированных кодах: 12 символов без дефисов.
	for i := 0; i < 50; i++ {
		code, _ := GenerateActivationCode()
		n := NormalizeActivationCode(code)
		if len(n) != 12 || strings.Contains(n, "-") || NormalizeActivationCode(n) != n {
			t.Fatalf("нормализация %q = %q", code, n)
		}
		if NormalizeActivationCode(strings.ToLower(code)) != n {
			t.Fatalf("регистр влияет на хэш: %q", code)
		}
	}
}

func TestHash(t *testing.T) {
	// Независимо посчитанные векторы HMAC-SHA256 (Python hmac): на ключе и значении из теста.
	if got := Hash("ABCDEFGHJKLM", "test-pepper-0123456789abcdef-0123456789"); got != "afd593a16348e567c37fdea75ebcf25cd6362da39d6f680f63546b9d278990ee" {
		t.Errorf("Hash = %s", got)
	}
	if got := Hash("v", "p"); got != "58f901aee6c0a1f820cf0b698bc961b4e0f3afaccd9332bcb9f1d2495846aaa5" {
		t.Errorf("Hash(v, p) = %s", got)
	}
	a := Hash("value", "pepper")
	if a != Hash("value", "pepper") {
		t.Error("хэш недетерминирован")
	}
	if a == Hash("value", "pepper2") || a == Hash("value2", "pepper") {
		t.Error("хэш не зависит от pepper или значения")
	}
	if !regexp.MustCompile(`^[0-9a-f]{64}$`).MatchString(a) {
		t.Errorf("хэш не 64 hex-символа нижнего регистра: %q", a)
	}
}

func TestGenerateAuthToken(t *testing.T) {
	re := regexp.MustCompile(`^[A-Za-z0-9_-]{43}$`) // 32 байта, base64url без padding
	seen := map[string]bool{}
	for i := 0; i < 500; i++ {
		tok, err := GenerateAuthToken()
		if err != nil {
			t.Fatal(err)
		}
		if !re.MatchString(tok) {
			t.Fatalf("формат токена: %q", tok)
		}
		if seen[tok] {
			t.Fatalf("токен повторился: %q", tok)
		}
		seen[tok] = true
	}
}

func TestIsValidActivationCode(t *testing.T) {
	cases := []struct {
		name string
		in   string
		want bool
	}{
		{"из алфавита, 12 символов", "ABCDEFGHJKLM", true},
		{"цифры алфавита", "234567892345", true},
		{"11 символов", "ABCDEFGHJKL", false},
		{"13 символов", "ABCDEFGHJKLMN", false},
		{"пустая строка", "", false},
		{"нуль вместо O", "ABCDEFGH0KLM", false},
		{"единица", "ABCDEFGH1KLM", false},
		{"буква I", "ABCDEFGHIKLM", false},
		{"буква O", "ABCDEFGHOKLM", false},
		{"нижний регистр (до нормализации)", "abcdefghjklm", false},
		{"дефис внутри", "ABCD-EFGHJKL", false},
		{"пробел внутри", "ABCD EFGHJKL", false},
		{"кириллическая А (2 байта) при длине 12 байт", "АВСДЕФ", false},
		{"12 байт, но не алфавит", "ААААААААААСС"[:12], false},
		{"эмодзи", "ABCDEFGH😀", false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			if got := IsValidActivationCode(c.in); got != c.want {
				t.Errorf("IsValidActivationCode(%q) = %v, ожидалось %v", c.in, got, c.want)
			}
		})
	}
	// Каждый выданный генератором код после нормализации проходит проверку.
	for i := 0; i < 200; i++ {
		code, _ := GenerateActivationCode()
		if n := NormalizeActivationCode(code); !IsValidActivationCode(n) {
			t.Fatalf("выданный код не проходит проверку: %q", code)
		}
	}
}

// Регистр меняется только у ASCII: «ſ» (U+017F) не становится S, «ı» (U+0131) — I, и такие строки не
// проходят проверку формата.
func TestNormalizeActivationCodeUppercasesOnlyASCII(t *testing.T) {
	cases := []struct{ name, in, want string }{
		{"длинная s", "ſſſſ-ſſſſ-ſſſſ", "ſſſſſſſſſſſſ"},
		{"турецкая i без точки", "ıııı-ıııı-ıııı", "ıııııııııııı"},
		{"ASCII рядом с длинной s", "abcd-efgh-jklſ", "ABCDEFGHJKLſ"},
		{"знак Кельвина остаётся как есть", "abcd-efgh-jklK", "ABCDEFGHJKLK"},
		{"ASCII строчные", "abcd-efgh-jklm", "ABCDEFGHJKLM"},
		{"кириллица не меняется", "аб", "аб"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			if got := NormalizeActivationCode(c.in); got != c.want {
				t.Errorf("NormalizeActivationCode(%q) = %q, ожидалось %q", c.in, got, c.want)
			}
		})
	}
	for _, in := range []string{"ſſſſſſſſſſſſ", "ıııııııııııı", "ABCDEFGHJKLſ", "ABCDEFGHJKLK"} {
		if IsValidActivationCode(NormalizeActivationCode(in)) {
			t.Errorf("%q прошёл проверку формата после нормализации", in)
		}
	}
	if !IsValidActivationCode(NormalizeActivationCode("ssssssssssss")) {
		t.Error("ASCII-строчные должны проходить, как раньше")
	}
}
