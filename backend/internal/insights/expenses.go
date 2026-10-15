package insights

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// expensesOtherShareBps — доля «Прочего» в расходах периода, с которой о ней говорим (20%,
// включительно): много расходов без статьи — повод разнести их по статьям.
const expensesOtherShareBps = 2000

// expensesNoData — как StatusText для ответа без данных (тест следит, чтобы тексты совпадали).
const expensesNoData = "Данных пока нет: синхронизация ещё не прошла."

// expensesSeasonNote — постоянная оговорка: в отличие от карточки «Обзора», сезонное подавление
// изменений по статьям здесь не применяется.
const expensesSeasonNote = "Сезонные колебания не учитываются."

// otherCategoryNames — названия статьи «прочее» (нормализованные: строчные, «е» вместо «ё»,
// пробелы сведены в один).
var otherCategoryNames = map[string]bool{"прочее": true, "прочие расходы": true, "разное": true}

// errExpensesOutOfSync — as_of отчётов разошёлся и после повтора.
var errExpensesOutOfSync = errors.New("insights: отчёты о расходах считались на разные даты as_of")

// fetchExpenses берёт отчёт за период и, для неполного месяца, полный предыдущий месяц (с ним
// сравнивается неполный). Если as_of разошёлся (синхронизация записала новый день посередине),
// сбор повторяется один раз.
func fetchExpenses(ctx context.Context, src Reports, clientID uuid.UUID, period string) (cur reports.ExpensesReport, prev *reports.ExpensesReport, err error) {
	for attempt := 0; attempt < 2; attempt++ {
		if cur, err = src.Expenses(ctx, clientID, period); err != nil {
			return cur, nil, err
		}
		if cur.AsOf == nil || cur.Period == nil || cur.Comparison == nil || !cur.Period.Partial {
			return cur, nil, nil
		}
		p, err := src.Expenses(ctx, clientID, cur.Comparison.Period.Key)
		if err != nil {
			return cur, nil, err
		}
		if p.AsOf != nil && cur.AsOf.Time().Equal(p.AsOf.Time()) {
			return cur, &p, nil
		}
	}
	return cur, nil, errExpensesOutOfSync
}

// askExpenses — ответ /ask по расходам за период: итог к прошлому периоду, статьи с изменением
// (правило category_change, без сезонного подавления), доля «Прочего». Другие отчёты не
// запрашиваются.
func (n *Narrator) askExpenses(ctx context.Context, src Reports, clientID uuid.UUID, period string, modelDeadline time.Duration) (Answer, error) {
	cur, prev, err := fetchExpenses(ctx, src, clientID, period)
	if err != nil {
		return Answer{}, err
	}
	answer := Answer{Report: ReportExpenses, Source: SourceTemplate, Notes: []string{}}
	if cur.AsOf == nil {
		answer.Status = AnswerNoData
		answer.Findings = []AnswerFinding{{Kind: FindingNoData, Text: expensesNoData}}
		return answer, nil
	}
	if cur.Period == nil || cur.Comparison == nil || cur.TotalKopecks == nil {
		return Answer{}, errors.New("insights: отчёт о расходах без периода, итога или сравнения при известном as_of")
	}
	answer.Status, answer.AsOf = AnswerOK, cur.AsOf

	findings := expensesFindings(cur, prev)
	if len(findings) == 0 {
		return Answer{}, errors.New("insights: расходы без единой находки (недостижимо: вердикт или stable всегда есть)")
	}
	if len(findings) > maxFindings {
		findings = findings[:maxFindings]
	}

	answer.Notes = append(answer.Notes, periodNote(*cur.Period, cur.Comparison.Period), expensesSeasonNote)
	for _, f := range findings {
		if f.trunc {
			answer.Notes = append(answer.Notes, fmt.Sprintf("Название статьи сокращено до %d знаков.", categoryNameRunes))
			break
		}
	}
	n.fillFindings(ctx, &answer, findings, modelDeadline)
	return answer, nil
}

