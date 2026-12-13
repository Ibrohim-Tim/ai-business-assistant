package chat

import (
	"context"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/forecast"
	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// Тесты с базой (тестовая база `TEST_DATABASE_URL`, `go test ./internal/chat`; без базы запускать с `-skip 'TestБД'`).
// Ответ чата на демо-датасете сверяется с расчётом ПРЯМО по строкам генератора, без SQL и без пакета reports: суммы, число
// должников, окна платежей и остатки считаются здесь циклами. Форматирование (format.Rubles и др.) общее с кодом ответа.

func seedDemoClient(t *testing.T) (*gorm.DB, uuid.UUID, demodata.Dataset) {
	t.Helper()
	db := testutil.NewDB(t)
	ds := demodata.Generate()
	if _, err := demodata.Seed(db, ds, false); err != nil {
		t.Fatalf("демо-данные: %v", err)
	}
	var c models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&c).Error; err != nil {
		t.Fatalf("демо-клиент: %v", err)
	}
	return db, c.ID, ds
}

func utcDay(t time.Time) time.Time {
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
}

func daysBetween(from, to time.Time) int { return int(utcDay(to).Sub(utcDay(from)).Hours() / 24) }

// independentMoney — суммы по долгам и остатку, посчитанные по строкам генератора.
type independentMoney struct {
	asOf              time.Time
	balance           int64
	change30          int64
	hasChange30       bool
	recTotal, recOver int64
	recOver30         int64
	recDebtors        []debtorSum
	recOverDebtors    []debtorSum
	payTotal, payOver int64
	payWeek           int64
	payCreditors      []debtorSum
	firstDeadline     time.Time
	deadlinesAhead    int
}

type debtorSum struct {
	name   string
	amount int64
}

func sumsByName(m map[string]int64) []debtorSum {
	out := make([]debtorSum, 0, len(m))
	for n, a := range m {
		out = append(out, debtorSum{n, a})
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].amount != out[j].amount {
			return out[i].amount > out[j].amount
		}
		return out[i].name < out[j].name
	})
	return out
}

func independent(ds demodata.Dataset) independentMoney {
	var m independentMoney
	for _, b := range ds.Balances {
		if utcDay(b.Date).After(m.asOf) {
			m.asOf = utcDay(b.Date)
			m.balance = b.BalanceKopecks
		}
	}
	for _, b := range ds.Balances {
		if utcDay(b.Date).Equal(m.asOf.AddDate(0, 0, -30)) {
			m.change30 = m.balance - b.BalanceKopecks
			m.hasChange30 = true
		}
	}
	rec, recOver := map[string]int64{}, map[string]int64{}
	for _, r := range ds.Receivables {
		m.recTotal += r.AmountKopecks
		rec[r.CounterpartyName] += r.AmountKopecks
		if r.DueDate != nil && daysBetween(*r.DueDate, m.asOf) > 0 {
			m.recOver += r.AmountKopecks
			recOver[r.CounterpartyName] += r.AmountKopecks
			if daysBetween(*r.DueDate, m.asOf) > 30 {
				m.recOver30 += r.AmountKopecks
			}
		}
	}
	m.recDebtors, m.recOverDebtors = sumsByName(rec), sumsByName(recOver)
	pay := map[string]int64{}
	for _, p := range ds.Payables {
		m.payTotal += p.AmountKopecks
		pay[p.CounterpartyName] += p.AmountKopecks
		if p.DueDate != nil {
			d := daysBetween(m.asOf, *p.DueDate)
			switch {
			case d < 0:
				m.payOver += p.AmountKopecks
			case d <= 7:
				m.payWeek += p.AmountKopecks
			}
		}
	}
	m.payCreditors = sumsByName(pay)
	for _, d := range ds.Deadlines {
		if !utcDay(d.DueDate).Before(m.asOf) {
			m.deadlinesAhead++
			if m.firstDeadline.IsZero() || utcDay(d.DueDate).Before(m.firstDeadline) {
				m.firstDeadline = utcDay(d.DueDate)
			}
		}
	}
	return m
}

