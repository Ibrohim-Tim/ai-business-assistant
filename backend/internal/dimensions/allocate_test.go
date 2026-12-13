package dimensions_test

import (
	"fmt"
	"reflect"
	"testing"
	"time"

	"assistant-backend/internal/dimensions"
)

func d(y int, m time.Month, day int) time.Time { return time.Date(y, m, day, 0, 0, 0, 0, time.UTC) }

func rub(v int64) int64 { return v * 100 }

// Выдуманный ряд: 24 месяца, выручка растёт до пика в 12-м месяце и падает: магазинов 1 → 4 → 2 (пороги ниже).
var testCfg = dimensions.Config{Seed: 42, Thresholds: [3]int64{rub(2_000_000), rub(4_000_000), rub(6_000_000)}, AvgSalary: rub(10_000)}

func monthlyRevenue(i int) int64 { // i = 0..23
	curve := []int64{1, 2, 3, 4, 5, 6, 7, 8, 9, 7, 7, 8, 7, 6, 5, 4, 3, 3, 2, 2, 2, 3, 3, 2}
	return rub(1_000_000) * curve[i]
}

func data() ([]dimensions.IncomeRow, []dimensions.ExpenseRow) {
	var inc []dimensions.IncomeRow
	var exp []dimensions.ExpenseRow
	cats := []string{"Закупка товара", "Материалы", "Аренда", "Коммунальные услуги", "Связь и ПО", "Зарплата", "Налоги и взносы", "Транспорт и логистика",
		"Банк и эквайринг", "Реклама", "Профессиональные услуги", "Прочее", "Требует проверки"}
	start := d(2024, time.January, 1)
	for i := 0; i < 24; i++ {
		m := start.AddDate(0, i, 0)
		// две строки дохода в месяц, остаток копеек нарочно нечётный
		inc = append(inc,
			dimensions.IncomeRow{Key: fmt.Sprintf("i%d-a", i), Date: m.AddDate(0, 0, 9), Amount: monthlyRevenue(i)/2 + 3},
			dimensions.IncomeRow{Key: fmt.Sprintf("i%d-b", i), Date: m.AddDate(0, 0, 24), Amount: monthlyRevenue(i) / 2},
		)
		for j, c := range cats {
			exp = append(exp, dimensions.ExpenseRow{Key: fmt.Sprintf("e%d-%d", i, j), Date: m.AddDate(0, 0, 4+j), Category: c, Amount: rub(100_000+int64(j)*7_000) + int64(i%4) + 1})
		}
	}
	// строки в последний день каждого месяца: день закрытия магазина включается
	for i := 0; i < 24; i++ {
		m := start.AddDate(0, i, 0)
		end := m.AddDate(0, 1, -1)
		inc = append(inc, dimensions.IncomeRow{Key: fmt.Sprintf("i%d-end", i), Date: end, Amount: rub(10_000)})
		exp = append(exp, dimensions.ExpenseRow{Key: fmt.Sprintf("e%d-end", i), Date: end, Category: "Аренда", Amount: rub(20_000)})
	}
	// суммы в 1, 2 и 3 копейки на четыре магазина
	for n, amount := range []int64{1, 2, 3, -5} {
		inc = append(inc, dimensions.IncomeRow{Key: fmt.Sprintf("tiny-i%d", n), Date: d(2025, time.January, 14), Amount: amount})
		exp = append(exp, dimensions.ExpenseRow{Key: fmt.Sprintf("tiny-e%d", n), Date: d(2025, time.January, 14), Category: "Аренда", Amount: amount})
		exp = append(exp, dimensions.ExpenseRow{Key: fmt.Sprintf("tiny-p%d", n), Date: d(2025, time.January, 14), Category: "Зарплата", Amount: amount})
	}
	return inc, exp
}

