package storesales

import (
	"errors"
	"os"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/margin"
)

func day(s string) time.Time {
	d, err := time.Parse("2006-01-02", s)
	if err != nil {
		panic(err)
	}
	return d
}

func readStr(t *testing.T, s string) *File {
	t.Helper()
	f, err := Read(strings.NewReader(s))
	if err != nil {
		t.Fatalf("Read: %v", err)
	}
	return f
}

func readFile(t *testing.T, name string) *File {
	t.Helper()
	b, err := os.ReadFile("testdata/" + name)
	if err != nil {
		t.Fatal(err)
	}
	return readStr(t, string(b))
}

// meta собирает шапку; суммы заданы вручную в тестах.
const (
	metaItem = `{"type":"meta","version":1,"layout":"A","granularity":"item","first_day":"2026-03-03","last_day":"2026-03-04","days":2,"lines":4,"qty_milli":9000,"revenue_kopecks":150000,"cost_kopecks":50000}` + "\n"
	itemBody = `{"type":"line","day":"2026-03-03","qty_milli":5000,"revenue_kopecks":100000,"cost_kopecks":40000}` + "\n" +
		`{"type":"line","day":"2026-03-03","qty_milli":2000,"revenue_kopecks":30000,"cost_kopecks":null}` + "\n" +
		`{"type":"line","day":"2026-03-04","qty_milli":1000,"revenue_kopecks":10000,"cost_kopecks":10000}` + "\n" +
		`{"type":"line","day":"2026-03-04","qty_milli":1000,"revenue_kopecks":10000,"cost_kopecks":0}` + "\n"
)

func TestReadItemFile(t *testing.T) {
	f := readStr(t, metaItem+itemBody)
	if f.Layout != "A" || f.Granularity != GranItem || len(f.Lines) != 4 {
		t.Fatalf("%+v", f)
	}
	if !f.FirstDay.Equal(day("2026-03-03")) || !f.LastDay.Equal(day("2026-03-04")) {
		t.Fatalf("период %v %v", f.FirstDay, f.LastDay)
	}
	l := f.Lines[1]
	if l.HasCost || l.CostKopecks != 0 || l.QtyMilli != 2000 || l.RevenueKopecks != 30000 {
		t.Fatalf("строка без себестоимости: %+v", l)
	}
	if z := f.Lines[3]; !z.HasCost || z.CostKopecks != 0 {
		t.Fatalf("нулевая себестоимость отличается от пустой: %+v", z)
	}
	if !f.Lines[0].HasCost || f.Lines[0].CostKopecks != 40000 {
		t.Fatalf("%+v", f.Lines[0])
	}
}

func TestSummarizeByDay(t *testing.T) {
	f := readStr(t, metaItem+itemBody)
	res, err := f.Summarize(margin.Default())
	if err != nil {
		t.Fatal(err)
	}
	if len(res) != 2 || !res[0].Day.Equal(day("2026-03-03")) || !res[1].Day.Equal(day("2026-03-04")) {
		t.Fatalf("%+v", res)
	}
	d1 := res[0]
	// 3 марта: обычная 1000 ₽ / 400 ₽ и строка без себестоимости 300 ₽
	if d1.Margin.RevenueCostedKopecks != 100000 || d1.Margin.CostKopecks != 40000 || d1.Margin.RevenueNoCostKopecks != 30000 ||
		d1.Margin.NoCostLines != 1 || d1.Margin.Lines != 2 || d1.RevenueKopecks != 130000 || d1.QtyMilli != 7000 {
		t.Fatalf("3 марта: %+v", d1)
	}
	// 4 марта: себестоимость равна выручке (обычная, граница) и нулевая себестоимость
	d2 := res[1]
	if d2.Margin.RevenueCostedKopecks != 10000 || d2.Margin.CostKopecks != 10000 || d2.Margin.LossLines != 0 ||
		d2.Margin.RevenueNoCostKopecks != 10000 || d2.RevenueKopecks != 20000 {
		t.Fatalf("4 марта: %+v", d2)
	}
}

