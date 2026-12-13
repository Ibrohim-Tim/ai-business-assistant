package debts

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// «Долги»: срок оплаты по уровням, возрастные корзины, список, карточка, пересчёт. Ответы сверяются с расчётом по строкам, заданным в тесте.

var asOf = time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)

func d(y int, m time.Month, day int) *time.Time {
	t := time.Date(y, m, day, 0, 0, 0, 0, time.UTC)
	return &t
}

func ago(days int) *time.Time {
	t := asOf.AddDate(0, 0, -days)
	return &t
}

const rub = 100

type env struct {
	db  *gorm.DB
	id  uuid.UUID
	svc *Service
}

func newEnv(t *testing.T, name string, withSnapshot bool) env {
	t.Helper()
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, name, "")
	if withSnapshot {
		if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: asOf, BalanceKopecks: 1}).Error; err != nil {
			t.Fatal(err)
		}
	}
	return env{db: db, id: c.ID, svc: &Service{DB: db, SmallKopecks: 1000 * rub}}
}

func (e env) rec(t *testing.T, name string, amount int64, doc, due *time.Time, assumed bool) {
	t.Helper()
	if err := e.db.Create(&models.Receivable{ClientID: e.id, CounterpartyName: name, AmountKopecks: amount, DocumentDate: doc, DueDate: due, TermAssumed: assumed}).Error; err != nil {
		t.Fatal(err)
	}
}

func (e env) pay(t *testing.T, name string, amount int64, doc, due *time.Time, assumed bool) {
	t.Helper()
	if err := e.db.Create(&models.Payable{ClientID: e.id, CounterpartyName: name, AmountKopecks: amount, DocumentDate: doc, DueDate: due, TermAssumed: assumed}).Error; err != nil {
		t.Fatal(err)
	}
}

func (e env) terms(t *testing.T, suppliers, customers int) {
	t.Helper()
	if err := e.db.Model(&models.Client{}).Where("id = ?", e.id).Updates(map[string]any{"payment_term_suppliers_days": suppliers, "payment_term_customers_days": customers}).Error; err != nil {
		t.Fatal(err)
	}
	if err := Recompute(e.db, e.id); err != nil {
		t.Fatal(err)
	}
}

func (e env) overview(t *testing.T, p Params) Overview {
	t.Helper()
	if p.Side == "" {
		p.Side = models.DebtSideCustomer
	}
	if !p.Normalize() {
		t.Fatalf("параметры не прошли проверку: %+v", p)
	}
	o, err := e.svc.Overview(context.Background(), e.id, p)
	if err != nil {
		t.Fatal(err)
	}
	return o
}

func dueOf(t *testing.T, e env, table, name string) time.Time {
	t.Helper()
	var due *time.Time
	if err := e.db.Table(table).Where("client_id = ? AND counterparty_name = ?", e.id, name).Select("due_date").Limit(1).Scan(&due).Error; err != nil || due == nil {
		t.Fatalf("срок %s: %v %v", name, due, err)
	}
	return *due
}

func TestRecomputeLevels(t *testing.T) {
	e := newEnv(t, "Д срок", true)
	doc := ago(40)
	e.rec(t, "Покупатель A", 100*rub, doc, ago(0), true)           // срок клиента
	e.rec(t, "Покупатель B", 100*rub, doc, ago(0), true)           // срок контрагента
	e.rec(t, "Покупатель C", 100*rub, doc, d(2026, 10, 15), false) // срок из данных: не трогать
	e.rec(t, "Покупатель D", 100*rub, nil, d(2026, 10, 16), true)  // без даты документа: не трогать
	e.pay(t, "Поставщик A", 100*rub, doc, ago(0), true)
	e.terms(t, 30, 7)
	if err := SetTerm(e.db, e.id, models.DebtSideCustomer, "Покупатель B", 21); err != nil {
		t.Fatal(err)
	}
	want := map[string]time.Time{
		"Покупатель A": doc.AddDate(0, 0, 7),
		"Покупатель B": doc.AddDate(0, 0, 21),
		"Покупатель C": *d(2026, 10, 15),
		"Покупатель D": *d(2026, 10, 16),
	}
	for name, w := range want {
		if got := dueOf(t, e, "receivables", name); !got.Equal(w) {
			t.Errorf("%s: срок %s, ожидался %s", name, got.Format("2006-01-02"), w.Format("2006-01-02"))
		}
	}
	if got := dueOf(t, e, "payables", "Поставщик A"); !got.Equal(doc.AddDate(0, 0, 30)) {
		t.Errorf("кредиторка берёт срок поставщиков (30), а не покупателей: %s", got.Format("2006-01-02"))
	}
}

