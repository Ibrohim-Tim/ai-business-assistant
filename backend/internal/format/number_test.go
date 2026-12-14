package format

import (
	"bytes"
	"strings"
	"testing"
)

// Спецсимволы в тестах строятся из ЧИСЛОВЫХ кодов (чистый ASCII в исходнике),
// а не записываются литералами: подменить их незаметно нельзя.
var (
	nb  = string(rune(0x00A0)) // неразрывный пробел
	mn  = string(rune(0x2212)) // настоящий минус
	rub = string(rune(0x20BD)) // знак рубля
)

// ---- сами константы пакета -----------------------------------------------

// Константы пакета обязаны быть именно теми символами: по байтам и по рунам, и
// не совпадать со своими ASCII-двойниками (обычный пробел, дефис).
func TestSeparatorConstantsAreTheRealCharacters(t *testing.T) {
	cases := []struct {
		name  string
		got   string
		bytes []byte
		r     rune
		ascii string
	}{
		{"nbsp", nbsp, []byte{0xC2, 0xA0}, 0x00A0, " "},
		{"minus", minus, []byte{0xE2, 0x88, 0x92}, 0x2212, "-"},
		{"rubleSign", rubleSign, []byte{0xE2, 0x82, 0xBD}, 0x20BD, "R"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if !bytes.Equal([]byte(tc.got), tc.bytes) {
				t.Errorf("байты %x, ожидалось % x", []byte(tc.got), tc.bytes)
			}
			if rs := []rune(tc.got); len(rs) != 1 || rs[0] != tc.r {
				t.Errorf("руны %U, ожидалась ровно одна руна %U", rs, tc.r)
			}
			if tc.got == tc.ascii {
				t.Errorf("константа совпадает с ASCII-двойником %q", tc.ascii)
			}
		})
	}
	// Тестовые символы совпадают с константами пакета.
	if nb != nbsp || mn != minus || rub != rubleSign {
		t.Errorf("тестовые символы расходятся с константами пакета")
	}
}

// ---- рубли ---------------------------------------------------------------

func TestRubles(t *testing.T) {
	cases := []struct {
		name    string
		kopecks int64
		want    string
	}{
		{"ноль", 0, "0" + nb + rub},
		{"640 000 ₽", 64_000_000, "640" + nb + "000" + nb + rub},
		{"1 250 ₽", 125_000, "1" + nb + "250" + nb + rub},
		{"отрицательная сумма", -125_000, mn + "1" + nb + "250" + nb + rub},
		{"миллиард", 100_000_000_000, "1" + nb + "000" + nb + "000" + nb + "000" + nb + rub},
		{"49 копеек — вниз", 49, "0" + nb + rub},
		{"50 копеек — вверх (половина от нуля)", 50, "1" + nb + rub},
		{"99 копеек", 99, "1" + nb + rub},
		{"минус 49 копеек — без «минус нуля»", -49, "0" + nb + rub},
		{"минус 50 копеек — от нуля", -50, mn + "1" + nb + rub},
		{"три разряда без группировки", 99_900, "999" + nb + rub},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := Rubles(tc.kopecks); got != tc.want {
				t.Errorf("Rubles(%d) = %q, ожидалось %q", tc.kopecks, got, tc.want)
			}
		})
	}
}

