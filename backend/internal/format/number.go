// Package format — детерминированное форматирование для текстов карточек и
// комментариев. LLM слов с числами не пишет: суммы, проценты и сроки с
// правильным склонением подставляет код (см. CLAUDE.md: цифры считает код).
//
// Правила оформления: между разрядами и перед единицей («₽», «дня») стоит
// неразрывный пробел, чтобы число не рвалось по строкам; минус — настоящий
// (U+2212, не дефис); десятичный знак — запятая; половины округляются ОТ
// нуля. Эти символы визуально неотличимы от ASCII-аналогов, поэтому в
// объявлениях констант они записаны только эскейпами, а тесты проверяют их байты.
package format

import (
	"fmt"
	"strconv"
	"strings"
)

const (
	nbsp      = "\u00a0" // неразрывный пробел
	minus     = "\u2212" // настоящий минус
	rubleSign = "\u20bd" // знак рубля
)

// Rubles — сумма в рублях, копейки округляются половинами от нуля:
// "640 000 ₽", "−1 250 ₽".
func Rubles(kopecks int64) string {
	rub := divRound(kopecks, 100)
	return sign(rub) + group(abs(rub)) + nbsp + rubleSign
}

// RublesShort — компактная сумма для текста карточки: до 1 000 ₽ точно
// ("950 ₽"), до миллиона в тысячах ("640 тыс. ₽"), дальше в миллионах с одним
// знаком ("1,5 млн ₽", "2 млн ₽"). 999 500 ₽ и выше округляются до
// "1 млн ₽", а не до "1000 тыс. ₽".
func RublesShort(kopecks int64) string {
	rub := divRound(kopecks, 100)
	r := abs(rub)
	s := sign(rub)

	switch {
	case r < 1_000:
		return s + group(r) + nbsp + rubleSign
	case thousands(r) < 1_000:
		return s + strconv.FormatInt(thousands(r), 10) + nbsp + "тыс." + nbsp + rubleSign
	default:
		tenths := (r + 50_000) / 100_000 // миллионы с точностью до 0,1
		whole, frac := tenths/10, tenths%10
		out := group(whole)
		if frac != 0 {
			out += "," + strconv.FormatInt(frac, 10)
		}
		return s + out + nbsp + "млн" + nbsp + rubleSign
	}
}

// RublesCompact — сумма для плашек экрана «Деньги на счёте»: от миллиона в миллионах с двумя знаками ("−6,15 млн ₽", "2,00 млн ₽"),
// от 10 000 ₽ в тысячах ("232 тыс. ₽"), меньше — целыми рублями ("9 500 ₽"). Те же правила, что у компактной суммы приложения.
func RublesCompact(kopecks int64) string {
	rub := divRound(kopecks, 100)
	r := abs(rub)
	s := sign(rub)
	switch {
	case r >= 999_500: // от 999 500 ₽ округление до тысяч дало бы «1000 тыс.»
		hundredths := (r + 5_000) / 10_000 // миллионы с точностью до 0,01
		return s + group(hundredths/100) + "," + twoDigits(hundredths%100) + nbsp + "млн" + nbsp + rubleSign
	case r >= 10_000:
		return s + strconv.FormatInt(thousands(r), 10) + nbsp + "тыс." + nbsp + rubleSign
	}
	return s + group(r) + nbsp + rubleSign
}

func twoDigits(n int64) string {
	if n < 10 {
		return "0" + strconv.FormatInt(n, 10)
	}
	return strconv.FormatInt(n, 10)
}

// thousands — тысячи рублей, округлённые половинами вверх (r ≥ 0).
func thousands(r int64) int64 { return (r + 500) / 1_000 }

// Percent — доля или изменение из базисных пунктов: "33%", "−38%". Меньше 1%
// показывается с одним знаком ("0,5%"), чтобы 0,4% не превращалось в "0%";
// всё, что меньше 5 б. п. (0,05%), округляется до "0%".
func Percent(bps int) string {
	mag := percentMagnitude(abs(int64(bps)))
	if mag == "0%" {
		return mag // знак при округлении до нуля не нужен: не "минус ноль процентов"
	}
	return sign(int64(bps)) + mag
}

