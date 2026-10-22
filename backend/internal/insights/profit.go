package insights

import (
	"time"

	"assistant-backend/internal/reports"
)

// profitDeclineN — сколько снижений подряд делают флаг (ТЗ, раздел 9:
// «прибыль падает 3 периода подряд»). N снижений требуют N+1 завершённых
// месяцев подряд с известной прибылью. Окна отчёта из шести месяцев хватает
// при N ≤ 4; для большего N ряд нужно удлинить (profitSeriesMonths).
const profitDeclineN = 3

// ProfitDeclineFacts — факты флага profit_decline.
type ProfitDeclineFacts struct {
	Declines    int    // длина серии снижений, заканчивающейся последним завершённым месяцем
	FromMonth   string // «YYYY-MM»: месяц, с которого прибыль пошла вниз
	ToMonth     string // последний завершённый месяц
	FromKopecks int64
	ToKopecks   int64
}

func (ProfitDeclineFacts) isFacts() {}

// ProfitDecline — правило «прибыль падает N месяцев подряд».
//
// Ряд — months отчёта о прибыли. Считаются только завершённые месяцы с
// известной прибылью: неполный месяц не звено и не разрыв (сумма за несколько
// первых дней всегда ниже месячной и давала бы ложный флаг каждое первое
// число), месяц без данных (nil) обрывает цепочку, как и пропуск календарного
// месяца. Снижение — строго меньше предыдущего месяца: равенство серию рвёт.
// Серия считается с конца ряда: если последний завершённый месяц вырос, флага
// нет, как бы ни падали прибыли раньше.
//
// Месяц с неизвестной или неполной прибылью обрывает серию: известной считается
// прибыль только за месяц, целиком лежащий не раньше data_from (monthCoverage ==
// full). Месяц, в котором data_from не первого числа, неполон: его сумма
// собрана не за весь месяц, и сравнивать её с полными нельзя. Без data_from
// правило не оценивается.
//
// Меньше N+1 завершённых месяцев подряд с известной прибылью (или as_of
// неизвестен) — правило не оценивается (Evaluated == false): ни «падает», ни
// «не падает» не утверждается. Порога существенности нет, как в ТЗ: любое
// строгое снижение N раз подряд — флаг.
func ProfitDecline(r reports.ProfitReport) Result {
	if r.AsOf == nil || r.DataFrom == nil {
		return Result{}
	}

	// run — хвост ряда: завершённые соседние месяцы с известной прибылью,
	// от нового к старому.
	var run []reports.ProfitMonth
	for i := len(r.Months) - 1; i >= 0; i-- {
		m := r.Months[i]
		if m.Partial {
			continue
		}
		if m.ProfitKopecks == nil || monthCoverage(m.Key, r.DataFrom) != coverageFull {
			break
		}
		if len(run) > 0 && !isNextMonth(m.Key, run[len(run)-1].Key) {
			break
		}
		run = append(run, m)
	}
	if len(run) < profitDeclineN+1 {
		return Result{}
	}

	declines := 0
	for declines+1 < len(run) && *run[declines].ProfitKopecks < *run[declines+1].ProfitKopecks {
		declines++
	}

	res := Result{Evaluated: true}
	if declines < profitDeclineN {
		return res
	}
	from, to := run[declines], run[0]
	facts := ProfitDeclineFacts{
		Declines:    declines,
		FromMonth:   from.Key,
		ToMonth:     to.Key,
		FromKopecks: *from.ProfitKopecks,
		ToKopecks:   *to.ProfitKopecks,
	}
	weight := facts.FromKopecks - facts.ToKopecks // насколько просела прибыль за серию
	res.Flags = []Flag{NewFlag(RuleProfitDecline, TierNone, "", weight, facts)}
	return res
}

// isNextMonth — месяц newer идёт сразу за месяцем older (оба «YYYY-MM»).
// Нечитаемый ключ не соседний: цепочка рвётся, а не достраивается.
func isNextMonth(older, newer string) bool {
	o, err1 := time.Parse("2006-01", older)
	n, err2 := time.Parse("2006-01", newer)
	if err1 != nil || err2 != nil {
		return false
	}
	return o.AddDate(0, 1, 0).Equal(n)
}
