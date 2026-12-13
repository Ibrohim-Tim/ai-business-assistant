package insights

import (
	"context"
	"log"
	"runtime/debug"

	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

// seasonalPriorYears — сколько прошлых лет берёт сезонное правило.
const seasonalPriorYears = 2

// Reports — то, что Evaluate берёт у слоя отчётов. Интерфейс, а не
// *reports.Service, чтобы пакет не ходил в БД сам, а сбои и паники правил
// проверялись подставными отчётами.
type Reports interface {
	Balance(ctx context.Context, clientID uuid.UUID) (reports.BalanceReport, error)
	Receivables(ctx context.Context, clientID uuid.UUID) (reports.ReceivablesReport, error)
	Payables(ctx context.Context, clientID uuid.UUID) (reports.PayablesReport, error)
	Deadlines(ctx context.Context, clientID uuid.UUID) (reports.DeadlinesReport, error)
	Expenses(ctx context.Context, clientID uuid.UUID, period string) (reports.ExpensesReport, error)
	Profit(ctx context.Context, clientID uuid.UUID, period string) (reports.ProfitReport, error)
}

var _ Reports = (*reports.Service)(nil)

// ruleOrder — фиксированный порядок правил: в нём идут списки Evaluated и
// NotEvaluated и оговорки, поэтому результат не зависит от порядка вычислений.
var ruleOrder = []Rule{
	RuleReceivableOverdue, RuleCashGap, RuleRunway,
	RuleProfitDecline, RuleCategoryChange, RuleSeasonalOutlook,
}

// Status — что показывать на «Обзоре».
type Status string

const (
	// StatusNoData — as_of неизвестен (синхронизация ещё не прошла): правила не
	// оценивались, показывается пустое состояние «данных ещё нет».
	StatusNoData Status = "no_data"
	// StatusFlag — есть карточка (Evaluation.Chosen).
	StatusFlag Status = "flag"
	// StatusAllClear — флагов нет и оценены все непрогнозные правила: допустима
	// нейтральная сводка «ничего не сработало».
	StatusAllClear Status = "all_clear"
	// StatusInconclusive — флагов нет, но какое-то непрогнозное правило не
	// оценено. Карточка говорит только о проверенном и ничего не утверждает про
	// показатели не оценённых правил (в Evaluation.NotEvaluated).
	StatusInconclusive Status = "inconclusive"
)

// Evaluation — итог расчёта инсайтов клиента на его as_of.
type Evaluation struct {
	AsOf    *reports.Date // nil — данных ещё нет
	Chosen  *Flag         // карточка; nil, если флагов нет
	Others  []Flag        // остальные флаги в порядке приоритета: ничего не теряется
	Caveats []Caveat      // оговорки правил, независимо от флагов, в порядке правил

	Evaluated    []Rule
	NotEvaluated []Rule // нет вердикта, включая правила, упавшие с паникой
}

// Status выводит, что показывать на «Обзоре». Прогнозное правило без вердикта
// (например, нет прошлого года) нейтральную сводку не блокирует: оно ничего не
// утверждает о настоящем.
func (e Evaluation) Status() Status {
	switch {
	case e.AsOf == nil:
		return StatusNoData
	case e.Chosen != nil:
		return StatusFlag
	}
	for _, r := range e.NotEvaluated {
		if !ruleIsForecast(r) {
			return StatusInconclusive
		}
	}
	return StatusAllClear
}

// ruleIsForecast — все флаги правила прогнозные (по таблице приоритетов).
func ruleIsForecast(rule Rule) bool {
	found := false
	for _, e := range priorityTable {
		if e.rule == rule {
			if !e.forecast {
				return false
			}
			found = true
		}
	}
	return found
}

// liveReports — отчёты «на сейчас» (в отличие от закрытых месяцев).
type liveReports struct {
	balance     reports.BalanceReport
	receivables reports.ReceivablesReport
	payables    reports.PayablesReport
	deadlines   reports.DeadlinesReport
	profit      reports.ProfitReport
	expenses    reports.ExpensesReport
	// forecast — прогноз остатка на 30 дней; nil, если источник отчётов его не умеет (тогда правило «кассовый разрыв» не оценивается).
	forecast *reports.ForecastReport
}

// forecastSource — необязательная способность источника отчётов: прогноз остатка (reports.Service его умеет).
type forecastSource interface {
	Forecast(ctx context.Context, clientID uuid.UUID, horizon int) (reports.ForecastReport, error)
}

// cashGapRule запускает правило «кассовый разрыв» по прогнозу, если он собран.
func cashGapRule(live liveReports) Result {
	if live.forecast == nil {
		return Result{}
	}
	return CashGap(*live.forecast, live.payables, live.deadlines)
}

func collectLive(ctx context.Context, src Reports, clientID uuid.UUID) (l liveReports, err error) {
	if l.balance, err = src.Balance(ctx, clientID); err != nil {
		return l, err
	}
	if l.receivables, err = src.Receivables(ctx, clientID); err != nil {
		return l, err
	}
	if l.payables, err = src.Payables(ctx, clientID); err != nil {
		return l, err
	}
	if l.deadlines, err = src.Deadlines(ctx, clientID); err != nil {
		return l, err
	}
	if l.profit, err = src.Profit(ctx, clientID, ""); err != nil {
		return l, err
	}
	if l.expenses, err = src.Expenses(ctx, clientID, ""); err != nil {
		return l, err
	}
	if fs, ok := src.(forecastSource); ok {
		fc, err := fs.Forecast(ctx, clientID, cashGapWindowDays)
		if err != nil {
			return l, err
		}
		l.forecast = &fc
	}
	return l, nil
}

// sameAsOf — у всех живых отчётов (и у прогноза, если он собран) один as_of (или у всех он неизвестен).
func (l liveReports) sameAsOf() bool {
	base := l.balance.AsOf
	asOfs := []*reports.Date{l.receivables.AsOf, l.payables.AsOf, l.deadlines.AsOf, l.profit.AsOf, l.expenses.AsOf}
	if l.forecast != nil {
		asOfs = append(asOfs, l.forecast.AsOf)
	}
	for _, d := range asOfs {
		if (d == nil) != (base == nil) || (d != nil && !d.Time().Equal(base.Time())) {
			return false
		}
	}
	return true
}

// runRule вызывает правило и превращает панику в «не оценено»: ошибка вызывающего
// кода (скажем, не тот период отчёта) не должна ронять карточку целиком. Паника
// пишется в лог с трассировкой.
func runRule(rule Rule, f func() Result) (res Result) {
	defer func() {
		if r := recover(); r != nil {
			log.Printf("insights: правило %s упало, считаем его не оценённым: %v\n%s", rule, r, debug.Stack())
			res = Result{}
		}
	}()
	return f()
}

// Evaluate считает инсайты клиента: собирает отчёты, прогоняет шесть правил и
// выбирает единственную карточку по таблице приоритетов.
//
// Все отчёты считаются от as_of клиента, времени сервера нет. Шесть «живых»
// отчётов собираются подряд; если у них разный as_of (синхронизация записала
// новый день посередине), сбор повторяется один раз. Если расхождение осталось,
// правила, которые объединяют отчёты (cash_gap_30d, runway), сами возвращают
// «не оценено», остальные считают по своему отчёту. Закрытые месяцы для
// category_change и seasonal_outlook берутся после того, как as_of известен.
//
// Сбой получения отчёта возвращается ошибкой (обработчик отвечает 500): тихо
// превращать его в «не оценено» значило бы выдавать сбой инфраструктуры за
// «недостаточно данных». Паника правила, напротив, не роняет остальные правила
// (runRule); Select не обёрнут: паника там — повреждённые флаги.
func Evaluate(ctx context.Context, src Reports, clientID uuid.UUID) (Evaluation, error) {
	ev, _, err := evaluate(ctx, src, clientID)
	return ev, err
}

// evaluate — то же, что Evaluate, и отдаёт «живые» отчёты, по которым считались
// правила: находки /ask строятся из них, а не запрашиваются заново (иначе as_of
// мог бы разойтись с картиной правил).
func evaluate(ctx context.Context, src Reports, clientID uuid.UUID) (Evaluation, liveReports, error) {
	live, err := collectLive(ctx, src, clientID)
	if err != nil {
		return Evaluation{}, liveReports{}, err
	}
	if !live.sameAsOf() {
		if live, err = collectLive(ctx, src, clientID); err != nil {
			return Evaluation{}, liveReports{}, err
		}
	}
	if live.balance.AsOf == nil {
		return Evaluation{}, live, nil
	}
	asOf := *live.balance.AsOf

	// Закрытые месяцы для category_change.
	var prevMonth, yearAgo *reports.ExpensesReport
	if p := live.expenses.Period; p != nil {
		if p.Partial && live.expenses.Comparison != nil {
			r, err := src.Expenses(ctx, clientID, live.expenses.Comparison.Period.Key)
			if err != nil {
				return Evaluation{}, liveReports{}, err
			}
			prevMonth = &r
		}
		if key, ok := sameMonthLastYear(p.Key); ok {
			r, err := src.Expenses(ctx, clientID, key)
			if err != nil {
				return Evaluation{}, liveReports{}, err
			}
			yearAgo = &r
		}
	}

	// Прошлые годы для seasonal_outlook (только в окне последних 10 дней месяца).
	var priors []reports.ProfitReport
	for _, period := range SeasonalPriorPeriods(asOf.Time(), seasonalPriorYears) {
		r, err := src.Profit(ctx, clientID, period)
		if err != nil {
			return Evaluation{}, liveReports{}, err
		}
		priors = append(priors, r)
	}

	results := map[Rule]Result{
		RuleReceivableOverdue: runRule(RuleReceivableOverdue, func() Result { return ReceivableOverdue(live.receivables) }),
		RuleCashGap:           runRule(RuleCashGap, func() Result { return cashGapRule(live) }),
		RuleRunway:            runRule(RuleRunway, func() Result { return Runway(live.balance, live.profit) }),
		RuleProfitDecline:     runRule(RuleProfitDecline, func() Result { return ProfitDecline(live.profit) }),
		RuleCategoryChange:    runRule(RuleCategoryChange, func() Result { return CategoryChange(live.expenses, prevMonth, yearAgo) }),
		RuleSeasonalOutlook:   runRule(RuleSeasonalOutlook, func() Result { return SeasonalOutlook(live.profit, priors) }),
	}

	ev := Evaluation{AsOf: &asOf}
	var flags []Flag
	for _, rule := range ruleOrder {
		res := results[rule]
		if !res.Evaluated {
			ev.NotEvaluated = append(ev.NotEvaluated, rule)
			continue
		}
		ev.Evaluated = append(ev.Evaluated, rule)
		flags = append(flags, res.Flags...)
		ev.Caveats = append(ev.Caveats, res.Caveats...)
	}
	ev.Chosen, ev.Others = Select(flags)
	return ev, live, nil
}

// allFlags — выбранный флаг и остальные в порядке приоритета.
func (e Evaluation) allFlags() []Flag {
	if e.Chosen == nil {
		return nil
	}
	return append([]Flag{*e.Chosen}, e.Others...)
}

func (e Evaluation) evaluated(rule Rule) bool {
	for _, r := range e.Evaluated {
		if r == rule {
			return true
		}
	}
	return false
}
