package insights

import (
	"context"
	"errors"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// Правдивость «первого дня данных» (data_from) в /ask по расходам. Данные есть с даты первого снимка
// остатка: период, который начинается раньше неё, покрыт неполно, и сравнение с ним (или его итог как
// «полный») было бы неправдой. Вердикт выносится, только если известно, что данные есть за весь
// период и за всю базу сравнения.

// withNbsp ставит неразрывные пробелы вместо «~»: так же строится ожидание в format.TestLongDate. Тексты с датами
// сравниваются без askNorm, чтобы замена неразрывного пробела обычным не прошла незамеченной.
func withNbsp(s string) string { return strings.ReplaceAll(s, "~", "\u00a0") }

// dfTexts — тексты находок как есть, без нормализации пробелов.
func dfTexts(a Answer) []string {
	var out []string
	for _, f := range a.Findings {
		out = append(out, f.Text)
	}
	return out
}

func dfDate(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 0, 0, 0, 0, time.UTC) }

func dfPtr(y int, m time.Month, d int) *reports.Date {
	v := nd(y, m, d)
	return &v
}

func dfView(from, to time.Time) reports.PeriodView {
	return reports.PeriodView{Key: exMonthKey(from.Year(), from.Month()), From: reports.Date(from), To: reports.Date(to)}
}

// --- предикат покрытия ---

// periodCoverage(период, data_from): весь период с data_from или позже — полное покрытие; data_from
// внутри периода (в том числе в его последний день) — частичное; весь период раньше data_from —
// данных не было; data_from неизвестна — покрытие неизвестно.
func TestPeriodCoverageTable(t *testing.T) {
	from, to := dfDate(2026, time.August, 1), dfDate(2026, time.August, 31)
	period := dfView(from, to)
	cases := []struct {
		name     string
		dataFrom *reports.Date
		want     coverage
	}{
		{"данные давно", dfPtr(2025, time.January, 1), coverageFull},
		{"день накануне начала", dfPtr(2026, time.July, 31), coverageFull},
		{"данные с первого дня периода", dfPtr(2026, time.August, 1), coverageFull},
		{"данные со второго дня", dfPtr(2026, time.August, 2), coveragePartial},
		{"данные с середины", dfPtr(2026, time.August, 15), coveragePartial},
		{"данные с последнего дня", dfPtr(2026, time.August, 31), coveragePartial},
		{"данные со следующего дня после конца", dfPtr(2026, time.September, 1), coverageNone},
		{"данные через год", dfPtr(2027, time.August, 15), coverageNone},
		{"начало данных неизвестно", nil, coverageUnknown},
	}
	for _, c := range cases {
		if got := periodCoverage(period, c.dataFrom); got != c.want {
			t.Errorf("%s: periodCoverage = %v, ожидалось %v", c.name, got, c.want)
		}
	}
}

// Период из одного дня: либо покрыт, либо нет, «частичного» покрытия у него быть не может.
func TestPeriodCoverageOneDayPeriod(t *testing.T) {
	day := dfDate(2026, time.September, 1)
	period := dfView(day, day)
	for name, c := range map[string]struct {
		dataFrom *reports.Date
		want     coverage
	}{
		"данные накануне":          {dfPtr(2026, time.August, 31), coverageFull},
		"данные в этот день":       {dfPtr(2026, time.September, 1), coverageFull},
		"данные на следующий день": {dfPtr(2026, time.September, 2), coverageNone},
	} {
		if got := periodCoverage(period, c.dataFrom); got != c.want {
			t.Errorf("%s: %v, ожидалось %v", name, got, c.want)
		}
	}
}

// Независимый эталон: перебор дней периода. Если все дни не раньше data_from — полное, если ни одного —
// «не было», иначе частичное. Проверяется для периодов разной длины и каждой data_from вокруг них.
func TestPeriodCoverageMatchesDayByDayOracle(t *testing.T) {
	start := dfDate(2026, time.February, 20)
	for length := 1; length <= 12; length++ {
		from := start
		to := start.AddDate(0, 0, length-1)
		for shift := -3; shift <= length+3; shift++ {
			df := from.AddDate(0, 0, shift)
			dataFrom := reports.Date(df)

			covered := 0
			for d := from; !d.After(to); d = d.AddDate(0, 0, 1) {
				if !d.Before(df) {
					covered++
				}
			}
			want := coveragePartial
			switch covered {
			case length:
				want = coverageFull
			case 0:
				want = coverageNone
			}
			if got := periodCoverage(dfView(from, to), &dataFrom); got != want {
				t.Errorf("период %s..%s, data_from %s: %v, эталон %v",
					from.Format("2006-01-02"), to.Format("2006-01-02"), df.Format("2006-01-02"), got, want)
			}
		}
	}
}

