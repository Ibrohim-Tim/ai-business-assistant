package insights

import (
	"context"
	"errors"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// AskReport — тип отчёта, к которому просят комментарий (POST /assistant/ask).
type AskReport string

const (
	ReportBalance     AskReport = "balance"
	ReportReceivables AskReport = "receivables"
	ReportPayables    AskReport = "payables"
	ReportDeadlines   AskReport = "deadlines"
	ReportExpenses    AskReport = "expenses"
	ReportProfit      AskReport = "profit"
)

// Valid — один из шести типов отчётов.
func (r AskReport) Valid() bool {
	switch r {
	case ReportBalance, ReportReceivables, ReportPayables, ReportDeadlines, ReportExpenses, ReportProfit:
		return true
	}
	return false
}

// HasPeriod — у отчёта есть параметр period (только расходы и прибыль, как в отчётах).
func (r AskReport) HasPeriod() bool { return r == ReportExpenses || r == ReportProfit }

// Implemented — для отчёта уже есть находки. Остальные добавляются по одному.
func (r AskReport) Implemented() bool {
	return r == ReportBalance || r == ReportReceivables || r == ReportPayables
}

// ErrReportNotImplemented — допустимый тип отчёта, находки которого ещё не написаны.
var ErrReportNotImplemented = errors.New("insights: находки для этого отчёта ещё не реализованы")

// FindingKind — вид находки, закрытый список. Находка по сработавшему правилу
// называется идентификатором правила (rule_*, cash_gap_30d, runway, ...), остальные
// имеют свои идентификаторы. По виду клиент выбирает оформление; идентификаторы
// находок без цифр, потому что уходят и в запрос к модели.
type FindingKind string

const (
	FindingBalanceNonPositive   FindingKind = "balance_nonpositive"
	FindingBalanceChange        FindingKind = "balance_change"
	FindingBalanceLow           FindingKind = "balance_low"
	FindingReceivablesNoOverdue FindingKind = "receivables_no_overdue"
	FindingPayablesOverdue      FindingKind = "payables_overdue"
	FindingPayablesDueSoon      FindingKind = "payables_due_soon"
	FindingPayablesClear        FindingKind = "payables_clear"
	FindingNone                 FindingKind = "none"
	FindingNoData               FindingKind = "no_data"
)

// AnswerStatus — итог ответа.
type AnswerStatus string

const (
	AnswerOK     AnswerStatus = "ok"
	AnswerNoData AnswerStatus = "no_data"
)

// AnswerFinding — одна находка в ответе: вид и готовый текст.
type AnswerFinding struct {
	Kind FindingKind
	Text string
}

// Answer — ответ /assistant/ask: готовые тексты и закрытые списки.
type Answer struct {
	Status   AnswerStatus
	Report   AskReport
	Findings []AnswerFinding
	// Source — llm, если главная находка сформулирована моделью, иначе template.
	Source Source
	// Notes — то, что пишет только код: что правило не учитывает и оговорки правил.
	Notes []string
	AsOf  *reports.Date
}

// maxFindings — сколько находок в одном ответе. Через модель идёт только первая
// (главная), остальные берутся из шаблонов.
const maxFindings = 3

// askNoChangeBps — «без существенных изменений»: изменение не больше 15%. Это то же
// число, что порог изменения категории расходов (categoryChangeBps), записано в ТЗ.
const askNoChangeBps = categoryChangeBps

// finding — находка до превращения в текст.
type finding struct {
	kind   FindingKind
	phrase Phrase
}

// built — находки отчёта и оговорки, которые пишет только код.
type built struct {
	findings []finding
	notes    []string
}

// ruleFinding превращает флаг правила в находку: вид — идентификатор правила, текст
// и обязательные обороты те же, что у карточки «Обзора».
func ruleFinding(f Flag) finding {
	return finding{kind: FindingKind(f.Rule), phrase: PhraseFor(f)}
}

// Ask строит ответ для отчёта report: считает находки кодом и формулирует главную
// через модель с дедлайном modelDeadline (остальные берёт из шаблонов). Сбой получения
// отчётов — ошибка; сбой модели ответ не ломает, берётся шаблон.
func (n *Narrator) Ask(ctx context.Context, src Reports, clientID uuid.UUID, report AskReport, modelDeadline time.Duration) (Answer, error) {
	if !report.Valid() {
		panic("insights: Ask вызван с неизвестным типом отчёта " + string(report))
	}
	if !report.Implemented() {
		return Answer{}, ErrReportNotImplemented
	}

	ev, live, err := evaluate(ctx, src, clientID)
	if err != nil {
		return Answer{}, err
	}
	answer := Answer{Report: report, Source: SourceTemplate, Notes: []string{}}
	if ev.AsOf == nil {
		answer.Status = AnswerNoData
		answer.Findings = []AnswerFinding{{Kind: FindingNoData, Text: StatusText(ev)}}
		return answer, nil
	}
	answer.Status, answer.AsOf = AnswerOK, ev.AsOf

	var b built
	switch report {
	case ReportBalance:
		b = balanceFindings(ev, live)
	case ReportReceivables:
		b = receivablesFindings(ev)
	case ReportPayables:
		b = payablesFindings(ev, live)
	}
	answer.Notes = append(answer.Notes, b.notes...)

	if len(b.findings) == 0 {
		// Нечего сказать: фиксированный текст (всё стабильно или что не проверялось).
		answer.Findings = []AnswerFinding{{Kind: FindingNone, Text: StatusText(ev)}}
		return answer, nil
	}
	if len(b.findings) > maxFindings {
		b.findings = b.findings[:maxFindings]
	}

	for i, f := range b.findings {
		if i == 0 {
			if modelDeadline <= 0 {
				modelDeadline = time.Second
			}
			modelCtx, cancel := context.WithTimeout(ctx, modelDeadline)
			text, source := n.phrase(modelCtx, f.phrase)
			cancel()
			answer.Findings = append(answer.Findings, AnswerFinding{Kind: f.kind, Text: text})
			answer.Source = source
			continue
		}
		answer.Findings = append(answer.Findings, AnswerFinding{Kind: f.kind, Text: f.phrase.Text()})
	}
	return answer, nil
}

// caveatNotes — строки оговорок правила rule из результата Evaluate.
func caveatNotes(ev Evaluation, rule Rule) []string {
	var lines []string
	for _, c := range ev.Caveats {
		if c.Rule == rule {
			lines = append(lines, CaveatLines(c)...)
		}
	}
	return lines
}

// --- balance ---

// balanceFindings: остаток нулевой или отрицательный; кассовый разрыв и запас хода,
// если их правила сработали; изменение за месяц; самый низкий остаток за месяц. Если
// остаток ≤ 0, запас хода пропускается: он говорил бы то же самое.
func balanceFindings(ev Evaluation, live liveReports) built {
	var out built
	b := live.balance

	if b.BalanceKopecks <= 0 {
		out.findings = append(out.findings, finding{kind: FindingBalanceNonPositive, phrase: balanceNonPositivePhrase()})
	}
	for _, rule := range []Rule{RuleCashGap, RuleRunway} {
		if rule == RuleRunway && b.BalanceKopecks <= 0 {
			continue
		}
		for _, f := range ev.allFlags() {
			if f.Rule != rule {
				continue
			}
			out.findings = append(out.findings, ruleFinding(f))
			if note := ScopeNote(f); note != "" {
				out.notes = append(out.notes, note)
			}
			if rule == RuleCashGap {
				out.notes = append(out.notes, caveatNotes(ev, RuleCashGap)...)
			}
		}
	}
	out.findings = append(out.findings, finding{kind: FindingBalanceChange, phrase: balanceChangePhrase(b)})
	if balanceAtLow(b) {
		out.findings = append(out.findings, finding{kind: FindingBalanceLow, phrase: balanceLowPhrase()})
	}
	return out
}

func balanceNonPositivePhrase() Phrase {
	return Phrase{
		Template: "На счёте нет денег: остаток нулевой или отрицательный.",
		Values:   map[string]string{},
		Meaning:  Meaning{Finding: FindingBalanceNonPositive, Tone: ToneAlarm},
		// Нулевой или отрицательный: «низкий» или «небольшой» меняли бы вывод.
		Anchors: [][]string{{"нулев", "отрицат", "нет денег"}},
	}
}

// balanceChangePhrase: изменение остатка за месяц. Существенным считается изменение
// больше 15% остатка месячной давности. При нулевой или отрицательной базе правая часть
// неравенства не положительна, поэтому любое ненулевое изменение значимо без особой ветки.
func balanceChangePhrase(b reports.BalanceReport) Phrase {
	m := Meaning{Finding: FindingBalanceChange, Tone: ToneNotice}
	values := map[string]string{"{balance}": format.RublesShort(b.BalanceKopecks)}

	if b.Change30dKopecks == nil {
		// «Неизвестно» не превращается моделью в «не изменился»: фраза только по шаблону.
		return Phrase{
			Template: "Изменение остатка за месяц неизвестно: нет данных на дату месяц назад. Сейчас {balance}.",
			Values:   values, Meaning: m, TemplateOnly: true,
		}
	}
	delta := *b.Change30dKopecks
	base := b.BalanceKopecks - delta
	significant := delta != 0 && abs64(delta)*10_000 > askNoChangeBps*base

	if !significant {
		return Phrase{
			Template: "За месяц остаток существенно не изменился: сейчас {balance}.",
			Values:   values, Meaning: m,
			Anchors: [][]string{{"существенно не", "без существенн", "не изменил"}},
		}
	}
	values["{change}"] = format.RublesShort(abs64(delta))
	if delta > 0 {
		m.Direction = DirectionUp
		return Phrase{
			Template: "За месяц остаток вырос на {change}: сейчас {balance}.",
			Values:   values, Meaning: m,
			Anchors: [][]string{{"вырос", "выраст", "увелич", "подрос"}},
		}
	}
	m.Direction = DirectionDown
	return Phrase{
		Template: "За месяц остаток снизился на {change}: сейчас {balance}.",
		Values:   values, Meaning: m,
		Anchors: [][]string{{"снизил", "сниз", "упал", "уменьш", "сократ"}},
	}
}

// balanceAtLow — сегодняшний остаток самый низкий в окне истории (и окно не плоское).
func balanceAtLow(b reports.BalanceReport) bool {
	if len(b.History) == 0 {
		return false
	}
	lowest, highest := b.History[0].BalanceKopecks, b.History[0].BalanceKopecks
	for _, p := range b.History {
		lowest, highest = min(lowest, p.BalanceKopecks), max(highest, p.BalanceKopecks)
	}
	return highest > lowest && b.History[len(b.History)-1].BalanceKopecks == lowest
}

func balanceLowPhrase() Phrase {
	return Phrase{
		Template: "Сегодняшний остаток — самый низкий за месяц.",
		Values:   map[string]string{},
		Meaning:  Meaning{Finding: FindingBalanceLow, Tone: ToneNotice, Direction: DirectionDown},
		// «Самый низкий» нельзя заменить на «самый высокий» или просто «низкий».
		Anchors: [][]string{{"самый низк", "самое низк", "минимальн", "наименьш"}},
	}
}

// --- receivables ---

// receivablesFindings: дебиторы с просрочкой больше 60 и больше 30 дней (правило
// receivable_overdue, по приоритету и сумме); если таких нет и правило оценено, то
// «долгов с просрочкой больше месяца нет». Долги без срока — оговорка кода.
func receivablesFindings(ev Evaluation) built {
	var out built
	for _, f := range ev.allFlags() {
		if f.Rule == RuleReceivableOverdue {
			out.findings = append(out.findings, ruleFinding(f))
		}
	}
	if len(out.findings) == 0 && ev.evaluated(RuleReceivableOverdue) {
		out.findings = append(out.findings, finding{kind: FindingReceivablesNoOverdue, phrase: noOverduePhrase()})
	}
	out.notes = caveatNotes(ev, RuleReceivableOverdue)
	return out
}

func noOverduePhrase() Phrase {
	return Phrase{
		Template: "Долгов с просрочкой больше месяца нет.",
		Values:   map[string]string{},
		Meaning:  Meaning{Finding: FindingReceivablesNoOverdue, Tone: ToneNotice},
		// Держат смысл три вещи: отрицание («есть долги» меняет вывод на обратный),
		// срок («просрочки нет» вообще было бы шире, чем проверяет правило) и предмет
		// (не «нет оплаты за месяц»).
		Anchors: [][]string{{"нет", "отсутств"}, {"месяц"}, {"долг", "просроч"}},
	}
}

// --- payables ---

// Кредиторка — это «мы должны». Перепутать направление («нам должны») опаснее, чем
// в других отчётах, поэтому направление закреплено четырьмя слоями: Meaning.Debt уходит
// в запрос, якоря требуют получателя платежа в дательном падеже («платежи
// контрагентам»), Forbidden отсекает обратный смысл, а тесты проверяют перевёрнутые
// формулировки.
var (
	payeeAnchors = []string{"контрагентам", "поставщикам", "кредиторам"}
	// payablesForbidden — слова обратного смысла: субъект платежа или получатель
	// меняются местами («дебиторы», «вам должны», «поступят»). Родительный падеж
	// («платежи контрагентов») двусмыслен, поэтому тоже запрещён.
	payablesForbidden = []string{
		"дебитор", "покупател", "клиент", "нам долж", "вам долж", "нам не", "вам не",
		"поступ", "получ", "контрагенты", "контрагентов", "поставщики", "поставщиков", "кредиторы", "кредиторов",
	}
	// Фразы о том, что платежи есть, не должны превращаться в «платежей нет»...
	payablesAffirmedForbidden = append(append([]string{}, payablesForbidden...), "нет", "отсутств", "нечего")
	// ...а фраза «платежей нет» — в «есть просроченные»: «нет» в ней присутствует и
	// при обратном смысле («есть просроченные, а в неделю платежей нет»).
	payablesClearForbidden = append(append([]string{}, payablesForbidden...),
		"есть", "имеется", "имеются", "просроченные", "просроченная", "просрочены", "просрочена", "просрочено",
		"просрочил", "накопил", "появил")
)

// payablesFindings: просроченная кредиторка; кассовый разрыв, если правило сработало;
// платежи в ближайшую неделю; если ничего из этого нет — «просроченных нет и в
// ближайшую неделю платежей нет». Порог существенности не применяется: тревога
// возможна и при мелкой просрочке. Кредиторка без срока оплаты — оговорка кода.
func payablesFindings(ev Evaluation, live liveReports) built {
	var out built
	p := live.payables

	overdue := p.OverdueKopecks != nil && *p.OverdueKopecks > 0
	if overdue {
		out.findings = append(out.findings, finding{kind: FindingPayablesOverdue, phrase: payablesOverduePhrase(*p.OverdueKopecks)})
	}
	for _, f := range ev.allFlags() {
		if f.Rule != RuleCashGap {
			continue
		}
		out.findings = append(out.findings, ruleFinding(f))
		if note := ScopeNote(f); note != "" {
			out.notes = append(out.notes, note)
		}
		out.notes = append(out.notes, caveatNotes(ev, RuleCashGap)...)
	}
	dueSoon := p.DueWithin7dKopecks != nil && *p.DueWithin7dKopecks > 0
	if dueSoon {
		out.findings = append(out.findings, finding{kind: FindingPayablesDueSoon, phrase: payablesDueSoonPhrase(*p.DueWithin7dKopecks)})
	}
	if len(out.findings) == 0 && p.OverdueKopecks != nil && p.DueWithin7dKopecks != nil {
		out.findings = append(out.findings, finding{kind: FindingPayablesClear, phrase: payablesClearPhrase()})
	}

	var undated int64
	for _, it := range p.Items {
		if it.DueDate == nil {
			undated += it.AmountKopecks
		}
	}
	if undated > 0 {
		out.notes = append(out.notes, "Кредиторка без срока оплаты ("+format.RublesShort(undated)+") в расчёт не вошла.")
	}
	out.notes = dedupe(out.notes)
	return out
}

// dedupe убирает повторы строк, сохраняя порядок первых вхождений: ту же оговорку о
// кредиторке без срока пишет и правило кассового разрыва.
func dedupe(lines []string) []string {
	seen := map[string]bool{}
	var out []string
	for _, l := range lines {
		if !seen[l] {
			seen[l] = true
			out = append(out, l)
		}
	}
	return out
}

func payablesOverduePhrase(overdue int64) Phrase {
	return Phrase{
		Template:  "Компания просрочила платежи контрагентам: {amount}.",
		Values:    map[string]string{"{amount}": format.RublesShort(overdue)},
		Meaning:   Meaning{Finding: FindingPayablesOverdue, Tone: ToneAlarm, Debt: DebtWeOwe},
		Anchors:   [][]string{{"просроч", "задерж"}, payeeAnchors},
		Forbidden: payablesAffirmedForbidden,
	}
}

// payablesDueSoonPhrase: «ближайшая неделя» — это окно отчёта due_within_7d, то есть
// сегодня и ещё семь дней (дни 0…7, восемь календарных дней). Цифр в шаблоне нет:
// шаблон целиком уходит в запрос к модели.
func payablesDueSoonPhrase(due int64) Phrase {
	return Phrase{
		Template:  "В ближайшую неделю предстоят платежи контрагентам: {amount}.",
		Values:    map[string]string{"{amount}": format.RublesShort(due)},
		Meaning:   Meaning{Finding: FindingPayablesDueSoon, Tone: ToneNotice, Debt: DebtWeOwe},
		Anchors:   [][]string{{"недел", "ближайш"}, {"платеж", "оплат", "заплат", "выплат"}, payeeAnchors},
		Forbidden: payablesAffirmedForbidden,
	}
}

// payablesClearPhrase не обещает «платить нечего»: сказано только про просрочку и про
// платежи со сроком в ближайшую неделю (окно 0…7 дней, как у payablesDueSoonPhrase);
// кредиторка без срока в это не входит и называется оговоркой.
//
// Только по шаблону. Решение по замеру на живом API (aliceai-llm, 2026-10-12, 8 повторов):
// все 8 ответов принял валидатор, но каждый выбросил «со сроком» («платежей не
// предвидится»), то есть заявил больше, чем проверил код: кредиторка без срока в расчёт
// не входит. «Со срока» держит ни якорь, ни запрет, поэтому пересказ здесь небезопасен.
// Пересмотреть после смены модели или инструкции.
func payablesClearPhrase() Phrase {
	return Phrase{
		Template: "Просроченных платежей контрагентам нет, и со сроком в ближайшую неделю платежей тоже нет.",
		Values:   map[string]string{},
		Meaning:  Meaning{Finding: FindingPayablesClear, Tone: ToneNotice, Debt: DebtWeOwe},
		// Отрицание держит смысл («есть просроченные» — обратный вывод); «просроч» и
		// «недел» — предмет и срок, без них фраза говорила бы больше, чем проверено.
		Anchors:      [][]string{{"нет", "отсутств"}, {"просроч"}, {"недел"}, payeeAnchors},
		Forbidden:    payablesClearForbidden,
		TemplateOnly: true,
	}
}
