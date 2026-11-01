package insights

import (
	"fmt"
	"strings"
	"testing"
	"unicode"
	"unicode/utf8"

	"assistant-backend/internal/reports"
)

func dlItem(title string, off int, amount *int64) reports.DeadlineItem {
	d := off
	return reports.DeadlineItem{Title: title, DueDate: plus(off), AmountKopecks: amount, DaysUntilDue: &d}
}

func dlReport(items ...reports.DeadlineItem) reports.DeadlinesReport {
	a := testAsOf
	r := reports.DeadlinesReport{AsOf: &a, Items: items}
	for i := range r.Items {
		r.Items[i].IsNearest = r.Items[i].DueDate.Time().Equal(r.Items[0].DueDate.Time())
	}
	return r
}

func dlAnswerWith(t *testing.T, f Formulator, items ...reports.DeadlineItem) Answer {
	t.Helper()
	fake := evHealthy(evD29)
	fake.deadlines = dlReport(items...)
	return askRun(t, fake, ReportDeadlines, f)
}

func dlAnswer(t *testing.T, items ...reports.DeadlineItem) Answer {
	return dlAnswerWith(t, nil, items...)
}

func dlTexts(a Answer) []string {
	var out []string
	for _, f := range a.Findings {
		out = append(out, askNorm(f.Text))
	}
	return out
}

func wantTexts(t *testing.T, name string, a Answer, want ...string) {
	t.Helper()
	got := dlTexts(a)
	if len(got) != len(want) {
		t.Errorf("%s: находки %q, ожидались %q", name, got, want)
		return
	}
	for i := range want {
		if got[i] != want[i] {
			t.Errorf("%s: находка %d: %q, ожидалось %q", name, i, got[i], want[i])
		}
	}
}

func kop(rubles int64) *int64 { v := rub(rubles); return &v }

// «Неделя» — дни 0…7 (восемь календарных дней), как у кредиторки.
func TestDeadlinesBoundaries(t *testing.T) {
	cases := []struct {
		days int
		want FindingKind
	}{
		{0, FindingDeadlineToday}, {1, FindingDeadlineSoon}, {7, FindingDeadlineSoon}, {8, FindingDeadlineFar}, {27, FindingDeadlineFar},
	}
	for _, c := range cases {
		a := dlAnswer(t, dlItem("Отчёт", c.days, kop(5_000)))
		if a.Findings[0].Kind != c.want {
			t.Errorf("через %d дн.: %s, ожидалась %s", c.days, a.Findings[0].Kind, c.want)
		}
	}
}

func TestDeadlinesTexts(t *testing.T) {
	cases := []struct {
		name  string
		items []reports.DeadlineItem
		want  []string
		notes []string
	}{
		{"сегодня, сумма известна", []reports.DeadlineItem{dlItem("Аванс по УСН", 0, kop(120_000))},
			[]string{"Сегодня срок: Аванс по УСН.", "К этой дате нужно заплатить 120 тыс. ₽."}, nil},
		{"через три дня, суммы нет", []reports.DeadlineItem{dlItem("РСВ", 3, nil)},
			[]string{"Ближайший срок — РСВ, он наступает через 3 дня.", "Сумма платежа пока неизвестна."}, nil},
		{"дальше недели", []reports.DeadlineItem{dlItem("РСВ и 6-НДФЛ", 27, nil)},
			[]string{"В ближайшую неделю сроков из вашего списка нет, ближайший — РСВ и 6-НДФЛ, 26 октября.", "Сумма платежа пока неизвестна."}, nil},
		{"несколько сроков в один день, суммы известны у всех",
			[]reports.DeadlineItem{dlItem("УСН", 5, kop(120_000)), dlItem("ЕНП", 5, kop(80_000))},
			[]string{"На 4 октября приходится сразу несколько сроков.", "К этой дате нужно заплатить 200 тыс. ₽."}, nil},
		{"несколько сроков, сумма известна не у всех",
			[]reports.DeadlineItem{dlItem("УСН", 5, kop(120_000)), dlItem("РСВ", 5, nil), dlItem("ЕНП", 5, kop(80_000))},
			[]string{"На 4 октября приходится сразу несколько сроков.", "Известно платежей на 200 тыс. ₽."},
			[]string{"Для 1 из 3 сроков сумма не указана."}},
		{"несколько сроков, суммы нет нигде", []reports.DeadlineItem{dlItem("РСВ", 5, nil), dlItem("СЗВ", 5, nil)},
			[]string{"На 4 октября приходится сразу несколько сроков.", "Сумма платежа пока неизвестна."}, nil},
	}
	for _, c := range cases {
		a := dlAnswer(t, c.items...)
		wantTexts(t, c.name, a, c.want...)
		wantNotes := append(append([]string{}, c.notes...), "Прошедшие сроки в этот отчёт не входят.")
		if got := fmt.Sprint(a.Notes); got != fmt.Sprint(wantNotes) {
			t.Errorf("%s: notes %q, ожидались %q", c.name, a.Notes, wantNotes)
		}
	}
}

