# -*- coding: utf-8 -*-
# Группа profit: /ask по прибыли (шаг 5, А3): insights/profit_ask.go и новые места в insights/ask.go.
# Номера PR1…PRn присваиваются по порядку добавления (меняя порядок, меняете номера: журнал эквивалентов
# ссылается на них). Режим `python3 groups/mutate_profit.py --check` только читает: проверяет число вхождений
# «было» у каждого мутанта (без go test, без .orig, без записи в репозиторий) и печатает «OK PRn» или
# «ШАБЛОН НЕ НАЙДЕН PRn (...)».
# Раздел за разделом: порог 15% и арифметика; клетки таблицы 3×3; причины (доходы и расходы отдельно); итог;
# ответ (as_of, ошибки, неполный месяц, предел находок, серия и оговорка «не оценивалась»); неполный месяц; пять
# случаев data_from; фразы (шаблоны, значения, смысл, направление, якоря, запреты, TemplateOnly); виды находок.
import io, os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
PA = B + '/internal/insights/profit_ask.go'
ASK = B + '/internal/insights/ask.go'

T_INSIGHTS = ['./internal/insights']
T_HANDLERS = ['./internal/handlers']
T_ROUTER = ['./internal/router']
T_ALL = T_INSIGHTS + T_HANDLERS + T_ROUTER

M = []
GAP = 0  # снятые мутанты: их номера не переиспользуются, следующие сохраняют свои (номер = len(M) + 1 + GAP)


def x(text, old, new, count=1, f=None, tests=None):
    M.append((f or PA, 'PR%d %s' % (len(M) + 1 + GAP,text), [(old, new, count)], tests or T_INSIGHTS))


def xx(text, pairs, f=None, tests=None):
    """Несколько пар «было/стало» (когда одной правки мало, чтобы собралось)."""
    M.append((f or PA, 'PR%d %s' % (len(M) + 1 + GAP,text), [tuple(p) for p in pairs], tests or T_INSIGHTS))


# --- порог «без существенных изменений»: 15% модуля прошлой прибыли, строго больше ---
x('порог 15,01%', 'const profitNoChangeBps = 1500', 'const profitNoChangeBps = 1501')
x('порог 14,99%', 'const profitNoChangeBps = 1500', 'const profitNoChangeBps = 1499')

# прибыль → прибыль (profitChangeFinding)
FIRED = 'fired := abs64(delta)*10_000 > profitNoChangeBps*prev\n'
x('рост: нестрогое неравенство', FIRED, 'fired := abs64(delta)*10_000 >= profitNoChangeBps*prev\n')
x('рост: изменение без модуля', FIRED, 'fired := delta*10_000 > profitNoChangeBps*prev\n')
x('рост: множитель 1 000 вместо 10 000', FIRED, 'fired := abs64(delta)*1_000 > profitNoChangeBps*prev\n')
x('рост: база — текущая прибыль', FIRED, 'fired := abs64(delta)*10_000 > profitNoChangeBps*cur\n')
x('рост: знак изменения перевёрнут', 'delta := cur - prev\n', 'delta := prev - cur\n')
x('рост: ветка «не изменилась» наоборот', 'case !fired:\n\t\treturn finding{kind: FindingProfitChange',
  'case fired:\n\t\treturn finding{kind: FindingProfitChange')
UP_CASE = 'case delta > 0:\n\t\treturn finding{kind: FindingProfitChange, phrase: profitUpPhrase'
x('рост: delta < 0 (рост и снижение местами)', UP_CASE, 'case delta < 0:\n\t\treturn finding{kind: FindingProfitChange, phrase: profitUpPhrase')
x('рост: процент без признака «сработало»', 'format.PercentExact(ratioBps(delta, prev), profitNoChangeBps, true)',
  'format.PercentExact(ratioBps(delta, prev), profitNoChangeBps, false)')
x('рост: обычный процент вместо точного', 'format.PercentExact(ratioBps(delta, prev), profitNoChangeBps, true)',
  'format.Percent(ratioBps(delta, prev))')
x('снижение: процент со знаком (без модуля)', 'format.PercentExact(abs(ratioBps(delta, prev)), profitNoChangeBps, true)',
  'format.PercentExact(ratioBps(delta, prev), profitNoChangeBps, true)')
x('снижение: процент без признака «сработало»', 'format.PercentExact(abs(ratioBps(delta, prev)), profitNoChangeBps, true)',
  'format.PercentExact(abs(ratioBps(delta, prev)), profitNoChangeBps, false)')
x('снижение: обычный процент вместо точного', 'format.PercentExact(abs(ratioBps(delta, prev)), profitNoChangeBps, true)',
  'format.Percent(abs(ratioBps(delta, prev)))')
x('процент считается от порога, а не от изменения', 'profitNoChangeBps, true)', 'profitNoChangeBps+100, true)', count=4)

x('рост: аргументы ratioBps местами', 'PercentExact(ratioBps(delta, prev), ', 'PercentExact(ratioBps(prev, delta), ')
x('снижение: аргументы ratioBps местами', 'PercentExact(abs(ratioBps(delta, prev)), ', 'PercentExact(abs(ratioBps(prev, delta)), ')

# убыток → убыток (profitLossChangeFinding)
LFIRED = 'fired := abs64(delta)*10_000 > profitNoChangeBps*prevAbs\n'
x('убыток: нестрогое неравенство', LFIRED, 'fired := abs64(delta)*10_000 >= profitNoChangeBps*prevAbs\n')
x('убыток: изменение без модуля', LFIRED, 'fired := delta*10_000 > profitNoChangeBps*prevAbs\n')
x('убыток: множитель 1 000 вместо 10 000', LFIRED, 'fired := abs64(delta)*1_000 > profitNoChangeBps*prevAbs\n')
x('убыток: база — текущий убыток', LFIRED, 'fired := abs64(delta)*10_000 > profitNoChangeBps*curAbs\n')
x('убыток: модули не берутся', 'curAbs, prevAbs := -cur, -prev', 'curAbs, prevAbs := cur, prev')
x('убыток: знак изменения перевёрнут', 'delta := curAbs - prevAbs\n', 'delta := prevAbs - curAbs\n')
x('убыток: ветка «не изменился» наоборот', 'case !fired:\n\t\treturn finding{kind: FindingProfitLossChange',
  'case fired:\n\t\treturn finding{kind: FindingProfitLossChange')
