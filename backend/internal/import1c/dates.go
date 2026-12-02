package import1c

import "time"

// Day — календарная дата без времени (UTC).
func Day(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 0, 0, 0, 0, time.UTC) }

// ShiftDate сдвигает дату ровно на years лет; 29 февраля, которого нет в целевом году, переходит на 28 февраля.
func ShiftDate(d time.Time, years int) time.Time {
	y, m, day := d.Date()
	if m == time.February && day == 29 && !isLeap(y+years) {
		day = 28
	}
	return Day(y+years, m, day)
}

func isLeap(y int) bool { return y%4 == 0 && (y%100 != 0 || y%400 == 0) }

// DefaultCutoff — отсечка по умолчанию в терминах оригинала: дата запуска минус years лет (29 февраля даёт 28 февраля).
func DefaultCutoff(today time.Time, years int) time.Time {
	y, m, day := today.Date()
	if m == time.February && day == 29 && !isLeap(y-years) {
		day = 28
	}
	return Day(y-years, m, day)
}

// MonthKey — ключ месяца «ГГГГ-ММ».
func MonthKey(d time.Time) string { return d.Format("2006-01") }

// NextWorkday переносит субботу и воскресенье на понедельник (праздники не учитываются).
func NextWorkday(d time.Time) time.Time {
	switch d.Weekday() {
	case time.Saturday:
		return d.AddDate(0, 0, 2)
	case time.Sunday:
		return d.AddDate(0, 0, 1)
	}
	return d
}
