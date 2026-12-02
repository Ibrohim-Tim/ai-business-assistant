package import1c

import (
	"fmt"
	"sort"
	"strings"
	"time"
)

// Disclaimer — оговорка набора, стоит в шапке отчёта загрузки и отчёта сверки.
const Disclaimer = "Набор неполный: прибыль и расходы не отражают реальный бизнес; набор нужен для проверки механики приложения."

// ReportInput — всё, что нужно отчёту загрузки.
type ReportInput struct {
	Run        time.Time // дата запуска
	Created    bool      // база пилота создана этим запуском
	DryRun     bool
	LedgerRows int
	LedgerSHA  string
	Res        *Result
	Rows       Rows
	Counts     Counts
	Control    ControlResult
}

func rubles(k int64) string { return fmt.Sprintf("%d", k/100) }

// Report строит текст отчёта загрузки: только агрегаты, названий контрагентов и ФИО нет.
func Report(in ReportInput) string {
	o := in.Res.Opts
	var b strings.Builder
	w := func(f string, a ...any) { fmt.Fprintf(&b, f+"\n", a...) }
	w("# Отчёт загрузки данных 1С в пилотную базу")
	w("")
	w(Disclaimer)
	w("")
	w("- запуск: %s%s; база пилота создана этим запуском: %v", in.Run.Format("2006-01-02"), map[bool]string{true: " (пробный, в базу не писалось)", false: ""}[in.DryRun], in.Created)
	w("- книга проводок: %d строк, sha256 %s; в расчёте до отсечки %d", in.LedgerRows, in.LedgerSHA, in.Res.Entries)
	w("- окно оригинала: %s … %s; сдвиг +%d лет: данные пилота %s … %s (as_of пилота %s); срок оплаты по умолчанию %d дн.",
		o.WindowStart.Format("2006-01-02"), o.Cutoff.Format("2006-01-02"), o.ShiftYears,
		ShiftDate(o.WindowStart, o.ShiftYears).Format("2006-01-02"), AsOf(o).Format("2006-01-02"), AsOf(o).Format("2006-01-02"), o.DebtTermDays)
	w("- 29 февраля источника переходит на 28 февраля; строк на эту дату в окне: %d", feb29(in.Res))
	w("")
	w("## Строки по таблицам")
	w("%s", in.Counts)
	w("")
	b.WriteString(expensePivot(in.Rows))
	b.WriteString(incomeSummary(in.Rows))
	w("## Нераспознанные статьи и «Требует проверки»")
	var checkSum, expTotal int64
	for _, e := range in.Rows.Expenses {
		expTotal += e.AmountKopecks
		if e.Category == CatCheck {
			checkSum += e.AmountKopecks
		}
	}
	share := 0.0
	if expTotal != 0 {
		share = float64(checkSum) / float64(expTotal) * 100
	}
	w("«Требует проверки»: %s ₽ из %s ₽ расходов окна (%.2f%%).", rubles(checkSum), rubles(expTotal), share)
	type kv struct {
		k string
		v int64
	}
	var un []kv
	for k, v := range in.Res.Unrecognized {
		un = append(un, kv{k, v})
	}
	sort.Slice(un, func(i, j int) bool {
		if un[i].v != un[j].v {
			return un[i].v > un[j].v
		}
		return un[i].k < un[j].k
	})
	for _, x := range un {
		w("- %s: %s ₽", x.k, rubles(x.v))
	}
	w("")
	b.WriteString(excludedSummary(in.Res))
	b.WriteString(balanceSummary(in.Res))
	b.WriteString(debtSummary(in.Res))
	w("## Ближайшие сроки")
	for _, d := range in.Rows.Deadlines {
		amount := "сумма неизвестна"
		if d.AmountKopecks != nil {
			amount = Rub(*d.AmountKopecks) + " ₽"
		}
		w("- %s: %s (%s)", d.DueDate.Format("2006-01-02"), d.Title, amount)
	}
	w("")
	w("## Контроль после загрузки (С6–С8)")
	checks := make([]string, 0, len(in.Control.Compared))
	for k := range in.Control.Compared {
		checks = append(checks, k)
	}
	sort.Strings(checks)
	for _, k := range checks {
		bad := 0
		for _, f := range in.Control.Findings {
			if f.Check == k {
				bad++
			}
		}
		w("- %s: сравнено %d, расхождений %d", k, in.Control.Compared[k], bad)
	}
	for i, f := range in.Control.Findings {
		if i >= 200 {
			w("- … ещё %d расхождений", len(in.Control.Findings)-i)
			break
		}
		w("- [РАСХОЖДЕНИЕ] %s", f)
	}
	for _, s := range in.Control.Info {
		w("- справка: %s", s)
	}
	w("- амортизация в окне (начислена, не платёж, в базу не грузится): %s ₽", rubles(in.Res.Amortization))
	w("")
	if len(in.Control.Findings) == 0 {
		w("ИТОГ КОНТРОЛЯ: сошлось")
	} else {
		w("ИТОГ КОНТРОЛЯ: НЕ СОШЛОСЬ (%d расхождений), данные не записаны", len(in.Control.Findings))
	}
	return b.String()
}

func feb29(r *Result) int {
	n := 0
	for _, f := range r.Flows {
		if f.Date.Month() == time.February && f.Date.Day() == 29 {
			n++
		}
	}
	return n
}

