# -*- coding: utf-8 -*-
# Группа a2: карточки «Обзор» (category_change, profit_decline) и /ask по расходам при data_from, возвратах (отрицательных
# суммах) и нулях из возвратов. Номера Q1…Q102.
# Q6, Q9, Q56 (итог <= 0 -> == 0), Q24 (nil вместо пустой карты), Q29 (первая часть проверки прошлого года), Q50 (охрана
# DataFrom == nil в ProfitDecline) — кандидаты в эквиваленты: доказательства в equivalents.md (после прогона).
# Q1, Q45, Q46, Q90, Q102 были бы выжившими без тестов S1 (TestCategoryChangeUnknownDataFromIsCheckedBeforeKeys),
# S2 (TestMonthCoverageValues), S3 (N8) и N9 (подтест TestAskExpensesNegativeAmounts); Q55 и Q93 убивают, по
# предположению, существующие тесты: определит прогон.
# Режим `python3 groups/mutate_a2.py --planned [Qn ...]`: каждого мутанта из PLANNED прогоняет только против его ПЛАНОВОГО
# теста (go test -run), печатает «плановый тест падает: да/нет»; сначала контроль без мутанта. Файлы подменяются и
# восстанавливаются как в основном режиме; продуктовые файлы после прогона равны исходным.
# Режим `python3 groups/mutate_a2.py --check`: только чтение, проверяет число вхождений «было» у каждого мутанта
# (без go test, без .orig, без записи в репозиторий) и печатает «OK Qn» или «ШАБЛОН НЕ НАЙДЕН Qn (...)».
# ⚠ Мутанты, которым нужна вторая пара «было/стало», чтобы собраться (иначе «declared and not used»):
#   Q12 и Q19 (`&& false` вместо `if false`), Q66 и Q72 (`_ = periodNegative`, `_ = baseNegative`), Q82 (`_ = baseCats`).
#   Отдельного шага перекомпиляции нет: раннер после подстановки делает `go vet ./...` для каждого мутанта и печатает
#   «НЕ КОМПИЛИРУЕТСЯ», если не собралось.
import io, os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
CAT = B + '/internal/insights/category.go'
COV = B + '/internal/insights/coverage.go'
PRO = B + '/internal/insights/profit.go'
EXP = B + '/internal/insights/expenses.go'
ASK = B + '/internal/insights/ask.go'

T_INSIGHTS = ['./internal/insights']
T_ROUTER = ['./internal/router']

M = []


def q(num, text, f, old, new, count=1, tests=None):
    M.append((f, 'Q%d %s' % (num, text), [(old, new, count)], tests or T_INSIGHTS))


def qq(num, text, f, pairs, tests=None):
    """Несколько пар «было/стало» в одном файле (для мутантов, которым нужна вторая правка, чтобы собраться)."""
    M.append((f, 'Q%d %s' % (num, text), [tuple(p) for p in pairs], tests or T_INSIGHTS))


