// Package storesales читает нормализованный файл продаж магазинной базы (его пишет backend/tools/storesales, docs/design/store-sales-loader.md)
// и сворачивает строки по дням через margin. Пакет чистый: ни базы, ни сети, ни часов; названий позиций и складов в файле нет.
package storesales

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"sort"
	"time"

	"assistant-backend/internal/margin"
)

// Формат файла.
const (
	FormatVersion = 1
	// MaxLines — предел строк в одном файле (месяц крупного магазина это десятки тысяч, год сотни тысяч).
	MaxLines = 5_000_000
	maxLine  = 1 << 20
)

// Детализация отчёта.
const (
	GranItem = "item" // по позициям дня
	GranDay  = "day"  // только по дням
)

// Ошибки чтения.
var (
	ErrFormat  = errors.New("storesales: файл строк не соответствует формату")
	ErrDayOnly = errors.New("storesales: отчёт только по дням: маржа по классам строк не считается")
)

// Line — строка продаж за день: по позиции (GranItem) или итог дня (GranDay).
type Line struct {
	Day            time.Time
	QtyMilli       int64
	RevenueKopecks int64
	CostKopecks    int64 // 0 при HasCost == false
	HasCost        bool  // в файле себестоимость была числом (в том числе нулём)
}

// File — разобранный файл.
type File struct {
	Layout      string
	Granularity string
	FirstDay    time.Time
	LastDay     time.Time
	Lines       []Line
}

type metaJSON struct {
	Type           string `json:"type"`
	Version        int    `json:"version"`
	Layout         string `json:"layout"`
	Granularity    string `json:"granularity"`
	FirstDay       string `json:"first_day"`
	LastDay        string `json:"last_day"`
	Days           int    `json:"days"`
	Lines          int    `json:"lines"`
	QtyMilli       int64  `json:"qty_milli"`
	RevenueKopecks int64  `json:"revenue_kopecks"`
	CostKopecks    int64  `json:"cost_kopecks"`
}

type lineJSON struct {
	Type           string `json:"type"`
	Day            string `json:"day"`
	QtyMilli       int64  `json:"qty_milli"`
	RevenueKopecks *int64 `json:"revenue_kopecks"`
	CostKopecks    *int64 `json:"cost_kopecks"`
}

func bad(format string, a ...any) error {
	return fmt.Errorf("%w: %s", ErrFormat, fmt.Sprintf(format, a...))
}

func strict(raw []byte, v any) error {
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		return err
	}
	if dec.More() {
		return errors.New("лишнее после объекта")
	}
	return nil
}

func parseDay(s string) (time.Time, error) {
	d, err := time.Parse("2006-01-02", s)
	if err != nil || d.Format("2006-01-02") != s {
		return time.Time{}, bad("дата дня")
	}
	return d, nil
}

