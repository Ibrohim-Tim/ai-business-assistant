package insights

import (
	"strings"
	"testing"
)

// Спецификация правила «больше не / больше нет» выписана здесь отдельно от кода: тест,
// перебирающий список из кода, не заметил бы потерянной основы.
//
// У фразы с AllowNoMore и направлением «вниз» слово «больше» не считается словом направления
// «вверх», если следующее слово — «не» или «нет» и в noMoreWindow словах после него нет стоп-основы
// (слов убывания: «больше не снижаются» — это перевёрнутый смысл). «прекрат» и «исчез» в стоп-основы
// не входят: это слова самой фразы «статья исчезла».
const wantNoMoreWindow = 2

var wantNoMoreStopStems = []string{
	"снизил", "сниж", "упал", "упад", "падени", "пада", "сократ", "сокращ",
	"уменьш", "меньше", "дешевл", "спад", "провал", "убыва",
}

// noMoreGone — синтетическая фраза с направлением «вниз» и включённым признаком, похожая на
// «статью исчезла» (те же два плейсхолдера). Правило проверяется на ней, чтобы якоря и запреты
// настоящей фразы не влияли на результат; настоящие фразы проверяются сквозными тестами
// (TestNoMoreEndToEndOnTheGonePhrase, TestNoMoreEndToEndOnTheDeclinePhrase), а место установки
// признака — TestAllowNoMoreIsSetOnlyOnTheGonePhrase.
func noMoreGone(t *testing.T) Phrase {
	t.Helper()
	return Phrase{
		Template:    "По статье {category} расходы месяцем ранее были {previous}.",
		Values:      map[string]string{"{category}": "«Реклама»", "{previous}": "11 000 ₽"},
		Meaning:     Meaning{Direction: DirectionDown},
		AllowNoMore: true,
	}
}

func TestNoMoreSpecificationMatchesTheCode(t *testing.T) {
	if got := noMoreWindow; got != wantNoMoreWindow {
		t.Errorf("окно %d слов, в спецификации %d", got, wantNoMoreWindow)
	}
	have := map[string]bool{}
	for _, stem := range noMoreStopStems {
		have[stem] = true
	}
	want := map[string]bool{}
	for _, stem := range wantNoMoreStopStems {
		want[stem] = true
		if !have[stem] {
			t.Errorf("нет стоп-основы %q", stem)
		}
	}
	for _, stem := range noMoreStopStems {
		if !want[stem] {
			t.Errorf("в коде лишняя стоп-основа %q, в спецификации её нет", stem)
		}
	}
}

// Страж от дрейфа: новое слово убывания в downStems не должно пройти мимо стоп-основ незаметно.
// Исключения: «прекрат» и «исчез» (слова самой фразы «статья исчезла») и «падает» (его покрывает
// «пада», которой нет в downStems: «падают» ни одним из списков направления не ловится).
// Этот тест сравнивает два списка из кода; спецификация литералом — в тесте выше.
func TestNoMoreStopStemsCoverTheDownStems(t *testing.T) {
	have := map[string]bool{}
	for _, stem := range noMoreStopStems {
		have[stem] = true
	}
	skip := map[string]bool{"прекрат": true, "исчез": true, "падает": true}
	for _, stem := range downStems {
		if !skip[stem] && !have[stem] {
			t.Errorf("основа убывания %q есть в downStems, но нет в noMoreStopStems", stem)
		}
	}
	for _, stem := range []string{"пада", "убыва"} {
		if !have[stem] {
			t.Errorf("нет стоп-основы %q (в downStems её нет)", stem)
		}
	}
}

// Проходят у фразы с AllowNoMore и направлением «вниз».
func TestNoMoreAllowsTheDisappearanceWording(t *testing.T) {
	p := noMoreGone(t)
	for _, text := range []string{
		"Расходы по статье {category} больше не фиксируются, месяцем ранее было {previous}.",
		"Расходов по статье {category} больше нет, месяцем ранее было {previous}.",
		"Больше нет расходов по статье {category}: месяцем ранее было {previous}.",
		"Расходы по статье {category} прекратились, больше не фиксируются: месяцем ранее было {previous}.",
		// «прекрат» и «исчез» в окне после «нет» не блокируют: это слова самой фразы
		"Расходов по статье {category} больше нет: они прекратились, месяцем ранее было {previous}.",
		"Расходов по статье {category} больше нет, статья исчезла, месяцем ранее было {previous}.",
	} {
		if _, err := ValidateOutput(text, p); err != nil {
			t.Errorf("%q отклонён: %v", text, err)
		}
	}
}

