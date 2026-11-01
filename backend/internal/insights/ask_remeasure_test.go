package insights

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
)

// Общий перемер 2026-10-15: якоря и признаки TemplateOnly фраз статей, запаса хода и кредиторки.

func categoryFlag(tier Tier, facts CategoryChangeFacts) Flag {
	facts.Kind = format.KindRent
	return NewFlag(RuleCategoryChange, tier, "Аренда", 1, facts)
}

func categoryUp(partial bool) Flag {
	return categoryFlag(TierChange, CategoryChangeFacts{CurrentKopecks: 13_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(3000), Partial: partial})
}

func categoryDown() Flag {
	return categoryFlag(TierChange, CategoryChangeFacts{CurrentKopecks: 7_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(-3000)})
}

// Рост и снижение статьи называют базу сравнения: «ранее», «назад», «прошл…» или «предыдущ…»; текст
// «…против 100 тыс. ₽ месяцем.» без неё отклоняется (в замере 2 из 20 ответов были такими).
func TestCategoryUpAndDownNameThePreviousMonth(t *testing.T) {
	askUp, _ := askCategoryPhrase(categoryUp(false))
	askDown, _ := askCategoryPhrase(categoryDown())
	cases := map[string]Phrase{
		"рост, Обзор":     PhraseFor(categoryUp(false)),
		"снижение, Обзор": PhraseFor(categoryDown()),
		"рост, /ask":      askUp,
		"снижение, /ask":  askDown,
	}
	for name, p := range cases {
		verb := "выросли"
		if p.Meaning.Direction == DirectionDown {
			verb = "снизились"
		}
		base := "Расходы по статье {category} " + verb + " на {change}: {amount} против {previous}"
		if _, err := ValidateOutput(base+" месяцем.", p); err != RejectMissingAnchor {
			t.Errorf("%s: без базы сравнения причина %v, ожидалась missing_anchor", name, err)
		}
		// Каждая основа держит якорь сама: в тексте нет остальных трёх.
		for stem, tail := range map[string]string{
			"ранее":    " месяцем ранее.",
			"назад":    " месяц назад.",
			"прошл":    " в прошлом месяце.",
			"предыдущ": " в предыдущем месяце.",
		} {
			if _, err := ValidateOutput(base+tail, p); err != nil {
				t.Errorf("%s, основа %q: %q отклонён: %v", name, stem, base+tail, err)
			}
		}
	}
}

// Этот якорь нужен только росту и снижению без признака неполного месяца; у остальных фраз статей
// его нет, а у неполного роста вместо него «весь/полн».
func TestCategoryAnchorsPerVariant(t *testing.T) {
	prev := []string{"ранее", "назад", "прошл", "предыдущ"}
	whole := []string{"весь", "полн"}
	for name, c := range map[string]struct {
		flag Flag
		want [][]string
	}{
		"рост":              {categoryUp(false), [][]string{prev}},
		"снижение":          {categoryDown(), [][]string{prev}},
		"рост в неполном":   {categoryUp(true), [][]string{whole}},
		"скачок":            {categoryFlag(TierSpike, CategoryChangeFacts{CurrentKopecks: 25_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(15000)}), nil},
		"скачок в неполном": {categoryFlag(TierSpike, CategoryChangeFacts{CurrentKopecks: 25_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(15000), Partial: true}), [][]string{{"полн"}}},
		"новая":             {categoryFlag(TierSpike, CategoryChangeFacts{CurrentKopecks: 5_000_000, New: true}), nil},
		"новая в неполном":  {categoryFlag(TierSpike, CategoryChangeFacts{CurrentKopecks: 5_000_000, New: true, Partial: true}), nil},
		"исчезла":           {categoryFlag(TierSpike, CategoryChangeFacts{PreviousKopecks: 5_000_000, Gone: true}), nil},
	} {
		got := PhraseFor(c.flag).Anchors
		if len(got) != len(c.want) {
			t.Errorf("%s: якоря %v, ожидались %v", name, got, c.want)
			continue
		}
		for i := range got {
			if strings.Join(got[i], "|") != strings.Join(c.want[i], "|") {
				t.Errorf("%s: якоря %v, ожидались %v", name, got, c.want)
			}
		}
	}
}

