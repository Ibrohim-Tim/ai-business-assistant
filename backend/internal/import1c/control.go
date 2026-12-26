package import1c

import (
	"assistant-backend/internal/models"
	"fmt"
	"sort"
	"strings"
	"time"
)

// Finding — расхождение контроля после загрузки: проверка, ключ, что в базе, что по книге. Расхождения выводятся, не подгоняются.
type Finding struct {
	Check string
	Key   string
	Got   int64 // в базе
	Want  int64 // по независимому пересчёту из книги
	Note  string
}

func (f Finding) String() string {
	return fmt.Sprintf("%s | %s | в базе %s | по книге %s | разность %s ₽ %s", f.Check, f.Key, Rub(f.Got), Rub(f.Want), Rub(f.Got-f.Want), f.Note)
}

// Rub форматирует копейки в рубли с копейками.
func Rub(k int64) string {
	sign := ""
	if k < 0 {
		sign = "-"
		k = -k
	}
	return fmt.Sprintf("%s%d.%02d", sign, k/100, k%100)
}

// ControlResult — итоги контроля С6–С8.
type ControlResult struct {
	Findings []Finding
	Compared map[string]int // сколько значений сравнено по проверкам
	Info     []string       // строки сводки без признака сбоя (мост «начисление и касса»)
	// Unverified — месяцы окна, по которым С8 не сверялась (после Options.ClosedThrough); пусто, если ClosedThrough не задан.
	Unverified []string
	Accrual    map[string][3]int64 // год окна -> {выручка 90.01, результат 90 по оборотам, результат 90→99}
}

func (c *ControlResult) cmp(check, key string, got, want int64, note string) {
	c.Compared[check]++
	if got != want {
		c.Findings = append(c.Findings, Finding{check, key, got, want, note})
	}
}

// cmpPart сверяет составляющую остатка снимка с прямой суммой по проводкам; пустое поле (nil) это расхождение: загрузчик пишет составляющие всегда.
func (c *ControlResult) cmpPart(check, key string, got *int64, want int64) {
	c.Compared[check]++
	if got == nil {
		c.Findings = append(c.Findings, Finding{check, key, 0, want, "составляющая остатка не записана"})
		return
	}
	if *got != want {
		c.Findings = append(c.Findings, Finding{check, key, *got, want, ""})
	}
}

// Control пересчитывает (o — ожидаемые параметры окна и сдвига, независимые от того, как считал движок) показатели из книги проводок другим путём, чем движок (прямые суммы по проводкам, без FIFO), и сверяет с содержимым базы.
//
//	С6  остаток 51+57 на каждый день окна
//	С7  доходы и расходы: (а) строки базы равны тому, что посчитал движок (путь записи), (б) сохранение денег за месяц: доходы минус расходы плюс не доходы и не
//	    расходы равно изменению 50+51+57, (в) зарплата и налоги по прямым платежам, (г) долги по контрагентам равны сальдо счетов 60 и 62 с учётом авансов
//	С8  счёт 90: результат по оборотам равен результату закрытия 90→99 за полные месяцы окна; мост к кассовой прибыли выводится справкой
func Control(entries []Entry, o Options, res *Result, al *Aliases, db Rows) ControlResult {
	c := ControlResult{Compared: map[string]int{}, Accrual: map[string][3]int64{}}
	var live []Entry
	for _, e := range entries {
		if !e.Day.After(o.Cutoff) {
			live = append(live, e)
		}
	}
	c.balances(live, o, db)
	c.flows(live, o, res, db)
	c.withdrawals(db)
	c.debts(live, res, al, db)
	c.accounting(live, o, db)
	c.Unverified = UnverifiedMonths(o)
	return c
}

