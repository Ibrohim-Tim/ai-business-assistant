package insights

import (
	"context"
	"reflect"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/format"
)

// txNorm заменяет неразрывный пробел обычным, чтобы ожидания читались глазами.
func txNorm(s string) string { return strings.ReplaceAll(s, string(rune(0xA0)), " ") }

type txCase struct {
	name string
	flag Flag
	want string // ожидаемый текст при демо-именах
}

// txFlags — по флагу на каждую формулировку. rename применяется к именам
// контрагентов и категорий: тест утечки подставляет вместо них слова-метки.
func txFlags(rename func(string) string) []txCase {
	bps := func(v int) *int { return &v }
	cashGap := func(tier Tier) Flag {
		return NewFlag(RuleCashGap, tier, "", rub(1_219_518), CashGapFacts{
			WindowDays: 30, FirstGapDate: plus(11), MinBalanceKopecks: -rub(1_219_518),
		})
	}
	runway := func(tier Tier, days int, balance int64) Flag {
		return NewFlag(RuleRunway, tier, "", -int64(days), RunwayFacts{Days: days, BalanceKopecks: balance, Months: 3})
	}
	category := func(tier Tier, name string, facts CategoryChangeFacts) Flag {
		return NewFlag(RuleCategoryChange, tier, rename(name), 1, facts)
	}
	seasonal := func(weight int64, years ...SeasonalYear) Flag {
		return NewFlag(RuleSeasonalOutlook, TierNone, "", weight, SeasonalOutlookFacts{TargetMonth: time.January, Years: years})
	}
	year := func(y, change int) SeasonalYear {
		return SeasonalYear{Year: y, PreviousIncomeKopecks: rub(2_600_000), IncomeKopecks: rub(1_580_000), ChangeBps: change}
	}

	return []txCase{
		{"дебитор больше 60 дней",
			NewFlag(RuleReceivableOverdue, TierOver60, rename("ООО «СтройАльянс»"), rub(640_000), ReceivableOverdueFacts{AmountKopecks: rub(640_000), MaxDaysOverdue: 62, InvoicesCount: 1}),
			"Дебитор ООО «СтройАльянс» не платит уже 62 дня — просрочено 640 тыс. ₽."},
		{"дебитор больше 30 дней",
			NewFlag(RuleReceivableOverdue, TierOver30, rename("ИП Крылов А.В."), rub(185_000), ReceivableOverdueFacts{AmountKopecks: rub(185_000), MaxDaysOverdue: 35, InvoicesCount: 1}),
			"Дебитор ИП Крылов А.В. задерживает оплату: 35 дней просрочки, 185 тыс. ₽."},
		{"разрыв даже при оплате дебиторами", cashGap(TierWithReceivables),
			"Даже если дебиторы заплатят в срок, денег на известные платежи не хватит: остаток уйдёт в минус 10 октября, нехватка составит 1,2 млн ₽."},
		{"разрыв без оплаты дебиторами", cashGap(TierWithoutReceivables),
			"Если дебиторы не заплатят, денег на известные платежи не хватит: остаток уйдёт в минус 10 октября, нехватка составит 1,2 млн ₽."},
		{"запас хода warning", runway(TierWarning, 21, 152_948_200),
			"Денег на счёте хватит примерно на 21 день при нынешних расходах."},
		{"запас хода critical", runway(TierCritical, 13, 13_000_000),
			"Денег на счёте хватит примерно на 13 дней при нынешних расходах — это критически мало."},
		{"запас хода меньше суток", runway(TierCritical, 0, 5_000),
			"Денег на счёте хватит меньше чем на день при нынешних расходах — это критически мало."},
		{"остаток нулевой", runway(TierCritical, 0, 0),
			"На счёте нет денег: остаток нулевой или отрицательный."},
		{"прибыль падает",
			NewFlag(RuleProfitDecline, TierNone, "", 8_924_200, ProfitDeclineFacts{Declines: 4, FromMonth: "2026-04", ToMonth: "2026-08", FromKopecks: 43_229_000, ToKopecks: 34_304_800}),
			"Прибыль снижается 4 месяца подряд: с 432 тыс. ₽ в апреле до 343 тыс. ₽ в августе."},
		{"категория: рост", category(TierChange, "Аренда", CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 24_000_000, PreviousKopecks: 18_000_000, ChangeBps: bps(3333)}),
			"Расходы по статье «Аренда» выросли на 33%: 240 тыс. ₽ против 180 тыс. ₽ месяцем ранее."},
		{"категория: рост, месяц не закончен", category(TierChange, "Аренда", CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 24_000_000, PreviousKopecks: 18_000_000, ChangeBps: bps(3333), Partial: true}),
			"Расходы по статье «Аренда» уже 240 тыс. ₽ — на 33% больше, чем за весь прошлый месяц (180 тыс. ₽)."},
		{"категория: снижение", category(TierChange, "Транспорт и логистика", CategoryChangeFacts{Kind: format.KindTransport, CurrentKopecks: 8_000_000, PreviousKopecks: 24_000_000, ChangeBps: bps(-6667)}),
			"Расходы по статье «Транспорт и логистика» снизились на 67%: 80 тыс. ₽ против 240 тыс. ₽ месяцем ранее."},
		{"категория: скачок", category(TierSpike, "Транспорт и логистика", CategoryChangeFacts{Kind: format.KindTransport, CurrentKopecks: 24_000_000, PreviousKopecks: 8_000_000, ChangeBps: bps(20000)}),
			"Расходы по статье «Транспорт и логистика» резко выросли: 240 тыс. ₽ против 80 тыс. ₽ месяцем ранее."},
		{"категория: скачок, месяц не закончен", category(TierSpike, "Аренда", CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 48_000_000, PreviousKopecks: 18_000_000, ChangeBps: bps(15000), Partial: true}),
			"Расходы по статье «Аренда» уже 480 тыс. ₽ — это резкий скачок против полного прошлого месяца (180 тыс. ₽)."},
		{"категория: новая", category(TierSpike, "Консалтинг", CategoryChangeFacts{Kind: format.KindOther, CurrentKopecks: 30_000_000, New: true}),
			"Появилась новая статья расходов «Консалтинг»: 300 тыс. ₽."},
		{"категория: исчезла", category(TierSpike, "Реклама", CategoryChangeFacts{Kind: format.KindMarketing, PreviousKopecks: 11_000_000, ChangeBps: bps(-10000), Gone: true}),
			"Расходы по статье «Реклама» прекратились: месяцем ранее было 110 тыс. ₽."},
		{"сезонный спад, один год", seasonal(3923, year(2025, -3923)),
			"В следующем месяце возможен сезонный спад выручки: в январе прошлого года она упала на 39% к декабрю."},
		{"сезонный спад, два года", seasonal(3884, year(2026, -3846), year(2025, -3923)),
			"В следующем месяце возможен сезонный спад выручки: в январе она падала каждый год за последние 2 года, в среднем на 39% к декабрю."},
	}
}