func TestSummarizeUsesTheThreshold(t *testing.T) {
	// выручка 100 ₽, себестоимость 300 ₽: при K = 5 «выше цены», при K = 2 вероятная ошибка
	const m = `{"type":"meta","version":1,"layout":"B","granularity":"item","first_day":"2026-03-03","last_day":"2026-03-03","days":1,"lines":1,"qty_milli":1000,"revenue_kopecks":10000,"cost_kopecks":30000}` + "\n"
	const l = `{"type":"line","day":"2026-03-03","qty_milli":1000,"revenue_kopecks":10000,"cost_kopecks":30000}` + "\n"
	f := readStr(t, m+l)
	r5, err := f.Summarize(margin.Default())
	if err != nil || r5[0].Margin.LossLines != 1 || r5[0].Margin.SuspectLines != 0 || r5[0].Margin.LossKopecks != 20000 {
		t.Fatalf("K=5: %+v %v", r5, err)
	}
	r2, err := f.Summarize(margin.Thresholds{SuspectFactor: 2})
	if err != nil || r2[0].Margin.SuspectLines != 1 || r2[0].Margin.RevenueSuspectKopecks != 10000 || r2[0].Margin.LossLines != 0 {
		t.Fatalf("K=2: %+v %v", r2, err)
	}
	if _, err := f.Summarize(margin.Thresholds{SuspectFactor: 1}); !errors.Is(err, margin.ErrBadThreshold) {
		t.Fatalf("порог вне диапазона: %v", err)
	}
}

func TestReturnsAreNetAndNegative(t *testing.T) {
	const m = `{"type":"meta","version":1,"layout":"A","granularity":"item","first_day":"2026-03-03","last_day":"2026-03-03","days":1,"lines":2,"qty_milli":0,"revenue_kopecks":5000,"cost_kopecks":2000}` + "\n"
	body := `{"type":"line","day":"2026-03-03","qty_milli":2000,"revenue_kopecks":10000,"cost_kopecks":4000}` + "\n" +
		`{"type":"line","day":"2026-03-03","qty_milli":-2000,"revenue_kopecks":-5000,"cost_kopecks":-2000}` + "\n"
	f := readStr(t, m+body)
	res, err := f.Summarize(margin.Default())
	if err != nil {
		t.Fatal(err)
	}
	// возврат уменьшает и выручку, и себестоимость: 100 − 50 = 50 ₽ выручки, 40 − 20 = 20 ₽ себестоимости
	if res[0].Margin.RevenueCostedKopecks != 5000 || res[0].Margin.CostKopecks != 2000 || res[0].RevenueKopecks != 5000 {
		t.Fatalf("%+v", res[0])
	}
}

func TestDayReportHasNoMargin(t *testing.T) {
	f := readFile(t, "sample_day_B.jsonl")
	if f.Granularity != GranDay {
		t.Fatalf("детализация %s", f.Granularity)
	}
	if _, err := f.Summarize(margin.Default()); !errors.Is(err, ErrDayOnly) {
		t.Fatalf("ошибка: %v", err)
	}
	tot := f.DayTotals()
	if len(tot) != len(f.Lines) {
		t.Fatalf("итогов %d, строк %d", len(tot), len(f.Lines))
	}
}

func TestDayTotalsMatchSummarize(t *testing.T) {
	f := readFile(t, "sample_item_A.jsonl")
	res, err := f.Summarize(margin.Default())
	if err != nil {
		t.Fatal(err)
	}
	tot := f.DayTotals()
	if len(res) != len(tot) || len(tot) != 5 {
		t.Fatalf("дней %d и %d", len(res), len(tot))
	}
	for i := range tot {
		if !tot[i].Day.Equal(res[i].Day) || tot[i].RevenueKopecks != res[i].RevenueKopecks || tot[i].QtyMilli != res[i].QtyMilli {
			t.Fatalf("день %d: %+v против %+v", i, tot[i], res[i])
		}
	}
}

// Независимая классификация по образцу из Python-генератора: считаем классы по определению, не вызывая margin.
func TestSampleAgainstIndependentClasses(t *testing.T) {
	f := readFile(t, "sample_item_A.jsonl")
	res, err := f.Summarize(margin.Default())
	if err != nil {
		t.Fatal(err)
	}
	type acc struct{ costedRev, cost, noCostRev, suspRev int64 }
	want := map[time.Time]*acc{}
	for _, l := range f.Lines {
		a := want[l.Day]
		if a == nil {
			a = &acc{}
			want[l.Day] = a
		}
		r, c := l.RevenueKopecks, l.CostKopecks
		switch {
		case c == 0:
			a.noCostRev += r
		case (r > 0 && (c < 0 || c > 5*r)) || (r <= 0 && c > 0):
			a.suspRev += r
		default:
			a.costedRev += r
			a.cost += c
		}
	}
	for _, d := range res {
		w := want[d.Day]
		if d.Margin.RevenueCostedKopecks != w.costedRev || d.Margin.CostKopecks != w.cost || d.Margin.RevenueNoCostKopecks != w.noCostRev ||
			d.Margin.RevenueSuspectKopecks != w.suspRev {
			t.Fatalf("%s: %+v против %+v", d.Day.Format("2006-01-02"), d.Margin, *w)
		}
		if d.Margin.RevenueCostedKopecks+d.Margin.RevenueNoCostKopecks+d.Margin.RevenueSuspectKopecks != d.RevenueKopecks {
			t.Fatalf("%s: три класса не равны выручке дня", d.Day.Format("2006-01-02"))
		}
	}
	var withNo, withLoss, withSusp bool
	for _, d := range res {
		withNo = withNo || d.Margin.NoCostLines > 0
		withLoss = withLoss || d.Margin.LossLines > 0
		withSusp = withSusp || d.Margin.SuspectLines > 0
	}
	if !withNo || !withLoss || !withSusp {
		t.Fatalf("образец не содержит всех классов: %v %v %v", withNo, withLoss, withSusp)
	}
}

