package insights

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"strings"
	"sync"
	"unicode"
	"unicode/utf8"

	"github.com/google/uuid"

	"assistant-backend/internal/consent"
)

// maxCardRunes — предел главного предложения карточки после подстановки.
const maxCardRunes = 300

// LLMRequest — запрос к языковой модели. Строится только из смысла флага
// (Meaning) и шаблона с плейсхолдерами: чисел, имён, сумм и дат в нём нет по
// построению, потому что построителю их неоткуда взять.
type LLMRequest struct {
	System string
	User   string
}

// Formulator — модель, которая перефразирует главное предложение карточки.
// Реализация (клиент Qwen) подключается отдельно; nil у Narrator означает режим
// «только шаблоны».
type Formulator interface {
	Formulate(ctx context.Context, req LLMRequest) (string, error)
}

// systemPrompt не содержит ни одной цифры (это проверяет тест): всё, что в
// запросе похоже на число, должно быть либо плейсхолдером, либо словом.
const promptHead = "Ты помогаешь владельцу малого бизнеса: переписываешь заготовленную фразу карточки живым деловым языком. " +
	"Верни только текст карточки: одно или два предложения, не длиннее трёхсот знаков, безличные, без обращения на «вы». " +
	"В поле base в фигурных скобках стоят места для данных. Сохрани каждое из них в точности как есть, вместе со скобками, " +
	"и ничего не подставляй вместо них; слова вокруг них переписывай так, чтобы они сочетались с подстановкой. " +
	"Не пиши цифры, проценты, суммы, даты, названия компаний и категорий, числительные и слова вроде «вдвое». " +
	"Не добавляй новых фактов и советов. Не меняй смысл и направление: рост остаётся ростом, снижение снижением. "

// debtNote — объяснение поля debt. Добавляется в инструкцию только к запросам, где это
// поле есть: даже одно лишнее предложение в общей инструкции заметно сдвигало ответы
// модели у других фраз (замер 2026-10-12: «дебитор больше 60 дней» падал с 16 из 16 до
// 0 из 16), поэтому у фраз без debt текст инструкции остаётся прежним до байта.
const debtNote = "Поле debt, если оно есть: we_owe — это долг компании перед контрагентами, не превращай его в долг контрагентов перед компанией. "

const promptTail = "Поле must_include, если оно есть, — списки основ слов: в ответе должен встретиться оборот с основой слова из каждого списка, иначе смысл фразы сдвигается. " +
	"Поле tone: alarm — спокойно, но с акцентом на срочности; notice — нейтрально; forecast — осторожно, это предположение, а не факт. " +
	"Не используй кавычки, списки и разметку."

// systemPrompt — инструкция для запросов без поля debt.
const systemPrompt = promptHead + promptTail

type requestBody struct {
	Rule         string   `json:"rule,omitempty"`
	Finding      string   `json:"finding,omitempty"`
	Tier         string   `json:"tier,omitempty"`
	Tone         string   `json:"tone"`
	CategoryKind string   `json:"category_kind,omitempty"`
	Direction    string   `json:"direction,omitempty"`
	Debt         string   `json:"debt,omitempty"`
	New          bool     `json:"new,omitempty"`
	Gone         bool     `json:"gone,omitempty"`
	Partial      bool     `json:"partial,omitempty"`
	Base         string   `json:"base"`
	Keep         []string `json:"keep"`
	// MustInclude — группы основ слов: в ответе нужен оборот с основой из каждой.
	MustInclude [][]string `json:"must_include,omitempty"`
}

// ruleLabel и tierLabel — имена правила и уровня для LLM без цифр: «cash_gap_30d»
// и «over_60» несли бы число в запрос, а граница строится на том, что чисел в
// запросе нет совсем.
func ruleLabel(r Rule) string {
	if r == RuleCashGap {
		return "cash_gap"
	}
	return string(r)
}

func tierLabel(t Tier) string {
	switch t {
	case TierOver60:
		return "very_late"
	case TierOver30:
		return "late"
	}
	return string(t)
}

