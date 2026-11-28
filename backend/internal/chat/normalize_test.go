package chat

import (
	"reflect"
	"strings"
	"testing"
)

func TestНормализация(t *testing.T) {
	cases := []struct {
		in   string
		want []string
	}{
		{"Сколько на счетах?", []string{"сколько", "на", "счетах"}},
		{"СКОЛЬКО  ДЕНЕГ", []string{"сколько", "денег"}},
		{"Всё ещё", []string{"все", "еще"}}, // ё как е
		{"Расчётный счёт", []string{"расчетный", "счет"}},
		{"р/с, касса; (карта)", []string{"р", "с", "касса", "карта"}},
		{"скооолько", []string{"сколько"}}, // три и больше одинаковых букв подряд сжимаются
		{"ссс", []string{"с"}},
		{"расход", []string{"расход"}},
		{"рассход", []string{"рассход"}},    // двойная согласная остаётся
		{"1000", []string{"1000"}},          // цифры не сжимаются
		{"2026-03", []string{"2026", "03"}}, // дефис разделяет
		{"pасходы", []string{"расходы"}},    // латинская p в русском слове
		{"cash", []string{"cash"}},          // целиком латинское слово не трогается
		{"  \t\n ", nil},
		{"", nil},
		{"???", nil},
		{"привет\xff\xfeмир", []string{"привет", "мир"}}, // невалидный UTF-8 не роняет
	}
	for _, c := range cases {
		got := normalize(c.in)
		if len(got) == 0 && len(c.want) == 0 {
			continue
		}
		if !reflect.DeepEqual(got, c.want) {
			t.Errorf("normalize(%q) = %q, ждали %q", c.in, got, c.want)
		}
	}
}

func TestНормализацияОграничиваетЧислоСлов(t *testing.T) {
	got := normalize(strings.Repeat("слово ", 500))
	if len(got) != maxTokens {
		t.Errorf("слов %d, ждали предел %d", len(got), maxTokens)
	}
}

func TestЯвныйМесяц(t *testing.T) {
	cases := []struct {
		in   string
		y, m int
		ok   bool
	}{
		{"расходы 2026-03", 2026, 3, true},
		{"2025-12", 2025, 12, true},
		{"расходы 2026-13", 0, 0, false},
		{"расходы 2026-00", 0, 0, false},
		{"расходы 2026-3", 0, 0, false},
		{"расходы 12026-03", 0, 0, false}, // не отрезок длинного числа
		{"расходы 2026-031", 0, 0, false},
		{"расходы 1999-05", 0, 0, false},
		{"без месяца", 0, 0, false},
	}
	for _, c := range cases {
		y, m, ok := explicitMonth(c.in)
		if y != c.y || m != c.m || ok != c.ok {
			t.Errorf("explicitMonth(%q) = %d, %d, %v; ждали %d, %d, %v", c.in, y, m, ok, c.y, c.m, c.ok)
		}
	}
}
