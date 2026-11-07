package insights

import (
	"fmt"
	"regexp"
	"strings"
	"time"

	"assistant-backend/internal/format"
)

// nbsp связывает предлог с месяцем: «в» и «к» не остаются в конце строки.
// Связка живёт только в шаблонах: если модель перепишет предложение, она,
// скорее всего, поставит обычный пробел.
const nbsp = "\u00a0"

// Тон формулировки: подсказка LLM, как говорить об этом флаге.
type Tone string

const (
	ToneAlarm    Tone = "alarm"    // спокойно, но с акцентом на срочности
	ToneNotice   Tone = "notice"   // нейтрально
	ToneForecast Tone = "forecast" // осторожно: это предположение, а не факт
)

// Direction — в какую сторону движется показатель; нужна, чтобы перепутанное
// «выросли»/«снизились» в ответе LLM не прошло проверку.
type Direction string

const (
	DirectionUp   Direction = "up"
	DirectionDown Direction = "down"
)

// Meaning — всё, что о флаге знает LLM: смысл без единого числа и имени.
// Это единственный вход построителя запроса, фактов в нём нет по построению.
type Meaning struct {
	// Finding — вид находки /ask, у которой нет правила (например, изменение
	// остатка за месяц); у находок по правилам пуст, там смысл задаёт Rule.
	// Идентификаторы находок без цифр: они уходят в запрос к модели.
	Finding      FindingKind
	Rule         Rule
	Tier         Tier
	Tone         Tone
	CategoryKind format.Kind // только у category_change; закрытый список
	Direction    Direction
	// Debt — чей это долг; только у кредиторки, где перепутанное направление («нам
	// должны» вместо «мы должны») опаснее всего. Закрытый список, без цифр.
	Debt    Debt
	New     bool
	Gone    bool
	Partial bool
}

// Debt — чей долг описывает фраза.
type Debt string

// DebtWeOwe — долг компании перед контрагентами (кредиторка).
const DebtWeOwe Debt = "we_owe"

// Phrase — главное предложение карточки: шаблон с плейсхолдерами (он же запасной
// текст, если LLM не нужна или ответ не прошёл проверку), значения плейсхолдеров
// (остаются у кода и в LLM не уходят) и смысл для запроса.
//
// Служебные слова (предлоги, «примерно», «меньше чем») живут в шаблоне, а в
// значении плейсхолдера только факт: LLM видит лишь токен и не знает, что в него
// подставится, поэтому не должна гадать о грамматике вокруг него. Даже месяц —
// голое слово в нужном падеже, а «в» и «к» стоят в шаблоне. Единственное
// исключение — кавычки « » вокруг имён: в ответе LLM кавычки запрещены (проверка
// их не пропускает), так что в шаблоне, который LLM переписывает, им места нет.
type Phrase struct {
	Template string
	Values   map[string]string
	Meaning  Meaning
	// Anchors — обязательные обороты, без которых смысл фразы съезжает. Список
	// групп: в ответе модели должна встретиться основа слова или оборот из КАЖДОЙ
	// группы (любой из группы подходит). Записываются как в шаблоне и в таком же
	// виде уходят в запрос; при сравнении с ответом нормализуются обе стороны
	// (строчные буквы, «е» вместо «ё», любые пробелы как один). Допускаются
	// плейсхолдеры: «к {prevMonth}» закрепляет предлог за значением в дательном
	// падеже, иначе получится «по сравнению с декабрю». Только у фраз, где
	// перефразировка уже меняла смысл или ломала грамматику; у остальных пусто.
	Anchors [][]string
	// Forbidden — основы слов и обороты, при которых ответ отклоняется (причина
	// forbidden_word): смысл, который якоря одни не отсекают, например «вам должны»
	// там, где долг наш. Сравнение как у якорей (нормализованный текст, с начала
	// слова). В запрос к модели не уходят.
	Forbidden []string
	// TemplateOnly — для фразы модель не вызывается, берётся шаблон. Решение по
	// замеру, а не принципиальное: на живом API (aliceai-llm, 2026-10-10, по 6-8
	// повторов подряд) модель стабильно ломала плейсхолдер этой фразы (роняла
	// {change} или писала имя {days} без скобок), и ответ каждый раз отклонялся
	// валидатором. Вызов модели был бы лишней задержкой и расходом. Пересмотреть
	// после смены модели или инструкции: повторить замер и снять признак. У роста
	// статьи в неполном месяце признак поставлен не по замеру, а по прочтению
	// принятого ответа (см. categoryPhrase).
	TemplateOnly bool
	// AllowNoMore — у фразы с направлением «вниз» оборот «больше не» / «больше нет» не считается
	// словом направления «вверх» (проверка направления читает признак в dropAllowedNoMore, llm.go;
	// стоп-основы убывания рядом с оборотом возвращают ему этот смысл). Признак ставится только у
	// фразы «категория исчезла» (categoryPhrase); у фраз с другим направлением он ничего не делает.
	AllowNoMore bool
}