// BuildRequest собирает запрос из смысла и шаблона. Это единственное место, где
// формируется то, что уходит в LLM.
func BuildRequest(m Meaning, template string, anchors [][]string) LLMRequest {
	keep := placeholdersIn(template)
	if keep == nil {
		keep = []string{}
	}
	body := requestBody{
		Rule: ruleLabel(m.Rule), Finding: string(m.Finding), Tier: tierLabel(m.Tier), Tone: string(m.Tone),
		Direction: string(m.Direction), Debt: string(m.Debt), New: m.New, Gone: m.Gone, Partial: m.Partial,
		Base: template, Keep: keep, MustInclude: anchors,
	}
	if m.CategoryKind != "" {
		body.CategoryKind = string(kindOrOther(m.CategoryKind))
	}
	raw, err := json.Marshal(body)
	if err != nil {
		panic(fmt.Sprintf("insights: запрос не сериализуется: %v", err)) // строки и булевы значения
	}
	system := systemPrompt
	if m.Debt != "" {
		system = promptHead + debtNote + promptTail
	}
	return LLMRequest{System: system, User: string(raw)}
}

// Rejection — причина, по которой ответ LLM не прошёл проверку. В лог идёт
// только причина, не текст ответа.
type Rejection string

const (
	RejectEmpty              Rejection = "empty"
	RejectUnbalanced         Rejection = "unbalanced_braces"
	RejectUnknownPlaceholder Rejection = "unknown_placeholder"
	RejectForbiddenChars     Rejection = "forbidden_chars"
	RejectDigits             Rejection = "digits"
	RejectLatin              Rejection = "latin"
	RejectNumeral            Rejection = "numeral"
	RejectDirection          Rejection = "direction"
	RejectMissingAnchor      Rejection = "missing_anchor"
	RejectForbiddenWord      Rejection = "forbidden_word"
	RejectMissingPlaceholder Rejection = "missing_placeholder"
	RejectTooLong            Rejection = "too_long"
	RejectStutter            Rejection = "stutter"
	RejectDoubledUnit        Rejection = "doubled_unit"
	RejectAdvice             Rejection = "advice"
)

func (r Rejection) Error() string { return "ответ LLM отклонён: " + string(r) }

// Слова и основы, которые в ответе LLM недопустимы. Это подстраховка от брака, а
// не основная защита: основная в том, что LLM не получает ни чисел, ни имён, и
// число в тексте может появиться только из подстановки кода. Списки ловят
// частые случаи, но не все.
var (
	numeralWords = setOf(
		"один", "одна", "одно", "одни", "одного", "одной", "одному",
		"два", "две", "двух", "двум", "двумя", "двое",
		"три", "трех", "трём", "трем", "тремя", "трое",
		"четыре", "четырех", "четырём", "четырем", "четырьмя", "четверо",
		"пять", "пяти", "пятью", "шесть", "шести", "шестью", "семь", "семи",
		"восемь", "восьми", "восемью", "девять", "девяти", "девятью", "десять", "десяти", "десятью",
		"сто", "ста", "двести", "триста", "четыреста", "пятьсот",
		"вдвое", "втрое", "вчетверо", "дважды", "трижды",
		"руб", "рубль", "рубля", "рублей", "рублях", "тыс", "млн", "млрд", "коп", "копеек", "копейка", "копейки",
	)
	// Основы длинных числительных и родственных слов (сравнение по началу слова).
	// У «пятьдесят…восемьдесят» именительный падеж и сочетательная форма пишутся
	// по-разному, поэтому в списке обе.
	numeralPrefixes = []string{
		"процент", "тысяч", "миллион", "миллиард", "полтор", "половин", "сотн", "дюжин",
		"одиннадцат", "двенадцат", "тринадцат", "четырнадцат", "пятнадцат", "шестнадцат", "семнадцат", "восемнадцат", "девятнадцат",
		"двадцат", "тридцат", "сорок",
		"пятьдесят", "пятидесят", "шестьдесят", "шестидесят", "семьдесят", "семидесят", "восемьдесят", "восьмидесят",
		"девяност",
	}
	// Основы слов направления (ё заменяется на е, сравнение по началу слова).
	upStems   = []string{"вырос", "выраст", "рост", "растут", "растет", "увелич", "подорож", "скач", "больше", "повыс", "взлет", "появил"}
	downStems = []string{"снизил", "сниж", "упал", "упад", "падени", "падает", "сократ", "сокращ", "уменьш", "меньше", "дешевл", "спад", "провал", "прекрат", "исчез"}
)

