package control

import (
	"context"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Сверки С3 и С4 (docs/design/store-sales-loader.md, раздел 8) на выдуманных данных: «Магазин А», «Магазин Б», суммы круглые.

func (e env) salesStore(t *testing.T, code, name string, opened time.Time, closed *time.Time) (models.Store, models.DataSource) {
	t.Helper()
	st := models.Store{ClientID: e.id, Code: code, Name: name, OpenedOn: opened, ClosedOn: closed, Origin: models.OriginSource}
	if err := e.db.Create(&st).Error; err != nil {
		t.Fatal(err)
	}
	src := models.DataSource{ClientID: e.id, StoreID: st.ID, Role: "sales", Kind: "item", Layout: "A", FirstDay: opened, LastDay: opened,
		SHA256: strings.Repeat("a", 63) + code[:1], Lines: 1, Days: 1, Status: "loaded"}
	if err := e.db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}
	return st, src
}

// salesDays пишет продажи магазина за каждый день from..to по perDay копеек, кроме дней skip.
func (e env) salesDays(t *testing.T, st models.Store, src models.DataSource, from, to time.Time, perDay int64, skip ...time.Time) {
	t.Helper()
	skipped := map[time.Time]bool{}
	for _, s := range skip {
		skipped[s] = true
	}
	for x := from; !x.After(to); x = x.AddDate(0, 0, 1) {
		if skipped[x] {
			continue
		}
		row := models.SalesDaily{ClientID: e.id, StoreID: st.ID, Day: x, SourceID: src.ID, RevenueKopecks: perDay, Lines: 1}
		if err := e.db.Create(&row).Error; err != nil {
			t.Fatal(err)
		}
	}
}

func (e env) closedThrough(t *testing.T, ym string) {
	t.Helper()
	run := models.LoadRun{ClientID: e.id, LedgerSHA: strings.Repeat("b", 64), Cutoff: d(2026, 4, 30), Summary: "тест", ClosedThrough: ym}
	if err := e.db.Create(&run).Error; err != nil {
		t.Fatal(err)
	}
}

// marchBooks: доходы учёта за март одной суммой в последний день месяца плюс доход в конце апреля, чтобы последний день учёта был 30 апреля.
func (e env) books(t *testing.T, march int64) {
	t.Helper()
	e.income(t, d(2026, 3, 31), march)
	e.income(t, d(2026, 4, 30), 1_000)
}

func TestSalesReconFindsAMarchDifferenceAndNamesTheDirectionAndShare(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 4, 30), 10_000)
	e.closedThrough(t, "2026-03")
	e.books(t, 300_500) // продажи марта 310 000 коп., учёт 300 500: больше на 9 500 коп. (95 ₽), 3,2%; на день продаж разница не похожа
	f := e.one(t, RuleSalesRecon)
	if f.Importance != Attention || f.Question != Question(RuleSalesRecon) || f.Key != "sales_recon|network|2026-03" {
		t.Errorf("находка: %+v", f)
	}
	if want := "Март 2026: продажи по базам больше выручки в учёте на " + format.Rubles(9_500) + " (3%)"; f.Headline != want {
		t.Errorf("заголовок: %q", f.Headline)
	}
	have := map[string]string{}
	for _, x := range f.Facts {
		have[x.Label] = x.Value
	}
	if have["Продажи по базам магазинов"] != format.Rubles(310_000) || have["Выручка в учёте"] != format.Rubles(300_500) || have["Разница"] != "больше на "+format.Rubles(9_500) || have["Доля разницы"] != "3%" || have["Возможная причина"] != "по данным причину определить нельзя" ||
		!strings.Contains(have["Состав выручки в учёте"], "розница отдельно не выделена") {
		t.Errorf("факты: %+v", f.Facts)
	}
	if strings.Contains(strings.ToLower(f.Headline+f.Title), "ошибк") {
		t.Errorf("слово «ошибка» в адрес человека: %q", f.Headline)
	}
}

func TestSalesReconSeverityAndDirection(t *testing.T) {
	db := testutil.NewDB(t)
	cases := []struct {
		name  string
		books int64
		want  string
		word  string
	}{
		{"учёт больше на 6%: важно", 330_000, Important, "меньше"},
		{"продажи больше на 5%: важно", 295_238, Important, "больше"},
		{"расхождение в пределах допуска", 309_950, "", ""},
		{"два процента: внимание", 316_000, Attention, "меньше"},
	}
	for _, c := range cases {
		e := envOn(t, db, "Контроль "+c.name, d(2026, 4, 30))
		st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
		e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 4, 30), 10_000)
		e.closedThrough(t, "2026-03")
		e.books(t, c.books)
		fs := e.find(t, RuleSalesRecon)
		if c.want == "" {
			if len(fs) != 0 {
				t.Errorf("%s: находки быть не должно: %+v", c.name, fs)
			}
			continue
		}
		if len(fs) != 1 || fs[0].Importance != c.want || !strings.Contains(fs[0].Headline, "продажи по базам "+c.word+" выручки") {
			t.Errorf("%s: %+v", c.name, fs)
		}
	}
}

