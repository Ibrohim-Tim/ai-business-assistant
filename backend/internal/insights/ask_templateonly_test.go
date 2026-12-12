package insights

import (
	"context"
	"fmt"
	"github.com/google/uuid"
	"testing"
)

// «Просрочки больше месяца нет», сумма срока и сумма срока частично формулируются только шаблоном при
// любых значениях (замер 2026-11-01: 1 из 5 с отказами missing_anchor; 0 из 5 с отказами advice; по
// прочтению принятого ответа «Известно, что сумма платежей составляет…» неполная сумма читается как
// полная). Модель не вызывается, источник template, текст равен шаблону с подстановкой.
func TestNoOverdueAndDeadlineAmountsNeverCallTheModel(t *testing.T) {
	phrases := map[string]Phrase{"без просрочки": noOverduePhrase()}
	for _, sum := range []int64{0, 1, 100, rub(5_000), rub(450_000), 9_000_000_000_000} {
		phrases[fmt.Sprintf("сумма %d", sum)] = deadlineAmountPhrase(sum)
		phrases[fmt.Sprintf("сумма частично %d", sum)] = deadlineAmountPartialPhrase(sum)
	}
	for name, p := range phrases {
		if !p.TemplateOnly {
			t.Errorf("%s: TemplateOnly = false", name)
		}
		fm := &txFormulator{out: "ответ, который не должен быть использован"}
		text, src := NewNarrator(fm).phrase(context.Background(), p, uuid.Nil)
		if fm.calls() != 0 || src != SourceTemplate || text != p.Text() {
			t.Errorf("%s: вызовов модели %d, источник %s, текст %q", name, fm.calls(), src, text)
		}
	}

	// Сквозная проверка: «просрочки нет» идёт первой находкой /ask по дебиторке, модель всё равно молчит.
	f := evHealthy(evD29)
	f.receivables = report(dated("ООО «А»", rub(100_000), 30), dated("ИП В", rub(10_000), 5))
	fm := &txFormulator{out: "ответ, который не должен быть использован"}
	a := askRun(t, f, ReportReceivables, fm)
	wantKinds(t, "без просрочки", a, FindingReceivablesNoOverdue)
	if fm.calls() != 0 || a.Source != SourceTemplate || a.Findings[0].Text != "Долгов с просрочкой больше месяца нет." {
		t.Errorf("вызовов модели %d, источник %s, текст %q", fm.calls(), a.Source, a.Findings[0].Text)
	}
}
