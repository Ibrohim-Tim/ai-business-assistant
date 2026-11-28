package chat

import (
	"testing"
	"time"
)

func day(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 12, 0, 0, 0, time.UTC) }

// Период у интентов с периодом (расходы за…): год месяца без года выбирает код — ближайший прошедший месяц.
func TestПериодМесяцБезГода(t *testing.T) {
	cases := []struct {
		now  time.Time
		q    string
		want string
	}{
		// сентябрь 2026
		{day(2026, 9, 29), "расходы в сентябре", PeriodThisMonth},
		{day(2026, 9, 29), "расходы в августе", PeriodLastMonth},
		{day(2026, 9, 29), "расходы в июле", "2026-07"},
		{day(2026, 9, 29), "расходы в январе", "2026-01"},
		{day(2026, 9, 29), "расходы в декабре", "2025-12"}, // декабрь ещё впереди: берём прошлогодний
		{day(2026, 9, 29), "расходы в октябре", "2025-10"},
		{day(2026, 9, 29), "расходы в мае", "2026-05"},
		{day(2026, 9, 29), "расходы в марте", "2026-03"},
		{day(2026, 9, 29), "расходы в янв", "2026-01"},
		{day(2026, 9, 29), "расходы в ферваль", "2026-02"}, // опечатка в названии
		// на стыке лет
		{day(2027, 1, 10), "расходы в декабре", PeriodLastMonth},
		{day(2027, 1, 10), "расходы в январе", PeriodThisMonth},
		{day(2027, 1, 10), "расходы в ноябре", "2026-11"},
		{day(2027, 1, 10), "расходы в феврале", "2026-02"},
		{day(2027, 3, 1), "расходы в феврале", PeriodLastMonth},
		// год назван
		{day(2026, 9, 29), "расходы в июле 2025", "2025-07"},
		{day(2026, 9, 29), "расходы в декабре 2025", "2025-12"},
		{day(2026, 9, 29), "расходы в сентябре 2026", PeriodThisMonth},
		{day(2026, 9, 29), "расходы в августе 2026", PeriodLastMonth},
		{day(2026, 9, 29), "расходы в июле прошлого года", "2025-07"},
		{day(2026, 9, 29), "расходы в июле этого года", "2026-07"},
		// явный ключ
		{day(2026, 9, 29), "расходы 2026-03", "2026-03"},
		{day(2026, 9, 29), "расходы 2026-09", PeriodThisMonth},
		{day(2026, 9, 29), "расходы 2026-08", PeriodLastMonth},
		// относительные
		{day(2026, 9, 29), "расходы за прошлый месяц", PeriodLastMonth},
		{day(2026, 9, 29), "расходы в прошлом месяце", PeriodLastMonth},
		{day(2026, 9, 29), "расходы в этом месяце", PeriodThisMonth},
		{day(2026, 9, 29), "расходы за текущий месяц", PeriodThisMonth},
		{day(2026, 9, 29), "расходы за месяц", PeriodThisMonth},
		{day(2026, 9, 29), "расходы", PeriodThisMonth},
	}
	for _, c := range cases {
		r := Route(c.q, c.now)
		if r.Status != StatusRouted || r.Intent != ExpensesTotal || r.Period != c.want {
			t.Errorf("«%s» (сегодня %s): получили %s %s %q, ждали expenses_total %q", c.q, c.now.Format("2006-01-02"), r.Status, r.Intent, r.Period, c.want)
		}
	}
}

// Период, которого отчёты не умеют, — «не понял» с причиной, а не ответ за этот месяц.
func TestПериодКоторогоНетВОтчётах(t *testing.T) {
	for _, q := range []string{
		"расходы за год", "расходы за 2025 год", "расходы в 2025", "расходы за квартал", "расходы за полгода",
		"расходы за неделю", "расходы на этой неделе", "расходы за последние три месяца", "расходы за 3 месяца",
		"расходы в июле и августе", "расходы вчера", "расходы сегодня", "расходы в июле 2025 и 2026",
		"прибыль за прошлый год", "выручка за год",
	} {
		r := Route(q, corpusNow)
		if r.Status != StatusUnclear || r.Reason != ReasonPeriod {
			t.Errorf("«%s»: получили %s %s (причина %q), ждали unclear period_unsupported", q, r.Status, r.Intent, r.Reason)
		}
		if len(r.Suggestions) == 0 {
			t.Errorf("«%s»: нет вариантов чипов", q)
		}
	}
}

// Месяц в будущем — вопрос о будущем, а не «расходы за этот месяц».
func TestПериодВБудущемЭтоПрогноз(t *testing.T) {
	for _, q := range []string{"расходы в декабре 2026", "расходы 2026-10", "прибыль в январе 2027", "выручка в октябре 2026"} {
		r := Route(q, corpusNow)
		if r.Status != StatusRefusal || r.Intent != Forecast {
			t.Errorf("«%s»: получили %s %s, ждали refusal forecast", q, r.Status, r.Intent)
		}
	}
}

// У интента без периода месяц в вопросе не применяется: ответ идёт на сегодня, и роутер это помечает.
func TestПериодУИнтентаБезПериода(t *testing.T) {
	cases := []struct {
		q       string
		intent  Intent
		ignored bool
	}{
		{"кто мне должен в августе", ReceivablesTotal, true},
		{"кто мне должен в июле 2025", ReceivablesTotal, true},
		{"сколько на счетах в прошлом месяце", BalanceNow, true},
		{"кто мне должен за год", ReceivablesTotal, true},
		{"кто мне должен", ReceivablesTotal, false},
		{"сколько на счетах сейчас", BalanceNow, false},
		{"на сколько месяцев хватит денег", BalanceRunway, false},
		{"как изменился остаток по сравнению с прошлым месяцем", BalanceChange, false}, // база сравнения, не период вопроса
		{"какие платежи на этой неделе", PayablesDueWeek, false},
	}
	for _, c := range cases {
		r := Route(c.q, corpusNow)
		if r.Intent != c.intent || r.PeriodIgnored != c.ignored || r.Period != "" {
			t.Errorf("«%s»: %s, ignored=%v, period=%q; ждали %s, ignored=%v, период пуст", c.q, r.Intent, r.PeriodIgnored, r.Period, c.intent, c.ignored)
		}
	}
}

// «По сравнению с прошлым месяцем» — база сравнения, а период вопроса остаётся этим месяцем.
func TestПериодБазаСравнения(t *testing.T) {
	for _, q := range []string{"расходы по сравнению с прошлым месяцем", "прибыль против прошлого месяца", "расходы относительно августа"} {
		r := Route(q, corpusNow)
		if r.Period != PeriodThisMonth {
			t.Errorf("«%s»: период %q, ждали this_month", q, r.Period)
		}
	}
}

func TestПериодОфМесяца(t *testing.T) {
	now := day(2026, 9, 29)
	cases := []struct {
		y, m int
		kind periodKind
		key  string
	}{
		{2026, 9, pThis, PeriodThisMonth},
		{2026, 8, pLast, PeriodLastMonth},
		{2026, 7, pMonth, "2026-07"},
		{2025, 12, pMonth, "2025-12"},
		{2026, 10, pFuture, ""},
		{2027, 1, pFuture, ""},
	}
	for _, c := range cases {
		got := periodOfMonth(c.y, c.m, now)
		if got.kind != c.kind || got.key != c.key {
			t.Errorf("periodOfMonth(%d, %d) = %v %q, ждали %v %q", c.y, c.m, got.kind, got.key, c.kind, c.key)
		}
	}
}
