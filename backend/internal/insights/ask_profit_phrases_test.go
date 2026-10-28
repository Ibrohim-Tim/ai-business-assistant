package insights

import (
	"regexp"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/reports"
)

// Фразы /ask по прибыли в А3 идут только по шаблону (решение пользователя: замер живой модели один
// раз, после правила «советов нет» в llm.go). Эти тесты закрепляют это и общие свойства всех
// текстов. Проверки Meaning, якорей и запретов (Phrase.Anchors, Phrase.Forbidden) пишутся вместе с
// конструкторами фраз: они обращаются к внутренним функциям, которых до кода нет.

type pfScenario struct {
	name   string
	f      *pfFake
	period string
}

// pfScenarios — по сценарию на каждый вид находки и каждую клетку таблицы 3×3.
func pfScenarios() []pfScenario {
	var out []pfScenario
	for _, c := range pfCells() {
		out = append(out, pfScenario{"клетка: " + c.name, pfComplete(pfProfitSide(c.cur), pfProfitSide(c.prev)), "last_month"})
	}
	for _, cur := range []int64{200_000_000, -150_000_000, 0} {
		out = append(out, pfScenario{"неполный месяц", pfPartial(pfProfitSide(cur), pfProfitSide(pfBase)), "this_month"})
	}
	prev := pfSide{income: 500_000_000, expense: 300_000_000}
	for _, cur := range []pfSide{
		{600_000_000, 350_000_000}, {600_000_000, 250_000_000}, {400_000_000, 350_000_000}, {400_000_000, 250_000_000},
		{500_000_000, 350_000_000}, {600_000_000, 300_000_000},
	} {
		out = append(out, pfScenario{"причины", pfComplete(cur, prev), "last_month"})
	}
	for name, from := range map[string]*reports.Date{
		"data_from неизвестна": nil, "период до данных": pfDate(2026, time.September, 10),
		"период начинается раньше данных": pfDate(2026, time.August, 15),
		"база частично":                   pfDate(2026, time.July, 15), "база до данных": pfDate(2026, time.August, 1),
	} {
		out = append(out, pfScenario{name, pfWithDataFrom(pfComplete(pfProfitSide(200_000_000), pfProfitSide(pfBase)), "last_month", from), "last_month"})
	}

	months := pfMonths(2026, time.August, false, 50_000_000, 150_000_000, 160_000_000, 140_000_000, 100_000_000, 60_000_000)
	series := pfReport(2026, time.August, 31, false, pfProfitSide(60_000_000), pfProfitSide(100_000_000), months)
	out = append(out, pfScenario{"серия снижений", &pfFake{byPeriod: map[string]reports.ProfitReport{"last_month": series}}, "last_month"})

	short := pfMonths(2026, time.August, false, pfNil, pfNil, pfNil, pfNil, 100_000_000, 60_000_000)
	notEval := pfReport(2026, time.August, 31, false, pfProfitSide(60_000_000), pfProfitSide(100_000_000), short)
	out = append(out, pfScenario{"серия не оценена", &pfFake{byPeriod: map[string]reports.ProfitReport{"last_month": notEval}}, "last_month"})

	pm := pfMonths(2026, time.September, true, 150_000_000, 160_000_000, 140_000_000, 100_000_000, 60_000_000, 20_000_000)
	partialSeries := pfReport(2026, time.September, 29, true, pfProfitSide(20_000_000), pfProfitSide(60_000_000), pm)
	out = append(out, pfScenario{"неполный месяц и серия", &pfFake{byPeriod: map[string]reports.ProfitReport{"this_month": partialSeries}}, "this_month"})

	out = append(out, pfScenario{"нет данных", &pfFake{byPeriod: map[string]reports.ProfitReport{"this_month": {}}}, "this_month"})
	return out
}

// Закрытый список видов находок /ask по прибыли (ТЗ). Новый вид попадает в ответ только через ТЗ.
var pfClosedKinds = map[FindingKind]bool{
	pfKUnknown: true, pfKNoDataYet: true, pfKDataFrom: true, pfKBaseIncomplete: true, pfKBaseBefore: true,
	pfKTotal: true, pfKChange: true, pfKToZero: true, pfKTurnedLoss: true, pfKFromZero: true, pfKZero: true,
	pfKLossFromZero: true, pfKTurnedProfit: true, pfKLossToZero: true, pfKLossChange: true, pfKDrivers: true,
	pfKDecline: true, FindingNoData: true,
}

