package insights

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/reports"
)

func askNorm(s string) string { return strings.ReplaceAll(s, " ", " ") }

// askRun вызывает Ask без модели (если f == nil) или с подставной моделью.
func askRun(t *testing.T, src Reports, report AskReport, f Formulator) Answer {
	t.Helper()
	txCaptureLog(t)
	var n *Narrator
	if f == nil {
		n = NewNarrator(nil)
	} else {
		n = NewNarrator(f)
	}
	a, err := n.Ask(context.Background(), src, uuid.New(), report, "", time.Second)
	if err != nil {
		t.Fatalf("Ask(%s): %v", report, err)
	}
	return a
}

func askKinds(a Answer) []FindingKind {
	var out []FindingKind
	for _, f := range a.Findings {
		out = append(out, f.Kind)
	}
	return out
}

func wantKinds(t *testing.T, name string, a Answer, want ...FindingKind) {
	t.Helper()
	got := askKinds(a)
	if len(got) != len(want) {
		t.Fatalf("%s: находки %v, ожидались %v", name, got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("%s: находки %v, ожидались %v", name, got, want)
		}
	}
}

func askBalance(balance int64, change *int64, history ...int64) reports.BalanceReport {
	a := testAsOf
	r := reports.BalanceReport{AsOf: &a, BalanceKopecks: balance, Change30dKopecks: change}
	for i, v := range history {
		r.History = append(r.History, reports.BalancePoint{Date: plus(i - len(history) + 1), BalanceKopecks: v})
	}
	return r
}

// --- balance: изменение за месяц ---

func TestBalanceChangePhrases(t *testing.T) {
	cases := []struct {
		name    string
		balance int64
		delta   *int64
		want    string
		dir     Direction
		only    bool
	}{
		{"рост больше 15%", rub(1_151_000), ptrK(rub(151_000)), "За месяц остаток вырос на 151 тыс. ₽: сейчас 1,2 млн ₽.", DirectionUp, false},
		{"ровно +15% — без существенных изменений", rub(1_150_000), ptrK(rub(150_000)), "За месяц остаток существенно не изменился: сейчас 1,2 млн ₽.", Direction(""), false},
		{"ровно −15% — без существенных изменений", rub(850_000), ptrK(-rub(150_000)), "За месяц остаток существенно не изменился: сейчас 850 тыс. ₽.", Direction(""), false},
		{"падение больше 15%", rub(849_000), ptrK(-rub(151_000)), "За месяц остаток снизился на 151 тыс. ₽: сейчас 849 тыс. ₽.", DirectionDown, false},
		{"нулевое изменение", rub(500_000), ptrK(0), "За месяц остаток существенно не изменился: сейчас 500 тыс. ₽.", Direction(""), false},
		{"месяц назад был ноль — любой рост значим", rub(100_000), ptrK(rub(100_000)), "За месяц остаток вырос на 100 тыс. ₽: сейчас 100 тыс. ₽.", DirectionUp, false},
		{"месяц назад был минус — рост значим", rub(10_000), ptrK(rub(60_000)), "За месяц остаток вырос на 60 тыс. ₽: сейчас 10 тыс. ₽.", DirectionUp, false},
		{"отрицательный остаток без изменения", -rub(100), ptrK(0), "За месяц остаток существенно не изменился: сейчас −100 ₽.", Direction(""), false},
		{"изменение неизвестно", rub(500_000), nil, "Изменение остатка за месяц неизвестно: нет данных на дату месяц назад. Сейчас 500 тыс. ₽.", Direction(""), true},
	}
	for _, c := range cases {
		p := balanceChangePhrase(askBalance(c.balance, c.delta))
		if got := askNorm(p.Text()); got != c.want {
			t.Errorf("%s: текст %q, ожидался %q", c.name, got, c.want)
		}
		if p.Meaning.Direction != c.dir || p.TemplateOnly != c.only || p.Meaning.Finding != FindingBalanceChange {
			t.Errorf("%s: смысл %+v, TemplateOnly=%v", c.name, p.Meaning, p.TemplateOnly)
		}
	}
}