func TestSalesReconIgnoresMonthsThatAreNotClosedOrNotCovered(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	// в марте три дня без продаж подряд: месяц не покрыт и не сравнивается
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 4, 30), 10_000, d(2026, 3, 10), d(2026, 3, 11), d(2026, 3, 12))
	e.books(t, 100_000)
	if fs := e.find(t, RuleSalesRecon); len(fs) != 0 {
		t.Errorf("месяц не закрыт: %+v", fs)
	}
	e.closedThrough(t, "2026-03")
	if fs := e.find(t, RuleSalesRecon); len(fs) != 0 {
		t.Errorf("в месяце серия пустых дней: %+v", fs)
	}
	// подтверждённое исключение на день без продаж серию не закрывает: дня с отрицательной выручкой не появляется
	x := models.SalesExclusion{ClientID: e.id, StoreID: st.ID, Day: d(2026, 3, 11), AmountKopecks: 5_000, State: models.ExclusionMatched}
	if err := e.db.Create(&x).Error; err != nil {
		t.Fatal(err)
	}
	if fs := e.find(t, RuleSalesRecon); len(fs) != 0 {
		t.Errorf("исключение на день без продаж создало день: %+v", fs)
	}
}

func TestSalesReconTakesTheLatestClosedMonthAndIgnoresLaterRunsWithoutOne(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 4, 30), 10_000)
	e.books(t, 300_500)
	e.closedThrough(t, "2026-01") // ранняя загрузка: март ещё не закрыт
	if fs := e.find(t, RuleSalesRecon); len(fs) != 0 {
		t.Fatalf("март не закрыт: %+v", fs)
	}
	e.closedThrough(t, "2026-03") // позднее закрытие
	if len(e.find(t, RuleSalesRecon)) != 1 {
		t.Fatal("последняя запись закрывает март")
	}
	e.closedThrough(t, "") // ещё более поздняя загрузка без флага закрытого месяца прежнее закрытие не стирает
	if len(e.find(t, RuleSalesRecon)) != 1 {
		t.Error("загрузка без закрытого месяца скрыла находку")
	}
}

func TestSalesReconSubtractsOnlyMatchedExclusionsAndSaysSo(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 4, 30), 10_000)
	e.closedThrough(t, "2026-03")
	e.books(t, 300_000)
	// подтверждённая отгрузка на 100 ₽ закрывает разницу, неподтверждённые (неоднозначная, нет строки, ждёт) её не меняют
	mk := func(day int, amount int64, state string) {
		x := models.SalesExclusion{ClientID: e.id, StoreID: st.ID, Day: d(2026, 3, day), AmountKopecks: amount, State: state}
		if err := e.db.Create(&x).Error; err != nil {
			t.Fatal(err)
		}
	}
	mk(5, 5_000, models.ExclusionAmbiguous)
	mk(6, 5_000, models.ExclusionMissing)
	mk(7, 5_000, models.ExclusionPending)
	if fs := e.find(t, RuleSalesRecon); len(fs) != 1 || !strings.Contains(fs[0].Headline, "на "+format.Rubles(10_000)) {
		t.Fatalf("неподтверждённые записи сверку не меняют: %+v", fs)
	}
	mk(8, 10_000, models.ExclusionMatched)
	if fs := e.find(t, RuleSalesRecon); len(fs) != 0 {
		t.Fatalf("подтверждённая отгрузка вычтена из продаж: %+v", fs)
	}
	// у настоящей разницы факт «Исключено отгрузок юрлицам» назван
	e.income(t, d(2026, 3, 15), 20_000)
	f := e.one(t, RuleSalesRecon)
	var got string
	for _, x := range f.Facts {
		if x.Label == "Исключено отгрузок юрлицам" {
			got = x.Value
		}
	}
	if got != "1 на "+format.Rubles(10_000) {
		t.Errorf("исключено: %q (%+v)", got, f.Facts)
	}
}

