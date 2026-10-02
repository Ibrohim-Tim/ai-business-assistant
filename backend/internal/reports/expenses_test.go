package reports

import (
	"context"
	"encoding/json"
	"errors"
	"math"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func expense(t *testing.T, db *gorm.DB, clientID uuid.UUID, category string, amount int64, d time.Time) {
	t.Helper()
	err := db.Create(&models.Expense{
		ClientID: clientID, Category: category, AmountKopecks: amount, Date: d,
	}).Error
	if err != nil {
		t.Fatalf("расход: %v", err)
	}
}

func bps(v int) *int { return &v }

// ---- changeBps отдельно от отчёта --------------------------------------

func TestChangeBpsTable(t *testing.T) {
	cases := []struct {
		name         string
		change, base int64
		want         *int // nil — процент не определён
	}{
		{"прошлого периода не было — не определено", 100, 0, nil},
		{"прошлого периода не было и изменения нет", 0, 0, nil},
		{"аренда: +60 000 к 180 000", 6_000_000, 18_000_000, bps(3333)},
		{"скачок транспорта ×3: +160 000 к 80 000", 16_000_000, 8_000_000, bps(20_000)},
		{"удвоение", 100, 100, bps(10_000)},
		{"расход исчез", -100, 100, bps(-10_000)},
		{"изменения нет — ноль, а не nil", 0, 100, bps(0)},
		{"ровно половина вверх", 1, 2, bps(5000)},
		{"ровно половина вниз", -1, 2, bps(-5000)},
		{"треть: округление вниз", 1, 3, bps(3333)},
		{"треть вниз по модулю: симметрично", -1, 3, bps(-3333)},
		{"две трети: округление вверх", 2, 3, bps(6667)},
		{"две трети падения: симметрично", -2, 3, bps(-6667)},
		{"312,5 → 313 (половина от нуля)", 1, 32, bps(313)},
		{"−312,5 → −313 (половина от нуля, не к плюсу)", -1, 32, bps(-313)},
		{"937,5 → 938", 3, 32, bps(938)},
		{"−937,5 → −938", -3, 32, bps(-938)},
		{"303,03 → 303 (меньше половины)", 1, 33, bps(303)},
		{"−303,03 → −303", -1, 33, bps(-303)},
		{"отрицательная база меняет знак отношения", 1, -2, bps(-5000)},
		{"обе отрицательные — рост", -1, -2, bps(5000)},
		{"большие суммы без переполнения", 90_000_000_000_000, 100_000_000_000_000, bps(9000)},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got := changeBps(tc.change, tc.base)
			switch {
			case tc.want == nil && got != nil:
				t.Fatalf("changeBps(%d, %d) = %d, ожидалось nil", tc.change, tc.base, *got)
			case tc.want != nil && got == nil:
				t.Fatalf("changeBps(%d, %d) = nil, ожидалось %d", tc.change, tc.base, *tc.want)
			case tc.want != nil && *got != *tc.want:
				t.Fatalf("changeBps(%d, %d) = %d, ожидалось %d", tc.change, tc.base, *got, *tc.want)
			}
		})
	}
}

// Рост и падение на одну и ту же величину дают результаты, зеркальные по знаку,
// на любых входах — в том числе на половинах. Округление «к плюс бесконечности»
// или «к чётному» этот тест бы сломало.
func TestChangeBpsIsSymmetricAroundZero(t *testing.T) {
	for base := int64(1); base <= 200; base++ {
		for change := int64(1); change <= 400; change++ {
			up, down := changeBps(change, base), changeBps(-change, base)
			if up == nil || down == nil || *up != -*down {
				t.Fatalf("changeBps(%d, %d) = %v, а changeBps(%d, %d) = %v: должны быть зеркальны",
					change, base, up, -change, base, down)
			}
		}
	}
}

// Результат отличается от точного значения не более чем на пол-базисного пункта.
func TestChangeBpsErrorNeverExceedsHalfBasisPoint(t *testing.T) {
	for base := int64(1); base <= 150; base++ {
		for change := int64(-300); change <= 300; change++ {
			got := changeBps(change, base)
			exact := float64(change) * 10_000 / float64(base)
			if diff := math.Abs(float64(*got) - exact); diff > 0.5+1e-9 {
				t.Fatalf("changeBps(%d, %d) = %d, точное значение %.4f: погрешность %.4f > 0,5",
					change, base, *got, exact, diff)
			}
		}
	}
}

