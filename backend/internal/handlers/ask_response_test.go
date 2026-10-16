package handlers

import (
	"encoding/json"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

func marshalAskResponse(t *testing.T, a insights.Answer) string {
	t.Helper()
	b, err := json.Marshal(askResponseOf(a))
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

// В JSON списки notes и findings всегда [], а не null: ни при пустом ответе, ни когда пуст только
// один из списков, ни при пустом (не nil) списке.
func TestAskResponseListsAreNeverNull(t *testing.T) {
	finding := []insights.AnswerFinding{{Kind: insights.FindingNone, Text: "Текст."}}
	cases := map[string]struct {
		answer       insights.Answer
		notes, finds string
	}{
		"пустой ответ":             {insights.Answer{}, `"notes":[]`, `"findings":[]`},
		"notes пуст, находки есть": {insights.Answer{Findings: finding}, `"notes":[]`, `"findings":[{"kind":"none","text":"Текст."}]`},
		"находок нет, notes есть":  {insights.Answer{Notes: []string{"Оговорка."}}, `"notes":["Оговорка."]`, `"findings":[]`},
		"пустые, не nil":           {insights.Answer{Notes: []string{}, Findings: []insights.AnswerFinding{}}, `"notes":[]`, `"findings":[]`},
	}
	for name, c := range cases {
		got := marshalAskResponse(t, c.answer)
		if !strings.Contains(got, c.notes) || !strings.Contains(got, c.finds) {
			t.Errorf("%s: %s; ожидалось %s и %s", name, got, c.notes, c.finds)
		}
		if strings.Count(got, "null") != 1 || !strings.Contains(got, `"as_of":null`) {
			t.Errorf("%s: null вне as_of: %s", name, got)
		}
	}
	// Дата отсутствует: as_of — null (поле без omitempty).
	if got := marshalAskResponse(t, insights.Answer{}); !strings.Contains(got, `"as_of":null`) {
		t.Errorf("as_of без даты: %s", got)
	}
}

// Поля ответа переносятся как есть: статус, отчёт, источник, порядок находок и notes, дата в виде
// 2006-01-02.
func TestAskResponseCopiesTheAnswer(t *testing.T) {
	asOf := reports.Date(time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC))
	got := marshalAskResponse(t, insights.Answer{
		Status:   insights.AnswerOK,
		Report:   insights.ReportPayables,
		Source:   insights.SourceLLM,
		Findings: []insights.AnswerFinding{{Kind: insights.FindingPayablesOverdue, Text: "Первая."}, {Kind: insights.FindingPayablesDueSoon, Text: "Вторая."}},
		Notes:    []string{"Один.", "Два.", "Три."},
		AsOf:     &asOf,
	})
	const want = `{"status":"ok","report":"payables","findings":[{"kind":"payables_overdue","text":"Первая."},{"kind":"payables_due_soon","text":"Вторая."}],"source":"llm","notes":["Один.","Два.","Три."],"as_of":"2026-09-29"}`
	if got != want {
		t.Errorf("ответ:\n  есть      %s\n  ожидалось %s", got, want)
	}
}
