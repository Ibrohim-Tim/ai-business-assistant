# -*- coding: utf-8 -*-
import os, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
TEXT = B + '/internal/insights/text.go'
LINE = 'TemplateOnly: f.Tier == TierOver30,'

M = [
 ('O1 флаг снят', LINE, 'TemplateOnly: false,'),
 ('O2 флаг не на том уровне (60 вместо 30)', LINE, 'TemplateOnly: f.Tier == TierOver60,'),
 ('O3 флаг на обоих уровнях', LINE, 'TemplateOnly: true,'),
 ('O4 условие перевёрнуто', LINE, 'TemplateOnly: f.Tier != TierOver30,'),
 ('O5 флаг на всём правиле', LINE, 'TemplateOnly: f.Rule == RuleReceivableOverdue,'),
 ('O6 флаг на другом правиле', LINE, 'TemplateOnly: f.Tier == TierOver30 || f.Rule == RuleCashGap,'),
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
    assert orig.count(LINE) == 1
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