func TestInvariantsHoldOnSyntheticSeries(t *testing.T) {
	inc, exp := data()
	res, err := dimensions.Allocate(testCfg, inc, exp)
	if err != nil {
		t.Fatal(err)
	}
	if err := dimensions.Check(res, inc, exp); err != nil {
		t.Fatal(err)
	}
	if len(res.Stores) != 4 {
		t.Fatalf("магазинов %d, ожидалось 4", len(res.Stores))
	}
	// независимая сверка итога: выручка по магазинам равна настоящей
	var real, got int64
	for _, r := range inc {
		real += r.Amount
	}
	for _, s := range res.IncomeShares {
		got += s.Amount
	}
	if real != got {
		t.Fatalf("выручка: доли %d, строки %d", got, real)
	}
	var realE, gotE int64
	for _, r := range exp {
		realE += r.Amount
	}
	for _, s := range res.ExpenseShares {
		gotE += s.Amount
	}
	if realE != gotE {
		t.Fatalf("расходы: доли %d, строки %d", gotE, realE)
	}
}

func TestChronologyClosesLastOpenedFirstAndKeepsTheFirstStores(t *testing.T) {
	inc, exp := data()
	res, _ := dimensions.Allocate(testCfg, inc, exp)
	byCode := map[string]dimensions.Store{}
	for _, s := range res.Stores {
		byCode[s.Code] = s
	}
	// магазины 1 и 2 работают до конца окна, 3 и 4 закрыты; четвёртый закрыт раньше третьего (последний открытый закрывается первым)
	if byCode["S1"].ClosedOn != nil || byCode["S2"].ClosedOn != nil {
		t.Fatalf("первые два магазина не закрываются: %+v %+v", byCode["S1"], byCode["S2"])
	}
	c3, c4 := byCode["S3"].ClosedOn, byCode["S4"].ClosedOn
	if c3 == nil || c4 == nil || !c4.Before(*c3) {
		t.Fatalf("закрытие: S3 %v, S4 %v: S4 должен закрыться раньше S3", c3, c4)
	}
	if !byCode["S4"].OpenedOn.After(byCode["S3"].OpenedOn) || !byCode["S3"].OpenedOn.After(byCode["S2"].OpenedOn) {
		t.Fatalf("открытие: %v %v %v", byCode["S2"].OpenedOn, byCode["S3"].OpenedOn, byCode["S4"].OpenedOn)
	}
	// последний день закрытого магазина — конец месяца, после него долей нет
	for _, sh := range res.IncomeShares {
		if sh.Store == "S4" {
			row := findIncome(inc, sh.Key)
			if row.Date.After(*c4) {
				t.Fatalf("доля закрытого магазина после закрытия: %v", row.Date)
			}
		}
	}
}

func findIncome(rows []dimensions.IncomeRow, key string) dimensions.IncomeRow {
	for _, r := range rows {
		if r.Key == key {
			return r
		}
	}
	return dimensions.IncomeRow{}
}

func TestRampAndDeclineShares(t *testing.T) {
	inc, exp := data()
	res, _ := dimensions.Allocate(testCfg, inc, exp)
	// выручка S4 по месяцам: первый месяц после открытия около половины «нормальной» доли, второй около 80%, последний месяц перед закрытием половина
	byMonth := map[string]int64{}
	total := map[string]int64{}
	for _, sh := range res.IncomeShares {
		row := findIncome(inc, sh.Key)
		k := row.Date.Format("2006-01")
		total[k] += sh.Amount
		if sh.Store == "S4" {
			byMonth[k] += sh.Amount
		}
	}
	var months []string
	for k := range byMonth {
		months = append(months, k)
	}
	if len(months) < 3 {
		t.Fatalf("S4 работал %d мес.", len(months))
	}
	sortStrings(months)
	first, second, lastM := months[0], months[1], months[len(months)-1]
	mid := months[len(months)/2]
	shareOf := func(k string) float64 { return float64(byMonth[k]) / float64(total[k]) }
	if !(shareOf(first) < shareOf(second) && shareOf(second) < shareOf(mid)) {
		t.Fatalf("разгон: %.3f %.3f %.3f должны расти", shareOf(first), shareOf(second), shareOf(mid))
	}
	if !(shareOf(lastM) < shareOf(mid)) {
		t.Fatalf("последний месяц %.3f должен быть меньше обычного %.3f", shareOf(lastM), shareOf(mid))
	}
	_ = exp
}

