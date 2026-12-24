package import1c

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"

	"assistant-backend/internal/models"
)

// Файл правил категорий клиента (docs/design/real-client-loader.md, раздел 6): живёт вне репозитория рядом с файлами клиента, правила применяются
// раньше общих (ArticleRules, IncomeCategory), общие остаются основой. Формат:
//
//	{
//	  "version": 1,
//	  "categories":        [{"name": "Топливо", "deductible": "yes"}],
//	  "expense_articles":  [{"contains": "бензин", "category": "Топливо"}],
//	  "income_activities": [{"contains": "товар", "category": "Розничная торговля"}],
//	  "supplier_advances": "Авансы поставщикам",
//	  "sales_exclusions":  [{"store": "A", "date": "2026-03-05", "amount_kopecks": 10247300}]
//	}
//
// `categories` — новые категории расходов (стандартные заводить нельзя) с признаком учёта `yes`, `no` или `ask` (по умолчанию `no`).
// `expense_articles` — подстрока названия статьи затрат (или договора у общих статей) и категория: стандартная или новая из этого же файла.
// `income_activities` — подстрока вида деятельности (субконто счёта 90) и категория дохода из закрытого списка (IncRetail, IncRent, IncOther).
// `supplier_advances` (необязательно) — категория, в которую идут непогашенные на отсечку авансы поставщикам (платёж без документа-основания, поставки
// ещё нет); без неё они остаются в «Требует проверки». Категория стандартная (не «Требует проверки») или объявленная в `categories`.
// `sales_exclusions` (необязательно) — отгрузки юрлицам, прошедшие через строки продаж магазинной базы (docs/design/store-sales-loader.md, раздел 9): код
// магазина, день и выручка строки в копейках; в сверку «база против учёта» они не идут, в выручку и маржу магазина остаются. Ledger-загрузка список не
// читает, его применяет `loadclient sales-load`; список входит в отпечаток правил, потому что отпечаток считается по байтам файла.
// Подстроки сравниваются как NormName: без регистра, пробелов и кавычек, ё как е. Порядок правил важен (первое совпадение).
const (
	rulesVersion = 1
	// MinRuleLen — подстрока короче этого слишком общая и совпадала бы со случайными статьями.
	MinRuleLen       = 3
	maxRuleLen       = 120
	maxRules         = 500
	maxNewCategories = 50
	maxCategoryName  = 64
	// MaxSalesExclusions — предел списка исключений из сверки; MaxExclusionKopecks — предел суммы одной записи (10 млрд ₽).
	MaxSalesExclusions  = 500
	MaxExclusionKopecks = 1_000_000_000_000
)

var salesStoreRE = regexp.MustCompile(`^[A-Z][A-Z0-9]{0,15}$`)

// ErrBadRules — файл правил не прошёл проверку; текст ошибки не содержит значений из файла.
var ErrBadRules = errors.New("правила категорий клиента")

// RuleCategory — новая категория расходов клиента.
type RuleCategory struct {
	Name       string `json:"name"`
	Deductible string `json:"deductible"`
}

// TextRule — подстрока и категория.
type TextRule struct {
	Contains string `json:"contains"`
	Category string `json:"category"`
	norm     string
}

// SalesExclusion — отгрузка юрлицу, которую нужно исключить из сверки продаж магазина с учётом: код магазина, день и выручка строки в копейках.
type SalesExclusion struct {
	Store         string    `json:"store"`
	Date          string    `json:"date"`
	AmountKopecks int64     `json:"amount_kopecks"`
	Day           time.Time `json:"-"`
}

// ClientRules — разобранный и проверенный файл правил.
type ClientRules struct {
	Version          int              `json:"version"`
	Categories       []RuleCategory   `json:"categories"`
	ExpenseArticles  []TextRule       `json:"expense_articles"`
	IncomeActivities []TextRule       `json:"income_activities"`
	SupplierAdvances string           `json:"supplier_advances"`
	SalesExclusions  []SalesExclusion `json:"sales_exclusions"`

	// SHA — sha256 байтов файла (64 символа).
	SHA string `json:"-"`
}