// adviceStems — основы совета и призыва к действиям. Ответ модели, в котором слово начинается с
// любой из них, отклоняется (RejectAdvice) у любой фразы: инструкция модели запрещает советы, но
// валидатор ловил их только по запретам одной фразы. Основы взяты из случаев на живом API
// (aliceai-llm, 2026-10-15):
//   - «немедленн», «действий» — «…при нынешних расходах — ситуация требует немедленных действий»
//     в ответе «запас хода: critical» (валидатор его принимал; в корпусе принятых ответов этой
//     фразы, 29 ответов, он единственный с этими основами);
//   - «требуется» — «Требуется срочное урегулирование задолженности/ситуации» в принятых ответах
//     «просрочено» (корпус замера 2026-10-15) и «требуется срочное решение» в обоих принятых
//     ответах «запас хода: меньше суток»;
//   - «рекоменд» — назван в перечне ТЗ («Технические хвосты»); наблюдённого случая нет, в корпусах
//     принятых ответов совпадений тоже нет.
//
// Не взяты: «срочн» (тон alarm требует акцента на срочности, «срочно» модель вправе написать),
// «нужно» (есть в шаблоне фразы срока: «К этой дате нужно заплатить»), «необходимо» (совпало бы
// с «необходимость»), «следует» (совпало бы с «из отчёта следует»).
var adviceStems = []string{"требуется", "немедленн", "действий", "рекоменд"}

// AdviceStems возвращает основы совета и призыва к действиям (копия): их же использует проверка текста чата, чтобы список был один.
func AdviceStems() []string { return append([]string(nil), adviceStems...) }

// noMoreWindow — сколько слов после «не» или «нет» просматривается на стоп-основы
// (noMoreStopStems) у фразы с Phrase.AllowNoMore. ТЗ («Технические хвосты», пункт про основу
// «больше» в upStems) требует не считать «больше» словом направления в оборотах «больше не
// фиксируются» и «расходов больше нет». Окно и стоп-основы — защита поверх этого требования, в
// самом ТЗ их нет: основа убывания внутри окна («больше не снижаются») возвращает слову «больше»
// смысл роста, и исключение не действует. Окно короткое сознательно: слова самой фразы («статья
// исчезла», «месяцем ранее было») не должны блокировать правило.
const noMoreWindow = 2

// noMoreStopStems — основы убывания, при которых «больше не» / «больше нет» остаётся словом
// направления «вверх». Это downStems без «прекрат», «исчез» (слова самой фразы «статья исчезла») и
// «падает» плюс «пада» и «убыва»: «падают» и «убывают» ни одним списком направления не ловятся.
// Отдельный список, а не вывод из downStems: так каждая основа проверяема по отдельности, а слово,
// добавленное в downStems позже, не расширяет его молча (TestNoMoreStopStemsCoverTheDownStems).
var noMoreStopStems = []string{
	"снизил", "сниж", "упал", "упад", "падени", "пада", "сократ", "сокращ",
	"уменьш", "меньше", "дешевл", "спад", "провал", "убыва",
}

func setOf(words ...string) map[string]bool {
	m := make(map[string]bool, len(words))
	for _, w := range words {
		m[strings.ReplaceAll(w, "ё", "е")] = true
	}
	return m
}

// words — слова текста в нижнем регистре, ё заменена на е.
func words(s string) []string {
	f := strings.FieldsFunc(strings.ToLower(s), func(r rune) bool { return !unicode.IsLetter(r) })
	for i, w := range f {
		f[i] = strings.ReplaceAll(w, "ё", "е")
	}
	return f
}

