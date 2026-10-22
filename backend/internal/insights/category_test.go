package insights

import (
	"context"
	"reflect"
	"testing"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// cat — категория отчёта: сумма периода и предыдущего периода в копейках.
func cat(name string, cur, prev int64) reports.ExpenseCategory {
	return reports.ExpenseCategory{Category: name, AmountKopecks: cur, PreviousAmountKopecks: prev}
}

// expReport — отчёт о расходах за период key; prevKey — ключ предыдущего
// периода из comparison. Итоги считаются из категорий.
func expReport(key string, partial bool, prevKey string, cats ...reports.ExpenseCategory) reports.ExpensesReport {
	var total, prevTotal int64
	for _, c := range cats {
		total += c.AmountKopecks
		prevTotal += c.PreviousAmountKopecks
	}
	asOf := testAsOf
	dataFrom := exDataFrom // первый день данных намного раньше любого периода: покрытие полное
	return reports.ExpensesReport{
		AsOf:         &asOf,
		DataFrom:     &dataFrom,
		Period:       &reports.PeriodView{Key: key, Partial: partial},
		TotalKopecks: &total,
		Categories:   cats,
		Comparison:   &reports.ExpensesComparison{Period: reports.PeriodView{Key: prevKey}, TotalKopecks: prevTotal},
	}
}

// onlyFlag возвращает единственный флаг результата или завершает тест.
func onlyFlag(t *testing.T, res Result) Flag {
	t.Helper()
	if len(res.Flags) != 1 {
		t.Fatalf("ожидался один флаг, есть %d: %+v", len(res.Flags), res.Flags)
	}
	return res.Flags[0]
}

const base = 1000_00 // база сравнения в копейках для граничных тестов

// Завершённый месяц: пороги 15% (строго больше) и +100% (включительно).
func TestCategoryChangeBoundariesCompleteMonth(t *testing.T) {
	cases := []struct {
		name string
		cur  int64
		prev int64
		tier Tier // TierNone — флага нет
	}{
		{"ровно +15%", 1150_00, base, TierNone},
		{"+15% и копейка", 1150_01, base, TierChange},
		{"ровно −15%", 850_00, base, TierNone},
		{"−15% и копейка", 849_99, base, TierChange},
		{"без изменений", base, base, TierNone},
		{"рост на 99,99%", 1999_99, base, TierChange},
		{"ровно удвоение", 2000_00, base, TierSpike},
		{"втрое", 3000_00, base, TierSpike},
		{"снижение вдвое", 500_00, base, TierChange},
		{"исчезла", 0, base, TierSpike},
		{"новая", 100_00, 0, TierSpike},
		{"нет ни там, ни там", 0, 0, TierNone},
	}
	for _, c := range cases {
		// Вторая категория стабильна, чтобы и база, и итог периода были ненулевыми.
		r := expReport("2026-08", false, "2026-07", cat("Тест", c.cur, c.prev), cat("Прочее", 100, 100))
		res := CategoryChange(r, nil, nil)
		if !res.Evaluated {
			t.Errorf("%s: правило не оценилось", c.name)
			continue
		}
		if c.tier == TierNone {
			if len(res.Flags) != 0 {
				t.Errorf("%s: флаг не ожидался, есть %+v", c.name, res.Flags)
			}
			continue
		}
		if len(res.Flags) != 1 || res.Flags[0].Tier != c.tier || res.Flags[0].Subject != "Тест" {
			t.Errorf("%s: ожидался один флаг %q, есть %+v", c.name, c.tier, res.Flags)
		}
	}
}

// Факты: сумма, база, изменение в б.п. (с округлением от нуля), новая/исчезнувшая,
// вид категории; название категории в фактах не светится.
func TestCategoryChangeFacts(t *testing.T) {
	check := func(name string, r reports.ExpensesReport, want CategoryChangeFacts, weight int64, tier Tier) {
		t.Helper()
		f := onlyFlag(t, CategoryChange(r, nil, nil))
		if f.Tier != tier || f.Weight != weight || !reflect.DeepEqual(f.Facts, want) {
			t.Errorf("%s:\n got  %+v\n want tier=%s weight=%d facts=%+v", name, f, tier, weight, want)
		}
	}
	bps := func(v int) *int { return &v }
	stable := cat("Прочее", 100, 100)

	check("рост на треть", expReport("2026-08", false, "2026-07", cat("Аренда", 240_000_00, 180_000_00), stable),
		CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 240_000_00, PreviousKopecks: 180_000_00, ChangeBps: bps(3333)},
		60_000_00, TierChange)
	check("скачок втрое", expReport("2025-10", false, "2025-09", cat("Транспорт и логистика", 240_000_00, 80_000_00), stable),
		CategoryChangeFacts{Kind: format.KindTransport, CurrentKopecks: 240_000_00, PreviousKopecks: 80_000_00, ChangeBps: bps(20000)},
		160_000_00, TierSpike)
	check("возврат к норме", expReport("2025-11", false, "2025-10", cat("Транспорт и логистика", 80_000_00, 240_000_00), stable),
		CategoryChangeFacts{Kind: format.KindTransport, CurrentKopecks: 80_000_00, PreviousKopecks: 240_000_00, ChangeBps: bps(-6667)},
		160_000_00, TierChange)
	check("новая категория", expReport("2026-08", false, "2026-07", cat("Аренда", 5_000_00, 0), stable),
		CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 5_000_00, New: true},
		5_000_00, TierSpike)
	check("исчезла", expReport("2026-08", false, "2026-07", cat("Реклама", 0, 7_000_00), stable),
		CategoryChangeFacts{Kind: format.KindMarketing, PreviousKopecks: 7_000_00, ChangeBps: bps(-10000), Gone: true},
		7_000_00, TierSpike)
}