# --- category.go: согласованность data_from, знаки, покрытие базы ---
PREV_SAME = 'if !sameDataFrom(prevMonth.DataFrom, cur.DataFrom) {'
q(1, 'охрана DataFrom == nil снята (S1: паника на чужом prevMonth)', CAT, 'cur.Comparison == nil || cur.DataFrom == nil {', 'cur.Comparison == nil {')
q(2, 'prevMonth: data_from не сверяется', CAT, PREV_SAME, 'if false {')
q(3, 'prevMonth: data_from сверяется сам с собой', CAT, PREV_SAME, 'if !sameDataFrom(prevMonth.DataFrom, prevMonth.DataFrom) {')
q(4, 'prevMonth: сверка инвертирована', CAT, PREV_SAME, 'if sameDataFrom(prevMonth.DataFrom, cur.DataFrom) {')
q(5, 'итог prevMonth равный нулю считается базой', CAT, '*prevMonth.TotalKopecks <= 0', '*prevMonth.TotalKopecks < 0')
q(6, 'итог prevMonth: <= 0 -> == 0 (ожидается эквивалент: итог = сумма статей, отрицательная ловится ниже)', CAT, '*prevMonth.TotalKopecks <= 0', '*prevMonth.TotalKopecks == 0')
q(7, 'итог базы целого месяца равный нулю считается базой', CAT, 'cur.Comparison.TotalKopecks <= 0', 'cur.Comparison.TotalKopecks < 0')
q(8, 'нулевой итог целого месяца считается оцениваемым', CAT, '*cur.TotalKopecks <= 0 {', '*cur.TotalKopecks < 0 {')
q(9, 'итог базы целого месяца: <= 0 -> == 0 (ожидается эквивалент)', CAT, 'cur.Comparison.TotalKopecks <= 0', 'cur.Comparison.TotalKopecks == 0')
q(56, 'итог целого месяца: <= 0 -> == 0 (ожидается эквивалент)', CAT, '*cur.TotalKopecks <= 0 {', '*cur.TotalKopecks == 0 {')
q(10, 'покрытие базы неполного месяца считается по текущему ключу', CAT, 'baseKey = prevMonth.Period.Key', 'baseKey = cur.Period.Key')
q(11, 'покрытие базы целого месяца считается по текущему ключу', CAT, 'baseKey = cur.Comparison.Period.Key', 'baseKey = cur.Period.Key')
COVER = 'if monthCoverage(baseKey, cur.DataFrom) != coverageFull {'
q(12, '⚠ покрытие базы не проверяется', CAT, COVER, 'if monthCoverage(baseKey, cur.DataFrom) != coverageFull && false {')
q(13, 'покрытие базы: пропускается частичное', CAT, COVER, 'if monthCoverage(baseKey, cur.DataFrom) == coverageNone {')
q(14, 'покрытие базы: пропускается «данных не было»', CAT, COVER, 'if monthCoverage(baseKey, cur.DataFrom) == coveragePartial {')
q(15, 'покрытие базы: отсекается только неизвестное', CAT, COVER, 'if monthCoverage(baseKey, cur.DataFrom) == coverageUnknown {')
q(16, 'покрытие базы считается без data_from', CAT, 'monthCoverage(baseKey, cur.DataFrom)', 'monthCoverage(baseKey, nil)')
BASE_LOOP = 'for _, v := range base {\n\t\tif v < 0 {'
q(17, 'нулевая база статьи отсекает правило', CAT, BASE_LOOP, 'for _, v := range base {\n\t\tif v <= 0 {')
q(18, 'отрицательная база статьи пропускается, а не отсекает правило', CAT, BASE_LOOP + '\n\t\t\treturn Result{}', 'for _, v := range base {\n\t\tif v < 0 {\n\t\t\tcontinue')
q(19, '⚠ отрицательная база статьи не проверяется', CAT, BASE_LOOP, 'for _, v := range base {\n\t\tif v < 0 && false {')
CUR_NEG = 'if c.AmountKopecks < 0 {'
q(20, 'отрицательная статья периода не проверяется', CAT, CUR_NEG, 'if c.AmountKopecks < 0 && false {')
q(21, 'нулевая статья периода отсекает правило', CAT, CUR_NEG, 'if c.AmountKopecks <= 0 {')
q(22, 'отрицательная статья периода пропускается, а не отсекает правило', CAT, CUR_NEG + '\n\t\t\treturn Result{}', 'if c.AmountKopecks < 0 {\n\t\t\tcontinue')

