package reports

import (
	"context"
	"encoding/json"
	"errors"
	"math"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func incomeRow(t *testing.T, db *gorm.DB, clientID uuid.UUID, amount int64, d time.Time) {
	t.Helper()
	err := db.Create(&models.Income{
		ClientID: clientID, Category: "Выручка", AmountKopecks: amount, Date: d,
	}).Error
	if err != nil {
		t.Fatalf("доход: %v", err)
	}
}

// ---- ratioBps отдельно от отчёта ------------------------------------------

func equalIntPtr(a, b *int) bool {
	if a == nil || b == nil {
		return a == nil && b == nil
	}
	return *a == *b
}

// Маржа при убытке: profit/income с ОТРИЦАТЕЛЬНЫМ числителем и ПОЛОЖИТЕЛЬНЫМ
// знаменателем. В changeBps/TestChangeBpsTable числитель и знаменатель
// менялись вместе (или знаменатель был положительным у положительного
// изменения); здесь знаки разведены.
func TestRatioBpsNegativeNumeratorPositiveDenominator(t *testing.T) {
	cases := []struct {
		name     string
		num, den int64
		want     int
	}{
		{"январь 2026: убыток 214 000 при доходах 1 600 000 — ровно −1337,5", -21_400_000, 160_000_000, -1338},
		{"убыток равен доходам", -100, 100, -10_000},
		{"убыток вдвое больше доходов", -200, 100, -20_000},
		{"убыток 1 к 2", -1, 2, -5000},
		{"убыток 1 к 3: округление к нулю", -1, 3, -3333},
		{"убыток 2 к 3: округление от нуля", -2, 3, -6667},
		{"малый убыток: меньше половины", -1, 33, -303},
		{"малый убыток: ровно половина −312,5", -1, 32, -313},
		{"малый убыток: ровно половина −937,5", -3, 32, -938},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got := ratioBps(tc.num, tc.den)
			if got == nil || *got != tc.want {
				t.Fatalf("ratioBps(%d, %d) = %v, ожидалось %d", tc.num, tc.den, got, tc.want)
			}
		})
	}
}

// Для любого положительного знаменателя убыток и такая же прибыль дают
// зеркальные результаты, а знак результата — знак числителя, в том числе когда
// |числитель| больше знаменателя (убыток больше доходов).
func TestRatioBpsLossMirrorsProfit(t *testing.T) {
	for den := int64(1); den <= 200; den++ {
		for num := int64(1); num <= 400; num++ {
			profit, loss := ratioBps(num, den), ratioBps(-num, den)
			if profit == nil || loss == nil || *loss != -*profit {
				t.Fatalf("ratioBps(%d, %d) = %v, ratioBps(%d, %d) = %v: должны быть зеркальны",
					num, den, profit, -num, den, loss)
			}
			if *loss >= 0 {
				t.Fatalf("ratioBps(%d, %d) = %d: убыток при положительных доходах должен давать отрицательную маржу",
					-num, den, *loss)
			}
			// Обе величины отрицательны — отношение положительно и равно прибыльному.
			if both := ratioBps(-num, -den); both == nil || *both != *profit {
				t.Fatalf("ratioBps(%d, %d) = %v, ожидалось %d", -num, -den, both, *profit)
			}
		}
	}
}

// Ровно на половине базисного пункта: знаменатель 32 даёт .5 при каждом
// нечётном числителе (n·10000/32 = n·312,5). Округление идёт ОТ нуля, в
// обе стороны; эталон — math.Round, который округляет половины так же.
func TestRatioBpsExactlyHalfRoundsAwayFromZero(t *testing.T) {
	for n := int64(1); n <= 99; n += 2 {
		exact := float64(n) * 10_000 / 32 // всегда ровно ...,5
		if exact-math.Floor(exact) != 0.5 {
			t.Fatalf("тест неверно подобран: %d·10000/32 = %v — не половина", n, exact)
		}
		for _, sign := range []int64{1, -1} {
			got := ratioBps(sign*n, 32)
			want := int(math.Round(float64(sign) * exact))
			if got == nil || *got != want {
				t.Fatalf("ratioBps(%d, 32) = %v, ожидалось %d (половина от нуля)", sign*n, got, want)
			}
		}
	}
	// Конкретные значения — чтобы смысл теста читался без вычислений.
	for _, tc := range []struct {
		num, den int64
		want     int
	}{{1, 32, 313}, {-1, 32, -313}, {3, 32, 938}, {-3, 32, -938}, {5, 32, 1563}, {-5, 32, -1563}} {
		if got := ratioBps(tc.num, tc.den); got == nil || *got != tc.want {
			t.Errorf("ratioBps(%d, %d) = %v, ожидалось %d", tc.num, tc.den, got, tc.want)
		}
	}
}

