// Package messages is the registry of messages: every text that says something about the client's data is computed from the data,
// shown only when its condition holds and has one main screen (docs/design/messages.md). The package is pure: no database, no
// network, no clock; the caller passes the facts. Texts come from templates with placeholders; numbers, sums and dates are
// formatted by internal/format in one place.
package messages

import (
	"sort"
	"strings"
)

// Importance of a message.
type Importance string

// Importance values (the same words as the control findings).
const (
	Important Importance = "important"
	Attention Importance = "attention"
	Info      Importance = "info"
)

func (i Importance) rank() int {
	switch i {
	case Important:
		return 0
	case Attention:
		return 1
	}
	return 2
}

// Valid reports whether i is one of the three known values.
func (i Importance) Valid() bool { return i == Important || i == Attention || i == Info }

// Screens of the registry (the closed list the route accepts).
const (
	ScreenTax      = "tax"
	ScreenTaxUsn   = "tax_usn"
	ScreenExpenses = "expenses"
	ScreenControl  = "control"
	ScreenMoney    = "money"
	ScreenOverview = "overview"
	// ScreenDeadlines — сроки отчётности и налогов: сообщения с датой, из которых приложение ставит напоминания (S4).
	ScreenDeadlines = "deadlines"
)

// ValidScreen reports whether screen is a known screen.
func ValidScreen(screen string) bool {
	switch screen {
	case ScreenTax, ScreenTaxUsn, ScreenExpenses, ScreenControl, ScreenMoney, ScreenOverview, ScreenDeadlines:
		return true
	}
	return false
}

// DefaultLimit is how many messages a screen shows before «Ещё N».
const DefaultLimit = 3

// Link points to the main screen of the problem from another screen.
type Link struct {
	Screen string `json:"screen"`
}

// Message is one computed message for a screen. Amount is the sort key and goes to the client only as a number of kopecks when
// the message is about a sum.
type Message struct {
	ID         string     `json:"id"`
	Key        string     `json:"key"`
	Importance Importance `json:"importance"`
	Text       string     `json:"text"`
	Amount     int64      `json:"amount_kopecks,omitempty"`
	Link       *Link      `json:"link,omitempty"`
	// Title и DueDate есть у сообщений с датой (срок): название срока и день в виде 2006-01-02; из них приложение ставит напоминание.
	Title   string `json:"title,omitempty"`
	DueDate string `json:"due_date,omitempty"`
	// Main is the main screen of the message; Chat tells whether the message may be used as a fact of the chat; Order is the reading
	// order inside equal importance and sum.
	Main  string `json:"-"`
	Chat  bool   `json:"-"`
	Order int    `json:"-"`
}

// Compute returns the messages of the screen: conditions applied, one message per key, ordered by importance, then by sum
// (descending), then by reading order and ID. A message whose main screen is another screen comes with a link to it.
func Compute(screen string, f Facts) []Message {
	var all []Message
	for _, e := range Registry {
		if m, ok := e.build(f); ok && e.shownOn(screen) {
			all = append(all, m)
		}
	}
	all = append(all, taxMessages(screen, f)...)
	all = append(all, controlMessages(screen, f)...)
	all = append(all, deadlineMessages(screen, f)...)
	for i := range all {
		if all[i].Main != screen && all[i].Main != "" {
			all[i].Link = &Link{Screen: all[i].Main}
		}
	}
	return Sort(Dedup(all))
}

// Dedup keeps one message per key: the more important one, and at equal importance the larger sum. The first of equal ones stays.
func Dedup(in []Message) []Message {
	best := map[string]int{}
	var out []Message
	for _, m := range in {
		i, seen := best[m.Key]
		if !seen {
			best[m.Key] = len(out)
			out = append(out, m)
			continue
		}
		cur := out[i]
		if m.Importance.rank() < cur.Importance.rank() || (m.Importance.rank() == cur.Importance.rank() && m.Amount > cur.Amount) {
			out[i] = m
		}
	}
	return out
}

// Sort orders by importance, then sum (descending), then reading order, then ID. The input is not changed.
func Sort(in []Message) []Message {
	out := append([]Message(nil), in...)
	sort.SliceStable(out, func(a, b int) bool {
		x, y := out[a], out[b]
		if x.Importance.rank() != y.Importance.rank() {
			return x.Importance.rank() < y.Importance.rank()
		}
		if x.Amount != y.Amount {
			return x.Amount > y.Amount
		}
		if x.Order != y.Order {
			return x.Order < y.Order
		}
		return x.ID < y.ID
	})
	return out
}

// Limit returns the first n messages and how many are hidden. n below 1 shows none and hides all.
func Limit(in []Message, n int) (shown []Message, more int) {
	if n < 0 {
		n = 0
	}
	if len(in) <= n {
		return in, 0
	}
	return in[:n], len(in) - n
}

// ChatFacts returns the messages that may be used as facts of the chat (the Chat flag), in the same order.
func ChatFacts(in []Message) []Message {
	var out []Message
	for _, m := range in {
		if m.Chat {
			out = append(out, m)
		}
	}
	return out
}

func joinKey(parts ...string) string { return strings.Join(parts, "|") }
