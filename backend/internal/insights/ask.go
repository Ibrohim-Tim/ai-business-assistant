package insights

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"
	"unicode"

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

// ErrBadAskArguments — Ask вызван с аргументами, которых вызывающий не должен был передавать:
// неизвестный report или непустой period у отчёта без периода. Это ошибка вызова, а не запроса
// клиента (handler отсекает такие запросы раньше, с кодами 400); вызывающий отвечает на неё
// как на внутреннюю: 500 без подробностей.
var ErrBadAskArguments = errors.New("insights: неверные аргументы Ask")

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

	FindingDeadlineToday         FindingKind = "deadline_today"
	FindingDeadlineSoon          FindingKind = "deadline_soon"
	FindingDeadlineFar           FindingKind = "deadline_far"
	FindingDeadlineSameDay       FindingKind = "deadline_same_day"
	FindingDeadlineAmount        FindingKind = "deadline_amount"
	FindingDeadlineAmountPartial FindingKind = "deadline_amount_partial"
	FindingDeadlineAmountUnknown FindingKind = "deadline_amount_unknown"
	FindingDeadlineEmpty         FindingKind = "deadline_empty"

	FindingExpensesChange     FindingKind = "expenses_change"
	FindingExpensesOtherShare FindingKind = "expenses_other_share"
	FindingExpensesNone       FindingKind = "expenses_none"
	FindingExpensesNoneBase   FindingKind = "expenses_none_with_base"
	FindingExpensesNoBase     FindingKind = "expenses_no_base"
	FindingExpensesStable     FindingKind = "expenses_stable"
	// Сравнения нет: итог периода или базы не положителен (возвраты), или статьи не сравнивались.
	FindingExpensesNotComparable        FindingKind = "expenses_not_comparable"
	FindingExpensesCategoriesUnassessed FindingKind = "expenses_categories_unassessed"
	// Первый день данных (data_from): итог периода без сравнения и пять причин, по которым вердикта нет.
	FindingExpensesTotal          FindingKind = "expenses_total"
	FindingExpensesDataUnknown    FindingKind = "expenses_data_unknown"
	FindingExpensesNoDataYet      FindingKind = "expenses_no_data_yet"
	FindingExpensesDataFrom       FindingKind = "expenses_data_from"
	FindingExpensesBaseIncomplete FindingKind = "expenses_base_incomplete"
	FindingExpensesBaseBeforeData FindingKind = "expenses_base_before_data"

	// /ask по прибыли. Данные: итог периода без сравнения и пять причин, по которым вердикта нет
	// (как у расходов). Вердикт целого месяца по сочетанию знаков прошлой и текущей прибыли (клетки
	// таблицы 3×3: >0, =0, <0), затем причины (доходы и расходы отдельно). Серию снижений даёт правило
	// profit_decline под своим идентификатором.
	FindingProfitTotal          FindingKind = "profit_total"
	FindingProfitDataUnknown    FindingKind = "profit_data_unknown"
	FindingProfitNoDataYet      FindingKind = "profit_no_data_yet"
	FindingProfitDataFrom       FindingKind = "profit_data_from"
	FindingProfitBaseIncomplete FindingKind = "profit_base_incomplete"
	FindingProfitBaseBeforeData FindingKind = "profit_base_before_data"
	FindingProfitChange         FindingKind = "profit_change"
	FindingProfitToZero         FindingKind = "profit_to_zero"
	FindingProfitTurnedLoss     FindingKind = "profit_turned_loss"
	FindingProfitFromZero       FindingKind = "profit_from_zero"
	FindingProfitZero           FindingKind = "profit_zero"
	FindingProfitLossFromZero   FindingKind = "profit_loss_from_zero"
	FindingProfitTurnedProfit   FindingKind = "profit_turned_profit"
	FindingProfitLossToZero     FindingKind = "profit_loss_to_zero"
	FindingProfitLossChange     FindingKind = "profit_loss_change"
	FindingProfitDrivers        FindingKind = "profit_drivers"

	FindingNone   FindingKind = "none"
	FindingNoData FindingKind = "no_data"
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
	// trunc — в тексте находки показано усечённое название статьи расходов (оговорка в notes).
	trunc bool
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
// через модель с дедлайном modelDeadline (остальные берёт из шаблонов). period — только у
// отчётов с периодом (HasPeriod), у остальных пустой; формат period уже проверен вызывающим. Сбой получения
// отчётов — ошибка; сбой модели ответ не ломает, берётся шаблон.
func (n *Narrator) Ask(ctx context.Context, src Reports, clientID uuid.UUID, report AskReport, period string, modelDeadline time.Duration) (Answer, error) {
	if !report.Valid() {
		return Answer{}, fmt.Errorf("%w: неизвестный тип отчёта %q", ErrBadAskArguments, string(report))
	}
	if period != "" && !report.HasPeriod() {
		return Answer{}, fmt.Errorf("%w: period %q у отчёта без периода %s", ErrBadAskArguments, period, report)
	}
	if report == ReportExpenses {
		return n.askExpenses(ctx, src, clientID, period, modelDeadline)
	}
	if report == ReportProfit {
		return n.askProfit(ctx, src, clientID, period, modelDeadline)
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
	case ReportDeadlines:
		b = deadlinesFindings(live)
	default:
		// Вид объявлен в Valid, а находок для него нет: ответ «всё стабильно» был бы вердиктом без проверки.
		return Answer{}, fmt.Errorf("%w: для отчёта %q нет находок", ErrBadAskArguments, string(report))
	}
	answer.Notes = append(answer.Notes, b.notes...)

	if len(b.findings) == 0 {
		// Нечего сказать: фиксированный текст (всё стабильно или что не проверялось).
		answer.Findings = []AnswerFinding{{Kind: FindingNone, Text: StatusText(ev)}}
		return answer, nil
	}
	n.fillFindings(ctx, clientID, &answer, b.findings, modelDeadline)
	return answer, nil
}

