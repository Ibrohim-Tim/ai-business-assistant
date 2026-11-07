package insights

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log"
	"os"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"
	"unicode"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

func txContainsDigit(s string) bool {
	for _, r := range s {
		if unicode.IsDigit(r) {
			return true
		}
	}
	return false
}

// txPhrase — формулировка из набора txFlags по названию случая.
func txPhrase(t *testing.T, name string) Phrase {
	t.Helper()
	for _, c := range txFlags(txIdentity) {
		if c.name == name {
			return PhraseFor(c.flag)
		}
	}
	t.Fatalf("нет случая %q", name)
	return Phrase{}
}

// txFormulator — подставная модель: помнит запросы и отдаёт заданный ответ.
type txFormulator struct {
	mu   sync.Mutex
	out  string
	err  error
	reqs []LLMRequest
	ctxs []context.Context
}

func (f *txFormulator) Formulate(ctx context.Context, req LLMRequest) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.reqs = append(f.reqs, req)
	f.ctxs = append(f.ctxs, ctx)
	return f.out, f.err
}

func (f *txFormulator) calls() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.reqs)
}

// txCaptureLog перехватывает лог на время теста.
func txCaptureLog(t *testing.T) *bytes.Buffer {
	t.Helper()
	var buf bytes.Buffer
	log.SetOutput(&buf)
	t.Cleanup(func() { log.SetOutput(os.Stderr) })
	return &buf
}

// --- запрос: в LLM не уходит ничего клиентского ---

func TestSystemPromptHasNoDigits(t *testing.T) {
	if txContainsDigit(systemPrompt) {
		t.Errorf("в системной инструкции есть цифры: %q", systemPrompt)
	}
}

// Граница данных клиента: ни имён, ни значений плейсхолдеров, ни одной цифры.
// Имена в тесте — слова-метки из одних букв, чтобы их нельзя было спутать с цифрами.
func TestRequestContainsNothingFromTheClient(t *testing.T) {
	rename := func(s string) string {
		switch s {
		case "ООО «СтройАльянс»", "ИП Крылов А.В.":
			return "Яблонеград"
		}
		return "Грушевка"
	}
	allowedKeys := map[string]bool{"rule": true, "tier": true, "tone": true, "category_kind": true, "direction": true, "finding": true, "debt": true,
		"new": true, "gone": true, "partial": true, "base": true, "keep": true, "must_include": true}

	for _, c := range txFlags(rename) {
		p := PhraseFor(c.flag)
		req := BuildRequest(p.Meaning, p.Template, p.Anchors)
		all := req.System + "\n" + req.User

		if txContainsDigit(all) {
			t.Errorf("%s: в запросе есть цифра: %s", c.name, req.User)
		}
		for _, name := range []string{"Яблонеград", "Грушевка"} {
			if strings.Contains(all, name) {
				t.Errorf("%s: в запросе имя %q: %s", c.name, name, req.User)
			}
		}
		for ph, v := range p.Values {
			if strings.Contains(all, v) {
				t.Errorf("%s: в запросе значение %s = %q", c.name, ph, v)
			}
		}

		var body map[string]any
		if err := json.Unmarshal([]byte(req.User), &body); err != nil {
			t.Fatalf("%s: запрос не разбирается: %v", c.name, err)
		}
		for k := range body {
			if !allowedKeys[k] {
				t.Errorf("%s: неожиданное поле %q в запросе", c.name, k)
			}
		}
		kind, hasKind := body["category_kind"].(string)
		if isCategory := c.flag.Rule == RuleCategoryChange; hasKind != isCategory {
			t.Errorf("%s: category_kind есть=%v, ожидалось %v", c.name, hasKind, isCategory)
		} else if isCategory && kindOrOther(format.Kind(kind)) != format.Kind(kind) {
			t.Errorf("%s: вид %q вне закрытого списка", c.name, kind)
		}
		if body["base"] != p.Template {
			t.Errorf("%s: base %v, ожидался шаблон", c.name, body["base"])
		}
		keep, ok := body["keep"].([]any)
		if !ok || len(keep) != len(placeholdersIn(p.Template)) {
			t.Errorf("%s: keep %v, ожидались плейсхолдеры шаблона", c.name, body["keep"])
		}
	}
}

// Запрос зависит только от смысла и шаблона: у клиентов с одинаковым смыслом он
// одинаков, поэтому ключ кэша формулировок не содержит ничего клиентского.
func TestRequestIsTheSameForTheSameMeaning(t *testing.T) {
	a := NewFlag(RuleReceivableOverdue, TierOver60, "Первый", 1, ReceivableOverdueFacts{AmountKopecks: rub(640_000), MaxDaysOverdue: 62})
	b := NewFlag(RuleReceivableOverdue, TierOver60, "Второй", 9, ReceivableOverdueFacts{AmountKopecks: rub(12_000), MaxDaysOverdue: 91})
	pa, pb := PhraseFor(a), PhraseFor(b)
	if !reflect.DeepEqual(BuildRequest(pa.Meaning, pa.Template, pa.Anchors), BuildRequest(pb.Meaning, pb.Template, pb.Anchors)) {
		t.Error("у клиентов с одинаковым смыслом запросы разные")
	}
	other := PhraseFor(NewFlag(RuleReceivableOverdue, TierOver30, "Второй", 9, ReceivableOverdueFacts{}))
	if reflect.DeepEqual(BuildRequest(pa.Meaning, pa.Template, pa.Anchors), BuildRequest(other.Meaning, other.Template, other.Anchors)) {
		t.Error("разный смысл дал одинаковые запросы")
	}
}

func TestRequestCategoryKind(t *testing.T) {
	body := func(m Meaning) map[string]any {
		var b map[string]any
		if err := json.Unmarshal([]byte(BuildRequest(m, "x", nil).User), &b); err != nil {
			t.Fatal(err)
		}
		return b
	}
	if got := body(Meaning{Rule: RuleCategoryChange, CategoryKind: "bogus"})["category_kind"]; got != "other" {
		t.Errorf("неизвестный вид: %v, ожидалось other", got)
	}
	if got := body(Meaning{Rule: RuleCategoryChange, CategoryKind: format.KindRent})["category_kind"]; got != "rent" {
		t.Errorf("известный вид: %v", got)
	}
	if _, ok := body(Meaning{Rule: RuleRunway})["category_kind"]; ok {
		t.Error("вид категории у правила без категории")
	}
}

// --- проверка ответа LLM ---