func TestRecomputeIsolatesClientsAndSides(t *testing.T) {
	a := newEnv(t, "Д изоляция А", true)
	b := env{db: a.db, id: testutil.CreateClient(t, a.db, "Д изоляция Б", "").ID, svc: a.svc}
	for _, e := range []env{a, b} {
		e.rec(t, "Покупатель A", 100*rub, ago(40), ago(0), true)
	}
	if err := SetTerm(a.db, a.id, models.DebtSideCustomer, "Покупатель A", 5); err != nil {
		t.Fatal(err)
	}
	if got := dueOf(t, b, "receivables", "Покупатель A"); !got.Equal(*ago(0)) {
		t.Errorf("срок контрагента клиента А изменил долг клиента Б: %s", got)
	}
	b.terms(t, 30, 9)
	if got := dueOf(t, a, "receivables", "Покупатель A"); !got.Equal(ago(40).AddDate(0, 0, 5)) {
		t.Errorf("настройка клиента Б изменила долг клиента А: %s", got)
	}
	if got := dueOf(t, b, "receivables", "Покупатель A"); !got.Equal(ago(40).AddDate(0, 0, 9)) {
		t.Errorf("срок клиента Б не применён: %s", got)
	}
}

func TestSetTermValidation(t *testing.T) {
	e := newEnv(t, "Д проверка", true)
	e.rec(t, "Покупатель A", 100*rub, ago(10), ago(0), true)
	for _, days := range []int{-1, 366, 1000} {
		if err := SetTerm(e.db, e.id, models.DebtSideCustomer, "Покупатель A", days); !errors.Is(err, ErrBadTerm) {
			t.Errorf("%d дней: %v", days, err)
		}
	}
	for _, days := range []int{0, 365} {
		if err := SetTerm(e.db, e.id, models.DebtSideCustomer, "Покупатель A", days); err != nil {
			t.Errorf("%d дней допустимы: %v", days, err)
		}
	}
	if err := SetTerm(e.db, e.id, models.DebtSideCustomer, "Нет такого", 5); !errors.Is(err, gorm.ErrRecordNotFound) {
		t.Errorf("чужой контрагент: %v", err)
	}
	if err := SetTerm(e.db, e.id, models.DebtSideSupplier, "Покупатель A", 5); !errors.Is(err, gorm.ErrRecordNotFound) {
		t.Errorf("контрагент другой стороны: %v", err)
	}
	if err := SetTerm(e.db, e.id, "other", "Покупатель A", 5); err == nil {
		t.Error("неизвестная сторона принята")
	}
	var n int64
	e.db.Model(&models.DebtTerm{}).Where("client_id = ?", e.id).Count(&n)
	if n != 1 {
		t.Errorf("строк сроков %d: повторная запись заменяет, а не дублирует", n)
	}
	if err := SetTerm(e.db, e.id, models.DebtSideCustomer, "Покупатель A", 7); err != nil {
		t.Fatal(err)
	}
	e.db.Model(&models.DebtTerm{}).Where("client_id = ?", e.id).Count(&n)
	if n != 1 {
		t.Errorf("после замены строк %d", n)
	}
}

func TestClearTermRestoresClientTerm(t *testing.T) {
	e := newEnv(t, "Д сброс", true)
	e.rec(t, "Покупатель A", 100*rub, ago(40), ago(0), true)
	e.terms(t, 14, 14)
	_ = SetTerm(e.db, e.id, models.DebtSideCustomer, "Покупатель A", 60)
	if got := dueOf(t, e, "receivables", "Покупатель A"); !got.Equal(ago(40).AddDate(0, 0, 60)) {
		t.Fatalf("срок после установки: %s", got)
	}
	if err := ClearTerm(e.db, e.id, models.DebtSideCustomer, "Покупатель A"); err != nil {
		t.Fatal(err)
	}
	if got := dueOf(t, e, "receivables", "Покупатель A"); !got.Equal(ago(40).AddDate(0, 0, 14)) {
		t.Errorf("после сброса срок клиента: %s", got)
	}
	if err := ClearTerm(e.db, e.id, models.DebtSideCustomer, "Покупатель A"); err != nil {
		t.Errorf("повторный сброс без срока безопасен: %v", err)
	}
	if err := ClearTerm(e.db, e.id, models.DebtSideCustomer, "Нет такого"); !errors.Is(err, gorm.ErrRecordNotFound) {
		t.Errorf("чужой контрагент: %v", err)
	}
}

