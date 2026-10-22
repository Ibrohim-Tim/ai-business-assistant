# -*- coding: utf-8 -*-
# Группа askdatafrom: правдивость «первого дня данных» (data_from) в /ask по расходам.
# Номера DF1…DF110; DF28 («текст ошибки errExpensesPreviousIncomplete другой») не заводился: текст не контракт,
# тест проверяет errors.Is. DF58, DF59, DF62, DF63, DF65 дублируют мутации подписи периода из группы 3a
# (результат тот же, заведены по условию «100 мутантов»; в списке перепрогона можно брать любой из пары):
#   DF58 = N17, DF59 = N16, DF62 = N1, DF63 = N11, DF65 = N2 (шаблоны N — в groups/mutate_3a.py).
# DF102–DF105 — readSnapshot; DF106, DF107 — Expenses и Profit читают вне транзакции (их убивает
# TestExpensesAndProfitQueryOnlyThroughTheTransaction: GORM-callback по Statement.ConnPool).
import io, os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
COV = B + '/internal/insights/coverage.go'
EXP = B + '/internal/insights/expenses.go'
TXT = B + '/internal/insights/expenses_text.go'
DATE = B + '/internal/format/date.go'
SVC = B + '/internal/reports/service.go'
REPX = B + '/internal/reports/expenses.go'
PRO = B + '/internal/reports/profit.go'

T_INSIGHTS = ['./internal/insights']
T_FORMAT = ['./internal/format']
T_REPORTS = ['./internal/reports']

M = []


def d(num, text, f, old, new, tests=None, count=1):
    M.append((f, 'DF%d %s' % (num, text), [(old, new, count)], tests or T_INSIGHTS))


# --- periodCoverage (coverage.go) ---
d(1, 'data_from неизвестна: полное покрытие', COV, 'if dataFrom == nil {\n\t\treturn coverageUnknown', 'if dataFrom == nil {\n\t\treturn coverageFull')
d(2, 'data_from неизвестна: данных не было', COV, 'if dataFrom == nil {\n\t\treturn coverageUnknown', 'if dataFrom == nil {\n\t\treturn coverageNone')
d(3, 'data_from неизвестна: частичное покрытие', COV, 'if dataFrom == nil {\n\t\treturn coverageUnknown', 'if dataFrom == nil {\n\t\treturn coveragePartial')
d(4, 'граница: To == data_from считается «данных не было»', COV, 'period.To.Time().Before(dataFrom.Time())', '!period.To.Time().After(dataFrom.Time())')
d(5, 'граница: From == data_from считается частичным', COV, '!period.From.Time().Before(dataFrom.Time())', 'period.From.Time().After(dataFrom.Time())')
d(6, '«данных не было» возвращает частичное', COV, 'if period.To.Time().Before(dataFrom.Time()) {\n\t\treturn coverageNone', 'if period.To.Time().Before(dataFrom.Time()) {\n\t\treturn coveragePartial')
d(7, 'полное покрытие возвращает частичное', COV, '{\n\t\treturn coverageFull\n\t}', '{\n\t\treturn coveragePartial\n\t}')
d(8, 'частичное покрытие возвращает полное', COV, '\treturn coveragePartial\n}', '\treturn coverageFull\n}')
d(9, 'частичное покрытие возвращает «данных не было»', COV, '\treturn coveragePartial\n}', '\treturn coverageNone\n}')
d(10, '«данных не было» проверяется по From', COV, 'period.To.Time().Before(dataFrom.Time())', 'period.From.Time().Before(dataFrom.Time())')
d(11, 'полное покрытие проверяется по To', COV, '!period.From.Time().Before(dataFrom.Time())', '!period.To.Time().Before(dataFrom.Time())')
d(12, 'проверки None и Full переставлены (ожидается эквивалент: From <= To)', COV,
  'if period.To.Time().Before(dataFrom.Time()) {\n\t\treturn coverageNone\n\t}\n\tif !period.From.Time().Before(dataFrom.Time()) {\n\t\treturn coverageFull\n\t}',
  'if !period.From.Time().Before(dataFrom.Time()) {\n\t\treturn coverageFull\n\t}\n\tif period.To.Time().Before(dataFrom.Time()) {\n\t\treturn coverageNone\n\t}')