// В А3 модель по прибыли не вызывается ни в одном сценарии, источник всегда шаблон.
func TestProfitModelIsNeverCalled(t *testing.T) {
	for _, s := range pfScenarios() {
		model := &txFormulator{out: "ответ модели, которого быть не должно"}
		a := pfAsk(t, s.f, s.period, model)
		if model.calls() != 0 || a.Source != SourceTemplate {
			t.Errorf("%s: вызовов модели %d, источник %s", s.name, model.calls(), a.Source)
		}
		for _, f := range a.Findings {
			if strings.Contains(f.Text, "ответ модели") {
				t.Errorf("%s: в тексте ответ модели: %q", s.name, f.Text)
			}
		}
	}
}

func TestProfitKindsAreFromTheClosedList(t *testing.T) {
	seen := map[FindingKind]bool{}
	for _, s := range pfScenarios() {
		a := pfAsk(t, s.f, s.period, nil)
		if len(a.Findings) > maxFindings {
			t.Errorf("%s: находок %d, предел %d", s.name, len(a.Findings), maxFindings)
		}
		for _, f := range a.Findings {
			seen[f.Kind] = true
			if !pfClosedKinds[f.Kind] {
				t.Errorf("%s: вид %q вне закрытого списка", s.name, f.Kind)
			}
		}
	}
	// Сценарии вместе дают все виды: ни один вид не остался без теста.
	for k := range pfClosedKinds {
		if !seen[k] {
			t.Errorf("вид %q не встретился ни в одном сценарии", k)
		}
	}
}

var (
	pfLatin       = regexp.MustCompile(`[A-Za-z]`)
	pfAdviceStems = []string{"требуется", "необходим", "следует", "срочн", "рекоменд", "немедленн", "действий",
		"нужно", "стоит", "совет", "предлага", "обратите внимание", "важно", "пора "}
)

// Тексты находок и оговорки: без остатков плейсхолдеров, латиницы, двойных пробелов, советов,
// вопросов и восклицаний; каждое предложение кончается точкой.
func TestProfitTextsAreClean(t *testing.T) {
	for _, s := range pfScenarios() {
		a := pfAsk(t, s.f, s.period, nil)
		var texts []string
		for _, f := range a.Findings {
			texts = append(texts, f.Text)
		}
		texts = append(texts, a.Notes...)
		for _, raw := range texts {
			text := askNorm(raw)
			low := strings.ReplaceAll(strings.ToLower(text), "ё", "е")
			switch {
			case strings.ContainsAny(text, "{}"):
				t.Errorf("%s: остался плейсхолдер: %q", s.name, text)
			case pfLatin.MatchString(text):
				t.Errorf("%s: латиница: %q", s.name, text)
			case strings.Contains(text, "  "):
				t.Errorf("%s: двойной пробел: %q", s.name, text)
			case strings.ContainsAny(text, "!?…"):
				t.Errorf("%s: восклицание, вопрос или многоточие: %q", s.name, text)
			case !strings.HasSuffix(text, "."):
				t.Errorf("%s: нет точки в конце: %q", s.name, text)
			case len([]rune(text)) > 220:
				t.Errorf("%s: текст длиннее 220 знаков: %q", s.name, text)
			}
			for _, stem := range pfAdviceStems {
				if strings.Contains(low, stem) {
					t.Errorf("%s: совет или оценка %q в тексте: %q", s.name, stem, text)
				}
			}
		}
	}
}

// Предмет ответа прибыль: слово «расход» без «доходов» (то есть ответ про расходы вместо прибыли)
// допустимо только в причинах («расходы выросли на …»).
func TestProfitFindingsStayOnTheSubject(t *testing.T) {
	for _, s := range pfScenarios() {
		a := pfAsk(t, s.f, s.period, nil)
		for _, f := range a.Findings {
			low := strings.ToLower(askNorm(f.Text))
			if f.Kind == pfKDrivers || f.Kind == pfKDecline || f.Kind == FindingNoData {
				continue
			}
			if strings.Contains(low, "расходы выросли") || strings.Contains(low, "расходы снизились") {
				t.Errorf("%s: причины внутри находки %s: %q", s.name, f.Kind, f.Text)
			}
			if f.Kind == pfKChange && !strings.Contains(low, "прибыл") {
				t.Errorf("%s: в находке profit_change нет слова «прибыль»: %q", s.name, f.Text)
			}
			if f.Kind == pfKLossChange && !strings.Contains(low, "убыт") {
				t.Errorf("%s: в находке profit_loss_change нет слова «убыток»: %q", s.name, f.Text)
			}
		}
	}
}