// Эталон независимого расчёта сверяется с цифрами из ТЗ (остаток ≈ 1,5 млн ₽ на 29 сентября 2026), чтобы сам расчёт не врал.
func TestНезависимыйРасчётПохожНаДемо(t *testing.T) {
	m := independent(demodata.Generate())
	if !m.asOf.Equal(time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC)) {
		t.Fatalf("as_of по строкам генератора %s", m.asOf.Format("2006-01-02"))
	}
	if m.balance < 1_000_000_00 || m.balance > 2_000_000_00 {
		t.Errorf("остаток %d коп. вне ожидаемых 1–2 млн ₽", m.balance)
	}
}

func TestБДОтветыПротивНезависимогоРасчёта(t *testing.T) {
	db, id, ds := seedDemoClient(t)
	m := independent(ds)
	asm := NewAssembler(&reports.Service{DB: db})
	today := m.asOf.AddDate(0, 0, 1)
	do := func(i Intent) Answer {
		a, err := asm.Answer(context.Background(), id, Result{Status: StatusRouted, Intent: i}, today)
		if err != nil {
			t.Fatalf("%s: %v", i, err)
		}
		if a.Status != AnswerOK || a.AsOf == nil || !a.AsOf.Equal(m.asOf) {
			t.Fatalf("%s: %+v", i, a)
		}
		return a
	}

	if a := do(BalanceNow); a.Headline.Value != format.Rubles(m.balance) {
		t.Errorf("остаток %q, ждали %q", a.Headline.Value, format.Rubles(m.balance))
	}
	if m.hasChange30 {
		a := do(BalanceChange)
		want := format.Rubles(m.change30)
		if m.change30 > 0 {
			want = "+" + want
		}
		if a.Headline.Value != want {
			t.Errorf("изменение остатка %q, ждали %q", a.Headline.Value, want)
		}
	}

	a := do(ReceivablesTotal)
	if a.Headline.Value != format.Rubles(m.recTotal) {
		t.Errorf("дебиторка %q, ждали %q", a.Headline.Value, format.Rubles(m.recTotal))
	}
	sameDebtors(t, "дебиторка", a.Items, m.recDebtors)

	a = do(ReceivablesOverdue)
	if m.recOver > 0 {
		if a.Headline.Value != format.Rubles(m.recOver) {
			t.Errorf("просроченная дебиторка %q, ждали %q", a.Headline.Value, format.Rubles(m.recOver))
		}
		sameDebtors(t, "просрочка дебиторки", a.Items, m.recOverDebtors)
	}

	a = do(PayablesTotal)
	if a.Headline.Value != format.Rubles(m.payTotal) {
		t.Errorf("кредиторка %q, ждали %q", a.Headline.Value, format.Rubles(m.payTotal))
	}
	sameDebtors(t, "кредиторка", a.Items, m.payCreditors)

	if a := do(PayablesOverdue); m.payOver > 0 && a.Headline.Value != format.Rubles(m.payOver) {
		t.Errorf("просроченная кредиторка %q, ждали %q", a.Headline.Value, format.Rubles(m.payOver))
	}
	if a := do(PayablesDueWeek); m.payWeek > 0 && a.Headline.Value != format.Rubles(m.payWeek) {
		t.Errorf("платежи на неделю %q, ждали %q", a.Headline.Value, format.Rubles(m.payWeek))
	}

	if m.deadlinesAhead > 0 {
		a := do(DeadlinesNext)
		want := format.DayMonth(m.firstDeadline) + ", " + format.DaysUntil(daysBetween(m.asOf, m.firstDeadline))
		if a.Headline.Value != want {
			t.Errorf("ближайший срок %q, ждали %q", a.Headline.Value, want)
		}
	}
}

func sameDebtors(t *testing.T, what string, got []Item, want []debtorSum) {
	t.Helper()
	n := len(want)
	if n > maxItems {
		n = maxItems
	}
	if len(got) != n {
		t.Errorf("%s: строк %d, ждали %d", what, len(got), n)
		return
	}
	for i := 0; i < n; i++ {
		if got[i].Name != want[i].name || got[i].Amount != format.Rubles(want[i].amount) {
			t.Errorf("%s, строка %d: %q %q, ждали %q %q", what, i, got[i].Name, got[i].Amount, want[i].name, format.Rubles(want[i].amount))
		}
	}
}