func TestRatioBpsEdgeCases(t *testing.T) {
	for _, num := range []int64{5, -5, 0} {
		if got := ratioBps(num, 0); got != nil {
			t.Errorf("ratioBps(%d, 0) = %d, ожидалось nil: знаменатель 0", num, *got)
		}
	}
	if got := ratioBps(0, 7); got == nil || *got != 0 {
		t.Errorf("ratioBps(0, 7) = %v, ожидался указатель на 0, а не nil", got)
	}
	// Отрицательный знаменатель переворачивает знак отношения.
	if got := ratioBps(1, -2); got == nil || *got != -5000 {
		t.Errorf("ratioBps(1, -2) = %v, ожидалось -5000", got)
	}
	if got := ratioBps(-1, -2); got == nil || *got != 5000 {
		t.Errorf("ratioBps(-1, -2) = %v, ожидалось 5000", got)
	}
}

// ---- вспомогательное: независимый расчёт из датасета ---------------------

// datasetSums считает доходы и расходы в [from, to] прямо по строкам
// датасета, не через SQL.
func datasetSums(ds demodata.Dataset, from, to time.Time) (income, expense int64) {
	for _, r := range ds.Incomes {
		if d := day(r.Date); !d.Before(from) && !d.After(to) {
			income += r.AmountKopecks
		}
	}
	for _, r := range ds.Expenses {
		if d := day(r.Date); !d.Before(from) && !d.After(to) {
			expense += r.AmountKopecks
		}
	}
	return income, expense
}

// wantMargin — эталон маржи: nil при нулевых доходах, иначе округление
// половин от нуля через math.Round (не через ratioBps).
func wantMargin(profit, income int64) *int {
	if income == 0 {
		return nil
	}
	v := roundHalfAway(profit*10_000, income)
	return &v
}

func wantChangeBps(change, previousProfit int64) *int {
	if previousProfit == 0 {
		return nil
	}
	base := previousProfit
	if base < 0 {
		base = -base
	}
	v := roundHalfAway(change*10_000, base)
	return &v
}

// assertProfitAgainstDataset сверяет заголовок отчёта и сравнение с
// независимым расчётом из датасета.
func assertProfitAgainstDataset(t *testing.T, got ProfitReport, ds demodata.Dataset, cur, prev Period) {
	t.Helper()

	income, expense := datasetSums(ds, cur.From, cur.To)
	prevIncome, prevExpense := datasetSums(ds, prev.From, prev.To)
	profit, prevProfit := income-expense, prevIncome-prevExpense

	if got.IncomeKopecks == nil || *got.IncomeKopecks != income ||
		got.ExpenseKopecks == nil || *got.ExpenseKopecks != expense ||
		got.ProfitKopecks == nil || *got.ProfitKopecks != profit {
		t.Errorf("период: доходы %v / расходы %v / прибыль %v, по датасету %d / %d / %d",
			got.IncomeKopecks, got.ExpenseKopecks, got.ProfitKopecks, income, expense, profit)
	}
	if want := wantMargin(profit, income); !equalIntPtr(got.MarginBps, want) {
		t.Errorf("маржа %v, по датасету %v", got.MarginBps, want)
	}

	c := got.Comparison
	if c == nil {
		t.Fatal("сравнения нет")
	}
	if c.IncomeKopecks != prevIncome || c.ExpenseKopecks != prevExpense || c.ProfitKopecks != prevProfit {
		t.Errorf("сравнение: %d / %d / %d, по датасету %d / %d / %d",
			c.IncomeKopecks, c.ExpenseKopecks, c.ProfitKopecks, prevIncome, prevExpense, prevProfit)
	}
	if want := wantMargin(prevProfit, prevIncome); !equalIntPtr(c.MarginBps, want) {
		t.Errorf("маржа сравнения %v, по датасету %v", c.MarginBps, want)
	}
	change := profit - prevProfit
	if c.ProfitChangeKopecks != change {
		t.Errorf("изменение прибыли %d, по датасету %d", c.ProfitChangeKopecks, change)
	}
	if want := wantChangeBps(change, prevProfit); !equalIntPtr(c.ProfitChangeBps, want) {
		t.Errorf("изменение прибыли в б. п. %v, по датасету %v", c.ProfitChangeBps, want)
	}
}

