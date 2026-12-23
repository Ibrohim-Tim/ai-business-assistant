// Package margin считает валовую прибыль, маржу и наценку по строкам продаж (docs/design/profit-margin.md). Пакет чистый: ни базы, ни часов, ни
// сети. Строки продаж классифицируются по порогу один раз при построении свёртки; здесь же суммирование и проценты.
package margin

import (
	"errors"
	"fmt"
)

// Порог вероятной ошибки себестоимости: себестоимость строки больше K выручки строки. K по умолчанию 5 (решение владельца), допустимо от 2 до 1000.
const (
	DefaultSuspectFactor int64 = 5
	MinSuspectFactor     int64 = 2
	MaxSuspectFactor     int64 = 1000
)

// ErrBadThreshold — порог вне допустимого диапазона.
var ErrBadThreshold = errors.New("margin: порог вероятной ошибки вне диапазона")

// Thresholds — пороги классификации строк. Задаются при построении свёртки (загрузка клиента или демо-посев).
type Thresholds struct {
	SuspectFactor int64
}

// Default — пороги по умолчанию.
func Default() Thresholds { return Thresholds{SuspectFactor: DefaultSuspectFactor} }

// Validate отвергает порог вне MinSuspectFactor…MaxSuspectFactor.
func (t Thresholds) Validate() error {
	if t.SuspectFactor < MinSuspectFactor || t.SuspectFactor > MaxSuspectFactor {
		return fmt.Errorf("%w: %d (допустимо %d…%d)", ErrBadThreshold, t.SuspectFactor, MinSuspectFactor, MaxSuspectFactor)
	}
	return nil
}

// Line — строка продаж «магазин × день × позиция»: выручка и себестоимость в копейках, нетто возвратов.
type Line struct {
	RevenueKopecks int64
	CostKopecks    int64
}

// Class — класс строки.
type Class int

// Классы строк. Costed и Loss входят в маржу, NoCost и Suspect нет.
const (
	Costed  Class = iota // 0 < себестоимость ≤ выручка, либо возврат с отрицательной себестоимостью
	NoCost               // себестоимость пуста или нулевая
	Loss                 // выручка < себестоимость ≤ K × выручка: в марже, находка «себестоимость выше цены»
	Suspect              // себестоимость > K × выручка, либо отрицательная выручка при положительной себестоимости, либо отрицательная себестоимость при положительной выручке
)

// InMargin — строка участвует в марже.
func (c Class) InMargin() bool { return c == Costed || c == Loss }

// Classify относит строку к классу. Нулевая себестоимость при любой выручке это «без себестоимости»; возврат (выручка ≤ 0 и себестоимость < 0) входит
// в маржу нетто; остальные несогласованные знаки это вероятная ошибка.
func (t Thresholds) Classify(l Line) Class {
	r, c := l.RevenueKopecks, l.CostKopecks
	switch {
	case c == 0:
		return NoCost
	case r > 0:
		switch {
		case c < 0:
			return Suspect
		case c > t.SuspectFactor*r:
			return Suspect
		case c > r:
			return Loss
		}
		return Costed
	default: // r ≤ 0, c ≠ 0
		if c < 0 {
			return Costed
		}
		return Suspect
	}
}

// Day — суммы продаж за период по классам строк (за день в свёртке, за месяц и окно после сложения).
type Day struct {
	Lines                 int
	RevenueCostedKopecks  int64 // выручка строк, вошедших в маржу
	CostKopecks           int64 // их себестоимость
	RevenueNoCostKopecks  int64
	RevenueSuspectKopecks int64
	CostSuspectKopecks    int64
	LossLines             int
	LossKopecks           int64 // на сколько себестоимость строк «выше цены» превышает их выручку
	SuspectLines          int
	NoCostLines           int
}

// Aggregate классифицирует строки и складывает их по классам.
func (t Thresholds) Aggregate(lines []Line) Day {
	var d Day
	for _, l := range lines {
		d.Lines++
		switch cl := t.Classify(l); cl {
		case NoCost:
			d.RevenueNoCostKopecks += l.RevenueKopecks
			d.NoCostLines++
		case Suspect:
			d.RevenueSuspectKopecks += l.RevenueKopecks
			d.CostSuspectKopecks += l.CostKopecks
			d.SuspectLines++
		default:
			d.RevenueCostedKopecks += l.RevenueKopecks
			d.CostKopecks += l.CostKopecks
			if cl == Loss {
				d.LossLines++
				d.LossKopecks += l.CostKopecks - l.RevenueKopecks
			}
		}
	}
	return d
}

// Add складывает два периода.
func (d Day) Add(o Day) Day {
	return Day{
		Lines:                 d.Lines + o.Lines,
		RevenueCostedKopecks:  d.RevenueCostedKopecks + o.RevenueCostedKopecks,
		CostKopecks:           d.CostKopecks + o.CostKopecks,
		RevenueNoCostKopecks:  d.RevenueNoCostKopecks + o.RevenueNoCostKopecks,
		RevenueSuspectKopecks: d.RevenueSuspectKopecks + o.RevenueSuspectKopecks,
		CostSuspectKopecks:    d.CostSuspectKopecks + o.CostSuspectKopecks,
		LossLines:             d.LossLines + o.LossLines,
		LossKopecks:           d.LossKopecks + o.LossKopecks,
		SuspectLines:          d.SuspectLines + o.SuspectLines,
		NoCostLines:           d.NoCostLines + o.NoCostLines,
	}
}

// TotalRevenueKopecks — выручка всех трёх классов: равна выручке продаж за период.
func (d Day) TotalRevenueKopecks() int64 {
	return d.RevenueCostedKopecks + d.RevenueNoCostKopecks + d.RevenueSuspectKopecks
}

// GrossProfitKopecks — валовая прибыль строк, вошедших в маржу.
func (d Day) GrossProfitKopecks() int64 { return d.RevenueCostedKopecks - d.CostKopecks }

// MarginBps — маржа в базисных пунктах от выручки строк в марже; nil, если выручка не положительна.
func (d Day) MarginBps() *int { return bps(d.GrossProfitKopecks(), d.RevenueCostedKopecks) }

// MarkupBps — наценка в базисных пунктах к себестоимости строк в марже; nil, если себестоимость не положительна.
func (d Day) MarkupBps() *int { return bps(d.GrossProfitKopecks(), d.CostKopecks) }

// bps — num/den в базисных пунктах, округление к ближайшему (половина от нуля); nil при неположительном знаменателе.
func bps(num, den int64) *int {
	if den <= 0 {
		return nil
	}
	n := num * 10000
	var v int64
	if n >= 0 {
		v = (n + den/2) / den
	} else {
		v = -((-n + den/2) / den)
	}
	out := int(v)
	return &out
}
