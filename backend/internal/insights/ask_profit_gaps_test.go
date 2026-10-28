package insights

import (
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/reports"
)

// Первый день данных (data_from) в /ask по прибыли. Порядок как у расходов: (1) начало данных
// неизвестно; (2) весь период раньше данных; (3) период начинается раньше данных; (4) база сравнения
// покрыта частично; (5) вся база раньше данных. В (1)–(5) вердикта нет, notes пусты, серия и причины не
// строятся. Покрытие считают periodCoverage и monthCoverage (coverage.go).

func pfDate(y int, m time.Month, d int) *reports.Date {
	v := nd(y, m, d)
	return &v
}

// pfWithDataFrom — отчёт с заданным первым днём данных (nil — неизвестен).
func pfWithDataFrom(f *pfFake, period string, from *reports.Date) *pfFake {
	r := f.byPeriod[period]
	r.DataFrom = from
	f.byPeriod[period] = r
	return f
}

func pfNoNotes(t *testing.T, name string, a Answer) {
	t.Helper()
	if a.Notes == nil || len(a.Notes) != 0 {
		t.Errorf("%s: notes %q, ожидались пустые (не nil)", name, a.Notes)
	}
}

func TestProfitDataFromUnknown(t *testing.T) {
	for _, period := range []string{"last_month", "this_month"} {
		f := pfComplete(pfProfitSide(pfBase), pfProfitSide(pfBase))
		if period == "this_month" {
			f = pfPartial(pfProfitSide(pfBase), pfProfitSide(pfBase))
		}
		a := pfAsk(t, pfWithDataFrom(f, period, nil), period, nil)
		wantList(t, period+": виды", exKinds(a), string(pfKUnknown))
		wantList(t, period+": тексты", exTexts(a), askNorm("Неизвестно, с какого дня есть данные, поэтому оценить прибыль за период нельзя."))
		pfNoNotes(t, period, a)
	}
}

// Весь период раньше первого дня данных: «данных ещё не было», а не «прибыль 0».
func TestProfitPeriodBeforeDataFrom(t *testing.T) {
	f := pfWithDataFrom(pfComplete(pfProfitSide(pfBase), pfProfitSide(pfBase)), "last_month", pfDate(2026, time.September, 10))
	a := pfAsk(t, f, "last_month", nil)
	wantList(t, "виды", exKinds(a), string(pfKNoDataYet))
	wantList(t, "тексты", exTexts(a), "Данных за этот период ещё не было: они начинаются с 10 сентября 2026 года.")
	pfNoNotes(t, "период до данных", a)
}

// Период начинается раньше первого дня данных, в том числе когда это его последний день.
func TestProfitPeriodStartsBeforeDataFrom(t *testing.T) {
	const want = "Данные начинаются с 10 сентября 2026 года, поэтому прибыль за этот период неполная, а сравнить её с прошлым периодом нельзя."
	f := pfWithDataFrom(pfPartial(pfProfitSide(pfBase), pfProfitSide(pfBase)), "this_month", pfDate(2026, time.September, 10))
	a := pfAsk(t, f, "this_month", nil)
	wantList(t, "неполный месяц: виды", exKinds(a), string(pfKDataFrom))
	wantList(t, "неполный месяц: тексты", exTexts(a), want)
	pfNoNotes(t, "неполный месяц", a)

	// data_from в последний день периода: период всё равно неполный.
	f = pfWithDataFrom(pfComplete(pfProfitSide(pfBase), pfProfitSide(pfBase)), "last_month", pfDate(2026, time.August, 31))
	a = pfAsk(t, f, "last_month", nil)
	wantList(t, "последний день: виды", exKinds(a), string(pfKDataFrom))
	wantList(t, "последний день: тексты", exTexts(a),
		"Данные начинаются с 31 августа 2026 года, поэтому прибыль за этот период неполная, а сравнить её с прошлым периодом нельзя.")

	// Сумм, процентов и причин в таком ответе нет: после даты в тексте не остаётся цифр.
	for _, f := range a.Findings {
		if txContainsDigit(strings.ReplaceAll(askNorm(f.Text), "31 августа 2026 года", "")) {
			t.Errorf("в ответе без данных сумма или процент: %q", f.Text)
		}
	}
}

// База сравнения покрыта частично: итог периода правдив и идёт первым, затем фраза о базе.
func TestProfitBaseIncomplete(t *testing.T) {
	cases := []struct {
		name string
		cur  int64
		want string
	}{
		{"прибыль", 200_000_000, "Прибыль за август — " + rs(200_000_000) + "."},
		{"убыток", -150_000_000, "Убыток за август — " + rs(150_000_000) + "."},
		{"нуль", 0, "За август прибыли нет: доходы равны расходам."},
	}
	for _, c := range cases {
		// data_from 15 июля: август покрыт целиком, июль только со второй половины.
		f := pfWithDataFrom(pfComplete(pfProfitSide(c.cur), pfProfitSide(pfBase)), "last_month", pfDate(2026, time.July, 15))
		a := pfAsk(t, f, "last_month", nil)
		wantList(t, c.name+": виды", exKinds(a), string(pfKTotal), string(pfKBaseIncomplete))
		wantList(t, c.name+": тексты", exTexts(a), askNorm(c.want),
			"Сравнить нельзя: данные за прошлый период начинаются с 15 июля 2026 года.")
		pfNoNotes(t, c.name, a)
	}
}