func txIdentity(s string) string { return s }

func txPanics(t *testing.T, name string, f func()) {
	t.Helper()
	defer func() {
		if recover() == nil {
			t.Errorf("%s: паники не было", name)
		}
	}()
	f()
}

// Тексты каждой формулировки на демо-значениях.
func TestPhraseTexts(t *testing.T) {
	for _, c := range txFlags(txIdentity) {
		if got := txNorm(PhraseFor(c.flag).Text()); got != c.want {
			t.Errorf("%s:\n got  %q\n want %q", c.name, got, c.want)
		}
	}
}

// Каждый шаблон проходит собственную проверку ответа LLM (иначе запасной текст
// и база для LLM противоречили бы валидатору), а шаблон и значения согласованы.
func TestEveryTemplatePassesOwnValidator(t *testing.T) {
	for _, c := range txFlags(txIdentity) {
		p := PhraseFor(c.flag)
		if _, err := ValidateOutput(p.Template, p); err != nil {
			t.Errorf("%s: шаблон %q не прошёл проверку: %v", c.name, p.Template, err)
		}
		inTemplate := map[string]bool{}
		for _, ph := range placeholdersIn(p.Template) {
			inTemplate[ph] = true
			if _, ok := p.Values[ph]; !ok {
				t.Errorf("%s: у плейсхолдера %s нет значения", c.name, ph)
			}
		}
		for ph := range p.Values {
			if !inTemplate[ph] {
				t.Errorf("%s: значение %s не нужно шаблону", c.name, ph)
			}
		}
	}
}

