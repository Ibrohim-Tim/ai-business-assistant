package import1c

import (
	"errors"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"
)

// Options — параметры расчёта. Все даты в терминах оригинала (сдвиг применяется при построении строк базы).
type Options struct {
	WindowStart  time.Time // первый день окна, включительно
	Cutoff       time.Time // последний день окна, включительно
	ShiftYears   int
	DebtTermDays int // срок оплаты по умолчанию (решение В8)
}

// Flow — строка дохода или расхода кассового метода (до агрегирования по дню и категории).
type Flow struct {
	Date        time.Time
	Income      bool
	Category    string
	Amount      int64 // со знаком: возврат даёт отрицательную сумму
	Source      string
	PayrollPart string
	Ref         payRef // откуда платёж: ключ, вид документа, контрагент (нужны строкам расходов по платежам)
}

// payRef — происхождение платежа: исходные поля проводки (Base, из них строится стабильный ключ платежа), вид документа без цифр и имён и
// ключ контрагента счёта 60 (NormName). Пусто у потоков без своей проводки.
type payRef struct{ Base, Doc, CP string }

func refOf(e Entry, cp string) payRef {
	return payRef{Base: entryBase(e), Doc: DocKind(e.Doc), CP: cp}
}

// entryBase — исходные поля проводки (до сдвига дат): документ, дата, счета и сумма. Номер строки выгрузки сюда не входит: он меняется,
// когда выгрузка пересобрана.
func entryBase(e Entry) string {
	return strings.Join([]string{deref(e.Doc), e.Date, e.DtCode(), e.KtCode(), strconv.FormatInt(e.Amt(), 10)}, "|")
}

// Excl — движение денег, которое не доход и не расход (займы, взносы собственника, основные средства). Effect: влияние на деньги 50+51+57.
type Excl struct {
	Date   time.Time
	Class  string
	Effect int64
}

// DayBalance — остаток на конец дня: Money это 51+57 (остаток приложения), Cash50 касса 50 («в учёте, не реальный остаток»).
type DayBalance struct {
	Date               time.Time
	Money              int64
	Cash50             int64
	Receipts, Payments int64
}

// OpenItem — непогашенный остаток одного счёта контрагента на отсечку.
type OpenItem struct {
	Key    string // NormName имени контрагента
	Date   time.Time
	Amount int64
}

// Result — всё, что движок получил из книги.
type Result struct {
	Opts     Options
	Balances []DayBalance
	// OpeningMoney и OpeningCash50 — 51+57 и касса 50 на конец дня перед началом окна (нужны месячному приросту кассы первого месяца).
	OpeningMoney, OpeningCash50 int64
	Flows                       []Flow
	Excluded                    []Excl
	Payables                    []OpenItem
	Receivables                 []OpenItem
	// DebtHistory — остаток долга контрагента на конец каждого из последних DebtHistoryMonths месяцев до отсечки (нулевые остатки не пишутся).
	DebtHistory []DebtMonth
	// Авансы на отсечку по ключу контрагента: поставщикам (мы заплатили вперёд) и от покупателей (нам заплатили вперёд). В списки долгов не входят.
	AdvancePaid     map[string]int64
	AdvanceReceived map[string]int64
	// UnrecognizedArticles: нераспознанные статьи и причины попадания в «Требует проверки» с суммами платежей в окне.
	Unrecognized map[string]int64
	// TaxCredit: остаток по кредиту (Кт минус Дт) счетов 68 и 69 по полному коду на отсечку.
	TaxCredit map[string]int64
	// Amortization: начисленная амортизация в окне (Дт расходов, Кт 02): не платёж, в базу не грузится.
	Amortization int64
	// Names: ключ контрагента в порядке первого появления в книге (для стабильных псевдонимов).
	Order60 []string
	Order62 []string
	Entries int // проводок до отсечки
	// DuplicateEntries и DuplicateAmount — лишние копии проводок, совпавших во всех полях (документ, дата, счета, субконто, сумма); у проводок
	// без документа дублей не ищут.
	DuplicateEntries int
	DuplicateAmount  int64
}