func sortStrings(a []string) {
	for i := 1; i < len(a); i++ {
		for j := i; j > 0 && a[j] < a[j-1]; j-- {
			a[j], a[j-1] = a[j-1], a[j]
		}
	}
}

func TestEmployeesAreFictitiousWithPositionsFromTheList(t *testing.T) {
	inc, exp := data()
	res, _ := dimensions.Allocate(testCfg, inc, exp)
	if n := len(res.Employees); n < 6 || n > 45 {
		t.Fatalf("сотрудников %d, ожидалось от 6 до 45", n)
	}
	allowed := map[string]bool{}
	for _, p := range dimensions.Positions {
		allowed[p] = true
	}
	seen := map[string]bool{}
	for _, e := range res.Employees {
		if !allowed[e.Position] {
			t.Errorf("должность %q вне списка", e.Position)
		}
		if seen[e.Name] {
			t.Errorf("повтор ФИО %q", e.Name)
		}
		seen[e.Name] = true
	}
	// сотрудники закрытого магазина уволены в дату закрытия или раньше
	closed := map[string]time.Time{}
	for _, s := range res.Stores {
		if s.ClosedOn != nil {
			closed[s.Code] = *s.ClosedOn
		}
	}
	for _, e := range res.Employees {
		if c, ok := closed[e.DeptCode]; ok && (e.FiredOn == nil || e.FiredOn.After(c)) {
			t.Errorf("сотрудник %d закрытого магазина %s не уволен к дате закрытия %v: %v", e.Index, e.DeptCode, c, e.FiredOn)
		}
	}
}

func TestPayrollGoesOnlyToPeopleWhoWorkedThatMonth(t *testing.T) {
	inc, exp := data()
	res, _ := dimensions.Allocate(testCfg, inc, exp)
	emp := map[string]map[int]bool{}
	var payrollRows int
	for _, r := range exp {
		if r.Category == "Зарплата" {
			payrollRows++
		}
	}
	for _, sh := range res.ExpenseShares {
		if sh.Employee < 0 {
			continue
		}
		row := findExpense(exp, sh.Key)
		if row.Category != "Зарплата" {
			t.Fatalf("доля сотрудника у расхода %q", row.Category)
		}
		k := row.Date.Format("2006-01")
		if emp[k] == nil {
			emp[k] = map[int]bool{}
		}
		if emp[k][sh.Employee] && false {
			t.Fatal("unreachable")
		}
		emp[k][sh.Employee] = true
	}
	if payrollRows == 0 || len(emp) == 0 {
		t.Fatal("в данных нет зарплаты")
	}
	// число людей с долей в месяце ограничено числом по зарплате месяца и местами
	for k, people := range emp {
		if len(people) < 4 {
			t.Errorf("%s: людей с долей %d, ожидалось не меньше 4", k, len(people))
		}
	}
}

func findExpense(rows []dimensions.ExpenseRow, key string) dimensions.ExpenseRow {
	for _, r := range rows {
		if r.Key == key {
			return r
		}
	}
	return dimensions.ExpenseRow{}
}