// Клиент без данных получает «данных пока нет», а чужого клиента не видит: ответ демо-клиента не содержит чужих данных и
// наоборот.
func TestБДПустойКлиентИИзоляция(t *testing.T) {
	db, demoID, ds := seedDemoClient(t)
	m := independent(ds)
	other := testutil.CreateClient(t, db, "Другая компания", "Торговля")
	asm := NewAssembler(&reports.Service{DB: db})
	today := m.asOf.AddDate(0, 0, 1)
	for _, in := range []Intent{BalanceNow, BalanceChange, ReceivablesTotal, ReceivablesOverdue, PayablesTotal, PayablesOverdue, PayablesDueWeek, DeadlinesNext} {
		a, err := asm.Answer(context.Background(), other.ID, Result{Status: StatusRouted, Intent: in}, today)
		if err != nil || a.Status != AnswerNoData || a.Headline != nil || len(a.Items) != 0 {
			t.Errorf("%s: пустой клиент: %+v, %v", in, a, err)
		}
	}

	// другой клиент с одним снимком и одним долгом: его ответы свои
	if err := db.Create(&models.BalanceSnapshot{ClientID: other.ID, Date: m.asOf, BalanceKopecks: 12_300}).Error; err != nil {
		t.Fatal(err)
	}
	due := m.asOf.AddDate(0, 0, -5)
	if err := db.Create(&models.Receivable{ClientID: other.ID, CounterpartyName: "Единственный должник", AmountKopecks: 77_700, DueDate: &due}).Error; err != nil {
		t.Fatal(err)
	}
	b, _ := asm.Answer(context.Background(), other.ID, Result{Status: StatusRouted, Intent: BalanceNow}, today)
	if b.Headline.Value != format.Rubles(12_300) {
		t.Errorf("остаток другого клиента %q", b.Headline.Value)
	}
	r, _ := asm.Answer(context.Background(), other.ID, Result{Status: StatusRouted, Intent: ReceivablesTotal}, today)
	if len(r.Items) != 1 || r.Items[0].Name != "Единственный должник" || r.Headline.Value != format.Rubles(77_700) {
		t.Errorf("дебиторка другого клиента: %+v", r)
	}
	d, _ := asm.Answer(context.Background(), demoID, Result{Status: StatusRouted, Intent: ReceivablesTotal}, today)
	for _, it := range d.Items {
		if it.Name == "Единственный должник" {
			t.Errorf("демо-клиент увидел чужого должника")
		}
	}
	if d.Headline.Value != format.Rubles(m.recTotal) {
		t.Errorf("демо-дебиторка изменилась после появления другого клиента: %q", d.Headline.Value)
	}
}

// Печатает значения независимого расчёта для просмотра глазами (go test -v -run TestНезависимыйРасчётПохожНаДемо).
func TestНезависимыйРасчётПечатаетЗначения(t *testing.T) {
	m := independent(demodata.Generate())
	t.Logf("as_of %s; остаток %s; изменение за 30 дней %s (известно %v)", m.asOf.Format("2006-01-02"), format.Rubles(m.balance), format.Rubles(m.change30), m.hasChange30)
	t.Logf("дебиторка %s, просрочено %s (больше 30 дней %s), должников %d, просроченных должников %d", format.Rubles(m.recTotal), format.Rubles(m.recOver), format.Rubles(m.recOver30), len(m.recDebtors), len(m.recOverDebtors))
	t.Logf("кредиторка %s, просрочено %s, на 7 дней %s, кредиторов %d; сроков впереди %d", format.Rubles(m.payTotal), format.Rubles(m.payOver), format.Rubles(m.payWeek), len(m.payCreditors), m.deadlinesAhead)
	if len(m.recDebtors) == 0 || len(m.payCreditors) == 0 || m.recTotal <= 0 || m.payTotal <= 0 {
		t.Errorf("в демо-данных нет дебиторки или кредиторки")
	}
}

// ---- расходы, выручка, прибыль и запас хода (этап 3б)

// independentSpend — суммы за этот и прошлый месяц и запас хода, посчитанные по строкам генератора.
type independentSpend struct {
	asOf                     time.Time
	expThis, expPrevSlice    int64
	expLast                  int64
	incomeThis, incomeLast   int64
	incomePrevSlice          int64
	catsThis                 []debtorSum // статьи расходов этого месяца: сумма по убыванию, затем имя
	runwayDays               int
	runwayDaily              int64
	profitThis, profitPrevSl int64
}