func rulesErr(format string, a ...any) error {
	return fmt.Errorf("%w: %s", ErrBadRules, fmt.Sprintf(format, a...))
}

// ParseRules разбирает и проверяет файл правил. Неизвестные поля, повтор категории, стандартное имя среди новых, правило с неизвестной категорией,
// слишком короткая подстрока, лишние объёмы — отказ. Ошибки называют номер и причину, но не значение из файла.
func ParseRules(data []byte) (*ClientRules, error) {
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	var r ClientRules
	if err := dec.Decode(&r); err != nil {
		return nil, rulesErr("файл не разобран как JSON нужного вида")
	}
	if dec.More() {
		return nil, rulesErr("после объекта в файле есть лишнее")
	}
	if r.Version != rulesVersion {
		return nil, rulesErr("version должна быть %d", rulesVersion)
	}
	if len(r.Categories) > maxNewCategories || len(r.ExpenseArticles) > maxRules || len(r.IncomeActivities) > maxRules {
		return nil, rulesErr("слишком много записей")
	}
	standard := map[string]bool{}
	for _, c := range ExpenseCategories {
		standard[c] = true
	}
	known := map[string]bool{}
	for c := range standard {
		known[c] = true
	}
	seen := map[string]bool{}
	for i := range r.Categories {
		c := &r.Categories[i]
		c.Name = strings.TrimSpace(c.Name)
		if n := utf8.RuneCountInString(c.Name); n < 1 || n > maxCategoryName {
			return nil, rulesErr("категория %d: имя от 1 до %d символов", i+1, maxCategoryName)
		}
		if standard[c.Name] || c.Name == CatCheck || NormName(c.Name) == NormName(CatCheck) {
			return nil, rulesErr("категория %d: имя совпадает со стандартной категорией загрузчика", i+1)
		}
		if seen[NormName(c.Name)] {
			return nil, rulesErr("категория %d: имя повторяется", i+1)
		}
		seen[NormName(c.Name)] = true
		switch c.Deductible {
		case "":
			c.Deductible = models.DeductibleNo
		case models.DeductibleYes, models.DeductibleNo, models.DeductibleAsk:
		default:
			return nil, rulesErr("категория %d: deductible должен быть yes, no или ask", i+1)
		}
		known[c.Name] = true
	}
	for i := range r.ExpenseArticles {
		t := &r.ExpenseArticles[i]
		if err := t.prepare("правило статьи", i+1); err != nil {
			return nil, err
		}
		if t.Category == CatCheck || !known[t.Category] {
			return nil, rulesErr("правило статьи %d: категория не стандартная и не объявлена в categories", i+1)
		}
	}
	r.SupplierAdvances = strings.TrimSpace(r.SupplierAdvances)
	if r.SupplierAdvances == CatCheck || (r.SupplierAdvances != "" && !known[r.SupplierAdvances]) {
		return nil, rulesErr("supplier_advances: категория не стандартная и не объявлена в categories")
	}
	for i := range r.IncomeActivities {
		t := &r.IncomeActivities[i]
		if err := t.prepare("правило дохода", i+1); err != nil {
			return nil, err
		}
		if t.Category != IncRetail && t.Category != IncRent && t.Category != IncOther {
			return nil, rulesErr("правило дохода %d: категория дохода только %q, %q или %q", i+1, IncRetail, IncRent, IncOther)
		}
	}
	if len(r.SalesExclusions) > MaxSalesExclusions {
		return nil, rulesErr("слишком много записей")
	}
	type exKey struct {
		store, date string
		amount      int64
	}
	seenEx := map[exKey]bool{}
	for i := range r.SalesExclusions {
		x := &r.SalesExclusions[i]
		x.Store = strings.TrimSpace(x.Store)
		if !salesStoreRE.MatchString(x.Store) {
			return nil, rulesErr("исключение %d: код магазина из заглавных латинских букв и цифр, до 16 символов", i+1)
		}
		d, err := time.Parse("2006-01-02", x.Date)
		if err != nil || d.Format("2006-01-02") != x.Date || d.Year() < 2000 || d.Year() > 2100 {
			return nil, rulesErr("исключение %d: нужна дата ГГГГ-ММ-ДД", i+1)
		}
		x.Day = d
		if x.AmountKopecks < 1 || x.AmountKopecks > MaxExclusionKopecks {
			return nil, rulesErr("исключение %d: сумма в копейках от 1 до %d", i+1, int64(MaxExclusionKopecks))
		}
		k := exKey{x.Store, x.Date, x.AmountKopecks}
		if seenEx[k] {
			return nil, rulesErr("исключение %d: повторяет прежнее", i+1)
		}
		seenEx[k] = true
	}
	sum := sha256.Sum256(data)
	r.SHA = hex.EncodeToString(sum[:])
	return &r, nil
}