LUP = 'case delta > 0:\n\t\treturn finding{kind: FindingProfitLossChange'
x('убыток: delta < 0 (вырос и сократился местами)', LUP, 'case delta < 0:\n\t\treturn finding{kind: FindingProfitLossChange')
x('убыток вырос: аргументы ratioBps местами', 'PercentExact(ratioBps(delta, prevAbs), ', 'PercentExact(ratioBps(prevAbs, delta), ')
x('убыток сократился: аргументы ratioBps местами', 'PercentExact(abs(ratioBps(delta, prevAbs)), ', 'PercentExact(abs(ratioBps(prevAbs, delta)), ')
x('убыток вырос: процент без признака «сработало»', 'format.PercentExact(ratioBps(delta, prevAbs), profitNoChangeBps, true)',
  'format.PercentExact(ratioBps(delta, prevAbs), profitNoChangeBps, false)')
x('убыток сократился: процент без модуля', 'format.PercentExact(abs(ratioBps(delta, prevAbs)), profitNoChangeBps, true)',
  'format.PercentExact(ratioBps(delta, prevAbs), profitNoChangeBps, true)')
x('убыток сократился: процент без признака «сработало»', 'format.PercentExact(abs(ratioBps(delta, prevAbs)), profitNoChangeBps, true)',
  'format.PercentExact(abs(ratioBps(delta, prevAbs)), profitNoChangeBps, false)')

# --- клетки таблицы 3×3 (profitVerdict): условия, виды, аргументы ---
x('клетка >0→>0: «или» вместо «и»', 'case prev > 0 && cur > 0:', 'case prev > 0 || cur > 0:')
x('клетка >0→>0: прошлая >= 0', 'case prev > 0 && cur > 0:', 'case prev >= 0 && cur > 0:')
x('клетка >0→>0: текущая >= 0', 'case prev > 0 && cur > 0:', 'case prev > 0 && cur >= 0:')
x('клетка >0→=0: текущая <= 0', 'case prev > 0 && cur == 0:', 'case prev > 0 && cur <= 0:')
x('клетка >0→<0: прошлая >= 0', 'case prev > 0:\n\t\treturn finding{kind: FindingProfitTurnedLoss', 'case prev >= 0:\n\t\treturn finding{kind: FindingProfitTurnedLoss')
x('клетка =0→>0: текущая >= 0', 'case prev == 0 && cur > 0:', 'case prev == 0 && cur >= 0:')
x('клетка =0→=0: текущая != 0', 'case prev == 0 && cur == 0:', 'case prev == 0 && cur != 0:')
x('клетка =0→<0: прошлая <= 0', 'case prev == 0:\n\t\treturn finding{kind: FindingProfitLossFromZero', 'case prev <= 0:\n\t\treturn finding{kind: FindingProfitLossFromZero')
x('клетка <0→>0: текущая >= 0', 'case cur > 0:\n\t\treturn finding{kind: FindingProfitTurnedProfit', 'case cur >= 0:\n\t\treturn finding{kind: FindingProfitTurnedProfit')
x('клетка <0→=0: текущая <= 0', 'case cur == 0:\n\t\treturn finding{kind: FindingProfitLossToZero', 'case cur <= 0:\n\t\treturn finding{kind: FindingProfitLossToZero')
x('клетка <0→<0 считается как прибыль', 'return profitLossChangeFinding(cur, prev)\n}', 'return profitChangeFinding(cur, prev)\n}')
x('вид «упала до нуля» подменён', 'finding{kind: FindingProfitToZero, phrase: profitToZeroPhrase(prev)}', 'finding{kind: FindingProfitTurnedLoss, phrase: profitToZeroPhrase(prev)}')
x('вид «сменилась убытком» подменён', 'finding{kind: FindingProfitTurnedLoss, phrase: profitTurnedLossPhrase(cur, prev)}', 'finding{kind: FindingProfitToZero, phrase: profitTurnedLossPhrase(cur, prev)}')
x('вид «появилась из нуля» подменён', 'finding{kind: FindingProfitFromZero, phrase: profitFromZeroPhrase(cur)}', 'finding{kind: FindingProfitTurnedProfit, phrase: profitFromZeroPhrase(cur)}')
x('вид «нуль и нуль» подменён', 'finding{kind: FindingProfitZero, phrase: profitZeroPhrase()}', 'finding{kind: FindingNone, phrase: profitZeroPhrase()}')
x('вид «убыток из нуля» подменён', 'finding{kind: FindingProfitLossFromZero, phrase: profitLossFromZeroPhrase(cur)}', 'finding{kind: FindingProfitTurnedLoss, phrase: profitLossFromZeroPhrase(cur)}')
x('вид «убыток сменился прибылью» подменён', 'finding{kind: FindingProfitTurnedProfit, phrase: profitTurnedProfitPhrase(cur, prev)}', 'finding{kind: FindingProfitFromZero, phrase: profitTurnedProfitPhrase(cur, prev)}')
x('вид «убыток закрыт» подменён', 'finding{kind: FindingProfitLossToZero, phrase: profitLossToZeroPhrase(prev)}', 'finding{kind: FindingProfitToZero, phrase: profitLossToZeroPhrase(prev)}')
x('«сменилась убытком»: суммы местами', 'profitTurnedLossPhrase(cur, prev)}', 'profitTurnedLossPhrase(prev, cur)}')
x('«убыток сменился прибылью»: суммы местами', 'profitTurnedProfitPhrase(cur, prev)}', 'profitTurnedProfitPhrase(prev, cur)}')
x('«упала до нуля»: берётся текущая сумма', 'profitToZeroPhrase(prev)}', 'profitToZeroPhrase(cur)}')
x('«убыток закрыт»: берётся текущая сумма', 'profitLossToZeroPhrase(prev)}', 'profitLossToZeroPhrase(cur)}')
x('«появилась из нуля»: берётся прошлая сумма', 'profitFromZeroPhrase(cur)}', 'profitFromZeroPhrase(prev)}')
x('«убыток из нуля»: берётся прошлая сумма', 'profitLossFromZeroPhrase(cur)}', 'profitLossFromZeroPhrase(prev)}')

