package control

import (
	"context"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
)

// Сверка «касса ОФД против продаж» (шаг S6 плана shift-revenue.md) на выдуманных данных: «Магазин А», «Магазин Б», суммы круглые.

func regKey(c string) string { return strings.Repeat(c, 64) }

// register пишет выручку кассы по дням from..to по perDay копеек (кроме дней skip) и, если bind, связку кассы с магазином.
func (e env) register(t *testing.T, st models.Store, key string, from, to time.Time, perDay int64, bind bool, skip ...time.Time) {
	t.Helper()
	skipped := map[time.Time]bool{}
	for _, s := range skip {
		skipped[s] = true
	}
	src := models.ShiftSource{ClientID: e.id, StoreID: st.ID, KeyHash: key, FirstDay: from, LastDay: to, SHA256: key,
		Shifts: 1, Days: 1, Status: "loaded"}
	if err := e.db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}
	for x := from; !x.After(to); x = x.AddDate(0, 0, 1) {
		if skipped[x] {
			continue
		}
		row := models.ShiftDaily{ClientID: e.id, StoreID: st.ID, KeyHash: key, Day: x, SourceID: src.ID, CashKopecks: perDay, TotalKopecks: perDay, Receipts: 1, Shifts: 1}
		if err := e.db.Create(&row).Error; err != nil {
			t.Fatal(err)
		}
	}
	if bind {
		if err := e.db.Create(&models.RegisterBinding{ClientID: e.id, StoreID: st.ID, KeyHash: key}).Error; err != nil {
			t.Fatal(err)
		}
	}
}

func (e env) checkRow(t *testing.T, id string) (Check, bool) {
	t.Helper()
	q, err := e.s.Quality(context.Background(), e.id)
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range q.Checks {
		if c.ID == id {
			return c, true
		}
	}
	return Check{}, false
}

func TestRegisterVsSalesFindsMismatchedDaysOfAMonthWithBothSidesOfTheDifference(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 3, 10), 5_000_000)
	// касса: 10 дней по 50 000 ₽, в три дня продажи на 2 000 ₽ меньше (расхождение) и в один на 500 ₽ (ниже порога)
	e.register(t, st, regKey("1"), d(2026, 3, 1), d(2026, 3, 10), 5_000_000, true)
	for _, day := range []time.Time{d(2026, 3, 2), d(2026, 3, 3), d(2026, 3, 4)} {
		e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", st.ID, day).Update("revenue_kopecks", 4_800_000)
	}
	e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", st.ID, d(2026, 3, 5)).Update("revenue_kopecks", 4_950_000)
	f := e.one(t, RuleRegisterVsSales)
	if f.Importance != Important || f.Key != "register_vs_sales|A|2026-03" || f.Question != Question(RuleRegisterVsSales) {
		t.Errorf("находка: %+v", f)
	}
	if want := "«Магазин А», март 2026: касса и продажи по базе разошлись в " + format.Days(3) + " из " + format.Days(10); f.Headline != want {
		t.Errorf("заголовок: %q, нужен %q", f.Headline, want)
	}
	have := map[string]string{}
	for _, x := range f.Facts {
		have[x.Label] = x.Value
	}
	for label, want := range map[string]string{
		"Магазин":             "Магазин А",
		"Месяц":               "март 2026",
		"Дней сверено":        format.Days(10),
		"Дней с расхождением": format.Days(3),
		"Выручка по кассе ОФД за эти дни": format.Rubles(15_000_000),
		"Продажи по базе за эти дни":      format.Rubles(14_400_000),
		"Итоговая разница":                "касса больше продаж на " + format.Rubles(600_000),
		"Сумма расхождений по дням":       format.Rubles(600_000),
		"Что считается главным":           "выручка по кассе ОФД, расхождение не скрывается",
		"Порог расхождения дня":           "от 1% выручки кассы за день и не меньше " + format.Rubles(100_000),
	} {
		if have[label] != want {
			t.Errorf("факт «%s»: %q, нужно %q", label, have[label], want)
		}
	}
}