func (t *TextRule) prepare(what string, n int) error {
	t.norm = NormName(t.Contains)
	if utf8.RuneCountInString(t.norm) < MinRuleLen {
		return rulesErr("%s %d: подстрока короче %d символов после нормализации", what, n, MinRuleLen)
	}
	if utf8.RuneCountInString(t.Contains) > maxRuleLen {
		return rulesErr("%s %d: подстрока длиннее %d символов", what, n, maxRuleLen)
	}
	t.Category = strings.TrimSpace(t.Category)
	return nil
}

// ReadRules читает файл правил; нет файла — (nil, nil): правил клиента нет, работают общие. Файл больше 256 КБ отвергается.
func ReadRules(path string) (*ClientRules, error) {
	st, err := os.Stat(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	if st.Size() > 256<<10 {
		return nil, rulesErr("файл больше 256 КБ")
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	return ParseRules(data)
}

// ExpenseCategory возвращает категорию по правилам клиента или "" (нил-получатель безопасен).
func (r *ClientRules) ExpenseCategory(text string) string {
	if r == nil {
		return ""
	}
	n := NormName(text)
	if n == "" {
		return ""
	}
	for _, t := range r.ExpenseArticles {
		if strings.Contains(n, t.norm) {
			return t.Category
		}
	}
	return ""
}

// AdvanceCategory — категория непогашенных авансов поставщикам: из файла правил или «Требует проверки» (нил-получатель безопасен).
func (r *ClientRules) AdvanceCategory() string {
	if r == nil || r.SupplierAdvances == "" {
		return CatCheck
	}
	return r.SupplierAdvances
}

// IncomeCategory возвращает категорию дохода по правилам клиента или "".
func (r *ClientRules) IncomeCategory(activity string) string {
	if r == nil {
		return ""
	}
	n := NormName(activity)
	if n == "" {
		return ""
	}
	for _, t := range r.IncomeActivities {
		if strings.Contains(n, t.norm) {
			return t.Category
		}
	}
	return ""
}

// Settings — признаки новых категорий для записи в базу (по порядку файла).
func (r *ClientRules) Settings() []models.ExpenseCategorySetting {
	if r == nil {
		return nil
	}
	out := make([]models.ExpenseCategorySetting, 0, len(r.Categories))
	for _, c := range r.Categories {
		out = append(out, models.ExpenseCategorySetting{Category: c.Name, Deductible: c.Deductible})
	}
	return out
}

// categoryByText — правила клиента, затем общие.
func categoryByText(r *ClientRules, text string) string {
	if c := r.ExpenseCategory(text); c != "" {
		return c
	}
	return CategoryByText(text)
}

// incomeCategory — правила клиента, затем общие.
func incomeCategory(r *ClientRules, activity string) string {
	if c := r.IncomeCategory(activity); c != "" {
		return c
	}
	return IncomeCategory(activity)
}

// ExclusionsOf — исключения из сверки одного магазина (нил-получатель безопасен).
func (r *ClientRules) ExclusionsOf(store string) []SalesExclusion {
	if r == nil {
		return nil
	}
	var out []SalesExclusion
	for _, x := range r.SalesExclusions {
		if x.Store == store {
			out = append(out, x)
		}
	}
	return out
}