// Границы месяцев и високосный февраль не влияют: сравниваются даты, а не «номер дня».
func TestPeriodCoverageAcrossMonthAndYearBoundaries(t *testing.T) {
	period := dfView(dfDate(2028, time.February, 1), dfDate(2028, time.February, 29))
	for name, c := range map[string]struct {
		dataFrom *reports.Date
		want     coverage
	}{
		"1 февраля":  {dfPtr(2028, time.February, 1), coverageFull},
		"29 февраля": {dfPtr(2028, time.February, 29), coveragePartial},
		"1 марта":    {dfPtr(2028, time.March, 1), coverageNone},
		"31 января":  {dfPtr(2028, time.January, 31), coverageFull},
		"тот же день годом раньше": {dfPtr(2027, time.February, 15), coverageFull},
		"тот же день годом позже":  {dfPtr(2029, time.February, 15), coverageNone},
	} {
		if got := periodCoverage(period, c.dataFrom); got != c.want {
			t.Errorf("%s: %v, ожидалось %v", name, got, c.want)
		}
	}
}

// --- ответ /ask по расходам ---

// dfReport — отчёт за месяц y-m (до дня toDay) с явным первым днём данных и сравнением с настоящим
// предыдущим периодом: целый месяц сравнивается с целым предыдущим, неполный — со срезом той же длины.
func dfReport(y int, m time.Month, toDay int, partial bool, dataFrom *reports.Date, cats ...reports.ExpenseCategory) reports.ExpensesReport {
	r := exReport(y, m, toDay, partial, cats...)
	py, pm := previousOf(y, m)
	prevFrom := dfDate(py, pm, 1)
	prevTo := prevFrom.AddDate(0, 1, -1)
	if partial {
		prevTo = dfDate(py, pm, toDay)
	}
	r.Comparison.Period = reports.PeriodView{Key: exMonthKey(py, pm), From: reports.Date(prevFrom), To: reports.Date(prevTo)}
	r.DataFrom = dataFrom
	return r
}

// dfComplete — август 2026 целиком (last_month) и июль целиком в сравнении.
func dfComplete(dataFrom *reports.Date, cats ...reports.ExpenseCategory) *exFake {
	return &exFake{byPeriod: map[string]reports.ExpensesReport{
		"last_month": dfReport(2026, time.August, 31, false, dataFrom, cats...),
	}}
}

// dfPartial — сентябрь на 29-е (this_month) и август целиком, с которым сентябрь сравнивается.
func dfPartial(dataFrom *reports.Date, cur, august []reports.ExpenseCategory) *exFake {
	return &exFake{byPeriod: map[string]reports.ExpensesReport{
		"this_month": dfReport(2026, time.September, 29, true, dataFrom, cur...),
		"2026-08":    dfReport(2026, time.August, 31, false, dataFrom, august...),
	}}
}

const (
	textDataUnknown    = "Неизвестно, с какого дня есть данные, поэтому оценить расходы за период нельзя."
	kindDataUnknown    = "expenses_data_unknown"
	kindNoDataYet      = "expenses_no_data_yet"
	kindDataFrom       = "expenses_data_from"
	kindBaseIncomplete = "expenses_base_incomplete"
	kindBaseBefore     = "expenses_base_before_data"
	kindTotal          = "expenses_total"
)

func dfNoteless(t *testing.T, name string, a Answer) {
	t.Helper()
	if a.Status != AnswerOK || a.AsOf == nil || a.Notes == nil || len(a.Notes) != 0 {
		t.Errorf("%s: статус %q, as_of %v, пояснения %q: ожидались ok, as_of из отчёта и пустой (не nil) список пояснений",
			name, a.Status, a.AsOf, a.Notes)
	}
}

// Данных хватает на период и на базу: ответ прежний, с итогом и сравнением (data_from лишь не мешает).
func TestAskExpensesDataFromCoveringEverythingChangesNothing(t *testing.T) {
	cats := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000)}
	for name, df := range map[string]*reports.Date{
		"данные давно":              dfPtr(2025, time.January, 1),
		"данные с первого дня базы": dfPtr(2026, time.July, 1),
	} {
		a := exAsk(t, dfComplete(df, cats...), "last_month", nil)
		got := exTexts(a)
		if len(got) == 0 || got[0] != upText("30%", 130_000_000) {
			t.Errorf("%s: главная находка %q", name, got)
		}
		if k := exKinds(a); k[0] != "expenses_change" {
			t.Errorf("%s: виды находок %q", name, k)
		}
		if len(a.Notes) != 2 {
			t.Errorf("%s: пояснения %q: период и сезонная оговорка, как раньше", name, a.Notes)
		}
	}
	// Неполный месяц: август покрыт с первого дня.
	a := exAsk(t, dfPartial(dfPtr(2026, time.August, 1),
		[]reports.ExpenseCategory{cat("Аренда", 130_000_000, 0)},
		[]reports.ExpenseCategory{cat("Аренда", 100_000_000, 0)}), "this_month", nil)
	if k := exKinds(a); len(k) == 0 || k[0] != "expenses_change" {
		t.Errorf("неполный месяц, база покрыта: виды %q", k)
	}
}

// Без data_from при известном as_of данные не оцениваются: вердикта и сравнений нет.
func TestAskExpensesUnknownDataFromGivesNoVerdict(t *testing.T) {
	cats := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000), cat("Прочее", 90_000_000, 0)}
	for name, f := range map[string]*exFake{
		"целый месяц":    dfComplete(nil, cats...),
		"неполный месяц": dfPartial(nil, cats, cats),
	} {
		period := "last_month"
		if name == "неполный месяц" {
			period = "this_month"
		}
		model := &txFormulator{out: "Расходы выросли на 30%."}
		a := exAsk(t, f, period, model)
		wantList(t, name+": тексты", dfTexts(a), textDataUnknown)
		wantList(t, name+": виды", exKinds(a), kindDataUnknown)
		if model.calls() != 0 || a.Source != SourceTemplate {
			t.Errorf("%s: вызовов модели %d, источник %q: фраза только по шаблону", name, model.calls(), a.Source)
		}
		dfNoteless(t, name, a)
	}
}