# --- category.go: yearAgo ---
q(23, 'yearAgo без периода не отсекается (разыменование nil)', CAT, 'if yearAgo.Period == nil {', 'if false {')
q(24, 'yearAgo без периода: пустая карта вместо nil (ожидается эквивалент)', CAT, 'return nil // периода нет', 'return map[string]int{} // периода нет')
YA_SAME = 'if !sameDataFrom(yearAgo.DataFrom, cur.DataFrom) {'
q(26, 'yearAgo: data_from не сверяется', CAT, YA_SAME, 'if false {')
q(27, 'yearAgo: data_from сверяется сам с собой', CAT, YA_SAME, 'if !sameDataFrom(yearAgo.DataFrom, yearAgo.DataFrom) {')
q(28, 'yearAgo: сверка инвертирована', CAT, YA_SAME, 'if sameDataFrom(yearAgo.DataFrom, cur.DataFrom) {')
YA_COV1 = 'monthCoverage(yearAgo.Period.Key, cur.DataFrom) != coverageFull ||\n\t\t'
YA_COV2 = 'monthCoverage(yearAgo.Comparison.Period.Key, cur.DataFrom) != coverageFull {'
q(29, 'yearAgo: покрытие самого месяца не проверяется (ожидается эквивалент: монотонность покрытия)', CAT, YA_COV1 + YA_COV2, YA_COV2)
q(30, 'yearAgo: покрытие базы его изменения не проверяется', CAT, YA_COV1 + YA_COV2, 'monthCoverage(yearAgo.Period.Key, cur.DataFrom) != coverageFull {')
q(31, 'yearAgo: база его изменения берётся по ключу самого месяца', CAT, 'monthCoverage(yearAgo.Comparison.Period.Key', 'monthCoverage(yearAgo.Period.Key')
q(32, 'yearAgo: покрытие требует обеих проверок разом, не одной', CAT, 'coverageFull ||\n\t\tmonthCoverage(yearAgo.Comparison', 'coverageFull &&\n\t\tmonthCoverage(yearAgo.Comparison')
YA_NEG = 'if c.AmountKopecks < 0 || c.PreviousAmountKopecks < 0 {'
q(33, 'yearAgo: отрицательная статья месяца не проверяется', CAT, YA_NEG, 'if c.PreviousAmountKopecks < 0 {')
q(34, 'yearAgo: отрицательная статья базы не проверяется', CAT, YA_NEG, 'if c.AmountKopecks < 0 {')
q(35, 'yearAgo: отрицательная статья пропускается, а не отсекает отчёт', CAT, 'return nil // возврат: процент прошлого года', 'continue // возврат: процент прошлого года')
q(36, 'yearAgo: отсекается только при отрицательных обеих суммах', CAT, 'c.AmountKopecks < 0 || c.PreviousAmountKopecks < 0', 'c.AmountKopecks < 0 && c.PreviousAmountKopecks < 0')

# --- coverage.go: monthCoverage ---
ERR = 'if err != nil {\n\t\treturn coverageUnknown'
q(40, 'monthCoverage: условие разбора ключа инвертировано', COV, 'if err != nil {', 'if err == nil {')
q(41, 'monthCoverage: нечитаемый ключ даёт полное покрытие', COV, ERR, 'if err != nil {\n\t\treturn coverageFull')
q(42, 'monthCoverage: нечитаемый ключ даёт «данных не было»', COV, ERR, 'if err != nil {\n\t\treturn coverageNone')
q(43, 'monthCoverage: нечитаемый ключ даёт частичное покрытие', COV, ERR, 'if err != nil {\n\t\treturn coveragePartial')
q(44, 'monthCoverage: конец месяца за день до начала', COV, 't.AddDate(0, 1, -1)', 't.AddDate(0, 0, -1)')
q(45, 'monthCoverage: конец месяца = первое число следующего (S2: различимо только none/partial)', COV, 't.AddDate(0, 1, -1)', 't.AddDate(0, 1, 0)')
q(46, 'monthCoverage: конец месяца на месяц дальше (S2: различимо только none/partial)', COV, 't.AddDate(0, 1, -1)', 't.AddDate(0, 2, -1)')
q(47, 'monthCoverage: начало месяца — 2-е число', COV, 'From: reports.Date(t),', 'From: reports.Date(t.AddDate(0, 0, 1)),')
q(48, 'monthCoverage: формат ключа без ведущего нуля', COV, 'time.Parse("2006-01", key)', 'time.Parse("2006-1", key)')

