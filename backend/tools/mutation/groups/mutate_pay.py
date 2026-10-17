# -*- coding: utf-8 -*-
import os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
ASK = B + '/internal/insights/ask.go'
LLM = B + '/internal/insights/llm.go'
H = B + '/internal/handlers/assistant.go'

ask_src = open(ASK, encoding='utf-8').read()

# --- запрещённые основы: по одной мутации на основу ---
def block(start_marker, end_marker):
    i = ask_src.index(start_marker)
    j = ask_src.index(end_marker, i) + len(end_marker)
    return ask_src[i:j]

BASE_BLOCK = block('payablesForbidden = []string{', '\n\t}')
BASE_STEMS = re.findall(r'"([^"]+)"', BASE_BLOCK)
AFF_TAIL = '"нет", "отсутств", "нечего")'
CLEAR_BLOCK = block('payablesClearForbidden = append(', 'появил")')
CLEAR_STEMS = re.findall(r'"([^"]+)"', CLEAR_BLOCK)

def drop(blk, stem):
    for pat in ('"%s", ' % stem, ', "%s"' % stem, '"%s",\n\t\t' % stem):
        if blk.count(pat) >= 1:
            return blk.replace(pat, '', 1)
    raise SystemExit('основа не найдена: ' + stem)

M = []
for i, stem in enumerate(BASE_STEMS):
    M.append((ASK, 'S%d основа «%s» убрана из общего списка запретов' % (i + 1, stem), [(BASE_BLOCK, drop(BASE_BLOCK, stem))]))
for i, stem in enumerate(['нет', 'отсутств', 'нечего']):
    M.append((ASK, 'A%d основа «%s» убрана из запретов «платежи есть»' % (i + 1, stem), [(AFF_TAIL, drop(AFF_TAIL, stem))]))
for i, stem in enumerate(CLEAR_STEMS):
    M.append((ASK, 'C%d основа «%s» убрана из запретов «платежей нет»' % (i + 1, stem), [(CLEAR_BLOCK, drop(CLEAR_BLOCK, stem))]))