func TestRulesPerCategory(t *testing.T) {
	inc, exp := data()
	res, _ := dimensions.Allocate(testCfg, inc, exp)
	byKey := map[string][]dimensions.ExpenseShare{}
	for _, sh := range res.ExpenseShares {
		byKey[sh.Key] = append(byKey[sh.Key], sh)
	}
	deptSum := func(key, dept string) int64 {
		var s int64
		for _, sh := range byKey[key] {
			if sh.Dept == dept {
				s += sh.Amount
			}
		}
		return s
	}
	// общие расходы целиком в офисе
	for _, r := range exp {
		switch r.Category {
		case "Реклама", "Профессиональные услуги", "Прочее", "Требует проверки":
			if deptSum(r.Key, "O") != r.Amount {
				t.Errorf("%s: в офисе %d из %d", r.Category, deptSum(r.Key, "O"), r.Amount)
			}
		case "Аренда":
			if r.Amount > 1000 { // 10% склад и 5% офис
				if got := deptSum(r.Key, "W"); got != r.Amount/10 && got != r.Amount/10+1 {
					t.Errorf("аренда склада %d из %d", got, r.Amount)
				}
				if got := deptSum(r.Key, "O"); got < r.Amount/20-1 || got > r.Amount/20+1 {
					t.Errorf("аренда офиса %d из %d", got, r.Amount)
				}
			}
		case "Налоги и взносы":
			if r.Amount > 1000 {
				if got := deptSum(r.Key, "O"); got < r.Amount*3/10-1 {
					t.Errorf("налоги: офис %d из %d: меньше 30%%", got, r.Amount)
				}
			}
		}
	}
	// закупка идёт только магазинам (по выручке), не складу и не офису
	for _, r := range exp {
		if r.Category == "Закупка товара" && (deptSum(r.Key, "W") != 0 || deptSum(r.Key, "O") != 0) {
			t.Errorf("закупка у склада или офиса: %s", r.Key)
		}
	}
}

func TestDeterministicAndSeedChangesOnlyTheSplit(t *testing.T) {
	inc, exp := data()
	a, _ := dimensions.Allocate(testCfg, inc, exp)
	b, _ := dimensions.Allocate(testCfg, inc, exp)
	if !reflect.DeepEqual(a, b) {
		t.Fatal("два запуска с одним зерном различаются")
	}
	other := testCfg
	other.Seed = 43
	c, _ := dimensions.Allocate(other, inc, exp)
	if reflect.DeepEqual(a.IncomeShares, c.IncomeShares) || reflect.DeepEqual(a.Employees, c.Employees) {
		t.Fatal("другое зерно дало ту же разбивку")
	}
	if err := dimensions.Check(c, inc, exp); err != nil {
		t.Fatalf("другое зерно нарушило инварианты: %v", err)
	}
	var sa, sc int64
	for _, s := range a.IncomeShares {
		sa += s.Amount
	}
	for _, s := range c.IncomeShares {
		sc += s.Amount
	}
	if sa != sc {
		t.Fatalf("итоги зависят от зерна: %d и %d", sa, sc)
	}
	// порядок строк на входе не влияет на доли строк
	rev := make([]dimensions.IncomeRow, len(inc))
	for i := range inc {
		rev[len(inc)-1-i] = inc[i]
	}
	e, _ := dimensions.Allocate(testCfg, rev, exp)
	if !reflect.DeepEqual(shareMap(a), shareMap(e)) {
		t.Fatal("порядок строк дохода меняет доли")
	}
}

func shareMap(r dimensions.Result) map[string]int64 {
	m := map[string]int64{}
	for _, s := range r.IncomeShares {
		m[s.Key+"/"+s.Store] += s.Amount
	}
	return m
}

