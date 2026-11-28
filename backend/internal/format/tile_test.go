package format

import (
	"strings"
	"testing"
)

// Форматирование плиток: деньги, проценты со знаком, срок в днях, формы слова «должник». Пробелы и минус записаны эскейпами.
const (
	tNbsp  = " "
	tMinus = "−"
	tRub   = "₽"
)

func TestRublesTile(t *testing.T) {
	cases := []struct {
		kopecks int64
		want    string
	}{
		{0, "0" + tNbsp + tRub},
		{64_000, "640" + tNbsp + tRub},
		{99_949, "999" + tNbsp + tRub},                    // 999,49 ₽ округляется вниз
		{99_950, "1" + tNbsp + "тыс." + tNbsp + tRub},     // 999,50 ₽ → 1 000 ₽ → «1 тыс. ₽», не «1000 ₽»
		{100_000, "1" + tNbsp + "тыс." + tNbsp + tRub},    // 1 000 ₽
		{8_500_000, "85" + tNbsp + "тыс." + tNbsp + tRub}, // 85 000 ₽
		{31_200_000, "312" + tNbsp + "тыс." + tNbsp + tRub},
		{99_949_900, "999" + tNbsp + "тыс." + tNbsp + tRub},                   // 999 499 ₽
		{99_950_000, "1" + tNbsp + "млн" + tNbsp + tRub},                      // 999 500 ₽ → «1 млн ₽», не «1000 тыс. ₽»
		{100_000_000, "1" + tNbsp + "млн" + tNbsp + tRub},                     // 1 000 000 ₽
		{124_000_000, "1,24" + tNbsp + "млн" + tNbsp + tRub},                  // две цифры после запятой
		{120_000_000, "1,2" + tNbsp + "млн" + tNbsp + tRub},                   // хвостовой ноль отброшен
		{200_000_000, "2" + tNbsp + "млн" + tNbsp + tRub},                     // целые без запятой
		{100_499_900, "1" + tNbsp + "млн" + tNbsp + tRub},                     // 1 004 999 ₽ → 1,00
		{100_500_000, "1,01" + tNbsp + "млн" + tNbsp + tRub},                  // 1 005 000 ₽ → 1,005 → 1,01 (половина от нуля)
		{105_000_000, "1,05" + tNbsp + "млн" + tNbsp + tRub},                  // ноль между запятой и значащей цифрой
		{1_234_567_800, "12,35" + tNbsp + "млн" + tNbsp + tRub},               // 12 345 678 ₽
		{100_000_000_000, "1" + tNbsp + "000" + tNbsp + "млн" + tNbsp + tRub}, // миллиард: тысячи миллионов с разрядами
		{-64_000, tMinus + "640" + tNbsp + tRub},
		{-8_500_000, tMinus + "85" + tNbsp + "тыс." + tNbsp + tRub},
		{-124_000_000, tMinus + "1,24" + tNbsp + "млн" + tNbsp + tRub},
		{-40, "0" + tNbsp + tRub}, // −0,40 ₽ → 0: «−0 ₽» не бывает
	}
	for _, c := range cases {
		if got := RublesTile(c.kopecks); got != c.want {
			t.Errorf("RublesTile(%d) = %q, ожидалось %q", c.kopecks, got, c.want)
		}
	}
}

// Байты символов: неразрывный пробел c2 a0, настоящий минус e2 88 92, знак рубля e2 82 bd; обычного пробела и дефиса нет.
func TestRublesTileUsesRealSymbols(t *testing.T) {
	got := RublesTile(-124_000_000)
	for _, want := range []string{"\xe2\x88\x92", "\xc2\xa0", "\xe2\x82\xbd"} {
		if !strings.Contains(got, want) {
			t.Errorf("в %q нет байтов % x", got, want)
		}
	}
	if strings.ContainsAny(got, " -") {
		t.Errorf("в %q обычный пробел или дефис", got)
	}
}

func TestWholePercent(t *testing.T) {
	cases := []struct {
		bps  int
		text string
		sign int
	}{
		{800, "+8%", 1},
		{-300, tMinus + "3%", -1},
		{0, "0%", 0},
		{49, "0%", 0},
		{-49, "0%", 0}, // «минус ноль процентов» не бывает
		{50, "+1%", 1}, // половина от нуля
		{-50, tMinus + "1%", -1},
		{149, "+1%", 1},
		{150, "+2%", 1},
		{-150, tMinus + "2%", -1},
		{10_000, "+100%", 1},
		{-10_000, tMinus + "100%", -1},
		{12_345, "+123%", 1},
	}
	for _, c := range cases {
		text, sign := WholePercent(c.bps)
		if text != c.text || sign != c.sign {
			t.Errorf("WholePercent(%d) = %q, %d; ожидалось %q, %d", c.bps, text, sign, c.text, c.sign)
		}
	}
}

func TestDaysUntil(t *testing.T) {
	cases := map[int]string{
		0:   "сегодня",
		1:   "завтра",
		2:   "через 2" + tNbsp + "дня",
		5:   "через 5" + tNbsp + "дней",
		6:   "через 6" + tNbsp + "дней",
		11:  "через 11" + tNbsp + "дней",
		21:  "через 21" + tNbsp + "день",
		22:  "через 22" + tNbsp + "дня",
		25:  "через 25" + tNbsp + "дней",
		111: "через 111" + tNbsp + "дней",
		121: "через 121" + tNbsp + "день",
		-1:  "просрочен на 1" + tNbsp + "дн.",
		-3:  "просрочен на 3" + tNbsp + "дн.",
	}
	for days, want := range cases {
		if got := DaysUntil(days); got != want {
			t.Errorf("DaysUntil(%d) = %q, ожидалось %q", days, got, want)
		}
	}
}

// Формы слова для 0..30 и 111–114, 121 («должник», «день»): та же таблица, что у склонения чисел в остальных текстах.
func TestPluralFormsForTiles(t *testing.T) {
	form := func(n int) string {
		switch last2, last := n%100, n%10; {
		case last2 >= 11 && last2 <= 14:
			return "many"
		case last == 1:
			return "one"
		case last >= 2 && last <= 4:
			return "few"
		default:
			return "many"
		}
	}
	owers := map[string]string{"one": "должник", "few": "должника", "many": "должников"}
	days := map[string]string{"one": "день", "few": "дня", "many": "дней"}
	ns := []int{111, 112, 113, 114, 121, 122, 125, 101, 100}
	for n := 0; n <= 30; n++ {
		ns = append(ns, n)
	}
	for _, n := range ns {
		if got, want := Owers(n), itoa(n)+tNbsp+owers[form(n)]; got != want {
			t.Errorf("Owers(%d) = %q, ожидалось %q", n, got, want)
		}
		if got, want := Days(n), itoa(n)+tNbsp+days[form(n)]; n < 1000 && got != want {
			t.Errorf("Days(%d) = %q, ожидалось %q", n, got, want)
		}
	}
	// опорные значения из задания
	for n, want := range map[int]string{1: "1" + tNbsp + "должник", 2: "2" + tNbsp + "должника", 5: "5" + tNbsp + "должников", 11: "11" + tNbsp + "должников", 14: "14" + tNbsp + "должников", 21: "21" + tNbsp + "должник"} {
		if got := Owers(n); got != want {
			t.Errorf("Owers(%d) = %q, ожидалось %q", n, got, want)
		}
	}
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var b []byte
	for ; n > 0; n /= 10 {
		b = append([]byte{byte('0' + n%10)}, b...)
	}
	return string(b)
}