// Неполный месяц: срез сравнивается с ПОЛНЫМ прошлым месяцем, оценивается
// только рост.
func TestCategoryChangePartialMonth(t *testing.T) {
	prevFull := expReport("2026-08", false, "2026-07",
		cat("Аренда", 180_000_00, 180_000_00), cat("Транспорт и логистика", 80_000_00, 80_000_00),
		cat("Реклама", 110_000_00, 110_000_00), cat("Материалы", 656_066_00, 646_370_00))

	// Демо 29.09: транспорт в срезе-к-срезу вырос бы на 34,65% (59 413 → 80 000),
	// но полный август тоже 80 000: флага нет. Аренда выросла против полного августа.
	cur := expReport("2026-09", true, "2026-08",
		cat("Аренда", 240_000_00, 180_000_00),
		cat("Транспорт и логистика", 80_000_00, 59_413_00),
		cat("Реклама", 110_000_00, 110_000_00),
		cat("Материалы", 665_907_00, 616_724_00))
	f := onlyFlag(t, CategoryChange(cur, &prevFull, nil))
	want := CategoryChangeFacts{Kind: format.KindRent, CurrentKopecks: 240_000_00, PreviousKopecks: 180_000_00, Partial: true}
	bps := 3333
	want.ChangeBps = &bps
	if f.Subject != "Аренда" || f.Tier != TierChange || !reflect.DeepEqual(f.Facts, want) {
		t.Errorf("демо-срез: %+v", f)
	}

	// Недобор ничего не доказывает: срез ниже полного прошлого месяца не флагуется,
	// даже если против среза прошлого он был бы «снижением на 90%».
	low := expReport("2026-09", true, "2026-08", cat("Аренда", 10_000_00, 180_000_00), cat("Реклама", 110_000_00, 110_000_00))
	if res := CategoryChange(low, &prevFull, nil); !res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("недобор в неполном месяце: ожидалось «оценено, флага нет», есть %+v", res)
	}
	// Исчезнувшей в неполном месяце категории нет: расходов в срезе просто ещё нет.
	gone := expReport("2026-09", true, "2026-08", cat("Реклама", 110_000_00, 110_000_00))
	if res := CategoryChange(gone, &prevFull, nil); len(res.Flags) != 0 {
		t.Errorf("отсутствие аренды в срезе дало флаг: %+v", res.Flags)
	}

	// Пороги те же: ровно +15% не флаг, +100% — spike, новая категория — spike.
	prevBase := expReport("2026-08", false, "2026-07", cat("Аренда", base, base), cat("Реклама", 100, 100))
	for _, c := range []struct {
		cur  int64
		tier Tier
	}{{1150_00, TierNone}, {1150_01, TierChange}, {2000_00, TierSpike}} {
		r := expReport("2026-09", true, "2026-08", cat("Аренда", c.cur, base), cat("Реклама", 100, 100))
		res := CategoryChange(r, &prevBase, nil)
		if c.tier == TierNone {
			if len(res.Flags) != 0 {
				t.Errorf("неполный, ровно +15%%: флаг не ожидался, есть %+v", res.Flags)
			}
		} else if f := onlyFlag(t, res); f.Tier != c.tier {
			t.Errorf("неполный, %d: ожидался %q, есть %q", c.cur, c.tier, f.Tier)
		}
	}
	n := expReport("2026-09", true, "2026-08", cat("Аренда", base, base), cat("Консалтинг", 3_000_00, 0), cat("Реклама", 100, 100))
	f = onlyFlag(t, CategoryChange(n, &prevBase, nil))
	if f.Subject != "Консалтинг" || f.Tier != TierSpike || !f.Facts.(CategoryChangeFacts).New || f.Facts.(CategoryChangeFacts).ChangeBps != nil {
		t.Errorf("новая категория в неполном месяце: %+v", f)
	}
}

