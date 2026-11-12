# -*- coding: utf-8 -*-
import os, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
CG = B + '/internal/insights/cashgap.go'

# Правило cash_gap_30d (insights/cashgap.go: CashGap, runCashGap, sum): окно 0–30 дней, границы остатка (ровно ноль), учёт
# просрочки и поступлений от дебиторов, срок без суммы и долги без срока (оговорки), выбор сценария и наполнение флага для
# карточки. До этой группы ни одна группа не мутировала сам cashgap.go (группы ask, pay, others, over30 мутируют ask.go и
# text.go, где упомянут RuleCashGap).
#
# Формат: (файл, "номер имя", [(было, стало[, число_вхождений])], [пакеты_тестов]). На каждого мутанта идёт `go vet ./...`,
# затем `go test ./internal/insights -count=1 -p 1 -timeout 300s` БЕЗ -race. Мутант, не скомпилировавшийся, убитым не
# считается («НЕ КОМПИЛИРУЕТСЯ»). При заведении группы (2026-11-12) из прогона исключался тест-копия прежней версии правила
# (он сравнивал CashGap с дословной копией и убил бы почти всех сам); после доказательства, что вынос сбора платежей не
# менял поведения, тест удалён, и результаты группы от этого не изменились.
P = ['./internal/insights']

M = []


def x(name, pairs):
    M.append((CG, name, pairs, P))