// Служебные слова живут в шаблоне, в значении только факт: ни одно значение не
// начинается с предлога или слова-связки.
func TestPlaceholderValuesAreBareFacts(t *testing.T) {
	forbiddenStart := []string{"примерно ", "меньше ", "в ", "на ", "к ", "с ", "до "}
	for _, c := range txFlags(txIdentity) {
		for ph, v := range PhraseFor(c.flag).Values {
			for _, bad := range forbiddenStart {
				if strings.HasPrefix(txNorm(v), bad) {
					t.Errorf("%s: значение %s = %q начинается со служебного слова %q", c.name, ph, v, bad)
				}
			}
		}
	}
}

func TestDirectionOfMeaning(t *testing.T) {
	want := map[string]Direction{
		"прибыль падает": DirectionDown, "категория: рост": DirectionUp, "категория: рост, месяц не закончен": DirectionUp,
		"категория: снижение": DirectionDown, "категория: скачок": DirectionUp, "категория: новая": DirectionUp,
		"категория: исчезла": DirectionDown, "сезонный спад, один год": DirectionDown,
		"дебитор больше 60 дней": "", "запас хода warning": "", "разрыв без оплаты дебиторами": "",
	}
	for _, c := range txFlags(txIdentity) {
		if w, ok := want[c.name]; ok {
			if got := PhraseFor(c.flag).Meaning.Direction; got != w {
				t.Errorf("%s: направление %q, ожидалось %q", c.name, got, w)
			}
		}
	}
}

// Запас хода при нулевом или отрицательном остатке — «На счёте нет денег»: расчёта по средним расходам нет, и оговорка
// про него не дописывается. При любом положительном остатке (в том числе копейке) она есть.
func TestRunwayScopeNoteIsAbsentForNonPositiveBalance(t *testing.T) {
	const scope = "Расчёт по средним расходам за последние 3 месяца; поступления и выплаты собственнику не учтены."
	for _, balance := range []int64{0, -1, -9_000_000} {
		f := NewFlag(RuleRunway, TierCritical, "", 0, RunwayFacts{Days: 0, BalanceKopecks: balance, Months: 3})
		if got := ScopeNote(f); got != "" {
			t.Errorf("остаток %d: оговорка %q, ожидалась пустая", balance, got)
		}
	}
	for _, balance := range []int64{1, 5_000, 152_948_200} {
		for _, tier := range []Tier{TierCritical, TierWarning} {
			f := NewFlag(RuleRunway, tier, "", -1, RunwayFacts{Days: 21, BalanceKopecks: balance, Months: 3})
			if got := ScopeNote(f); got != scope {
				t.Errorf("остаток %d, %s: оговорка %q, ожидалась %q", balance, tier, got, scope)
			}
		}
	}

	// Главная карточка с нулевым остатком идёт без оговорки расчёта, с положительным — с ней.
	n := NewNarrator(nil)
	zero := txFlagByName(t, "остаток нулевой")
	if card := n.Card(context.Background(), txEvalWith(&zero)); len(card.Notes) != 0 || card.Rule != RuleRunway {
		t.Errorf("карточка при нулевом остатке: правило %q, пояснения %q, ожидались runway и без пояснений", card.Rule, card.Notes)
	}
	positive := txFlagByName(t, "запас хода critical")
	if card := n.Card(context.Background(), txEvalWith(&positive)); len(card.Notes) != 1 || card.Notes[0] != scope {
		t.Errorf("карточка при положительном остатке: пояснения %q, ожидалось одно: %q", card.Notes, scope)
	}
}