func hasPrefixAny(w string, prefixes []string) bool {
	for _, p := range prefixes {
		if strings.HasPrefix(w, strings.ReplaceAll(p, "ё", "е")) {
			return true
		}
	}
	return false
}

// dropAllowedNoMore убирает из слов ответа те вхождения «больше», которые разрешены у фразы с
// Phrase.AllowNoMore и направлением «вниз»: слово начинается с основы «больше», следующее слово
// точно «не» или «нет», и среди noMoreWindow слов после этого «не» / «нет» нет ни одного на
// стоп-основу (noMoreStopStems). Слов после «не» / «нет» может быть меньше окна или не быть вовсе:
// «больше не» в конце текста разрешено. Плейсхолдеры в слова не попадают (ValidateOutput заменяет
// их пробелом), поэтому не считаются словом окна и не разрывают пару. Остальные основы направления
// исключение не затрагивает. У остальных фраз слова возвращаются без изменений.
func dropAllowedNoMore(ws []string, p Phrase) []string {
	if !p.AllowNoMore || p.Meaning.Direction != DirectionDown {
		return ws
	}
	out := make([]string, 0, len(ws))
	for i, w := range ws {
		if hasPrefixAny(w, []string{"больше"}) && i+1 < len(ws) && (ws[i+1] == "не" || ws[i+1] == "нет") {
			end := i + 2 + noMoreWindow
			if end > len(ws) {
				end = len(ws)
			}
			stop := false
			for j := i + 2; j < end; j++ {
				if hasPrefixAny(ws[j], noMoreStopStems) {
					stop = true
					break
				}
			}
			if !stop {
				continue
			}
		}
		out = append(out, w)
	}
	return out
}

// ValidateOutput проверяет ответ LLM и возвращает его текст с плейсхолдерами
// (подставляет значения вызывающий код). Любое нарушение — Rejection, и вызывающий
// код берёт шаблон.
func ValidateOutput(out string, p Phrase) (string, error) {
	text := strings.TrimSpace(out)
	if text == "" {
		return "", RejectEmpty
	}

	// Плейсхолдеры: только из набора шаблона, скобки сбалансированы.
	allowed := map[string]bool{}
	for _, ph := range placeholdersIn(p.Template) {
		allowed[ph] = true
	}
	present := map[string]bool{}
	for _, tok := range placeholderRe.FindAllString(text, -1) {
		if !allowed[tok] {
			return "", RejectUnknownPlaceholder
		}
		present[tok] = true
	}
	// Дальше проверяется только то, что написала LLM, без самих плейсхолдеров (они
	// пишутся латиницей).
	body := placeholderRe.ReplaceAllString(text, " ")
	if strings.ContainsAny(body, "{}") {
		return "", RejectUnbalanced
	}

	// Одна строка, без разметки, ссылок, кавычек, валют и процентов.
	lower := strings.ToLower(body)
	if strings.Contains(lower, "http") || strings.Contains(lower, "www.") || strings.Contains(lower, "://") {
		return "", RejectForbiddenChars
	}
	for _, r := range body {
		if unicode.IsControl(r) || unicode.IsSymbol(r) || strings.ContainsRune("*#<>[]`_|~\"«»„“”'%/\\", r) {
			return "", RejectForbiddenChars
		}
	}
	for _, r := range body {
		if unicode.IsDigit(r) {
			return "", RejectDigits
		}
	}
	for _, r := range body {
		if unicode.Is(unicode.Latin, r) {
			return "", RejectLatin
		}
	}
	for _, w := range words(body) {
		if numeralWords[w] || hasPrefixAny(w, numeralPrefixes) {
			return "", RejectNumeral
		}
	}

	// Направление: слова противоположного смысла недопустимы.
	var opposite []string
	switch p.Meaning.Direction {
	case DirectionUp:
		opposite = downStems
	case DirectionDown:
		opposite = upStems
	}
	// Разрешённые «больше не» / «больше нет» убираются только здесь; запреты, совет, якоря, повторы
	// и длина работают по исходному тексту.
	for _, w := range dropAllowedNoMore(words(body), p) {
		if hasPrefixAny(w, opposite) {
			return "", RejectDirection
		}
	}

	// Обязательные обороты: из каждой группы нужна хотя бы одна основа слова.
	// Ищем в тексте вместе с плейсхолдерами: для «к {prevMonth}» важен сам плейсхолдер
	// после предлога. Нормализуются обе стороны, поэтому якорь можно записать как в шаблоне.
	normalized := normalizeForAnchors(text)
	for _, stem := range p.Forbidden {
		if containsStem(normalized, normalizeForAnchors(stem)) {
			return "", RejectForbiddenWord
		}
	}
	// Совет: общий список основ действует у любой фразы (после запретов фразы, до якорей).
	for _, stem := range adviceStems {
		if containsStem(normalized, normalizeForAnchors(stem)) {
			return "", RejectAdvice
		}
	}
	for _, group := range p.Anchors {
		found := false
		for _, stem := range group {
			if containsStem(normalized, normalizeForAnchors(stem)) {
				found = true
				break
			}
		}
		if !found {
			return "", RejectMissingAnchor
		}
	}

	for _, ph := range placeholdersIn(p.Template) {
		if !present[ph] {
			return "", RejectMissingPlaceholder
		}
	}
	// Повторы видны только после подстановки: «в {days} дней» — три слова, а читается
	// «в 35 дней дней» (единица уже внутри значения).
	if rej := checkRepeats(text, p.Values); rej != "" {
		return "", rej
	}
	if utf8.RuneCountInString(substitute(text, p.Values)) > maxCardRunes {
		return "", RejectTooLong
	}
	return text, nil
}

