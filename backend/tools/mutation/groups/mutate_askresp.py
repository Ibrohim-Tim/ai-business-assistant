# -*- coding: utf-8 -*-
import os, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
H = B + '/internal/handlers/assistant.go'

# Мутанты на askResponseOf (handlers/assistant.go). Поле cap в make(..., 0, len(...)) наблюдаемо только
# как capacity, поэтому мутанта на него нет: эквивалент (equivalents_journal.md).
FIND = 'AskFindingReply{Kind: string(f.Kind), Text: f.Text}'
M = [
 (H, "AR1 Status копируется пустой строкой", [("Status:   string(answer.Status),", 'Status:   "",')]),
 (H, "AR2 Report копируется пустой строкой", [("Report:   string(answer.Report),", 'Report:   "",')]),
 (H, "AR3 Source копируется пустой строкой", [("Source:   string(answer.Source),", 'Source:   "",')]),
 (H, "AR4 Kind находки пустой", [(FIND, 'AskFindingReply{Kind: "", Text: f.Text}')]),
 (H, "AR5 Text находки пустой", [(FIND, 'AskFindingReply{Kind: string(f.Kind), Text: ""}')]),
 (H, "AR6 Kind и Text поменяны местами", [(FIND, 'AskFindingReply{Kind: f.Text, Text: string(f.Kind)}')]),
 (H, "AR7 цикл по находкам обрывается после первой", [("resp.Findings = append(resp.Findings, " + FIND + ")", "resp.Findings = append(resp.Findings, " + FIND + ")\n\t\tbreak")]),
 (H, "AR8 другой формат даты as_of", [('asOf := answer.AsOf.Time().Format("2006-01-02")', 'asOf := answer.AsOf.Time().Format("02.01.2006")')]),
 (H, "AR9 Notes заменены пустым списком", [("Notes:    nonNil(answer.Notes),", "Notes:    []string{},")]),
]


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def main():
    base = run(['go', 'test', './internal/handlers', '-race', '-count=1', '-timeout', '240s'])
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
                if run(['go', 'vet', './...']).returncode != 0:
                    print('НЕ КОМПИЛИРУЕТСЯ   %s' % name, flush=True)
                    continue
                out = run(['go', 'test', './internal/handlers', '-race', '-count=1', '-timeout', '240s'])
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