x('CG1 платежи последнего дня окна отбрасываются', [('outflows := known.Outflows', 'outflows := known.Outflows\n\toutflows[cashGapWindowDays] = 0')])
x('CG2 последний день окна не проверяется', [('for d := 0; d <= cashGapWindowDays; d++ {', 'for d := 0; d < cashGapWindowDays; d++ {')])
x('CG3 платежи прибавляются к остатку', [('running += inflows[d] - outflows[d]', 'running += inflows[d] + outflows[d]')])
x('CG4 поступления вычитаются, платежи прибавляются', [('running += inflows[d] - outflows[d]', 'running += outflows[d] - inflows[d]')])
x('CG5 остаток не накапливается по дням', [('running += inflows[d] - outflows[d]', 'running = inflows[d] - outflows[d]')])
x('CG6 минимум не берётся от первого дня', [('if d == 0 || running < s.min {', 'if running < s.min {')])
x('CG7 минимум только в первый день', [('if d == 0 || running < s.min {', 'if d == 0 && running < s.min {')])
x('CG8 вместо минимума максимум', [('if d == 0 || running < s.min {', 'if d == 0 || running > s.min {')])
x('CG9 нулевой остаток считается разрывом', [('if running < 0 && s.firstGap < 0 {', 'if running <= 0 && s.firstGap < 0 {')])
x('CG10 разрыв в день 0 перезаписывается', [('if running < 0 && s.firstGap < 0 {', 'if running < 0 && s.firstGap <= 0 {')])
x('CG11 первый день разрыва — последний', [('if running < 0 && s.firstGap < 0 {', 'if running < 0 {')])
x('CG12 разрыва нет по умолчанию не отмечен', [('s := cashGapScenario{firstGap: -1}', 's := cashGapScenario{firstGap: 0}')])
x('CG13 остаток на as_of не обязателен', [('if bal.AsOf == nil || pay.AsOf == nil || dl.AsOf == nil || rec.AsOf == nil {', 'if pay.AsOf == nil || dl.AsOf == nil || rec.AsOf == nil {')])
x('CG14 as_of кредиторки не обязателен', [('if bal.AsOf == nil || pay.AsOf == nil || dl.AsOf == nil || rec.AsOf == nil {', 'if bal.AsOf == nil || dl.AsOf == nil || rec.AsOf == nil {')])
x('CG15 as_of сроков не обязателен', [('if bal.AsOf == nil || pay.AsOf == nil || dl.AsOf == nil || rec.AsOf == nil {', 'if bal.AsOf == nil || pay.AsOf == nil || rec.AsOf == nil {')])
x('CG16 as_of дебиторки не обязателен', [('if bal.AsOf == nil || pay.AsOf == nil || dl.AsOf == nil || rec.AsOf == nil {', 'if bal.AsOf == nil || pay.AsOf == nil || dl.AsOf == nil {')])
x('CG17 отчёт на более раннюю дату пропускается', [('if !d.Time().Equal(asOf) {', 'if d.Time().After(asOf) {')])
x('CG18 отчёт на более позднюю дату пропускается', [('if !d.Time().Equal(asOf) {', 'if d.Time().Before(asOf) {')])
x('CG19 as_of дебиторки не сверяется', [('[]*reports.Date{pay.AsOf, dl.AsOf, rec.AsOf}', '[]*reports.Date{pay.AsOf, dl.AsOf}')])
x('CG20 as_of сроков не сверяется', [('[]*reports.Date{pay.AsOf, dl.AsOf, rec.AsOf}', '[]*reports.Date{pay.AsOf, rec.AsOf}')])
x('CG21 as_of кредиторки не сверяется', [('[]*reports.Date{pay.AsOf, dl.AsOf, rec.AsOf}', '[]*reports.Date{dl.AsOf, rec.AsOf}')])
x('CG22 as_of берётся из кредиторки', [('asOf := bal.AsOf.Time()', 'asOf := pay.AsOf.Time()')])
x('CG23 платежей нет', [('outflows := known.Outflows', 'var outflows [cashGapWindowDays + 1]int64')])
x('CG24 сроки без суммы не в оговорке', [('UnknownAmountDeadlines: known.UnknownAmountDeadlines,', 'UnknownAmountDeadlines: 0,')])
x('CG25 кредиторка без срока (число) не в оговорке', [('UndatedPayablesCount:   known.UndatedPayablesCount,', 'UndatedPayablesCount:   0,')])
x('CG26 кредиторка без срока (сумма) не в оговорке', [('UndatedPayablesKopecks: known.UndatedPayablesKopecks,', 'UndatedPayablesKopecks: 0,')])
x('CG27 дебиторка без срока считается вдвое', [('gaps.UndatedReceivablesCount++', 'gaps.UndatedReceivablesCount += 2')])
x('CG28 дебиторка без срока: суммы не складываются', [('gaps.UndatedReceivablesKopecks += r.AmountKopecks', 'gaps.UndatedReceivablesKopecks = r.AmountKopecks')])
x('CG29 дебиторка за окном: день 30 не учитывается', [('if days > cashGapWindowDays {\n\t\t\tcontinue', 'if days >= cashGapWindowDays {\n\t\t\tcontinue')])
x('CG30 дебиторка за окном учитывается', [('if days > cashGapWindowDays {\n\t\t\tcontinue\n\t\t}\n', '')])
x('CG31 поступления одного дня не складываются', [('inflows[max(days, 0)] += r.AmountKopecks', 'inflows[max(days, 0)] = r.AmountKopecks')])
x('CG32 просроченная дебиторка не учитывается', [('inflows[max(days, 0)] += r.AmountKopecks', 'if days >= 0 {\n\t\t\tinflows[days] += r.AmountKopecks\n\t\t}')])
x('CG33 просроченная дебиторка оплачена в день 1', [('inflows[max(days, 0)] += r.AmountKopecks', 'inflows[max(days, 1)] += r.AmountKopecks')])
x('CG34 оптимистичный сценарий без поступлений', [('withRec := runCashGap(bal.BalanceKopecks, &outflows, &inflows)', 'withRec := runCashGap(bal.BalanceKopecks, &outflows, &noInflows)')])
x('CG35 сценарий без дебиторки с поступлениями', [('withoutRec := runCashGap(bal.BalanceKopecks, &outflows, &noInflows)', 'withoutRec := runCashGap(bal.BalanceKopecks, &outflows, &inflows)')])
x('CG36 оговорки при их отсутствии', [('if gaps.any() {', 'if !gaps.any() {')])
x('CG37 правило не отмечено как оценённое', [('res := Result{Evaluated: true}', 'res := Result{Evaluated: false}')])
x('CG38 разрыв в день 0 с дебиторкой не флаг', [('case withRec.firstGap >= 0:', 'case withRec.firstGap > 0:')])
x('CG39 разрыв в день 0 без дебиторки не флаг', [('case withoutRec.firstGap >= 0:', 'case withoutRec.firstGap > 0:')])
x('CG40 уровень «с дебиторкой» вместо «без»', [('tier, scenario = TierWithoutReceivables, withoutRec', 'tier, scenario = TierWithReceivables, withoutRec')])
x('CG41 уровень «без дебиторки» вместо «с»', [('tier, scenario, in = TierWithReceivables, withRec, &inflows', 'tier, scenario, in = TierWithoutReceivables, withRec, &inflows')])
x('CG42 поступления флага «с дебиторкой» нулевые', [('tier, scenario, in = TierWithReceivables, withRec, &inflows', 'tier, scenario, in = TierWithReceivables, withRec, &noInflows')])
x('CG43 платежи флага — поступления', [('OutflowsKopecks:   sum(&outflows),', 'OutflowsKopecks:   sum(in),')])
x('CG44 поступления флага — платежи', [('InflowsKopecks:    sum(in),', 'InflowsKopecks:    sum(&outflows) + 0*sum(in),')])
x('CG45 минимум в факты не попадает', [('MinBalanceKopecks: scenario.min,', 'MinBalanceKopecks: 0,')])
x('CG46 дата разрыва на день позже', [('scenario.firstGap)),', 'scenario.firstGap+1)),')])
x('CG47 вес флага с минусом', [('NewFlag(RuleCashGap, tier, "", -scenario.min, facts)', 'NewFlag(RuleCashGap, tier, "", scenario.min, facts)')])
x('CG48 остаток не попадает в факты', [('BalanceKopecks:    bal.BalanceKopecks,', 'BalanceKopecks:    0,')])
x('CG49 окно в фактах на день короче', [('WindowDays:        cashGapWindowDays,', 'WindowDays:        cashGapWindowDays - 1,')])
x('CG50 оговорка без данных', [('Facts: gaps}}', 'Facts: IncompleteCashGapFacts{}}}')])
x('CG51 пробелы данных не во флаге', [('Incomplete:        gaps,', 'Incomplete:        IncompleteCashGapFacts{},')])
x('CG52 пробелы не обнаруживаются', [('func (f IncompleteCashGapFacts) any() bool { return f != IncompleteCashGapFacts{} }', 'func (f IncompleteCashGapFacts) any() bool { return f == IncompleteCashGapFacts{} }')])
x('CG53 сумма платежей не накапливается', [('total += v', 'total = v')])
x('CG54 без флага оговорки теряются', [('\tdefault:\n\t\treturn res\n', '\tdefault:\n\t\treturn Result{Evaluated: true}\n')])
M = [m for m in M if m]


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def test_cmd(pkgs):
    return ['go', 'test'] + pkgs + ['-count=1', '-p', '1', '-timeout', '300s']