// Ветка 3: весь период раньше первого дня данных. Приоритетнее любых сумм, в том числе нулевых.
func TestAskExpensesPeriodBeforeDataStart(t *testing.T) {
	want := withNbsp("Данных за этот период ещё не было: они начинаются с 1~сентября~2026~года.")
	for name, cats := range map[string][]reports.ExpenseCategory{
		"с расходами":   {cat("Аренда", 130_000_000, 100_000_000)},
		"без расходов":  {cat("Аренда", 0, 0)},
		"только прочее": {cat("Прочее", 50_000_000, 0), cat("Аренда", 10_000_000, 0)},
	} {
		model := &txFormulator{out: "ответ, который не должен быть использован"}
		a := exAsk(t, dfComplete(dfPtr(2026, time.September, 1), cats...), "last_month", model)
		wantList(t, name+": тексты", dfTexts(a), want)
		wantList(t, name+": виды", exKinds(a), kindNoDataYet)
		if model.calls() != 0 || a.Source != SourceTemplate {
			t.Errorf("%s: вызовов модели %d, источник %q", name, model.calls(), a.Source)
		}
		dfNoteless(t, name, a)
	}
}

// Ветка 1: период начинается раньше первого дня данных. Итог неполный, сравнение не имеет смысла.
func TestAskExpensesPeriodStartsBeforeData(t *testing.T) {
	want := withNbsp("Данные начинаются с 10~августа~2026~года, поэтому расходы за этот период неполные, а сравнить их с прошлым периодом нельзя.")
	cats := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000), cat("Прочее", 90_000_000, 0)}
	for name, df := range map[string]*reports.Date{
		"данные с 10-го": dfPtr(2026, time.August, 10),
	} {
		model := &txFormulator{out: "ответ, который не должен быть использован"}
		a := exAsk(t, dfComplete(df, cats...), "last_month", model)
		wantList(t, name+": тексты", dfTexts(a), want)
		wantList(t, name+": виды", exKinds(a), kindDataFrom)
		if model.calls() != 0 || a.Source != SourceTemplate {
			t.Errorf("%s: вызовов модели %d, источник %q", name, model.calls(), a.Source)
		}
		dfNoteless(t, name, a)
	}

	// Границы: второй и последний день периода — всё равно «начинается раньше»; сумма расходов не важна.
	for _, tc := range []struct {
		name string
		df   *reports.Date
		want string
	}{
		{"со второго дня", dfPtr(2026, time.August, 2), withNbsp("Данные начинаются с 2~августа~2026~года, поэтому расходы за этот период неполные, а сравнить их с прошлым периодом нельзя.")},
		{"с последнего дня", dfPtr(2026, time.August, 31), withNbsp("Данные начинаются с 31~августа~2026~года, поэтому расходы за этот период неполные, а сравнить их с прошлым периодом нельзя.")},
	} {
		for _, zero := range []bool{false, true} {
			c := cats
			if zero {
				c = []reports.ExpenseCategory{cat("Аренда", 0, 0)}
			}
			a := exAsk(t, dfComplete(tc.df, c...), "last_month", nil)
			wantList(t, tc.name+": тексты", dfTexts(a), tc.want)
		}
	}

	// Неполный месяц (сентябрь на 29-е): первый день данных 10 сентября.
	a := exAsk(t, dfPartial(dfPtr(2026, time.September, 10), cats, cats), "this_month", nil)
	wantList(t, "сентябрь: тексты", dfTexts(a),
		withNbsp("Данные начинаются с 10~сентября~2026~года, поэтому расходы за этот период неполные, а сравнить их с прошлым периодом нельзя."))
	wantList(t, "сентябрь: виды", exKinds(a), kindDataFrom)
	// Последний день неполного периода — тоже «раньше»: период 1–29, данные с 29-го.
	a = exAsk(t, dfPartial(dfPtr(2026, time.September, 29), cats, cats), "this_month", nil)
	wantList(t, "29 сентября: виды", exKinds(a), kindDataFrom)
}