// ---- вспомогательное: независимый расчёт из датасета ---------------------

type catSums struct{ cur, prev int64 }

// expectedFromDataset считает суммы по категориям прямо из строк датасета,
// не через SQL: для сверки с результатом запроса.
func expectedFromDataset(ds demodata.Dataset, cur, prev Period) map[string]catSums {
	m := map[string]catSums{}
	for _, e := range ds.Expenses {
		d := day(e.Date)
		s := m[e.Category]
		if !d.Before(cur.From) && !d.After(cur.To) {
			s.cur += e.AmountKopecks
		}
		if !d.Before(prev.From) && !d.After(prev.To) {
			s.prev += e.AmountKopecks
		}
		m[e.Category] = s
	}
	for k, v := range m {
		if v.cur == 0 && v.prev == 0 {
			delete(m, k)
		}
	}
	return m
}

func roundHalfAway(num, den int64) int {
	if den == 0 {
		return 0 // как в shareBps: без деления на ноль и int(NaN)
	}
	return int(math.Round(float64(num) / float64(den)))
}

// assertAgainstDataset сверяет весь отчёт с независимым расчётом из датасета:
// категории, суммы, изменения, доли, порядок и итоги обоих периодов.
func assertAgainstDataset(t *testing.T, got ExpensesReport, ds demodata.Dataset, cur, prev Period) {
	t.Helper()

	want := expectedFromDataset(ds, cur, prev)
	var wantTotal, wantPrevTotal int64
	names := make([]string, 0, len(want))
	for name, s := range want {
		wantTotal += s.cur
		wantPrevTotal += s.prev
		names = append(names, name)
	}
	sort.Slice(names, func(i, j int) bool {
		a, b := want[names[i]], want[names[j]]
		if a.cur != b.cur {
			return a.cur > b.cur
		}
		if a.prev != b.prev {
			return a.prev > b.prev
		}
		return names[i] < names[j]
	})

	if got.TotalKopecks == nil || *got.TotalKopecks != wantTotal {
		t.Errorf("итог периода %v, по датасету %d", got.TotalKopecks, wantTotal)
	}
	if got.Comparison == nil || got.Comparison.TotalKopecks != wantPrevTotal {
		t.Errorf("итог сравнения %+v, по датасету %d", got.Comparison, wantPrevTotal)
	}
	if len(got.Categories) != len(names) {
		t.Fatalf("категорий %d, по датасету %d", len(got.Categories), len(names))
	}
	for i, name := range names {
		g, w := got.Categories[i], want[name]
		if g.Category != name {
			t.Errorf("позиция %d: %q, ожидалась %q (порядок: сумма, затем прошлая, затем имя)", i, g.Category, name)
			continue
		}
		if g.AmountKopecks != w.cur || g.PreviousAmountKopecks != w.prev || g.ChangeKopecks != w.cur-w.prev {
			t.Errorf("%s: %d / %d / %d, по датасету %d / %d / %d", name,
				g.AmountKopecks, g.PreviousAmountKopecks, g.ChangeKopecks, w.cur, w.prev, w.cur-w.prev)
		}
		if wantShare := roundHalfAway(w.cur*10_000, wantTotal); g.ShareBps != wantShare {
			t.Errorf("%s: доля %d б. п., по датасету %d", name, g.ShareBps, wantShare)
		}
		switch {
		case w.prev == 0 && g.ChangeBps != nil:
			t.Errorf("%s: прошлого периода не было, change_bps должен быть nil, получено %d", name, *g.ChangeBps)
		case w.prev != 0:
			wantBps := roundHalfAway((w.cur-w.prev)*10_000, w.prev)
			if g.ChangeBps == nil || *g.ChangeBps != wantBps {
				t.Errorf("%s: change_bps %v, по датасету %d", name, g.ChangeBps, wantBps)
			}
		}
	}
}

