# -*- coding: utf-8 -*-
import io, os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
EXP = B + '/internal/insights/expenses.go'
ASK = B + '/internal/insights/ask.go'
NUMBER = B + '/internal/format/number.go'
T_INSIGHTS = ['./internal/insights']
T_FORMAT = ['./internal/format']

M = []


def x(name, old, new, count=1, f=None, tests=None):
    M.append((f or EXP, name, [(old, new, count)], tests or T_INSIGHTS))


# --- PercentExact: признак «сработало» ---
x('F1 fired не расширяет окно', '(mag > int64(thresholdBps) || fired) &&', '(mag > int64(thresholdBps)) &&', f=NUMBER, tests=T_FORMAT)
x('F2 окно только при fired', '(mag > int64(thresholdBps) || fired) &&', '(fired) &&', f=NUMBER, tests=T_FORMAT)
x('F3 fired инвертирован в окне', '(mag > int64(thresholdBps) || fired) &&', '(mag > int64(thresholdBps) || !fired) &&', f=NUMBER, tests=T_FORMAT)
x('F4 паника fired ниже порога снята', 'if fired && mag < int64(thresholdBps) {', 'if false && fired && mag < int64(thresholdBps) {', f=NUMBER, tests=T_FORMAT)
x('F5 паника fired нестрогая', 'if fired && mag < int64(thresholdBps) {', 'if fired && mag <= int64(thresholdBps) {', f=NUMBER, tests=T_FORMAT)
x('F6 паника без fired', 'if fired && mag < int64(thresholdBps) {', 'if mag < int64(thresholdBps) {', f=NUMBER, tests=T_FORMAT)

# --- константы и тексты ---
x('C1 порог «Прочего» 2001', 'const expensesOtherShareBps = 2000', 'const expensesOtherShareBps = 2001')
x('C2 порог «Прочего» 1999', 'const expensesOtherShareBps = 2000', 'const expensesOtherShareBps = 1999')
x('C3 текст «нет данных» другой', 'const expensesNoData = "Данных пока нет: синхронизация ещё не прошла."', 'const expensesNoData = "Данных пока нет."')
x('C4 оговорка про сезонность другая', 'const expensesSeasonNote = "Сезонные колебания не учитываются."', 'const expensesSeasonNote = "Сезонность не учитывается."')
x('C5 «Разное» не считается прочим', ', "разное": true', '')
x('C6 «Прочие расходы» не считаются прочим', '"прочие расходы": true, ', '')
x('C7 «Прочее» не считается прочим', '"прочее": true, ', '')

# --- сбор отчётов ---
x('G1 повтора при расхождении as_of нет', 'attempt < 2', 'attempt < 1')
x('G2 повторов два', 'attempt < 2', 'attempt < 3')
x('G3 неполный месяц не запрашивает прошлый', '!cur.Period.Partial {\n\t\t\treturn cur, nil, nil', 'true {\n\t\t\treturn cur, nil, nil')
x('G4 целый месяц запрашивает прошлый', '|| !cur.Period.Partial {', '|| cur.Period.Partial {')
x('G5 as_of сравнивается на неравенство', 'cur.AsOf.Time().Equal(p.AsOf.Time())', '!cur.AsOf.Time().Equal(p.AsOf.Time())')
x('G6 прошлый месяц берётся по ключу текущего', 'cur.Comparison.Period.Key)', 'cur.Period.Key)')
x('G7 расхождение as_of не ошибка', 'return cur, nil, errExpensesOutOfSync', 'return cur, nil, nil')
x('G8 ошибка отчёта за прошлый месяц игнорируется', '\t\tp, err := src.Expenses(ctx, clientID, cur.Comparison.Period.Key)\n\t\tif err != nil {\n\t\t\treturn cur, nil, err\n\t\t}', '\t\tp, _ := src.Expenses(ctx, clientID, cur.Comparison.Period.Key)')
x('G9 ошибка первого отчёта игнорируется', '\t\tif cur, err = src.Expenses(ctx, clientID, period); err != nil {\n\t\t\treturn cur, nil, err\n\t\t}', '\t\tcur, err = src.Expenses(ctx, clientID, period)')