func TestValidateOutputAccepts(t *testing.T) {
	p := txPhrase(t, "дебитор больше 60 дней")
	for _, out := range []string{
		"{counterparty} не платит уже {days}: набежало {amount} просрочки.",
		"  {counterparty} не платит, срок оплаты вышел {days} назад: {amount} просрочки.  ",
		"Дебитор {counterparty} не платит давно — {days}, долг {amount}.",
		"{counterparty}, не платит: {days}, {amount}",
		// слова, которые похожи на числительные, но ими не являются
		"{counterparty} не платит {days}: статья, стоимость, состояние, сотрудник, семье, десятки, рубеж, копировать, {amount}.",
		// без направления у правила слова роста и снижения допустимы
		"{counterparty} не платит {days}, долг {amount} то растёт, то снижается.",
	} {
		text, err := ValidateOutput(out, p)
		if err != nil || text != strings.TrimSpace(out) {
			t.Errorf("ответ %q: ожидался принят, есть %q, %v", out, text, err)
		}
	}
}

func TestValidateOutputRejects(t *testing.T) {
	p := txPhrase(t, "дебитор больше 60 дней")
	long := PhraseFor(NewFlag(RuleReceivableOverdue, TierOver60, strings.Repeat("а", 400), 1, ReceivableOverdueFacts{AmountKopecks: rub(1), MaxDaysOverdue: 62}))
	cases := []struct {
		name string
		out  string
		p    Phrase
		want Rejection
	}{
		{"пусто", "   ", p, RejectEmpty},
		{"чужой плейсхолдер", "{counterparty} {days} {amount} {secret}", p, RejectUnknownPlaceholder},
		{"плейсхолдер другого шаблона", "{counterparty} {days} {amount} {change}", p, RejectUnknownPlaceholder},
		{"незакрытая скобка", "{counterparty} {days} {amount} {", p, RejectUnbalanced},
		{"лишняя скобка", "{counterparty} {days} {amount} }", p, RejectUnbalanced},
		{"перенос строки", "{counterparty} {days}\n{amount}", p, RejectForbiddenChars},
		{"разметка", "**{counterparty}** {days} {amount}", p, RejectForbiddenChars},
		{"кавычки", "«{counterparty}» {days} {amount}", p, RejectForbiddenChars},
		{"процент", "{counterparty} {days} {amount} %", p, RejectForbiddenChars},
		{"знак рубля", "{counterparty} {days} {amount} ₽", p, RejectForbiddenChars},
		{"ссылка", "{counterparty} {days} {amount} см. http://example", p, RejectForbiddenChars},
		{"цифры", "{counterparty} не платит 62 дня {days} {amount}", p, RejectDigits},
		{"латиница", "{counterparty} debt {days} {amount}", p, RejectLatin},
		{"нет плейсхолдера", "{counterparty} не платит {days}", p, RejectMissingPlaceholder},
		{"слишком длинно", "{counterparty} не платит {days}, это {amount}", long, RejectTooLong},
	}
	for _, c := range cases {
		text, err := ValidateOutput(c.out, c.p)
		if err != c.want || text != "" {
			t.Errorf("%s: %q → %q, %v; ожидалось %v", c.name, c.out, text, err, c.want)
		}
	}
}

// Числительные и валютные слова: частые формы, обе формы «пятьдесят…восемьдесят»,
// 11–19, регистр и ё.
func TestValidateOutputRejectsNumerals(t *testing.T) {
	p := txPhrase(t, "дебитор больше 60 дней")
	for _, w := range []string{
		"семьдесят", "пятьдесят", "шестьдесят", "восемьдесят", "Семьдесят", "СЕМЬДЕСЯТ",
		"пятидесяти", "шестидесяти", "семидесяти", "восьмидесяти",
		"двадцать", "тридцати", "сорок", "девяносто", "сотни",
		"одиннадцать", "двенадцать", "тринадцать", "четырнадцать", "пятнадцать",
		"шестнадцать", "семнадцать", "восемнадцать", "девятнадцать",
		"один", "два", "три", "пять", "десять", "сто", "двести", "трёх", "четырёх", "двумя", "десятью",
		"процентов", "тысячи", "миллион", "миллиарда", "полтора", "половина",
		"вдвое", "втрое", "дважды", "рублей", "тыс", "млн",
	} {
		out := "{counterparty} не платит почти " + w + " {days} {amount}"
		if _, err := ValidateOutput(out, p); err != RejectNumeral {
			t.Errorf("слово %q: ожидался отказ numeral, есть %v", w, err)
		}
	}
}

// Охрана направления: слова противоположного смысла не проходят.
func TestValidateOutputDirectionGuard(t *testing.T) {
	up := txPhrase(t, "категория: рост")
	down := txPhrase(t, "категория: снижение")
	tail := " {category}, {change}, {amount}, {previous} месяцем ранее,"

	for _, w := range []string{"снизились", "упали", "сократились", "уменьшились", "стало меньше", "спад", "прекратились", "исчезли", "падение"} {
		if _, err := ValidateOutput("Расходы по статье"+tail+" "+w, up); err != RejectDirection {
			t.Errorf("рост + %q: ожидался отказ direction, есть %v", w, err)
		}
	}
	for _, w := range []string{"выросли", "увеличились", "подорожали", "рост", "скачок", "стало больше", "повысились", "появилась"} {
		if _, err := ValidateOutput("Расходы по статье"+tail+" "+w, down); err != RejectDirection {
			t.Errorf("снижение + %q: ожидался отказ direction, есть %v", w, err)
		}
	}
	if _, err := ValidateOutput("Расходы по статье"+tail+" подросли", up); err != nil {
		t.Errorf("рост + «подросли»: %v", err)
	}
	if _, err := ValidateOutput("Расходы по статье"+tail+" снизились", down); err != nil {
		t.Errorf("снижение + «снизились»: %v", err)
	}
}

// Плейсхолдеры пишутся латиницей, но проверка латиницы их не видит.
func TestValidateOutputIgnoresPlaceholderNamesForLatin(t *testing.T) {
	p := txPhrase(t, "категория: рост")
	if _, err := ValidateOutput("Расходы по статье {category} выросли на {change}: {amount} против {previous} месяцем ранее.", p); err != nil {
		t.Errorf("плейсхолдеры приняты как латиница: %v", err)
	}
}

// --- рассказчик, кэш и тексты карточки ---

func txEvalWith(chosen *Flag, others ...Flag) Evaluation {
	asOf := evD15
	return Evaluation{AsOf: &asOf, Chosen: chosen, Others: others}
}

