# -*- coding: utf-8 -*-
import os, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
TEXT = B + '/internal/insights/text.go'

LIST = 'var runwayForbidden = []string{"немедленн", "действий"}'
RET1 = 'Values: map[string]string{}, Meaning: m, Forbidden: runwayForbidden}\n\tcase facts.Days == 0:'
RET2 = 'это критически мало.", Values: map[string]string{}, Meaning: m, Forbidden: runwayForbidden, TemplateOnly: true}'
RET3 = '\t\tForbidden:    runwayForbidden,\n'
OVER30 = 'TemplateOnly: f.Tier == TierOver30,'
CATEGORY = 'Template: tpl, Values: used, Meaning: m, Anchors: anchors,\n'

M = [
 ('F1 основа «немедленн» удалена', LIST, 'var runwayForbidden = []string{"действий"}'),
 ('F2 основа «действий» удалена', LIST, 'var runwayForbidden = []string{"немедленн"}'),
 ('F3 список пуст', LIST, 'var runwayForbidden = []string{}'),
 ('F4 основы заменены другими (а не добавлены к нужным)', LIST, 'var runwayForbidden = []string{"срочн"}'),
 ('F5 основа сужена до «немедленно»', LIST, 'var runwayForbidden = []string{"немедленно", "действий"}'),
 ('F6 основа расширена до «действ»', LIST, 'var runwayForbidden = []string{"немедленн", "действ"}'),
 ('F7 нет запретов у «остаток нулевой»', RET1, 'Values: map[string]string{}, Meaning: m}\n\tcase facts.Days == 0:'),
 ('F8 нет запретов у «меньше суток»', RET2, 'это критически мало.", Values: map[string]string{}, Meaning: m, TemplateOnly: true}'),
 ('F9 нет запретов у основной формулировки (с днями)', RET3, ''),
 ('F10 основы поставлены у фразы дебитора', OVER30, 'Forbidden: runwayForbidden, TemplateOnly: f.Tier == TierOver30,'),
 ('F11 основы поставлены у фразы категории', CATEGORY, 'Template: tpl, Values: used, Meaning: m, Anchors: anchors, Forbidden: runwayForbidden,\n'),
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