func TestBucketBoundaries(t *testing.T) {
	cases := []struct {
		age    int
		bucket string
	}{
		{0, Bucket0to30}, {30, Bucket0to30}, {31, Bucket31to60}, {60, Bucket31to60}, {61, Bucket61to90}, {90, Bucket61to90},
		{91, Bucket91to180}, {180, Bucket91to180}, {181, Bucket181to365}, {365, Bucket181to365}, {366, Bucket365Plus}, {1000, Bucket365Plus},
	}
	for _, c := range cases {
		a := c.age
		if got := bucketOf(&a); got != c.bucket {
			t.Errorf("возраст %d: %s, ожидалась %s", c.age, got, c.bucket)
		}
	}
	if bucketOf(nil) != BucketNoDate {
		t.Error("без возраста — корзина «без даты»")
	}
}

func TestOverviewTotalsAndBuckets(t *testing.T) {
	e := newEnv(t, "Д корзины", true)
	ages := []int{5, 30, 31, 61, 91, 181, 366}
	var total int64
	for i, a := range ages {
		amount := int64(i+1) * 1000 * rub
		e.rec(t, "Покупатель "+string(rune('A'+i)), amount, ago(a), ago(a-14), true)
		total += amount
	}
	o := e.overview(t, Params{})
	if o.TotalKopecks != total || o.CounterpartyCount != len(ages) {
		t.Fatalf("итог %d, контрагентов %d", o.TotalKopecks, o.CounterpartyCount)
	}
	var sum int64
	var share int
	got := map[string]int64{}
	for _, b := range o.Buckets {
		sum += b.AmountKopecks
		share += b.ShareBps
		got[b.Key] = b.AmountKopecks
	}
	if sum != total {
		t.Errorf("сумма корзин %d, итог %d", sum, total)
	}
	if share < 9990 || share > 10010 {
		t.Errorf("доли в сумме %d bps", share)
	}
	want := map[string]int64{Bucket0to30: 3000 * rub, Bucket31to60: 3000 * rub, Bucket61to90: 4000 * rub, Bucket91to180: 5000 * rub, Bucket181to365: 6000 * rub, Bucket365Plus: 7000 * rub}
	for k, w := range want {
		if got[k] != w {
			t.Errorf("корзина %s: %d, ожидалось %d", k, got[k], w)
		}
	}
	if _, ok := got[BucketNoDate]; ok {
		t.Error("корзины «без даты» нет, когда всем долгам возраст известен")
	}
	if len(o.Buckets) != 6 {
		t.Errorf("корзин %d", len(o.Buckets))
	}
}

func TestOverdueBoundaryAndSumsMatchOldReports(t *testing.T) {
	e := newEnv(t, "Д просрочка", true)
	e.rec(t, "В день срока", 100*rub, ago(14), ago(0), true)
	e.rec(t, "Просрочен на день", 200*rub, ago(15), ago(1), true)
	e.rec(t, "Не наступил", 400*rub, ago(5), d(2026, 10, 9), true)
	o := e.overview(t, Params{})
	if o.OverdueKopecks != 200*rub || o.OverdueCount != 1 {
		t.Errorf("просрочено %d (%d контрагентов), ожидалось 200 ₽ у одного: в день срока долг не просрочен", o.OverdueKopecks, o.OverdueCount)
	}
	// те же сроки читают старые отчёты: просрочка и итог не расходятся
	old, err := (&reports.Service{DB: e.db}).Receivables(context.Background(), e.id)
	if err != nil {
		t.Fatal(err)
	}
	if old.OverdueKopecks == nil || *old.OverdueKopecks != o.OverdueKopecks || old.TotalKopecks != o.TotalKopecks {
		t.Errorf("отчёт «дебиторка»: %+v, экран: %d / %d", old.OverdueKopecks, o.OverdueKopecks, o.TotalKopecks)
	}
	// смена срока клиента двигает просрочку и там, и там
	e.terms(t, 14, 30)
	o = e.overview(t, Params{})
	old, _ = (&reports.Service{DB: e.db}).Receivables(context.Background(), e.id)
	if o.OverdueKopecks != 0 || *old.OverdueKopecks != 0 {
		t.Errorf("срок 30 дней: просрочки нет ни на экране (%d), ни в отчёте (%d)", o.OverdueKopecks, *old.OverdueKopecks)
	}
	e.terms(t, 14, 5)
	o = e.overview(t, Params{})
	old, _ = (&reports.Service{DB: e.db}).Receivables(context.Background(), e.id)
	if o.OverdueKopecks != 300*rub || *old.OverdueKopecks != o.OverdueKopecks {
		t.Errorf("срок 5 дней: просрочено %d, отчёт %d, ожидалось 300 ₽ (срок «Не наступил» ровно сегодня)", o.OverdueKopecks, *old.OverdueKopecks)
	}
}

