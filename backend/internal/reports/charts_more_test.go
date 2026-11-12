package reports

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/testutil"
)

// Тесты, добавленные по итогам группы мутантов charts: то, что первый проход не поймал.

// Месяц, единственный снимок которого лежит на первом дне окна, имеет значение (граница `date >= from`).
func TestChartBalanceMonthWithTheOnlySnapshotOnTheFirstDayOfTheWindow(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Первый день окна", "Тест")
	snapshot(t, db, c.ID, date(2026, time.July, 1), 111_00)
	snapshot(t, db, c.ID, date(2026, time.September, 29), 222_00)
	got, err := chartSvc(db).ChartBalanceSeries(bg, c.ID, "", 3)
	mustNoErr(t, err)
	if got.Points[0].Key != "2026-07" || got.Points[0].ValueKopecks == nil || *got.Points[0].ValueKopecks != 111_00 || strPtr(got.Points[0].Date) != "2026-07-01" {
		t.Errorf("июль: %+v, ожидалось 11100 на 2026-07-01", got.Points[0])
	}
	if got.Points[1].ValueKopecks != nil {
		t.Errorf("август без снимков: %v", got.Points[1].ValueKopecks)
	}
}

// Остаток на as_of — снимок именно этого дня, в каком бы порядке ни лежали строки.
func TestChartBalanceOnAsOfIsTheSnapshotOfThatDayWhateverTheInsertOrder(t *testing.T) {
	db := testutil.NewDB(t) // одна база на тест: блокировка тестовой базы держится до его конца
	for _, asOfFirst := range []bool{true, false} {
		c := testutil.CreateClient(t, db, fmt.Sprintf("Порядок строк %v", asOfFirst), "Тест")
		if asOfFirst {
			snapshot(t, db, c.ID, date(2026, time.September, 29), 700)
		}
		snapshot(t, db, c.ID, date(2026, time.September, 20), 100)
		snapshot(t, db, c.ID, date(2026, time.September, 10), 300)
		if !asOfFirst {
			snapshot(t, db, c.ID, date(2026, time.September, 29), 700)
		}
		got, err := chartSvc(db).ChartBalanceSeries(bg, c.ID, "", 1)
		mustNoErr(t, err)
		if *got.BalanceKopecks != 700 {
			t.Errorf("as_of первым=%v: остаток %d, ожидалось 700", asOfFirst, *got.BalanceKopecks)
		}
	}
}

// Подписи осей у потока совпадают с подписями остатка: короткое название месяца каждой точки.
func TestChartCashflowLabels(t *testing.T) {
	db, id, _ := seedDemo(t)
	c, err := chartSvc(db).ChartCashflowSeries(bg, id, "", 12)
	mustNoErr(t, err)
	labels := ""
	for _, p := range c.Points {
		labels += p.Label + " "
	}
	if labels != "Окт Ноя Дек Янв Фев Мар Апр Май Июн Июл Авг Сен " {
		t.Errorf("подписи: %q", labels)
	}
}