func TestRegisterVsSalesNamesTheSideWhenSalesAreLargerAndWhenTheSumIsZero(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	a, srcA := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	b, srcB := e.salesStore(t, "B", "Магазин Б", d(2026, 1, 1), nil)
	e.salesDays(t, a, srcA, d(2026, 3, 1), d(2026, 3, 2), 6_000_000)
	e.register(t, a, regKey("1"), d(2026, 3, 1), d(2026, 3, 2), 5_000_000, true)
	e.salesDays(t, b, srcB, d(2026, 3, 1), d(2026, 3, 2), 5_000_000)
	e.register(t, b, regKey("2"), d(2026, 3, 1), d(2026, 3, 2), 5_000_000, true)
	e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", b.ID, d(2026, 3, 1)).Update("revenue_kopecks", 4_800_000)
	e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", b.ID, d(2026, 3, 2)).Update("revenue_kopecks", 5_200_000)
	got := map[string]string{}
	for _, f := range e.find(t, RuleRegisterVsSales) {
		full, _ := e.s.Finding(context.Background(), e.id, f.Key)
		for _, x := range full.Facts {
			if x.Label == "Итоговая разница" {
				got[full.Key] = x.Value
			}
		}
	}
	if got["register_vs_sales|A|2026-03"] != "касса меньше продаж на "+format.Rubles(2_000_000) {
		t.Errorf("продажи больше: %q", got["register_vs_sales|A|2026-03"])
	}
	if got["register_vs_sales|B|2026-03"] != "в сумме по этим дням равна нулю" {
		t.Errorf("разницы гасятся: %q", got["register_vs_sales|B|2026-03"])
	}
}

func TestRegisterVsSalesIsImportantFromThirtyPercentOfComparedDays(t *testing.T) {
	for name, c := range map[string]struct {
		bad  int
		want string
	}{"3 из 10": {3, Important}, "2 из 10": {2, Attention}} {
		t.Run(name, func(t *testing.T) {
			e := newEnv(t, d(2026, 4, 30))
			st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
			e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 3, 10), 5_000_000)
			e.register(t, st, regKey("1"), d(2026, 3, 1), d(2026, 3, 10), 5_000_000, true)
			for i := 1; i <= c.bad; i++ {
				e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", st.ID, d(2026, 3, i)).Update("revenue_kopecks", 4_000_000)
			}
			if f := e.one(t, RuleRegisterVsSales); f.Importance != c.want {
				t.Errorf("важность %s, нужна %s", f.Importance, c.want)
			}
		})
	}
}

// Дни, у которых есть только одна из двух выручек, это покрытие данных, а не расхождение.
func TestRegisterVsSalesIgnoresDaysWithOnlyOneSide(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 3, 10), 5_000_000, d(2026, 3, 8), d(2026, 3, 9), d(2026, 3, 10)) // продаж с 8 по 10 нет
	e.register(t, st, regKey("1"), d(2026, 3, 1), d(2026, 3, 10), 5_000_000, true, d(2026, 3, 1))                   // смены за 1 марта нет
	if fs := e.find(t, RuleRegisterVsSales); len(fs) != 0 {
		t.Errorf("общие дни совпадают: %+v", fs)
	}
	c, ok := e.checkRow(t, "register_recon")
	if !ok || c.Result != "ok" || c.Detail != "Сверено дней: 6, расхождений: 0" {
		t.Errorf("строка проверки: %+v %v", c, ok)
	}
}

func TestRegisterVsSalesNeedsABoundRegister(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 3, 10), 5_000_000)
	e.register(t, st, regKey("1"), d(2026, 3, 1), d(2026, 3, 10), 1_000_000, false) // касса без связки
	if fs := e.find(t, RuleRegisterVsSales); len(fs) != 0 {
		t.Errorf("без связки сверки нет: %+v", fs)
	}
	if c, ok := e.checkRow(t, "register_recon"); ok {
		t.Errorf("без связки строки проверки нет: %+v", c)
	}
}