# --- profit.go ---
q(50, 'ProfitDecline: охрана DataFrom == nil снята (ожидается эквивалент: monthCoverage(nil) != full)', PRO, 'if r.AsOf == nil || r.DataFrom == nil {', 'if r.AsOf == nil {')
PCOV = 'if m.ProfitKopecks == nil || monthCoverage(m.Key, r.DataFrom) != coverageFull {'
q(51, 'ряд прибыли: отсекается только неизвестное покрытие', PRO, PCOV, 'if m.ProfitKopecks == nil || monthCoverage(m.Key, r.DataFrom) == coverageUnknown {')
q(52, 'ряд прибыли: отсекается только «данных не было»', PRO, PCOV, 'if m.ProfitKopecks == nil || monthCoverage(m.Key, r.DataFrom) == coverageNone {')
q(53, 'ряд прибыли: отсекается только частичное покрытие', PRO, PCOV, 'if m.ProfitKopecks == nil || monthCoverage(m.Key, r.DataFrom) == coveragePartial {')
q(54, 'ряд прибыли: покрытие месяца не проверяется', PRO, PCOV, 'if m.ProfitKopecks == nil {')
q(55, 'ряд прибыли: «нет прибыли» и «нет покрытия» через И', PRO, PCOV, 'if m.ProfitKopecks == nil && monthCoverage(m.Key, r.DataFrom) != coverageFull {')
q(57, 'ряд прибыли: покрытие считается без data_from', PRO, PCOV, 'if m.ProfitKopecks == nil || monthCoverage(m.Key, nil) != coverageFull {')

# --- expenses.go: ветки данных (4)–(5), строка с total < 0 / total == 0 && hasNegative ---
DATA_CASE = 'case total < 0, total == 0 && hasNegative(cur.Categories, false):'
q(60, 'ветки данных: отрицательный итог не несравним', EXP, DATA_CASE, 'case total == 0 && hasNegative(cur.Categories, false):')
q(61, 'ветки данных: любая отрицательная статья делает итог несравнимым', EXP, DATA_CASE, 'case total < 0, hasNegative(cur.Categories, false):')
q(62, 'ветки данных: нуль с возвратом ищется в прошлых суммах', EXP, DATA_CASE, 'case total < 0, total == 0 && hasNegative(cur.Categories, true):')
q(63, 'ветки данных: любой нуль несравним', EXP, DATA_CASE, 'case total <= 0, total == 0 && hasNegative(cur.Categories, false):')
q(99, 'ветки данных: нуль с возвратом не проверяется', EXP, DATA_CASE, 'case total < 0, total == 0 && false:')

# --- expenses.go: expensesFindings, развилка по знаку ---
FIND_CASE = 'case total < 0, total == 0 && periodNegative, total == 0 && base < 0:'
q(65, 'отрицательный итог периода не несравним', EXP, FIND_CASE, 'case total == 0 && periodNegative, total == 0 && base < 0:')
qq(66, '⚠ нуль с возвратом в периоде не несравним', EXP, [
    (FIND_CASE, 'case total < 0, total == 0 && base < 0:'),
    ('periodNegative := hasNegative(cur.Categories, false)', 'periodNegative := hasNegative(cur.Categories, false)\n\t_ = periodNegative')])
q(67, 'нулевой итог при отрицательной базе не несравним', EXP, FIND_CASE, 'case total < 0, total == 0 && periodNegative:')
q(68, 'любая отрицательная статья периода делает итог несравнимым', EXP, FIND_CASE, 'case total < 0, total == 0 || periodNegative, total == 0 && base < 0:')
q(69, 'нулевой итог периода всегда несравним', EXP, FIND_CASE, 'case total <= 0, total == 0 && periodNegative, total == 0 && base < 0:')
q(70, 'нулевой итог при нулевой базе несравним', EXP, FIND_CASE, 'case total < 0, total == 0 && periodNegative, total == 0 && base <= 0:')
BASE_CASE = 'case base < 0, base == 0 && baseNegative:'
q(71, 'отрицательная база не несравнима', EXP, BASE_CASE, 'case base == 0 && baseNegative:')
qq(72, '⚠ нулевая база с возвратом не несравнима', EXP, [
    (BASE_CASE, 'case base < 0:'),
    ('baseNegative := hasNegative(baseCats, !partial)', 'baseNegative := hasNegative(baseCats, !partial)\n\t_ = baseNegative')])
