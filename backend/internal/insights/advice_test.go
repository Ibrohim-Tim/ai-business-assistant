package insights

import (
	"regexp"
	"strings"
	"testing"
)

// Спецификация основ совета выписана здесь отдельно от кода: тест, перебирающий adviceStems
// из кода, не заметил бы потерянной основы. «срочн», «нужно», «необходимо» и «следует» в список
// не входят сознательно (TestAdviceIsNotFlaggedWithoutAStem): «срочн» разрешает тон alarm,
// «необходимо» совпало бы с «необходимость», «следует» — с «из отчёта следует».
var wantAdviceStems = []string{"требуется", "немедленн", "действий", "рекоменд"}

// advicePhrase — фраза без запретов, якорей и направления: на ней виден только сам совет.
func advicePhrase() Phrase {
	return Phrase{Template: "Платежи контрагентам: {amount}.", Values: map[string]string{"{amount}": "1 ₽"}}
}

func TestAdviceStemsMatchTheSpecification(t *testing.T) {
	have := map[string]bool{}
	for _, stem := range adviceStems {
		have[stem] = true
	}
	want := map[string]bool{}
	for _, stem := range wantAdviceStems {
		want[stem] = true
		if !have[stem] {
			t.Errorf("нет основы совета %q", stem)
		}
	}
	for _, stem := range adviceStems {
		if !want[stem] {
			t.Errorf("в коде лишняя основа совета %q, в спецификации её нет", stem)
		}
	}
}

// Каждая основа действует сама по себе: собственный шаблон (он проходит проверку) плюс одна
// основа отклоняется как advice. Окончания и формы слов не мешают: основа ищется с начала слова.
func TestAdviceEveryStemIsEffective(t *testing.T) {
	p := advicePhrase()
	if _, err := ValidateOutput(p.Template, p); err != nil {
		t.Fatalf("собственный шаблон отклонён: %v", err)
	}
	for _, stem := range wantAdviceStems {
		if _, err := ValidateOutput(p.Template+" "+stem, p); err != RejectAdvice {
			t.Errorf("основа %q: причина %v, ожидалась advice", stem, err)
		}
	}
	for _, tail := range []string{
		"Требуется проверка.",
		"ТРЕБУЕТСЯ проверка.",
		"Рекомендуем сверить.",
		"Рекомендуется сверить.",
		"Рекомендация: сверить.",
		"Действуйте немедленно.",
		"Это требует немедленных мер.",
		"Нужен план действий.",
	} {
		if _, err := ValidateOutput(p.Template+" "+tail, p); err != RejectAdvice {
			t.Errorf("%q: причина %v, ожидалась advice", tail, err)
		}
	}
}

// Три случая из ТЗ («Технические хвосты»), дословно как их написала модель, и те же тексты
// на настоящих фразах: общий список должен ловить их без запретов у самой фразы.
func TestAdviceSpecCasesFromTheTZ(t *testing.T) {
	generic := advicePhrase()
	for _, text := range []string{
		"Платежи контрагентам: {amount}, ситуация требует немедленных действий.",
		"Платежи контрагентам: {amount}. Требуется срочное урегулирование задолженности.",
		"Платежи контрагентам: {amount}. Требуется срочное урегулирование ситуации.",
		"Платежи контрагентам: {amount}, требуется срочное решение.",
	} {
		if _, err := ValidateOutput(text, generic); err != RejectAdvice {
			t.Errorf("%q: причина %v, ожидалась advice", text, err)
		}
	}
	// Ответ из корпуса замера 2026-10-15: принят в 22 ответах, потому что запретов у фразы нет.
	overdue := payablesOverduePhrase(rub(5_000))
	text := "Компания просрочила платежи контрагентам: {amount}. Требуется срочное урегулирование задолженности."
	if _, err := ValidateOutput(text, overdue); err != RejectAdvice {
		t.Errorf("просрочено: %q: причина %v, ожидалась advice", text, err)
	}
	lessThanDay := txPhrase(t, "запас хода меньше суток")
	text = "Денег на счёте хватит меньше чем на день при нынешних расходах, требуется срочное решение."
	if _, err := ValidateOutput(text, lessThanDay); err != RejectAdvice {
		t.Errorf("меньше суток: %q: причина %v, ожидалась advice", text, err)
	}
}

// Границы: основа ищется с начала слова, регистр и пробелы значения не имеют, внутри слова
// основа не считается. Среди основ нет ни одной с «ё», поэтому её равенство «е» здесь не
// проверяется: оно есть у общего сравнения основ (TestForbiddenWords).
//
// Отклоняются: основа в самом начале ответа; неразрывный пробел перед словом; двойной пробел;
// слово после тире; верхний регистр. Проходят: «действий» внутри «бездействий», «рекоменд»
// внутри «нерекомендованных», «действительно» и «действует» (начало то же, основа другая).
func TestAdviceBoundaries(t *testing.T) {
	p := advicePhrase()
	for _, bad := range []string{
		"Требуется проверка: платежи контрагентам {amount}.",
		"Платежи контрагентам: {amount}, и" + nbsp + "требуется проверка.",
		"Платежи контрагентам: {amount}, и  требуется проверка.",
		"Платежи контрагентам: {amount} — рекомендуем сверить.",
		"ПЛАТЕЖИ КОНТРАГЕНТАМ: {amount}, РЕКОМЕНДУЕМ СВЕРИТЬ.",
	} {
		if _, err := ValidateOutput(bad, p); err != RejectAdvice {
			t.Errorf("%q: причина %v, ожидалась advice", bad, err)
		}
	}
	for _, good := range []string{
		"Платежи контрагентам: {amount}, бездействий не выявлено.",
		"Платежи контрагентам: {amount}, нерекомендованных платежей нет.",
		"Платежи контрагентам: {amount}, действительно есть и действует план.",
	} {
		if _, err := ValidateOutput(good, p); err != nil {
			t.Errorf("%q отклонён: %v", good, err)
		}
	}
}

