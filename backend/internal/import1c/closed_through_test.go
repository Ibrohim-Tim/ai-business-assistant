package import1c

import (
	"reflect"
	"strings"
	"testing"
)

const c8Check = "С8 счёт 90: результат оборотов и закрытие 90→99"

// world(): закрытие 90→99 есть за январь–апрель 2023; ломаем закрытие марта на копейку.
func worldWithABrokenMarch() []Entry {
	es := world()
	for i := range es {
		if es[i].KtCode() == "99.01.1" && es[i].Date == "2023-03-31" {
			a := es[i].Amt() + 1
			es[i].Amount = &a
		}
	}
	return es
}

func controlWith(t *testing.T, closedThrough string) ControlResult {
	t.Helper()
	o := testOpts
	o.ClosedThrough = closedThrough
	es := worldWithABrokenMarch()
	r := mustRun(t, es, o)
	al := NewAliases()
	al.Assign(r)
	return Control(es, o, r, al, BuildRows(r, al))
}

func TestC8ComparesOnlyMonthsUpToTheClosedOne(t *testing.T) {
	if c := controlWith(t, ""); !controlHas(c, "С8") {
		t.Fatalf("без ограничения расхождение марта должно ловиться: %v", c.Findings)
	}
	c := controlWith(t, "2023-02")
	if controlHas(c, "С8") {
		t.Errorf("март не закрыт по заявлению: С8 его не сверяет: %v", c.Findings)
	}
	if n := c.Compared[c8Check]; n != 2 {
		t.Errorf("сверено месяцев %d, ожидалось 2 (январь, февраль)", n)
	}
	if c := controlWith(t, "2023-03"); !controlHas(c, "С8") {
		t.Errorf("март закрыт по заявлению: расхождение должно ловиться: %v", c.Findings)
	}
	if c := controlWith(t, "2023-04"); !controlHas(c, "С8") {
		t.Errorf("апрель закрыт: март тоже сверяется: %v", c.Findings)
	}
}

func TestC8AccrualSummaryCountsOnlyVerifiedMonths(t *testing.T) {
	all := controlWith(t, "")
	upTo := controlWith(t, "2023-02")
	if all.Accrual["2023"][2] == upTo.Accrual["2023"][2] {
		t.Errorf("закрытие 90→99 в справке должно считаться только за сверенные месяцы: %v и %v", all.Accrual, upTo.Accrual)
	}
	if upTo.Accrual["2023"][0] != all.Accrual["2023"][0] {
		t.Errorf("выручка по 90.01 в справке не зависит от закрытия: %v и %v", all.Accrual, upTo.Accrual)
	}
}

func TestControlListsTheUnverifiedMonths(t *testing.T) {
	c := controlWith(t, "2023-02")
	want := []string{"2023-03", "2023-04", "2023-05", "2023-06", "2023-07", "2023-08", "2023-09", "2023-10", "2023-11", "2023-12"}
	if !reflect.DeepEqual(c.Unverified, want) {
		t.Errorf("непроверенные месяцы: %v", c.Unverified)
	}
	if got := controlWith(t, "").Unverified; len(got) != 0 {
		t.Errorf("без ClosedThrough непроверенных нет: %v", got)
	}
}

func TestUnverifiedMonths(t *testing.T) {
	cases := []struct {
		name string
		o    Options
		want []string
	}{
		{"пусто без заявления", Options{WindowStart: Day(2026, 1, 1), Cutoff: Day(2026, 6, 30)}, nil},
		{"после закрытого и до месяца отсечки", Options{WindowStart: Day(2026, 1, 1), Cutoff: Day(2026, 6, 30), ClosedThrough: "2026-04"}, []string{"2026-05", "2026-06"}},
		{"отсечка в середине месяца: месяц отсечки входит", Options{WindowStart: Day(2026, 1, 1), Cutoff: Day(2026, 6, 15), ClosedThrough: "2026-04"}, []string{"2026-05", "2026-06"}},
		{"отсечка в первый день месяца: этот месяц тоже не сверен", Options{WindowStart: Day(2026, 1, 1), Cutoff: Day(2026, 7, 1), ClosedThrough: "2026-05"}, []string{"2026-06", "2026-07"}},
		{"закрыт последний полный месяц", Options{WindowStart: Day(2026, 1, 1), Cutoff: Day(2026, 6, 30), ClosedThrough: "2026-06"}, nil},
		{"закрытый месяц раньше окна: месяцы окна все не сверены", Options{WindowStart: Day(2026, 3, 1), Cutoff: Day(2026, 4, 30), ClosedThrough: "2025-12"}, []string{"2026-03", "2026-04"}},
		{"через границу года", Options{WindowStart: Day(2025, 1, 1), Cutoff: Day(2026, 2, 28), ClosedThrough: "2025-11"}, []string{"2025-12", "2026-01", "2026-02"}},
		{"неверный формат", Options{WindowStart: Day(2026, 1, 1), Cutoff: Day(2026, 6, 30), ClosedThrough: "апрель"}, nil},
	}
	for _, c := range cases {
		if got := UnverifiedMonths(c.o); !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s: %v, ожидалось %v", c.name, got, c.want)
		}
	}
}

func TestValidateClosedThrough(t *testing.T) {
	o := Options{WindowStart: Day(2026, 1, 1), Cutoff: Day(2026, 6, 15)}
	for _, bad := range []string{"", "2026-6", "2026-13", "апрель", "2026-06-30", "2026-06", "2026-07", "2027-01"} {
		o.ClosedThrough = bad
		if err := ValidateClosedThrough(o); err == nil {
			t.Errorf("%q должно отвергаться (июнь ещё не закончился на отсечку 15.06)", bad)
		}
	}
	for _, ok := range []string{"2026-05", "2026-01", "2025-12"} {
		o.ClosedThrough = ok
		if err := ValidateClosedThrough(o); err != nil {
			t.Errorf("%q допустимо: %v", ok, err)
		}
	}
	o.Cutoff = Day(2026, 6, 30)
	o.ClosedThrough = "2026-06"
	if err := ValidateClosedThrough(o); err != nil {
		t.Errorf("июнь закончился ровно на отсечку 30.06: %v", err)
	}
	o.ClosedThrough = "2026-7"
	if err := ValidateClosedThrough(o); err == nil || !strings.Contains(err.Error(), "ГГГГ-ММ") {
		t.Errorf("сообщение о формате: %v", err)
	}
}