func TestScopeForecastAndCaveatTexts(t *testing.T) {
	flags := map[string]Flag{}
	for _, c := range txFlags(txIdentity) {
		flags[c.name] = c.flag
	}
	for name, f := range flags {
		scope := ScopeNote(f) != ""
		// Спецификация отдельно от кода: оговорка есть у разрыва и у запаса хода, кроме нулевого остатка (там факт).
		wantScope := (f.Rule == RuleCashGap || f.Rule == RuleRunway) && name != "остаток нулевой"
		if scope != wantScope {
			t.Errorf("%s: оговорка «что не учтено» %v, ожидалось %v", name, scope, wantScope)
		}
		if note := ForecastNote(f); (note != "") != (f.Rule == RuleSeasonalOutlook) {
			t.Errorf("%s: оговорка прогноза %q", name, note)
		}
	}
	if got := txNorm(ForecastNote(flags["сезонный спад, один год"])); got != "Это прогноз по данным прошлого года, а не факт." {
		t.Errorf("прогноз, один год: %q", got)
	}
	if got := txNorm(ForecastNote(flags["сезонный спад, два года"])); got != "Это прогноз по данным за последние 2 года (спад был в каждом из них), а не факт." {
		t.Errorf("прогноз, два года: %q", got)
	}

	norm := func(lines []string) []string {
		var out []string
		for _, l := range lines {
			out = append(out, txNorm(l))
		}
		return out
	}
	got := norm(CaveatLines(Caveat{Rule: RuleReceivableOverdue, Kind: CaveatUndatedReceivables, Facts: UndatedReceivablesFacts{AmountKopecks: rub(200_000), TotalKopecks: rub(840_000)}}))
	if want := []string{"Долги без срока оплаты (200 тыс. ₽) в расчёт просрочки не входят."}; !reflect.DeepEqual(got, want) {
		t.Errorf("дебиторка без срока: %q", got)
	}
	cg := func(f IncompleteCashGapFacts) []string {
		return norm(CaveatLines(Caveat{Rule: RuleCashGap, Kind: CaveatIncompleteCashGapInputs, Facts: f}))
	}
	if got, want := cg(IncompleteCashGapFacts{UnknownAmountDeadlines: 1, UndatedPayablesCount: 2, UndatedPayablesKopecks: rub(150_000), UndatedReceivablesCount: 1, UndatedReceivablesKopecks: rub(70_000)}),
		[]string{
			"В расчёт кассового разрыва не вошли: 1 срок платежа без известной суммы.",
			"Кредиторка без срока оплаты (150 тыс. ₽) в расчёт не вошла.",
			"Дебиторка без срока оплаты (70 тыс. ₽) в расчёт не вошла.",
		}; !reflect.DeepEqual(got, want) {
		t.Errorf("пробелы кассового разрыва: %q", got)
	}
	for n, want := range map[int]string{2: "2 срока платежа", 5: "5 сроков платежей", 21: "21 срок платежа"} {
		if got := cg(IncompleteCashGapFacts{UnknownAmountDeadlines: n}); len(got) != 1 || !strings.Contains(got[0], want) {
			t.Errorf("%d сроков: %q, ожидалось «%s»", n, got, want)
		}
	}
	if got := cg(IncompleteCashGapFacts{}); len(got) != 0 {
		t.Errorf("без пробелов строк быть не должно: %q", got)
	}
	txPanics(t, "неизвестная оговорка", func() { CaveatLines(Caveat{Rule: RuleCashGap, Kind: "no_such_kind"}) })
}

func TestStatusTexts(t *testing.T) {
	asOf := evD15
	cases := []struct {
		name string
		ev   Evaluation
		want string
	}{
		{"нет данных", Evaluation{}, "Данных пока нет: синхронизация ещё не прошла."},
		{"всё стабильно", Evaluation{AsOf: &asOf}, "Всё стабильно: ничего тревожного не найдено."},
		{"прогнозное правило не блокирует", Evaluation{AsOf: &asOf, NotEvaluated: []Rule{RuleSeasonalOutlook}}, "Всё стабильно: ничего тревожного не найдено."},
		{"не всё проверено", Evaluation{AsOf: &asOf, NotEvaluated: []Rule{RuleRunway, RuleProfitDecline, RuleSeasonalOutlook}},
			"Из проверенного ничего тревожного не найдено. Не проверялось: запас хода, динамика прибыли."},
	}
	for _, c := range cases {
		if got := StatusText(c.ev); got != c.want {
			t.Errorf("%s: %q, ожидалось %q", c.name, got, c.want)
		}
	}
	chosen := NewFlag(RuleProfitDecline, TierNone, "", 1, ProfitDeclineFacts{FromMonth: "2026-04", ToMonth: "2026-08"})
	if got := StatusText(Evaluation{AsOf: &asOf, Chosen: &chosen}); got != "" {
		t.Errorf("при флаге текст статуса пуст, есть %q", got)
	}
}