func independentSpendOf(ds demodata.Dataset) independentSpend {
	m := independent(ds)
	s := independentSpend{asOf: m.asOf}
	first := time.Date(m.asOf.Year(), m.asOf.Month(), 1, 0, 0, 0, 0, time.UTC)
	prevFirst := first.AddDate(0, -1, 0)
	prevSliceTo := prevFirst.AddDate(0, 0, m.asOf.Day()-1) // срез прошлого месяца той же длины
	lastTo := first.AddDate(0, 0, -1)
	in := func(d, from, to time.Time) bool {
		d = utcDay(d)
		return !d.Before(from) && !d.After(to)
	}
	cats := map[string]int64{}
	for _, e := range ds.Expenses {
		switch {
		case in(e.Date, first, m.asOf):
			s.expThis += e.AmountKopecks
			cats[e.Category] += e.AmountKopecks
		}
		if in(e.Date, prevFirst, prevSliceTo) {
			s.expPrevSlice += e.AmountKopecks
		}
		if in(e.Date, prevFirst, lastTo) {
			s.expLast += e.AmountKopecks
		}
	}
	for _, i := range ds.Incomes {
		if in(i.Date, first, m.asOf) {
			s.incomeThis += i.AmountKopecks
		}
		if in(i.Date, prevFirst, lastTo) {
			s.incomeLast += i.AmountKopecks
		}
		if in(i.Date, prevFirst, prevSliceTo) {
			s.incomePrevSlice += i.AmountKopecks
		}
	}
	s.catsThis = sumsByName(cats)
	s.profitThis = s.incomeThis - s.expThis
	s.profitPrevSl = s.incomePrevSlice - s.expPrevSlice

	// запас хода: три завершённых месяца подряд перед текущим
	var expense int64
	totalDays := 0
	for k := 1; k <= 3; k++ {
		from := first.AddDate(0, -k, 0)
		to := from.AddDate(0, 1, -1)
		totalDays += int(to.Sub(from).Hours()/24) + 1
		for _, e := range ds.Expenses {
			if in(e.Date, from, to) {
				expense += e.AmountKopecks
			}
		}
	}
	if expense > 0 {
		s.runwayDaily = expense / int64(totalDays)
		s.runwayDays = int(m.balance * int64(totalDays) / expense)
	}
	return s
}

func TestНезависимыйРасчётРасходовПохожНаДемо(t *testing.T) {
	s := independentSpendOf(demodata.Generate())
	t.Logf("расходы сентября %s, прошлого месяца %s, среза августа %s; выручка сентября %s; прибыль сентября %s, среза августа %s; запас хода %d дней, %s в день",
		format.Rubles(s.expThis), format.Rubles(s.expLast), format.Rubles(s.expPrevSlice), format.Rubles(s.incomeThis),
		format.Rubles(s.profitThis), format.Rubles(s.profitPrevSl), s.runwayDays, format.Rubles(s.runwayDaily))
	// ТЗ (сквозной прогон 2026-10-31): прибыль сентября 258 тыс. ₽ и августа 343 тыс. ₽, запас хода ≈ 21 день
	if p := s.profitThis; p < 200_000_00 || p > 300_000_00 {
		t.Errorf("прибыль сентября %s вне ожидаемых 200–300 тыс. ₽", format.Rubles(p))
	}
	if s.runwayDays < 15 || s.runwayDays > 30 {
		t.Errorf("запас хода %d дней вне ожидаемых 15–30", s.runwayDays)
	}
	if len(s.catsThis) < 3 {
		t.Errorf("статей расходов сентября %d", len(s.catsThis))
	}
}