// Только ближайшая дата: сроки позже не попадают ни в находки, ни в сумму.
func TestDeadlinesOnlyTheNearestDate(t *testing.T) {
	a := dlAnswer(t, dlItem("Первый", 2, kop(10_000)), dlItem("Второй", 9, kop(500_000)), dlItem("Третий", 20, kop(700_000)))
	wantTexts(t, "ближайшая дата", a, "Ближайший срок — Первый, он наступает через 2 дня.", "К этой дате нужно заплатить 10 тыс. ₽.")
	wantKindsOf(t, a, FindingDeadlineSoon, FindingDeadlineAmount)
}

func wantKindsOf(t *testing.T, a Answer, want ...FindingKind) {
	t.Helper()
	wantKinds(t, "виды", a, want...)
}

func TestDeadlinesPastNoteIsAlwaysThere(t *testing.T) {
	const note = "Прошедшие сроки в этот отчёт не входят."
	cases := map[string][]reports.DeadlineItem{
		"пустой список": nil,
		"сегодня":       {dlItem("А", 0, kop(1))},
		"дальше недели": {dlItem("А", 30, nil)},
		"несколько":     {dlItem("А", 3, nil), dlItem("Б", 3, kop(5))},
	}
	for name, items := range cases {
		a := dlAnswer(t, items...)
		if len(a.Notes) == 0 || a.Notes[len(a.Notes)-1] != note {
			t.Errorf("%s: нет постоянной оговорки в конце notes: %q", name, a.Notes)
		}
		if n := countNotes(a, note); n != 1 {
			t.Errorf("%s: оговорка %d раз", name, n)
		}
	}
	// В ответе без данных (as_of неизвестен) отчёта нет, и оговорки нет: сказать нечего.
	f := evHealthy(evD29)
	f.balance.AsOf, f.receivables.AsOf, f.payables.AsOf, f.deadlines.AsOf = nil, nil, nil, nil
	if a := askRun(t, f, ReportDeadlines, nil); a.Status != AnswerNoData || len(a.Notes) != 0 {
		t.Errorf("без данных: %+v", a)
	}
}

func TestDeadlinesEmptyListIsAboutTheListNotTheWorld(t *testing.T) {
	a := dlAnswer(t)
	wantKindsOf(t, a, FindingDeadlineEmpty)
	if a.Findings[0].Text != "В списке сроков ничего нет." || a.Source != SourceTemplate {
		t.Errorf("%+v", a)
	}
}

func TestDeadlinesZeroKnownAmountSaysNothingAboutPayment(t *testing.T) {
	a := dlAnswer(t, dlItem("Нулевая декларация", 2, kop(0)))
	wantKindsOf(t, a, FindingDeadlineSoon)
}

// --- название срока пишет клиент ---