// DebtHistoryMonths — сколько месяцев динамики долга хранится (карточка контрагента показывает столько же столбцов).
const DebtHistoryMonths = 12

// DebtMonth — остаток долга контрагента Key на конец месяца Month (первое число); Income — дебиторка (счёт 62), иначе кредиторка (60).
type DebtMonth struct {
	Income bool
	Key    string
	Month  time.Time
	Amount int64
}

type class struct {
	cat   string
	excl  string
	unrec string
}

type invoice struct {
	date time.Time
	amt  int64
	cls  class
}

type advance struct {
	date time.Time
	amt  int64
	cash bool
	ref  payRef
}

type cpState struct {
	queue []invoice
	advs  []advance
	last  class
	has   bool
}

type fifo struct {
	g      *engine
	income bool // true: счёт 62 (доходы), false: счёт 60 (расходы)
	cps    map[string]*cpState
	order  []string
}

type engine struct {
	o            Options
	res          *Result
	f60, f62     *fifo
	delta        map[time.Time][2]int64 // день -> {51+57, 50}
	accountFlows map[time.Time][2]int64 // день -> {поступления, платежи} по границе 51+57
	taxCredit    map[string]int64
}

func isCash(acc string) bool { return acc == "50" || acc == "51" || acc == "57" }

// Run считает показатели по книге проводок до отсечки включительно.
func Run(entries []Entry, o Options) (*Result, error) {
	if o.WindowStart.IsZero() || o.Cutoff.IsZero() || o.Cutoff.Before(o.WindowStart) {
		return nil, errors.New("окно расчёта задано неверно: отсечка раньше начала окна")
	}
	if o.DebtTermDays < 0 {
		return nil, errors.New("срок оплаты не может быть отрицательным")
	}
	sorted := make([]Entry, 0, len(entries))
	for _, e := range entries {
		if !e.Day.After(o.Cutoff) {
			sorted = append(sorted, e)
		}
	}
	sort.SliceStable(sorted, func(i, j int) bool {
		if !sorted[i].Day.Equal(sorted[j].Day) {
			return sorted[i].Day.Before(sorted[j].Day)
		}
		return sorted[i].Seq < sorted[j].Seq
	})
	g := &engine{o: o, delta: map[time.Time][2]int64{}, accountFlows: map[time.Time][2]int64{}, taxCredit: map[string]int64{}}
	g.res = &Result{Opts: o, AdvancePaid: map[string]int64{}, AdvanceReceived: map[string]int64{}, Unrecognized: map[string]int64{}, Entries: len(sorted)}
	g.res.DuplicateEntries, g.res.DuplicateAmount = countDuplicates(sorted)
	g.f60 = &fifo{g: g, cps: map[string]*cpState{}}
	g.f62 = &fifo{g: g, income: true, cps: map[string]*cpState{}}
	var cur time.Time // первое число месяца последней обработанной проводки
	for _, e := range sorted {
		if m := monthStart(e.Day); cur.IsZero() || m.After(cur) {
			// месяц cur закончен: остатки на его конец, и так для каждого пропущенного месяца без проводок
			for x := cur; !cur.IsZero() && x.Before(m); x = x.AddDate(0, 1, 0) {
				g.snapshotDebts(x)
			}
			cur = m
		}
		g.balance(e)
		g.tax(e)
		g.amortization(e)
		g.cash(e)
		g.fifoOnly(e)
	}
	for x := cur; !cur.IsZero() && !x.After(monthStart(o.Cutoff)); x = x.AddDate(0, 1, 0) {
		g.snapshotDebts(x)
	}
	g.finish()
	return g.res, nil
}

func monthStart(d time.Time) time.Time {
	return time.Date(d.Year(), d.Month(), 1, 0, 0, 0, 0, time.UTC)
}

