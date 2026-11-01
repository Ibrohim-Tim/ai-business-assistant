package insights

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// exFake — подставные отчёты о расходах: помнит вызовы, умеет сдвигать as_of на день вперёд у
// первых n вызовов по периоду; любой другой отчёт вызывать нельзя.
type exFake struct {
	byPeriod map[string]reports.ExpensesReport
	skew     map[string]int
	errs     map[string]error
	calls    []string
}

func (f *exFake) Expenses(_ context.Context, _ uuid.UUID, period string) (reports.ExpensesReport, error) {
	f.calls = append(f.calls, period)
	if err := f.errs[period]; err != nil {
		return reports.ExpensesReport{}, err
	}
	r, ok := f.byPeriod[period]
	if !ok {
		return reports.ExpensesReport{}, fmt.Errorf("exFake: неожиданный Expenses(%q)", period)
	}
	n := 0
	for _, c := range f.calls {
		if c == period {
			n++
		}
	}
	if f.skew[period] >= n && r.AsOf != nil {
		d := reports.Date(r.AsOf.Time().AddDate(0, 0, 1))
		r.AsOf = &d
	}
	return r, nil
}

func (*exFake) Balance(context.Context, uuid.UUID) (reports.BalanceReport, error) {
	panic("exFake: расходы не должны запрашивать баланс")
}
func (*exFake) Receivables(context.Context, uuid.UUID) (reports.ReceivablesReport, error) {
	panic("exFake: расходы не должны запрашивать дебиторку")
}
func (*exFake) Payables(context.Context, uuid.UUID) (reports.PayablesReport, error) {
	panic("exFake: расходы не должны запрашивать кредиторку")
}
func (*exFake) Deadlines(context.Context, uuid.UUID) (reports.DeadlinesReport, error) {
	panic("exFake: расходы не должны запрашивать сроки")
}
func (*exFake) Profit(context.Context, uuid.UUID, string) (reports.ProfitReport, error) {
	panic("exFake: расходы не должны запрашивать прибыль")
}

// exDataFrom — первый день данных в отчётах exReport: намного раньше любого проверяемого периода, поэтому
// покрытие полное и ответ /ask такой же, как до появления data_from. Тесты первого дня данных задают свой.
var exDataFrom = nd(2020, time.January, 1)

func exMonthKey(y int, m time.Month) string { return fmt.Sprintf("%04d-%02d", y, int(m)) }

func exReport(y int, m time.Month, toDay int, partial bool, cats ...reports.ExpenseCategory) reports.ExpensesReport {
	py, pm := previousOf(y, m)
	var total, prevTotal int64
	for _, c := range cats {
		total += c.AmountKopecks
		prevTotal += c.PreviousAmountKopecks
	}
	asOf := testAsOf
	dataFrom := exDataFrom
	return reports.ExpensesReport{
		AsOf:         &asOf,
		DataFrom:     &dataFrom,
		Period:       &reports.PeriodView{Key: exMonthKey(y, m), From: nd(y, m, 1), To: nd(y, m, toDay), Partial: partial},
		TotalKopecks: &total,
		Categories:   cats,
		Comparison: &reports.ExpensesComparison{
			Period:       reports.PeriodView{Key: exMonthKey(py, pm), From: nd(py, pm, 1), To: nd(py, pm, 28)},
			TotalKopecks: prevTotal,
		},
	}
}

// exComplete — август 2026 целиком (period "last_month"); база сравнения — предыдущие суммы.
func exComplete(cats ...reports.ExpenseCategory) *exFake {
	return &exFake{byPeriod: map[string]reports.ExpensesReport{"last_month": exReport(2026, time.August, 31, false, cats...)}}
}

// exPartial — сентябрь на 29-е (period "this_month") и август целиком, с которым он сравнивается.
func exPartial(cur, august []reports.ExpenseCategory) *exFake {
	return &exFake{byPeriod: map[string]reports.ExpensesReport{
		"this_month": exReport(2026, time.September, 29, true, cur...),
		"2026-08":    exReport(2026, time.August, 31, false, august...),
	}}
}

