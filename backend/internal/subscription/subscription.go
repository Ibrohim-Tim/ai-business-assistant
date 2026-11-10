// Package subscription — правило статуса подписки клиента и чтение даты оплаты из базы.
//
// Подписка оплачивается вручную (ТЗ, «Биллинг»): у клиента есть дата «оплачено до» (paid_until, календарная дата без
// времени, может быть пустой). Статус считается по календарной дате в Москве (Europe/Moscow): в сам день paid_until
// подписка ещё активна, со следующего дня нет. Функции правила чистые: «сегодня» подаётся явно.
package subscription

import (
	"errors"
	"fmt"
	"time"
	_ "time/tzdata" // зона Europe/Moscow берётся из самой программы, а не из базы зон хоста

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// Status — статус подписки клиента.
type Status string

const (
	// Active — сегодняшняя дата по Москве не позже paid_until.
	Active Status = "active"
	// Expired — paid_until есть, и он в прошлом.
	Expired Status = "expired"
	// None — paid_until не задан (подписка не оформлялась).
	None Status = "none"
)

// ZoneName — часовой пояс, по которому считается «сегодня». Подписка продаётся в России, граница суток — московская
// полночь (UTC+3, без перехода на летнее время).
const ZoneName = "Europe/Moscow"

var moscow = mustLoadZone(ZoneName)

func mustLoadZone(name string) *time.Location {
	loc, err := time.LoadLocation(name)
	if err != nil {
		panic(fmt.Sprintf("subscription: зона %s недоступна: %v", name, err))
	}
	return loc
}

// Date — календарная дата без времени и зоны.
type Date struct {
	Year  int
	Month time.Month
	Day   int
}

// DateOf берёт календарную дату момента t как она записана в t (в его зоне), без пересчёта в другую зону. Так читается
// колонка date из базы: драйвер отдаёт её как полночь UTC нужного дня.
func DateOf(t time.Time) Date {
	y, m, d := t.Date()
	return Date{y, m, d}
}

// Today — сегодняшняя дата по Москве в момент now.
func Today(now time.Time) Date { return DateOf(now.In(moscow)) }

// ParseDate разбирает строго YYYY-MM-DD; несуществующие даты (30 февраля) и другие форматы — ошибка.
func ParseDate(s string) (Date, error) {
	t, err := time.Parse("2006-01-02", s)
	if err != nil {
		return Date{}, errors.New("дата должна быть в формате YYYY-MM-DD и существовать в календаре")
	}
	return DateOf(t), nil
}

// String — YYYY-MM-DD.
func (d Date) String() string { return fmt.Sprintf("%04d-%02d-%02d", d.Year, int(d.Month), d.Day) }

// Time — полночь UTC этой даты: значение для колонки date.
func (d Date) Time() time.Time { return time.Date(d.Year, d.Month, d.Day, 0, 0, 0, 0, time.UTC) }

// Before — d раньше other по календарю. Сравнение одним ключом год·месяц·день (без веток по полям): строго «раньше».
func (d Date) Before(other Date) bool { return d.key() < other.key() }

func (d Date) key() int { return d.Year*10000 + int(d.Month)*100 + d.Day }

// AddDays — дата через n дней (n может быть отрицательным).
func (d Date) AddDays(n int) Date { return DateOf(d.Time().AddDate(0, 0, n)) }

// StatusOf — правило статуса. paidUntil == nil — подписка не оформлялась. В день paid_until подписка активна, со
// следующего дня истекла.
func StatusOf(paidUntil *Date, today Date) Status {
	if paidUntil == nil {
		return None
	}
	if paidUntil.Before(today) {
		return Expired
	}
	return Active
}

// Info — подписка клиента на момент проверки.
type Info struct {
	Status    Status
	PaidUntil *Date
}

// ErrClientNotFound — клиента с таким id нет.
var ErrClientNotFound = errors.New("клиент не найден")

// Load читает paid_until клиента и считает статус на момент now. Любая ошибка (в том числе «клиента нет») возвращается
// как есть: вызывающий закрывает доступ, а не открывает.
func Load(db *gorm.DB, clientID uuid.UUID, now time.Time) (Info, error) {
	var rows []struct{ PaidUntil *time.Time }
	if err := db.Raw("SELECT paid_until FROM clients WHERE id = ?", clientID).Scan(&rows).Error; err != nil {
		return Info{}, err
	}
	if len(rows) != 1 {
		return Info{}, ErrClientNotFound
	}
	return InfoOf(rows[0].PaidUntil, now), nil
}

// InfoOf строит Info из значения колонки paid_until и момента now.
func InfoOf(paidUntil *time.Time, now time.Time) Info {
	var d *Date
	if paidUntil != nil {
		v := DateOf(*paidUntil)
		d = &v
	}
	return Info{Status: StatusOf(d, Today(now)), PaidUntil: d}
}
