package insights

import (
	"strings"
	"testing"

	"assistant-backend/internal/reports"
)

// plReport — отчёт о кредиторке на testAsOf: суммы по срокам считаются из строк так же,
// как их считает отчёт (просрочка: дней < 0, неделя: 0…7).
func plReport(items ...reports.PayableItem) reports.PayablesReport {
	a := testAsOf
	var total, overdue, d7, d30 int64
	for _, it := range items {
		total += it.AmountKopecks
		if it.DaysUntilDue == nil {
			continue
		}
		switch days := *it.DaysUntilDue; {
		case days < 0:
			overdue += it.AmountKopecks
		case days <= 7:
			d7 += it.AmountKopecks
			d30 += it.AmountKopecks
		case days <= 30:
			d30 += it.AmountKopecks
		}
	}
	return reports.PayablesReport{AsOf: &a, TotalKopecks: total, OverdueKopecks: &overdue,
		DueWithin7dKopecks: &d7, DueWithin30dKopecks: &d30, Items: items}
}

func plAnswer(t *testing.T, items ...reports.PayableItem) Answer {
	t.Helper()
	f := evHealthy(evD29)
	f.payables = plReport(items...)
	return askRun(t, f, ReportPayables, nil)
}

func TestPayablesFindingsBoundaries(t *testing.T) {
	cases := []struct {
		name string
		days int
		want FindingKind
	}{
		{"вчера — просрочено", -1, FindingPayablesOverdue},
		{"сегодня — на неделе", 0, FindingPayablesDueSoon},
		{"через 7 дней — ещё на неделе", 7, FindingPayablesDueSoon},
		{"через 8 дней — уже нет", 8, FindingPayablesClear},
		{"через 30 дней — нет", 30, FindingPayablesClear},
	}
	for _, c := range cases {
		a := plAnswer(t, cgPayable(rub(10_000), c.days))
		wantKinds(t, c.name, a, c.want)
	}
}

func TestPayablesFindingTexts(t *testing.T) {
	cases := []struct {
		name  string
		items []reports.PayableItem
		want  []string
	}{
		{"просрочено", []reports.PayableItem{cgPayable(rub(5_000), -3)},
			[]string{"Компания просрочила платежи контрагентам: 5 тыс. ₽."}},
		{"мелкая просрочка тоже тревога", []reports.PayableItem{cgPayable(rub(300), -1)},
			[]string{"Компания просрочила платежи контрагентам: 300 ₽."}},
		{"платежи на неделе", []reports.PayableItem{cgPayable(rub(20_000), 5), cgPayable(rub(1_000), 0), cgPayable(rub(9_000), 20)},
			[]string{"В ближайшую неделю предстоят платежи контрагентам: 21 тыс. ₽."}},
		{"просрочено и на неделе", []reports.PayableItem{cgPayable(rub(5_000), -3), cgPayable(rub(20_000), 5)},
			[]string{"Компания просрочила платежи контрагентам: 5 тыс. ₽.", "В ближайшую неделю предстоят платежи контрагентам: 20 тыс. ₽."}},
		{"ничего", []reports.PayableItem{cgPayable(rub(9_000), 20)},
			[]string{"Просроченных платежей контрагентам нет, и со сроком в ближайшую неделю платежей тоже нет."}},
		{"пустая кредиторка", nil,
			[]string{"Просроченных платежей контрагентам нет, и со сроком в ближайшую неделю платежей тоже нет."}},
	}
	for _, c := range cases {
		a := plAnswer(t, c.items...)
		if a.Status != AnswerOK || len(a.Findings) != len(c.want) {
			t.Errorf("%s: %+v", c.name, a)
			continue
		}
		for i, w := range c.want {
			if got := askNorm(a.Findings[i].Text); got != w {
				t.Errorf("%s: находка %d: %q, ожидалось %q", c.name, i, got, w)
			}
		}
	}
}