// ValidateClosedThrough проверяет «ГГГГ-ММ» последнего закрытого месяца: формат верный и месяц целиком не позже отсечки (месяц, который ещё идёт, закрытым
// быть не может). Пустое значение допустимо только для кода, который не задаёт его вовсе (пилот и эталоны).
func ValidateClosedThrough(o Options) error {
	t, err := time.Parse("2006-01", o.ClosedThrough)
	if err != nil {
		return fmt.Errorf("последний закрытый месяц: нужен формат ГГГГ-ММ")
	}
	if t.AddDate(0, 1, -1).After(o.Cutoff) {
		return fmt.Errorf("последний закрытый месяц %s кончается позже отсечки %s", o.ClosedThrough, o.Cutoff.Format("2006-01-02"))
	}
	return nil
}

// UnverifiedMonths — месяцы окна после последнего закрытого и до месяца отсечки включительно («ГГГГ-ММ» по возрастанию). Без ClosedThrough пусто.
func UnverifiedMonths(o Options) []string {
	if o.ClosedThrough == "" {
		return nil
	}
	closed, err := time.Parse("2006-01", o.ClosedThrough)
	if err != nil {
		return nil
	}
	first := closed.AddDate(0, 1, 0)
	if ws := time.Date(o.WindowStart.Year(), o.WindowStart.Month(), 1, 0, 0, 0, 0, time.UTC); first.Before(ws) {
		first = ws
	}
	var out []string
	for m := first; !m.After(o.Cutoff); m = m.AddDate(0, 1, 0) {
		out = append(out, m.Format("2006-01"))
	}
	return out
}

// С6: остаток считается прямой суммой по всем проводкам до конца каждого дня, а не накоплением по отсортированным дням, как в движке.
func (c *ControlResult) balances(live []Entry, o Options, db Rows) {
	type mv struct {
		day         time.Time
		d, a51, t57 int64
		cash        int64
	}
	var moves []mv
	for _, e := range live {
		var m mv
		m.day = e.Day
		for _, p := range []struct {
			acc  string
			sign int64
		}{{e.DtAcc(), 1}, {e.KtAcc(), -1}} {
			switch p.acc {
			case "51":
				m.d += p.sign * e.Amt()
				m.a51 += p.sign * e.Amt()
			case "57":
				m.d += p.sign * e.Amt()
				m.t57 += p.sign * e.Amt()
			case "50":
				m.cash += p.sign * e.Amt()
			}
		}
		if m.a51 != 0 || m.t57 != 0 || m.cash != 0 { // перевод 57↔51 не меняет 51+57 (m.d = 0), но двигает составляющие
			moves = append(moves, m)
		}
	}
	type bal struct{ sum, a51, t57, cash int64 }
	want := map[time.Time]bal{}
	for d := o.WindowStart; !d.After(o.Cutoff); d = d.AddDate(0, 0, 1) {
		var b bal
		if op := o.Opening; op != nil {
			b = bal{op.Money(), op.Account51, op.Transit57, op.Cash50}
		}
		for _, m := range moves {
			if !m.day.After(d) {
				b.sum += m.d
				b.a51 += m.a51
				b.t57 += m.t57
				b.cash += m.cash
			}
		}
		want[ShiftDate(d, o.ShiftYears)] = b // 28 и 29 февраля: побеждает последний день
	}
	got := map[time.Time]models.BalanceSnapshot{}
	for _, b := range db.Balances {
		got[b.Date] = b
	}
	for d, w := range want {
		key := d.Format("2006-01-02")
		g, ok := got[d]
		if !ok {
			c.Compared["С6"]++
			c.Findings = append(c.Findings, Finding{"С6", key, 0, w.sum, "нет снимка на эту дату"})
			continue
		}
		c.cmp("С6", key, g.BalanceKopecks, w.sum, "")
		c.cmpPart("С6 расчётный счёт 51", key, g.AccountBalanceKopecks, w.a51)
		c.cmpPart("С6 деньги в пути 57", key, g.TransitBalanceKopecks, w.t57)
		c.cmpPart("С6 касса 50", key, g.CashBalanceKopecks, w.cash)
	}
	for d, g := range got {
		if _, ok := want[d]; !ok {
			c.Compared["С6"]++
			c.Findings = append(c.Findings, Finding{"С6", d.Format("2006-01-02"), g.BalanceKopecks, 0, "лишний снимок вне окна"})
		}
	}
}