// snapshotDebts записывает остатки долгов контрагентов на конец месяца month (если он среди последних DebtHistoryMonths до отсечки).
func (g *engine) snapshotDebts(month time.Time) {
	if month.Before(monthStart(g.o.Cutoff).AddDate(0, -(DebtHistoryMonths - 1), 0)) {
		return
	}
	for _, f := range []*fifo{g.f60, g.f62} {
		for _, key := range f.order {
			var sum int64
			for _, inv := range f.cps[key].queue {
				sum += inv.amt
			}
			if sum != 0 {
				g.res.DebtHistory = append(g.res.DebtHistory, DebtMonth{Income: f.income, Key: key, Month: month, Amount: sum})
			}
		}
	}
}

func (g *engine) inWindow(d time.Time) bool {
	return !d.Before(g.o.WindowStart) && !d.After(g.o.Cutoff)
}

func (g *engine) flow(d time.Time, income bool, cat string, amt int64, src string, ref payRef) {
	if amt == 0 || !g.inWindow(d) {
		return
	}
	g.res.Flows = append(g.res.Flows, Flow{Date: d, Income: income, Category: cat, Amount: amt, Source: src, Ref: ref})
}

func (g *engine) excl(d time.Time, cls string, effect int64) {
	if effect == 0 || !g.inWindow(d) {
		return
	}
	g.res.Excluded = append(g.res.Excluded, Excl{Date: d, Class: cls, Effect: effect})
}

func (g *engine) unrec(d time.Time, key string, amt int64) {
	if key != "" && g.inWindow(d) {
		g.res.Unrecognized[key] += amt
	}
}

// balance накапливает изменение 51+57 и кассы 50 по дням.
func (g *engine) balance(e Entry) {
	a := e.Amt()
	if a == 0 {
		return
	}
	v := g.delta[e.Day]
	for _, p := range []struct {
		acc  string
		sign int64
	}{{e.DtAcc(), 1}, {e.KtAcc(), -1}} {
		switch p.acc {
		case "51", "57":
			v[0] += p.sign * a
		case "50":
			v[1] += p.sign * a
		}
	}
	g.delta[e.Day] = v
	d, k := onAccounts(e.DtAcc()), onAccounts(e.KtAcc())
	f := g.accountFlows[e.Day]
	switch {
	case d && !k && operationAccount(e.KtKind):
		f[0] += a
	case k && !d && operationAccount(e.DtKind):
		f[1] += a
	}
	g.accountFlows[e.Day] = f
}

func onAccounts(account string) bool { return account == "51" || account == "57" }

func operationAccount(kind string) bool {
	return kind != KindOpening && kind != KindEmpty && kind != KindOffBalance
}

// tax накапливает остатки счетов 68 и 69 по кредиту (для сумм налоговых сроков).
func (g *engine) tax(e Entry) {
	a := e.Amt()
	if a == 0 {
		return
	}
	if acc := e.KtAcc(); acc == "68" || acc == "69" {
		g.taxCredit[e.KtCode()] += a
	}
	if acc := e.DtAcc(); acc == "68" || acc == "69" {
		g.taxCredit[e.DtCode()] -= a
	}
}

func (g *engine) amortization(e Entry) {
	if e.KtAcc() == "02" && g.inWindow(e.Day) {
		switch e.DtAcc() {
		case "20", "23", "25", "26", "44", "91", "97":
			g.res.Amortization += e.Amt()
		}
	}
}

// ---------------------------------------------------------------- классы -------------------------------------------------

// articleOf — статья затрат проводки по стороне Дт: у счёта 44 это субконто 1, у производственных счетов субконто 2 (иначе 1).
func articleOf(e Entry) string {
	switch e.DtAcc() {
	case "20", "23", "25", "26":
		if s := e.Sub('d', 1); s != "" {
			return s
		}
	}
	return e.Sub('d', 0)
}