func mustPeriods(t *testing.T, raw string, asOf time.Time) (Period, Period) {
	t.Helper()
	p, err := ParsePeriod(raw, asOf)
	if err != nil {
		t.Fatalf("ParsePeriod(%q): %v", raw, err)
	}
	return p, p.Previous()
}

// ---- отчёт на демо-датасете -------------------------------------------

// Текущий месяц на 29.09: срез 1–29 сентября против среза 1–29 августа.
// Опорное значение: аренда 240 000 против 180 000, +3333 б. п. Остальные
// категории сверяются с датасетом, а не зашиваются: в срезе августа нет
// 30–31 августа, и случайно датированные расходы дают другие проценты, чем
// при сравнении с целым месяцем.
func TestExpensesDemoDatasetThisMonth(t *testing.T) {
	db, clientID, ds := seedDemo(t)
	svc := &Service{DB: db}

	r, err := svc.Expenses(context.Background(), clientID, "")
	if err != nil {
		t.Fatalf("Expenses: %v", err)
	}

	if r.AsOf == nil || !r.AsOf.Time().Equal(demodata.AnchorToday) {
		t.Fatalf("as_of = %v, ожидалось %v", r.AsOf, demodata.AnchorToday)
	}
	raw, _ := json.Marshal(r)
	for _, want := range []string{
		`"period":{"key":"2026-09","from":"2026-09-01","to":"2026-09-29","partial":true}`,
		`"comparison":{"period":{"key":"2026-08","from":"2026-08-01","to":"2026-08-29","partial":true}`,
	} {
		if !strings.Contains(string(raw), want) {
			t.Errorf("в JSON нет %s", want)
		}
	}

	cur, prev := mustPeriods(t, "this_month", demodata.AnchorToday)
	assertAgainstDataset(t, r, ds, cur, prev)

	var rent *ExpenseCategory
	for i := range r.Categories {
		if r.Categories[i].Category == demodata.CatRent {
			rent = &r.Categories[i]
		}
	}
	if rent == nil {
		t.Fatal("категории «Аренда» нет в отчёте")
	}
	if rent.AmountKopecks != 24_000_000 || rent.PreviousAmountKopecks != 18_000_000 ||
		rent.ChangeKopecks != 6_000_000 || rent.ChangeBps == nil || *rent.ChangeBps != 3333 {
		t.Errorf("аренда: %+v, ожидалось 240 000 против 180 000 (+3333 б. п.)", *rent)
	}

	// Тот же результат по явному периоду.
	explicit, err := svc.Expenses(context.Background(), clientID, "this_month")
	if err != nil {
		t.Fatalf("Expenses(this_month): %v", err)
	}
	rawExplicit, _ := json.Marshal(explicit)
	if string(rawExplicit) != string(raw) {
		t.Error("пустой period и this_month дали разные отчёты")
	}
}

// «Две августа»: сравнение с целым прошлым месяцем (last_month) и со срезом
// (comparison при this_month) дают разные итоги — на разницу в расходах
// 30–31 августа. Тест фиксирует это как задуманное поведение.
func TestExpensesLastMonthDiffersFromComparisonSlice(t *testing.T) {
	db, clientID, ds := seedDemo(t)
	svc := &Service{DB: db}

	thisMonth, err := svc.Expenses(context.Background(), clientID, "this_month")
	if err != nil {
		t.Fatalf("Expenses(this_month): %v", err)
	}
	lastMonth, err := svc.Expenses(context.Background(), clientID, "last_month")
	if err != nil {
		t.Fatalf("Expenses(last_month): %v", err)
	}

	if lastMonth.Period.Key != "2026-08" || lastMonth.Period.Partial ||
		lastMonth.Period.To.Time().Day() != 31 {
		t.Errorf("last_month: период %+v, ожидался целый август", lastMonth.Period)
	}
	cur, prev := mustPeriods(t, "last_month", demodata.AnchorToday)
	assertAgainstDataset(t, lastMonth, ds, cur, prev)

	var after int64 // расходы 30–31 августа по датасету
	for _, e := range ds.Expenses {
		if d := day(e.Date); d.Equal(date(2026, time.August, 30)) || d.Equal(date(2026, time.August, 31)) {
			after += e.AmountKopecks
		}
	}
	if after == 0 {
		t.Fatal("в датасете нет расходов 30–31 августа: тест потерял смысл")
	}
	if diff := *lastMonth.TotalKopecks - thisMonth.Comparison.TotalKopecks; diff != after {
		t.Errorf("целый август минус срез 1–29 = %d, расходы 30–31 августа по датасету = %d", diff, after)
	}
}

