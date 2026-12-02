package handlers

import (
	"strconv"
	"testing"
	"time"

	"assistant-backend/internal/chat"
	"assistant-backend/internal/chatllm"
)

func outcomeOutput(tool string, blocks ...chatllm.Block) chatllm.Output {
	asOf := time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)
	return chatllm.Output{
		Tool: tool, Title: "Показываю: " + tool, Blocks: blocks, AsOf: &asOf, DataLine: "Данные на 29 сентября 2026 года", Stale: true,
		Suggestions: []chat.Chip{{Label: "Сколько на счетах?", Intent: chat.BalanceNow}, {Label: "Расходы за месяц", Intent: chat.ExpensesTotal, Period: chat.PeriodThisMonth}},
	}
}

func TestОтветИзРезультатовНесколькихИнструментов(t *testing.T) {
	first := outcomeOutput(chatllm.ToolBalance,
		chatllm.Block{Type: "headline", Label: "Остаток", Value: "1 ₽"},
		chatllm.Block{Type: "notes", Notes: []string{"заметка 1"}},
		chatllm.Block{Type: "items", Items: []chatllm.Item{{Name: "А", Detail: "д", Amount: "2 ₽"}}})
	second := outcomeOutput(chatllm.ToolProfit,
		chatllm.Block{Type: "headline", Label: "Прибыль", Value: "3 ₽"},
		chatllm.Block{Type: "notes", Notes: []string{"заметка 2"}},
		chatllm.Block{Type: "items", Items: []chatllm.Item{{Name: "Б", Detail: "д", Amount: "4 ₽"}}})
	empty := chatllm.Output{Tool: chatllm.ToolIncome, Empty: true, Message: "Данных за период нет.", Blocks: []chatllm.Block{{Type: "notes", Notes: []string{"Данных за период нет."}}}}
	resp := chatResponseOfOutcome(chatllm.Outcome{
		Outputs:  []chatllm.Output{first, empty, second},
		Plan:     []chatllm.Call{{Tool: chatllm.ToolBalance}, {Tool: chatllm.ToolIncome}, {Tool: chatllm.ToolProfit}},
		Analysis: "Текст модели.",
	})
	if resp.Status != "ok" || resp.Source != "model" || resp.Intent != chatllm.ToolBalance || resp.Title != "Показываю: ответ по вашим данным" {
		t.Errorf("общие поля: %+v", resp)
	}
	if resp.Headline == nil || resp.Headline.Label != "Остаток" {
		t.Errorf("главная цифра берётся у первого результата: %+v", resp.Headline)
	}
	if len(resp.Items) != 1 || resp.Items[0].Name != "А" {
		t.Errorf("строки списка только у первого списка: %+v", resp.Items)
	}
	wantNotes := []string{"Текст модели.", "заметка 1", "Данных за период нет.", "Прибыль: 3 ₽", "заметка 2"}
	if len(resp.Notes) != len(wantNotes) {
		t.Fatalf("заметки %q", resp.Notes)
	}
	for i, w := range wantNotes {
		if resp.Notes[i] != w {
			t.Errorf("заметка %d: %q, ждали %q", i, resp.Notes[i], w)
		}
	}
	if len(resp.Blocks) != 7 || resp.Context == nil || len(resp.Context.Plan) != 3 {
		t.Errorf("блоки %d, память диалога %+v", len(resp.Blocks), resp.Context)
	}
	if resp.AsOf == nil || *resp.AsOf != "2026-09-29" || !resp.Stale || resp.DataLine == "" {
		t.Errorf("данные: %+v", resp)
	}
	if len(resp.Suggestions) != 2 || resp.Suggestions[1].Period == nil || *resp.Suggestions[1].Period != "this_month" || resp.Suggestions[0].Period != nil {
		t.Errorf("чипы: %+v", resp.Suggestions)
	}
}

func TestОтветОдинРезультатБезТекстаМодели(t *testing.T) {
	one := outcomeOutput(chatllm.ToolBalance, chatllm.Block{Type: "headline", Label: "Остаток", Value: "1 ₽"})
	resp := chatResponseOfOutcome(chatllm.Outcome{Outputs: []chatllm.Output{one}, Plan: []chatllm.Call{{Tool: chatllm.ToolBalance}}})
	if resp.Source != "tools" || resp.Analysis != nil || resp.Title != "Показываю: get_balance" || len(resp.Notes) != 0 || resp.Items == nil {
		t.Errorf("%+v", resp)
	}
	// у результата нет чипов-продолжений: берутся чипы экрана
	one.Suggestions = nil
	resp = chatResponseOfOutcome(chatllm.Outcome{Outputs: []chatllm.Output{one}})
	if len(resp.Suggestions) != len(chat.Chips()) || resp.Context != nil || resp.Intent != "" {
		t.Errorf("чипы по умолчанию: %+v", resp)
	}
}

func TestОтветВсеРезультатыПустые(t *testing.T) {
	e1 := chatllm.Output{Tool: chatllm.ToolBalance, Empty: true, Message: "Данных пока нет.", Blocks: []chatllm.Block{{Type: "notes", Notes: []string{"Данных пока нет."}}}}
	e2 := chatllm.Output{Tool: chatllm.ToolIncome, Empty: true, Message: "Другое.", Blocks: []chatllm.Block{{Type: "notes", Notes: []string{"Другое."}}}}
	resp := chatResponseOfOutcome(chatllm.Outcome{Outputs: []chatllm.Output{e1, e2}, Plan: []chatllm.Call{{Tool: chatllm.ToolBalance}}})
	if resp.Status != "no_data" || resp.Message != "Данных пока нет." || resp.Headline != nil || len(resp.Blocks) != 2 || resp.AsOf != nil || len(resp.Suggestions) == 0 {
		t.Errorf("%+v", resp)
	}
}

func TestОтветЗаметокНеБольшеДвенадцати(t *testing.T) {
	var notes []string
	for i := 0; i < 20; i++ {
		notes = append(notes, "заметка "+strconv.Itoa(i))
	}
	resp := chatResponseOfOutcome(chatllm.Outcome{Outputs: []chatllm.Output{outcomeOutput(chatllm.ToolOverview, chatllm.Block{Type: "notes", Notes: notes})}, Analysis: "Текст."})
	if len(resp.Notes) != maxNotes || resp.Notes[0] != "Текст." || resp.Notes[maxNotes-1] != "заметка 10" {
		t.Errorf("заметки: %q", resp.Notes)
	}
}

func TestОбработчикПередаётМодельНеоднозначныйВопрос(t *testing.T) {
	// «долги» роутер понимает как тему, но не направление (ambiguous): решает модель
	const q = "долги"
	if r := chat.Route(q, time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)); r.Status != chat.StatusUnclear || r.Reason != chat.ReasonAmbiguous {
		t.Fatalf("роутер: %+v", r)
	}
	m := replies(`{"kind":"tools","calls":[{"tool":"get_receivables","args":{}}]}`)
	r := chatEngine(modelHandler(newChatFake(), m, chatllm.ModePlanner))
	resp := decodeChat(t, postChat(r, chatClientA, `{"question":"`+q+`"}`))
	if m.count() != 1 || resp.Intent != chatllm.ToolReceivables || resp.Source != "tools" {
		t.Errorf("%+v, вызовов %d", resp, m.count())
	}
}
