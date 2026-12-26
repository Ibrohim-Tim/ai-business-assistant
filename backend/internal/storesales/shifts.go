package storesales

import (
	"bufio"
	"io"
	"regexp"
	"sort"
	"time"
)

// Файл смен одной кассы (ОФД): его пишет `storesales.py parse-shifts`, формат в docs/design/shift-revenue.md, раздел 3. Названия кассы в файле нет,
// только sha256 её нормализованного названия. День смены это день её открытия. Пакет чистый: ни базы, ни сети, ни часов.

// Формат файла смен.
const (
	ShiftFormatVersion = 1
	// MaxShifts — предел смен в одном файле (касса даёт одну-две смены в день, лет на сто хватит с запасом).
	MaxShifts   = 200_000
	shiftMoment = "2006-01-02T15:04:05"
)

var keyRe = regexp.MustCompile(`^[0-9a-f]{64}$`)

type shiftMetaJSON struct {
	Type           string `json:"type"`
	Version        int    `json:"version"`
	Kind           string `json:"kind"`
	RegisterKey    string `json:"register_key"`
	FirstDay       string `json:"first_day"`
	LastDay        string `json:"last_day"`
	Days           int    `json:"days"`
	Shifts         int    `json:"shifts"`
	Receipts       int64  `json:"receipts"`
	CashKopecks    int64  `json:"cash_kopecks"`
	CardKopecks    int64  `json:"card_kopecks"`
	TotalKopecks   int64  `json:"total_kopecks"`
	TotalsVerified bool   `json:"totals_verified"`
}

type shiftLineJSON struct {
	Type         string  `json:"type"`
	Opened       string  `json:"opened"`
	Closed       *string `json:"closed"`
	Receipts     int64   `json:"receipts"`
	CashKopecks  int64   `json:"cash_kopecks"`
	CardKopecks  int64   `json:"card_kopecks"`
	TotalKopecks int64   `json:"total_kopecks"`
}

// Shift — смена кассы.
type Shift struct {
	Opened       time.Time
	Closed       *time.Time // nil: смена не закрыта
	Receipts     int64
	CashKopecks  int64
	CardKopecks  int64
	TotalKopecks int64
}

// ShiftFile — разобранный файл смен.
type ShiftFile struct {
	RegisterKey string // sha256 нормализованного названия кассы, 64 знака
	FirstDay    time.Time
	LastDay     time.Time
	Shifts      []Shift
	// TotalsVerified: итоговая строка отчёта сверена с суммой смен (false: итог в отчёте это формулы с сохранённым нулём, суммы смен не сверены).
	TotalsVerified bool
}

// ShiftDay — выручка кассы за день по сменам (день смены равен дню её открытия).
type ShiftDay struct {
	Day          time.Time
	CashKopecks  int64
	CardKopecks  int64
	TotalKopecks int64
	Receipts     int64
	Shifts       int
}