// PercentExact — Percent для изменения, которое уже превысило порог thresholdBps: обычное
// округление до целого процента показало бы у сработавшей находки ровно порог («выросли на 15%»
// при 15,04% и пороге «строго больше 15%»). Если bps по модулю строго больше порога, а
// обычный Percent показывает число не больше порога, выводится точное значение с двумя знаками
// после запятой («15,04%», «15,49%»); иначе обычный Percent. Знак как у Percent. fired — находка
// сработала по точным суммам: тогда и bps, округлённые ровно до порога (изменение чуть больше
// 15,000%), выводятся с двумя знаками («15,00%»), а не как сам порог. fired при |bps| меньше
// порога невозможен (округление не опускается ниже порога, если точное значение выше). Порог —
// положительное целое число процентов в базисных пунктах (кратное 100): другое — ошибка вызова.
func PercentExact(bps, thresholdBps int, fired bool) string {
	if thresholdBps <= 0 || thresholdBps%100 != 0 {
		panic(fmt.Sprintf("format: порог %d б.п. не положителен или не кратен 100", thresholdBps))
	}
	mag := abs(int64(bps))
	if fired && mag < int64(thresholdBps) {
		panic(fmt.Sprintf("format: находка сработала, но изменение %d б.п. меньше порога %d б.п.", mag, thresholdBps))
	}
	if (mag > int64(thresholdBps) || fired) && divRound(mag, 100)*100 <= int64(thresholdBps) {
		return sign(int64(bps)) + strconv.FormatInt(mag/100, 10) + "," + fmt.Sprintf("%02d", mag%100) + "%"
	}
	return Percent(bps)
}

// Rate — налоговая ставка из базисных пунктов без округления до целого: "6%", "7,5%", "0,25%". Для долей и изменений есть Percent;
// ставка должна читаться ровно такой, какая записана в профиле клиента.
func Rate(bps int) string {
	if bps < 0 {
		bps = 0
	}
	whole, rest := bps/100, bps%100
	if rest == 0 {
		return strconv.Itoa(whole) + "%"
	}
	frac := fmt.Sprintf("%02d", rest)
	frac = strings.TrimSuffix(frac, "0")
	return strconv.Itoa(whole) + "," + frac + "%"
}

// SignedPercent — как Percent, но рост помечен плюсом: "+33%", "−38%", "0%".
func SignedPercent(bps int) string {
	p := Percent(bps) // единственное место, где величина округляется и форматируется
	if bps > 0 && p != "0%" {
		return "+" + p // плюс только если после округления что-то осталось
	}
	return p
}

// percentMagnitude форматирует модуль в базисных пунктах (b ≥ 0).
func percentMagnitude(b int64) string {
	if b < 100 {
		tenths := divRound(b, 10) // десятые доли процента
		if tenths == 0 {
			return "0%"
		}
		whole, frac := tenths/10, tenths%10
		if frac == 0 {
			return strconv.FormatInt(whole, 10) + "%"
		}
		return strconv.FormatInt(whole, 10) + "," + strconv.FormatInt(frac, 10) + "%"
	}
	return strconv.FormatInt(divRound(b, 100), 10) + "%"
}

// Plural выбирает форму слова для числа по правилам русского языка:
// 1, 21, 101 → one; 2–4, 22–24 → few; 0, 5–20, 25–30, 11–14, 111–114 → many.
// Знак числа не влияет.
func Plural(n int64, one, few, many string) string {
	n = abs(n)
	switch last2, last := n%100, n%10; {
	case last2 >= 11 && last2 <= 14:
		return many
	case last == 1:
		return one
	case last >= 2 && last <= 4:
		return few
	default:
		return many
	}
}

// Count — число с правильной формой существительного: "62 дня", "1 день".
// Число оформляется по тем же правилам, что и суммы: настоящий минус и
// неразрывные пробелы между разрядами ("−3 дня", "1 500 дней"), для любого n.
func Count(n int64, one, few, many string) string {
	return sign(n) + group(abs(n)) + nbsp + Plural(n, one, few, many)
}

// Days — "1 день", "2 дня", "5 дней".
func Days(n int) string { return Count(int64(n), "день", "дня", "дней") }

// Months — "1 месяц", "4 месяца", "5 месяцев".
func Months(n int) string { return Count(int64(n), "месяц", "месяца", "месяцев") }

// Debtors — "1 дебитор", "3 дебитора", "5 дебиторов".
func Debtors(n int) string {
	return Count(int64(n), "дебитор", "дебитора", "дебиторов")
}

// ---- служебное ------------------------------------------------------------

// divRound делит n на d (d > 0), половины округляет ОТ нуля.
func divRound(n, d int64) int64 {
	a := abs(n)
	q := (a + d/2) / d
	if n < 0 {
		return -q
	}
	return q
}

func abs(v int64) int64 {
	if v < 0 {
		return -v
	}
	return v
}

// sign — настоящий минус для отрицательных, иначе пустая строка.
func sign(v int64) string {
	if v < 0 {
		return minus
	}
	return ""
}

// group разбивает неотрицательное число на разряды неразрывными пробелами.
func group(v int64) string {
	s := strconv.FormatInt(v, 10)
	if len(s) <= 3 {
		return s
	}
	var b strings.Builder
	b.Grow(len(s) + len(s)/3*len(nbsp))
	for i, r := range s {
		if i > 0 && (len(s)-i)%3 == 0 {
			b.WriteString(nbsp)
		}
		b.WriteRune(r)
	}
	return b.String()
}
