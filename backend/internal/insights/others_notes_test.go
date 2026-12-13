package insights

import (
	"context"
	"strings"
	"testing"
)

// Спецификация хвоста строк others записана здесь литералами, отдельно от кода: ожидание не строится через
// ScopeNote и ForecastNote, иначе потерянное правило осталось бы незамеченным.
const (
	tailCashGap = "Расчёт по прогнозу на 30 дней: известные долги и налоги, средние поступления за 28 дней, зарплата, аренда, коммунальные услуги и связь по среднему за три месяца; закупки сверх известных счетов, разовые расходы и сезонность не учтены."
	tailRunway  = "Расчёт по средним расходам за последние 3 месяца; поступления и выплаты собственнику не учтены."
	tailSeason1 = "Это прогноз по данным прошлого года, а не факт."
	tailSeason2 = "Это прогноз по данным за последние 2 года (спад был в каждом из них), а не факт."
)

// У каких формулировок в others есть хвост. Все остальные формулировки (дебитор, прибыль, статьи расходов,
// «остаток нулевой») идут в others ровно текстом шаблона.
var tailByCase = map[string]string{
	"разрыв и в ожидаемом сценарии":       tailCashGap,
	"разрыв только в осторожном сценарии": tailCashGap,
	"запас хода warning":                  tailRunway,
	"запас хода critical":                 tailRunway,
	"запас хода меньше суток":             tailRunway,
	"сезонный спад, один год":             tailSeason1,
	"сезонный спад, два года":             tailSeason2,
}

// Правила и уровни из таблицы приоритетов, у которых хвост есть: разрыв (оба уровня), запас хода (оба уровня),
// сезонный спад. У остальных пяти строк таблицы хвоста нет.
var tailKeys = map[priorityKey]bool{
	{RuleCashGap, TierGap}:          true,
	{RuleCashGap, TierGapCautious}:  true,
	{RuleRunway, TierCritical}:      true,
	{RuleRunway, TierWarning}:       true,
	{RuleSeasonalOutlook, TierNone}: true,
}

func TestOtherTextAppendsTheFlagNotesAfterTheTemplateText(t *testing.T) {
	cases := txFlags(txIdentity)
	seen := map[string]bool{}
	for _, c := range cases {
		seen[c.name] = true
		want := c.want
		if tail := tailByCase[c.name]; tail != "" {
			want += " " + tail
		}
		if got := txNorm(OtherText(c.flag)); got != want {
			t.Errorf("%s:\n got  %q\n want %q", c.name, got, want)
		}
	}
	for name := range tailByCase {
		if !seen[name] {
			t.Errorf("в таблице спецификации есть %q, а такого случая в txFlags нет", name)
		}
	}
}

// Хвост есть ровно у тех строк таблицы приоритетов, что названы в спецификации: новая строка без оговорки в
// списке или потерянная оговорка у старой делают тест красным.
func TestOtherTextTailExistsExactlyForTheSpecifiedPriorityKeys(t *testing.T) {
	covered := map[priorityKey]bool{}
	for _, c := range txFlags(txIdentity) {
		key := priorityKey{c.flag.Rule, c.flag.Tier}
		covered[key] = true
		hasTail := OtherText(c.flag) != PhraseFor(c.flag).Text()
		// «Остаток нулевой» — runway без хвоста (факт, а не расчёт): единственное исключение внутри ключа.
		want := tailKeys[key] && c.name != "остаток нулевой"
		if hasTail != want {
			t.Errorf("%s (%s/%q): хвост %v, ожидалось %v", c.name, key.rule, key.tier, hasTail, want)
		}
	}
	for _, e := range priorityTable {
		key := priorityKey{e.rule, e.tier}
		if !covered[key] {
			t.Errorf("строка таблицы приоритетов {%s, %q} не покрыта случаями txFlags", e.rule, e.tier)
		}
	}
	for key := range tailKeys {
		if _, ok := priorityIndex[key]; !ok {
			t.Errorf("в спецификации хвоста ключ {%s, %q} вне таблицы приоритетов", key.rule, key.tier)
		}
	}
}

