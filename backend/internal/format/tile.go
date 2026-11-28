package format

import "strconv"

// Форматирование плиток карточки наверху «Обзора» (GET /v1/assistant/highlights): готовые строки, клиент их не считает и не
// форматирует. Правила оформления те же, что у остальных текстов (неразрывные пробелы, настоящий минус, половины от нуля).

// RublesTile — сумма для крупной строки плитки: до 1 000 ₽ точно ("640 ₽"), до миллиона в тысячах ("312 тыс. ₽"), дальше в
// миллионах с точностью до сотых без хвостовых нулей ("1,24 млн ₽", "1,2 млн ₽", "2 млн ₽"). Отличие от RublesShort только в
// миллионах: там один знак после запятой, а крупное число плитки должно различать 1,24 и 1,2 млн. 999 500 ₽ и выше округляются до
// "1 млн ₽", а не до "1000 тыс. ₽"; минус настоящий.
func RublesTile(kopecks int64) string {
	rub := divRound(kopecks, 100)
	r := abs(rub)
	s := sign(rub)

	switch {
	case r < 1_000:
		return s + group(r) + nbsp + rubleSign
	case thousands(r) < 1_000:
		return s + strconv.FormatInt(thousands(r), 10) + nbsp + "тыс." + nbsp + rubleSign
	default:
		hundredths := (r + 5_000) / 10_000 // миллионы с точностью до 0,01
		whole, frac := hundredths/100, hundredths%100
		out := group(whole)
		switch {
		case frac == 0:
		case frac%10 == 0:
			out += "," + strconv.FormatInt(frac/10, 10)
		default:
			if frac < 10 {
				out += ",0" + strconv.FormatInt(frac, 10)
			} else {
				out += "," + strconv.FormatInt(frac, 10)
			}
		}
		return s + out + nbsp + "млн" + nbsp + rubleSign
	}
}

// WholePercent — изменение в базисных пунктах целыми процентами со знаком всегда: "+8%", "−3%". Половины округляются от нуля;
// всё, что округлилось до нуля, это "0%" без знака и sign == 0 (плитка помечает такое изменение как «без изменений»). sign:
// 1 рост, −1 снижение, 0 после округления изменения нет.
func WholePercent(bps int) (text string, sign int) {
	whole := divRound(abs(int64(bps)), 100)
	switch {
	case whole == 0:
		return "0%", 0
	case bps > 0:
		return "+" + strconv.FormatInt(whole, 10) + "%", 1
	default:
		return minus + strconv.FormatInt(whole, 10) + "%", -1
	}
}

// DaysUntil — срок в днях для крупной строки плитки: "сегодня", "завтра", "через 6 дней", "через 21 день"; прошедший срок
// "просрочен на 3 дн." (сокращение, как в подписях плиток).
func DaysUntil(days int) string {
	switch {
	case days == 0:
		return "сегодня"
	case days == 1:
		return "завтра"
	case days > 1:
		return "через " + Days(days)
	default:
		return "просрочен на " + strconv.Itoa(-days) + nbsp + "дн."
	}
}

// Owers — "1 должник", "2 должника", "5 должников": так в подписи плитки называются те, кто должен клиенту (в отчётах слово «дебитор»).
func Owers(n int) string {
	return Count(int64(n), "должник", "должника", "должников")
}