// assertSeriesAgainstDataset сверяет ряд месяцев с датасетом И с датой
// первого снимка остатка: месяц целиком до неё — nil во всех суммах, месяц с
// первым снимком и все после — суммы по датасету. Ряд строится независимо, по
// MonthsEndingAt.
func assertSeriesAgainstDataset(t *testing.T, got []ProfitMonth, ds demodata.Dataset, end Period, asOf time.Time) {
	t.Helper()

	months := MonthsEndingAt(end, asOf, profitSeriesMonths)
	firstSnapshot := day(ds.Balances[0].Date)
	if len(got) != len(months) {
		t.Fatalf("в ряду %d точек, ожидалось %d", len(got), len(months))
	}
	for i, m := range months {
		p := got[i]
		if p.Key != m.Key || p.Partial != m.Partial {
			t.Errorf("точка %d: %s partial=%v, ожидалось %s partial=%v", i, p.Key, p.Partial, m.Key, m.Partial)
		}
		if m.To.Before(firstSnapshot) {
			if p.IncomeKopecks != nil || p.ExpenseKopecks != nil || p.ProfitKopecks != nil || p.MarginBps != nil {
				t.Errorf("%s: месяц целиком до первого снимка (%v), все суммы должны быть nil: %+v",
					m.Key, firstSnapshot.Format("2006-01-02"), p)
			}
			continue
		}
		income, expense := datasetSums(ds, m.From, m.To)
		profit := income - expense
		if p.IncomeKopecks == nil || *p.IncomeKopecks != income ||
			p.ExpenseKopecks == nil || *p.ExpenseKopecks != expense ||
			p.ProfitKopecks == nil || *p.ProfitKopecks != profit {
			t.Errorf("%s: %v / %v / %v, по датасету %d / %d / %d",
				m.Key, p.IncomeKopecks, p.ExpenseKopecks, p.ProfitKopecks, income, expense, profit)
		}
		if want := wantMargin(profit, income); !equalIntPtr(p.MarginBps, want) {
			t.Errorf("%s: маржа %v, по датасету %v", m.Key, p.MarginBps, want)
		}
	}
}

// ---- отчёт на демо-датасете -------------------------------------------

