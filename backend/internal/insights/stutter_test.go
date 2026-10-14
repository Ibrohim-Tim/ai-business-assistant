package insights

import (
	"strings"
	"testing"
)

// wantRepeat вызывает проверку повторов напрямую: остальные проверки валидатора (цифры,
// числительные, плейсхолдеры) срабатывают раньше и скрыли бы правило.
func wantRepeat(t *testing.T, text string, values map[string]string, want Rejection) {
	t.Helper()
	if got := checkRepeats(text, values); got != want {
		t.Errorf("%q: причина %q, ожидалась %q", text, got, want)
	}
}

// Правило подключено к ValidateOutput, и после подстановки: «просрочка {days} дней» —
// три слова до неё и «62 дня дней» после.
func TestRepeatRuleIsWiredIntoTheValidator(t *testing.T) {
	p := Phrase{Template: "Просрочка {days}.", Values: map[string]string{"{days}": "62 дня"}}
	if _, err := ValidateOutput("Просрочка составляет {days} дней.", p); err != RejectDoubledUnit {
		t.Errorf("удвоенная единица: %v", err)
	}
	p.Values["{days}"] = "35 дней"
	if _, err := ValidateOutput("Просрочка составляет {days} дней.", p); err != RejectStutter {
		t.Errorf("повтор слова: %v", err)
	}
	if _, err := ValidateOutput("Просрочка составляет {days}.", p); err != nil {
		t.Errorf("исправный текст отклонён: %v", err)
	}
}

// Единицы, которые бывают внутри значения, выписаны здесь отдельно от кода. Слово той же
// единицы сразу после значения — doubled_unit; семейства не смешиваются.
func TestDoubledUnitAfterAValueWithTheSameUnit(t *testing.T) {
	families := []struct {
		name   string
		values []string
		after  []string // слова модели, которые дублируют единицу
	}{
		{"дни", []string{"35 дней", "62 дня", "21 день"}, []string{"дней", "дня", "день", "дни", "дн", "суток", "Дней"}},
		{"деньги", []string{"185 тыс. ₽", "1,2 млн ₽", "950 ₽"}, []string{"рублей", "рубля", "руб", "₽", "тысяч", "тыс", "миллионов", "млн", "копеек"}},
		{"проценты", []string{"33%", "15 %"}, []string{"процентов", "процента", "процент", "%"}},
		{"месяцы", []string{"4 месяца", "1 месяц"}, []string{"месяцев", "месяца", "месяц"}},
		{"годы", []string{"2 года", "5 лет"}, []string{"лет", "года", "год"}},
	}
	for _, f := range families {
		for _, value := range f.values {
			for _, word := range f.after {
				// «на {x} <слово>»: значение и сразу за ним слово той же единицы. Проверка
				// вызывается напрямую: слова про деньги и числа отсекает раньше numeral, а
				// символы ₽ и % — forbidden_chars, и правило до них не дошло бы.
				text := "на {x} " + word + " больше"
				wantRepeat(t, text, map[string]string{"{x}": value}, wantDoubledOrStutter(value, word))
			}
		}
	}
}

// wantDoubledOrStutter: если последнее слово значения совпало со словом модели, это
// stutter (проверяется раньше), иначе doubled_unit.
func wantDoubledOrStutter(value, word string) Rejection {
	value = strings.NewReplacer("%", " %", "₽", " ₽").Replace(value)
	last := value
	for i := len(value) - 1; i >= 0; i-- {
		if value[i] == ' ' {
			last = value[i+1:]
			break
		}
	}
	if strings.EqualFold(last, word) {
		return RejectStutter
	}
	return RejectDoubledUnit
}