func TestAgeWithoutDocumentDateIsAssumed(t *testing.T) {
	e := newEnv(t, "Д предположение", true)
	e.terms(t, 14, 14)
	e.rec(t, "Покупатель A", 100*rub, nil, ago(0), false) // срок из данных (демо): возраст = as_of − (срок − 14)
	o := e.overview(t, Params{})
	if o.Items[0].OldestAgeDays == nil || *o.Items[0].OldestAgeDays != 14 {
		t.Fatalf("возраст %v, ожидалось 14", o.Items[0].OldestAgeDays)
	}
	card, err := e.svc.Counterparty(context.Background(), e.id, models.DebtSideCustomer, "Покупатель A")
	if err != nil {
		t.Fatal(err)
	}
	if !card.Documents[0].AgeAssumed || card.Documents[0].DocumentDate != nil {
		t.Errorf("документ: %+v", card.Documents[0])
	}
	if o.Items[0].TermSource != SourceContract || o.Items[0].TermDays != nil {
		t.Errorf("срок из данных: источник %s, дни %v", o.Items[0].TermSource, o.Items[0].TermDays)
	}
	if o.Assumed != nil {
		t.Errorf("срок из данных не считается предположением: %+v", o.Assumed)
	}
}

func TestItemsGroupingOldestAndAssumedNote(t *testing.T) {
	e := newEnv(t, "Д группа", true)
	e.terms(t, 14, 10)
	e.rec(t, "Покупатель A", 300*rub, ago(100), ago(90), true)
	e.rec(t, "Покупатель A", 700*rub, ago(20), ago(10), true)
	e.rec(t, "Покупатель B", 500*rub, ago(5), ago(-5), true)
	e.rec(t, "Покупатель C", 900*rub, ago(5), ago(-9), false)
	_ = SetTerm(e.db, e.id, models.DebtSideCustomer, "Покупатель B", 30)
	o := e.overview(t, Params{Sort: SortName})
	if o.CounterpartyCount != 3 || o.TotalKopecks != 2400*rub {
		t.Fatalf("итог %d, контрагентов %d", o.TotalKopecks, o.CounterpartyCount)
	}
	a := o.Items[0]
	if a.Counterparty != "Покупатель A" || a.AmountKopecks != 1000*rub || *a.OldestAgeDays != 100 || a.OldestAmountKopecks != 300*rub {
		t.Errorf("A: %+v", a)
	}
	if !a.Overdue || a.DaysOverdue != 100-10 {
		// срок A = документ + 10 дней клиента: самый старый просрочен на 100−10 дней
		t.Errorf("просрочка A: %+v", a)
	}
	b := o.Items[1]
	if b.TermSource != SourceCounterparty || *b.TermDays != 30 {
		t.Errorf("B: срок контрагента: %+v", b)
	}
	if c := o.Items[2]; c.TermSource != SourceContract {
		t.Errorf("C: %+v", c)
	}
	// по сроку клиента считается только A: у B срок свой, у C из данных
	if o.Assumed == nil || o.Assumed.Count != 1 || o.Assumed.TermDays != 10 {
		t.Errorf("заметка о предположении: %+v", o.Assumed)
	}
}

