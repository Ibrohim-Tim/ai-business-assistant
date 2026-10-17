# -*- coding: utf-8 -*-
import io, os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
PAIR = B + '/internal/format/pair.go'
EXP = B + '/internal/insights/expenses.go'
TEXT = B + '/internal/insights/text.go'
T_FORMAT = ['./internal/format']
T_INSIGHTS = ['./internal/insights']
T_BOTH = T_FORMAT + T_INSIGHTS

M = []


def x(name, old, new, f=None, tests=None, count=1):
    M.append((f or PAIR, name, [(old, new, count)], tests or T_FORMAT))


# --- format.RublesPair ---
x('P1 равные суммы тоже уточняются', 'if a == b || short[0] != short[1] {', 'if short[0] != short[1] {')
x('P2 различимые суммы тоже уточняются', 'if a == b || short[0] != short[1] {', 'if a == b {')
x('P3 условие выхода: «и» вместо «или»', 'if a == b || short[0] != short[1] {', 'if a == b && short[0] != short[1] {')
x('P4 выход при одинаковых строках', 'if a == b || short[0] != short[1] {', 'if a == b || short[0] == short[1] {')
x('P5 порог миллиона нестрогий → строгий', 'case m >= kopecksPerMillion:', 'case m > kopecksPerMillion:')
x('P6 порог миллиона в десять раз больше', 'kopecksPerMillion  = 100_000_000', 'kopecksPerMillion  = 1_000_000_000')
x('P7 тысячи применяются всегда', 'case m >= kopecksPerThousand:', 'case m >= 0:')
x('P8 единица по меньшей сумме', 'switch m := max(abs(a), abs(b)); {', 'switch m := min(abs(a), abs(b)); {')
x('P9 у миллионов только два знака', 'for _, dec := range []int{2, 3} {', 'for _, dec := range []int{2} {')
x('P10 у миллионов сначала три знака', 'for _, dec := range []int{2, 3} {', 'for _, dec := range []int{3, 2} {')
x('P11 у миллионов один знак и два', 'for _, dec := range []int{2, 3} {', 'for _, dec := range []int{1, 2} {')
x('P12 у тысяч только один знак', 'for _, dec := range []int{1, 2} {', 'for _, dec := range []int{1} {')
x('P13 у тысяч только два знака', 'for _, dec := range []int{1, 2} {', 'for _, dec := range []int{2} {')
x('P14 у тысяч сначала два знака', 'for _, dec := range []int{1, 2} {', 'for _, dec := range []int{2, 1} {')
x('P15 название единицы миллионов — тысячи', 'scaledRubles(a, kopecksPerMillion, dec, "млн"), scaledRubles(b, kopecksPerMillion, dec, "млн")', 'scaledRubles(a, kopecksPerMillion, dec, "тыс."), scaledRubles(b, kopecksPerMillion, dec, "тыс.")')
x('P16 уровень рублей пропущен', 'if x, y := Rubles(a), Rubles(b); x != y {', 'if x, y := Rubles(a), Rubles(b); false && x != y {')
x('P17 после рублей возвращаются те же строки', 'if x, y := Rubles(a), Rubles(b); x != y {', 'if x, y := Rubles(a), Rubles(b); true {')
x('P18 строки копеек в обратном порядке', 'return exactRubles(a), exactRubles(b)', 'return exactRubles(b), exactRubles(a)')
x('P19 уровень копеек возвращает рубли', 'return exactRubles(a), exactRubles(b)', 'return Rubles(a), Rubles(b)')
x('P20 округление вниз', 'q := divRound(abs(kopecks), unit/pow)', 'q := abs(kopecks) / (unit / pow)')
x('P21 шаг в десять раз меньше', 'q := divRound(abs(kopecks), unit/pow)', 'q := divRound(abs(kopecks), unit/pow/10)')
x('P22 знак минус теряется', 'if kopecks < 0 && q != 0 {\n\t\ts = minus\n\t}', 'if kopecks < 0 && q != 0 {\n\t\ts = ""\n\t}')
x('P23 дробная часть без ведущих нулей', 'for len(frac) < dec {\n\t\tfrac = "0" + frac\n\t}', '')
x('P24 целая часть без разрядов', 'group(q/pow) + "," + frac', 'strconv.FormatInt(q/pow, 10) + "," + frac')
x('P25 целая часть берёт остаток', 'group(q/pow) + "," + frac', 'group(q%pow) + "," + frac')
x('P26 у копеек без ведущего нуля', 'if len(kop) < 2 {\n\t\tkop = "0" + kop\n\t}', '')
x('P27 у копеек знак теряется', 'return sign(kopecks) + group(a/100)', 'return group(a/100)')
x('P28 у копеек рубли делятся на десять', 'group(a/100) + "," + kop', 'group(a/10) + "," + kop')

x('P29 выбор уровня миллионов наоборот', 'scaledRubles(b, kopecksPerMillion, dec, "млн"); x != y {', 'scaledRubles(b, kopecksPerMillion, dec, "млн"); x == y {')
x('P30 выбор уровня тысяч наоборот', 'scaledRubles(b, kopecksPerThousand, dec, "тыс."); x != y {', 'scaledRubles(b, kopecksPerThousand, dec, "тыс."); x == y {')
x('P31 выбор уровня рублей наоборот', 'if x, y := Rubles(a), Rubles(b); x != y {', 'if x, y := Rubles(a), Rubles(b); x == y {')
x('P32 копейки по модулю 10', 'kop := strconv.FormatInt(a%100, 10)', 'kop := strconv.FormatInt(a%10, 10)')
x('P33 единица только по первой сумме', 'switch m := max(abs(a), abs(b)); {', 'switch m := abs(a); {')
x('P34 единица только по второй сумме', 'switch m := max(abs(a), abs(b)); {', 'switch m := abs(b); {')
x('P35 минус при нулевом значении', 'if kopecks < 0 && q != 0 {', 'if kopecks < 0 {')
x('P36 порог тысяч строгий', 'case m >= kopecksPerThousand:', 'case m > kopecksPerThousand:')

# --- места вызова ---
AMT = 'amount, previous := format.RublesPair(total, base)'
x('C1 итог: обе суммы по RublesShort', AMT, 'amount, previous := format.RublesShort(total), format.RublesShort(base)', f=EXP, tests=T_INSIGHTS)
x('C2 итог: суммы в обратном порядке', AMT, 'amount, previous := format.RublesPair(base, total)', f=EXP, tests=T_INSIGHTS)
CAT = 'amount, previous := format.RublesPair(facts.CurrentKopecks, facts.PreviousKopecks)'
x('C3 статья: обе суммы по RublesShort', CAT, 'amount, previous := format.RublesShort(facts.CurrentKopecks), format.RublesShort(facts.PreviousKopecks)', f=TEXT, tests=T_INSIGHTS)
x('C4 статья: суммы в обратном порядке', CAT, 'amount, previous := format.RublesPair(facts.PreviousKopecks, facts.CurrentKopecks)', f=TEXT, tests=T_INSIGHTS)
PRF = 'from, to := format.RublesPair(facts.FromKopecks, facts.ToKopecks)'
x('C5 прибыль: обе суммы по RublesShort', PRF, 'from, to := format.RublesShort(facts.FromKopecks), format.RublesShort(facts.ToKopecks)', f=TEXT, tests=T_INSIGHTS)
x('C6 прибыль: суммы в обратном порядке', PRF, 'from, to := format.RublesPair(facts.ToKopecks, facts.FromKopecks)', f=TEXT, tests=T_INSIGHTS)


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