// Порядок: просрочка, кассовый разрыв, платежи на неделе; пояснения разрыва в notes.
func TestPayablesOrderWithCashGap(t *testing.T) {
	f := evHealthy(evD29)
	f.balance = askBalance(rub(1_000), ptrK(0))
	f.payables = plReport(cgPayable(rub(5_000), -3), cgPayable(rub(20_000), 5))
	a := askRun(t, f, ReportPayables, nil)
	wantKinds(t, "порядок", a, FindingPayablesOverdue, "cash_gap_30d", FindingPayablesDueSoon)
	if len(a.Notes) == 0 || !strings.Contains(a.Notes[0], "Расчёт по прогнозу на 30 дней") {
		t.Errorf("пояснения: %q", a.Notes)
	}

	// Без просрочки разрыв идёт первым, платежи на неделе — вторыми.
	f.payables = plReport(cgPayable(rub(20_000), 5))
	wantKinds(t, "без просрочки", askRun(t, f, ReportPayables, nil), "cash_gap_30d", FindingPayablesDueSoon)

	// Нет разрыва — нет и пояснений его правила.
	g := evHealthy(evD29)
	g.payables = plReport(cgPayable(rub(20_000), 5))
	a = askRun(t, g, ReportPayables, nil)
	wantKinds(t, "без разрыва", a, FindingPayablesDueSoon)
	if len(a.Notes) != 0 {
		t.Errorf("пояснения без разрыва: %q", a.Notes)
	}
}

func countNotes(a Answer, part string) int {
	n := 0
	for _, note := range a.Notes {
		if strings.Contains(note, part) {
			n++
		}
	}
	return n
}

// Оговорку о кредиторке без срока пишут и ответ, и правило разрыва: в notes она один раз.
func TestPayablesUndatedNoteIsNotDuplicated(t *testing.T) {
	const undated = "Кредиторка без срока оплаты"

	f := evHealthy(evD29)
	f.balance = askBalance(rub(1_000), ptrK(0))
	f.payables = plReport(cgPayable(rub(20_000), 5), cgPayableNoDate(rub(7_000)))
	a := askRun(t, f, ReportPayables, nil)
	wantKinds(t, "с разрывом", a, "cash_gap_30d", FindingPayablesDueSoon)
	if n := countNotes(a, undated); n != 1 {
		t.Errorf("оговорка о кредиторке без срока %d раз при разрыве: %q", n, a.Notes)
	}

	// Без разрыва оговорку пишет сам ответ: «ничего нет» не молчит о том, чего не видит.
	b := plAnswer(t, cgPayable(rub(9_000), 20), cgPayableNoDate(rub(7_000)))
	wantKinds(t, "без разрыва", b, FindingPayablesClear)
	if n := countNotes(b, undated); n != 1 || !strings.Contains(askNorm(b.Notes[0]), "(7 тыс. ₽)") {
		t.Errorf("оговорка без разрыва: %q", b.Notes)
	}
	if n := countNotes(plAnswer(t, cgPayable(rub(9_000), 20)), undated); n != 0 {
		t.Errorf("оговорка без долгов без срока: %d", n)
	}
}

func TestPayablesNoData(t *testing.T) {
	f := evHealthy(evD29)
	f.balance.AsOf, f.receivables.AsOf, f.payables.AsOf, f.deadlines.AsOf = nil, nil, nil, nil
	a := askRun(t, f, ReportPayables, nil)
	if a.Status != AnswerNoData || len(a.Findings) != 1 || a.Findings[0].Kind != FindingNoData {
		t.Errorf("%+v", a)
	}
}

// --- направление долга ---

func payablesPhrases() map[string]Phrase {
	return map[string]Phrase{
		"overdue":  payablesOverduePhrase(rub(5_000)),
		"due_soon": payablesDueSoonPhrase(rub(20_000)),
		"clear":    payablesClearPhrase(),
	}
}

func TestPayablesMeaningCarriesTheDirectionOfDebt(t *testing.T) {
	for name, p := range payablesPhrases() {
		if p.Meaning.Debt != DebtWeOwe {
			t.Errorf("%s: Debt = %q", name, p.Meaning.Debt)
		}
		req := BuildRequest(p.Meaning, p.Template, p.Anchors)
		if !strings.Contains(req.User, `"debt":"we_owe"`) {
			t.Errorf("%s: в запросе нет направления долга: %s", name, req.User)
		}
	}
	// У фраз без долга ключа нет.
	if req := BuildRequest(balanceLowPhrase().Meaning, "x", nil); strings.Contains(req.User, `"debt"`) {
		t.Errorf("debt у фразы без долга: %s", req.User)
	}
}