# --- ответ ---
x('A1 «нет данных» при известном as_of', 'if cur.AsOf == nil {\n\t\tanswer.Status', 'if cur.AsOf != nil {\n\t\tanswer.Status')
x('A2 as_of не отдаётся', 'answer.Status, answer.AsOf = AnswerOK, cur.AsOf', 'answer.Status = AnswerOK')
x('A3 предел находок на единицу меньше', 'findings = findings[:maxFindings]', 'findings = findings[:maxFindings-1]')
x('A4 предел находок не применяется', '\tif len(findings) > maxFindings {\n\t\tfindings = findings[:maxFindings]\n\t}\n\n\tif !dataGap {', '\n\tif !dataGap {')
x('A5 оговорка про сезонность не пишется', 'periodNote(*cur.Period, cur.Comparison.Period), expensesSeasonNote)', 'periodNote(*cur.Period, cur.Comparison.Period))')
x('A6 период в notes не пишется', 'append(answer.Notes, periodNote(*cur.Period, cur.Comparison.Period), expensesSeasonNote)', 'append(answer.Notes, expensesSeasonNote)')
x('A7 порядок notes: сезонность раньше периода', 'periodNote(*cur.Period, cur.Comparison.Period), expensesSeasonNote)', 'expensesSeasonNote, periodNote(*cur.Period, cur.Comparison.Period))')
x('A8 оговорка об усечении по каждой статье', '\t\t\tanswer.Notes = append(answer.Notes, fmt.Sprintf("Название статьи сокращено до %d знаков.", categoryNameRunes))\n\t\t\tbreak', '\t\t\tanswer.Notes = append(answer.Notes, fmt.Sprintf("Название статьи сокращено до %d знаков.", categoryNameRunes))')
M.append((EXP, 'A9 оговорка об усечении всегда', [('for _, f := range findings {\n\t\tif f.trunc {', 'for range findings {\n\t\tif true {', 1)], T_INSIGHTS))
M.append((EXP, 'A10 оговорка об усечении никогда', [('for _, f := range findings {\n\t\tif f.trunc {', 'for range findings {\n\t\tif false {', 1)], T_INSIGHTS))
x('A11 оговорка с другим пределом', 'Название статьи сокращено до %d знаков.", categoryNameRunes', 'Название статьи сокращено до %d знаков.", categoryNameRunes+1')
x('A12 пустой список находок не ошибка', 'if len(findings) == 0 {\n\t\treturn Answer{}, errors.New', 'if len(findings) < 0 {\n\t\treturn Answer{}, errors.New')
x('A13 ответ без сравнения не ошибка', 'cur.Period == nil || cur.Comparison == nil || cur.TotalKopecks == nil', 'cur.Period == nil')
x('A14 ошибка отчёта проглочена', '\tcur, prev, err := fetchExpenses(ctx, src, clientID, period)\n\tif err != nil {\n\t\treturn Answer{}, err\n\t}', '\tcur, prev, _ := fetchExpenses(ctx, src, clientID, period)')
x('A15 источник ответа: модель по умолчанию', 'Report: ReportExpenses, Source: SourceTemplate,', 'Report: ReportExpenses, Source: SourceLLM,')

