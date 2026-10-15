package insights

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// Неполный месяц: итог упал на 20–40% от базы (весь прошлый месяц, exBase) — находки «рост» нет,
// вердикта о снижении тоже. Цифра 90 млн в сравнении прошлого месяца с позапрошлым к базе не относится.
func TestExpensesPartialMonthDeclineGivesNoGrowthFinding(t *testing.T) {
	august := []reports.ExpenseCategory{cat("Аренда", exBase, 90_000_000)}
	for _, drop := range []int64{20, 30, 40} {
		cur := exBase * (100 - drop) / 100
		a := exAsk(t, exPartial([]reports.ExpenseCategory{cat("Аренда", cur, 0)}, august), "this_month", nil)
		wantList(t, "виды", exKinds(a), "expenses_stable")
		for _, text := range exTexts(a) {
			if strings.Contains(text, "выросли") || strings.Contains(text, "уже") || strings.Contains(text, "снизились") {
				t.Errorf("падение на %d%% (итог %d): %q", drop, cur, text)
			}
		}
	}
}

// Неполный месяц без итога: из трёх выросших статей в ответе две, а при одной stable не добавляется.
func TestExpensesPartialMonthCategoriesWithoutTotal(t *testing.T) {
	august := []reports.ExpenseCategory{
		cat("Аренда", exBase, 0), cat("Налоги", exBase, 0), cat("Связь", exBase, 0), cat("Склад", 1_000_000_000, 0),
	}
	cur := []reports.ExpenseCategory{
		cat("Аренда", 130_000_000, 0), cat("Налоги", 130_000_000, 0), cat("Связь", 130_000_000, 0), cat("Склад", 0, 0),
	}
	a := exAsk(t, exPartial(cur, august), "this_month", nil)
	wantList(t, "три выросшие статьи", exKinds(a), "category_change", "category_change")
	if !strings.Contains(a.Findings[0].Text, "«Аренда»") || !strings.Contains(a.Findings[1].Text, "«Налоги»") {
		t.Errorf("порядок статей: %q", exTexts(a))
	}

	one := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 0), cat("Склад", 0, 0)}
	augustOne := []reports.ExpenseCategory{cat("Аренда", exBase, 0), cat("Склад", 1_000_000_000, 0)}
	a = exAsk(t, exPartial(one, augustOne), "this_month", nil)
	wantList(t, "одна выросшая статья, итога нет", exKinds(a), "category_change")
}

// У любого сочетания итога, базы и признака неполноты в ответе от одной до трёх находок; без модели
// источник всегда шаблон.
func TestExpensesAlwaysHasBetweenOneAndThreeFindings(t *testing.T) {
	for _, partial := range []bool{false, true} {
		for _, cur := range []int64{0, 1, 50_000_000, 100_000_000, 115_000_000, 115_000_001, 300_000_000} {
			for _, base := range []int64{0, 1, 100_000_000, 400_000_000} {
				var f *exFake
				per := "last_month"
				if partial {
					per = "this_month"
					f = exPartial([]reports.ExpenseCategory{cat("Аренда", cur, 0), cat("Прочее", cur/3, 0)},
						[]reports.ExpenseCategory{cat("Аренда", base, 0), cat("Прочее", base/3, 0)})
				} else {
					f = exComplete(cat("Аренда", cur, base), cat("Прочее", cur/3, base/3))
				}
				a := exAsk(t, f, per, nil)
				if n := len(a.Findings); n < 1 || n > maxFindings {
					t.Errorf("partial=%v, итог %d, база %d: находок %d", partial, cur, base, n)
				}
				if a.Source != SourceTemplate {
					t.Errorf("partial=%v, итог %d, база %d: источник %s, ожидался template (модели нет)", partial, cur, base, a.Source)
				}
			}
		}
	}
}

// Сбой отчёта возвращается как есть, а не подменяется другой ошибкой.
func TestExpensesReportErrorsAreReturnedAsIs(t *testing.T) {
	sentinel := errors.New("db down")
	n := NewNarrator(nil)
	txCaptureLog(t)

	f := &exFake{errs: map[string]error{"last_month": sentinel}}
	if _, err := n.Ask(context.Background(), f, uuid.New(), ReportExpenses, "last_month", time.Second); !errors.Is(err, sentinel) {
		t.Errorf("сбой отчёта за период: %v", err)
	}
	p := exPartial([]reports.ExpenseCategory{cat("Аренда", exBase, 0)}, nil)
	p.errs = map[string]error{"2026-08": sentinel}
	if _, err := n.Ask(context.Background(), p, uuid.New(), ReportExpenses, "this_month", time.Second); !errors.Is(err, sentinel) || errors.Is(err, errExpensesOutOfSync) {
		t.Errorf("сбой отчёта за прошлый месяц: %v", err)
	}
}

