package reports

import (
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

// Охрана «расходы читаются только через EffectiveExpensesSQL» (аудит 2026-12-15, этап А1). Категория платежа всегда эффективная
// (исправление, затем правило, затем загруженная); сырая таблица `expenses` или `incomes` в SQL допустима только там, где из неё
// берутся дата или сумма, но не категория. Новое чтение расходов, не названное в списке, роняет тест: либо оно идёт через
// EffectiveExpensesSQL, либо его добавляют сюда вместе с причиной.
//
// Разбор исключений (по коду, цифры экранов не меняются):
//   - reports/expense_category.go: определение EffectiveExpensesSQL (подзапрос читает `expenses`) и две выборки долей магазинов
//     (`expenseTable`, `incomeTable`): берут только дату и сумму доли, категории в них нет;
//   - reports/expenses_category.go: список статей для выбора (`ExpenseCategoryChoices`): нужны загруженные названия статей плюс
//     исправления и правила, эффективная категория тут не нужна;
//   - reports/expenses_overview.go: `MIN(date)` для режима «Всё»: дата платежа не зависит от категории;
//   - stores/service.go: суммы долей по магазинам и сотрудникам; дата берётся из строки платежа или дохода, сумма из доли, а
//     категория по магазину читается через EffectiveExpensesSQL (`stores/service.go` строка с `GROUP BY x.category`);
//   - demoenrich/margin.go: выдуманная свёртка продаж строится по датам и суммам долей дохода магазинов, категории в ней нет;
//   - control/findings.go: «прирост кассы» сравнивает кассу с выручкой компании за окно в месяцах: берёт сумму `incomes` по компании
//     без деления на магазины (как и `reports.IncomeWindow`, окно у неё в днях, а у правила в месяцах).
var rawReadAllowed = map[string]int{
	"internal/control/findings.go":          1, // incomes: сумма по компании за окно в месяцах
	"internal/control/salesfindings.go":     2, // incomes: выручка учёта по месяцам и последний день выручки для сверки с продажами баз, категория не нужна
	"internal/demoenrich/margin.go":         1, // incomes: дата и сумма доли магазина для выдуманной свёртки продаж, категории нет
	"internal/demoenrich/sales.go":          1, // incomes: сумма по дням, из неё делятся продажи выдуманных магазинов третьего демо-клиента, категории нет
	"internal/reports/expense_category.go":  3, // определение подзапроса, expenseTable, incomeTable
	"internal/reports/expenses_category.go": 1, // список статей для выбора
	"internal/reports/expenses_overview.go": 1, // MIN(date) для «Всё»
	"internal/stores/service.go":            5, // суммы долей по датам платежей и доходов
}

var rawRead = regexp.MustCompile(`(?i)\b(?:from|join)\s+(?:expenses|incomes)\b`)

func TestExpensesAreReadOnlyThroughTheEffectiveSubquery(t *testing.T) {
	root := filepath.Join("..", "..")
	found := map[string]int{}
	err := filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			if d.Name() == "tools" || d.Name() == "vendor" {
				return filepath.SkipDir
			}
			return nil
		}
		if !strings.HasSuffix(path, ".go") || strings.HasSuffix(path, "_test.go") {
			return nil
		}
		src, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		if n := len(rawRead.FindAll(src, -1)); n > 0 {
			rel, _ := filepath.Rel(root, path)
			found[filepath.ToSlash(rel)] = n
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	for file, n := range found {
		want, ok := rawReadAllowed[file]
		switch {
		case !ok:
			t.Errorf("%s: %d чтений сырых expenses/incomes вне списка; читайте расходы через reports.EffectiveExpensesSQL или внесите файл в rawReadAllowed с причиной", file, n)
		case want != n:
			t.Errorf("%s: чтений сырых expenses/incomes %d, в списке %d; проверьте, что новое чтение не берёт категорию, и поправьте список", file, n, want)
		}
	}
	for file := range rawReadAllowed {
		if _, ok := found[file]; !ok {
			t.Errorf("%s есть в rawReadAllowed, но сырых чтений в нём нет; уберите из списка", file)
		}
	}
}

func TestRawReadPatternSeesTheKnownReads(t *testing.T) {
	// положительный контроль: регулярное выражение находит настоящие формы записи
	for _, s := range []string{"SELECT 1 FROM expenses WHERE", "JOIN expenses x ON", "from incomes i", "FROM\n\texpenses e"} {
		if !rawRead.MatchString(s) {
			t.Errorf("шаблон не нашёл %q", s)
		}
	}
	for _, s := range []string{"FROM expense_allocations a", "FROM expense_fixes", "FROM incomes_by_store", "expenses_by_store"} {
		if rawRead.MatchString(s) {
			t.Errorf("шаблон ложно нашёл %q", s)
		}
	}
}