// Неполный месяц без полного прошлого — не оценивается; неверный prevMonth — паника.
func TestCategoryChangePartialNeedsPreviousMonth(t *testing.T) {
	cur := expReport("2026-09", true, "2026-08", cat("Аренда", 240_000_00, 180_000_00))
	if res := CategoryChange(cur, nil, nil); res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("без prevMonth: ожидался пустой Result, есть %+v", res)
	}
	empty := expReport("2026-08", false, "2026-07")
	if res := CategoryChange(cur, &empty, nil); res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("в прошлом месяце нет расходов: ожидалось «не оценено», есть %+v", res)
	}

	mustPanic := func(name string, f func()) {
		t.Helper()
		defer func() {
			if recover() == nil {
				t.Errorf("%s: паники не было", name)
			}
		}()
		f()
	}
	wrongKey := expReport("2026-07", false, "2026-06", cat("Аренда", 1, 1))
	mustPanic("не тот месяц", func() { CategoryChange(cur, &wrongKey, nil) })
	partialPrev := expReport("2026-08", true, "2026-07", cat("Аренда", 1, 1))
	mustPanic("неполный prevMonth", func() { CategoryChange(cur, &partialPrev, nil) })
}

// Пока нечего сравнивать, вердикта нет: не «категории новые».
func TestCategoryChangeNotEvaluated(t *testing.T) {
	full := expReport("2026-08", false, "2026-07", cat("Аренда", 100_00, 90_00))

	noAsOf := full
	noAsOf.AsOf = nil
	noPeriod := full
	noPeriod.Period = nil
	noComparison := full
	noComparison.Comparison = nil
	noPrevious := expReport("2026-08", false, "2026-07", cat("Аренда", 100_00, 0), cat("Реклама", 50_00, 0)) // раньше первого снимка
	noExpenses := expReport("2026-08", false, "2026-07", cat("Аренда", 0, 90_00))                            // расходов за месяц нет вовсе

	cases := map[string]reports.ExpensesReport{
		"as_of неизвестен":              noAsOf,
		"нет периода":                   noPeriod,
		"нет сравнения":                 noComparison,
		"в прошлом периоде нет данных":  noPrevious,
		"в завершённом месяце ни рубля": noExpenses,
		"пустой отчёт":                  {},
	}
	for name, r := range cases {
		if res := CategoryChange(r, nil, nil); res.Evaluated || len(res.Flags) != 0 || len(res.Caveats) != 0 {
			t.Errorf("%s: ожидался пустой Result, есть %+v", name, res)
		}
	}
}