func txRecv(name string, days int, kop int64) Flag {
	return NewFlag(RuleReceivableOverdue, TierOver60, name, kop, ReceivableOverdueFacts{AmountKopecks: kop, MaxDaysOverdue: days, InvoicesCount: 1})
}

const txValidRephrase = "{counterparty} не платит уже {days}, а это {amount} просрочки."

func TestNarratorWithoutFormulatorUsesTemplates(t *testing.T) {
	f := txRecv("ООО «Тест»", 62, rub(640_000))
	card := NewNarrator(nil).Card(context.Background(), txEvalWith(&f))
	if txNorm(card.Main) != "Дебитор ООО «Тест» не платит уже 62 дня — просрочено 640 тыс. ₽." || card.Source != SourceTemplate ||
		card.Status != StatusFlag || card.Variant != VariantAlert {
		t.Errorf("без LLM: %+v", card)
	}
}

func TestNarratorUsesValidatedRephrase(t *testing.T) {
	fm := &txFormulator{out: txValidRephrase}
	f := txRecv("ООО «Тест»", 62, rub(640_000))
	type ctxKey struct{}
	ctx := context.WithValue(context.Background(), ctxKey{}, "marker")

	card := NewNarrator(fm).Card(ctx, txEvalWith(&f))
	if txNorm(card.Main) != "ООО «Тест» не платит уже 62 дня, а это 640 тыс. ₽ просрочки." || card.Source != SourceLLM {
		t.Errorf("формулировка LLM: %+v", card)
	}
	p := PhraseFor(f)
	if fm.calls() != 1 || !reflect.DeepEqual(fm.reqs[0], BuildRequest(p.Meaning, p.Template, p.Anchors)) {
		t.Errorf("запрос к LLM: %+v", fm.reqs)
	}
	if fm.ctxs[0].Value(ctxKey{}) != "marker" {
		t.Error("контекст вызывающего не дошёл до модели")
	}
}

// Отказ валидатора: шаблон, а в лог идёт только причина, не текст ответа.
func TestNarratorFallsBackAndLogsOnlyTheReason(t *testing.T) {
	buf := txCaptureLog(t)
	secret := "Секретныйтекст 12345 {counterparty} {days} {amount}"
	fm := &txFormulator{out: secret}
	f := txRecv("ООО «Тест»", 62, rub(640_000))

	card := NewNarrator(fm).Card(context.Background(), txEvalWith(&f))
	if card.Source != SourceTemplate || txNorm(card.Main) != "Дебитор ООО «Тест» не платит уже 62 дня — просрочено 640 тыс. ₽." {
		t.Errorf("отказ валидатора: %+v", card)
	}
	out := buf.String()
	if !strings.Contains(out, string(RejectDigits)) || strings.Contains(out, "Секретныйтекст") || strings.Contains(out, "12345") {
		t.Errorf("лог должен содержать только причину: %q", out)
	}
}

func TestNarratorFallsBackWhenTheModelFails(t *testing.T) {
	buf := txCaptureLog(t)
	fm := &txFormulator{err: errors.New("таймаут шлюза")}
	f := txRecv("ООО «Тест»", 62, rub(640_000))
	n := NewNarrator(fm)

	for i := 1; i <= 2; i++ {
		card := n.Card(context.Background(), txEvalWith(&f))
		if card.Source != SourceTemplate || card.Main == "" {
			t.Errorf("сбой модели: %+v", card)
		}
		if fm.calls() != i {
			t.Errorf("сбой не должен кэшироваться: вызовов %d после %d карточек", fm.calls(), i)
		}
	}
	if !strings.Contains(buf.String(), "таймаут шлюза") {
		t.Errorf("в логе нет причины сбоя: %q", buf.String())
	}
}

// Формулировка кэшируется по смыслу: у второго клиента та же фраза, но с его
// именем и суммами, и модель вызывается один раз. Отказ валидатора не кэшируется.
func TestNarratorCachesByMeaningNotByClient(t *testing.T) {
	fm := &txFormulator{out: txValidRephrase}
	n := NewNarrator(fm)
	first := txRecv("Первый", 62, rub(640_000))
	second := txRecv("Второй", 91, rub(12_000))

	c1 := n.Card(context.Background(), txEvalWith(&first))
	c2 := n.Card(context.Background(), txEvalWith(&second))
	if fm.calls() != 1 {
		t.Errorf("вызовов модели %d, ожидался один", fm.calls())
	}
	if c1.Source != SourceLLM || c2.Source != SourceLLM {
		t.Errorf("источники %s и %s", c1.Source, c2.Source)
	}
	if got := txNorm(c2.Main); got != "Второй не платит уже 91 день, а это 12 тыс. ₽ просрочки." {
		t.Errorf("текст второго клиента: %q", got)
	}
	if strings.Contains(c2.Main, "Первый") || strings.Contains(txNorm(c2.Main), "62") || strings.Contains(txNorm(c2.Main), "640") {
		t.Errorf("в тексте второго клиента данные первого: %q", c2.Main)
	}

	// Невалидный ответ не попадает в кэш: после исправления модель зовут снова.
	fm2 := &txFormulator{out: "{counterparty} не платит 62 дня {days} {amount}"}
	n2 := NewNarrator(fm2)
	log.SetOutput(&bytes.Buffer{})
	t.Cleanup(func() { log.SetOutput(os.Stderr) })
	n2.Card(context.Background(), txEvalWith(&first))
	fm2.out = txValidRephrase
	if card := n2.Card(context.Background(), txEvalWith(&first)); card.Source != SourceLLM || fm2.calls() != 2 {
		t.Errorf("после невалидного ответа: источник %s, вызовов %d", card.Source, fm2.calls())
	}
	n2.Card(context.Background(), txEvalWith(&first))
	if fm2.calls() != 2 {
		t.Errorf("валидный ответ должен кэшироваться: вызовов %d", fm2.calls())
	}
}

func TestNarratorCacheIsBounded(t *testing.T) {
	n := NewNarrator(nil)
	for i := 0; i < phraseCacheMax*2; i++ {
		n.cachePut([32]byte{byte(i), byte(i >> 8)}, "x")
	}
	n.mu.Lock()
	size := len(n.cache)
	n.mu.Unlock()
	if size == 0 || size > phraseCacheMax {
		t.Errorf("размер кэша %d, должен быть от 1 до %d", size, phraseCacheMax)
	}
}