// Ошибки программирования: паника, а не молчаливо кривой текст.
func TestTextPanicsOnProgrammingErrors(t *testing.T) {
	txPanics(t, "неизвестное правило", func() { PhraseFor(Flag{Rule: "no_such_rule"}) })
	txPanics(t, "не те факты", func() { PhraseFor(Flag{Rule: RuleRunway, Tier: TierWarning, Facts: ProfitDeclineFacts{}}) })
	txPanics(t, "нет значения плейсхолдера", func() { substitute("{a} и {b}", map[string]string{"{a}": "x"}) })
	txPanics(t, "нечитаемый ключ месяца", func() { monthOfKey("мусор") })
}

// Вид категории: неизвестное сводится к безопасному other.
func TestCategoryKindFallsBackToOther(t *testing.T) {
	if got := format.CategoryKind("Нечто совершенно непонятное"); got != format.KindOther {
		t.Errorf("классификатор для неизвестной категории вернул %q, ожидалось other", got)
	}
	for _, k := range format.AllKinds {
		if kindOrOther(k) != k {
			t.Errorf("известный вид %q изменён", k)
		}
	}
	for _, bad := range []format.Kind{"", "bogus", "Rent"} {
		if got := kindOrOther(bad); got != format.KindOther {
			t.Errorf("kindOrOther(%q) = %q, ожидалось other", bad, got)
		}
	}
}

// Флаг с неизвестным видом категории даёт смысл с безопасным other, а не со
// значением из флага.
func TestPhraseNormalizesCategoryKind(t *testing.T) {
	bps := 3333
	f := NewFlag(RuleCategoryChange, TierChange, "Аренда", 1, CategoryChangeFacts{
		Kind: "bogus", CurrentKopecks: 24_000_000, PreviousKopecks: 18_000_000, ChangeBps: &bps,
	})
	if got := PhraseFor(f).Meaning.CategoryKind; got != format.KindOther {
		t.Errorf("вид в смысле %q, ожидалось other", got)
	}
}

// Предлог связан с месяцем неразрывным пробелом: «в» и «к» не остаются в конце
// строки. Обычного пробела перед месяцем в готовом тексте нет, а ответ модели с
// обычными пробелами по-прежнему проходит проверку.
func TestMonthPrepositionsAreBoundToTheMonth(t *testing.T) {
	nb := string(rune(0xA0))
	cases := map[string][]string{
		"прибыль падает":          {"в" + nb + "апреле", "в" + nb + "августе"},
		"сезонный спад, один год": {"в" + nb + "январе", "к" + nb + "декабрю"},
		"сезонный спад, два года": {"в" + nb + "январе", "к" + nb + "декабрю"},
	}
	checked := map[string]bool{}
	for _, c := range txFlags(txIdentity) {
		bound, ok := cases[c.name]
		if !ok {
			continue
		}
		checked[c.name] = true
		p := PhraseFor(c.flag)
		text := p.Text()
		for _, b := range bound {
			if !strings.Contains(text, b) {
				t.Errorf("%s: в тексте нет %q с неразрывным пробелом: %q", c.name, b, text)
			}
			if plain := strings.Replace(b, nb, " ", 1); strings.Contains(text, plain) {
				t.Errorf("%s: перед месяцем остался обычный пробел (%q): %q", c.name, plain, text)
			}
		}
		if _, err := ValidateOutput(txNorm(p.Template), p); err != nil {
			t.Errorf("%s: ответ с обычными пробелами не прошёл проверку: %v", c.name, err)
		}
		if _, err := ValidateOutput(p.Template, p); err != nil {
			t.Errorf("%s: шаблон с неразрывными пробелами не прошёл проверку: %v", c.name, err)
		}
	}
	// Если названия случаев разойдутся с набором txFlags, цикл молча пропустит их
	// и тест ничего не проверит: поэтому все три случая обязаны быть пройдены.
	for name := range cases {
		if !checked[name] {
			t.Errorf("случай %q не найден среди формулировок: тест его не проверил", name)
		}
	}
}
