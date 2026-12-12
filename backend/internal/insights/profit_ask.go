package insights

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// profitNoChangeBps — «без существенных изменений» для прибыли: изменение не больше 15% модуля прошлой
// прибыли, строго больше — рост или снижение. Отдельная константа, а не askNoChangeBps: число для прибыли
// записано в ТЗ решением (в общем правиле /ask оно привязано к порогу статьи расходов). При малой
// прошлой прибыли процент нестабилен: известное ограничение, оно отмечено в ТЗ.
const profitNoChangeBps = 1500

// profitSeriesNotEvaluatedNote — оговорка, когда серию снижений оценить нельзя (мало завершённых месяцев
// с данными): молчание не должно читаться как «серии нет».
const profitSeriesNotEvaluatedNote = "Динамика за несколько месяцев не оценивалась: мало завершённых месяцев данных."

// errProfitIncomplete — отчёт о прибыли при известном as_of без периода, сравнения или сумм: ответа по нему нет.
var errProfitIncomplete = errors.New("insights: отчёт о прибыли без периода, сравнения или сумм при известном as_of")

var (
	// Фраза о прибыли не должна превращаться в рассказ про доходы, расходы или убыток.
	profitSubjectWords = []string{"доход", "выручк", "расход", "убыт"}
	// Фраза об убытке не должна превращаться в рассказ про прибыль.
	profitLossSubjectWords = []string{"прибыл", "доход", "выручк", "расход"}
)

// askProfit — ответ /ask по прибыли за период: вердикт к прошлому периоду по сочетанию знаков прошлой и
// текущей прибыли (для целого месяца), причины (доходы и расходы отдельно), серия снижений, если правило
// сработало. За неполный месяц вердикта о направлении нет: только итог. Нужен один отчёт о прибыли: для
// целого месяца сравнение в нём с целым прошлым, а ряд месяцев тот же отчёт. Модель не вызывается: все
// фразы только по шаблону, по живому замеру 2026-10-31 решено оставить шаблон.
func (n *Narrator) askProfit(ctx context.Context, src Reports, clientID uuid.UUID, period string, modelDeadline time.Duration) (Answer, error) {
	rep, err := src.Profit(ctx, clientID, period)
	if err != nil {
		return Answer{}, err
	}
	answer := Answer{Report: ReportProfit, Source: SourceTemplate, Notes: []string{}}
	if rep.AsOf == nil {
		answer.Status = AnswerNoData
		answer.Findings = []AnswerFinding{{Kind: FindingNoData, Text: StatusText(Evaluation{})}}
		return answer, nil
	}
	if rep.Period == nil || rep.Comparison == nil || rep.IncomeKopecks == nil || rep.ExpenseKopecks == nil || rep.ProfitKopecks == nil {
		return Answer{}, errProfitIncomplete
	}
	answer.Status, answer.AsOf = AnswerOK, rep.AsOf

	// Сначала правда о данных: если период или база сравнения начались раньше первого дня данных,
	// вердикта и серии нет, оговорок тоже.
	findings, dataGap := profitDataFindings(rep)
	if !dataGap {
		if rep.Period.Partial {
			findings = []finding{profitTotalFinding(rep)}
			answer.Notes = append(answer.Notes, profitPartialNote(*rep.Period))
		} else {
			findings = profitCompleteFindings(rep)
			answer.Notes = append(answer.Notes, periodNote(*rep.Period, rep.Comparison.Period))
		}
		res := runRule(RuleProfitDecline, func() Result { return ProfitDecline(rep) })
		switch {
		case !res.Evaluated:
			answer.Notes = append(answer.Notes, profitSeriesNotEvaluatedNote)
		case len(res.Flags) > 0:
			findings = append(findings, ruleFinding(res.Flags[0]))
		}
	}
	if len(findings) > maxFindings {
		findings = findings[:maxFindings]
	}
	n.fillFindings(ctx, clientID, &answer, findings, modelDeadline)
	return answer, nil
}