func TestNarratorIsSafeForConcurrentUse(t *testing.T) {
	fm := &txFormulator{out: txValidRephrase}
	n := NewNarrator(fm)
	f := txRecv("ООО «Тест»", 62, rub(640_000))
	ev := txEvalWith(&f)

	var wg sync.WaitGroup
	results := make([]string, 16)
	for i := range results {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			results[i] = n.Card(context.Background(), ev).Main
		}(i)
	}
	wg.Wait()
	for _, r := range results {
		if r != results[0] {
			t.Fatalf("параллельные вызовы дали разные тексты: %q и %q", r, results[0])
		}
	}
}

// Что дописывает код и что остаётся без LLM.
func TestCardAssembly(t *testing.T) {
	fm := &txFormulator{out: txValidRephrase}
	n := NewNarrator(fm)
	ctx := context.Background()
	cashGap := txFlagByName(t, "разрыв даже при оплате дебиторами")
	seasonal := txFlagByName(t, "сезонный спад, один год")
	other := txFlagByName(t, "прибыль падает")
	caveat := Caveat{Rule: RuleReceivableOverdue, Kind: CaveatUndatedReceivables, Facts: UndatedReceivablesFacts{AmountKopecks: rub(200_000)}}

	// Флаг кассового разрыва: «что не учтено», затем оговорки; остальные флаги по шаблонам.
	ev := txEvalWith(&cashGap, other)
	ev.Caveats = []Caveat{caveat}
	card := n.Card(ctx, ev)
	if card.Variant != VariantAlert || len(card.Notes) != 2 || card.Notes[0] != ScopeNote(cashGap) || !strings.Contains(txNorm(card.Notes[1]), "200 тыс. ₽") {
		t.Errorf("карточка кассового разрыва: %+v", card)
	}
	if card.Rule != RuleCashGap || card.Tone != ToneAlarm {
		t.Errorf("правило и тон карточки: %q и %q, ожидались cash_gap_30d и alarm", card.Rule, card.Tone)
	}
	if want := []string{PhraseFor(other).Text()}; !reflect.DeepEqual(card.Others, want) {
		t.Errorf("остальные флаги %q, ожидалось %q", card.Others, want)
	}
	// К LLM ушёл один запрос, на главный флаг; остальные флаги модель не видела.
	if fm.calls() != 1 {
		t.Errorf("запросов к модели %d, ожидался один", fm.calls())
	}

	// Прогнозный флаг: оговорка прогноза дописывается кодом.
	card = n.Card(ctx, txEvalWith(&seasonal))
	if len(card.Notes) != 1 || card.Notes[0] != ForecastNote(seasonal) {
		t.Errorf("карточка прогноза: %+v", card)
	}
	if card.Rule != RuleSeasonalOutlook || card.Tone != ToneForecast {
		t.Errorf("правило и тон прогноза: %q и %q", card.Rule, card.Tone)
	}

	// Без флага LLM не участвует вовсе; оговорки показываются и здесь.
	before := fm.calls()
	asOf := evD15
	calm := Evaluation{AsOf: &asOf, Caveats: []Caveat{caveat}}
	card = n.Card(ctx, calm)
	if card.Status != StatusAllClear || card.Variant != VariantCalm || card.Main != "Всё стабильно: ничего тревожного не найдено." || len(card.Notes) != 1 {
		t.Errorf("всё стабильно: %+v", card)
	}
	if card.Rule != "" || card.Tone != "" {
		t.Errorf("без флага правило и тон пусты: %q и %q", card.Rule, card.Tone)
	}
	card = n.Card(ctx, Evaluation{AsOf: &asOf, NotEvaluated: []Rule{RuleRunway}})
	if card.Status != StatusInconclusive || card.Variant != VariantInfo || !strings.Contains(card.Main, "запас хода") {
		t.Errorf("не всё проверено: %+v", card)
	}
	card = n.Card(ctx, Evaluation{})
	if card.Status != StatusNoData || card.Variant != VariantInfo || len(card.Notes) != 0 || len(card.Others) != 0 {
		t.Errorf("нет данных: %+v", card)
	}
	if fm.calls() != before {
		t.Errorf("карточки без флага вызвали модель: %d вызовов после %d", fm.calls(), before)
	}
}

func txFlagByName(t *testing.T, name string) Flag {
	t.Helper()
	for _, c := range txFlags(txIdentity) {
		if c.name == name {
			return c.flag
		}
	}
	t.Fatalf("нет случая %q", name)
	return Flag{}
}

// Сквозной сценарий на настоящем демо-датасете: Evaluate, затем тексты. Запрос
// к модели строится из реальных данных, и в нём нет ни имён, ни чисел.
func TestCardOnDemoDataset(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatalf("запись демо-датасета: %v", err)
	}
	var client models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&client).Error; err != nil {
		t.Fatalf("демо-клиент не найден: %v", err)
	}
	ev, err := Evaluate(context.Background(), &reports.Service{DB: db}, client.ID)
	if err != nil {
		t.Fatal(err)
	}

	// Режим «только шаблоны».
	card := NewNarrator(nil).Card(context.Background(), ev)
	if txNorm(card.Main) != "Дебитор ООО «СтройАльянс» не платит уже 62 дня — просрочено 640 тыс. ₽." ||
		card.Variant != VariantAlert || card.Source != SourceTemplate {
		t.Errorf("карточка демо: %+v", card)
	}
	var notes []string
	for _, n := range card.Notes {
		notes = append(notes, txNorm(n))
	}
	if want := []string{"В расчёт кассового разрыва не вошли: 1 срок платежа без известной суммы."}; !reflect.DeepEqual(notes, want) {
		t.Errorf("пояснения демо: %q", notes)
	}
	var others []string
	for _, o := range card.Others {
		others = append(others, txNorm(o))
	}
	wantOthers := []string{
		"Дебитор ИП Крылов А.В. задерживает оплату: 35 дней просрочки, 185 тыс. ₽.",
		"Прибыль снижается 4 месяца подряд: с 432 тыс. ₽ в апреле до 343 тыс. ₽ в августе.",
		"Денег на счёте хватит примерно на 21 день при нынешних расходах. Расчёт по средним расходам за последние 3 месяца; поступления и выплаты собственнику не учтены.",
		"Расходы по статье «Аренда» уже 240 тыс. ₽ — на 33% больше, чем за весь прошлый месяц (180 тыс. ₽).",
	}
	if !reflect.DeepEqual(others, wantOthers) {
		t.Errorf("остальные флаги демо:\n got  %q\n want %q", others, wantOthers)
	}

	// С моделью: запрос из реальных данных не содержит ни имён контрагентов, ни цифр.
	fm := &txFormulator{out: txValidRephrase}
	card = NewNarrator(fm).Card(context.Background(), ev)
	if card.Source != SourceLLM || txNorm(card.Main) != "ООО «СтройАльянс» не платит уже 62 дня, а это 640 тыс. ₽ просрочки." {
		t.Errorf("карточка демо с моделью: %+v", card)
	}
	if fm.calls() != 1 {
		t.Fatalf("запросов к модели %d", fm.calls())
	}
	all := fm.reqs[0].System + "\n" + fm.reqs[0].User
	for _, leak := range []string{"СтройАльянс", "Крылов", "Аренда", "Транспорт", "640", "62", "₽"} {
		if strings.Contains(all, leak) {
			t.Errorf("в запросе к модели утечка %q: %s", leak, fm.reqs[0].User)
		}
	}
	if txContainsDigit(all) {
		t.Errorf("в запросе к модели есть цифры: %s", fm.reqs[0].User)
	}
}

