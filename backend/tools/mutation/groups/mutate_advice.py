# -*- coding: utf-8 -*-
import os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
LLM = B + '/internal/insights/llm.go'
src = open(LLM, encoding='utf-8').read()

LIST = 'var adviceStems = []string{"требуется", "немедленн", "действий", "рекоменд"}'
LOOP = '\tfor _, stem := range adviceStems {'
BLOCK = ('\t// Совет: общий список основ действует у любой фразы (после запретов фразы, до якорей).\n'
         '\tfor _, stem := range adviceStems {\n'
         '\t\tif containsStem(normalized, normalizeForAnchors(stem)) {\n'
         '\t\t\treturn "", RejectAdvice\n'
         '\t\t}\n'
         '\t}\n')
COND = '\t\tif containsStem(normalized, normalizeForAnchors(stem)) {\n\t\t\treturn "", RejectAdvice'
ANCHORS_END = '\t\t\treturn "", RejectMissingAnchor\n\t\t}\n\t}\n'
NORM = '\tnormalized := normalizeForAnchors(text)\n'


def lst(*stems):
    return 'var adviceStems = []string{' + ', '.join('"%s"' % s for s in stems) + '}'


M = [
 (LLM, 'A1 список не проверяется', [(LOOP, '\tfor _, stem := range []string(nil) {')]),
 (LLM, 'A2 основа «требуется» убрана', [(LIST, lst('немедленн', 'действий', 'рекоменд'))]),
 (LLM, 'A3 основа «немедленн» убрана', [(LIST, lst('требуется', 'действий', 'рекоменд'))]),
 (LLM, 'A4 основа «действий» убрана', [(LIST, lst('требуется', 'немедленн', 'рекоменд'))]),
 (LLM, 'A5 основа «рекоменд» убрана', [(LIST, lst('требуется', 'немедленн', 'действий'))]),
 (LLM, 'A6 список пуст', [(LIST, lst())]),
 (LLM, 'A7 основы заменены другой', [(LIST, lst('срочн'))]),
 (LLM, 'A8 основа сужена до «немедленно»', [(LIST, lst('требуется', 'немедленно', 'действий', 'рекоменд'))]),
 (LLM, 'A9 основа расширена до «действ»', [(LIST, lst('требуется', 'немедленн', 'действ', 'рекоменд'))]),
 (LLM, 'A10 основа расширена до «треб»', [(LIST, lst('треб', 'немедленн', 'действий', 'рекоменд'))]),
 (LLM, 'A11 основа сужена до «рекомендуем»', [(LIST, lst('требуется', 'немедленн', 'действий', 'рекомендуем'))]),
 (LLM, 'A12 основа ищется внутри слова', [(COND, COND.replace('containsStem(normalized', 'strings.Contains(normalized'))]),
 (LLM, 'A13 сравнение с исходным регистром', [(COND, COND.replace('containsStem(normalized', 'containsStem(text'))]),
 (LLM, 'A14 причина отказа missing_anchor', [('\t\t\treturn "", RejectAdvice', '\t\t\treturn "", RejectMissingAnchor')]),
 (LLM, 'A15 значение причины подменено', [('Rejection = "advice"', 'Rejection = "advise"')]),
 (LLM, 'A16 совет проверяется до запретов', [(BLOCK, ''), (NORM, NORM + BLOCK)]),
 (LLM, 'A17 совет проверяется после якорей', [(BLOCK, ''), (ANCHORS_END, ANCHORS_END + BLOCK)]),
 (LLM, 'A18 проверяется только первая основа', [(LOOP, '\tfor _, stem := range adviceStems[:1] {')]),
 (LLM, 'A19 совет только у фраз без своих запретов', [(COND, COND.replace('\t\tif containsStem(', '\t\tif len(p.Forbidden) == 0 && containsStem('))]),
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
    orig = open(LLM, encoding='utf-8').read()
    shutil.copy(LLM, LLM + '.orig')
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
            open(LLM, 'w', encoding='utf-8').write(text)
            try:
                if run(['go', 'vet', './...']).returncode != 0:
                    print('НЕ КОМПИЛИРУЕТСЯ   %s' % name, flush=True)
                    continue
                out = run(['go', 'test'] + TESTS + ['-race', '-count=1', '-timeout', '240s'])
                body = out.stdout + out.stderr
                first = next((l for l in body.splitlines() if l.startswith('--- FAIL') or l.startswith('panic')), '')
                print(('ПОЙМАНА            ' if out.returncode != 0 and first else 'НЕ ПОЙМАНА         ') + name + ': ' + first, flush=True)
            finally:
                open(LLM, 'w', encoding='utf-8').write(orig)
    finally:
        shutil.copy(LLM + '.orig', LLM)
        os.remove(LLM + '.orig')
    print('файл восстановлен' if open(LLM, encoding='utf-8').read() == orig else 'ОШИБКА: файл отличается', flush=True)


main()