// profitPartialNote — строка notes для неполного месяца: период и то, что вердикта о направлении нет.
// Между числами, месяцем и годом неразрывные пробелы, между днями en dash (periodLabel).
func profitPartialNote(period reports.PeriodView) string {
	from, to := period.From.Time(), period.To.Time()
	state := "месяц только начался"
	if to.Day() > 1 {
		state = "месяц не закончен"
	}
	return fmt.Sprintf("Период: %s%s%d, %s; прибыль за неполный месяц с прошлым периодом не сравнивается.",
		periodLabel(period), nbsp, from.Year(), state)
}

// profitDataFindings — ответ, если данных за период или за базу сравнения не хватает; ok == false,
// когда хватает и нужен обычный вердикт. Приоритет: (1) начало данных неизвестно; (2) весь период раньше
// данных; (3) период начинается раньше данных; (4) база целого месяца покрыта частично; (5) вся база
// раньше данных. В (1)–(3) сумм нет. В (4)–(5) период покрыт целиком, его итог правдив и идёт первым,
// затем фраза о базе. У неполного месяца база не применяется, поэтому её покрытие значения не имеет.
func profitDataFindings(rep reports.ProfitReport) (findings []finding, ok bool) {
	if rep.DataFrom == nil {
		return []finding{{kind: FindingProfitDataUnknown, phrase: profitDataUnknownPhrase()}}, true
	}
	dataFrom := rep.DataFrom.Time()
	switch periodCoverage(*rep.Period, rep.DataFrom) {
	case coverageNone:
		return []finding{{kind: FindingProfitNoDataYet, phrase: profitNoDataYetPhrase(dataFrom)}}, true
	case coveragePartial:
		return []finding{{kind: FindingProfitDataFrom, phrase: profitDataFromPhrase(dataFrom)}}, true
	}
	if rep.Period.Partial {
		return nil, false
	}
	var baseFinding finding
	switch periodCoverage(rep.Comparison.Period, rep.DataFrom) {
	case coveragePartial:
		baseFinding = finding{kind: FindingProfitBaseIncomplete, phrase: profitBaseIncompletePhrase(dataFrom)}
	case coverageNone:
		baseFinding = finding{kind: FindingProfitBaseBeforeData, phrase: profitBaseBeforeDataPhrase(dataFrom)}
	default:
		return nil, false
	}
	return []finding{profitTotalFinding(rep), baseFinding}, true
}

func profitTotalFinding(rep reports.ProfitReport) finding {
	return finding{kind: FindingProfitTotal, phrase: profitTotalPhrase(*rep.Period, *rep.ProfitKopecks)}
}

// profitCompleteFindings: вердикт по сочетанию знаков, затем причины, если доходы или расходы изменились.
func profitCompleteFindings(rep reports.ProfitReport) []finding {
	out := []finding{profitVerdict(*rep.ProfitKopecks, rep.Comparison.ProfitKopecks)}
	incomeDelta := *rep.IncomeKopecks - rep.Comparison.IncomeKopecks
	expenseDelta := *rep.ExpenseKopecks - rep.Comparison.ExpenseKopecks
	if incomeDelta != 0 || expenseDelta != 0 {
		out = append(out, finding{kind: FindingProfitDrivers, phrase: profitDriversPhrase(incomeDelta, expenseDelta)})
	}
	return out
}

// profitVerdict — вердикт к прошлому периоду: клетка таблицы 3×3 по знакам прошлой (prev) и текущей (cur)
// прибыли. Процент считается только там, где обе стороны одного знака (база не равна нулю).
func profitVerdict(cur, prev int64) finding {
	switch {
	case prev > 0 && cur > 0:
		return profitChangeFinding(cur, prev)
	case prev > 0 && cur == 0:
		return finding{kind: FindingProfitToZero, phrase: profitToZeroPhrase(prev)}
	case prev > 0:
		return finding{kind: FindingProfitTurnedLoss, phrase: profitTurnedLossPhrase(cur, prev)}
	case prev == 0 && cur > 0:
		return finding{kind: FindingProfitFromZero, phrase: profitFromZeroPhrase(cur)}
	case prev == 0 && cur == 0:
		return finding{kind: FindingProfitZero, phrase: profitZeroPhrase()}
	case prev == 0:
		return finding{kind: FindingProfitLossFromZero, phrase: profitLossFromZeroPhrase(cur)}
	case cur > 0:
		return finding{kind: FindingProfitTurnedProfit, phrase: profitTurnedProfitPhrase(cur, prev)}
	case cur == 0:
		return finding{kind: FindingProfitLossToZero, phrase: profitLossToZeroPhrase(prev)}
	}
	return profitLossChangeFinding(cur, prev)
}