// Метки правил и уровней для LLM не содержат цифр ни у одной строки таблицы
// приоритетов: новое правило с числом в имени не должно молча вернуть цифру в запрос.
func TestLLMLabelsHaveNoDigits(t *testing.T) {
	for _, e := range priorityTable {
		for _, label := range []string{ruleLabel(e.rule), tierLabel(e.tier)} {
			if txContainsDigit(label) {
				t.Errorf("метка %q (правило %s, уровень %q) содержит цифру", label, e.rule, e.tier)
			}
		}
	}
	if ruleLabel(RuleCashGap) != "cash_gap" || tierLabel(TierOver60) != "very_late" || tierLabel(TierOver30) != "late" {
		t.Error("метки с цифрами не заменены")
	}
	if ruleLabel(RuleRunway) != "runway" || tierLabel(TierCritical) != "critical" || tierLabel(TierNone) != "" {
		t.Error("метки без цифр должны остаться как есть")
	}
}

// --- обязательные обороты (якоря) ---

// Фразы, где перефразировка уже меняла смысл или ломала грамматику; у остальных
// якорей нет. Якоря записаны как в шаблоне (с плейсхолдерами у месяцев).
var anchoredPhrases = map[string][][]string{
	"прибыль падает":                       {{"с {from} в {fromMonth}"}, {"до {to} в {toMonth}"}},
	"сезонный спад, один год":              {{"в {month}"}, {"к {prevMonth}"}},
	"сезонный спад, два года":              {{"в {month}"}, {"к {prevMonth}"}},
	"дебитор больше 60 дней":               {{"не плат", "не оплат", "не оплач"}},
	"разрыв даже при оплате дебиторами":    {{"даже если", "даже при"}},
	"категория: скачок, месяц не закончен": {{"полн"}},
	"категория: рост":                      {{"ранее", "назад", "прошл", "предыдущ"}},
	"категория: снижение":                  {{"ранее", "назад", "прошл", "предыдущ"}},
	"категория: рост, месяц не закончен":   {{"весь", "полн"}},
}

func TestAnchorsOnlyOnTheDangerousPhrases(t *testing.T) {
	for _, c := range txFlags(txIdentity) {
		p := PhraseFor(c.flag)
		want, anchored := anchoredPhrases[c.name]
		if anchored != (len(p.Anchors) > 0) || (anchored && !reflect.DeepEqual(p.Anchors, want)) {
			t.Errorf("%s: якоря %v, ожидались %v", c.name, p.Anchors, want)
		}
	}
}

// Настоящие примеры из живого прогона: ответ модели, у которого смысл съехал, не
// проходит; вариант с оборотом проходит.
func TestValidateOutputAnchorsOnRealModelAnswers(t *testing.T) {
	cases := []struct {
		name     string
		phrase   string
		drifted  string // ответ модели из прогона, смысл которого съехал
		accepted []string
	}{
		{
			"дебитор больше 60 дней", "дебитор больше 60 дней",
			"Дебитор {counterparty} просрочил платёж — задолженность накопилась за {days}, сумма: {amount}.",
			[]string{
				"Дебитор {counterparty} не платит уже {days}: просрочено {amount}.",
				"Дебитор {counterparty} не оплатил долг уже {days}, это {amount}.",
				"{counterparty} не оплачивает счёт {days}, сумма {amount}.",
			},
		},
		{
			"разрыв даже с дебиторами", "разрыв даже при оплате дебиторами",
			"При своевременной оплате дебиторами средств на покрытие платежей не хватит: остаток уйдёт в минус {date}, нехватка составит {shortfall}.",
			[]string{
				"Даже если дебиторы заплатят в срок, денег не хватит: остаток уйдёт в минус {date}, нехватка составит {shortfall}.",
				"Даже при своевременной оплате дебиторами денег не хватит: остаток уйдёт в минус {date}, нехватка {shortfall}.",
			},
		},
		{
			"скачок, месяц не закончен", "категория: скачок, месяц не закончен",
			"Расходы по статье {category} уже {amount} — резкий скачок по сравнению с прошлым месяцем ({previous}).",
			[]string{
				"Расходы по статье {category} уже {amount} — резкий скачок против полного прошлого месяца ({previous}).",
				"Расходы по статье {category} уже {amount}: скачок по сравнению с полным прошлым месяцем ({previous}).",
			},
		},
	}
	for _, c := range cases {
		p := txPhrase(t, c.phrase)
		if text, err := ValidateOutput(c.drifted, p); err != RejectMissingAnchor || text != "" {
			t.Errorf("%s: ответ со съехавшим смыслом: %q, %v; ожидался отказ missing_anchor", c.name, text, err)
		}
		for _, ok := range c.accepted {
			if _, err := ValidateOutput(ok, p); err != nil {
				t.Errorf("%s: ответ с оборотом %q отклонён: %v", c.name, ok, err)
			}
		}
	}
}