func TestSalesReconKeepsTheLatestSixMonthsOnly(t *testing.T) {
	e := newEnv(t, d(2026, 12, 31))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 1, 1), d(2026, 12, 31), 10_000)
	e.closedThrough(t, "2026-12")
	for m := time.January; m <= time.December; m++ {
		e.income(t, d(2026, m, 28), 1_000) // учёт много меньше продаж: расхождение в каждом месяце
	}
	fs := e.find(t, RuleSalesRecon)
	if len(fs) != SalesReconMonths || SalesReconMonths != 6 {
		t.Fatalf("находок %d", len(fs))
	}
	for _, f := range fs {
		if f.Key < "sales_recon|network|2026-07" {
			t.Errorf("старый месяц не должен попасть в находки: %s", f.Key)
		}
	}
}

func TestSalesSourceGapNamesTheStoreAndOnlyWhenTheLagIsLongEnough(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	a, srcA := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	b, srcB := e.salesStore(t, "B", "Магазин Б", d(2026, 1, 1), nil)
	e.salesDays(t, a, srcA, d(2026, 3, 1), d(2026, 4, 16), 10_000) // последний день 16 апреля, учёт по 30: отставание 14 дней
	e.salesDays(t, b, srcB, d(2026, 3, 1), d(2026, 4, 17), 10_000) // отставание 13 дней: находки нет
	e.income(t, d(2026, 4, 30), 1_000)
	fs := e.find(t, RuleSalesSourceGap)
	if len(fs) != 1 || fs[0].Importance != Attention || fs[0].Key != "sales_source_gap|A|2026-04-16" || fs[0].Question != Question(RuleSalesSourceGap) {
		t.Fatalf("%+v", fs)
	}
	f := e.one(t, RuleSalesSourceGap)
	if want := "«Магазин А»: продажи по " + format.LongDate(d(2026, 4, 16)) + ", выручка в учёте по " + format.LongDate(d(2026, 4, 30)); f.Headline != want {
		t.Errorf("заголовок: %q", f.Headline)
	}
	have := map[string]string{}
	for _, x := range f.Facts {
		have[x.Label] = x.Value
	}
	if have["Отставание"] != format.Days(14) || have["Магазин"] != "Магазин А" {
		t.Errorf("факты: %+v", f.Facts)
	}
}

func TestSalesSourceGapSkipsClosedStoresAndClientsWithoutSourceStores(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	closed := d(2026, 3, 15)
	a, srcA := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), &closed)
	e.salesDays(t, a, srcA, d(2026, 3, 1), d(2026, 3, 15), 10_000)
	e.income(t, d(2026, 4, 30), 1_000)
	if fs := e.find(t, RuleSalesSourceGap); len(fs) != 0 {
		t.Errorf("закрытый магазин не отстаёт: %+v", fs)
	}
	plain := envOn(t, e.db, "Без магазинов", d(2026, 4, 30))
	plain.income(t, d(2026, 4, 30), 1_000)
	if fs := plain.find(t, RuleSalesSourceGap); len(fs) != 0 {
		t.Errorf("%+v", fs)
	}
	if fs := plain.find(t, RuleSalesRecon); len(fs) != 0 {
		t.Errorf("%+v", fs)
	}
}

func TestSalesFindingsBelongToTheirClient(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 4, 16), 10_000)
	e.closedThrough(t, "2026-03")
	e.books(t, 100_000)
	other := envOn(t, e.db, "Другой", d(2026, 4, 30))
	other.books(t, 100_000)
	if len(e.find(t, RuleSalesRecon)) != 1 || len(e.find(t, RuleSalesSourceGap)) != 1 {
		t.Fatal("у клиента с магазинами находки есть")
	}
	if len(other.find(t, RuleSalesRecon))+len(other.find(t, RuleSalesSourceGap)) != 0 {
		t.Error("чужой клиент находок не получает")
	}
}

func checkByID(q Quality, id string) (Check, bool) {
	for _, c := range q.Checks {
		if c.ID == id {
			return c, true
		}
	}
	return Check{}, false
}