func TestRegisterVsSalesWithBoundRegisterButNoCommonDaysIsNotRun(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 2, 1), d(2026, 2, 10), 5_000_000)
	e.register(t, st, regKey("1"), d(2026, 3, 1), d(2026, 3, 10), 5_000_000, true)
	c, ok := e.checkRow(t, "register_recon")
	if !ok || c.Result != "not_run" || !strings.HasPrefix(c.Detail, "Сверка не проводилась") {
		t.Errorf("строка проверки: %+v %v", c, ok)
	}
}

func TestRegisterVsSalesCheckCountsDaysAndMarksIssues(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 3, 10), 5_000_000)
	e.register(t, st, regKey("1"), d(2026, 3, 1), d(2026, 3, 10), 5_000_000, true)
	e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", st.ID, d(2026, 3, 1)).Update("revenue_kopecks", 4_000_000)
	c, ok := e.checkRow(t, "register_recon")
	if !ok || c.Result != "issues" || c.Detail != "Сверено дней: 10, расхождений: 1" || c.Label != "Касса ОФД и продажи магазинов" {
		t.Errorf("строка проверки: %+v %v", c, ok)
	}
}

// Подтверждённые отгрузки юрлицам вычитаются из продаж дня, как у остальных сверок.
func TestRegisterVsSalesSubtractsConfirmedExclusionsFromSales(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 3, 1), 7_000_000) // продажи 70 000 ₽, из них 20 000 ₽ отгрузка юрлицу
	e.register(t, st, regKey("1"), d(2026, 3, 1), d(2026, 3, 1), 5_000_000, true)
	if fs := e.find(t, RuleRegisterVsSales); len(fs) != 1 {
		t.Fatalf("без исключения расхождение есть: %+v", fs)
	}
	ex := models.SalesExclusion{ClientID: e.id, StoreID: st.ID, Day: d(2026, 3, 1), AmountKopecks: 2_000_000, State: models.ExclusionMatched}
	if err := e.db.Create(&ex).Error; err != nil {
		t.Fatal(err)
	}
	if fs := e.find(t, RuleRegisterVsSales); len(fs) != 0 {
		t.Errorf("с исключением продажи равны кассе: %+v", fs)
	}
}

func TestRegisterVsSalesShowsOnlyTheLastSixMonthsWithMismatch(t *testing.T) {
	e := newEnv(t, d(2026, 12, 31))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 1, 1), d(2026, 8, 1), 5_000_000)
	e.register(t, st, regKey("1"), d(2026, 1, 1), d(2026, 8, 1), 5_000_000, true)
	for m := time.January; m <= time.August; m++ {
		e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", st.ID, d(2026, m, 1)).Update("revenue_kopecks", 3_000_000)
	}
	fs := e.find(t, RuleRegisterVsSales)
	if len(fs) != 6 {
		t.Fatalf("находок %d, нужно шесть последних месяцев из восьми", len(fs))
	}
	for _, f := range fs {
		if f.Key == "register_vs_sales|A|2026-01" || f.Key == "register_vs_sales|A|2026-02" {
			t.Errorf("старый месяц в находках: %s", f.Key)
		}
	}
}

func TestRegisterVsSalesIsInTheListOfRulesWithAPlainQuestion(t *testing.T) {
	have := false
	for _, r := range Rules {
		have = have || r == "register_vs_sales"
	}
	if !have {
		t.Errorf("правило не в списке: %v", Rules)
	}
	q := Question(RuleRegisterVsSales)
	if !strings.HasPrefix(q, "Чем объясняется разница между выручкой по кассе ОФД и продажами по базе этого магазина") ||
		!strings.Contains(q, "возвратами, отгрузками юрлицам, сроками проведения документов или неполной выгрузкой") {
		t.Errorf("вопрос: %q", q)
	}
}

func TestRegisterVsSalesDoesNotTouchAnotherClient(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	other := envOn(t, e.db, "Другой клиент", d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 3, 10), 5_000_000)
	e.register(t, st, regKey("1"), d(2026, 3, 1), d(2026, 3, 10), 1_000_000, true)
	if fs := other.find(t, RuleRegisterVsSales); len(fs) != 0 {
		t.Errorf("чужой клиент видит находки: %+v", fs)
	}
	if _, ok := other.checkRow(t, "register_recon"); ok {
		t.Error("у чужого клиента строка проверки появилась")
	}
}