func (c *ControlResult) flows(live []Entry, o Options, res *Result, db Rows) {
	type mk struct {
		month string
		cat   string
	}
	// (а) строки базы равны потокам движка
	engInc, engExp := map[mk]int64{}, map[mk]int64{}
	for _, f := range res.Flows {
		k := mk{MonthKey(ShiftDate(f.Date, o.ShiftYears)), f.Category}
		if f.Income {
			engInc[k] += f.Amount
		} else {
			engExp[k] += f.Amount
		}
	}
	dbInc, dbExp := map[mk]int64{}, map[mk]int64{}
	for _, r := range db.Incomes {
		dbInc[mk{MonthKey(r.Date), r.Category}] += r.AmountKopecks
	}
	for _, r := range db.Expenses {
		dbExp[mk{MonthKey(r.Date), r.Category}] += r.AmountKopecks
	}
	same := func(check string, a, b map[mk]int64) {
		seen := map[mk]bool{}
		for k, v := range a {
			seen[k] = true
			c.cmp(check, k.month+" "+k.cat, b[k], v, "")
		}
		for k, v := range b {
			if !seen[k] {
				c.cmp(check, k.month+" "+k.cat, v, a[k], "")
			}
		}
	}
	same("С7а доходы: база и расчёт", engInc, dbInc)
	same("С7а расходы: база и расчёт", engExp, dbExp)

	// (б) сохранение денег за месяц оригинала: считается прямым обходом проводок
	delta := map[string]int64{}
	direct70, directTax := map[string]int64{}, map[string]int64{}
	for _, e := range live {
		if e.Day.Before(o.WindowStart) {
			continue
		}
		m := MonthKey(e.Day)
		a := e.Amt()
		d, k := e.DtAcc(), e.KtAcc()
		for _, p := range []struct {
			acc  string
			sign int64
		}{{d, 1}, {k, -1}} {
			if isCash(p.acc) {
				delta[m] += p.sign * a
			}
		}
		switch {
		case isCash(k) && !isCash(d):
			switch d {
			case "70":
				direct70[m] += a
			case "68", "69", "19":
				directTax[m] += a
			}
		case isCash(d) && !isCash(k):
			switch k {
			case "70":
				direct70[m] -= a
			case "68", "69":
				directTax[m] -= a
			}
		}
	}
	exclByMonth := map[string]int64{}
	for _, x := range res.Excluded {
		exclByMonth[MonthKey(x.Date)] += x.Effect
	}
	incByMonth, expByMonth := map[string]int64{}, map[string]int64{}
	for _, r := range db.Incomes {
		incByMonth[MonthKey(ShiftDate(r.Date, -o.ShiftYears))] += r.AmountKopecks
	}
	for _, r := range db.Expenses {
		expByMonth[MonthKey(ShiftDate(r.Date, -o.ShiftYears))] += r.AmountKopecks
	}
	months := map[string]bool{}
	for m := range delta {
		months[m] = true
	}
	for m := range incByMonth {
		months[m] = true
	}
	for m := range expByMonth {
		months[m] = true
	}
	for m := range months {
		c.cmp("С7б сохранение денег за месяц", m, incByMonth[m]-expByMonth[m]+exclByMonth[m], delta[m], "(доходы − расходы + не доходы и не расходы = изменение 50+51+57)")
	}
	// (в) зарплата и налоги: прямые платежи равны строкам базы за вычетом того, что движок получил через счета поставщиков и авансы
	engNonDirect := map[mk]int64{}
	for _, f := range res.Flows {
		if !f.Income && f.Source != "direct" && (f.Category == CatSalary || f.Category == CatTaxes) {
			engNonDirect[mk{MonthKey(f.Date), f.Category}] += f.Amount
		}
	}
	dbSalary, dbTax := map[string]int64{}, map[string]int64{}
	for _, r := range db.Expenses {
		m := MonthKey(ShiftDate(r.Date, -o.ShiftYears))
		switch r.Category {
		case CatSalary:
			dbSalary[m] += r.AmountKopecks
		case CatTaxes:
			dbTax[m] += r.AmountKopecks
		}
	}
	for m := range months {
		c.cmp("С7в зарплата: платежи по счёту 70", m, dbSalary[m]-engNonDirect[mk{m, CatSalary}], direct70[m], "")
		c.cmp("С7в налоги и взносы: платежи по счетам 68 и 69", m, dbTax[m]-engNonDirect[mk{m, CatTaxes}], directTax[m], "")
	}
}

