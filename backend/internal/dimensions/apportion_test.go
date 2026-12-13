package dimensions

import (
	"reflect"
	"testing"
)

func TestApportionKeepsEveryKopeck(t *testing.T) {
	cases := []struct {
		total   int64
		weights []int64
		want    []int64
	}{
		{1, []int64{1, 1, 1, 1}, []int64{1, 0, 0, 0}},
		{2, []int64{1, 1, 1, 1}, []int64{1, 1, 0, 0}},
		{3, []int64{1, 1, 1, 1}, []int64{1, 1, 1, 0}},
		{10, []int64{1, 1, 1}, []int64{4, 3, 3}},
		{100, []int64{1, 2, 3}, []int64{17, 33, 50}}, // остатки: 16,67 → 17; 33,33 → 33; 50 → 50
		{-5, []int64{1, 1, 1, 1}, []int64{-2, -1, -1, -1}},
		{0, []int64{3, 1}, []int64{0, 0}},
		{7, []int64{0, 0, 0}, []int64{7, 0, 0}},
		{5, []int64{0, 1, 0}, []int64{0, 5, 0}},
		{1_000_000_000_000_000, []int64{1_300_000_000_000, 700_000_000_000, 1}, nil},
	}
	for _, c := range cases {
		got := apportion(c.total, c.weights)
		var sum int64
		for _, g := range got {
			sum += g
		}
		if sum != c.total {
			t.Errorf("%d по %v: сумма %d", c.total, c.weights, sum)
		}
		if c.want != nil && !reflect.DeepEqual(got, c.want) {
			t.Errorf("%d по %v: %v, ожидалось %v", c.total, c.weights, got, c.want)
		}
	}
	if got := apportion(5, nil); len(got) != 0 {
		t.Errorf("без весов: %v", got)
	}
}

func TestChronologyNeverGrowsAfterPeakAndNeverFallsBefore(t *testing.T) {
	th := [3]int64{10, 20, 30}
	// пик в середине; декабрьский всплеск после пика новый магазин не открывает
	rev := []int64{5, 15, 25, 35, 25, 15, 5, 35, 5}
	got := chronology(rev, th, 0)
	want := []int{1, 2, 3, 4, 3, 2, 1, 1, 1}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("%v, ожидалось %v", got, want)
	}
	// до пика не падает: провал в середине подъёма держит прежнее число
	rev = []int64{25, 5, 35, 5}
	got = chronology(rev, th, 0)
	want = []int{3, 3, 4, 1}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("%v, ожидалось %v", got, want)
	}
	// порог не включается: выручка ровно на пороге магазин не добавляет
	if got := chronology([]int64{10}, th, 0); got[0] != 1 {
		t.Fatalf("на пороге: %v", got)
	}
}

func TestStoreShareRamp(t *testing.T) {
	late := storePlan{openIdx: 4, closeIdx: 9}
	early := storePlan{openIdx: 0, closeIdx: 9}
	const last = 20
	for i, want := range map[int]int64{4: 500, 5: 800, 6: 1000, 8: 1000, 9: 500} {
		if got := late.share(i, last); got != want {
			t.Errorf("поздний магазин, месяц %d: %d, ожидалось %d", i, got, want)
		}
	}
	// магазин, работавший с начала окна, не «разгоняется»
	if early.share(0, last) != 1000 || early.share(1, last) != 1000 || early.share(9, last) != 500 {
		t.Errorf("магазин с начала окна: %d %d %d", early.share(0, last), early.share(1, last), early.share(9, last))
	}
	// магазин, работающий до конца окна, в последний месяц не сокращается
	open := storePlan{openIdx: 4, closeIdx: last}
	if open.share(last, last) != 1000 {
		t.Errorf("до конца окна: %d", open.share(last, last))
	}
}

// Последние магазины не закрываются: пол числа магазинов держит их до конца окна и открывает с начала.
func TestChronologyFloorKeepsTheLastStores(t *testing.T) {
	th := [3]int64{10, 20, 30}
	got := chronology([]int64{5, 15, 25, 35, 25, 15, 5, 5}, th, 2)
	want := []int{2, 2, 3, 4, 3, 2, 2, 2}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("%v, ожидалось %v", got, want)
	}
}

// Одно и то же место с занятым именем получает другое: ФИО в справочнике не повторяются.
func TestEmployeeNamesNeverRepeat(t *testing.T) {
	used := map[string]bool{}
	seen := map[string]bool{}
	for i := 0; i < 50; i++ {
		name := employeeName(7, 0, used) // тот же номер, имя занято: ищется следующее
		if seen[name] {
			t.Fatalf("имя %q выдано дважды", name)
		}
		seen[name] = true
	}
}
