package insights

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

// Плитки карточки «Обзора»: каждая плитка отдельно (значение, подпись, тон, тренд, пропуск без данных), выбор и порядок, дата данных,
// отсутствие имён. Без БД: входом служат готовые отчёты. Спецификация (строки, пороги) записана здесь числами и словами отдельно от
// кода. Пробелы в строках — неразрывные (U+00A0) и минус настоящий (U+2212): в тестах они заданы эскейпами.

const (
	hNb    = " "
	hMinus = "−"
	hRub   = "₽"
)

func hDate(y int, m time.Month, d int) *reports.Date {
	v := reports.Date(time.Date(y, m, d, 0, 0, 0, 0, time.UTC))
	return &v
}

var hAsOf = hDate(2026, time.September, 29)

func hK(v int64) *int64 { return &v }
func hI(v int) *int     { return &v }

// ---- balance

func hBalance(kop int64, change *int64) reports.BalanceReport {
	return reports.BalanceReport{AsOf: hAsOf, BalanceKopecks: kop, Change30dKopecks: change}
}

func TestHighlightBalanceTile(t *testing.T) {
	// 1 080 000 ₽ при 1 000 000 ₽ месяц назад: +8%
	tile := balanceTile(hBalance(108_000_000, hK(8_000_000)))
	if tile == nil {
		t.Fatal("плитки нет")
	}
	if tile.ID != TileBalance || tile.Value != "1,08"+hNb+"млн"+hNb+hRub || tile.Caption != "на счёте" ||
		tile.Tone != ToneTileNeutral || tile.Target != TargetBalance {
		t.Errorf("плитка: %+v", *tile)
	}
	if tile.Trend == nil || tile.Trend.Direction != TrendUp || tile.Trend.Text != "+8% за 30 дн." {
		t.Errorf("тренд: %+v", tile.Trend)
	}
	if !tile.AsOf.Equal(hAsOf.Time()) {
		t.Errorf("as_of плитки %v", tile.AsOf)
	}
}

func TestHighlightBalanceTrend(t *testing.T) {
	cases := []struct {
		name    string
		balance int64
		change  *int64
		dir     TrendDirection
		text    string
		noTrend bool
	}{
		{"рост 8%", 108_000_000, hK(8_000_000), TrendUp, "+8% за 30 дн.", false},
		{"снижение 3%", 97_000_000, hK(-3_000_000), TrendDown, hMinus + "3% за 30 дн.", false},
		{"0,04% — без изменений", 100_004_000, hK(4_000), TrendFlat, "без изменений за 30 дн.", false},
		{"ровно 0", 100_000_000, hK(0), TrendFlat, "без изменений за 30 дн.", false},
		{"изменение неизвестно — тренда нет", 100_000_000, nil, "", "", true},
		{"остаток месяц назад ноль — процента нет", 50_000_000, hK(50_000_000), "", "", true},
		{"остаток месяц назад отрицателен — процента нет", 50_000_000, hK(80_000_000), "", "", true},
	}
	for _, c := range cases {
		tile := balanceTile(hBalance(c.balance, c.change))
		if tile == nil {
			t.Fatalf("%s: плитки нет", c.name)
		}
		if c.noTrend {
			if tile.Trend != nil {
				t.Errorf("%s: тренд %+v, ожидался nil", c.name, *tile.Trend)
			}
			continue
		}
		if tile.Trend == nil || tile.Trend.Direction != c.dir || tile.Trend.Text != c.text {
			t.Errorf("%s: тренд %+v, ожидалось %s %q", c.name, tile.Trend, c.dir, c.text)
		}
	}
}

func TestHighlightBalanceNonPositiveIsAlert(t *testing.T) {
	neg := balanceTile(hBalance(-8_500_000, nil))
	if neg == nil || neg.Value != hMinus+"85"+hNb+"тыс."+hNb+hRub || neg.Tone != ToneTileAlert {
		t.Errorf("отрицательный остаток: %+v", neg)
	}
	zero := balanceTile(hBalance(0, nil))
	if zero == nil || zero.Value != "0"+hNb+hRub || zero.Tone != ToneTileAlert {
		t.Errorf("нулевой остаток: %+v", zero)
	}
	if tile := balanceTile(hBalance(1, nil)); tile == nil || tile.Tone != ToneTileNeutral {
		t.Errorf("положительный остаток: %+v", tile)
	}
}

func TestHighlightBalanceWithoutDataIsSkipped(t *testing.T) {
	if tile := balanceTile(reports.BalanceReport{}); tile != nil {
		t.Errorf("нет данных, а плитка есть: %+v", *tile)
	}
}

// ---- income_7d

func hIncome(kop int64, complete bool) reports.IncomeWindowReport {
	return reports.IncomeWindowReport{AsOf: hAsOf, From: hDate(2026, time.September, 23), Days: 7, IncomeKopecks: kop, Complete: complete}
}

func TestHighlightIncomeTile(t *testing.T) {
	tile := incomeTile(hIncome(31_200_000, true))
	if tile == nil || tile.ID != TileIncome7d || tile.Value != "312"+hNb+"тыс."+hNb+hRub || tile.Caption != "поступило за 7 дней" ||
		tile.Tone != ToneTileNeutral || tile.Target != TargetProfit || tile.Trend != nil {
		t.Errorf("плитка: %+v", tile)
	}
	for name, w := range map[string]reports.IncomeWindowReport{
		"нет as_of": {},
		"окно не целиком в данных":        hIncome(31_200_000, false),
		"ноль поступлений (нет данных?)":  hIncome(0, true),
		"отрицательная сумма (возвраты?)": hIncome(-100, true),
	} {
		if got := incomeTile(w); got != nil {
			t.Errorf("%s: плитка есть: %+v", name, *got)
		}
	}
}

// ---- overdue_receivables

func hOwer(name string, days int) reports.ReceivableItem {
	d := days
	return reports.ReceivableItem{Counterparty: name, AmountKopecks: 100, DaysOverdue: &d}
}

func hReceivables(overdue, over60 int64, items ...reports.ReceivableItem) reports.ReceivablesReport {
	return reports.ReceivablesReport{AsOf: hAsOf, OverdueKopecks: hK(overdue), Overdue60Kopecks: hK(over60), Items: items}
}