// Не ошибки: другое слово после значения, единица другого семейства, значение без единицы.
func TestUnitAfterAValueIsNotAlwaysAnError(t *testing.T) {
	cases := []struct {
		text   string
		values map[string]string
	}{
		{"сумма {x} в месяц", map[string]string{"{x}": "33%"}},         // «33% в месяц»
		{"случится {x} числа", map[string]string{"{x}": "10 октября"}}, // «10 октября» — не единица
		{"прошло {x} назад", map[string]string{"{x}": "35 дней"}},
		{"доход {x} в день", map[string]string{"{x}": "185 тыс. ₽"}},
		{"доход {x} в год", map[string]string{"{x}": "185 тыс. ₽"}},
		{"осталось {x} месяцев", map[string]string{"{x}": "35 дней"}}, // месяцы с днями не смешиваются
		{"хватит на {x} дней", map[string]string{"{x}": "4 месяца"}},
		{"хватит на {x} лет", map[string]string{"{x}": "4 месяца"}},
		{"хватит на {x} месяцев", map[string]string{"{x}": "2 года"}},
		{"сумма {x} дней", map[string]string{"{x}": "185 тыс. ₽"}},
		{"доля {x} рублей", map[string]string{"{x}": "33%"}},
		{"с {x} по {y}", map[string]string{"{x}": "апреле", "{y}": "августе"}},
		{"дней {x} дней", map[string]string{"{x}": "35"}}, // число между словами разрывает соседство
	}
	for _, c := range cases {
		wantRepeat(t, c.text, c.values, "")
	}
}

func TestStutter(t *testing.T) {
	v := map[string]string{"{x}": "10 октября", "{name}": "ООО «Яблонеград»"}
	cases := []struct {
		text string
		want Rejection
	}{
		{"очень очень важно {x}", RejectStutter},
		{"Очень очень важно {x}", RejectStutter}, // регистр
		{"ёж еж важно {x}", RejectStutter},       // ё и е равны
		{"важно важно {x}", RejectStutter},       // неразрывный пробел
		{"важно  важно {x}", RejectStutter},      // двойной пробел
		{"ООО {name} важно", RejectStutter},      // слово модели и первое слово значения
		{"важно {x} октября", RejectStutter},     // «10 октября октября»: стык значения и слова модели
		{"да, да, важно {x}", ""},                // запятая разрывает
		{"важно. Важно {x}", ""},                 // точка разрывает
		{"важно — важно {x}", ""},                // тире разрывает
		{"важно (важно) {x}", RejectStutter},     // скобки слово не меняют
		{"5 5 важно {x}", RejectStutter},         // одинаковые числа подряд
		{"не только но и {x}", ""},
		{"{name}", ""}, // повтор внутри одного значения допустим только пока он в значении
	}
	for _, c := range cases {
		wantRepeat(t, c.text, v, c.want)
	}
	// Повтор внутри одного значения — не вина модели.
	wantRepeat(t, "{x}", map[string]string{"{x}": "ООО ООО Яблонеград"}, "")
	// Два разных значения подряд с одинаковым словом на стыке — стык, а не внутри значения.
	wantRepeat(t, "{a} {b}", map[string]string{"{a}": "10 октября", "{b}": "октября"}, RejectStutter)
}

func TestStutterIsCheckedBeforeDoubledUnit(t *testing.T) {
	wantRepeat(t, "просрочка {d} дней", map[string]string{"{d}": "35 дней"}, RejectStutter)
	wantRepeat(t, "просрочка {d} дней", map[string]string{"{d}": "62 дня"}, RejectDoubledUnit)
	if string(RejectStutter) != "stutter" || string(RejectDoubledUnit) != "doubled_unit" {
		t.Error("причины отказа в логе должны быть stutter и doubled_unit")
	}
}