// classOfDebit определяет класс расхода по Дт проводки: товар, основные средства, статья затрат по таблице правил или «Требует проверки».
func classOfDebit(e Entry) class {
	switch x := e.DtAcc(); x {
	case "41", "42", "10":
		return class{cat: CatGoods}
	case "01", "08":
		return class{excl: ExCapex}
	case "44", "20", "23", "25", "26", "97", "91":
		art := articleOf(e)
		if art == "" {
			return class{cat: CatCheck, unrec: "(статья не указана, счёт " + x + ")"}
		}
		if GenericArticles[NormName(art)] {
			if cat := CategoryByText(e.Sub('k', 1)); cat != "" {
				return class{cat: cat}
			}
			return class{cat: CatCheck, unrec: art + " (основание не определено)"}
		}
		if cat := CategoryByText(art); cat != "" {
			return class{cat: cat}
		}
		return class{cat: CatCheck, unrec: art}
	case "70":
		return class{cat: CatSalary}
	case "68", "69", "19":
		return class{cat: CatTaxes}
	}
	return class{cat: CatCheck, unrec: "(счёт " + e.DtCode() + ")"}
}

// classOfSale — категория дохода по Кт проводки счёта 62 (вид деятельности из субконто счёта 90).
func classOfSale(e Entry) class {
	if e.KtAcc() == "90" {
		return class{cat: IncomeCategory(e.Sub('k', 0))}
	}
	return class{cat: IncOther}
}

func swapped(e Entry) Entry {
	e.Dt, e.Kt = e.Kt, e.Dt
	e.DtKind, e.KtKind = e.KtKind, e.DtKind
	e.SDt, e.SKt = e.SKt, e.SDt
	e.SubDt, e.SubKt = e.SubKt, e.SubDt
	return e
}

// ---------------------------------------------------------------- прямые потоки -------------------------------------------

func (g *engine) cash(e Entry) {
	d, k := e.DtAcc(), e.KtAcc()
	dC, kC := isCash(d), isCash(k)
	if dC && kC {
		return // перевод между денежными счетами
	}
	a := e.Amt()
	if a == 0 || (!dC && !kC) {
		return
	}
	if dC {
		switch k {
		case "60":
			g.f60.refund(e, a, e.Sub('k', 0))
		case "62":
			g.f62.payment(e, a, e.Sub('k', 0))
		default:
			g.directIn(e, k, a)
		}
		return
	}
	switch d {
	case "60":
		g.f60.payment(e, a, e.Sub('d', 0))
	case "62":
		g.f62.refund(e, a, e.Sub('d', 0))
	default:
		g.directOut(e, d, a)
	}
}

func payrollPart(doc string) string {
	doc = strings.ToLower(strings.ReplaceAll(doc, "ё", "е"))
	doc = " " + strings.Join(strings.FieldsFunc(doc, func(r rune) bool {
		return !unicode.IsLetter(r)
	}), " ") + " "
	advance := strings.Contains(doc, " аванс ") || strings.Contains(doc, " за первую половину месяца ")
	settlement := strings.Contains(doc, " окончательный расчет ") || strings.Contains(doc, " за вторую половину месяца ")
	switch {
	case advance && !settlement:
		return "advance"
	case settlement && !advance:
		return "settlement"
	default:
		return ""
	}
}

func interest(code string) bool {
	return strings.HasSuffix(code, ".02") || strings.HasSuffix(code, ".04")
}

func (g *engine) directIn(e Entry, k string, a int64) {
	day := e.Day
	switch k {
	case "90":
		g.flow(day, true, IncomeCategory(e.Sub('k', 0)), a, "direct", refOf(e, ""))
	case "66", "67":
		g.excl(day, ExLoanIn, a)
	case "75", "80", "84":
		g.excl(day, ExOwnerIn, a)
	case "58":
		g.excl(day, ExInvest, a)
	case "68", "69":
		g.flow(day, false, CatTaxes, -a, "direct", refOf(e, ""))
	case "70":
		g.flow(day, false, CatSalary, -a, "direct", refOf(e, ""))
	case "71":
		g.flow(day, false, CatCheck, -a, "direct", refOf(e, ""))
	case "01", "08":
		g.excl(day, ExCapex, a)
	case "41", "42", "10", "44", "20", "23", "25", "26", "97":
		c := classOfDebit(swapped(e))
		if c.excl != "" {
			g.excl(day, c.excl, a)
		} else {
			g.flow(day, false, c.cat, -a, "direct", refOf(e, ""))
		}
	default:
		if e.KtKind == KindOpening || e.KtKind == KindEmpty || e.KtKind == KindOffBalance {
			g.excl(day, ExOpening, a)
			return
		}
		g.flow(day, true, IncOther, a, "direct", refOf(e, ""))
	}
}