q(73, 'любая отрицательная статья базы делает базу несравнимой', EXP, BASE_CASE, 'case base < 0, base == 0 || baseNegative:')
q(74, 'нулевая база всегда несравнима', EXP, BASE_CASE, 'case base <= 0, base == 0 && baseNegative:')
qq(75, 'PercentExact: обе защиты знака сняты (возвращает панику format в ячейке «минус/минус»)', EXP, [
    (FIND_CASE, 'case total == 0 && periodNegative, total == 0 && base < 0:'),
    (BASE_CASE, 'case base == 0 && baseNegative:')])

# --- expenses.go: набор статей базы ---
q(76, 'partial && prev == nil: статьи базы = статьи периода', EXP, '\t\tbaseCats = nil // отчёта за прошлый месяц нет: набор статей базы пуст\n', '')
q(77, 'статьи базы берутся при prev == nil', EXP, 'if prev != nil {\n\t\t\tbaseCats = prev.Categories', 'if prev == nil {\n\t\t\tbaseCats = prev.Categories')
q(78, 'статьи базы: неполный месяц и целый поменялись местами', EXP, 'baseCats := cur.Categories\n\tif partial {', 'baseCats := cur.Categories\n\tif !partial {')
q(79, 'знак статей базы: суммы периода вместо прошлых и наоборот', EXP, 'hasNegative(baseCats, !partial)', 'hasNegative(baseCats, partial)')
q(80, 'знак статей базы: всегда суммы самого отчёта', EXP, 'hasNegative(baseCats, !partial)', 'hasNegative(baseCats, false)')
q(81, 'знак статей периода ищется в прошлых суммах', EXP, 'periodNegative := hasNegative(cur.Categories, false)', 'periodNegative := hasNegative(cur.Categories, true)')
qq(82, '⚠ знак базы берётся из периода', EXP, [
    ('baseNegative := hasNegative(baseCats, !partial)', 'baseNegative := periodNegative\n\t_ = baseCats')])
HN = 'if v < 0 {\n\t\t\treturn true'
q(83, 'hasNegative: нуль считается отрицательным', EXP, HN, 'if v <= 0 {\n\t\t\treturn true')
q(84, 'hasNegative: суммы выбираются наоборот', EXP, 'if previous {', 'if !previous {')
q(85, 'hasNegative: отрицательное не находится', EXP, HN, 'if v < 0 {\n\t\t\treturn false')

# --- expenses.go: «статьи не сравнивались» ---
UNASSESSED_TOTAL = 'if len(out) == 0 {\n\t\t\tout = append(out, finding{kind: FindingExpensesTotal, phrase: expensesTotalPhrase(*cur.Period, total)})'
q(86, '«не оценено» понимается наоборот', EXP, 'if !res.Evaluated {', 'if res.Evaluated {')
q(87, '«не оценено» не обрабатывается', EXP, 'if !res.Evaluated {', 'if false {')
q(88, '«не оценено»: итог периода не добавляется', EXP, UNASSESSED_TOTAL, 'if false {\n\t\t\tout = append(out, finding{kind: FindingExpensesTotal, phrase: expensesTotalPhrase(*cur.Period, total)})')
q(100, '«не оценено»: итог периода с пустой фразой', EXP, UNASSESSED_TOTAL, 'if len(out) == 0 {\n\t\t\tout = append(out, finding{kind: FindingExpensesTotal, phrase: Phrase{}})')
q(89, '«не оценено»: фраза «статьи не сравнивались» не добавляется', EXP,
  '\t\tout = append(out, finding{kind: FindingExpensesCategoriesUnassessed, phrase: expensesCategoriesUnassessedPhrase()})\n', '')
q(90, '«не оценено»: «Прочее» не добавляется (S3)', EXP,
  'expensesCategoriesUnassessedPhrase()})\n\t\treturn append(out, otherShareFinding(cur, total)...)', 'expensesCategoriesUnassessedPhrase()})\n\t\treturn out')

