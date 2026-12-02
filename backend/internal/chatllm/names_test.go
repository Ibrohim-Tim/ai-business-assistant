package chatllm

import (
	"errors"
	"strings"
	"testing"
)

func TestТокеныСквозныеИСтабильные(t *testing.T) {
	n := NewNamer()
	a, b := n.Token(KindCounterparty, "Альфа"), n.Token(KindCounterparty, "Бета")
	if a != "Контрагент №1" || b != "Контрагент №2" {
		t.Fatalf("токены %q %q", a, b)
	}
	if again := n.Token(KindCounterparty, "  Альфа "); again != a {
		t.Errorf("то же имя другой токен: %q", again)
	}
	if e := n.Token(KindEmployee, "Иванов Иван"); e != "Сотрудник №1" {
		t.Errorf("нумерация по видам: %q", e)
	}
	if n.Token(KindCounterparty, "   ") != "" {
		t.Error("пустое имя получило токен")
	}
	if !n.Known(a) || n.Known("Контрагент №9") {
		t.Error("Known")
	}
}

func TestМаскаДлинныеИменаРаньшеКоротких(t *testing.T) {
	n := NewNamer()
	n.Token(KindCounterparty, "Альфа")
	n.Token(KindCounterparty, "Альфа Плюс")
	got := n.Mask("Должны Альфа Плюс и Альфа.")
	if got != "Должны Контрагент №2 и Контрагент №1." {
		t.Errorf("%q", got)
	}
}

func TestМаскаТолькоЦелыеСлова(t *testing.T) {
	n := NewNamer()
	n.Token(KindCounterparty, "Он")
	n.Token(KindCounterparty, "Омега")
	got := n.Mask("Он оплатил, а Омега-Сервис и Онлайн нет; Омега.")
	want := "Контрагент №1 оплатил, а Контрагент №2-Сервис и Онлайн нет; Контрагент №2."
	if got != want {
		t.Errorf("%q, ждали %q", got, want)
	}
	// имя внутри слова не заменяется, а в конце текста и в начале заменяется
	if got := n.Mask("Омега"); got != "Контрагент №2" {
		t.Errorf("целый текст: %q", got)
	}
}

func TestМаскаНеЗаменяетЦифровыеПродолжения(t *testing.T) {
	n := NewNamer()
	n.Token(KindCounterparty, "ООО Север")
	if got := n.Mask("ООО Север2 и ООО Север"); got != "ООО Север2 и Контрагент №1" {
		t.Errorf("%q", got)
	}
}

func TestПодстановкаОбратноВЛюбомПадеже(t *testing.T) {
	n := NewNamer()
	n.Token(KindCounterparty, "Альфа")
	n.Token(KindCounterparty, "Бета")
	for in, want := range map[string]string{
		"Должен Контрагент №1.":              "Должен Альфа.",
		"У Контрагента №2 просрочка":         "У Бета просрочка",
		"С Контрагентом № 1 и Контрагент №2": "С Альфа и Бета",
		"Нет токенов":                        "Нет токенов",
	} {
		got, err := n.Restore(in)
		if err != nil || got != want {
			t.Errorf("%q → %q, %v; ждали %q", in, got, err, want)
		}
	}
	if _, err := n.Restore("Контрагент №7 должен"); !errors.Is(err, ErrUnknownToken) {
		t.Errorf("неизвестный токен: %v", err)
	}
	if _, err := n.Restore("Сотрудник №1"); !errors.Is(err, ErrUnknownToken) {
		t.Errorf("токен другого вида без записи: %v", err)
	}
}

func TestStripВырезаетТокеныИСообщаетОНеизвестных(t *testing.T) {
	n := NewNamer()
	n.Token(KindCounterparty, "Альфа")
	out, found, err := n.Strip("Должен Контрагент №1 около 5 000 \u20bd")
	if err != nil || strings.Contains(out, "№") || strings.Contains(out, "1 ") && !strings.Contains(out, "5") || len(found) != 1 || found[0] != "Контрагент №1" {
		t.Errorf("%q %v %v", out, found, err)
	}
	if _, _, err := n.Strip("Контрагент №2"); !errors.Is(err, ErrUnknownToken) {
		t.Errorf("неизвестный токен: %v", err)
	}
	// число в токене не остаётся числом текста
	out, _, _ = n.Strip("Контрагент №1: 12")
	if strings.Contains(out, "1:") {
		t.Errorf("цифра токена осталась: %q", out)
	}
}

func TestПодстановкаСначалаПроверкаПотом(t *testing.T) {
	// имя клиента с цифрой не должно пройти как число: проверка идёт по тексту с токенами, подстановка после неё
	n := NewNamer()
	tok := n.Token(KindCounterparty, "Склад 77")
	stripped, _, err := n.Strip("Должен " + tok)
	if err != nil || strings.Contains(stripped, "77") {
		t.Errorf("в проверяемом тексте есть цифры имени: %q %v", stripped, err)
	}
	restored, err := n.Restore("Должен " + tok)
	if err != nil || restored != "Должен Склад 77" {
		t.Errorf("%q %v", restored, err)
	}
}