// expensesFindings: приоритет none / no_base / итог, затем статьи (до двух по весу), затем
// «Прочее». Порядок: итог, статьи, «Прочее»; пустой итог и отсутствие базы идут первыми.
func expensesFindings(cur reports.ExpensesReport, prev *reports.ExpensesReport) []finding {
	total := *cur.TotalKopecks
	partial := cur.Period.Partial

	var base int64
	switch {
	case partial && prev != nil && prev.TotalKopecks != nil:
		base = *prev.TotalKopecks
	case !partial:
		base = cur.Comparison.TotalKopecks
	}

	switch {
	case total == 0 && partial:
		return []finding{{kind: FindingExpensesNone, phrase: expensesNonePhrase(true)}}
	case total == 0 && base == 0:
		return []finding{{kind: FindingExpensesNone, phrase: expensesNonePhrase(false)}}
	case total == 0:
		return []finding{{kind: FindingExpensesNoneBase, phrase: expensesNoneWithBasePhrase(base)}}
	case base == 0:
		out := []finding{{kind: FindingExpensesNoBase, phrase: expensesNoBasePhrase()}}
		return append(out, otherShareFinding(cur, total)...)
	}

	var out []finding
	if f, ok := expensesTotalFinding(total, base, partial); ok {
		out = append(out, f)
	}

	res := runRule(RuleCategoryChange, func() Result { return CategoryChange(cur, prev, nil) })
	flags := append([]Flag(nil), res.Flags...)
	sort.SliceStable(flags, func(i, j int) bool {
		if flags[i].Weight != flags[j].Weight {
			return flags[i].Weight > flags[j].Weight
		}
		return flags[i].Subject < flags[j].Subject
	})
	if len(flags) > 2 {
		flags = flags[:2]
	}
	for _, fl := range flags {
		phrase, trunc := askCategoryPhrase(fl)
		out = append(out, finding{kind: FindingKind(fl.Rule), phrase: phrase, trunc: trunc})
	}
	out = append(out, otherShareFinding(cur, total)...)

	if len(out) == 0 { // неполный месяц, рост не превысил порог
		out = append(out, finding{kind: FindingExpensesStable, phrase: expensesStablePhrase()})
	}
	return out
}

// expensesTotalFinding — итог периода к базе. Целый месяц: рост, снижение или «существенно не
// изменились» (строго больше 15% по точным копейкам). Неполный: только рост к полному прошлому
// месяцу, у остального вердикта нет (недобор ничего не доказывает).
func expensesTotalFinding(total, base int64, partial bool) (finding, bool) {
	delta := total - base
	fired := abs64(delta)*10_000 > askNoChangeBps*base
	change := func() string { return format.PercentExact(ratioBps(delta, base), askNoChangeBps, true) }

	if partial {
		if delta <= 0 || !fired {
			return finding{}, false
		}
		return finding{kind: FindingExpensesChange, phrase: expensesPartialUpPhrase(total, base, change())}, true
	}
	switch {
	case !fired:
		return finding{kind: FindingExpensesChange, phrase: expensesFlatPhrase(total, base)}, true
	case delta > 0:
		return finding{kind: FindingExpensesChange, phrase: expensesUpPhrase(total, base, change())}, true
	}
	return finding{kind: FindingExpensesChange, phrase: expensesDownPhrase(total, base, format.PercentExact(abs(ratioBps(delta, base)), askNoChangeBps, true))}, true
}

func abs(v int) int {
	if v < 0 {
		return -v
	}
	return v
}