// Текущий месяц на 29.09: срез 1–29 сентября против среза 1–29 августа.
// Опорные значения: доходы 2 500 000 ₽, прибыль 258 414 ₽, маржа 1034 б. п.
// Ряд апрель–сентябрь — сценарий плавного падения прибыли.
func TestProfitDemoDatasetThisMonth(t *testing.T) {
	db, clientID, ds := seedDemo(t)

	r, err := (&Service{DB: db}).Profit(context.Background(), clientID, "")
	if err != nil {
		t.Fatalf("Profit: %v", err)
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
	assertProfitAgainstDataset(t, r, ds, cur, prev)
	assertSeriesAgainstDataset(t, r.Months, ds, cur, demodata.AnchorToday)

	if *r.IncomeKopecks != 250_000_000 || *r.ProfitKopecks != 25_841_400 ||
		r.MarginBps == nil || *r.MarginBps != 1034 {
		t.Errorf("опорные значения: доходы %d, прибыль %d, маржа %v; ожидалось 2 500 000 ₽, 258 414 ₽, 1034 б. п.",
			*r.IncomeKopecks, *r.ProfitKopecks, r.MarginBps)
	}

	// Ряд апрель–сентябрь: прибыль строго убывает, последняя точка — partial.
	wantProfits := []int64{43_229_000, 40_396_400, 38_831_800, 36_134_800, 34_304_800, 25_841_400}
	wantKeys := []string{"2026-04", "2026-05", "2026-06", "2026-07", "2026-08", "2026-09"}
	if len(r.Months) != len(wantKeys) {
		t.Fatalf("в ряду %d точек, ожидалось %d", len(r.Months), len(wantKeys))
	}
	for i, p := range r.Months {
		if p.Key != wantKeys[i] || p.ProfitKopecks == nil || *p.ProfitKopecks != wantProfits[i] {
			t.Errorf("точка %d: %s прибыль %v, ожидалось %s %d", i, p.Key, p.ProfitKopecks, wantKeys[i], wantProfits[i])
		}
		if wantPartial := i == len(r.Months)-1; p.Partial != wantPartial {
			t.Errorf("%s: partial=%v, ожидалось %v", p.Key, p.Partial, wantPartial)
		}
		if i > 0 && *p.ProfitKopecks >= *r.Months[i-1].ProfitKopecks {
			t.Errorf("прибыль %s (%d) не ниже предыдущего месяца (%d)", p.Key, *p.ProfitKopecks, *r.Months[i-1].ProfitKopecks)
		}
	}

	// Тот же результат по явному периоду.
	explicit, err := (&Service{DB: db}).Profit(context.Background(), clientID, "this_month")
	if err != nil {
		t.Fatalf("Profit(this_month): %v", err)
	}
	if rawExplicit, _ := json.Marshal(explicit); string(rawExplicit) != string(raw) {
		t.Error("пустой period и this_month дали разные отчёты")
	}
}

// Август целиком: доходы 2 502 000 ₽, прибыль 343 048 ₽, маржа 1371 б. п.
// Ряд заканчивается на августе, не на текущем месяце, и без partial.
func TestProfitLastMonthAugust(t *testing.T) {
	db, clientID, ds := seedDemo(t)

	r, err := (&Service{DB: db}).Profit(context.Background(), clientID, "last_month")
	if err != nil {
		t.Fatalf("Profit: %v", err)
	}

	if r.Period.Key != "2026-08" || r.Period.Partial || r.Comparison.Period.Key != "2026-07" {
		t.Fatalf("периоды: %+v / %+v", r.Period, r.Comparison.Period)
	}
	cur, prev := mustPeriods(t, "last_month", demodata.AnchorToday)
	assertProfitAgainstDataset(t, r, ds, cur, prev)
	assertSeriesAgainstDataset(t, r.Months, ds, cur, demodata.AnchorToday)

	if *r.IncomeKopecks != 250_200_000 || *r.ProfitKopecks != 34_304_800 ||
		r.MarginBps == nil || *r.MarginBps != 1371 {
		t.Errorf("опорные значения: доходы %d, прибыль %d, маржа %v; ожидалось 2 502 000 ₽, 343 048 ₽, 1371 б. п.",
			*r.IncomeKopecks, *r.ProfitKopecks, r.MarginBps)
	}
	if first, last := r.Months[0], r.Months[len(r.Months)-1]; first.Key != "2026-03" || last.Key != "2026-08" {
		t.Errorf("ряд %s…%s, ожидалось 2026-03…2026-08", first.Key, last.Key)
	}
	for _, p := range r.Months {
		if p.Partial {
			t.Errorf("%s: partial=true, а ряд заканчивается на завершённом месяце", p.Key)
		}
	}
}

// Сезонный провал: январь 2026 — убыток (1 600 000 − 1 814 000 = −214 000 ₽),
// маржа −1337,5 б. п. — ровно половина, округляемая от нуля до −1338.
func TestProfitJanuary2026Loss(t *testing.T) {
	db, clientID, ds := seedDemo(t)

	r, err := (&Service{DB: db}).Profit(context.Background(), clientID, "2026-01")
	if err != nil {
		t.Fatalf("Profit: %v", err)
	}

	cur, prev := mustPeriods(t, "2026-01", demodata.AnchorToday)
	assertProfitAgainstDataset(t, r, ds, cur, prev)
	assertSeriesAgainstDataset(t, r.Months, ds, cur, demodata.AnchorToday)

	if *r.IncomeKopecks != 160_000_000 || *r.ExpenseKopecks != 181_400_000 || *r.ProfitKopecks != -21_400_000 {
		t.Errorf("январь: доходы %d, расходы %d, прибыль %d; ожидалось 1 600 000 / 1 814 000 / −214 000 ₽",
			*r.IncomeKopecks, *r.ExpenseKopecks, *r.ProfitKopecks)
	}
	if r.MarginBps == nil || *r.MarginBps != -1338 {
		t.Errorf("маржа %v, ожидалось −1338 (−1337,5 округляется от нуля)", r.MarginBps)
	}
	// Прошлый период (декабрь) прибыльный, поэтому изменение прибыли
	// отрицательно, а база для процента — модуль декабрьской прибыли.
	if r.Comparison.ProfitKopecks <= 0 || r.Comparison.ProfitChangeKopecks >= 0 ||
		r.Comparison.ProfitChangeBps == nil || *r.Comparison.ProfitChangeBps >= 0 {
		t.Errorf("сравнение: %+v, ожидалась положительная декабрьская прибыль и отрицательное изменение", r.Comparison)
	}
}

// Месяцы и первый снимок остатка на демо-датасете: первый снимок — 1 декабря
// 2024. Ряд, заканчивающийся декабрём 2024 (июль–декабрь), даёт nil для июля–
// ноября (целиком до первого снимка) и суммы по датасету для декабря — месяца
// с первым снимком.
func TestProfitSeriesBeforeFirstSnapshotOnDemoDataset(t *testing.T) {
	db, clientID, ds := seedDemo(t)

	r, err := (&Service{DB: db}).Profit(context.Background(), clientID, "2024-12")
	if err != nil {
		t.Fatalf("Profit: %v", err)
	}

	if first := day(ds.Balances[0].Date); !first.Equal(demodata.StartDate) || first.Day() != 1 {
		t.Fatalf("первый снимок %v: тест рассчитан на 1 декабря 2024", first)
	}
	end, _ := mustPeriods(t, "2024-12", demodata.AnchorToday)
	assertSeriesAgainstDataset(t, r.Months, ds, end, demodata.AnchorToday)

	if len(r.Months) != 6 {
		t.Fatalf("в ряду %d точек, ожидалось 6", len(r.Months))
	}
	for i := 0; i < 5; i++ {
		if p := r.Months[i]; p.ProfitKopecks != nil || p.IncomeKopecks != nil {
			t.Errorf("%s: до первого снимка суммы должны быть nil: %+v", p.Key, p)
		}
	}
	dec := r.Months[5]
	if dec.Key != "2024-12" || dec.ProfitKopecks == nil || dec.IncomeKopecks == nil || *dec.IncomeKopecks != 260_000_000 {
		t.Errorf("декабрь 2024 (месяц с первым снимком): %+v, ожидались суммы, доходы 2 600 000 ₽", dec)
	}

	raw, _ := json.Marshal(r)
	if !strings.Contains(string(raw), `"profit_kopecks":null`) {
		t.Errorf("в JSON нет \"profit_kopecks\":null для месяцев без данных: %s", raw)
	}
}

// Граница «месяц с первым снимком» на синтетике. Месяц, в который попал
// первый снимок, считается ЦЕЛИКОМ (с операциями до самого снимка); месяц,
// закончившийся до него, — nil, даже если в нём есть операции. Граница
// проверена с обеих сторон: первый снимок 31 августа (последний день месяца)
// и 1 сентября.
func TestProfitFirstSnapshotMonthBoundary(t *testing.T) {
	cases := []struct {
		name          string
		firstSnapshot time.Time
		augustHasData bool
	}{
		{"первый снимок 31 августа: август — месяц с первым снимком", date(2026, time.August, 31), true},
		{"первый снимок 1 сентября: август целиком до него", date(2026, time.September, 1), false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			db := testutil.NewDB(t)
			c := testutil.CreateClient(t, db, "Клиент", "Сфера")
			snapshot(t, db, c.ID, tc.firstSnapshot, 1_000)
			snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
			incomeRow(t, db, c.ID, 1000, date(2026, time.August, 20))
			expense(t, db, c.ID, "Прочее", 400, date(2026, time.August, 20))
			incomeRow(t, db, c.ID, 500, date(2026, time.September, 5))
			expense(t, db, c.ID, "Прочее", 100, date(2026, time.September, 5))
			incomeRow(t, db, c.ID, 300, date(2026, time.September, 20))
			expense(t, db, c.ID, "Прочее", 50, date(2026, time.September, 20))

			r, err := (&Service{DB: db}).Profit(context.Background(), c.ID, "")
			if err != nil {
				t.Fatalf("Profit: %v", err)
			}

			byKey := map[string]ProfitMonth{}
			for _, p := range r.Months {
				byKey[p.Key] = p
			}
			// Месяцы до августа — целиком до первого снимка в обоих случаях.
			for _, key := range []string{"2026-04", "2026-05", "2026-06", "2026-07"} {
				if p := byKey[key]; p.ProfitKopecks != nil {
					t.Errorf("%s: должен быть nil, получено %+v", key, p)
				}
			}
			aug := byKey["2026-08"]
			switch {
			case tc.augustHasData && (aug.ProfitKopecks == nil || *aug.ProfitKopecks != 600 || *aug.IncomeKopecks != 1000):
				t.Errorf("август: %+v, ожидались суммы 1000 / 400 / 600", aug)
			case !tc.augustHasData && (aug.ProfitKopecks != nil || aug.IncomeKopecks != nil || aug.ExpenseKopecks != nil):
				t.Errorf("август: целиком до первого снимка, суммы должны быть nil, хотя операции есть: %+v", aug)
			}
			sep := byKey["2026-09"]
			if sep.ProfitKopecks == nil || *sep.IncomeKopecks != 800 || *sep.ExpenseKopecks != 150 || *sep.ProfitKopecks != 650 || !sep.Partial {
				t.Errorf("сентябрь: %+v, ожидалось 800 / 150 / 650 и partial", sep)
			}
		})
	}
}