// Бракуются у неё же: после «не» или «нет» стоит слово убывания, и смысл перевёрнут.
func TestNoMoreStillRejectsAReversedMeaning(t *testing.T) {
	p := noMoreGone(t)
	for _, text := range []string{
		"Расходы по статье {category} больше не снижаются, месяцем ранее было {previous}.",
		"Расходы по статье {category} больше не сокращаются, месяцем ранее было {previous}.",
		"Расходы по статье {category} больше не падают, месяцем ранее было {previous}.",
		"Больше нет снижения расходов по статье {category}, месяцем ранее было {previous}.",
		// стоп-основа на втором слове после «не»
		"Расходы по статье {category} больше не сильно снижаются, месяцем ранее было {previous}.",
		// слова направления «вверх» бракуются, как и раньше
		"Расходы по статье {category} больше не растут, месяцем ранее было {previous}.",
		// «больше» без «не» и «нет» рядом остаётся словом направления
		"Расходы по статье {category} стали больше, месяцем ранее было {previous}.",
		"Расходы по статье {category} не больше прошлых, месяцем ранее было {previous}.",
	} {
		if _, err := ValidateOutput(text, p); err != RejectDirection {
			t.Errorf("%q: причина %v, ожидалась direction", text, err)
		}
	}
}

// После «больше» стоит слово, которое только начинается с «не» или «нет»: это не отрицание, и
// «больше» остаётся словом направления «вверх». Пара «не»/«нет» сравнивается по точному совпадению
// слова, а не по началу: иначе «небольших» и «нетто» разрешили бы «больше». Контрольный текст с «сейчас»
// вместо «больше» проходит: отказ вызывает именно «больше». Слова после «не…» нейтральные: в двух
// словах окна нет стоп-основ, иначе отказ дала бы стоп-основа, а не «больше».
func TestNoMoreWordsStartingWithNeAreNotNegation(t *testing.T) {
	p := noMoreGone(t)
	for _, text := range []string{
		"Расходы по статье {category} больше небольших, месяцем ранее было {previous}.",
		"Расходы по статье {category} больше небольшой, месяцем ранее было {previous}.",
		"Расходы по статье {category} больше нетто, месяцем ранее было {previous}.",
		"Расходы по статье {category} больше нету, месяцем ранее было {previous}.",
		"Больше нетто расходов по статье {category}: месяцем ранее было {previous}.",
	} {
		if _, err := ValidateOutput(text, p); err != RejectDirection {
			t.Errorf("%q: причина %v, ожидалась direction", text, err)
		}
		control := strings.Replace(strings.Replace(text, "больше", "сейчас", 1), "Больше", "Сейчас", 1)
		if _, err := ValidateOutput(control, p); err != nil {
			t.Errorf("контроль %q отклонён: %v", control, err)
		}
	}
}

// Каждая стоп-основа действует сама по себе: слово на неё сразу после «не» возвращает отказ.
func TestNoMoreEveryStopStemIsEffective(t *testing.T) {
	p := noMoreGone(t)
	for _, stem := range wantNoMoreStopStems {
		text := "Расходы по статье {category} больше не " + stem + ", месяцем ранее было {previous}."
		if _, err := ValidateOutput(text, p); err != RejectDirection {
			t.Errorf("стоп-основа %q: причина %v, ожидалась direction", stem, err)
		}
	}
}

