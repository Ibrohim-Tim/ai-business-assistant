# -*- coding: utf-8 -*-
import os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
ASK = B + '/internal/insights/ask.go'
src = open(ASK, encoding='utf-8').read()


def block(start, end):
    i = src.index(start)
    j = src.index(end, i) + len(end)
    return src[i:j]


def drop(blk, stem):
    for pat in ('"%s", ' % stem, ', "%s"' % stem, '\n\t\t"%s", ' % stem):
        if blk.count(pat) >= 1:
            return blk.replace(pat, '', 1)
    raise SystemExit('основа не найдена: ' + stem)


M = []

# --- запрещённые основы: по мутации на основу ---
TIME = block('deadlineTimeForbidden = []string{', '}')
for i, stem in enumerate(re.findall(r'"([^"]+)"', TIME)):
    M.append((ASK, 'S%d основа «%s» убрана из времени/статуса' % (i + 1, stem), [(TIME, drop(TIME, stem))]))
AFF = '"нет", "отсутств")'
for i, stem in enumerate(['нет', 'отсутств']):
    M.append((ASK, 'A%d основа «%s» убрана из запретов «срок есть»' % (i + 1, stem), [(AFF, drop(AFF, stem))]))
AMT = block('"нечего", "получ", "поступ"', '"общ")')
for i, stem in enumerate(re.findall(r'"([^"]+)"', AMT)):
    M.append((ASK, 'M%d основа «%s» убрана из запретов суммы' % (i + 1, stem), [(AMT, drop(AMT, stem))]))
PAR = block('"нужно", "необходимо"', '"обязан")')
for i, stem in enumerate(re.findall(r'"([^"]+)"', PAR)):
    M.append((ASK, 'N%d основа «%s» убрана из запретов «известно платежей»' % (i + 1, stem), [(PAR, drop(PAR, stem))]))
M += [
 (ASK, 'X1 «через» убрано из запретов «сегодня»', [('append(append([]string{}, deadlineAffirmedForbidden...), "через")', 'append([]string{}, deadlineAffirmedForbidden...)')]),
 (ASK, 'X2 «сегодня» убрано из запретов «скоро»', [('append(append([]string{}, deadlineAffirmedForbidden...), "сегодня")', 'append([]string{}, deadlineAffirmedForbidden...)')]),
 (ASK, 'X3 «единств» убрано из запретов «несколько»', [('append(append([]string{}, deadlineAffirmedForbidden...), "единств")', 'append([]string{}, deadlineAffirmedForbidden...)')]),
 (ASK, 'X4 «есть» убрано из запретов «сроков нет»', [('"есть", "имеется", "имеются", "сегодня")', '"имеется", "имеются", "сегодня")')]),
 (ASK, 'X5 «имеется» убрано из запретов «сроков нет»', [('"есть", "имеется", "имеются", "сегодня")', '"есть", "имеются", "сегодня")')]),
 (ASK, 'X6 «имеются» убрано из запретов «сроков нет»', [('"есть", "имеется", "имеются", "сегодня")', '"есть", "имеется", "сегодня")')]),
 (ASK, 'X7 «сегодня» убрано из запретов «сроков нет»', [('"есть", "имеется", "имеются", "сегодня")', '"есть", "имеется", "имеются")')]),
]

