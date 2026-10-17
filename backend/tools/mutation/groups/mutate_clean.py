# -*- coding: utf-8 -*-
import os, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
ASK = B + '/internal/insights/ask.go'

M = [
 (ASK, 'C1 предел меньше двух не отвергается', [('\tif maxRunes < 2 {\n\t\tpanic(fmt.Sprintf("insights: cleanClientText вызван с maxRunes = %d", maxRunes))\n\t}\n', '')]),
 (ASK, 'C2 предел один допускается', [('if maxRunes < 2 {', 'if maxRunes < 1 {')]),
 (ASK, 'C3 предел три отвергается', [('if maxRunes < 2 {', 'if maxRunes < 3 {')]),
 (ASK, 'C4 невидимые символы не убираются', [('\t\tif unicode.Is(unicode.Cf, r) {\n\t\t\tcontinue\n\t\t}\n', '')]),
 (ASK, 'C5 невидимые символы превращаются в пробел', [('\t\tif unicode.Is(unicode.Cf, r) {\n\t\t\tcontinue\n\t\t}\n', '\t\tif unicode.Is(unicode.Cf, r) {\n\t\t\tpendingSpace = b.Len() > 0\n\t\t\tcontinue\n\t\t}\n')]),
 (ASK, 'C6 убирается только нулевой пробел', [('if unicode.Is(unicode.Cf, r) {\n\t\t\tcontinue', "if r == '\\u200b' {\n\t\t\tcontinue")]),
 (ASK, 'C7 пробелы не сводятся', [('unicode.IsSpace(r) || unicode.IsControl(r)', 'unicode.IsControl(r)')]),
 (ASK, 'C8 управляющие символы остаются', [('unicode.IsSpace(r) || unicode.IsControl(r)', 'unicode.IsSpace(r)')]),
 (ASK, 'C9 пробел в начале остаётся', [('pendingSpace = b.Len() > 0', 'pendingSpace = true')]),
 (ASK, 'C10 пробел перед текстом не ставится', [('\t\t\tb.WriteRune(\' \')\n', '')]),
 (ASK, 'C11 пустой текст не заменяется', [('\tif text == "" {\n\t\treturn fallback, false\n\t}\n', '')]),
 (ASK, 'C12 замена всегда константа', [('return fallback, false', 'return "без названия", false')]),
 (ASK, 'C13 замена помечена усечённой', [('return fallback, false', 'return fallback, true')]),
 (ASK, 'C14 предел нестрогий', [('len(runes) > maxRunes', 'len(runes) >= maxRunes')]),
 (ASK, 'C15 предел на руну больше', [('len(runes) > maxRunes', 'len(runes) > maxRunes+1')]),
 (ASK, 'C16 усечение без места для многоточия', [('runes[:maxRunes-1]', 'runes[:maxRunes]')]),
 (ASK, 'C17 усечение слишком короткое', [('runes[:maxRunes-1]', 'runes[:maxRunes-2]')]),
 (ASK, 'C18 усечение без многоточия', [('+ "…", true', '+ "", true')]),
 (ASK, 'C19 пробел перед многоточием остаётся', [('strings.TrimRight(string(runes[:maxRunes-1]), " ")', 'string(runes[:maxRunes-1])')]),
 (ASK, 'C20 усечение по байтам', [('len(runes) > maxRunes', 'len(text) > maxRunes')]),
 (ASK, 'C21 усечённый признак всегда false', [('+ "…", true', '+ "…", false')]),
 (ASK, 'C22 вызов сроков с другим пределом', [('cleanClientText(first.Title, deadlineTitleRunes, deadlineNoTitle)', 'cleanClientText(first.Title, deadlineTitleRunes+1, deadlineNoTitle)')]),
 (ASK, 'C23 вызов сроков с другой заменой', [('cleanClientText(first.Title, deadlineTitleRunes, deadlineNoTitle)', 'cleanClientText(first.Title, deadlineTitleRunes, "")')]),
 (ASK, 'C24 текст сроков не очищается', [('cleanClientText(first.Title, deadlineTitleRunes, deadlineNoTitle)', 'first.Title, false')]),
]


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