// Отчёт с as_of, но без периода, сравнения или итога — ошибка, а не паника и не ответ.
func TestExpensesIncompleteReportIsAnError(t *testing.T) {
	n := NewNarrator(nil)
	txCaptureLog(t)
	for name, breakReport := range map[string]func(*reports.ExpensesReport){
		"без периода":   func(r *reports.ExpensesReport) { r.Period = nil },
		"без сравнения": func(r *reports.ExpensesReport) { r.Comparison = nil },
		"без итога":     func(r *reports.ExpensesReport) { r.TotalKopecks = nil },
	} {
		r := exReport(2026, time.August, 31, false, cat("Аренда", exBase, exBase))
		breakReport(&r)
		f := &exFake{byPeriod: map[string]reports.ExpensesReport{"last_month": r}}
		a, err := n.Ask(context.Background(), f, uuid.New(), ReportExpenses, "last_month", time.Second)
		if err == nil {
			t.Errorf("%s: ответ %+v вместо ошибки", name, a)
		}
	}
}

// «Прочее» с лишними пробелами, неразрывным пробелом и переводом строки показывается очищенным.
func TestExpensesOtherShareNameIsCleaned(t *testing.T) {
	for raw, want := range map[string]string{
		"  Прочее  ":                  "Прочее",
		"Прочие\u00a0\u00a0расходы\n": "Прочие расходы",
		"\tРАЗНОЕ\u00a0":              "РАЗНОЕ",
		"Прочие \u2003  расходы":      "Прочие расходы",
	} {
		a := exAsk(t, exComplete(cat(raw, 3_000_000, 3_000_000), cat("Аренда", 7_000_000, 7_000_000)), "last_month", nil)
		got := ""
		for _, f := range a.Findings {
			if f.Kind == FindingExpensesOtherShare {
				got = f.Text
			}
		}
		if got != "На статью «"+want+"» приходится 30% расходов периода." {
			t.Errorf("%q: %q", raw, got)
		}
	}
}

// Название, прошедшее проверку на «прочее», состоит из букв этих названий и пробелов, поэтому после
// очистки не бывает длиннее предела: усечение «Прочего» невозможно, и его оговорка не нужна.
func TestExpensesOtherShareNeverTruncates(t *testing.T) {
	for _, raw := range []string{
		"Прочее" + strings.Repeat(" ", 200), strings.Repeat("\u00a0", 100) + "Прочие расходы",
		"ПРОЧИЕ" + strings.Repeat("\n", 80) + "РАСХОДЫ", "Разное", "прочее\t\t\t" + strings.Repeat(" ", 70),
		"Прочие" + strings.Repeat("\u2003\u00a0\u3000\u2028", 60) + "расходы", "РАЗНОЕ" + strings.Repeat("\u0085", 90),
	} {
		cur := reports.ExpensesReport{Categories: []reports.ExpenseCategory{cat(raw, 5_000_000, 0), cat("Аренда", 5_000_000, 0)}}
		got := otherShareFinding(cur, 10_000_000)
		if len(got) != 1 || got[0].trunc {
			t.Errorf("%q: %+v", raw, got)
		}
	}
	// Невидимые символы (категория Cf: U+200B, U+00AD, U+FEFF, U+200D, U+2060) normalizeForAnchors
	// не убирает, поэтому такое название «прочим» не признаётся вовсе и до оговорки об усечении не доходит.
	for _, invisible := range []string{"\u200b", "\u00ad", "\ufeff", "\u200d", "\u2060"} {
		for _, raw := range []string{"Про" + invisible + "чее", invisible + "Прочее", "Прочее" + invisible, "Прочие " + invisible + " расходы"} {
			cur := reports.ExpensesReport{Categories: []reports.ExpenseCategory{cat(raw, 5_000_000, 0), cat("Аренда", 5_000_000, 0)}}
			if got := otherShareFinding(cur, 10_000_000); len(got) != 0 {
				t.Errorf("%q признано «прочим»: %+v", raw, got)
			}
		}
	}
}