// Text — шаблон с подставленными значениями.
func (p Phrase) Text() string { return substitute(p.Template, p.Values) }

var placeholderRe = regexp.MustCompile(`\{[^{}]*\}`)

// placeholdersIn — плейсхолдеры текста без повторов, в порядке появления.
func placeholdersIn(s string) []string {
	var out []string
	seen := map[string]bool{}
	for _, tok := range placeholderRe.FindAllString(s, -1) {
		if !seen[tok] {
			seen[tok] = true
			out = append(out, tok)
		}
	}
	return out
}

// substitute подставляет значения вместо плейсхолдеров. Плейсхолдер без значения
// — ошибка программирования (шаблон и значения собирает один и тот же код).
func substitute(s string, values map[string]string) string {
	return placeholderRe.ReplaceAllStringFunc(s, func(tok string) string {
		v, ok := values[tok]
		if !ok {
			panic(fmt.Sprintf("insights: нет значения для плейсхолдера %s", tok))
		}
		return v
	})
}

func factsAs[T Facts](f Flag) T {
	v, ok := f.Facts.(T)
	if !ok {
		panic(fmt.Sprintf("insights: у флага %s/%q факты типа %T", f.Rule, f.Tier, f.Facts))
	}
	return v
}

// monthOfKey — месяц из ключа «YYYY-MM»; ключи приходят из наших же отчётов.
func monthOfKey(key string) time.Month {
	t, err := time.Parse("2006-01", key)
	if err != nil {
		panic(fmt.Sprintf("insights: нечитаемый ключ месяца %q", key))
	}
	return t.Month()
}

// kindOrOther — вид категории из закрытого списка; всё остальное — безопасное other.
func kindOrOther(k format.Kind) format.Kind {
	for _, known := range format.AllKinds {
		if k == known {
			return k
		}
	}
	return format.KindOther
}

// PhraseFor строит главное предложение карточки для флага. Имена (контрагента,
// категории) идут только в значения плейсхолдеров, никогда в смысл.
func PhraseFor(f Flag) Phrase {
	switch f.Rule {
	case RuleReceivableOverdue:
		return receivablePhrase(f)
	case RuleCashGap:
		return cashGapPhrase(f)
	case RuleRunway:
		return runwayPhrase(f)
	case RuleProfitDecline:
		return profitDeclinePhrase(f)
	case RuleCategoryChange:
		return categoryPhrase(f)
	case RuleSeasonalOutlook:
		return seasonalPhrase(f)
	}
	panic(fmt.Sprintf("insights: нет текста для правила %q", f.Rule))
}

func receivablePhrase(f Flag) Phrase {
	facts := factsAs[ReceivableOverdueFacts](f)
	tpl, tone := "Дебитор {counterparty} задерживает оплату: {days} просрочки, {amount}.", ToneNotice
	var anchors [][]string
	if f.Tier == TierOver60 {
		tpl, tone = "Дебитор {counterparty} не платит уже {days} — просрочено {amount}.", ToneAlarm
		// «Не платит уже N дней» нельзя заменять на «задолженность накопилась за N дней».
		anchors = [][]string{{"не плат", "не оплат", "не оплач"}}
	}
	return Phrase{
		Template: tpl,
		Values: map[string]string{
			"{counterparty}": f.Subject,
			"{days}":         format.Days(facts.MaxDaysOverdue),
			"{amount}":       format.RublesShort(facts.AmountKopecks),
		},
		Meaning: Meaning{Rule: f.Rule, Tier: f.Tier, Tone: tone},
		Anchors: anchors,
		// Уровень «больше 30 дней» только по шаблону. Решение по замеру на живом API
		// (aliceai-llm, 2026-10-15, ×16): принято 6 из 16, все 10 отказов — stutter: модель
		// пишет «в {days} дней», а значение уже «35 дней» (до правила stutter такие ответы
		// принимались и читались «35 дней дней»). Принятые 6 дословно повторяют шаблон, то
		// есть модель ничего не даёт. Уровень «больше 60 дней» не затронут.
		TemplateOnly: f.Tier == TierOver30,
	}
}