func TestRublesShort(t *testing.T) {
	cases := []struct {
		name    string
		kopecks int64
		want    string
	}{
		{"ноль", 0, "0" + nb + rub},
		{"950 ₽ точно", 95_000, "950" + nb + rub},
		{"999 ₽ — ещё точно", 99_900, "999" + nb + rub},
		{"1 000 ₽ — уже тысячи", 100_000, "1" + nb + "тыс." + nb + rub},
		{"640 тыс. ₽", 64_000_000, "640" + nb + "тыс." + nb + rub},
		{"999 499 ₽ — вниз до 999 тыс.", 99_949_900, "999" + nb + "тыс." + nb + rub},
		{"999 500 ₽ — до 1 млн, не 1000 тыс.", 99_950_000, "1" + nb + "млн" + nb + rub},
		{"1,5 млн ₽", 150_000_000, "1,5" + nb + "млн" + nb + rub},
		{"2 млн ₽ — без «,0»", 200_000_000, "2" + nb + "млн" + nb + rub},
		{"1 949 999 ₽ — 1,9 млн", 194_999_900, "1,9" + nb + "млн" + nb + rub},
		{"1 950 000 ₽ — половина вверх до 2 млн", 195_000_000, "2" + nb + "млн" + nb + rub},
		{"1,25 млрд ₽ — разряды в миллионах", 125_000_000_000, "1" + nb + "250" + nb + "млн" + nb + rub},
		{"минус 640 тыс.", -64_000_000, mn + "640" + nb + "тыс." + nb + rub},
		{"минус 1,5 млн", -150_000_000, mn + "1,5" + nb + "млн" + nb + rub},
		{"минус 49 копеек — «0 ₽» без минуса", -49, "0" + nb + rub},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := RublesShort(tc.kopecks); got != tc.want {
				t.Errorf("RublesShort(%d) = %q, ожидалось %q", tc.kopecks, got, tc.want)
			}
		})
	}
}

// ---- проценты ------------------------------------------------------------

// Percent и SignedPercent на каждом значении; граница «меньше 5 б. п. — 0%»
// проверяется с обеих сторон и для знака, и для плюса.
func TestPercentAndSignedPercent(t *testing.T) {
	cases := []struct {
		name   string
		bps    int
		plain  string
		signed string
	}{
		{"ноль", 0, "0%", "0%"},
		{"аренда +33%", 3333, "33%", "+33%"},
		{"падение выручки −38%", -3800, mn + "38%", mn + "38%"},
		{"рост вдвое", 10_000, "100%", "+100%"},
		{"падение на 100%", -10_000, mn + "100%", mn + "100%"},
		{"рост втрое", 20_000, "200%", "+200%"},
		{"4 б. п. — округляется до нуля", 4, "0%", "0%"},
		{"−4 б. п. — «0%», а не «−0%»", -4, "0%", "0%"},
		{"5 б. п. — уже 0,1%", 5, "0,1%", "+0,1%"},
		{"−5 б. п.", -5, mn + "0,1%", mn + "0,1%"},
		{"40 б. п.", 40, "0,4%", "+0,4%"},
		{"−40 б. п.", -40, mn + "0,4%", mn + "0,4%"},
		{"49 б. п.", 49, "0,5%", "+0,5%"},
		{"50 б. п.", 50, "0,5%", "+0,5%"},
		{"94 б. п.", 94, "0,9%", "+0,9%"},
		{"95 б. п. — до целого процента", 95, "1%", "+1%"},
		{"99 б. п.", 99, "1%", "+1%"},
		{"100 б. п.", 100, "1%", "+1%"},
		{"149 б. п. — вниз", 149, "1%", "+1%"},
		{"150 б. п. — половина вверх", 150, "2%", "+2%"},
		{"−150 б. п. — половина от нуля", -150, mn + "2%", mn + "2%"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := Percent(tc.bps); got != tc.plain {
				t.Errorf("Percent(%d) = %q, ожидалось %q", tc.bps, got, tc.plain)
			}
			if got := SignedPercent(tc.bps); got != tc.signed {
				t.Errorf("SignedPercent(%d) = %q, ожидалось %q", tc.bps, got, tc.signed)
			}
		})
	}
}

// «Минус ноль» и «плюс ноль» не бывают ни при каком входе: если величина
// округлилась до "0%", ни знака, ни плюса нет. Перебор всех малых значений.
func TestNoSignedZeroPercent(t *testing.T) {
	for bps := -200; bps <= 200; bps++ {
		for _, got := range []string{Percent(bps), SignedPercent(bps)} {
			if strings.Contains(got, "0%") && len(got) > len("0%") &&
				(strings.HasPrefix(got, mn+"0%") || strings.HasPrefix(got, "+0%") || got == "-0%") {
				t.Fatalf("bps=%d дал %q: знак при нулевой величине", bps, got)
			}
		}
	}
	// Явно: результат "0%" без знака ровно там, где модуль меньше 5 б. п.
	for bps := -4; bps <= 4; bps++ {
		if Percent(bps) != "0%" || SignedPercent(bps) != "0%" {
			t.Errorf("bps=%d: Percent=%q, SignedPercent=%q, ожидалось 0%%", bps, Percent(bps), SignedPercent(bps))
		}
	}
}

