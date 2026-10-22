package insights

import (
	"time"

	"assistant-backend/internal/reports"
)

// coverage — насколько период покрыт данными клиента. Данные есть с data_from (дата первого снимка
// остатка); раньше этой даты сумм нет, а не «нулевые суммы».
type coverage int

const (
	// coverageFull — весь период с data_from или позже: сумма за период полная.
	coverageFull coverage = iota
	// coveragePartial — data_from внутри периода (включая его последний день): сумма неполная.
	coveragePartial
	// coverageNone — весь период раньше data_from: данных за него не было.
	coverageNone
	// coverageUnknown — data_from неизвестна: покрытие оценить нельзя.
	coverageUnknown
)

// periodCoverage сравнивает календарные даты периода с data_from. Условия «весь период раньше» и
// «весь период не раньше» не пересекаются (From <= To у любого периода отчётов), поэтому порядок двух
// проверок значения не имеет.
func periodCoverage(period reports.PeriodView, dataFrom *reports.Date) coverage {
	if dataFrom == nil {
		return coverageUnknown
	}
	if period.To.Time().Before(dataFrom.Time()) {
		return coverageNone
	}
	if !period.From.Time().Before(dataFrom.Time()) {
		return coverageFull
	}
	return coveragePartial
}

// monthCoverage — покрытие календарного месяца «YYYY-MM» (с 1-го по последнее число) данными клиента. Считается по
// ключу, а не по датам отчёта: база сравнения, месяц год назад и звено серии прибыли всегда целые календарные
// месяцы. Месяц, в котором data_from не первого числа, неполон: coveragePartial. Нечитаемый ключ — coverageUnknown.
func monthCoverage(key string, dataFrom *reports.Date) coverage {
	t, err := time.Parse("2006-01", key)
	if err != nil {
		return coverageUnknown
	}
	return periodCoverage(reports.PeriodView{From: reports.Date(t), To: reports.Date(t.AddDate(0, 1, -1))}, dataFrom)
}