// normalizeForAnchors приводит текст к виду, в котором сравниваются основы:
// строчные буквы, «е» вместо «ё», любые пробелы (в том числе неразрывный) сведены
// к одному обычному.
func normalizeForAnchors(s string) string {
	s = strings.ReplaceAll(strings.ToLower(s), "ё", "е")
	return strings.Join(strings.Fields(s), " ")
}

// containsStem — основа или оборот встречается в тексте с начала слова (внутри
// слова не считается: «полн» не находится в «наполненный», «к {m}» не находится в
// «вк {m}»). Обе строки уже нормализованы.
func containsStem(text, stem string) bool {
	for from := 0; from < len(text); {
		i := strings.Index(text[from:], stem)
		if i < 0 {
			return false
		}
		i += from
		if i == 0 {
			return true
		}
		if prev, _ := utf8.DecodeLastRuneInString(text[:i]); !unicode.IsLetter(prev) {
			return true
		}
		_, width := utf8.DecodeRuneInString(text[i:])
		from = i + width
	}
	return false
}

// Source — откуда взят текст главного предложения.
type Source string

const (
	SourceTemplate Source = "template"
	SourceLLM      Source = "llm"
)

const phraseCacheMax = 512

// Narrator превращает результат Evaluate в тексты карточки. Формулировки LLM
// кэшируются по телу запроса: в нём нет ничего клиентского, поэтому одна и та же
// формулировка безопасно переиспользуется между клиентами.
type Narrator struct {
	formulator Formulator // nil — только шаблоны
	allowModel func(context.Context, uuid.UUID) bool

	mu    sync.Mutex
	cache map[[32]byte]string // проверенный текст с плейсхолдерами
}

// NewNarrator создаёт Narrator; f == nil — режим «только шаблоны».
func NewNarrator(f Formulator) *Narrator {
	return &Narrator{formulator: f, cache: map[[32]byte]string{}}
}

// NewConsentNarrator проверяет согласие перед использованием облачной формулировки, в том числе из кэша.
func NewConsentNarrator(f Formulator, check consent.Check) *Narrator {
	n := NewNarrator(f)
	n.allowModel = check.Allows
	return n
}

func (n *Narrator) modelAllowed(ctx context.Context, clientID uuid.UUID) bool {
	return n.allowModel == nil || n.allowModel(ctx, clientID)
}