func cashGapPhrase(f Flag) Phrase {
	facts := factsAs[CashGapFacts](f)
	tpl, tone := "Если дебиторы не заплатят, денег на известные платежи не хватит: остаток уйдёт в минус {date}, нехватка составит {shortfall}.", ToneNotice
	var anchors [][]string
	if f.Tier == TierWithReceivables {
		tpl, tone = "Даже если дебиторы заплатят в срок, денег на известные платежи не хватит: остаток уйдёт в минус {date}, нехватка составит {shortfall}.", ToneAlarm
		// Уступка «даже если» — суть тира: «при своевременной оплате» её теряет.
		anchors = [][]string{{"даже если", "даже при"}}
	}
	return Phrase{
		Template: tpl,
		Values: map[string]string{
			"{date}":      format.DayMonth(facts.FirstGapDate.Time()),
			"{shortfall}": format.RublesShort(-facts.MinBalanceKopecks),
		},
		Meaning: Meaning{Rule: f.Rule, Tier: f.Tier, Tone: tone},
		Anchors: anchors,
	}
}

func runwayPhrase(f Flag) Phrase {
	facts := factsAs[RunwayFacts](f)
	m := Meaning{Rule: f.Rule, Tier: f.Tier, Tone: ToneNotice}
	if f.Tier == TierCritical {
		m.Tone = ToneAlarm
	}
	critical := f.Tier == TierCritical

	switch {
	case facts.BalanceKopecks <= 0:
		m.Tone = ToneAlarm
		return Phrase{Template: "На счёте нет денег: остаток нулевой или отрицательный.", Values: map[string]string{}, Meaning: m}
	case facts.Days == 0:
		// Запаса меньше суток: числа в предложении нет, это отдельная формулировка. Только по шаблону:
		// замер 2026-10-15 принял 2 из 8 (6 отказов forbidden_word), в обоих принятых «требуется срочное
		// решение» (совет, которого нет в шаблоне).
		m.Tone = ToneAlarm
		return Phrase{Template: "Денег на счёте хватит меньше чем на день при нынешних расходах — это критически мало.", Values: map[string]string{}, Meaning: m, TemplateOnly: true}
	}
	tpl := "Денег на счёте хватит примерно на {days} при нынешних расходах."
	if critical {
		tpl = "Денег на счёте хватит примерно на {days} при нынешних расходах — это критически мало."
	}
	return Phrase{
		Template: tpl, Values: map[string]string{"{days}": format.Days(facts.Days)}, Meaning: m,
		TemplateOnly: !critical, // замер: «warning» модель не проходит (см. Phrase.TemplateOnly)
	}
}

func profitDeclinePhrase(f Flag) Phrase {
	facts := factsAs[ProfitDeclineFacts](f)
	from, to := format.RublesPair(facts.FromKopecks, facts.ToKopecks)
	return Phrase{
		Template: "Прибыль снижается {months} подряд: с {from} в" + nbsp + "{fromMonth} до {to} в" + nbsp + "{toMonth}.",
		Values: map[string]string{
			"{months}":    format.Months(facts.Declines),
			"{from}":      from,
			"{to}":        to,
			"{fromMonth}": format.MonthPrepositional(monthOfKey(facts.FromMonth)),
			"{toMonth}":   format.MonthPrepositional(monthOfKey(facts.ToMonth)),
		},
		Meaning: Meaning{Rule: f.Rule, Tier: f.Tier, Tone: ToneNotice, Direction: DirectionDown},
		// Падеж месяца задаёт предлог, а порядок сумм и месяцев задаёт «с … до …»: каждая
		// сумма привязана к своему месяцу, поэтому месяцы не поменять местами и
		// направление («с начала до конца») не перевернуть.
		Anchors: [][]string{{"с {from} в {fromMonth}"}, {"до {to} в {toMonth}"}},
		// Только по шаблону. Решение по замеру на живом API (aliceai-llm, 2026-10-15, ×20):
		// принято 3 из 20, все 17 отказов — doubled_unit: модель пишет «{months} месяцев» при
		// значении «4 месяца» (до правила такие ответы принимались и читались «4 месяца
		// месяцев»); единственная принятая формулировка почти дословно повторяет шаблон.
		TemplateOnly: true,
	}
}

