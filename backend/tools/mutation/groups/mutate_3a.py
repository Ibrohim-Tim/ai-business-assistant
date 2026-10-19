# -*- coding: utf-8 -*-
import os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
NUMBER = B + '/internal/format/number.go'
DATE = B + '/internal/format/date.go'
NOTE = B + '/internal/insights/expenses_text.go'

T_FORMAT = ['./internal/format']
T_INSIGHTS = ['./internal/insights']

M = []


def pe(name, old, new):
    M.append((NUMBER, 'X' + name, [(old, new)], T_FORMAT))


pe('1 порог не больше нуля не отвергается', 'thresholdBps <= 0 || ', '')
pe('2 порог не кратный 100 не отвергается', ' || thresholdBps%100 != 0', '')
pe('3 порог: нестрогое «больше»', 'mag > int64(thresholdBps) ||', 'mag >= int64(thresholdBps) ||')
pe('4 обычный Percent «строго меньше» порога', 'divRound(mag, 100)*100 <= int64(thresholdBps)', 'divRound(mag, 100)*100 < int64(thresholdBps)')
pe('5 округление вниз вместо половин вверх', 'divRound(mag, 100)*100', '(mag/100)*100')
pe('6 нет ведущего нуля в сотых', 'fmt.Sprintf("%02d", mag%100)', 'fmt.Sprintf("%d", mag%100)')
pe('7 знак потерян', 'return sign(int64(bps)) + strconv.FormatInt', 'return strconv.FormatInt')
pe('8 модуль не берётся', 'mag := abs(int64(bps))', 'mag := int64(bps)')
pe('9 целая часть завышена', 'strconv.FormatInt(mag/100, 10)', 'strconv.FormatInt(mag/100+1, 10)')
pe('10 три знака в сотых', '"%02d"', '"%03d"')
pe('11 сотые берутся от десятков', 'mag%100)', 'mag%10)')
pe('12 точка вместо запятой', 'mag/100, 10) + "," +', 'mag/100, 10) + "." +')
pe('13 вне окна знак теряется', '\treturn Percent(bps)\n}\n\n// SignedPercent', '\treturn Percent(int(mag))\n}\n\n// SignedPercent')
pe('14 окно шире на 100 б.п.', 'divRound(mag, 100)*100 <= int64(thresholdBps)', 'divRound(mag, 100)*100 <= int64(thresholdBps)+100')
pe('15 окно уже: порог плюс 50', 'mag > int64(thresholdBps) ||', 'mag > int64(thresholdBps)+50 ||')

# --- слова падежей: по мутации на каждое слово трёх таблиц ---
src = open(DATE, encoding='utf-8').read()
for arr in ('monthsNominative', 'monthsInstrumental', 'monthsGenitive'):
    line = next(l for l in src.split('\n') if l.strip().startswith(arr))
    for w in re.findall(r'"([^"]+)"', line):
        M.append((DATE, 'W %s «%s»' % (arr, w), [('"%s"' % w, '"%s_"' % w)], T_FORMAT))
M += [
 (DATE, 'W MonthNominative возвращает родительный', [('monthsNominative[monthIndex(m)]', 'monthsGenitive[monthIndex(m)]')], T_FORMAT),
 (DATE, 'W MonthInstrumental возвращает именительный', [('monthsInstrumental[monthIndex(m)]', 'monthsNominative[monthIndex(m)]')], T_FORMAT),
 (DATE, 'W MonthGenitive со сдвигом месяца', [('func MonthGenitive(m time.Month) string { return monthsGenitive[monthIndex(m)] }', 'func MonthGenitive(m time.Month) string { return monthsGenitive[monthIndex(m+1)%12] }')], T_FORMAT),
 (DATE, 'W проверка диапазона месяца снята', [('if m < time.January || m > time.December {', 'if false {')], T_FORMAT),
]


def nt(name, old, new):
    M.append((NOTE, 'N' + name, [(old, new)], T_INSIGHTS))