func TestSortsFiltersPagingAdvances(t *testing.T) {
	e := newEnv(t, "Д список", true)
	e.terms(t, 14, 14)
	e.rec(t, "Покупатель A", 50*rub, ago(400), ago(386), true)   // мелкий, самый старый
	e.rec(t, "Покупатель B", 200000*rub, ago(10), ago(-4), true) // крупный, свежий
	e.rec(t, "Покупатель C", 5000*rub, ago(45), ago(31), true)   // просрочен
	e.rec(t, "Покупатель D", 5000*rub, ago(45), ago(31), true)   // равен C
	e.rec(t, "Покупатель E", 100000*rub, ago(20), ago(6), true)  // ровно крупный, просрочен
	e.rec(t, "Покупатель F", -300*rub, ago(5), ago(-9), true)    // переплата
	names := func(o Overview) []string {
		var out []string
		for _, it := range o.Items {
			out = append(out, it.Counterparty[len("Покупатель "):])
		}
		return out
	}
	eq := func(got []string, want ...string) {
		t.Helper()
		if len(got) != len(want) {
			t.Fatalf("получено %v, ожидалось %v", got, want)
		}
		for i := range want {
			if got[i] != want[i] {
				t.Fatalf("получено %v, ожидалось %v", got, want)
			}
		}
	}
	eq(names(e.overview(t, Params{Sort: SortAmount, Limit: 100})), "B", "E", "C", "D", "A")
	eq(names(e.overview(t, Params{Sort: SortAge, Limit: 100})), "A", "C", "D", "E", "B")
	eq(names(e.overview(t, Params{Sort: SortName, Limit: 100})), "A", "B", "C", "D", "E")
	eq(names(e.overview(t, Params{Filter: FilterOverdue, Limit: 100})), "E", "C", "D", "A")
	eq(names(e.overview(t, Params{Filter: FilterOver30, Limit: 100})), "C", "D", "A")
	eq(names(e.overview(t, Params{Filter: FilterLarge, Limit: 100})), "B", "E")
	eq(names(e.overview(t, Params{HideSmall: true, Limit: 100})), "B", "E", "C", "D")
	eq(names(e.overview(t, Params{Query: "  покупатель c ", Limit: 100})), "C")
	eq(names(e.overview(t, Params{Filter: FilterOverdue, HideSmall: true, Query: "d", Limit: 100})), "D")
	paged := e.overview(t, Params{Limit: 2})
	eq(names(paged), "B", "E")
	if paged.MoreCount != 3 || paged.MatchedCount != 5 {
		t.Errorf("ещё %d, подошло %d", paged.MoreCount, paged.MatchedCount)
	}
	next := e.overview(t, Params{Limit: 2, Offset: 4})
	eq(names(next), "A")
	if next.MoreCount != 0 {
		t.Errorf("хвост: ещё %d", next.MoreCount)
	}
	if beyond := e.overview(t, Params{Limit: 2, Offset: 50}); len(beyond.Items) != 0 || beyond.MoreCount != 0 {
		t.Errorf("смещение за концом: %+v", beyond.Items)
	}
	// переплата: не входит в сумму и в число контрагентов, показывается отдельно и прячется переключателем
	o := e.overview(t, Params{Limit: 100})
	if o.Advances == nil || o.Advances.AmountKopecks != 300*rub || o.Advances.Count != 1 {
		t.Errorf("переплаты: %+v", o.Advances)
	}
	if o.CounterpartyCount != 5 || o.TotalKopecks != (50+200000+5000+5000+100000)*rub {
		t.Errorf("итог %d, контрагентов %d", o.TotalKopecks, o.CounterpartyCount)
	}
	if hidden := e.overview(t, Params{HideAdvances: true}); hidden.Advances != nil || hidden.TotalKopecks != o.TotalKopecks {
		t.Errorf("скрытые переплаты: %+v", hidden.Advances)
	}
	// итоги и корзины от фильтров не зависят
	filtered := e.overview(t, Params{Filter: FilterLarge})
	if filtered.TotalKopecks != o.TotalKopecks || len(filtered.Buckets) != len(o.Buckets) {
		t.Errorf("фильтр изменил итог: %d", filtered.TotalKopecks)
	}
}