func categoryPhrase(f Flag) Phrase {
	facts := factsAs[CategoryChangeFacts](f)
	m := Meaning{
		Rule: f.Rule, Tier: f.Tier, Tone: ToneNotice,
		CategoryKind: kindOrOther(facts.Kind),
		New:          facts.New, Gone: facts.Gone, Partial: facts.Partial,
		Direction: DirectionUp,
	}
	if facts.Gone || facts.CurrentKopecks < facts.PreviousKopecks {
		m.Direction = DirectionDown
	}

	amount, previous := format.RublesPair(facts.CurrentKopecks, facts.PreviousKopecks)
	values := map[string]string{
		"{category}": "«" + f.Subject + "»",
		"{amount}":   amount,
		"{previous}": previous,
	}
	if facts.ChangeBps != nil {
		bps := *facts.ChangeBps
		if bps < 0 {
			bps = -bps
		}
		values["{change}"] = format.Percent(bps)
	}

	var tpl string
	var anchors [][]string
	templateOnly := facts.Gone
	switch {
	case facts.New:
		tpl = "Появилась новая статья расходов {category}: {amount}."
	case facts.Gone:
		tpl = "Расходы по статье {category} прекратились: месяцем ранее было {previous}."
	case f.Tier == TierSpike && facts.Partial:
		tpl = "Расходы по статье {category} уже {amount} — это резкий скачок против полного прошлого месяца ({previous})."
		// Сравнение идёт с ВЕСЬ прошлым месяцем; без слова «полного» оно читается как срез к срезу.
		anchors = [][]string{{"полн"}}
	case f.Tier == TierSpike:
		tpl = "Расходы по статье {category} резко выросли: {amount} против {previous} месяцем ранее."
	case m.Direction == DirectionUp && facts.Partial:
		tpl = "Расходы по статье {category} уже {amount} — на {change} больше, чем за весь прошлый месяц ({previous})."
		// Рост в неполном месяце сравнивается с ВЕСЬ прошлым месяцем; без этого слова фраза читается
		// как сравнение среза со срезом (замер 2026-10-15: 15 из 20 ответов писали «за прошлый месяц»).
		anchors = [][]string{{"весь", "полн"}}
		// Только по шаблону: в сквозном прогоне 2026-10-31 модель написала «по полной статье «Аренда»…»:
		// якорь «полн» выполнился лишним прилагательным, а не оборотом «весь/полный прошлый месяц», и
		// валидатор такой текст пропускает. Замер 2026-11-01 мимо Narrator: в /ask 5 из 5 принятых ответов
		// с «по полной статье», в карточке 0 из 5.
		// Якоря оставлены для проверки ответов, если признак снимут.
		templateOnly = true
	case m.Direction == DirectionUp:
		tpl = "Расходы по статье {category} выросли на {change}: {amount} против {previous} месяцем ранее."
		anchors = [][]string{previousMonthAnchors}
	default:
		tpl = "Расходы по статье {category} снизились на {change}: {amount} против {previous} месяцем ранее."
		anchors = [][]string{previousMonthAnchors}
	}
	// В значения попадают только плейсхолдеры, которые есть в шаблоне.
	used := map[string]string{}
	for _, ph := range placeholdersIn(tpl) {
		used[ph] = values[ph]
	}
	return Phrase{
		Template: tpl, Values: used, Meaning: m, Anchors: anchors,
		// Исчезнувшая статья пока только по шаблону: замер 2026-10-15 принял 0 из 8, в /ask 0 из 8
		// в тот же день; причина отказов не доказана (ТЗ, «Технические хвосты», пункт про «больше»).
		// Признак AllowNoMore снимает один из возможных отказов («больше не фиксируется»). Замер
		// 2026-10-31 после него принял 20 из 20 в карточке и в /ask; решение по TemplateOnly не принято
		// (ТЗ, «Технические хвосты», пункт «Живой замер»). TemplateOnly стоит у исчезнувшей статьи и у
		// роста в неполном месяце (см. выше); у скачка в неполном месяце фраза идёт через модель.
		TemplateOnly: templateOnly,
		AllowNoMore:  facts.Gone,
	}
}