// Скачок по одной статье в целых месяцах: транспорт в октябре 2025 ×3
// (240 000 против 80 000 в сентябре), остальное стабильно.
func TestExpensesTransportSpikeInOctober2025(t *testing.T) {
	db, clientID, ds := seedDemo(t)

	r, err := (&Service{DB: db}).Expenses(context.Background(), clientID, "2025-10")
	if err != nil {
		t.Fatalf("Expenses: %v", err)
	}

	if r.Period.Key != "2025-10" || r.Period.Partial || r.Comparison.Period.Key != "2025-09" {
		t.Fatalf("периоды: %+v / %+v", r.Period, r.Comparison.Period)
	}
	cur, prev := mustPeriods(t, "2025-10", demodata.AnchorToday)
	assertAgainstDataset(t, r, ds, cur, prev)

	byName := map[string]ExpenseCategory{}
	for _, c := range r.Categories {
		byName[c.Category] = c
	}
	tr := byName[demodata.CatTransport]
	if tr.AmountKopecks != 24_000_000 || tr.PreviousAmountKopecks != 8_000_000 ||
		tr.ChangeKopecks != 16_000_000 || tr.ChangeBps == nil || *tr.ChangeBps != 20_000 {
		t.Errorf("транспорт: %+v, ожидалось 240 000 против 80 000 (+20 000 б. п.)", tr)
	}
	for _, name := range []string{demodata.CatRent, demodata.CatSalary, demodata.CatAds, demodata.CatTaxes} {
		if c := byName[name]; c.ChangeKopecks != 0 || c.ChangeBps == nil || *c.ChangeBps != 0 {
			t.Errorf("%s: %+v, ожидалось отсутствие изменений", name, c)
		}
	}
	if m := byName[demodata.CatMaterials]; m.ChangeBps == nil || *m.ChangeBps != 200 {
		t.Errorf("материалы: %+v, ожидалось +200 б. п. (24%% выручки, выручка +2%%)", m)
	}
}

// ---- семантика среза на синтетике -----------------------------------------

// as_of = 15 сентября: срез 1–15 сентября (150) сравнивается со срезом 1–15
// августа (100), а не с целым августом (300): 20 августа в сравнение не входит.
// Расход 25 августа лежит между периодами и не входит ни в один из них — ни в
// суммы, ни в список категорий.
func TestExpensesSliceComparisonOnSyntheticData(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 15), 1_000)
	expense(t, db, c.ID, "Реклама", 100, date(2026, time.August, 10))
	expense(t, db, c.ID, "Реклама", 200, date(2026, time.August, 20))
	expense(t, db, c.ID, "Реклама", 150, date(2026, time.September, 10))
	expense(t, db, c.ID, "Только между периодами", 7, date(2026, time.August, 25))
	svc := &Service{DB: db}

	r, err := svc.Expenses(context.Background(), c.ID, "this_month")
	if err != nil {
		t.Fatalf("Expenses: %v", err)
	}

	if r.Period.To.Time().Day() != 15 || !r.Period.Partial ||
		r.Comparison.Period.Key != "2026-08" || r.Comparison.Period.To.Time().Day() != 15 {
		t.Fatalf("периоды: %+v / %+v", r.Period, r.Comparison.Period)
	}
	if *r.TotalKopecks != 150 || r.Comparison.TotalKopecks != 100 ||
		r.Comparison.ChangeKopecks != 50 || r.Comparison.ChangeBps == nil || *r.Comparison.ChangeBps != 5000 {
		t.Errorf("итоги: %d против %d, изменение %d (%v), ожидалось 150 против 100 (+5000 б. п.)",
			*r.TotalKopecks, r.Comparison.TotalKopecks, r.Comparison.ChangeKopecks, r.Comparison.ChangeBps)
	}
	if len(r.Categories) != 1 || r.Categories[0].Category != "Реклама" ||
		r.Categories[0].AmountKopecks != 150 || r.Categories[0].PreviousAmountKopecks != 100 ||
		r.Categories[0].ChangeBps == nil || *r.Categories[0].ChangeBps != 5000 {
		t.Errorf("категории: %+v, ожидалась одна «Реклама» 150 против 100", r.Categories)
	}

	// last_month — целый август: 100 + 200 + 7 (25 августа входит в август).
	last, err := svc.Expenses(context.Background(), c.ID, "last_month")
	if err != nil {
		t.Fatalf("Expenses(last_month): %v", err)
	}
	if *last.TotalKopecks != 307 || last.Period.Partial {
		t.Errorf("целый август: %d, partial=%v, ожидалось 307 и partial=false", *last.TotalKopecks, last.Period.Partial)
	}
}