func TestCleanClientTextForDeadlineTitles(t *testing.T) {
	long := strings.Repeat("а", 200)
	cases := []struct {
		name, in, want string
		truncated      bool
	}{
		{"обычное", "Аванс по УСН", "Аванс по УСН", false},
		{"ровно предел", strings.Repeat("б", 80), strings.Repeat("б", 80), false},
		{"на руну больше предела", strings.Repeat("б", 81), strings.Repeat("б", 79) + "…", true},
		{"длинное", long, strings.Repeat("а", 79) + "…", true},
		{"перевод строки и табы", "Отчёт\nза квартал\t\tдля ИФНС\r\n", "Отчёт за квартал для ИФНС", false},
		{"пробелы по краям", "   налог   ", "налог", false},
		{"юникодные пробелы", "налог на имущество", "налог на имущество", false},
		{"управляющие символы", "налог\x00на\x07имущество", "налог на имущество", false},
		{"кавычки", "ООО «Яблоко» и \"Груша\"", "ООО «Яблоко» и \"Груша\"", false},
		{"цифры и «дней»", "Сдать за 30 дней до 25.10", "Сдать за 30 дней до 25.10", false},
		{"эмодзи", "Налог 💰 сдать 🚀", "Налог 💰 сдать 🚀", false},
		{"нулевой пробел внутри слова", "на\u200bлог", "налог", false},
		{"нулевой пробел по краям", "\u200bналог\u200b", "налог", false},
		{"переопределение направления", "\u202eналог\u202c", "налог", false},
		{"переопределение направления в середине", "сдать \u202eотчёт\u202c сегодня", "сдать отчёт сегодня", false},
		{"BOM и мягкий перенос", "\ufeffна\u00adлог", "налог", false},
		{"изоляты направления", "\u2066налог\u2069", "налог", false},
		{"усечение попало на пробел", strings.Repeat("а", 78) + " " + strings.Repeat("б", 10), strings.Repeat("а", 78) + "…", true},
		{"невидимые рядом с пробелами", "на \u200b лог", "на лог", false},
		{"ZWJ в составном эмодзи распадается", "👨\u200d👩", "👨👩", false},
		{"невидимые не считаются в предел", strings.Repeat("б", 80) + "\u200b\u202e", strings.Repeat("б", 80), false},
		{"только невидимые", "\u200b\u202e\ufeff", "без названия", false},
		{"невидимые и пробелы", " \u200b \u202e \n", "без названия", false},
		{"пустое", "", "без названия", false},
		{"только пробелы", " \n\t ", "без названия", false},
	}
	for _, c := range cases {
		got, trunc := cleanClientText(c.in, deadlineTitleRunes, deadlineNoTitle)
		if got != c.want || trunc != c.truncated {
			t.Errorf("%s: %q (усечено=%v), ожидалось %q (усечено=%v)", c.name, got, trunc, c.want, c.truncated)
		}
		if !utf8.ValidString(got) || utf8.RuneCountInString(got) > 80 || strings.ContainsAny(got, "\n\r\t") {
			t.Errorf("%s: некорректный результат %q", c.name, got)
		}
		for _, r := range got {
			if unicode.Is(unicode.Cf, r) {
				t.Errorf("%s: в результате остался невидимый символ U+%04X", c.name, r)
			}
		}
	}
	// Усечение по рунам: эмодзи занимает четыре байта, но одну руну, и не режется посередине.
	emojis := strings.Repeat("💰", 100)
	got, trunc := cleanClientText(emojis, deadlineTitleRunes, deadlineNoTitle)
	if !trunc || !utf8.ValidString(got) || utf8.RuneCountInString(got) != 80 || !strings.HasSuffix(got, "…") {
		t.Errorf("эмодзи: %q (%d рун)", got, utf8.RuneCountInString(got))
	}
}

func TestDeadlinesTruncatedTitleHasAnHonestNote(t *testing.T) {
	a := dlAnswer(t, dlItem(strings.Repeat("в", 200), 2, kop(5_000)))
	if !strings.Contains(a.Findings[0].Text, strings.Repeat("в", 79)+"…") || strings.Contains(a.Findings[0].Text, strings.Repeat("в", 80)) {
		t.Errorf("название не сокращено: %q", a.Findings[0].Text)
	}
	want := []string{"Название срока сокращено до 80 знаков.", "Прошедшие сроки в этот отчёт не входят."}
	if fmt.Sprint(a.Notes) != fmt.Sprint(want) {
		t.Errorf("notes %q", a.Notes)
	}
	if utf8.RuneCountInString(a.Findings[0].Text) > maxCardRunes {
		t.Errorf("главная находка длиннее предела карточки: %d рун", utf8.RuneCountInString(a.Findings[0].Text))
	}
	// Без усечения оговорки нет; при нескольких сроках в день название не показывается.
	if n := countNotes(dlAnswer(t, dlItem("Короткое", 2, nil)), "сокращено"); n != 0 {
		t.Errorf("оговорка об усечении без усечения: %d", n)
	}
	if n := countNotes(dlAnswer(t, dlItem(strings.Repeat("в", 200), 2, nil), dlItem("Другой", 2, nil)), "сокращено"); n != 0 {
		t.Errorf("оговорка об усечении там, где названия не показываются: %d", n)
	}
}

// Странные названия попадают в ответ как есть (после очистки) и не ломают подстановку: в
// них могут быть скобки-плейсхолдеры, они не подставляются повторно.
func TestDeadlinesTrickyTitlesAreSubstitutedLiterally(t *testing.T) {
	titles := []string{
		"Налог за 30 дней", "Годовая отчётность за 2 года", "Аванс 1 млн ₽ и 15%", "{days} и {amount} и {title}",
		"Сдать «РСВ» \"сегодня\"", "Налог налог налог", "Отчёт 💰 🚀", "срок срок", "Дней дней",
	}
	for _, title := range titles {
		a := dlAnswer(t, dlItem(title, 3, kop(5_000)))
		want := "Ближайший срок — " + title + ", он наступает через 3 дня."
		if got := askNorm(a.Findings[0].Text); got != want {
			t.Errorf("название %q: текст %q, ожидался %q", title, got, want)
		}
	}
}

