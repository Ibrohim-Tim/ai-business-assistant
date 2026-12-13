package insights

import "assistant-backend/internal/reports"

// Параметры правила «запас хода». Пороги в днях строгие: ровно 14 дней уже не
// critical, ровно 30 — уже не warning.
const (
	runwayCriticalDays = 14 // запас хода меньше — critical
	runwayWarningDays  = 30 // запас хода меньше — warning
)

// RunwayFacts — факты флага runway.
type RunwayFacts struct {
	Days                int // целая часть запаса хода
	BalanceKopecks      int64
	DailyExpenseKopecks int64 // средние расходы в день за Months месяцев
	Months              int
	BalanceFalling      bool   // остаток за 30 дней упал
	Loss                bool   // за эти месяцы в сумме убыток
	Change30dKopecks    *int64 // изменение остатка за 30 дней, если известно
}

func (RunwayFacts) isFacts() {}

// Runway — правило «запаса хода по деньгам хватит меньше чем на 30 дней».
//
// Запас хода — остаток, делённый на средние расходы в день за последние три
// завершённых месяца: сколько дней хватило бы остатка, если расходы останутся
// прежними, а поступления прекратятся. Расходы берутся брутто. Выплаты
// собственнику, налоги и долги по срокам в них не входят, поступления не
// учитываются, текст карточки обязан это называть.
//
// Остаток ноль или меньше — critical с запасом 0 дней всегда: денег на счёте
// нет, и условие ниже для этого не нужно. Иначе флаг ставится при условии
// «(остаток падает ИЛИ убыток) И запас хода меньше порога»: без него
// здоровый бизнес с небольшим остатком при стабильных поступлениях получал бы
// ложную тревогу. «Остаток падает» — остаток на as_of ниже остатка ровно
// 30 дней назад (строго), «убыток» — прибыль за три месяца в сумме
// отрицательна. Сравнение с порогом идёт по точным числам, без округления дней.
//
// Не оценивается (Evaluated == false), когда: as_of неизвестен или у отчётов
// разный; нет трёх завершённых месяцев подряд с известными суммами (неполный
// месяц игнорируется, месяц без данных и пропуск месяца обрывают цепочку);
// за них не было расходов; условие неизвестно (изменение остатка за 30 дней
// неизвестно, а убытка нет: проверить «остаток падает» нечем), если остаток
// положителен.
func Runway(bal reports.BalanceReport, profit reports.ProfitReport) Result {
	if bal.AsOf == nil || profit.AsOf == nil || !bal.AsOf.Time().Equal(profit.AsOf.Time()) {
		return Result{}
	}

	basis, ok := reports.RunwayBasis(profit)
	if !ok {
		return Result{}
	}
	expense := basis.Expenses
	totalDays := int64(basis.Days)

	falling := bal.Change30dKopecks != nil && *bal.Change30dKopecks < 0
	loss := basis.Profit < 0
	balance := bal.BalanceKopecks

	// Запас хода меньше порога T дней ⇔ остаток·дни < T·расходы (точно, без округления).
	res := Result{Evaluated: true}
	var tier Tier
	switch {
	case balance <= 0:
		tier = TierCritical
	case !falling && !loss && bal.Change30dKopecks == nil:
		return Result{} // условие неизвестно, а не «не выполнено»
	case !falling && !loss:
		return res
	case balance*totalDays < runwayCriticalDays*expense:
		tier = TierCritical
	case balance*totalDays < runwayWarningDays*expense:
		tier = TierWarning
	default:
		return res
	}

	days := basis.RunwayDays(balance)
	facts := RunwayFacts{
		Days:                days,
		BalanceKopecks:      balance,
		DailyExpenseKopecks: expense / totalDays,
		Months:              reports.RunwayMonths,
		BalanceFalling:      falling,
		Loss:                loss,
	}
	if bal.Change30dKopecks != nil {
		change := *bal.Change30dKopecks
		facts.Change30dKopecks = &change
	}
	// Меньше дней — важнее, поэтому вес с минусом.
	res.Flags = []Flag{NewFlag(RuleRunway, tier, "", -int64(days), facts)}
	return res
}
