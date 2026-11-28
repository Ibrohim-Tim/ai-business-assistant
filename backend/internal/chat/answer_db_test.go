package chat

import (
	"context"
	"sort"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/demodata"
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
