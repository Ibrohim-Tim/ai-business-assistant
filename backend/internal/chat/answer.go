package chat

import (
	"context"
	"errors"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

// Сборка ответа чата (этап 3): по интенту и периоду из роутера код читает существующие отчёты и собирает структурный ответ
// шаблонами. Модели нет. Числа и даты проходят только через помощники builder и затем сверяются по фактам (answer_facts.go).

// AnswerStatus — исход сборки.
type AnswerStatus string

const (
	AnswerOK      AnswerStatus = "ok"      // ответ собран
	AnswerNoData  AnswerStatus = "no_data" // данных пока нет (нет снимков остатка или период позже данных): Message объясняет
	AnswerRefusal AnswerStatus = "refusal" // служебный отказ: Message — фиксированный текст
	AnswerUnclear AnswerStatus = "unclear" // не понял: Message — фиксированный текст, Suggestions — варианты
	AnswerFailed  AnswerStatus = "failed"  // ответ не прошёл проверку чисел: безопасный текст вместо него
)

// Headline — главная цифра ответа: подпись «Остаток на счетах» и значение «412 300 ₽». Подпись без двоеточия и точки: клиент
// показывает подпись и значение раздельно (подпись над значением), а не одной строкой через двоеточие («Денег хватит примерно на
// 137 дней» читается только так).
type Headline struct {
	Label string
	Value string
}

// Item — строка списка: контрагент, срок, статья расходов. Name — данные клиента (имя, название), в проверку чисел не входит;
// Detail и Amount собраны кодом и проверяются.
type Item struct {
	Name   string
	Detail string
	Amount string
}

// Answer — готовый ответ чата. Тексты написаны кодом по шаблонам; текста вопроса пользователя в нём нет.
type Answer struct {
	Status AnswerStatus
	Intent Intent
	// Period — период ответа у интентов с периодом (как у роутера), у остальных пусто.
	Period string
	// Title — понятый вопрос: «Показываю: расходы за этот месяц». Всегда называет интент и период.
	Disclaimer string
	Title      string
	Headline   *Headline
	Notes      []string
	Items      []Item
	// Message — текст целиком, когда главной цифры нет: «данных пока нет», отказ, «не понял», пустой список.
	Message string
	// AsOf — дата данных (по ней отчёты считают «сегодня»); DataLine — «Данные на 29 сентября 2026 года».
	AsOf     *time.Time
	DataLine string
	// Stale — данные старше трёх суток относительно сегодняшней даты (ровно три суток ещё свежие).
	Stale       bool
	Suggestions []Chip
}

// StaleAfterDays — данные старше стольких суток считаются устаревшими (как `staleDataAfterDays` в приложении).
const StaleAfterDays = 3

// maxItems — сколько строк показывает список ответа.
const maxItems = 5

// Ошибки сборки. В них нет ни текста вопроса, ни данных клиента.
var (
	// ErrNotRouted — Answer вызван с результатом, у которого нет интента данных, отказа или «не понял».
	ErrNotRouted = errors.New("chat: результат роутера не годится для сборки ответа")
	// ErrUnverified — ответ не прошёл проверку чисел по фактам; вместе с ней возвращается безопасный ответ (AnswerFailed).
	ErrUnverified = errors.New("chat: ответ не прошёл проверку чисел по фактам")
)

// Assembler собирает ответы из отчётов. Отчёты берутся через insights.Reports (в боевом коде это *reports.Service, в тестах
// подставные), в базу сам пакет не ходит.
type Assembler struct {
	Reports insights.Reports

	// tamper — только для тестов: меняет собранный ответ до проверки чисел (так проверяется, что проверка действительно
	// заменяет ответ). В боевом коде не задаётся.
	tamper func(*Answer)
}

// NewAssembler создаёт сборщик ответов.
func NewAssembler(src insights.Reports) *Assembler { return &Assembler{Reports: src} }

// Answer собирает ответ на результат роутера. today — сегодняшняя дата по Москве (для признака устаревших данных). Клиент
// берётся только из токена вызывающего. Отказы и «не понял» получают фиксированный текст и чипы без обращения к отчётам.
// Данных нет — ответ AnswerNoData, а не нули. Ошибка отчёта возвращается как есть (вызывающий отвечает 5xx без подробностей).
func (a *Assembler) Answer(ctx context.Context, clientID uuid.UUID, r Result, today time.Time) (Answer, error) {
	switch r.Status {
	case StatusRefusal, StatusUnclear:
		return fixedAnswer(r), nil
	case StatusRouted:
	default:
		return Answer{}, ErrNotRouted
	}
	if !r.Intent.IsData() {
		return Answer{}, ErrNotRouted
	}
	b := newBuilder()
	ans, err := a.build(ctx, b, clientID, r)
	if err != nil {
		return Answer{}, err
	}
	ans.Intent = r.Intent
	ans.Period = r.Period
	if ans.Title == "" {
		ans.Title = b.title(r)
	}
	if ans.AsOf != nil {
		ans.DataLine = "Данные на " + b.date(*ans.AsOf)
		ans.Stale = isStale(*ans.AsOf, today)
		if r.PeriodIgnored {
			ans.Notes = append([]string{"Этот вопрос про состояние на сегодня, поэтому период из вопроса не учтён: показываю данные на " + b.date(*ans.AsOf) + "."}, ans.Notes...)
		}
	}
	ans.Suggestions = followUps(r.Intent)
	if a.tamper != nil {
		a.tamper(&ans)
	}
	if err := b.verify(ans); err != nil {
		return failedAnswer(r.Intent), ErrUnverified
	}
	return ans, nil
}

func (a *Assembler) build(ctx context.Context, b *builder, clientID uuid.UUID, r Result) (Answer, error) {
	switch r.Intent {
	case BalanceNow, BalanceChange:
		return a.balance(ctx, b, clientID, r)
	case BalanceForecast:
		return a.forecast(ctx, b, clientID, r)
	case ReceivablesTotal, ReceivablesOverdue:
		return a.receivables(ctx, b, clientID, r)
	case PayablesTotal, PayablesOverdue, PayablesDueWeek:
		return a.payables(ctx, b, clientID, r)
	case DeadlinesNext:
		return a.deadlines(ctx, b, clientID, r)
	case PeriodSummary:
		return a.periodSummary(ctx, b, clientID, r)
	}
	return a.buildSpending(ctx, b, clientID, r)
}

// fixedAnswer — отказ или «не понял»: фиксированный текст владельца и варианты чипов, отчёты не читаются.
func fixedAnswer(r Result) Answer {
	text, _ := FixedText(r.Intent)
	status := AnswerRefusal
	if r.Status == StatusUnclear {
		status = AnswerUnclear
	}
	return Answer{Status: status, Intent: r.Intent, Message: text, Suggestions: append([]Chip(nil), r.Suggestions...)}
}

// failedAnswer — безопасный ответ, когда числа не сошлись с фактами: без цифр, с вариантами вопросов.
func failedAnswer(i Intent) Answer {
	return Answer{
		Status:      AnswerFailed,
		Intent:      i,
		Message:     "Не получилось собрать ответ. Выберите вопрос из списка.",
		Suggestions: Chips(),
	}
}

// noData — «данных пока нет» без нулей.
func noData(msg string) Answer { return Answer{Status: AnswerNoData, Message: msg} }

const noDataText = "Данных пока нет: синхронизация с учётом ещё не прошла."

// isStale: данные старше StaleAfterDays суток относительно сегодняшней даты.
func isStale(asOf, today time.Time) bool {
	return reports.DaysBetween(asOf, today) > StaleAfterDays
}

// dayOf — дата без времени (UTC-полночь) из даты отчёта.
func dayOf(d *reports.Date) *time.Time {
	if d == nil {
		return nil
	}
	t := d.Time()
	t = time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
	return &t
}

// followUps — чипы-продолжения: остальные чипы того же раздела, затем другие, пока не наберётся хотя бы три.
func followUps(i Intent) []Chip {
	group := infoOf(i).Group
	var out, rest []Chip
	for _, c := range chips {
		switch {
		case c.Intent == i:
		case infoOf(c.Intent).Group == group:
			out = append(out, c)
		default:
			rest = append(rest, c)
		}
	}
	for _, c := range rest {
		if len(out) >= 3 {
			break
		}
		out = append(out, c)
	}
	return out
}