# --- приоритеты находок ---
x('P1 пустой неполный месяц считается целым', 'case total == 0 && partial:', 'case total == 0 && !partial:')
x('P2 «нет расходов» требует только нулевой базы или итога', 'case total == 0 && base == 0:', 'case total == 0 || base == 0:')
x('P3 нулевой итог с базой: нет отдельной находки', 'case total == 0:\n\t\treturn []finding{{kind: FindingExpensesNoneBase', 'case total < 0:\n\t\treturn []finding{{kind: FindingExpensesNoneBase')
x('P4 нулевая база не отделена от сравнения', 'case base == 0:\n\t\tout := []finding{\n\t\t\t{kind: FindingExpensesTotal', 'case base < 0:\n\t\tout := []finding{\n\t\t\t{kind: FindingExpensesTotal')
x('P5 нулевая база: «прочее» не показывается', '{kind: FindingExpensesNoBase, phrase: expensesNoBasePhrase()},\n\t\t}\n\t\treturn append(out, otherShareFinding(cur, total)...)\n\t}', '{kind: FindingExpensesNoBase, phrase: expensesNoBasePhrase()},\n\t\t}\n\t\treturn out\n\t}')
x('P6 база неполного месяца — из сравнения отчёта', 'case partial && prev != nil && prev.TotalKopecks != nil:', 'case false:')
x('P7 база целого месяца — не из сравнения', 'case !partial:\n\t\tbase = cur.Comparison.TotalKopecks', 'case false:\n\t\tbase = cur.Comparison.TotalKopecks')
x('P8 итог не строится', 'if f, ok := expensesTotalFinding(total, base, partial); ok {', 'if f, ok := expensesTotalFinding(total, base, partial); ok && false {')
x('P9 статьи берутся с сезонным подавлением', 'CategoryChange(cur, prev, nil)', 'CategoryChange(cur, prev, &reports.ExpensesReport{})')
x('P10 вес статей: по возрастанию', 'flags[i].Weight > flags[j].Weight', 'flags[i].Weight < flags[j].Weight')
x('P11 при равном весе: по убыванию названия', 'flags[i].Subject < flags[j].Subject', 'flags[i].Subject > flags[j].Subject')
x('P12 при равном весе порядок не задан', '\t\treturn flags[i].Subject < flags[j].Subject\n', '\t\treturn false\n')
x('P13 статей три', 'if len(flags) > 2 {\n\t\tflags = flags[:2]', 'if len(flags) > 3 {\n\t\tflags = flags[:3]')
x('P14 статья одна', 'if len(flags) > 2 {\n\t\tflags = flags[:2]', 'if len(flags) > 1 {\n\t\tflags = flags[:1]')
x('P15 вид находки статьи не из правила', 'kind: FindingKind(fl.Rule)', 'kind: FindingExpensesChange')
x('P16 «прочее» после статей не добавляется', '\tout = append(out, otherShareFinding(cur, total)...)\n\n\tif len(out) == 0', '\n\tif len(out) == 0')
x('P17 stable при любом неполном итоге', 'if len(out) == 0 { // неполный месяц, рост не превысил порог', 'if len(out) <= 1 { // неполный месяц, рост не превысил порог')
x('P18 stable не добавляется', 'if len(out) == 0 { // неполный месяц, рост не превысил порог', 'if len(out) < 0 { // неполный месяц, рост не превысил порог')

# --- итог периода ---
x('T1 порог итога нестрогий', 'abs64(delta)*10_000 > askNoChangeBps*base', 'abs64(delta)*10_000 >= askNoChangeBps*base')
x('T2 порог итога 16%', 'abs64(delta)*10_000 > askNoChangeBps*base', 'abs64(delta)*10_000 > 1600*base')
x('T3 итог без модуля', 'abs64(delta)*10_000 > askNoChangeBps*base', 'delta*10_000 > askNoChangeBps*base')
x('T4 неполный месяц: снижение не отсекается', 'if delta <= 0 || !fired {', 'if !fired {')
x('T5 неполный месяц: рост не проверяется порогом', 'if delta <= 0 || !fired {', 'if delta <= 0 {')
x('T6 неполный месяц: вердикт и о нуле', 'if delta <= 0 || !fired {', 'if delta < 0 || !fired {')
x('T7 целый месяц: «не изменились» заменён ростом', '\tcase !fired:\n\t\treturn finding{kind: FindingExpensesChange, phrase: expensesFlatPhrase(total, base)}, true', '\tcase false:\n\t\treturn finding{kind: FindingExpensesChange, phrase: expensesFlatPhrase(total, base)}, true')
x('T8 целый месяц: рост и снижение поменялись', 'case delta > 0:\n\t\treturn finding{kind: FindingExpensesChange, phrase: expensesUpPhrase', 'case delta < 0:\n\t\treturn finding{kind: FindingExpensesChange, phrase: expensesUpPhrase')
x('T9 «не изменились» — другой вид находки', 'finding{kind: FindingExpensesChange, phrase: expensesFlatPhrase(total, base)}', 'finding{kind: FindingNone, phrase: expensesFlatPhrase(total, base)}')
x('T10 процент роста без признака «сработало»', 'format.PercentExact(ratioBps(delta, base), askNoChangeBps, true) }', 'format.PercentExact(ratioBps(delta, base), askNoChangeBps, false) }')
x('T11 процент снижения без признака «сработало»', 'abs(ratioBps(delta, base)), askNoChangeBps, true)', 'abs(ratioBps(delta, base)), askNoChangeBps, false)')
x('T12 процент снижения со знаком', 'abs(ratioBps(delta, base)), askNoChangeBps, true)', 'ratioBps(delta, base), askNoChangeBps, true)')
x('T13 процент от суммы, а не от базы', 'ratioBps(delta, base), askNoChangeBps, true) }', 'ratioBps(delta, total), askNoChangeBps, true) }')