// Перевёрнутый смысл отклоняется (как «Есть долги» против «долгов нет»): долг не «нам»
// и не «клиентов», а наш перед контрагентами.
func TestPayablesFlippedMeaningIsRejected(t *testing.T) {
	cases := []struct {
		phrase string
		text   string
	}{
		{"overdue", "Контрагенты просрочили платежи компании: {amount}."},
		{"overdue", "Дебиторы просрочили платежи: {amount}."},
		{"overdue", "Вам должны {amount}, платежи контрагентам просрочены."},
		{"overdue", "Покупатели задержали оплату: {amount}."},
		{"overdue", "Просрочены поступления от контрагентов: {amount}."},
		{"overdue", "Просрочки по платежам контрагентам нет: {amount}."},
		{"overdue", "Платежи контрагентов просрочены на {amount}."},
		{"overdue", "Просрочены платежи: {amount}."},
		{"due_soon", "В ближайшую неделю поступят платежи от контрагентов: {amount}."},
		{"due_soon", "В ближайшую неделю вам должны заплатить контрагенты: {amount}."},
		{"due_soon", "В ближайшую неделю ожидаются платежи клиентов: {amount}."},
		{"due_soon", "В ближайшую неделю платежей контрагентам нет, было {amount}."},
		{"due_soon", "Платежи контрагентам предстоят: {amount}."},
		{"clear", "Просроченных платежей контрагентам нет."},
		{"clear", "Есть просроченные платежи контрагентам, а в ближайшую неделю платежей нет."},
		{"clear", "Просрочены платежи контрагентам, в ближайшую неделю платежей нет."},
		{"clear", "Просроченных платежей нет, и в ближайшую неделю платежей тоже нет."},
		{"clear", "Просроченных платежей контрагентам нет, и в ближайшую неделю их ждёт клиентов тоже нет."},
		{"clear", "Просрочено платежей контрагентам, в ближайшую неделю платежей нет."},
	}
	phrases := payablesPhrases()
	for _, c := range cases {
		if _, err := ValidateOutput(c.text, phrases[c.phrase]); err == nil {
			t.Errorf("%s: принят перевёрнутый смысл %q", c.phrase, c.text)
		}
	}
}

func TestPayablesParaphrasesAreAccepted(t *testing.T) {
	phrases := payablesPhrases()
	cases := []struct{ phrase, text string }{
		{"overdue", "У компании просрочены платежи контрагентам на {amount}."},
		{"overdue", "Оплата поставщикам задержана: просрочено {amount}."},
		{"due_soon", "На этой неделе контрагентам нужно заплатить {amount}."},
		{"due_soon", "В течение ближайшей недели предстоит оплата поставщикам: {amount}."},
		{"clear", "Просроченных платежей поставщикам нет, и в ближайшую неделю платежей со сроком тоже нет."},
	}
	for _, c := range cases {
		if _, err := ValidateOutput(c.text, phrases[c.phrase]); err != nil {
			t.Errorf("%s: осмысленный пересказ %q отклонён: %v", c.phrase, c.text, err)
		}
	}
}

func TestPayablesTemplatesPassTheirOwnValidator(t *testing.T) {
	for name, p := range payablesPhrases() {
		if _, err := ValidateOutput(p.Template, p); err != nil {
			t.Errorf("%s: собственный шаблон отклонён: %v", name, err)
		}
	}
}

// Модель получает только смысл, шаблон и якоря: ни данных клиента, ни запрещённых основ.
func TestPayablesRequestsHaveNoClientDataAndNoForbiddenStems(t *testing.T) {
	scenarios := map[string]func() *evFake{
		"overdue": func() *evFake {
			f := evHealthy(evD29)
			it := cgPayable(rub(5_640), -62)
			it.Counterparty = "Яблонеград"
			f.payables = plReport(it)
			return f
		},
		"due_soon": func() *evFake {
			f := evHealthy(evD29)
			it := cgPayable(rub(20_640), 5)
			it.Counterparty = "Яблонеград"
			f.payables = plReport(it)
			return f
		},
	}
	for name, build := range scenarios {
		model := &txFormulator{out: "ответ"}
		askRun(t, build(), ReportPayables, model)
		var req LLMRequest
		if name == "overdue" {
			// Просрочка только по шаблону (модель не вызывается): границу данных проверяем на самом
			// запросе, который ушёл бы к модели.
			if model.calls() != 0 {
				t.Fatalf("%s: модель вызвана %d раз, ожидалось 0", name, model.calls())
			}
			p := payablesPhrases()[name]
			req = BuildRequest(p.Meaning, p.Template, p.Anchors)
		} else {
			if model.calls() != 1 {
				t.Fatalf("%s: модель вызвана %d раз", name, model.calls())
			}
			req = model.reqs[0]
		}
		all := req.System + "\n" + req.User
		if txContainsDigit(all) {
			t.Errorf("%s: в запросе цифра: %s", name, req.User)
		}
		for _, leak := range []string{"Яблонеград", "тыс.", "₽", "640", "62"} {
			if strings.Contains(all, leak) {
				t.Errorf("%s: в запросе данные клиента %q: %s", name, leak, req.User)
			}
		}
		p := payablesPhrases()[name]
		user := strings.ToLower(req.User)
		for _, stem := range p.Forbidden {
			if strings.Contains(user, stem) {
				t.Errorf("%s: запрещённая основа %q попала в запрос: %s", name, stem, req.User)
			}
		}
	}
}