# --- sameDataFrom и fetchExpenses ---
d(13, 'data_from между отчётами не сравнивается', EXP, ' && sameDataFrom(cur.DataFrom, p.DataFrom)', '')
d(14, 'sameDataFrom: оба неизвестны считаются разными', EXP, 'return a == b', 'return false')
d(15, 'sameDataFrom: неизвестная и известная считаются одинаковыми', EXP, 'return a == b', 'return true')
d(16, 'sameDataFrom: сравнение дат инвертировано', EXP, 'return a.Time().Equal(b.Time())', 'return !a.Time().Equal(b.Time())')
d(17, 'sameDataFrom: «или» в проверке nil заменено на «и»', EXP, 'if a == nil || b == nil {', 'if a == nil && b == nil {')
d(18, 'data_from отчёта сравнивается сам с собой', EXP, 'sameDataFrom(cur.DataFrom, p.DataFrom)', 'sameDataFrom(cur.DataFrom, cur.DataFrom)')

# --- проверка второго отчёта в askExpenses ---
GUARD = '\tif cur.Period.Partial && (prev == nil || prev.Period == nil || prev.TotalKopecks == nil) {\n\t\treturn Answer{}, errExpensesPreviousIncomplete\n\t}\n'
d(19, 'проверка отчёта за прошлый месяц снята', EXP, GUARD, '')
d(20, 'проверка требует второй отчёт и у целого месяца', EXP, 'if cur.Period.Partial && (prev == nil', 'if (prev == nil')
d(21, 'проверка не смотрит на prev == nil (ожидается эквивалент: недостижимо)', EXP, '(prev == nil || prev.Period == nil || prev.TotalKopecks == nil)', '(prev.Period == nil || prev.TotalKopecks == nil)')
d(22, 'проверка не смотрит на prev.Period', EXP, 'prev == nil || prev.Period == nil || prev.TotalKopecks == nil', 'prev == nil || prev.TotalKopecks == nil')
d(23, 'проверка не смотрит на prev.TotalKopecks', EXP, 'prev == nil || prev.Period == nil || prev.TotalKopecks == nil', 'prev == nil || prev.Period == nil')
d(24, 'в проверке первое «или» заменено на «и»', EXP, 'prev == nil || prev.Period == nil || prev.TotalKopecks == nil', 'prev == nil && prev.Period == nil || prev.TotalKopecks == nil')
d(25, 'проверка только для целого месяца', EXP, 'if cur.Period.Partial && (prev == nil', 'if !cur.Period.Partial && (prev == nil')
d(26, 'вместо errExpensesPreviousIncomplete возвращается errExpensesOutOfSync', EXP, 'return Answer{}, errExpensesPreviousIncomplete', 'return Answer{}, errExpensesOutOfSync')
d(27, 'вместо ошибки пустой ответ без ошибки', EXP, 'return Answer{}, errExpensesPreviousIncomplete', 'return Answer{}, nil')

# --- expensesDataFindings ---
d(29, 'база неполного месяца всегда срез из comparison', EXP, 'if cur.Period.Partial {\n\t\tbase = *prev.Period', 'if false {\n\t\tbase = *prev.Period')
d(30, 'база берётся из второго отчёта только у целого месяца', EXP, 'if cur.Period.Partial {\n\t\tbase = *prev.Period', 'if !cur.Period.Partial {\n\t\tbase = *prev.Period')
d(31, 'ветка «начало данных неизвестно» убрана', EXP,
  '\tif cur.DataFrom == nil {\n\t\treturn []finding{{kind: FindingExpensesDataUnknown, phrase: expensesDataUnknownPhrase()}}, true\n\t}\n', '')