// profitChangeFinding — прибыль и в этом, и в прошлом периоде положительна: рост, снижение или «существенно
// не изменилась» (строго больше порога по точным копейкам).
func profitChangeFinding(cur, prev int64) finding {
	delta := cur - prev
	fired := abs64(delta)*10_000 > profitNoChangeBps*prev
	switch {
	case !fired:
		return finding{kind: FindingProfitChange, phrase: profitFlatPhrase(cur, prev)}
	case delta > 0:
		return finding{kind: FindingProfitChange, phrase: profitUpPhrase(cur, prev, format.PercentExact(ratioBps(delta, prev), profitNoChangeBps, true))}
	}
	return finding{kind: FindingProfitChange, phrase: profitDownPhrase(cur, prev, format.PercentExact(abs(ratioBps(delta, prev)), profitNoChangeBps, true))}
}

// profitLossChangeFinding — убыток и в этом, и в прошлом периоде: порог от модуля прошлого убытка, «вырос»
// значит «стал больше по модулю».
func profitLossChangeFinding(cur, prev int64) finding {
	curAbs, prevAbs := -cur, -prev
	delta := curAbs - prevAbs
	fired := abs64(delta)*10_000 > profitNoChangeBps*prevAbs
	switch {
	case !fired:
		return finding{kind: FindingProfitLossChange, phrase: profitLossFlatPhrase(cur, prev)}
	case delta > 0:
		return finding{kind: FindingProfitLossChange, phrase: profitLossGrewPhrase(cur, prev, format.PercentExact(ratioBps(delta, prevAbs), profitNoChangeBps, true))}
	}
	return finding{kind: FindingProfitLossChange, phrase: profitLossShrankPhrase(cur, prev, format.PercentExact(abs(ratioBps(delta, prevAbs)), profitNoChangeBps, true))}
}

// --- фразы ---

// profitPhrase — фраза прибыли: только по шаблону, по живому замеру 2026-10-31 решено оставить шаблон
// (сводка в ТЗ, «Технические хвосты», пункт «Живой замер»). Якоря и запреты записаны заранее, чтобы снять
// признак пофразно, не переписывая спецификацию.
func profitPhrase(kind FindingKind, dir Direction, template string, values map[string]string, anchors [][]string, forbidden []string) Phrase {
	return Phrase{
		Template:     template,
		Values:       values,
		Meaning:      Meaning{Finding: kind, Tone: ToneNotice, Direction: dir},
		Anchors:      anchors,
		Forbidden:    forbidden,
		TemplateOnly: true,
	}
}

// profitPairValues — {amount} и {previous} по модулю парой (RublesPair: на вид равные суммы уточняются).
func profitPairValues(cur, prev int64) map[string]string {
	amount, previous := format.RublesPair(abs64(cur), abs64(prev))
	return map[string]string{"{amount}": amount, "{previous}": previous}
}

func profitWithChange(values map[string]string, change string) map[string]string {
	values["{change}"] = change
	return values
}

func profitUpPhrase(cur, prev int64, change string) Phrase {
	return profitPhrase(FindingProfitChange, DirectionUp,
		"Прибыль за месяц выросла на {change}: {amount} против {previous} месяцем ранее.",
		profitWithChange(profitPairValues(cur, prev), change),
		[][]string{upWords, {"прибыл"}},
		concat([]string{"не вырос", "не увелич", "не подрос"}, profitSubjectWords))
}

func profitDownPhrase(cur, prev int64, change string) Phrase {
	return profitPhrase(FindingProfitChange, DirectionDown,
		"Прибыль за месяц снизилась на {change}: {amount} против {previous} месяцем ранее.",
		profitWithChange(profitPairValues(cur, prev), change),
		[][]string{downWords, {"прибыл"}},
		concat([]string{"не снизил", "не сократ", "не уменьш"}, profitSubjectWords))
}