// Несвязанная касса того же магазина в сверку не входит: связка проверяется по ключу кассы.
func TestRegisterVsSalesCountsOnlyTheBoundRegisterOfAStore(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 3, 5), 5_000_000)
	e.register(t, st, regKey("1"), d(2026, 3, 1), d(2026, 3, 5), 5_000_000, true)
	e.register(t, st, regKey("2"), d(2026, 3, 1), d(2026, 3, 5), 7_000_000, false) // вторая касса без связки
	if fs := e.find(t, RuleRegisterVsSales); len(fs) != 0 {
		t.Errorf("несвязанная касса попала в сверку: %+v", fs)
	}
}

// Две связанные кассы магазина за один день складываются: выручка магазина это сумма касс.
func TestRegisterVsSalesAddsUpTwoBoundRegistersOfOneDay(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 3, 5), 8_000_000)
	e.register(t, st, regKey("1"), d(2026, 3, 1), d(2026, 3, 5), 5_000_000, true)
	e.register(t, st, regKey("2"), d(2026, 3, 1), d(2026, 3, 5), 3_000_000, true)
	if fs := e.find(t, RuleRegisterVsSales); len(fs) != 0 {
		t.Errorf("сумма двух касс равна продажам: %+v", fs)
	}
	c, ok := e.checkRow(t, "register_recon")
	if !ok || c.Detail != "Сверено дней: 5, расхождений: 0" {
		t.Errorf("строка проверки: %+v %v", c, ok)
	}
}

// Сверяется итог дня, а не одни наличные: день с безналичной частью, равный продажам, не расхождение.
func TestRegisterVsSalesComparesTheDayTotalNotOnlyCash(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 3, 1), 5_000_000)
	if err := e.db.Create(&models.ShiftSource{ClientID: e.id, StoreID: st.ID, KeyHash: regKey("1"), FirstDay: d(2026, 3, 1), LastDay: d(2026, 3, 1), SHA256: strings.Repeat("c", 64), Shifts: 1, Days: 1, Status: "loaded"}).Error; err != nil {
		t.Fatal(err)
	}
	var s models.ShiftSource
	e.db.Where("store_id = ?", st.ID).First(&s)
	if err := e.db.Create(&models.ShiftDaily{ClientID: e.id, StoreID: st.ID, KeyHash: regKey("1"), Day: d(2026, 3, 1), SourceID: s.ID, CashKopecks: 3_000_000, CardKopecks: 2_000_000, TotalKopecks: 5_000_000, Receipts: 1, Shifts: 1}).Error; err != nil {
		t.Fatal(err)
	}
	if err := e.db.Create(&models.RegisterBinding{ClientID: e.id, StoreID: st.ID, KeyHash: regKey("1")}).Error; err != nil {
		t.Fatal(err)
	}
	if fs := e.find(t, RuleRegisterVsSales); len(fs) != 0 {
		t.Errorf("итог дня равен продажам: %+v", fs)
	}
}