func (n *Narrator) cacheGet(key [32]byte) (string, bool) {
	n.mu.Lock()
	defer n.mu.Unlock()
	v, ok := n.cache[key]
	return v, ok
}

func (n *Narrator) cachePut(key [32]byte, text string) {
	n.mu.Lock()
	defer n.mu.Unlock()
	if len(n.cache) >= phraseCacheMax {
		n.cache = map[[32]byte]string{} // простая граница размера: формулировки дёшево получить заново
	}
	n.cache[key] = text
}

// phrase выдаёт главное предложение: формулировку LLM, если она есть и прошла
// проверку, иначе шаблон. Сбой LLM не ошибка: ответ всё равно есть.
func (n *Narrator) phrase(ctx context.Context, p Phrase, clientID uuid.UUID) (string, Source) {
	if n.formulator == nil || p.TemplateOnly || !n.modelAllowed(ctx, clientID) {
		return p.Text(), SourceTemplate
	}
	req := BuildRequest(p.Meaning, p.Template, p.Anchors)
	key := sha256.Sum256([]byte(req.System + "\x00" + req.User))

	if cached, ok := n.cacheGet(key); ok {
		return substitute(cached, p.Values), SourceLLM
	}
	if !n.modelAllowed(ctx, clientID) {
		return p.Text(), SourceTemplate
	}
	out, err := n.formulator.Formulate(ctx, req)
	if err != nil {
		log.Printf("insights: LLM недоступна, берём шаблон: %v", err)
		return p.Text(), SourceTemplate
	}
	valid, err := ValidateOutput(out, p)
	if err != nil {
		log.Printf("insights: формулировка LLM отклонена (%v), берём шаблон", err)
		var rejection Rejection
		if errors.As(err, &rejection) {
			recordRejection(ctx, rejection)
		} else {
			recordRejection(ctx, rejectOther)
		}
		return p.Text(), SourceTemplate
	}
	n.cachePut(key, valid)
	return substitute(valid, p.Values), SourceLLM
}

// Variant — вариант оформления карточки на клиенте.
type Variant string

const (
	VariantAlert Variant = "alert" // есть отклонение
	VariantCalm  Variant = "calm"  // всё стабильно
	VariantInfo  Variant = "info"  // нет данных или не всё проверено
)

// CardText — тексты карточки «Обзора».
type CardText struct {
	Status  Status
	Variant Variant
	// Rule и Tone — правило выбранного флага и тон его формулировки; пусты, когда
	// флага нет. Клиент выбирает по ним оформление, текст не разбирая.
	Rule   Rule
	Tone   Tone
	Main   string // главное предложение
	Source Source
	Notes  []string // что не учтено, оговорка прогноза, оговорки правил
	Others []string // остальные флаги: тексты по шаблонам и их оговорки (OtherText), без LLM
}

// Card собирает тексты карточки. LLM участвует только в главном предложении
// карточки с флагом; всё остальное пишет код.
func (n *Narrator) Card(ctx context.Context, ev Evaluation) CardText {
	return n.CardForClient(ctx, uuid.Nil, ev)
}

// CardForClient собирает карточку для клиента из запроса.
func (n *Narrator) CardForClient(ctx context.Context, clientID uuid.UUID, ev Evaluation) CardText {
	card := CardText{Status: ev.Status(), Source: SourceTemplate}
	switch card.Status {
	case StatusFlag:
		card.Variant = VariantAlert
		phrase := PhraseFor(*ev.Chosen)
		card.Rule, card.Tone = ev.Chosen.Rule, phrase.Meaning.Tone
		card.Main, card.Source = n.phrase(ctx, phrase, clientID)
		card.Notes = append(card.Notes, FlagNotes(*ev.Chosen)...)
	case StatusAllClear:
		card.Variant = VariantCalm
		card.Main = StatusText(ev)
	default:
		card.Variant = VariantInfo
		card.Main = StatusText(ev)
	}
	for _, c := range ev.Caveats {
		card.Notes = append(card.Notes, CaveatLines(c)...)
	}
	for _, f := range ev.Others {
		card.Others = append(card.Others, OtherText(f))
	}
	return card
}

