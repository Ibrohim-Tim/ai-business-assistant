package insights

import (
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/format"
)

// Спецификация якорей и запретов фраз расходов выписана литералами, независимо от кода.
var (
	wantIncomeForbidden   = []string{"доход", "выручк", "прибыл", "поступ"}
	wantExpensesForbidden = map[string][]string{
		"up":         append([]string{"не вырос", "не увелич", "не подрос"}, wantIncomeForbidden...),
		"down":       append([]string{"не снизил", "не сократ", "не уменьш"}, wantIncomeForbidden...),
		"partial_up": append([]string{"не вырос", "не увелич", "не подрос"}, wantIncomeForbidden...),
		"flat": append([]string{
			"больше", "меньше", "вырос", "выраст", "увелич", "подрос", "снизил", "сниз", "упал", "уменьш", "сократ",
		}, wantIncomeForbidden...),
	}
)

func expensesPhrases() map[string]Phrase {
	return map[string]Phrase{
		"up":         expensesUpPhrase(rub(1_300_000), rub(1_000_000), "30%"),
		"down":       expensesDownPhrase(rub(700_000), rub(1_000_000), "30%"),
		"flat":       expensesFlatPhrase(rub(1_050_000), rub(1_000_000)),
		"partial_up": expensesPartialUpPhrase(rub(1_300_000), rub(1_000_000), "30%"),
	}
}

func TestExpensesPhrasesPassTheirOwnValidatorAndRepeatRule(t *testing.T) {
	for name, p := range expensesPhrases() {
		if _, err := ValidateOutput(p.Template, p); err != nil {
			t.Errorf("%s: собственный шаблон отклонён: %v", name, err)
		}
		if rej := checkRepeats(p.Template, p.Values); rej != "" {
			t.Errorf("%s: %s", name, rej)
		}
		// «Не изменились» только по шаблону (замер 0 из 20); остальные идут через модель.
		if p.TemplateOnly != (name == "flat") {
			t.Errorf("%s: TemplateOnly = %v", name, p.TemplateOnly)
		}
	}
}

func TestExpensesForbiddenSpecification(t *testing.T) {
	for name, p := range expensesPhrases() {
		want := wantExpensesForbidden[name]
		have := map[string]bool{}
		for _, stem := range p.Forbidden {
			have[stem] = true
		}
		if len(p.Forbidden) != len(want) {
			t.Errorf("%s: запретов %d, в спецификации %d", name, len(p.Forbidden), len(want))
		}
		for _, stem := range want {
			if !have[stem] {
				t.Errorf("%s: нет запрещённой основы %q", name, stem)
				continue
			}
			// собственный шаблон плюс одна основа; направление фразы может сработать раньше
			// запрета для слов направления, любая из двух причин — отклонение
			_, err := ValidateOutput(p.Template+" "+stem, p)
			if err != RejectForbiddenWord && !(err == RejectDirection && (name == "up" || name == "down" || name == "partial_up")) {
				t.Errorf("%s: основа %q: причина %v", name, stem, err)
			}
		}
	}
}

func TestExpensesFlippedMeaningIsRejected(t *testing.T) {
	phrases := expensesPhrases()
	cases := []struct{ phrase, text string }{
		{"up", "Расходы за месяц не выросли на {change}: {amount} против {previous} месяцем ранее."},
		{"up", "Расходы за месяц не увеличились на {change}: {amount} против {previous} месяцем ранее."},
		{"up", "Расходы за месяц снизились на {change}: {amount} против {previous} месяцем ранее."},
		{"up", "Доходы за месяц выросли на {change}: {amount} против {previous} месяцем ранее."},
		{"up", "Выручка за месяц выросла на {change}: {amount} против {previous} месяцем ранее."},
		{"up", "Месяц: {change}, {amount} против {previous} ранее, выросли."},
		{"down", "Расходы за месяц не снизились на {change}: {amount} против {previous} месяцем ранее."},
		{"down", "Расходы за месяц не сократились на {change}: {amount} против {previous} месяцем ранее."},
		{"down", "Расходы за месяц не уменьшились на {change}: {amount} против {previous} месяцем ранее."},
		{"down", "Расходы за месяц выросли на {change}: {amount} против {previous} месяцем ранее."},
		{"down", "Прибыль за месяц снизилась на {change}: {amount} против {previous} месяцем ранее."},
		{"flat", "Расходы за месяц без существенных изменений: {amount} против {previous} месяцем ранее."},
		{"flat", "Расходы за месяц выросли: {amount} против {previous} месяцем ранее, но не изменились."},
		{"flat", "Расходы за месяц почти не изменились, но стали больше: {amount} против {previous} месяцем ранее."},
		{"flat", "Доходы за месяц не изменились: {amount} против {previous} месяцем ранее."},
		{"partial_up", "Расходы месяца уже {amount} — на {change} меньше, чем за весь прошлый месяц ({previous})."},
		{"partial_up", "Расходы месяца уже {amount} — на {change} больше, чем за прошлый месяц ({previous})."},
		{"partial_up", "Расходы месяца не выросли: {amount}, на {change} больше, чем за весь прошлый месяц ({previous})."},
		{"partial_up", "Доходы месяца уже {amount} — на {change} больше, чем за весь прошлый месяц ({previous})."},
	}
	for _, c := range cases {
		if _, err := ValidateOutput(c.text, phrases[c.phrase]); err == nil {
			t.Errorf("%s: принят перевёрнутый смысл %q", c.phrase, c.text)
		}
	}
}