// Название не даёт ложных срабатываний stutter и doubled_unit: собственные шаблоны и
// осмысленные пересказы с такими названиями проходят проверку повторов.
func TestDeadlineTitlesDoNotTriggerTheRepeatRule(t *testing.T) {
	titles := []string{
		"Сдать отчёт за 30 дней", "Налог за 5 лет", "Годовая отчётность за год", "Аванс 1 млн ₽", "Доля 15%",
		"Налог налог", "Дней дней", "срок срок", "Отчёт за 4 месяца", "Оплата в рублях",
	}
	for _, title := range titles {
		phrases := []Phrase{
			deadlineTodayPhrase(title), deadlineSoonPhrase(title, 3), deadlineFarPhrase(title, "26 октября"),
		}
		for _, p := range phrases {
			if rej := checkRepeats(p.Template, p.Values); rej != "" {
				t.Errorf("название %q: собственный шаблон %q: %s", title, p.Template, rej)
			}
		}
		// Пересказы без запятой после названия: следующее слово не единица измерения. Название,
		// начинающееся с «срок», после слова «срок» модели — настоящий повтор («срок срок»), и
		// правило его, верно, отклоняет: проверяется отдельно ниже.
		if strings.HasPrefix(strings.ToLower(title), "срок") {
			continue
		}
		for _, text := range []string{
			"Ближайший срок {title} наступает через {days}.",
			"Ближайший срок: {title}. Он наступает через {days}.",
		} {
			if _, err := ValidateOutput(text, deadlineSoonPhrase(title, 3)); err != nil {
				t.Errorf("название %q: пересказ %q отклонён: %v", title, text, err)
			}
		}
	}
}

// --- запросы к модели ---

func TestDeadlinesRequestsHaveNoClientData(t *testing.T) {
	scenarios := map[string][]reports.DeadlineItem{
		"today":    {dlItem("Секретный налог Яблонеград 98765", 0, kop(640_000))},
		"far":      {dlItem("Секретный налог Яблонеград 98765", 27, kop(640_000))},
		"same_day": {dlItem("Секретный налог Яблонеград 98765", 5, kop(640_000)), dlItem("Другой", 5, nil)},
	}
	for name, items := range scenarios {
		model := &txFormulator{out: "ответ"}
		dlAnswerWith(t, model, items...)
		if model.calls() != 1 {
			t.Fatalf("%s: модель вызвана %d раз (должна один раз, только для первой находки)", name, model.calls())
		}
		req := model.reqs[0]
		all := req.System + "\n" + req.User
		if txContainsDigit(all) {
			t.Errorf("%s: в запросе цифра: %s", name, req.User)
		}
		for _, leak := range []string{"Секретный", "Яблонеград", "налог", "тыс.", "₽", "640", "98765", "октября"} {
			if strings.Contains(all, leak) {
				t.Errorf("%s: в запросе данные клиента %q: %s", name, leak, req.User)
			}
		}
		if strings.Contains(req.System, "we_owe") || strings.Contains(req.User, `"debt"`) {
			t.Errorf("%s: у сроков нет направления долга: %s", name, req.User)
		}
	}
}

func TestDeadlinesOnlyTheFirstFindingGoesToTheModel(t *testing.T) {
	model := &txFormulator{out: "Сегодня срок: {title}."}
	a := dlAnswerWith(t, model, dlItem("Аванс", 0, kop(5_000)))
	if model.calls() != 1 || a.Source != SourceLLM || a.Findings[1].Text != "К этой дате нужно заплатить 5 тыс. ₽." {
		t.Errorf("вызовов %d, source %s, находки %+v", model.calls(), a.Source, a.Findings)
	}
	// Пустой список и «суммы нет» — только шаблоны.
	m2 := &txFormulator{out: "x"}
	dlAnswerWith(t, m2)
	if m2.calls() != 0 {
		t.Errorf("модель вызвана для пустого списка: %d", m2.calls())
	}
	for name, p := range deadlinePhrases() {
		want := name == "unknown" || name == "empty" || name == "soon" || name == "amount" || name == "partial"
		if p.TemplateOnly != want {
			t.Errorf("%s: TemplateOnly = %v", name, p.TemplateOnly)
		}
	}
}

// --- смысл: время, отрицание, сумма ---