# --- «Прочее» ---
x('O1 порог доли нестрогий', 'other.AmountKopecks*10_000 < expensesOtherShareBps*total', 'other.AmountKopecks*10_000 <= expensesOtherShareBps*total')
x('O2 доля считается от суммы статьи прошлого месяца', 'other.AmountKopecks*10_000 < expensesOtherShareBps*total', 'other.PreviousAmountKopecks*10_000 < expensesOtherShareBps*total')
x('O3 единственная статья тоже «прочее»', 'positive < 2', 'positive < 1')
x('O4 нужно три статьи', 'positive < 2', 'positive < 3')
x('O5 нулевая статья считается за расход', 'if c.AmountKopecks > 0 {\n\t\t\tpositive++', 'if c.AmountKopecks >= 0 {\n\t\t\tpositive++')
x('O6 нулевое «прочее» участвует', 'if c.AmountKopecks > 0 && otherCategoryNames', 'if c.AmountKopecks >= 0 && otherCategoryNames')
x('O7 берётся первая, а не самая крупная', '(other == nil || c.AmountKopecks > other.AmountKopecks)', '(other == nil)')
x('O8 берётся самая мелкая', '(other == nil || c.AmountKopecks > other.AmountKopecks)', '(other == nil || c.AmountKopecks < other.AmountKopecks)')
x('O9 название не нормализуется', 'otherCategoryNames[normalizeForAnchors(c.Category)]', 'otherCategoryNames[c.Category]')
x('O10 название не очищается', 'name, trunc := cleanCategoryName(other.Category)', 'name, trunc := other.Category, false')
M.append((EXP, 'O11 усечение «прочего» не помечается', [('\t\ttrunc:  trunc,\n\t}}', '\t}}', 1), ('name, trunc := cleanCategoryName(other.Category)', 'name, _ := cleanCategoryName(other.Category)', 1)], T_INSIGHTS))
x('O12 доля — не от итога периода', 'format.Percent(ratioBps(other.AmountKopecks, total))', 'format.Percent(ratioBps(other.AmountKopecks, other.AmountKopecks+1))')

# --- фразы статей /ask ---
x('S1 вид статьи не other', '\tp.Meaning.CategoryKind = format.KindOther\n', '')
x('S2 процент статьи без признака «сработало»', 'abs(*facts.ChangeBps), askNoChangeBps, true)', 'abs(*facts.ChangeBps), askNoChangeBps, false)')
x('S3 процент статьи не подменяется', 'p.Values["{change}"] = format.PercentExact(abs(*facts.ChangeBps), askNoChangeBps, true)', '_ = facts')
x('S5 запрет доходных слов снят', '\tp.Forbidden = incomeWords\n', '')
x('S6 запрет доходных слов подменён', '\tp.Forbidden = incomeWords\n', '\tp.Forbidden = nil\n')
x('S16 название статьи не очищается', 'name, truncated := cleanCategoryName(f.Subject)', 'name, truncated := f.Subject, false')
M.append((EXP, 'S17 усечение не возвращается', [('\treturn p, truncated\n', '\treturn p, false\n', 1), ('name, truncated := cleanCategoryName(f.Subject)', 'name, _ := cleanCategoryName(f.Subject)', 1)], T_INSIGHTS))