// Граница окна: стоп-основа на втором слове после «не» бракует, на третьем — проходит. Это
// сознательный компромисс: окно короткое, чтобы слова самой фразы («статья исчезла», «месяцем
// ранее было») не блокировали правило, а редкий длинный перевёрнутый ответ («больше не отмечено
// заметное снижение») пропускается. Если замер покажет такие ответы, окно расширяют вместе с
// этим тестом.
func TestNoMoreWindowBoundary(t *testing.T) {
	p := noMoreGone(t)
	second := "По статье {category} больше не отмечено снижение, месяцем ранее было {previous}."
	if _, err := ValidateOutput(second, p); err != RejectDirection {
		t.Errorf("стоп-основа на втором слове: причина %v, ожидалась direction", err)
	}
	third := "По статье {category} больше не отмечено заметное снижение, месяцем ранее было {previous}."
	if _, err := ValidateOutput(third, p); err != nil {
		t.Errorf("стоп-основа на третьем слове (за окном) отклонена: %v", err)
	}
}

// У обычной фразы с направлением «вниз», без признака, поведение прежнее: «больше» остаётся словом
// «вверх», и обе формулировки отклоняются.
func TestNoMoreIsOffWithoutTheFlag(t *testing.T) {
	gone := txPhrase(t, "категория: исчезла")
	gone.AllowNoMore = false
	decline := txPhrase(t, "категория: снижение")
	if decline.Meaning.Direction != DirectionDown || decline.AllowNoMore {
		t.Fatalf("«категория: снижение»: направление %q, признак %v", decline.Meaning.Direction, decline.AllowNoMore)
	}
	for name, c := range map[string]struct {
		p     Phrase
		texts []string
	}{
		"исчезла без признака": {gone, []string{
			"Расходы по статье {category} больше не фиксируются, месяцем ранее было {previous}.",
			"Расходов по статье {category} больше нет, месяцем ранее было {previous}.",
		}},
		"снижение": {decline, []string{
			"Расходы по статье {category} больше не фиксируются: {amount} против {previous}, {change}, месяцем ранее.",
			"Расходов по статье {category} больше нет: {amount} против {previous}, {change}, месяцем ранее.",
		}},
	} {
		for _, text := range c.texts {
			if _, err := ValidateOutput(text, c.p); err != RejectDirection {
				t.Errorf("%s: %q: причина %v, ожидалась direction", name, text, err)
			}
		}
	}
}

// Направление «вверх» не меняется, даже если признак включён: «больше» там не слово «вниз», а
// слова убывания по-прежнему бракуются.
func TestNoMoreDoesNotChangeDirectionUp(t *testing.T) {
	up := Phrase{
		Template:    "По статье {category} расходы месяцем ранее были {previous}.",
		Values:      map[string]string{"{category}": "«Реклама»", "{previous}": "11 000 ₽"},
		Meaning:     Meaning{Direction: DirectionUp},
		AllowNoMore: true,
	}
	ok := "По статье {category} расходы выросли, больше нет сомнений, месяцем ранее было {previous}."
	if _, err := ValidateOutput(ok, up); err != nil {
		t.Errorf("%q отклонён: %v", ok, err)
	}
	bad := "По статье {category} расходы больше не снижаются, месяцем ранее было {previous}."
	if _, err := ValidateOutput(bad, up); err != RejectDirection {
		t.Errorf("%q: причина %v, ожидалась direction", bad, err)
	}
}

// Сквозная проверка на настоящей фразе «статья исчезла»: признак ставит categoryPhrase, тест его не
// трогает. Собственный шаблон фразы проходит проверку, а «больше не» после него разрешено.
func TestNoMoreEndToEndOnTheGonePhrase(t *testing.T) {
	p := txPhrase(t, "категория: исчезла")
	if _, err := ValidateOutput(p.Template, p); err != nil {
		t.Fatalf("собственный шаблон отклонён: %v", err)
	}
	text := p.Template + " Больше не фиксируется."
	if _, err := ValidateOutput(text, p); err != nil {
		t.Errorf("%q отклонён: %v", text, err)
	}
}

// Тот же сквозной текст на настоящей фразе «категория: снижение» (направление вниз, признака нет):
// «больше» остаётся словом направления, и ответ отклоняется.
func TestNoMoreEndToEndOnTheDeclinePhrase(t *testing.T) {
	p := txPhrase(t, "категория: снижение")
	if _, err := ValidateOutput(p.Template, p); err != nil {
		t.Fatalf("собственный шаблон отклонён: %v", err)
	}
	text := p.Template + " Больше не фиксируется."
	if _, err := ValidateOutput(text, p); err != RejectDirection {
		t.Errorf("%q: причина %v, ожидалась direction", text, err)
	}
}