func exAsk(t *testing.T, f *exFake, period string, model Formulator) Answer {
	t.Helper()
	txCaptureLog(t)
	a, err := NewNarrator(model).Ask(context.Background(), f, uuid.New(), ReportExpenses, period, time.Second)
	if err != nil {
		t.Fatalf("Ask(expenses, %q): %v", period, err)
	}
	return a
}

func rs(kop int64) string { return askNorm(format.RublesShort(kop)) }

func exTexts(a Answer) []string {
	var out []string
	for _, f := range a.Findings {
		out = append(out, askNorm(f.Text))
	}
	return out
}

func exKinds(a Answer) []string {
	var out []string
	for _, f := range a.Findings {
		out = append(out, string(f.Kind))
	}
	return out
}

func wantList(t *testing.T, name string, got []string, want ...string) {
	t.Helper()
	if fmt.Sprint(got) != fmt.Sprint(want) {
		t.Errorf("%s:\n  есть      %q\n  ожидалось %q", name, got, want)
	}
}

const exBase = int64(100_000_000) // 1 млн ₽: проценты в копейках читаются сразу

func upText(change string, cur int64) string {
	return "Расходы за месяц выросли на " + change + ": " + rs(cur) + " против " + rs(exBase) + " месяцем ранее."
}
func downText(change string, cur int64) string {
	return "Расходы за месяц снизились на " + change + ": " + rs(cur) + " против " + rs(exBase) + " месяцем ранее."
}
func flatText(cur int64) string {
	return "Расходы за месяц существенно не изменились: " + rs(cur) + " против " + rs(exBase) + " месяцем ранее."
}

// --- итог за целый месяц ---

func TestExpensesTotalCompleteMonth(t *testing.T) {
	cases := []struct {
		name string
		cur  int64
		want string
	}{
		{"ровно +15% — без существенных изменений", 115_000_000, flatText(115_000_000)},
		{"+15% плюс копейка — рост, сработало по копейкам: «15,00%»", 115_000_001, upText("15,00%", 115_000_001)},
		{"15,0005% — округлилось бы до порога", 115_000_500, upText("15,00%", 115_000_500)},
		{"15,04%", 115_040_000, upText("15,04%", 115_040_000)},
		{"15,49%", 115_490_000, upText("15,49%", 115_490_000)},
		{"15,5% уже читается как 16%", 115_500_000, upText("16%", 115_500_000)},
		{"+33%", 133_000_000, upText("33%", 133_000_000)},
		{"удвоение", 200_000_000, upText("100%", 200_000_000)},
		{"ровно −15% — без существенных изменений", 85_000_000, flatText(85_000_000)},
		{"−15% и копейка — снижение «15,00%»", 84_999_999, downText("15,00%", 84_999_999)},
		{"−15,04%", 84_960_000, downText("15,04%", 84_960_000)},
		{"−15,49%", 84_510_000, downText("15,49%", 84_510_000)},
		{"−50%", 50_000_000, downText("50%", 50_000_000)},
		{"без изменений", 100_000_000, flatText(100_000_000)},
	}
	for _, c := range cases {
		a := exAsk(t, exComplete(cat("Аренда", c.cur, exBase)), "last_month", nil)
		if got := exTexts(a); len(got) == 0 || got[0] != c.want {
			t.Errorf("%s: первая находка %q, ожидалось %q", c.name, got, c.want)
		}
		if a.Findings[0].Kind != FindingExpensesChange {
			t.Errorf("%s: вид %s, ожидался expenses_change (и для «не изменились»)", c.name, a.Findings[0].Kind)
		}
	}
}

// --- итог за неполный месяц: к полному прошлому, только рост ---