// previousMonthAnchors — база сравнения названа: без неё принимались тексты «…против 100 тыс. ₽
// месяцем.» (замер 2026-10-15: 2 из 20), где не сказано, что это прошлый месяц.
var previousMonthAnchors = []string{"ранее", "назад", "прошл", "предыдущ"}

func seasonalPhrase(f Flag) Phrase {
	facts := factsAs[SeasonalOutlookFacts](f)
	prev := facts.TargetMonth - 1
	if prev < time.January {
		prev = time.December
	}
	values := map[string]string{
		"{month}":     format.MonthPrepositional(facts.TargetMonth),
		"{prevMonth}": format.MonthDative(prev),
		"{change}":    format.Percent(int(f.Weight)), // вес — средний спад в б.п.
	}
	tpl := "В следующем месяце возможен сезонный спад выручки: в" + nbsp + "{month} прошлого года она упала на {change} к" + nbsp + "{prevMonth}."
	if len(facts.Years) > 1 {
		tpl = "В следующем месяце возможен сезонный спад выручки: в" + nbsp + "{month} она падала каждый год за последние {years}, в среднем на {change} к" + nbsp + "{prevMonth}."
		values["{years}"] = format.Count(int64(len(facts.Years)), "год", "года", "лет")
	}
	return Phrase{
		Template: tpl, Values: values,
		Meaning: Meaning{Rule: f.Rule, Tier: f.Tier, Tone: ToneForecast, Direction: DirectionDown},
		// Падеж месяца задаёт предлог: «к {prevMonth}» нельзя заменить на «по
		// сравнению с {prevMonth}» (значение остаётся в дательном падеже).
		Anchors: [][]string{{"в {month}"}, {"к {prevMonth}"}},
		// Только по шаблону в обоих вариантах. «Один год» модель не проходила (замер
		// 2026-10-10: ломала плейсхолдер). «Два года» проходила (замер 2026-10-15: 20 из 20),
		// но принятые ответы читаются неоднозначно: «падение, в среднем к декабрю на 39%» —
		// падение к декабрю или относительно декабря, а исходное «упала на 39% к декабрю»
		// однозначно. Выгоды от модели нет.
		TemplateOnly: true,
	}
}

// --- Тексты, которые пишет только код: LLM их не видит и не меняет. ---

// ScopeNote — что правило не учитывает; называется рядом с карточкой всегда,
// когда флаг основан на неполной картине. Пусто для правил без такого ограничения и для запаса хода при нулевом
// или отрицательном остатке (там нет расчёта по средним расходам).
func ScopeNote(f Flag) string {
	switch f.Rule {
	case RuleCashGap:
		return "Учтены только известные платежи (кредиторка и налоги с известной суммой); зарплата, аренда, закупки и поступления от продаж не учтены."
	case RuleRunway:
		// Фраза «На счёте нет денег: остаток нулевой или отрицательный» — факт, а не расчёт по средним расходам.
		if factsAs[RunwayFacts](f).BalanceKopecks <= 0 {
			return ""
		}
		return "Расчёт по средним расходам за последние 3 месяца; поступления и выплаты собственнику не учтены."
	}
	return ""
}

// ForecastNote — оговорка прогнозного флага: это предположение, а не факт.
// Пусто для остальных флагов (признак берётся из таблицы приоритетов). При
// нескольких годах называет единогласие: именно оно отличает сезон от разового
// события, и гарантировать его должен код, а не перефразировка LLM.
func ForecastNote(f Flag) string {
	if !f.IsForecast() {
		return ""
	}
	facts := factsAs[SeasonalOutlookFacts](f)
	if len(facts.Years) > 1 {
		return fmt.Sprintf("Это прогноз по данным за последние %s (спад был в каждом из них), а не факт.",
			format.Count(int64(len(facts.Years)), "год", "года", "лет"))
	}
	return "Это прогноз по данным прошлого года, а не факт."
}

