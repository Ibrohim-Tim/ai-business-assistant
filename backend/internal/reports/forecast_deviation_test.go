package reports

import "testing"

// Отклонение в базисных пунктах: прогноз минус факт над основой, деление с отсечением к нулю; нулевая и отрицательная основа дают «не проверено».
func TestDeviationBps(t *testing.T) {
	cases := []struct {
		forecast, fact, base int64
		want                 *int64
	}{
		{110, 100, 100, i64p(1_000)},
		{90, 100, 100, i64p(-1_000)},
		{100, 100, 100, i64p(0)},
		{101, 100, 3, i64p(3_333)},   // (1 × 10 000) / 3 = 3 333
		{99, 100, 3, i64p(-3_333)},   // отсечение к нулю, а не вниз
		{500, 0, 1, i64p(5_000_000)}, // основа 1: без деления на ноль
		{5, 0, 0, nil},               // основа ноль: не проверено, без паники
		{5, 0, -7, nil},              // основа отрицательна: не проверено
	}
	for _, c := range cases {
		got := deviationBps(c.forecast, c.fact, c.base)
		switch {
		case c.want == nil && got != nil, c.want != nil && (got == nil || *got != *c.want):
			t.Errorf("deviationBps(%d, %d, %d) = %v, ожидалось %v", c.forecast, c.fact, c.base, got, c.want)
		}
	}
}

func i64p(v int64) *int64 { return &v }