// Статьи с равными суммами: сначала у кого прошлая сумма больше, при равенстве и её — по названию.
func TestChartExpensesTieBreakingChangeBpsAndFolding(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Равные статьи", "Тест")
	snapshot(t, db, c.ID, date(2026, time.August, 1), 1)
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1)
	for _, cat := range []struct {
		name      string
		cur, prev int64
	}{{"А", 1000, 800}, {"Б", 1000, 800}, {"В", 1000, 900}, {"Г", 1000, 950}} {
		expense(t, db, c.ID, cat.name, cat.cur, date(2026, time.September, 5))
		expense(t, db, c.ID, cat.name, cat.prev, date(2026, time.August, 5))
	}
	svc := chartSvc(db)

	full, err := svc.ChartExpensesByCategorySeries(bg, c.ID, "", 4)
	mustNoErr(t, err)
	order := ""
	for _, it := range full.Items {
		order += it.Category
		if it.Count != 1 || it.Other {
			t.Errorf("%s: count %d other=%v, ожидалось 1 и false", it.Category, it.Count, it.Other)
		}
	}
	if order != "ГВАБ" {
		t.Errorf("порядок %q, ожидалось «ГВАБ»: прошлая сумма по убыванию, при равных — по названию", order)
	}
	if len(full.Items) != 4 {
		t.Errorf("ровно top статей: %d позиций, «Остальные» не нужны", len(full.Items))
	}
	// изменение в процентах считается от ПРОШЛОЙ суммы: Г 1000 при 950 → +50/950 = 526 б.п.
	g := full.Items[0]
	if g.ChangeBps == nil || *g.ChangeBps != 526 || g.ChangeKopecks != 50 {
		t.Errorf("Г: изменение %d коп. (%v б.п.), ожидалось 50 и 526", g.ChangeKopecks, g.ChangeBps)
	}

	folded, err := svc.ChartExpensesByCategorySeries(bg, c.ID, "", 3)
	mustNoErr(t, err)
	rest := folded.Items[3]
	if !rest.Other || rest.Count != 1 || rest.AmountKopecks != 1000 || rest.PreviousAmountKopecks != 800 || rest.ChangeKopecks != 200 {
		t.Errorf("свёртка: %+v, ожидалось одна статья 1000 (было 800, +200)", rest)
	}
	if rest.ChangeBps == nil || *rest.ChangeBps != 2500 {
		t.Errorf("свёртка: изменение %v б.п., ожидалось 2500 (+200 к 800)", rest.ChangeBps)
	}
}

// Без расходов позиции — пустой массив, а не null.
func TestChartExpensesEmptyItemsAreAnArrayInJSON(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Без расходов json", "Тест")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1)
	got, err := chartSvc(db).ChartExpensesByCategorySeries(bg, c.ID, "", 6)
	mustNoErr(t, err)
	raw, _ := json.Marshal(got)
	if !strings.Contains(string(raw), `"items":[]`) {
		t.Errorf("items в JSON: %s", raw)
	}
}

// Возвраты: итог расходов отрицателен, текст не говорит «расходов не было».
func TestChartExpensesTextWhenTheTotalIsNegative(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Возвраты", "Тест")
	snapshot(t, db, c.ID, date(2026, time.August, 1), 1)
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1)
	expense(t, db, c.ID, "Возврат", -500, date(2026, time.September, 5))
	got, err := chartSvc(db).ChartExpensesByCategorySeries(bg, c.ID, "", 6)
	mustNoErr(t, err)
	if strings.Contains(got.SummaryText, "не было") {
		t.Errorf("итог −5 ₽, а текст: %q", got.SummaryText)
	}
	if !strings.Contains(got.SummaryText, string(rune(0x2212))+"5"+nb+rubSgn) {
		t.Errorf("в тексте нет суммы «−5 ₽»: %q", got.SummaryText)
	}
}

// Склонение «статья» у свёртки и фраза про статьи без прошлого периода.
func TestChartExpensesFoldedCountsAndNoPreviousPeriod(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Много статей", "Тест")
	snapshot(t, db, c.ID, date(2026, time.August, 1), 1)
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1)
	for i, name := range []string{"К1", "К2", "К3", "К4", "К5", "К6"} {
		expense(t, db, c.ID, name, int64(600-100*i)*100, date(2026, time.September, 5))
	}
	svc := chartSvc(db)
	two, err := svc.ChartExpensesByCategorySeries(bg, c.ID, "", 4)
	mustNoErr(t, err)
	if !strings.Contains(two.SpeechText, "Остальные статьи (2"+nb+"статьи)") {
		t.Errorf("две свёрнутые статьи: %q", two.SpeechText)
	}
	five, err := svc.ChartExpensesByCategorySeries(bg, c.ID, "", 1)
	mustNoErr(t, err)
	if !strings.Contains(five.SpeechText, "Остальные статьи (5"+nb+"статей)") {
		t.Errorf("пять свёрнутых статей: %q", five.SpeechText)
	}
	// прошлого периода нет: так и сказано, а не «0 ₽»
	if !strings.Contains(five.SpeechText, "в прошлом периоде расходов по ним не было") || strings.Contains(five.SpeechText, "в прошлом периоде "+rub(0)) {
		t.Errorf("статьи без прошлого периода: %q", five.SpeechText)
	}
}