// Рассогласованные строки (связка или день другого клиента на магазине этого, день этого клиента на магазине другого) в сверку не попадают.
func TestRegisterVsSalesIgnoresRowsOfAnotherClientAndBindingsOfAnotherStore(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	other := envOn(t, e.db, "Другой клиент", d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 3, 5), 5_000_000)
	ost, _ := other.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil) // тот же код «A» у другого клиента

	// 1. связка другого клиента на магазине этого и тех же ключе: связки этого клиента нет
	e.register(t, st, regKey("1"), d(2026, 3, 1), d(2026, 3, 5), 1_000_000, false)
	if err := e.db.Create(&models.RegisterBinding{ClientID: other.id, StoreID: st.ID, KeyHash: regKey("1")}).Error; err != nil {
		t.Fatal(err)
	}
	// 2. связка этого клиента с тем же ключом, но на другом магазине (у другого клиента): к магазину A дни кассы 2 не относятся
	other.register(t, ost, regKey("2"), d(2026, 3, 1), d(2026, 3, 5), 1_000_000, true)
	// 3. связка кассы 3 у этого клиента на магазине другого клиента, а её дни лежат у магазина A этого клиента
	e.register(t, st, regKey("3"), d(2026, 3, 1), d(2026, 3, 5), 1_000_000, false)
	if err := e.db.Create(&models.RegisterBinding{ClientID: e.id, StoreID: ost.ID, KeyHash: regKey("3")}).Error; err != nil {
		t.Fatal(err)
	}
	// 4. день этого клиента на магазине другого клиента с его связкой: к коду «A» этого клиента не относится
	osrc := models.ShiftSource{ClientID: e.id, StoreID: ost.ID, KeyHash: regKey("4"), FirstDay: d(2026, 3, 1), LastDay: d(2026, 3, 1), SHA256: strings.Repeat("d", 64), Shifts: 1, Days: 1, Status: "loaded"}
	if err := e.db.Create(&osrc).Error; err != nil {
		t.Fatal(err)
	}
	if err := e.db.Create(&models.ShiftDaily{ClientID: e.id, StoreID: ost.ID, KeyHash: regKey("4"), Day: d(2026, 3, 1), SourceID: osrc.ID, CashKopecks: 1, TotalKopecks: 1, Receipts: 1, Shifts: 1}).Error; err != nil {
		t.Fatal(err)
	}
	if err := e.db.Create(&models.RegisterBinding{ClientID: e.id, StoreID: ost.ID, KeyHash: regKey("4")}).Error; err != nil {
		t.Fatal(err)
	}
	if fs := e.find(t, RuleRegisterVsSales); len(fs) != 0 {
		t.Errorf("чужие строки попали в сверку: %+v", fs)
	}
	if c, ok := e.checkRow(t, "register_recon"); ok {
		t.Errorf("у клиента нет своей связанной кассы, строки проверки быть не должно: %+v", c)
	}
	if fs := other.find(t, RuleRegisterVsSales); len(fs) != 0 {
		t.Errorf("у другого клиента кассы и продаж не расходятся: %+v", fs)
	}
}

// Находки одной важности идут по сумме расхождений по дням (по модулям), а не по итоговой разнице со знаком: у магазина А итог равен нулю, но расхождений больше.
func TestRegisterVsSalesAreOrderedByTheSumOfDayDifferencesNotTheSignedTotal(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	a, srcA := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	b, srcB := e.salesStore(t, "B", "Магазин Б", d(2026, 1, 1), nil)
	for _, x := range []struct {
		st  models.Store
		src models.DataSource
		key string
	}{{a, srcA, "1"}, {b, srcB, "2"}} {
		e.salesDays(t, x.st, x.src, d(2026, 3, 1), d(2026, 3, 10), 5_000_000)
		e.register(t, x.st, regKey(x.key), d(2026, 3, 1), d(2026, 3, 10), 5_000_000, true)
	}
	set := func(st models.Store, day time.Time, kop int64) {
		e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", st.ID, day).Update("revenue_kopecks", kop)
	}
	set(a, d(2026, 3, 1), 4_800_000) // касса больше на 2 000 ₽
	set(a, d(2026, 3, 2), 5_200_000) // касса меньше на 2 000 ₽: итог 0, расхождений на 4 000 ₽
	set(b, d(2026, 3, 1), 4_850_000) // касса больше на 1 500 ₽: итог и расхождения по 1 500 ₽
	l, err := e.s.Findings(context.Background(), e.id, true)
	if err != nil {
		t.Fatal(err)
	}
	var keys []string
	for _, f := range l.Findings {
		if f.ID == RuleRegisterVsSales {
			keys = append(keys, f.Key)
		}
	}
	if len(keys) != 2 || keys[0] != "register_vs_sales|A|2026-03" || keys[1] != "register_vs_sales|B|2026-03" {
		t.Errorf("порядок находок: %v", keys)
	}
}