// Нулевая «Прочее» не мешает положительной, в каком бы порядке они ни стояли, а «Прочее» рядом со
// статьёй без расходов не считается одной из многих.
func TestExpensesOtherShareIgnoresZeroAmounts(t *testing.T) {
	want := "На статью «Разное» приходится 30% расходов периода."
	for _, order := range [][]reports.ExpenseCategory{
		{cat("Прочее", 0, 0), cat("Разное", 3_000_000, 3_000_000), cat("Аренда", 7_000_000, 7_000_000)},
		{cat("Разное", 3_000_000, 3_000_000), cat("Прочее", 0, 0), cat("Аренда", 7_000_000, 7_000_000)},
	} {
		a := exAsk(t, exComplete(order...), "last_month", nil)
		if got := exTexts(a); got[len(got)-1] != want {
			t.Errorf("%q", got)
		}
	}
	a := exAsk(t, exComplete(cat("Прочее", 5_000_000, 5_000_000), cat("Аренда", 0, 0)), "last_month", nil)
	for _, k := range exKinds(a) {
		if k == "expenses_other_share" {
			t.Errorf("«Прочее» вместе со статьёй без расходов: %v", exTexts(a))
		}
	}
}

// Свойства, от которых зависят другие места кода: CategoryChange отдаёт статьи по названию (на этом
// держится порядок при равном весе в expensesFindings), а новая и исчезнувшая статьи всегда
// TierSpike (на этом держится условие якоря «весь/полн» в askCategoryPhrase).
func TestCategoryChangeProperties(t *testing.T) {
	cur := exReport(2026, time.August, 31, false,
		cat("Яблоки", 130_000_000, 100_000_000), cat("Бетон", 130_000_000, 100_000_000),
		cat("Вода", 130_000_000, 100_000_000), cat("Аренда", 130_000_000, 100_000_000))
	res := CategoryChange(cur, nil, nil)
	var names []string
	for _, f := range res.Flags {
		names = append(names, f.Subject)
	}
	wantList(t, "порядок статей при равном весе", names, "Аренда", "Бетон", "Вода", "Яблоки")

	for _, base := range []int64{1, 5_000_000, 9_000_000_000_000} {
		if c, ok := classify(base, 0); !ok || !c.new || c.tier != TierSpike {
			t.Errorf("новая статья на %d: %+v", base, c)
		}
		if c, ok := classify(0, base); !ok || !c.gone || c.tier != TierSpike {
			t.Errorf("исчезнувшая статья с базой %d: %+v", base, c)
		}
	}
}

// Новая и исчезнувшая статьи в неполном месяце берут только якоря категорий, без «весь/полн».
func TestAskNewAndGoneCategoriesNeedNoWholeMonthAnchor(t *testing.T) {
	for name, facts := range map[string]CategoryChangeFacts{
		"новая":       {Kind: format.KindRent, CurrentKopecks: 5_000_000, New: true, Partial: true},
		"исчезнувшая": {Kind: format.KindRent, PreviousKopecks: 5_000_000, Gone: true, Partial: true},
	} {
		p, _ := askCategoryPhrase(NewFlag(RuleCategoryChange, TierSpike, "Аренда", 1, facts))
		hasArticle := false
		for _, group := range p.Anchors {
			for _, stem := range group {
				if stem == "весь" || stem == "полн" {
					t.Errorf("%s: в якорях есть %q: %v", name, stem, p.Anchors)
				}
				if stem == "статья" {
					hasArticle = true
				}
			}
		}
		if !hasArticle {
			t.Errorf("%s: нет якоря «статья»: %v", name, p.Anchors)
		}
	}
	p, _ := askCategoryPhrase(NewFlag(RuleCategoryChange, TierSpike, "Аренда", 1, CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 5_000_000, New: true, Partial: true}))
	if _, err := ValidateOutput("Появилась новая статья расходов {category}: {amount}.", p); err != nil {
		t.Errorf("новая статья в неполном месяце без «весь»: %v", err)
	}
}