func TestExpensesTotalPartialMonth(t *testing.T) {
	august := []reports.ExpenseCategory{cat("Аренда", exBase, 90_000_000)}
	partialUp := func(change string, cur int64) string {
		return "Расходы месяца уже " + rs(cur) + " — на " + change + " больше, чем за весь прошлый месяц (" + rs(exBase) + ")."
	}
	const stable = "Месяц ещё не закончен: расходы пока не превышают прошлый месяц более чем на 15% — ни в целом, ни по статьям. О снижении по неполному месяцу судить рано."

	cases := []struct {
		name string
		cur  int64
		want string
	}{
		{"ниже базы — вердикта о снижении нет", 90_000_000, stable},
		{"равно базе", 100_000_000, stable},
		{"ровно +15%", 115_000_000, stable},
		{"+15% плюс копейка", 115_000_001, partialUp("15,00%", 115_000_001)},
		{"+15,04%", 115_040_000, partialUp("15,04%", 115_040_000)},
		{"+15,5%", 115_500_000, partialUp("16%", 115_500_000)},
		{"+60%", 160_000_000, partialUp("60%", 160_000_000)},
	}
	for _, c := range cases {
		a := exAsk(t, exPartial([]reports.ExpenseCategory{cat("Аренда", c.cur, 0)}, august), "this_month", nil)
		if got := exTexts(a); len(got) == 0 || got[0] != c.want {
			t.Errorf("%s: первая находка %q, ожидалось %q", c.name, got, c.want)
		}
	}
	// «Stable» не говорит «без изменений» и не называет снижение.
	if strings.Contains(stable, "без изменений") || strings.Contains(stable, "снизил") {
		t.Error("stable обещает лишнее")
	}
}

// --- приоритет none / no_base / none_with_base ---

func TestExpensesNoneAndNoBasePriority(t *testing.T) {
	zeroAug := []reports.ExpenseCategory{}
	aug := []reports.ExpenseCategory{cat("Аренда", exBase, 0)}
	cases := []struct {
		name  string
		fake  *exFake
		per   string
		kinds []string
		texts []string
	}{
		{"целый: итог 0, база 0", exComplete(), "last_month",
			[]string{"expenses_none"}, []string{"В данных за этот период расходов нет."}},
		{"целый: итог 0, база > 0", exComplete(cat("Аренда", 0, exBase)), "last_month",
			[]string{"expenses_none_with_base"}, []string{"За период расходов в данных нет, а в прошлом периоде было " + rs(exBase) + "."}},
		{"целый: итог > 0, база 0", exComplete(cat("Аренда", exBase, 0)), "last_month",
			[]string{"expenses_total", "expenses_no_base"},
			[]string{"Расходы за август \u2014 " + rs(exBase) + ".", "Сравнить не с чем: расходов за прошлый период в данных нет."}},
		{"неполный: итог 0, база 0", exPartial(nil, zeroAug), "this_month",
			[]string{"expenses_none"}, []string{"В данных за этот месяц расходов пока нет."}},
		{"неполный: итог 0, база > 0 — прошлый период не упоминается", exPartial(nil, aug), "this_month",
			[]string{"expenses_none"}, []string{"В данных за этот месяц расходов пока нет."}},
		{"неполный: итог > 0, база 0", exPartial([]reports.ExpenseCategory{cat("Аренда", exBase, 0)}, zeroAug), "this_month",
			[]string{"expenses_total", "expenses_no_base"},
			[]string{"Расходы за 1" + dash + "29 сентября \u2014 " + rs(exBase) + ".", "Сравнить не с чем: расходов за прошлый период в данных нет."}},
	}
	for _, c := range cases {
		a := exAsk(t, c.fake, c.per, nil)
		wantList(t, c.name+" (виды)", exKinds(a), c.kinds...)
		wantList(t, c.name+" (тексты)", exTexts(a), c.texts...)
		if a.Source != SourceTemplate || a.Status != AnswerOK {
			t.Errorf("%s: %+v", c.name, a)
		}
	}
}

// «Прочее» может показаться при no_base, но не при none и не при none_with_base.
func TestExpensesOtherShareWithNoBaseButNotWithNone(t *testing.T) {
	withOther := []reports.ExpenseCategory{cat("Прочее", 30_000_000, 0), cat("Аренда", 70_000_000, 0)}
	a := exAsk(t, exComplete(withOther...), "last_month", nil)
	wantList(t, "no_base + Прочее", exKinds(a), "expenses_total", "expenses_no_base", "expenses_other_share")
	wantList(t, "no_base + Прочее (тексты)", exTexts(a),
		"Расходы за август \u2014 "+rs(100_000_000)+".",
		"Сравнить не с чем: расходов за прошлый период в данных нет.",
		"На статью «Прочее» приходится 30% расходов периода.")

	// none: итог 0 — «Прочего» нет по определению
	a = exAsk(t, exComplete(cat("Прочее", 0, 0), cat("Аренда", 0, 0)), "last_month", nil)
	wantList(t, "none", exKinds(a), "expenses_none")
	a = exAsk(t, exComplete(cat("Прочее", 0, 30_000_000), cat("Аренда", 0, 70_000_000)), "last_month", nil)
	wantList(t, "none_with_base", exKinds(a), "expenses_none_with_base")
}

