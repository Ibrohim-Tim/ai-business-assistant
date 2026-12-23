package import1c

import (
	"fmt"
	"sort"
	"strings"
)

// Shares — доли «Требует проверки» и «Прочее» в расходах и «Прочее» в доходах набора строк (в копейках). Показывает, насколько правила
// клиента сузили неопределённость; сами названия статей сюда не входят.
type Shares struct {
	ExpenseTotal, ExpenseCheck, ExpenseOther int64
	IncomeTotal, IncomeOther                 int64
}

// SharesOf считает доли по строкам расходов и доходов.
func SharesOf(r Rows) Shares {
	var s Shares
	for _, e := range r.Expenses {
		s.ExpenseTotal += e.AmountKopecks
		switch e.Category {
		case CatCheck:
			s.ExpenseCheck += e.AmountKopecks
		case CatOther:
			s.ExpenseOther += e.AmountKopecks
		}
	}
	for _, i := range r.Incomes {
		s.IncomeTotal += i.AmountKopecks
		if i.Category == IncOther {
			s.IncomeOther += i.AmountKopecks
		}
	}
	return s
}

// percentTenths — доля part от total в десятых долях процента, округление к ближайшему (половина вверх); total ≤ 0 даёт 0.
func percentTenths(part, total int64) int64 {
	if total <= 0 {
		return 0
	}
	return (part*1000 + total/2) / total
}

// String — одна строка без названий: «расходы: Требует проверки 9,6%, Прочее 17,3%; доходы: Прочее 0,0%».
func (s Shares) String() string {
	f := func(part, total int64) string {
		p := percentTenths(part, total)
		return fmt.Sprintf("%d,%d%%", p/10, p%10)
	}
	return fmt.Sprintf("расходы: «Требует проверки» %s, «Прочее» %s; доходы: «Прочее» %s",
		f(s.ExpenseCheck, s.ExpenseTotal), f(s.ExpenseOther, s.ExpenseTotal), f(s.IncomeOther, s.IncomeTotal))
}

// Suggestion — нераспознанная статья (или причина) с числом платежей и суммой.
type Suggestion struct {
	Key    string
	Count  int
	Amount int64
}

// Suggestions — нераспознанные статьи по убыванию суммы (при равенстве по ключу), у которых платежей не меньше minCount. Это кандидаты в
// правила клиента; названия лежат только в личном файле, который пишет вызывающий.
func Suggestions(r *Result, minCount int) []Suggestion {
	return suggestionsOf(r.Unrecognized, r.UnrecognizedCount, minCount)
}

// OtherSuggestions — статьи счёта 91, ушедшие в «Прочее» (общие правила на этом счёте знают только банк), в том же порядке и с тем же порогом.
func OtherSuggestions(r *Result, minCount int) []Suggestion {
	return suggestionsOf(r.OtherArticles, r.OtherCount, minCount)
}

func suggestionsOf(sums map[string]int64, counts map[string]int, minCount int) []Suggestion {
	var out []Suggestion
	for k, v := range sums {
		if n := counts[k]; n >= minCount && v > 0 && !strings.HasPrefix(k, "(") {
			out = append(out, Suggestion{Key: k, Count: n, Amount: v})
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Amount != out[j].Amount {
			return out[i].Amount > out[j].Amount
		}
		return out[i].Key < out[j].Key
	})
	return out
}

// Rubles — рубли без копеек (для личных файлов и вывода счётчиков).
func Rubles(k int64) string { return rubles(k) }