# --- причины и порядок вердикт → причины ---
x('вердикт: прошлая и текущая местами', 'profitVerdict(*rep.ProfitKopecks, rep.Comparison.ProfitKopecks)', 'profitVerdict(rep.Comparison.ProfitKopecks, *rep.ProfitKopecks)')
xx('порядок: причины раньше вердикта', [
    ('out := []finding{profitVerdict(*rep.ProfitKopecks, rep.Comparison.ProfitKopecks)}\n', 'out := []finding{}\n'),
    ('\treturn out\n}\n\n// profitVerdict', '\treturn append(out, profitVerdict(*rep.ProfitKopecks, rep.Comparison.ProfitKopecks))\n}\n\n// profitVerdict'),
])
x('причины: доходы наоборот', 'incomeDelta := *rep.IncomeKopecks - rep.Comparison.IncomeKopecks', 'incomeDelta := rep.Comparison.IncomeKopecks - *rep.IncomeKopecks')
x('причины: расходы наоборот', 'expenseDelta := *rep.ExpenseKopecks - rep.Comparison.ExpenseKopecks', 'expenseDelta := rep.Comparison.ExpenseKopecks - *rep.ExpenseKopecks')
x('причины только если изменилось и то и другое', 'if incomeDelta != 0 || expenseDelta != 0 {', 'if incomeDelta != 0 && expenseDelta != 0 {')
x('причины только по доходам', 'if incomeDelta != 0 || expenseDelta != 0 {', 'if incomeDelta != 0 {')
x('причины только по расходам', 'if incomeDelta != 0 || expenseDelta != 0 {', 'if expenseDelta != 0 {')
x('причины всегда', 'if incomeDelta != 0 || expenseDelta != 0 {', 'if true {')
x('причин нет никогда', 'if incomeDelta != 0 || expenseDelta != 0 {', 'if false {')
x('вид причин подменён', 'finding{kind: FindingProfitDrivers, phrase: profitDriversPhrase(incomeDelta, expenseDelta)}', 'finding{kind: FindingProfitChange, phrase: profitDriversPhrase(incomeDelta, expenseDelta)}')
x('причины: доходы и расходы местами', 'profitDriversPhrase(incomeDelta, expenseDelta)}', 'profitDriversPhrase(expenseDelta, incomeDelta)}')
x('фраза причин: нулевое изменение читается как рост', 'case delta > 0:\n\t\t\tvalues[key] = format.RublesShort(delta)', 'case delta >= 0:\n\t\t\tvalues[key] = format.RublesShort(delta)')
x('фраза причин: нулевое изменение читается как снижение', 'case delta < 0:\n\t\t\tvalues[key] = format.RublesShort(-delta)', 'case delta <= 0:\n\t\t\tvalues[key] = format.RublesShort(-delta)')
x('фраза причин: «выросли» вместо «снизились»', 'return subject + " снизились на " + key', 'return subject + " выросли на " + key')
x('фраза причин: «снизились» вместо «выросли»', 'return subject + " выросли на " + key', 'return subject + " снизились на " + key')
x('фраза причин: снижение со знаком минус', 'values[key] = format.RublesShort(-delta)', 'values[key] = format.RublesShort(delta)')
x('фраза причин: «не изменились» подменено', 'return subject + " не изменились"', 'return subject + " не выросли"')
x('фраза причин: суммы местами', 'part("Доходы", incomeDelta, "{income}") + ", " + part("расходы", expenseDelta, "{expense}")',
  'part("Доходы", expenseDelta, "{income}") + ", " + part("расходы", incomeDelta, "{expense}")')
x('фраза причин: другой разделитель', '+ ", " + part("расходы"', '+ "; " + part("расходы"')
x('причины: якорь «расход» снят', '[][]string{{"доход"}, {"расход"}},\n\t\t[]string{"прибыл", "убыт"})', '[][]string{{"доход"}},\n\t\t[]string{"прибыл", "убыт"})')
x('причины: якорь «доход» снят', '[][]string{{"доход"}, {"расход"}},\n\t\t[]string{"прибыл", "убыт"})', '[][]string{{"расход"}},\n\t\t[]string{"прибыл", "убыт"})')
x('причины: запреты сняты', '[][]string{{"доход"}, {"расход"}},\n\t\t[]string{"прибыл", "убыт"})', '[][]string{{"доход"}, {"расход"}},\n\t\tnil)')
x('причины: запрет «прибыл» снят', '[]string{"прибыл", "убыт"})', '[]string{"убыт"})')
x('причины: запрет «убыт» снят', '[]string{"прибыл", "убыт"})', '[]string{"прибыл"})')

# --- итог периода (неполный месяц и случаи без вердикта) ---
x('итог: нуль читается как прибыль', 'case profit > 0:\n\t\treturn profitFixedPhrase(FindingProfitTotal', 'case profit >= 0:\n\t\treturn profitFixedPhrase(FindingProfitTotal')
x('итог: нуль читается как убыток', 'case profit < 0:\n\t\treturn profitFixedPhrase(FindingProfitTotal', 'case profit <= 0:\n\t\treturn profitFixedPhrase(FindingProfitTotal')
x('итог: убыток со знаком минус', 'format.RublesShort(-profit)', 'format.RublesShort(profit)')
x('итог: подпись периода — ключ', 'label := periodLabel(period)', 'label := period.Key')
x('итог прибыли: шаблон без «за»', '"Прибыль за {period} — {amount}."', '"Прибыль {period} — {amount}."')
x('итог убытка: период и сумма местами', '"Убыток за {period} — {amount}."', '"Убыток за {amount} — {period}."')
x('итог нуля: шаблон без «нет»', '"За {period} прибыли нет: доходы равны расходам."', '"За {period} прибыли: доходы равны расходам."')
x('итог не использует итог периода', 'phrase: profitTotalPhrase(*rep.Period, *rep.ProfitKopecks)}', 'phrase: profitTotalPhrase(*rep.Period, rep.Comparison.ProfitKopecks)}')
x('итог: вид подменён', 'finding{kind: FindingProfitTotal, phrase: profitTotalPhrase(*rep.Period, *rep.ProfitKopecks)}', 'finding{kind: FindingProfitChange, phrase: profitTotalPhrase(*rep.Period, *rep.ProfitKopecks)}')