// Ветка 2: период покрыт, а база сравнения покрыта частично. Сравнивать нельзя. Первой находкой идёт итог
// периода без сравнения (период покрыт целиком, итог правдив), затем фраза о базе. «Прочее» остаётся
// третьей находкой, потому что считается по самому периоду.
func TestAskExpensesBaseCoveredPartially(t *testing.T) {
	cats := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000)}
	for _, tc := range []struct {
		name string
		df   *reports.Date
		want string
	}{
		{"со второго дня базы", dfPtr(2026, time.July, 2), textBaseIncomplete("2~июля~2026")},
		{"с середины базы", dfPtr(2026, time.July, 15), textBaseIncomplete("15~июля~2026")},
		{"с последнего дня базы", dfPtr(2026, time.July, 31), textBaseIncomplete("31~июля~2026")},
	} {
		model := &txFormulator{out: "ответ, который не должен быть использован"}
		a := exAsk(t, dfComplete(tc.df, cats...), "last_month", model)
		wantList(t, tc.name+": тексты", dfTexts(a), textTotal("август", "1,3~млн~₽"), tc.want)
		wantList(t, tc.name+": виды", exKinds(a), kindTotal, kindBaseIncomplete)
		if model.calls() != 0 || a.Source != SourceTemplate {
			t.Errorf("%s: вызовов модели %d, источник %q", tc.name, model.calls(), a.Source)
		}
		dfNoteless(t, tc.name, a)
	}

	// Неполный месяц сравнивается с полным августом, который начинается раньше данных.
	a := exAsk(t, dfPartial(dfPtr(2026, time.August, 15),
		[]reports.ExpenseCategory{cat("Аренда", 130_000_000, 0)},
		[]reports.ExpenseCategory{cat("Аренда", 100_000_000, 0)}), "this_month", nil)
	wantList(t, "сентябрь: тексты", dfTexts(a), textTotal("1\u201329~сентября", "1,3~млн~₽"), textBaseIncomplete("15~августа~2026"))
	wantList(t, "сентябрь: виды", exKinds(a), kindTotal, kindBaseIncomplete)

	// Расходов за период нет: вместо итога прежняя фраза «расходов нет», затем фраза о базе.
	a = exAsk(t, dfComplete(dfPtr(2026, time.July, 10), cat("Аренда", 0, 0)), "last_month", nil)
	wantList(t, "нет расходов: виды", exKinds(a), "expenses_none", kindBaseIncomplete)
	wantList(t, "нет расходов: тексты", dfTexts(a), "В данных за этот период расходов нет.", textBaseIncomplete("10~июля~2026"))
}

// Ветка 2, вариант «базы не было совсем»: база целиком раньше первого дня данных.
func TestAskExpensesBaseBeforeDataStart(t *testing.T) {
	cats := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000)}
	model := &txFormulator{out: "ответ, который не должен быть использован"}
	a := exAsk(t, dfComplete(dfPtr(2026, time.August, 1), cats...), "last_month", model)
	wantList(t, "август: тексты", dfTexts(a), textTotal("август", "1,3~млн~₽"), textBaseBefore("1~августа~2026"))
	wantList(t, "август: виды", exKinds(a), kindTotal, kindBaseBefore)
	if model.calls() != 0 || a.Source != SourceTemplate {
		t.Errorf("вызовов модели %d, источник %q", model.calls(), a.Source)
	}
	dfNoteless(t, "август", a)

	// Расходы периода нулевые: «расходов нет» и «базы не было» — две разные правды, обе названы.
	a = exAsk(t, dfComplete(dfPtr(2026, time.August, 1), cat("Аренда", 0, 0)), "last_month", nil)
	wantList(t, "нулевые расходы: виды", exKinds(a), "expenses_none", kindBaseBefore)
	wantList(t, "нулевые расходы: тексты", dfTexts(a), "В данных за этот период расходов нет.", textBaseBefore("1~августа~2026"))

	// Неполный сентябрь: данные с 1 сентября, база (август) целиком раньше.
	a = exAsk(t, dfPartial(dfPtr(2026, time.September, 1),
		[]reports.ExpenseCategory{cat("Аренда", 130_000_000, 0)},
		[]reports.ExpenseCategory{cat("Аренда", 100_000_000, 0)}), "this_month", nil)
	wantList(t, "сентябрь: тексты", dfTexts(a), textTotal("1\u201329~сентября", "1,3~млн~₽"), textBaseBefore("1~сентября~2026"))
	wantList(t, "сентябрь: виды", exKinds(a), kindTotal, kindBaseBefore)

	// Неполный сентябрь без расходов: «пока нет» (месяц не закончен), затем фраза о базе.
	a = exAsk(t, dfPartial(dfPtr(2026, time.September, 1),
		[]reports.ExpenseCategory{cat("Аренда", 0, 0)},
		[]reports.ExpenseCategory{cat("Аренда", 100_000_000, 0)}), "this_month", nil)
	wantList(t, "сентябрь без расходов: тексты", dfTexts(a), "В данных за этот месяц расходов пока нет.", textBaseBefore("1~сентября~2026"))
	wantList(t, "сентябрь без расходов: виды", exKinds(a), "expenses_none", kindBaseBefore)
}

