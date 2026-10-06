package format

import (
	"fmt"
	"strconv"
	"time"
)

var (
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

// MonthIn — «в апреле». Предлог связан с названием неразрывным пробелом.
func MonthIn(m time.Month) string { return "в" + nbsp + monthsPrepositional[monthIndex(m)] }

// MonthTo — «к декабрю».
func MonthTo(m time.Month) string { return "к" + nbsp + monthsDative[monthIndex(m)] }

// DayMonth — «10 октября»: день и месяц в родительном падеже.
func DayMonth(t time.Time) string {
	return strconv.Itoa(t.Day()) + nbsp + monthsGenitive[monthIndex(t.Month())]
}