// --- «Прочее» ---

func TestExpensesOtherShare(t *testing.T) {
	// суммы подобраны так, чтобы итог был равен базе и статьи не менялись (нет других находок)
	build := func(otherName string, other, rest int64) *exFake {
		return exComplete(cat(otherName, other, other), cat("Аренда", rest, rest))
	}
	cases := []struct {
		name  string
		fake  *exFake
		share string // пусто — находки нет
	}{
		{"ровно 20% — включительно", build("Прочее", 2_000_000, 8_000_000), "20%"},
		{"19,99999% — нет", build("Прочее", 1_999_999, 8_000_001), ""},
		{"20,00001% — да", build("Прочее", 2_000_001, 7_999_999), "20%"},
		{"23%", build("Прочее", 2_300_000, 7_700_000), "23%"},
		{"разное", build("Разное", 3_000_000, 7_000_000), "30%"},
		{"прочие расходы", build("Прочие расходы", 3_000_000, 7_000_000), "30%"},
		{"регистр и пробелы", build("  ПРОЧИЕ\u00a0\u00a0 Расходы ", 3_000_000, 7_000_000), "30%"},
		{"«Прочее (разное)» не считается", build("Прочее (разное)", 3_000_000, 7_000_000), ""},
		{"«Прочее» — единственная статья", exComplete(cat("Прочее", 5_000_000, 5_000_000)), ""},
		{"«Прочее» с нулевой суммой", build("Прочее", 0, 10_000_000), ""},
	}
	for _, c := range cases {
		a := exAsk(t, c.fake, "last_month", nil)
		has := false
		for _, f := range a.Findings {
			if f.Kind == FindingExpensesOtherShare {
				has = true
				if want := "На статью «"; !strings.HasPrefix(f.Text, want) || !strings.HasSuffix(f.Text, " "+c.share+" расходов периода.") {
					t.Errorf("%s: текст %q", c.name, f.Text)
				}
			}
		}
		if has != (c.share != "") {
			t.Errorf("%s: находка есть=%v, ожидалось %v (%v)", c.name, has, c.share != "", exTexts(a))
		}
	}

	// Из нескольких статей «прочего» берётся самая крупная.
	a := exAsk(t, exComplete(cat("Разное", 1_000_000, 1_000_000), cat("Прочее", 3_000_000, 3_000_000), cat("Аренда", 6_000_000, 6_000_000)), "last_month", nil)
	if got := exTexts(a); got[len(got)-1] != "На статью «Прочее» приходится 30% расходов периода." {
		t.Errorf("самая крупная: %q", got)
	}
}

// --- статьи: порядок, предел, сезонность, проценты, названия ---

func TestExpensesCategoriesOrderAndCap(t *testing.T) {
	// Итог вырос на 40%. Статьи: Реклама ×4 (Δ 300), Аренда +30% (Δ 30), Налоги −30% (Δ 30): два
	// самых весомых — реклама и затем по названию аренда; предел три находки.
	f := exComplete(
		cat("Аренда", 130_000_00, 100_000_00),
		cat("Налоги", 70_000_00, 100_000_00),
		cat("Реклама", 400_000_00, 100_000_00),
		cat("Прочее", 300_000_00, 300_000_00),
	)
	a := exAsk(t, f, "last_month", nil)
	wantList(t, "виды", exKinds(a), "expenses_change", "category_change", "category_change")
	if !strings.Contains(a.Findings[1].Text, "«Реклама»") || !strings.Contains(a.Findings[2].Text, "«Аренда»") {
		t.Errorf("порядок статей: %q", exTexts(a))
	}
	// «Прочее» (35%) в ответ не влезло: предел три находки.
	for _, k := range exKinds(a) {
		if k == "expenses_other_share" {
			t.Errorf("«Прочее» сверх предела: %v", exKinds(a))
		}
	}
	// Равный вес — по названию.
	f = exComplete(cat("Бета", 130_000_00, 100_000_00), cat("Альфа", 130_000_00, 100_000_00), cat("Гамма", 70_000_00, 100_000_00))
	a = exAsk(t, f, "last_month", nil)
	if !strings.Contains(a.Findings[1].Text, "«Альфа»") || !strings.Contains(a.Findings[2].Text, "«Бета»") {
		t.Errorf("равный вес, порядок по названию: %q", exTexts(a))
	}
}

