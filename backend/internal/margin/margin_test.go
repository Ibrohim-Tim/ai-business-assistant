package margin_test

import (
	"errors"
	"testing"

	"assistant-backend/internal/margin"
)

// Данные выдуманные: «Товар 1» и так далее, суммы в копейках условные.

func TestDefaultThresholdIsFive(t *testing.T) {
	if margin.Default().SuspectFactor != 5 || margin.DefaultSuspectFactor != 5 {
		t.Errorf("порог по умолчанию %d", margin.Default().SuspectFactor)
	}
	if err := margin.Default().Validate(); err != nil {
		t.Error(err)
	}
}

func TestValidateThreshold(t *testing.T) {
	for _, bad := range []int64{-5, 0, 1, 1001, 100000} {
		if err := (margin.Thresholds{SuspectFactor: bad}).Validate(); !errors.Is(err, margin.ErrBadThreshold) {
			t.Errorf("порог %d должен отвергаться: %v", bad, err)
		}
	}
	for _, ok := range []int64{2, 3, 5, 10, 1000} {
		if err := (margin.Thresholds{SuspectFactor: ok}).Validate(); err != nil {
			t.Errorf("порог %d допустим: %v", ok, err)
		}
	}
}

func TestClassifyBoundaries(t *testing.T) {
	th := margin.Default()
	cases := []struct {
		name string
		l    margin.Line
		want margin.Class
	}{
		{"обычная строка", margin.Line{RevenueKopecks: 100000, CostKopecks: 40000}, margin.Costed},
		{"себестоимость равна выручке", margin.Line{RevenueKopecks: 100000, CostKopecks: 100000}, margin.Costed},
		{"себестоимость на копейку выше выручки", margin.Line{RevenueKopecks: 100000, CostKopecks: 100001}, margin.Loss},
		{"ровно в пять раз выше", margin.Line{RevenueKopecks: 100000, CostKopecks: 500000}, margin.Loss},
		{"на копейку выше пяти раз", margin.Line{RevenueKopecks: 100000, CostKopecks: 500001}, margin.Suspect},
		{"в десять раз выше", margin.Line{RevenueKopecks: 100000, CostKopecks: 1000000}, margin.Suspect},
		{"без себестоимости", margin.Line{RevenueKopecks: 100000, CostKopecks: 0}, margin.NoCost},
		{"выручка ноль и себестоимость ноль", margin.Line{}, margin.NoCost},
		{"выручка отрицательна, себестоимость ноль", margin.Line{RevenueKopecks: -5000, CostKopecks: 0}, margin.NoCost},
		{"возврат: оба отрицательны", margin.Line{RevenueKopecks: -5000, CostKopecks: -2000}, margin.Costed},
		{"возврат дороже продажи", margin.Line{RevenueKopecks: -5000, CostKopecks: -9000}, margin.Costed},
		{"отрицательная выручка при положительной себестоимости", margin.Line{RevenueKopecks: -5000, CostKopecks: 2000}, margin.Suspect},
		{"нулевая выручка при положительной себестоимости", margin.Line{RevenueKopecks: 0, CostKopecks: 2000}, margin.Suspect},
		{"отрицательная себестоимость при положительной выручке", margin.Line{RevenueKopecks: 5000, CostKopecks: -2000}, margin.Suspect},
		{"мелкая строка: копейка выручки", margin.Line{RevenueKopecks: 1, CostKopecks: 5}, margin.Loss},
		{"мелкая строка: копейка выручки, шесть копеек", margin.Line{RevenueKopecks: 1, CostKopecks: 6}, margin.Suspect},
	}
	for _, c := range cases {
		if got := th.Classify(c.l); got != c.want {
			t.Errorf("%s: класс %d, ожидался %d", c.name, got, c.want)
		}
	}
}