M += [
 (ASK, 'D1 окно недели 8 дней', [('const deadlinesNearDays = 7', 'const deadlinesNearDays = 8')]),
 (ASK, 'D2 окно недели 6 дней', [('const deadlinesNearDays = 7', 'const deadlinesNearDays = 6')]),
 (ASK, 'D3 «сегодня» — вчера или раньше тоже', [('\tcase days == 0:', '\tcase days <= 0:')]),
 (ASK, 'D4 «сегодня» — завтра', [('\tcase days == 0:', '\tcase days == 1:')]),
 (ASK, 'D5 дальше недели — нестрогое', [('\tcase days <= deadlinesNearDays:', '\tcase days < deadlinesNearDays:')]),
 (ASK, 'D6 «несколько» уже при одном сроке', [('\tcase len(group) > 1:', '\tcase len(group) >= 1:')]),
 (ASK, 'D7 «несколько» только при трёх', [('\tcase len(group) > 1:', '\tcase len(group) > 2:')]),
 (ASK, 'D8 в группу попадают все даты', [('\t\tif it.DueDate.Time().Equal(first.DueDate.Time()) {\n\t\t\tgroup = append(group, it)\n\t\t}', '\t\tif true {\n\t\t\tgroup = append(group, it)\n\t\t}')]),
 (ASK, 'D9 пустой список не находка', [('\t\tout.findings = []finding{{kind: FindingDeadlineEmpty, phrase: deadlineEmptyPhrase()}}\n', '')]),
 (ASK, 'D10 неизвестные дни не проверяются', [('first.DaysUntilDue == nil || *first.DaysUntilDue < 0', '*first.DaysUntilDue < 0')]),
 (ASK, 'D11 сумма нулевая — тоже находка', [('\tcase sum == 0:\n\t\t// Известная сумма нулевая: «нужно заплатить 0 ₽» было бы странным утверждением.\n', '')]),
 (ASK, 'D12 частичная сумма как полная', [('\tcase known == len(group):', '\tcase known > 0:')]),
 (ASK, 'D13 «сумма неизвестна» при любой неполноте', [('\tcase known == 0:', '\tcase known < len(group):')]),
 (ASK, 'D14 число неуказанных сроков: известные', [('len(group)-known, len(group)))', 'known, len(group)))')]),
 (ASK, 'D15 сумма считает и неизвестные (ноль)', [('\t\t\tsum += *it.AmountKopecks\n\t\t\tknown++', '\t\t\tknown++')]),
 (ASK, 'D16 известные не считаются в known', [('\t\t\tsum += *it.AmountKopecks\n\t\t\tknown++', '\t\t\tsum += *it.AmountKopecks')]),
 (ASK, 'D17 постоянная оговорка не добавляется', [('\t\tout.notes = append(out.notes, pastDeadlinesNote)\n', '')]),
 (ASK, 'D18 постоянная оговорка идёт первой', [('\t\tout.notes = append(out.notes, pastDeadlinesNote)\n\t\treturn out', '\t\tout.notes = append([]string{pastDeadlinesNote}, out.notes...)\n\t\treturn out')]),
 (ASK, 'D19 нет оговорки об усечении', [('\tif truncated && len(group) == 1 {', '\tif false && truncated {')]),
 (ASK, 'D20 оговорка об усечении и при нескольких сроках', [('\tif truncated && len(group) == 1 {', '\tif truncated {')]),
 (ASK, 'D21 предел названия 81', [('const deadlineTitleRunes = 80', 'const deadlineTitleRunes = 81')]),
 (ASK, 'D22 предел названия 79', [('const deadlineTitleRunes = 80', 'const deadlineTitleRunes = 79')]),
 (ASK, 'D23 усечение без многоточия', [('"…", true', '"", true')]),
 (ASK, 'D26 пробелы не сводятся', [('unicode.IsSpace(r) || unicode.IsControl(r)', 'unicode.IsControl(r)')]),
 (ASK, 'D27 управляющие символы остаются', [('unicode.IsSpace(r) || unicode.IsControl(r)', 'unicode.IsSpace(r)')]),
 (ASK, 'D28 пробел в начале остаётся', [('pendingSpace = b.Len() > 0', 'pendingSpace = true')]),
 (ASK, 'D33 deadlines не доходит до находок', [('\tcase ReportDeadlines:\n\t\tb = deadlinesFindings(live)\n', '')]),
 (ASK, 'D34 сумма берётся из просрочки отчёта', [('deadlineAmountPhrase(sum)', 'deadlineAmountPhrase(0)')]),
 (ASK, 'D35 дата в «дальше недели» — не ближайшая', [('deadlineFarPhrase(title, date)', 'deadlineFarPhrase(title, "")')]),
 (ASK, 'D36 дни в «скоро» — ноль', [('deadlineSoonPhrase(title, days)', 'deadlineSoonPhrase(title, 0)')]),
 (ASK, 'D37 невидимые символы не убираются', [('\t\tif unicode.Is(unicode.Cf, r) {\n\t\t\tcontinue\n\t\t}\n', '')]),
 (ASK, 'D38 невидимые символы превращаются в пробел', [('\t\tif unicode.Is(unicode.Cf, r) {\n\t\t\tcontinue\n\t\t}\n', '\t\tif unicode.Is(unicode.Cf, r) {\n\t\t\tpendingSpace = b.Len() > 0\n\t\t\tcontinue\n\t\t}\n')]),
 (ASK, 'D39 убирается только нулевой пробел', [('if unicode.Is(unicode.Cf, r) {\n\t\t\tcontinue', "if r == '\\u200b' {\n\t\t\tcontinue")]),
 (ASK, 'D40 ближайший срок — первая строка', [('\tfor _, it := range items[1:] {\n\t\tif it.DueDate.Time().Before(first.DueDate.Time()) {\n\t\t\tfirst = it\n\t\t}\n\t}\n', '')]),
 (ASK, 'D41 ближайший срок — самый поздний', [('if it.DueDate.Time().Before(first.DueDate.Time()) {\n\t\t\tfirst = it', 'if it.DueDate.Time().After(first.DueDate.Time()) {\n\t\t\tfirst = it')]),
 (ASK, 'D42 ближайший срок — по is_nearest', [('\tfor _, it := range items[1:] {\n\t\tif it.DueDate.Time().Before(first.DueDate.Time()) {', '\tfor _, it := range items[1:] {\n\t\tif it.IsNearest {')]),
 (ASK, 'D43 отрицательные дни не отсекаются', [('first.DaysUntilDue == nil || *first.DaysUntilDue < 0', 'first.DaysUntilDue == nil')]),
 (ASK, 'D44 отрицательные дни: отсекается ноль', [('*first.DaysUntilDue < 0 {', '*first.DaysUntilDue <= 0 {')]),
 # флаги TemplateOnly
 (ASK, 'T1 «сегодня» только по шаблону', [('Forbidden: append(append([]string{}, deadlineAffirmedForbidden...), "через"),', 'Forbidden: append(append([]string{}, deadlineAffirmedForbidden...), "через"), TemplateOnly: true,')]),
 (ASK, 'T2 «скоро» уходит в модель', [('\t\tTemplateOnly: true,\n\t}\n}\n\nfunc deadlineSameDayPhrase', '\t}\n}\n\nfunc deadlineSameDayPhrase')]),
 (ASK, 'T3 «несколько» только по шаблону', [('"единств"),\n\t}', '"единств"),\n\t\tTemplateOnly: true,\n\t}')]),
 (ASK, 'T4 «дальше недели» только по шаблону', [('"есть", "имеется", "имеются", "сегодня"),\n\t}', '"есть", "имеется", "имеются", "сегодня"),\n\t\tTemplateOnly: true,\n\t}')]),
 (ASK, 'T5 «сумма неизвестна» уходит в модель', [('Meaning:      Meaning{Finding: FindingDeadlineAmountUnknown, Tone: ToneNotice},\n\t\tTemplateOnly: true,', 'Meaning:      Meaning{Finding: FindingDeadlineAmountUnknown, Tone: ToneNotice},')]),
 (ASK, 'T6 «список пуст» уходит в модель', [('Meaning:      Meaning{Finding: FindingDeadlineEmpty, Tone: ToneNotice},\n\t\tTemplateOnly: true,', 'Meaning:      Meaning{Finding: FindingDeadlineEmpty, Tone: ToneNotice},')]),
 (ASK, 'T7 «сумма» уходит в модель', [('«К указанной дате требуется произвести оплату {amount}.»).\n\t\tTemplateOnly: true,', '«К указанной дате требуется произвести оплату {amount}.»).')]),
 (ASK, 'T8 «сумма частично» уходит в модель', [('неполная сумма читается как полная. Валидатор такой текст пропускает.\n\t\tTemplateOnly: true,', 'неполная сумма читается как полная. Валидатор такой текст пропускает.')]),
 # якоря
 (ASK, 'G1 нет якоря «сегодня»', [('Anchors:   [][]string{{"сегодня"}},', '')]),
 (ASK, 'G2 у «скоро» нет «срок»', [('{"через", "остал", "остает"}, {"срок"}}', '{"через", "остал", "остает"}}')]),
 (ASK, 'G3 у «скоро» нет «через/остал»', [('{{"через", "остал", "остает"}, {"срок"}}', '{{"срок"}}')]),
 (ASK, 'G4 у «скоро» нет «остает»', [('{"через", "остал", "остает"}', '{"через", "остал"}')]),
 (ASK, 'G5 у «несколько» нет «несколько»', [('{{"несколько"}, {"срок"}}', '{{"срок"}}')]),
 (ASK, 'G6 у «несколько» нет «срок»', [('{{"несколько"}, {"срок"}}', '{{"несколько"}}')]),
 (ASK, 'G7 у «дальше недели» нет отрицания', [('{{"нет", "не предстоит", "отсутств", "не наступ"}, {"недел"}, {"списк"}}', '{{"недел"}, {"списк"}}')]),
 (ASK, 'G8 у «дальше недели» нет недели', [('{"недел"}, {"списк"}}', '{"списк"}}')]),
 (ASK, 'G9 у «дальше недели» нет списка', [('{"недел"}, {"списк"}}', '{"недел"}}')]),
 (ASK, 'G10 у «дальше недели» «ближайш» вместо недели', [('{"недел"}, {"списк"}}', '{"недел", "ближайш"}, {"списк"}}')]),
 (ASK, 'G11 у суммы нет действия', [('Anchors:   [][]string{paymentAnchors, {"дат", "срок", "этого", "этому", "этой"}},', 'Anchors:   [][]string{{"дат", "срок", "этого", "этому", "этой"}},')]),
 (ASK, 'G12 у суммы нет даты', [('Anchors:   [][]string{paymentAnchors, {"дат", "срок", "этого", "этому", "этой"}},', 'Anchors:   [][]string{paymentAnchors},')]),
 (ASK, 'G13 у «известно платежей» нет «извест»', [('[][]string{{"извест"}, paymentAnchors}', '[][]string{paymentAnchors}')]),
 (ASK, 'G14 у «известно платежей» нет платежей', [('[][]string{{"извест"}, paymentAnchors}', '[][]string{{"извест"}}')]),
 (ASK, 'G15 у суммы нет запретов', [('Forbidden: deadlineAmountForbidden,', '')]),
 (ASK, 'G16 у «известно платежей» запреты суммы', [('Forbidden: deadlinePartialForbidden,', 'Forbidden: deadlineAmountForbidden,')]),
 (ASK, 'G17 у «сегодня» нет запретов', [('Forbidden: append(append([]string{}, deadlineAffirmedForbidden...), "через"),', '')]),
 (ASK, 'G18 у «дальше недели» запреты «срок есть»', [('Forbidden: append(append([]string{}, deadlineTimeForbidden...), "есть", "имеется", "имеются", "сегодня"),', 'Forbidden: deadlineAffirmedForbidden,')]),
 (ASK, 'G19 тон «сегодня» не тревога', [('Meaning:   Meaning{Finding: FindingDeadlineToday, Tone: ToneAlarm}', 'Meaning:   Meaning{Finding: FindingDeadlineToday, Tone: ToneNotice}')]),
 (ASK, 'G20 вид «сегодня» не передан в смысл', [('Meaning:   Meaning{Finding: FindingDeadlineToday, Tone: ToneAlarm}', 'Meaning:   Meaning{Tone: ToneAlarm}')]),
]