// Долг с нулевой суммой остаётся в списке корзин речи (число долгов не ноль), пустые корзины скрыты.
func TestChartAgingSpeechKeepsABucketWithAZeroAmountDebt(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Нулевой долг", "Тест")
	asOf := date(2026, time.September, 29)
	snapshot(t, db, c.ID, asOf, 1)
	soon, late := asOf.AddDate(0, 0, 3), asOf.AddDate(0, 0, -40)
	receivable(t, db, c.ID, "Нулевой", 0, &soon)
	receivable(t, db, c.ID, "Просрочен", rk(100), &late)
	got, err := chartSvc(db).ChartReceivablesAgingSeries(bg, c.ID)
	mustNoErr(t, err)
	want := "Кто должен. Вам должны всего " + rub(100) + ": не просрочено — " + rub(0) + "; просрочка от 31 до 60 дней — " + rub(100) + "."
	if got.SpeechText != want {
		t.Errorf("речь:\n%q\nожидалось:\n%q", got.SpeechText, want)
	}
}

// Тексты платежей с числами, требующими всех форм склонения: «платёж/платежа/платежей», «срок/срока/сроков».
func TestChartPaymentsTextsDeclensions(t *testing.T) {
	asOf := date(2026, time.September, 29)
	at := func(off int) *time.Time { d := asOf.AddDate(0, 0, off); return &d }
	windowTo := ld(29, "октября", 2026)

	// S1: просрочено 2, без срока 5, сроков без суммы 2 (неделя 1) и 5 (неделя 2), итого 7
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Склонения 1", "Тест")
	snapshot(t, db, c.ID, asOf, 1)
	payable(t, db, c.ID, "П1", rk(10_000), at(-3))
	payable(t, db, c.ID, "П2", rk(5_000), at(-9))
	for i := 0; i < 5; i++ {
		payable(t, db, c.ID, "Б", rk(1_000), nil)
	}
	payable(t, db, c.ID, "Известный", rk(100_000), at(3))
	for i := 0; i < 2; i++ {
		deadline(t, db, c.ID, "Срок А", *at(3), nil)
	}
	for i := 0; i < 5; i++ {
		deadline(t, db, c.ID, "Срок Б", *at(10), nil)
	}
	got, err := chartSvc(db).ChartPayments30dSeries(bg, c.ID)
	mustNoErr(t, err)
	wantSummary := "Известные платежи на 30 дней по " + windowTo + ": " + rub(100_000) + "." +
		" Просрочено: " + rub(15_000) + " (2" + nb + "платежа)." +
		" Без срока оплаты, в расчёт не входит: " + rub(5_000) + " (5" + nb + "платежей)." +
		" 7" + nb + "сроков без известной суммы."
	if got.SummaryText != wantSummary {
		t.Errorf("S1 summary:\n%q\nожидалось:\n%q", got.SummaryText, wantSummary)
	}
	wantWeeks := "По неделям: с " + dm(29, "сентября") + " — " + rub(100_000) + " и 2" + nb + "срока без известной суммы; с " + dm(6, "октября") + " — " + rub(0) +
		" и 5" + nb + "сроков без известной суммы; с " + dm(13, "октября") + " — " + rub(0) + "; с " + dm(20, "октября") + " — " + rub(0) + "; с " + dm(27, "октября") + " — " + rub(0) + "."
	if !strings.Contains(got.SpeechText, wantWeeks) {
		t.Errorf("S1 speech:\n%q\nожидался фрагмент:\n%q", got.SpeechText, wantWeeks)
	}
	// счётчики просроченных и без срока не перепутаны (2 и 5)
	if got.OverdueCount != 2 || got.UndatedCount != 5 || got.UnknownAmountCount != 7 {
		t.Errorf("S1 счётчики: просрочено %d, без срока %d, без суммы %d; ожидалось 2, 5, 7", got.OverdueCount, got.UndatedCount, got.UnknownAmountCount)
	}

	// S2: просрочено 5, без срока 2, сроков без суммы 3 в одной неделе, платежей нет
	db2 := db
	c2 := testutil.CreateClient(t, db2, "Склонения 2", "Тест")
	snapshot(t, db2, c2.ID, asOf, 1)
	for i := 0; i < 5; i++ {
		payable(t, db2, c2.ID, "П", rk(1_000), at(-2))
	}
	for i := 0; i < 2; i++ {
		payable(t, db2, c2.ID, "Б", rk(3_000), nil)
	}
	for i := 0; i < 3; i++ {
		deadline(t, db2, c2.ID, "Срок", *at(16), nil)
	}
	got2, err := chartSvc(db2).ChartPayments30dSeries(bg, c2.ID)
	mustNoErr(t, err)
	wantSummary2 := "Известных платежей на 30 дней по " + windowTo + " нет." +
		" Просрочено: " + rub(5_000) + " (5" + nb + "платежей)." +
		" Без срока оплаты, в расчёт не входит: " + rub(6_000) + " (2" + nb + "платежа)." +
		" 3" + nb + "срока без известной суммы."
	if got2.SummaryText != wantSummary2 {
		t.Errorf("S2 summary:\n%q\nожидалось:\n%q", got2.SummaryText, wantSummary2)
	}
	if !strings.Contains(got2.SpeechText, "с "+dm(13, "октября")+" — "+rub(0)+" и 3"+nb+"срока без известной суммы;") {
		t.Errorf("S2 speech: %q", got2.SpeechText)
	}
}