func TestExpensesVanishedAndNewCategories(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
	expense(t, db, c.ID, "Исчезла", 300, date(2026, time.August, 5))
	expense(t, db, c.ID, "Остаётся", 100, date(2026, time.August, 6))
	expense(t, db, c.ID, "Остаётся", 150, date(2026, time.September, 5))
	expense(t, db, c.ID, "Новая", 80, date(2026, time.September, 7))

	r, err := (&Service{DB: db}).Expenses(context.Background(), c.ID, "this_month")
	if err != nil {
		t.Fatalf("Expenses: %v", err)
	}

	if len(r.Categories) != 3 {
		t.Fatalf("категорий %d, ожидалось 3: %+v", len(r.Categories), r.Categories)
	}
	stay, fresh, gone := r.Categories[0], r.Categories[1], r.Categories[2]
	if stay.Category != "Остаётся" || fresh.Category != "Новая" || gone.Category != "Исчезла" {
		t.Fatalf("порядок: %s, %s, %s — ожидалось Остаётся, Новая, Исчезла", stay.Category, fresh.Category, gone.Category)
	}
	if stay.ChangeBps == nil || *stay.ChangeBps != 5000 || stay.ShareBps != 6522 {
		t.Errorf("Остаётся: %+v, ожидалось +5000 б. п. и доля 6522", stay)
	}
	if fresh.PreviousAmountKopecks != 0 || fresh.ChangeKopecks != 80 || fresh.ChangeBps != nil || fresh.ShareBps != 3478 {
		t.Errorf("Новая: %+v, ожидалось: раньше 0, +80, change_bps nil, доля 3478", fresh)
	}
	if gone.AmountKopecks != 0 || gone.PreviousAmountKopecks != 300 || gone.ChangeKopecks != -300 ||
		gone.ChangeBps == nil || *gone.ChangeBps != -10_000 || gone.ShareBps != 0 {
		t.Errorf("Исчезла: %+v, ожидалось: 0 против 300, −300, −10000 б. п., доля 0", gone)
	}

	raw, _ := json.Marshal(r)
	if !strings.Contains(string(raw), `"change_bps":null`) {
		t.Errorf("в JSON нет \"change_bps\":null для новой категории: %s", raw)
	}
}

func TestExpensesNothingInPreviousPeriod(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
	expense(t, db, c.ID, "Связь", 500, date(2026, time.September, 3))

	r, err := (&Service{DB: db}).Expenses(context.Background(), c.ID, "")
	if err != nil {
		t.Fatalf("Expenses: %v", err)
	}
	if *r.TotalKopecks != 500 || r.Comparison.TotalKopecks != 0 || r.Comparison.ChangeKopecks != 500 ||
		r.Comparison.ChangeBps != nil {
		t.Errorf("итоги: %d против %d, изменение %d, bps %v — процент к нулю не определён",
			*r.TotalKopecks, r.Comparison.TotalKopecks, r.Comparison.ChangeKopecks, r.Comparison.ChangeBps)
	}
	if r.Categories[0].ChangeBps != nil || r.Categories[0].ShareBps != 10_000 {
		t.Errorf("категория: %+v", r.Categories[0])
	}
}