// «Неизвестно» не превращается моделью в «не изменился»: модель не вызывается.
func TestBalanceChangeUnknownNeverGoesToTheModel(t *testing.T) {
	f := evHealthy(evD29)
	f.balance.Change30dKopecks = nil
	model := &txFormulator{out: "За месяц остаток не изменился: {balance}."}
	a := askRun(t, f, ReportBalance, model)
	if model.calls() != 0 {
		t.Errorf("модель вызвана %d раз для «неизвестно»", model.calls())
	}
	if len(a.Findings) != 1 || !strings.Contains(a.Findings[0].Text, "неизвестно") || a.Source != SourceTemplate {
		t.Errorf("ответ %+v", a)
	}
}

// --- balance: набор и порядок находок ---

func TestBalanceFindingsOrderAndCap(t *testing.T) {
	// Остаток ≤ 0 и падает: нулевой остаток, кассовый разрыв (платёж на 1 000 ₽ через 5 дней),
	// запас хода пропущен, затем изменение. Находок больше трёх не выдаём.
	f := evHealthy(evD29)
	f.balance = askBalance(0, ptrK(-rub(500)), rub(500), rub(300), 0)
	f.payables.Items = []reports.PayableItem{cgPayable(rub(1_000), 5), cgPayableNoDate(rub(700))}
	a := askRun(t, f, ReportBalance, nil)
	wantKinds(t, "остаток 0", a, FindingBalanceNonPositive, "cash_gap_30d", FindingBalanceChange)
	for _, k := range askKinds(a) {
		if k == "runway" {
			t.Error("запас хода при остатке ≤ 0 должен быть пропущен")
		}
	}
	if len(a.Notes) < 2 || !strings.Contains(a.Notes[0], "Учтены только известные платежи") {
		t.Errorf("пояснения кассового разрыва: %q", a.Notes)
	}
}

func TestBalanceFindingsAllFourAreCappedAtThree(t *testing.T) {
	// Положительный остаток: разрыв, запас хода, изменение и «самый низкий» — четыре; в ответе три.
	f := evHealthy(evD29)
	f.balance = askBalance(rub(9_000), ptrK(-rub(5_000)), rub(14_000), rub(12_000), rub(9_000))
	f.payables.Items = []reports.PayableItem{cgPayable(rub(20_000), 5)}
	f.profit[""] = reports.ProfitReport{AsOf: f.profit[""].AsOf, Months: f.profit[""].Months}
	a := askRun(t, f, ReportBalance, nil)
	if len(a.Findings) != maxFindings {
		t.Fatalf("находок %d (%v), ожидалось %d", len(a.Findings), askKinds(a), maxFindings)
	}
	if k := askKinds(a); k[0] != "cash_gap_30d" || k[1] != "runway" || k[2] != FindingBalanceChange {
		t.Errorf("порядок %v", k)
	}
}

func TestBalanceLowIsReportedWhenTodayIsTheMinimum(t *testing.T) {
	f := evHealthy(evD29)
	f.balance = askBalance(rub(1_000_000), ptrK(-rub(500_000)), rub(1_600_000), rub(1_200_000), rub(1_000_000))
	a := askRun(t, f, ReportBalance, nil)
	wantKinds(t, "минимум", a, FindingBalanceChange, FindingBalanceLow)
	if askNorm(a.Findings[1].Text) != "Сегодняшний остаток — самый низкий за месяц." {
		t.Errorf("текст: %q", a.Findings[1].Text)
	}
}