func deadlinePhrases() map[string]Phrase {
	return map[string]Phrase{
		"today":    deadlineTodayPhrase("Аванс"),
		"soon":     deadlineSoonPhrase("Аванс", 3),
		"same_day": deadlineSameDayPhrase("4 октября"),
		"far":      deadlineFarPhrase("Аванс", "26 октября"),
		"amount":   deadlineAmountPhrase(rub(5_000)),
		"partial":  deadlineAmountPartialPhrase(rub(5_000)),
		"unknown":  deadlineAmountUnknownPhrase(),
		"empty":    deadlineEmptyPhrase(),
	}
}

func TestDeadlineTemplatesPassTheirOwnValidatorAndRepeatRule(t *testing.T) {
	for name, p := range deadlinePhrases() {
		if rej := checkRepeats(p.Template, p.Values); rej != "" {
			t.Errorf("%s: %s", name, rej)
		}
		// Остальные TemplateOnly-фразы не проверяются; «сумма» и «сумма частично» — защитный признак
		// (после даты, в модель не попадают), их якоря и запреты оставлены и должны принимать свой шаблон.
		if p.TemplateOnly && name != "amount" && name != "partial" {
			continue
		}
		if _, err := ValidateOutput(p.Template, p); err != nil {
			t.Errorf("%s: собственный шаблон отклонён: %v", name, err)
		}
	}
}

func TestDeadlineFlippedMeaningIsRejected(t *testing.T) {
	cases := []struct{ phrase, text string }{
		{"today", "Срок был вчера: {title}."},
		{"today", "Прошедший срок, сегодня {title}."},
		{"soon", "Прошедшие сроки: ближайший — {title}, через {days}."},
		{"far", "В ближайшую неделю прошедших сроков из вашего списка нет, ближайший — {title}, {date}."},
		{"today", "Сегодня срок просрочен: {title}."},
		{"today", "Через {days} срок: {title}."},
		{"today", "Сегодня сроков нет: {title}."},
		{"today", "Срок {title}."},
		{"soon", "Срок {title} был {days} назад."},
		{"soon", "Ближайший срок {title} просрочен на {days}."},
		{"soon", "Сегодня ближайший срок — {title}, через {days}."},
		{"soon", "Ближайший срок — {title}, он прошёл {days} назад."},
		{"soon", "Ближайший срок — {title}, завтра, через {days}."},
		{"soon", "Ближайших сроков нет, через {days} — {title}."},
		{"soon", "Ближайший {title}, наступает через {days}."},
		{"far", "В ближайшую неделю есть срок из вашего списка: {title}, {date}."},
		{"far", "Сегодня сроков из вашего списка нет, ближайший — {title}, {date}."},
		{"far", "В ближайшую неделю сроков нет, ближайший — {title}, {date}."},
		{"far", "Сроков из вашего списка нет, ближайший — {title}, {date}."},
		{"far", "В ближайшую неделю сроков из списка просрочено, ближайший — {title}, {date}."},
		{"far", "В ближайшую неделю срок из списка имеется, нет — {title}, {date}."},
		{"same_day", "На {date} приходится один срок."},
		{"same_day", "На {date} приходятся просроченные несколько сроков."},
		{"same_day", "На {date} сроков нет."},
		{"same_day", "На {date} приходится единственный срок."},
		{"amount", "К этой дате вам должны {amount}."},
		{"amount", "К этой дате поступят платежи на {amount}."},
		{"amount", "Всего к этой дате нужно заплатить {amount}."},
		{"amount", "Итого к этой дате платежей на {amount}."},
		{"amount", "К этой дате платить нечего, было {amount}."},
		{"amount", "Нужно заплатить {amount}."},
		{"partial", "К этой дате нужно заплатить {amount}."},
		{"partial", "Всего известно платежей на {amount}."},
		{"partial", "Итого известно платежей на {amount}."},
		{"partial", "Платежей на {amount}."},
		{"partial", "Известно, что придётся заплатить {amount}."},
	}
	phrases := deadlinePhrases()
	for _, c := range cases {
		if _, err := ValidateOutput(c.text, phrases[c.phrase]); err == nil {
			t.Errorf("%s: принят перевёрнутый смысл %q", c.phrase, c.text)
		}
	}
}

func TestDeadlineParaphrasesAreAccepted(t *testing.T) {
	phrases := deadlinePhrases()
	cases := []struct{ phrase, text string }{
		{"today", "Сегодня наступает срок: {title}."},
		{"soon", "До ближайшего срока — {title} — остаётся {days}."},
		{"soon", "Ближайший срок: {title}, через {days}."},
		{"same_day", "На {date} назначено сразу несколько сроков."},
		{"far", "На ближайшей неделе сроков из вашего списка нет; следующий — {title}, {date}."},
		{"far", "В ближайшую неделю сроков из списка не предстоит, ближайший — {title}, {date}."},
		{"amount", "К этой дате потребуется оплатить {amount}."},
		{"partial", "Известны платежи на {amount}."},
	}
	for _, c := range cases {
		if _, err := ValidateOutput(c.text, phrases[c.phrase]); err != nil {
			t.Errorf("%s: пересказ %q отклонён: %v", c.phrase, c.text, err)
		}
	}
}

