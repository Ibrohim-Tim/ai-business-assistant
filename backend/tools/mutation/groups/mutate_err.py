# -*- coding: utf-8 -*-
import os, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
ASK = B + '/internal/insights/ask.go'
ASSISTANT = B + '/internal/handlers/assistant.go'
SERVE = B + '/internal/handlers/reports.go'

M = [
 (ASK, 'E1 неизвестный отчёт не даёт ошибки вызова', [('\tif !report.Valid() {\n\t\treturn Answer{}, fmt.Errorf("%w: неизвестный тип отчёта %q", ErrBadAskArguments, string(report))\n\t}\n', '')]),
 (ASK, 'E2 period у отчёта без периода не даёт ошибки вызова', [('\tif period != "" && !report.HasPeriod() {\n\t\treturn Answer{}, fmt.Errorf("%w: period %q у отчёта без периода %s", ErrBadAskArguments, period, report)\n\t}\n', '')]),
 (ASK, 'E3 ошибка неизвестного отчёта не заворачивает ErrBadAskArguments', [('fmt.Errorf("%w: неизвестный тип отчёта %q", ErrBadAskArguments, string(report))', 'fmt.Errorf("неизвестный тип отчёта %q (%v)", string(report), ErrBadAskArguments)')]),
 (ASK, 'E4 ошибка period не заворачивает ErrBadAskArguments', [('fmt.Errorf("%w: period %q у отчёта без периода %s", ErrBadAskArguments, period, report)', 'fmt.Errorf("period %q у отчёта без периода %s (%v)", period, report, ErrBadAskArguments)')]),
 (ASK, 'E5 период проверяется и у отчётов с периодом', [('if period != "" && !report.HasPeriod() {', 'if period != "" {')]),
 (ASSISTANT, 'E6 answer глотает ошибку Ask', [('\tif err != nil {\n\t\treturn AskResponse{}, err\n\t}\n\n\treturn askResponseOf', '\tif err != nil {\n\t\treturn AskResponse{}, nil\n\t}\n\n\treturn askResponseOf')]),
 (ASSISTANT, 'E7 answer отвечает 400 на ошибку вызова', [('\tif err != nil {\n\t\treturn AskResponse{}, err\n\t}\n\n\treturn askResponseOf', '\tif err != nil {\n\t\treturn AskResponse{}, badRequest("invalid_request")\n\t}\n\n\treturn askResponseOf')]),
 (SERVE, 'E8 внутренняя ошибка отвечает 400', [('log.Printf("reports %s: %v", name, err)\n\t\tc.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})', 'log.Printf("reports %s: %v", name, err)\n\t\tc.JSON(http.StatusBadRequest, gin.H{"error": "internal_error"})')]),
 (SERVE, 'E9 текст ошибки уходит в ответ', [('log.Printf("reports %s: %v", name, err)\n\t\tc.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})', 'log.Printf("reports %s: %v", name, err)\n\t\tc.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})')]),
 (SERVE, 'E10 текст ошибки не пишется в лог', [('\t\tlog.Printf("reports %s: %v", name, err)\n', '')]),
]


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


TESTS = ['./internal/insights', './internal/handlers', './internal/router']


def main():
    base = run(['go', 'test'] + TESTS + ['-race', '-count=1', '-timeout', '300s'])
    if base.returncode != 0:
        print('базовые тесты красные: мутации не запускались', flush=True)
        print('\n'.join(l for l in (base.stdout + base.stderr).splitlines() if l.startswith(('--- FAIL', 'FAIL', 'panic'))), flush=True)
        sys.exit(1)
    files = sorted({m[0] for m in M})
    orig = {f: open(f, encoding='utf-8').read() for f in files}
    for f in files:
        shutil.copy(f, f + '.orig')
    try:
        for fname, name, pairs in M:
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
                out = run(['go', 'test'] + TESTS + ['-race', '-count=1', '-timeout', '300s'])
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
