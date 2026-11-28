package chat

import (
	"testing"
	"time"
)

// Таблицы фраз для проверки роутера. Все фразы вымышленные: названий компаний, имён и сумм клиентов в них нет.
//
// Две таблицы с разным назначением:
//   - рабочая (corpus_work_test.go): по ней строится словарь, роутер обязан проходить её целиком; новая формулировка, которую
//     роутер не понял, добавляется сюда вместе с правкой словаря;
//   - отложенная (corpus_hold_test.go): написана другими словами ДО словаря, словарь по ней не настраивался и не настраивается;
//     по ней считается честная доля «не понял» и доля ошибочных ответов. Фразы из неё в рабочую не переносятся (иначе цифры
//     перестанут быть честными); исправленное словарём нужно записать новой фразой в рабочую таблицу, а старую оставить как есть.

// corpusNow — «сегодня» таблиц: дата данных демо-датасета (29 сентября 2026): текущий месяц 2026-09, прошлый 2026-08.
var corpusNow = time.Date(2026, time.September, 29, 12, 0, 0, 0, time.UTC)

// phrase — формулировка и ожидание. want: интент данных, служебный отказ (Advice, Loans, WhatIf, Forecast) или Unclear (не
// понял, в том числе вне темы и период, которого нет). period — ожидаемый ключ периода у интентов с периодом ("" — «этот месяц»
// по умолчанию).
type phrase struct {
	q      string
	want   Intent
	period string
}

func p(q string, want Intent) phrase { return phrase{q: q, want: want} }

func pp(q string, want Intent, period string) phrase {
	return phrase{q: q, want: want, period: period}
}

// matches сообщает, дал ли роутер ожидаемый ответ.
func (ph phrase) matches(r Result) bool {
	if r.Intent != ph.want {
		return false
	}
	wantStatus := StatusRouted
	switch ph.want {
	case Unclear:
		wantStatus = StatusUnclear
	case Advice, Loans, WhatIf, Forecast:
		wantStatus = StatusRefusal
	}
	if r.Status != wantStatus {
		return false
	}
	if wantStatus == StatusRouted && infoOf(ph.want).HasPeriod {
		want := ph.period
		if want == "" {
			want = PeriodThisMonth
		}
		return r.Period == want
	}
	return r.Period == ""
}

func runCorpus(t *testing.T, table []phrase) (bad []string) {
	t.Helper()
	for _, ph := range table {
		r := Route(ph.q, corpusNow)
		if !ph.matches(r) {
			bad = append(bad, ph.q)
			t.Logf("«%s»: ждали %s %q, получили %s %s %q (причина %q)", ph.q, ph.want, ph.period, r.Status, r.Intent, r.Period, r.Reason)
		}
	}
	return bad
}
