package insights

import (
	"context"
	"sort"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// Плитки карточки наверху «Обзора» (GET /v1/assistant/highlights). Сервер присылает готовые строки, клиент ничего не считает и не
// форматирует. Числа берутся из тех же отчётов и правил, что у daily-insight (collectLive, Runway, порог 15% category_change), своих
// формул нет. В плитках только суммы и количества: ни имён должников, ни названий контрагентов.

// TileID — закрытый список плиток. Клиент обязан переживать незнакомый id (добавление новых id контракт не ломает).
type TileID string

const (
	TileBalance            TileID = "balance"
	TileIncome7d           TileID = "income_7d"
	TileOverdueReceivables TileID = "overdue_receivables"
	TileNextDeadline       TileID = "next_deadline"
	TileRunway             TileID = "runway"
	TileProfitMonth        TileID = "profit_month"
	TilePayablesDue        TileID = "payables_due"
	TileExpensesMonth      TileID = "expenses_month_change"
)

// TileScope — по чему посчитана плитка. Когда выбран магазин, делятся по магазинам только поступления, прибыль и расходы месяца;
// остаток, долги, налоговые сроки и запас хода всегда по всей компании, и клиент подписывает такие плитки честно.
type TileScope string

const (
	ScopeCompany TileScope = "company"
	ScopeStore   TileScope = "store"
)

// storeScopedTiles — плитки, которые считаются по магазину, когда он выбран.
var storeScopedTiles = map[TileID]bool{TileIncome7d: true, TileProfitMonth: true, TileExpensesMonth: true}

// TileTone — тон плитки: нейтральная, внимание, тревога.
type TileTone string

const (
	ToneTileNeutral   TileTone = "neutral"
	ToneTileAttention TileTone = "attention"
	ToneTileAlert     TileTone = "alert"
)

// TileTarget — куда ведёт нажатие на плитку.
type TileTarget string

const (
	TargetBalance     TileTarget = "balance"
	TargetReceivables TileTarget = "receivables"
	TargetPayables    TileTarget = "payables"
	TargetDeadlines   TileTarget = "deadlines"
	TargetExpenses    TileTarget = "expenses"
	TargetProfit      TileTarget = "profit"
	TargetPayments    TileTarget = "payments"
)

// TrendDirection — направление изменения.
type TrendDirection string

const (
	TrendUp   TrendDirection = "up"
	TrendDown TrendDirection = "down"
	TrendFlat TrendDirection = "flat"
)

// Trend — изменение: направление и готовый текст ("+8% за 30 дн.").
type Trend struct {
	Direction TrendDirection
	Text      string
}

// Tile — одна плитка. AsOf — дата данных, из которых она посчитана (в ответ отдельным полем плитки не идёт).
type Tile struct {
	ID      TileID
	Value   string
	Caption string
	Trend   *Trend
	Tone    TileTone
	Target  TileTarget
	AsOf    time.Time
	Scope   TileScope
}

// Размеры карточки: не больше MaxTiles плиток, меньше MinTiles — карточка без плиток.
const (
	MaxTiles = 4
	MinTiles = 2

	// incomeWindowDays — окно плитки «поступило за 7 дней».
	incomeWindowDays = 7

	// Пороги в днях. Ближайший срок: внимание не позже 7 дней (ровно 7 — ещё внимание, 8 — спокойно). Запас хода: тревога меньше
	// 14 дней (ровно 14 — внимание), внимание меньше 30 (ровно 30 — плитки нет): пороги правила runway.
	deadlineAttentionDays = 7
	tileRunwayAlertDays   = runwayCriticalDays
	tileRunwayShowDays    = runwayWarningDays
)

// Highlights — результат: дата самых старых данных среди показанных плиток (nil, если плиток нет) и сами плитки.
type Highlights struct {
	AsOf  *reports.Date
	Tiles []Tile
}

// HighlightReports — то, что плитки берут у слоя отчётов: отчёты Evaluate и поступления за окно.
type HighlightReports interface {
	Reports
	IncomeWindow(ctx context.Context, clientID uuid.UUID, days int) (reports.IncomeWindowReport, error)
}

var _ HighlightReports = (*reports.Service)(nil)

// tileInput — данные, из которых строятся плитки.
type tileInput struct {
	balance     reports.BalanceReport
	receivables reports.ReceivablesReport
	payables    reports.PayablesReport
	deadlines   reports.DeadlinesReport
	profit      reports.ProfitReport // текущий месяц (period ""): его же берёт правило runway, всегда по компании
	profitShown reports.ProfitReport // текущий месяц для плитки прибыли: по магазину, когда он выбран, иначе тот же отчёт, что profit
	scoped      bool                 // выбран магазин: поступления, прибыль и расходы плиток по магазину
	profitLast  reports.ProfitReport // последний завершённый месяц
	expenses    reports.ExpensesReport
	income      reports.IncomeWindowReport
}

// BuildHighlights собирает отчёты клиента и выбирает плитки. Сбой отчёта — ошибка (обработчик ответит 500): тихо превращать его в
// «нет данных» значило бы выдавать сбой инфраструктуры за пустую карточку.
func BuildHighlights(ctx context.Context, src HighlightReports, clientID uuid.UUID) (Highlights, error) {
	// остаток, долги, сроки и запас хода не делятся по магазинам: они всегда по компании
	live, err := collectLive(reports.WithoutStore(ctx), src, clientID)
	if err != nil {
		return Highlights{}, err
	}
	in := tileInput{
		balance: live.balance, receivables: live.receivables, payables: live.payables,
		deadlines: live.deadlines, profit: live.profit, profitShown: live.profit, expenses: live.expenses,
		scoped: reports.HasStore(ctx),
	}
	if in.scoped {
		if in.profitShown, err = src.Profit(ctx, clientID, ""); err != nil {
			return Highlights{}, err
		}
		if in.expenses, err = src.Expenses(ctx, clientID, ""); err != nil {
			return Highlights{}, err
		}
	}
	if in.profitLast, err = src.Profit(ctx, clientID, reports.PeriodLastMonth); err != nil {
		return Highlights{}, err
	}
	if in.income, err = src.IncomeWindow(ctx, clientID, incomeWindowDays); err != nil {
		return Highlights{}, err
	}
	return highlightsFrom(in), nil
}

// highlightsFrom — чистая функция: данные плиток на входе, итог на выходе.
func highlightsFrom(in tileInput) Highlights {
	defaults := collectTiles(
		balanceTile(in.balance),
		incomeTile(in.income),
		overdueReceivablesTile(in.receivables),
		nextDeadlineTile(in.deadlines),
	)
	extras := collectTiles(
		profitMonthTile(in.profitShown, in.profitLast),
		payablesDueTile(in.payables),
		expensesMonthTile(in.expenses),
	)
	tiles := selectTiles(defaults, runwayTile(in.balance, in.profit), extras)
	for i := range tiles {
		tiles[i].Scope = ScopeCompany
		if in.scoped && storeScopedTiles[tiles[i].ID] {
			tiles[i].Scope = ScopeStore
		}
	}
	h := Highlights{Tiles: tiles}
	if len(tiles) > 0 {
		oldest := tiles[0].AsOf
		for _, t := range tiles[1:] {
			if t.AsOf.Before(oldest) {
				oldest = t.AsOf
			}
		}
		d := reports.Date(oldest)
		h.AsOf = &d
	}
	return h
}

func collectTiles(candidates ...*Tile) []Tile {
	var out []Tile
	for _, c := range candidates {
		if c != nil {
			out = append(out, *c)
		}
	}
	return out
}

// toneRank — порядок тонов при подъёме: тревожные выше спокойных.
func toneRank(t TileTone) int {
	switch t {
	case ToneTileAlert:
		return 0
	case ToneTileAttention:
		return 1
	default:
		return 2
	}
}

// selectTiles выбирает и упорядочивает плитки. defaults — плитки порядка по умолчанию (balance, income_7d, overdue_receivables,
// next_deadline), у которых есть данные, в этом порядке; runway — плитка запаса хода (только когда он меньше 30 дней) или nil;
// extras — добираемые плитки (profit_month, payables_due, expenses_month_change) в этом порядке.
//
// Порядок: runway первой; затем плитки по умолчанию, тревожные выше внимательных, внимательные выше спокойных (внутри тона порядок
// по умолчанию); если получилось меньше MaxTiles, добираются extras в порядке каталога; лишнее (больше MaxTiles) отбрасывается с
// конца. Меньше MinTiles плиток итого — пусто: карточка показывается без плиток.
func selectTiles(defaults []Tile, runway *Tile, extras []Tile) []Tile {
	ordered := append([]Tile(nil), defaults...)
	sort.SliceStable(ordered, func(i, j int) bool { return toneRank(ordered[i].Tone) < toneRank(ordered[j].Tone) })

	var out []Tile
	if runway != nil {
		out = append(out, *runway)
	}
	out = append(out, ordered...)
	for _, e := range extras {
		if len(out) >= MaxTiles {
			break
		}
		out = append(out, e)
	}
	if len(out) > MaxTiles {
		out = out[:MaxTiles]
	}
	if len(out) < MinTiles {
		return []Tile{}
	}
	return out
}

// trendOf — тренд из изменения в базисных пунктах: знак всегда, целые проценты; изменение, округлившееся до нуля, это «без
// изменений». suffix — период: "за 30 дн." или "к прошлому месяцу".
func trendOf(bps int, suffix string) *Trend {
	text, sign := format.WholePercent(bps)
	switch sign {
	case 1:
		return &Trend{Direction: TrendUp, Text: text + " " + suffix}
	case -1:
		return &Trend{Direction: TrendDown, Text: text + " " + suffix}
	default:
		return &Trend{Direction: TrendFlat, Text: "без изменений " + suffix}
	}
}

func dateTime(d *reports.Date) time.Time { return d.Time() }

// balanceTile: деньги на счёте и изменение за 30 дней. Остаток ноль или меньше — тревога (как «нет денег» в /ask). Процент
// считается к остатку 30 дней назад; если тот ноль или меньше, процента нет и тренда нет.
func balanceTile(b reports.BalanceReport) *Tile {
	if b.AsOf == nil {
		return nil
	}
	t := &Tile{
		ID: TileBalance, Value: format.RublesTile(b.BalanceKopecks), Caption: "на счёте",
		Tone: ToneTileNeutral, Target: TargetBalance, AsOf: dateTime(b.AsOf),
	}
	if b.BalanceKopecks <= 0 {
		t.Tone = ToneTileAlert
	}
	if b.Change30dKopecks != nil {
		if base := b.BalanceKopecks - *b.Change30dKopecks; base > 0 {
			t.Trend = trendOf(ratioBps(*b.Change30dKopecks, base), "за 30 дн.")
		}
	}
	return t
}

// incomeTile: поступления за 7 дней, заканчивающихся датой данных. Нет данных (окно не целиком в данных) или сумма не положительна
// — плитки нет: ноль нельзя отличить от «поступления не загружены».
func incomeTile(w reports.IncomeWindowReport) *Tile {
	if w.AsOf == nil || !w.Complete || w.IncomeKopecks <= 0 {
		return nil
	}
	return &Tile{
		ID: TileIncome7d, Value: format.RublesTile(w.IncomeKopecks), Caption: "поступило за 7 дней",
		Tone: ToneTileNeutral, Target: TargetProfit, AsOf: dateTime(w.AsOf),
	}
}

// overdueReceivablesTile: сумма просроченной дебиторки и число должников (разных контрагентов с просрочкой). Просрочки нет —
// плитки нет. Тревога, если у кого-то просрочка больше 60 дней, иначе внимание.
func overdueReceivablesTile(r reports.ReceivablesReport) *Tile {
	if r.AsOf == nil || r.OverdueKopecks == nil || *r.OverdueKopecks <= 0 {
		return nil
	}
	owers := map[string]struct{}{}
	for _, it := range r.Items {
		if it.DaysOverdue != nil && *it.DaysOverdue > 0 {
			owers[it.Counterparty] = struct{}{}
		}
	}
	if len(owers) == 0 {
		return nil
	}
	tone := ToneTileAttention
	if r.Overdue60Kopecks != nil && *r.Overdue60Kopecks > 0 {
		tone = ToneTileAlert
	}
	return &Tile{
		ID: TileOverdueReceivables, Value: format.RublesTile(*r.OverdueKopecks),
		Caption: "просрочено, " + format.Owers(len(owers)),
		Tone:    tone, Target: TargetReceivables, AsOf: dateTime(r.AsOf),
	}
}

// nextDeadlineTile: ближайший срок. Отчёт «сроки» отдаёт только сроки не раньше as_of, поэтому «просрочен» из него не приходит;
// ветка прошедшего срока оставлена на случай, когда отчёт начнёт отдавать и прошедшие. Нет as_of (дни неизвестны) — плитки нет.
func nextDeadlineTile(d reports.DeadlinesReport) *Tile {
	if d.AsOf == nil || len(d.Items) == 0 {
		return nil
	}
	item := d.Items[0]
	if item.DaysUntilDue == nil {
		return nil
	}
	days := *item.DaysUntilDue
	caption := item.Title
	if item.AmountKopecks != nil {
		caption += ", " + format.RublesTile(*item.AmountKopecks)
	}
	tone := ToneTileNeutral
	switch {
	case days < 0:
		tone = ToneTileAlert
	case days <= deadlineAttentionDays:
		tone = ToneTileAttention
	}
	return &Tile{
		ID: TileNextDeadline, Value: format.DaysUntil(days), Caption: caption,
		Tone: tone, Target: TargetDeadlines, AsOf: dateTime(d.AsOf),
	}
}

// runwayTile: запас хода по правилу runway из daily-insight (те же числа, та же формула и условия). Плитка есть только когда правило
// сработало (запас меньше 30 дней и остаток падает или убыток, либо остаток не положителен): «хватит надолго» не считается и не
// показывается. Тревога меньше 14 дней, иначе внимание.
func runwayTile(b reports.BalanceReport, p reports.ProfitReport) *Tile {
	res := Runway(b, p)
	if !res.Evaluated || len(res.Flags) == 0 || b.AsOf == nil {
		return nil
	}
	facts, ok := res.Flags[0].Facts.(RunwayFacts)
	if !ok || facts.Days >= tileRunwayShowDays {
		return nil
	}
	tone := ToneTileAttention
	if facts.Days < tileRunwayAlertDays {
		tone = ToneTileAlert
	}
	return &Tile{
		ID: TileRunway, Value: format.Days(facts.Days), Caption: "хватит денег",
		Tone: tone, Target: TargetBalance, AsOf: dateTime(b.AsOf),
	}
}

// profitMonthTile: прибыль за последний завершённый месяц, а если он не целиком в данных (или в нём нет ни доходов, ни расходов),
// за текущий (незаконченный). Как считает отчёт profit; тренд к предыдущему периоду (изменение относительно модуля прошлой прибыли,
// поэтому убыток −200 → −100 это рост). Убыток с минусом и вниманием. Период без доходов и расходов — нет данных, плитки нет:
// «0 ₽» не подставляется.
func profitMonthTile(current, last reports.ProfitReport) *Tile {
	if last.AsOf != nil && last.Period != nil && last.DataFrom != nil && !last.Period.From.Time().Before(last.DataFrom.Time()) {
		if t := profitTileOf(last); t != nil {
			return t
		}
	}
	return profitTileOf(current)
}

func profitTileOf(report reports.ProfitReport) *Tile {
	if report.AsOf == nil || report.ProfitKopecks == nil || report.Period == nil {
		return nil
	}
	if (report.IncomeKopecks == nil || *report.IncomeKopecks == 0) && (report.ExpenseKopecks == nil || *report.ExpenseKopecks == 0) {
		return nil
	}
	caption := "прибыль в этом месяце"
	if !report.Period.Partial {
		caption = "прибыль за " + format.MonthNominative(report.Period.From.Time().Month())
	}
	t := &Tile{
		ID: TileProfitMonth, Value: format.RublesTile(*report.ProfitKopecks), Caption: caption,
		Tone: ToneTileNeutral, Target: TargetProfit, AsOf: dateTime(report.AsOf),
	}
	if *report.ProfitKopecks < 0 {
		t.Tone = ToneTileAttention
	}
	if report.Comparison != nil && report.Comparison.ProfitChangeBps != nil {
		t.Trend = trendOf(*report.Comparison.ProfitChangeBps, "к прошлому месяцу")
	}
	return t
}

// payablesDueTile: кредиторка к оплате на ближайшие 7 дней (мы должны); просроченная не входит в сумму, но если она есть, внимание.
// Нечего платить на неделю — плитки нет.
func payablesDueTile(p reports.PayablesReport) *Tile {
	if p.AsOf == nil || p.DueWithin7dKopecks == nil || *p.DueWithin7dKopecks <= 0 {
		return nil
	}
	tone := ToneTileNeutral
	if p.OverdueKopecks != nil && *p.OverdueKopecks > 0 {
		tone = ToneTileAttention
	}
	return &Tile{
		ID: TilePayablesDue, Value: format.RublesTile(*p.DueWithin7dKopecks), Caption: "к оплате на неделю",
		Tone: tone, Target: TargetPayables, AsOf: dateTime(p.AsOf),
	}
}

// expensesMonthTile: расходы месяца и изменение к предыдущему периоду, только если оно заметно: по модулю строго больше 15%
// (порог правила category_change, categoryChangeBps; сравнение по точным суммам). Предыдущих расходов нет — сравнивать не с чем,
// расходов за период нет — нет данных: плитки нет в обоих случаях. Рост расходов — внимание, снижение — спокойно.
func expensesMonthTile(e reports.ExpensesReport) *Tile {
	if e.AsOf == nil || e.TotalKopecks == nil || e.Comparison == nil || e.Period == nil || *e.TotalKopecks <= 0 {
		return nil // расходов за период нет: «0 ₽ и −100%» нельзя отличить от «расходы ещё не загружены»
	}
	base, delta := e.Comparison.TotalKopecks, *e.TotalKopecks-e.Comparison.TotalKopecks
	if base <= 0 || abs64(delta)*10_000 <= categoryChangeBps*base {
		return nil
	}
	caption := "расходы в этом месяце"
	if !e.Period.Partial {
		caption = "расходы за " + format.MonthNominative(e.Period.From.Time().Month())
	}
	t := &Tile{
		ID: TileExpensesMonth, Value: format.RublesTile(*e.TotalKopecks), Caption: caption,
		Trend: trendOf(ratioBps(delta, base), "к прошлому месяцу"),
		Tone:  ToneTileNeutral, Target: TargetExpenses, AsOf: dateTime(e.AsOf),
	}
	if delta > 0 {
		t.Tone = ToneTileAttention
	}
	return t
}