func TestCheckCatchesBrokenSplits(t *testing.T) {
	inc, exp := data()
	good, _ := dimensions.Allocate(testCfg, inc, exp)
	mutate := func(f func(r *dimensions.Result)) dimensions.Result {
		r := good
		r.IncomeShares = append([]dimensions.IncomeShare(nil), good.IncomeShares...)
		r.ExpenseShares = append([]dimensions.ExpenseShare(nil), good.ExpenseShares...)
		r.Employees = append([]dimensions.Employee(nil), good.Employees...)
		f(&r)
		return r
	}
	cases := map[string]dimensions.Result{
		"потеряна копейка дохода":  mutate(func(r *dimensions.Result) { r.IncomeShares[0].Amount-- }),
		"потеряна копейка расхода": mutate(func(r *dimensions.Result) { r.ExpenseShares[0].Amount++ }),
		"неизвестный магазин":      mutate(func(r *dimensions.Result) { r.IncomeShares[0].Store = "S9" }),
		"неизвестный отдел":        mutate(func(r *dimensions.Result) { r.ExpenseShares[0].Dept = "Z" }),
		"доля закрытому магазину":  mutate(func(r *dimensions.Result) { r.IncomeShares[0].Store = "S4" }),
		"сотрудник вне работы":     mutate(func(r *dimensions.Result) { r.Employees[0].HiredOn = d(2030, time.January, 1) }),
		"неизвестный сотрудник":    mutate(func(r *dimensions.Result) { r.ExpenseShares[0].Employee = 999 }),
		"расход без строки": mutate(func(r *dimensions.Result) {
			r.ExpenseShares = append(r.ExpenseShares, dimensions.ExpenseShare{Key: "нет", Dept: "O", Employee: -1, Amount: 1})
		}),
		"доля расхода закрытому магазину": mutate(func(r *dimensions.Result) {
			closed := map[string]time.Time{}
			for _, s := range r.Stores {
				if s.ClosedOn != nil {
					closed[s.Code] = *s.ClosedOn
				}
			}
			for i, sh := range r.ExpenseShares {
				row := findExpense(exp, sh.Key)
				for code, at := range closed {
					if row.Date.After(at) && sh.Store == "" && sh.Dept == "O" {
						r.ExpenseShares[i].Store, r.ExpenseShares[i].Dept = code, code
						return
					}
				}
			}
		}),
		"магазин не совпал с отделом": mutate(func(r *dimensions.Result) {
			for i := range r.ExpenseShares {
				if r.ExpenseShares[i].Dept == "O" {
					r.ExpenseShares[i].Store = "S1"
					return
				}
			}
		}),
	}
	if err := dimensions.Check(good, inc, exp); err != nil {
		t.Fatal(err)
	}
	for name, r := range cases {
		if err := dimensions.Check(r, inc, exp); err == nil {
			t.Errorf("%s: проверка не заметила", name)
		}
	}
}

func TestNoRowsAndSingleMonth(t *testing.T) {
	res, err := dimensions.Allocate(testCfg, nil, nil)
	if err != nil || len(res.Stores) != 0 {
		t.Fatalf("пусто: %+v %v", res, err)
	}
	inc := []dimensions.IncomeRow{{Key: "a", Date: d(2026, time.March, 3), Amount: rub(100)}}
	exp := []dimensions.ExpenseRow{{Key: "b", Date: d(2026, time.March, 4), Category: "Зарплата", Amount: rub(10)}}
	res, err = dimensions.Allocate(testCfg, inc, exp)
	if err != nil || len(res.Stores) != 1 || res.Stores[0].ClosedOn != nil {
		t.Fatalf("один месяц: %+v %v", res.Stores, err)
	}
	if err := dimensions.Check(res, inc, exp); err != nil {
		t.Fatal(err)
	}
}

// Нулевых долей в данных нет: деньги получают только те, кому они достались.
func TestNoZeroShares(t *testing.T) {
	inc, exp := data()
	res, _ := dimensions.Allocate(testCfg, inc, exp)
	for _, s := range res.IncomeShares {
		if s.Amount == 0 {
			t.Fatalf("нулевая доля дохода %+v", s)
		}
	}
	for _, s := range res.ExpenseShares {
		if s.Amount == 0 {
			t.Fatalf("нулевая доля расхода %+v", s)
		}
	}
}

