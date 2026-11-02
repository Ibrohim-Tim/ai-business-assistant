package accounts_test

import (
	"bytes"
	"strings"
	"testing"
	"time"
	"unicode"

	"github.com/google/uuid"

	"assistant-backend/internal/accounts"
)

func TestSanitize(t *testing.T) {
	cases := []struct{ name, in, want string }{
		{"обычный текст", "iPhone Ивана", "iPhone Ивана"},
		{"кириллица, цифры, дефис", "Директор-2 отдела 3", "Директор-2 отдела 3"},
		{"пусто", "", "—"},
		{"одни пробелы", "   ", "—"},
		{"перевод строки", "ab\ncd", "ab·cd"},
		{"возврат каретки", "ab\rcd", "ab·cd"},
		{"табуляция", "ab\tcd", "ab·cd"},
		{"нулевой байт", "ab\x00cd", "ab·cd"},
		{"escape-последовательность", "ab\x1b[31mcd", "ab·[31mcd"},
		{"U+202E", "ab\u202ecd", "ab·cd"},
		{"U+200B", "ab\u200bcd", "ab·cd"},
		{"неразрывный пробел", "ab\u00a0cd", "ab·cd"},
		{"только невидимое", "\u200b\u202e", "··"},
		{"эмодзи остаётся", "Телефон 📱", "Телефон 📱"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			if got := accounts.Sanitize(c.in); got != c.want {
				t.Errorf("Sanitize(%q) = %q, ожидалось %q", c.in, got, c.want)
			}
		})
	}
}

func TestFormatTimeIsUTC(t *testing.T) {
	msk := time.FixedZone("MSK", 3*3600)
	if got := accounts.FormatTime(time.Date(2026, 11, 3, 15, 4, 59, 0, msk)); got != "2026-11-03 12:04" {
		t.Errorf("FormatTime = %q, ожидалось время в UTC", got)
	}
}

func hasOnlyPlainChars(s string) (rune, bool) {
	for _, r := range s {
		if r == '\n' || r == ' ' {
			continue
		}
		if !unicode.IsPrint(r) {
			return r, false
		}
	}
	return 0, true
}

func TestPrintTokensLayout(t *testing.T) {
	used := time.Date(2026, 11, 2, 9, 30, 0, 0, time.UTC)
	rows := []accounts.TokenRow{
		{ID: uuid.New(), ClientName: "Клиент", Label: "директор", DeviceLabel: "iPhone\nвторая строка\u202e", CreatedAt: time.Date(2026, 11, 1, 8, 0, 0, 0, time.UTC),
			LastUsedAt: &used, ExpiresAt: time.Date(2027, 1, 31, 8, 0, 0, 0, time.UTC), Active: true},
		{ID: uuid.New(), ClientName: "Клиент", Label: "", DeviceLabel: "", CreatedAt: time.Date(2026, 10, 1, 8, 0, 0, 0, time.UTC),
			ExpiresAt: time.Date(2026, 10, 2, 8, 0, 0, 0, time.UTC)},
	}
	for _, withClient := range []bool{true, false} {
		var b bytes.Buffer
		accounts.PrintTokens(&b, rows, withClient)
		text := b.String()
		first := strings.SplitN(text, "\n", 2)[0]
		for _, want := range []string{"СОЗДАН (UTC)", "ПОСЛЕДНЕЕ ИСПОЛЬЗОВАНИЕ (UTC, точность до суток)", "СРОК ДО (UTC)", "СТАТУС"} {
			if !strings.Contains(first, want) {
				t.Errorf("в заголовке нет %q: %s", want, first)
			}
		}
		if strings.Contains(first, "КЛИЕНТ") != withClient {
			t.Errorf("столбец клиента: withClient=%v, заголовок %s", withClient, first)
		}
		if r, ok := hasOnlyPlainChars(text); !ok {
			t.Errorf("в выводе непечатаемый символ %U:\n%s", r, text)
		}
		for _, want := range []string{rows[0].ID.String(), "2026-11-02 09:30", "iPhone·вторая строка·", "активен", "истёк", "—"} {
			if !strings.Contains(text, want) {
				t.Errorf("в выводе нет %q:\n%s", want, text)
			}
		}
		if got := strings.Count(strings.TrimRight(text, "\n"), "\n"); got != 2 {
			t.Errorf("строк после заголовка %d, ожидалось 2 (значения с переводом строки не должны ломать таблицу):\n%s", got, text)
		}
	}
	var b bytes.Buffer
	accounts.PrintTokens(&b, nil, true)
	if b.String() != "Токенов нет.\n" {
		t.Errorf("пустой список: %q", b.String())
	}
}

