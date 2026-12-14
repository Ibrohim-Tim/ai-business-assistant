package chatllm

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
)

type fakeMessages struct {
	msgs []ChatMessage
	err  error
	asks int
}

func (f *fakeMessages) ChatMessages(context.Context, uuid.UUID) ([]ChatMessage, error) {
	f.asks++
	return f.msgs, f.err
}

func runAttention(t *testing.T, src MessageSource, lines bool, nm *Namer) (Output, error) {
	t.Helper()
	ex := NewExecutor(stubProfit{})
	ex.Messages = src
	outs, err := ex.Run(context.Background(), uuid.New(), []Resolved{{Tool: ToolMessages}}, nm, lines, time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC))
	if err != nil {
		return Output{}, err
	}
	if len(outs) != 1 {
		t.Fatalf("результатов %d", len(outs))
	}
	return outs[0], nil
}

// Сообщения реестра показываются слово в слово: блок экрана и строки для модели те же тексты, ничего не добавлено и не переписано.
func TestAttentionShowsTheRegistryTextsVerbatim(t *testing.T) {
	src := &fakeMessages{msgs: []ChatMessage{
		{ID: "money.cash_gap", Importance: "important", Text: "Возможен кассовый разрыв с 3 февраля, до −10 000 ₽."},
		{ID: "expenses.uncategorized", Importance: "attention", Text: "12% расходов без категории"},
	}}
	out, err := runAttention(t, src, true, NewNamer())
	if err != nil || out.Empty || out.Tool != ToolMessages || out.Title != "Показываю: что требует внимания" {
		t.Fatalf("%+v %v", out, err)
	}
	if len(out.Blocks) != 1 || out.Blocks[0].Type != "notes" || out.Blocks[0].Tool != ToolMessages {
		t.Fatalf("блоки: %+v", out.Blocks)
	}
	for i, m := range src.msgs {
		if out.Blocks[0].Notes[i] != m.Text || out.Lines[i] != m.Text {
			t.Errorf("сообщение %d переписано: блок %q, строка %q, ждали %q", i, out.Blocks[0].Notes[i], out.Lines[i], m.Text)
		}
	}
	if len(out.Lines) != len(src.msgs) {
		t.Errorf("строк %d, ждали %d", len(out.Lines), len(src.msgs))
	}
}

// В режиме planner строк для модели нет вообще (lines=false): текст клиентских данных облачной модели не уходит.
func TestAttentionGivesTheModelNothingInPlannerMode(t *testing.T) {
	out, err := runAttention(t, &fakeMessages{msgs: []ChatMessage{{Text: "12% расходов без категории"}}}, false, NewNamer())
	if err != nil || out.Empty || len(out.Lines) != 0 || len(out.Blocks) != 1 || out.Blocks[0].Notes[0] != "12% расходов без категории" {
		t.Fatalf("%+v %v", out, err)
	}
}

// Названия контрагентов в строках для модели заменены токенами, в блоках для пользователя остаются настоящими.
func TestAttentionMasksCounterpartiesForTheModel(t *testing.T) {
	nm := NewNamer()
	nm.Token(KindCounterparty, "ООО Ромашка")
	out, err := runAttention(t, &fakeMessages{msgs: []ChatMessage{{Text: "Долг ООО Ромашка просрочен."}}}, true, nm)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(out.Blocks[0].Notes[0], "ООО Ромашка") || strings.Contains(out.Lines[0], "ООО Ромашка") {
		t.Errorf("блок %q, строка %q", out.Blocks[0].Notes[0], out.Lines[0])
	}
}

func TestAttentionEmptyUnavailableAndErrors(t *testing.T) {
	out, err := runAttention(t, &fakeMessages{}, true, NewNamer())
	if err != nil || !out.Empty || out.Message != "Замечаний по проверенным правилам нет." || len(out.Blocks) != 1 {
		t.Errorf("нет сообщений: %+v %v", out, err)
	}
	out, err = runAttention(t, nil, true, NewNamer())
	if err != nil || !out.Empty || out.Message != "Замечания по учёту сейчас недоступны." {
		t.Errorf("реестр не подключён: %+v %v", out, err)
	}
	boom := errors.New("сбой")
	if _, err := runAttention(t, &fakeMessages{err: boom}, true, NewNamer()); !errors.Is(err, boom) {
		t.Errorf("ошибка источника: %v", err)
	}
}

func TestAttentionToolTakesNoArguments(t *testing.T) {
	if _, err := Resolve(Call{Tool: ToolMessages}, rc); err != nil {
		t.Errorf("без аргументов: %v", err)
	}
	for _, a := range []Args{{Months: 3}, {Focus: "all"}, {Metric: "income"}, {PeriodArg: PeriodArg{Period: "this_month"}}} {
		if _, err := Resolve(Call{Tool: ToolMessages, Args: a}, rc); !errors.Is(err, ErrBadArgs) {
			t.Errorf("лишний аргумент принят: %+v: %v", a, err)
		}
	}
}

// Сервис подключает источник: WithMessages возвращает тот же сервис, и исполнитель читает именно его.
func TestWithMessagesWiresTheSource(t *testing.T) {
	svc := NewService(stubProfit{}, nil, Config{DailyLimit: 1, BudgetTokens: 1}, nil)
	src := &fakeMessages{msgs: []ChatMessage{{Text: "x"}}}
	if svc.WithMessages(src) != svc || svc.exec.Messages != src {
		t.Fatal("источник не подключён")
	}
}
