package format

import (
	"fmt"
	"testing"
)

func TestPercentExact(t *testing.T) {
	const minus = "\u2212"
	cases := []struct {
		bps, threshold int
		fired          bool
		want           string
	}{
		// ниже порога функция не нужна: обычный Percent
		{1499, 1500, false, "15%"}, {1500, 1500, false, "15%"},
		// у сработавшей находки округление не даёт ровно порог
		{1501, 1500, false, "15,01%"}, {1504, 1500, false, "15,04%"}, {1510, 1500, false, "15,10%"}, {1549, 1500, false, "15,49%"},
		// от 15,5% обычное округление уже строго выше порога
		{1550, 1500, false, "16%"}, {1551, 1500, false, "16%"}, {1600, 1500, false, "16%"}, {3333, 1500, false, "33%"},
		// то же для снижения: модуль, знак как у Percent
		{-1499, 1500, false, minus + "15%"}, {-1500, 1500, false, minus + "15%"},
		{-1501, 1500, false, minus + "15,01%"}, {-1504, 1500, false, minus + "15,04%"}, {-1549, 1500, false, minus + "15,49%"},
		{-1550, 1500, false, minus + "16%"}, {-3333, 1500, false, minus + "33%"},
		// другие пороги: число 15 не зашито
		{5001, 5000, false, "50,01%"}, {5049, 5000, false, "50,49%"}, {5050, 5000, false, "51%"},
		{10001, 10000, false, "100,01%"}, {10049, 10000, false, "100,49%"}, {10050, 10000, false, "101%"},
		{101, 100, false, "1,01%"}, {149, 100, false, "1,49%"}, {150, 100, false, "2%"},
		{0, 1500, false, "0%"},
		// сработало по точным суммам, а округлённые б.п. дали ровно порог: «15,00%», не «15%»
		{1500, 1500, true, "15,00%"}, {-1500, 1500, true, minus + "15,00%"},
		{5000, 5000, true, "50,00%"}, {10000, 10000, true, "100,00%"}, {100, 100, true, "1,00%"},
		// у сработавшей находки выше порога признак ничего не меняет
		{1501, 1500, true, "15,01%"}, {1549, 1500, true, "15,49%"}, {1550, 1500, true, "16%"},
		{-1504, 1500, true, minus + "15,04%"}, {3333, 1500, true, "33%"},
	}
	for _, c := range cases {
		if got := PercentExact(c.bps, c.threshold, c.fired); got != c.want {
			t.Errorf("PercentExact(%d, %d, %v) = %q, ожидалось %q", c.bps, c.threshold, c.fired, got, c.want)
		}
	}
}

// Свойства: вне окна результат равен Percent; в окне два знака после запятой; у сработавшей
// находки вывод никогда не равен выводу самого порога; знак симметричен.
func TestPercentExactProperties(t *testing.T) {
	for _, threshold := range []int{100, 1500, 5000, 10000} {
		for mag := 0; mag <= threshold+600; mag++ {
			pos, neg := PercentExact(mag, threshold, false), PercentExact(-mag, threshold, false)
			window := mag > threshold && ((mag+50)/100)*100 <= threshold
			if window {
				want := fmt.Sprintf("%d,%02d%%", mag/100, mag%100)
				if pos != want || neg != "\u2212"+want {
					t.Errorf("порог %d, %d б.п.: %q и %q, ожидалось %q и минус перед ним", threshold, mag, pos, neg, want)
				}
			} else if pos != Percent(mag) || neg != Percent(-mag) {
				t.Errorf("порог %d, %d б.п.: %q и %q, ожидалось как у Percent (%q и %q)", threshold, mag, pos, neg, Percent(mag), Percent(-mag))
			}
			if mag > threshold && pos == Percent(threshold) {
				t.Errorf("порог %d, %d б.п.: вывод %q равен выводу самого порога", threshold, mag, pos)
			}
		}
	}
}

// Со сработавшей находкой (fired) окно включает и сам порог: «15,00%», а не «15%».
func TestPercentExactFiredProperties(t *testing.T) {
	for _, threshold := range []int{100, 1500, 5000, 10000} {
		for mag := threshold; mag <= threshold+600; mag++ {
			pos, neg := PercentExact(mag, threshold, true), PercentExact(-mag, threshold, true)
			if ((mag+50)/100)*100 <= threshold {
				want := fmt.Sprintf("%d,%02d%%", mag/100, mag%100)
				if pos != want || neg != "\u2212"+want {
					t.Errorf("порог %d, %d б.п., fired: %q и %q, ожидалось %q и минус перед ним", threshold, mag, pos, neg, want)
				}
			} else if pos != Percent(mag) || neg != Percent(-mag) {
				t.Errorf("порог %d, %d б.п., fired: %q и %q, ожидалось как у Percent", threshold, mag, pos, neg)
			}
			if pos == Percent(threshold) {
				t.Errorf("порог %d, %d б.п., fired: вывод %q равен выводу самого порога", threshold, mag, pos)
			}
			if above := PercentExact(mag, threshold, false); mag > threshold && above != pos {
				t.Errorf("порог %d, %d б.п.: выше порога fired ничего не меняет, а %q и %q", threshold, mag, above, pos)
			}
		}
	}
}

func TestPercentExactPanicsOnBadThreshold(t *testing.T) {
	for _, threshold := range []int{0, -100, -1500, 1, 50, 99, 101, 1550} {
		func() {
			defer func() {
				if recover() == nil {
					t.Errorf("порог %d: паники не было", threshold)
				}
			}()
			PercentExact(1600, threshold, false)
		}()
	}
}

// fired при изменении меньше порога противоречиво: ошибка вызова.
func TestPercentExactPanicsOnFiredBelowThreshold(t *testing.T) {
	for _, bps := range []int{0, 1, 1499, -1499, -1} {
		func() {
			defer func() {
				if recover() == nil {
					t.Errorf("fired при %d б.п. и пороге 1500: паники не было", bps)
				}
			}()
			PercentExact(bps, 1500, true)
		}()
	}
}