// Рост в неполном месяце: «весь» или «полн» нужны, по одной основе достаточно; в целом месяце их нет.
func TestCategoryPartialUpNeedsTheWholePreviousMonth(t *testing.T) {
	askPartial, _ := askCategoryPhrase(categoryUp(true))
	for name, p := range map[string]Phrase{"Обзор": PhraseFor(categoryUp(true)), "/ask": askPartial} {
		const without = "Расходы по статье {category} уже {amount} \u2014 на {change} больше, чем за прошлый месяц ({previous})."
		if _, err := ValidateOutput(without, p); err != RejectMissingAnchor {
			t.Errorf("%s: без «весь/полн» причина %v, ожидалась missing_anchor", name, err)
		}
		for stem, text := range map[string]string{
			"весь": "Расходы по статье {category} уже {amount} \u2014 на {change} больше, чем за весь прошлый месяц ({previous}).",
			"полн": "Расходы по статье {category} уже {amount} \u2014 на {change} больше, чем за полный прошлый месяц ({previous}).",
		} {
			if _, err := ValidateOutput(text, p); err != nil {
				t.Errorf("%s, основа %q: %v", name, stem, err)
			}
		}
	}
}

// Исчезнувшая статья и «меньше суток» формулируются шаблоном при любых значениях, а «нулевой остаток»,
// запас с днями и остальные фразы статей (рост и снижение, скачок, новая, в том числе в неполном
// месяце) идут через модель; рост статьи в неполном месяце проверяет тест ниже.
func TestGoneCategoryAndLessThanDayAreTemplateOnlyForAnyInput(t *testing.T) {
	for _, kind := range []format.Kind{format.KindRent, format.KindPayroll, format.KindMaterials, format.KindMarketing, format.KindOther} {
		for _, prev := range []int64{1, 5_000_000, 9_000_000_000_000} {
			for _, partial := range []bool{false, true} {
				f := NewFlag(RuleCategoryChange, TierSpike, "Название", 1, CategoryChangeFacts{Kind: kind, PreviousKopecks: prev, Gone: true, Partial: partial})
				if !PhraseFor(f).TemplateOnly {
					t.Errorf("исчезла, %s, %d, partial=%v: TemplateOnly = false", kind, prev, partial)
				}
			}
		}
	}
	for _, balance := range []int64{1, 900_000, 9_000_000_000_000} {
		f := NewFlag(RuleRunway, TierCritical, "", -1, RunwayFacts{Days: 0, BalanceKopecks: balance, Months: 3})
		if !PhraseFor(f).TemplateOnly {
			t.Errorf("меньше суток, остаток %d: TemplateOnly = false", balance)
		}
	}
	for days := 1; days <= 12; days++ {
		f := NewFlag(RuleRunway, TierCritical, "", -1, RunwayFacts{Days: days, BalanceKopecks: 13_000_000, Months: 3})
		if PhraseFor(f).TemplateOnly {
			t.Errorf("запас %d дней: TemplateOnly = true, фраза идёт через модель", days)
		}
	}
	for _, balance := range []int64{0, -1, -9_000_000} {
		f := NewFlag(RuleRunway, TierCritical, "", -1, RunwayFacts{Days: 0, BalanceKopecks: balance, Months: 3})
		if PhraseFor(f).TemplateOnly {
			t.Errorf("остаток %d: TemplateOnly = true, фраза «нулевой остаток» идёт через модель", balance)
		}
	}
	for name, f := range map[string]Flag{
		"рост":                categoryUp(false),
		"снижение":            categoryDown(),
		"скачок":              categoryFlag(TierSpike, CategoryChangeFacts{CurrentKopecks: 25_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(15000)}),
		"новая":               categoryFlag(TierSpike, CategoryChangeFacts{CurrentKopecks: 5_000_000, New: true}),
		"скачок в неполном":   categoryFlag(TierSpike, CategoryChangeFacts{CurrentKopecks: 25_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(15000), Partial: true}),
		"снижение в неполном": categoryFlag(TierChange, CategoryChangeFacts{CurrentKopecks: 7_000_000, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(-3000), Partial: true}),
		"новая в неполном":    categoryFlag(TierSpike, CategoryChangeFacts{CurrentKopecks: 5_000_000, New: true, Partial: true}),
	} {
		if PhraseFor(f).TemplateOnly {
			t.Errorf("%s: TemplateOnly = true", name)
		}
		if p, _ := askCategoryPhrase(f); p.TemplateOnly {
			t.Errorf("%s, /ask: TemplateOnly = true", name)
		}
	}
}