// Сезонное подавление «Обзора» здесь не применяется: годом раньше отчёт даже не запрашивается.
func TestExpensesIgnoresSeasonalSuppressionAndOtherReports(t *testing.T) {
	f := exComplete(cat("Материалы", 384_000_00, 624_000_00), cat("Аренда", 180_000_00, 180_000_00))
	a := exAsk(t, f, "last_month", nil)
	if !strings.Contains(strings.Join(exTexts(a), " "), "«Материалы» снизились") {
		t.Errorf("снижение статьи пропало: %q", exTexts(a))
	}
	wantList(t, "запросы к отчётам", f.calls, "last_month")

	p := exPartial([]reports.ExpenseCategory{cat("Аренда", exBase, 0)}, []reports.ExpenseCategory{cat("Аренда", exBase, 90_000_000)})
	exAsk(t, p, "this_month", nil)
	wantList(t, "запросы при неполном месяце", p.calls, "this_month", "2026-08")
}

func TestExpensesCategoryPercentIsNeverTheThreshold(t *testing.T) {
	// Статья +15,0001%, итог тот же: на обеих находках «15,00%», а не «15%».
	f := exComplete(cat("Аренда", 115_000_100, exBase))
	a := exAsk(t, f, "last_month", nil)
	for i, text := range exTexts(a)[:2] {
		if !strings.Contains(text, "15,00%") {
			t.Errorf("находка %d: %q", i, text)
		}
	}
	// Снижение −15,04%: модуль, без минуса.
	f = exComplete(cat("Аренда", 84_960_000, exBase))
	a = exAsk(t, f, "last_month", nil)
	if got := exTexts(a)[1]; !strings.Contains(got, "снизились на 15,04%") {
		t.Errorf("снижение статьи: %q", got)
	}
}

func TestExpensesCategoryNameIsCleanedAndTruncationIsNoted(t *testing.T) {
	long := strings.Repeat("в", 80)
	f := exComplete(cat(long, 130_000_00, 100_000_00))
	a := exAsk(t, f, "last_month", nil)
	want := strings.Repeat("в", 59) + "…"
	if !strings.Contains(a.Findings[1].Text, "«"+want+"»") || strings.Contains(a.Findings[1].Text, strings.Repeat("в", 60)) {
		t.Errorf("название не усечено: %q", a.Findings[1].Text)
	}
	if n := countNotes(a, "Название статьи сокращено до 60 знаков."); n != 1 {
		t.Errorf("оговорка об усечении %d раз: %q", n, a.Notes)
	}

	// Невидимые символы и перевод строки в названии не доходят до ответа.
	f = exComplete(cat("Транс\u200bпорт\n и\u202e логистика", 130_000_00, 100_000_00))
	a = exAsk(t, f, "last_month", nil)
	if !strings.Contains(a.Findings[1].Text, "«Транспорт и логистика»") {
		t.Errorf("название не очищено: %q", a.Findings[1].Text)
	}
	if n := countNotes(a, "сокращено"); n != 0 {
		t.Errorf("оговорка об усечении без усечения: %q", a.Notes)
	}

	// Две усечённые статьи — одна оговорка.
	f = exComplete(cat(long, 150_000_00, 100_000_00), cat(long+"я", 140_000_00, 100_000_00))
	a = exAsk(t, f, "last_month", nil)
	if n := countNotes(a, "Название статьи сокращено до 60 знаков."); n != 1 {
		t.Errorf("оговорка об усечении при двух статьях %d раз: %q", n, a.Notes)
	}

	// Усечённая статья не вошла в ответ (предел три) — и оговорки нет.
	f = exComplete(cat("Аа", 200_000_00, 100_000_00), cat("Бб", 190_000_00, 100_000_00), cat(long, 120_000_00, 100_000_00))
	a = exAsk(t, f, "last_month", nil)
	if n := countNotes(a, "сокращено"); n != 0 {
		t.Errorf("оговорка об усечении невидимой статьи: %q", a.Notes)
	}

	// Усечённое название «Прочего» тоже попадает под оговорку.
	f = exComplete(cat(long, 5_000_000, 5_000_000), cat("Аренда", 5_000_000, 5_000_000))
	// длинное название не из списка «прочего»: находки нет
	a = exAsk(t, f, "last_month", nil)
	for _, k := range exKinds(a) {
		if k == "expenses_other_share" {
			t.Errorf("длинное название принято за «Прочее»")
		}
	}
	// пустое название статьи
	f = exComplete(cat("  \n ", 130_000_00, 100_000_00))
	a = exAsk(t, f, "last_month", nil)
	if !strings.Contains(a.Findings[1].Text, "«без названия»") {
		t.Errorf("пустое название: %q", a.Findings[1].Text)
	}
}