func TestReadRejects(t *testing.T) {
	line := func(day string) string {
		return `{"type":"line","day":"` + day + `","qty_milli":1000,"revenue_kopecks":100,"cost_kopecks":50}` + "\n"
	}
	meta := func(m string) string {
		return `{"type":"meta","version":1,"layout":"A","granularity":"item",` + m + `}` + "\n"
	}
	one := `"first_day":"2026-03-03","last_day":"2026-03-03","days":1,"lines":1,"qty_milli":1000,"revenue_kopecks":100,"cost_kopecks":50`
	cases := map[string]string{
		"пустой файл":             "",
		"не шапка":                line("2026-03-03"),
		"неизвестное поле шапки":  strings.Replace(meta(one), `"granularity"`, `"x":1,"granularity"`, 1) + line("2026-03-03"),
		"версия":                  strings.Replace(meta(one), `"version":1`, `"version":2`, 1) + line("2026-03-03"),
		"раскладка":               strings.Replace(meta(one), `"A"`, `"V"`, 1) + line("2026-03-03"),
		"детализация":             strings.Replace(meta(one), `"item"`, `"week"`, 1) + line("2026-03-03"),
		"дата шапки":              strings.Replace(meta(one), `"first_day":"2026-03-03"`, `"first_day":"2026-3-3"`, 1) + line("2026-03-03"),
		"период наоборот":         meta(strings.Replace(one, `"last_day":"2026-03-03"`, `"last_day":"2026-03-01"`, 1)) + line("2026-03-03"),
		"нет строк в шапке":       meta(strings.Replace(one, `"lines":1`, `"lines":0`, 1)) + line("2026-03-03"),
		"строк больше шапки":      meta(one) + line("2026-03-03") + line("2026-03-03"),
		"строк меньше шапки":      meta(strings.Replace(one, `"lines":1`, `"lines":2`, 1)),
		"неверный тип строки":     meta(one) + strings.Replace(line("2026-03-03"), `"line"`, `"day"`, 1),
		"нет выручки":             meta(one) + `{"type":"line","day":"2026-03-03","qty_milli":1000,"revenue_kopecks":null,"cost_kopecks":50}` + "\n",
		"неверная дата строки":    meta(one) + line("2026-02-30"),
		"день вне периода":        meta(one) + line("2026-03-04"),
		"суммы шапки":             meta(strings.Replace(one, `"revenue_kopecks":100`, `"revenue_kopecks":101`, 1)) + line("2026-03-03"),
		"себестоимость шапки":     meta(strings.Replace(one, `"cost_kopecks":50`, `"cost_kopecks":51`, 1)) + line("2026-03-03"),
		"количество шапки":        meta(strings.Replace(one, `"qty_milli":1000`, `"qty_milli":999`, 1)) + line("2026-03-03"),
		"число дней":              meta(strings.Replace(one, `"days":1`, `"days":2`, 1)) + line("2026-03-03"),
		"период не равен дням":    meta(strings.Replace(strings.Replace(one, `"first_day":"2026-03-03"`, `"first_day":"2026-03-02"`, 1), `"days":1`, `"days":1`, 1)) + line("2026-03-03"),
		"лишнее после объекта":    meta(one) + strings.TrimSuffix(line("2026-03-03"), "\n") + ` {}` + "\n",
		"неизвестное поле строки": meta(one) + strings.Replace(line("2026-03-03"), `"day"`, `"name":"Товар 1","day"`, 1),
	}
	for name, in := range cases {
		if _, err := Read(strings.NewReader(in)); !errors.Is(err, ErrFormat) {
			t.Errorf("%s: ошибка %v", name, err)
		}
	}
	// дни по убыванию
	two := `"first_day":"2026-03-03","last_day":"2026-03-04","days":2,"lines":2,"qty_milli":2000,"revenue_kopecks":200,"cost_kopecks":100`
	if _, err := Read(strings.NewReader(meta(two) + line("2026-03-04") + line("2026-03-03"))); !errors.Is(err, ErrFormat) {
		t.Errorf("дни не по порядку: %v", err)
	}
	// у отчёта по дням день повторяется
	dm := `{"type":"meta","version":1,"layout":"A","granularity":"day","first_day":"2026-03-03","last_day":"2026-03-03","days":1,"lines":2,"qty_milli":2000,"revenue_kopecks":200,"cost_kopecks":100}` + "\n"
	dl := strings.Replace(line("2026-03-03"), `"line"`, `"day"`, 1)
	if _, err := Read(strings.NewReader(dm + dl + dl)); !errors.Is(err, ErrFormat) {
		t.Errorf("повтор дня: %v", err)
	}
}

