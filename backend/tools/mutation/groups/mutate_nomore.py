# -*- coding: utf-8 -*-
import os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
LLM = B + '/internal/insights/llm.go'
src = open(LLM, encoding='utf-8').read()

M = []

# --- по мутации на каждую стоп-основу ---
FAM = src[src.index('var noMoreStopStems = []string{'):]
FAM = FAM[:FAM.index('\n}\n') + 3]
stems = re.findall(r'"([^"]+)"', FAM)
for i, stem in enumerate(stems):
    for pat, repl in (('"%s", ' % stem, ''), (', "%s",\n' % stem, ',\n'), (', "%s"}' % stem, '}')):
        if FAM.count(pat) == 1:
            new = FAM.replace(pat, repl, 1)
            break
    else:
        raise SystemExit('основа не найдена: ' + stem)
    M.append((LLM, 'S%d основа «%s» убрана из стоп-списка' % (i + 1, stem), [(FAM, new)]))

GUARD = 'if !p.AllowNoMore || p.Meaning.Direction != DirectionDown {'
PAIR = '(ws[i+1] == "не" || ws[i+1] == "нет")'
M += [
 (LLM, 'N1 функция не подключена к проверке направления', [('range dropAllowedNoMore(words(body), p) {', 'range words(body) {')]),
 (LLM, 'N2 признак AllowNoMore не читается', [(GUARD, 'if p.Meaning.Direction != DirectionDown {')]),
 (LLM, 'N3 направление не читается (ожидаемо эквивалент)', [(GUARD, 'if !p.AllowNoMore {')]),
 (LLM, 'N4 условие направления инвертировано', [(GUARD, 'if !p.AllowNoMore || p.Meaning.Direction != DirectionUp {')]),
 (LLM, 'N5 основа «больше» заменена другой', [('hasPrefixAny(w, []string{"больше"}) && i+1 < len(ws)', 'hasPrefixAny(w, []string{"выше"}) && i+1 < len(ws)')]),
 (LLM, 'N6 граница слов: паника в конце текста', [('&& i+1 < len(ws) &&', '&& i+1 <= len(ws) &&')]),
 (LLM, 'N7 слово «не» убрано из пары', [(PAIR, '(ws[i+1] == "нет")')]),
 (LLM, 'N8 слово «нет» убрано из пары', [(PAIR, '(ws[i+1] == "не")')]),
 (LLM, 'N9 «не» ищется по началу слова', [(PAIR, '(strings.HasPrefix(ws[i+1], "не") || ws[i+1] == "нет")')]),
 (LLM, 'N10 «нет» ищется по началу слова', [(PAIR, '(ws[i+1] == "не" || strings.HasPrefix(ws[i+1], "нет"))')]),
 (LLM, 'N11 окно пустое', [('end := i + 2 + noMoreWindow', 'end := i + noMoreWindow')]),
 (LLM, 'N12 окно в одно слово', [('const noMoreWindow = 2', 'const noMoreWindow = 1')]),
 (LLM, 'N13 окно в три слова', [('const noMoreWindow = 2', 'const noMoreWindow = 3')]),
 (LLM, 'N14 окно начинается со второго слова', [('for j := i + 2; j < end; j++ {', 'for j := i + 3; j < end; j++ {')]),
 (LLM, 'N15 окно не ограничено длиной текста', [('\t\t\tif end > len(ws) {\n\t\t\t\tend = len(ws)\n\t\t\t}\n', '')]),
 (LLM, 'N16 стоп-признак изначально включён', [('stop := false', 'stop := true')]),
 (LLM, 'N17 условие стоп-основы инвертировано', [('\t\t\tif !stop {\n\t\t\t\tcontinue\n\t\t\t}\n', '\t\t\tif stop {\n\t\t\t\tcontinue\n\t\t\t}\n')]),
 (LLM, 'N18 стоп-список заменён на downStems', [('hasPrefixAny(ws[j], noMoreStopStems)', 'hasPrefixAny(ws[j], downStems)')]),
 (LLM, 'N19 стоп-список заменён на upStems', [('hasPrefixAny(ws[j], noMoreStopStems)', 'hasPrefixAny(ws[j], upStems)')]),
 (LLM, 'N20 слова не возвращаются', [('\t\tout = append(out, w)\n', '')]),
 (LLM, 'N21 после разрешённого оборота обработка слов обрывается', [('\t\t\t\tcontinue\n\t\t\t}\n\t\t}\n\t\tout = append(out, w)', '\t\t\t\tbreak\n\t\t\t}\n\t\t}\n\t\tout = append(out, w)')]),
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