func TestPrintCodesLayout(t *testing.T) {
	rows := []accounts.CodeRow{{ID: uuid.New(), ClientName: "Клиент", Label: "дир\u200bектор", CreatedAt: time.Date(2026, 11, 3, 8, 0, 0, 0, time.UTC), ExpiresAt: time.Date(2026, 11, 4, 8, 0, 0, 0, time.UTC)}}
	var b bytes.Buffer
	accounts.PrintCodes(&b, rows, true)
	text := b.String()
	for _, want := range []string{"ДЕЙСТВУЕТ ДО (UTC)", "СОЗДАН (UTC)", "дир·ектор", "2026-11-04 08:00", "КЛИЕНТ"} {
		if !strings.Contains(text, want) {
			t.Errorf("в выводе нет %q:\n%s", want, text)
		}
	}
	if r, ok := hasOnlyPlainChars(text); !ok {
		t.Errorf("непечатаемый символ %U", r)
	}
	b.Reset()
	accounts.PrintCodes(&b, nil, false)
	if !strings.Contains(b.String(), "нет") {
		t.Errorf("пустой список: %q", b.String())
	}
}

func TestPrintRevocationMessages(t *testing.T) {
	row := accounts.TokenRow{ID: uuid.New(), ClientName: "Клиент", Label: "директор", DeviceLabel: "iPhone",
		ExpiresAt: time.Date(2026, 10, 2, 8, 0, 0, 0, time.UTC)}
	revokedAt := time.Date(2026, 10, 3, 8, 0, 0, 0, time.UTC)
	revokedRow := row
	revokedRow.RevokedAt = &revokedAt
	cases := []struct {
		name string
		out  func(*bytes.Buffer)
		want []string
	}{
		{"отозван", func(b *bytes.Buffer) { accounts.PrintTokenRevocation(b, accounts.TokenRevoked, row) }, []string{"Токен отозван", row.ID.String(), "директор", "iPhone"}},
		{"уже отозван", func(b *bytes.Buffer) { accounts.PrintTokenRevocation(b, accounts.TokenAlreadyRevoked, revokedRow) }, []string{"уже отозван", "2026-10-03 08:00", "Ничего не изменено"}},
		{"уже истёк", func(b *bytes.Buffer) { accounts.PrintTokenRevocation(b, accounts.TokenExpired, row) }, []string{"уже истёк", "2026-10-02 08:00", "Ничего не изменено"}},
		{"нет токена", func(b *bytes.Buffer) { accounts.PrintTokenRevocation(b, accounts.TokenNotFound, accounts.TokenRow{}) }, []string{"не найден", "Ничего не изменено"}},
	}
	code := accounts.CodeRow{ID: uuid.New(), ClientName: "Клиент", Label: "бухгалтер", ExpiresAt: time.Date(2026, 11, 4, 8, 0, 0, 0, time.UTC)}
	cases = append(cases, []struct {
		name string
		out  func(*bytes.Buffer)
		want []string
	}{
		{"код отозван", func(b *bytes.Buffer) { accounts.PrintCodeRevocation(b, accounts.CodeRevoked, code) }, []string{"Код отозван", "бухгалтер", "2026-11-04 08:00"}},
		{"код использован", func(b *bytes.Buffer) { accounts.PrintCodeRevocation(b, accounts.CodeUsed, code) }, []string{"уже использован", "Отзывайте токен", "Ничего не изменено"}},
		{"код уже отозван", func(b *bytes.Buffer) { accounts.PrintCodeRevocation(b, accounts.CodeAlreadyRevoked, code) }, []string{"уже отозван"}},
		{"код истёк", func(b *bytes.Buffer) { accounts.PrintCodeRevocation(b, accounts.CodeExpired, code) }, []string{"уже истёк"}},
		{"кода нет", func(b *bytes.Buffer) { accounts.PrintCodeRevocation(b, accounts.CodeNotFound, accounts.CodeRow{}) }, []string{"не найден"}},
		{"план", func(b *bytes.Buffer) {
			accounts.PrintRevokeAllPlan(b, accounts.RevokeAllPlan{ClientName: "Клиент", Active: 3})
		}, []string{"активных токенов 3", "--confirm-name"}},
	}...)
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			var b bytes.Buffer
			c.out(&b)
			for _, w := range c.want {
				if !strings.Contains(b.String(), w) {
					t.Errorf("в сообщении нет %q: %s", w, b.String())
				}
			}
		})
	}
}