// «Прочее» после находок об итоге и базе: период покрыт целиком, доля считается по его собственным расходам.
func TestAskExpensesOtherShareStaysWhenOnlyBaseIsMissing(t *testing.T) {
	cats := []reports.ExpenseCategory{cat("Аренда", 100_000_000, 0), cat("Прочее", 50_000_000, 0)}
	for name, c := range map[string]struct {
		df   *reports.Date
		base string
	}{
		"база частично": {dfPtr(2026, time.July, 10), textBaseIncomplete("10~июля~2026")},
		"базы не было":  {dfPtr(2026, time.August, 1), textBaseBefore("1~августа~2026")},
	} {
		a := exAsk(t, dfComplete(c.df, cats...), "last_month", nil)
		wantList(t, name+": тексты", dfTexts(a),
			textTotal("август", "1,5~млн~₽"), c.base, "На статью «Прочее» приходится 33% расходов периода.")
		if kinds := exKinds(a); len(kinds) != 3 || kinds[0] != kindTotal || kinds[2] != "expenses_other_share" {
			t.Errorf("%s: виды %q, ожидались итог, находка о базе и «Прочее»", name, kinds)
		}
	}
	// Там, где период покрыт неполно или не покрыт, итога и «Прочего» нет, как и категорий.
	for name, df := range map[string]*reports.Date{
		"период частично": dfPtr(2026, time.August, 10),
		"периода не было": dfPtr(2026, time.September, 1),
		"data_from нет":   nil,
	} {
		a := exAsk(t, dfComplete(df, cats...), "last_month", nil)
		if kinds := exKinds(a); len(kinds) != 1 || kinds[0] == kindTotal {
			t.Errorf("%s: виды %q, ожидалась одна находка о данных без итога", name, kinds)
		}
	}
}

// Приоритет: сначала неизвестность, затем «периода не было», затем «период неполон», затем база.
func TestAskExpensesDataFromBranchPriority(t *testing.T) {
	cats := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 100_000_000)}
	// Период не покрыт, значит и база тоже: называется период.
	a := exAsk(t, dfComplete(dfPtr(2026, time.October, 1), cats...), "last_month", nil)
	wantList(t, "период и база до данных", exKinds(a), kindNoDataYet)
	// Период покрыт частично, значит база до данных: называется период.
	a = exAsk(t, dfComplete(dfPtr(2026, time.August, 20), cats...), "last_month", nil)
	wantList(t, "период частично, база до данных", exKinds(a), kindDataFrom)
}

// Общий признак: ни одна из пяти фраз не уходит в модель при любых значениях, а в тексте нет
// ни сумм, ни названий статей (кроме даты начала данных).
func TestAskExpensesDataFromPhrasesAreTemplateOnlyAndFactual(t *testing.T) {
	cats := []reports.ExpenseCategory{cat("СекретнаяСтатья", 777_000_000, 100_000_000), cat("Прочее", 400_000_000, 0)}
	for name, f := range map[string]*exFake{
		"data_unknown":    dfComplete(nil, cats...),
		"no_data_yet":     dfComplete(dfPtr(2026, time.September, 1), cats...),
		"data_from":       dfComplete(dfPtr(2026, time.August, 10), cats...),
		"base_incomplete": dfComplete(dfPtr(2026, time.July, 10), cats...),
		"base_before":     dfComplete(dfPtr(2026, time.August, 1), cats...),
	} {
		model := &txFormulator{out: "ответ, который не должен быть использован"}
		a := exAsk(t, f, "last_month", model)
		if model.calls() != 0 {
			t.Errorf("%s: модель вызвана %d раз", name, model.calls())
		}
		// Проверяется именно находка о данных (в ветках о базе перед ней стоит итог периода с суммой).
		var text string
		for _, f := range a.Findings {
			switch string(f.Kind) {
			case kindDataUnknown, kindNoDataYet, kindDataFrom, kindBaseIncomplete, kindBaseBefore:
				text = f.Text
			}
		}
		if text == "" {
			t.Errorf("%s: находки о данных нет среди %q", name, exKinds(a))
		}
		for _, bad := range []string{"777", "СекретнаяСтатья", "млн", "тыс.", "₽", "%"} {
			if strings.Contains(text, bad) {
				t.Errorf("%s: в тексте %q есть %q (суммы, названия и проценты не нужны)", name, text, bad)
			}
		}
	}
}

// --- расхождение data_from между отчётами ---

// dfFake сдвигает data_from на день у первых n вызовов по периоду, как exFake сдвигает as_of.
type dfFake struct {
	*exFake
	dataFromSkew map[string]int
	seen         map[string]int
}

func (f *dfFake) Expenses(ctx context.Context, id uuid.UUID, period string) (reports.ExpensesReport, error) {
	r, err := f.exFake.Expenses(ctx, id, period)
	if err != nil {
		return r, err
	}
	if f.seen == nil {
		f.seen = map[string]int{}
	}
	f.seen[period]++
	if f.seen[period] <= f.dataFromSkew[period] && r.DataFrom != nil {
		d := reports.Date(r.DataFrom.Time().AddDate(0, 0, -1))
		r.DataFrom = &d
	}
	return r, nil
}