// Сезонность: то же изменение в тот же месяц годом раньше не флагуется.
func TestCategoryChangeSeasonalSuppression(t *testing.T) {
	jan26 := expReport("2026-01", false, "2025-12", cat("Материалы", 384_000_00, 624_000_00), cat("Аренда", 180_000_00, 180_000_00))
	yearAgo := func(c ...reports.ExpenseCategory) *reports.ExpensesReport {
		r := expReport("2025-01", false, "2024-12", c...)
		return &r
	}

	// Демо: −38,46% и годом раньше −39,23%: подавлено, правило при этом оценено.
	if res := CategoryChange(jan26, nil, yearAgo(cat("Материалы", 379_200_00, 624_000_00), cat("Аренда", 180_000_00, 180_000_00))); !res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("сезонный январь: ожидалось «оценено, флага нет», есть %+v", res)
	}

	// Подавления нет — флаг остаётся. Обратное направление: годом раньше рост
	// на 28,2% (проходит порог, но знак противоположен текущему снижению).
	keep := map[string]*reports.ExpensesReport{
		"отчёта за прошлый год нет":          nil,
		"в тот год изменение было обратным":  yearAgo(cat("Материалы", 800_000_00, 624_000_00), cat("Аренда", 180_000_00, 180_000_00)),
		"в тот год изменение в пределах 15%": yearAgo(cat("Материалы", 600_000_00, 624_000_00), cat("Аренда", 180_000_00, 180_000_00)),
		"в тот год категории не было":        yearAgo(cat("Аренда", 180_000_00, 180_000_00)),
	}
	for name, ya := range keep {
		f := onlyFlag(t, CategoryChange(jan26, nil, ya))
		if f.Subject != "Материалы" || f.Tier != TierChange {
			t.Errorf("%s: ожидался флаг по материалам, есть %+v", name, f)
		}
	}

	// Подавляется только совпавшая категория, соседняя остаётся.
	jan := expReport("2026-01", false, "2025-12", cat("Материалы", 384_000_00, 624_000_00), cat("Реклама", 300_00, 100_00), cat("Аренда", 180_000_00, 180_000_00))
	f := onlyFlag(t, CategoryChange(jan, nil, yearAgo(cat("Материалы", 379_200_00, 624_000_00), cat("Реклама", 100_00, 100_00), cat("Аренда", 180_000_00, 180_000_00))))
	if f.Subject != "Реклама" || f.Tier != TierSpike {
		t.Errorf("ожидался флаг только по рекламе, есть %+v", f)
	}

	// Скачок вверх тоже сезонный, если годом раньше было то же; новая категория — тоже.
	up := expReport("2026-01", false, "2025-12", cat("Реклама", 300_00, 100_00), cat("Консалтинг", 5_00, 0), cat("Аренда", 180_000_00, 180_000_00))
	if res := CategoryChange(up, nil, yearAgo(cat("Реклама", 250_00, 100_00), cat("Консалтинг", 4_00, 0), cat("Аренда", 180_000_00, 180_000_00))); len(res.Flags) != 0 {
		t.Errorf("сезонный рост: флаги не ожидались, есть %+v", res.Flags)
	}

	// Годом раньше не было базы сравнения (раньше первого снимка остатка): там все
	// категории выглядели бы «новыми» ростом, и такой «рост» нельзя принимать за
	// сезон. Текущий скачок рекламы (×3) не подавляется.
	noBase := expReport("2026-01", false, "2025-12", cat("Реклама", 300_00, 100_00), cat("Аренда", 180_000_00, 180_000_00))
	f = onlyFlag(t, CategoryChange(noBase, nil, yearAgo(cat("Реклама", 250_00, 0), cat("Аренда", 180_000_00, 0))))
	if f.Subject != "Реклама" || f.Tier != TierSpike {
		t.Errorf("прошлый год без базы сравнения: ожидался флаг по рекламе, есть %+v", f)
	}

	// Неполный месяц: рост против полного прошлого, но годом раньше было то же.
	prevFull := expReport("2026-08", false, "2026-07", cat("Аренда", 180_000_00, 180_000_00), cat("Реклама", 100_00, 100_00))
	curSep := expReport("2026-09", true, "2026-08", cat("Аренда", 240_000_00, 180_000_00), cat("Реклама", 100_00, 100_00))
	sepAgo := expReport("2025-09", false, "2025-08", cat("Аренда", 240_000_00, 180_000_00), cat("Реклама", 100_00, 100_00))
	if res := CategoryChange(curSep, &prevFull, &sepAgo); !res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("неполный месяц с сезонным ростом: ожидалось «флага нет», есть %+v", res)
	}

	// Не тот месяц годом раньше — ошибка программирования.
	wrong := expReport("2025-02", false, "2025-01", cat("Материалы", 1, 1))
	defer func() {
		if recover() == nil {
			t.Error("отчёт за чужой месяц: паники не было")
		}
	}()
	CategoryChange(jan26, nil, &wrong)
}