// Спецификация запретов и якорей выписана отдельно от кода (как у кредиторки).
var (
	wantDeadlineTime      = []string{"просроч", "прошл", "прошел", "прошед", "истекл", "истекш", "истек.", "истек,", "истек:", "истек;", "истек —", "назад", "опозд", "вчера", "завтра", "послезавтра"}
	wantDeadlineAffirmed  = append(append([]string{}, wantDeadlineTime...), "нет", "отсутств")
	wantDeadlineAmount    = append(append([]string{}, wantDeadlineAffirmed...), "нечего", "получ", "поступ", "дебитор", "клиент", "покупател", "всего", "итого", "суммарн", "в сумме", "общ")
	wantDeadlinePartial   = append(append([]string{}, wantDeadlineAmount...), "нужно", "необходимо", "придется", "должн", "обязан")
	wantDeadlineForbidden = map[string][]string{
		"today":    append(append([]string{}, wantDeadlineAffirmed...), "через"),
		"soon":     append(append([]string{}, wantDeadlineAffirmed...), "сегодня"),
		"same_day": append(append([]string{}, wantDeadlineAffirmed...), "единств"),
		"far":      append(append([]string{}, wantDeadlineTime...), "есть", "имеется", "имеются", "сегодня"),
		"amount":   wantDeadlineAmount,
		"partial":  wantDeadlinePartial,
	}
)