// Сравнение после нормализации: регистр, ё=е, неразрывный и двойной пробел.
func TestValidateOutputAnchorNormalization(t *testing.T) {
	nb := string(rune(0xA0))
	p := txPhrase(t, "разрыв даже при оплате дебиторами")
	for _, out := range []string{
		"ДАЖЕ ЕСЛИ дебиторы заплатят, не хватит: {date}, {shortfall}.",
		"Даже" + nb + "если дебиторы заплатят, не хватит: {date}, {shortfall}.",
		"Даже   если дебиторы заплатят, не хватит: {date}, {shortfall}.",
		"даже при оплате дебиторами не хватит: {date}, {shortfall}.",
	} {
		if _, err := ValidateOutput(out, p); err != nil {
			t.Errorf("ответ %q отклонён: %v", out, err)
		}
	}
	if got := normalizeForAnchors("  ЁЛКА" + nb + "Ёж \n  Ещё "); got != "елка еж еще" {
		t.Errorf("нормализация: %q", got)
	}

	// Основа считается с начала слова.
	for text, want := range map[string]bool{
		"полного месяца":  true,
		"за полный месяц": true,
		"наполненный":     false,
		"неполный":        false,
		"они не платят":   true,
		"он не платит":    true,
		"дне платит":      false, // «не плат» начинается внутри слова «дне»
	} {
		stem := "полн"
		if strings.Contains(text, "плат") {
			stem = "не плат"
		}
		if got := containsStem(text, stem); got != want {
			t.Errorf("containsStem(%q, %q) = %v, ожидалось %v", text, stem, got, want)
		}
	}
}

// Фразы без якорей по-прежнему принимают любую допустимую перефразировку.
func TestValidateOutputWithoutAnchorsIsUnchanged(t *testing.T) {
	p := txPhrase(t, "запас хода warning")
	if len(p.Anchors) != 0 {
		t.Fatalf("у запаса хода якорей быть не должно: %v", p.Anchors)
	}
	if _, err := ValidateOutput("При текущих расходах средств на счёте хватит {days}.", p); err != nil {
		t.Errorf("перефразировка без якорей отклонена: %v", err)
	}
}

// Якоря уходят в запрос, чтобы модель знала требование, и только они: у фраз без
// якорей поля нет.
func TestRequestCarriesTheAnchors(t *testing.T) {
	body := func(name string) map[string]any {
		p := txPhrase(t, name)
		var b map[string]any
		if err := json.Unmarshal([]byte(BuildRequest(p.Meaning, p.Template, p.Anchors).User), &b); err != nil {
			t.Fatal(err)
		}
		return b
	}
	got, ok := body("дебитор больше 60 дней")["must_include"].([]any)
	if !ok || len(got) != 1 || !reflect.DeepEqual(got[0], []any{"не плат", "не оплат", "не оплач"}) {
		t.Errorf("must_include у «не платит»: %v", body("дебитор больше 60 дней")["must_include"])
	}
	if _, present := body("запас хода warning")["must_include"]; present {
		t.Error("у фразы без якорей не должно быть поля must_include")
	}
	if !strings.Contains(systemPrompt, "must_include") {
		t.Error("системная инструкция не объясняет поле must_include")
	}
}

// Из КАЖДОЙ группы нужна хотя бы одна основа; одной группы из двух недостаточно.
func TestValidateOutputRequiresEveryAnchorGroup(t *testing.T) {
	p := Phrase{
		Template: "{amount}",
		Values:   map[string]string{"{amount}": "x"},
		Anchors:  [][]string{{"аа", "бб"}, {"вв"}},
	}
	for out, want := range map[string]error{
		"{amount} аа вв": nil,
		"{amount} бб вв": nil,
		"{amount} аа":    RejectMissingAnchor,
		"{amount} вв":    RejectMissingAnchor,
		"{amount} гг":    RejectMissingAnchor,
	} {
		if _, err := ValidateOutput(out, p); err != want {
			t.Errorf("ответ %q: %v, ожидалось %v", out, err, want)
		}
	}
}

// В лог причина попадает строкой, поэтому её значение закреплено: оно не должно
// совпадать с другой причиной и должно быть читаемым.
func TestRejectionReasonsAreDistinctStrings(t *testing.T) {
	all := []Rejection{
		RejectEmpty, RejectUnbalanced, RejectUnknownPlaceholder, RejectForbiddenChars, RejectDigits,
		RejectLatin, RejectNumeral, RejectDirection, RejectMissingAnchor, RejectMissingPlaceholder, RejectTooLong,
	}
	seen := map[string]bool{}
	for _, r := range all {
		if seen[string(r)] {
			t.Errorf("причина %q повторяется", r)
		}
		seen[string(r)] = true
	}
	if string(RejectMissingAnchor) != "missing_anchor" {
		t.Errorf("причина отсутствующего оборота: %q", RejectMissingAnchor)
	}
}

// Narrator при отказе по якорю берёт шаблон, а в лог пишет причину, не текст ответа.
func TestNarratorLogsTheAnchorReasonOnly(t *testing.T) {
	buf := txCaptureLog(t)
	drifted := "Дебитор {counterparty} просрочил платёж — задолженность накопилась за {days}, сумма: {amount}."
	fm := &txFormulator{out: drifted}
	f := txRecv("ООО «Тест»", 62, rub(640_000))

	card := NewNarrator(fm).Card(context.Background(), txEvalWith(&f))
	if card.Source != SourceTemplate || !strings.Contains(txNorm(card.Main), "не платит уже 62 дня") {
		t.Errorf("при съехавшем смысле ожидался шаблон: %+v", card)
	}
	out := buf.String()
	if !strings.Contains(out, "missing_anchor") || strings.Contains(out, "просрочил платёж") || strings.Contains(out, "накопилась") {
		t.Errorf("лог: %q", out)
	}
}