// otherShareFinding — «Прочее» занимает не меньше expensesOtherShareBps расходов периода, и это
// не единственная статья с расходами. Берётся самая крупная из статей с таким названием.
func otherShareFinding(cur reports.ExpensesReport, total int64) []finding {
	positive := 0
	var other *reports.ExpenseCategory
	for i := range cur.Categories {
		c := &cur.Categories[i]
		if c.AmountKopecks > 0 {
			positive++
		}
		if c.AmountKopecks > 0 && otherCategoryNames[normalizeForAnchors(c.Category)] &&
			(other == nil || c.AmountKopecks > other.AmountKopecks) {
			other = c
		}
	}
	if other == nil || positive < 2 || other.AmountKopecks*10_000 < expensesOtherShareBps*total {
		return nil
	}
	name, trunc := cleanCategoryName(other.Category)
	return []finding{{
		kind:   FindingExpensesOtherShare,
		phrase: expensesOtherSharePhrase(name, format.Percent(ratioBps(other.AmountKopecks, total))),
		trunc:  trunc,
	}}
}

// --- фразы ---

var (
	// Слова доходов: ответ про расходы не должен превращаться в рассказ про выручку.
	incomeWords = []string{"доход", "выручк", "прибыл", "поступ"}
	// Основы категорийных фраз /ask: название статьи не должно повисать без слова «статья».
	categoryAnchors = []string{"статья", "статье", "статью", "статьи", "категор"}
	upWords         = []string{"вырос", "выраст", "увелич", "подрос"}
	downWords       = []string{"снизил", "сниз", "упал", "уменьш", "сократ"}
)

func concat(lists ...[]string) []string {
	var out []string
	for _, l := range lists {
		out = append(out, l...)
	}
	return out
}

func expensesValues(total, base int64, change string) map[string]string {
	v := map[string]string{"{amount}": format.RublesShort(total), "{previous}": format.RublesShort(base)}
	if change != "" {
		v["{change}"] = change
	}
	return v
}

func expensesUpPhrase(total, base int64, change string) Phrase {
	return Phrase{
		Template: "Расходы за месяц выросли на {change}: {amount} против {previous} месяцем ранее.",
		Values:   expensesValues(total, base, change),
		Meaning:  Meaning{Finding: FindingExpensesChange, Tone: ToneNotice, Direction: DirectionUp},
		Anchors:  [][]string{upWords, {"расход"}},
		// Слова снижения ловит проверка направления (Meaning.Direction); отрицания роста
		// («не выросли») она не видит, доходные слова меняют предмет.
		Forbidden: concat([]string{"не вырос", "не увелич", "не подрос"}, incomeWords),
	}
}

func expensesDownPhrase(total, base int64, change string) Phrase {
	return Phrase{
		Template:  "Расходы за месяц снизились на {change}: {amount} против {previous} месяцем ранее.",
		Values:    expensesValues(total, base, change),
		Meaning:   Meaning{Finding: FindingExpensesChange, Tone: ToneNotice, Direction: DirectionDown},
		Anchors:   [][]string{downWords, {"расход"}},
		Forbidden: concat([]string{"не снизил", "не сократ", "не уменьш"}, incomeWords),
	}
}

func expensesFlatPhrase(total, base int64) Phrase {
	return Phrase{
		Template: "Расходы за месяц существенно не изменились: {amount} против {previous} месяцем ранее.",
		Values:   expensesValues(total, base, ""),
		Meaning:  Meaning{Finding: FindingExpensesChange, Tone: ToneNotice},
		// Только шаблон по замеру: 0 из 20 принято (missing_anchor), модель не удерживает «не изменились»
		// (живой API, 2026-10-15). После смены модели или инструкции замер повторить.
		TemplateOnly: true,
		// Отрицание вместе с глаголом: «без изменений» без глагола не подходит.
		Anchors: [][]string{{"не изменил"}, {"расход"}},
		// У «не изменились» направления в смысле нет, поэтому слова направления запрещены здесь.
		Forbidden: concat([]string{"больше", "меньше"}, upWords, downWords, incomeWords),
	}
}