// Если за время сбора первый день данных изменился (дописали более ранний снимок), сбор повторяется
// один раз, как при расхождении as_of; повторное расхождение — ошибка, а не ответ из разных срезов.
func TestAskExpensesDataFromMismatchBetweenReportsIsRetriedOnce(t *testing.T) {
	cur := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 0)}
	aug := []reports.ExpenseCategory{cat("Аренда", 100_000_000, 0)}
	df := dfPtr(2026, time.January, 1)

	once := &dfFake{exFake: dfPartial(df, cur, aug), dataFromSkew: map[string]int{"2026-08": 1}}
	txCaptureLog(t)
	a, err := NewNarrator(nil).Ask(context.Background(), once, uuid.New(), ReportExpenses, "this_month", time.Second)
	if err != nil {
		t.Fatalf("одно расхождение: %v", err)
	}
	if k := exKinds(a); len(k) == 0 || k[0] != "expenses_change" {
		t.Errorf("после повтора ответ обычный: %q", k)
	}
	if got := len(once.exFake.calls); got != 4 {
		t.Errorf("запросов отчёта %d, ожидалось 4 (текущий и база, затем повтор обоих)", got)
	}

	always := &dfFake{exFake: dfPartial(df, cur, aug), dataFromSkew: map[string]int{"2026-08": 99}}
	_, err = NewNarrator(nil).Ask(context.Background(), always, uuid.New(), ReportExpenses, "this_month", time.Second)
	if !errors.Is(err, errExpensesOutOfSync) {
		t.Errorf("постоянное расхождение: ошибка %v, ожидалась errExpensesOutOfSync", err)
	}
	if got := len(always.exFake.calls); got != 4 {
		t.Errorf("запросов отчёта %d, ожидалось 4: повтор один", got)
	}
}

// Расхождение и в повторном сборе — ошибка, а не третья попытка: при двух расхождениях подряд запросов
// ровно 4, а не 6 (третья попытка прошла бы и вернула обычный ответ).
func TestAskExpensesDataFromSecondMismatchAfterRetryIsAnError(t *testing.T) {
	cur := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 0)}
	aug := []reports.ExpenseCategory{cat("Аренда", 100_000_000, 0)}
	twice := &dfFake{exFake: dfPartial(dfPtr(2026, time.January, 1), cur, aug), dataFromSkew: map[string]int{"2026-08": 2}}
	txCaptureLog(t)
	a, err := NewNarrator(nil).Ask(context.Background(), twice, uuid.New(), ReportExpenses, "this_month", time.Second)
	if !errors.Is(err, errExpensesOutOfSync) {
		t.Fatalf("два расхождения подряд: ошибка %v, ответ %+v; ожидалась errExpensesOutOfSync", err, a)
	}
	if got := len(twice.exFake.calls); got != 4 {
		t.Errorf("запросов отчёта %d, ожидалось 4: после одного повтора третьей попытки нет", got)
	}
	// Контроль: одно расхождение чинится повтором (тот же набор, skew 1).
	once := &dfFake{exFake: dfPartial(dfPtr(2026, time.January, 1), cur, aug), dataFromSkew: map[string]int{"2026-08": 1}}
	if _, err := NewNarrator(nil).Ask(context.Background(), once, uuid.New(), ReportExpenses, "this_month", time.Second); err != nil {
		t.Errorf("одно расхождение: %v", err)
	}
}

// Неполный месяц сравнивается с ПОЛНЫМ предыдущим месяцем из второго отчёта. Если этот отчёт пришёл
// без периода или без итога, базы нет: это ошибка (как у неполного первого отчёта), а не подмена базы
// срезом из comparison и не молчаливое «расходов в прошлом периоде нет».
func TestAskExpensesPartialMonthWithBrokenPreviousReportIsAnError(t *testing.T) {
	cur := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 0)}
	aug := []reports.ExpenseCategory{cat("Аренда", 100_000_000, 0)}
	for name, breakPrev := range map[string]func(*reports.ExpensesReport){
		"без периода": func(r *reports.ExpensesReport) { r.Period = nil },
		"без итога":   func(r *reports.ExpensesReport) { r.TotalKopecks = nil },
	} {
		// Данные с 30 августа: полный август покрыт частично, а срез 1–29 августа (comparison) целиком до данных.
		// Подмена базы срезом дала бы «база целиком раньше данных» вместо ошибки.
		f := dfPartial(dfPtr(2026, time.August, 30), cur, aug)
		r := f.byPeriod["2026-08"]
		breakPrev(&r)
		f.byPeriod["2026-08"] = r
		txCaptureLog(t)
		a, err := NewNarrator(nil).Ask(context.Background(), f, uuid.New(), ReportExpenses, "this_month", time.Second)
		if !errors.Is(err, errExpensesPreviousIncomplete) {
			t.Errorf("%s: ошибка %v, ответ %q; ожидалась errExpensesPreviousIncomplete", name, err, dfTexts(a))
		}
	}
}

// Один nil и одна дата — тоже расхождение.
func TestAskExpensesDataFromNilAgainstDateIsMismatch(t *testing.T) {
	cur := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 0)}
	aug := []reports.ExpenseCategory{cat("Аренда", 100_000_000, 0)}
	f := dfPartial(dfPtr(2026, time.January, 1), cur, aug)
	aug2 := f.byPeriod["2026-08"]
	aug2.DataFrom = nil
	f.byPeriod["2026-08"] = aug2
	txCaptureLog(t)
	_, err := NewNarrator(nil).Ask(context.Background(), f, uuid.New(), ReportExpenses, "this_month", time.Second)
	if !errors.Is(err, errExpensesOutOfSync) {
		t.Errorf("ошибка %v, ожидалась errExpensesOutOfSync", err)
	}
}

// --- фраза итога периода ---