func TestБДРасходыПрибыльЗапасХодаПротивНезависимогоРасчёта(t *testing.T) {
	db, id, ds := seedDemoClient(t)
	s := independentSpendOf(ds)
	asm := NewAssembler(&reports.Service{DB: db})
	today := s.asOf.AddDate(0, 0, 1)
	do := func(i Intent, period string) Answer {
		a, err := asm.Answer(context.Background(), id, Result{Status: StatusRouted, Intent: i, Period: period}, today)
		if err != nil || a.Status != AnswerOK || a.AsOf == nil || !a.AsOf.Equal(s.asOf) {
			t.Fatalf("%s: %+v, %v", i, a, err)
		}
		return a
	}

	a := do(ExpensesTotal, PeriodThisMonth)
	if a.Headline.Value != format.Rubles(s.expThis) || a.Headline.Label != "Расходы с 1 по 29 сентября" {
		t.Errorf("расходы за месяц: %+v, ждали %s", a.Headline, format.Rubles(s.expThis))
	}
	for i := 0; i < summaryCategories && i < len(s.catsThis); i++ {
		if a.Items[i].Name != s.catsThis[i].name || a.Items[i].Amount != format.Rubles(s.catsThis[i].amount) {
			t.Errorf("статья %d: %+v, ждали %+v", i, a.Items[i], s.catsThis[i])
		}
	}
	if a := do(ExpensesTotal, PeriodLastMonth); a.Headline.Value != format.Rubles(s.expLast) || a.Headline.Label != "Расходы за август 2026" {
		t.Errorf("расходы за прошлый месяц: %+v, ждали %s", a.Headline, format.Rubles(s.expLast))
	}
	if a := do(ExpensesTop, PeriodThisMonth); len(a.Items) != min(topCategories, len(s.catsThis)) {
		t.Errorf("статей на что уходят деньги: %d", len(a.Items))
	}

	// изменение расходов: сумма прошлого периода и слово по независимому проценту (далеко от порога)
	a = do(ExpensesChange, PeriodThisMonth)
	if want := "В предыдущем периоде (с 1 по 29 августа): " + format.Rubles(s.expPrevSlice) + "."; a.Notes[0] != want {
		t.Errorf("прошлый период: %q, ждали %q", a.Notes[0], want)
	}
	if s.expPrevSlice > 0 {
		bps := (s.expThis - s.expPrevSlice) * 10000 / s.expPrevSlice
		verb := "Расходы существенно не изменились"
		switch {
		case bps > expensesNoChangeBps+50:
			verb = "Расходы выросли на"
		case bps < -(expensesNoChangeBps + 50):
			verb = "Расходы снизились на"
		case bps > expensesNoChangeBps-50 || bps < -(expensesNoChangeBps-50):
			verb = "" // у самого порога округление может сдвинуть слово: не проверяем
		}
		if verb != "" && !strings.HasPrefix(a.Notes[1], verb) {
			t.Errorf("изменение %d б.п.: %q, ждали начало %q", bps, a.Notes[1], verb)
		}
	}

	if a := do(IncomeTotal, PeriodThisMonth); a.Headline.Value != format.Rubles(s.incomeThis) {
		t.Errorf("выручка: %q, ждали %s", a.Headline.Value, format.Rubles(s.incomeThis))
	}
	a = do(ProfitTotal, PeriodThisMonth)
	wantLabel, wantValue := "Прибыль", s.profitThis
	if s.profitThis < 0 {
		wantLabel, wantValue = "Убыток", -s.profitThis
	}
	if !strings.HasPrefix(a.Headline.Label, wantLabel) || a.Headline.Value != format.Rubles(wantValue) {
		t.Errorf("прибыль: %+v, ждали %s %s", a.Headline, wantLabel, format.Rubles(wantValue))
	}
	a = do(ProfitChange, PeriodThisMonth)
	if want := "В предыдущем периоде (с 1 по 29 августа): прибыль " + format.Rubles(s.profitPrevSl) + "."; s.profitPrevSl >= 0 && a.Notes[2] != want {
		t.Errorf("прибыль прошлого периода: %q, ждали %q", a.Notes[2], want)
	}

	a = do(BalanceRunway, "")
	if a.Headline == nil || a.Headline.Value != format.Days(s.runwayDays) {
		t.Errorf("запас хода: %+v, ждали %s", a.Headline, format.Days(s.runwayDays))
	}
	if want := "Остаток " + format.Rubles(independent(ds).balance) + ", средние расходы за три последних месяца " + format.Rubles(s.runwayDaily) + " в день."; a.Notes[0] != want {
		t.Errorf("основание запаса хода: %q, ждали %q", a.Notes[0], want)
	}

	if a := do(Overview, ""); a.Message == "" {
		t.Errorf("«как дела» без текста")
	}
}