func TestBalanceAtLow(t *testing.T) {
	cases := []struct {
		name string
		hist []int64
		want bool
	}{
		{"нет истории", nil, false},
		{"одна точка", []int64{5}, false},
		{"сегодня минимум", []int64{9, 7, 5}, true},
		{"минимум был раньше", []int64{9, 5, 7}, false},
		{"плоское окно", []int64{5, 5, 5}, false},
		{"минимум повторяется сегодня", []int64{9, 5, 5}, true},
		{"сегодня максимум", []int64{5, 7, 9}, false},
	}
	for _, c := range cases {
		if got := balanceAtLow(askBalance(0, nil, c.hist...)); got != c.want {
			t.Errorf("%s: %v, ожидалось %v", c.name, got, c.want)
		}
	}
}

func TestBalanceNonPositiveText(t *testing.T) {
	for _, bal := range []int64{0, -rub(1), -1} {
		f := evHealthy(evD29)
		f.balance = askBalance(bal, ptrK(0))
		a := askRun(t, f, ReportBalance, nil)
		if a.Findings[0].Kind != FindingBalanceNonPositive ||
			a.Findings[0].Text != "На счёте нет денег: остаток нулевой или отрицательный." {
			t.Errorf("остаток %d: %+v", bal, a.Findings[0])
		}
	}
	f := evHealthy(evD29)
	f.balance = askBalance(1, ptrK(0))
	if a := askRun(t, f, ReportBalance, nil); a.Findings[0].Kind == FindingBalanceNonPositive {
		t.Error("остаток в одну копейку — не нулевой")
	}
}

// --- ответ в целом ---

func TestAskNoData(t *testing.T) {
	f := evHealthy(evD29)
	f.balance.AsOf, f.receivables.AsOf, f.payables.AsOf, f.deadlines.AsOf = nil, nil, nil, nil
	f.profit[""] = reports.ProfitReport{}
	f.expenses = map[string]reports.ExpensesReport{"": {}}
	for _, r := range []AskReport{ReportBalance, ReportReceivables} {
		a := askRun(t, f, r, nil)
		if a.Status != AnswerNoData || a.AsOf != nil || a.Source != SourceTemplate || len(a.Notes) != 0 ||
			len(a.Findings) != 1 || a.Findings[0].Kind != FindingNoData || a.Findings[0].Text != "Данных пока нет: синхронизация ещё не прошла." {
			t.Errorf("%s: %+v", r, a)
		}
	}
}

func TestAskOnlyTheFirstFindingGoesToTheModel(t *testing.T) {
	f := evHealthy(evD29)
	f.balance = askBalance(rub(1_000_000), ptrK(-rub(500_000)), rub(1_600_000), rub(1_200_000), rub(1_000_000))
	model := &txFormulator{out: "За месяц остаток упал на {change}: теперь {balance}."}
	a := askRun(t, f, ReportBalance, model)
	if model.calls() != 1 {
		t.Fatalf("модель вызвана %d раз, ожидался один (первая находка)", model.calls())
	}
	if a.Source != SourceLLM || askNorm(a.Findings[0].Text) != "За месяц остаток упал на 500 тыс. ₽: теперь 1 млн ₽." {
		t.Errorf("главная находка: %+v, source %s", a.Findings[0], a.Source)
	}
	if a.Findings[1].Text != "Сегодняшний остаток — самый низкий за месяц." {
		t.Errorf("вторая находка должна быть шаблоном: %q", a.Findings[1].Text)
	}
	if ctx := model.ctxs[0]; ctx == nil {
		t.Error("модель вызвана без контекста")
	} else if _, ok := ctx.Deadline(); !ok {
		t.Error("у вызова модели нет собственного дедлайна")
	}
}

func TestAskModelFailureFallsBackToTemplate(t *testing.T) {
	f := evHealthy(evD29)
	model := &txFormulator{err: errors.New("недоступна")}
	a := askRun(t, f, ReportBalance, model)
	if a.Source != SourceTemplate || a.Status != AnswerOK || len(a.Findings) == 0 {
		t.Errorf("ответ %+v", a)
	}
}