// ---- склонения -----------------------------------------------------------

func TestPlural(t *testing.T) {
	const one, few, many = "день", "дня", "дней"
	cases := map[int64]string{
		0: many, 1: one, 2: few, 3: few, 4: few, 5: many, 9: many, 10: many,
		11: many, 12: many, 13: many, 14: many, 15: many, 19: many, 20: many,
		21: one, 22: few, 24: few, 25: many, 30: many, 31: one,
		100: many, 101: one, 102: few, 105: many,
		111: many, 112: many, 114: many, 121: one, 122: few,
		1000: many, 1001: one, 1011: many, 1012: many, 1021: one,
		-1: one, -2: few, -5: many, -11: many, -21: one,
	}
	for n, want := range cases {
		if got := Plural(n, one, few, many); got != want {
			t.Errorf("Plural(%d) = %q, ожидалось %q", n, got, want)
		}
	}
}

func TestCountDaysMonthsDebtors(t *testing.T) {
	cases := []struct {
		name string
		got  string
		want string
	}{
		{"1 день", Days(1), "1" + nb + "день"},
		{"2 дня", Days(2), "2" + nb + "дня"},
		{"5 дней", Days(5), "5" + nb + "дней"},
		{"11 дней", Days(11), "11" + nb + "дней"},
		{"21 день", Days(21), "21" + nb + "день"},
		{"22 дня", Days(22), "22" + nb + "дня"},
		{"62 дня", Days(62), "62" + nb + "дня"},
		{"0 дней", Days(0), "0" + nb + "дней"},
		{"1 месяц", Months(1), "1" + nb + "месяц"},
		{"4 месяца", Months(4), "4" + nb + "месяца"},
		{"12 месяцев", Months(12), "12" + nb + "месяцев"},
		{"1 дебитор", Debtors(1), "1" + nb + "дебитор"},
		{"3 дебитора", Debtors(3), "3" + nb + "дебитора"},
		{"5 дебиторов", Debtors(5), "5" + nb + "дебиторов"},
		// Count оформляет число так же, как суммы: для любого n.
		{"отрицательное — настоящий минус", Days(-3), mn + "3" + nb + "дня"},
		{"тысячи — разряды неразрывным пробелом", Days(1500), "1" + nb + "500" + nb + "дней"},
		{"большое отрицательное", Days(-1001), mn + "1" + nb + "001" + nb + "день"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if tc.got != tc.want {
				t.Errorf("получено %q, ожидалось %q", tc.got, tc.want)
			}
		})
	}
}

// ---- свойства всего вывода --------------------------------------------------

// Ни один форматтер не выдаёт ASCII-пробел (0x20) или ASCII-дефис (0x2D):
// разделители — только неразрывный пробел и настоящий минус. Перебор по
// сотням значений обоих знаков, включая границы разрядов и округления.
func TestOutputNeverContainsASCIISpaceOrHyphen(t *testing.T) {
	check := func(label, got string) {
		t.Helper()
		if strings.ContainsAny(got, " -") {
			t.Fatalf("%s = %q содержит ASCII-пробел или дефис", label, got)
		}
	}

	kopecks := []int64{0, 1, 49, 50, 99, 100, 49_999, 50_000, 99_900, 99_949_900, 99_950_000}
	for k := int64(1); k < 400_000_000_000; k = k*7 + 3 {
		kopecks = append(kopecks, k)
	}
	for _, k := range kopecks {
		for _, v := range []int64{k, -k} {
			check("Rubles", Rubles(v))
			check("RublesShort", RublesShort(v))
		}
	}
	for bps := -25_000; bps <= 25_000; bps += 7 {
		check("Percent", Percent(bps))
		check("SignedPercent", SignedPercent(bps))
	}
	for n := -1_500; n <= 12_000; n += 13 {
		check("Days", Days(n))
		check("Months", Months(n))
		check("Debtors", Debtors(n))
	}
}