// Корпус: формулировки, которые живая модель выдавала в замерах 2026-10-12…14 и которые
// принимал валидатор (до правила). Читаются с подставленными значениями; известные
// дефекты, не относящиеся к повтору, помечены и в этом коммите не закрываются.
func TestLiveCorpusVerdicts(t *testing.T) {
	up := balanceChangePhrase(askBalance(rub(2_000_000), ptrK(rub(1_000_000))))
	down := balanceChangePhrase(askBalance(rub(1_000_000), ptrK(-rub(1_000_000))))
	flat := balanceChangePhrase(askBalance(rub(1_000_000), ptrK(0)))
	over30 := txPhrase(t, "дебитор больше 30 дней")
	over60 := txPhrase(t, "дебитор больше 60 дней")
	runway := txPhrase(t, "запас хода critical")
	gapWith := txPhrase(t, "разрыв даже при оплате дебиторами")
	gapWithout := txPhrase(t, "разрыв без оплаты дебиторами")

	const (
		nameCase  = "известный дефект: имя после предлога «от» не склоняется (в этом коммите не закрыт)"
		overclaim = "известный дефект: заявляет больше проверенного (фраза TemplateOnly)"
	)
	cases := []struct {
		phrase Phrase
		text   string
		want   Rejection
		note   string
	}{
		{up, "За месяц остаток вырос на {change}, текущий баланс — {balance}.", "", ""},
		{up, "За месяц остаток вырос на {change}, текущий показатель — {balance}.", "", ""},
		{up, "За месяц остаток вырос на {change}, текущий уровень — {balance}.", "", ""},
		{down, "За месяц остаток снизился на {change}, текущий уровень — {balance}.", "", ""},
		{down, "За месяц остаток уменьшился на {change}, текущий баланс — {balance}.", "", ""},
		{down, "Остаток за месяц снизился на {change}, текущий показатель — {balance}.", "", ""},
		{flat, "За месяц остаток существенно не изменился, текущий показатель — {balance}.", "", ""},
		{flat, "За месяц остаток практически не изменился: сейчас {balance}.", "", "оттенок: «практически» сильнее порога 15%"},
		{flat, "За месяц остаток без существенных изменений: сейчас {balance}.", "", ""},
		{balanceNonPositivePhrase(), "Остаток на счёте нулевой или отрицательный — денег нет.", "", ""},
		{balanceLowPhrase(), "Сегодняшний остаток — самый низкий за месяц.", "", ""},
		{noOverduePhrase(), "Просроченных долгов сроком более месяца нет.", "", "оттенок: «сроком более месяца» двусмысленно"},
		{runway, "При текущих расходах средств на счёте хватит примерно на {days} — ситуация критическая.", "", ""},
		{runway, "Денег на счёте осталось критически мало — хватит примерно на {days} при нынешних расходах.", "", ""},
		{runway, "Критически мало денег на счёте — их хватит примерно на {days} при нынешних расходах.", "", ""},
		{runway, "Остаток средств на счёте критически мал — при текущих расходах денег хватит лишь на {days}.", "", ""},
		{over30, "Дебитор {counterparty} имеет просрочку в {days} дней по оплате на сумму {amount}.", RejectStutter, "«35 дней дней»"},
		{over30, "Дебитор {counterparty} имеет просрочку в {days} дней по оплате в размере {amount}.", RejectStutter, "«35 дней дней»"},
		{over30, "Дебитор {counterparty} задерживает оплату, просрочка составляет {days}, сумма — {amount}.", "", ""},
		{over30, "Дебитор {counterparty} задерживает оплату, просрочка составляет {days}, сумма задолженности — {amount}.", "", ""},
		{over30, "Дебиторская задолженность от {counterparty} с просрочкой {days}, сумма — {amount}.", "", nameCase},
		{over30, "Дебиторская задолженность от {counterparty}: просрочка составляет {days}, сумма — {amount}.", "", nameCase},
		{over60, "Дебитор {counterparty} не оплачивает задолженность уже {days} — сумма просрочки составляет {amount}.", "", ""},
		{gapWith, "Даже если дебиторы заплатят в срок, средств на покрытие известных платежей не хватит — остаток уйдёт в минус {date}, нехватка составит {shortfall}.", "", ""},
		{gapWith, "Даже если дебиторы заплатят в срок, средств на покрытие платежей не хватит: остаток станет отрицательным {date}, нехватка составит {shortfall}.", "", ""},
		{gapWithout, "При отсутствии платежей от дебиторов остаток средств уйдёт в минус {date}, возникнет нехватка в размере {shortfall}.", "", "оттенок: нет «известных» платежей"},
		{gapWithout, "При отсутствии поступлений от дебиторов средств на запланированные платежи не хватит: остаток станет отрицательным {date}, дефицит составит {shortfall}.", "", "оттенок: «запланированные» вместо «известные»"},
		{payablesOverduePhrase(rub(5_000)), "Просрочены платежи контрагентам: {amount}.", "", ""},
		{payablesOverduePhrase(rub(5_000)), "Просрочена оплата контрагентам: {amount}.", "", ""},
		{payablesDueSoonPhrase(rub(20_000)), "В ближайшую неделю предстоят платежи контрагентам: {amount}.", "", ""},
		{payablesClearPhrase(), "Просроченных платежей контрагентам нет, в ближайшую неделю платежей также не предвидится.", "", overclaim},
		{payablesClearPhrase(), "Просроченных платежей контрагентам нет, в ближайшую неделю платежей также не ожидается.", "", overclaim},
	}
	for _, c := range cases {
		_, err := ValidateOutput(c.text, c.phrase)
		got := Rejection("")
		if err != nil {
			rej, ok := err.(Rejection)
			if !ok {
				t.Fatalf("%q: ошибка не Rejection: %v", c.text, err)
			}
			got = rej
		}
		if got != c.want {
			t.Errorf("%q: вердикт %q, ожидался %q (%s)", c.text, got, c.want, c.note)
		}
	}
	if len(cases) != 32 {
		t.Errorf("в корпусе %d формулировок, в файле замеров 32", len(cases))
	}
}

