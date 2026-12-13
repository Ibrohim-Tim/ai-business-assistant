package insights

import (
	"time"

	"assistant-backend/internal/forecast"
	"assistant-backend/internal/reports"
)

// cashGapWindowDays — окно проверки: от as_of до as_of+30 дней включительно (как у «Платежей на 30 дней»).
const cashGapWindowDays = reports.KnownPaymentsWindowDays

// IncompleteCashGapFacts — то, чего расчёт не смог учесть из-за пробелов в данных. Это не «меньше нуля»: каждый пункт либо без суммы,
// либо без срока, и как их учесть, расчёт не знает. Источник правды — Caveats результата (они возвращаются независимо от того,
// сработал ли флаг); во флаге те же числа продублированы для удобства чтения конкретного флага.
type IncompleteCashGapFacts struct {
	// UnknownAmountDeadlines — сроки отчётности и налогов в окне без известной суммы (например, РСВ): в платежи не включены.
	UnknownAmountDeadlines int
	// Кредиторка без срока оплаты: когда платить, неизвестно, в платежи не включена.
	UndatedPayablesCount   int
	UndatedPayablesKopecks int64
}

func (IncompleteCashGapFacts) isFacts() {}

func (f IncompleteCashGapFacts) any() bool { return f != IncompleteCashGapFacts{} }

// CashGapFacts — факты флага cash_gap_30d. Дата, сумма и фраза взяты из вердикта прогноза (forecast.Verdict) без пересчёта: «Деньги»,
// карточка «Обзора» и чат называют одну и ту же дату и одну и ту же сумму.
type CashGapFacts struct {
	WindowDays      int
	BalanceKopecks  int64 // остаток на as_of
	OutflowsKopecks int64 // все платежи окна в осторожном сценарии (известные и оценки)
	// InflowsKopecks — средние поступления за окно в осторожном сценарии (0, если окна данных о поступлениях нет).
	InflowsKopecks int64
	// MinBalanceKopecks — самый низкий остаток на конец дня в осторожном сценарии (меньше нуля);
	// FirstGapDate — первый день, когда остаток стал меньше нуля.
	MinBalanceKopecks int64
	FirstGapDate      reports.Date
	// Text — предложение вердикта прогноза слово в слово.
	Text       string
	Incomplete IncompleteCashGapFacts
}

func (CashGapFacts) isFacts() {}

// CashGap — правило «кассовый разрыв в ближайшие 30 дней». Свой подсчёт у правила удалён: оно читает вердикт движка прогноза
// (internal/forecast, горизонт 30 дней, нижняя граница — осторожный сценарий), поэтому дата и сумма совпадают с экраном «Деньги».
//
// Уровни:
//   - gap: остаток уходит в минус и в ожидаемом сценарии (поступления как обычно) — самый тяжёлый;
//   - gap_cautious: минус только в осторожном сценарии (поступления на пятую часть меньше обычных).
//
// Вес — размер нехватки. В прогноз входят известные долги и налоги, средние поступления за 28 дней и регулярные платежи (зарплата,
// аренда, коммунальные услуги, связь) по среднему за три месяца; разовые расходы и сезонность не входят, поэтому «разрыва нет» не
// значит «денег хватит». Пробелы (срок без суммы, долг без срока оплаты) возвращаются в Caveats всегда, сработал флаг или нет.
//
// Не оценивается, если прогноза нет, у него нет вердикта или отчёты считались на разные даты.
func CashGap(fc reports.ForecastReport, pay reports.PayablesReport, dl reports.DeadlinesReport) Result {
	if fc.AsOf == nil || fc.Verdict == nil || len(fc.Scenarios) == 0 || pay.AsOf == nil || dl.AsOf == nil {
		return Result{}
	}
	asOf := fc.AsOf.Time()
	if fc.Horizon != cashGapWindowDays || !pay.AsOf.Time().Equal(asOf) || !dl.AsOf.Time().Equal(asOf) {
		return Result{}
	}

	known := reports.CollectKnownPayments(asOf, pay, dl)
	gaps := IncompleteCashGapFacts{
		UnknownAmountDeadlines: known.UnknownAmountDeadlines,
		UndatedPayablesCount:   known.UndatedPayablesCount,
		UndatedPayablesKopecks: known.UndatedPayablesKopecks,
	}
	res := Result{Evaluated: true}
	if gaps.any() {
		res.Caveats = []Caveat{{Rule: RuleCashGap, Kind: CaveatIncompleteCashGapInputs, Facts: gaps}}
	}

	var tier Tier
	switch fc.Verdict.Kind {
	case forecast.VerdictGap:
		tier = TierGap
	case forecast.VerdictGapCautious:
		tier = TierGapCautious
	default:
		return res
	}
	date, err := time.Parse(time.DateOnly, fc.Verdict.Date)
	if err != nil {
		return Result{}
	}
	low := fc.Scenarios[0]
	var inflows int64
	if low.IncomeTotal != nil {
		inflows = *low.IncomeTotal
	}
	facts := CashGapFacts{
		WindowDays:        cashGapWindowDays,
		BalanceKopecks:    *fc.BalanceKopecks,
		OutflowsKopecks:   low.OutflowTotal,
		InflowsKopecks:    inflows,
		MinBalanceKopecks: fc.Verdict.Amount,
		FirstGapDate:      reports.Date(date),
		Text:              fc.Verdict.Text,
		Incomplete:        gaps,
	}
	res.Flags = []Flag{NewFlag(RuleCashGap, tier, "", -fc.Verdict.Amount, facts)}
	return res
}