func (g *engine) directOut(e Entry, d string, a int64) {
	day := e.Day
	switch d {
	case "66", "67":
		if interest(e.DtCode()) {
			g.flow(day, false, CatOther, a, "direct", refOf(e, ""))
		} else {
			g.excl(day, ExLoanOut, -a)
		}
	case "75", "80", "84":
		g.excl(day, ExOwnerOut, -a)
	case "58":
		g.excl(day, ExInvest, -a)
	case "01", "08":
		g.excl(day, ExCapex, -a)
	case "71", "76":
		g.flow(day, false, CatCheck, a, "direct", refOf(e, ""))
	case "91":
		// прочие расходы: банковские услуги и эквайринг (статья счёта 91) выделены в свою категорию, остальное «Прочее»
		cat := CategoryByText(e.Sub('d', 0))
		if cat != CatBank {
			cat = CatOther
		}
		g.flow(day, false, cat, a, "direct", refOf(e, ""))
	case "70":
		g.flow(day, false, CatSalary, a, "direct", refOf(e, ""))
		if g.inWindow(day) {
			// Store only a closed label, never the payment description.
			g.res.Flows[len(g.res.Flows)-1].PayrollPart = payrollPart(deref(e.Doc))
		}
	case "68", "69", "19", "41", "42", "10", "44", "20", "23", "25", "26", "97":
		c := classOfDebit(e)
		if c.excl != "" {
			g.excl(day, c.excl, -a)
		} else {
			g.flow(day, false, c.cat, a, "direct", refOf(e, ""))
			if c.cat == CatCheck {
				g.unrec(day, c.unrec, a)
			}
		}
	default:
		if e.DtKind == KindOpening || e.DtKind == KindEmpty || e.DtKind == KindOffBalance {
			g.excl(day, ExOpening, -a)
			return
		}
		g.flow(day, false, CatCheck, a, "direct", refOf(e, ""))
		g.unrec(day, "(счёт "+e.DtCode()+")", a)
	}
}

// ---------------------------------------------------------------- FIFO по контрагентам ------------------------------------

func (g *engine) fifoOnly(e Entry) {
	d, k := e.DtAcc(), e.KtAcc()
	a := e.Amt()
	if a == 0 || (d == "60" && k == "60") || (d == "62" && k == "62") {
		return
	}
	if k == "60" && !isCash(d) {
		g.f60.charge(e, a, e.Sub('k', 0), classOfDebit(e))
	}
	if d == "60" && !isCash(k) {
		g.f60.reduce(e, a, e.Sub('d', 0))
	}
	if d == "62" && !isCash(k) {
		g.f62.charge(e, a, e.Sub('d', 0), classOfSale(e))
	}
	if k == "62" && !isCash(d) {
		g.f62.reduce(e, a, e.Sub('k', 0))
	}
}

func (f *fifo) state(name string) *cpState {
	key := NormName(name)
	s, ok := f.cps[key]
	if !ok {
		s = &cpState{}
		f.cps[key] = s
		f.order = append(f.order, key)
	}
	return s
}

// emitPaid — кусок оплаты, сопоставленный со счётом класса c: расход (счёт 60) или доход (счёт 62) на дату платежа.
func (f *fifo) emitPaid(date time.Time, c class, amt int64, src string, ref payRef) {
	if amt == 0 {
		return
	}
	if f.income {
		f.g.flow(date, true, c.cat, amt, src, ref)
		return
	}
	if c.excl != "" {
		f.g.excl(date, c.excl, -amt)
		return
	}
	f.g.flow(date, false, c.cat, amt, src, ref)
	if c.cat == CatCheck {
		f.g.unrec(date, c.unrec, amt)
	}
}

