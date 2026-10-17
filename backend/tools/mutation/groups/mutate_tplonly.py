# -*- coding: utf-8 -*-
import os, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
TEXT = B + '/internal/insights/text.go'

PROFIT = 'повторяет шаблон.\n\t\tTemplateOnly: true,'
SEASONAL = 'Выгоды от модели нет.\n\t\tTemplateOnly: true,'

M = [
 ('T1 «прибыль падает»: флаг снят', PROFIT, 'повторяет шаблон.\n\t\tTemplateOnly: false,'),
 ('T2 «сезонный спад»: флаг снят у обоих вариантов', SEASONAL, 'Выгоды от модели нет.\n\t\tTemplateOnly: false,'),
 ('T3 «сезонный спад»: флаг только у одного года (как было)', SEASONAL, 'Выгоды от модели нет.\n\t\tTemplateOnly: len(facts.Years) <= 1,'),
 ('T4 «сезонный спад»: флаг только у двух лет', SEASONAL, 'Выгоды от модели нет.\n\t\tTemplateOnly: len(facts.Years) > 1,'),
 ('T5 «прибыль падает»: флаг зависит от длины серии', PROFIT, 'повторяет шаблон.\n\t\tTemplateOnly: facts.Declines > 3,'),
]

TESTS = ['./internal/insights', './internal/handlers', './internal/router']


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def main():
    base = run(['go', 'test'] + TESTS + ['-race', '-count=1', '-timeout', '300s'])
    if base.returncode != 0:
        print('базовые тесты красные: мутации не запускались', flush=True)
        print('\n'.join(l for l in (base.stdout + base.stderr).splitlines() if l.startswith(('--- FAIL', 'FAIL', 'panic'))), flush=True)
        sys.exit(1)
    orig = open(TEXT, encoding='utf-8').read()
    for _, old, _n in M:
        assert orig.count(old) == 1, old
    shutil.copy(TEXT, TEXT + '.orig')
    try:
        for name, old, new in M:
            open(TEXT, 'w', encoding='utf-8').write(orig.replace(old, new, 1))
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
                open(TEXT, 'w', encoding='utf-8').write(orig)
    finally:
        shutil.copy(TEXT + '.orig', TEXT)
        os.remove(TEXT + '.orig')
    print('файл восстановлен' if open(TEXT, encoding='utf-8').read() == orig else 'ОШИБКА: файл отличается', flush=True)


main()