// «Неизвестно» не равно «ничего нет»: если суммы по срокам не посчитаны, фразу
// «просроченных платежей нет» говорить нельзя.
func TestPayablesUnknownSumsAreNotClear(t *testing.T) {
	f := evHealthy(evD29)
	a := testAsOf
	f.payables = reports.PayablesReport{AsOf: &a} // суммы по срокам nil
	got := askRun(t, f, ReportPayables, nil)
	for _, fd := range got.Findings {
		if fd.Kind == FindingPayablesClear {
			t.Errorf("«платежей нет» при неизвестных суммах: %+v", got)
		}
	}
}

// Инструкция объясняет поле debt, но только в запросах, где оно есть: у остальных фраз
// инструкция остаётся прежней до байта, иначе меняются их ответы (замер 2026-10-12).
func TestSystemPromptExplainsDebtOnlyWhereItIsSent(t *testing.T) {
	withDebt := BuildRequest(payablesOverduePhrase(rub(5_000)).Meaning, "x", nil)
	if withDebt.System != promptHead+debtNote+promptTail ||
		!strings.Contains(withDebt.System, "we_owe") || !strings.Contains(withDebt.System, "долг компании перед контрагентами") {
		t.Errorf("инструкция запроса с debt: %q", withDebt.System)
	}
	if txContainsDigit(withDebt.System) {
		t.Error("в инструкции запроса с debt есть цифры")
	}
	for name, m := range map[string]Meaning{
		"баланс": balanceLowPhrase().Meaning, "дебитор": noOverduePhrase().Meaning,
		"правило": {Rule: RuleReceivableOverdue, Tier: TierOver60, Tone: ToneAlarm},
	} {
		if got := BuildRequest(m, "x", nil).System; got != systemPrompt || strings.Contains(got, "debt") {
			t.Errorf("%s: инструкция запроса без debt изменилась: %q", name, got)
		}
	}
}

// Спецификация запретов выписана здесь отдельно от кода: тест, который перебирал бы сам
// список из кода, не заметил бы потерянной основы.
var (
	wantBaseForbidden = []string{
		"дебитор", "покупател", "клиент", "нам долж", "вам долж", "нам не", "вам не",
		"поступ", "получ", "контрагенты", "контрагентов", "поставщики", "поставщиков", "кредиторы", "кредиторов",
	}
	wantForbidden = map[string][]string{
		"overdue":  append(append([]string{}, wantBaseForbidden...), "нет", "отсутств", "нечего"),
		"due_soon": append(append([]string{}, wantBaseForbidden...), "нет", "отсутств", "нечего"),
		"clear": append(append([]string{}, wantBaseForbidden...),
			"есть", "имеется", "имеются", "просроченные", "просроченная", "просрочены", "просрочена", "просрочено",
			"просрочил", "накопил", "появил"),
	}
)

// Каждая запрещённая основа из спецификации есть в списке фразы и действует сама по себе:
// шаблон (он проходит проверку) плюс одна основа отклоняется именно как forbidden_word.
// Перевёрнутые фразы выше отсекаются ещё и якорями или соседними основами, поэтому по
// ним нельзя судить о каждой основе.
func TestPayablesEveryForbiddenStemIsEffective(t *testing.T) {
	for name, p := range payablesPhrases() {
		have := map[string]bool{}
		for _, stem := range p.Forbidden {
			have[stem] = true
		}
		if len(p.Forbidden) != len(wantForbidden[name]) {
			t.Errorf("%s: запретов %d, в спецификации %d", name, len(p.Forbidden), len(wantForbidden[name]))
		}
		for _, stem := range wantForbidden[name] {
			if !have[stem] {
				t.Errorf("%s: нет запрещённой основы %q", name, stem)
				continue
			}
			if _, err := ValidateOutput(p.Template+" "+stem, p); err != RejectForbiddenWord {
				t.Errorf("%s: основа %q: причина %v, ожидалась forbidden_word", name, stem, err)
			}
		}
	}
}