func TestHighlightOverdueTile(t *testing.T) {
	tile := overdueReceivablesTile(hReceivables(64_000_000, 0, hOwer("Покупатель А", 10), hOwer("Покупатель Б", 45)))
	if tile == nil || tile.ID != TileOverdueReceivables || tile.Value != "640"+hNb+"тыс."+hNb+hRub ||
		tile.Caption != "просрочено, 2"+hNb+"должника" || tile.Tone != ToneTileAttention || tile.Target != TargetReceivables {
		t.Errorf("плитка: %+v", tile)
	}
	alert := overdueReceivablesTile(hReceivables(64_000_000, 1, hOwer("Покупатель А", 61)))
	if alert == nil || alert.Tone != ToneTileAlert || alert.Caption != "просрочено, 1"+hNb+"должник" {
		t.Errorf("просрочка 60+: %+v", alert)
	}
}

func TestHighlightOverdueCountsDistinctOwers(t *testing.T) {
	r := hReceivables(10_000, 0,
		hOwer("А", 5), hOwer("А", 40), // один контрагент, две строки
		hOwer("Б", 1),
		hOwer("В", 0), // срок не прошёл
		reports.ReceivableItem{Counterparty: "Г", AmountKopecks: 1}, // без срока (DaysOverdue nil)
	)
	tile := overdueReceivablesTile(r)
	if tile == nil || tile.Caption != "просрочено, 2"+hNb+"должника" {
		t.Errorf("плитка: %+v", tile)
	}
}

func TestHighlightOverdueCaptionPlurals(t *testing.T) {
	want := map[int]string{1: "должник", 2: "должника", 4: "должника", 5: "должников", 11: "должников", 12: "должников", 14: "должников", 21: "должник", 22: "должника", 25: "должников"}
	for n, word := range want {
		var items []reports.ReceivableItem
		for i := 0; i < n; i++ {
			items = append(items, hOwer(string(rune('A'+i%26))+strings.Repeat("x", i/26), 3))
		}
		tile := overdueReceivablesTile(hReceivables(1_000, 0, items...))
		if tile == nil {
			t.Fatalf("%d должников: плитки нет", n)
		}
		if got, wantCaption := tile.Caption, "просрочено, "+itoaH(n)+hNb+word; got != wantCaption {
			t.Errorf("%d: %q, ожидалось %q", n, got, wantCaption)
		}
	}
}

func itoaH(n int) string {
	if n == 0 {
		return "0"
	}
	var b []byte
	for ; n > 0; n /= 10 {
		b = append([]byte{byte('0' + n%10)}, b...)
	}
	return string(b)
}

func TestHighlightOverdueSkippedWithoutOverdue(t *testing.T) {
	cases := map[string]reports.ReceivablesReport{
		"нет as_of": {},
		"просрочка неизвестна":    {AsOf: hAsOf},
		"просрочки нет":           hReceivables(0, 0, hOwer("А", 0)),
		"сумма есть, строк нет":   hReceivables(1_000, 0),
		"отрицательная просрочка": hReceivables(-5, 0, hOwer("А", 3)),
	}
	for name, r := range cases {
		if tile := overdueReceivablesTile(r); tile != nil {
			t.Errorf("%s: плитка есть: %+v", name, *tile)
		}
	}
}

// ---- next_deadline

func hDeadline(title string, days int, amount *int64) reports.DeadlinesReport {
	d := days
	return reports.DeadlinesReport{AsOf: hAsOf, Items: []reports.DeadlineItem{{Title: title, DaysUntilDue: &d, AmountKopecks: amount}}}
}

func TestHighlightNextDeadlineValuesAndTones(t *testing.T) {
	cases := []struct {
		days  int
		value string
		tone  TileTone
	}{
		{0, "сегодня", ToneTileAttention},
		{1, "завтра", ToneTileAttention},
		{2, "через 2" + hNb + "дня", ToneTileAttention},
		{6, "через 6" + hNb + "дней", ToneTileAttention},
		{7, "через 7" + hNb + "дней", ToneTileAttention}, // ровно 7 — ещё внимание
		{8, "через 8" + hNb + "дней", ToneTileNeutral},   // 8 — спокойно
		{21, "через 21" + hNb + "день", ToneTileNeutral},
		{-1, "просрочен на 1" + hNb + "дн.", ToneTileAlert},
		{-3, "просрочен на 3" + hNb + "дн.", ToneTileAlert},
	}
	for _, c := range cases {
		tile := nextDeadlineTile(hDeadline("УСН", c.days, nil))
		if tile == nil {
			t.Fatalf("%d дн.: плитки нет", c.days)
		}
		if tile.Value != c.value || tile.Tone != c.tone || tile.ID != TileNextDeadline || tile.Target != TargetDeadlines {
			t.Errorf("%d дн.: %+v, ожидалось %q и тон %s", c.days, *tile, c.value, c.tone)
		}
	}
}

func TestHighlightNextDeadlineCaption(t *testing.T) {
	withAmount := nextDeadlineTile(hDeadline("Налог УСН", 6, hK(8_500_000)))
	if withAmount == nil || withAmount.Caption != "Налог УСН, 85"+hNb+"тыс."+hNb+hRub {
		t.Errorf("с суммой: %+v", withAmount)
	}
	noAmount := nextDeadlineTile(hDeadline("Отчёт в ФНС", 6, nil))
	if noAmount == nil || noAmount.Caption != "Отчёт в ФНС" {
		t.Errorf("без суммы: %+v", noAmount)
	}
}

func TestHighlightNextDeadlineTakesTheFirstItem(t *testing.T) {
	d1, d2 := 5, 9
	r := reports.DeadlinesReport{AsOf: hAsOf, Items: []reports.DeadlineItem{
		{Title: "Первый", DaysUntilDue: &d1}, {Title: "Второй", DaysUntilDue: &d2},
	}}
	if tile := nextDeadlineTile(r); tile == nil || tile.Caption != "Первый" {
		t.Errorf("плитка: %+v", tile)
	}
}