// ---- изменение прибыли: знак относительно модуля прошлой прибыли --------

func TestProfitChangeUsesAbsoluteValueOfPreviousProfit(t *testing.T) {
	cases := []struct {
		name                           string
		augIncome, augExpense          int64
		sepIncome, sepExpense          int64
		wantProfit, wantPrev, wantDiff int64
		wantBps                        *int
	}{
		// −200 → −100: убыток сократился, это улучшение: +100 / |−200| = +5000.
		{"убыток сократился", 100, 300, 100, 200, -100, -200, 100, bps(5000)},
		// +100 → −100: прибыль стала убытком: −200 / |100| = −20000.
		{"прибыль стала убытком", 300, 200, 100, 200, -100, 100, -200, bps(-20_000)},
		// −100 → −300: убыток вырос: −200 / |−100| = −20000.
		{"убыток вырос", 100, 200, 100, 400, -300, -100, -200, bps(-20_000)},
		// 0 → +50: база нулевая — процент не определён.
		{"прошлая прибыль равна нулю", 200, 200, 100, 50, 50, 0, 50, nil},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			db := testutil.NewDB(t)
			c := testutil.CreateClient(t, db, "Клиент", "Сфера")
			snapshot(t, db, c.ID, date(2026, time.August, 1), 1_000)
			snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
			incomeRow(t, db, c.ID, tc.augIncome, date(2026, time.August, 5))
			expense(t, db, c.ID, "Прочее", tc.augExpense, date(2026, time.August, 5))
			incomeRow(t, db, c.ID, tc.sepIncome, date(2026, time.September, 5))
			expense(t, db, c.ID, "Прочее", tc.sepExpense, date(2026, time.September, 5))

			r, err := (&Service{DB: db}).Profit(context.Background(), c.ID, "this_month")
			if err != nil {
				t.Fatalf("Profit: %v", err)
			}

			if *r.ProfitKopecks != tc.wantProfit || r.Comparison.ProfitKopecks != tc.wantPrev ||
				r.Comparison.ProfitChangeKopecks != tc.wantDiff {
				t.Fatalf("прибыль %d, прошлая %d, изменение %d; ожидалось %d / %d / %d",
					*r.ProfitKopecks, r.Comparison.ProfitKopecks, r.Comparison.ProfitChangeKopecks,
					tc.wantProfit, tc.wantPrev, tc.wantDiff)
			}
			if !equalIntPtr(r.Comparison.ProfitChangeBps, tc.wantBps) {
				t.Errorf("profit_change_bps = %v, ожидалось %v", r.Comparison.ProfitChangeBps, tc.wantBps)
			}
		})
	}
}

