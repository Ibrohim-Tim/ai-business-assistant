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

// errExpensesPreviousIncomplete — отчёт за полный предыдущий месяц (база неполного месяца) пришёл без периода
// или без итога: базы нет, и подменять её нельзя ни срезом из comparison, ни нулём.
var errExpensesPreviousIncomplete = errors.New("insights: отчёт о расходах за полный прошлый месяц без периода или итога")

// fetchExpenses берёт отчёт за период и, для неполного месяца, полный предыдущий месяц (с ним
// сравнивается неполный). Если as_of или data_from разошлись (синхронизация записала новый день или
// более ранний снимок посередине), сбор повторяется один раз.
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
		if p.AsOf != nil && cur.AsOf.Time().Equal(p.AsOf.Time()) && sameDataFrom(cur.DataFrom, p.DataFrom) {
			return cur, &p, nil
		}
	}
	return cur, nil, errExpensesOutOfSync
}

// sameDataFrom: первый день данных у двух отчётов одинаков (оба неизвестны или совпадают по дате).
func sameDataFrom(a, b *reports.Date) bool {
	if a == nil || b == nil {
		return a == b
	}
	return a.Time().Equal(b.Time())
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
	// База неполного месяца — весь предыдущий месяц из второго отчёта; без его периода или итога базы нет.
	if cur.Period.Partial && (prev == nil || prev.Period == nil || prev.TotalKopecks == nil) {
		return Answer{}, errExpensesPreviousIncomplete
	}
	answer.Status, answer.AsOf = AnswerOK, cur.AsOf

	// Сначала правда о данных: если период или база сравнения начались раньше первого дня данных,
	// вердикта по суммам нет, и пояснений о сравнении тоже.
	findings, dataGap := expensesDataFindings(cur, prev)
	if !dataGap {
		findings = expensesFindings(cur, prev)
	}
	if len(findings) == 0 {
		return Answer{}, errors.New("insights: расходы без единой находки (недостижимо: вердикт или stable всегда есть)")
	}
	if len(findings) > maxFindings {
		findings = findings[:maxFindings]
	}

	if !dataGap {
		answer.Notes = append(answer.Notes, periodNote(*cur.Period, cur.Comparison.Period), expensesSeasonNote)
	}
	for _, f := range findings {
		if f.trunc {
			answer.Notes = append(answer.Notes, fmt.Sprintf("Название статьи сокращено до %d знаков.", categoryNameRunes))
			break
		}
	}
	n.fillFindings(ctx, clientID, &answer, findings, modelDeadline)
	return answer, nil
}