d(32, '«начало данных неизвестно» не останавливает ответ', EXP, 'phrase: expensesDataUnknownPhrase()}}, true', 'phrase: expensesDataUnknownPhrase()}}, false')
d(33, 'ветка «весь период раньше данных» убрана', EXP,
  '\tcase coverageNone:\n\t\treturn []finding{{kind: FindingExpensesNoDataYet, phrase: expensesNoDataYetPhrase(dataFrom)}}, true\n', '')
d(34, 'ветка «период начинается раньше данных» убрана', EXP,
  '\tcase coveragePartial:\n\t\treturn []finding{{kind: FindingExpensesDataFrom, phrase: expensesDataFromPhrase(dataFrom)}}, true\n', '')
d(35, '«весь период раньше данных» отвечает фразой «период начинается раньше»', EXP,
  'phrase: expensesNoDataYetPhrase(dataFrom)}}, true', 'phrase: expensesDataFromPhrase(dataFrom)}}, true')
d(36, 'порядок case None и Partial в switch переставлен (ожидается эквивалент: константы разные)', EXP,
  '\tcase coverageNone:\n\t\treturn []finding{{kind: FindingExpensesNoDataYet, phrase: expensesNoDataYetPhrase(dataFrom)}}, true\n\tcase coveragePartial:\n\t\treturn []finding{{kind: FindingExpensesDataFrom, phrase: expensesDataFromPhrase(dataFrom)}}, true\n',
  '\tcase coveragePartial:\n\t\treturn []finding{{kind: FindingExpensesDataFrom, phrase: expensesDataFromPhrase(dataFrom)}}, true\n\tcase coverageNone:\n\t\treturn []finding{{kind: FindingExpensesNoDataYet, phrase: expensesNoDataYetPhrase(dataFrom)}}, true\n')
M.append((EXP, 'DF37 покрытие базы считается по периоду', [('periodCoverage(base, cur.DataFrom)', 'periodCoverage(*cur.Period, cur.DataFrom)', 1), ('var baseFinding finding', 'var baseFinding finding\n\t_ = base', 1)], T_INSIGHTS))
d(38, 'покрытие периода считается по comparison', EXP, 'periodCoverage(*cur.Period, cur.DataFrom)', 'periodCoverage(cur.Comparison.Period, cur.DataFrom)')
d(39, 'частичная база отвечает фразой «базы не было»', EXP, 'phrase: expensesBaseIncompletePhrase(dataFrom)}', 'phrase: expensesBaseBeforeDataPhrase(dataFrom)}')
d(40, 'при полном покрытии базы ответ останавливается пустым', EXP, 'default:\n\t\treturn nil, false', 'default:\n\t\treturn nil, true')
d(41, 'итог периода не выдаётся перед фразой о базе', EXP,
  'return append([]finding{totalFinding, baseFinding}, otherShareFinding(cur, total)...), true',
  'return append([]finding{totalFinding, baseFinding}[1:], otherShareFinding(cur, total)...), true')
d(42, 'итог периода стоит после фразы о базе', EXP, '[]finding{totalFinding, baseFinding}', '[]finding{baseFinding, totalFinding}')
d(43, 'нулевые расходы подаются итогом, а не «расходов нет»', EXP, 'case total == 0:\n\t\ttotalFinding = finding{kind: FindingExpensesNone', 'case total < 0:\n\t\ttotalFinding = finding{kind: FindingExpensesNone')
d(44, '«расходов нет» всегда в форме целого периода', EXP, 'expensesNonePhrase(cur.Period.Partial)}', 'expensesNonePhrase(false)}')
d(45, '«расходов нет» с инвертированным признаком неполного месяца', EXP, 'expensesNonePhrase(cur.Period.Partial)}', 'expensesNonePhrase(!cur.Period.Partial)}')
d(46, '«Прочее» убрано из ответов о неполной базе', EXP,
  'return append([]finding{totalFinding, baseFinding}, otherShareFinding(cur, total)...), true', 'return []finding{totalFinding, baseFinding}, true')