// Убыток при положительных доходах даёт отрицательную маржу в самом отчёте.
func TestProfitNegativeMargin(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
	incomeRow(t, db, c.ID, 160, date(2026, time.September, 5))
	expense(t, db, c.ID, "Прочее", 181, date(2026, time.September, 6))

	r, err := (&Service{DB: db}).Profit(context.Background(), c.ID, "this_month")
	if err != nil {
		t.Fatalf("Profit: %v", err)
	}
	// −21 / 160 = −1312,5 б. п. — снова ровно половина: −1313.
	if *r.ProfitKopecks != -21 || r.MarginBps == nil || *r.MarginBps != -1313 {
		t.Fatalf("прибыль %d, маржа %v; ожидалось −21 и −1313", *r.ProfitKopecks, r.MarginBps)
	}
}

// ---- неизвестное, пустое и неверное -----------------------------------------

// Доходов нет: прибыль равна минус расходам, маржа не определена (nil), а не 0
// и не ошибка.
func TestProfitNoIncome(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
	expense(t, db, c.ID, "Аренда", 300, date(2026, time.September, 1))

	r, err := (&Service{DB: db}).Profit(context.Background(), c.ID, "")
	if err != nil {
		t.Fatalf("Profit: %v", err)
	}
	if r.IncomeKopecks == nil || *r.IncomeKopecks != 0 || *r.ExpenseKopecks != 300 || *r.ProfitKopecks != -300 {
		t.Fatalf("доходы %v, расходы %v, прибыль %v; ожидалось 0 / 300 / −300",
			r.IncomeKopecks, r.ExpenseKopecks, r.ProfitKopecks)
	}
	if r.MarginBps != nil {
		t.Errorf("маржа %d, ожидалось nil: доходов нет", *r.MarginBps)
	}
	raw, _ := json.Marshal(r)
	if !strings.Contains(string(raw), `"margin_bps":null`) {
		t.Errorf("в JSON нет \"margin_bps\":null: %s", raw)
	}
}

