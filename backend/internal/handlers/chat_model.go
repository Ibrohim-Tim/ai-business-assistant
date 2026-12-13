package handlers

import (
	"assistant-backend/internal/chat"
	"assistant-backend/internal/chatllm"
)

const (
	sourceTools = "tools" // блоки кода по плану модели, без текста модели
	sourceModel = "model" // блоки кода и проверенный текст модели
	maxNotes    = 12
)

// chatResponseOfOutcome строит ответ на свободный вопрос из результатов инструментов. Поля title, headline, items, notes, message
// и as_of заполняются так же, как у шаблонных ответов, чтобы текущее приложение показало ответ без изменений; проверенный текст модели
// идёт первой заметкой. blocks, analysis и context дополнительные.
func chatResponseOfOutcome(o chatllm.Outcome) ChatResponse {
	resp := ChatResponse{
		Status: string(chat.AnswerOK), Notes: []string{}, Items: []ChatItem{}, Suggestions: []ChatChip{}, Source: sourceTools,
	}
	if len(o.Plan) > 0 {
		resp.Intent = o.Plan[0].Tool
		resp.Context = &chatllm.Context{Plan: o.Plan}
	}
	var first *chatllm.Output
	var empties []string
	nonEmpty := 0
	for i := range o.Outputs {
		out := &o.Outputs[i]
		resp.Blocks = append(resp.Blocks, out.Blocks...)
		if out.Disclaimer != "" {
			resp.Disclaimer = out.Disclaimer
		}
		if out.Empty {
			empties = append(empties, out.Message)
			continue
		}
		nonEmpty++
		if first == nil {
			first = out
		}
	}
	if first == nil {
		resp.Status = string(chat.AnswerNoData)
		if len(empties) > 0 {
			resp.Message = empties[0]
		}
		resp.Suggestions = chipsOf(chat.Chips())
		return resp
	}
	resp.Title = first.Title
	if nonEmpty > 1 {
		resp.Title = "Показываю: ответ по вашим данным"
	}
	if first.AsOf != nil {
		asOf := first.AsOf.Format("2006-01-02")
		resp.AsOf = &asOf
	}
	resp.DataLine, resp.Stale = first.DataLine, first.Stale
	if len(first.Suggestions) > 0 {
		resp.Suggestions = chipsOf(first.Suggestions)
	} else {
		resp.Suggestions = chipsOf(chat.Chips())
	}
	if o.Analysis != "" {
		a := o.Analysis
		resp.Analysis, resp.Source = &a, sourceModel
		resp.Notes = append(resp.Notes, a)
	}
	headlineTaken, itemsTaken := false, false
	for i := range o.Outputs {
		out := &o.Outputs[i]
		if out.Empty {
			resp.Notes = append(resp.Notes, out.Message)
			continue
		}
		for _, b := range out.Blocks {
			switch b.Type {
			case "headline":
				if !headlineTaken {
					headlineTaken = true
					resp.Headline = &ChatHeadline{Label: b.Label, Value: b.Value}
				} else {
					resp.Notes = append(resp.Notes, b.Label+": "+b.Value)
				}
			case "notes":
				resp.Notes = append(resp.Notes, b.Notes...)
			case "items":
				if !itemsTaken {
					itemsTaken = true
					for _, it := range b.Items {
						resp.Items = append(resp.Items, ChatItem{Name: it.Name, Detail: it.Detail, Amount: it.Amount})
					}
				}
			}
		}
	}
	if len(resp.Notes) > maxNotes {
		resp.Notes = resp.Notes[:maxNotes]
	}
	return resp
}

func chipsOf(in []chat.Chip) []ChatChip {
	out := make([]ChatChip, 0, len(in))
	for _, s := range in {
		chip := ChatChip{Label: s.Label, Intent: string(s.Intent)}
		if s.Period != "" {
			p := s.Period
			chip.Period = &p
		}
		out = append(out, chip)
	}
	return out
}