for kind, tone in [('Today', 'ToneAlarm'), ('Soon', 'ToneNotice'), ('SameDay', 'ToneNotice'), ('Far', 'ToneNotice'),
                   ('Amount', 'ToneNotice'), ('AmountPartial', 'ToneNotice'), ('AmountUnknown', 'ToneNotice'), ('Empty', 'ToneNotice')]:
    old = 'Meaning{Finding: FindingDeadline%s, Tone: %s}' % (kind, tone)
    other = 'ToneNotice' if tone == 'ToneAlarm' else 'ToneAlarm'
    M.append((ASK, 'E%s вид находки не передан в смысл' % kind, [(old, 'Meaning{Tone: %s}' % tone)]))
    M.append((ASK, 'E%s тон перепутан' % kind, [(old, 'Meaning{Finding: FindingDeadline%s, Tone: %s}' % (kind, other))]))


# Номера для lib/only_names.py: мутанты по видам находок (EToday, ESoon, ...) нумеруются E1, E2, ... в порядке следования.
_n = 0
for _i, _m in enumerate(M):
    if re.match(r'^E[A-Z]', _m[1]):
        _n += 1
        M[_i] = (_m[0], 'E%d %s' % (_n, _m[1][1:])) + tuple(_m[2:])


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


TESTS = ['./internal/insights', './internal/handlers', './internal/router', './internal/llm']