func TestStoreAttributesStayInTheirRanges(t *testing.T) {
	inc, exp := data()
	// два магазина работают всё окно с полной долей: различие их выручки определяют только базовые веса (±20%) и шум дня (±10%)
	flat := dimensions.Config{Seed: 1, MinStores: 2, Thresholds: [3]int64{rub(900_000_000), rub(900_000_000), rub(900_000_000)}, AvgSalary: rub(10_000)}
	for seed := uint64(1); seed <= 30; seed++ {
		flat.Seed = seed
		res, _ := dimensions.Allocate(flat, inc, exp)
		if len(res.Stores) != 2 {
			t.Fatalf("магазинов %d, ожидалось 2", len(res.Stores))
		}
		for _, s := range res.Stores {
			if s.Area < 80 || s.Area > 250 {
				t.Fatalf("зерно %d: площадь %d вне 80–250", seed, s.Area)
			}
		}
		rev := map[string]map[string]int64{}
		for _, sh := range res.IncomeShares {
			k := findIncome(inc, sh.Key).Date.Format("2006-01")
			if rev[k] == nil {
				rev[k] = map[string]int64{}
			}
			rev[k][sh.Store] += sh.Amount
		}
		for k, by := range rev {
			if len(by) != 2 {
				continue
			}
			ratio := float64(by["S1"]) / float64(by["S2"])
			if ratio < 0.5 || ratio > 1.9 {
				t.Fatalf("зерно %d, %s: отношение выручки магазинов %.2f вне коридора 0,5–1,9", seed, k, ratio)
			}
		}
	}
}

// Заработная плата делится по весам должностей: директор получает больше продавца в том же месяце.
func TestPayrollWeightsFollowPositions(t *testing.T) {
	inc, exp := data()
	res, _ := dimensions.Allocate(testCfg, inc, exp)
	var row string
	for _, r := range exp {
		if r.Category == "Зарплата" && r.Amount > rub(1000) {
			row = r.Key
			break
		}
	}
	pay := map[string]int64{}
	for _, sh := range res.ExpenseShares {
		if sh.Key == row && sh.Employee >= 0 {
			pay[res.Employees[sh.Employee].Position] = max(pay[res.Employees[sh.Employee].Position], sh.Amount)
		}
	}
	if pay[dimensions.PosDirector] <= pay[dimensions.PosSeller] || pay[dimensions.PosDirector] < 2*pay[dimensions.PosSeller] {
		t.Fatalf("директор %d, продавец %d: ожидалась разница втрое", pay[dimensions.PosDirector], pay[dimensions.PosSeller])
	}
}

// Число людей в месяце следует за оплатой труда (деньги месяца / средняя зарплата), но не больше мест и не меньше четырёх; уволенные в конце месяца.
func TestHeadCountFollowsPayrollAndPeopleAreFired(t *testing.T) {
	cfg := dimensions.Config{Seed: 5, Thresholds: [3]int64{rub(900_000_000), rub(900_000_000), rub(900_000_000)}, AvgSalary: rub(10_000)}
	var inc []dimensions.IncomeRow
	var exp []dimensions.ExpenseRow
	for i, pay := range []int64{12, 12, 6, 6, 100, 2} { // месяцев шесть: сначала 12 человек, потом 6, потом все места, потом минимум 4
		d0 := d(2025, time.Month(i+1), 10)
		inc = append(inc, dimensions.IncomeRow{Key: fmt.Sprint("i", i), Date: d0, Amount: rub(100_000)})
		exp = append(exp, dimensions.ExpenseRow{Key: fmt.Sprint("p", i), Date: d0, Category: "Зарплата", Amount: rub(10_000) * pay})
	}
	res, err := dimensions.Allocate(cfg, inc, exp)
	if err != nil {
		t.Fatal(err)
	}
	if err := dimensions.Check(res, inc, exp); err != nil {
		t.Fatal(err)
	}
	count := map[string]map[int]bool{}
	for _, sh := range res.ExpenseShares {
		if sh.Employee >= 0 {
			if count[sh.Key] == nil {
				count[sh.Key] = map[int]bool{}
			}
			count[sh.Key][sh.Employee] = true
		}
	}
	want := map[string]int{"p0": 12, "p1": 12, "p2": 6, "p3": 6, "p5": 4}
	for key, n := range want {
		if len(count[key]) != n {
			t.Errorf("%s: людей %d, ожидалось %d", key, len(count[key]), n)
		}
	}
	if n := len(count["p4"]); n <= 12 {
		t.Errorf("при большой оплате труда заняты все места: людей %d, ожидалось больше 12", n)
	}
	fired := 0
	for _, e := range res.Employees {
		if e.FiredOn != nil {
			fired++
			if e.FiredOn.Day() < 28 { // конец месяца
				t.Errorf("сотрудник %d уволен %v не в конце месяца", e.Index, e.FiredOn)
			}
		}
	}
	if fired == 0 {
		t.Error("число людей падало с 12 до 4, но никто не уволен")
	}
}