// Пары «предлог + плейсхолдер» у месяцев: настоящий ответ модели из прогона (№17),
// где «к {prevMonth}» заменили на «по сравнению с {prevMonth}», отклоняется.
func TestValidateOutputMonthPairAnchors(t *testing.T) {
	nb := string(rune(0xA0))
	seasonal := txPhrase(t, "сезонный спад, один год")
	driftedReal := "В следующем месяце возможен сезонный спад выручки — в {month} прошлого года она снизилась по сравнению с {prevMonth} на {change}."
	if text, err := ValidateOutput(driftedReal, seasonal); err != RejectMissingAnchor || text != "" {
		t.Fatalf("ответ из прогона (№17): %q, %v; ожидался отказ missing_anchor", text, err)
	}

	for _, out := range []string{
		"В следующем месяце возможен сезонный спад выручки: в {month} прошлого года она упала на {change} к {prevMonth}.",
		"Возможен сезонный спад выручки — В {month} прошлого года она снизилась на {change} К {prevMonth}.",
		"Возможен сезонный спад выручки — в" + nb + "{month} прошлого года она снизилась на {change} к" + nb + "{prevMonth}.",
		"Возможен сезонный спад выручки — в   {month} прошлого года она снизилась на {change} к    {prevMonth}.",
	} {
		if _, err := ValidateOutput(out, seasonal); err != nil {
			t.Errorf("допустимый ответ %q отклонён: %v", out, err)
		}
	}

	for name, out := range map[string]string{
		"нет предлога перед месяцем":   "Возможен сезонный спад выручки — {month} прошлого года она упала на {change} к {prevMonth}.",
		"другой предлог перед месяцем": "Возможен сезонный спад выручки — на {month} прошлого года она упала на {change} к {prevMonth}.",
		"предлог внутри слова":         "Возможен сезонный спад выручки — в {month} прошлого года она упала на {change} вк {prevMonth}.",
		"плейсхолдеры порознь":         "Возможен сезонный спад выручки: {month}, {prevMonth}, {change}.",
		"предлог после плейсхолдера":   "Возможен сезонный спад выручки — {month} в прошлого года она упала на {change} {prevMonth} к.",
	} {
		if _, err := ValidateOutput(out, seasonal); err != RejectMissingAnchor {
			t.Errorf("%s: ответ %q: %v, ожидался missing_anchor", name, out, err)
		}
	}

	// Профит: «в {fromMonth}» и «в {toMonth}».
	profit := txPhrase(t, "прибыль падает")
	for _, out := range []string{
		"Прибыль снижается {months} подряд, с {from} в {fromMonth} до {to} в {toMonth}.",
		"Прибыль снижается {months} подряд: С {from} В" + nb + "{fromMonth} ДО {to} В {toMonth}.",
	} {
		if _, err := ValidateOutput(out, profit); err != nil {
			t.Errorf("допустимый ответ %q отклонён: %v", out, err)
		}
	}
	for name, out := range map[string]string{
		"месяц начала с другим предлогом": "Прибыль снижается {months} подряд: с {from} с {fromMonth} до {to} в {toMonth}.",
		"месяц конца с другим предлогом":  "Прибыль снижается {months} подряд: с {from} в {fromMonth} до {to} по {toMonth}.",
		"оба предлога потеряны":           "Прибыль снижается {months} подряд: {fromMonth} — {from}, {toMonth} — {to}.",
		// Все обороты на месте, но суммы привязаны не к своим месяцам.
		"месяцы поменяны местами": "Прибыль снижается {months} подряд: с {from} в {toMonth} до {to} в {fromMonth}.",
		// Направление перевёрнуто: «с конца до начала».
		"направление перевёрнуто": "Прибыль снижается {months} подряд: с {to} в {toMonth} до {from} в {fromMonth}.",
		"суммы перепутаны":        "Прибыль снижается {months} подряд: с {to} в {fromMonth} до {from} в {toMonth}.",
	} {
		if _, err := ValidateOutput(out, profit); err != RejectMissingAnchor {
			t.Errorf("%s: ответ %q: %v, ожидался missing_anchor", name, out, err)
		}
	}
}

// Якорь можно записать в любом регистре: нормализуются обе стороны, в том числе
// плейсхолдеры внутри якоря.
func TestAnchorsAreNormalizedAtComparison(t *testing.T) {
	p := Phrase{
		Template: "{m}", Values: map[string]string{"{m}": "x"},
		Anchors: [][]string{{"НЕ ПЛАТ", "Ёлка"}, {"К {M}"}},
	}
	for out, want := range map[string]error{
		"не платит к {m}":  nil,
		"Не Платит К {m}":  nil,
		"ёлка к {m}":       nil,
		"Елка К {m}":       nil,
		"не платит {m}":    RejectMissingAnchor, // нет «к {m}»
		"к {m} платит":     RejectMissingAnchor, // нет первой группы
		"не платит вк {m}": RejectMissingAnchor, // «к» внутри слова
	} {
		if _, err := ValidateOutput(out, p); err != want {
			t.Errorf("ответ %q: %v, ожидалось %v", out, err, want)
		}
	}
}

// В запрос якоря уходят в исходном виде, как в шаблоне (с регистром плейсхолдеров), а
// не нормализованными.
func TestRequestCarriesPairAnchorsAsInTheTemplate(t *testing.T) {
	p := txPhrase(t, "сезонный спад, один год")
	var body struct {
		MustInclude [][]string `json:"must_include"`
	}
	if err := json.Unmarshal([]byte(BuildRequest(p.Meaning, p.Template, p.Anchors).User), &body); err != nil {
		t.Fatal(err)
	}
	if want := [][]string{{"в {month}"}, {"к {prevMonth}"}}; !reflect.DeepEqual(body.MustInclude, want) {
		t.Errorf("must_include %v, ожидалось %v", body.MustInclude, want)
	}
	// Плейсхолдеры якоря существуют в шаблоне, иначе якорь не мог бы совпасть.
	for _, c := range txFlags(txIdentity) {
		p := PhraseFor(c.flag)
		for _, group := range p.Anchors {
			for _, stem := range group {
				for _, ph := range placeholdersIn(stem) {
					if !strings.Contains(p.Template, ph) {
						t.Errorf("%s: в якоре %q плейсхолдер %s, которого нет в шаблоне", c.name, stem, ph)
					}
				}
			}
		}
	}
}

// --- фразы только по шаблону (TemplateOnly) ---

// Фразы карточки, для которых замер на живом API показал, что модель стабильно ломает
// плейсхолдер, повторяет единицу («35 дней дней») или читается неоднозначно; у остальных
// признака нет. «Категория: рост, месяц не закончен» попала сюда по прочтению принятого
// ответа сквозного прогона 2026-10-31 («по полной статье»), а не по замеру.
var templateOnlyPhrases = map[string]bool{
	"запас хода warning":                 true,
	"сезонный спад, один год":            true,
	"сезонный спад, два года":            true,
	"прибыль падает":                     true,
	"дебитор больше 30 дней":             true,
	"запас хода меньше суток":            true,
	"категория: исчезла":                 true,
	"категория: рост, месяц не закончен": true,
}

func TestTemplateOnlyIsSetOnlyOnTheMeasuredPhrases(t *testing.T) {
	seen := 0
	for _, c := range txFlags(txIdentity) {
		got := PhraseFor(c.flag).TemplateOnly
		if want := templateOnlyPhrases[c.name]; got != want {
			t.Errorf("%s: TemplateOnly = %v, ожидалось %v", c.name, got, want)
		}
		if got {
			seen++
		}
	}
	if seen != len(templateOnlyPhrases) {
		t.Errorf("признак стоит у %d фраз, ожидалось %d: названия случаев разошлись с набором txFlags", seen, len(templateOnlyPhrases))
	}
}

