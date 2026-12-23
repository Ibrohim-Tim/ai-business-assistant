package import1c

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"assistant-backend/internal/models"
)

// Данные выдуманные: «Топливо», «Товар», «Магазин А».

const goodRules = `{
  "version": 1,
  "categories": [{"name": "Топливо", "deductible": "yes"}, {"name": "Подарки", "deductible": "ask"}, {"name": "Штрафы ГИБДД"}],
  "expense_articles": [{"contains": "Бензин", "category": "Топливо"}, {"contains": "подарочн", "category": "Подарки"}, {"contains": "канц", "category": "Материалы"}],
  "income_activities": [{"contains": "Торговля товарами", "category": "Розничная торговля"}]
}`

func mustParse(t *testing.T, s string) *ClientRules {
	t.Helper()
	r, err := ParseRules([]byte(s))
	if err != nil {
		t.Fatalf("правила: %v", err)
	}
	return r
}

func TestParseRulesAcceptsAGoodFileAndDefaultsTheFlagToNo(t *testing.T) {
	r := mustParse(t, goodRules)
	if len(r.Categories) != 3 || r.Categories[0].Deductible != models.DeductibleYes || r.Categories[1].Deductible != models.DeductibleAsk || r.Categories[2].Deductible != models.DeductibleNo {
		t.Errorf("признаки: %+v", r.Categories)
	}
	if len(r.SHA) != 64 {
		t.Errorf("отпечаток файла: %q", r.SHA)
	}
	s := r.Settings()
	if len(s) != 3 || s[0].Category != "Топливо" || s[0].Deductible != "yes" || s[2].Category != "Штрафы ГИБДД" || s[2].Deductible != "no" {
		t.Errorf("записи признаков: %+v", s)
	}
}

func TestParseRulesShaFollowsTheBytes(t *testing.T) {
	a := mustParse(t, goodRules)
	b := mustParse(t, goodRules)
	c := mustParse(t, strings.Replace(goodRules, "Бензин", "Бензин ", 1))
	if a.SHA != b.SHA || a.SHA == c.SHA {
		t.Errorf("отпечаток: %s %s %s", a.SHA, b.SHA, c.SHA)
	}
}

func TestParseRulesRefusals(t *testing.T) {
	cases := map[string]string{
		"не JSON":                   `{`,
		"неизвестное поле":          `{"version":1,"extra":1}`,
		"лишнее после объекта":      `{"version":1} {"version":1}`,
		"версия":                    `{"version":2}`,
		"нет версии":                `{}`,
		"стандартная категория":     `{"version":1,"categories":[{"name":"Аренда"}]}`,
		"требует проверки":          `{"version":1,"categories":[{"name":"Требует проверки"}]}`,
		"требует проверки иначе":    `{"version":1,"categories":[{"name":"требует  проверки"}]}`,
		"повтор имени":              `{"version":1,"categories":[{"name":"Топливо"},{"name":" топливо "}]}`,
		"пустое имя":                `{"version":1,"categories":[{"name":"  "}]}`,
		"длинное имя":               `{"version":1,"categories":[{"name":"` + strings.Repeat("я", 65) + `"}]}`,
		"плохой признак":            `{"version":1,"categories":[{"name":"Топливо","deductible":"maybe"}]}`,
		"короткая подстрока":        `{"version":1,"expense_articles":[{"contains":"ab ","category":"Аренда"}]}`,
		"подстрока из пробелов":     `{"version":1,"expense_articles":[{"contains":"    ","category":"Аренда"}]}`,
		"неизвестная категория":     `{"version":1,"expense_articles":[{"contains":"бензин","category":"Топливо"}]}`,
		"правило в «проверку»":      `{"version":1,"expense_articles":[{"contains":"бензин","category":"Требует проверки"}]}`,
		"категория дохода чужая":    `{"version":1,"income_activities":[{"contains":"товар","category":"Аренда2"}]}`,
		"доход в расходную":         `{"version":1,"income_activities":[{"contains":"товар","category":"Зарплата"}]}`,
		"короткая подстрока дохода": `{"version":1,"income_activities":[{"contains":"то","category":"Прочее"}]}`,
	}
	for name, body := range cases {
		if _, err := ParseRules([]byte(body)); !errors.Is(err, ErrBadRules) {
			t.Errorf("%s: должен быть отказ ErrBadRules, получено %v", name, err)
		}
	}
}