# --- ответ: as_of, ошибки, неполный месяц, предел, серия ---
x('нет as_of: условие наоборот', 'if rep.AsOf == nil {', 'if rep.AsOf != nil {')
x('нет данных: другой текст', 'Text: StatusText(Evaluation{})}', 'Text: "Данных нет."}')
x('нет данных: вид подменён', 'Kind: FindingNoData, Text: StatusText', 'Kind: FindingNone, Text: StatusText')
COND = 'rep.Period == nil || rep.Comparison == nil || rep.IncomeKopecks == nil || rep.ExpenseKopecks == nil || rep.ProfitKopecks == nil'
x('охрана: период не проверяется', COND, 'rep.Comparison == nil || rep.IncomeKopecks == nil || rep.ExpenseKopecks == nil || rep.ProfitKopecks == nil')
x('охрана: сравнение не проверяется', COND, 'rep.Period == nil || rep.IncomeKopecks == nil || rep.ExpenseKopecks == nil || rep.ProfitKopecks == nil')
x('охрана: доходы не проверяются', COND, 'rep.Period == nil || rep.Comparison == nil || rep.ExpenseKopecks == nil || rep.ProfitKopecks == nil')
x('охрана: расходы не проверяются', COND, 'rep.Period == nil || rep.Comparison == nil || rep.IncomeKopecks == nil || rep.ProfitKopecks == nil')
x('охрана: прибыль не проверяется', COND, 'rep.Period == nil || rep.Comparison == nil || rep.IncomeKopecks == nil || rep.ExpenseKopecks == nil')
x('охрана: ошибка не возвращается', 'return Answer{}, errProfitIncomplete', 'return Answer{}, nil')
x('ошибка отчёта проглочена', 'rep, err := src.Profit(ctx, clientID, period)\n\tif err != nil {\n\t\treturn Answer{}, err\n\t}', 'rep, _ := src.Profit(ctx, clientID, period)')
x('отчёт запрашивается без периода', 'src.Profit(ctx, clientID, period)', 'src.Profit(ctx, clientID, "")')
x('as_of не отдаётся', 'answer.Status, answer.AsOf = AnswerOK, rep.AsOf', 'answer.Status = AnswerOK')
x('ответ называет другой отчёт', 'Answer{Report: ReportProfit,', 'Answer{Report: ReportExpenses,')
x('источник — модель', 'Source: SourceTemplate, Notes: []string{}}\n\tif rep.AsOf == nil', 'Source: SourceLLM, Notes: []string{}}\n\tif rep.AsOf == nil')
x('notes — nil вместо пустого списка', 'Source: SourceTemplate, Notes: []string{}}\n\tif rep.AsOf == nil', 'Source: SourceTemplate}\n\tif rep.AsOf == nil')
x('ответ: находки не раздаются (fillFindings удалён)', 'n.fillFindings(ctx, &answer, findings, modelDeadline)\n', '')
x('ответ: статус «нет данных» при известном as_of', 'answer.Status, answer.AsOf = AnswerOK, rep.AsOf', 'answer.Status, answer.AsOf = AnswerNoData, rep.AsOf')
x('данные: условие «нет пробела» наоборот', 'if !dataGap {', 'if dataGap {')
x('неполный месяц: условие наоборот', 'if rep.Period.Partial {\n\t\t\tfindings = []finding{profitTotalFinding(rep)}', 'if !rep.Period.Partial {\n\t\t\tfindings = []finding{profitTotalFinding(rep)}')
x('неполный месяц: строки о периоде нет', 'answer.Notes = append(answer.Notes, profitPartialNote(*rep.Period))', '')
x('целый месяц: строки о периоде нет', 'answer.Notes = append(answer.Notes, periodNote(*rep.Period, rep.Comparison.Period))', '')
x('серия: условие «оценена» наоборот', 'case !res.Evaluated:', 'case res.Evaluated:')
x('серия: порог числа флагов', 'case len(res.Flags) > 0:', 'case len(res.Flags) > 1:')
x('серия: оговорка «не оценивалась» не пишется', 'answer.Notes = append(answer.Notes, profitSeriesNotEvaluatedNote)', '')
x('серия: находка не добавляется', 'findings = append(findings, ruleFinding(res.Flags[0]))', '')
x('серия: идёт первой', 'findings = append(findings, ruleFinding(res.Flags[0]))', 'findings = append([]finding{ruleFinding(res.Flags[0])}, findings...)')
x('серия: правило не запускается для неполного месяца', 'res := runRule(RuleProfitDecline, func() Result { return ProfitDecline(rep) })',
  'res := runRule(RuleProfitDecline, func() Result {\n\t\t\tif rep.Period.Partial {\n\t\t\t\treturn Result{}\n\t\t\t}\n\t\t\treturn ProfitDecline(rep)\n\t\t})')
x('предел находок на единицу выше', 'if len(findings) > maxFindings {', 'if len(findings) > maxFindings+1 {')
x('предел находок на единицу ниже', 'findings = findings[:maxFindings]', 'findings = findings[:maxFindings-1]')
x('предел находок не применяется', 'if len(findings) > maxFindings {\n\t\tfindings = findings[:maxFindings]\n\t}\n', '')
x('оговорка «не оценивалась»: другой текст', 'const profitSeriesNotEvaluatedNote = "Динамика за несколько месяцев не оценивалась: мало завершённых месяцев данных."',
  'const profitSeriesNotEvaluatedNote = "Динамика не оценивалась."')

# --- строка о неполном месяце ---
x('неполный месяц: «только начался» только в первый день → >= 1', 'if to.Day() > 1 {', 'if to.Day() >= 1 {')
x('неполный месяц: «только начался» до второго дня → > 2', 'if to.Day() > 1 {', 'if to.Day() > 2 {')
x('неполный месяц: состояния местами', 'state := "месяц только начался"', 'state := "месяц не закончен"')
x('неполный месяц: пробел вместо неразрывного', 'periodLabel(period), nbsp, from.Year(), state)', 'periodLabel(period), " ", from.Year(), state)')
x('неполный месяц: другой хвост строки', '; прибыль за неполный месяц с прошлым периодом не сравнивается.', '; прибыль за неполный месяц сравнивается.')
x('неполный месяц: «Период:» потерян', '"Период: %s%s%d, %s;', '"%s%s%d, %s;')