// «Больше» последним словом текста: нет паники и нет выхода за границу. Без «не» рядом оно по-
// прежнему слово направления; «больше не» в самом конце проходит (окно пусто), и это зафиксировано
// как есть: оборванная фраза не переворачивает смысл.
func TestNoMoreAtTheEndOfTheText(t *testing.T) {
	p := noMoreGone(t)
	last := "Расходы по статье {category} прекратились: месяцем ранее было {previous}, расходов больше"
	if _, err := ValidateOutput(last, p); err != RejectDirection {
		t.Errorf("%q: причина %v, ожидалась direction", last, err)
	}
	endsWithNot := "Расходы по статье {category} прекратились: месяцем ранее было {previous}, расходов больше не"
	if _, err := ValidateOutput(endsWithNot, p); err != nil {
		t.Errorf("%q отклонён: %v", endsWithNot, err)
	}
}

// Плейсхолдер между словами не разрывает соседство: при проверке направления плейсхолдеры
// заменяются пробелом, поэтому «больше {category} нет» читается как «больше нет». Поведение
// зафиксировано как есть; такой ответ модели нелеп, но смысл не переворачивает.
func TestNoMorePlaceholderBetweenTheWordsIsSkipped(t *testing.T) {
	p := noMoreGone(t)
	text := "Расходы по статье больше {category} нет, месяцем ранее было {previous}."
	if _, err := ValidateOutput(text, p); err != nil {
		t.Errorf("%q отклонён: %v", text, err)
	}
}

// Признак стоит только у фразы «статья исчезла» (categoryPhrase при Gone) и у её варианта в /ask
// (askCategoryPhrase строится на ней). Перебор такой же, как в TestNoPhraseTemplateContainsAnAdviceStem.
//
// В перебор НЕ входят: фразы прибыли (profit_ask.go: profitPhrase и построители profit*Phrase),
// balanceChangePhrase (нужен отчёт), прочие постоянные фразы расходов вне expensesPhrases()
// (expensesNonePhrase, expensesNoBasePhrase и другие) и фразы сроков вне deadlinePhrases(). Для них
// признак не предусмотрен: он ставится литералом в одном месте, в categoryPhrase.
func TestAllowNoMoreIsSetOnlyOnTheGonePhrase(t *testing.T) {
	const gone = "категория: исчезла"
	seen := 0
	for _, c := range txFlags(txIdentity) {
		got := PhraseFor(c.flag).AllowNoMore
		if want := c.name == gone; got != want {
			t.Errorf("карточка %q: AllowNoMore = %v, ожидалось %v", c.name, got, want)
		}
		if strings.HasPrefix(c.name, "категория:") {
			askP, _ := askCategoryPhrase(c.flag)
			if want := c.name == gone; askP.AllowNoMore != want {
				t.Errorf("/ask %q: AllowNoMore = %v, ожидалось %v", c.name, askP.AllowNoMore, want)
			}
		}
		if c.name == gone {
			seen++
		}
	}
	if seen != 1 {
		t.Errorf("фраза %q встретилась %d раз, ожидалась 1: названия разошлись с набором txFlags", gone, seen)
	}

	others := map[string]Phrase{}
	for n, p := range payablesPhrases() {
		others["payables: "+n] = p
	}
	for n, p := range deadlinePhrases() {
		others["deadlines: "+n] = p
	}
	for n, p := range expensesPhrases() {
		others["expenses: "+n] = p
	}
	others["balance: не положителен"] = balanceNonPositivePhrase()
	others["balance: низкий"] = balanceLowPhrase()
	others["receivables: просрочки нет"] = noOverduePhrase()
	for name, p := range others {
		if p.AllowNoMore {
			t.Errorf("%s: AllowNoMore = true, признак предусмотрен только у фразы %q", name, gone)
		}
	}
}