// С7г: открытые счета минус авансы по контрагенту равны сальдо счёта 60 (по кредиту) и 62 (по дебету) из книги, посчитанному прямой суммой.
func (c *ControlResult) debts(live []Entry, res *Result, al *Aliases, db Rows) {
	bal60, bal62 := map[string]int64{}, map[string]int64{}
	for _, e := range live {
		a := e.Amt()
		d, k := e.DtAcc(), e.KtAcc()
		if d == "60" && k == "60" || d == "62" && k == "62" {
			continue
		}
		if k == "60" {
			bal60[NormName(e.Sub('k', 0))] += a
		}
		if d == "60" {
			bal60[NormName(e.Sub('d', 0))] -= a
		}
		if d == "62" {
			bal62[NormName(e.Sub('d', 0))] += a
		}
		if k == "62" {
			bal62[NormName(e.Sub('k', 0))] -= a
		}
	}
	revPay, revRec := map[string]string{}, map[string]string{}
	for k := range al.Payables {
		revPay[al.PayableName(k)] = k
	}
	for k := range al.Receivables {
		revRec[al.ReceivableName(k)] = k
	}
	dbPay, dbRec := map[string]int64{}, map[string]int64{}
	for _, p := range db.Payables {
		dbPay[revPay[p.CounterpartyName]] += p.AmountKopecks
	}
	for _, p := range db.Receivables {
		dbRec[revRec[p.CounterpartyName]] += p.AmountKopecks
	}
	each := func(check string, bal map[string]int64, inDB map[string]int64, adv map[string]int64, alias func(string) string) {
		keys := map[string]bool{}
		for k := range bal {
			keys[k] = true
		}
		for k := range inDB {
			keys[k] = true
		}
		for k := range adv {
			keys[k] = true
		}
		var total [2]int64
		for k := range keys {
			got := inDB[k] - adv[k]
			total[0] += got
			total[1] += bal[k]
			c.cmp(check, alias(k), got, bal[k], "(открытые счета − авансы)")
		}
		c.cmp(check+" итого", "все контрагенты", total[0], total[1], "")
	}
	each("С7г кредиторка (счёт 60)", bal60, dbPay, res.AdvancePaid, func(k string) string { return al.PayableName(k) })
	each("С7г дебиторка (счёт 62)", bal62, dbRec, res.AdvanceReceived, func(k string) string { return al.ReceivableName(k) })
}