func TestAskReportsErrorsAndMisuse(t *testing.T) {
	txCaptureLog(t)
	n := NewNarrator(nil)
	f := evHealthy(evD29)
	f.fail["Balance"] = errors.New("база недоступна")
	if _, err := n.Ask(context.Background(), f, uuid.New(), ReportBalance, "", time.Second); err == nil {
		t.Error("ошибка отчёта должна возвращаться ошибкой, а не пустым ответом")
	}
	for _, bad := range []AskReport{"nope", "", "Balance", " balance"} {
		if _, err := n.Ask(context.Background(), evHealthy(evD29), uuid.New(), bad, "", time.Second); !errors.Is(err, ErrBadAskArguments) {
			t.Errorf("report %q: ошибка %v, ожидалась ErrBadAskArguments", bad, err)
		}
	}
}

// Проверка вида отчёта стоит до обращения к данным, и ветка default в switch Ask её не заменяет: default
// достигается только после evaluate, который ходит за отчётами, а при неизвестном as_of отвечает «данных нет»
// без ошибки. Неизвестный вид должен давать ErrBadAskArguments, пустой Answer и ни одного обращения к src,
// даже когда данных нет.
func TestAskUnknownReportIsRejectedBeforeTouchingTheData(t *testing.T) {
	txCaptureLog(t)
	n := NewNarrator(nil)
	cases := []struct {
		name   string
		report AskReport
	}{
		{"неизвестное имя", "nope"},
		{"пустое имя", ""},
		{"регистр имеет значение", "Balance"},
		{"пробел перед именем", " balance"},
	}
	for _, c := range cases {
		f := evHealthy(evD29)
		f.balance.AsOf, f.receivables.AsOf, f.payables.AsOf, f.deadlines.AsOf = nil, nil, nil, nil
		f.profit[""] = reports.ProfitReport{}
		f.expenses = map[string]reports.ExpensesReport{"": {}}
		a, err := n.Ask(context.Background(), f, uuid.New(), c.report, "", time.Second)
		if !errors.Is(err, ErrBadAskArguments) {
			t.Errorf("%s: ошибка %v, ожидалась ErrBadAskArguments", c.name, err)
		}
		if a.Status != "" || a.Report != "" || a.AsOf != nil || a.Source != "" || len(a.Findings) != 0 || len(a.Notes) != 0 {
			t.Errorf("%s: ответ %+v, ожидался пустой Answer", c.name, a)
		}
		if len(f.calls) != 0 {
			t.Errorf("%s: обращения к src: %v, ожидалось ни одного", c.name, f.calls)
		}
	}
}

func TestAskReportKinds(t *testing.T) {
	for _, r := range []AskReport{ReportBalance, ReportReceivables, ReportPayables, ReportDeadlines, ReportExpenses, ReportProfit} {
		if !r.Valid() {
			t.Errorf("%s не признан отчётом", r)
		}
	}
	for _, r := range []AskReport{"", "Balance", "cashflow", " balance"} {
		if r.Valid() {
			t.Errorf("%q признан отчётом", r)
		}
	}
	for r, want := range map[AskReport]bool{ReportExpenses: true, ReportProfit: true, ReportBalance: false, ReportReceivables: false, ReportPayables: false, ReportDeadlines: false} {
		if r.HasPeriod() != want {
			t.Errorf("%s: HasPeriod = %v", r, r.HasPeriod())
		}
	}
}

func TestNoChangeThresholdIsTheCategoryOne(t *testing.T) {
	if askNoChangeBps != 1500 {
		t.Errorf("порог «без существенных изменений» = %d б.п., в ТЗ — 15%%", askNoChangeBps)
	}
}

// --- receivables ---

