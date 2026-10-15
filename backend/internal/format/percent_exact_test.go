package format

import (
	"fmt"
	"testing"
)

func TestPercentExact(t *testing.T) {
	const minus = "\u2212"
	cases := []struct {
		bps, threshold int
		want           string
	}{
		// ниже порога функция не нужна: обычный Percent
		{1499, 1500, "15%"}, {1500, 1500, "15%"},
		// у сработавшей находки округление не даёт ровно порог
		{1501, 1500, "15,01%"}, {1504, 1500, "15,04%"}, {1510, 1500, "15,10%"}, {1549, 1500, "15,49%"},
		// от 15,5% обычное округление уже строго выше порога
		{1550, 1500, "16%"}, {1551, 1500, "16%"}, {1600, 1500, "16%"}, {3333, 1500, "33%"},
		// то же для снижения: модуль, знак как у Percent
		{-1499, 1500, minus + "15%"}, {-1500, 1500, minus + "15%"},
		{-1501, 1500, minus + "15,01%"}, {-1504, 1500, minus + "15,04%"}, {-1549, 1500, minus + "15,49%"},
		{-1550, 1500, minus + "16%"}, {-3333, 1500, minus + "33%"},
		// другие пороги: число 15 не зашито
		{5001, 5000, "50,01%"}, {5049, 5000, "50,49%"}, {5050, 5000, "51%"},
		{10001, 10000, "100,01%"}, {10049, 10000, "100,49%"}, {10050, 10000, "101%"},
		{101, 100, "1,01%"}, {149, 100, "1,49%"}, {150, 100, "2%"},
		{0, 1500, "0%"},
	}
	for _, c := range cases {
		if got := PercentExact(c.bps, c.threshold); got != c.want {
			t.Errorf("PercentExact(%d, %d) = %q, ожидалось %q", c.bps, c.threshold, got, c.want)
		}
	}
}

// Свойства: вне окна результат равен Percent; в окне два знака после запятой; у сработавшей
// находки вывод никогда не равен выводу самого порога; знак симметричен.
func TestPercentExactProperties(t *testing.T) {
	for _, threshold := range []int{100, 1500, 5000, 10000} {
		for mag := 0; mag <= threshold+600; mag++ {
			pos, neg := PercentExact(mag, threshold), PercentExact(-mag, threshold)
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

func TestPercentExactPanicsOnBadThreshold(t *testing.T) {
	for _, threshold := range []int{0, -100, -1500, 1, 50, 99, 101, 1550} {
		func() {
			defer func() {
				if recover() == nil {
					t.Errorf("порог %d: паники не было", threshold)
				}
			}()
			PercentExact(1600, threshold)
		}()
	}
}