// --- notes ---

func TestExpensesNotes(t *testing.T) {
	a := exAsk(t, exComplete(cat("Аренда", exBase, exBase)), "last_month", nil)
	wantList(t, "notes целого месяца", a.Notes,
		"Период: август"+nb+"2026 (весь месяц); сравнение с июлем"+nb+"2026.", "Сезонные колебания не учитываются.")

	p := exPartial([]reports.ExpenseCategory{cat("Аренда", exBase, 0)}, []reports.ExpenseCategory{cat("Аренда", exBase, 90_000_000)})
	a = exAsk(t, p, "this_month", nil)
	wantList(t, "notes неполного месяца", a.Notes,
		"Период: 1"+dash+"29"+nb+"сентября"+nb+"2026, месяц не закончен; сравнение с полным августом"+nb+"2026.", "Сезонные колебания не учитываются.")

	// 1 сентября
	p = exPartial([]reports.ExpenseCategory{cat("Аренда", exBase, 0)}, []reports.ExpenseCategory{cat("Аренда", exBase, 90_000_000)})
	r := p.byPeriod["this_month"]
	r.Period.To = nd(2026, time.September, 1)
	p.byPeriod["this_month"] = r
	a = exAsk(t, p, "this_month", nil)
	if a.Notes[0] != "Период: 1"+nb+"сентября"+nb+"2026, месяц только начался; сравнение с полным августом"+nb+"2026." {
		t.Errorf("1 сентября: %q", a.Notes[0])
	}

	// Ответ ok несёт as_of отчёта; нет данных — только фиксированный текст и пустые списки.
	if a.AsOf == nil || a.Status != AnswerOK {
		t.Errorf("ответ: %+v", a)
	}
}

func TestExpensesNoData(t *testing.T) {
	f := &exFake{byPeriod: map[string]reports.ExpensesReport{"this_month": {}}}
	a := exAsk(t, f, "this_month", nil)
	if a.Status != AnswerNoData || a.AsOf != nil || a.Source != SourceTemplate || len(a.Notes) != 0 || a.Notes == nil ||
		len(a.Findings) != 1 || a.Findings[0].Kind != FindingNoData || a.Findings[0].Text != StatusText(Evaluation{}) {
		t.Errorf("%+v", a)
	}
	if expensesNoData != StatusText(Evaluation{}) {
		t.Errorf("тексты «нет данных» разошлись: %q и %q", expensesNoData, StatusText(Evaluation{}))
	}
}

// --- ошибки и согласование as_of ---

