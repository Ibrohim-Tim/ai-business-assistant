// Package dimensions builds the test split of real company totals by store, department and employee (docs/pilot-synth.md,
// docs/design/stores.md). The package is pure and deterministic: no database, no network, no clock, no map iteration in results.
// Real sums are never invented: every income and expense row is divided into shares whose sum equals the row, to the kopeck.
package dimensions

import (
	"fmt"
	"hash/fnv"
	"math/big"
	"sort"
	"time"
)

// Origin of every row this package produces: the amount is real, the split is made up by rules.
const OriginAllocated = "allocated"

// Origin of the reference rows (stores, departments, employees): the names and dates are made up.
const OriginInvented = "invented"

// Department kinds.
const (
	DeptStore     = "store"
	DeptWarehouse = "warehouse"
	DeptOffice    = "office"
)

// Codes of the two shared departments; store departments use the store code.
const (
	CodeWarehouse = "W"
	CodeOffice    = "O"
)

// Expense categories the rules know by name (the loader's own category names).
const (
	catPurchase  = "Закупка товара"
	catMaterials = "Материалы"
	catRent      = "Аренда"
	catUtilities = "Коммунальные услуги"
	catTelecom   = "Связь и ПО"
	catPayroll   = "Зарплата"
	catTaxes     = "Налоги и взносы"
	catTransport = "Транспорт и логистика"
	catBank      = "Банк и эквайринг"
)

// Config is the seed and the numbers read from outside the repository (~/ClientData/work/stores.json).
type Config struct {
	Seed uint64
	// Thresholds are ascending monthly revenue levels in kopecks: each level exceeded adds one more store (up to four).
	Thresholds [3]int64
	// MinStores is the number of stores that never close (the last ones work to the end of the data); 0 means one.
	MinStores int
	// AvgSalary is the typical monthly pay in kopecks; it turns the month's payroll into a head count.
	AvgSalary int64
}

// IncomeRow is a real income row.
type IncomeRow struct {
	Key    string
	Date   time.Time
	Amount int64
}

// ExpenseRow is a real expense row with its loaded category.
type ExpenseRow struct {
	Key      string
	Date     time.Time
	Category string
	Amount   int64
}

// Store is a made-up store.
type Store struct {
	Code     string
	Name     string
	Address  string
	Area     int
	OpenedOn time.Time
	ClosedOn *time.Time
}

// Department is a made-up department: one per store, one warehouse, one office.
type Department struct {
	Code      string
	Kind      string
	Name      string
	StoreCode string
}

// Employee is a made-up employee.
type Employee struct {
	Index    int
	Name     string
	Position string
	DeptCode string
	HiredOn  time.Time
	FiredOn  *time.Time
}

// IncomeShare is a part of an income row that belongs to a store.
type IncomeShare struct {
	Key    string
	Store  string
	Amount int64
}

// ExpenseShare is a part of an expense row; Store is empty for the warehouse and the office, Employee is -1 when no one person is behind it.
type ExpenseShare struct {
	Key      string
	Store    string
	Dept     string
	Employee int
	Amount   int64
}

// Result is the whole split.
type Result struct {
	Stores        []Store
	Departments   []Department
	Employees     []Employee
	IncomeShares  []IncomeShare
	ExpenseShares []ExpenseShare
}

func hash(seed uint64, parts ...string) uint64 {
	h := fnv.New64a()
	var b [8]byte
	for i := range b {
		b[i] = byte(seed >> (8 * i))
	}
	_, _ = h.Write(b[:])
	for _, p := range parts {
		_, _ = h.Write([]byte(p))
		_, _ = h.Write([]byte{0})
	}
	return h.Sum64()
}

type month struct{ start, end time.Time }

func monthOf(t time.Time) time.Time { return time.Date(t.Year(), t.Month(), 1, 0, 0, 0, 0, time.UTC) }

func monthsBetween(first, last time.Time) []month {
	var out []month
	for m := monthOf(first); !m.After(monthOf(last)); m = m.AddDate(0, 1, 0) {
		out = append(out, month{start: m, end: m.AddDate(0, 1, -1)})
	}
	return out
}