// Результат не зависит от порядка категорий, а входные отчёты не меняются.
func TestCategoryChangeDeterministicAndUntouched(t *testing.T) {
	cats := []reports.ExpenseCategory{
		cat("Реклама", 300_00, 100_00), cat("Аренда", 240_000_00, 180_000_00), cat("Прочее", 100, 100), cat("Налоги", 150_00, 100_00),
	}
	a := CategoryChange(expReport("2026-08", false, "2026-07", cats...), nil, nil)

	rev := make([]reports.ExpenseCategory, len(cats))
	for i := range cats {
		rev[len(cats)-1-i] = cats[i]
	}
	r := expReport("2026-08", false, "2026-07", rev...)
	snapshot := append([]reports.ExpenseCategory(nil), r.Categories...)
	b := CategoryChange(r, nil, nil)
	if !reflect.DeepEqual(a.Flags, b.Flags) {
		t.Errorf("порядок категорий повлиял на результат:\n %+v\n %+v", a.Flags, b.Flags)
	}
	if !reflect.DeepEqual(r.Categories, snapshot) {
		t.Error("правило изменило входной отчёт")
	}

	// Select сначала сравнивает ранг в таблице приоритетов, потом вес: spike
	// (Реклама ×3, вес 200 ₽·100) выше обычного change независимо от веса,
	// а среди change вес решает (Аренда 60 000 ₽ выше Налогов 50 ₽).
	chosen, others := Select(a.Flags)
	if chosen == nil || chosen.Subject != "Реклама" || chosen.Tier != TierSpike {
		t.Fatalf("Select выбрал %+v, ожидалась Реклама (spike)", chosen)
	}
	if len(others) != 2 || others[0].Subject != "Аренда" || others[1].Subject != "Налоги" {
		t.Errorf("остальные флаги: %+v, ожидался порядок Аренда, Налоги", others)
	}
}

// Сквозной сценарий на настоящем демо-датасете (as_of 29.09.2026).
func TestCategoryChangeOnDemoDataset(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatalf("запись демо-датасета: %v", err)
	}
	var client models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&client).Error; err != nil {
		t.Fatalf("демо-клиент не найден: %v", err)
	}
	svc := &reports.Service{DB: db}
	expenses := func(period string) *reports.ExpensesReport {
		t.Helper()
		r, err := svc.Expenses(context.Background(), client.ID, period)
		if err != nil {
			t.Fatalf("отчёт %q: %v", period, err)
		}
		return &r
	}

	// 29.09 (неполный сентябрь): аренда +33,33% к полному августу; транспорт,
	// выросший против среза августа на 34,65%, — нет.
	res := CategoryChange(*expenses(""), expenses("2026-08"), expenses("2025-09"))
	f := onlyFlag(t, res)
	facts := f.Facts.(CategoryChangeFacts)
	if !res.Evaluated || f.Subject != "Аренда" || f.Tier != TierChange || f.Weight != 60_000_00 ||
		facts.Kind != format.KindRent || facts.CurrentKopecks != 240_000_00 || facts.PreviousKopecks != 180_000_00 ||
		facts.ChangeBps == nil || *facts.ChangeBps != 3333 || !facts.Partial {
		t.Errorf("демо 29.09: %+v", f)
	}
	if chosen, _ := Select(res.Flags); chosen.Subject != "Аренда" {
		t.Errorf("Select выбрал %+v", chosen)
	}

	// Октябрь 2025: разовый скачок транспорта в 3 раза. Годом раньше данных нет.
	f = onlyFlag(t, CategoryChange(*expenses("2025-10"), nil, expenses("2024-10")))
	facts = f.Facts.(CategoryChangeFacts)
	if f.Subject != "Транспорт и логистика" || f.Tier != TierSpike || f.Weight != 160_000_00 ||
		facts.Kind != format.KindTransport || facts.ChangeBps == nil || *facts.ChangeBps != 20000 || facts.Partial {
		t.Errorf("демо 2025-10: %+v", f)
	}

	// Ноябрь 2025: возврат к норме — обычный change, не spike.
	f = onlyFlag(t, CategoryChange(*expenses("2025-11"), nil, expenses("2024-11")))
	if f.Subject != "Транспорт и логистика" || f.Tier != TierChange || *f.Facts.(CategoryChangeFacts).ChangeBps != -6667 {
		t.Errorf("демо 2025-11: %+v", f)
	}

	// Август 2026: изменений выше порога нет, правило оценено.
	if res := CategoryChange(*expenses("2026-08"), nil, expenses("2025-08")); !res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("демо 2026-08: ожидалось «оценено, флага нет», есть %+v", res)
	}

	// Январь 2026: материалы −38,46%. Без прошлого года флаг есть, с ним — подавлен
	// (годом раньше −39,23%).
	f = onlyFlag(t, CategoryChange(*expenses("2026-01"), nil, nil))
	if f.Subject != "Материалы" || f.Tier != TierChange || *f.Facts.(CategoryChangeFacts).ChangeBps != -3846 {
		t.Errorf("демо 2026-01 без прошлого года: %+v", f)
	}
	if res := CategoryChange(*expenses("2026-01"), nil, expenses("2025-01")); !res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("демо 2026-01 с прошлым годом: ожидалось «оценено, флага нет», есть %+v", res)
	}

	// Самое начало данных: расходов в предыдущем периоде нет, вердикта нет.
	if res := CategoryChange(*expenses("2024-12"), nil, nil); res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("демо 2024-12: ожидалось «не оценено», есть %+v", res)
	}
}