func TestExpensesParaphrasesAreAccepted(t *testing.T) {
	phrases := expensesPhrases()
	cases := []struct{ phrase, text string }{
		{"up", "Расходы за месяц увеличились на {change}: {amount} против {previous} месяцем ранее."},
		{"up", "Расходы за месяц подросли на {change}: сейчас {amount}, месяцем ранее было {previous}."},
		{"down", "Расходы за месяц сократились на {change}: {amount} против {previous} месяцем ранее."},
		{"down", "Расходы за месяц уменьшились на {change}: сейчас {amount}, месяцем ранее было {previous}."},
		{"flat", "Расходы за месяц практически не изменились: {amount} против {previous} месяцем ранее."},
		{"flat", "Расходы за месяц существенно не изменились: сейчас {amount}, месяцем ранее было {previous}."},
		{"partial_up", "Расходы месяца уже {amount}, это на {change} больше, чем за весь прошлый месяц ({previous})."},
		{"partial_up", "Расходы месяца уже достигли {amount} — на {change} больше, чем за полный прошлый месяц ({previous})."},
	}
	for _, c := range cases {
		if _, err := ValidateOutput(c.text, phrases[c.phrase]); err != nil {
			t.Errorf("%s: пересказ %q отклонён: %v", c.phrase, c.text, err)
		}
	}
}

// Каждая группа якорей обязательна.
func TestExpensesAnchorGroupsAreRequired(t *testing.T) {
	phrases := expensesPhrases()
	cases := []struct{ phrase, text, missing string }{
		{"up", "Платежи за месяц выросли на {change}: {amount} против {previous} месяцем ранее.", "расход"},
		{"up", "Расходы за месяц изменились на {change}: {amount} против {previous} месяцем ранее.", "рост"},
		{"down", "Платежи за месяц снизились на {change}: {amount} против {previous} месяцем ранее.", "расход"},
		{"down", "Расходы за месяц изменились на {change}: {amount} против {previous} месяцем ранее.", "снижение"},
		{"flat", "Расходы за месяц на том же уровне: {amount} против {previous} месяцем ранее.", "не изменил"},
		{"flat", "Платежи за месяц не изменились: {amount} против {previous} месяцем ранее.", "расход"},
		{"partial_up", "Расходы месяца уже {amount} — на {change} больше, чем за прошлый месяц ({previous}).", "весь"},
		{"partial_up", "Расходы месяца уже {amount} — на {change}, чем за весь прошлый месяц ({previous}).", "больше"},
		{"partial_up", "Платежи месяца уже {amount} — на {change} больше, чем за весь прошлый месяц ({previous}).", "расход"},
	}
	for _, c := range cases {
		if _, err := ValidateOutput(c.text, phrases[c.phrase]); err != RejectMissingAnchor && err != RejectDirection {
			t.Errorf("%s без «%s»: %q: причина %v, ожидалась missing_anchor", c.phrase, c.missing, c.text, err)
		}
	}
}