func TestParseRulesErrorsDoNotQuoteTheFile(t *testing.T) {
	_, err := ParseRules([]byte(`{"version":1,"expense_articles":[{"contains":"СекретныйПоставщик","category":"Неизвестная"}]}`))
	if err == nil || strings.Contains(err.Error(), "СекретныйПоставщик") || strings.Contains(err.Error(), "Неизвестная") {
		t.Errorf("ошибка не должна приводить значения из файла: %v", err)
	}
}

func TestParseRulesAcceptsTheBoundaries(t *testing.T) {
	name64 := strings.Repeat("я", 64)
	body := `{"version":1,"categories":[{"name":"` + name64 + `"}],"expense_articles":[{"contains":"abc","category":"` + name64 + `"}],"income_activities":[{"contains":"abc","category":"Прочее"}]}`
	if _, err := ParseRules([]byte(body)); err != nil {
		t.Errorf("граница: имя 64, подстрока 3: %v", err)
	}
	body = `{"version":1,"expense_articles":[{"contains":"` + strings.Repeat("я", maxRuleLen) + `","category":"Аренда"}]}`
	if _, err := ParseRules([]byte(body)); err != nil {
		t.Errorf("подстрока в границе длины: %v", err)
	}
	body = `{"version":1,"expense_articles":[{"contains":"` + strings.Repeat("я", maxRuleLen+1) + `","category":"Аренда"}]}`
	if _, err := ParseRules([]byte(body)); !errors.Is(err, ErrBadRules) {
		t.Errorf("подстрока длиннее границы: %v", err)
	}
}

func TestParseRulesLimitsTheNumberOfRecords(t *testing.T) {
	var rules []string
	for i := 0; i < maxRules+1; i++ {
		rules = append(rules, `{"contains":"бензин","category":"Аренда"}`)
	}
	if _, err := ParseRules([]byte(`{"version":1,"expense_articles":[` + strings.Join(rules, ",") + `]}`)); !errors.Is(err, ErrBadRules) {
		t.Errorf("слишком много правил: %v", err)
	}
	if _, err := ParseRules([]byte(`{"version":1,"expense_articles":[` + strings.Join(rules[:maxRules], ",") + `]}`)); err != nil {
		t.Errorf("ровно предел: %v", err)
	}
	var cats []string
	for i := 0; i <= maxNewCategories; i++ {
		cats = append(cats, `{"name":"К`+strings.Repeat("я", i%10)+string(rune('а'+i%32))+strings.Repeat("б", i/32)+`"}`)
	}
	if _, err := ParseRules([]byte(`{"version":1,"categories":[` + strings.Join(cats, ",") + `]}`)); !errors.Is(err, ErrBadRules) {
		t.Errorf("слишком много категорий: %v", err)
	}
	if _, err := ParseRules([]byte(`{"version":1,"categories":[` + strings.Join(cats[:maxNewCategories], ",") + `]}`)); err != nil {
		t.Errorf("ровно предел категорий: %v", err)
	}
}

func TestClientRulesMatchBySubstringInOrderWithoutCaseAndSpaces(t *testing.T) {
	r := mustParse(t, goodRules)
	for text, want := range map[string]string{
		"Бензин АИ-92":     "Топливо",
		"  БЕНЗИН ":        "Топливо",
		"оплата бензина":   "Топливо",
		"Подарочные карты": "Подарки",
		"Канцелярия":       "Материалы",
		"Аренда":           "",
		"":                 "",
		"бен зин":          "Топливо",
		"«Бензин»":         "Топливо",
	} {
		if got := r.ExpenseCategory(text); got != want {
			t.Errorf("%q: %q, ожидалось %q", text, got, want)
		}
	}
	if got := r.IncomeCategory("Торговля  товарами (розница)"); got != IncRetail {
		t.Errorf("доход: %q", got)
	}
	if got := r.IncomeCategory("Оптовая торговля товарами"); got != IncRetail {
		t.Errorf("доход: подстрока ищется внутри названия: %q", got)
	}
	if got := r.IncomeCategory("Аренда помещений"); got != "" {
		t.Errorf("доход без правила: %q", got)
	}
	// порядок: первое совпадение
	o := mustParse(t, `{"version":1,"categories":[{"name":"Первая"},{"name":"Вторая"}],"expense_articles":[{"contains":"топливо","category":"Первая"},{"contains":"топливо","category":"Вторая"}]}`)
	if got := o.ExpenseCategory("топливо"); got != "Первая" {
		t.Errorf("порядок правил: %q", got)
	}
}

