# -*- coding: utf-8 -*-
import os, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
PERIOD = B + '/internal/reports/period.go'
HANDLER = B + '/internal/handlers/assistant.go'
ASK = B + '/internal/insights/ask.go'
CAT = B + '/internal/insights/category.go'

T_REPORTS = ['./internal/reports', './internal/handlers']
T_HANDLER = ['./internal/handlers', './internal/router']
T_INSIGHTS = ['./internal/insights']
T_ALL = ['./internal/insights', './internal/handlers', './internal/router', './internal/reports']

CASE = '\t\tcase report.HasPeriod() && reports.CheckPeriodSyntax(req.Period) != nil:\n'

# (файл, имя, [(старое, новое)], пакеты тестов)
M = [
 # --- handler: проверка формата period у expenses и profit ---
 (HANDLER, 'H1 формат period не проверяется', [(CASE, '\t\tcase report.HasPeriod() && false && reports.CheckPeriodSyntax(req.Period) != nil:\n')], T_HANDLER),
 (HANDLER, 'H2 формат проверяется только у expenses', [('case report.HasPeriod() && reports.CheckPeriodSyntax', 'case report == insights.ReportExpenses && reports.CheckPeriodSyntax')], T_HANDLER),
 (HANDLER, 'H3 формат проверяется только у profit', [('case report.HasPeriod() && reports.CheckPeriodSyntax', 'case report == insights.ReportProfit && reports.CheckPeriodSyntax')], T_HANDLER),
 (HANDLER, 'H4 формат проверяется после «не реализован»', [(
     CASE + '\t\t\t// Формат проверяется до обращения к данным; месяц позже as_of отвергнет сам отчёт.\n\t\t\treturn AskResponse{}, badRequest("invalid_period")\n\t\tcase !report.Implemented():\n\t\t\treturn AskResponse{}, &requestError{status: http.StatusNotImplemented, code: "not_implemented"}\n',
     '\t\tcase !report.Implemented():\n\t\t\treturn AskResponse{}, &requestError{status: http.StatusNotImplemented, code: "not_implemented"}\n' + CASE + '\t\t\t// Формат проверяется до обращения к данным; месяц позже as_of отвергнет сам отчёт.\n\t\t\treturn AskResponse{}, badRequest("invalid_period")\n')], T_HANDLER),
 (HANDLER, 'H5 пробелы вокруг period обрезаются', [('reports.CheckPeriodSyntax(req.Period) != nil:', 'reports.CheckPeriodSyntax(strings.TrimSpace(req.Period)) != nil:'), ('\t"io"\n', '\t"io"\n\t"strings"\n')], T_HANDLER),
 (HANDLER, 'H6 регистр period не учитывается', [('reports.CheckPeriodSyntax(req.Period) != nil:', 'reports.CheckPeriodSyntax(strings.ToLower(req.Period)) != nil:'), ('\t"io"\n', '\t"io"\n\t"strings"\n')], T_HANDLER),
 (HANDLER, 'H7 пустой period считается неверным', [('reports.CheckPeriodSyntax(req.Period) != nil:', '(req.Period == "" || reports.CheckPeriodSyntax(req.Period) != nil):')], T_HANDLER),
 (HANDLER, 'H8 неверный period даёт другой код', [(
     CASE + '\t\t\t// Формат проверяется до обращения к данным; месяц позже as_of отвергнет сам отчёт.\n\t\t\treturn AskResponse{}, badRequest("invalid_period")',
     CASE + '\t\t\t// Формат проверяется до обращения к данным; месяц позже as_of отвергнет сам отчёт.\n\t\t\treturn AskResponse{}, badRequest("invalid_report")')], T_HANDLER),
 (HANDLER, 'H9 неверный period даёт 501', [(
     CASE + '\t\t\t// Формат проверяется до обращения к данным; месяц позже as_of отвергнет сам отчёт.\n\t\t\treturn AskResponse{}, badRequest("invalid_period")',
     CASE + '\t\t\t// Формат проверяется до обращения к данным; месяц позже as_of отвергнет сам отчёт.\n\t\t\treturn AskResponse{}, &requestError{status: http.StatusNotImplemented, code: "not_implemented"}')], T_HANDLER),
 (HANDLER, 'H10 period у отчёта без периода разрешён', [('\t\tcase !report.HasPeriod() && req.Period != "":\n', '\t\tcase false:\n')], T_HANDLER),

 # --- reports: формат и границы period ---
 (PERIOD, 'R1 формат не проверяется', [('\t_, err := ParsePeriod(raw, farFuture)\n\treturn err\n', '\t_, _ = ParsePeriod(raw, farFuture)\n\treturn nil\n')], T_REPORTS),
 (PERIOD, 'R2 «далёкое будущее» — 2030 год', [('time.Date(9999, time.December, 31, 0, 0, 0, 0, time.UTC)', 'time.Date(2030, time.December, 31, 0, 0, 0, 0, time.UTC)')], T_REPORTS),
 (PERIOD, 'R3 «далёкое будущее» — 2026 год', [('time.Date(9999, time.December, 31, 0, 0, 0, 0, time.UTC)', 'time.Date(2026, time.December, 31, 0, 0, 0, 0, time.UTC)')], T_REPORTS),
 (PERIOD, 'R4 минимальный год 1999', [('minPeriodYear = 2000', 'minPeriodYear = 1999')], T_REPORTS),
 (PERIOD, 'R5 минимальный год 2001', [('minPeriodYear = 2000', 'minPeriodYear = 2001')], T_REPORTS),
 (PERIOD, 'R6 год проверяется нестрого', [('t.Year() < minPeriodYear', 't.Year() <= minPeriodYear')], T_REPORTS),
 (PERIOD, 'R7 будущий месяц не отвергается', [('\t\tif first.After(current) {\n\t\t\treturn Period{}, ErrInvalidPeriod\n\t\t}\n', '')], T_REPORTS),
 (PERIOD, 'R8 текущий месяц отвергается', [('if first.After(current) {', 'if !first.Before(current) {')], T_REPORTS),
 (PERIOD, 'R9 прошлый месяц — минус два', [('first = current.AddDate(0, -1, 0)', 'first = current.AddDate(0, -2, 0)')], T_REPORTS),
 (PERIOD, 'R10 прошлый месяц — минус 30 дней (январь)', [('first = current.AddDate(0, -1, 0)', 'first = monthStart(current.AddDate(0, 0, -30))')], T_REPORTS),
 (PERIOD, 'R11 пустой period отвергается', [('\tcase "", PeriodThisMonth:\n', '\tcase PeriodThisMonth:\n')], T_REPORTS),
 (PERIOD, 'R12 месяц без нуля принимается', [('time.Parse("2006-01", raw)', 'time.Parse("2006-1", raw)')], T_REPORTS),
 (PERIOD, 'R13 регистр ключевых слов не учитывается', [('\tswitch raw {\n', '\tswitch strings.ToLower(raw) {\n'), ('import (\n\t"errors"\n', 'import (\n\t"errors"\n\t"strings"\n')], T_REPORTS),
 (PERIOD, 'R14 пробелы вокруг period обрезаются', [('\tswitch raw {\n', '\tswitch strings.TrimSpace(raw) {\n'), ('import (\n\t"errors"\n', 'import (\n\t"errors"\n\t"strings"\n')], T_REPORTS),
 (PERIOD, 'R15 CheckPeriodSyntax не передаёт период', [('_, err := ParsePeriod(raw, farFuture)', '_, err := ParsePeriod("", farFuture)')], T_REPORTS),

 # --- Ask: period ---
 (ASK, 'A2 period отвергается у отчётов с периодом', [('if period != "" && !report.HasPeriod() {', 'if period != "" && report.HasPeriod() {')], T_INSIGHTS),
 (ASK, 'A3 period отвергается и пустой', [('if period != "" && !report.HasPeriod() {', 'if !report.HasPeriod() {')], T_INSIGHTS),

 # --- порог скачка ---
 (CAT, 'S1 порог скачка 9999', [('const categorySpikeBps = 10_000', 'const categorySpikeBps = 9_999')], T_INSIGHTS),
 (CAT, 'S2 порог скачка 10001', [('const categorySpikeBps = 10_000', 'const categorySpikeBps = 10_001')], T_INSIGHTS),
 (CAT, 'S3 скачок нестрогий → строгий', [('delta*10_000 >= categorySpikeBps*base', 'delta*10_000 > categorySpikeBps*base')], T_INSIGHTS),
 (CAT, 'S4 скачок: множитель 10001', [('delta*10_000 >= categorySpikeBps*base', 'delta*10_001 >= categorySpikeBps*base')], T_INSIGHTS),
 (CAT, 'S5 скачок от модуля изменения', [('delta*10_000 >= categorySpikeBps*base', 'abs64(delta)*10_000 >= categorySpikeBps*base')], T_INSIGHTS),
 (CAT, 'S6 порог изменения 1499', [('const categoryChangeBps = 1500', 'const categoryChangeBps = 1499')], T_INSIGHTS),
 (CAT, 'S7 порог изменения 1501', [('const categoryChangeBps = 1500', 'const categoryChangeBps = 1501')], T_INSIGHTS),
 (CAT, 'S8 изменение нестрогое', [('abs64(delta)*10_000 > categoryChangeBps*base', 'abs64(delta)*10_000 >= categoryChangeBps*base')], T_INSIGHTS),
 (CAT, 'S9 изменение без модуля', [('abs64(delta)*10_000 > categoryChangeBps*base', 'delta*10_000 > categoryChangeBps*base')], T_INSIGHTS),
 (CAT, 'S10 новая категория не скачок', [('return categoryChange{tier: TierSpike, dir: 1, new: true}, true', 'return categoryChange{tier: TierChange, dir: 1, new: true}, true')], T_INSIGHTS),
 (CAT, 'S11 исчезнувшая категория не скачок', [('return categoryChange{tier: TierSpike, dir: -1, gone: true}, true', 'return categoryChange{tier: TierChange, dir: -1, gone: true}, true')], T_INSIGHTS),
 (CAT, 'S12 направление снижения перепутано', [('\t\tdir := 1\n\t\tif delta < 0 {\n\t\t\tdir = -1\n\t\t}', '\t\tdir := -1\n\t\tif delta < 0 {\n\t\t\tdir = 1\n\t\t}')], T_INSIGHTS),
 (CAT, 'S13 обе нулевые категории — находка', [('\tcase cur == 0 && base == 0:\n\t\treturn categoryChange{}, false\n', '')], T_INSIGHTS),
]


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def main():
    base = run(['go', 'test'] + T_ALL + ['./internal/llm', '-race', '-count=1', '-timeout', '300s'])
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
                target = text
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