// fillFindings кладёт в ответ не больше maxFindings находок: первую формулирует модель (со
// своим дедлайном), остальные берутся из шаблонов.
func (n *Narrator) fillFindings(ctx context.Context, clientID uuid.UUID, answer *Answer, findings []finding, modelDeadline time.Duration) {
	if len(findings) > maxFindings {
		findings = findings[:maxFindings]
	}
	for i, f := range findings {
		if i == 0 {
			if modelDeadline <= 0 {
				modelDeadline = time.Second
			}
			modelCtx, cancel := context.WithTimeout(ctx, modelDeadline)
			text, source := n.phrase(modelCtx, f.phrase, clientID)
			cancel()
			answer.Findings = append(answer.Findings, AnswerFinding{Kind: f.kind, Text: text})
			answer.Source = source
			continue
		}
		answer.Findings = append(answer.Findings, AnswerFinding{Kind: f.kind, Text: f.phrase.Text()})
	}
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
		// Только по шаблону: замер 2026-11-01 принял 1 из 5, 4 отказа missing_anchor («Долгов с
		// просрочкой свыше месяца не наблюдается»: смысл верен, но якорь «нет/отсутств» не выполнен).
		// Якоря оставлены для проверки ответов, если признак снимут.
		TemplateOnly: true,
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
		// Только по шаблону: замер 2026-10-15 принял 20 из 20, но в каждом ответе модель дописала
		// «Требуется срочное урегулирование…» — совет, которого нет в шаблоне, а валидатор его не видит.
		TemplateOnly: true,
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

// --- deadlines ---

// deadlinesNearDays — «ближайшая неделя»: окно отчёта 0…7 дней, то есть сегодня и ещё семь
// дней (восемь календарных дней), как у кредиторки (due_within_7d). В шаблонах цифр нет:
// шаблон целиком уходит в запрос к модели.
const deadlinesNearDays = 7

// deadlineTitleRunes — предел названия срока в ответе. Название пишет клиент: длинное
// сокращается с честной оговоркой, иначе фраза не уложилась бы в предел карточки.
const deadlineTitleRunes = 80

// deadlineNoTitle — вместо пустого названия срока.
const deadlineNoTitle = "без названия"

// pastDeadlinesNote — постоянная оговорка: отчёт показывает только сроки не раньше as_of
// (статуса «выполнен» нет), поэтому про просроченные сроки он молчит, и ответ тоже.
const pastDeadlinesNote = "Прошедшие сроки в этот отчёт не входят."

var (
	// deadlineTimeForbidden — слова, которые меняют время или статус срока: отчёт знает
	// только будущие сроки, «просрочен» и «был назад» ему неоткуда взять.
	// «истек» целиком нельзя: оно совпало бы с «истекает» («сегодня истекает срок») и с
	// замером 2026-10-14 отклонило бы все 8 ответов по «сегодня». Прошедшее время — «истекл»,
	// «истекш», «истёк» перед знаком препинания или тире.
	deadlineTimeForbidden = []string{"просроч", "прошл", "прошел", "прошед", "истекл", "истекш", "истек.", "истек,", "истек:", "истек;", "истек —", "назад", "опозд", "вчера", "завтра", "послезавтра"}
	// У фраз «срок есть» не должно появляться отрицание...
	deadlineAffirmedForbidden = append(append([]string{}, deadlineTimeForbidden...), "нет", "отсутств")
	// ...а у суммы — смена направления платежа и итог там, где суммы известны не у всех.
	deadlineAmountForbidden = append(append([]string{}, deadlineAffirmedForbidden...),
		"нечего", "получ", "поступ", "дебитор", "клиент", "покупател", "всего", "итого", "суммарн", "в сумме", "общ")
	deadlinePartialForbidden = append(append([]string{}, deadlineAmountForbidden...),
		"нужно", "необходимо", "придется", "должн", "обязан")
	paymentAnchors = []string{"заплат", "оплат", "платеж", "выплат", "уплат"}
)

// cleanClientText приводит свободный текст клиента (название срока, название статьи
// расходов) к одной строке: переводы строк и любые пробельные и управляющие символы
// сводятся к одному пробелу; невидимые символы форматирования Unicode (категория Cf:
// нулевой пробел U+200B, переопределение направления U+202E, BOM, мягкий перенос, изоляты)
// убираются совсем: они ничего не показывают, но ломают сравнение слов и могут перевернуть
// строку на экране. Склейка эмодзи ZWJ (U+200D) тоже убирается, составной эмодзи
// распадается на части: безопасность важнее. Текст длиннее maxRunes сокращается по рунам
// (вместе с «…» ровно maxRunes) и помечается усечённым. Пустой текст (и состоящий только
// из невидимых символов) заменяется на fallback. maxRunes меньше двух — ошибка вызова.
func cleanClientText(raw string, maxRunes int, fallback string) (text string, truncated bool) {
	if maxRunes < 2 {
		panic(fmt.Sprintf("insights: cleanClientText вызван с maxRunes = %d", maxRunes))
	}
	var b strings.Builder
	pendingSpace := false
	for _, r := range raw {
		if unicode.Is(unicode.Cf, r) {
			continue
		}
		if unicode.IsSpace(r) || unicode.IsControl(r) {
			pendingSpace = b.Len() > 0
			continue
		}
		if pendingSpace {
			b.WriteRune(' ')
			pendingSpace = false
		}
		b.WriteRune(r)
	}
	text = b.String()
	if text == "" {
		return fallback, false
	}
	if runes := []rune(text); len(runes) > maxRunes {
		return strings.TrimRight(string(runes[:maxRunes-1]), " ") + "…", true
	}
	return text, false
}

// deadlinesFindings: ближайшая дата (сегодня, в течение недели, несколько сроков в один
// день, дальше недели) и отдельной находкой сумма срока. Только ближайшая дата. Названия
// сроков подставляет код, модели они не уходят. Пока сумма известна не у всех сроков
// даты, говорим «известно платежей на», а не «нужно заплатить».
func deadlinesFindings(live liveReports) built {
	out := built{}
	items := live.deadlines.Items
	finish := func() built { // постоянная оговорка идёт последней
		out.notes = append(out.notes, pastDeadlinesNote)
		return out
	}

	if len(items) == 0 {
		out.findings = []finding{{kind: FindingDeadlineEmpty, phrase: deadlineEmptyPhrase()}}
		return finish()
	}
	// Ближайший срок выбираем по дате, а не по порядку строк и не по is_nearest: отчёт
	// отдаёт их по хронологии, но ответ не должен зависеть от того, что это так.
	first := items[0]
	for _, it := range items[1:] {
		if it.DueDate.Time().Before(first.DueDate.Time()) {
			first = it
		}
	}
	// Дней нет или они отрицательные (отчёт такого не отдаёт: прошедшие сроки в него не входят):
	// ничего не утверждаем, иначе получилось бы «через -1 день». Ниже days >= 0.
	if first.DaysUntilDue == nil || *first.DaysUntilDue < 0 {
		return finish()
	}

	var group []reports.DeadlineItem
	for _, it := range items {
		if it.DueDate.Time().Equal(first.DueDate.Time()) {
			group = append(group, it)
		}
	}
	days, date := *first.DaysUntilDue, format.DayMonth(first.DueDate.Time())

	title, truncated := cleanClientText(first.Title, deadlineTitleRunes, deadlineNoTitle)
	switch {
	case len(group) > 1:
		out.findings = append(out.findings, finding{kind: FindingDeadlineSameDay, phrase: deadlineSameDayPhrase(date)})
	// days >= 0 гарантировано защитой выше, поэтому «days == 0» и «days <= 0» здесь равны: мутант
	// с «<=» эквивалентен и тестами не ловится, а удалять нечего.
	case days == 0:
		out.findings = append(out.findings, finding{kind: FindingDeadlineToday, phrase: deadlineTodayPhrase(title)})
	case days <= deadlinesNearDays:
		out.findings = append(out.findings, finding{kind: FindingDeadlineSoon, phrase: deadlineSoonPhrase(title, days)})
	default:
		out.findings = append(out.findings, finding{kind: FindingDeadlineFar, phrase: deadlineFarPhrase(title, date)})
	}
	if truncated && len(group) == 1 {
		out.notes = append(out.notes, fmt.Sprintf("Название срока сокращено до %d знаков.", deadlineTitleRunes))
	}

	var sum int64
	known := 0
	for _, it := range group {
		if it.AmountKopecks != nil {
			sum += *it.AmountKopecks
			known++
		}
	}
	switch {
	case known == 0:
		out.findings = append(out.findings, finding{kind: FindingDeadlineAmountUnknown, phrase: deadlineAmountUnknownPhrase()})
	case sum == 0:
		// Известная сумма нулевая: «нужно заплатить 0 ₽» было бы странным утверждением.
	case known == len(group):
		out.findings = append(out.findings, finding{kind: FindingDeadlineAmount, phrase: deadlineAmountPhrase(sum)})
	default:
		out.findings = append(out.findings, finding{kind: FindingDeadlineAmountPartial, phrase: deadlineAmountPartialPhrase(sum)})
		out.notes = append(out.notes, fmt.Sprintf("Для %d из %d сроков сумма не указана.", len(group)-known, len(group)))
	}
	return finish()
}

func deadlineTodayPhrase(title string) Phrase {
	return Phrase{
		Template:  "Сегодня срок: {title}.",
		Values:    map[string]string{"{title}": title},
		Meaning:   Meaning{Finding: FindingDeadlineToday, Tone: ToneAlarm},
		Anchors:   [][]string{{"сегодня"}},
		Forbidden: append(append([]string{}, deadlineAffirmedForbidden...), "через"),
	}
}

// Только по шаблону. Решение по замеру на живом API (aliceai-llm, 2026-10-14, ×20, дважды):
// принято 5 и 10 из 20 при пороге 12; отказы — doubled_unit («через {days} дней» при
// значении «3 дня»), а принятые ответы («остаётся через {days}») читаются неверно.
// Пересмотреть после смены модели или инструкции.
func deadlineSoonPhrase(title string, days int) Phrase {
	return Phrase{
		Template:     "Ближайший срок — {title}, он наступает через {days}.",
		Values:       map[string]string{"{title}": title, "{days}": format.Days(days)},
		Meaning:      Meaning{Finding: FindingDeadlineSoon, Tone: ToneNotice},
		Anchors:      [][]string{{"через", "остал", "остает"}, {"срок"}},
		Forbidden:    append(append([]string{}, deadlineAffirmedForbidden...), "сегодня"),
		TemplateOnly: true,
	}
}

func deadlineSameDayPhrase(date string) Phrase {
	return Phrase{
		Template: "На {date} приходится сразу несколько сроков.",
		Values:   map[string]string{"{date}": date},
		Meaning:  Meaning{Finding: FindingDeadlineSameDay, Tone: ToneNotice},
		Anchors:  [][]string{{"несколько"}, {"срок"}},
		// «один» не нужен: числительное отсекает раньше проверка numeral.
		Forbidden: append(append([]string{}, deadlineAffirmedForbidden...), "единств"),
	}
}

// deadlineFarPhrase: «из вашего списка» не даёт фразе спорить с кредиторкой: кредиторка
// может иметь платежи на неделе, а этот список — сроки отчётности и налогов. Якоря держат
// отрицание, неделю и список; «есть срок» — обратный смысл.
func deadlineFarPhrase(title, date string) Phrase {
	return Phrase{
		Template:  "В ближайшую неделю сроков из вашего списка нет, ближайший — {title}, {date}.",
		Values:    map[string]string{"{title}": title, "{date}": date},
		Meaning:   Meaning{Finding: FindingDeadlineFar, Tone: ToneNotice},
		Anchors:   [][]string{{"нет", "не предстоит", "отсутств", "не наступ"}, {"недел"}, {"списк"}},
		Forbidden: append(append([]string{}, deadlineTimeForbidden...), "есть", "имеется", "имеются", "сегодня"),
	}
}

// Сумма срока — вторая находка, поэтому модель её и так не получает; якоря и запреты нужны,
// если когда-нибудь её пустят через модель (там «всего» и «нужно заплатить» были бы
// заявлением о полноте).
func deadlineAmountPhrase(sum int64) Phrase {
	return Phrase{
		Template:  "К этой дате нужно заплатить {amount}.",
		Values:    map[string]string{"{amount}": format.RublesShort(sum)},
		Meaning:   Meaning{Finding: FindingDeadlineAmount, Tone: ToneNotice},
		Anchors:   [][]string{paymentAnchors, {"дат", "срок", "этого", "этому", "этой"}},
		Forbidden: deadlineAmountForbidden,
		// Только по шаблону независимо от порядка находок: замер 2026-11-01 принял 0 из 5, все отказы
		// advice («К указанной дате требуется произвести оплату {amount}.»).
		TemplateOnly: true,
	}
}

func deadlineAmountPartialPhrase(sum int64) Phrase {
	return Phrase{
		Template:  "Известно платежей на {amount}.",
		Values:    map[string]string{"{amount}": format.RublesShort(sum)},
		Meaning:   Meaning{Finding: FindingDeadlineAmountPartial, Tone: ToneNotice},
		Anchors:   [][]string{{"извест"}, paymentAnchors},
		Forbidden: deadlinePartialForbidden,
		// Только по шаблону: по прочтению принятого ответа замера 2026-11-01 (5 из 5) модель писала
		// «Известно, что сумма платежей составляет {amount}.» вместо «Известно платежей на {amount}.»:
		// неполная сумма читается как полная. Валидатор такой текст пропускает.
		TemplateOnly: true,
	}
}

func deadlineAmountUnknownPhrase() Phrase {
	return Phrase{
		Template:     "Сумма платежа пока неизвестна.",
		Values:       map[string]string{},
		Meaning:      Meaning{Finding: FindingDeadlineAmountUnknown, Tone: ToneNotice},
		TemplateOnly: true,
	}
}

// deadlineEmptyPhrase: «в списке нет сроков» — про данные, а не про мир: список может
// быть просто не заполнен, поэтому «сроков нет» не говорим.
func deadlineEmptyPhrase() Phrase {
	return Phrase{
		Template:     "В списке сроков ничего нет.",
		Values:       map[string]string{},
		Meaning:      Meaning{Finding: FindingDeadlineEmpty, Tone: ToneNotice},
		TemplateOnly: true,
	}
}