func expensesPartialUpPhrase(total, base int64, change string) Phrase {
	return Phrase{
		Template: "Расходы месяца уже {amount} — на {change} больше, чем за весь прошлый месяц ({previous}).",
		Values:   expensesValues(total, base, change),
		Meaning:  Meaning{Finding: FindingExpensesChange, Tone: ToneNotice, Direction: DirectionUp, Partial: true},
		// «Весь» (полный) месяц: без него сравнение читается как срез к срезу.
		Anchors:   [][]string{{"весь", "полн"}, {"больше"}, {"расход"}},
		Forbidden: concat([]string{"не вырос", "не увелич", "не подрос"}, incomeWords),
	}
}

func fixedExpensesPhrase(kind FindingKind, template string, values map[string]string) Phrase {
	return Phrase{
		Template: template, Values: values,
		Meaning:      Meaning{Finding: kind, Tone: ToneNotice},
		TemplateOnly: true,
	}
}

func expensesNonePhrase(partial bool) Phrase {
	if partial {
		return fixedExpensesPhrase(FindingExpensesNone, "В данных за этот месяц расходов пока нет.", map[string]string{})
	}
	return fixedExpensesPhrase(FindingExpensesNone, "В данных за этот период расходов нет.", map[string]string{})
}

func expensesNoneWithBasePhrase(base int64) Phrase {
	return fixedExpensesPhrase(FindingExpensesNoneBase, "За период расходов в данных нет, а в прошлом периоде было {previous}.",
		map[string]string{"{previous}": format.RublesShort(base)})
}

func expensesNoBasePhrase() Phrase {
	return fixedExpensesPhrase(FindingExpensesNoBase, "Сравнить не с чем: расходов за прошлый период в данных нет.", map[string]string{})
}

func expensesOtherSharePhrase(name, share string) Phrase {
	return fixedExpensesPhrase(FindingExpensesOtherShare, "На статью {category} приходится {share} расходов периода.",
		map[string]string{"{category}": "«" + name + "»", "{share}": share})
}

func expensesStablePhrase() Phrase {
	return fixedExpensesPhrase(FindingExpensesStable,
		"Месяц ещё не закончен: расходы пока не превышают прошлый месяц более чем на "+format.Percent(askNoChangeBps)+
			" — ни в целом, ни по статьям. О снижении по неполному месяцу судить рано.", map[string]string{})
}

// askCategoryPhrase — фраза категории для /ask: та же, что в «Обзоре», но название очищено
// (одна строка, без невидимых символов, до 60 знаков), вид статьи для модели всегда other,
// процент не равен порогу (PercentExact), а фраза требует слова «статья» и не терпит слов
// доходов. «Обзор» остаётся на прежней фразе.
func askCategoryPhrase(f Flag) (Phrase, bool) {
	name, truncated := cleanCategoryName(f.Subject)
	cleaned := f
	cleaned.Subject = name
	p := PhraseFor(cleaned)

	facts := factsAs[CategoryChangeFacts](f)
	p.Meaning.CategoryKind = format.KindOther
	if _, ok := p.Values["{change}"]; ok {
		if facts.ChangeBps != nil {
			p.Values["{change}"] = format.PercentExact(abs(*facts.ChangeBps), askNoChangeBps, true)
		}
	}
	p.Anchors = append(append([][]string(nil), p.Anchors...), categoryAnchors)
	// Рост в неполном месяце сравнивается с ВЕСЬ прошлым месяцем; без этого слова фраза читается как
	// сравнение среза со срезом. У скачка то же требует categoryPhrase.
	if facts.Partial && !facts.New && !facts.Gone && f.Tier != TierSpike {
		p.Anchors = append(p.Anchors, []string{"весь", "полн"})
	}
	// Исчезнувшая статья: только шаблон по замеру, 0 из 8 принято (direction) (живой API, 2026-10-15).
	// Признак стоит только в /ask: фраза «Обзора» (categoryPhrase) не меняется.
	if facts.Gone {
		p.TemplateOnly = true
	}
	p.Forbidden = incomeWords
	return p, truncated
}