// Карточка: хвост у остальных флагов, пояснения главной находки прежние (без дублей чужих оговорок), порядок
// остальных флагов прежний, а запрос к модели оговорок не содержит.
func TestCardOthersCarryTheirNotesAndTheModelNeverSeesThem(t *testing.T) {
	fm := &txFormulator{out: txValidRephrase}
	n := NewNarrator(fm)
	chosen := txFlagByName(t, "дебитор больше 60 дней")
	cashGap := txFlagByName(t, "разрыв только в осторожном сценарии")
	runway := txFlagByName(t, "запас хода warning")
	profit := txFlagByName(t, "прибыль падает")
	seasonal := txFlagByName(t, "сезонный спад, два года")

	card := n.Card(context.Background(), txEvalWith(&chosen, cashGap, runway, profit, seasonal))

	want := []string{
		"В осторожном сценарии возможен кассовый разрыв с 10 октября, до −1 219 518 ₽. В ожидаемом денег хватает. " + tailCashGap,
		"Денег на счёте хватит примерно на 21 день при нынешних расходах. " + tailRunway,
		"Прибыль снижается 4 месяца подряд: с 432 тыс. ₽ в апреле до 343 тыс. ₽ в августе.",
		"В следующем месяце возможен сезонный спад выручки: в январе она падала каждый год за последние 2 года, в среднем на 39% к декабрю. " + tailSeason2,
	}
	if len(card.Others) != len(want) {
		t.Fatalf("остальных флагов %d, ожидалось %d: %q", len(card.Others), len(want), card.Others)
	}
	for i := range want {
		if got := txNorm(card.Others[i]); got != want[i] {
			t.Errorf("остальной флаг %d:\n got  %q\n want %q", i, got, want[i])
		}
	}
	// Главная находка без собственных оговорок: чужие хвосты в её пояснения не попадают.
	if len(card.Notes) != 0 {
		t.Errorf("пояснения главной находки %q, ожидались пустые", card.Notes)
	}

	// Модель вызвана один раз, на главную находку, и ни слова оговорок не видела.
	if fm.calls() != 1 {
		t.Fatalf("запросов к модели %d, ожидался один", fm.calls())
	}
	request := fm.reqs[0].System + "\n" + fm.reqs[0].User
	for _, fragment := range []string{"Учтены только", "известные платежи (кредиторка", "Расчёт по средним", "поступления и выплаты", "прогноз по данным", "по данным за последние 2 года", "спад был в каждом из них"} {
		if strings.Contains(request, fragment) {
			t.Errorf("в запросе к модели есть фрагмент оговорки %q", fragment)
		}
	}
}

// Пояснения главной находки (разрыв, запас хода, сезонный спад) собирает тот же FlagNotes, порядок прежний.
func TestCardChosenNotesComeFromTheSameSourceInTheSameOrder(t *testing.T) {
	n := NewNarrator(nil)
	for name, tail := range map[string]string{
		"разрыв и в ожидаемом сценарии": tailCashGap,
		"запас хода critical":           tailRunway,
		"сезонный спад, один год":       tailSeason1,
	} {
		f := txFlagByName(t, name)
		card := n.Card(context.Background(), txEvalWith(&f))
		if len(card.Notes) != 1 || card.Notes[0] != tail {
			t.Errorf("%s: пояснения %q, ожидалось одно: %q", name, card.Notes, tail)
		}
	}
	// Флаги без оговорок не дают пояснений.
	for _, name := range []string{"дебитор больше 60 дней", "прибыль падает", "категория: рост", "остаток нулевой"} {
		f := txFlagByName(t, name)
		if card := n.Card(context.Background(), txEvalWith(&f)); len(card.Notes) != 0 {
			t.Errorf("%s: пояснения %q, ожидались пустые", name, card.Notes)
		}
	}
}

// Свойство, на котором держится эквивалентность мутанта OT3 (порядок оговорок в FlagNotes): у одного флага не бывает
// сразу оговорки «что не учтено» и оговорки прогноза. Появится правило с обеими: порядок надо будет решить и записать.
func TestNoFlagHasBothAScopeNoteAndAForecastNote(t *testing.T) {
	for _, c := range txFlags(txIdentity) {
		if ScopeNote(c.flag) != "" && ForecastNote(c.flag) != "" {
			t.Errorf("%s: у флага обе оговорки, порядок в FlagNotes стал наблюдаемым", c.name)
		}
		if n := len(FlagNotes(c.flag)); n > 1 {
			t.Errorf("%s: оговорок %d, ожидалось не больше одной", c.name, n)
		}
	}
}