// Отрицательное значение — это положительное с настоящим минусом впереди;
// нулевой результат знака не получает.
func TestNegativeIsPositiveWithRealMinus(t *testing.T) {
	zeroRubles, zeroPercent := "0"+nb+rub, "0%"

	for _, k := range []int64{1, 49, 50, 99, 100, 12_345, 99_950_000, 150_000_000} {
		if p, n := Rubles(k), Rubles(-k); p == zeroRubles {
			if n != zeroRubles {
				t.Errorf("Rubles(%d) = %q, Rubles(%d) = %q: нулевой результат без знака", k, p, -k, n)
			}
		} else if n != mn+p {
			t.Errorf("Rubles(-%d) = %q, ожидалось %q", k, n, mn+p)
		}
		if p, n := RublesShort(k), RublesShort(-k); p == zeroRubles {
			if n != zeroRubles {
				t.Errorf("RublesShort(%d) = %q, RublesShort(%d) = %q: нулевой результат без знака", k, p, -k, n)
			}
		} else if n != mn+p {
			t.Errorf("RublesShort(-%d) = %q, ожидалось %q", k, n, mn+p)
		}
	}
	for _, b := range []int{1, 4, 5, 49, 50, 99, 100, 150, 3333, 10_000} {
		if p, n := Percent(b), Percent(-b); p == zeroPercent {
			if n != zeroPercent {
				t.Errorf("Percent(%d) = %q, Percent(%d) = %q: нулевой результат без знака", b, p, -b, n)
			}
		} else if n != mn+p {
			t.Errorf("Percent(-%d) = %q, ожидалось %q", b, n, mn+p)
		}
	}
}

func TestRublesCompact(t *testing.T) {
	r := strings.NewReplacer("{nb}", "\u00a0", "{rub}", "\u20bd", "{minus}", "\u2212")
	cases := []struct {
		kop  int64
		want string
	}{
		{0, "0{nb}{rub}"},
		{95_000, "950{nb}{rub}"},
		{999_900, "9{nb}999{nb}{rub}"},
		{1_000_000, "10{nb}тыс.{nb}{rub}"},
		{23_159_400, "232{nb}тыс.{nb}{rub}"},
		{99_949_900, "999{nb}тыс.{nb}{rub}"},
		{99_950_000, "1,00{nb}млн{nb}{rub}"},
		{100_000_000, "1,00{nb}млн{nb}{rub}"},
		{200_000_000, "2,00{nb}млн{nb}{rub}"},
		{105_000_000, "1,05{nb}млн{nb}{rub}"},
		{101_000_000, "1,01{nb}млн{nb}{rub}"},
		{356_000_000, "3,56{nb}млн{nb}{rub}"},
		{-615_439_163, "{minus}6,15{nb}млн{nb}{rub}"},
		{-23_159_400, "{minus}232{nb}тыс.{nb}{rub}"},
		{-95_000, "{minus}950{nb}{rub}"},
		{123_456_700_000, "1{nb}234,57{nb}млн{nb}{rub}"},
	}
	for _, c := range cases {
		if got := RublesCompact(c.kop); got != r.Replace(c.want) {
			t.Errorf("%d коп.: %q, ожидалось %q", c.kop, got, r.Replace(c.want))
		}
	}
}

// Ставка читается ровно такой, какая записана в профиле: целые проценты без запятой, дробные без лишних нулей.
func TestRate(t *testing.T) {
	cases := []struct {
		bps  int
		want string
	}{
		{500, "5%"}, {100, "1%"}, {600, "6%"}, {200, "2%"}, {750, "7,5%"}, {25, "0,25%"}, {5, "0,05%"}, {1050, "10,5%"},
		{1500, "15%"}, {0, "0%"}, {-100, "0%"}, {101, "1,01%"}, {110, "1,1%"},
	}
	for _, c := range cases {
		if got := Rate(c.bps); got != c.want {
			t.Errorf("Rate(%d) = %q, want %q", c.bps, got, c.want)
		}
	}
}