func TestEveryDeadlineForbiddenStemIsEffective(t *testing.T) {
	phrases := deadlinePhrases()
	for name, want := range wantDeadlineForbidden {
		p := phrases[name]
		have := map[string]bool{}
		for _, stem := range p.Forbidden {
			have[stem] = true
		}
		if len(p.Forbidden) != len(want) {
			t.Errorf("%s: запретов %d, в спецификации %d", name, len(p.Forbidden), len(want))
		}
		for _, stem := range want {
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

func TestEveryDeadlineAnchorGroupIsRequired(t *testing.T) {
	cases := []struct{ phrase, text, missing string }{
		{"today", "Срок: {title}.", "сегодня"},
		{"soon", "Ближайший срок — {title}, {days}.", "через/остал/остает"},
		{"soon", "Ближайшая сдача — {title}, через {days}.", "срок"},
		{"same_day", "На {date} приходятся сроки.", "несколько"},
		{"same_day", "На {date} приходится сразу несколько дел.", "срок"},
		{"far", "В ближайшую неделю сроков из вашего списка, ближайший — {title}, {date}.", "отрицание"},
		{"far", "Сроков из вашего списка нет, ближайший — {title}, {date}.", "неделя"},
		{"far", "В ближайшую неделю сроков нет, ближайший — {title}, {date}.", "список"},
		{"amount", "К этой дате {amount}.", "действие"},
		{"amount", "Нужно заплатить {amount}.", "дата"},
		{"partial", "Платежей на {amount}.", "известно"},
		{"partial", "Известно на {amount}.", "платежи"},
	}
	phrases := deadlinePhrases()
	for _, c := range cases {
		// Сначала проверяем, что текст не отсекается по другой причине: нужен именно missing_anchor.
		if _, err := ValidateOutput(c.text, phrases[c.phrase]); err != RejectMissingAnchor {
			t.Errorf("%s без группы «%s»: %q: причина %v, ожидалась missing_anchor", c.phrase, c.missing, c.text, err)
		}
	}
}

// Настоящий повтор на стыке слова модели и названия срока — не ложное срабатывание.
func TestDeadlineTitleStartingWithTheModelsWordIsARealRepeat(t *testing.T) {
	p := deadlineSoonPhrase("срок сдачи", 3)
	if _, err := ValidateOutput("Ближайший срок {title} наступает через {days}.", p); err != RejectStutter {
		t.Errorf("«срок срок сдачи»: %v", err)
	}
	// Тот же текст с тире (шаблон) — не повтор.
	if _, err := ValidateOutput(p.Template, p); err != nil {
		t.Errorf("шаблон с тире отклонён: %v", err)
	}
}

// «Истекает» — настоящее время, это нормальная фраза для срока сегодня; «истёк» — прошедшее.
func TestDeadlineExpiryWordsAreToldApart(t *testing.T) {
	p := deadlineTodayPhrase("Аванс")
	for _, ok := range []string{"Сегодня истекает срок: {title}.", "Сегодня срок {title} истекает."} {
		if _, err := ValidateOutput(ok, p); err != nil {
			t.Errorf("%q отклонено: %v", ok, err)
		}
	}
	for _, bad := range []string{"Сегодня срок истёк: {title}.", "Срок истёк, сегодня {title}.", "Сегодня срок истекло: {title}.", "Сегодня истекший срок: {title}.", "Срок истёк; сегодня {title}.", "Срок истёк — сегодня {title}."} {
		if _, err := ValidateOutput(bad, p); err == nil {
			t.Errorf("%q принято", bad)
		}
	}
}

// Срок «скоро» всегда по шаблону (замер: 5 и 10 из 20); модель не вызывается, а запрос,
// если фразу когда-нибудь пустят в модель, по-прежнему не содержит данных клиента.
func TestDeadlineSoonNeverGoesToTheModel(t *testing.T) {
	model := &txFormulator{out: "Ближайший срок — {title}, он наступает через {days}."}
	a := dlAnswerWith(t, model, dlItem("Секретный", 5, kop(640_000)))
	if model.calls() != 0 || a.Source != SourceTemplate || askNorm(a.Findings[0].Text) != "Ближайший срок — Секретный, он наступает через 5 дней." {
		t.Errorf("вызовов %d, source %s, находки %+v", model.calls(), a.Source, a.Findings)
	}
	soon := deadlineSoonPhrase("Секретный", 5)
	req := BuildRequest(soon.Meaning, soon.Template, soon.Anchors)
	if txContainsDigit(req.System+req.User) || strings.Contains(req.User, "Секретный") {
		t.Errorf("в запросе данные клиента: %s", req.User)
	}
}

// as_of известен, а дней до срока в строке нет (в отчёте так не бывает): ничего не утверждаем,
// кроме постоянной оговорки.
func TestDeadlinesUnknownDaysMakeNoClaims(t *testing.T) {
	item := dlItem("Аванс", 3, kop(5_000))
	item.DaysUntilDue = nil
	a := dlAnswer(t, item)
	wantKinds(t, "дней нет", a, FindingNone)
	if len(a.Notes) != 1 || a.Notes[0] != "Прошедшие сроки в этот отчёт не входят." {
		t.Errorf("notes %q", a.Notes)
	}
}

// Невидимые символы в названии не доходят до ответа, а название из них одних — «без названия».
func TestDeadlineTitleInvisibleCharactersNeverReachTheAnswer(t *testing.T) {
	a := dlAnswer(t, dlItem("Аванс\u200b по\u202e УСН", 0, kop(5_000)))
	if got := askNorm(a.Findings[0].Text); got != "Сегодня срок: Аванс по УСН." {
		t.Errorf("текст: %q", got)
	}
	for _, f := range a.Findings {
		for _, r := range f.Text {
			if unicode.Is(unicode.Cf, r) {
				t.Errorf("в тексте находки невидимый символ U+%04X", r)
			}
		}
	}
	b := dlAnswer(t, dlItem("\u200b\u202e", 0, nil))
	if got := askNorm(b.Findings[0].Text); got != "Сегодня срок: без названия." {
		t.Errorf("пустое название: %q", got)
	}
}

// Ни у одного срока даты нет известной суммы: вторая находка «сумма неизвестна», без
// частичной фразы и без оговорки «Для N из M сроков».
func TestDeadlinesNoKnownAmountAtAll(t *testing.T) {
	cases := map[string][]reports.DeadlineItem{
		"один срок":                    {dlItem("РСВ", 2, nil)},
		"два срока в день":             {dlItem("РСВ", 2, nil), dlItem("СЗВ", 2, nil)},
		"три срока в день":             {dlItem("РСВ", 2, nil), dlItem("СЗВ", 2, nil), dlItem("ЕФС", 2, nil)},
		"сумма известна у другой даты": {dlItem("РСВ", 2, nil), dlItem("УСН", 9, kop(120_000))},
	}
	for name, items := range cases {
		a := dlAnswer(t, items...)
		if len(a.Findings) != 2 || a.Findings[1].Kind != FindingDeadlineAmountUnknown || a.Findings[1].Text != "Сумма платежа пока неизвестна." {
			t.Errorf("%s: находки %+v", name, a.Findings)
		}
		if n := countNotes(a, "сумма не указана"); n != 0 {
			t.Errorf("%s: оговорка о неуказанной сумме при полном отсутствии сумм: %q", name, a.Notes)
		}
		for _, f := range a.Findings {
			if f.Kind == FindingDeadlineAmount || f.Kind == FindingDeadlineAmountPartial {
				t.Errorf("%s: лишняя находка %s", name, f.Kind)
			}
		}
	}
}

// Ближайший срок выбирается по дате, а не по порядку строк и не по is_nearest.
func TestDeadlinesNearestIsChosenByDateNotByOrderOrFlag(t *testing.T) {
	early := dlItem("Ранний", 2, kop(10_000))
	late := dlItem("Поздний", 20, kop(99_000))
	want := []string{"Ближайший срок — Ранний, он наступает через 2 дня.", "К этой дате нужно заплатить 10 тыс. ₽."}

	orders := map[string][]reports.DeadlineItem{
		"по хронологии":      {early, late},
		"в обратном порядке": {late, early},
		"ранний посередине":  {late, early, dlItem("Ещё позже", 40, nil)},
	}
	for name, items := range orders {
		fake := evHealthy(evD29)
		d := testAsOf
		fake.deadlines = reports.DeadlinesReport{AsOf: &d, Items: items}
		// is_nearest выставлен неверно: у позднего срока, а у раннего снят.
		for i := range fake.deadlines.Items {
			fake.deadlines.Items[i].IsNearest = fake.deadlines.Items[i].Title == "Поздний"
		}
		wantTexts(t, name+" (is_nearest неверен)", askRun(t, fake, ReportDeadlines, nil), want...)

		for i := range fake.deadlines.Items {
			fake.deadlines.Items[i].IsNearest = false
		}
		wantTexts(t, name+" (is_nearest нигде)", askRun(t, fake, ReportDeadlines, nil), want...)
	}

	// Несколько сроков на самую раннюю дату, поданные вразнобой: группа та же.
	fake := evHealthy(evD29)
	d := testAsOf
	fake.deadlines = reports.DeadlinesReport{AsOf: &d, Items: []reports.DeadlineItem{
		dlItem("Поздний", 20, kop(1)), dlItem("А", 4, kop(120_000)), dlItem("Б", 4, nil),
	}}
	a := askRun(t, fake, ReportDeadlines, nil)
	wantTexts(t, "группа вразнобой", a, "На 3 октября приходится сразу несколько сроков.", "Известно платежей на 120 тыс. ₽.")
}

// Отрицательные дни (отчёт их не отдаёт) не превращаются в «через -1 день».
func TestDeadlinesNegativeDaysMakeNoClaims(t *testing.T) {
	a := dlAnswer(t, dlItem("Аванс", -1, kop(5_000)))
	wantKinds(t, "отрицательные дни", a, FindingNone)
	if len(a.Notes) != 1 || a.Notes[0] != "Прошедшие сроки в этот отчёт не входят." {
		t.Errorf("notes %q", a.Notes)
	}
}

// Вид находки и тон каждой фразы выписаны отдельно от кода и уходят в запрос к модели.
func TestDeadlineMeaningFindingAndTone(t *testing.T) {
	want := map[string]struct {
		finding FindingKind
		tone    Tone
	}{
		"today": {FindingDeadlineToday, ToneAlarm}, "soon": {FindingDeadlineSoon, ToneNotice},
		"same_day": {FindingDeadlineSameDay, ToneNotice}, "far": {FindingDeadlineFar, ToneNotice},
		"amount": {FindingDeadlineAmount, ToneNotice}, "partial": {FindingDeadlineAmountPartial, ToneNotice},
		"unknown": {FindingDeadlineAmountUnknown, ToneNotice}, "empty": {FindingDeadlineEmpty, ToneNotice},
	}
	for name, p := range deadlinePhrases() {
		w := want[name]
		if p.Meaning.Finding != w.finding || p.Meaning.Tone != w.tone {
			t.Errorf("%s: смысл %+v, ожидались finding=%s tone=%s", name, p.Meaning, w.finding, w.tone)
		}
		req := BuildRequest(p.Meaning, p.Template, p.Anchors)
		if !strings.Contains(req.User, `"finding":"`+string(w.finding)+`"`) || !strings.Contains(req.User, `"tone":"`+string(w.tone)+`"`) {
			t.Errorf("%s: в запросе нет вида находки или тона: %s", name, req.User)
		}
	}
	// Вид находки в ответе совпадает с видом в смысле фразы.
	for days, kind := range map[int]FindingKind{0: FindingDeadlineToday, 3: FindingDeadlineSoon, 20: FindingDeadlineFar} {
		a := dlAnswer(t, dlItem("А", days, nil))
		if a.Findings[0].Kind != kind {
			t.Errorf("через %d дн.: вид %s, ожидался %s", days, a.Findings[0].Kind, kind)
		}
	}
}