// charge: счёт контрагента (Кт 60, Дт 62); отрицательная сумма (сторно счёта) уменьшает долг.
func (f *fifo) charge(e Entry, a int64, name string, c class) {
	if a < 0 {
		f.reduce(e, -a, name)
		return
	}
	s := f.state(name)
	s.last, s.has = c, true
	left := a
	for left > 0 && len(s.advs) > 0 {
		t := min64(s.advs[0].amt, left)
		if s.advs[0].cash {
			f.emitPaid(s.advs[0].date, c, t, "advance", s.advs[0].ref)
		}
		s.advs[0].amt -= t
		left -= t
		if s.advs[0].amt == 0 {
			s.advs = s.advs[1:]
		}
	}
	if left > 0 {
		s.queue = append(s.queue, invoice{date: e.Day, amt: left, cls: c})
	}
}

// reduce: возврат или зачёт без денег уменьшает самые старые открытые счета; остаток это аванс без денег.
func (f *fifo) reduce(e Entry, a int64, name string) {
	if a < 0 {
		s := f.state(name)
		c := s.last
		if !s.has {
			c = f.defaultClass()
		}
		f.charge(e, -a, name, c)
		return
	}
	s := f.state(name)
	left := a
	for left > 0 && len(s.queue) > 0 {
		t := min64(s.queue[0].amt, left)
		s.queue[0].amt -= t
		left -= t
		if s.queue[0].amt == 0 {
			s.queue = s.queue[1:]
		}
	}
	if left > 0 {
		s.advs = append(s.advs, advance{date: e.Day, amt: left, cash: false})
	}
}

// payment: деньги по счёту контрагента (платёж поставщику, поступление от покупателя) закрывают самые старые открытые счета.
func (f *fifo) payment(e Entry, a int64, name string) {
	if a < 0 {
		f.refund(e, -a, name)
		return
	}
	s := f.state(name)
	left := a
	for left > 0 && len(s.queue) > 0 {
		t := min64(s.queue[0].amt, left)
		f.emitPaid(e.Day, s.queue[0].cls, t, "fifo", refOf(e, NormName(name)))
		s.queue[0].amt -= t
		left -= t
		if s.queue[0].amt == 0 {
			s.queue = s.queue[1:]
		}
	}
	if left > 0 {
		s.advs = append(s.advs, advance{date: e.Day, amt: left, cash: true, ref: refOf(e, NormName(name))})
	}
}

func (f *fifo) defaultClass() class {
	if f.income {
		return class{cat: IncRetail}
	}
	return class{cat: CatGoods}
}

// refund: деньги вернулись (от поставщика) или ушли (покупателю). Деньги — это всегда строка: сначала гасятся авансы (денежный аванс даёт строку на дату своего платежа
// и обратную строку на дату возврата, безденежный возврат документом строки не порождал), остаток уменьшает расход (доход) категории последнего счёта контрагента, а
// не покрытая авансами часть увеличивает долг контрагента, как в книге (Кт 60, Дт 62), и дальше гасится обычными платежами.
func (f *fifo) refund(e Entry, a int64, name string) {
	if a < 0 {
		f.payment(e, -a, name)
		return
	}
	s := f.state(name)
	rem := a
	for i := range s.advs {
		if s.advs[i].cash && rem > 0 {
			t := min64(s.advs[i].amt, rem)
			s.advs[i].amt -= t
			rem -= t
			f.returnedAdvance(e, NormName(name), s.advs[i], t)
		}
	}
	left := rem
	for i := range s.advs {
		if !s.advs[i].cash && left > 0 {
			t := min64(s.advs[i].amt, left)
			s.advs[i].amt -= t
			left -= t
		}
	}
	kept := s.advs[:0]
	for _, ad := range s.advs {
		if ad.amt > 0 {
			kept = append(kept, ad)
		}
	}
	s.advs = kept
	if rem <= 0 {
		return
	}
	c := s.last
	if !s.has {
		c = f.defaultClass()
	}
	switch {
	case f.income:
		f.g.flow(e.Day, true, c.cat, -rem, "refund", refOf(e, NormName(name)))
	case c.excl != "":
		f.g.excl(e.Day, c.excl, rem)
	default:
		f.g.flow(e.Day, false, c.cat, -rem, "refund", refOf(e, NormName(name)))
	}
	if left > 0 {
		s.queue = append(s.queue, invoice{date: e.Day, amt: left, cls: c})
	}
}