func TestHighlightNextDeadlineSkipped(t *testing.T) {
	noDays := reports.DeadlinesReport{AsOf: hAsOf, Items: []reports.DeadlineItem{{Title: "Без дней"}}}
	for name, r := range map[string]reports.DeadlinesReport{
		"нет as_of":      {Items: []reports.DeadlineItem{{Title: "X"}}},
		"нет сроков":     {AsOf: hAsOf},
		"дни неизвестны": noDays,
	} {
		if tile := nextDeadlineTile(r); tile != nil {
			t.Errorf("%s: плитка есть: %+v", name, *tile)
		}
	}
}

// ---- runway (те же числа и правила, что в daily-insight)

func hRunwayTile(balanceRub int64, change *int64) *Tile {
	return runwayTile(rwBalance(rub(balanceRub), change), rwProfit(rwSummer(100)...))
}

func TestHighlightRunwayThresholds(t *testing.T) {
	falling := hK(-1)
	cases := []struct {
		name       string
		balanceRub int64 // расходы 1000 ₽ в день: дни = остаток в тысячах
		value      string
		tone       TileTone
		none       bool
	}{
		{"13 дней — тревога", 13_000, "13" + hNb + "дней", ToneTileAlert, false},
		{"13,999 дня — тревога (целая часть 13)", 13_999, "13" + hNb + "дней", ToneTileAlert, false},
		{"14 дней — внимание", 14_000, "14" + hNb + "дней", ToneTileAttention, false},
		{"29 дней — внимание", 29_000, "29" + hNb + "дней", ToneTileAttention, false},
		{"29,999 дня — внимание", 29_999, "29" + hNb + "дней", ToneTileAttention, false},
		{"30 дней — плитки нет", 30_000, "", "", true},
		{"60 дней — плитки нет", 60_000, "", "", true},
		{"1 день", 1_000, "1" + hNb + "день", ToneTileAlert, false},
		{"21 день", 21_000, "21" + hNb + "день", ToneTileAttention, false},
	}
	for _, c := range cases {
		tile := hRunwayTile(c.balanceRub, falling)
		if c.none {
			if tile != nil {
				t.Errorf("%s: плитка есть: %+v", c.name, *tile)
			}
			continue
		}
		if tile == nil {
			t.Fatalf("%s: плитки нет", c.name)
		}
		if tile.Value != c.value || tile.Tone != c.tone || tile.ID != TileRunway || tile.Caption != "хватит денег" || tile.Target != TargetBalance {
			t.Errorf("%s: %+v, ожидалось %q, тон %s", c.name, *tile, c.value, c.tone)
		}
	}
}

func TestHighlightRunwayFollowsTheRule(t *testing.T) {
	// остаток растёт и убытка нет: правило не срабатывает, плитки нет, хотя запас всего 20 дней
	if tile := hRunwayTile(20_000, hK(1)); tile != nil {
		t.Errorf("остаток растёт: плитка есть: %+v", *tile)
	}
	// изменение неизвестно, убытка нет: условие неизвестно, плитки нет
	if tile := hRunwayTile(20_000, nil); tile != nil {
		t.Errorf("условие неизвестно: плитка есть: %+v", *tile)
	}
	// убыток вместо падения остатка: срабатывает
	lossy := runwayTile(rwBalance(rub(20_000), hK(1)), rwProfit(rwSummer(-100)...))
	if lossy == nil || lossy.Value != "20"+hNb+"дней" {
		t.Errorf("убыток: %+v", lossy)
	}
	// остаток ноль или меньше: тревога, 0 дней, без условия
	zero := runwayTile(rwBalance(0, nil), rwProfit(rwSummer(100)...))
	if zero == nil || zero.Value != "0"+hNb+"дней" || zero.Tone != ToneTileAlert {
		t.Errorf("нулевой остаток: %+v", zero)
	}
	// нет данных или не те отчёты: правило не оценивается, плитки нет
	if tile := runwayTile(reports.BalanceReport{}, reports.ProfitReport{}); tile != nil {
		t.Errorf("нет данных: %+v", *tile)
	}
	if tile := runwayTile(rwBalance(rub(5_000), hK(-1)), rwProfit(rwMonth("2026-08", 31_000, 1))); tile != nil {
		t.Errorf("мало месяцев: %+v", *tile)
	}
}

// ---- profit_month

func hPeriod(key string, from time.Time, partial bool) *reports.PeriodView {
	return &reports.PeriodView{Key: key, From: reports.Date(from), To: reports.Date(from.AddDate(0, 1, -1)), Partial: partial}
}

func hProfit(profit int64, period *reports.PeriodView, bps *int, dataFrom *reports.Date) reports.ProfitReport {
	r := reports.ProfitReport{AsOf: hAsOf, Period: period, ProfitKopecks: hK(profit), DataFrom: dataFrom, IncomeKopecks: hK(100), ExpenseKopecks: hK(100 - profit)}
	if bps != nil {
		r.Comparison = &reports.ProfitComparison{ProfitChangeBps: bps}
	}
	return r
}

var (
	hSep  = time.Date(2026, time.September, 1, 0, 0, 0, 0, time.UTC)
	hAug  = time.Date(2026, time.August, 1, 0, 0, 0, 0, time.UTC)
	hFrom = hDate(2024, time.December, 1)
)

func TestHighlightProfitTakesLastFullMonth(t *testing.T) {
	current := hProfit(5_000_000, hPeriod("2026-09", hSep, true), hI(100), hFrom)
	last := hProfit(25_000_000, hPeriod("2026-08", hAug, false), hI(1250), hFrom)
	tile := profitMonthTile(current, last)
	if tile == nil || tile.ID != TileProfitMonth || tile.Value != "250"+hNb+"тыс."+hNb+hRub || tile.Caption != "прибыль за август" ||
		tile.Tone != ToneTileNeutral || tile.Target != TargetProfit {
		t.Fatalf("плитка: %+v", tile)
	}
	if tile.Trend == nil || tile.Trend.Direction != TrendUp || tile.Trend.Text != "+13% к прошлому месяцу" {
		t.Errorf("тренд: %+v", tile.Trend)
	}
}