// Тот же месяц годом раньше: ключ сдвигается на год, нечитаемый ключ не угадывается.
func TestSameMonthLastYear(t *testing.T) {
	cases := []struct {
		key  string
		want string
		ok   bool
	}{
		{"2026-09", "2025-09", true},
		{"2026-01", "2025-01", true},
		{"2028-02", "2027-02", true}, // високосный февраль
		{"2026-12", "2025-12", true},
		{"мусор", "", false},
		{"", "", false},
		{"2026-13", "", false},
	}
	for _, c := range cases {
		if got, ok := sameMonthLastYear(c.key); got != c.want || ok != c.ok {
			t.Errorf("sameMonthLastYear(%q) = %q, %v; ожидалось %q, %v", c.key, got, ok, c.want, c.ok)
		}
	}
}

// Сезонное подавление сравнивает направление изменения, а не уровень: рост на 20% (изменение)
// и годом раньше ×3 (скачок) оба растут. То же вниз: изменение вниз и исчезновение.
func TestCategoryChangeSeasonalMixedTiers(t *testing.T) {
	yearAgo := func(c ...reports.ExpenseCategory) *reports.ExpensesReport {
		r := expReport("2025-01", false, "2024-12", c...)
		return &r
	}
	rent := cat("Аренда", 180_000_00, 180_000_00)
	cases := []struct {
		name     string
		cur      reports.ExpenseCategory
		ago      reports.ExpenseCategory
		wantFlag bool
	}{
		{"сейчас рост на 20%, годом раньше скачок вверх", cat("Реклама", 120_00, 100_00), cat("Реклама", 300_00, 100_00), false},
		{"сейчас скачок вверх, годом раньше рост на 20%", cat("Реклама", 300_00, 100_00), cat("Реклама", 120_00, 100_00), false},
		{"сейчас снижение на 20%, годом раньше исчезновение", cat("Реклама", 80_00, 100_00), cat("Реклама", 0, 100_00), false},
		{"сейчас исчезновение, годом раньше снижение на 20%", cat("Реклама", 0, 100_00), cat("Реклама", 80_00, 100_00), false},
		{"сейчас рост на 20%, годом раньше исчезновение", cat("Реклама", 120_00, 100_00), cat("Реклама", 0, 100_00), true},
		{"сейчас снижение на 20%, годом раньше скачок вверх", cat("Реклама", 80_00, 100_00), cat("Реклама", 300_00, 100_00), true},
		{"сейчас рост на 20%, годом раньше новая категория", cat("Реклама", 120_00, 100_00), cat("Реклама", 5_00, 0), false},
		{"сейчас снижение на 20%, годом раньше новая категория", cat("Реклама", 80_00, 100_00), cat("Реклама", 5_00, 0), true},
	}
	for _, c := range cases {
		cur := expReport("2026-01", false, "2025-12", c.cur, rent)
		res := CategoryChange(cur, nil, yearAgo(c.ago, rent))
		if !res.Evaluated || (len(res.Flags) == 1) != c.wantFlag || len(res.Flags) > 1 {
			t.Errorf("%s: флаги %+v, ожидался флаг=%v", c.name, res.Flags, c.wantFlag)
		}
	}
}