// Для таких фраз модель не вызывается ни разу, а карточка равна шаблону; для
// остальных (контроль) вызывается, и ответ модели принимается.
func TestTemplateOnlyPhrasesNeverCallTheModel(t *testing.T) {
	for _, c := range txFlags(txIdentity) {
		if !templateOnlyPhrases[c.name] {
			continue
		}
		fm := &txFormulator{out: "ответ, который не должен быть использован {days}"}
		flag := c.flag
		card := NewNarrator(fm).Card(context.Background(), txEvalWith(&flag))

		if fm.calls() != 0 {
			t.Errorf("%s: модель вызвана %d раз, ожидалось 0", c.name, fm.calls())
		}
		if card.Source != SourceTemplate || card.Main != PhraseFor(flag).Text() {
			t.Errorf("%s: карточка %q (%s), ожидался шаблон %q", c.name, card.Main, card.Source, PhraseFor(flag).Text())
		}
	}

	// Контроль: у фразы без признака модель вызывается, иначе тест выше ничего не доказывал бы.
	fm := &txFormulator{out: txValidRephrase}
	flag := txFlagByName(t, "дебитор больше 60 дней")
	card := NewNarrator(fm).Card(context.Background(), txEvalWith(&flag))
	if fm.calls() != 1 || card.Source != SourceLLM {
		t.Errorf("контроль: вызовов %d, источник %s; ожидались 1 и llm", fm.calls(), card.Source)
	}
}

// --- запрещённые обороты ---

func TestForbiddenWords(t *testing.T) {
	p := Phrase{
		Template: "Платежи контрагентам: {amount} {m}.", Values: map[string]string{"{amount}": "1 ₽", "{m}": "апрель"},
		Forbidden: []string{"Дебитор", "вам долж", "Ёлк", "к {m}"},
	}
	for _, bad := range []string{
		"Дебиторы просрочили платежи: {amount} {m}.", // регистр
		"ДЕБИТОР не платит: {amount} {m}.",           // регистр, начало слова
		"Платежи есть, вам долж ны {amount} {m}.",    // неразрывный пробел внутри оборота (долж ны) не склеивает слова
		"Вам  должны {amount} {m}.",                  // двойной пробел внутри оборота
		"Вам должны {amount} {m}.",                   // неразрывный пробел между словами
		"Ёлки просрочены: {amount} {m}.",
		"Елки просрочены: {amount} {m}.",       // ё и е равны с обеих сторон             // ё и е равны
		"Платежи к {m} выросли: {amount} {m}.", // оборот с плейсхолдером
	} {
		if _, err := ValidateOutput(bad, p); err != RejectForbiddenWord {
			t.Errorf("%q: причина %v, ожидалась forbidden_word", bad, err)
		}
	}
	for _, good := range []string{
		"Платежи недебиторские: {amount} {m}.", // основа внутри слова не считается
		"Платежи вк {m}: {amount} {m}.",        // оборот внутри слова не считается
		"Платежи контрагентам: {amount} {m}.",
	} {
		if _, err := ValidateOutput(good, p); err != nil {
			t.Errorf("%q отклонён: %v", good, err)
		}
	}
	if string(RejectForbiddenWord) != "forbidden_word" {
		t.Errorf("причина отказа %q", RejectForbiddenWord)
	}
}

// Запрещённое слово отклоняет раньше, чем нехватка якоря: это более серьёзный отказ,
// и в логе остаётся именно он.
func TestForbiddenWordComesBeforeMissingAnchor(t *testing.T) {
	p := Phrase{Template: "Платежи: {amount}.", Values: map[string]string{"{amount}": "1"},
		Anchors: [][]string{{"неделя"}}, Forbidden: []string{"дебитор"}}
	if _, err := ValidateOutput("Дебиторы: {amount}.", p); err != RejectForbiddenWord {
		t.Errorf("причина %v", err)
	}
	if _, err := ValidateOutput("Платежи: {amount}.", p); err != RejectMissingAnchor {
		t.Errorf("причина %v", err)
	}
}

// Признак стоит именно на уровне «больше 30 дней» одного правила: соседний уровень «больше
// 60 дней» формулируется моделью, как и раньше.
func TestOverdueTemplateOnlyIsPerTier(t *testing.T) {
	over30 := PhraseFor(txFlagByName(t, "дебитор больше 30 дней"))
	over60 := PhraseFor(txFlagByName(t, "дебитор больше 60 дней"))
	if !over30.TemplateOnly || over60.TemplateOnly {
		t.Errorf("TemplateOnly: уровень 30 = %v, уровень 60 = %v; ожидались true и false", over30.TemplateOnly, over60.TemplateOnly)
	}
	// Тот же дебитор, но другое правило (кассовый разрыв, запас хода) признак не получает.
	for _, name := range []string{"разрыв даже при оплате дебиторами", "разрыв без оплаты дебиторами", "запас хода critical"} {
		if PhraseFor(txFlagByName(t, name)).TemplateOnly {
			t.Errorf("%s: признак TemplateOnly не должен стоять", name)
		}
	}
}

// «Прибыль падает» и «сезонный спад» формулируются только шаблоном при любой длине серии и
// любом числе лет, а не только на тех значениях, что стоят в наборе txFlags.
func TestProfitAndSeasonalAreTemplateOnlyForAnyInput(t *testing.T) {
	for declines := 1; declines <= 12; declines++ {
		f := NewFlag(RuleProfitDecline, TierNone, "", 1, ProfitDeclineFacts{
			Declines: declines, FromMonth: "2026-01", ToMonth: "2026-08", FromKopecks: 43_229_000, ToKopecks: 34_304_800,
		})
		if !PhraseFor(f).TemplateOnly {
			t.Errorf("прибыль падает, серия %d: TemplateOnly = false", declines)
		}
	}
	for years := 1; years <= 5; years++ {
		var ys []SeasonalYear
		for i := 0; i < years; i++ {
			ys = append(ys, SeasonalYear{Year: 2025 - i, PreviousIncomeKopecks: 260_000_000, IncomeKopecks: 158_000_000, ChangeBps: -3923})
		}
		f := NewFlag(RuleSeasonalOutlook, TierNone, "", 3923, SeasonalOutlookFacts{TargetMonth: time.January, Years: ys})
		if !PhraseFor(f).TemplateOnly {
			t.Errorf("сезонный спад, лет %d: TemplateOnly = false", years)
		}
	}
}