# --- фразы итога ---
x('Q1 «не изменились» через модель', '\t\tTemplateOnly: true,\n\t\t// Отрицание вместе с глаголом', '\t\tTemplateOnly: false,\n\t\t// Отрицание вместе с глаголом')
x('Q2 рост через шаблон', 'Meaning:  Meaning{Finding: FindingExpensesChange, Tone: ToneNotice, Direction: DirectionUp},', 'Meaning:  Meaning{Finding: FindingExpensesChange, Tone: ToneNotice, Direction: DirectionUp}, TemplateOnly: true,')
x('Q3 у роста нет направления', 'Tone: ToneNotice, Direction: DirectionUp},\n\t\tAnchors:  [][]string{upWords', 'Tone: ToneNotice},\n\t\tAnchors:  [][]string{upWords')
x('Q4 у снижения нет направления', 'Tone: ToneNotice, Direction: DirectionDown},', 'Tone: ToneNotice},')
x('Q5 у роста направление вниз', 'Tone: ToneNotice, Direction: DirectionUp},\n\t\tAnchors:  [][]string{upWords', 'Tone: ToneNotice, Direction: DirectionDown},\n\t\tAnchors:  [][]string{upWords')
x('Q6 у неполного роста нет признака неполноты', 'Direction: DirectionUp, Partial: true}', 'Direction: DirectionUp}')
x('Q7 у неполного роста нет направления', 'Direction: DirectionUp, Partial: true}', 'Partial: true}')
x('Q8 якорь «расход» снят у роста', 'Anchors:  [][]string{upWords, {"расход"}},', 'Anchors:  [][]string{upWords},')
x('Q9 якорь роста снят', 'Anchors:  [][]string{upWords, {"расход"}},', 'Anchors:  [][]string{{"расход"}},')
x('Q10 якорь «расход» снят у снижения', 'Anchors:   [][]string{downWords, {"расход"}},', 'Anchors:   [][]string{downWords},')
x('Q11 якорь снижения снят', 'Anchors:   [][]string{downWords, {"расход"}},', 'Anchors:   [][]string{{"расход"}},')
x('Q12 якорь «не изменил» снят', 'Anchors: [][]string{{"не изменил"}, {"расход"}},', 'Anchors: [][]string{{"расход"}},')
x('Q13 якорь «не изменил» без отрицания', '{"не изменил"}', '{"изменил"}')
x('Q14 якорь «расход» снят у «не изменились»', 'Anchors: [][]string{{"не изменил"}, {"расход"}},', 'Anchors: [][]string{{"не изменил"}},')
x('Q15 якорь «весь/полн» снят у неполного итога', '{{"весь", "полн"}, {"больше"}, {"расход"}}', '{{"больше"}, {"расход"}}')
x('Q16 якорь «больше» снят у неполного итога', '{{"весь", "полн"}, {"больше"}, {"расход"}}', '{{"весь", "полн"}, {"расход"}}')
x('Q17 якорь «расход» снят у неполного итога', '{{"весь", "полн"}, {"больше"}, {"расход"}}', '{{"весь", "полн"}, {"больше"}}')
x('Q18 у неполного итога якорь только «весь»', '{{"весь", "полн"}, {"больше"}, {"расход"}}', '{{"весь"}, {"больше"}, {"расход"}}')
x('Q19 у неполного итога якорь только «полн»', '{{"весь", "полн"}, {"больше"}, {"расход"}}', '{{"полн"}, {"больше"}, {"расход"}}')
x('Q20 запреты роста сняты', 'Forbidden: concat([]string{"не вырос", "не увелич", "не подрос"}, incomeWords),\n\t}\n}\n\nfunc expensesDownPhrase', 'Forbidden: nil,\n\t}\n}\n\nfunc expensesDownPhrase')
x('Q21 запреты снижения сняты', 'Forbidden: concat([]string{"не снизил", "не сократ", "не уменьш"}, incomeWords),', 'Forbidden: nil,')
x('Q22 запреты «не изменились» сняты', 'Forbidden: concat([]string{"больше", "меньше"}, upWords, downWords, incomeWords),', 'Forbidden: nil,')
x('Q23 запреты неполного итога сняты', 'Forbidden: concat([]string{"не вырос", "не увелич", "не подрос"}, incomeWords),\n\t}\n}\n\nfunc fixedExpensesPhrase', 'Forbidden: nil,\n\t}\n}\n\nfunc fixedExpensesPhrase')
x('Q24 фиксированные фразы через модель', 'TemplateOnly: true,\n\t}\n}\n\nfunc expensesNonePhrase', 'TemplateOnly: false,\n\t}\n}\n\nfunc expensesNonePhrase')
x('Q25 у фиксированных фраз другой вид', 'Meaning:      Meaning{Finding: kind, Tone: ToneNotice},', 'Meaning:      Meaning{Finding: FindingNone, Tone: ToneNotice},')
x('Q26 порог в stable не из константы', '"Месяц ещё не закончен: расходы пока не превышают прошлый месяц более чем на "+format.Percent(askNoChangeBps)+', '"Месяц ещё не закончен: расходы пока не превышают прошлый месяц более чем на 10%"+')
x('Q27 «прочее» без процента', '"На статью {category} приходится {share} расходов периода."', '"На статью {category} приходится много расходов периода."')
x('Q28 «прочее» без названия в кавычках', '"{category}": "«" + name + "»"', '"{category}": name')
x('Q29 stable обещает «без изменений»', 'О снижении по неполному месяцу судить рано.', 'Расходы без изменений.')