func expensePivot(rows Rows) string {
	months := map[string]bool{}
	sums := map[string]map[string]int64{}
	for _, e := range rows.Expenses {
		m := MonthKey(e.Date)
		months[m] = true
		if sums[m] == nil {
			sums[m] = map[string]int64{}
		}
		sums[m][e.Category] += e.AmountKopecks
	}
	ms := make([]string, 0, len(months))
	for m := range months {
		ms = append(ms, m)
	}
	sort.Strings(ms)
	var b strings.Builder
	b.WriteString("## Расходы по категориям и месяцам, ₽ (месяцы пилота)\n\n| месяц | " + strings.Join(ExpenseCategories, " | ") + " | итого |\n|" + strings.Repeat("---|", len(ExpenseCategories)+2) + "\n")
	tot := map[string]int64{}
	var all int64
	for _, m := range ms {
		var row int64
		cells := make([]string, 0, len(ExpenseCategories))
		for _, c := range ExpenseCategories {
			v := sums[m][c]
			row += v
			tot[c] += v
			cells = append(cells, rubles(v))
		}
		all += row
		fmt.Fprintf(&b, "| %s | %s | %s |\n", m, strings.Join(cells, " | "), rubles(row))
	}
	cells := make([]string, 0, len(ExpenseCategories))
	for _, c := range ExpenseCategories {
		cells = append(cells, rubles(tot[c]))
	}
	fmt.Fprintf(&b, "| **итого** | %s | %s |\n\n", strings.Join(cells, " | "), rubles(all))
	return b.String()
}

func incomeSummary(rows Rows) string {
	byCat := map[string]int64{}
	var total int64
	for _, i := range rows.Incomes {
		byCat[i.Category] += i.AmountKopecks
		total += i.AmountKopecks
	}
	cats := make([]string, 0, len(byCat))
	for c := range byCat {
		cats = append(cats, c)
	}
	sort.Strings(cats)
	var b strings.Builder
	b.WriteString("## Доходы по категориям, ₽\n\n")
	for _, c := range cats {
		fmt.Fprintf(&b, "- %s: %s\n", c, rubles(byCat[c]))
	}
	fmt.Fprintf(&b, "- итого: %s\n\n", rubles(total))
	return b.String()
}

func excludedSummary(r *Result) string {
	by := map[string]int64{}
	for _, x := range r.Excluded {
		by[x.Class] += x.Effect
	}
	cls := make([]string, 0, len(by))
	for c := range by {
		cls = append(cls, c)
	}
	sort.Strings(cls)
	var b strings.Builder
	b.WriteString("## Не доходы и не расходы (влияние на деньги, ₽; в базу не грузится)\n\n")
	for _, c := range cls {
		fmt.Fprintf(&b, "- %s: %s\n", c, rubles(by[c]))
	}
	b.WriteString("\n")
	return b.String()
}

func balanceSummary(r *Result) string {
	var b strings.Builder
	b.WriteString("## Остаток денег 51+57 по дням\n\n")
	if len(r.Balances) == 0 {
		return b.String() + "нет данных\n\n"
	}
	mn, mx := r.Balances[0], r.Balances[0]
	neg := 0
	for _, d := range r.Balances {
		if d.Money < mn.Money {
			mn = d
		}
		if d.Money > mx.Money {
			mx = d
		}
		if d.Money < 0 {
			neg++
		}
	}
	last := r.Balances[len(r.Balances)-1]
	sh := r.Opts.ShiftYears
	fmt.Fprintf(&b, "- дней: %d; минимум %s ₽ (%s), максимум %s ₽ (%s), отрицательных дней %d\n", len(r.Balances),
		Rub(mn.Money), ShiftDate(mn.Date, sh).Format("2006-01-02"), Rub(mx.Money), ShiftDate(mx.Date, sh).Format("2006-01-02"), neg)
	fmt.Fprintf(&b, "- на отсечку (%s): %s ₽\n", ShiftDate(last.Date, sh).Format("2006-01-02"), Rub(last.Money))
	fmt.Fprintf(&b, "- касса 50 на отсечку: %s ₽ (в учёте, не реальный остаток; в остаток приложения не входит)\n\n", Rub(last.Cash50))
	return b.String()
}

func debtSummary(r *Result) string {
	bucket := func(days int) string {
		switch {
		case days <= 30:
			return "0–30"
		case days <= 60:
			return "31–60"
		case days <= 90:
			return "61–90"
		case days <= 180:
			return "91–180"
		case days <= 365:
			return "181–365"
		}
		return "старше 365"
	}
	order := []string{"0–30", "31–60", "61–90", "91–180", "181–365", "старше 365"}
	var b strings.Builder
	b.WriteString("## Долги на отсечку (возраст по FIFO от даты документа, дней)\n\n")
	for _, p := range []struct {
		title string
		items []OpenItem
		adv   map[string]int64
	}{{"кредиторка (счёт 60), «кому должны мы»", r.Payables, r.AdvancePaid}, {"дебиторка (счёт 62), «кто должен нам»", r.Receivables, r.AdvanceReceived}} {
		cps := map[string]bool{}
		ages := map[string]int64{}
		var total int64
		for _, it := range p.items {
			cps[it.Key] = true
			ages[bucket(int(r.Opts.Cutoff.Sub(it.Date).Hours()/24))] += it.Amount
			total += it.Amount
		}
		var adv int64
		advCps := 0
		for _, v := range p.adv {
			if v != 0 {
				advCps++
				adv += v
			}
		}
		parts := make([]string, 0, len(order))
		for _, k := range order {
			parts = append(parts, fmt.Sprintf("%s: %s ₽", k, rubles(ages[k])))
		}
		fmt.Fprintf(&b, "- %s: контрагентов %d, строк %d, сумма %s ₽; возраст: %s; авансы (в списки не входят): %s ₽ у %d\n", p.title, len(cps), len(p.items), rubles(total), strings.Join(parts, ", "), rubles(adv), advCps)
	}
	b.WriteString("\n")
	return b.String()
}