d(47, '«Прочее» добавлено к ответу «период начинается раньше данных»', EXP,
  'return []finding{{kind: FindingExpensesDataFrom, phrase: expensesDataFromPhrase(dataFrom)}}, true',
  'return append([]finding{{kind: FindingExpensesDataFrom, phrase: expensesDataFromPhrase(dataFrom)}}, otherShareFinding(cur, *cur.TotalKopecks)...), true')
d(48, 'дата в «весь период раньше данных» — начало периода', EXP, 'expensesNoDataYetPhrase(dataFrom)', 'expensesNoDataYetPhrase(cur.Period.From.Time())')
d(49, 'дата в «период начинается раньше» — начало периода', EXP, 'expensesDataFromPhrase(dataFrom)', 'expensesDataFromPhrase(cur.Period.From.Time())')
d(50, 'дата в «база неполна» — начало базы', EXP, 'expensesBaseIncompletePhrase(dataFrom)', 'expensesBaseIncompletePhrase(base.From.Time())')
d(51, 'дата в «базы не было» — начало базы', EXP, 'expensesBaseBeforeDataPhrase(dataFrom)', 'expensesBaseBeforeDataPhrase(base.From.Time())')

# --- сборка ответа и ветка «база пуста» ---
d(52, 'обычные находки строятся при ответе о данных', EXP, 'if !dataGap {\n\t\tfindings = expensesFindings(cur, prev)', 'if dataGap {\n\t\tfindings = expensesFindings(cur, prev)')
d(53, 'пояснения пишутся только при ответе о данных', EXP, 'if !dataGap {\n\t\tanswer.Notes = append', 'if dataGap {\n\t\tanswer.Notes = append')
d(54, 'пояснения пишутся всегда', EXP, 'if !dataGap {\n\t\tanswer.Notes = append', 'if true {\n\t\tanswer.Notes = append')
NOBASE = '\t\tout := []finding{\n\t\t\t{kind: FindingExpensesTotal, phrase: expensesTotalPhrase(*cur.Period, total)},\n\t\t\t{kind: FindingExpensesNoBase, phrase: expensesNoBasePhrase()},\n\t\t}'
d(55, 'база пуста: итог периода не выдаётся', EXP, NOBASE, '\t\tout := []finding{{kind: FindingExpensesNoBase, phrase: expensesNoBasePhrase()}}')
d(56, 'база пуста: итог стоит после фразы о базе', EXP, NOBASE,
  '\t\tout := []finding{\n\t\t\t{kind: FindingExpensesNoBase, phrase: expensesNoBasePhrase()},\n\t\t\t{kind: FindingExpensesTotal, phrase: expensesTotalPhrase(*cur.Period, total)},\n\t\t}')
d(57, 'база пуста: период итога берётся из comparison', EXP, 'expensesTotalPhrase(*cur.Period, total)},\n\t\t\t{kind: FindingExpensesNoBase', 'expensesTotalPhrase(cur.Comparison.Period, total)},\n\t\t\t{kind: FindingExpensesNoBase')