// apportion divides total by integer weights; the remainder kopecks go to the largest fractional parts, ties to the lower index.
// The sum of the result is always total. Weights must not be negative; all-zero weights give everything to the first part.
func apportion(total int64, weights []int64) []int64 {
	out := make([]int64, len(weights))
	if len(weights) == 0 {
		return out
	}
	sign := int64(1)
	if total < 0 {
		sign, total = -1, -total
	}
	sum := new(big.Int)
	for _, w := range weights {
		sum.Add(sum, big.NewInt(w))
	}
	if sum.Sign() == 0 {
		out[0] = sign * total
		return out
	}
	type part struct {
		idx int
		rem *big.Int
	}
	parts := make([]part, len(weights))
	var given int64
	for i, w := range weights {
		num := new(big.Int).Mul(big.NewInt(total), big.NewInt(w))
		q, r := new(big.Int).QuoRem(num, sum, new(big.Int))
		out[i] = q.Int64()
		given += out[i]
		parts[i] = part{idx: i, rem: r}
	}
	sort.SliceStable(parts, func(a, b int) bool { return parts[a].rem.Cmp(parts[b].rem) > 0 })
	for left, i := total-given, 0; left > 0; left, i = left-1, i+1 {
		out[parts[i%len(parts)].idx]++
	}
	for i := range out {
		out[i] *= sign
	}
	return out
}

// chronology returns the number of open stores per month: one store plus one per exceeded threshold, never growing after the revenue peak
// and never falling before it (the December peak does not open a store, the decline closes them).
func chronology(revenue []int64, th [3]int64, floor int) []int {
	raw := make([]int, len(revenue))
	peak := 0
	for i, r := range revenue {
		raw[i] = 1
		for _, t := range th {
			if r > t {
				raw[i]++
			}
		}
		raw[i] = max(raw[i], floor)
		if r > revenue[peak] {
			peak = i
		}
	}
	counts := make([]int, len(revenue))
	run := 1
	for i := 0; i <= peak; i++ {
		run = max(run, raw[i])
		counts[i] = run
	}
	for i := peak + 1; i < len(revenue); i++ {
		counts[i] = min(counts[i-1], raw[i])
	}
	return counts
}

type storePlan struct {
	Store
	openIdx, closeIdx int
	base              int64 // revenue weight, 800..1200 thousandths
}

// activeIn reports whether the store works in month i.
func (s storePlan) activeIn(i int) bool { return i >= s.openIdx && i <= s.closeIdx }

// share is the part of the month the store really sells, in thousandths: half in the first and 80% in the second month after
// opening (not for stores that were already open at the start of the window), half in the last month before closing.
func (s storePlan) share(i, last int) int64 {
	switch {
	case s.closeIdx < last && i == s.closeIdx:
		return 500
	case s.openIdx > 0 && i == s.openIdx:
		return 500
	case s.openIdx > 0 && i == s.openIdx+1:
		return 800
	}
	return 1000
}

type slot struct {
	position string
	store    int // index in stores, -1 for the warehouse and the office
	dept     string
	priority int
}