// Read читает и проверяет файл: строгий разбор, счётчики и суммы шапки равны сумме строк, дни не убывают, у отчёта по дням день один раз,
// первый и последний день шапки равны наименьшему и наибольшему дню строк (поэтому день вне периода шапки отвергается итоговой проверкой).
// Сообщения об ошибках не содержат значений из файла.
func Read(r io.Reader) (*File, error) {
	sc := bufio.NewScanner(r)
	sc.Buffer(make([]byte, 0, 64*1024), maxLine)
	if !sc.Scan() {
		if err := sc.Err(); err != nil {
			return nil, bad("чтение")
		}
		return nil, bad("файл пуст")
	}
	var m metaJSON
	if err := strict(sc.Bytes(), &m); err != nil || m.Type != "meta" {
		return nil, bad("шапка")
	}
	if m.Version != FormatVersion {
		return nil, bad("версия формата")
	}
	if m.Layout != "A" && m.Layout != "B" {
		return nil, bad("раскладка")
	}
	if m.Granularity != GranItem && m.Granularity != GranDay {
		return nil, bad("детализация")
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
	if m.Lines < 1 || m.Lines > MaxLines {
		return nil, bad("счётчики шапки")
	}
	want := "line"
	if m.Granularity == GranDay {
		want = "day"
	}
	f := &File{Layout: m.Layout, Granularity: m.Granularity, FirstDay: first, LastDay: last, Lines: make([]Line, 0, m.Lines)}
	var qty, rev, cost int64
	days := map[time.Time]bool{}
	var prev time.Time
	for sc.Scan() {
		if len(f.Lines) >= m.Lines {
			return nil, bad("строк больше, чем в шапке")
		}
		var l lineJSON
		if err := strict(sc.Bytes(), &l); err != nil || l.Type != want {
			return nil, bad("строка %d", len(f.Lines)+2)
		}
		if l.RevenueKopecks == nil {
			return nil, bad("строка %d: нет выручки", len(f.Lines)+2)
		}
		d, err := parseDay(l.Day)
		if err != nil {
			return nil, err
		}
		if d.Before(prev) {
			return nil, bad("дни идут не по порядку")
		}
		if m.Granularity == GranDay && days[d] {
			return nil, bad("день повторяется")
		}
		prev, days[d] = d, true
		ln := Line{Day: d, QtyMilli: l.QtyMilli, RevenueKopecks: *l.RevenueKopecks}
		if l.CostKopecks != nil {
			ln.CostKopecks, ln.HasCost = *l.CostKopecks, true
		}
		f.Lines = append(f.Lines, ln)
		qty += ln.QtyMilli
		rev += ln.RevenueKopecks
		cost += ln.CostKopecks
	}
	if err := sc.Err(); err != nil {
		return nil, bad("чтение")
	}
	switch {
	case len(f.Lines) != m.Lines:
		return nil, bad("строк меньше, чем в шапке")
	case len(days) != m.Days:
		return nil, bad("число дней не совпадает с шапкой")
	case !first.Equal(minDay(days)) || !last.Equal(maxDay(days)):
		return nil, bad("период шапки не совпадает с днями")
	case qty != m.QtyMilli || rev != m.RevenueKopecks || cost != m.CostKopecks:
		return nil, bad("суммы шапки не совпадают со строками")
	}
	return f, nil
}

func minDay(m map[time.Time]bool) time.Time {
	var out time.Time
	for d := range m {
		if out.IsZero() || d.Before(out) {
			out = d
		}
	}
	return out
}

func maxDay(m map[time.Time]bool) time.Time {
	var out time.Time
	for d := range m {
		if d.After(out) {
			out = d
		}
	}
	return out
}

// DayResult — итог дня: суммы по классам строк и общие количество и выручка.
type DayResult struct {
	Day            time.Time
	Margin         margin.Day
	QtyMilli       int64
	RevenueKopecks int64 // вся выручка дня, по всем классам
}

// Summarize сворачивает строки по дням. У отчёта только по дням классов нет: ErrDayOnly (такой файл идёт в сверку, не в маржу).
func (f *File) Summarize(t margin.Thresholds) ([]DayResult, error) {
	if f.Granularity != GranItem {
		return nil, ErrDayOnly
	}
	if err := t.Validate(); err != nil {
		return nil, err
	}
	by := map[time.Time][]margin.Line{}
	res := map[time.Time]*DayResult{}
	for _, l := range f.Lines {
		by[l.Day] = append(by[l.Day], margin.Line{RevenueKopecks: l.RevenueKopecks, CostKopecks: l.CostKopecks})
		r := res[l.Day]
		if r == nil {
			r = &DayResult{Day: l.Day}
			res[l.Day] = r
		}
		r.QtyMilli += l.QtyMilli
		r.RevenueKopecks += l.RevenueKopecks
	}
	out := make([]DayResult, 0, len(res))
	for d, r := range res {
		r.Margin = t.Aggregate(by[d])
		out = append(out, *r)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Day.Before(out[j].Day) })
	return out, nil
}

// DayTotal — выручка и себестоимость дня по всем строкам (для сверки; себестоимость только у строк, где она была).
type DayTotal struct {
	Day            time.Time
	RevenueKopecks int64
	CostKopecks    int64
	QtyMilli       int64
}

// DayTotals — итоги по дням для обеих детализаций.
func (f *File) DayTotals() []DayTotal {
	idx := map[time.Time]*DayTotal{}
	var out []*DayTotal
	for _, l := range f.Lines {
		t := idx[l.Day]
		if t == nil {
			t = &DayTotal{Day: l.Day}
			idx[l.Day] = t
			out = append(out, t)
		}
		t.RevenueKopecks += l.RevenueKopecks
		t.CostKopecks += l.CostKopecks
		t.QtyMilli += l.QtyMilli
	}
	res := make([]DayTotal, len(out))
	for i, t := range out {
		res[i] = *t
	}
	sort.Slice(res, func(i, j int) bool { return res[i].Day.Before(res[j].Day) })
	return res
}