# --- periodLabel (expenses_text.go); DF58, DF59, DF62, DF63, DF65 дублируют N17, N16, N1, N11, N2 группы 3a ---
d(58, 'periodLabel: целый месяц в родительном падеже (= N17)', TXT, 'return format.MonthNominative(from.Month())', 'return format.MonthGenitive(from.Month())')
d(59, 'periodLabel: неполный месяц в именительном падеже (= N16)', TXT, 'format.MonthGenitive(from.Month())', 'format.MonthNominative(from.Month())')
d(60, 'periodLabel: первое число считается диапазоном', TXT, '\tif to.Day() > 1 {\n\t\tdays = ', '\tif to.Day() >= 1 {\n\t\tdays = ')
d(61, 'periodLabel: диапазон только со второго числа', TXT, '\tif to.Day() > 1 {\n\t\tdays = ', '\tif to.Day() > 2 {\n\t\tdays = ')
d(62, 'periodLabel: дефис вместо en dash (= N1)', TXT, '"1\\u2013"', '"1-"')
d(63, 'periodLabel: обычный пробел перед месяцем (= N11)', TXT, 'return days + nbsp + format.MonthGenitive', 'return days + " " + format.MonthGenitive')
d(64, 'periodLabel: флаг Partial перевёрнут', TXT, '\tif !period.Partial {\n\t\treturn format.MonthNominative(from.Month())', '\tif period.Partial {\n\t\treturn format.MonthNominative(from.Month())')
d(65, 'periodLabel: последний день диапазона минус один (= N2)', TXT, 'strconv.Itoa(to.Day())', 'strconv.Itoa(to.Day()-1)')

# --- конструкторы фраз (expenses.go) ---
d(66, 'итог: вид expenses_change', EXP, 'fixedExpensesPhrase(FindingExpensesTotal, "Расходы за {period}', 'fixedExpensesPhrase(FindingExpensesChange, "Расходы за {period}')
d(67, '«начало неизвестно»: вид expenses_none', EXP, 'fixedExpensesPhrase(FindingExpensesDataUnknown,', 'fixedExpensesPhrase(FindingExpensesNone,')
d(68, '«период раньше данных»: вид expenses_data_from', EXP, 'fixedExpensesPhrase(FindingExpensesNoDataYet,', 'fixedExpensesPhrase(FindingExpensesDataFrom,')
d(69, '«период начинается раньше»: вид expenses_no_data_yet', EXP, 'fixedExpensesPhrase(FindingExpensesDataFrom,', 'fixedExpensesPhrase(FindingExpensesNoDataYet,')
d(70, '«база неполна»: вид expenses_base_before_data', EXP, 'fixedExpensesPhrase(FindingExpensesBaseIncomplete,', 'fixedExpensesPhrase(FindingExpensesBaseBeforeData,')
d(71, '«базы не было»: вид expenses_base_incomplete', EXP, 'fixedExpensesPhrase(FindingExpensesBaseBeforeData,', 'fixedExpensesPhrase(FindingExpensesBaseIncomplete,')
d(72, 'итог: «Траты» вместо «Расходы»', EXP, '"Расходы за {period} ', '"Траты за {period} ')
d(73, '«начало неизвестно»: «расходы» вместо «данные»', EXP, 'Неизвестно, с какого дня есть данные', 'Неизвестно, с какого дня есть расходы')
d(74, '«период раньше данных»: нет слова «ещё»', EXP, 'Данных за этот период ещё не было', 'Данных за этот период не было')
d(75, '«период начинается раньше»: «и» вместо «а»', EXP, 'неполные, а сравнить', 'неполные, и сравнить')
d(76, '«база неполна»: «можно» вместо «нельзя»', EXP, 'Сравнить нельзя: данные за прошлый период', 'Сравнить можно: данные за прошлый период')
d(77, '«базы не было»: нет слова «ещё»', EXP, 'данных за прошлый период ещё не было, они начинаются', 'данных за прошлый период не было, они начинаются')
LD = '\n\t\tmap[string]string{"{date}": format.LongDate(dataFrom)}'
d(78, '«период раньше данных»: дата без года', EXP, 'ещё не было: они начинаются с {date}.",' + LD, 'ещё не было: они начинаются с {date}.",\n\t\tmap[string]string{"{date}": format.DayMonth(dataFrom)}')
d(79, '«период начинается раньше»: дата без года', EXP, 'а сравнить их с прошлым периодом нельзя.",' + LD, 'а сравнить их с прошлым периодом нельзя.",\n\t\tmap[string]string{"{date}": format.DayMonth(dataFrom)}')
d(80, '«база неполна»: дата без года', EXP, 'данные за прошлый период начинаются с {date}.",' + LD, 'данные за прошлый период начинаются с {date}.",\n\t\tmap[string]string{"{date}": format.DayMonth(dataFrom)}')
d(81, '«базы не было»: дата без года', EXP, 'ещё не было, они начинаются с {date}.",' + LD, 'ещё не было, они начинаются с {date}.",\n\t\tmap[string]string{"{date}": format.DayMonth(dataFrom)}')
d(82, 'итог: сумма не подставляется', EXP, '"{amount}": format.RublesShort(total)', '"{amount}": format.RublesShort(0)')
d(83, 'итог: дефис вместо тире', EXP, '{period} \\u2014 {amount}', '{period} - {amount}')
d(84, 'итог: период не подставляется', EXP, '"{period}": periodLabel(period)', '"{period}": ""')

