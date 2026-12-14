package messages

import (
	"strings"
	"time"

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

// DeadlineFact — срок отчётности или налога из «Сроков»: из него получается сообщение с датой. Amount nil: сумма заранее неизвестна.
type DeadlineFact struct {
	Title  string
	Due    time.Time
	Amount *int64
}

// DeadlineSoonDays — срок не дальше стольких дней от даты данных считается близким (важность «внимание», иначе «к сведению»).
const DeadlineSoonDays = 7

// Facts is everything the registry reads for one client and one screen. Nil or empty parts mean «no data»: no message.
type Facts struct {
	// TaxPeriod is the period key of the tax questions (year for the overview).
	TaxPeriod    string
	TaxQuestions []tax.Question
	Expenses     *ExpensesFacts
	CashGap      *CashGapFacts
	// Findings are the open findings of the control (the control package computes them; the adapter only maps them).
	Findings []control.Finding
	// AsOf — дата данных клиента (последний остаток), Deadlines — сроки не раньше неё, по хронологии.
	AsOf      time.Time
	Deadlines []DeadlineFact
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

// deadlineMessages: каждый срок не раньше даты данных становится сообщением с датой (название, день, при известной сумме сумма). Без даты
// данных сроков нет: прошлое от будущего не отделить, и напоминание поставилось бы на прошедший срок. Один срок (день и название)
// даёт одно сообщение.
func deadlineMessages(screen string, f Facts) []Message {
	if screen != ScreenDeadlines || f.AsOf.IsZero() {
		return nil
	}
	asOf := day(f.AsOf)
	var out []Message
	for i, d := range f.Deadlines {
		due := day(d.Due)
		left := int(due.Sub(asOf).Hours() / 24)
		if left < 0 {
			continue
		}
		text := d.Title + ": срок " + format.DayMonth(due)
		var amount int64
		if d.Amount != nil {
			amount = *d.Amount
			text += ", " + format.Rubles(amount)
		}
		imp := Info
		if left <= DeadlineSoonDays {
			imp = Attention
		}
		out = append(out, Message{
			ID: "deadline.due", Key: joinKey("deadline.due", d.Title, due.Format("2006-01-02")), Importance: imp, Text: text, Amount: amount,
			Main: ScreenDeadlines, Order: i, Title: d.Title, DueDate: due.Format("2006-01-02"),
		})
	}
	return out
}

func day(t time.Time) time.Time { return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC) }