// Allocate divides the rows. Same input and seed give byte-identical output.
func Allocate(cfg Config, incomes []IncomeRow, expenses []ExpenseRow) (Result, error) {
	var res Result
	if len(incomes) == 0 && len(expenses) == 0 {
		return res, nil
	}
	first, last := time.Time{}, time.Time{}
	note := func(d time.Time) {
		if first.IsZero() || d.Before(first) {
			first = d
		}
		if last.IsZero() || d.After(last) {
			last = d
		}
	}
	for _, r := range incomes {
		note(r.Date)
	}
	for _, r := range expenses {
		note(r.Date)
	}
	months := monthsBetween(first, last)
	idx := func(d time.Time) int { return (d.Year()-first.Year())*12 + int(d.Month()) - int(first.Month()) }
	lastIdx := len(months) - 1

	revenue := make([]int64, len(months))
	for _, r := range incomes {
		revenue[idx(r.Date)] += r.Amount
	}
	counts := chronology(revenue, cfg.Thresholds, cfg.MinStores)
	k := 0
	for _, c := range counts {
		k = max(k, c)
	}
	plans := make([]storePlan, k)
	for n := range plans {
		open, closeAt := -1, -1
		for i, c := range counts {
			if c >= n+1 {
				if open < 0 {
					open = i
				}
				closeAt = i
			}
		}
		code := fmt.Sprintf("S%d", n+1)
		street := streets[hash(cfg.Seed, "street", code)%uint64(len(streets))]
		p := storePlan{openIdx: open, closeIdx: closeAt, base: 800 + int64(hash(cfg.Seed, "base", code)%401)}
		p.Code = code
		p.Name = fmt.Sprintf("Магазин №%d (ул. %s)", n+1, street)
		p.Address = fmt.Sprintf("ул. %s, %d", street, 1+hash(cfg.Seed, "house", code)%90)
		p.Area = 80 + int(hash(cfg.Seed, "area", code)%171)
		p.OpenedOn = months[open].start
		if closeAt < lastIdx {
			end := months[closeAt].end
			p.ClosedOn = &end
		}
		plans[n] = p
		res.Stores = append(res.Stores, p.Store)
	}

	res.Departments = append(res.Departments, Department{Code: CodeWarehouse, Kind: DeptWarehouse, Name: "Склад"}, Department{Code: CodeOffice, Kind: DeptOffice, Name: "Офис"})
	for _, p := range plans {
		res.Departments = append(res.Departments, Department{Code: p.Code, Kind: DeptStore, Name: "Магазин " + p.Code, StoreCode: p.Code})
	}

	// сотрудники: места по приоритету, число по зарплате месяца
	slots := buildSlots(cfg, plans)
	payroll := make([]int64, len(months))
	for _, r := range expenses {
		if r.Category == catPayroll {
			payroll[idx(r.Date)] += r.Amount
		}
	}
	selected := make([][]int, len(months)) // месяц → номера мест (по приоритету)
	firstSel := make([]int, len(slots))
	lastSel := make([]int, len(slots))
	for i := range slots {
		firstSel[i], lastSel[i] = -1, -1
	}
	for i := range months {
		var eligible []int
		for s, sl := range slots {
			if sl.store < 0 || plans[sl.store].activeIn(i) {
				eligible = append(eligible, s)
			}
		}
		target := len(eligible)
		if payroll[i] > 0 && cfg.AvgSalary > 0 {
			want := int((payroll[i] + cfg.AvgSalary/2) / cfg.AvgSalary)
			target = min(len(eligible), max(min(4, len(eligible)), want))
		}
		selected[i] = eligible[:target]
		for _, s := range selected[i] {
			if firstSel[s] < 0 {
				firstSel[s] = i
			}
			lastSel[s] = i
		}
	}
	empIndex := make([]int, len(slots)) // место → номер сотрудника, -1 если не работал
	used := map[string]bool{}
	for s, sl := range slots {
		empIndex[s] = -1
		if firstSel[s] < 0 {
			continue
		}
		e := Employee{Index: len(res.Employees), Position: sl.position, DeptCode: sl.dept, HiredOn: months[firstSel[s]].start}
		e.Name = employeeName(cfg.Seed, e.Index, used)
		// последний месяц работы кончился раньше окна данных: уволен в его последний день (у закрытого магазина это и есть дата закрытия)
		if lastSel[s] < lastIdx {
			end := months[lastSel[s]].end
			e.FiredOn = &end
		}
		empIndex[s] = e.Index
		res.Employees = append(res.Employees, e)
	}

	// выручка: доли по магазинам, веса зависят только от зерна, магазина и дня
	storeRev := make([][]int64, len(months))
	for i := range storeRev {
		storeRev[i] = make([]int64, k)
	}
	for _, r := range incomes {
		i := idx(r.Date)
		var who []int
		var w []int64
		for n, p := range plans {
			if p.activeIn(i) {
				noise := 900 + int64(hash(cfg.Seed, "noise", p.Code, r.Date.Format("2006-01-02"))%201)
				who = append(who, n)
				w = append(w, p.base*p.share(i, lastIdx)*noise)
			}
		}
		for j, amount := range apportion(r.Amount, w) {
			if amount != 0 {
				res.IncomeShares = append(res.IncomeShares, IncomeShare{Key: r.Key, Store: plans[who[j]].Code, Amount: amount})
				storeRev[i][who[j]] += amount
			}
		}
	}

	add := func(key, store, dept string, emp int, amount int64) {
		if amount != 0 {
			res.ExpenseShares = append(res.ExpenseShares, ExpenseShare{Key: key, Store: store, Dept: dept, Employee: emp, Amount: amount})
		}
	}
	// части общих расходов: склад и офис получают фиксированные доли, остальное делится между магазинами
	groups := func(row ExpenseRow, i int, storePct, whPct, offPct int64, byRevenue bool) {
		parts := apportion(row.Amount, []int64{storePct, whPct, offPct})
		add(row.Key, "", CodeWarehouse, -1, parts[1])
		add(row.Key, "", CodeOffice, -1, parts[2])
		var who []int
		var w []int64
		var total int64
		for n, p := range plans {
			if p.activeIn(i) {
				weight := int64(p.Area)
				if byRevenue {
					weight = storeRev[i][n]
				}
				who, w = append(who, n), append(w, max(0, weight))
				total += max(0, weight)
			}
		}
		if total == 0 { // в месяце нет выручки: по площади
			for j, n := range who {
				w[j] = int64(plans[n].Area)
			}
		}
		for j, amount := range apportion(parts[0], w) {
			add(row.Key, plans[who[j]].Code, plans[who[j]].Code, -1, amount)
		}
	}
	empWeight := func(e Employee) int64 { return positionWeight[e.Position] }
	for _, r := range expenses {
		i := idx(r.Date)
		switch r.Category {
		case catPurchase, catMaterials, catTransport, catBank:
			groups(r, i, 100, 0, 0, true)
		case catRent:
			groups(r, i, 85, 10, 5, false)
		case catUtilities, catTelecom:
			groups(r, i, 80, 10, 10, false)
		case catPayroll:
			var who []Employee
			var w []int64
			for _, s := range selected[i] {
				e := res.Employees[empIndex[s]]
				who, w = append(who, e), append(w, empWeight(e))
			}
			for j, amount := range apportion(r.Amount, w) {
				add(r.Key, storeOf(who[j].DeptCode), who[j].DeptCode, who[j].Index, amount)
			}
		case catTaxes:
			parts := apportion(r.Amount, []int64{70, 30})
			add(r.Key, "", CodeOffice, -1, parts[1])
			depts := map[string]int64{}
			var order []string
			for _, s := range selected[i] {
				e := res.Employees[empIndex[s]]
				if _, ok := depts[e.DeptCode]; !ok {
					order = append(order, e.DeptCode)
				}
				depts[e.DeptCode] += empWeight(e)
			}
			sort.Strings(order)
			w := make([]int64, len(order))
			for j, d := range order {
				w[j] = depts[d]
			}
			for j, amount := range apportion(parts[0], w) {
				add(r.Key, storeOf(order[j]), order[j], -1, amount)
			}
		default:
			add(r.Key, "", CodeOffice, -1, r.Amount)
		}
	}
	return res, nil
}