func TestHighlightProfitFallsBackToCurrentMonth(t *testing.T) {
	current := hProfit(5_000_000, hPeriod("2026-09", hSep, true), hI(-300), hDate(2026, time.August, 20))
	// прошлый месяц начался раньше первого дня данных: неполный, не берётся
	last := hProfit(25_000_000, hPeriod("2026-08", hAug, false), nil, hDate(2026, time.August, 20))
	tile := profitMonthTile(current, last)
	if tile == nil || tile.Value != "50"+hNb+"тыс."+hNb+hRub || tile.Caption != "прибыль в этом месяце" {
		t.Fatalf("плитка: %+v", tile)
	}
	if tile.Trend == nil || tile.Trend.Direction != TrendDown || tile.Trend.Text != hMinus+"3% к прошлому месяцу" {
		t.Errorf("тренд: %+v", tile.Trend)
	}
	// прошлого месяца нет вовсе
	if tile := profitMonthTile(current, reports.ProfitReport{}); tile == nil || tile.Caption != "прибыль в этом месяце" {
		t.Errorf("нет прошлого месяца: %+v", tile)
	}
	// первый день данных ровно в первый день месяца — месяц целый
	edge := hProfit(25_000_000, hPeriod("2026-08", hAug, false), nil, hDate(2026, time.August, 1))
	if tile := profitMonthTile(current, edge); tile == nil || tile.Caption != "прибыль за август" {
		t.Errorf("граница данных: %+v", tile)
	}
}

func TestHighlightProfitLossIsNegative(t *testing.T) {
	last := hProfit(-4_200_000, hPeriod("2026-08", hAug, false), hI(5000), hFrom)
	tile := profitMonthTile(reports.ProfitReport{}, last)
	if tile == nil || tile.Value != hMinus+"42"+hNb+"тыс."+hNb+hRub || tile.Tone != ToneTileAttention {
		t.Fatalf("убыток: %+v", tile)
	}
	// убыток уменьшился (−200 → −100): изменение положительное, тренд растёт
	if tile.Trend == nil || tile.Trend.Direction != TrendUp || tile.Trend.Text != "+50% к прошлому месяцу" {
		t.Errorf("тренд убытка: %+v", tile.Trend)
	}
}

func TestHighlightProfitTrendEdges(t *testing.T) {
	period := hPeriod("2026-08", hAug, false)
	flat := profitMonthTile(reports.ProfitReport{}, hProfit(1_000, period, hI(0), hFrom))
	if flat == nil || flat.Trend == nil || flat.Trend.Direction != TrendFlat || flat.Trend.Text != "без изменений к прошлому месяцу" {
		t.Errorf("без изменений: %+v", flat)
	}
	none := profitMonthTile(reports.ProfitReport{}, hProfit(1_000, period, nil, hFrom))
	if none == nil || none.Trend != nil {
		t.Errorf("прошлая прибыль ноль: %+v", none)
	}
	if tile := profitMonthTile(reports.ProfitReport{}, reports.ProfitReport{}); tile != nil {
		t.Errorf("нет данных: %+v", *tile)
	}
}

func TestHighlightProfitEmptyPeriodIsNoData(t *testing.T) {
	period := hPeriod("2026-08", hAug, false)
	empty := hProfit(0, period, nil, hFrom)
	empty.IncomeKopecks, empty.ExpenseKopecks = hK(0), hK(0)
	if tile := profitMonthTile(reports.ProfitReport{}, empty); tile != nil {
		t.Errorf("нулевой период: плитка есть: %+v", *tile)
	}
	// пустой завершённый месяц не гасит плитку, если у текущего месяца данные есть
	current := hProfit(5_000_000, hPeriod("2026-09", hSep, true), nil, hFrom)
	if tile := profitMonthTile(current, empty); tile == nil || tile.Caption != "прибыль в этом месяце" {
		t.Errorf("откат на текущий месяц: %+v", tile)
	}
	// настоящий нулевой результат при ненулевых доходах и расходах — это данные
	zero := hProfit(0, period, nil, hFrom)
	if tile := profitMonthTile(reports.ProfitReport{}, zero); tile == nil || tile.Value != "0"+hNb+hRub || tile.Tone != ToneTileNeutral {
		t.Errorf("доходы равны расходам: %+v (нулевая прибыль не убыток, тон спокойный)", tile)
	}
}

func TestHighlightProfitCaptionMonthNames(t *testing.T) {
	names := []string{"январь", "февраль", "март", "апрель", "май", "июнь", "июль", "август", "сентябрь", "октябрь", "ноябрь", "декабрь"}
	for i, name := range names {
		from := time.Date(2026, time.Month(i+1), 1, 0, 0, 0, 0, time.UTC)
		tile := profitMonthTile(reports.ProfitReport{}, hProfit(100, hPeriod("k", from, false), nil, hFrom))
		if tile == nil || tile.Caption != "прибыль за "+name {
			t.Errorf("%s: %+v", name, tile)
		}
	}
}

// ---- payables_due

func hPayables(due7, overdue *int64) reports.PayablesReport {
	return reports.PayablesReport{AsOf: hAsOf, DueWithin7dKopecks: due7, OverdueKopecks: overdue}
}

func TestHighlightPayablesTile(t *testing.T) {
	calm := payablesDueTile(hPayables(hK(18_000_000), hK(0)))
	if calm == nil || calm.ID != TilePayablesDue || calm.Value != "180"+hNb+"тыс."+hNb+hRub || calm.Caption != "к оплате на неделю" ||
		calm.Tone != ToneTileNeutral || calm.Target != TargetPayables {
		t.Errorf("без просрочки: %+v", calm)
	}
	if tile := payablesDueTile(hPayables(hK(18_000_000), hK(1))); tile == nil || tile.Tone != ToneTileAttention {
		t.Errorf("с просрочкой: %+v", tile)
	}
	if tile := payablesDueTile(hPayables(hK(18_000_000), nil)); tile == nil || tile.Tone != ToneTileNeutral {
		t.Errorf("просрочка неизвестна: %+v", tile)
	}
	for name, p := range map[string]reports.PayablesReport{
		"нет as_of":            {DueWithin7dKopecks: hK(100)},
		"на неделю неизвестно": {AsOf: hAsOf},
		"на неделю ноль":       hPayables(hK(0), hK(500)),
	} {
		if tile := payablesDueTile(p); tile != nil {
			t.Errorf("%s: плитка есть: %+v", name, *tile)
		}
	}
}