// Фразы статей /ask не терпят слов доходов: ответ про выручку отклоняется по списку запретов.
func TestAskCategoryPhrasesRejectIncomeWords(t *testing.T) {
	flags := map[string]Flag{
		"рост":   NewFlag(RuleCategoryChange, TierChange, "Аренда", 1, CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 13_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(3000)}),
		"спад":   NewFlag(RuleCategoryChange, TierChange, "Аренда", 1, CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 7_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(-3000)}),
		"скачок": NewFlag(RuleCategoryChange, TierSpike, "Аренда", 1, CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 25_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(15000)}),
		"новая":  NewFlag(RuleCategoryChange, TierSpike, "Аренда", 1, CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 5_000_000, New: true}),
	}
	for name, f := range flags {
		p, _ := askCategoryPhrase(f)
		if _, err := ValidateOutput(p.Template, p); err != nil {
			t.Fatalf("%s: собственный шаблон отклонён: %v", name, err)
		}
		for _, tail := range []string{" Это выручка.", " Это доходы.", " Это прибыль.", " Это поступления."} {
			if _, err := ValidateOutput(p.Template+tail, p); err != RejectForbiddenWord {
				t.Errorf("%s +%q: причина %v, ожидалась forbidden_word", name, tail, err)
			}
		}
	}
}

// Каждая форма слова «статья» держит якорь сама (текст ровно с одной формой), без них ответ отклоняется.
func TestAskCategoryAnchorFormsEachCountAlone(t *testing.T) {
	p, _ := askCategoryPhrase(NewFlag(RuleCategoryChange, TierChange, "Аренда", 1, CategoryChangeFacts{
		Kind: format.KindRent, CurrentKopecks: 13_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(3000),
	}))
	const tail = " {category} выросли на {change}: {amount} против {previous} месяцем ранее."
	for form, text := range map[string]string{
		"статья":  "Расходы, статья" + tail,
		"статье":  "Расходы по статье" + tail,
		"статью":  "Расходы на статью" + tail,
		"статьи":  "Расходы статьи" + tail,
		"категор": "Расходы категории" + tail,
	} {
		if _, err := ValidateOutput(text, p); err != nil {
			t.Errorf("форма «%s»: %q отклонён: %v", form, text, err)
		}
	}
	if _, err := ValidateOutput("Расходы"+tail, p); err != RejectMissingAnchor {
		t.Errorf("без слова «статья»: причина %v", err)
	}
}

// Неполный итог: смысл (направление вверх и признак неполноты) уходит в запрос к модели, а текст с
// противоположным направлением отклоняется именно проверкой направления.
func TestExpensesPartialUpMeaningAndDirection(t *testing.T) {
	p := expensesPartialUpPhrase(rub(1_300_000), rub(1_000_000), "30%")
	if !p.Meaning.Partial || p.Meaning.Direction != DirectionUp {
		t.Errorf("смысл: %+v", p.Meaning)
	}
	req := BuildRequest(p.Meaning, p.Template, p.Anchors)
	if !strings.Contains(req.User, `"partial":true`) || !strings.Contains(req.User, `"direction":"up"`) {
		t.Errorf("запрос не несёт смысл фразы: %s", req.User)
	}
	if up := expensesUpPhrase(rub(1_300_000), rub(1_000_000), "30%"); strings.Contains(BuildRequest(up.Meaning, up.Template, up.Anchors).User, `"partial"`) {
		t.Error("у обычного роста признак неполноты в запросе")
	}
	const flipped = "Расходы месяца уже {amount} \u2014 на {change} больше, чем за весь прошлый месяц ({previous}), хотя расходы снизились."
	if _, err := ValidateOutput(flipped, p); err != RejectDirection {
		t.Errorf("противоположное направление: причина %v, ожидалась direction", err)
	}
}

// «Расходы изменились» без отрицания не подходит фразе «не изменились».
func TestExpensesFlatRejectsChangeWithoutNegation(t *testing.T) {
	p := expensesFlatPhrase(rub(1_050_000), rub(1_000_000))
	if _, err := ValidateOutput("Расходы за месяц изменились: {amount} против {previous} месяцем ранее.", p); err != RejectMissingAnchor {
		t.Errorf("причина %v, ожидалась missing_anchor", err)
	}
	if _, err := ValidateOutput("Расходы за месяц практически не изменились: {amount} против {previous} месяцем ранее.", p); err != nil {
		t.Errorf("«не изменились» отклонено: %v", err)
	}
}