func profitFlatPhrase(cur, prev int64) Phrase {
	return profitPhrase(FindingProfitChange, "",
		"Прибыль за месяц существенно не изменилась: {amount} против {previous} месяцем ранее.",
		profitPairValues(cur, prev),
		[][]string{{"не изменил"}, {"прибыл"}},
		concat([]string{"больше", "меньше"}, upWords, downWords, profitSubjectWords))
}

func profitToZeroPhrase(prev int64) Phrase {
	return profitPhrase(FindingProfitToZero, DirectionDown,
		"Прибыль за месяц упала до нуля: доходы сравнялись с расходами, а месяцем ранее прибыль составляла {previous}.",
		map[string]string{"{previous}": format.RublesShort(prev)},
		[][]string{{"до нуля"}, {"прибыл"}},
		[]string{"не упал", "не снизил", "убыт"})
}

func profitTurnedLossPhrase(cur, prev int64) Phrase {
	return profitPhrase(FindingProfitTurnedLoss, DirectionDown,
		"За месяц прибыль сменилась убытком: убыток {amount}, а месяцем ранее прибыль составляла {previous}.",
		map[string]string{"{amount}": format.RublesShort(abs64(cur)), "{previous}": format.RublesShort(prev)},
		[][]string{{"убыток {amount}"}, {"прибыль составляла {previous}"}},
		[]string{"не сменил"})
}

func profitFromZeroPhrase(cur int64) Phrase {
	return profitPhrase(FindingProfitFromZero, DirectionUp,
		"За месяц появилась прибыль {amount}: месяцем ранее прибыль была нулевой.",
		map[string]string{"{amount}": format.RublesShort(cur)},
		[][]string{{"прибыль {amount}"}, {"нулев"}},
		[]string{"убыт", "не появил"})
}

func profitZeroPhrase() Phrase {
	return profitPhrase(FindingProfitZero, "",
		"Прибыли за месяц нет: доходы равны расходам, как и месяцем ранее.",
		map[string]string{},
		[][]string{{"прибыл"}, {"нет", "нулев"}},
		concat(upWords, downWords, []string{"убыт"}))
}

func profitLossFromZeroPhrase(cur int64) Phrase {
	return profitPhrase(FindingProfitLossFromZero, "",
		"За месяц появился убыток {amount}: месяцем ранее прибыль была нулевой.",
		map[string]string{"{amount}": format.RublesShort(abs64(cur))},
		[][]string{{"убыток {amount}"}, {"нулев"}},
		[]string{"не появил"})
}

func profitTurnedProfitPhrase(cur, prev int64) Phrase {
	return profitPhrase(FindingProfitTurnedProfit, DirectionUp,
		"За месяц убыток сменился прибылью: прибыль {amount}, а месяцем ранее был убыток {previous}.",
		map[string]string{"{amount}": format.RublesShort(cur), "{previous}": format.RublesShort(abs64(prev))},
		[][]string{{"прибыль {amount}"}, {"убыток {previous}"}},
		[]string{"не сменил"})
}

func profitLossToZeroPhrase(prev int64) Phrase {
	return profitPhrase(FindingProfitLossToZero, "",
		"Убыток за месяц закрыт: прибыль нулевая, а месяцем ранее был убыток {previous}.",
		map[string]string{"{previous}": format.RublesShort(abs64(prev))},
		[][]string{{"закрыт"}, {"убыток {previous}"}},
		[]string{"не закрыт"})
}

func profitLossGrewPhrase(cur, prev int64, change string) Phrase {
	return profitPhrase(FindingProfitLossChange, DirectionUp,
		"Убыток за месяц вырос на {change}: {amount} против {previous} месяцем ранее.",
		profitWithChange(profitPairValues(cur, prev), change),
		[][]string{upWords, {"убыт"}},
		concat([]string{"не вырос", "не увелич", "не подрос"}, profitLossSubjectWords))
}

func profitLossShrankPhrase(cur, prev int64, change string) Phrase {
	return profitPhrase(FindingProfitLossChange, DirectionDown,
		"Убыток за месяц сократился на {change}: {amount} против {previous} месяцем ранее.",
		profitWithChange(profitPairValues(cur, prev), change),
		[][]string{downWords, {"убыт"}},
		concat([]string{"не снизил", "не сократ", "не уменьш"}, profitLossSubjectWords))
}

