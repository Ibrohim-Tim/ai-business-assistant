package main

import (
	"context"
	"flag"
	"fmt"
	"io"

	"assistant-backend/internal/forecast"
	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/reports"
)

// runForecastCheck — «проверка прогноза задним числом»: только чтение. Для каждого из последних месяцев строит прогноз на 30 дней на конец месяца
// из данных того дня и сравнивает с тем, что было. В вывод попадают месяц (ГГГГ-ММ), отклонения в процентах и счётчики; сумм, дат дня,
// названий и идентификаторов нет.
func runForecastCheck(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("forecast-check", flag.ContinueOnError)
	fs.SetOutput(errw)
	c := addCommon(fs)
	client := fs.String("client", "", "UUID клиента")
	months := fs.Int("months", 12, "сколько последних месяцев проверить (1–36)")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	id, ok := parseClient(*client, errw)
	if !ok {
		return 2
	}
	if *months < 1 || *months > 36 {
		say(errw, "--months: от 1 до 36\n")
		return 2
	}
	s, code := open(c, repoRoot(), errw)
	if s == nil {
		return code
	}
	defer s.close()
	if err := loadclient.CheckSchema(s.gorm); err != nil {
		return refuse(errw, err)
	}
	svc := &reports.Service{DB: s.gorm}
	rows, err := svc.Backtest(context.Background(), id, *months)
	if err != nil {
		say(errw, "проверка не выполнена: %s\n", sanitize(err))
		return 2
	}
	say(out, "база: %s на %s, роль %s\n", s.name, s.host, *c.expectRole)
	say(out, "клиент %s: прогноз на %d дней на конец каждого из последних месяцев против факта; отклонение = прогноз минус факт, в процентах\n", id, reports.BacktestHorizon)
	say(out, "известные долги и налоговые сроки в прогноз прошлых дней не входят (в таблицах они только на сегодня)\n")
	printForecastCheck(out, rows)
	bt, err := svc.BacktestSummary(context.Background(), id, 6)
	if err != nil {
		say(errw, "надёжность не определена: %s\n", sanitize(err))
		return 2
	}
	say(out, "%s\n", reliabilityLine(bt))
	return 0
}

type metric struct {
	name string
	get  func(reports.BacktestRow) *int64
}

var forecastMetrics = []metric{
	{"поступления 28 дней", func(r reports.BacktestRow) *int64 { return r.Receipts28Bps }},
	{"поступления 3 мес.", func(r reports.BacktestRow) *int64 { return r.Receipts3mBps }},
	{"закупки 3 мес.", func(r reports.BacktestRow) *int64 { return r.Goods3mBps }},
	{"закупки 6 мес.", func(r reports.BacktestRow) *int64 { return r.Goods6mBps }},
	{"остаток без закупок", func(r reports.BacktestRow) *int64 { return r.BalanceNoGoodsBps }},
	{"остаток, закупки 3 мес.", func(r reports.BacktestRow) *int64 { return r.Balance3mBps }},
	{"остаток, закупки 6 мес.", func(r reports.BacktestRow) *int64 { return r.Balance6mBps }},
	{"остаток, все списания", func(r reports.BacktestRow) *int64 { return r.BalanceBps }},
}

func printForecastCheck(out io.Writer, rows []reports.BacktestRow) {
	if len(rows) == 0 {
		say(out, "проверять нечего: нет месяцев, у которых 30 дней после конца лежат в данных\n")
		return
	}
	say(out, "\n%-8s", "месяц")
	for _, m := range forecastMetrics {
		say(out, " | %-24s", m.name)
	}
	say(out, "\n")
	for _, r := range rows {
		say(out, "%-8s", r.Month)
		for _, m := range forecastMetrics {
			say(out, " | %-24s", percent(m.get(r)))
		}
		say(out, "\n")
	}
	say(out, "\nсводка: проверено месяцев, медиана модуля, наибольший модуль\n")
	for _, m := range forecastMetrics {
		n, med, mx := summarize(rows, m.get)
		say(out, "  %-26s %2d, %s, %s\n", m.name+":", n, percent(&med), percent(&mx))
	}
	say(out, "\nточнее (по медиане модуля на тех месяцах, где проверены оба варианта; при равенстве меньшее окно):\n")
	for _, pair := range [][3]int{{0, 1, 0}, {2, 3, 0}, {5, 6, 0}, {5, 7, 0}} {
		a, b := forecastMetrics[pair[0]], forecastMetrics[pair[1]]
		say(out, "  %s или %s: %s\n", a.name, b.name, moreAccurate(rows, a, b))
	}
}

// summarize: число проверенных месяцев, медиана и наибольший модуль отклонения.
func summarize(rows []reports.BacktestRow, get func(reports.BacktestRow) *int64) (n int, median, largest int64) {
	var values []int64
	for _, r := range rows {
		if v := get(r); v != nil {
			values = append(values, *v)
		}
	}
	b := forecast.NewBacktest(values)
	return b.Months, b.MedianAbsBps, b.MaxAbsBps
}

// moreAccurate сравнивает два варианта по медиане модуля на месяцах, где проверены оба.
func moreAccurate(rows []reports.BacktestRow, a, b metric) string {
	var both []reports.BacktestRow
	for _, r := range rows {
		if a.get(r) != nil && b.get(r) != nil {
			both = append(both, r)
		}
	}
	if len(both) == 0 {
		return "нет месяцев, где проверены оба"
	}
	_, ma, _ := summarize(both, a.get)
	_, mb, _ := summarize(both, b.get)
	switch {
	case mb < ma:
		return fmt.Sprintf("точнее «%s» (медиана %s против %s, месяцев %d)", b.name, percent(&mb), percent(&ma), len(both))
	default:
		return fmt.Sprintf("точнее «%s» (медиана %s против %s, месяцев %d)", a.name, percent(&ma), percent(&mb), len(both))
	}
}

func reliabilityLine(bt forecast.Backtest) string {
	head := fmt.Sprintf("надёжность прогноза экрана (последние 6 месяцев): проверено месяцев %d, медиана модуля %s, наибольший %s: ", bt.Months, percent(&bt.MedianAbsBps), percent(&bt.MaxAbsBps))
	if reason, bad := bt.Unreliable(); bad {
		return head + "ненадёжен, " + reason
	}
	return head + "надёжен"
}

// percent печатает базисные пункты процентом с одним знаком: 1153 → «11,5 %», -1325 → «-13,3 %», нет значения → «нет».
func percent(bps *int64) string {
	if bps == nil {
		return "нет"
	}
	v := *bps
	negative := v < 0
	if negative {
		v = -v
	}
	tenths := (v + 5) / 10
	sign := ""
	if negative && tenths > 0 {
		sign = "-" // минус у нуля («-0,0 %») не печатается
	}
	return fmt.Sprintf("%s%d,%d %%", sign, tenths/10, tenths%10)
}