// returnedAdvance: аванс, платёж по которому вернулся деньгами до счёта. Платёж и возврат остаются строками своих дат (деньги за месяц сходятся).
func (f *fifo) returnedAdvance(e Entry, cp string, ad advance, amt int64) {
	back := refOf(e, cp)
	if f.income {
		f.g.flow(ad.date, true, IncOther, amt, "advance", ad.ref)
		f.g.flow(e.Day, true, IncOther, -amt, "refund", back)
		return
	}
	f.g.flow(ad.date, false, CatCheck, amt, "advance", ad.ref)
	f.g.flow(e.Day, false, CatCheck, -amt, "refund", back)
}

func min64(a, b int64) int64 {
	if a < b {
		return a
	}
	return b
}

// finish строит остатки по дням, открытые счета и авансы на отсечку.
func (g *engine) finish() {
	var money, cash50 int64
	days := make([]time.Time, 0, len(g.delta))
	for d := range g.delta {
		days = append(days, d)
	}
	sort.Slice(days, func(i, j int) bool { return days[i].Before(days[j]) })
	for _, d := range days {
		if d.Before(g.o.WindowStart) {
			v := g.delta[d]
			money += v[0]
			cash50 += v[1]
		}
	}
	g.res.OpeningMoney, g.res.OpeningCash50 = money, cash50
	for d := g.o.WindowStart; !d.After(g.o.Cutoff); d = d.AddDate(0, 0, 1) {
		v := g.delta[d]
		money += v[0]
		cash50 += v[1]
		f := g.accountFlows[d]
		g.res.Balances = append(g.res.Balances, DayBalance{Date: d, Money: money, Cash50: cash50, Receipts: f[0], Payments: f[1]})
	}
	for _, f := range []*fifo{g.f60, g.f62} {
		for _, key := range f.order {
			s := f.cps[key]
			for _, ad := range s.advs {
				if ad.cash {
					if f.income {
						f.g.flow(ad.date, true, IncOther, ad.amt, "advance", ad.ref)
					} else {
						f.g.flow(ad.date, false, CatCheck, ad.amt, "advance", ad.ref)
						f.g.unrec(ad.date, "аванс поставщику без счёта", ad.amt)
					}
				}
				if f.income {
					g.res.AdvanceReceived[key] += ad.amt
				} else {
					g.res.AdvancePaid[key] += ad.amt
				}
			}
			for _, inv := range s.queue {
				item := OpenItem{Key: key, Date: inv.date, Amount: inv.amt}
				if f.income {
					g.res.Receivables = append(g.res.Receivables, item)
				} else {
					g.res.Payables = append(g.res.Payables, item)
				}
			}
		}
	}
	g.res.Order60, g.res.Order62 = g.f60.order, g.f62.order
	g.res.TaxCredit = g.taxCredit
	sort.SliceStable(g.res.Flows, func(i, j int) bool { return g.res.Flows[i].Date.Before(g.res.Flows[j].Date) })
}

// countDuplicates считает лишние копии проводок, совпавших во всех полях, включая субконто. Одна и та же запись, выгруженная дважды, это
// признак ошибки учёта или выгрузки; проводки без документа не сравниваются (у них нет опоры для «той же операции»).
func countDuplicates(es []Entry) (extra int, amount int64) {
	seen := map[string]int{}
	for _, e := range es {
		if deref(e.Doc) == "" || e.Amt() == 0 {
			continue
		}
		key := strings.Join([]string{
			entryBase(e), deref(e.SubDt), deref(e.SubKt), deref(e.Note),
			deref(e.SDt[0]), deref(e.SDt[1]), deref(e.SDt[2]), deref(e.SKt[0]), deref(e.SKt[1]), deref(e.SKt[2]),
		}, "\x1f")
		seen[key]++
		if seen[key] > 1 {
			extra++
			amount += e.Amt()
		}
	}
	return extra, amount
}