# --- expenses.go: ветка отрицательной базы ---
BASE_OUT = 'out := []finding{{kind: FindingExpensesTotal, phrase: expensesTotalPhrase(*cur.Period, total)}, notComparable}'
q(101, 'ветка несравнимой базы: итог периода не выдаётся', EXP, BASE_OUT, 'out := []finding{notComparable}')
q(102, 'ветка несравнимой базы: «Прочее» не добавляется (ожидается выживший: нет теста)', EXP,
  ', notComparable}\n\t\treturn append(out, otherShareFinding(cur, total)...)', ', notComparable}\n\t\treturn out')

# --- expenses.go: «Прочее» при отрицательных статьях ---
q(91, 'otherShare: отрицательная статья не проверяется', EXP, 'if c.AmountKopecks < 0 {\n\t\t\treturn nil', 'if c.AmountKopecks < 0 && false {\n\t\t\treturn nil')
q(92, 'otherShare: отрицательная статья пропускается, а не отсекает находку', EXP, 'return nil // возврат: доля', 'continue // возврат: доля')
q(93, 'otherShare: нулевая статья отсекает находку', EXP, 'if c.AmountKopecks < 0 {\n\t\t\treturn nil', 'if c.AmountKopecks <= 0 {\n\t\t\treturn nil')

# --- ask.go и фразы ---
q(94, 'вид expenses_not_comparable другой', ASK, '"expenses_not_comparable"', '"expenses_not_comparable_x"')
q(95, 'вид expenses_categories_unassessed другой', ASK, '"expenses_categories_unassessed"', '"expenses_categories_unassessed_x"')
q(96, 'фраза «нельзя» -> «можно»', EXP, 'Сравнить расходы с прошлым периодом нельзя:', 'Сравнить расходы с прошлым периодом можно:')
q(97, 'фраза «не проводилось» -> «проводилось»', EXP, 'сравнение не проводилось.', 'сравнение проводилось.')
q(98, 'конструктор фразы с видом другой находки', EXP, 'fixedExpensesPhrase(FindingExpensesNotComparable,', 'fixedExpensesPhrase(FindingExpensesNone,')


# Плановые тесты из таблицы плана группы: мутант -> [(пакет, тест или тест/подтест)]. Подтест роутера: «Тест/K6a».
I, R = './internal/insights', './internal/router'
SCEN = 'TestDailyInsight_DataFromScenarios'
PLANNED = {
    'Q4': [(I, 'TestCategoryChangeDataFromMustMatchPrevMonth'), (I, 'TestCategoryChangeBaseCoverageBoundaries')],
    'Q5': [(I, 'TestCategoryChangeSignGrid'), (R, SCEN + '/K6a')],
    'Q7': [(I, 'TestCategoryChangeSignGrid')],
    'Q8': [(I, 'TestCategoryChangeSignGrid')],
    'Q10': [(I, 'TestCategoryChangeBaseCoverageBoundaries')],
    'Q11': [(I, 'TestCategoryChangeBaseCoverageBoundaries')],
    'Q12': [(I, 'TestCategoryChangeBaseCoverageBoundaries'), (R, SCEN + '/K4')],
    'Q13': [(I, 'TestCategoryChangeBaseCoverageBoundaries')],
    'Q14': [(I, 'TestCategoryChangeBaseCoverageBoundaries')],
    'Q16': [(I, 'TestCategoryChangeBaseCoverageBoundaries')],
    'Q17': [(I, 'TestCategoryChangeBoundariesCompleteMonth')],
    'Q18': [(I, 'TestCategoryChangeSignGrid'), (R, SCEN + '/K7a')],
    'Q19': [(I, 'TestCategoryChangeSignGrid'), (R, SCEN + '/K7a')],
    'Q20': [(I, 'TestCategoryChangeSignGrid'), (R, SCEN + '/K7c')],
    'Q21': [(I, 'TestCategoryChangeSignGrid'), (I, 'TestCategoryChangeBoundariesCompleteMonth'), (I, 'TestCategoryChangeFacts')],
    'Q22': [(I, 'TestCategoryChangeSignGrid'), (R, SCEN + '/K7c')],
    'Q28': [(I, 'TestCategoryChangeYearAgoDataFromMustMatch')],
    'Q30': [(I, 'TestCategoryChangeYearAgoCountsOnlyWhenFullyCovered')],
    'Q31': [(I, 'TestCategoryChangeYearAgoCountsOnlyWhenFullyCovered')],
    'Q32': [(I, 'TestCategoryChangeYearAgoCountsOnlyWhenFullyCovered')],
    'Q40': [(I, 'TestMonthCoverageBadKeysAreUnknown')],
    'Q44': [(I, 'TestCategoryChangeBaseCoverageBoundaries')],
    'Q47': [(I, 'TestCategoryChangeBaseCoverageBoundaries')],
    'Q57': [(I, 'TestProfitDeclineMonthCoverageBoundaries')],
}


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def run_regex(test):
    return '/'.join('^%s$' % part for part in test.split('/'))