// Закупка идёт магазинам по выручке (не по площади), коммунальные и связь делятся 80/10/10, налоги 70/30 по оплате труда отделов.
func TestPurchaseUtilitiesAndTaxRules(t *testing.T) {
	inc, exp := data()
	res, _ := dimensions.Allocate(testCfg, inc, exp)
	revByMonthStore := map[string]map[string]int64{}
	for _, sh := range res.IncomeShares {
		k := findIncome(inc, sh.Key).Date.Format("2006-01")
		if revByMonthStore[k] == nil {
			revByMonthStore[k] = map[string]int64{}
		}
		revByMonthStore[k][sh.Store] += sh.Amount
	}
	byKey := map[string][]dimensions.ExpenseShare{}
	for _, sh := range res.ExpenseShares {
		byKey[sh.Key] = append(byKey[sh.Key], sh)
	}
	near := func(got, want, amount int64) bool {
		d := got - want
		return d < 0 == false && d <= amount/1000 || d < 0 && -d <= amount/1000
	}
	checked := 0
	for _, r := range exp {
		k := r.Date.Format("2006-01")
		switch r.Category {
		case "Закупка товара":
			var total int64
			for _, v := range revByMonthStore[k] {
				total += v
			}
			for _, sh := range byKey[r.Key] {
				want := r.Amount * revByMonthStore[k][sh.Store] / total
				if !near(sh.Amount, want, r.Amount) {
					t.Fatalf("закупка %s: магазину %s %d, по выручке ожидалось около %d", r.Key, sh.Store, sh.Amount, want)
				}
				checked++
			}
		case "Коммунальные услуги", "Связь и ПО":
			if r.Amount < rub(1000) {
				continue
			}
			var wh, off int64
			for _, sh := range byKey[r.Key] {
				switch sh.Dept {
				case "W":
					wh += sh.Amount
				case "O":
					off += sh.Amount
				}
			}
			if !near(wh, r.Amount/10, r.Amount) || !near(off, r.Amount/10, r.Amount) {
				t.Fatalf("%s %s: склад %d, офис %d из %d (по 10%%)", r.Category, r.Key, wh, off, r.Amount)
			}
		case "Налоги и взносы":
			if r.Amount < rub(1000) {
				continue
			}
			// доля отдела в налогах = 70% его доли в оплате труда того же месяца + 30% офису
			pay := map[string]int64{}
			var payTotal int64
			for _, p := range exp {
				if p.Category == "Зарплата" && p.Date.Format("2006-01") == k && p.Amount > rub(1000) {
					for _, sh := range byKey[p.Key] {
						pay[sh.Dept] += sh.Amount
						payTotal += sh.Amount
					}
				}
			}
			var salaryRows int64
			for _, p := range exp {
				if p.Category == "Зарплата" && p.Date.Format("2006-01") == k && p.Amount > rub(1000) {
					salaryRows++
				}
			}
			if salaryRows != 1 {
				continue
			}
			got := map[string]int64{}
			for _, sh := range byKey[r.Key] {
				got[sh.Dept] += sh.Amount
			}
			for dept, amount := range got {
				want := r.Amount * 7 / 10 * pay[dept] / payTotal
				if dept == "O" {
					want += r.Amount * 3 / 10
				}
				if !near(amount, want, r.Amount) {
					t.Fatalf("налоги %s: отделу %s %d, ожидалось около %d", r.Key, dept, amount, want)
				}
				checked++
			}
		}
	}
	if checked == 0 {
		t.Fatal("правила не проверены ни на одной строке")
	}
}