// expensesDataFindings — ответ, если данных за период или за базу сравнения не хватает; ok == false,
// когда хватает и нужен обычный вердикт. Приоритет: (1) начало данных неизвестно; (2) весь период раньше
// данных; (3) период начинается раньше данных; (4) база покрыта частично; (5) вся база раньше данных.
// В (1)–(3) сумм нет: итог за такой период неполон или его нет. В (4)–(5) период покрыт целиком, его итог
// правдив и идёт первой находкой (при нулевых расходах — «расходов нет»), затем фраза о базе, затем «Прочее».
// База неполного месяца — весь предыдущий месяц из второго отчёта, а не срез из comparison.
func expensesDataFindings(cur reports.ExpensesReport, prev *reports.ExpensesReport) (findings []finding, ok bool) {
	if cur.DataFrom == nil {
		return []finding{{kind: FindingExpensesDataUnknown, phrase: expensesDataUnknownPhrase()}}, true
	}
	dataFrom := cur.DataFrom.Time()
	switch periodCoverage(*cur.Period, cur.DataFrom) {
	case coverageNone:
		return []finding{{kind: FindingExpensesNoDataYet, phrase: expensesNoDataYetPhrase(dataFrom)}}, true
	case coveragePartial:
		return []finding{{kind: FindingExpensesDataFrom, phrase: expensesDataFromPhrase(dataFrom)}}, true
	}

	base := cur.Comparison.Period
	if cur.Period.Partial {
		base = *prev.Period // askExpenses уже проверил: для неполного месяца prev и его Period есть
	}
	var baseFinding finding
	switch periodCoverage(base, cur.DataFrom) {
	case coveragePartial:
		baseFinding = finding{kind: FindingExpensesBaseIncomplete, phrase: expensesBaseIncompletePhrase(dataFrom)}
	case coverageNone:
		baseFinding = finding{kind: FindingExpensesBaseBeforeData, phrase: expensesBaseBeforeDataPhrase(dataFrom)}
	default:
		return nil, false
	}

	total := *cur.TotalKopecks
	totalFinding := finding{kind: FindingExpensesTotal, phrase: expensesTotalPhrase(*cur.Period, total)}
	switch {
	case total < 0, total == 0 && hasNegative(cur.Categories, false):
		totalFinding = finding{kind: FindingExpensesNotComparable, phrase: expensesNotComparablePhrase()}
	case total == 0:
		totalFinding = finding{kind: FindingExpensesNone, phrase: expensesNonePhrase(cur.Period.Partial)}
	}
	return append([]finding{totalFinding, baseFinding}, otherShareFinding(cur, total)...), true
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

	// Ноль из расхода и равного ему возврата («расходов нет», «расходов не было») неправда, как и отрицательный
	// итог: такая сторона несравнима. Все статьи нулевые — прежние ответы.
	baseCats := cur.Categories
	if partial {
		baseCats = nil // отчёта за прошлый месяц нет: набор статей базы пуст
		if prev != nil {
			baseCats = prev.Categories
		}
	}
	periodNegative := hasNegative(cur.Categories, false)
	baseNegative := hasNegative(baseCats, !partial)

	notComparable := finding{kind: FindingExpensesNotComparable, phrase: expensesNotComparablePhrase()}
	switch {
	// Отрицательный итог (возврат больше расходов) расходом не называется; нулевой итог при отрицательной
	// базе тоже несравним. Нулевой итог при неотрицательной базе без возвратов — прежние «расходов нет».
	case total < 0, total == 0 && periodNegative, total == 0 && base < 0:
		return []finding{notComparable}
	case total == 0 && partial:
		return []finding{{kind: FindingExpensesNone, phrase: expensesNonePhrase(true)}}
	case total == 0 && base == 0:
		return []finding{{kind: FindingExpensesNone, phrase: expensesNonePhrase(false)}}
	case total == 0:
		return []finding{{kind: FindingExpensesNoneBase, phrase: expensesNoneWithBasePhrase(base)}}
	case base < 0, base == 0 && baseNegative:
		// Итог периода правдив и идёт первым, процента к отрицательной или «нулевой из возвратов» базе нет.
		out := []finding{{kind: FindingExpensesTotal, phrase: expensesTotalPhrase(*cur.Period, total)}, notComparable}
		return append(out, otherShareFinding(cur, total)...)
	case base == 0:
		out := []finding{
			{kind: FindingExpensesTotal, phrase: expensesTotalPhrase(*cur.Period, total)},
			{kind: FindingExpensesNoBase, phrase: expensesNoBasePhrase()},
		}
		return append(out, otherShareFinding(cur, total)...)
	}

	var out []finding
	if f, ok := expensesTotalFinding(total, base, partial); ok {
		out = append(out, f)
	}

	res := runRule(RuleCategoryChange, func() Result { return CategoryChange(cur, prev, nil) })
	if !res.Evaluated {
		// Статьи не сравнивались (при положительных итогах и покрытых данных так бывает из-за статьи с
		// отрицательной суммой): об этом сказано прямо, а «ни по статьям» не утверждается. Если итог
		// периода сам вердикта не дал (неполный месяц без роста), он называется суммой.
		if len(out) == 0 {
			out = append(out, finding{kind: FindingExpensesTotal, phrase: expensesTotalPhrase(*cur.Period, total)})
		}
		out = append(out, finding{kind: FindingExpensesCategoriesUnassessed, phrase: expensesCategoriesUnassessedPhrase()})
		return append(out, otherShareFinding(cur, total)...)
	}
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

// hasNegative: сумма хотя бы одной статьи отрицательна (возврат). previous — смотреть суммы прошлого периода
// (PreviousAmountKopecks), а не сумму самого отчёта.
func hasNegative(cats []reports.ExpenseCategory, previous bool) bool {
	for _, c := range cats {
		v := c.AmountKopecks
		if previous {
			v = c.PreviousAmountKopecks
		}
		if v < 0 {
			return true
		}
	}
	return false
}

// otherShareFinding — «Прочее» занимает не меньше expensesOtherShareBps расходов периода, и это
// не единственная статья с расходами. Берётся самая крупная из статей с таким названием.
//
// Доля считается от итога, поэтому итог должен быть положительным: суммы расходов в БД могут быть
// отрицательными (возвраты, ограничения на колонке нет), и итог периода бывает нулевым (деление на
// ноль) или отрицательным (доля теряет смысл). При итоге не больше нуля находка «Прочее» не строится.
// Не строится она и при отрицательной сумме любой статьи: итог меньше суммы положительных статей, и доля
// «Прочего» могла бы выйти за 100%.
func otherShareFinding(cur reports.ExpensesReport, total int64) []finding {
	positive := 0
	var other *reports.ExpenseCategory
	for i := range cur.Categories {
		c := &cur.Categories[i]
		if c.AmountKopecks < 0 {
			return nil // возврат: доля от итога перестаёт быть долей (может выйти за 100%)
		}
		if c.AmountKopecks > 0 {
			positive++
		}
		if c.AmountKopecks > 0 && otherCategoryNames[normalizeForAnchors(c.Category)] &&
			(other == nil || c.AmountKopecks > other.AmountKopecks) {
			other = c
		}
	}
	if total <= 0 || other == nil || positive < 2 || other.AmountKopecks*10_000 < expensesOtherShareBps*total {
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
	amount, previous := format.RublesPair(total, base)
	v := map[string]string{"{amount}": amount, "{previous}": previous}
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

// expensesNotComparablePhrase — итог периода или базы не положителен (возврат больше расходов): процент и
// «выросли/снизились» не имеют смысла. Только шаблон, без замера (решение по замыслу).
func expensesNotComparablePhrase() Phrase {
	return fixedExpensesPhrase(FindingExpensesNotComparable,
		"Сравнить расходы с прошлым периодом нельзя: итог периода или прошлого периода не положителен.", map[string]string{})
}

// expensesCategoriesUnassessedPhrase — правило по статьям не оценивалось, поэтому «ни по статьям» сказать нельзя.
func expensesCategoriesUnassessedPhrase() Phrase {
	return fixedExpensesPhrase(FindingExpensesCategoriesUnassessed, "По статьям расходов сравнение не проводилось.", map[string]string{})
}

func expensesOtherSharePhrase(name, share string) Phrase {
	return fixedExpensesPhrase(FindingExpensesOtherShare, "На статью {category} приходится {share} расходов периода.",
		map[string]string{"{category}": "«" + name + "»", "{share}": share})
}

// expensesTotalPhrase — итог периода без сравнения: в ответах, где сравнить не с чем, но период
// покрыт данными целиком и сумма правдива. Период называется явно: «за август», «за 1–29 сентября».
func expensesTotalPhrase(period reports.PeriodView, total int64) Phrase {
	return fixedExpensesPhrase(FindingExpensesTotal, "Расходы за {period} \u2014 {amount}.",
		map[string]string{"{period}": periodLabel(period), "{amount}": format.RublesShort(total)})
}

// Фразы о первом дне данных. Замера нет: только шаблон, дата подставляется кодом (format.LongDate).
func expensesDataUnknownPhrase() Phrase {
	return fixedExpensesPhrase(FindingExpensesDataUnknown,
		"Неизвестно, с какого дня есть данные, поэтому оценить расходы за период нельзя.", map[string]string{})
}

func expensesNoDataYetPhrase(dataFrom time.Time) Phrase {
	return fixedExpensesPhrase(FindingExpensesNoDataYet, "Данных за этот период ещё не было: они начинаются с {date}.",
		map[string]string{"{date}": format.LongDate(dataFrom)})
}

func expensesDataFromPhrase(dataFrom time.Time) Phrase {
	return fixedExpensesPhrase(FindingExpensesDataFrom,
		"Данные начинаются с {date}, поэтому расходы за этот период неполные, а сравнить их с прошлым периодом нельзя.",
		map[string]string{"{date}": format.LongDate(dataFrom)})
}

func expensesBaseIncompletePhrase(dataFrom time.Time) Phrase {
	return fixedExpensesPhrase(FindingExpensesBaseIncomplete, "Сравнить нельзя: данные за прошлый период начинаются с {date}.",
		map[string]string{"{date}": format.LongDate(dataFrom)})
}

func expensesBaseBeforeDataPhrase(dataFrom time.Time) Phrase {
	return fixedExpensesPhrase(FindingExpensesBaseBeforeData,
		"Сравнить не с чем: данных за прошлый период ещё не было, они начинаются с {date}.",
		map[string]string{"{date}": format.LongDate(dataFrom)})
}

func expensesStablePhrase() Phrase {
	return fixedExpensesPhrase(FindingExpensesStable,
		"Месяц ещё не закончен: расходы пока не превышают прошлый месяц более чем на "+format.Percent(askNoChangeBps)+
			" — ни в целом, ни по статьям. О снижении по неполному месяцу судить рано.", map[string]string{})
}

// askCategoryPhrase — фраза категории для /ask: та же, что в «Обзоре», но название очищено
// (одна строка, без невидимых символов, до 60 знаков), вид статьи для модели всегда other,
// процент не равен порогу (PercentExact), а фраза требует слова «статья» и не терпит слов
// доходов. Якоря «ранее» и «весь/полн» и признак TemplateOnly у исчезнувшей статьи задаёт
// categoryPhrase: они общие с «Обзором».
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
	p.Forbidden = incomeWords
	return p, truncated
}