// Названия месяцев выписаны здесь литералами, независимо от продакшн-кода и от других тестовых файлов.
var (
	dfMonthsNominative = [12]string{"январь", "февраль", "март", "апрель", "май", "июнь", "июль", "август", "сентябрь", "октябрь", "ноябрь", "декабрь"}
	dfMonthsGenitive   = [12]string{"января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября", "ноября", "декабря"}
)

// textTotal — «Расходы за <период> — <сумма>.»; период и сумма с «~» вместо неразрывного пробела.
func textTotal(period, amount string) string {
	return withNbsp("Расходы за " + period + " \u2014 " + amount + ".")
}

func totalView(from, to time.Time, partial bool) reports.PeriodView {
	v := dfView(from, to)
	v.Partial = partial
	return v
}

// Итог периода: полный месяц называется по имени («за август»), неполный числами («за 1–29 сентября»),
// сумма через RublesShort; только шаблон (замера нет).
func TestExpensesTotalPhrase(t *testing.T) {
	aug := totalView(dfDate(2026, time.August, 1), dfDate(2026, time.August, 31), false)
	for _, c := range []struct {
		name   string
		period reports.PeriodView
		total  int64
		want   string
	}{
		{"целый месяц", aug, 130_000_000, textTotal("август", "1,3~млн~₽")},
		{"тысячи", aug, 16_000_000, textTotal("август", "160~тыс.~₽")},
		{"до тысячи рублей точно", aug, 95_000, textTotal("август", "950~₽")},
		{"неполный месяц", totalView(dfDate(2026, time.September, 1), dfDate(2026, time.September, 29), true), 16_000_000, textTotal("1\u201329~сентября", "160~тыс.~₽")},
		{"неполный месяц, 2 числа", totalView(dfDate(2026, time.September, 1), dfDate(2026, time.September, 2), true), 16_000_000, textTotal("1\u20132~сентября", "160~тыс.~₽")},
		{"месяц только начался", totalView(dfDate(2026, time.September, 1), dfDate(2026, time.September, 1), true), 16_000_000, textTotal("1~сентября", "160~тыс.~₽")},
	} {
		p := expensesTotalPhrase(c.period, c.total)
		if got := p.Text(); got != c.want {
			t.Errorf("%s: %q, ожидалось %q", c.name, got, c.want)
		}
		if !p.TemplateOnly || p.Meaning.Finding != FindingKind(kindTotal) {
			t.Errorf("%s: вид %q, TemplateOnly=%v; ожидались %s и true", c.name, p.Meaning.Finding, p.TemplateOnly, kindTotal)
		}
	}
	// Каждый месяц называется по-русски в именительном падеже (совпадает с винительным): «за март», «за май».
	for m := time.January; m <= time.December; m++ {
		from := dfDate(2026, m, 1)
		p := expensesTotalPhrase(totalView(from, from.AddDate(0, 1, -1), false), 100_000_000)
		if want := textTotal(dfMonthsNominative[m-1], "1~млн~₽"); p.Text() != want {
			t.Errorf("%s: %q, ожидалось %q", m, p.Text(), want)
		}
	}
}

// Сумма и месяц подставляются при любом вводе, а модель итог не формулирует.
func TestExpensesTotalIsTemplateOnlyForAnyAmount(t *testing.T) {
	aug := totalView(dfDate(2026, time.August, 1), dfDate(2026, time.August, 31), false)
	for _, total := range []int64{1, 99, 100, 99_950, 100_000, 123_456_789, 9_000_000_000_000} {
		p := expensesTotalPhrase(aug, total)
		if !p.TemplateOnly {
			t.Errorf("итог %d: TemplateOnly = false", total)
		}
		if want := withNbsp("Расходы за август \u2014 " + format.RublesShort(total) + "."); p.Text() != want {
			t.Errorf("итог %d: %q, ожидалось %q", total, p.Text(), want)
		}
	}
}

// --- граница для неполного месяца ---

func textNoDataYet(date string) string {
	return withNbsp("Данных за этот период ещё не было: они начинаются с " + date + "~года.")
}

func textDataFrom(date string) string {
	return withNbsp("Данные начинаются с " + date + "~года, поэтому расходы за этот период неполные, а сравнить их с прошлым периодом нельзя.")
}

func textBaseIncomplete(date string) string {
	return withNbsp("Сравнить нельзя: данные за прошлый период начинаются с " + date + "~года.")
}

func textBaseBefore(date string) string {
	return withNbsp("Сравнить не с чем: данных за прошлый период ещё не было, они начинаются с " + date + "~года.")
}