# --- format.LongDate ---
d(85, 'LongDate: месяц со сдвигом', DATE, 'monthsGenitive[monthIndex(t.Month())] + nbsp + strconv.Itoa(t.Year())', 'monthsGenitive[(monthIndex(t.Month())+1)%12] + nbsp + strconv.Itoa(t.Year())', T_FORMAT)
d(86, 'LongDate: год плюс один', DATE, 'strconv.Itoa(t.Year()) + nbsp + "года"', 'strconv.Itoa(t.Year()+1) + nbsp + "года"', T_FORMAT)
d(87, 'LongDate: номер месяца вместо дня', DATE, 'return strconv.Itoa(t.Day()) + nbsp + monthsGenitive[monthIndex(t.Month())] + nbsp + strconv.Itoa(t.Year())', 'return strconv.Itoa(int(t.Month())) + nbsp + monthsGenitive[monthIndex(t.Month())] + nbsp + strconv.Itoa(t.Year())', T_FORMAT)
d(88, 'LongDate: обычный пробел после дня', DATE, '(t.Day()) + nbsp + monthsGenitive[monthIndex(t.Month())] + nbsp + strconv.Itoa(t.Year())', '(t.Day()) + " " + monthsGenitive[monthIndex(t.Month())] + nbsp + strconv.Itoa(t.Year())', T_FORMAT)
d(89, 'LongDate: обычный пробел после месяца', DATE, '[monthIndex(t.Month())] + nbsp + strconv.Itoa(t.Year()) + nbsp + "года"', '[monthIndex(t.Month())] + " " + strconv.Itoa(t.Year()) + nbsp + "года"', T_FORMAT)
d(90, 'LongDate: обычный пробел перед «года»', DATE, 'strconv.Itoa(t.Year()) + nbsp + "года"', 'strconv.Itoa(t.Year()) + " " + "года"', T_FORMAT)
d(91, 'LongDate: слово «года» убрано', DATE, ' + nbsp + "года"', '', T_FORMAT)
d(92, 'LongDate: дата пересчитана в UTC', DATE, 'func LongDate(t time.Time) string {\n\treturn ', 'func LongDate(t time.Time) string {\n\tt = t.UTC()\n\treturn ', T_FORMAT)