func TestReceivablesFindings(t *testing.T) {
	f := evHealthy(evD29)
	f.receivables = report(dated("ООО «А»", rub(100_000), 45), dated("ООО «Б»", rub(640_000), 62), dated("ИП В", rub(10_000), 5))
	a := askRun(t, f, ReportReceivables, nil)
	if a.Status != AnswerOK || a.AsOf == nil || len(a.Findings) < 2 {
		t.Fatalf("ответ %+v", a)
	}
	for _, fd := range a.Findings {
		if fd.Kind != "receivable_overdue" {
			t.Errorf("вид %q, ожидался receivable_overdue", fd.Kind)
		}
	}
	if !strings.Contains(a.Findings[0].Text, "ООО «Б»") || !strings.Contains(askNorm(a.Findings[0].Text), "62 дня") {
		t.Errorf("первой должна идти самая тяжёлая просрочка: %q", a.Findings[0].Text)
	}
}

func TestReceivablesNoOverdue(t *testing.T) {
	f := evHealthy(evD29)
	f.receivables = report(dated("ООО «А»", rub(100_000), 30), dated("ИП В", rub(10_000), 5))
	a := askRun(t, f, ReportReceivables, nil)
	wantKinds(t, "без просрочки", a, FindingReceivablesNoOverdue)
	if a.Findings[0].Text != "Долгов с просрочкой больше месяца нет." {
		t.Errorf("текст %q", a.Findings[0].Text)
	}
}

// Нет даты as_of — правило не оценено, и «долгов нет» говорить нельзя.
func TestReceivablesUnknownIsNotNoOverdue(t *testing.T) {
	f := evHealthy(evD29)
	f.receivables.AsOf = nil
	a := askRun(t, f, ReportReceivables, nil)
	for _, fd := range a.Findings {
		if fd.Kind == FindingReceivablesNoOverdue {
			t.Errorf("«долгов нет» при неоценённом правиле: %+v", a)
		}
	}
}

func TestReceivablesUndatedCaveatGoesToNotes(t *testing.T) {
	f := evHealthy(evD29)
	f.receivables = report(dated("ООО «А»", rub(100_000), 5), undated("ИП Б", rub(50_000)))
	a := askRun(t, f, ReportReceivables, nil)
	if len(a.Notes) == 0 {
		t.Errorf("оговорка о долгах без срока потеряна: %+v", a)
	}
}

// --- в запросе к модели ничего клиентского ---