// unitFamilies — единицы, которые могут стоять внутри значения плейсхолдера
// («35 дней», «185 тыс. ₽», «33%», «4 месяца», «2 года»). Основы сравниваются с началом
// слова. Семейства не смешиваются: после «35 дней» запрещены только слова про дни, а не
// про месяцы или деньги.
var unitFamilies = [][]string{
	{"дн", "день", "суток"},
	{"руб", "₽", "тыс", "млн", "миллион", "копе"},
	{"процент", "%"},
	{"месяц"},
	{"год", "лет"},
}

// repeatToken — слово текста после подстановки. value — номер значения, из которого оно
// пришло (0 — слово написала модель); breaks — после слова знак препинания или тире,
// поэтому следующее слово не считается соседним.
type repeatToken struct {
	word   string
	value  int
	breaks bool
}

// tokenizeForRepeats режет текст модели на слова, подставляя значения плейсхолдеров как
// их собственные слова. Токен без букв и цифр (тире) только разрывает соседство.
func tokenizeForRepeats(text string, values map[string]string) (tokens []repeatToken, valueWords map[int][]string) {
	valueWords = map[int][]string{}
	add := func(raw string, value int) {
		// «33%» и «185 тыс. ₽» читаются как отдельные слова «33», «%» и «₽».
		raw = strings.NewReplacer("%", " %", "₽", " ₽").Replace(raw)
		for _, field := range strings.Fields(raw) {
			word := strings.ToLower(strings.TrimFunc(field, func(r rune) bool {
				return !unicode.IsLetter(r) && !unicode.IsDigit(r) && r != '₽' && r != '%'
			}))
			word = strings.ReplaceAll(word, "ё", "е")
			trailing, _ := utf8.DecodeLastRuneInString(field)
			breaks := strings.ContainsRune(",.;:!?…—–-", trailing)
			if word == "" {
				if len(tokens) > 0 {
					tokens[len(tokens)-1].breaks = true
				}
				continue
			}
			tokens = append(tokens, repeatToken{word: word, value: value, breaks: breaks})
			if value != 0 {
				valueWords[value] = append(valueWords[value], word)
			}
		}
	}
	next, last := 0, 0
	for _, loc := range placeholderRe.FindAllStringIndex(text, -1) {
		add(text[last:loc[0]], 0)
		next++
		add(values[text[loc[0]:loc[1]]], next)
		last = loc[1]
	}
	add(text[last:], 0)
	return tokens, valueWords
}

// checkRepeats находит два вида ошибки после подстановки значений: то же слово подряд
// (stutter) и слово той же единицы сразу после значения, в котором единица уже есть
// (doubled_unit: «35 дней» и дальше «дней», «дня»; «185 тыс. ₽» и дальше «рублей»).
func checkRepeats(text string, values map[string]string) Rejection {
	tokens, valueWords := tokenizeForRepeats(text, values)
	for i := 1; i < len(tokens); i++ {
		prev, cur := tokens[i-1], tokens[i]
		if prev.breaks {
			continue
		}
		if prev.word == cur.word && !(prev.value != 0 && prev.value == cur.value) {
			return RejectStutter
		}
		if prev.value != 0 && cur.value == 0 && sameUnit(valueWords[prev.value], cur.word) {
			return RejectDoubledUnit
		}
	}
	return ""
}

// sameUnit — слово word из того же семейства единиц, что и любое слово значения.
func sameUnit(valueWords []string, word string) bool {
	for _, family := range unitFamilies {
		if !startsWithAny(word, family) {
			continue
		}
		for _, vw := range valueWords {
			if startsWithAny(vw, family) {
				return true
			}
		}
	}
	return false
}

func startsWithAny(word string, stems []string) bool {
	for _, stem := range stems {
		if strings.HasPrefix(word, stem) {
			return true
		}
	}
	return false
}