// FlagNotes — оговорки самого флага, которые пишет только код: что правило не учитывает (ScopeNote) и оговорка
// прогноза (ForecastNote), в этом порядке. Единственный источник и для пояснений главной находки, и для хвоста
// строк others: новое правило с оговоркой не попадёт только в одно из двух мест. Оговорки уровня правила (Caveats)
// сюда не входят: они выводятся один раз под карточкой и сами называют правило.
func FlagNotes(f Flag) []string {
	var notes []string
	if s := ScopeNote(f); s != "" {
		notes = append(notes, s)
	}
	if s := ForecastNote(f); s != "" {
		notes = append(notes, s)
	}
	return notes
}

// OtherText — строка остального флага в others: текст по шаблону, затем через пробел его оговорки (FlagNotes).
// У строки нет ни вида, ни тона, поэтому приложение не может дописать оговорку само: без хвоста «хватит примерно
// на 21 день» шло бы без «поступления не учтены», а сезонный спад без «это прогноз, а не факт». Оговорка живёт вне
// Phrase: запрос к модели, ключ кэша и проверка ответа не меняются (строки others модель не видит).
func OtherText(f Flag) string {
	return strings.Join(append([]string{PhraseFor(f).Text()}, FlagNotes(f)...), " ")
}

// CaveatLines — строки оговорки под карточкой.
func CaveatLines(c Caveat) []string {
	switch c.Kind {
	case CaveatUndatedReceivables:
		facts := factsOfCaveat[UndatedReceivablesFacts](c)
		return []string{fmt.Sprintf("Долги без срока оплаты (%s) в расчёт просрочки не входят.", format.RublesShort(facts.AmountKopecks))}
	case CaveatIncompleteCashGapInputs:
		facts := factsOfCaveat[IncompleteCashGapFacts](c)
		var lines []string
		if facts.UnknownAmountDeadlines > 0 {
			lines = append(lines, fmt.Sprintf("В расчёт кассового разрыва не вошли: %s без известной суммы.",
				format.Count(int64(facts.UnknownAmountDeadlines), "срок платежа", "срока платежа", "сроков платежей")))
		}
		if facts.UndatedPayablesCount > 0 {
			lines = append(lines, fmt.Sprintf("Кредиторка без срока оплаты (%s) в расчёт не вошла.", format.RublesShort(facts.UndatedPayablesKopecks)))
		}
		if facts.UndatedReceivablesCount > 0 {
			lines = append(lines, fmt.Sprintf("Дебиторка без срока оплаты (%s) в расчёт не вошла.", format.RublesShort(facts.UndatedReceivablesKopecks)))
		}
		return lines
	}
	panic(fmt.Sprintf("insights: нет текста для оговорки %q", c.Kind))
}

func factsOfCaveat[T Facts](c Caveat) T {
	v, ok := c.Facts.(T)
	if !ok {
		panic(fmt.Sprintf("insights: у оговорки %s/%s факты типа %T", c.Rule, c.Kind, c.Facts))
	}
	return v
}

// areaOf — название области для строки «не проверялось».
var areaOf = map[Rule]string{
	RuleReceivableOverdue: "просроченная дебиторка",
	RuleCashGap:           "кассовый разрыв",
	RuleRunway:            "запас хода",
	RuleProfitDecline:     "динамика прибыли",
	RuleCategoryChange:    "изменения расходов",
}

// StatusText — текст карточки без флага. LLM здесь не участвует.
func StatusText(ev Evaluation) string {
	switch ev.Status() {
	case StatusNoData:
		return "Данных пока нет: синхронизация ещё не прошла."
	case StatusAllClear:
		return "Всё стабильно: ничего тревожного не найдено."
	case StatusInconclusive:
		var areas []string
		for _, r := range ev.NotEvaluated {
			if a, ok := areaOf[r]; ok {
				areas = append(areas, a)
			}
		}
		return "Из проверенного ничего тревожного не найдено. Не проверялось: " + strings.Join(areas, ", ") + "."
	}
	return ""
}
