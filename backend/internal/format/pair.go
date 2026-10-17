package format

import "strconv"

// RublesPair — две сравниваемые суммы (текущая и прошлая, начало и конец) для одной фразы. Если
// RublesShort показывает их по-разному или суммы равны, это ровно RublesShort. Если суммы разные, а
// RublesShort показывает их одинаково («2,1 млн ₽ против 2,1 млн ₽»), оба числа уточняются на один
// уровень, пока строки не разойдутся: миллионы с двумя и тремя знаками (или тысячи с одним и двумя),
// затем рубли, затем рубли с копейками. Единица берётся по большей по модулю сумме, число знаков
// фиксировано («2,10 млн ₽», а не «2,1 млн ₽»). Равные суммы остаются равными.
func RublesPair(a, b int64) (string, string) {
	short := [2]string{RublesShort(a), RublesShort(b)}
	if a == b || short[0] != short[1] {
		return short[0], short[1]
	}
	switch m := max(abs(a), abs(b)); {
	case m >= kopecksPerMillion:
		for _, dec := range []int{2, 3} {
			if x, y := scaledRubles(a, kopecksPerMillion, dec, "млн"), scaledRubles(b, kopecksPerMillion, dec, "млн"); x != y {
				return x, y
			}
		}
	case m >= kopecksPerThousand:
		for _, dec := range []int{1, 2} {
			if x, y := scaledRubles(a, kopecksPerThousand, dec, "тыс."), scaledRubles(b, kopecksPerThousand, dec, "тыс."); x != y {
				return x, y
			}
		}
	}
	if x, y := Rubles(a), Rubles(b); x != y {
		return x, y
	}
	return exactRubles(a), exactRubles(b)
}

const (
	kopecksPerThousand = 100_000     // 1 000 ₽
	kopecksPerMillion  = 100_000_000 // 1 000 000 ₽
)

// scaledRubles — сумма в единицах unit (копеек в единице) с dec знаками после запятой, половины от
// нуля, знаки не отбрасываются: "2,10 млн ₽".
func scaledRubles(kopecks, unit int64, dec int, name string) string {
	pow := int64(1)
	for i := 0; i < dec; i++ {
		pow *= 10
	}
	q := divRound(abs(kopecks), unit/pow)
	frac := strconv.FormatInt(q%pow, 10)
	for len(frac) < dec {
		frac = "0" + frac
	}
	s := ""
	if kopecks < 0 && q != 0 {
		s = minus
	}
	return s + group(q/pow) + "," + frac + nbsp + name + nbsp + rubleSign
}

// exactRubles — сумма до копейки, без округления: "2 000 000,40 ₽", "−0,05 ₽".
func exactRubles(kopecks int64) string {
	a := abs(kopecks)
	kop := strconv.FormatInt(a%100, 10)
	if len(kop) < 2 {
		kop = "0" + kop
	}
	return sign(kopecks) + group(a/100) + "," + kop + nbsp + rubleSign
}
