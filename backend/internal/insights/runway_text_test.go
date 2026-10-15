package insights

import (
	"context"
	"strings"
	"testing"
)

// Спецификация запретов запаса хода выписана здесь отдельно от кода: тест, перебирающий
// список из кода, не заметил бы потерянной основы.
var (
	wantRunwayForbidden = []string{"немедленн", "действий"}
	// Все четыре формулировки правила запаса хода получают один и тот же запрет; у остальных
	// фраз карточки списка запретов нет.
	runwayPhraseNames = map[string]bool{
		"запас хода critical": true, "запас хода warning": true,
		"запас хода меньше суток": true, "остаток нулевой": true,
	}
)

func TestRunwayForbiddenIsSetOnlyOnRunwayPhrases(t *testing.T) {
	seen := 0
	for _, c := range txFlags(txIdentity) {
		got := PhraseFor(c.flag).Forbidden
		if !runwayPhraseNames[c.name] {
			if len(got) != 0 {
				t.Errorf("%s: запреты %v у фразы, для которой они не предусмотрены", c.name, got)
			}
			continue
		}
		seen++
		if len(got) != len(wantRunwayForbidden) {
			t.Errorf("%s: запретов %d, в спецификации %d", c.name, len(got), len(wantRunwayForbidden))
			continue
		}
		have := map[string]bool{}
		for _, stem := range got {
			have[stem] = true
		}
		for _, stem := range wantRunwayForbidden {
			if !have[stem] {
				t.Errorf("%s: нет запрещённой основы %q", c.name, stem)
			}
		}
	}
	if seen != len(runwayPhraseNames) {
		t.Errorf("просмотрено %d формулировок запаса хода, ожидалось %d: названия разошлись с набором txFlags", seen, len(runwayPhraseNames))
	}
}

// Каждая основа действует сама по себе: собственный шаблон (он проходит проверку) плюс одна
// основа отклоняется именно как forbidden_word.
func TestRunwayEveryForbiddenStemIsEffective(t *testing.T) {
	for name := range runwayPhraseNames {
		p := txPhrase(t, name)
		if _, err := ValidateOutput(p.Template, p); err != nil {
			t.Fatalf("%s: собственный шаблон отклонён: %v", name, err)
		}
		for _, stem := range wantRunwayForbidden {
			if _, err := ValidateOutput(p.Template+" "+stem, p); err != RejectForbiddenWord {
				t.Errorf("%s: основа %q: причина %v, ожидалась forbidden_word", name, stem, err)
			}
		}
	}
}

// Ответы из замеров запаса хода: нормальные проходят, с призывом к действиям — нет. Каждая
// основа проверяется отдельным ответом, в котором нет второй.
func TestRunwayCriticalVerdicts(t *testing.T) {
	p := txPhrase(t, "запас хода critical")
	normal := []string{
		"Денег на счёте осталось критически мало — хватит примерно на {days} при нынешних расходах.",
		"Критически мало денег на счёте — их хватит примерно на {days} при нынешних расходах.",
		"Остаток средств на счёте критически низок: при текущих расходах денег хватит лишь на {days}.",
		"Остаток средств на счёте критически мал — их хватит примерно на {days} при текущих расходах.",
		"При текущих расходах средств на счёте хватит примерно на {days} — ситуация критическая.",
		"Денег на счёте хватит примерно на {days} при нынешних расходах — это критически мало.",
		// «действительно» и «действует» начинаются с тех же букв, но основа «действий» не совпадает
		"Денег на счёте действительно хватит лишь на {days} при нынешних расходах.",
		"При нынешних расходах запас действует всего {days}.",
	}
	for _, text := range normal {
		if _, err := ValidateOutput(text, p); err != nil {
			t.Errorf("нормальный ответ отклонён (%v): %q", err, text)
		}
	}
	bad := []struct{ text, why string }{
		{"Денег на счёте хватит примерно на {days} при нынешних расходах — ситуация требует немедленных действий.", "обе основы"},
		{"Денег на счёте хватит примерно на {days} при нынешних расходах — нужно немедленно что-то делать.", "только «немедленн»"},
		{"Денег на счёте хватит примерно на {days} при нынешних расходах — ситуация требует действий.", "только «действий»"},
		{"Немедленное внимание: денег хватит примерно на {days}.", "«немедленн» в начале ответа"},
	}
	for _, c := range bad {
		if _, err := ValidateOutput(c.text, p); err != RejectForbiddenWord {
			t.Errorf("%s: %q: причина %v, ожидалась forbidden_word", c.why, c.text, err)
		}
	}
}

// Запретные основы остаются у кода: в запрос к модели они не уходят.
func TestRunwayForbiddenStemsAreNotSentToTheModel(t *testing.T) {
	flag := txFlagByName(t, "запас хода critical")
	fm := &txFormulator{out: "Денег на счёте осталось критически мало — хватит примерно на {days} при нынешних расходах."}
	card := NewNarrator(fm).Card(context.Background(), txEvalWith(&flag))
	if fm.calls() != 1 || card.Source != SourceLLM {
		t.Fatalf("вызовов модели %d, источник %s; ожидались 1 и llm", fm.calls(), card.Source)
	}
	req := fm.reqs[0]
	for _, stem := range wantRunwayForbidden {
		if strings.Contains(req.User, stem) {
			t.Errorf("запрещённая основа %q попала в запрос: %s", stem, req.User)
		}
	}
}

// Ответ модели с призывом к действиям не доходит до карточки: берётся шаблон.
func TestRunwayCardFallsBackToTheTemplateOnAnAdvisoryAnswer(t *testing.T) {
	flag := txFlagByName(t, "запас хода critical")
	fm := &txFormulator{out: "Денег на счёте хватит примерно на {days} при нынешних расходах — ситуация требует немедленных действий."}
	txCaptureLog(t)
	card := NewNarrator(fm).Card(context.Background(), txEvalWith(&flag))
	if card.Source != SourceTemplate || card.Main != PhraseFor(flag).Text() {
		t.Errorf("карточка %q (%s), ожидался шаблон %q", card.Main, card.Source, PhraseFor(flag).Text())
	}
}