# --- первый день данных (data_from): пять случаев ---
x('data_from неизвестна: условие наоборот', 'if rep.DataFrom == nil {', 'if rep.DataFrom != nil {')
x('data_from неизвестна: вид подменён', 'kind: FindingProfitDataUnknown, phrase: profitDataUnknownPhrase()', 'kind: FindingProfitNoDataYet, phrase: profitDataUnknownPhrase()')
x('период до данных ↔ период с середины: фразы местами', 'kind: FindingProfitNoDataYet, phrase: profitNoDataYetPhrase(dataFrom)', 'kind: FindingProfitDataFrom, phrase: profitDataFromPhrase(dataFrom)')
x('период с середины ↔ период до данных: фразы местами', 'kind: FindingProfitDataFrom, phrase: profitDataFromPhrase(dataFrom)', 'kind: FindingProfitNoDataYet, phrase: profitNoDataYetPhrase(dataFrom)')
x('покрытие периода считается по базе', 'switch periodCoverage(*rep.Period, rep.DataFrom) {', 'switch periodCoverage(rep.Comparison.Period, rep.DataFrom) {')
x('неполный месяц: покрытие базы проверяется', 'if rep.Period.Partial {\n\t\treturn nil, false\n\t}\n\tvar baseFinding finding', 'var baseFinding finding')
x('покрытие базы считается по периоду', 'switch periodCoverage(rep.Comparison.Period, rep.DataFrom) {', 'switch periodCoverage(*rep.Period, rep.DataFrom) {')
x('база: фразы «частично» и «до данных» местами (1)', 'kind: FindingProfitBaseIncomplete, phrase: profitBaseIncompletePhrase(dataFrom)', 'kind: FindingProfitBaseBeforeData, phrase: profitBaseBeforeDataPhrase(dataFrom)')
x('база: фразы «частично» и «до данных» местами (2)', 'kind: FindingProfitBaseBeforeData, phrase: profitBaseBeforeDataPhrase(dataFrom)', 'kind: FindingProfitBaseIncomplete, phrase: profitBaseIncompletePhrase(dataFrom)')
x('база покрыта: фраза о базе всё равно строится', 'default:\n\t\treturn nil, false\n\t}\n\treturn []finding{profitTotalFinding(rep), baseFinding}, true',
  'default:\n\t\tbaseFinding = finding{kind: FindingProfitBaseIncomplete, phrase: profitBaseIncompletePhrase(dataFrom)}\n\t}\n\treturn []finding{profitTotalFinding(rep), baseFinding}, true')
x('база: итог после фразы о базе', 'return []finding{profitTotalFinding(rep), baseFinding}, true', 'return []finding{baseFinding, profitTotalFinding(rep)}, true')
x('даты в фразах сдвинуты на день', 'format.LongDate(dataFrom)', 'format.LongDate(dataFrom.AddDate(0, 0, 1))', count=4)

# --- фразы: шаблоны ---
x('«выросла» → «выросли»', '"Прибыль за месяц выросла на {change}:', '"Прибыль за месяц выросли на {change}:')
x('«снизилась» → «упала»', '"Прибыль за месяц снизилась на {change}:', '"Прибыль за месяц упала на {change}:')
x('«существенно не изменилась» → «не изменилась»', '"Прибыль за месяц существенно не изменилась:', '"Прибыль за месяц не изменилась:')
x('«упала до нуля» → «снизилась до нуля»', '"Прибыль за месяц упала до нуля:', '"Прибыль за месяц снизилась до нуля:')
x('«сменилась убытком» → «сменилась прибылью»', '"За месяц прибыль сменилась убытком:', '"За месяц прибыль сменилась прибылью:')
x('«появилась прибыль» → «появился убыток»', '"За месяц появилась прибыль {amount}:', '"За месяц появился убыток {amount}:')
x('«Прибыли нет» → «Прибыль есть»', '"Прибыли за месяц нет:', '"Прибыль за месяц есть:')
x('«появился убыток» → «появилась прибыль»', '"За месяц появился убыток {amount}:', '"За месяц появилась прибыль {amount}:')
x('«убыток сменился прибылью» → наоборот', '"За месяц убыток сменился прибылью:', '"За месяц прибыль сменилась убытком:')
x('«закрыт» → «открыт»', '"Убыток за месяц закрыт:', '"Убыток за месяц открыт:')
x('«убыток вырос» → «сократился»', '"Убыток за месяц вырос на {change}:', '"Убыток за месяц сократился на {change}:')
x('«убыток сократился» → «вырос»', '"Убыток за месяц сократился на {change}:', '"Убыток за месяц вырос на {change}:')
x('«убыток существенно не изменился» → «не изменился»', '"Убыток за месяц существенно не изменился:', '"Убыток за месяц не изменился:')
x('данные неизвестны: «нельзя» → «можно»', 'оценить прибыль за период нельзя.', 'оценить прибыль за период можно.')
x('период до данных: другой текст', '"Данных за этот период ещё не было: они начинаются с {date}."', '"Данных за этот период не хватает: они начинаются с {date}."')
x('период с середины: «неполная» → «полная»', 'прибыль за этот период неполная, а сравнить её', 'прибыль за этот период полная, а сравнить её')
x('база частично: «нельзя» → «можно»', '"Сравнить нельзя: данные за прошлый период', '"Сравнить можно: данные за прошлый период')
x('база до данных: «ещё не было» → «есть»', 'данных за прошлый период ещё не было, они начинаются', 'данные за прошлый период есть, они начинаются')

