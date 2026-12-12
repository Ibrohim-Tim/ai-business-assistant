package insights

import (
	"context"
	"errors"
	"github.com/google/uuid"
	"regexp"
	"strings"
	"sync"
	"testing"
)

var rejectLineRe = regexp.MustCompile(`^llm_reject reason=[a-z_]+ count=[0-9]+$`)

func TestRejectLogLinesFormatAndOrder(t *testing.T) {
	ctx, rl := WithRejectLog(context.Background())
	for _, r := range []Rejection{RejectLatin, RejectAdvice, RejectLatin} {
		recordRejection(ctx, r)
	}
	want := []string{"llm_reject reason=advice count=1", "llm_reject reason=latin count=2"}
	got := rl.Lines()
	if len(got) != len(want) || got[0] != want[0] || got[1] != want[1] {
		t.Fatalf("строки журнала %q, ожидалось %q", got, want)
	}
	for _, line := range got {
		if !rejectLineRe.MatchString(line) {
			t.Errorf("строка %q не в формате llm_reject reason=<ключ> count=<n>", line)
		}
	}
}

// В журнал попадают только ключи закрытого списка: что угодно ещё сводится к «other» и сам текст не пишется.
func TestRejectLogNeverWritesFreeText(t *testing.T) {
	ctx, rl := WithRejectLog(context.Background())
	recordRejection(ctx, Rejection("Яблонеград 640 тыс. ₽ вопрос пользователя"))
	got := rl.Lines()
	if len(got) != 1 || got[0] != "llm_reject reason=other count=1" {
		t.Errorf("строки журнала %q", got)
	}
}

func TestRejectLogKeysMatchTheValidatorsReasons(t *testing.T) {
	// Все причины, которые возвращает ValidateOutput, перечислены в llm.go; список в журнале не отстаёт от него.
	reasons := []Rejection{RejectEmpty, RejectUnbalanced, RejectUnknownPlaceholder, RejectForbiddenChars, RejectDigits,
		RejectLatin, RejectNumeral, RejectDirection, RejectMissingAnchor, RejectForbiddenWord, RejectMissingPlaceholder,
		RejectTooLong, RejectStutter, RejectDoubledUnit, RejectAdvice}
	if len(knownRejections) != len(reasons) {
		t.Errorf("в журнале %d причин, в списке спецификации %d", len(knownRejections), len(reasons))
	}
	ctx, rl := WithRejectLog(context.Background())
	for _, r := range reasons {
		recordRejection(ctx, r)
	}
	for _, line := range rl.Lines() {
		if strings.Contains(line, "reason=other") {
			t.Errorf("известная причина записана как other: %q", line)
		}
	}
	if len(rl.Lines()) != len(reasons) {
		t.Errorf("строк %d, причин %d", len(rl.Lines()), len(reasons))
	}
}

func TestRecordRejectionWithoutALogIsHarmless(t *testing.T) {
	recordRejection(context.Background(), RejectLatin) // счётчика в контексте нет: ничего не происходит
}

func TestRejectLogIsSafeForConcurrentUse(t *testing.T) {
	ctx, rl := WithRejectLog(context.Background())
	var wg sync.WaitGroup
	for i := 0; i < 50; i++ {
		wg.Add(1)
		go func() { defer wg.Done(); recordRejection(ctx, RejectDigits) }()
	}
	wg.Wait()
	if got := rl.Lines(); len(got) != 1 || got[0] != "llm_reject reason=digits count=50" {
		t.Errorf("строки журнала %q", got)
	}
}

// Narrator пишет причину отказа проверки в счётчик запроса; текст ответа модели и значения подстановок в нём не появляются.
func TestNarratorCountsTheValidatorsReason(t *testing.T) {
	cases := []struct {
		name, out, reason string
	}{
		{"чужой плейсхолдер", "{counterparty} задолжал {nonsense}", "unknown_placeholder"},
		{"цифры", "Яблонеград не платит уже 35 дней", "digits"},
		{"латиница", "Counterparty не платит уже {days}", "latin"},
	}
	for _, c := range cases {
		_ = txCaptureLog(t)
		f := &txFormulator{out: c.out}
		n := NewNarrator(f)
		ctx, rl := WithRejectLog(context.Background())
		text, source := n.phrase(ctx, txPhrase(t, "дебитор больше 60 дней"), uuid.Nil)
		if source != SourceTemplate || text == "" {
			t.Fatalf("%s: источник %q", c.name, source)
		}
		want := "llm_reject reason=" + c.reason + " count=1"
		if got := rl.Lines(); len(got) != 1 || got[0] != want {
			t.Errorf("%s: строки журнала %q, ожидалось %q", c.name, got, want)
		}
		for _, line := range rl.Lines() {
			for _, leak := range []string{"Яблонеград", "35", "Counterparty", "задолжал", "не платит"} {
				if strings.Contains(line, leak) {
					t.Errorf("%s: в строке журнала %q есть %q", c.name, line, leak)
				}
			}
		}
	}
}

// Счёт идёт по запросу: два вызова с одним счётчиком дают count=2, чужой запрос не затрагивается.
func TestNarratorRejectCountsAreCumulativePerRequest(t *testing.T) {
	_ = txCaptureLog(t)
	n := NewNarrator(&txFormulator{out: "Debt не платит"})
	ctx1, rl1 := WithRejectLog(context.Background())
	_, rl2 := WithRejectLog(context.Background())
	p := txPhrase(t, "дебитор больше 60 дней")
	n.phrase(ctx1, p, uuid.Nil)
	n.phrase(ctx1, p, uuid.Nil)
	if got := rl1.Lines(); len(got) != 1 || got[0] != "llm_reject reason=latin count=2" {
		t.Errorf("запрос 1: %q", got)
	}
	if got := rl2.Lines(); len(got) != 0 {
		t.Errorf("запрос 2: %q", got)
	}
}

// Отказом проверки не считаются: принятый ответ, сбой самой модели, ответ из кэша, фраза без модели, счётчика нет.
func TestNarratorDoesNotCountWhatIsNotAValidatorRejection(t *testing.T) {
	p := txPhrase(t, "дебитор больше 60 дней")

	_ = txCaptureLog(t)
	good := NewNarrator(&txFormulator{out: "{counterparty} не платит уже {days}, а это {amount} просрочки."})
	ctx, rl := WithRejectLog(context.Background())
	good.phrase(ctx, p, uuid.Nil) // принят
	good.phrase(ctx, p, uuid.Nil) // из кэша
	if got := rl.Lines(); len(got) != 0 {
		t.Errorf("принятый ответ и кэш: %q", got)
	}

	failing := NewNarrator(&txFormulator{err: errors.New("сбой сети")})
	ctx2, rl2 := WithRejectLog(context.Background())
	failing.phrase(ctx2, p, uuid.Nil)
	if got := rl2.Lines(); len(got) != 0 {
		t.Errorf("сбой модели не отказ проверки: %q", got)
	}

	templateOnly := p
	templateOnly.TemplateOnly = true
	ctx3, rl3 := WithRejectLog(context.Background())
	NewNarrator(&txFormulator{out: "Debt"}).phrase(ctx3, templateOnly, uuid.Nil)
	if got := rl3.Lines(); len(got) != 0 {
		t.Errorf("фраза без модели: %q", got)
	}

	NewNarrator(&txFormulator{out: "Debt"}).phrase(context.Background(), p, uuid.Nil) // без счётчика: без паники
}