def main():
    allpk = sorted({p for m in M for p in m[3]})
    base = run(test_cmd(allpk))
    if base.returncode != 0:
        print('базовые тесты красные: мутации не запускались', flush=True)
        print('\n'.join(l for l in (base.stdout + base.stderr).splitlines() if l.startswith(('--- FAIL', 'FAIL', 'panic'))), flush=True)
        sys.exit(1)
    files = sorted({m[0] for m in M})
    orig = {f: open(f, encoding='utf-8').read() for f in files}
    for f in files:
        shutil.copy(f, f + '.orig')
    try:
        for fname, name, pairs, pkgs in M:
            if len(sys.argv) > 1 and not name.startswith(tuple(sys.argv[1:])):
                continue
            text, bad = orig[fname], None
            for p in pairs:
                old, new = p[0], p[1]
                want = p[2] if len(p) > 2 else 1
                if text.count(old) != want:
                    bad = 'шаблон найден %d раз' % text.count(old)
                    break
                text = text.replace(old, new)
            if bad:
                print('ШАБЛОН НЕ НАЙДЕН   %s (%s)' % (name, bad), flush=True)
                continue
            open(fname, 'w', encoding='utf-8').write(text)
            try:
                if run(['go', 'vet', './...']).returncode != 0:
                    print('НЕ КОМПИЛИРУЕТСЯ   %s' % name, flush=True)
                    continue
                out = run(test_cmd(pkgs))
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
