package format

import (
	"fmt"
	"strconv"
	"time"
)

var (
	monthsNominative    = [12]string{"январь", "февраль", "март", "апрель", "май", "июнь", "июль", "август", "сентябрь", "октябрь", "ноябрь", "декабрь"}
	monthsInstrumental  = [12]string{"январём", "февралём", "мартом", "апрелем", "маем", "июнем", "июлем", "августом", "сентябрём", "октябрём", "ноябрём", "декабрём"}
	monthsPrepositional = [12]string{"январе", "феврале", "марте", "апреле", "мае", "июне", "июле", "августе", "сентябре", "октябре", "ноябре", "декабре"}
	monthsDative        = [12]string{"январю", "февралю", "марту", "апрелю", "маю", "июню", "июлю", "августу", "сентябрю", "октябрю", "ноябрю", "декабрю"}
	monthsGenitive      = [12]string{"января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября", "ноября", "декабря"}
)

// monthIndex — позиция месяца в таблицах склонений. Месяц вне 1–12 — ошибка
// программирования: time.Month из настоящей даты такого значения не принимает.
func monthIndex(m time.Month) int {
	if m < time.January || m > time.December {
		panic(fmt.Sprintf("format: месяц %d вне диапазона 1–12", int(m)))
	}
	return int(m) - 1
}

// MonthPrepositional — название месяца в предложном падеже без предлога:
// «апреле» (для «в апреле»). Предлог пишет шаблон, в значении только факт.
func MonthPrepositional(m time.Month) string { return monthsPrepositional[monthIndex(m)] }

// MonthDative — название месяца в дательном падеже без предлога: «декабрю»
// (для «к декабрю»).
func MonthDative(m time.Month) string { return monthsDative[monthIndex(m)] }

// MonthNominative — название месяца в именительном падеже: «сентябрь» («период: сентябрь 2026»).
func MonthNominative(m time.Month) string { return monthsNominative[monthIndex(m)] }

// MonthGenitive — название месяца в родительном падеже без числа: «сентября» («1–29 сентября»).
func MonthGenitive(m time.Month) string { return monthsGenitive[monthIndex(m)] }

// MonthInstrumental — название месяца в творительном падеже без предлога: «августом» (для «с августом»).
func MonthInstrumental(m time.Month) string { return monthsInstrumental[monthIndex(m)] }

// DayMonth — «10 октября»: день и месяц в родительном падеже.
func DayMonth(t time.Time) string {
	return strconv.Itoa(t.Day()) + nbsp + monthsGenitive[monthIndex(t.Month())]
}

// LongDate — дата с годом: «10 сентября 2026 года» (день, месяц в родительном падеже, год, слово «года»),
// между частями неразрывные пробелы. День, месяц и год берутся из самого значения, без пересчёта в UTC:
// «10 сентября 01:00» по Москве остаётся 10-м.
func LongDate(t time.Time) string {
	return strconv.Itoa(t.Day()) + nbsp + monthsGenitive[monthIndex(t.Month())] + nbsp + strconv.Itoa(t.Year()) + nbsp + "года"
}

// MaxNoBreakRun — наибольшая допустимая длина неразрывной цепочки знаков в текстах графиков (знаки между обычными пробелами,
// вместе со знаками препинания). Длиннее цепочка на крупном шрифте не помещается в строку и рвётся посреди слова: «2026 год / а:».
const MaxNoBreakRun = 14

// LongDateBreakable — дата с годом для текстов графиков: «10 сентября 2026 года». Неразрывные пробелы внутри «10 сентября»
// (цепочка до 11 знаков) и внутри «2026 года» (9), между ними обычный пробел: перенос строки возможен перед годом. У LongDate
// вся дата одна цепочка в 15–21 знак, которая на крупном шрифте рвалась посреди слова. LongDate остаётся для insights, там
// цепочку не меняли (решение владельца). День, месяц и год берутся из самого значения, без пересчёта в UTC.
func LongDateBreakable(t time.Time) string {
	return DayMonth(t) + " " + strconv.Itoa(t.Year()) + nbsp + "года"
}

// PeriodWords — период словами из двух дат: «С 1 по 14 декабря 2026» (один месяц), «С 1 января по 14 декабря 2026» (один год),
// «С 5 марта 2024 по 14 декабря 2026» (разные годы). Между числом и месяцем неразрывные пробелы; год без слова «года».
func PeriodWords(from, to time.Time) string {
	year := func(t time.Time) string { return nbsp + strconv.Itoa(t.Year()) }
	switch {
	case from.Year() != to.Year():
		return "С " + DayMonth(from) + year(from) + " по " + DayMonth(to) + year(to)
	case from.Month() != to.Month():
		return "С " + DayMonth(from) + " по " + DayMonth(to) + year(to)
	case from.Day() != to.Day():
		return "С " + strconv.Itoa(from.Day()) + " по " + DayMonth(to) + year(to)
	}
	return DayMonth(to) + year(to)
}

// DataFromWords — «Данные с 5 марта 2024»: с какой даты в данных есть расходы.
func DataFromWords(from time.Time) string {
	return "Данные с " + DayMonth(from) + nbsp + strconv.Itoa(from.Year())
}