M += [
 (ASK, "P1 порог просрочки >= 0", [("*p.OverdueKopecks > 0", "*p.OverdueKopecks >= 0")]),
 (ASK, "P2 просрочка не находка", [("\tif overdue {", "\tif overdue && false {")]),
 (ASK, "P3 порог недели >= 0", [("*p.DueWithin7dKopecks > 0", "*p.DueWithin7dKopecks >= 0")]),
 (ASK, "P4 неделя берётся из окна 30 дней", [("p.DueWithin7dKopecks != nil && *p.DueWithin7dKopecks > 0\n", "p.DueWithin30dKopecks != nil && *p.DueWithin30dKopecks > 0\n"),
                                              ("payablesDueSoonPhrase(*p.DueWithin7dKopecks)", "payablesDueSoonPhrase(*p.DueWithin30dKopecks)")]),
 (ASK, "P5 сумма недели — просрочка", [("payablesDueSoonPhrase(*p.DueWithin7dKopecks)", "payablesDueSoonPhrase(*p.OverdueKopecks)")]),
 (ASK, "P6 сумма просрочки — неделя", [("payablesOverduePhrase(*p.OverdueKopecks)", "payablesOverduePhrase(*p.DueWithin7dKopecks)")]),
 (ASK, "P7 кассовый разрыв не включается", [("\t\tif f.Rule != RuleCashGap {\n\t\t\tcontinue\n\t\t}\n", "\t\tif true {\n\t\t\tcontinue\n\t\t}\n")]),
 (ASK, "P8 в ответ идёт не только разрыв", [("\t\tif f.Rule != RuleCashGap {\n\t\t\tcontinue\n\t\t}\n", "")]),
 (ASK, "P9 «платежей нет» без проверки сумм", [("len(out.findings) == 0 && p.OverdueKopecks != nil && p.DueWithin7dKopecks != nil", "len(out.findings) == 0")]),
 (ASK, "P10 «платежей нет» при наличии находок", [("len(out.findings) == 0 && p.OverdueKopecks", "len(out.findings) >= 0 && p.OverdueKopecks")]),
 (ASK, "P11 нет оговорки о кредиторке без срока", [("\tif undated > 0 {", "\tif false {")]),
 (ASK, "P12 без срока считаются и датированные", [("\t\tif it.DueDate == nil {\n\t\t\tundated += it.AmountKopecks", "\t\tif it.DueDate != nil {\n\t\t\tundated += it.AmountKopecks")]),
 (ASK, "P13 повторы в notes не убираются", [("\tout.notes = dedupe(out.notes)\n", "")]),
 (ASK, "P14 dedupe не сохраняет первый повтор", [("\t\tif !seen[l] {\n\t\t\tseen[l] = true\n\t\t\tout = append(out, l)", "\t\tif !seen[l] {\n\t\t\tseen[l] = true\n\t\t\tout = append([]string{l}, out...)")]),
 (ASK, "P15 нет пояснения области разрыва", [("\t\tif note := ScopeNote(f); note != \"\" {\n\t\t\tout.notes = append(out.notes, note)\n\t\t}\n\t\tout.notes = append(out.notes, caveatNotes(ev, RuleCashGap)...)\n", "\t\tout.notes = append(out.notes, caveatNotes(ev, RuleCashGap)...)\n")]),
 (ASK, "P16 нет оговорок разрыва", [("\t\tout.notes = append(out.notes, caveatNotes(ev, RuleCashGap)...)\n\t}\n\tdueSoon", "\t}\n\tdueSoon")]),
 (ASK, "P17 долг не закреплён у просрочки", [("Meaning:   Meaning{Finding: FindingPayablesOverdue, Tone: ToneAlarm, Debt: DebtWeOwe}", "Meaning:   Meaning{Finding: FindingPayablesOverdue, Tone: ToneAlarm}")]),
 (ASK, "P18 долг не закреплён у недели", [("Meaning:   Meaning{Finding: FindingPayablesDueSoon, Tone: ToneNotice, Debt: DebtWeOwe}", "Meaning:   Meaning{Finding: FindingPayablesDueSoon, Tone: ToneNotice}")]),
 (ASK, "P19 долг не закреплён у «платежей нет»", [("Meaning:  Meaning{Finding: FindingPayablesClear, Tone: ToneNotice, Debt: DebtWeOwe}", "Meaning:  Meaning{Finding: FindingPayablesClear, Tone: ToneNotice}")]),
 (ASK, "P20 нет якорей у просрочки", [('Anchors:   [][]string{{"просроч", "задерж"}, payeeAnchors},', "")]),
 (ASK, "P21 нет якорей у недели", [('Anchors:   [][]string{{"недел", "ближайш"}, {"платеж", "оплат", "заплат", "выплат"}, payeeAnchors},', "")]),
 (ASK, "P22 нет якорей у «платежей нет»", [('Anchors:      [][]string{{"нет", "отсутств"}, {"просроч"}, {"недел"}, payeeAnchors},', "")]),
 (ASK, "P23 у просрочки нет получателя платежа", [('{{"просроч", "задерж"}, payeeAnchors}', '{{"просроч", "задерж"}}')]),
 (ASK, "P24 у недели нет получателя платежа", [('{"платеж", "оплат", "заплат", "выплат"}, payeeAnchors}', '{"платеж", "оплат", "заплат", "выплат"}}')]),
 (ASK, "P25 у «платежей нет» нет получателя", [('{"недел"}, payeeAnchors}', '{"недел"}}')]),
 (ASK, "P26 у недели нет срока", [('{{"недел", "ближайш"}, {"платеж"', '{{"платеж"')]),
 (ASK, "P27 у «платежей нет» нет отрицания", [('{{"нет", "отсутств"}, {"просроч"}, {"недел"}', '{{"просроч"}, {"недел"}')]),
 (ASK, "P28 у «платежей нет» нет «просроч»", [('{"нет", "отсутств"}, {"просроч"}, {"недел"}', '{"нет", "отсутств"}, {"недел"}')]),
 (ASK, "P29 у «платежей нет» нет «недел»", [('{"просроч"}, {"недел"}, payeeAnchors}', '{"просроч"}, payeeAnchors}')]),
 (ASK, "P30 нет запретов у просрочки", [("\t\tForbidden: payablesAffirmedForbidden,\n\t\t// Только по шаблону", "\t\t// Только по шаблону")]),
 (ASK, "P31 запреты просрочки — общие", [("Forbidden: payablesAffirmedForbidden,\n\t\t// Только по шаблону", "Forbidden: payablesForbidden,\n\t\t// Только по шаблону")]),
 (ASK, "P32 запреты недели — общие", [("Forbidden: payablesAffirmedForbidden,\n\t}\n}\n\n// payablesClearPhrase", "Forbidden: payablesForbidden,\n\t}\n}\n\n// payablesClearPhrase")]),
 (ASK, "P33 нет запретов у недели", [("\t\tForbidden: payablesAffirmedForbidden,\n\t}\n}\n\n// payablesClearPhrase", "\t}\n}\n\n// payablesClearPhrase")]),
 (ASK, "P34 запреты «платежей нет» — общие", [("Forbidden:    payablesClearForbidden,", "Forbidden:    payablesForbidden,")]),
 (ASK, "P35 нет запретов у «платежей нет»", [("\t\tForbidden:    payablesClearForbidden,\n", "")]),
 (ASK, "P36 payables не реализован", [(" || r == ReportPayables || r == ReportDeadlines || r == ReportExpenses\n", " || r == ReportDeadlines || r == ReportExpenses\n")]),
 (ASK, "P37 profit считается реализованным", [(" || r == ReportDeadlines || r == ReportExpenses\n", " || r == ReportDeadlines || r == ReportExpenses || r == ReportProfit\n")]),
 (ASK, "P38 payables не доходит до находок", [("\tcase ReportPayables:\n\t\tb = payablesFindings(ev, live)\n", "")]),
 (ASK, "P39 окно недели в шаблоне — месяц", [("В ближайшую неделю предстоят", "В ближайший месяц предстоят")]),
 (ASK, "P40 шаблон просрочки без получателя", [("Компания просрочила платежи контрагентам: {amount}.", "Компания просрочила платежи: {amount}.")]),
 (ASK, "P41 «платежей нет» уходит в модель", [("\t\tForbidden:    payablesClearForbidden,\n\t\tTemplateOnly: true,\n", "\t\tForbidden:    payablesClearForbidden,\n")]),
 (ASK, "P43 неделя только по шаблону", [("Forbidden: payablesAffirmedForbidden,\n\t}\n}\n\n// payablesClearPhrase", "Forbidden: payablesAffirmedForbidden, TemplateOnly: true,\n\t}\n}\n\n// payablesClearPhrase")]),
 (LLM, "F1 запреты не проверяются", [("\tfor _, stem := range p.Forbidden {", "\tfor _, stem := range []string(nil) {")]),
 (LLM, "F2 запреты сравниваются с исходным регистром", [("containsStem(normalized, normalizeForAnchors(stem)) {\n\t\t\treturn \"\", RejectForbiddenWord", "containsStem(text, normalizeForAnchors(stem)) {\n\t\t\treturn \"\", RejectForbiddenWord")]),
 (LLM, "F3 основа запрета не нормализуется", [("containsStem(normalized, normalizeForAnchors(stem)) {\n\t\t\treturn \"\", RejectForbiddenWord", "containsStem(normalized, stem) {\n\t\t\treturn \"\", RejectForbiddenWord")]),
 (LLM, "F4 запрет ищется внутри слова", [("containsStem(normalized, normalizeForAnchors(stem)) {\n\t\t\treturn \"\", RejectForbiddenWord", "strings.Contains(normalized, normalizeForAnchors(stem)) {\n\t\t\treturn \"\", RejectForbiddenWord")]),
 (LLM, "F5 запрет даёт причину missing_anchor", [("\t\t\treturn \"\", RejectForbiddenWord", "\t\t\treturn \"\", RejectMissingAnchor")]),
 (LLM, "F6 проверяется только первый запрет", [("\tfor _, stem := range p.Forbidden {", "\tfor _, stem := range p.Forbidden[:min(1, len(p.Forbidden))] {")]),
 (LLM, "F7 запреты проверяются после якорей", [("\tfor _, stem := range p.Forbidden {\n\t\tif containsStem(normalized, normalizeForAnchors(stem)) {\n\t\t\treturn \"\", RejectForbiddenWord\n\t\t}\n\t}\n\tfor _, group := range p.Anchors {", "\tfor _, group := range p.Anchors {")]),
 (LLM, "F8 направление долга не уходит в запрос", [(" Debt: string(m.Debt),", "")]),
 (LLM, "F9 debt всегда в запросе", [('`json:"debt,omitempty"`', '`json:"debt"`')]),
 (LLM, "F10 в инструкции нет объяснения debt", [("we_owe — это долг компании перед контрагентами", "we_owe — долг")]),
 (LLM, "F12 объяснение debt добавлено всем запросам", [("\tif m.Debt != \"\" {\n\t\tsystem =", "\tif true {\n\t\tsystem =")]),
 (LLM, "F13 объяснение debt не добавляется", [("\tif m.Debt != \"\" {\n\t\tsystem =", "\tif false {\n\t\tsystem =")]),
 (LLM, "F11 запреты уходят модели как якоря", [("req := BuildRequest(p.Meaning, p.Template, p.Anchors)", "req := BuildRequest(p.Meaning, p.Template, append(append([][]string{}, p.Anchors...), p.Forbidden))")]),
 (H, "H20 payables доходит до 501", [("case !report.Implemented():", "case !report.Implemented() || report == insights.ReportPayables:")]),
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
                out = run(['go', 'test'] + TESTS + ['-race', '-count=1', '-timeout', '240s'])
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