// ---- expenses_month_change

func hExpenses(total, prev int64, partial bool) reports.ExpensesReport {
	return reports.ExpensesReport{
		AsOf: hAsOf, Period: hPeriod("2026-09", hSep, partial), TotalKopecks: hK(total),
		Comparison: &reports.ExpensesComparison{TotalKopecks: prev, ChangeKopecks: total - prev},
	}
}

func TestHighlightExpensesThreshold(t *testing.T) {
	const base = 10_000_000 // 100 000 ₽
	cases := []struct {
		name  string
		total int64
		show  bool
		dir   TrendDirection
		text  string
		tone  TileTone
	}{
		{"ровно +15% — не заметно", base + base*15/100, false, "", "", ""},
		{"+15,01% — заметно", base + base*1501/10_000, true, TrendUp, "+15% к прошлому месяцу", ToneTileAttention},
		{"+18%", base + base*18/100, true, TrendUp, "+18% к прошлому месяцу", ToneTileAttention},
		{"ровно −15% — не заметно", base - base*15/100, false, "", "", ""},
		{"−15,01% — заметно", base - base*1501/10_000, true, TrendDown, hMinus + "15% к прошлому месяцу", ToneTileNeutral},
		{"без изменений", base, false, "", "", ""},
		{"+5%", base + base*5/100, false, "", "", ""},
	}
	for _, c := range cases {
		tile := expensesMonthTile(hExpenses(c.total, base, true))
		if !c.show {
			if tile != nil {
				t.Errorf("%s: плитка есть: %+v", c.name, *tile)
			}
			continue
		}
		if tile == nil {
			t.Fatalf("%s: плитки нет", c.name)
		}
		if tile.Trend == nil || tile.Trend.Direction != c.dir || tile.Trend.Text != c.text || tile.Tone != c.tone ||
			tile.ID != TileExpensesMonth || tile.Target != TargetExpenses || tile.Caption != "расходы в этом месяце" {
			t.Errorf("%s: %+v (тренд %+v)", c.name, *tile, tile.Trend)
		}
	}
}

func TestHighlightExpensesZeroTotalIsNoData(t *testing.T) {
	if tile := expensesMonthTile(hExpenses(0, 10_000_000, true)); tile != nil {
		t.Errorf("расходов нет, а плитка есть: %+v", *tile)
	}
	if tile := expensesMonthTile(hExpenses(-100, 10_000_000, true)); tile != nil {
		t.Errorf("отрицательный итог расходов: плитка есть: %+v", *tile)
	}
}

func TestHighlightExpensesCaptionAndSkips(t *testing.T) {
	full := expensesMonthTile(hExpenses(20_000_000, 10_000_000, false))
	if full == nil || full.Caption != "расходы за сентябрь" || full.Value != "200"+hNb+"тыс."+hNb+hRub {
		t.Errorf("завершённый месяц: %+v", full)
	}
	for name, e := range map[string]reports.ExpensesReport{
		"нет as_of": {},
		"предыдущих расходов нет": hExpenses(20_000_000, 0, true),
		"нет сравнения":           {AsOf: hAsOf, Period: hPeriod("k", hSep, true), TotalKopecks: hK(1)},
	} {
		if tile := expensesMonthTile(e); tile != nil {
			t.Errorf("%s: плитка есть: %+v", name, *tile)
		}
	}
}

// ---- выбор и порядок

func hT(id TileID, tone TileTone, asOf string) Tile {
	d, _ := time.Parse("2006-01-02", asOf)
	return Tile{ID: id, Value: string(id), Tone: tone, AsOf: d}
}

func hIDs(tiles []Tile) []TileID {
	out := make([]TileID, 0, len(tiles))
	for _, t := range tiles {
		out = append(out, t.ID)
	}
	return out
}

func hSame(t *testing.T, name string, got []Tile, want ...TileID) {
	t.Helper()
	ids := hIDs(got)
	if len(ids) != len(want) {
		t.Errorf("%s: %v, ожидалось %v", name, ids, want)
		return
	}
	for i := range want {
		if ids[i] != want[i] {
			t.Errorf("%s: %v, ожидалось %v", name, ids, want)
			return
		}
	}
}

func TestHighlightSelectDefaultOrder(t *testing.T) {
	n := ToneTileNeutral
	defaults := []Tile{hT(TileBalance, n, "2026-09-29"), hT(TileIncome7d, n, "2026-09-29"), hT(TileOverdueReceivables, n, "2026-09-29"), hT(TileNextDeadline, n, "2026-09-29")}
	hSame(t, "порядок по умолчанию", selectTiles(defaults, nil, nil), TileBalance, TileIncome7d, TileOverdueReceivables, TileNextDeadline)
}

func TestHighlightSelectAlarmsRiseAbove(t *testing.T) {
	n, a, al := ToneTileNeutral, ToneTileAttention, ToneTileAlert
	defaults := []Tile{
		hT(TileBalance, n, "2026-09-29"), hT(TileIncome7d, n, "2026-09-29"),
		hT(TileOverdueReceivables, a, "2026-09-29"), hT(TileNextDeadline, al, "2026-09-29"),
	}
	// тревога, затем внимание, затем спокойные в исходном порядке
	hSame(t, "тоны", selectTiles(defaults, nil, nil), TileNextDeadline, TileOverdueReceivables, TileBalance, TileIncome7d)

	// два одного тона сохраняют порядок по умолчанию (сортировка устойчива)
	two := []Tile{hT(TileBalance, a, "2026-09-29"), hT(TileIncome7d, n, "2026-09-29"), hT(TileOverdueReceivables, a, "2026-09-29"), hT(TileNextDeadline, n, "2026-09-29")}
	hSame(t, "устойчивость", selectTiles(two, nil, nil), TileBalance, TileOverdueReceivables, TileIncome7d, TileNextDeadline)
}