// ---- неизвестный as_of, неверный период, пустые состояния ----------------

// Расходы есть, снимков остатка нет: период не определить — «неизвестно»,
// а не «расходов не было».
func TestExpensesWithoutAsOf(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	expense(t, db, c.ID, "Аренда", 100, date(2026, time.September, 1))

	r, err := (&Service{DB: db}).Expenses(context.Background(), c.ID, "")
	if err != nil {
		t.Fatalf("Expenses: %v", err)
	}
	if r.AsOf != nil || r.Period != nil || r.TotalKopecks != nil || r.Comparison != nil ||
		r.Categories == nil || len(r.Categories) != 0 {
		t.Fatalf("при неизвестном as_of всё должно быть nil, категории — []: %+v", r)
	}
	raw, _ := json.Marshal(r)
	for _, want := range []string{`"as_of":null`, `"period":null`, `"total_kopecks":null`, `"comparison":null`, `"categories":[]`} {
		if !strings.Contains(string(raw), want) {
			t.Errorf("в JSON нет %s: %s", want, raw)
		}
	}
}

func TestExpensesInvalidPeriod(t *testing.T) {
	db := testutil.NewDB(t)
	withData := testutil.CreateClient(t, db, "С данными", "Сфера")
	snapshot(t, db, withData.ID, date(2026, time.September, 29), 1_000)
	withoutData := testutil.CreateClient(t, db, "Без данных", "Сфера")
	svc := &Service{DB: db}

	for _, raw := range []string{"garbage", "2026-9", "2026-10", "last-month", " this_month"} {
		t.Run(raw, func(t *testing.T) {
			if _, err := svc.Expenses(context.Background(), withData.ID, raw); !errors.Is(err, ErrInvalidPeriod) {
				t.Errorf("с данными: period=%q: ожидалась ErrInvalidPeriod, получено %v", raw, err)
			}
		})
	}
	// Неверный формат — ошибка клиента и без данных, а не «пустой отчёт».
	if _, err := svc.Expenses(context.Background(), withoutData.ID, "garbage"); !errors.Is(err, ErrInvalidPeriod) {
		t.Errorf("без данных: ожидалась ErrInvalidPeriod, получено %v", err)
	}
}

func TestExpensesEmptyWithSnapshots(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)

	r, err := (&Service{DB: db}).Expenses(context.Background(), c.ID, "")
	if err != nil {
		t.Fatalf("Expenses: %v", err)
	}
	if r.AsOf == nil || r.TotalKopecks == nil || *r.TotalKopecks != 0 || r.Categories == nil || len(r.Categories) != 0 ||
		r.Comparison == nil || r.Comparison.TotalKopecks != 0 || r.Comparison.ChangeBps != nil {
		t.Fatalf("расходов нет, но период известен: %+v", r)
	}
}

func TestExpensesIgnoreOtherClients(t *testing.T) {
	db, demoID, ds := seedDemo(t)
	svc := &Service{DB: db}

	other := testutil.CreateClient(t, db, "Другой клиент", "Другая сфера")
	snapshot(t, db, other.ID, date(2026, time.September, 29), 1_000)
	expense(t, db, other.ID, "Чужая категория", 999_999, date(2026, time.September, 10))

	r, err := svc.Expenses(context.Background(), demoID, "")
	if err != nil {
		t.Fatalf("Expenses: %v", err)
	}
	cur, prev := mustPeriods(t, "this_month", demodata.AnchorToday)
	assertAgainstDataset(t, r, ds, cur, prev)
	for _, c := range r.Categories {
		if c.Category == "Чужая категория" {
			t.Fatal("в отчёте демо-клиента чужая категория")
		}
	}

	got, err := svc.Expenses(context.Background(), other.ID, "")
	if err != nil {
		t.Fatalf("Expenses другого клиента: %v", err)
	}
	if *got.TotalKopecks != 999_999 || len(got.Categories) != 1 || got.Categories[0].ShareBps != 10_000 {
		t.Fatalf("отчёт другого клиента: %+v", got)
	}
}
