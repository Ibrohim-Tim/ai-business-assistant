package insights

import (
	"assistant-backend/internal/reports"
)

// cashGapWindowDays — окно проверки: от as_of до as_of+30 дней включительно
// (как due_within_30d в отчёте о кредиторке); то же окно у графика «Платежи на
// 30 дней» (reports.KnownPaymentsWindowDays).
const cashGapWindowDays = reports.KnownPaymentsWindowDays

// IncompleteCashGapFacts — то, чего правило не смогло учесть из-за пробелов в
// данных. Это не «меньше нуля»: каждый пункт либо без суммы, либо без срока, и
// как их учесть, правило не знает. Источник правды — Caveats результата (они
// возвращаются независимо от того, сработал ли флаг); во флаге те же числа
// продублированы для удобства чтения конкретного флага.
type IncompleteCashGapFacts struct {
	// UnknownAmountDeadlines — сроки отчётности и налогов в окне без известной
	// суммы (например, РСВ): в платежи не включены.
	UnknownAmountDeadlines int
	// Кредиторка без срока оплаты: когда платить, неизвестно, в платежи не
	// включена.
	UndatedPayablesCount   int
	UndatedPayablesKopecks int64
	// Дебиторка без срока: в оптимистичный сценарий не включена. Исключённый
	// приток лишь занижает оптимизм, то есть ошибка в безопасную сторону;
	// сообщается ради полноты картины.
	UndatedReceivablesCount   int
	UndatedReceivablesKopecks int64
}

func (IncompleteCashGapFacts) isFacts() {}

func (f IncompleteCashGapFacts) any() bool { return f != IncompleteCashGapFacts{} }

// CashGapFacts — факты флага cash_gap_30d.
type CashGapFacts struct {
	WindowDays      int
	BalanceKopecks  int64 // остаток на as_of
	OutflowsKopecks int64 // все известные платежи в окне
	// InflowsKopecks — поступления, учтённые сценарием: у with_receivables
	// это дебиторка, у without_receivables ноль.
	InflowsKopecks int64
	// MinBalanceKopecks — самый низкий остаток на конец дня в окне (меньше нуля);
	// FirstGapDate — первый день, когда остаток стал меньше нуля.
	MinBalanceKopecks int64
	FirstGapDate      reports.Date
	Incomplete        IncompleteCashGapFacts
}

func (CashGapFacts) isFacts() {}

// cashGapScenario — результат прогона одного сценария по дням окна.
type cashGapScenario struct {
	min      int64
	firstGap int // номер дня окна, когда остаток впервые меньше нуля; -1 — не было
}

// runCashGap прокручивает остаток по дням окна: на конец дня d остаток равен
// balance + приходы − платежи по день d включительно. Порядок важен: большое
// поступление в конце окна не прикрывает ранний платёж.
func runCashGap(balance int64, outflows, inflows *[cashGapWindowDays + 1]int64) cashGapScenario {
	s := cashGapScenario{firstGap: -1}
	running := balance
	for d := 0; d <= cashGapWindowDays; d++ {
		running += inflows[d] - outflows[d]
		if d == 0 || running < s.min {
			s.min = running
		}
		if running < 0 && s.firstGap < 0 {
			s.firstGap = d
		}
	}
	return s
}