func TestHighlightSelectRunwayIsFirst(t *testing.T) {
	n, al := ToneTileNeutral, ToneTileAlert
	runway := hT(TileRunway, ToneTileAttention, "2026-09-29")
	defaults := []Tile{hT(TileBalance, n, "2026-09-29"), hT(TileIncome7d, n, "2026-09-29"), hT(TileOverdueReceivables, al, "2026-09-29")}
	// даже тревожная плитка по умолчанию не встаёт выше runway; из-за лимита в 4 последняя спокойная уходит
	hSame(t, "runway первой", selectTiles(defaults, &runway, nil), TileRunway, TileOverdueReceivables, TileBalance, TileIncome7d)
	four := append(defaults, hT(TileNextDeadline, n, "2026-09-29"))
	hSame(t, "runway вытесняет последнюю", selectTiles(four, &runway, nil), TileRunway, TileOverdueReceivables, TileBalance, TileIncome7d)
}

func TestHighlightSelectFillsFromExtras(t *testing.T) {
	n := ToneTileNeutral
	defaults := []Tile{hT(TileBalance, n, "2026-09-29"), hT(TileNextDeadline, n, "2026-09-29")}
	extras := []Tile{hT(TileProfitMonth, n, "2026-09-29"), hT(TilePayablesDue, n, "2026-09-29"), hT(TileExpensesMonth, n, "2026-09-29")}
	hSame(t, "добор", selectTiles(defaults, nil, extras), TileBalance, TileNextDeadline, TileProfitMonth, TilePayablesDue)
	// добор только до четырёх: пятая не берётся
	hSame(t, "добор до четырёх", selectTiles(defaults[:1], nil, extras), TileBalance, TileProfitMonth, TilePayablesDue, TileExpensesMonth)
	// все четыре по умолчанию на месте: extras не нужны
	four := []Tile{hT(TileBalance, n, "d"), hT(TileIncome7d, n, "d"), hT(TileOverdueReceivables, n, "d"), hT(TileNextDeadline, n, "d")}
	hSame(t, "extras не лезут", selectTiles(four, nil, extras), TileBalance, TileIncome7d, TileOverdueReceivables, TileNextDeadline)
	// extras не поднимаются по тону выше плиток по умолчанию
	alarm := []Tile{hT(TileProfitMonth, ToneTileAlert, "d")}
	hSame(t, "тревожный extras в конце", selectTiles(defaults, nil, alarm), TileBalance, TileNextDeadline, TileProfitMonth)
}

func TestHighlightSelectMaximumIsFour(t *testing.T) {
	n := ToneTileNeutral
	var defaults []Tile
	for _, id := range []TileID{TileBalance, TileIncome7d, TileOverdueReceivables, TileNextDeadline} {
		defaults = append(defaults, hT(id, n, "d"))
	}
	runway := hT(TileRunway, ToneTileAlert, "d")
	extras := []Tile{hT(TileProfitMonth, n, "d"), hT(TilePayablesDue, n, "d"), hT(TileExpensesMonth, n, "d")}
	for name, got := range map[string][]Tile{
		"без runway":      selectTiles(defaults, nil, extras),
		"с runway":        selectTiles(defaults, &runway, extras),
		"одни extras":     selectTiles(nil, nil, extras),
		"одни extras+run": selectTiles(nil, &runway, extras),
	} {
		if len(got) > MaxTiles || len(got) == 0 {
			t.Errorf("%s: %d плиток (%v)", name, len(got), hIDs(got))
		}
	}
	if MaxTiles != 4 || MinTiles != 2 {
		t.Errorf("пределы %d и %d, в контракте 4 и 2", MaxTiles, MinTiles)
	}
}

func TestHighlightSelectFewerThanTwoIsEmpty(t *testing.T) {
	n := ToneTileNeutral
	if got := selectTiles(nil, nil, nil); len(got) != 0 || got == nil {
		t.Errorf("пусто: %v (nil %v)", got, got == nil)
	}
	if got := selectTiles([]Tile{hT(TileBalance, n, "d")}, nil, nil); len(got) != 0 || got == nil {
		t.Errorf("одна плитка: %v", hIDs(got))
	}
	// одна плитка по умолчанию и одна из extras — уже две
	hSame(t, "две плитки", selectTiles([]Tile{hT(TileBalance, n, "d")}, nil, []Tile{hT(TileProfitMonth, n, "d")}), TileBalance, TileProfitMonth)
	// runway и одна плитка — две
	runway := hT(TileRunway, ToneTileAlert, "d")
	hSame(t, "runway и ещё одна", selectTiles([]Tile{hT(TileBalance, n, "d")}, &runway, nil), TileRunway, TileBalance)
	// одна runway — одна плитка: пусто
	if got := selectTiles(nil, &runway, nil); len(got) != 0 {
		t.Errorf("одна runway: %v", hIDs(got))
	}
}

// ---- сборка: as_of и пропуск без данных

func hFull() tileInput {
	over := []reports.ReceivableItem{hOwer("Покупатель", 62)}
	return tileInput{
		balance:     hBalance(124_000_000, hK(9_000_000)),
		receivables: hReceivables(64_000_000, 64_000_000, over...),
		payables:    hPayables(hK(18_000_000), hK(0)),
		deadlines:   hDeadline("Налог УСН", 6, hK(8_500_000)),
		profit:      hProfit(10_000_000, hPeriod("2026-09", hSep, true), hI(200), hFrom),
		profitLast:  hProfit(25_000_000, hPeriod("2026-08", hAug, false), hI(300), hFrom),
		expenses:    hExpenses(20_000_000, 10_000_000, true),
		income:      hIncome(31_200_000, true),
	}
}

func TestHighlightsFromFullInput(t *testing.T) {
	h := highlightsFrom(hFull())
	// тревога (дебиторка 60+) выше внимания (срок через 6 дней) выше спокойных (остаток, поступления)
	hSame(t, "полный набор", h.Tiles, TileOverdueReceivables, TileNextDeadline, TileBalance, TileIncome7d)
	if h.AsOf == nil || h.AsOf.Time().Format("2006-01-02") != "2026-09-29" {
		t.Errorf("as_of: %v", h.AsOf)
	}
}

func TestHighlightsFromNoDataIsEmpty(t *testing.T) {
	h := highlightsFrom(tileInput{})
	if len(h.Tiles) != 0 || h.Tiles == nil || h.AsOf != nil {
		t.Errorf("нет данных: %+v", h)
	}
}