# --- reports (БД-тесты, медленно) ---
d(93, 'DataFrom: MAX вместо MIN', SVC, 'Select("MIN(date)")', 'Select("MAX(date)")', T_REPORTS)
d(94, 'DataFrom: нет фильтра по клиенту', SVC, '\t\tWhere("client_id = ?", clientID).\n\t\tSelect("MIN(date)")', '\t\tSelect("MIN(date)")', T_REPORTS)
d(95, 'DataFrom: признак «снимков нет» инвертирован', SVC, 'if !earliest.Valid {', 'if earliest.Valid {', T_REPORTS)
d(96, 'DataFrom: дата не обрезается до дня (ожидается эквивалент: колонка date, pgx отдаёт UTC-полночь)', SVC, 'return day(earliest.Time), true, nil', 'return earliest.Time, true, nil', T_REPORTS)
d(97, 'Expenses: data_from не заполняется', REPX, 'if hasDataFrom {\n\t\treport.DataFrom = datePtr(dataFrom)', 'if hasDataFrom && false {\n\t\treport.DataFrom = datePtr(dataFrom)', T_REPORTS)
d(98, 'Expenses: data_from равна as_of', REPX, 'report.DataFrom = datePtr(dataFrom)', 'report.DataFrom = datePtr(asOf); _ = dataFrom', T_REPORTS)
d(99, 'Profit: data_from не заполняется', PRO, 'if hasDataFrom {\n\t\treport.DataFrom = datePtr(dataFrom)', 'if hasDataFrom && false {\n\t\treport.DataFrom = datePtr(dataFrom)', T_REPORTS)
d(100, 'Profit: data_from равна as_of', PRO, 'report.DataFrom = datePtr(dataFrom)', 'report.DataFrom = datePtr(asOf)', T_REPORTS)
d(101, 'Profit: ряд месяцев считается от нулевой даты', PRO, 'MonthsEndingAt(period, asOf, profitSeriesMonths), dataFrom)', 'MonthsEndingAt(period, asOf, profitSeriesMonths), time.Time{})', T_REPORTS)

# --- readSnapshot (reports/service.go) и его использование ---
d(102, 'readSnapshot: уровень изоляции не задан', SVC, '&sql.TxOptions{Isolation: sql.LevelRepeatableRead, ReadOnly: true}', '&sql.TxOptions{ReadOnly: true}', T_REPORTS)
d(103, 'readSnapshot: транзакция не read-only', SVC, 'ReadOnly: true})', 'ReadOnly: false})', T_REPORTS)
d(104, 'readSnapshot: fn работает вне транзакции', SVC, 'out, err = fn(&Service{DB: tx})', 'out, err = fn(s)', T_REPORTS)
d(105, 'readSnapshot: при ошибке возвращается не нулевое значение', SVC, '\t\tvar zero T\n\t\treturn zero, err', '\t\treturn out, err', T_REPORTS)
d(106, 'Expenses читает вне транзакции (через пул, а не tx)', REPX, 'return tx.expenses(ctx, clientID, rawPeriod)', 'return s.expenses(ctx, clientID, rawPeriod)', T_REPORTS)
d(107, 'Profit читает вне транзакции (через пул, а не tx)', PRO, 'return tx.profit(ctx, clientID, rawPeriod)', 'return s.profit(ctx, clientID, rawPeriod)', T_REPORTS)

# --- защита otherShareFinding от нулевого и отрицательного итога (суммы расходов в БД могут быть отрицательными) ---
d(108, '«Прочее»: итог 0 не отсекается (total < 0 вместо total <= 0)', EXP, 'total <= 0 || other == nil', 'total < 0 || other == nil')
d(109, '«Прочее»: отрицательный итог не отсекается (total == 0 вместо total <= 0)', EXP, 'total <= 0 || other == nil', 'total == 0 || other == nil')
d(110, '«Прочее»: защита от итога не больше нуля убрана', EXP, 'total <= 0 || other == nil', 'other == nil')


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def timeout_for(tests):
    return '900s' if './internal/reports' in tests else '300s'


def main():
    base = run(['go', 'test'] + T_FORMAT + T_INSIGHTS + T_REPORTS + ['-race', '-count=1', '-timeout', '900s'])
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
            if len(sys.argv) > 1 and name.split()[0] not in sys.argv[1:]:  # точное совпадение номера: DF1 не берёт DF10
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
                out = run(['go', 'test'] + tests + ['-race', '-count=1', '-timeout', timeout_for(tests)])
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
