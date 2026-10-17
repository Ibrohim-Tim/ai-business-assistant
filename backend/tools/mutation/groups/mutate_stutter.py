# -*- coding: utf-8 -*-
import os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
LLM = B + '/internal/insights/llm.go'
src = open(LLM, encoding='utf-8').read()

M = []

# --- семейства единиц: по мутации на основу ---
FAM = src[src.index('var unitFamilies = [][]string{'):]
FAM = FAM[:FAM.index('\n}\n') + 3]
stems = re.findall(r'"([^"]+)"', FAM)
for i, stem in enumerate(stems):
    for pat, repl in (('"%s", ' % stem, ''), (', "%s"}' % stem, '}'), ('{"%s"}' % stem, '{}')):
        if FAM.count(pat) == 1:
            new = FAM.replace(pat, repl, 1)
            break
    else:
        raise SystemExit('основа не найдена: ' + stem)
    M.append((LLM, 'U%d основа «%s» убрана из семейства' % (i + 1, stem), [(FAM, new)]))

# --- знаки, разрывающие соседство: по мутации на знак ---
MARKS = ',.;:!?…—–-'
call = 'strings.ContainsRune(",.;:!?…—–-", trailing)'
for i, ch in enumerate(MARKS):
    M.append((LLM, 'B%d знак «%s» не разрывает соседство' % (i + 1, ch),
              [(call, 'strings.ContainsRune("%s", trailing)' % MARKS.replace(ch, '', 1))]))

M += [
 (LLM, "T1 правило не подключено к валидатору", [("if rej := checkRepeats(text, p.Values); rej != \"\" {", "if rej := Rejection(\"\"); rej != \"\" {")]),
 (LLM, "T2 нет приведения регистра", [("word := strings.ToLower(strings.TrimFunc(field, func(r rune) bool {\n\t\t\t\treturn !unicode.IsLetter(r) && !unicode.IsDigit(r) && r != '₽' && r != '%'\n\t\t\t}))", "word := (strings.TrimFunc(field, func(r rune) bool {\n\t\t\t\treturn !unicode.IsLetter(r) && !unicode.IsDigit(r) && r != '₽' && r != '%'\n\t\t\t}))")]),
 (LLM, "T3 ё не приводится к е", [("\t\t\tword = strings.ReplaceAll(word, \"ё\", \"е\")\n", "")]),
 (LLM, "T4 знаки препинания ничего не разрывают", [("breaks := strings.ContainsRune(\",.;:!?…—–-\", trailing)", "breaks := false && strings.ContainsRune(\",.;:!?…—–-\", trailing)")]),
 (LLM, "T5 тире-токен не разрывает соседство", [("\t\t\t\tif len(tokens) > 0 {\n\t\t\t\t\ttokens[len(tokens)-1].breaks = true\n\t\t\t\t}\n", "")]),
 (LLM, "T6 повтор внутри значения тоже ошибка", [("!(prev.value != 0 && prev.value == cur.value)", "true")]),
 (LLM, "T7 слова значения не участвуют в повторе", [("prev.word == cur.word && !(prev.value", "prev.word == cur.word && prev.value == 0 && cur.value == 0 && !(prev.value")]),
 (LLM, "T8 удвоенная единица отключена", [("if prev.value != 0 && cur.value == 0 && sameUnit(", "if false && prev.value != 0 && cur.value == 0 && sameUnit(")]),
 (LLM, "T9 повтор слова отключён", [("if prev.word == cur.word && !(prev.value", "if false && prev.word == cur.word && !(prev.value")]),
 (LLM, "T10 порядок: единица раньше повтора", [("\t\tif prev.word == cur.word && !(prev.value != 0 && prev.value == cur.value) {\n\t\t\treturn RejectStutter\n\t\t}\n\t\tif prev.value != 0 && cur.value == 0 && sameUnit(valueWords[prev.value], cur.word) {\n\t\t\treturn RejectDoubledUnit\n\t\t}\n", "\t\tif prev.value != 0 && cur.value == 0 && sameUnit(valueWords[prev.value], cur.word) {\n\t\t\treturn RejectDoubledUnit\n\t\t}\n\t\tif prev.word == cur.word && !(prev.value != 0 && prev.value == cur.value) {\n\t\t\treturn RejectStutter\n\t\t}\n")]),
 (LLM, "T11 семейства смешиваются", [("\t\t\tif startsWithAny(vw, family) {", "\t\t\tif vw != \"\" {")]),
 (LLM, "T12 слово модели не из семейства тоже ошибка", [("\t\tif !startsWithAny(word, family) {\n\t\t\tcontinue\n\t\t}\n", "")]),
 (LLM, "T13 удвоенная единица и после значения-значения", [("prev.value != 0 && cur.value == 0 && sameUnit(", "prev.value != 0 && sameUnit(")]),
 (LLM, "T14 разрыв знаком не учитывается", [("\t\tif prev.breaks {\n\t\t\tcontinue\n\t\t}\n", "")]),
 (LLM, "T15 % и ₽ не отделяются от числа", [("\t\traw = strings.NewReplacer(\"%\", \" %\", \"₽\", \" ₽\").Replace(raw)\n", "")]),
 (LLM, "T16 ₽ и % срезаются как знаки", [("&& r != '₽' && r != '%'", "")]),
 (LLM, "T17 причина stutter подменена", [('RejectStutter            Rejection = "stutter"', 'RejectStutter            Rejection = "doubled_unit"')]),
 (LLM, "T18 причина doubled_unit подменена", [('RejectDoubledUnit        Rejection = "doubled_unit"', 'RejectDoubledUnit        Rejection = "stutter"')]),
 (LLM, "T19 значения подставляются не те (по порядку)", [("\t\tnext++\n\t\tadd(values[text[loc[0]:loc[1]]], next)", "\t\tnext++\n\t\tadd(\"\", next)")]),
 (LLM, "T20 числа не считаются словами", [("return !unicode.IsLetter(r) && !unicode.IsDigit(r) && r != '₽' && r != '%'", "return !unicode.IsLetter(r) && r != '₽' && r != '%'")]),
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
