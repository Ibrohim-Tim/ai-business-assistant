# -*- coding: utf-8 -*-
# Группа others: хвост-оговорка в строках others карточки «Обзора» (FlagNotes, OtherText в text.go и их использование
# в Card, llm.go). Мутанты проверяются только пакетом ./internal/insights (как у группы profit).
import os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
LLM = B + '/internal/insights/llm.go'
TXT = B + '/internal/insights/text.go'

SCOPE_BLOCK = '\tif s := ScopeNote(f); s != "" {\n\t\tnotes = append(notes, s)\n\t}\n'
FORECAST_BLOCK = '\tif s := ForecastNote(f); s != "" {\n\t\tnotes = append(notes, s)\n\t}\n'
JOIN = '\treturn strings.Join(append([]string{PhraseFor(f).Text()}, FlagNotes(f)...), " ")\n'
CHOSEN = '\t\tcard.Notes = append(card.Notes, FlagNotes(*ev.Chosen)...)\n'
OTHERS = '\t\tcard.Others = append(card.Others, OtherText(f))\n'

M = [
 (TXT, 'OT1 FlagNotes без оговорки «что не учтено»', [(SCOPE_BLOCK, '')]),
 (TXT, 'OT2 FlagNotes без оговорки прогноза', [(FORECAST_BLOCK, '')]),
 (TXT, 'OT3 оговорки в обратном порядке', [(SCOPE_BLOCK + FORECAST_BLOCK, FORECAST_BLOCK + SCOPE_BLOCK)]),
 (TXT, 'OT4 OtherText без оговорок', [(JOIN, '\treturn PhraseFor(f).Text()\n')]),
 (TXT, 'OT5 разделитель перенос строки', [(JOIN, JOIN.replace('" ")', '"\\n")'))]),
 (TXT, 'OT6 разделитель пустой', [(JOIN, JOIN.replace('" ")', '"")'))]),
 (TXT, 'OT7 оговорки перед текстом', [(JOIN, '\treturn strings.Join(append(FlagNotes(f), PhraseFor(f).Text()), " ")\n')]),
 (TXT, 'OT8 только оговорка «что не учтено»', [(JOIN, '\treturn strings.Join([]string{PhraseFor(f).Text(), ScopeNote(f)}, " ")\n')]),
 (TXT, 'OT9 оговорки дописаны дважды', [(JOIN, '\treturn strings.Join(append(append([]string{PhraseFor(f).Text()}, FlagNotes(f)...), FlagNotes(f)...), " ")\n')]),
 (TXT, 'OT10 оговорка у дебитора', [(FORECAST_BLOCK, FORECAST_BLOCK + '\tif f.Rule == RuleReceivableOverdue {\n\t\tnotes = append(notes, "Оговорка.")\n\t}\n')]),
 (TXT, 'OT11 оговорка у любого флага категории', [(FORECAST_BLOCK, FORECAST_BLOCK + '\tif f.Rule == RuleCategoryChange {\n\t\tnotes = append(notes, ScopeNote(Flag{Rule: RuleCashGap}))\n\t}\n')]),
 (LLM, 'OT12 в others текст шаблона без оговорок', [(OTHERS, '\t\tcard.Others = append(card.Others, PhraseFor(f).Text())\n')]),
 (LLM, 'OT13 у главной находки нет оговорок', [(CHOSEN, '')]),
 (LLM, 'OT14 у главной находки только оговорка «что не учтено»', [(CHOSEN, '\t\tif s := ScopeNote(*ev.Chosen); s != "" {\n\t\t\tcard.Notes = append(card.Notes, s)\n\t\t}\n')]),
 (LLM, 'OT15 остальные флаги не попадают в карточку', [(OTHERS, '\t\t_ = f\n')]),
 (LLM, 'OT16 остальные флаги в обратном порядке', [('\tfor _, f := range ev.Others {\n' + OTHERS, '\tfor i := len(ev.Others) - 1; i >= 0; i-- {\n\t\tf := ev.Others[i]\n' + OTHERS)]),
]

TESTS = ['./internal/insights']


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def main():
    base = run(['go', 'test'] + TESTS + ['-race', '-count=1', '-timeout', '300s'])
    if base.returncode != 0:
        print('базовые тесты красные: мутации не запускались', flush=True)
        print('\n'.join(l for l in (base.stdout + base.stderr).splitlines() if l.startswith(('--- FAIL', 'FAIL', 'panic'))), flush=True)
        sys.exit(1)
    files = sorted({m[0] for m in M})
    origs = {f: open(f, encoding='utf-8').read() for f in files}
    for f in files:
        shutil.copy(f, f + '.orig')
    try:
        for fname, name, pairs in M:
            if len(sys.argv) > 1 and not name.startswith(tuple(sys.argv[1:])):
                continue
            text, bad = origs[fname], None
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
                out = run(['go', 'test'] + TESTS + ['-race', '-count=1', '-timeout', '300s'])
                body = out.stdout + out.stderr
                first = next((l for l in body.splitlines() if l.startswith('--- FAIL') or l.startswith('panic')), '')
                print(('ПОЙМАНА            ' if out.returncode != 0 and first else 'НЕ ПОЙМАНА         ') + name + ': ' + first, flush=True)
            finally:
                open(fname, 'w', encoding='utf-8').write(origs[fname])
    finally:
        for f in files:
            shutil.copy(f + '.orig', f)
            os.remove(f + '.orig')
    same = all(open(f, encoding='utf-8').read() == origs[f] for f in files)
    print('файлы восстановлены' if same else 'ОШИБКА: файлы отличаются', flush=True)


main()