func TestExpensesFixedPhrasesAreTemplateOnlyAndExact(t *testing.T) {
	cases := []struct {
		p    Phrase
		want string
		kind FindingKind
	}{
		{expensesNonePhrase(false), "В данных за этот период расходов нет.", FindingExpensesNone},
		{expensesNonePhrase(true), "В данных за этот месяц расходов пока нет.", FindingExpensesNone},
		{expensesNoneWithBasePhrase(rub(1_000_000)), "За период расходов в данных нет, а в прошлом периоде было " + rs(rub(1_000_000)) + ".", FindingExpensesNoneBase},
		{expensesNoBasePhrase(), "Сравнить не с чем: расходов за прошлый период в данных нет.", FindingExpensesNoBase},
		{expensesOtherSharePhrase("Прочее", "23%"), "На статью «Прочее» приходится 23% расходов периода.", FindingExpensesOtherShare},
		{expensesStablePhrase(), "Месяц ещё не закончен: расходы пока не превышают прошлый месяц более чем на 15% — ни в целом, ни по статьям. О снижении по неполному месяцу судить рано.", FindingExpensesStable},
		// Сравнение, которого не было, и несравнимые итоги: только шаблон, без замера (решение по замыслу).
		{expensesNotComparablePhrase(), "Сравнить расходы с прошлым периодом нельзя: итог периода или прошлого периода не положителен.", FindingExpensesNotComparable},
		{expensesCategoriesUnassessedPhrase(), "По статьям расходов сравнение не проводилось.", FindingExpensesCategoriesUnassessed},
		// Фразы о первом дне данных (data_from): замера нет, по замыслу только шаблон.
		{expensesDataUnknownPhrase(), "Неизвестно, с какого дня есть данные, поэтому оценить расходы за период нельзя.", FindingKind(kindDataUnknown)},
		{expensesNoDataYetPhrase(dfDate(2026, time.September, 10)), withNbsp("Данных за этот период ещё не было: они начинаются с 10~сентября~2026~года."), FindingKind(kindNoDataYet)},
		{expensesDataFromPhrase(dfDate(2026, time.September, 10)), withNbsp("Данные начинаются с 10~сентября~2026~года, поэтому расходы за этот период неполные, а сравнить их с прошлым периодом нельзя."), FindingKind(kindDataFrom)},
		{expensesBaseIncompletePhrase(dfDate(2026, time.July, 2)), withNbsp("Сравнить нельзя: данные за прошлый период начинаются с 2~июля~2026~года."), FindingKind(kindBaseIncomplete)},
		{expensesBaseBeforeDataPhrase(dfDate(2026, time.August, 1)), withNbsp("Сравнить не с чем: данных за прошлый период ещё не было, они начинаются с 1~августа~2026~года."), FindingKind(kindBaseBefore)},
	}
	for _, c := range cases {
		// Строки с датой сравниваются как есть (с неразрывными пробелами), остальные после askNorm, как раньше.
		got := c.p.Text()
		if !strings.Contains(c.want, "\u00a0") {
			got = askNorm(got)
		}
		if got != c.want {
			t.Errorf("%s: %q, ожидалось %q", c.kind, got, c.want)
		}
		if !c.p.TemplateOnly || c.p.Meaning.Finding != c.kind {
			t.Errorf("%s: TemplateOnly=%v, вид %s", c.kind, c.p.TemplateOnly, c.p.Meaning.Finding)
		}
	}
}

// Пороги расходов — те же константы, что в правиле category_change.
func TestExpensesThresholdsAreTheSharedConstants(t *testing.T) {
	if askNoChangeBps != categoryChangeBps || categoryChangeBps != 1500 {
		t.Errorf("порог изменения: ask=%d, правило=%d", askNoChangeBps, categoryChangeBps)
	}
	if expensesOtherShareBps != 2000 {
		t.Errorf("порог «Прочего» = %d б.п., ожидалось 2000 (20%%)", expensesOtherShareBps)
	}
	// Итог и единственная статья дают один и тот же вердикт на границах порога.
	for _, cur := range []int64{115_000_000, 115_000_001, 84_999_999, 85_000_000, 200_000_000, 199_999_999} {
		total, _ := expensesTotalFinding(cur, exBase, false)
		_, flagged := classify(cur, exBase)
		totalFired := total.phrase.Meaning.Direction != ""
		if totalFired != flagged {
			t.Errorf("итог %d к базе %d: вердикт итога (%v) и статьи (%v) расходятся", cur, exBase, totalFired, flagged)
		}
	}
}

// «Расходы не изменились» формулируются шаблоном при любых суммах, а не только на примерах.
func TestExpensesFlatIsTemplateOnlyForAnyInput(t *testing.T) {
	for _, total := range []int64{0, 1, 99_999, 100_000_000, 115_000_000, 9_000_000_000_000} {
		for _, base := range []int64{1, 100_000_000, 85_000_000, 9_000_000_000_000} {
			if !expensesFlatPhrase(total, base).TemplateOnly {
				t.Errorf("итог %d, база %d: TemplateOnly = false", total, base)
			}
		}
	}
}

func goneFlag(subject string, previous int64, partial bool) Flag {
	return NewFlag(RuleCategoryChange, TierSpike, subject, previous, CategoryChangeFacts{
		Kind: format.KindRent, PreviousKopecks: previous, Gone: true, Partial: partial,
	})
}