// CashGap — правило «кассовый разрыв в ближайшие 30 дней по известным платежам».
//
// Правило видит только то, что есть в кредиторке и в календаре сроков:
// зарплата, аренда, закупки, реклама и прочие регулярные расходы, а также
// поступления от продаж в них не входят. Поэтому «разрыва нет» не значит
// «денег хватит»: правило ловит только гарантированный разрыв по уже
// известным обязательствам. Текст карточки обязан называть, что не учтено.
//
// Платежи: кредиторка с известным сроком (просроченная считается в день 0) и
// сроки отчётности и налогов с известной суммой. Два сценария по дням окна:
//
//   - with_receivables (оптимистичный): плюс дебиторка. Просроченная оплачена в
//     день 0 (самое щедрое допущение: сценарий должен быть самым трудным для
//     срабатывания), непросроченная в свой срок; без срока и позже окна не
//     учитывается;
//   - without_receivables: только платежи, дебиторы не платят.
//
// Разрыв — остаток на конец любого дня окна строго меньше нуля. Выдаётся один
// флаг, самый тяжёлый: если разрыв есть даже при оплате дебиторами, из него
// следует и разрыв без неё, и второй флаг не нужен. Вес — размер нехватки.
//
// Пробелы в данных (срок без суммы, долг без срока оплаты) возвращаются в
// Caveats всегда, когда они есть, — сработал флаг или нет: «флагов нет» не
// должно читаться как «денег хватит», когда правило не смогло что-то
// посчитать.
//
// Не оценивается, если as_of любого из отчётов неизвестен или отчёты считались
// на разные даты (синхронизация могла записать новый день между запросами).
func CashGap(bal reports.BalanceReport, pay reports.PayablesReport, dl reports.DeadlinesReport, rec reports.ReceivablesReport) Result {
	if bal.AsOf == nil || pay.AsOf == nil || dl.AsOf == nil || rec.AsOf == nil {
		return Result{}
	}
	asOf := bal.AsOf.Time()
	for _, d := range []*reports.Date{pay.AsOf, dl.AsOf, rec.AsOf} {
		if !d.Time().Equal(asOf) {
			return Result{}
		}
	}

	// Платежи и пробелы в них собирает общий для графиков кусок (reports.CollectKnownPayments).
	known := reports.CollectKnownPayments(asOf, pay, dl)
	outflows := known.Outflows
	gaps := IncompleteCashGapFacts{
		UnknownAmountDeadlines: known.UnknownAmountDeadlines,
		UndatedPayablesCount:   known.UndatedPayablesCount,
		UndatedPayablesKopecks: known.UndatedPayablesKopecks,
	}

	// Поступления: дебиторка. Просрочена — в день 0 (самое щедрое допущение), без срока и позже окна не учитывается.
	var inflows [cashGapWindowDays + 1]int64
	for _, r := range rec.Items {
		if r.DueDate == nil {
			gaps.UndatedReceivablesCount++
			gaps.UndatedReceivablesKopecks += r.AmountKopecks
			continue
		}
		days := reports.DaysBetween(asOf, r.DueDate.Time())
		if days > cashGapWindowDays {
			continue
		}
		inflows[max(days, 0)] += r.AmountKopecks
	}

	var noInflows [cashGapWindowDays + 1]int64
	withRec := runCashGap(bal.BalanceKopecks, &outflows, &inflows)
	withoutRec := runCashGap(bal.BalanceKopecks, &outflows, &noInflows)

	res := Result{Evaluated: true}
	if gaps.any() {
		res.Caveats = []Caveat{{Rule: RuleCashGap, Kind: CaveatIncompleteCashGapInputs, Facts: gaps}}
	}

	tier, scenario, in := Tier(""), cashGapScenario{}, &noInflows
	switch {
	case withRec.firstGap >= 0:
		tier, scenario, in = TierWithReceivables, withRec, &inflows
	case withoutRec.firstGap >= 0:
		tier, scenario = TierWithoutReceivables, withoutRec
	default:
		return res
	}

	facts := CashGapFacts{
		WindowDays:        cashGapWindowDays,
		BalanceKopecks:    bal.BalanceKopecks,
		OutflowsKopecks:   sum(&outflows),
		InflowsKopecks:    sum(in),
		MinBalanceKopecks: scenario.min,
		FirstGapDate:      reports.Date(asOf.AddDate(0, 0, scenario.firstGap)),
		Incomplete:        gaps,
	}
	res.Flags = []Flag{NewFlag(RuleCashGap, tier, "", -scenario.min, facts)}
	return res
}

func sum(a *[cashGapWindowDays + 1]int64) int64 {
	var total int64
	for _, v := range a {
		total += v
	}
	return total
}