func TestExpensesErrorsAndSkew(t *testing.T) {
	txCaptureLog(t)
	n := NewNarrator(nil)
	ask := func(f *exFake, period string) (Answer, error) {
		return n.Ask(context.Background(), f, uuid.New(), ReportExpenses, period, time.Second)
	}

	// Месяц позже as_of: ошибка отчёта доходит как есть (handler отвечает 400).
	f := &exFake{errs: map[string]error{"2099-01": reports.ErrInvalidPeriod}}
	if _, err := ask(f, "2099-01"); !errors.Is(err, reports.ErrInvalidPeriod) {
		t.Errorf("ошибка периода: %v", err)
	}
	// Сбой отчёта — внутренняя ошибка.
	f = &exFake{errs: map[string]error{"last_month": errors.New("db down")}}
	if _, err := ask(f, "last_month"); err == nil {
		t.Error("сбой отчёта проглочен")
	}
	// Сбой отчёта за прошлый месяц при неполном тоже ошибка.
	p := exPartial([]reports.ExpenseCategory{cat("Аренда", exBase, 0)}, nil)
	p.errs = map[string]error{"2026-08": errors.New("db down")}
	if _, err := ask(p, "this_month"); err == nil {
		t.Error("сбой отчёта за прошлый месяц проглочен")
	}

	// as_of разошёлся один раз — сбор повторён, ответ получен.
	p = exPartial([]reports.ExpenseCategory{cat("Аренда", exBase, 0)}, []reports.ExpenseCategory{cat("Аренда", exBase, 90_000_000)})
	p.skew = map[string]int{"2026-08": 1}
	a, err := ask(p, "this_month")
	if err != nil || a.Status != AnswerOK {
		t.Fatalf("один сдвиг as_of: %+v, %v", a, err)
	}
	wantList(t, "повторный сбор", p.calls, "this_month", "2026-08", "this_month", "2026-08")

	// Расхождение осталось — ошибка, а не ответ по несогласованным данным.
	p = exPartial([]reports.ExpenseCategory{cat("Аренда", exBase, 0)}, []reports.ExpenseCategory{cat("Аренда", exBase, 90_000_000)})
	for _, skew := range []int{2, 5} {
		p.skew = map[string]int{"2026-08": skew}
		if _, err := ask(p, "this_month"); !errors.Is(err, errExpensesOutOfSync) {
			t.Errorf("расхождение as_of в %d сборах: %v, ожидалась ошибка (повтор один)", skew, err)
		}
	}
}

// --- модель ---

func TestExpensesOnlyTheFirstFindingGoesToTheModel(t *testing.T) {
	model := &txFormulator{out: "Расходы за месяц увеличились на {change}: {amount} против {previous} месяцем ранее."}
	f := exComplete(cat("Аренда", 130_000_000, exBase))
	a := exAsk(t, f, "last_month", model)
	if model.calls() != 1 || a.Source != SourceLLM {
		t.Fatalf("вызовов модели %d, источник %s", model.calls(), a.Source)
	}
	if got := exTexts(a)[0]; got != "Расходы за месяц увеличились на 30%: "+rs(130_000_000)+" против "+rs(exBase)+" месяцем ранее." {
		t.Errorf("главная: %q", got)
	}
	if !strings.HasPrefix(exTexts(a)[1], "Расходы по статье «Аренда» выросли на 30%") {
		t.Errorf("вторая находка должна быть шаблоном: %q", exTexts(a)[1])
	}

	// Фиксированные фразы модель не вызывают.
	for name, f := range map[string]*exFake{
		"none":      exComplete(),
		"none_base": exComplete(cat("Аренда", 0, exBase)),
		"no_base":   exComplete(cat("Аренда", exBase, 0)),
		"stable":    exPartial([]reports.ExpenseCategory{cat("Аренда", 90_000_000, 0)}, []reports.ExpenseCategory{cat("Аренда", exBase, 90_000_000)}),
	} {
		per := "last_month"
		if name == "stable" {
			per = "this_month"
		}
		m := &txFormulator{out: "x"}
		a := exAsk(t, f, per, m)
		if m.calls() != 0 || a.Source != SourceTemplate {
			t.Errorf("%s: вызовов модели %d, источник %s", name, m.calls(), a.Source)
		}
	}
}