func TestParamsNormalize(t *testing.T) {
	ok := Params{Side: models.DebtSideCustomer}
	if !ok.Normalize() || ok.Sort != SortAmount || ok.Filter != FilterAll || ok.Limit != 10 {
		t.Errorf("умолчания: %+v", ok)
	}
	for name, p := range map[string]Params{
		"сторона":    {Side: "x"},
		"пустая":     {},
		"сортировка": {Side: models.DebtSideCustomer, Sort: "age2"},
		"фильтр":     {Side: models.DebtSideCustomer, Filter: "x"},
		"лимит":      {Side: models.DebtSideCustomer, Limit: 101},
		"минус":      {Side: models.DebtSideCustomer, Limit: -1},
		"смещение":   {Side: models.DebtSideCustomer, Offset: -1},
		"поиск":      {Side: models.DebtSideCustomer, Query: string(make([]rune, 101))},
	} {
		p := p
		if p.Normalize() {
			t.Errorf("%s принято: %+v", name, p)
		}
	}
	maxP := Params{Side: models.DebtSideSupplier, Limit: 100}
	if !maxP.Normalize() {
		t.Error("лимит 100 допустим")
	}
}

func TestCardDocumentsHistoryAndNotFound(t *testing.T) {
	e := newEnv(t, "Д карточка", true)
	e.terms(t, 14, 14)
	e.rec(t, "Покупатель A", 200*rub, ago(20), ago(6), true)
	e.rec(t, "Покупатель A", 300*rub, ago(80), ago(66), true)
	e.rec(t, "Покупатель A", 100*rub, ago(80), ago(66), true)
	for _, h := range []struct {
		m   *time.Time
		sum int64
	}{{d(2026, 8, 1), 400 * rub}, {d(2026, 9, 1), 600 * rub}} {
		if err := e.db.Create(&models.DebtHistory{ClientID: e.id, Side: models.DebtSideCustomer, Counterparty: "Покупатель A", Month: *h.m, AmountKopecks: h.sum}).Error; err != nil {
			t.Fatal(err)
		}
	}
	card, err := e.svc.Counterparty(context.Background(), e.id, models.DebtSideCustomer, "Покупатель A")
	if err != nil {
		t.Fatal(err)
	}
	if card.AmountKopecks != 600*rub || card.DaysOverdue != 66 {
		t.Errorf("сумма %d, просрочка %d", card.AmountKopecks, card.DaysOverdue)
	}
	var sum int64
	for _, doc := range card.Documents {
		sum += doc.AmountKopecks
	}
	if sum != card.AmountKopecks {
		t.Errorf("документы дают %d, долг %d", sum, card.AmountKopecks)
	}
	order := []int64{}
	for _, doc := range card.Documents {
		order = append(order, doc.AmountKopecks)
	}
	if len(order) != 3 || order[0] != 300*rub || order[1] != 100*rub || order[2] != 200*rub {
		t.Errorf("порядок от старых к новым, при равной дате по сумме по убыванию: %v", order)
	}
	if len(card.History) != 2 || card.History[0].AmountKopecks != 400*rub || card.History[1].AmountKopecks != 600*rub {
		t.Errorf("история: %+v", card.History)
	}
	if card.History[len(card.History)-1].AmountKopecks != card.AmountKopecks {
		t.Error("последний месяц истории равен текущему долгу")
	}
	if card.TermSource != SourceClient || *card.TermDays != 14 || card.ClientTermDays != 14 {
		t.Errorf("срок: %+v", card)
	}
	if _, err := e.svc.Counterparty(context.Background(), e.id, models.DebtSideCustomer, "Нет такого"); !errors.Is(err, gorm.ErrRecordNotFound) {
		t.Errorf("неизвестный контрагент: %v", err)
	}
	if _, err := e.svc.Counterparty(context.Background(), e.id, models.DebtSideSupplier, "Покупатель A"); !errors.Is(err, gorm.ErrRecordNotFound) {
		t.Errorf("другая сторона: %v", err)
	}
}

