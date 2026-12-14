package chatllm

import (
	"context"
	"encoding/json"
	"errors"
	"strconv"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/chat"
	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

const (
	noDataMessage   = "Данных пока нет: синхронизация с учётом ещё не прошла."
	noPeriodMessage = "Данных за этот период пока нет."
	noCategoryText  = "Статьи расходов с таким названием у вас нет."
)

func emptyOutput(tool, message string, nm *Namer, lines bool) Output {
	return Output{Tool: tool, Empty: true, Message: message, Blocks: []Block{{Type: "notes", Notes: []string{message}}}, Lines: maskLines(nm, []string{message}, lines)}
}

// dataInfo заполняет дату данных и признак устаревших по правилам ответов чата.
func dataInfo(o *Output, asOf *reports.Date, today time.Time) {
	if asOf == nil {
		return
	}
	t := asOf.Time()
	t = time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
	o.AsOf = &t
	o.DataLine = "Данные на " + format.LongDate(t)
	o.Stale = reports.DaysBetween(t, today) > chat.StaleAfterDays
}

func signedRub(k int64) string {
	if k > 0 {
		return "+" + format.Rubles(k)
	}
	return format.Rubles(k)
}

// category — расходы по одной статье: сумма, доля и сравнение с прошлым периодом. Название статьи берётся из данных клиента;
// такой статьи нет — об этом сообщение, а не ноль.
func (e *Executor) category(ctx context.Context, id uuid.UUID, c Resolved, nm *Namer, lines bool, today time.Time) (Output, error) {
	rep, err := e.B.Expenses(ctx, id, c.Period)
	if errors.Is(err, reports.ErrInvalidPeriod) {
		return emptyOutput(c.Tool, noPeriodMessage, nm, lines), nil
	}
	if err != nil {
		return Output{}, err
	}
	if rep.AsOf == nil || rep.Period == nil {
		return emptyOutput(c.Tool, noDataMessage, nm, lines), nil
	}
	cat, ok := findCategory(rep.Categories, c.Category)
	if !ok {
		return emptyOutput(c.Tool, noCategoryText, nm, lines), nil
	}
	out := Output{Tool: c.Tool, Title: "Показываю: расходы по статье " + cat.Category}
	dataInfo(&out, rep.AsOf, today)
	period := chat.ActualPeriod(*rep.Period)
	notes := []string{"Доля в расходах периода: " + format.Percent(cat.ShareBps) + "."}
	if rep.Comparison != nil {
		notes = append(notes, "В предыдущем периоде ("+chat.ActualPeriod(rep.Comparison.Period)+") по этой статье: "+format.Rubles(cat.PreviousAmountKopecks)+".")
		switch {
		case cat.PreviousAmountKopecks == 0 && cat.AmountKopecks > 0:
			notes = append(notes, "Раньше расходов по этой статье не было, поэтому процент изменения не считается.")
		case cat.ChangeKopecks == 0:
			notes = append(notes, "Расходы по статье не изменились.")
		case cat.ChangeBps != nil:
			pct, _ := format.WholePercent(*cat.ChangeBps)
			notes = append(notes, "Изменение к предыдущему периоду: "+signedRub(cat.ChangeKopecks)+" ("+pct+").")
		default:
			notes = append(notes, "Изменение к предыдущему периоду: "+signedRub(cat.ChangeKopecks)+".")
		}
	}
	head := Block{Type: "headline", Label: "Расходы по статье «" + cat.Category + "» " + period, Value: format.Rubles(cat.AmountKopecks)}
	out.Blocks = []Block{head, {Type: "notes", Notes: notes}}
	if lines {
		out.Lines = maskLines(nm, append([]string{head.Label + ": " + head.Value}, notes...), true)
		out.Lines = append(out.Lines, nm.Mask(out.DataLine))
	}
	return out, nil
}

// compare — сравнение двух периодов по расходам, выручке или прибыли: разницу и процент считает код.
func (e *Executor) compare(ctx context.Context, id uuid.UUID, c Resolved, nm *Namer, lines bool, today time.Time) (Output, error) {
	a, errA := e.B.Profit(ctx, id, c.PeriodA)
	b, errB := e.B.Profit(ctx, id, c.PeriodB)
	for _, err := range []error{errA, errB} {
		if errors.Is(err, reports.ErrInvalidPeriod) {
			return emptyOutput(c.Tool, noPeriodMessage, nm, lines), nil
		}
		if err != nil {
			return Output{}, err
		}
	}
	value := func(r reports.ProfitReport) (int64, bool) {
		var p *int64
		switch c.Metric {
		case "expenses":
			p = r.ExpenseKopecks
		case "income":
			p = r.IncomeKopecks
		default:
			p = r.ProfitKopecks
		}
		if r.AsOf == nil || r.Period == nil || p == nil {
			return 0, false
		}
		return *p, true
	}
	va, okA := value(a)
	vb, okB := value(b)
	if !okA || !okB {
		return emptyOutput(c.Tool, noDataMessage, nm, lines), nil
	}
	label := map[string]string{"expenses": "Расходы", "income": "Выручка", "profit": "Прибыль"}[c.Metric]
	la, lb := chat.ActualPeriod(*a.Period), chat.ActualPeriod(*b.Period)
	out := Output{Tool: c.Tool, Title: "Показываю: сравнение периодов"}
	dataInfo(&out, a.AsOf, today)
	diff := va - vb
	change := "Изменение к периоду " + lb + ": " + signedRub(diff)
	switch {
	case vb == 0:
		change += ". Процент не считается: в базе сравнения ноль."
	case diff == 0:
		change = "Значения совпадают."
	default:
		base := vb
		if base < 0 {
			base = -base
		}
		pct, _ := format.WholePercent(int(diff * 10000 / base))
		change += " (" + pct + ")."
	}
	notes := []string{label + " " + lb + ": " + format.Rubles(vb) + ".", change}
	if a.Period.Partial || b.Period.Partial {
		notes = append(notes, "Один из периодов ещё не закончился, сравнение неполное.")
	}
	head := Block{Type: "headline", Label: label + " " + la, Value: format.Rubles(va)}
	out.Blocks = []Block{head, {Type: "notes", Notes: notes}}
	if lines {
		out.Lines = maskLines(nm, append([]string{head.Label + ": " + head.Value}, notes...), true)
		out.Lines = append(out.Lines, nm.Mask(out.DataLine))
	}
	return out, nil
}

// monthLabel — «сентябрь 2026» по ключу «2026-09».
func monthLabel(key string) string {
	t, err := time.Parse("2006-01", key)
	if err != nil {
		return key
	}
	return format.MonthNominative(t.Month()) + " " + strconv.Itoa(t.Year())
}

// chart — ряд графика: блок для приложения (данные ряда, подпись и текст для чтения вслух строит код) и строки для модели.
func (e *Executor) chart(ctx context.Context, id uuid.UUID, c Resolved, nm *Namer, lines bool, today time.Time) (Output, error) {
	metric := c.Metric
	switch c.Tool {
	case ToolBalanceSeries:
		metric = reports.ChartBalance
	case ToolCashflow:
		metric = reports.ChartCashflow
	}
	var (
		data         any
		asOf         *reports.Date
		caption, say string
		points       []string
		err          error
		params       = map[string]string{}
	)
	switch metric {
	case reports.ChartBalance:
		var ch reports.BalanceChart
		if ch, err = e.B.ChartBalanceSeries(ctx, id, c.Period, c.Months); err == nil {
			data, asOf, caption, say = ch, ch.AsOf, ch.SummaryText, ch.SpeechText
			for _, p := range ch.Points {
				if p.ValueKopecks != nil {
					points = append(points, "Остаток на конец месяца, "+monthLabel(p.Key)+": "+format.Rubles(*p.ValueKopecks)+".")
				}
			}
		}
		params["period"], params["months"] = c.Period, strconv.Itoa(c.Months)
	case reports.ChartCashflow:
		var ch reports.CashflowChart
		if ch, err = e.B.ChartCashflowSeries(ctx, id, c.Period, c.Months); err == nil {
			data, asOf, caption, say = ch, ch.AsOf, ch.SummaryText, ch.SpeechText
			for _, p := range ch.Points {
				if p.IncomeKopecks != nil && p.ExpenseKopecks != nil && p.ProfitKopecks != nil {
					points = append(points, monthLabel(p.Key)+": доходы "+format.Rubles(*p.IncomeKopecks)+", расходы "+format.Rubles(*p.ExpenseKopecks)+", прибыль "+format.Rubles(*p.ProfitKopecks)+".")
				}
			}
		}
		params["period"], params["months"] = c.Period, strconv.Itoa(c.Months)
	case reports.ChartExpensesByCategory:
		var ch reports.ExpensesChart
		if ch, err = e.B.ChartExpensesByCategorySeries(ctx, id, c.Period, c.Top); err == nil {
			data, asOf, caption, say = ch, ch.AsOf, ch.SummaryText, ch.SpeechText
		}
		params["period"], params["top"] = c.Period, strconv.Itoa(c.Top)
	case reports.ChartReceivablesAging:
		var ch reports.AgingChart
		if ch, err = e.B.ChartReceivablesAgingSeries(ctx, id); err == nil {
			data, asOf, caption, say = ch, ch.AsOf, ch.SummaryText, ch.SpeechText
		}
	case reports.ChartPayments30d:
		var ch reports.PaymentsChart
		if ch, err = e.B.ChartPayments30dSeries(ctx, id); err == nil {
			data, asOf, caption, say = ch, ch.AsOf, ch.SummaryText, ch.SpeechText
		}
	case reports.ChartReceivablesDebtors:
		var ch reports.DebtorsChart
		if ch, err = e.B.ChartReceivablesDebtorsSeries(ctx, id, c.Bucket); err == nil {
			data, asOf, caption, say = ch, ch.AsOf, ch.SummaryText, ch.SpeechText
			for _, r := range ch.Items {
				nm.Token(KindCounterparty, r.Name)
			}
		}
		params["bucket"] = c.Bucket
	default:
		return Output{}, ErrBadArgs
	}
	if errors.Is(err, reports.ErrInvalidPeriod) {
		return emptyOutput(c.Tool, noPeriodMessage, nm, lines), nil
	}
	if err != nil {
		return Output{}, err
	}
	if asOf == nil {
		return emptyOutput(c.Tool, noDataMessage, nm, lines), nil
	}
	raw, err := json.Marshal(data)
	if err != nil {
		return Output{}, err
	}
	out := Output{Tool: c.Tool, Title: "Показываю: график"}
	dataInfo(&out, asOf, today)
	out.Blocks = []Block{
		{Type: "chart", Chart: &ChartBlock{Metric: metric, Params: params, Data: raw, Caption: caption, Spoken: say}},
		{Type: "notes", Notes: []string{caption}},
	}
	if lines {
		out.Lines = maskLines(nm, append([]string{caption}, points...), true)
		out.Lines = append(out.Lines, nm.Mask(out.DataLine))
	}
	return out, nil
}

const noWithdrawalsText = "Изъятий из кассы за этот месяц в данных нет."

// withdrawals — изъятия из кассы за месяц и за три месяца: суммы из таблицы изъятий, не расход и не часть прибыли. Нет строк за месяц и за
// окно — сообщение «изъятий нет», а не ноль: у клиента, у которого загрузчик кассу не ведёт, ноль был бы неправдой.
func (e *Executor) withdrawals(ctx context.Context, id uuid.UUID, c Resolved, nm *Namer, lines bool, today time.Time) (Output, error) {
	rep, err := e.B.Withdrawals(ctx, id, c.Period)
	if errors.Is(err, reports.ErrInvalidPeriod) {
		return emptyOutput(c.Tool, noPeriodMessage, nm, lines), nil
	}
	if err != nil {
		return Output{}, err
	}
	if rep.AsOf == nil || rep.Period == nil {
		return emptyOutput(c.Tool, noDataMessage, nm, lines), nil
	}
	if rep.TotalKopecks == 0 && !rep.Shown {
		return emptyOutput(c.Tool, noWithdrawalsText, nm, lines), nil
	}
	out := Output{Tool: c.Tool, Title: "Показываю: изъято из кассы"}
	dataInfo(&out, rep.AsOf, today)
	period := chat.ActualPeriod(*rep.Period)
	label, value := "Изъято из кассы "+period, format.Rubles(rep.TotalKopecks)
	if rep.TotalKopecks < 0 {
		label, value = "Внесено в кассу "+period, format.Rubles(-rep.TotalKopecks)
	}
	var notes []string
	for _, k := range rep.Kinds {
		notes = append(notes, k.Label+": "+format.Rubles(k.AmountKopecks)+".")
	}
	if rep.Headline != "" {
		notes = append(notes, rep.Headline+".")
	}
	notes = append(notes, rep.Explanation)
	head := Block{Type: "headline", Label: label, Value: value}
	out.Blocks = []Block{head, {Type: "notes", Notes: notes}}
	if lines {
		out.Lines = maskLines(nm, append([]string{head.Label + ": " + head.Value}, notes...), true)
		out.Lines = append(out.Lines, nm.Mask(out.DataLine))
	}
	return out, nil
}

const (
	noAttentionText = "Замечаний по проверенным правилам нет."
	noRegistryText  = "Замечания по учёту сейчас недоступны."
)

// attention — «что требует внимания»: сработавшие сообщения реестра, допущенные в чат, слово в слово. Данных, из которых они
// строятся, у этого инструмента нет: тексты готовит реестр, а здесь они только показываются и отдаются модели как строки фактов.
func (e *Executor) attention(ctx context.Context, id uuid.UUID, c Resolved, nm *Namer, lines bool) (Output, error) {
	if e.Messages == nil {
		return emptyOutput(c.Tool, noRegistryText, nm, lines), nil
	}
	msgs, err := e.Messages.ChatMessages(ctx, id)
	if err != nil {
		return Output{}, err
	}
	if len(msgs) == 0 {
		return emptyOutput(c.Tool, noAttentionText, nm, lines), nil
	}
	out := Output{Tool: c.Tool, Title: "Показываю: что требует внимания"}
	notes := make([]string, len(msgs))
	for i, m := range msgs {
		notes[i] = m.Text
	}
	out.Blocks = []Block{{Type: "notes", Notes: notes}}
	if lines {
		out.Lines = maskLines(nm, notes, true)
	}
	return out, nil
}