// Неполный месяц (сентябрь на 29-е) сравнивается с ПОЛНЫМ августом: итог неполного месяца сопоставляется
// с итогом всего прошлого месяца (фраза «чем за весь прошлый месяц»), он берётся из второго отчёта
// (период 1–31 августа). Срез 1–29 августа из comparison первого отчёта базой не служит, он нужен только
// для пояснения о периоде. Поэтому база покрыта частично, пока data_from не позже 31 августа, а «базы не
// было» наступает с 1 сентября; при срезе граница прошла бы на 30 августа.
func TestAskExpensesPartialMonthBaseIsTheWholePreviousMonth(t *testing.T) {
	cur := []reports.ExpenseCategory{cat("Аренда", 130_000_000, 0)}
	aug := []reports.ExpenseCategory{cat("Аренда", 100_000_000, 0)}
	for _, c := range []struct {
		name string
		df   *reports.Date
		kind string
		text string
	}{
		{"с 1 августа: база покрыта, обычный ответ", dfPtr(2026, time.August, 1), "expenses_change", ""},
		{"с 15 августа", dfPtr(2026, time.August, 15), kindBaseIncomplete, textBaseIncomplete("15~августа~2026")},
		{"с 29 августа (последний день среза)", dfPtr(2026, time.August, 29), kindBaseIncomplete, textBaseIncomplete("29~августа~2026")},
		{"с 30 августа: срез 1–29 был бы целиком до данных, а полный август покрыт частично", dfPtr(2026, time.August, 30), kindBaseIncomplete, textBaseIncomplete("30~августа~2026")},
		{"с 31 августа (последний день базы)", dfPtr(2026, time.August, 31), kindBaseIncomplete, textBaseIncomplete("31~августа~2026")},
		{"с 1 сентября: база целиком раньше данных", dfPtr(2026, time.September, 1), kindBaseBefore, textBaseBefore("1~сентября~2026")},
		{"со 2 сентября: уже период начинается раньше данных", dfPtr(2026, time.September, 2), kindDataFrom, textDataFrom("2~сентября~2026")},
	} {
		a := exAsk(t, dfPartial(c.df, cur, aug), "this_month", nil)
		kinds := exKinds(a)
		switch c.kind {
		case kindBaseIncomplete, kindBaseBefore:
			// итог периода без сравнения, затем фраза о базе
			wantList(t, c.name+": виды", kinds, kindTotal, c.kind)
			wantList(t, c.name+": тексты", dfTexts(a), textTotal("1\u201329~сентября", "1,3~млн~₽"), c.text)
		default:
			if len(kinds) == 0 || kinds[0] != c.kind {
				t.Errorf("%s: виды %q, первой ожидалась %s", c.name, kinds, c.kind)
			} else if c.text != "" {
				wantList(t, c.name+": тексты", dfTexts(a), c.text)
			}
		}
	}
}

// --- фразы-конструкторы ---

// Пять фраз о данных: точный текст, вид и «только шаблон» (замера нет, модель их не формулирует).
func TestExpensesDataFromPhrasesTextAndKind(t *testing.T) {
	d := dfDate(2026, time.September, 10)
	for _, c := range []struct {
		name string
		p    Phrase
		kind string
		want string
	}{
		{"неизвестно", expensesDataUnknownPhrase(), kindDataUnknown, textDataUnknown},
		{"периода не было", expensesNoDataYetPhrase(d), kindNoDataYet, textNoDataYet("10~сентября~2026")},
		{"период начинается раньше", expensesDataFromPhrase(d), kindDataFrom, textDataFrom("10~сентября~2026")},
		{"база неполна", expensesBaseIncompletePhrase(d), kindBaseIncomplete, textBaseIncomplete("10~сентября~2026")},
		{"базы не было", expensesBaseBeforeDataPhrase(d), kindBaseBefore, textBaseBefore("10~сентября~2026")},
	} {
		if got := c.p.Text(); got != c.want {
			t.Errorf("%s: %q, ожидалось %q", c.name, got, c.want)
		}
		if c.p.Meaning.Finding != FindingKind(c.kind) || !c.p.TemplateOnly {
			t.Errorf("%s: вид %q, TemplateOnly=%v; ожидались %s и true", c.name, c.p.Meaning.Finding, c.p.TemplateOnly, c.kind)
		}
	}
}

// Для любой даты: только шаблон, дата подставлена целиком (день, месяц в родительном падеже, год, «года»)
// с неразрывными пробелами, других цифр в тексте нет.
func TestExpensesDataFromPhrasesAreTemplateOnlyForAnyDate(t *testing.T) {
	builders := map[string]func(time.Time) Phrase{
		"периода не было":          expensesNoDataYetPhrase,
		"период начинается раньше": expensesDataFromPhrase,
		"база неполна":             expensesBaseIncompletePhrase,
		"базы не было":             expensesBaseBeforeDataPhrase,
	}
	for name, build := range builders {
		for month := time.January; month <= time.December; month++ {
			for _, year := range []int{2024, 2026, 2031} {
				d := dfDate(year, month, 1).AddDate(0, 1, -1) // последний день месяца
				p := build(d)
				date := strconv.Itoa(d.Day()) + "\u00a0" + dfMonthsGenitive[month-1] + "\u00a0" + strconv.Itoa(year) + "\u00a0года"
				text := p.Text()
				if !p.TemplateOnly || !strings.Contains(text, date) {
					t.Errorf("%s, %s: TemplateOnly=%v, в тексте %q нет даты %q", name, d.Format("2006-01-02"), p.TemplateOnly, text, date)
				}
				if rest := strings.ReplaceAll(text, date, ""); strings.ContainsAny(rest, "0123456789") {
					t.Errorf("%s, %s: в тексте, кроме даты, есть цифры: %q", name, d.Format("2006-01-02"), text)
				}
			}
		}
	}
	if !expensesDataUnknownPhrase().TemplateOnly {
		t.Error("«неизвестно»: TemplateOnly = false")
	}
}