// Рост статьи в неполном месяце только по шаблону при любых значениях (карточка и /ask): по прочтению
// принятого ответа сквозного прогона 2026-10-31 модель писала «по полной статье», а якорь «полн» такой
// текст пропускает. Рост в целом месяце и остальные фразы статей идут через модель (тест выше).
func TestPartialCategoryGrowthIsTemplateOnlyForAnyInput(t *testing.T) {
	for _, kind := range []format.Kind{format.KindRent, format.KindPayroll, format.KindMaterials, format.KindMarketing, format.KindOther} {
		for _, cur := range []int64{10_000_001, 13_000_000, 9_000_000_000_000} {
			f := NewFlag(RuleCategoryChange, TierChange, "Название", 1,
				CategoryChangeFacts{Kind: kind, CurrentKopecks: cur, PreviousKopecks: 10_000_000, ChangeBps: ptrInt(3000), Partial: true})
			if !PhraseFor(f).TemplateOnly {
				t.Errorf("рост в неполном, %s, %d: карточка, TemplateOnly = false", kind, cur)
			}
			if p, _ := askCategoryPhrase(f); !p.TemplateOnly {
				t.Errorf("рост в неполном, %s, %d: /ask, TemplateOnly = false", kind, cur)
			}
		}
	}
}

// Карточка: для исчезнувшей статьи, роста статьи в неполном месяце и «меньше суток» модель не вызывается ни разу.
func TestCardGoneAndLessThanDayNeverCallTheModel(t *testing.T) {
	for name, flag := range map[string]Flag{
		"исчезла":         NewFlag(RuleCategoryChange, TierSpike, "Аренда", 1, CategoryChangeFacts{Kind: format.KindRent, PreviousKopecks: 5_000_000, Gone: true}),
		"рост в неполном": categoryUp(true),
		"меньше суток":    NewFlag(RuleRunway, TierCritical, "", -1, RunwayFacts{Days: 0, BalanceKopecks: 900_000, Months: 3}),
	} {
		fm := &txFormulator{out: "ответ, который не должен быть использован"}
		fl := flag
		card := NewNarrator(fm).Card(context.Background(), txEvalWith(&fl))
		if fm.calls() != 0 || card.Source != SourceTemplate || card.Main != PhraseFor(flag).Text() {
			t.Errorf("%s: вызовов %d, источник %s, текст %q", name, fm.calls(), card.Source, card.Main)
		}
	}
}

// Кредиторка: просрочка при любой сумме только по шаблону, «срок в ближайшую неделю» через модель;
// ответ с советом не нужен, потому что модель не вызывается.
func TestPayablesOverdueIsTemplateOnlyForAnyAmount(t *testing.T) {
	for _, amount := range []int64{1, 100, rub(5_000), rub(450_000), 9_000_000_000_000} {
		if !payablesOverduePhrase(amount).TemplateOnly {
			t.Errorf("просрочено %d: TemplateOnly = false", amount)
		}
		if payablesDueSoonPhrase(amount).TemplateOnly {
			t.Errorf("срок в неделю %d: TemplateOnly = true", amount)
		}
	}
	// Перевёрнутый ответ про срок в неделю по-прежнему отклоняется по запрету «вам долж» (а не по якорю).
	if _, err := ValidateOutput("Вам должны {amount}, контрагентам платежи на неделю.", payablesDueSoonPhrase(rub(5_000))); err != RejectForbiddenWord {
		t.Errorf("перевёрнутый ответ: причина %v, ожидалась forbidden_word", err)
	}
	// Совет «Требуется срочное урегулирование» в шаблон не попадает: просрочка идёт текстом шаблона.
	f := evHealthy(evD29)
	it := cgPayable(rub(5_640), -62)
	f.payables = plReport(it)
	model := &txFormulator{out: "Компания просрочила платежи контрагентам: {amount}. Требуется срочное урегулирование задолженности."}
	n := NewNarrator(model)
	txCaptureLog(t)
	a, err := n.Ask(context.Background(), f, uuid.New(), ReportPayables, "", time.Second)
	if err != nil {
		t.Fatal(err)
	}
	if model.calls() != 0 || a.Source != SourceTemplate || strings.Contains(a.Findings[0].Text, "Требуется") {
		t.Errorf("вызовов модели %d, источник %s, текст %q", model.calls(), a.Source, a.Findings[0].Text)
	}
}