// storeOf returns the store code of a department code ("" for the warehouse and the office).
func storeOf(dept string) string {
	if dept == CodeWarehouse || dept == CodeOffice {
		return ""
	}
	return dept
}

// buildSlots lists the working places in the order they are filled: a smaller head count keeps the director, the accountant, the
// managers and the senior staff first.
func buildSlots(cfg Config, plans []storePlan) []slot {
	var out []slot
	push := func(position string, store int, dept string) {
		out = append(out, slot{position: position, store: store, dept: dept, priority: len(out)})
	}
	push(PosDirector, -1, CodeOffice)
	push(PosAccountant, -1, CodeOffice)
	for n, p := range plans {
		push(PosManager, n, p.Code)
	}
	push(PosMerch, -1, CodeWarehouse)
	for n, p := range plans {
		push(PosSenior, n, p.Code)
	}
	push(PosDriver, -1, CodeWarehouse)
	push(PosLoader, -1, CodeWarehouse)
	most := 0
	counts := make([]int, len(plans))
	for n, p := range plans {
		counts[n] = 3 + int(hash(cfg.Seed, "sellers", p.Code)%3)
		most = max(most, counts[n])
	}
	for j := 0; j < most; j++ {
		for n, p := range plans {
			if j < counts[n] {
				push(PosSeller, n, p.Code)
			}
		}
	}
	push(PosLoader, -1, CodeWarehouse)
	return out
}

func employeeName(seed uint64, index int, used map[string]bool) string {
	for try := 0; ; try++ {
		h := hash(seed, "employee", fmt.Sprint(index), fmt.Sprint(try))
		last := lastNames[h%uint64(len(lastNames))]
		first := firstNames[(h>>16)%uint64(len(firstNames))]
		patr := patronymics[(h>>32)%uint64(len(patronymics))]
		name := last + " " + first + " " + patr
		if !used[name] {
			used[name] = true
			return name
		}
	}
}