func TestHighlightsFromSkipsNoDataTiles(t *testing.T) {
	in := hFull()
	in.receivables = reports.ReceivablesReport{} // нет данных
	in.income = reports.IncomeWindowReport{}     // нет данных
	h := highlightsFrom(in)
	// остаются balance и next_deadline (по умолчанию), добираются profit_month и payables_due; ни нулей, ни «—» вместо пропущенных
	hSame(t, "добор", h.Tiles, TileNextDeadline, TileBalance, TileProfitMonth, TilePayablesDue)
	for _, tile := range h.Tiles {
		if tile.Value == "" || strings.Contains(tile.Value, "—") || tile.Value == "0"+hNb+hRub {
			t.Errorf("заглушка вместо данных: %+v", tile)
		}
	}
}

func TestHighlightsFromOldestAsOfShown(t *testing.T) {
	// порядок показа: дебиторка (тревога), срок, остаток, поступления; самая старая дата у последней плитки, у первой новая
	for name, oldestAt := range map[string]string{"последняя": "income", "средняя": "balance", "вторая": "deadlines"} {
		in := hFull()
		newest := hDate(2026, time.September, 29)
		old := hDate(2026, time.September, 20)
		in.receivables.AsOf = hDate(2026, time.September, 28)
		in.deadlines.AsOf = newest
		in.balance.AsOf = newest
		in.income.AsOf = newest
		// скрытые плитки (прошлый месяц, расходы, кредиторка) имеют ещё более старую дату, в as_of она не входит
		in.profit.AsOf = hDate(2026, time.September, 10)
		in.profitLast.AsOf = hDate(2026, time.September, 10)
		in.expenses.AsOf = hDate(2026, time.September, 10)
		in.payables.AsOf = hDate(2026, time.September, 10)
		switch oldestAt {
		case "income":
			in.income.AsOf = old
		case "balance":
			in.balance.AsOf = old
		case "deadlines":
			in.deadlines.AsOf = old
		}
		h := highlightsFrom(in)
		hSame(t, name, h.Tiles, TileOverdueReceivables, TileNextDeadline, TileBalance, TileIncome7d)
		if h.AsOf == nil || h.AsOf.Time().Format("2006-01-02") != "2026-09-20" {
			t.Errorf("%s: as_of %v: ожидалась дата самых старых показанных данных 2026-09-20, не новейшая и не дата скрытых плиток", name, h.AsOf)
		}
	}
}

func TestHighlightsFromHiddenTilesNoAsOf(t *testing.T) {
	in := tileInput{balance: hBalance(1_000, nil)} // одна плитка: меньше двух — пусто
	h := highlightsFrom(in)
	if len(h.Tiles) != 0 || h.AsOf != nil {
		t.Errorf("%+v", h)
	}
}

func TestHighlightsNoNamesInTexts(t *testing.T) {
	in := hFull()
	in.receivables = hReceivables(64_000_000, 64_000_000, hOwer("ООО «СтройАльянс»", 62), hOwer("ИП Петров", 5))
	in.deadlines = hDeadline("Налог УСН", 6, nil)
	h := highlightsFrom(in)
	for _, tile := range h.Tiles {
		text := tile.Value + "|" + tile.Caption
		if tr := tile.Trend; tr != nil {
			text += "|" + tr.Text
		}
		for _, name := range []string{"СтройАльянс", "Петров", "ООО", "ИП"} {
			if strings.Contains(text, name) {
				t.Errorf("плитка %s содержит %q: %s", tile.ID, name, text)
			}
		}
	}
}

// ---- BuildHighlights: вызовы отчётов и ошибки

type hlSource struct {
	in      tileInput
	failAt  string
	calls   []string
	ids     map[uuid.UUID]int
	periods []string
	days    int
}

func (s *hlSource) rec(name string, id uuid.UUID) error {
	s.calls = append(s.calls, name)
	if s.ids == nil {
		s.ids = map[uuid.UUID]int{}
	}
	s.ids[id]++
	if s.failAt == name {
		return errors.New("сбой " + name)
	}
	return nil
}

func (s *hlSource) Balance(_ context.Context, id uuid.UUID) (reports.BalanceReport, error) {
	return s.in.balance, s.rec("balance", id)
}
func (s *hlSource) Receivables(_ context.Context, id uuid.UUID) (reports.ReceivablesReport, error) {
	return s.in.receivables, s.rec("receivables", id)
}
func (s *hlSource) Payables(_ context.Context, id uuid.UUID) (reports.PayablesReport, error) {
	return s.in.payables, s.rec("payables", id)
}
func (s *hlSource) Deadlines(_ context.Context, id uuid.UUID) (reports.DeadlinesReport, error) {
	return s.in.deadlines, s.rec("deadlines", id)
}
func (s *hlSource) Expenses(_ context.Context, id uuid.UUID, period string) (reports.ExpensesReport, error) {
	s.periods = append(s.periods, "expenses:"+period)
	return s.in.expenses, s.rec("expenses", id)
}
func (s *hlSource) Profit(_ context.Context, id uuid.UUID, period string) (reports.ProfitReport, error) {
	s.periods = append(s.periods, "profit:"+period)
	if period == reports.PeriodLastMonth {
		return s.in.profitLast, s.rec("profit_last", id)
	}
	return s.in.profit, s.rec("profit", id)
}
func (s *hlSource) IncomeWindow(_ context.Context, id uuid.UUID, days int) (reports.IncomeWindowReport, error) {
	s.days = days
	return s.in.income, s.rec("income", id)
}

func TestBuildHighlightsAsksForOneClient(t *testing.T) {
	id := uuid.New()
	src := &hlSource{in: hFull()}
	h, err := BuildHighlights(context.Background(), src, id)
	if err != nil {
		t.Fatal(err)
	}
	if len(src.ids) != 1 || src.ids[id] != len(src.calls) {
		t.Errorf("отчёты запрошены для клиентов %v, ожидался только %v (%d вызовов: %v)", src.ids, id, len(src.calls), src.calls)
	}
	if src.days != 7 {
		t.Errorf("окно поступлений %d дн., ожидалось 7", src.days)
	}
	got := strings.Join(src.periods, ",")
	for _, want := range []string{"profit:", "profit:last_month", "expenses:"} {
		if !strings.Contains(got, want) {
			t.Errorf("не запрошено %q: %s", want, got)
		}
	}
	if len(h.Tiles) != 4 {
		t.Errorf("плиток %d", len(h.Tiles))
	}
}

