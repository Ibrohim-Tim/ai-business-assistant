package reports

import (
	"encoding/json"
	"time"

	"gorm.io/gorm"
)

// Service считает отчёты клиента. Все методы принимают clientID из
// контекста аутентификации — никогда из параметров запроса — и фильтруют
// по нему каждый запрос.
type Service struct {
	DB *gorm.DB
}

// Date — календарная дата без времени; в JSON "2006-01-02", а не RFC3339.
type Date time.Time

func (d Date) MarshalJSON() ([]byte, error) {
	return json.Marshal(time.Time(d).Format("2006-01-02"))
}

// Time возвращает дату как time.Time (UTC-полночь).
func (d Date) Time() time.Time { return time.Time(d) }

func newDate(t time.Time) Date { return Date(day(t)) }

func datePtr(t time.Time) *Date {
	d := newDate(t)
	return &d
}