# --- фразы: значения ---
x('пара сумм: модули не берутся', 'format.RublesPair(abs64(cur), abs64(prev))', 'format.RublesPair(cur, prev)')
x('пара сумм: {amount} и {previous} местами', '"{amount}": amount, "{previous}": previous', '"{amount}": previous, "{previous}": amount')
x('{change} пустой', 'values["{change}"] = change', 'values["{change}"] = ""')
x('«упала до нуля»: прошлая сумма со знаком минус', 'map[string]string{"{previous}": format.RublesShort(prev)}', 'map[string]string{"{previous}": format.RublesShort(-prev)}')
x('«сменилась убытком»: убыток без модуля', '"{amount}": format.RublesShort(abs64(cur)), "{previous}": format.RublesShort(prev)}', '"{amount}": format.RublesShort(cur), "{previous}": format.RublesShort(prev)}')
x('«сменилась убытком»: суммы в значениях местами', '"{amount}": format.RublesShort(abs64(cur)), "{previous}": format.RublesShort(prev)}', '"{amount}": format.RublesShort(prev), "{previous}": format.RublesShort(abs64(cur))}')
x('«появилась прибыль»: сумма со знаком минус', 'map[string]string{"{amount}": format.RublesShort(cur)},\n\t\t[][]string{{"прибыль {amount}"}, {"нулев"}}', 'map[string]string{"{amount}": format.RublesShort(-cur)},\n\t\t[][]string{{"прибыль {amount}"}, {"нулев"}}')
x('«убыток из нуля»: убыток без модуля', 'map[string]string{"{amount}": format.RublesShort(abs64(cur))},\n\t\t[][]string{{"убыток {amount}"}, {"нулев"}}', 'map[string]string{"{amount}": format.RublesShort(cur)},\n\t\t[][]string{{"убыток {amount}"}, {"нулев"}}')
x('«убыток сменился прибылью»: убыток без модуля', '"{previous}": format.RublesShort(abs64(prev))},\n\t\t[][]string{{"прибыль {amount}"}', '"{previous}": format.RublesShort(prev)},\n\t\t[][]string{{"прибыль {amount}"}')
x('«убыток закрыт»: убыток без модуля', 'map[string]string{"{previous}": format.RublesShort(abs64(prev))},\n\t\t[][]string{{"закрыт"}', 'map[string]string{"{previous}": format.RublesShort(prev)},\n\t\t[][]string{{"закрыт"}')

# --- фразы: смысл (вид находки, направление) и признаки ---
x('profitPhrase: тон — тревога', 'Meaning{Finding: kind, Tone: ToneNotice, Direction: dir}', 'Meaning{Finding: kind, Tone: ToneAlarm, Direction: dir}')
x('profitPhrase: вид смысла потерян', 'Meaning{Finding: kind, Tone: ToneNotice, Direction: dir}', 'Meaning{Tone: ToneNotice, Direction: dir}')
x('profitPhrase: направление потеряно', 'Meaning{Finding: kind, Tone: ToneNotice, Direction: dir}', 'Meaning{Finding: kind, Tone: ToneNotice}')
x('profitPhrase: якоря потеряны', '\t\tAnchors:      anchors,\n', '')
x('profitPhrase: запреты потеряны', '\t\tForbidden:    forbidden,\n', '')
x('profitPhrase: значения потеряны', '\t\tValues:       values,\n', '')
x('все фразы прибыли через модель', 'TemplateOnly: true,', 'TemplateOnly: false,')
x('profitFixedPhrase: вид потерян', 'profitPhrase(kind, "", template, values, nil, nil)', 'profitPhrase(FindingNone, "", template, values, nil, nil)')
DIRS = [
    ('рост', 'DirectionUp,\n\t\t"Прибыль за месяц выросла', 'DirectionDown'),
    ('снижение', 'DirectionDown,\n\t\t"Прибыль за месяц снизилась', 'DirectionUp'),
    ('«упала до нуля»', 'DirectionDown,\n\t\t"Прибыль за месяц упала', 'DirectionUp'),
    ('«сменилась убытком»', 'DirectionDown,\n\t\t"За месяц прибыль сменилась', 'DirectionUp'),
    ('«появилась прибыль»', 'DirectionUp,\n\t\t"За месяц появилась прибыль', 'DirectionDown'),
    ('«убыток сменился прибылью»', 'DirectionUp,\n\t\t"За месяц убыток сменился', 'DirectionDown'),
    ('убыток вырос', 'DirectionUp,\n\t\t"Убыток за месяц вырос', 'DirectionDown'),
    ('убыток сократился', 'DirectionDown,\n\t\t"Убыток за месяц сократился', 'DirectionUp'),
]
for _name, _old, _flip in DIRS:
    _tail = _old.split(',\n\t\t', 1)[1]
    x('направление фразы «%s» перевёрнуто' % _name, _old, _flip + ',\n\t\t' + _tail)
    x('направление фразы «%s» снято' % _name, _old, '"",\n\t\t' + _tail)
NODIRS = [
    ('«существенно не изменилась»', 'FindingProfitChange, "",\n\t\t"Прибыль за месяц существенно'),
    ('«прибыли нет»', 'FindingProfitZero, "",'),
    ('«убыток из нуля»', 'FindingProfitLossFromZero, "",'),
    ('«убыток закрыт»', 'FindingProfitLossToZero, "",'),
    ('«убыток не изменился»', 'FindingProfitLossChange, "",\n\t\t"Убыток за месяц существенно'),
    ('причины', 'FindingProfitDrivers, "", template'),
]
for _name, _old in NODIRS:
    x('у фразы %s появилось направление «вверх»' % _name, _old, _old.replace(', "",', ', DirectionUp,', 1))
KINDS = [
    ('рост', 'FindingProfitChange, DirectionUp,'), ('снижение', 'FindingProfitChange, DirectionDown,'),
    ('«упала до нуля»', 'FindingProfitToZero, DirectionDown,'), ('«сменилась убытком»', 'FindingProfitTurnedLoss, DirectionDown,'),
    ('«появилась прибыль»', 'FindingProfitFromZero, DirectionUp,'), ('«убыток сменился прибылью»', 'FindingProfitTurnedProfit, DirectionUp,'),
    ('убыток вырос', 'FindingProfitLossChange, DirectionUp,'), ('убыток сократился', 'FindingProfitLossChange, DirectionDown,'),
    ('«прибыли нет»', 'FindingProfitZero, "",'), ('«убыток из нуля»', 'FindingProfitLossFromZero, "",'),
    ('«убыток закрыт»', 'FindingProfitLossToZero, "",'), ('причины', 'FindingProfitDrivers, "", template'),
]
for _name, _old in KINDS:
    x('вид смысла фразы %s подменён' % _name, _old, _old.replace(_old.split(',')[0], 'FindingNone', 1))