// Исчезнувшая статья только по шаблону (замер 0 из 8, карточка и /ask), при любых названии, сумме и
// месяце: признак стоит в общей categoryPhrase.
func TestAskGoneCategoryIsTemplateOnlyForAnyInput(t *testing.T) {
	for _, subject := range []string{"Аренда", "Прочее", "", strings.Repeat("в", 80), "Налоги и сборы"} {
		for _, previous := range []int64{1, 5_000_000, 9_000_000_000_000} {
			for _, partial := range []bool{false, true} {
				f := goneFlag(subject, previous, partial)
				if p, _ := askCategoryPhrase(f); !p.TemplateOnly {
					t.Errorf("/ask %q, %d, partial=%v: TemplateOnly = false", subject, previous, partial)
				}
				if !PhraseFor(f).TemplateOnly {
					t.Errorf("«Обзор» %q, %d, partial=%v: TemplateOnly = false, фраза общая с /ask", subject, previous, partial)
				}
			}
		}
	}
	// Остальные категорийные фразы /ask через модель идут.
	for name, f := range map[string]Flag{
		"рост":   NewFlag(RuleCategoryChange, TierChange, "Аренда", 1, CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 13_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(3000)}),
		"спад":   NewFlag(RuleCategoryChange, TierChange, "Аренда", 1, CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 7_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(-3000)}),
		"скачок": NewFlag(RuleCategoryChange, TierSpike, "Аренда", 1, CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 25_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(15000)}),
		"новая":  NewFlag(RuleCategoryChange, TierSpike, "Аренда", 1, CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 5_000_000, New: true}),
	} {
		if p, _ := askCategoryPhrase(f); p.TemplateOnly {
			t.Errorf("%s: TemplateOnly = true, фраза идёт через модель", name)
		}
	}
}

// Модель для расходов «не изменились» и «исчезла статья» не вызывается ни разу.
func TestExpensesTemplateOnlyFindingsNeverCallTheModel(t *testing.T) {
	cases := map[string]*exFake{
		"не изменились":                       exComplete(cat("Аренда", exBase, exBase)),
		"статья исчезла (итог без изменений)": exComplete(cat("Аренда", 0, 30_000_000), cat("Налоги", 130_000_000, 100_000_000)),
	}
	for name, f := range cases {
		model := &txFormulator{out: "ответ"}
		a := exAsk(t, f, "last_month", model)
		if model.calls() != 0 || a.Source != SourceTemplate {
			t.Errorf("%s: вызовов модели %d, источник %s", name, model.calls(), a.Source)
		}
	}
	// Исчезнувшая статья всё-таки попала в ответ.
	a := exAsk(t, exComplete(cat("Аренда", 0, 30_000_000), cat("Налоги", 130_000_000, 100_000_000)), "last_month", nil)
	if got := strings.Join(exTexts(a), " "); !strings.Contains(got, "«Аренда» прекратились") {
		t.Errorf("исчезнувшая статья: %q", exTexts(a))
	}
}

// Рост статьи в неполном месяце: «весь» или «полн» обязательны; в целом месяце и у остальных фраз нет.
func TestAskPartialCategoryGrowthRequiresWholePreviousMonth(t *testing.T) {
	partial := NewFlag(RuleCategoryChange, TierChange, "Аренда", 1, CategoryChangeFacts{
		Kind: format.KindRent, CurrentKopecks: 13_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(3000), Partial: true,
	})
	whole := partial
	whole.Facts = CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 13_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(3000)}
	pp, _ := askCategoryPhrase(partial)
	wp, _ := askCategoryPhrase(whole)

	const without = "Расходы по статье {category} достигли {amount}, что на {change} превышает показатель за прошлый месяц ({previous})."
	if _, err := ValidateOutput(without, pp); err != RejectMissingAnchor {
		t.Errorf("неполный месяц без «весь»/«полн»: причина %v", err)
	}
	for _, text := range []string{
		"Расходы по статье {category} достигли {amount}, что на {change} превышает показатель за весь прошлый месяц ({previous}).",
		"Расходы по статье {category} достигли {amount}, что на {change} превышает показатель за полный прошлый месяц ({previous}).",
	} {
		if _, err := ValidateOutput(text, pp); err != nil {
			t.Errorf("%q: %v", text, err)
		}
	}
	if _, err := ValidateOutput(without, wp); err != nil {
		t.Errorf("целый месяц не должен требовать «весь»: %v", err)
	}
	// Скачок в неполном месяце по-прежнему требует «полн» (из categoryPhrase), без дубля.
	spike := NewFlag(RuleCategoryChange, TierSpike, "Аренда", 1, CategoryChangeFacts{
		Kind: format.KindRent, CurrentKopecks: 25_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(15000), Partial: true,
	})
	sp, _ := askCategoryPhrase(spike)
	if n := len(sp.Anchors); n != 2 {
		t.Errorf("якорей у скачка в неполном месяце %d, ожидалось 2 (полн, статья): %v", n, sp.Anchors)
	}
}