// Рост статьи в неполном месяце (первая находка, итог ≈ −29%) формулируется только шаблоном: модель не
// вызывается, источник template, текст равен шаблону с подставленными значениями. По прочтению ответа
// сквозного прогона 2026-10-31 («по полной статье»), частота не измерена.
func TestExpensesPartialCategoryGrowthNeverCallsTheModel(t *testing.T) {
	f := exPartial(
		[]reports.ExpenseCategory{cat("Аренда", 130_000_000, 0), cat("Реклама", 5_000_000, 0)},
		[]reports.ExpenseCategory{cat("Аренда", 100_000_000, 0), cat("Реклама", 90_000_000, 0)})
	model := &txFormulator{out: "ответ, который не должен быть использован"}
	a := exAsk(t, f, "this_month", model)
	if model.calls() != 0 || a.Source != SourceTemplate {
		t.Fatalf("вызовов модели %d, источник %s", model.calls(), a.Source)
	}
	want := "Расходы по статье «Аренда» уже " + rs(130_000_000) + " — на 30% больше, чем за весь прошлый месяц (" + rs(100_000_000) + ")."
	if got := exTexts(a); len(got) == 0 || got[0] != want {
		t.Errorf("главная находка: %q, ожидалось %q", got, want)
	}
	if a.Findings[0].Kind != FindingKind(RuleCategoryChange) {
		t.Errorf("вид главной находки %q, ожидался category_change", a.Findings[0].Kind)
	}
}

// В запрос к модели не попадает ничего клиентского: ни цифр, ни названий статей, ни периода.
func TestExpensesRequestsHaveNoClientData(t *testing.T) {
	const secret = "Секретная Яблонеград 98765"
	scenarios := map[string]*exFake{
		// первой идёт итог
		"итог": exComplete(cat(secret, 130_000_000, exBase)),
		// итог неполного месяца не превысил порог (≈ +8%), первой идёт статья со скачком (удвоение):
		// рост статьи в неполном месяце идёт только по шаблону, скачок в неполном месяце через модель
		"статья": exPartial(
			[]reports.ExpenseCategory{cat(secret, 200_000_000, 0), cat("Реклама", 5_000_000, 0)},
			[]reports.ExpenseCategory{cat(secret, 100_000_000, 0), cat("Реклама", 90_000_000, 0)}),
	}
	for name, f := range scenarios {
		per := "last_month"
		if name == "статья" {
			per = "this_month"
		}
		model := &txFormulator{out: "ответ"}
		exAsk(t, f, per, model)
		if model.calls() != 1 {
			t.Fatalf("%s: модель вызвана %d раз", name, model.calls())
		}
		req := model.reqs[0]
		all := req.System + "\n" + req.User
		if txContainsDigit(all) {
			t.Errorf("%s: в запросе цифра: %s", name, req.User)
		}
		for _, leak := range []string{"Секретная", "Яблонеград", "98765", "тыс.", "млн", "₽", "%", "август", "сентябр", "2026", "Реклама", "last_month", "this_month"} {
			if strings.Contains(all, leak) {
				t.Errorf("%s: в запросе данные клиента %q: %s", name, leak, req.User)
			}
		}
		if name == "статья" && !strings.Contains(req.User, `"category_kind":"other"`) {
			t.Errorf("вид статьи в запросе должен быть other: %s", req.User)
		}
		for _, stem := range append(append([]string(nil), incomeWords...), "не вырос", "не снизил") {
			if strings.Contains(req.User, stem) {
				t.Errorf("%s: запретная основа %q попала в запрос: %s", name, stem, req.User)
			}
		}
	}
}

// Вид статьи для модели в /ask всегда other, а не «аренда»; в «Обзоре» остаётся прежний.
func TestAskCategoryPhraseKindIsOther(t *testing.T) {
	f := NewFlag(RuleCategoryChange, TierChange, "Аренда", 600_000_00, CategoryChangeFacts{
		Kind: format.KindRent, CurrentKopecks: 240_000_00, PreviousKopecks: 180_000_00, ChangeBps: ptrInt(3333),
	})
	ask, _ := askCategoryPhrase(f)
	card := PhraseFor(f)
	if ask.Meaning.CategoryKind != format.KindOther || card.Meaning.CategoryKind != format.KindRent {
		t.Errorf("вид статьи: /ask %q, «Обзор» %q; ожидались other и rent", ask.Meaning.CategoryKind, card.Meaning.CategoryKind)
	}
	if ask.Template != card.Template {
		t.Errorf("шаблон категории изменился: %q и %q", ask.Template, card.Template)
	}
}

func ptrInt(v int) *int { return &v }