// ReadShifts читает и проверяет файл смен: строгий разбор, в каждой смене наличные плюс безналичные равны итогу и закрытие не раньше открытия,
// смены идут по возрастанию открытия, счётчики и суммы шапки равны сумме строк, период шапки равен наименьшему и наибольшему дню открытия.
// Сообщения об ошибках не содержат значений из файла.
func ReadShifts(r io.Reader) (*ShiftFile, error) {
	sc := bufio.NewScanner(r)
	sc.Buffer(make([]byte, 0, 64*1024), maxLine)
	if !sc.Scan() {
		if err := sc.Err(); err != nil {
			return nil, bad("чтение")
		}
		return nil, bad("файл пуст")
	}
	var m shiftMetaJSON
	if err := strict(sc.Bytes(), &m); err != nil || m.Type != "meta" {
		return nil, bad("шапка")
	}
	if m.Version != ShiftFormatVersion {
		return nil, bad("версия формата")
	}
	if m.Kind != "shifts" {
		return nil, bad("вид файла: не файл смен")
	}
	if !keyRe.MatchString(m.RegisterKey) {
		return nil, bad("ключ кассы")
	}
	first, err := parseDay(m.FirstDay)
	if err != nil {
		return nil, err
	}
	last, err := parseDay(m.LastDay)
	if err != nil {
		return nil, err
	}
	if last.Before(first) {
		return nil, bad("период")
	}
	if m.Shifts < 1 || m.Shifts > MaxShifts || m.Days < 1 {
		return nil, bad("счётчики шапки")
	}
	f := &ShiftFile{RegisterKey: m.RegisterKey, FirstDay: first, LastDay: last, Shifts: make([]Shift, 0, m.Shifts), TotalsVerified: m.TotalsVerified}
	var rc, cash, card, total int64
	days := map[time.Time]bool{}
	var prev time.Time
	for sc.Scan() {
		n := len(f.Shifts) + 2
		if len(f.Shifts) >= m.Shifts {
			return nil, bad("смен больше, чем в шапке")
		}
		var l shiftLineJSON
		if err := strict(sc.Bytes(), &l); err != nil || l.Type != "shift" {
			return nil, bad("строка %d", n)
		}
		opened, err := time.Parse(shiftMoment, l.Opened)
		if err != nil || opened.Format(shiftMoment) != l.Opened {
			return nil, bad("строка %d: момент открытия", n)
		}
		s := Shift{Opened: opened, Receipts: l.Receipts, CashKopecks: l.CashKopecks, CardKopecks: l.CardKopecks, TotalKopecks: l.TotalKopecks}
		if l.Closed != nil {
			closed, err := time.Parse(shiftMoment, *l.Closed)
			if err != nil || closed.Format(shiftMoment) != *l.Closed {
				return nil, bad("строка %d: момент закрытия", n)
			}
			if closed.Before(opened) {
				return nil, bad("строка %d: закрытие раньше открытия", n)
			}
			s.Closed = &closed
		}
		if s.Receipts < 0 {
			return nil, bad("строка %d: число чеков", n)
		}
		if s.CashKopecks+s.CardKopecks != s.TotalKopecks {
			return nil, bad("строка %d: наличные и безналичные не равны итогу", n)
		}
		if opened.Before(prev) {
			return nil, bad("смены идут не по порядку")
		}
		prev = opened
		days[dayOnly(opened)] = true
		f.Shifts = append(f.Shifts, s)
		rc += s.Receipts
		cash += s.CashKopecks
		card += s.CardKopecks
		total += s.TotalKopecks
	}
	if err := sc.Err(); err != nil {
		return nil, bad("чтение")
	}
	switch {
	case len(f.Shifts) != m.Shifts:
		return nil, bad("смен меньше, чем в шапке")
	case len(days) != m.Days:
		return nil, bad("число дней не совпадает с шапкой")
	case !first.Equal(minDay(days)) || !last.Equal(maxDay(days)):
		return nil, bad("период шапки не совпадает с днями")
	case rc != m.Receipts || cash != m.CashKopecks || card != m.CardKopecks || total != m.TotalKopecks:
		return nil, bad("суммы шапки не совпадают со строками")
	}
	return f, nil
}

func dayOnly(t time.Time) time.Time {
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
}

// DayTotals — выручка кассы по дням: смены одного дня складываются. Дни по возрастанию; дней без смен в списке нет.
func (f *ShiftFile) DayTotals() []ShiftDay {
	idx := map[time.Time]*ShiftDay{}
	var out []*ShiftDay
	for _, s := range f.Shifts {
		d := dayOnly(s.Opened)
		t := idx[d]
		if t == nil {
			t = &ShiftDay{Day: d}
			idx[d] = t
			out = append(out, t)
		}
		t.CashKopecks += s.CashKopecks
		t.CardKopecks += s.CardKopecks
		t.TotalKopecks += s.TotalKopecks
		t.Receipts += s.Receipts
		t.Shifts++
	}
	res := make([]ShiftDay, len(out))
	for i, t := range out {
		res[i] = *t
	}
	sort.Slice(res, func(i, j int) bool { return res[i].Day.Before(res[j].Day) })
	return res
}