func TestIsolationBetweenClients(t *testing.T) {
	a := newEnv(t, "Д А", true)
	b := env{db: a.db, id: testutil.CreateClient(t, a.db, "Д Б", "").ID, svc: a.svc}
	if err := a.db.Create(&models.BalanceSnapshot{ClientID: b.id, Date: asOf, BalanceKopecks: 1}).Error; err != nil {
		t.Fatal(err)
	}
	a.rec(t, "Покупатель A", 100*rub, ago(20), ago(6), true)
	b.rec(t, "Покупатель Б", 700*rub, ago(20), ago(6), true)
	if o := a.overview(t, Params{}); o.TotalKopecks != 100*rub || len(o.Items) != 1 {
		t.Errorf("клиент А видит чужое: %+v", o)
	}
	if _, err := a.svc.Counterparty(context.Background(), a.id, models.DebtSideCustomer, "Покупатель Б"); !errors.Is(err, gorm.ErrRecordNotFound) {
		t.Errorf("карточка чужого контрагента: %v", err)
	}
	if err := SetTerm(a.db, a.id, models.DebtSideCustomer, "Покупатель Б", 3); !errors.Is(err, gorm.ErrRecordNotFound) {
		t.Errorf("срок чужому контрагенту: %v", err)
	}
}

func TestNoSnapshotMeansUnknownAges(t *testing.T) {
	e := newEnv(t, "Д без снимков", false)
	e.rec(t, "Покупатель A", 100*rub, ago(20), ago(6), true)
	o := e.overview(t, Params{})
	if o.AsOf != nil || o.OverdueKopecks != 0 || o.OverdueCount != 0 {
		t.Errorf("без as_of просрочки нет: %+v", o)
	}
	if o.Items[0].OldestAgeDays != nil || o.Items[0].Overdue {
		t.Errorf("возраст неизвестен: %+v", o.Items[0])
	}
	if len(o.Buckets) == 0 || o.Buckets[len(o.Buckets)-1].Key != BucketNoDate || o.Buckets[len(o.Buckets)-1].AmountKopecks != 100*rub {
		t.Errorf("корзины: %+v", o.Buckets)
	}
}

func TestEmptyClient(t *testing.T) {
	e := newEnv(t, "Д пусто", true)
	o := e.overview(t, Params{})
	if o.TotalKopecks != 0 || len(o.Items) != 0 || len(o.Buckets) != 6 || o.Items == nil {
		t.Errorf("пустой клиент: %+v", o)
	}
}

func TestSmallDebtAndOver30Boundaries(t *testing.T) {
	e := newEnv(t, "Д границы", true)
	e.terms(t, 14, 14)
	e.rec(t, "Покупатель A", 1000*rub, ago(30), ago(16), true) // ровно порог мелкого и ровно 30 дней
	e.rec(t, "Покупатель B", 1000*rub-1, ago(31), ago(17), true)
	e.rec(t, "Покупатель C", 1000*rub+1, ago(31), ago(17), true)
	names := func(o Overview) (out []string) {
		for _, it := range o.Items {
			out = append(out, it.Counterparty[len("Покупатель "):])
		}
		return
	}
	got := names(e.overview(t, Params{HideSmall: true, Sort: SortName, Limit: 100}))
	if len(got) != 2 || got[0] != "A" || got[1] != "C" {
		t.Errorf("не показывать до 1 000 ₽: ровно порог остаётся, копейкой меньше уходит: %v", got)
	}
	got = names(e.overview(t, Params{Filter: FilterOver30, Sort: SortName, Limit: 100}))
	if len(got) != 2 || got[0] != "B" || got[1] != "C" {
		t.Errorf("старше 30 дней: ровно 30 не входит, 31 входит: %v", got)
	}
}

func TestBucketFilter(t *testing.T) {
	e := newEnv(t, "Д корзина-отбор", true)
	e.terms(t, 14, 14)
	e.rec(t, "Покупатель A", 100*rub, ago(5), ago(-9), true)
	e.rec(t, "Покупатель A", 300*rub, ago(100), ago(86), true)
	e.rec(t, "Покупатель B", 50*rub, ago(5), ago(-9), true)
	o := e.overview(t, Params{Bucket: Bucket91to180, Limit: 100})
	if len(o.Items) != 1 || o.Items[0].Counterparty != "Покупатель A" || o.Items[0].BucketKopecks == nil || *o.Items[0].BucketKopecks != 300*rub {
		t.Fatalf("отбор по корзине 91–180: %+v", o.Items)
	}
	if o.Items[0].AmountKopecks != 400*rub || o.TotalKopecks != 450*rub {
		t.Errorf("общая сумма контрагента и итог от отбора не зависят: %+v", o.Items[0])
	}
	if all := e.overview(t, Params{Limit: 100}); all.Items[0].BucketKopecks != nil {
		t.Error("без отбора суммы корзины в ответе нет")
	}
	bad := Params{Side: models.DebtSideCustomer, Bucket: "bad"}
	if bad.Normalize() {
		t.Error("неизвестная корзина принята")
	}
}

