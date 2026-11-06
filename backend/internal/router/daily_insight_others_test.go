package router_test

import (
	"encoding/json"
	"testing"
	"time"
)

// Ключ others есть в ответе при каждом из четырёх status и всегда массив: клиент по нему различает «остальных
// флагов нет» и «ответ повреждён» (отсутствующий ключ в приложении считается нарушением контракта и показывается
// строкой «часть замечаний не удалось показать»). Клиент идёт через настоящий маршрут и auth-middleware.
func TestDailyInsight_OthersKeyInEveryStatus(t *testing.T) {
	sep29 := diDay(2026, 9, 29)
	df := func(y int, m time.Month, d int) *time.Time { v := diDay(y, m, d); return &v }
	cases := []struct {
		status string
		c      diCase
	}{
		// Один флаг: выбранный, остальных нет.
		{"flag", diCase{"flag", sep29, df(2026, 1, 1),
			[]diOp{diExp("Аренда", 100, diDay(2026, 8, 5)), diExp("Аренда", 160, diDay(2026, 9, 3))}, diWant{}}},
		// Недобор в сентябре: ничего не сработало, всё оценено.
		{"all_clear", diCase{"all_clear", sep29, df(2026, 1, 1),
			[]diOp{diExp("Аренда", 100, diDay(2026, 8, 5)), diExp("Аренда", 60, diDay(2026, 9, 3))}, diWant{}}},
		// Данные с середины сентября: часть правил не оценена.
		{"inconclusive", diCase{"inconclusive", sep29, df(2026, 9, 10),
			[]diOp{diExp("Аренда", 160, diDay(2026, 9, 15))}, diWant{}}},
		// Снимков остатка нет: синхронизации не было.
		{"no_data", diCase{"no_data", sep29, nil,
			[]diOp{diExp("Аренда", 100, diDay(2026, 8, 5))}, diWant{}}},
	}
	for _, tc := range cases {
		tc := tc
		t.Run(tc.status, func(t *testing.T) {
			body := dailyInsightBody(t, tc.c)
			var raw map[string]json.RawMessage
			if err := json.Unmarshal([]byte(body), &raw); err != nil {
				t.Fatalf("тело %q: %v", body, err)
			}
			var status string
			if err := json.Unmarshal(raw["status"], &status); err != nil || status != tc.status {
				t.Fatalf("status = %s, ожидался %q (случай подобран неверно)", raw["status"], tc.status)
			}
			others, ok := raw["others"]
			if !ok {
				t.Fatalf("в ответе со status %q нет ключа others: %s", tc.status, body)
			}
			if string(others) != "[]" {
				t.Errorf("others = %s, ожидался пустой массив [] (не null)", others)
			}
		})
	}
}