// Каждый якорь действует сам по себе: фраза без одной из групп отклоняется как missing_anchor.
func TestPayablesEveryAnchorGroupIsRequired(t *testing.T) {
	cases := []struct{ phrase, text, missing string }{
		{"overdue", "Платежи контрагентам: {amount}.", "просрочка"},
		{"overdue", "Просрочены платежи: {amount}.", "получатель платежа"},
		{"due_soon", "Предстоят платежи контрагентам: {amount}.", "срок"},
		{"due_soon", "В ближайшую неделю предстоят расходы контрагентам: {amount}.", "действие"},
		{"due_soon", "В ближайшую неделю предстоят платежи: {amount}.", "получатель платежа"},
		{"clear", "Просроченных платежей контрагентам в ближайшую неделю ноль.", "отрицание"},
		{"clear", "Платежей контрагентам в ближайшую неделю нет.", "просрочка"},
		{"clear", "Просроченных платежей контрагентам нет.", "срок"},
		{"clear", "Просроченных платежей в ближайшую неделю нет.", "получатель платежа"},
	}
	phrases := payablesPhrases()
	for _, c := range cases {
		if _, err := ValidateOutput(c.text, phrases[c.phrase]); err != RejectMissingAnchor {
			t.Errorf("%s без группы «%s»: %q: причина %v, ожидалась missing_anchor", c.phrase, c.missing, c.text, err)
		}
	}
}

// Порядок и состав notes при кассовом разрыве: пояснение области, оговорки разрыва (срок
// без суммы, кредиторка без срока), затем собственная строка ответа, если её не было.
func TestPayablesNotesOrderAndContent(t *testing.T) {
	f := evHealthy(evD29)
	f.balance = askBalance(rub(1_000), ptrK(0))
	f.payables = plReport(cgPayable(rub(20_000), 5), cgPayableNoDate(rub(7_000)))
	d := testAsOf
	f.deadlines = reports.DeadlinesReport{AsOf: &d, Items: []reports.DeadlineItem{cgDeadline(nil, 3)}}
	a := askRun(t, f, ReportPayables, nil)

	want := []string{
		"Расчёт по прогнозу на 30 дней: известные долги и налоги, средние поступления за 28 дней, зарплата, аренда, коммунальные услуги и связь по среднему за три месяца; закупки сверх известных счетов, разовые расходы и сезонность не учтены.",
		"В расчёт кассового разрыва не вошли: 1 срок платежа без известной суммы.",
		"Кредиторка без срока оплаты (7 тыс. ₽) в расчёт не вошла.",
	}
	if len(a.Notes) != len(want) {
		t.Fatalf("notes: %q", a.Notes)
	}
	for i := range want {
		if askNorm(a.Notes[i]) != want[i] {
			t.Errorf("notes[%d] = %q, ожидалось %q", i, askNorm(a.Notes[i]), want[i])
		}
	}
}

// «Платежей нет» формулируется только шаблоном: модель в замере выбрасывала «со сроком»
// и заявляла больше, чем проверил код. «Просрочено» тоже только по шаблону (замер 2026-10-15:
// все принятые ответы дописывали совет). Модель не вызывается для обеих, а «срок в ближайшую
// неделю» по-прежнему идёт через неё.
func TestPayablesClearNeverGoesToTheModel(t *testing.T) {
	f := evHealthy(evD29)
	f.payables = plReport()
	model := &txFormulator{out: "Просроченных платежей контрагентам нет, платежей не предвидится."}
	a := askRun(t, f, ReportPayables, model)
	wantKinds(t, "ничего нет", a, FindingPayablesClear)
	if model.calls() != 0 || a.Source != SourceTemplate ||
		a.Findings[0].Text != "Просроченных платежей контрагентам нет, и со сроком в ближайшую неделю платежей тоже нет." {
		t.Errorf("вызовов модели %d, source %s, ответ %+v", model.calls(), a.Source, a.Findings)
	}
	for name, p := range payablesPhrases() {
		if p.TemplateOnly != (name == "clear" || name == "overdue") {
			t.Errorf("%s: TemplateOnly = %v", name, p.TemplateOnly)
		}
	}
}
