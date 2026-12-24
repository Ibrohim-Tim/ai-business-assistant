package import1c

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

// Выдуманные данные: магазины A и B, суммы условные.

func exclusionsFile(items ...string) string {
	return `{"version":1,"sales_exclusions":[` + strings.Join(items, ",") + `]}`
}

func ex(store, date string, kop int64) string {
	return fmt.Sprintf(`{"store":%q,"date":%q,"amount_kopecks":%d}`, store, date, kop)
}

func TestSalesExclusionsAreParsedAndFilteredByStore(t *testing.T) {
	r, err := ParseRules([]byte(exclusionsFile(ex("A", "2026-03-05", 10247300), ex("B", "2026-03-06", 500000), ex("A", "2026-03-07", 99))))
	if err != nil {
		t.Fatal(err)
	}
	if len(r.SalesExclusions) != 3 || !r.SalesExclusions[0].Day.Equal(time.Date(2026, 3, 5, 0, 0, 0, 0, time.UTC)) {
		t.Fatalf("исключения: %+v", r.SalesExclusions)
	}
	a := r.ExclusionsOf("A")
	if len(a) != 2 || a[0].AmountKopecks != 10247300 || a[1].AmountKopecks != 99 {
		t.Errorf("магазин A: %+v", a)
	}
	if b := r.ExclusionsOf("B"); len(b) != 1 || b[0].Store != "B" {
		t.Errorf("магазин B: %+v", b)
	}
	if len(r.ExclusionsOf("C")) != 0 {
		t.Error("у магазина без записей список пуст")
	}
	var nilRules *ClientRules
	if len(nilRules.ExclusionsOf("A")) != 0 {
		t.Error("нил-получатель безопасен")
	}
}

func TestSalesExclusionsAreInTheFingerprint(t *testing.T) {
	a, err := ParseRules([]byte(exclusionsFile(ex("A", "2026-03-05", 100))))
	if err != nil {
		t.Fatal(err)
	}
	b, err := ParseRules([]byte(exclusionsFile(ex("A", "2026-03-05", 101))))
	if err != nil {
		t.Fatal(err)
	}
	if a.SHA == b.SHA {
		t.Error("другой список даёт другой отпечаток: загрузка с ним считается новой")
	}
}

func TestSalesExclusionsRefusals(t *testing.T) {
	cases := map[string]string{
		"код строчной буквой": exclusionsFile(ex("a", "2026-03-05", 100)),
		"код с дефисом":       exclusionsFile(ex("A-1", "2026-03-05", 100)),
		"пустой код":          exclusionsFile(ex("", "2026-03-05", 100)),
		"код длиннее 16":      exclusionsFile(ex("A2345678901234567", "2026-03-05", 100)),
		"дата не ISO":         exclusionsFile(ex("A", "05.03.2026", 100)),
		"несуществующий день": exclusionsFile(ex("A", "2026-02-30", 100)),
		"год до 2000":         exclusionsFile(ex("A", "1999-12-31", 100)),
		"год после 2100":      exclusionsFile(ex("A", "2101-01-01", 100)),
		"нулевая сумма":       exclusionsFile(ex("A", "2026-03-05", 0)),
		"отрицательная сумма": exclusionsFile(ex("A", "2026-03-05", -5)),
		"сумма выше предела":  exclusionsFile(ex("A", "2026-03-05", MaxExclusionKopecks+1)),
		"повтор записи":       exclusionsFile(ex("A", "2026-03-05", 100), ex("A", "2026-03-05", 100)),
		"неизвестное поле":    exclusionsFile(`{"store":"A","date":"2026-03-05","amount_kopecks":100,"label":"x"}`),
		"сумма не число":      exclusionsFile(`{"store":"A","date":"2026-03-05","amount_kopecks":"100"}`),
	}
	for name, body := range cases {
		if _, err := ParseRules([]byte(body)); err == nil {
			t.Errorf("%s: файл принят", name)
		} else if strings.Contains(err.Error(), "2026") || strings.Contains(err.Error(), "1999") || strings.Contains(err.Error(), "2101") {
			t.Errorf("%s: ошибка цитирует значение: %v", name, err)
		}
	}
}

func TestSalesExclusionsBoundaries(t *testing.T) {
	var items []string
	for i := 0; i < MaxSalesExclusions; i++ {
		items = append(items, ex("A", "2026-03-05", int64(i+1)))
	}
	if _, err := ParseRules([]byte(exclusionsFile(items...))); err != nil {
		t.Errorf("%d записей допустимо: %v", MaxSalesExclusions, err)
	}
	items = append(items, ex("A", "2026-03-05", 100000))
	if _, err := ParseRules([]byte(exclusionsFile(items...))); err == nil {
		t.Errorf("%d записей слишком много", MaxSalesExclusions+1)
	}
	for _, body := range []string{
		exclusionsFile(ex("A2345678901234", "2000-01-01", 1)),
		exclusionsFile(ex("Z", "2100-12-31", MaxExclusionKopecks)),
		exclusionsFile(ex("A", "2026-03-05", 100), ex("A", "2026-03-05", 101), ex("B", "2026-03-05", 100), ex("A", "2026-03-06", 100)),
	} {
		if _, err := ParseRules([]byte(body)); err != nil {
			t.Errorf("граница допустима: %v", err)
		}
	}
	if r, err := ParseRules([]byte(`{"version":1,"sales_exclusions":[{"store":" A ","date":"2026-03-05","amount_kopecks":5}]}`)); err != nil || r.SalesExclusions[0].Store != "A" {
		t.Errorf("пробелы в коде обрезаются: %v", err)
	}
}
