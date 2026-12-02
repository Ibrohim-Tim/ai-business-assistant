package chatllm

import (
	"strings"
	"testing"

	"assistant-backend/internal/format"
)

// verifyFixture — результаты инструментов для проверок: расходы выросли, должник с цифрами в имени, дата данных, остаток.
func verifyFixture() (*FactSet, *Namer) {
	nm := NewNamer()
	debtor := nm.Token(KindCounterparty, "Склад 77")
	f := NewFactSet()
	for _, l := range []string{
		"Расходы за август 2026: " + format.Rubles(93_000_000),
		"Расходы выросли на " + format.Rubles(4_000_000) + " (+25%).",
		debtor + " — просрочено на " + format.Days(12) + " — " + format.Rubles(7_000_000),
		"Остаток на счетах: " + format.Rubles(41_230_000),
		"Должников: 3. Доля риска: 18%.",
		"Данные на 29 сентября 2026 года",
	} {
		f.Add(nm.Mask(l))
	}
	return f, nm
}

func TestДопустимыеТексты(t *testing.T) {
	f, nm := verifyFixture()
	for _, text := range []string{
		"Расходы за август 2026 составили " + format.Rubles(93_000_000) + ". Они выросли на " + format.Rubles(4_000_000) + " (25%).",
		"Больше всего должен Контрагент №1: " + format.Rubles(7_000_000) + ", просрочка " + format.Days(12) + ".",
		"Данные на 29 сентября 2026 года: остаток " + format.Rubles(41_230_000) + ".",
		"Должников 3, доля риска 18%.",
		"Остаток на счетах " + format.Rubles(41_230_000) + ", данные на 29 сентября.",
	} {
		if v := Verify(text, f, nm); !v.OK {
			t.Errorf("%q: отказ %s", text, v.Reason)
		}
	}
}

func TestОтказыПоПричинам(t *testing.T) {
	f, nm := verifyFixture()
	rub := func(k int64) string { return format.Rubles(k) }
	cases := []struct {
		name string
		text string
		want Reason
	}{
		{"пусто", "   ", ReasonEmpty},
		{"слишком длинный", strings.Repeat("Остаток растёт. ", 60), ReasonLength},
		{"ссылка", "Подробнее на https://example.test", ReasonMarkup},
		{"markdown жирный", "Остаток **412 300** \u20bd", ReasonMarkup},
		{"список", "Итоги:\n- остаток", ReasonMarkup},
		{"заголовок", "# Итоги", ReasonMarkup},
		{"тег", "Остаток <b>хороший</b>", ReasonMarkup},
		{"почта", "Пишите на a@b", ReasonMarkup},
		{"латиница", "Revenue is fine, остаток good, expenses stable", ReasonLanguage},
		{"латиницы пятая часть", "Остаток " + rub(41_230_000) + " всё OK ok", ReasonLanguage},
		{"про модель", "Как языковая модель, я не знаю", ReasonSelf},
		{"чужой токен", "Должен Контрагент №2 " + rub(7_000_000), ReasonToken},
		{"тысячи", "Остаток 412 тыс. \u20bd", ReasonScale},
		{"миллионы", "Расходы 1,2 млн \u20bd", ReasonScale},
		{"миллион словом", "Около миллиона рублей", ReasonScale},
		{"около", "Остаток около " + rub(41_230_000), ReasonApprox},
		{"примерно", "Примерно " + rub(41_230_000), ReasonApprox},
		{"почти", "Расходы почти не изменились", ReasonApprox},
		{"число прописью", "Должников три", ReasonSpelled},
		{"один", "Один должник просрочил оплату", ReasonSpelled},
		{"полтора", "Полтора месяца", ReasonSpelled},
		{"совет по основе", "Требуется срочно позвонить должнику", ReasonAdvice},
		{"основа немедленн", "Это нужно сделать немедленно", ReasonAdvice},
		{"основа действий", "Список действий готов", ReasonAdvice},
		{"основа рекоменд", "Рекомендации по долгам готовы", ReasonAdvice},
		{"совет рекомендую", "Рекомендую напомнить об оплате", ReasonAdvice},
		{"совет стоит", "Стоит напомнить об оплате", ReasonAdvice},
		{"совет нужно", "Нужно взыскать долг", ReasonAdvice},
		{"чужое число рублей", "Остаток " + rub(41_240_000), ReasonNumber},
		{"чужое число без единицы", "Должников 4", ReasonNumber},
		{"процент вместо рублей", "Расходы выросли на 25 \u20bd", ReasonNumber},
		{"рубли вместо процентов", "Доля риска " + rub(1_800), ReasonNumber},
		{"дни вместо рублей", "Просрочка 70 000 дней", ReasonNumber},
		{"чужая дата", "Данные на 28 сентября 2026 года", ReasonDate},
		{"чужой год", "Данные на 29 сентября 2025 года", ReasonDate},
		{"чужой месяц", "Расходы в октябре", ReasonDate},
		{"месяц и год не те", "Расходы за июль 2026", ReasonDate},
		{"чужой год отдельно", "В 2025 году", ReasonDate},
		{"направление: снижение при росте", "Расходы снизились", ReasonDirection},
	}
	for _, c := range cases {
		if v := Verify(c.text, f, nm); v.OK || v.Reason != c.want {
			t.Errorf("%s: %q → %+v, ждали отказ %s", c.name, c.text, v, c.want)
		}
	}
}