// Операции есть, снимков остатка нет: период не определить — «неизвестно»,
// а не «прибыль 0».
func TestProfitWithoutAsOf(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	incomeRow(t, db, c.ID, 500, date(2026, time.September, 1))
	expense(t, db, c.ID, "Аренда", 100, date(2026, time.September, 1))

	r, err := (&Service{DB: db}).Profit(context.Background(), c.ID, "")
	if err != nil {
		t.Fatalf("Profit: %v", err)
	}
	if r.AsOf != nil || r.Period != nil || r.IncomeKopecks != nil || r.ExpenseKopecks != nil ||
		r.ProfitKopecks != nil || r.MarginBps != nil || r.Comparison != nil ||
		r.Months == nil || len(r.Months) != 0 {
		t.Fatalf("при неизвестном as_of всё должно быть nil, months — []: %+v", r)
	}
	raw, _ := json.Marshal(r)
	for _, want := range []string{`"as_of":null`, `"period":null`, `"profit_kopecks":null`, `"comparison":null`, `"months":[]`} {
		if !strings.Contains(string(raw), want) {
			t.Errorf("в JSON нет %s: %s", want, raw)
		}
	}
}

func TestProfitInvalidPeriod(t *testing.T) {
	db := testutil.NewDB(t)
	withData := testutil.CreateClient(t, db, "С данными", "Сфера")
	snapshot(t, db, withData.ID, date(2026, time.September, 29), 1_000)
	withoutData := testutil.CreateClient(t, db, "Без данных", "Сфера")
	svc := &Service{DB: db}

	for _, raw := range []string{"garbage", "2026-9", "2026-10", "last-month", " this_month"} {
		t.Run(raw, func(t *testing.T) {
			if _, err := svc.Profit(context.Background(), withData.ID, raw); !errors.Is(err, ErrInvalidPeriod) {
				t.Errorf("с данными: period=%q: ожидалась ErrInvalidPeriod, получено %v", raw, err)
			}
		})
	}
	if _, err := svc.Profit(context.Background(), withoutData.ID, "garbage"); !errors.Is(err, ErrInvalidPeriod) {
		t.Errorf("без данных: ожидалась ErrInvalidPeriod, получено %v", err)
	}
}