func profitLossFlatPhrase(cur, prev int64) Phrase {
	return profitPhrase(FindingProfitLossChange, "",
		"Убыток за месяц существенно не изменился: {amount} против {previous} месяцем ранее.",
		profitPairValues(cur, prev),
		[][]string{{"не изменил"}, {"убыт"}},
		concat([]string{"больше", "меньше"}, upWords, downWords, profitLossSubjectWords))
}

// profitDriversPhrase — причины: изменение доходов и изменение расходов по отдельности (суммы со знаком
// в копейках, не оба нулевых). Сумма берётся по модулю в обычном округлении (format.RublesShort: изменение
// меньше 50 копеек читается «0 ₽», как в остальных находках); «не изменились» только при ровно нулевом
// изменении. Направления слов выбирает код, поэтому шаблон один из восьми.
func profitDriversPhrase(incomeDelta, expenseDelta int64) Phrase {
	values := map[string]string{}
	part := func(subject string, delta int64, key string) string {
		switch {
		case delta > 0:
			values[key] = format.RublesShort(delta)
			return subject + " выросли на " + key
		case delta < 0:
			values[key] = format.RublesShort(-delta)
			return subject + " снизились на " + key
		}
		return subject + " не изменились"
	}
	template := part("Доходы", incomeDelta, "{income}") + ", " + part("расходы", expenseDelta, "{expense}") + "."
	return profitPhrase(FindingProfitDrivers, "", template, values,
		[][]string{{"доход"}, {"расход"}},
		[]string{"прибыл", "убыт"})
}

// profitTotalPhrase — итог периода без сравнения: в ответах, где сравнить нельзя или не с чем, но период
// покрыт данными целиком (или месяц не закончен), и сумма правдива. Период называется явно: «за август»,
// «за 1–29 сентября».
func profitTotalPhrase(period reports.PeriodView, profit int64) Phrase {
	label := periodLabel(period)
	switch {
	case profit > 0:
		return profitFixedPhrase(FindingProfitTotal, "Прибыль за {period} — {amount}.",
			map[string]string{"{period}": label, "{amount}": format.RublesShort(profit)})
	case profit < 0:
		return profitFixedPhrase(FindingProfitTotal, "Убыток за {period} — {amount}.",
			map[string]string{"{period}": label, "{amount}": format.RublesShort(-profit)})
	}
	return profitFixedPhrase(FindingProfitTotal, "За {period} прибыли нет: доходы равны расходам.",
		map[string]string{"{period}": label})
}

func profitFixedPhrase(kind FindingKind, template string, values map[string]string) Phrase {
	return profitPhrase(kind, "", template, values, nil, nil)
}

// Фразы о первом дне данных. Замера нет: только шаблон, дату подставляет код (format.LongDate).
func profitDataUnknownPhrase() Phrase {
	return profitFixedPhrase(FindingProfitDataUnknown,
		"Неизвестно, с какого дня есть данные, поэтому оценить прибыль за период нельзя.", map[string]string{})
}

func profitNoDataYetPhrase(dataFrom time.Time) Phrase {
	return profitFixedPhrase(FindingProfitNoDataYet, "Данных за этот период ещё не было: они начинаются с {date}.",
		map[string]string{"{date}": format.LongDate(dataFrom)})
}

func profitDataFromPhrase(dataFrom time.Time) Phrase {
	return profitFixedPhrase(FindingProfitDataFrom,
		"Данные начинаются с {date}, поэтому прибыль за этот период неполная, а сравнить её с прошлым периодом нельзя.",
		map[string]string{"{date}": format.LongDate(dataFrom)})
}

func profitBaseIncompletePhrase(dataFrom time.Time) Phrase {
	return profitFixedPhrase(FindingProfitBaseIncomplete, "Сравнить нельзя: данные за прошлый период начинаются с {date}.",
		map[string]string{"{date}": format.LongDate(dataFrom)})
}

func profitBaseBeforeDataPhrase(dataFrom time.Time) Phrase {
	return profitFixedPhrase(FindingProfitBaseBeforeData,
		"Сравнить не с чем: данных за прошлый период ещё не было, они начинаются с {date}.",
		map[string]string{"{date}": format.LongDate(dataFrom)})
}