def main():
    base = run(['go', 'test'] + TESTS + ['-race', '-count=1', '-timeout', '240s'])
    if base.returncode != 0:
        print('базовые тесты красные: мутации не запускались', flush=True)
        print('\n'.join(l for l in (base.stdout + base.stderr).splitlines() if l.startswith(('--- FAIL', 'FAIL', 'panic'))), flush=True)
        sys.exit(1)
    orig = open(ASK, encoding='utf-8').read()
    shutil.copy(ASK, ASK + '.orig')
    try:
        for fname, name, pairs in M:
            if len(sys.argv) > 1 and not name.startswith(tuple(sys.argv[1:])):
                continue
            text, bad = orig, None
            for old, new in pairs:
                if text.count(old) != 1:
                    bad = 'шаблон найден %d раз' % text.count(old)
                    break
                text = text.replace(old, new, 1)
            if bad:
                print('ШАБЛОН НЕ НАЙДЕН   %s (%s)' % (name, bad), flush=True)
                continue
            open(ASK, 'w', encoding='utf-8').write(text)
            try:
                vet = run(['go', 'vet', './...'])
                if vet.returncode != 0:
                    why = next((l.strip() for l in (vet.stdout + vet.stderr).splitlines() if '.go:' in l), '')
                    print('НЕ КОМПИЛИРУЕТСЯ   %s: %s' % (name, why), flush=True)
                    continue
                out = run(['go', 'test'] + TESTS + ['-race', '-count=1', '-timeout', '240s'])
                body = out.stdout + out.stderr
                first = next((l for l in body.splitlines() if l.startswith('--- FAIL') or l.startswith('panic')), '')
                print(('ПОЙМАНА            ' if out.returncode != 0 and first else 'НЕ ПОЙМАНА         ') + name + ': ' + first, flush=True)
            finally:
                open(ASK, 'w', encoding='utf-8').write(orig)
    finally:
        shutil.copy(ASK + '.orig', ASK)
        os.remove(ASK + '.orig')
    print('файл восстановлен' if open(ASK, encoding='utf-8').read() == orig else 'ОШИБКА: файл отличается', flush=True)


main()
