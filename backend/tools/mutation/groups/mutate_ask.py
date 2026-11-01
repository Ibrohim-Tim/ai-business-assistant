# -*- coding: utf-8 -*-
import os, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
ASK = B + '/internal/insights/ask.go'
LLM = B + '/internal/insights/llm.go'
H = B + '/internal/handlers/assistant.go'
R = B + '/internal/router/router.go'
HR = B + '/internal/handlers/reports.go'

T = '\t'

M = [
 (ASK, "K1 лимит находок 4", [("const maxFindings = 3", "const maxFindings = 4")]),
 (ASK, "K2 лимит находок не применяется", [("\tif len(findings) > maxFindings {\n\t\tfindings = findings[:maxFindings]\n\t}\n", "")]),
 (ASK, "K3 порог 16%", [("const askNoChangeBps = categoryChangeBps", "const askNoChangeBps = 1600")]),
 (ASK, "K4 порог нестрогий", [("abs64(delta)*10_000 > askNoChangeBps*base", "abs64(delta)*10_000 >= askNoChangeBps*base")]),
  (ASK, "K6 нулевое изменение значимо", [("significant := delta != 0 && abs64", "significant := abs64")]),
 (ASK, "K7 модуль не берётся", [("abs64(delta)*10_000 >", "delta*10_000 >")]),
 (ASK, "K8 запас хода при остатке ≤ 0 не пропускается", [("\t\tif rule == RuleRunway && b.BalanceKopecks <= 0 {\n\t\t\tcontinue\n\t\t}\n", "")]),
 (ASK, "K9 порядок: запас хода раньше разрыва", [("[]Rule{RuleCashGap, RuleRunway}", "[]Rule{RuleRunway, RuleCashGap}")]),
 (ASK, "K10 нулевой остаток не находка", [("\tif b.BalanceKopecks <= 0 {\n\t\tout.findings = append(out.findings, finding{kind: FindingBalanceNonPositive", "\tif b.BalanceKopecks < 0 {\n\t\tout.findings = append(out.findings, finding{kind: FindingBalanceNonPositive")]),
 (ASK, "K11 запас хода пропускается только при остатке < 0", [("if rule == RuleRunway && b.BalanceKopecks <= 0 {", "if rule == RuleRunway && b.BalanceKopecks < 0 {")]),
 (ASK, "K12 «неизвестно» идёт через модель", [("Values:   values, Meaning: m, TemplateOnly: true,", "Values:   values, Meaning: m,")]),
 (ASK, "K13 все находки через модель", [("\t\tif i == 0 {", "\t\tif i >= 0 {")]),
 (ASK, "K14 ни одна находка не через модель", [("\t\tif i == 0 {", "\t\tif i < 0 {")]),
 (ASK, "K15 модель без своего дедлайна", [("n.phrase(modelCtx, f.phrase)", "n.phrase(ctx, f.phrase)\n\t\t\t_ = modelCtx")]),
 (ASK, "K16 «долгов нет» без проверки оценки", [("len(out.findings) == 0 && ev.evaluated(RuleReceivableOverdue)", "len(out.findings) == 0")]),
 (ASK, "K17 нет оговорок кассового разрыва", [("\t\t\tif rule == RuleCashGap {\n\t\t\t\tout.notes = append(out.notes, caveatNotes(ev, RuleCashGap)...)\n\t\t\t}\n", "")]),
 (ASK, "K18 нет оговорок по дебиторке", [("out.notes = caveatNotes(ev, RuleReceivableOverdue)", "out.notes = nil")]),
 (ASK, "K19 нет пояснения области правила", [("\t\t\tif note := ScopeNote(f); note != \"\" {\n\t\t\t\tout.notes = append(out.notes, note)\n\t\t\t}\n", "")]),
 (ASK, "K20 «самый низкий» без проверки окна", [("highest > lowest && ", "")]),
 (ASK, "K21 пустая история не отсекается", [("len(b.History) == 0", "false")]),
 (ASK, "K41 Notes может быть null", [("Source: SourceTemplate, Notes: []string{}}", "Source: SourceTemplate}")]),
 (ASK, "K42 начальный Source ответа Ask — модель", [("answer := Answer{Report: report, Source: SourceTemplate,", "answer := Answer{Report: report, Source: SourceLLM,")]),
 (ASK, "K22 «самый низкий» — первая точка", [("b.History[len(b.History)-1].BalanceKopecks == lowest", "b.History[0].BalanceKopecks == lowest")]),
 (ASK, "K23 «самый низкий» не выводится", [("\tif balanceAtLow(b) {", "\tif false {")]),
 (ASK, "K24 нет якоря: нулевой остаток", [('Anchors: [][]string{{"нулев", "отрицат", "нет денег"}},', "")]),
 (ASK, "K25 нет якоря: рост", [('Anchors: [][]string{{"вырос", "выраст", "увелич", "подрос"}},', "")]),
 (ASK, "K26 нет якоря: снижение", [('Anchors: [][]string{{"снизил", "сниз", "упал", "уменьш", "сократ"}},', "")]),
 (ASK, "K27 нет якоря: без изменений", [('Anchors: [][]string{{"существенно не", "без существенн", "не изменил"}},', "")]),
 (ASK, "K28 нет якоря: самый низкий", [('Anchors: [][]string{{"самый низк", "самое низк", "минимальн", "наименьш"}},', "")]),
 (ASK, "K29 нет якоря: нет просрочки", [('Anchors: [][]string{{"нет", "отсутств"}, {"месяц"}, {"долг", "просроч"}},', "")]),
 (ASK, "K30 направление роста перепутано", [("\t\tm.Direction = DirectionUp\n", "\t\tm.Direction = DirectionDown\n")]),
 (ASK, "K31 направление падения перепутано", [("\tm.Direction = DirectionDown\n\treturn Phrase{\n\t\tTemplate: \"За месяц остаток снизился", "\tm.Direction = DirectionUp\n\treturn Phrase{\n\t\tTemplate: \"За месяц остаток снизился")]),
 (ASK, "K32 направление «самый низкий» снято", [("Meaning:  Meaning{Finding: FindingBalanceLow, Tone: ToneNotice, Direction: DirectionDown},", "Meaning:  Meaning{Finding: FindingBalanceLow, Tone: ToneNotice},")]),
 (ASK, "K33 вид находки не передаётся в смысл", [("Meaning:  Meaning{Finding: FindingBalanceNonPositive, Tone: ToneAlarm}", "Meaning:  Meaning{Tone: ToneAlarm}")]),
 (ASK, "K34 no_data со статусом ok", [("answer.Status = AnswerNoData", "answer.Status = AnswerOK")]),
 (ASK, "K35 as_of не отдаётся", [("answer.Status, answer.AsOf = AnswerOK, ev.AsOf", "answer.Status = AnswerOK")]),
 (ASK, "K36 дебиторка в обратном порядке", [("for _, f := range ev.allFlags() {\n\t\tif f.Rule == RuleReceivableOverdue {", "for i := len(ev.allFlags()) - 1; i >= 0; i-- {\n\t\tf := ev.allFlags()[i]\n\t\tif f.Rule == RuleReceivableOverdue {")]),
 (ASK, "K38 нет кассового разрыва", [("[]Rule{RuleCashGap, RuleRunway}", "[]Rule{RuleRunway}")]),
 (ASK, "K40 HasPeriod у баланса", [("r == ReportExpenses || r == ReportProfit }", "r == ReportExpenses || r == ReportProfit || r == ReportBalance }")]),
 (ASK, "K43 default в Ask убран", [('\tdefault:\n\t\t// Вид объявлен в Valid, а находок для него нет: ответ «всё стабильно» был бы вердиктом без проверки.\n\t\treturn Answer{}, fmt.Errorf("%w: для отчёта %q нет находок", ErrBadAskArguments, string(report))\n', "")]),
 (ASK, "K44 «просрочки нет» уходит в модель", [('// Якоря оставлены для проверки ответов, если признак снимут.\n\t\tTemplateOnly: true,', '// Якоря оставлены для проверки ответов, если признак снимут.')]),
 (LLM, "I1 в запрос уходит заполненный текст", [("req := BuildRequest(p.Meaning, p.Template, p.Anchors)", "req := BuildRequest(p.Meaning, p.Text(), p.Anchors)")]),
 (LLM, "I2 в запрос добавлены значения плейсхолдеров", [("req := BuildRequest(p.Meaning, p.Template, p.Anchors)", "req := BuildRequest(p.Meaning, p.Template, p.Anchors)\n\tfor _, v := range p.Values {\n\t\treq.User += \" \" + v\n\t}")]),
 (LLM, "I3 имя контрагента из значений в запросе", [("req := BuildRequest(p.Meaning, p.Template, p.Anchors)", "req := BuildRequest(p.Meaning, p.Template, p.Anchors)\n\treq.User += \" \" + p.Values[\"{counterparty}\"]")]),
 (H, "H1 неизвестные поля разрешены", [("\tdec.DisallowUnknownFields()\n", "")]),
 (H, "H2 хвост после объекта разрешён", [("\tif _, err := dec.Token(); !errors.Is(err, io.EOF) { // после объекта ничего нет", "\tif _, err := dec.Token(); false && !errors.Is(err, io.EOF) {")]),
 (H, "H3 тело до мегабайта", [("const maxAskBody = 1 << 10", "const maxAskBody = 1 << 20")]),
 (H, "H4 period у отчёта без периода разрешён", [('case !report.HasPeriod() && req.Period != "":', "case false:")]),
 (H, "H6 неверный отчёт не отвергается", [("case !report.Valid():", "case false:")]),
 (H, "H7 период проверяется раньше отчёта", [("\t\tcase !report.Valid():\n\t\t\treturn AskResponse{}, badRequest(\"invalid_report\")\n\t\tcase !report.HasPeriod() && req.Period != \"\":\n\t\t\treturn AskResponse{}, badRequest(\"invalid_period\")", "\t\tcase !report.HasPeriod() && req.Period != \"\":\n\t\t\treturn AskResponse{}, badRequest(\"invalid_period\")\n\t\tcase !report.Valid():\n\t\t\treturn AskResponse{}, badRequest(\"invalid_report\")")]),
 (H, "H8 дедлайн модели по умолчанию не применяется", [("\tif deadline <= 0 {\n\t\tdeadline = defaultModelDeadline\n\t}\n\tanswer, err", "\tanswer, err")]),
 (H, "H9 notes может быть null", [("Notes:    nonNil(answer.Notes),", "Notes:    answer.Notes,")]),
 (H, "H10 findings может быть null", [("Findings: make([]AskFindingReply, 0, len(answer.Findings)),", "Findings: nil,")]),
 (H, "H11 as_of не отдаётся", [("\tif answer.AsOf != nil {", "\tif false {")]),
 (H, "H13 invalid_request → invalid_report", [('\t\treturn askRequest{}, badRequest("invalid_request")\n\t}\n\tif _, err', '\t\treturn askRequest{}, badRequest("invalid_report")\n\t}\n\tif _, err')]),
 (HR, "H14 requestError не распознаётся", [("\t\tif errors.As(err, &bad) {", "\t\tif false && errors.As(err, &bad) {")]),
 (R, "R1 общая корзина", [("middleware.RateLimitPerClient(askLimiter), assistantHandler.Ask)", "middleware.RateLimitPerClient(insightLimiter), assistantHandler.Ask)\n\t_ = askLimiter")]),
 (R, "R2 у /ask нет лимита", [("middleware.RateLimitPerClient(askLimiter), assistantHandler.Ask)", "assistantHandler.Ask)\n\t_ = askLimiter")]),
 (R, "R3 у daily-insight нет лимита", [("middleware.RateLimitPerClient(insightLimiter), assistantHandler.DailyInsight)", "assistantHandler.DailyInsight)\n\t_ = insightLimiter")]),
 (R, "R4 квота ask 31", [("askLimiter := ratelimit.NewWindowLimiter(assistantRateLimitMax, assistantRateLimitWindow)", "askLimiter := ratelimit.NewWindowLimiter(assistantRateLimitMax+1, assistantRateLimitWindow)")]),
 (R, "R5 /ask по GET", [('assistantGroup.POST("/ask"', 'assistantGroup.GET("/ask"')]),
 # вместо второго маршрута в группе (это паника gin) — /ask регистрируется вместо группового, без токена
 (R, "R6 /ask без токена", [('assistantGroup.POST("/ask", middleware.RateLimitPerClient(askLimiter), assistantHandler.Ask)', 'r.POST("/v1/assistant/ask", assistantHandler.Ask)\n\t_ = askLimiter')]),
]


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def main():
    base = run(['go', 'test', './internal/insights', './internal/handlers', './internal/router', '-race', '-count=1', '-timeout', '240s'])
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
                out = run(['go', 'test', './internal/insights', './internal/handlers', './internal/router', '-race', '-count=1', '-timeout', '240s'])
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