// Отчёты кредиторки и сроков на разные даты или без даты: графика нет (в одной транзакции это невозможно, но функция
// защищает от смешения дат сама).
func TestPaymentsChartRejectsReportsOnDifferentDates(t *testing.T) {
	a, b := newDate(date(2026, time.September, 29)), newDate(date(2026, time.September, 28))
	money := int64(500)
	pay := PayablesReport{AsOf: &a, Items: []PayableItem{{AmountKopecks: money, DueDate: &a}}}
	for name, dl := range map[string]DeadlinesReport{
		"сроки на другую дату": {AsOf: &b},
		"сроки без даты":       {},
	} {
		got := paymentsChartFrom(pay, dl)
		if len(got.Weeks) != 0 || got.TotalKopecks != nil || got.SummaryText != chartNoDataText {
			t.Errorf("%s: %+v, ожидалось «данных нет»", name, got)
		}
	}
	if got := paymentsChartFrom(pay, DeadlinesReport{AsOf: &a}); len(got.Weeks) != 5 {
		t.Errorf("одинаковые даты: %d недель, ожидалось 5", len(got.Weeks))
	}
	if got := paymentsChartFrom(PayablesReport{}, DeadlinesReport{AsOf: &a}); len(got.Weeks) != 0 {
		t.Errorf("кредиторка без даты: %d недель", len(got.Weeks))
	}
}

// Без данных все списки в JSON — пустые массивы, а не null (приложение читает их как списки без проверки на null).
func TestChartsWithoutDataSerializeListsAsArrays(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Пустой json", "Тест")
	svc := chartSvc(db)
	b, _ := svc.ChartBalanceSeries(bg, c.ID, "", 6)
	cf, _ := svc.ChartCashflowSeries(bg, c.ID, "", 6)
	ex, _ := svc.ChartExpensesByCategorySeries(bg, c.ID, "", 6)
	ag, _ := svc.ChartReceivablesAgingSeries(bg, c.ID)
	pm, _ := svc.ChartPayments30dSeries(bg, c.ID)
	for name, tc := range map[string]struct {
		v    any
		want string
	}{
		"balance": {b, `"points":[]`}, "cashflow": {cf, `"points":[]`}, "expenses": {ex, `"items":[]`},
		"aging": {ag, `"buckets":[{"key":"current"`}, "payments": {pm, `"weeks":[]`},
	} {
		raw, err := json.Marshal(tc.v)
		mustNoErr(t, err)
		if !strings.Contains(string(raw), tc.want) {
			t.Errorf("%s без данных: %s, ожидался фрагмент %s", name, raw, tc.want)
		}
	}
}
