package insights

import (
	"fmt"
	"sort"
	"time"

	"assistant-backend/internal/reports"
)

// Параметры правила «сезонный прогноз».
const (
	// seasonalWindowDays — окно срабатывания: последние 10 дней месяца as_of
	// (21–30 при 30 днях, 22–31 при 31, 19–28 в феврале, 20–29 в високосном).
	seasonalWindowDays = 10
	// seasonalDropBps — спад выручки в прошлом году строго больше 15% (то же
	// число, что порог изменения категории в ТЗ; для прогноза в ТЗ порога нет).
	seasonalDropBps = 1500
)

// SeasonalYear — как менялась выручка в целевом месяце одного из прошлых лет.
type SeasonalYear struct {
	Year                  int   // год целевого месяца
	PreviousIncomeKopecks int64 // выручка месяца перед целевым
	IncomeKopecks         int64 // выручка целевого месяца
	ChangeBps             int   // изменение к предыдущему месяцу, отрицательное
}

// SeasonalOutlookFacts — факты флага seasonal_outlook. Суммы прогноза в них
// нет: правило говорит только о направлении и размере прошлогоднего спада.
type SeasonalOutlookFacts struct {
	TargetMonth time.Month     // месяц, о котором прогноз (следующий за месяцем as_of)
	Years       []SeasonalYear // учтённые прошлые годы, от нового к старому
}

func (SeasonalOutlookFacts) isFacts() {}

// SeasonalOutlook — прогнозное правило «в следующем месяце возможен сезонный
// спад выручки».
//
// Работает в последние 10 дней месяца as_of; вне окна оценено, флага нет (не
// применимо сейчас, а не «не смогли»). Целевой месяц — следующий за месяцем
// as_of. cur нужен только ради as_of; priorYears — отчёты о прибыли по одному
// на каждый прошлый год, с целевым месяцем того года как периодом (period
// YYYY-MM): последние два месяца такого ряда дают пару «месяц перед целевым и
// целевой». Основа — выручка, а не прибыль: прибыль искажают разовые расходы
// (октябрь демо-датасета −26% из-за одной арендованной техники при росте
// выручки на 2%).
//
// Флаг ставится, когда в каждом пригодном прошлом году выручка целевого месяца
// упала к предыдущему строго больше чем на 15%: одного года достаточно, при
// нескольких спад должен быть во всех (иначе это не сезон, а разовое событие).
// Год непригоден, если суммы неизвестны, месяц неполный, месяцы не соседние
// или выручка предыдущего месяца равна нулю. Нет ни одного пригодного года —
// не оценивается (Evaluated == false).
//
// Это прогноз, а не факт: оговорку об этом к карточке добавляет код по признаку
// forecast из таблицы приоритетов, текст её не пишет LLM. Отчёт не за целевой
// месяц прошлого года (другой месяц, этот или будущий год, повтор года) —
// ошибка программирования вызывающего кода: паника.
func SeasonalOutlook(cur reports.ProfitReport, priorYears []reports.ProfitReport) Result {
	if cur.AsOf == nil {
		return Result{}
	}
	target, inWindow := seasonalTarget(cur.AsOf.Time())
	if !inWindow {
		return Result{Evaluated: true}
	}

	var years []SeasonalYear
	seen := map[int]bool{}
	for _, p := range priorYears {
		if len(p.Months) < 2 {
			continue // отчёта за этот год нет (as_of неизвестен): год непригоден
		}
		month, prev := p.Months[len(p.Months)-1], p.Months[len(p.Months)-2]
		end, err := time.Parse("2006-01", month.Key)
		if err != nil || end.Month() != target.Month() || end.Year() >= target.Year() || seen[end.Year()] {
			panic(fmt.Sprintf("insights: отчёт за %q не целевой месяц %s прошлого года (повтор: %v)",
				month.Key, target.Month(), err == nil && seen[end.Year()]))
		}
		seen[end.Year()] = true

		if month.Partial || prev.Partial || month.IncomeKopecks == nil || prev.IncomeKopecks == nil ||
			*prev.IncomeKopecks <= 0 || !isNextMonth(prev.Key, month.Key) {
			continue
		}
		years = append(years, SeasonalYear{
			Year:                  end.Year(),
			PreviousIncomeKopecks: *prev.IncomeKopecks,
			IncomeKopecks:         *month.IncomeKopecks,
			ChangeBps:             ratioBps(*month.IncomeKopecks-*prev.IncomeKopecks, *prev.IncomeKopecks),
		})
	}
	if len(years) == 0 {
		return Result{}
	}

	res := Result{Evaluated: true}
	var dropSum int64
	for _, y := range years {
		if (y.PreviousIncomeKopecks-y.IncomeKopecks)*10_000 <= seasonalDropBps*y.PreviousIncomeKopecks {
			return res // в этом году спада не было: не сезон
		}
		dropSum -= int64(y.ChangeBps)
	}
	sort.Slice(years, func(i, j int) bool { return years[i].Year > years[j].Year })

	facts := SeasonalOutlookFacts{TargetMonth: target.Month(), Years: years}
	res.Flags = []Flag{NewFlag(RuleSeasonalOutlook, TierNone, "", dropSum/int64(len(years)), facts)}
	return res
}

// seasonalTarget возвращает целевой месяц прогноза (следующий за месяцем asOf)
// и признак: asOf в последних 10 днях своего месяца.
func seasonalTarget(asOf time.Time) (target time.Time, inWindow bool) {
	daysInMonth := time.Date(asOf.Year(), asOf.Month()+1, 0, 0, 0, 0, 0, time.UTC).Day()
	target = time.Date(asOf.Year(), asOf.Month()+1, 1, 0, 0, 0, 0, time.UTC)
	return target, daysInMonth-asOf.Day() < seasonalWindowDays
}

// SeasonalPriorPeriods — периоды (YYYY-MM) отчётов о прибыли, которые нужны
// SeasonalOutlook: целевой месяц каждого из последних years прошлых лет, от
// нового к старому. Вне окна пусто: отчёты не нужны. Список живёт здесь, чтобы
// тот, кто собирает отчёты, не повторял логику окна.
func SeasonalPriorPeriods(asOf time.Time, years int) []string {
	target, inWindow := seasonalTarget(asOf)
	if !inWindow {
		return nil
	}
	periods := make([]string, 0, years)
	for k := 1; k <= years; k++ {
		periods = append(periods, target.AddDate(-k, 0, 0).Format("2006-01"))
	}
	return periods
}