// Решение не включать эти основы закреплено: «срочно» разрешает тон alarm, «нужно» есть в
// шаблоне фразы срока, «необходимость» и «из отчёта следует» — обычные слова.
func TestAdviceIsNotFlaggedWithoutAStem(t *testing.T) {
	p := advicePhrase()
	for _, good := range []string{
		"Срочно: платежи контрагентам {amount}.",
		"Нужно учесть платежи контрагентам: {amount}.",
		"Платежи контрагентам: {amount}, есть необходимость их учесть.",
		"Платежи контрагентам: {amount}, необходимо их учесть.",
		"Из отчёта следует, что платежи контрагентам: {amount}.",
	} {
		if _, err := ValidateOutput(good, p); err != nil {
			t.Errorf("%q отклонён: %v", good, err)
		}
	}
}

// Порядок проверок: запрет самой фразы весомее совета, а совет проверяется раньше нехватки
// якоря (в логе должна остаться более серьёзная причина).
func TestAdviceCheckOrder(t *testing.T) {
	forbidden := advicePhrase()
	forbidden.Forbidden = []string{"дебитор"}
	if _, err := ValidateOutput("Дебиторы: {amount}, требуется проверка.", forbidden); err != RejectForbiddenWord {
		t.Errorf("запрет и совет вместе: причина %v, ожидалась forbidden_word", err)
	}
	if _, err := ValidateOutput("Платежи контрагентам: {amount}, требуется проверка.", forbidden); err != RejectAdvice {
		t.Errorf("только совет: причина %v, ожидалась advice", err)
	}

	anchored := advicePhrase()
	anchored.Anchors = [][]string{{"недел"}}
	if _, err := ValidateOutput("Платежи контрагентам: {amount}, требуется проверка.", anchored); err != RejectAdvice {
		t.Errorf("совет без якоря: причина %v, ожидалась advice", err)
	}
	if _, err := ValidateOutput("Платежи контрагентам на неделе: {amount}, требуется проверка.", anchored); err != RejectAdvice {
		t.Errorf("совет с якорем: причина %v, ожидалась advice", err)
	}
	if _, err := ValidateOutput("Платежи контрагентам: {amount}.", anchored); err != RejectMissingAnchor {
		t.Errorf("контроль, нет ни совета, ни якоря: причина %v, ожидалась missing_anchor", err)
	}
}

func TestRejectAdviceReason(t *testing.T) {
	if string(RejectAdvice) != "advice" {
		t.Errorf("причина отказа %q", RejectAdvice)
	}
	seen := map[string]bool{}
	for _, r := range []Rejection{
		RejectEmpty, RejectUnbalanced, RejectUnknownPlaceholder, RejectForbiddenChars, RejectDigits,
		RejectLatin, RejectNumeral, RejectDirection, RejectMissingAnchor, RejectForbiddenWord,
		RejectMissingPlaceholder, RejectTooLong, RejectStutter, RejectDoubledUnit, RejectAdvice,
	} {
		if seen[string(r)] {
			t.Errorf("причина %q повторяется", r)
		}
		seen[string(r)] = true
	}
}

// Сторож шаблонов: ни один шаблон ни одной фразы не содержит основу совета, иначе общий запрет
// браковал бы собственный текст фразы, когда модель его сохраняет. Фразы прибыли проверяет
// TestProfitTextsAreClean (pfAdviceStems).
func TestNoPhraseTemplateContainsAnAdviceStem(t *testing.T) {
	stems := make([]string, len(wantAdviceStems))
	for i, s := range wantAdviceStems {
		stems[i] = regexp.QuoteMeta(s)
	}
	re := regexp.MustCompile(`(?:^|[^\p{L}])(?:` + strings.Join(stems, "|") + `)`)

	all := map[string]Phrase{}
	total := 0
	add := func(name string, p Phrase) {
		total++
		all[name] = p
	}
	for _, c := range txFlags(txIdentity) {
		add("карточка: "+c.name, PhraseFor(c.flag))
	}
	for n, p := range payablesPhrases() {
		add("payables: "+n, p)
	}
	for n, p := range deadlinePhrases() {
		add("deadlines: "+n, p)
	}
	for n, p := range expensesPhrases() {
		add("expenses: "+n, p)
	}
	add("balance: не положителен", balanceNonPositivePhrase())
	add("balance: низкий", balanceLowPhrase())
	add("receivables: просрочки нет", noOverduePhrase())

	if total == 0 || len(all) != total {
		t.Fatalf("собрано %d фраз из %d: названия повторяются или набор пуст", len(all), total)
	}
	for name, p := range all {
		tpl := strings.ReplaceAll(strings.ToLower(p.Template), "ё", "е")
		if re.MatchString(tpl) {
			t.Errorf("%s: в шаблоне основа совета: %q", name, p.Template)
		}
	}
}

// Список основ совета отдаётся наружу копией: изменение результата не меняет проверку.
func TestAdviceStemsAreExportedAsACopy(t *testing.T) {
	got := AdviceStems()
	if len(got) != len(adviceStems) || got[0] != adviceStems[0] {
		t.Fatalf("список %v, ждали %v", got, adviceStems)
	}
	got[0] = "изменено"
	if adviceStems[0] == "изменено" {
		t.Error("изменение результата изменило проверку")
	}
}