func TestBuildHighlightsReportFailureIsAnError(t *testing.T) {
	for _, name := range []string{"balance", "receivables", "payables", "deadlines", "profit", "expenses", "profit_last", "income"} {
		src := &hlSource{in: hFull(), failAt: name}
		if _, err := BuildHighlights(context.Background(), src, uuid.New()); err == nil {
			t.Errorf("сбой %s не вернулся ошибкой (тихая пустая карточка скрыла бы сбой)", name)
		}
	}
}

// ---- демо-клиент на строках демо-данных (чистые функции, без БД)

const hDemoDeadline = "РСВ и 6-НДФЛ за 9 месяцев (25.10 — воскресенье)"

// hDemoInput — отчёты демо-клиента на 29.09.2026 в тех числах, что в сид-данных (копейки): остаток 1 529 482 ₽ против 1 660 410 ₽
// месяц назад, поступления за 7 дней 619 867 ₽, просрочка 920 000 ₽ у трёх должников (640 000 ₽ дольше 60 дней), ближайший срок
// 26.10 через 27 дней без суммы. Ряд месяцев профита для запаса хода задан отдельно (hDemoMonths).
func hDemoInput() tileInput {
	return tileInput{
		balance: hBalance(152_948_200, hK(-13_092_800)),
		receivables: hReceivables(92_000_000, 64_000_000,
			hOwer("Дебитор 1", 62), hOwer("Дебитор 2", 20), hOwer("Дебитор 3", 5)),
		deadlines: hDeadline(hDemoDeadline, 27, nil),
		income:    hIncome(61_986_700, true),
	}
}

// hDemoMonths — июнь, июль, август 2026 демо-клиента (расходы 2 114 682 ₽, 2 136 652 ₽, 2 158 952 ₽: всего 6 410 286 ₽ за 92 дня).
func hDemoMonths() []reports.ProfitMonth {
	m := func(key string, expense, profit int64) reports.ProfitMonth {
		return reports.ProfitMonth{Key: key, ExpenseKopecks: hK(expense), ProfitKopecks: hK(profit)}
	}
	return []reports.ProfitMonth{
		m("2026-06", 211_468_200, 38_831_800), m("2026-07", 213_665_200, 36_134_800), m("2026-08", 215_895_200, 34_304_800),
	}
}

// Запаса хода меньше 30 дней нет: плитки идут по умолчанию, и ближайший срок («через 27 дней», название без суммы) входит четвёртым.
// Просрочка 60+ дней (тревога) поднимается выше спокойных остатка и поступлений.
func TestHighlightsDemoWithoutRunway(t *testing.T) {
	h := highlightsFrom(hDemoInput())
	hSame(t, "демо без runway", h.Tiles, TileOverdueReceivables, TileBalance, TileIncome7d, TileNextDeadline)

	deadline := h.Tiles[3]
	if deadline.Value != "через 27"+hNb+"дней" || deadline.Caption != hDemoDeadline || deadline.Tone != ToneTileNeutral || deadline.Target != TargetDeadlines || deadline.Trend != nil {
		t.Errorf("ближайший срок: %+v", deadline)
	}
	over := h.Tiles[0]
	if over.Value != "920"+hNb+"тыс."+hNb+hRub || over.Caption != "просрочено, 3"+hNb+"должника" || over.Tone != ToneTileAlert {
		t.Errorf("просрочка: %+v", over)
	}
	bal := h.Tiles[1]
	if bal.Value != "1,53"+hNb+"млн"+hNb+hRub || bal.Trend == nil || bal.Trend.Direction != TrendDown || bal.Trend.Text != hMinus+"8% за 30 дн." {
		t.Errorf("остаток: %+v", bal)
	}
	if inc := h.Tiles[2]; inc.Value != "620"+hNb+"тыс."+hNb+hRub {
		t.Errorf("поступления: %+v", inc)
	}
}

// Запас хода 21 день (расчёт по правилу runway: остаток падает, меньше 30 дней, больше 14): плитка идёт первой с вниманием, а ближайший срок
// как пятая по порядку в карточку из четырёх не попадает.
func TestHighlightsDemoWithRunway(t *testing.T) {
	in := hDemoInput()
	in.profit = reports.ProfitReport{AsOf: hAsOf, Months: hDemoMonths()}
	h := highlightsFrom(in)
	hSame(t, "демо с runway", h.Tiles, TileRunway, TileOverdueReceivables, TileBalance, TileIncome7d)
	if run := h.Tiles[0]; run.Value != "21"+hNb+"день" || run.Tone != ToneTileAttention || run.Caption != "хватит денег" || run.Target != TargetBalance {
		t.Errorf("запас хода: %+v", run)
	}
	for _, tile := range h.Tiles {
		if tile.ID == TileNextDeadline {
			t.Errorf("ближайший срок вошёл в четыре плитки: %+v", tile)
		}
	}
}

// Без тревожной просрочки (до 60 дней) порядок тот же: внимание выше спокойных; всё спокойное идёт по умолчанию.
func TestHighlightsDemoOverdueBelowSixtyDays(t *testing.T) {
	in := hDemoInput()
	in.receivables = hReceivables(92_000_000, 0, hOwer("Дебитор 1", 45), hOwer("Дебитор 2", 20), hOwer("Дебитор 3", 5))
	h := highlightsFrom(in)
	hSame(t, "просрочка без 60+", h.Tiles, TileOverdueReceivables, TileBalance, TileIncome7d, TileNextDeadline)
	if h.Tiles[0].Tone != ToneTileAttention {
		t.Errorf("тон просрочки до 60 дней: %s", h.Tiles[0].Tone)
	}
	// совсем без просрочки: плитки по умолчанию в исходном порядке
	in.receivables = reports.ReceivablesReport{AsOf: hAsOf, OverdueKopecks: hK(0)}
	h = highlightsFrom(in)
	hSame(t, "без просрочки", h.Tiles, TileBalance, TileIncome7d, TileNextDeadline)
}