// Пустой клиент и чужие данные для расходов, прибыли и запаса хода.
func TestБДПустойКлиентИИзоляцияРасходов(t *testing.T) {
	db, demoID, ds := seedDemoClient(t)
	s := independentSpendOf(ds)
	other := testutil.CreateClient(t, db, "Другая компания", "Торговля")
	asm := NewAssembler(&reports.Service{DB: db})
	today := s.asOf.AddDate(0, 0, 1)
	for _, in := range []Intent{ExpensesTotal, ExpensesChange, ExpensesTop, IncomeTotal, ProfitTotal, ProfitChange, BalanceRunway, Overview} {
		r := Result{Status: StatusRouted, Intent: in}
		if infoOf(in).HasPeriod {
			r.Period = PeriodThisMonth
		}
		a, err := asm.Answer(context.Background(), other.ID, r, today)
		if err != nil || a.Status != AnswerNoData || a.Headline != nil || len(a.Items) != 0 {
			t.Errorf("%s: пустой клиент: %+v, %v", in, a, err)
		}
	}
	// у другого клиента один снимок и один расход: его ответ только про него
	if err := db.Create(&models.BalanceSnapshot{ClientID: other.ID, Date: s.asOf, BalanceKopecks: 500_000}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Expense{ClientID: other.ID, Category: "Единственная статья", AmountKopecks: 123_400, Date: s.asOf}).Error; err != nil {
		t.Fatal(err)
	}
	a, err := asm.Answer(context.Background(), other.ID, Result{Status: StatusRouted, Intent: ExpensesTotal, Period: PeriodThisMonth}, today)
	if err != nil || a.Headline == nil || a.Headline.Value != format.Rubles(123_400) || len(a.Items) != 1 || a.Items[0].Name != "Единственная статья" {
		t.Errorf("расходы другого клиента: %+v, %v", a, err)
	}
	d, err := asm.Answer(context.Background(), demoID, Result{Status: StatusRouted, Intent: ExpensesTotal, Period: PeriodThisMonth}, today)
	if err != nil || d.Headline.Value != format.Rubles(s.expThis) {
		t.Errorf("расходы демо-клиента изменились: %+v, %v", d, err)
	}
	for _, it := range d.Items {
		if it.Name == "Единственная статья" {
			t.Errorf("демо-клиент увидел чужую статью")
		}
	}
}