func TestAskPhrasesAreValidDigitFreeAndAnchored(t *testing.T) {
	phrases := map[string]Phrase{
		"nonpositive": balanceNonPositivePhrase(),
		"low":         balanceLowPhrase(),
		"no_overdue":  noOverduePhrase(),
		"up":          balanceChangePhrase(askBalance(rub(2_000_000), ptrK(rub(1_000_000)))),
		"down":        balanceChangePhrase(askBalance(rub(1_000_000), ptrK(-rub(1_000_000)))),
		"flat":        balanceChangePhrase(askBalance(rub(1_000_000), ptrK(0))),
		"unknown":     balanceChangePhrase(askBalance(rub(1_000_000), nil)),
	}
	for name, p := range phrases {
		// TemplateOnly пропускается, кроме «просрочки нет»: признак поставлен по замеру 2026-11-01, якоря
		// оставлены, и собственный шаблон по-прежнему должен их проходить.
		checked := !p.TemplateOnly || name == "no_overdue"
		if checked {
			if _, err := ValidateOutput(p.Template, p); err != nil {
				t.Errorf("%s: собственный шаблон не проходит проверку: %v", name, err)
			}
		}
		req := BuildRequest(p.Meaning, p.Template, p.Anchors)
		if txContainsDigit(req.System + req.User) {
			t.Errorf("%s: в запросе цифра: %s", name, req.User)
		}
		for ph, v := range p.Values {
			if strings.Contains(req.User, v) {
				t.Errorf("%s: в запросе значение %s", name, ph)
			}
		}
		if !checked {
			continue
		}
		if len(p.Anchors) == 0 && name != "nonpositive" {
			// у фраз без плейсхолдеров смысл держат только якоря
			t.Errorf("%s: нет якорей", name)
		}
	}
	// Смысл фраз уходит в запрос: вид находки и направление.
	wantMeaning := map[string]struct {
		finding FindingKind
		dir     Direction
	}{
		"nonpositive": {FindingBalanceNonPositive, ""}, "low": {FindingBalanceLow, DirectionDown},
		"no_overdue": {FindingReceivablesNoOverdue, ""}, "up": {FindingBalanceChange, DirectionUp},
		"down": {FindingBalanceChange, DirectionDown}, "flat": {FindingBalanceChange, ""},
		"unknown": {FindingBalanceChange, ""},
	}
	for name, w := range wantMeaning {
		m := phrases[name].Meaning
		if m.Finding != w.finding || m.Direction != w.dir {
			t.Errorf("%s: смысл %+v, ожидались finding=%s direction=%q", name, m, w.finding, w.dir)
		}
		req := BuildRequest(m, phrases[name].Template, phrases[name].Anchors)
		if !strings.Contains(req.User, `"finding":"`+string(w.finding)+`"`) {
			t.Errorf("%s: в запросе нет вида находки: %s", name, req.User)
		}
		if w.dir != "" && !strings.Contains(req.User, `"direction":"`+string(w.dir)+`"`) {
			t.Errorf("%s: в запросе нет направления: %s", name, req.User)
		}
	}
	// «Вырос» вместо «снизился» (и наоборот) не должно проходить.
	up, down := phrases["up"], phrases["down"]
	if _, err := ValidateOutput("За месяц остаток снизился на {change}: сейчас {balance}.", up); err == nil {
		t.Error("рост принят в формулировке со снижением")
	}
	if _, err := ValidateOutput("За месяц остаток вырос на {change}: сейчас {balance}.", down); err == nil {
		t.Error("снижение принято в формулировке с ростом")
	}
	if _, err := ValidateOutput("На счёте мало денег: остаток небольшой.", phrases["nonpositive"]); err == nil {
		t.Error("«мало денег» принято вместо «нет денег / нулевой / отрицательный»")
	}
	if _, err := ValidateOutput("Сегодняшний остаток — самый высокий за месяц.", phrases["low"]); err == nil {
		t.Error("«самый высокий» принят вместо «самый низкий»")
	}
	for _, bad := range []string{
		"Есть долги с просрочкой больше месяца.",  // обратный смысл
		"Долгов с просрочкой нет.",                // без срока: шире, чем проверяет правило
		"Оплат за месяц нет.",                     // не про просрочку
		"Просрочки по долгам больше месяца есть.", // отрицания нет
	} {
		if _, err := ValidateOutput(bad, phrases["no_overdue"]); err == nil {
			t.Errorf("принято %q вместо «долгов с просрочкой больше месяца нет»", bad)
		}
	}
	if _, err := ValidateOutput("Просроченных долгов старше месяца у вас нет.", phrases["no_overdue"]); err != nil {
		t.Errorf("осмысленный пересказ отклонён: %v", err)
	}
}

// Главный инвариант: то, что Narrator на самом деле отправляет модели при /ask, не
// содержит ни цифр, ни имён контрагентов, ни значений плейсхолдеров.
func TestAskRequestsSentToTheModelHaveNoClientData(t *testing.T) {
	f := evHealthy(evD29)
	f.receivables = report(dated("Яблонеград", rub(640_000), 62))
	f.balance = askBalance(rub(1_000_000), ptrK(-rub(500_000)), rub(1_600_000), rub(1_000_000))
	for _, r := range []AskReport{ReportReceivables, ReportBalance} {
		model := &txFormulator{out: "ответ"}
		askRun(t, f, r, model)
		if model.calls() != 1 {
			t.Fatalf("%s: модель вызвана %d раз", r, model.calls())
		}
		req := model.reqs[0]
		all := req.System + "\n" + req.User
		if txContainsDigit(all) {
			t.Errorf("%s: в запросе к модели цифра: %s", r, req.User)
		}
		for _, leak := range []string{"Яблонеград", "тыс.", "млн", "₽", "62", "640", "500"} {
			if strings.Contains(all, leak) {
				t.Errorf("%s: в запросе к модели данные клиента %q: %s", r, leak, req.User)
			}
		}
	}
}