// Снимок есть, операций нет: период известен, суммы — нули (а не nil), маржа
// и процент изменения не определены. Месяцы целиком до первого снимка в ряду
// — nil, месяц первого снимка — нули.
func TestProfitEmptyWithSnapshots(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)

	r, err := (&Service{DB: db}).Profit(context.Background(), c.ID, "")
	if err != nil {
		t.Fatalf("Profit: %v", err)
	}
	if r.AsOf == nil || r.IncomeKopecks == nil || *r.IncomeKopecks != 0 || *r.ExpenseKopecks != 0 ||
		*r.ProfitKopecks != 0 || r.MarginBps != nil {
		t.Fatalf("операций нет, но период известен: %+v", r)
	}
	if c := r.Comparison; c == nil || c.ProfitKopecks != 0 || c.MarginBps != nil || c.ProfitChangeBps != nil {
		t.Errorf("сравнение: %+v", c)
	}
	if len(r.Months) != 6 {
		t.Fatalf("в ряду %d точек, ожидалось 6", len(r.Months))
	}
	for _, p := range r.Months[:5] {
		if p.ProfitKopecks != nil {
			t.Errorf("%s: целиком до первого снимка, ожидался nil: %+v", p.Key, p)
		}
	}
	if sep := r.Months[5]; sep.Key != "2026-09" || sep.ProfitKopecks == nil || *sep.ProfitKopecks != 0 ||
		sep.IncomeKopecks == nil || sep.MarginBps != nil {
		t.Errorf("сентябрь (месяц первого снимка): %+v, ожидались нули и nil-маржа", sep)
	}
}

func TestProfitIgnoreOtherClients(t *testing.T) {
	db, demoID, ds := seedDemo(t)
	svc := &Service{DB: db}

	other := testutil.CreateClient(t, db, "Другой клиент", "Другая сфера")
	snapshot(t, db, other.ID, date(2026, time.September, 29), 1_000)
	incomeRow(t, db, other.ID, 999_999, date(2026, time.September, 10))
	expense(t, db, other.ID, "Чужая категория", 111, date(2026, time.September, 10))

	r, err := svc.Profit(context.Background(), demoID, "")
	if err != nil {
		t.Fatalf("Profit: %v", err)
	}
	cur, prev := mustPeriods(t, "this_month", demodata.AnchorToday)
	assertProfitAgainstDataset(t, r, ds, cur, prev)
	assertSeriesAgainstDataset(t, r.Months, ds, cur, demodata.AnchorToday)

	got, err := svc.Profit(context.Background(), other.ID, "")
	if err != nil {
		t.Fatalf("Profit другого клиента: %v", err)
	}
	if *got.IncomeKopecks != 999_999 || *got.ExpenseKopecks != 111 || *got.ProfitKopecks != 999_888 {
		t.Fatalf("отчёт другого клиента: %v / %v / %v", got.IncomeKopecks, got.ExpenseKopecks, got.ProfitKopecks)
	}
}