// Итоги периода на демо-датасете против расчёта по строкам генератора: доходы, расходы, прибыль, остаток и статья, изменившаяся сильнее всего.
func TestБДИтогиПериодаПротивНезависимогоРасчёта(t *testing.T) {
	db, id, ds := seedDemoClient(t)
	s := independentSpendOf(ds)
	m := independent(ds)
	asm := NewAssembler(&reports.Service{DB: db})
	today := s.asOf.AddDate(0, 0, 1)
	do := func(period string) Answer {
		a, err := asm.Answer(context.Background(), id, Result{Status: StatusRouted, Intent: PeriodSummary, Period: period}, today)
		if err != nil || a.Status != AnswerOK || a.Headline == nil {
			t.Fatalf("%s: %+v, %v", period, a, err)
		}
		return a
	}
	balanceNote := "Остаток на счетах на " + format.DayMonth(s.asOf) + ": " + format.Rubles(m.balance) + "."

	for _, c := range []struct {
		period         string
		income, expens int64
	}{
		{PeriodThisMonth, s.incomeThis, s.expThis},
		{PeriodLastMonth, s.incomeLast, s.expLast},
	} {
		a := do(c.period)
		profit := c.income - c.expens
		wantLabel, wantValue := "Прибыль", profit
		if profit < 0 {
			wantLabel, wantValue = "Убыток", -profit
		}
		if !strings.HasPrefix(a.Headline.Label, wantLabel) || a.Headline.Value != format.Rubles(wantValue) {
			t.Errorf("%s: %+v, ждали %s %s", c.period, a.Headline, wantLabel, format.Rubles(wantValue))
		}
		if want := "Доходы: " + format.Rubles(c.income) + ", расходы: " + format.Rubles(c.expens) + "."; a.Notes[0] != want {
			t.Errorf("%s: %q, ждали %q", c.period, a.Notes[0], want)
		}
		if got := a.Notes[len(a.Notes)-1]; got != balanceNote {
			t.Errorf("%s: остаток %q, ждали %q", c.period, got, balanceNote)
		}
	}

	// главное изменение этого месяца: статья с наибольшим модулем изменения к срезу прошлого месяца той же длины
	first := time.Date(s.asOf.Year(), s.asOf.Month(), 1, 0, 0, 0, 0, time.UTC)
	prevFirst := first.AddDate(0, -1, 0)
	prevTo := prevFirst.AddDate(0, 0, s.asOf.Day()-1)
	now, prev := map[string]int64{}, map[string]int64{}
	for _, e := range ds.Expenses {
		d := utcDay(e.Date)
		if !d.Before(first) && !d.After(s.asOf) {
			now[e.Category] += e.AmountKopecks
		}
		if !d.Before(prevFirst) && !d.After(prevTo) {
			prev[e.Category] += e.AmountKopecks
		}
	}
	best, bestAbs := "", int64(0)
	names := map[string]bool{}
	for n := range now {
		names[n] = true
	}
	for n := range prev {
		names[n] = true
	}
	for n := range names {
		ch := now[n] - prev[n]
		if ch < 0 {
			ch = -ch
		}
		if ch > bestAbs || ch == bestAbs && ch > 0 && n < best {
			best, bestAbs = n, ch
		}
	}
	a := do(PeriodThisMonth)
	if bestAbs > 0 {
		if len(a.Items) != 1 || a.Items[0].Name != best || !strings.Contains(a.Items[0].Amount, format.Rubles(bestAbs)) {
			t.Errorf("главное изменение: %+v, ждали %s на %s", a.Items, best, format.Rubles(bestAbs))
		}
	}
}

// Чат называет разрыв тем же предложением прогноза, что экран «Деньги» и карточка «Обзора»: на демо (разрыва нет) и на синтетике с
// разрывом (по базе, через настоящие отчёты).
func TestБДОтветыПроРазрывСовпадаютСВердиктомПрогноза(t *testing.T) {
	db, demoID, ds := seedDemoClient(t)
	svc := &reports.Service{DB: db}
	asm := NewAssembler(svc)
	asOf := independentSpendOf(ds).asOf

	gap := testutil.CreateClient(t, db, "Чат: разрыв", "")
	if err := db.Create(&models.BalanceSnapshot{ClientID: gap.ID, Date: asOf, BalanceKopecks: 100_000}).Error; err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 3; i++ {
		due := asOf.AddDate(0, 0, -(5 + i))
		p := models.Payable{ClientID: gap.ID, CounterpartyName: "Поставщик " + string(rune('A'+i)), AmountKopecks: 4_000_000, DueDate: &due}
		if err := db.Create(&p).Error; err != nil {
			t.Fatal(err)
		}
	}
	for name, id := range map[string]uuid.UUID{"демо": demoID, "с разрывом": gap.ID} {
		fc, err := svc.Forecast(context.Background(), id, 30)
		if err != nil || fc.Verdict == nil {
			t.Fatalf("%s: %v", name, err)
		}
		if name == "с разрывом" && fc.Verdict.Kind == forecast.VerdictEnough {
			t.Fatalf("синтетика должна давать разрыв: %+v", fc.Verdict)
		}
		for _, intent := range []Intent{BalanceRunway, BalanceForecast} {
			a, err := asm.Answer(context.Background(), id, Result{Status: StatusRouted, Intent: intent, Horizon: 30}, asOf.AddDate(0, 0, 1))
			if err != nil || a.Status != AnswerOK {
				t.Fatalf("%s %s: %+v %v", name, intent, a, err)
			}
			found := false
			for _, n := range a.Notes {
				found = found || strings.HasSuffix(n, fc.Verdict.Text)
			}
			if !found {
				t.Errorf("%s %s: в заметках нет предложения вердикта %q: %q", name, intent, fc.Verdict.Text, a.Notes)
			}
		}
	}
}