func TestClassifyUsesTheConfiguredThreshold(t *testing.T) {
	l := margin.Line{RevenueKopecks: 100000, CostKopecks: 250000}
	if got := (margin.Thresholds{SuspectFactor: 3}).Classify(l); got != margin.Loss {
		t.Errorf("при пороге 3 это Loss: %d", got)
	}
	if got := (margin.Thresholds{SuspectFactor: 2}).Classify(l); got != margin.Suspect {
		t.Errorf("при пороге 2 это Suspect: %d", got)
	}
	if got := (margin.Thresholds{SuspectFactor: 1000}).Classify(margin.Line{RevenueKopecks: 100, CostKopecks: 99999}); got != margin.Loss {
		t.Errorf("при пороге 1000: %d", got)
	}
}

func TestInMargin(t *testing.T) {
	want := map[margin.Class]bool{margin.Costed: true, margin.Loss: true, margin.NoCost: false, margin.Suspect: false}
	for c, w := range want {
		if c.InMargin() != w {
			t.Errorf("класс %d: InMargin %v", c, c.InMargin())
		}
	}
}

// Пример из docs/design/profit-margin.md: «Товар 1» 1 000 ₽ при себестоимости 400 ₽, «Товар 2» 300 ₽ без себестоимости, «Товар 3» 100 ₽ при 700 ₽.
func TestAggregateTheDocumentedExample(t *testing.T) {
	d := margin.Default().Aggregate([]margin.Line{
		{RevenueKopecks: 100000, CostKopecks: 40000},
		{RevenueKopecks: 30000, CostKopecks: 0},
		{RevenueKopecks: 10000, CostKopecks: 70000},
	})
	if d.Lines != 3 || d.RevenueCostedKopecks != 100000 || d.CostKopecks != 40000 || d.RevenueNoCostKopecks != 30000 ||
		d.RevenueSuspectKopecks != 10000 || d.CostSuspectKopecks != 70000 || d.SuspectLines != 1 || d.NoCostLines != 1 || d.LossLines != 0 || d.LossKopecks != 0 {
		t.Errorf("свёртка: %+v", d)
	}
	if d.GrossProfitKopecks() != 60000 {
		t.Errorf("валовая прибыль %d", d.GrossProfitKopecks())
	}
	if m := d.MarginBps(); m == nil || *m != 6000 {
		t.Errorf("маржа %v", m)
	}
	if m := d.MarkupBps(); m == nil || *m != 15000 {
		t.Errorf("наценка %v", m)
	}
	if d.TotalRevenueKopecks() != 140000 {
		t.Errorf("выручка трёх классов %d", d.TotalRevenueKopecks())
	}
}

func TestAggregateCountsLossLinesAndTheirExcess(t *testing.T) {
	d := margin.Default().Aggregate([]margin.Line{
		{RevenueKopecks: 10000, CostKopecks: 25000}, // превышение 15 000
		{RevenueKopecks: 20000, CostKopecks: 20100}, // превышение 100
		{RevenueKopecks: 30000, CostKopecks: 12000},
	})
	if d.LossLines != 2 || d.LossKopecks != 15100 {
		t.Errorf("строк %d, превышение %d", d.LossLines, d.LossKopecks)
	}
	// строки «выше цены» входят в маржу: выручка 60 000, себестоимость 57 100
	if d.RevenueCostedKopecks != 60000 || d.CostKopecks != 57100 || d.GrossProfitKopecks() != 2900 {
		t.Errorf("в марже: %+v", d)
	}
	if d.SuspectLines != 0 || d.NoCostLines != 0 {
		t.Errorf("лишние классы: %+v", d)
	}
}

func TestAggregateOfNothingIsEmpty(t *testing.T) {
	d := margin.Default().Aggregate(nil)
	if d != (margin.Day{}) {
		t.Errorf("пустая свёртка: %+v", d)
	}
	if d.MarginBps() != nil || d.MarkupBps() != nil {
		t.Error("у пустой свёртки процентов нет")
	}
}

func TestReturnsNetOutInTheMargin(t *testing.T) {
	d := margin.Default().Aggregate([]margin.Line{
		{RevenueKopecks: 100000, CostKopecks: 40000},
		{RevenueKopecks: -20000, CostKopecks: -8000}, // возврат
	})
	if d.RevenueCostedKopecks != 80000 || d.CostKopecks != 32000 || d.GrossProfitKopecks() != 48000 {
		t.Errorf("нетто возврата: %+v", d)
	}
}