// Вся база раньше первого дня данных: сравнить не с чем.
func TestProfitBaseBeforeData(t *testing.T) {
	f := pfWithDataFrom(pfComplete(pfProfitSide(200_000_000), pfProfitSide(pfBase)), "last_month", pfDate(2026, time.August, 1))
	a := pfAsk(t, f, "last_month", nil)
	wantList(t, "виды", exKinds(a), string(pfKTotal), string(pfKBaseBefore))
	wantList(t, "тексты", exTexts(a), askNorm("Прибыль за август — "+rs(200_000_000)+"."),
		"Сравнить не с чем: данных за прошлый период ещё не было, они начинаются с 1 августа 2026 года.")
	pfNoNotes(t, "база до данных", a)
}

// В ответах без данных нет ни серии снижений, ни причин, даже если ряд месяцев «падает».
func TestProfitDataGapsHaveNoSeriesAndNoDrivers(t *testing.T) {
	months := pfMonths(2026, time.August, false, 50_000_000, 150_000_000, 160_000_000, 140_000_000, 100_000_000, 60_000_000)
	rep := pfReport(2026, time.August, 31, false, pfSide{income: 300_000_000, expense: 200_000_000}, pfSide{income: 500_000_000, expense: 200_000_000}, months)
	for name, from := range map[string]*reports.Date{
		"неизвестно":  nil,
		"база частью": pfDate(2026, time.July, 15),
		"база до":     pfDate(2026, time.August, 1),
		"период до":   pfDate(2026, time.September, 10),
		"период с":    pfDate(2026, time.August, 15),
	} {
		r := rep
		r.DataFrom = from
		a := pfAsk(t, &pfFake{byPeriod: map[string]reports.ProfitReport{"last_month": r}}, "last_month", nil)
		for _, f := range a.Findings {
			if f.Kind == pfKDecline || f.Kind == pfKDrivers || f.Kind == pfKChange {
				t.Errorf("%s: в ответе без данных находка %s", name, f.Kind)
			}
		}
		pfNoNotes(t, name, a)
	}
}

// Неполный месяц: база не применяется, поэтому её покрытие значения не имеет. data_from 1 сентября
// покрывает сентябрь целиком; август раньше данных, но это ничего не ломает.
func TestProfitPartialMonthIgnoresBaseCoverage(t *testing.T) {
	f := pfWithDataFrom(pfPartial(pfProfitSide(200_000_000), pfProfitSide(pfBase)), "this_month", pfDate(2026, time.September, 1))
	a := pfAsk(t, f, "this_month", nil)
	wantList(t, "виды", exKinds(a), string(pfKTotal))
	// Ряд месяцев целиком раньше data_from: серия не оценивалась, и это сказано.
	wantList(t, "notes", a.Notes,
		"Период: 1"+dash+"29"+nb+"сентября"+nb+"2026, месяц не закончен; прибыль за неполный месяц с прошлым периодом не сравнивается.",
		"Динамика за несколько месяцев не оценивалась: мало завершённых месяцев данных.")
}

// Границы покрытия: data_from в первый день периода покрывает его целиком, на день позже
// делает неполным.
func TestProfitDataFromBoundaries(t *testing.T) {
	complete := func(day int) Answer {
		f := pfWithDataFrom(pfComplete(pfProfitSide(200_000_000), pfProfitSide(pfBase)), "last_month", pfDate(2026, time.August, day))
		return pfAsk(t, f, "last_month", nil)
	}
	if got := exKinds(complete(1)); len(got) == 0 || got[0] != string(pfKTotal) {
		t.Errorf("data_from 1 августа: виды %v, период покрыт, ожидался итог с фразой о базе", got)
	}
	if got := exKinds(complete(2)); len(got) != 1 || got[0] != string(pfKDataFrom) {
		t.Errorf("data_from 2 августа: виды %v, ожидалась profit_data_from", got)
	}
}

// data_from посреди ряда рвёт серию: месяц с неполным покрытием не звено. Тут завершённых месяцев
// с полным покрытием меньше четырёх, серия не оценивается, и это сказано.
func TestProfitSeriesBrokenByDataFrom(t *testing.T) {
	months := pfMonths(2026, time.August, false, 50_000_000, 150_000_000, 160_000_000, 140_000_000, 100_000_000, 60_000_000)
	rep := pfReport(2026, time.August, 31, false, pfProfitSide(60_000_000), pfProfitSide(100_000_000), months)
	rep.DataFrom = pfDate(2026, time.June, 15) // июнь неполон, май и раньше до данных
	a := pfAsk(t, &pfFake{byPeriod: map[string]reports.ProfitReport{"last_month": rep}}, "last_month", nil)
	for _, f := range a.Findings {
		if f.Kind == pfKDecline {
			t.Errorf("серия по месяцам до data_from: %q", f.Text)
		}
	}
	if len(a.Notes) != 2 || a.Notes[1] != "Динамика за несколько месяцев не оценивалась: мало завершённых месяцев данных." {
		t.Errorf("notes %q", a.Notes)
	}
}