# --- словари основ: по мутации на каждое слово ---

import io
_src = io.open(EXP, encoding='utf-8').read()
for _arr in ('incomeWords', 'categoryAnchors', 'upWords', 'downWords'):
    _line = next(l for l in _src.split('\n') if l.strip().startswith(_arr + ' ') and '= []string{' in l)
    for _w in re.findall(r'"([^"]+)"', _line):
        M.append((EXP, 'W %s «%s»' % (_arr, _w), [(_line, _line.replace('"%s"' % _w, '"%s_"' % _w), 1)], T_INSIGHTS))
for _w in ('не вырос', 'не увелич', 'не подрос', 'не снизил', 'не сократ', 'не уменьш', 'больше', 'меньше'):
    _n = _src.count('"%s"' % _w)
    # слово в фразах: в Forbidden (не вырос — две фразы), в якорях («больше» — неполный итог)
    M.append((EXP, 'W основа «%s» искажена везде (%d)' % (_w, _n), [('"%s"' % _w, '"%s_"' % _w, _n)], T_INSIGHTS))



# Номера для lib/only_names.py: W-мутанты (слова словарей и основы) нумеруются W1, W2, ... в порядке следования.
_n = 0
for _i, _m in enumerate(M):
    if _m[1].startswith('W '):
        _n += 1
        M[_i] = (_m[0], 'W%d %s' % (_n, _m[1][2:])) + tuple(_m[2:])


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def main():
    base = run(['go', 'test'] + T_FORMAT + T_INSIGHTS + ['-race', '-count=1', '-timeout', '300s'])
    if base.returncode != 0:
        print('базовые тесты красные: мутации не запускались', flush=True)
        print('\n'.join(l for l in (base.stdout + base.stderr).splitlines() if l.startswith(('--- FAIL', 'FAIL', 'panic'))), flush=True)
        sys.exit(1)
    files = sorted({m[0] for m in M})
    orig = {f: open(f, encoding='utf-8').read() for f in files}
    for f in files:
        shutil.copy(f, f + '.orig')
    try:
        for fname, name, pairs, tests in M:
            if len(sys.argv) > 1 and not name.startswith(tuple(sys.argv[1:])):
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
            open(fname, 'w', encoding='utf-8').write(text)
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
                open(fname, 'w', encoding='utf-8').write(orig[fname])
    finally:
        for f in files:
            shutil.copy(f + '.orig', f)
            os.remove(f + '.orig')
    ok = all(open(f, encoding='utf-8').read() == t for f, t in orig.items())
    print('файлы восстановлены' if ok else 'ОШИБКА: файлы отличаются', flush=True)


main()