// Карточка «Кто должен» на «Графиках» берёт те же корзины и суммы, что экран «Долги» покупателей: корзины в порядке показа, пустые тоже.
func TestAgingChartMatchesTheDebtsScreen(t *testing.T) {
	e := newEnv(t, "Карточка по возрасту", true)
	e.rec(t, "Покупатель 1", 100*rub, ago(10), ago(-4), false)  // возраст 10: 0–30
	e.rec(t, "Покупатель 2", 200*rub, ago(45), ago(10), false)  // 31–60, просрочен
	e.rec(t, "Покупатель 3", 300*rub, ago(400), ago(380), true) // старше года, просрочен
	e.rec(t, "Покупатель 4", 50*rub, nil, nil, false)           // возраст неизвестен
	// чужой клиент и поставщики в карточку не попадают
	other := testutil.CreateClient(t, e.db, "Другой клиент", "")
	if err := e.db.Create(&models.Receivable{ClientID: other.ID, CounterpartyName: "Чужой", AmountKopecks: 9_999 * rub, DocumentDate: ago(5), DueDate: ago(-1)}).Error; err != nil {
		t.Fatal(err)
	}
	e.pay(t, "Поставщик 1", 777*rub, ago(5), ago(-1), false)

	chart, err := e.svc.AgingChart(context.Background(), e.id)
	if err != nil {
		t.Fatal(err)
	}
	ov := e.overview(t, Params{Side: models.DebtSideCustomer, Limit: 1})
	if chart.Metric != reports.ChartReceivablesAging || chart.TotalKopecks != 650*rub || chart.TotalKopecks != ov.TotalKopecks {
		t.Fatalf("chart %+v, overview total %d", chart, ov.TotalKopecks)
	}
	want := map[string]int64{Bucket0to30: 100 * rub, Bucket31to60: 200 * rub, Bucket365Plus: 300 * rub, BucketNoDate: 50 * rub}
	if len(chart.Buckets) != len(BucketKeys) {
		t.Fatalf("buckets: %+v", chart.Buckets)
	}
	for i, key := range BucketKeys {
		b := chart.Buckets[i]
		if b.Key != key || b.AmountKopecks != want[key] {
			t.Fatalf("bucket %d: %+v, want %s %d", i, b, key, want[key])
		}
		for _, got := range ov.Buckets {
			if got.Key == key && (got.AmountKopecks != b.AmountKopecks || got.Count != b.Count) {
				t.Fatalf("bucket %s differs from the screen: %+v vs %+v", key, b, got)
			}
		}
	}
	if chart.OverdueKopecks == nil || *chart.OverdueKopecks != 500*rub || *chart.OverdueKopecks != ov.OverdueKopecks {
		t.Fatalf("overdue: %v", chart.OverdueKopecks)
	}
	if chart.SummaryText == "" || chart.SpeechText == "" {
		t.Fatal("texts are empty")
	}
}

func TestAgingChartWithoutDebtsAndWithoutDate(t *testing.T) {
	empty := newEnv(t, "Пусто", true)
	chart, err := empty.svc.AgingChart(context.Background(), empty.id)
	if err != nil || chart.TotalKopecks != 0 || len(chart.Buckets) != len(BucketKeys) || chart.SummaryText != "Долгов клиентов перед вами нет." {
		t.Fatalf("empty: %+v %v", chart, err)
	}
	// у второго клиента снимка остатка нет: даты данных нет, просрочку посчитать нельзя
	nodate := testutil.CreateClient(t, empty.db, "Без даты данных", "")
	if err := empty.db.Create(&models.Receivable{ClientID: nodate.ID, CounterpartyName: "Покупатель", AmountKopecks: 100 * rub}).Error; err != nil {
		t.Fatal(err)
	}
	chart, err = empty.svc.AgingChart(context.Background(), nodate.ID)
	if err != nil || chart.AsOf != nil || chart.OverdueKopecks != nil || chart.TotalKopecks != 100*rub {
		t.Fatalf("no as_of: %+v %v", chart, err)
	}
}
