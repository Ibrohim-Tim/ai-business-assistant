package chatllm

import (
	"sort"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// Общие помощники тестов: демо-клиент в тестовой базе и независимый расчёт по строкам генератора демо-данных (без SQL и без
// пакета reports). Форматирование сумм общее с кодом (format), всё остальное считается здесь циклами.

func seedDemo(t *testing.T) (*gorm.DB, uuid.UUID, demodata.Dataset) {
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

func backendOf(db *gorm.DB) *reports.Service { return &reports.Service{DB: db} }

func day(t time.Time) time.Time { return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC) }

type namedSum struct {
	name   string
	amount int64
}

func sortedSums(m map[string]int64) []namedSum {
	out := make([]namedSum, 0, len(m))
	for n, a := range m {
		out = append(out, namedSum{n, a})
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].amount != out[j].amount {
			return out[i].amount > out[j].amount
		}
		return out[i].name < out[j].name
	})
	return out
}

// indep — суммы демо-датасета, посчитанные по строкам генератора.
type indep struct {
	ds    demodata.Dataset
	asOf  time.Time
	first time.Time // первый день месяца as_of
}

func newIndep(ds demodata.Dataset) indep {
	m := indep{ds: ds}
	for _, b := range ds.Balances {
		if day(b.Date).After(m.asOf) {
			m.asOf = day(b.Date)
		}
	}
	m.first = time.Date(m.asOf.Year(), m.asOf.Month(), 1, 0, 0, 0, 0, time.UTC)
	return m
}

func (m indep) balance() int64 {
	for _, b := range m.ds.Balances {
		if day(b.Date).Equal(m.asOf) {
			return b.BalanceKopecks
		}
	}
	return 0
}

// month — границы месяца со сдвигом от месяца as_of (0 — этот месяц до as_of включительно, -1 — прошлый целиком, и так далее).
func (m indep) month(shift int) (from, to time.Time) {
	from = m.first.AddDate(0, shift, 0)
	to = from.AddDate(0, 1, -1)
	if shift == 0 {
		to = m.asOf
	}
	return from, to
}

func in(d, from, to time.Time) bool { d = day(d); return !d.Before(from) && !d.After(to) }

func (m indep) expenses(from, to time.Time) (total int64, byCat map[string]int64) {
	byCat = map[string]int64{}
	for _, e := range m.ds.Expenses {
		if in(e.Date, from, to) {
			total += e.AmountKopecks
			byCat[e.Category] += e.AmountKopecks
		}
	}
	return total, byCat
}

func (m indep) income(from, to time.Time) (total int64) {
	for _, i := range m.ds.Incomes {
		if in(i.Date, from, to) {
			total += i.AmountKopecks
		}
	}
	return total
}

// counterparties — должники и кредиторы датасета (имена) для проверки очистки имён в строках модели.
func (m indep) counterparties() []string {
	seen := map[string]bool{}
	var out []string
	for _, r := range m.ds.Receivables {
		if !seen[r.CounterpartyName] {
			seen[r.CounterpartyName] = true
			out = append(out, r.CounterpartyName)
		}
	}
	for _, p := range m.ds.Payables {
		if !seen[p.CounterpartyName] {
			seen[p.CounterpartyName] = true
			out = append(out, p.CounterpartyName)
		}
	}
	return out
}

// testutilToday — «сегодня» тестов для клиента без данных.
func testutilToday() time.Time { return time.Date(2026, time.September, 30, 12, 0, 0, 0, time.UTC) }

// receivables — дебиторка по строкам генератора: сумма, просрочка (срок раньше as_of), число должников.
func (m indep) receivables() (total, overdue int64, debtors int) {
	names := map[string]bool{}
	for _, r := range m.ds.Receivables {
		total += r.AmountKopecks
		names[r.CounterpartyName] = true
		if r.DueDate != nil && day(*r.DueDate).Before(m.asOf) {
			overdue += r.AmountKopecks
		}
	}
	return total, overdue, len(names)
}

// payables — кредиторка: сумма, просрочка и платежи на ближайшие 7 дней без просроченных.
func (m indep) payables() (total, overdue, week int64) {
	for _, p := range m.ds.Payables {
		total += p.AmountKopecks
		if p.DueDate == nil {
			continue
		}
		switch d := int(day(*p.DueDate).Sub(m.asOf).Hours() / 24); {
		case d < 0:
			overdue += p.AmountKopecks
		case d <= 7:
			week += p.AmountKopecks
		}
	}
	return total, overdue, week
}

// firstDeadlines — названия сроков самой ранней даты впереди (в день as_of срок ещё впереди).
func (m indep) firstDeadlines() (titles []string) {
	var first time.Time
	for _, d := range m.ds.Deadlines {
		due := day(d.DueDate)
		if due.Before(m.asOf) {
			continue
		}
		switch {
		case first.IsZero() || due.Before(first):
			first, titles = due, []string{d.Title}
		case due.Equal(first):
			titles = append(titles, d.Title)
		}
	}
	return titles
}