// С8: результат счёта 90 по оборотам равен результату закрытия 90→99 за каждый полный месяц окна; мост «начисление → касса» выводится справкой.
func (c *ControlResult) accounting(live []Entry, o Options, db Rows) {
	type acc struct{ rev, cost, closed int64 }
	byMonth := map[string]*acc{}
	get := func(m string) *acc {
		if byMonth[m] == nil {
			byMonth[m] = &acc{}
		}
		return byMonth[m]
	}
	for _, e := range live {
		if e.Day.Before(o.WindowStart) {
			continue
		}
		a := e.Amt()
		m := MonthKey(e.Day)
		dt, kt := e.DtCode(), e.KtCode()
		if e.DtAcc() == "90" && e.KtAcc() == "90" {
			continue // закрытие субсчетов на 90.09
		}
		if e.KtAcc() == "90" && !strings.HasPrefix(kt, "90.09") {
			get(m).rev += a
		}
		if e.DtAcc() == "90" && !strings.HasPrefix(dt, "90.09") {
			get(m).cost -= a
		}
		if strings.HasPrefix(dt, "90.09") && e.KtAcc() == "99" {
			get(m).closed += a
		}
		if e.DtAcc() == "99" && strings.HasPrefix(kt, "90.09") {
			get(m).closed -= a
		}
	}
	lastFull := func(m string) bool {
		t, _ := time.Parse("2006-01", m)
		return !t.AddDate(0, 1, -1).After(o.Cutoff)
	}
	months := make([]string, 0, len(byMonth))
	for m := range byMonth {
		months = append(months, m)
	}
	sort.Strings(months)
	for _, m := range months {
		a := byMonth[m]
		y := m[:4]
		cur := c.Accrual[y]
		cur[0] += a.rev
		if lastFull(m) && (o.ClosedThrough == "" || m <= o.ClosedThrough) {
			cur[1] += a.rev + a.cost
			cur[2] += a.closed
			c.cmp("С8 счёт 90: результат оборотов и закрытие 90→99", m, a.closed, a.rev+a.cost, "")
		}
		c.Accrual[y] = cur
	}
	profit := map[string]int64{}
	for _, r := range db.Incomes {
		profit[ShiftDate(r.Date, -o.ShiftYears).Format("2006")] += r.AmountKopecks
	}
	for _, r := range db.Expenses {
		profit[ShiftDate(r.Date, -o.ShiftYears).Format("2006")] -= r.AmountKopecks
	}
	ys := make([]string, 0, len(c.Accrual))
	for y := range c.Accrual {
		ys = append(ys, y)
	}
	sort.Strings(ys)
	for _, y := range ys {
		a := c.Accrual[y]
		c.Info = append(c.Info, fmt.Sprintf("год оригинала %s: выручка по счёту 90.01 %s ₽, результат 90→99 за полные месяцы %s ₽, прибыль приложения (кассовый метод, база) %s ₽", y, Rub(a[0]), Rub(a[2]), Rub(profit[y])))
	}
}

// С9: по строкам базы, без движка и книги: изменение остатка 51+57 за месяц равно доходам минус расходам плюс прочие движения денег минус
// прирост кассы 50 (строки cash_withdrawals). Первый месяц окна не проверяется: остаток перед окном в базе не хранится.
func (c *ControlResult) withdrawals(db Rows) {
	if len(db.Balances) == 0 {
		return
	}
	last := map[string]int64{} // остаток на последний снимок месяца
	var order []string
	for _, b := range db.Balances { // снимки идут по возрастанию даты
		k := MonthKey(b.Date)
		if _, ok := last[k]; !ok {
			order = append(order, k)
		}
		last[k] = b.BalanceKopecks
	}
	inc, exp, other, cash := map[string]int64{}, map[string]int64{}, map[string]int64{}, map[string]int64{}
	for _, r := range db.Incomes {
		inc[MonthKey(r.Date)] += r.AmountKopecks
	}
	for _, r := range db.Expenses {
		exp[MonthKey(r.Date)] += r.AmountKopecks
	}
	for _, w := range db.Withdrawals {
		switch w.Kind {
		case models.WithdrawalOtherMovement, models.WithdrawalCardTransit:
			other[MonthKey(w.Month)] += w.AmountKopecks
		default:
			cash[MonthKey(w.Month)] += w.AmountKopecks
		}
	}
	for i := 1; i < len(order); i++ {
		m := order[i]
		c.cmp("С9 сходимость остатка, дохода, расхода и изъятий", m, inc[m]-exp[m]+other[m]-cash[m], last[m]-last[order[i-1]], "(доходы − расходы + прочие движения − прирост кассы = изменение 51+57)")
	}
}
