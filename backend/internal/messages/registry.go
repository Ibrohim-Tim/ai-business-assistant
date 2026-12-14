package messages

import (
	"strings"

	"assistant-backend/internal/control"
	"assistant-backend/internal/format"
	"assistant-backend/internal/tax"
)

// UncategorizedMinBps is the share of the period's expenses from which the banner «N% расходов без категории» appears (1%).
const UncategorizedMinBps = 100

// ExpensesFacts are the facts of the «Расходы» banner: the uncategorized share of the selected period.
type ExpensesFacts struct {
	Period       string
	ShareBps     int
	TotalKopecks int64
}

// CashGapFacts are the facts of the cash gap: the verdict of the forecast, which the registry only refers to.
type CashGapFacts struct {
	Gap  bool // the verdict is «gap» or «gap in the cautious scenario only»
	Text string
	Sum  int64
}

// Facts is everything the registry reads for one client and one screen. Nil or empty parts mean «no data»: no message.
type Facts struct {
	// TaxPeriod is the period key of the tax questions (year for the overview).
	TaxPeriod    string
	TaxQuestions []tax.Question
	Expenses     *ExpensesFacts
	CashGap      *CashGapFacts
	// Findings are the open findings of the control (the control package computes them; the adapter only maps them).
	Findings []control.Finding
}

// Params are the values of the placeholders of a template.
type Params map[string]string

// Entry is one registered message: id, screens (the main one first), importance, template with placeholders and the condition
// over the facts that also returns the values, the sum and the subject for the key.
type Entry struct {
	ID         string
	Screens    []string
	Importance Importance
	Chat       bool
	Template   string
	Threshold  string // the name of the threshold, for the document and the guard test
	Cond       func(Facts) (p Params, amount int64, subject string, ok bool)
}

func (e Entry) shownOn(screen string) bool {
	for _, s := range e.Screens {
		if s == screen {
			return true
		}
	}
	return false
}

func (e Entry) build(f Facts) (Message, bool) {
	p, amount, subject, ok := e.Cond(f)
	if !ok {
		return Message{}, false
	}
	text := e.Template
	for k, v := range p {
		text = strings.ReplaceAll(text, "{"+k+"}", v)
	}
	return Message{
		ID: e.ID, Key: joinKey(e.ID, subject), Importance: e.Importance, Text: text, Amount: amount,
		Main: e.Screens[0], Chat: e.Chat,
	}, true
}

// Registry is the list of registered messages. The tax questions and the control findings come through adapters below: their
// texts and keys are computed in their own packages.
var Registry = []Entry{
	{
		ID: "expenses.uncategorized", Screens: []string{ScreenExpenses}, Importance: Attention, Chat: true,
		Template: "{share} расходов без категории", Threshold: "UncategorizedMinBps",
		Cond: func(f Facts) (Params, int64, string, bool) {
			e := f.Expenses
			if e == nil || e.ShareBps < UncategorizedMinBps {
				return nil, 0, "", false
			}
			return Params{"share": format.Percent(e.ShareBps)}, e.TotalKopecks, e.Period, true
		},
	},
	{
		ID: "money.cash_gap", Screens: []string{ScreenMoney, ScreenOverview}, Importance: Important, Chat: true,
		Template: "{text}",
		Cond: func(f Facts) (Params, int64, string, bool) {
			g := f.CashGap
			if g == nil || !g.Gap || g.Text == "" {
				return nil, 0, "", false
			}
			return Params{"text": g.Text}, g.Sum, "30d", true
		},
	},
}

func taxMessages(screen string, f Facts) []Message {
	if screen != ScreenTax && screen != ScreenTaxUsn {
		return nil
	}
	out := make([]Message, 0, len(f.TaxQuestions))
	for _, q := range f.TaxQuestions {
		out = append(out, Message{
			ID: "tax." + q.ID, Key: joinKey("tax."+q.ID, "", f.TaxPeriod), Importance: Importance(q.Importance), Text: q.Text,
			Amount: q.Amount, Main: screen, Order: q.Order,
		})
	}
	return out
}

func controlMessages(screen string, f Facts) []Message {
	if screen != ScreenControl {
		return nil
	}
	out := make([]Message, 0, len(f.Findings))
	for i, fd := range f.Findings {
		out = append(out, Message{
			ID: "control." + fd.ID, Key: fd.Key, Importance: Importance(fd.Importance), Text: fd.Title + ": " + fd.Headline,
			Amount: fd.Amount(), Main: ScreenControl, Order: i,
		})
	}
	return out
}