nt('1 дефис вместо en dash', '"1\\u2013"', '"1-"')
nt('2 последний день диапазона минус один', 'strconv.Itoa(to.Day())', 'strconv.Itoa(to.Day()-1)')
nt('3 первое число считается диапазоном', '\tstate := "месяц только начался"\n\tif to.Day() > 1 {', '\tstate := "месяц только начался"\n\tif to.Day() >= 1 {')
nt('4 флаг Partial перевёрнут', '\tif !period.Partial {\n\t\treturn fmt.Sprintf(', '\tif period.Partial {\n\t\treturn fmt.Sprintf(')
nt('5 «целый месяц» вместо «весь месяц»', '(весь месяц)', '(целый месяц)')
nt('6 «месяц начался» без «только»', 'месяц только начался', 'месяц начался')
nt('7 «месяц закончен» вместо «не закончен»', '"месяц не закончен"', '"месяц закончен"')
nt('8 у неполного нет слова «полным»', 'сравнение с полным %s.', 'сравнение с %s.')
nt('9 у целого есть слово «полным»', '(весь месяц); сравнение с %s.", label, prevName)', '(весь месяц); сравнение с полным %s.", label, prevName)')
nt('10 обычный пробел перед годом (подпись общая для целого и неполного)', 'periodLabel(period) + nbsp + strconv.Itoa(from.Year())', 'periodLabel(period) + " " + strconv.Itoa(from.Year())')
nt('11 у неполного обычный пробел перед месяцем', 'return days + nbsp + format.MonthGenitive', 'return days + " " + format.MonthGenitive')
nt('12 год периода берётся из сравнения', 'periodLabel(period) + nbsp + strconv.Itoa(from.Year())', 'periodLabel(period) + nbsp + strconv.Itoa(prev.Year()); _ = from')
nt('13 у сравнения обычный пробел перед годом', 'format.MonthInstrumental(prev.Month()) + nbsp +', 'format.MonthInstrumental(prev.Month()) + " " +')
nt('14 сравнение берёт месяц периода', 'comparison.From.Time()', 'period.From.Time()')
nt('15 год сравнения — год периода', 'strconv.Itoa(prev.Year())', 'strconv.Itoa(from.Year())')
nt('16 у неполного именительный вместо родительного', 'format.MonthGenitive(from.Month())', 'format.MonthNominative(from.Month())')
nt('17 у целого родительный вместо именительного', 'return format.MonthNominative(from.Month())', 'return format.MonthGenitive(from.Month())')
nt('18 у сравнения родительный вместо творительного', 'format.MonthInstrumental(prev.Month())', 'format.MonthGenitive(prev.Month())')
nt('19 неполность выводится из дат', '\tif !period.Partial {\n\t\treturn fmt.Sprintf(', '\tif !period.Partial || to.AddDate(0, 0, 1).Month() != to.Month() {\n\t\treturn fmt.Sprintf(')
nt('20 нет слова «Период:»', '"Период: %s (весь месяц)', '"%s (весь месяц)')
nt('21 начальный день ноль', 'days := "1"\n\tif to.Day() > 1 {', 'days := "0"\n\tif to.Day() > 1 {')
nt('22 текст целого месяца без точки с запятой', '(весь месяц); сравнение', '(весь месяц), сравнение')
M += [
 (NOTE, 'K1 предел названия 61', [('const categoryNameRunes = 60', 'const categoryNameRunes = 61')], T_INSIGHTS),
 (NOTE, 'K2 предел названия 59', [('const categoryNameRunes = 60', 'const categoryNameRunes = 59')], T_INSIGHTS),
 (NOTE, 'K3 другая замена пустого', [('const categoryNoName = "без названия"', 'const categoryNoName = "без категории"')], T_INSIGHTS),
 (NOTE, 'K4 очистка пропущена', [('return cleanClientText(raw, categoryNameRunes, categoryNoName)', 'return raw, false')], T_INSIGHTS),
 (NOTE, 'K5 очистка вызвана с пределом сроков', [('cleanClientText(raw, categoryNameRunes, categoryNoName)', 'cleanClientText(raw, deadlineTitleRunes, categoryNoName)')], T_INSIGHTS),
]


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
            for old, new in pairs:
                if text.count(old) != 1:
                    bad = 'шаблон найден %d раз' % text.count(old)
                    break
                text = text.replace(old, new, 1)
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