# --- фразы: якоря (по группе) и запреты ---
ANCH = [
    ('рост', '[][]string{upWords, {"прибыл"}},', '[][]string{{"прибыл"}},', '[][]string{upWords},'),
    ('снижение', '[][]string{downWords, {"прибыл"}},', '[][]string{{"прибыл"}},', '[][]string{downWords},'),
    ('«не изменилась»', '[][]string{{"не изменил"}, {"прибыл"}},', '[][]string{{"прибыл"}},', '[][]string{{"не изменил"}},'),
    ('«упала до нуля»', '[][]string{{"до нуля"}, {"прибыл"}},', '[][]string{{"прибыл"}},', '[][]string{{"до нуля"}},'),
    ('«сменилась убытком»', '[][]string{{"убыток {amount}"}, {"прибыль составляла {previous}"}},', '[][]string{{"прибыль составляла {previous}"}},', '[][]string{{"убыток {amount}"}},'),
    ('«появилась прибыль»', '[][]string{{"прибыль {amount}"}, {"нулев"}},', '[][]string{{"нулев"}},', '[][]string{{"прибыль {amount}"}},'),
    ('«прибыли нет»', '[][]string{{"прибыл"}, {"нет", "нулев"}},', '[][]string{{"нет", "нулев"}},', '[][]string{{"прибыл"}},'),
    ('«убыток из нуля»', '[][]string{{"убыток {amount}"}, {"нулев"}},', '[][]string{{"нулев"}},', '[][]string{{"убыток {amount}"}},'),
    ('«убыток сменился прибылью»', '[][]string{{"прибыль {amount}"}, {"убыток {previous}"}},', '[][]string{{"убыток {previous}"}},', '[][]string{{"прибыль {amount}"}},'),
    ('«убыток закрыт»', '[][]string{{"закрыт"}, {"убыток {previous}"}},', '[][]string{{"убыток {previous}"}},', '[][]string{{"закрыт"}},'),
    ('убыток вырос', '[][]string{upWords, {"убыт"}},', '[][]string{{"убыт"}},', '[][]string{upWords},'),
    ('убыток сократился', '[][]string{downWords, {"убыт"}},', '[][]string{{"убыт"}},', '[][]string{downWords},'),
    ('убыток не изменился', '[][]string{{"не изменил"}, {"убыт"}},', '[][]string{{"убыт"}},', '[][]string{{"не изменил"}},'),
]
for _name, _old, _no_first, _no_second in ANCH:
    x('якорь: у фразы %s снята первая группа' % _name, _old, _no_first)
    x('якорь: у фразы %s снята вторая группа' % _name, _old, _no_second)
FORB = [
    ('рост', 'concat([]string{"не вырос", "не увелич", "не подрос"}, profitSubjectWords))', 'nil)', 'concat([]string{"не вырос", "не увелич", "не подрос"}, nil))'),
    ('снижение', 'concat([]string{"не снизил", "не сократ", "не уменьш"}, profitSubjectWords))', 'nil)', 'concat([]string{"не снизил", "не сократ", "не уменьш"}, nil))'),
    ('«не изменилась»', 'concat([]string{"больше", "меньше"}, upWords, downWords, profitSubjectWords))', 'nil)', 'concat([]string{"больше", "меньше"}, upWords, downWords))'),
    ('«упала до нуля»', '[]string{"не упал", "не снизил", "убыт"})', 'nil)', '[]string{"не упал", "не снизил"})'),
    ('«сменилась убытком»', '{"прибыль составляла {previous}"}},\n\t\t[]string{"не сменил"})', '{"прибыль составляла {previous}"}},\n\t\tnil)', None),
    ('«появилась прибыль»', '[]string{"убыт", "не появил"})', 'nil)', '[]string{"не появил"})'),
    ('«прибыли нет»', 'concat(upWords, downWords, []string{"убыт"}))', 'nil)', 'concat(upWords, downWords))'),
    ('«убыток из нуля»', '{"нулев"}},\n\t\t[]string{"не появил"})', '{"нулев"}},\n\t\tnil)', None),
    ('«убыток сменился прибылью»', '{"убыток {previous}"}},\n\t\t[]string{"не сменил"})', '{"убыток {previous}"}},\n\t\tnil)', None),
    ('«убыток закрыт»', '[]string{"не закрыт"})', 'nil)', None),
    ('убыток вырос', 'concat([]string{"не вырос", "не увелич", "не подрос"}, profitLossSubjectWords))', 'nil)', 'concat([]string{"не вырос", "не увелич", "не подрос"}, nil))'),
    ('убыток сократился', 'concat([]string{"не снизил", "не сократ", "не уменьш"}, profitLossSubjectWords))', 'nil)', 'concat([]string{"не снизил", "не сократ", "не уменьш"}, nil))'),
    ('убыток не изменился', 'concat([]string{"больше", "меньше"}, upWords, downWords, profitLossSubjectWords))', 'nil)', 'concat([]string{"больше", "меньше"}, upWords, downWords))'),
]
for _name, _old, _none, _no_subject in FORB:
    x('запреты фразы %s сняты' % _name, _old, _none)
    if _no_subject:
        x('запреты фразы %s: слова чужого предмета сняты' % _name, _old, _no_subject)

# --- словари основ и обороты: каждое слово искажается везде, где оно встречается (как в группе expenses) ---
_src = io.open(PA, encoding='utf-8').read()
for _arr in ('profitSubjectWords', 'profitLossSubjectWords'):
    _line = next(l for l in _src.split('\n') if l.strip().startswith(_arr + ' ') and '= []string{' in l)
    for _w in re.findall(r'"([^"]+)"', _line):
        assert _src.count(_line) == 1
        M.append((PA, 'PR%d слово словаря %s «%s» искажено' % (len(M) + 1 + GAP,_arr, _w), [(_line, _line.replace('"%s"' % _w, '"%s_"' % _w), 1)], T_INSIGHTS))
for _w in ('не вырос', 'не увелич', 'не подрос', 'не снизил', 'не сократ', 'не уменьш', 'больше', 'меньше', 'не упал',
           'не сменил', 'не появил', 'не закрыт', 'не изменил', 'до нуля', 'нулев', 'закрыт', 'нет', 'прибыл', 'убыт'):
    _n = _src.count('"%s"' % _w)
    assert _n > 0, _w
    M.append((PA, 'PR%d основа «%s» искажена везде (%d)' % (len(M) + 1 + GAP,_w, _n), [('"%s"' % _w, '"%s_"' % _w, _n)], T_INSIGHTS))
for _w in ('убыток {amount}', 'прибыль составляла {previous}', 'прибыль {amount}', 'убыток {previous}'):
    _n = _src.count('"%s"' % _w)
    assert _n > 0, _w
    M.append((PA, 'PR%d якорь «%s» искажён везде (%d)' % (len(M) + 1 + GAP,_w, _n), [('"%s"' % _w, '"%s_"' % _w, _n)], T_INSIGHTS))

