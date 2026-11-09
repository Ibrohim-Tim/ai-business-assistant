package handlers

import (
	"bytes"
	"log"
	"os"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

func captureServerLog(t *testing.T) *bytes.Buffer {
	t.Helper()
	var buf bytes.Buffer
	log.SetOutput(&buf)
	t.Cleanup(func() { log.SetOutput(os.Stderr) })
	return &buf
}

func rejectLines(logged string) []string {
	var lines []string
	for _, line := range strings.Split(logged, "\n") {
		if i := strings.Index(line, "llm_reject"); i >= 0 {
			lines = append(lines, strings.TrimSpace(line[i:]))
		}
	}
	return lines
}

// Отказ проверки ответа модели считается по запросу и пишется в журнал одной строкой в конце запроса: и у карточки, и у /ask.
// В журнале только ключ причины и счётчик, без текста ответа модели, суммы и имени.
func TestRejectedModelAnswerIsLoggedAsOneReasonLine(t *testing.T) {
	const modelText = "Просрочка Первый: Overdue тыс"
	db := testutil.NewDB(t)
	client := seedOverdueClient(t, db, "Первый", 640_000, 100)
	for _, route := range []string{"daily-insight", "ask"} {
		buf := captureServerLog(t)
		r := assistantEngine(&AssistantHandler{
			Reports: &reports.Service{DB: db}, Narrator: insights.NewNarrator(&fakeModel{out: modelText}), ModelDeadline: 2 * time.Second,
		})
		if route == "ask" {
			decodeAsk(t, postAsk(r, client, `{"report":"receivables"}`))
		} else {
			decodeInsight(t, getInsight(r, client))
		}
		got := rejectLines(buf.String())
		if len(got) != 1 || got[0] != "llm_reject reason=latin count=1" {
			t.Errorf("%s: строки llm_reject %q, лог:\n%s", route, got, buf.String())
		}
		for _, leak := range []string{"Overdue", "640", "Первый", "receivables", "Просрочка"} {
			for _, line := range got {
				if strings.Contains(line, leak) {
					t.Errorf("%s: в строке %q есть %q", route, line, leak)
				}
			}
		}
	}
}

// Принятый ответ, сбой модели и неверный запрос строк llm_reject не дают.
func TestNoRejectLineWithoutAValidatorRejection(t *testing.T) {
	db := testutil.NewDB(t)
	client := seedOverdueClient(t, db, "Первый", 640_000, 100)
	buf := captureServerLog(t)
	accepted := assistantEngine(&AssistantHandler{
		Reports: &reports.Service{DB: db}, Narrator: insights.NewNarrator(&fakeModel{out: "{counterparty} не платит уже {days}, а это {amount} просрочки."}), ModelDeadline: 2 * time.Second,
	})
	decodeInsight(t, getInsight(accepted, client))
	decodeAsk(t, postAsk(accepted, client, `{"report":"receivables"}`))

	slow := assistantEngine(&AssistantHandler{
		Reports: &reports.Service{DB: db}, Narrator: insights.NewNarrator(&fakeModel{block: true}), ModelDeadline: 50 * time.Millisecond,
	})
	decodeInsight(t, getInsight(slow, client))
	decodeAsk(t, postAsk(slow, client, `{"report":"receivables"}`))
	if w := postAsk(accepted, client, `{"report":"нет такого"}`); w.Code != 400 {
		t.Fatalf("неверный отчёт: статус %d", w.Code)
	}
	if got := rejectLines(buf.String()); len(got) != 0 {
		t.Errorf("лишние строки llm_reject: %q", got)
	}
}