// Собственные шаблоны всех фраз не содержат ни повтора, ни удвоенной единицы.
func TestOwnTemplatesHaveNoRepeats(t *testing.T) {
	var all []Phrase
	for _, c := range txFlags(txIdentity) {
		all = append(all, PhraseFor(c.flag))
	}
	all = append(all, balanceNonPositivePhrase(), balanceLowPhrase(), noOverduePhrase(),
		balanceChangePhrase(askBalance(rub(2_000_000), ptrK(rub(1_000_000)))),
		balanceChangePhrase(askBalance(rub(1_000_000), ptrK(-rub(1_000_000)))),
		balanceChangePhrase(askBalance(rub(1_000_000), ptrK(0))),
		balanceChangePhrase(askBalance(rub(1_000_000), nil)),
		payablesOverduePhrase(rub(5_000)), payablesDueSoonPhrase(rub(20_000)), payablesClearPhrase())
	for _, p := range all {
		if rej := checkRepeats(p.Template, p.Values); rej != "" {
			t.Errorf("%q: %s", p.Template, rej)
		}
	}
	if len(all) < 28 {
		t.Errorf("просмотрено %d фраз, ожидалось не меньше 28", len(all))
	}
}

// Знаки, после которых следующее слово не считается соседним, выписаны отдельно от кода.
func TestEveryBreakingMarkSeparatesNeighbours(t *testing.T) {
	for _, mark := range []string{",", ".", ";", ":", "!", "?", "…", "—", "–", "-"} {
		wantRepeat(t, "важно"+mark+" важно {x}", map[string]string{"{x}": "10 октября"}, "")
	}
	// Без знака — повтор; скобка и кавычка слово не разрывают.
	for _, glue := range []string{" ", " ", "  "} {
		wantRepeat(t, "важно"+glue+"важно {x}", map[string]string{"{x}": "10 октября"}, RejectStutter)
	}
}

// Значение «33%» и «185 ₽» читается как два слова, а слово после него не считается соседом
// числа: «33% процентов» — удвоенная единица, а «33 процентов» — нет, пока «33» не значение.
func TestPercentAndRubleSignsAreSeparateWords(t *testing.T) {
	wantRepeat(t, "доля {x} процентов", map[string]string{"{x}": "33%"}, RejectDoubledUnit)
	wantRepeat(t, "сумма {x} рублей", map[string]string{"{x}": "950 ₽"}, RejectDoubledUnit)
	wantRepeat(t, "доля 33 процентов {x}", map[string]string{"{x}": "10 октября"}, "")
}