// В JSON ответа списки — всегда [] и никогда null, и в ответе без данных тоже.
func TestAnswerListsAreNeverNil(t *testing.T) {
	f := evHealthy(evD29)
	ok := askRun(t, f, ReportBalance, nil)
	f.balance.AsOf, f.receivables.AsOf = nil, nil
	empty := askRun(t, f, ReportReceivables, nil)
	for name, a := range map[string]Answer{"ok": ok, "no_data": empty} {
		if a.Notes == nil || a.Findings == nil {
			t.Errorf("%s: Notes=%v Findings=%v", name, a.Notes, a.Findings)
		}
	}
}

// Порог изменения и порог скачка — одни и те же константы, что в правиле category_change:
// итоговые находки /ask используют их же, а не копии.
func TestAskThresholdsAreTheRuleConstants(t *testing.T) {
	if askNoChangeBps != categoryChangeBps || categoryChangeBps != 1500 {
		t.Errorf("порог изменения: ask=%d, правило=%d, в ТЗ 1500", askNoChangeBps, categoryChangeBps)
	}
	if categorySpikeBps != 10_000 {
		t.Errorf("порог скачка = %d б.п., в ТЗ рост на 100%% и больше (10000)", categorySpikeBps)
	}
}

// Границы классификации в копейках, выраженные через сами константы.
func TestClassifyBoundariesUseTheConstants(t *testing.T) {
	const base = int64(1_000_000)
	changeEdge := base * categoryChangeBps / 10_000 // ровно 15%
	spikeEdge := base * categorySpikeBps / 10_000   // ровно +100%
	cases := []struct {
		name string
		cur  int64
		want Tier
		ok   bool
	}{
		{"ровно 15% — не флаг", base + changeEdge, "", false},
		{"15% плюс копейка — изменение", base + changeEdge + 1, TierChange, true},
		{"минус ровно 15% — не флаг", base - changeEdge, "", false},
		{"минус 15% и копейка — изменение", base - changeEdge - 1, TierChange, true},
		{"удвоение без копейки — ещё изменение", base + spikeEdge - 1, TierChange, true},
		{"ровно удвоение — скачок", base + spikeEdge, TierSpike, true},
		{"больше чем удвоение — скачок", base + spikeEdge + 1, TierSpike, true},
	}
	for _, c := range cases {
		got, ok := classify(c.cur, base)
		if ok != c.ok || (ok && got.tier != c.want) {
			t.Errorf("%s: classify(%d, %d) = %+v, %v; ожидалось %q, %v", c.name, c.cur, base, got, ok, c.want, c.ok)
		}
	}
}

// period передаётся только отчётам с периодом; для остальных непустой period — ошибка вызова.
func TestAskPeriodArgument(t *testing.T) {
	txCaptureLog(t)
	n := NewNarrator(nil)
	ctx := context.Background()
	for _, r := range []AskReport{ReportBalance, ReportReceivables, ReportPayables, ReportDeadlines} {
		r := r
		if _, err := n.Ask(ctx, evHealthy(evD29), uuid.New(), r, "this_month", time.Second); !errors.Is(err, ErrBadAskArguments) {
			t.Errorf("period у %s: ошибка %v, ожидалась ErrBadAskArguments", r, err)
		}
	}
	// Реализованные отчёты без периода работают как раньше.
	if a, err := n.Ask(ctx, evHealthy(evD29), uuid.New(), ReportBalance, "", time.Second); err != nil || a.Status != AnswerOK {
		t.Errorf("balance без period: %+v, %v", a, err)
	}
}