func TestНаправлениеПоЗнакамИСловам(t *testing.T) {
	nm := NewNamer()
	down := NewFactSet()
	down.Add("Изменение: \u221212 000 \u20bd (\u22128%).")
	up := NewFactSet()
	up.Add("Изменение: +12 000 \u20bd (+8%).")
	flat := NewFactSet()
	flat.Add("Остаток: 12 000 \u20bd.")
	for _, c := range []struct {
		name  string
		facts *FactSet
		text  string
		ok    bool
	}{
		{"снижение по знаку минус", down, "Расходы снизились на 12 000 \u20bd.", true},
		{"рост при знаке минус", down, "Расходы выросли на 12 000 \u20bd.", false},
		{"рост по знаку плюс", up, "Расходы выросли на 12 000 \u20bd.", true},
		{"снижение при знаке плюс", up, "Расходы снизились на 12 000 \u20bd.", false},
		{"рост без оснований", flat, "Расходы выросли на 12 000 \u20bd.", false},
		{"снижение без оснований", flat, "Расходы упали на 12 000 \u20bd.", false},
		{"без слов направления", flat, "Остаток 12 000 \u20bd.", true},
	} {
		v := Verify(c.text, c.facts, nm)
		if v.OK != c.ok || (!c.ok && v.Reason != ReasonDirection) {
			t.Errorf("%s: %+v", c.name, v)
		}
	}
}

// Имена подставляются только после проверки: имя с цифрами не считается числом текста, а токен без записи не проходит.
func TestФинализацияПодставляетИменаПослеПроверки(t *testing.T) {
	f, nm := verifyFixture()
	out, v := Finalize("Должен Контрагент №1: "+format.Rubles(7_000_000)+".", f, nm)
	if !v.OK || out != "Должен Склад 77: "+format.Rubles(7_000_000)+"." {
		t.Errorf("%q %+v", out, v)
	}
	// падеж токена
	out, v = Finalize("У Контрагента №1 просрочка "+format.Days(12)+".", f, nm)
	if !v.OK || !strings.Contains(out, "У Склад 77 просрочка") {
		t.Errorf("%q %+v", out, v)
	}
	// отказ: имени в результате нет
	if out, v := Finalize("Должен Контрагент №4", f, nm); v.OK || out != "" || v.Reason != ReasonToken {
		t.Errorf("%q %+v", out, v)
	}
	if out, v := Finalize("Остаток "+format.Rubles(1), f, nm); v.OK || out != "" {
		t.Errorf("%q %+v", out, v)
	}
	// настоящее имя в тексте модели (она не должна его знать) цифры 77 не пропускает как чужое число
	if _, v := Finalize("Должен Склад 77", f, nm); v.OK {
		t.Error("настоящее имя с цифрами прошло проверку")
	}
}

func TestПроверкаНеПишетТекстВПричину(t *testing.T) {
	f, nm := verifyFixture()
	secret := "СЕКРЕТНЫЙ-ТЕКСТ-9999 тыс."
	v := Verify(secret, f, nm)
	if v.OK || strings.Contains(string(v.Reason), "СЕКРЕТНЫЙ") || strings.Contains(string(v.Reason), "9999") {
		t.Errorf("причина содержит текст: %+v", v)
	}
}
