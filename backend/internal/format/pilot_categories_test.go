package format

import "testing"

// Категории пилота (внутренний/import1c): тип определяется кодом из закрытого списка, сырое название никуда не уходит. Новые «Коммунальные услуги»,
// «Профессиональные услуги» и «Банк и эквайринг» отдельных типов не имеют и остаются безопасным KindOther; «Закупка товара» это материалы.
func TestPilotCategoryKinds(t *testing.T) {
	cases := map[string]Kind{
		"Закупка товара": KindMaterials, "Аренда": KindRent, "Зарплата": KindPayroll, "Налоги и взносы": KindTaxes, "Связь и ПО": KindTelecom,
		"Коммунальные услуги": KindOther, "Профессиональные услуги": KindOther, "Банк и эквайринг": KindOther, "Требует проверки": KindOther,
	}
	for name, want := range cases {
		got := CategoryKind(name)
		if got != want {
			t.Errorf("%q: %q, ожидалось %q", name, got, want)
		}
		ok := false
		for _, k := range AllKinds {
			ok = ok || k == got
		}
		if !ok {
			t.Errorf("%q: тип %q вне закрытого списка", name, got)
		}
	}
}