func TestReadRejectsEdgeCases(t *testing.T) {
	// выручка отсутствует, а шапка согласна с нулём: без явной проверки строка прошла бы
	const m0 = `{"type":"meta","version":1,"layout":"A","granularity":"item","first_day":"2026-03-03","last_day":"2026-03-03","days":1,"lines":1,"qty_milli":0,"revenue_kopecks":0,"cost_kopecks":0}` + "\n"
	if _, err := Read(strings.NewReader(m0 + `{"type":"line","day":"2026-03-03","qty_milli":0,"revenue_kopecks":null,"cost_kopecks":null}` + "\n")); !errors.Is(err, ErrFormat) {
		t.Errorf("выручка null: %v", err)
	}
	// шапка обещает две строки, есть одна с нулевыми суммами: суммы сходятся, число строк нет
	const m2 = `{"type":"meta","version":1,"layout":"A","granularity":"item","first_day":"2026-03-03","last_day":"2026-03-03","days":1,"lines":2,"qty_milli":0,"revenue_kopecks":0,"cost_kopecks":0}` + "\n"
	if _, err := Read(strings.NewReader(m2 + `{"type":"line","day":"2026-03-03","qty_milli":0,"revenue_kopecks":0,"cost_kopecks":0}` + "\n")); !errors.Is(err, ErrFormat) {
		t.Errorf("не хватает строк: %v", err)
	}
	// первая строка с типом line вместо meta при остальных верных полях шапки
	notMeta := strings.Replace(metaItem, `"type":"meta"`, `"type":"line"`, 1)
	if _, err := Read(strings.NewReader(notMeta + itemBody)); !errors.Is(err, ErrFormat) {
		t.Errorf("тип первой строки: %v", err)
	}
	// обычные строки образца длиннее 128 байт: предел длины строки не должен быть таким малым
	b, err := os.ReadFile("testdata/sample_item_A.jsonl")
	if err != nil {
		t.Fatal(err)
	}
	if first := strings.SplitN(string(b), "\n", 2)[0]; len(first) <= 128 {
		t.Fatalf("шапка образца короче 128 байт: %d", len(first))
	}
}

func TestDayTotalsCarryCostAndQuantity(t *testing.T) {
	f := readStr(t, metaItem+itemBody)
	tot := f.DayTotals()
	if len(tot) != 2 {
		t.Fatalf("%+v", tot)
	}
	if tot[0].RevenueKopecks != 130000 || tot[0].CostKopecks != 40000 || tot[0].QtyMilli != 7000 {
		t.Fatalf("3 марта: %+v", tot[0])
	}
	if tot[1].RevenueKopecks != 20000 || tot[1].CostKopecks != 10000 || tot[1].QtyMilli != 2000 {
		t.Fatalf("4 марта: %+v", tot[1])
	}
}

func TestErrorsDoNotContainFileValues(t *testing.T) {
	in := strings.Replace(metaItem+itemBody, `"revenue_kopecks":150000`, `"revenue_kopecks":149999`, 1)
	_, err := Read(strings.NewReader(in))
	if err == nil {
		t.Fatal("ожидалась ошибка")
	}
	for _, bad := range []string{"149999", "150000", "2026-03"} {
		if strings.Contains(err.Error(), bad) {
			t.Fatalf("в сообщении значение из файла %q: %v", bad, err)
		}
	}
}

func TestTooLongLine(t *testing.T) {
	long := `{"type":"meta","pad":"` + strings.Repeat("x", maxLine+10) + `"}` + "\n"
	if _, err := Read(strings.NewReader(long)); !errors.Is(err, ErrFormat) {
		t.Fatalf("%v", err)
	}
}