func TestAddIsFieldwise(t *testing.T) {
	a := margin.Day{Lines: 1, RevenueCostedKopecks: 2, CostKopecks: 3, RevenueNoCostKopecks: 4, RevenueSuspectKopecks: 5, CostSuspectKopecks: 6, LossLines: 7, LossKopecks: 8, SuspectLines: 9, NoCostLines: 10}
	b := margin.Day{Lines: 100, RevenueCostedKopecks: 200, CostKopecks: 300, RevenueNoCostKopecks: 400, RevenueSuspectKopecks: 500, CostSuspectKopecks: 600, LossLines: 700, LossKopecks: 800, SuspectLines: 900, NoCostLines: 1000}
	got := a.Add(b)
	want := margin.Day{Lines: 101, RevenueCostedKopecks: 202, CostKopecks: 303, RevenueNoCostKopecks: 404, RevenueSuspectKopecks: 505, CostSuspectKopecks: 606, LossLines: 707, LossKopecks: 808, SuspectLines: 909, NoCostLines: 1010}
	if got != want {
		t.Errorf("сумма: %+v, ожидалось %+v", got, want)
	}
	if a.Add(margin.Day{}) != a {
		t.Error("ноль не меняет сумму")
	}
}

func TestPercentRounding(t *testing.T) {
	cases := []struct {
		name         string
		d            margin.Day
		margin, mark int
	}{
		{"половина вверх: 1 из 3", margin.Day{RevenueCostedKopecks: 30000, CostKopecks: 20000}, 3333, 5000},
		{"две трети", margin.Day{RevenueCostedKopecks: 30000, CostKopecks: 10000}, 6667, 20000},
		{"ровно половина базисного пункта (маржа) и чуть больше половины (наценка) округляются вверх", margin.Day{RevenueCostedKopecks: 20000, CostKopecks: 19999}, 1, 1},
		{"убыток", margin.Day{RevenueCostedKopecks: 10000, CostKopecks: 12500}, -2500, -2000},
		{"отрицательные: половина от нуля, чуть меньше половины к нулю", margin.Day{RevenueCostedKopecks: 20000, CostKopecks: 20001}, -1, 0},
	}
	for _, c := range cases {
		m, k := c.d.MarginBps(), c.d.MarkupBps()
		if m == nil || *m != c.margin || k == nil || *k != c.mark {
			t.Errorf("%s: маржа %v наценка %v, ожидалось %d и %d", c.name, deref(m), deref(k), c.margin, c.mark)
		}
	}
}

func deref(p *int) any {
	if p == nil {
		return nil
	}
	return *p
}

func TestPercentsAreAbsentWithoutABase(t *testing.T) {
	for _, d := range []margin.Day{
		{},
		{RevenueCostedKopecks: 0, CostKopecks: 100},
		{RevenueCostedKopecks: -100, CostKopecks: -40},
		{RevenueNoCostKopecks: 5000, NoCostLines: 2},
	} {
		if d.MarginBps() != nil {
			t.Errorf("маржа без положительной выручки: %+v", d)
		}
	}
	if (margin.Day{RevenueCostedKopecks: 100, CostKopecks: 0}).MarkupBps() != nil {
		t.Error("наценки без себестоимости нет")
	}
	if (margin.Day{RevenueCostedKopecks: 100, CostKopecks: -5}).MarkupBps() != nil {
		t.Error("наценки при отрицательной себестоимости нет")
	}
}

func TestRevenueOfTheThreeClassesIsTheRevenueOfTheSales(t *testing.T) {
	lines := []margin.Line{{100, 40}, {200, 0}, {300, 3000}, {-50, -20}, {400, 500}, {7, 0}}
	var sum int64
	for _, l := range lines {
		sum += l.RevenueKopecks
	}
	if got := margin.Default().Aggregate(lines).TotalRevenueKopecks(); got != sum {
		t.Errorf("выручка трёх классов %d, продаж %d", got, sum)
	}
}