func TestQualityShowsAnIndicatorPerSalesSourceAndTheReconciliation(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	a, srcA := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	b, srcB := e.salesStore(t, "B", "Магазин Б", d(2026, 1, 1), nil)
	e.salesDays(t, a, srcA, d(2026, 3, 1), d(2026, 4, 30), 10_000)
	e.salesDays(t, b, srcB, d(2026, 3, 1), d(2026, 4, 10), 10_000, d(2026, 3, 5), d(2026, 3, 6), d(2026, 3, 7))
	e.income(t, d(2026, 4, 30), 1_000)
	q, err := e.s.Quality(context.Background(), e.id)
	if err != nil {
		t.Fatal(err)
	}
	ca, okA := checkByID(q, "sales_source_a")
	cb, okB := checkByID(q, "sales_source_b")
	if !okA || !okB || ca.Result != "ok" || cb.Result != "issues" || ca.Label != "Продажи магазина «Магазин А»" {
		t.Fatalf("проверки магазинов: %+v %+v", ca, cb)
	}
	if !strings.Contains(ca.Detail, "Продажи с "+format.LongDate(d(2026, 3, 1))+" по "+format.LongDate(d(2026, 4, 30))) || !strings.HasSuffix(ca.Detail, "("+format.Days(3)+" подряд и больше): 0") ||
		!strings.HasSuffix(cb.Detail, "("+format.Days(3)+" подряд и больше): 1") || !strings.Contains(cb.Detail, "выручка в учёте по "+format.LongDate(d(2026, 4, 30))) {
		t.Errorf("пояснения: %q | %q", ca.Detail, cb.Detail)
	}
	rc, ok := checkByID(q, "sales_recon")
	if !ok || rc.Result != "not_run" || !strings.Contains(rc.Detail, "не задан последний закрытый месяц") {
		t.Errorf("сверка без закрытого месяца: %+v", rc)
	}
	e.closedThrough(t, "2026-04")
	q, _ = e.s.Quality(context.Background(), e.id)
	if rc, _ = checkByID(q, "sales_recon"); rc.Result != "not_run" || !strings.Contains(rc.Detail, "нет месяцев") {
		t.Errorf("закрытый месяц есть, сравнивать нечего: %+v", rc)
	}
}

func TestQualityReconciliationCountsComparedMonthsAndDifferences(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 2, 1), d(2026, 4, 30), 10_000)
	e.income(t, d(2026, 2, 28), 280_000) // февраль сходится
	e.income(t, d(2026, 3, 31), 100_000) // март нет
	e.income(t, d(2026, 4, 30), 1_000)
	e.closedThrough(t, "2026-03")
	q, err := e.s.Quality(context.Background(), e.id)
	if err != nil {
		t.Fatal(err)
	}
	rc, ok := checkByID(q, "sales_recon")
	if !ok || rc.Result != "issues" || rc.Detail != "Сверено месяцев: 2, расхождений: 1" {
		t.Errorf("%+v", rc)
	}
	if ca, _ := checkByID(q, "sales_source_a"); ca.Result != "ok" {
		t.Errorf("магазин без пропусков и отставания: %+v", ca)
	}
}

func TestQualityHasNoSalesRowsForAClientWithoutSourceStores(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	q, err := e.s.Quality(context.Background(), e.id)
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range q.Checks {
		if strings.HasPrefix(c.ID, "sales_") {
			t.Errorf("лишняя проверка: %+v", c)
		}
	}
}

func TestStoresOfOtherOriginsAndIncomesOfOtherClientsDoNotTakePartInTheReconciliation(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 4, 30), 10_000)
	// магазин демо-происхождения без продаж не блокирует месяц непокрытыми днями и в проверках качества не появляется
	other := models.Store{ClientID: e.id, Code: "T", Name: "Магазин Т", OpenedOn: d(2026, 1, 1), Origin: models.OriginAllocated}
	if err := e.db.Create(&other).Error; err != nil {
		t.Fatal(err)
	}
	e.closedThrough(t, "2026-03")
	e.books(t, 300_500)
	// чужой клиент с большими доходами в марте: на сверку не влияет
	stranger := envOn(t, e.db, "Чужой", d(2026, 4, 30))
	stranger.income(t, d(2026, 3, 10), 9_000_000)
	stranger.income(t, d(2026, 4, 30), 9_000_000)
	f := e.one(t, RuleSalesRecon)
	if !strings.Contains(f.Headline, "больше выручки в учёте на "+format.Rubles(9_500)) {
		t.Errorf("%q", f.Headline)
	}
	stranger.income(t, d(2026, 6, 30), 1_000) // чужой учёт дальше по времени отставания у магазина не создаёт
	if fs := e.find(t, RuleSalesSourceGap); len(fs) != 0 {
		t.Errorf("отставание считается по учёту своего клиента: %+v", fs)
	}
	q, err := e.s.Quality(context.Background(), e.id)
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := checkByID(q, "sales_source_t"); ok {
		t.Error("магазин не из источника в проверках продаж не нужен")
	}
	// клиент только с магазином демо-происхождения сверок не имеет
	demo := envOn(t, e.db, "Демо", d(2026, 4, 30))
	dm := models.Store{ClientID: demo.id, Code: "T", Name: "Магазин Т", OpenedOn: d(2026, 1, 1), Origin: models.OriginAllocated}
	if err := e.db.Create(&dm).Error; err != nil {
		t.Fatal(err)
	}
	demo.books(t, 300_000)
	demo.closedThrough(t, "2026-03")
	if len(demo.find(t, RuleSalesRecon))+len(demo.find(t, RuleSalesSourceGap)) != 0 {
		t.Error("у клиента без магазинов источника сверок нет")
	}
}