# --- ask.go: признак реализации, диспетчер, виды находок ---
# PR286 («Implemented: прибыль не включена») снят вместе с Implemented(): номер пропущен, PR287 и дальше прежние.
assert len(M) + 1 + GAP == 286
GAP += 1
x('Ask: прибыль не отправляется в askProfit', '\tif report == ReportProfit {\n\t\treturn n.askProfit(ctx, src, clientID, period, modelDeadline)\n\t}\n', '', f=ASK)
x('Ask: условие отправки наоборот', 'if report == ReportProfit {', 'if report != ReportProfit {', f=ASK)
x('Ask: прибыль отвечает по расходам', 'return n.askProfit(ctx, src, clientID, period, modelDeadline)', 'return n.askExpenses(ctx, src, clientID, period, modelDeadline)', f=ASK)
for _k in ('total', 'data_unknown', 'no_data_yet', 'data_from', 'base_incomplete', 'base_before_data', 'change', 'to_zero', 'turned_loss',
           'from_zero', 'zero', 'loss_from_zero', 'turned_profit', 'loss_to_zero', 'loss_change', 'drivers'):
    x('вид находки «profit_%s» искажён' % _k, '"profit_%s"' % _k, '"profit_%s_"' % _k, f=ASK)


# --- порог: сдвиг константы на 100 б.п. и шаг в 1 б.п. в выражениях сравнения ---
# 1501 и 1499 (PR1, PR2) убиваются паникой format.PercentExact (порог должен быть кратен 100), а не граничными
# тестами. Здесь значения, которые проверку PercentExact проходят: их должны убивать TestProfitChangeThreshold и
# TestProfitLossChangeThreshold.
x('порог 16% (константа 1600)', 'const profitNoChangeBps = 1500', 'const profitNoChangeBps = 1600')
x('порог 14% (константа 1400)', 'const profitNoChangeBps = 1500', 'const profitNoChangeBps = 1400')
x('рост/снижение: сравнение на шаг 1 б.п. строже ((порог+1)*прошлая)', 'profitNoChangeBps*prev\n', '(profitNoChangeBps+1)*prev\n')
x('рост/снижение: сравнение на шаг 1 б.п. мягче ((порог-1)*прошлая)', 'profitNoChangeBps*prev\n', '(profitNoChangeBps-1)*prev\n')
x('убыток: сравнение на шаг 1 б.п. строже ((порог+1)*прошлый убыток)', 'profitNoChangeBps*prevAbs\n', '(profitNoChangeBps+1)*prevAbs\n')
x('убыток: сравнение на шаг 1 б.п. мягче ((порог-1)*прошлый убыток)', 'profitNoChangeBps*prevAbs\n', '(profitNoChangeBps-1)*prevAbs\n')


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def check():
    """Только чтение: у каждого мутанта «было» встречается нужное число раз (пары применяются по порядку, как в main)."""
    ok = problems = 0
    cache = {}
    for fname, name, pairs, tests in M:
        num = name.split()[0]
        text = cache.setdefault(fname, io.open(fname, encoding='utf-8').read())
        bad = None
        for pair in pairs:
            want = pair[2] if len(pair) > 2 else 1
            found = text.count(pair[0])
            if found != want:
                bad = (found, want)
                break
            text = text.replace(pair[0], pair[1])
        if bad:
            problems += 1
            print('ШАБЛОН НЕ НАЙДЕН   %s (найден %d раз, ожидалось %d)' % (num, bad[0], bad[1]))
        else:
            ok += 1
            print('OK %s' % num)
    print('OK: %d, проблем: %d' % (ok, problems))
    return 1 if problems else 0


def main():
    if '--check' in sys.argv[1:]:
        sys.exit(check())
    base = run(['go', 'test'] + T_ALL + ['-race', '-count=1', '-timeout', '900s'])
    if base.returncode != 0:
        print('базовые тесты красные: мутации не запускались', flush=True)
        print('\n'.join(l for l in (base.stdout + base.stderr).splitlines() if l.startswith(('--- FAIL', 'FAIL', 'panic'))), flush=True)
        sys.exit(1)
    files = sorted({m[0] for m in M})
    orig = {f: io.open(f, encoding='utf-8').read() for f in files}
    for f in files:
        shutil.copy(f, f + '.orig')
    try:
        for fname, name, pairs, tests in M:
            if len(sys.argv) > 1 and name.split()[0] not in sys.argv[1:]:  # точное совпадение номера: PR1 не берёт PR10
                continue
            text, bad = orig[fname], None
            for pair in pairs:
                old, new = pair[0], pair[1]
                want = pair[2] if len(pair) > 2 else 1
                if text.count(old) != want:
                    bad = 'шаблон найден %d раз (ожидалось %d)' % (text.count(old), want)
                    break
                text = text.replace(old, new)
            if bad:
                print('ШАБЛОН НЕ НАЙДЕН   %s (%s)' % (name, bad), flush=True)
                continue
            io.open(fname, 'w', encoding='utf-8').write(text)
            try:
                vet = run(['go', 'vet', './...'])
                if vet.returncode != 0:
                    why = next((l.strip() for l in (vet.stdout + vet.stderr).splitlines() if '.go:' in l), '')
                    print('НЕ КОМПИЛИРУЕТСЯ   %s: %s' % (name, why), flush=True)
                    continue
                out = run(['go', 'test'] + tests + ['-race', '-count=1', '-timeout', '300s'])
                body = out.stdout + out.stderr
                first = next((l for l in body.splitlines() if l.startswith('--- FAIL') or l.startswith('panic')), '')
                print(('ПОЙМАНА            ' if out.returncode != 0 and first else 'НЕ ПОЙМАНА         ') + name + ': ' + first, flush=True)
            finally:
                io.open(fname, 'w', encoding='utf-8').write(orig[fname])
    finally:
        for f in files:
            shutil.copy(f + '.orig', f)
            os.remove(f + '.orig')
    ok = all(io.open(f, encoding='utf-8').read() == t for f, t in orig.items())
    print('файлы восстановлены' if ok else 'ОШИБКА: файлы отличаются', flush=True)


main()