def run_planned(pkg, test):
    """-> (упал ли тест, первая строка FAIL/panic). go test -run только с этим тестом."""
    out = run(['go', 'test', pkg, '-run', run_regex(test), '-race', '-count=1', '-timeout', '300s'])
    body = out.stdout + out.stderr
    first = next((l for l in body.splitlines() if l.startswith('--- FAIL') or l.startswith('panic')), '')
    return out.returncode != 0 and bool(first), first


def planned():
    wanted = [a for a in sys.argv[1:] if not a.startswith('--')]
    nums = [n for n in PLANNED if not wanted or n in wanted]
    files = sorted({m[0] for m in M})
    orig = {f: io.open(f, encoding='utf-8').read() for f in files}
    # Контроль на неизменённом коде: каждый плановый тест, выбранный по -run, должен быть зелёным (и найден).
    for pkg, test in sorted({pt for n in nums for pt in PLANNED[n]}):
        out = run(['go', 'test', pkg, '-run', run_regex(test), '-race', '-count=1', '-timeout', '300s', '-v'])
        body = out.stdout + out.stderr
        ran = ('--- PASS: ' + test + ' (') in body  # для «Родитель/Подтест» нужна строка именно подтеста
        if out.returncode != 0 or not ran:
            print('КОНТРОЛЬ КРАСНЫЙ ИЛИ ТЕСТ НЕ НАЙДЕН: %s %s (выход %d)' % (pkg, test, out.returncode), flush=True)
            sys.exit(1)
        print('контроль без мутанта: зелёный  %s %s' % (pkg, test), flush=True)
    for f in files:
        shutil.copy(f, f + '.orig')
    try:
        for fname, name, pairs, tests in M:
            num = name.split()[0]
            if num not in nums:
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
                print('ШАБЛОН НЕ НАЙДЕН   %s (%s)' % (num, bad), flush=True)
                continue
            io.open(fname, 'w', encoding='utf-8').write(text)
            try:
                vet = run(['go', 'vet', './...'])
                if vet.returncode != 0:
                    print('НЕ КОМПИЛИРУЕТСЯ   %s' % num, flush=True)
                    continue
                for pkg, test in PLANNED[num]:
                    failed, first = run_planned(pkg, test)
                    print('%-5s %-12s %-70s плановый тест падает: %s %s' % (num, pkg.split('/')[-1], test, 'да' if failed else 'нет', first), flush=True)
            finally:
                io.open(fname, 'w', encoding='utf-8').write(orig[fname])
    finally:
        for f in files:
            shutil.copy(f + '.orig', f)
            os.remove(f + '.orig')
    ok = all(io.open(f, encoding='utf-8').read() == t for f, t in orig.items())
    print('файлы восстановлены' if ok else 'ОШИБКА: файлы отличаются', flush=True)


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
    if '--planned' in sys.argv[1:]:
        planned()
        return
    base = run(['go', 'test'] + T_INSIGHTS + T_ROUTER + ['-race', '-count=1', '-timeout', '900s'])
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
            if len(sys.argv) > 1 and name.split()[0] not in sys.argv[1:]:  # точное совпадение номера: Q1 не берёт Q10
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