func TestSalesReconNamesADayShiftWhenTheDifferenceEqualsTheLastDayOfTheMonth(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 4, 30), 10_000)
	e.closedThrough(t, "2026-03")
	e.books(t, 300_000) // продажи марта 310 000, учёт 300 000: ровно продажи последнего дня месяца (10 000)
	f := e.one(t, RuleSalesRecon)
	for _, x := range f.Facts {
		if x.Label == "Возможная причина" && x.Value != "разница равна продажам одного дня на границе месяцев: возможно, документ учёта проведён соседним месяцем" {
			t.Errorf("причина: %q", x.Value)
		}
	}
}

// Текст вопроса бухгалтеру записан здесь отдельно от кода: тест, сверяющий находку с Question(), не заметил бы стёртого текста.
func TestSalesQuestionsAreAskedInPlainWords(t *testing.T) {
	if q := Question(RuleSalesRecon); !strings.HasPrefix(q, "Чем объясняется разница между продажами по кассовым базам магазинов и выручкой в учёте") ||
		!strings.Contains(q, "сроками проведения документов, возвратами, отгрузками юрлицам или неполными данными") {
		t.Errorf("вопрос сверки: %q", q)
	}
	if q := Question(RuleSalesSourceGap); !strings.HasPrefix(q, "Почему продажи по базе этого магазина кончаются раньше") || !strings.Contains(q, "база выгружена не полностью или магазин не торговал") {
		t.Errorf("вопрос отставания: %q", q)
	}
}

func TestSalesRulesAreInTheListOfRules(t *testing.T) {
	have := map[string]bool{}
	for _, r := range Rules {
		have[r] = true
	}
	if !have["sales_recon"] || !have["sales_source_gap"] {
		t.Errorf("правила сверок продаж не в списке правил: %v", Rules)
	}
}

func TestSalesSourceGapIsNotCountedWithoutAnyRevenueInTheBooks(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	st, src := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.salesDays(t, st, src, d(2026, 3, 1), d(2026, 3, 10), 10_000)
	if fs := e.find(t, RuleSalesSourceGap); len(fs) != 0 {
		t.Errorf("в учёте нет выручки, отставать не от чего: %+v", fs)
	}
}

func TestQualityMarksAStoreByGapsAloneByLagAloneAndNeverByAClosedStoresLag(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	closed := d(2026, 3, 31)
	a, srcA := e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	b, srcB := e.salesStore(t, "B", "Магазин Б", d(2026, 1, 1), nil)
	c, srcC := e.salesStore(t, "C", "Магазин В", d(2026, 1, 1), &closed)
	e.salesDays(t, a, srcA, d(2026, 3, 1), d(2026, 4, 30), 10_000, d(2026, 4, 10), d(2026, 4, 11), d(2026, 4, 12)) // серия из трёх дней, отставания нет
	e.salesDays(t, b, srcB, d(2026, 3, 1), d(2026, 4, 10), 10_000)                                                 // пропусков нет, отставание 20 дней
	e.salesDays(t, c, srcC, d(2026, 3, 1), d(2026, 3, 31), 10_000)                                                 // закрыт, продажи кончились давно: отставанием не считается
	e.income(t, d(2026, 4, 30), 1_000)
	q, err := e.s.Quality(context.Background(), e.id)
	if err != nil {
		t.Fatal(err)
	}
	for id, want := range map[string]string{"sales_source_a": "issues", "sales_source_b": "issues", "sales_source_c": "ok"} {
		if got, ok := checkByID(q, id); !ok || got.Result != want {
			t.Errorf("%s: %+v, ожидалось %s", id, got, want)
		}
	}
}

func TestQualityShowsAStoreWithoutAnySalesAsNotRun(t *testing.T) {
	e := newEnv(t, d(2026, 4, 30))
	e.salesStore(t, "A", "Магазин А", d(2026, 1, 1), nil)
	e.income(t, d(2026, 4, 30), 1_000)
	q, err := e.s.Quality(context.Background(), e.id)
	if err != nil {
		t.Fatal(err)
	}
	if c, ok := checkByID(q, "sales_source_a"); !ok || c.Result != "not_run" || c.Detail != "Продаж из баз магазина нет" {
		t.Errorf("%+v", c)
	}
}