func TestNilRulesAreHarmless(t *testing.T) {
	var r *ClientRules
	if r.ExpenseCategory("бензин") != "" || r.IncomeCategory("товар") != "" || r.Settings() != nil {
		t.Error("правил нет, ответы пустые")
	}
	if categoryByText(nil, "аренда помещения") != CatRent || incomeCategory(nil, "розничная торговля") != IncRetail {
		t.Error("без правил клиента работают общие")
	}
}

func TestClientRulesComeBeforeTheCommonOnes(t *testing.T) {
	r := mustParse(t, `{"version":1,"categories":[{"name":"Склад","deductible":"yes"}],"expense_articles":[{"contains":"аренда склада","category":"Склад"}],"income_activities":[{"contains":"оптовая","category":"Розничная торговля"}]}`)
	if got := categoryByText(r, "Аренда склада"); got != "Склад" {
		t.Errorf("правило клиента раньше общего: %q", got)
	}
	if got := categoryByText(r, "Аренда офиса"); got != CatRent {
		t.Errorf("остальное по общим правилам: %q", got)
	}
	if got := incomeCategory(r, "Оптовая торговля"); got != IncRetail {
		t.Errorf("доход по правилу клиента: %q", got)
	}
	if got := incomeCategory(r, "Сдача в аренду"); got != IncRent {
		t.Errorf("доход по общим правилам: %q", got)
	}
}

func TestReadRulesMissingFileMeansNoRules(t *testing.T) {
	dir := t.TempDir()
	r, err := ReadRules(filepath.Join(dir, "нет.json"))
	if r != nil || err != nil {
		t.Errorf("нет файла: %v %v", r, err)
	}
	p := filepath.Join(dir, "categories.json")
	if err := os.WriteFile(p, []byte(goodRules), 0o600); err != nil {
		t.Fatal(err)
	}
	r, err = ReadRules(p)
	if err != nil || r == nil || len(r.ExpenseArticles) != 3 {
		t.Fatalf("файл: %v %v", r, err)
	}
	exact := `{"version":1}` + strings.Repeat(" ", 256<<10-len(`{"version":1}`))
	if err := os.WriteFile(p, []byte(exact), 0o600); err != nil {
		t.Fatal(err)
	}
	if r, err := ReadRules(p); err != nil || r == nil {
		t.Errorf("файл ровно в предел размера принимается: %v", err)
	}
	if err := os.WriteFile(p, []byte(strings.Repeat(" ", 256<<10+1)), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := ReadRules(p); !errors.Is(err, ErrBadRules) {
		t.Errorf("слишком большой файл: %v", err)
	}
	if err := os.WriteFile(p, []byte("{"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := ReadRules(p); !errors.Is(err, ErrBadRules) {
		t.Errorf("плохой файл: %v", err)
	}
}

// Категория непогашенных авансов поставщикам: стандартная или объявленная в файле, но не «Требует проверки»; нет поля — «Требует проверки».
func TestSupplierAdvancesCategoryIsParsedAndChecked(t *testing.T) {
	var none *ClientRules
	if none.AdvanceCategory() != CatCheck || mustParse(t, goodRules).AdvanceCategory() != CatCheck {
		t.Errorf("без поля авансы остаются в %q", CatCheck)
	}
	declared := mustParse(t, `{"version":1,"categories":[{"name":"Авансы"}],"supplier_advances":"  Авансы "}`)
	if declared.AdvanceCategory() != "Авансы" {
		t.Errorf("объявленная категория: %q", declared.AdvanceCategory())
	}
	if std := mustParse(t, `{"version":1,"supplier_advances":"`+CatGoods+`"}`); std.AdvanceCategory() != CatGoods {
		t.Errorf("стандартная категория: %q", std.AdvanceCategory())
	}
	for name, text := range map[string]string{
		"неизвестная категория": `{"version":1,"supplier_advances":"Нет такой"}`,
		"требует проверки":      `{"version":1,"supplier_advances":"` + CatCheck + `"}`,
	} {
		if _, err := ParseRules([]byte(text)); err == nil || strings.Contains(err.Error(), "Нет такой") {
			t.Errorf("%s: ожидался отказ без значения из файла: %v", name, err)
		}
	}
}
