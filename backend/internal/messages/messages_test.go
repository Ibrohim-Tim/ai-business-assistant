package messages_test

import (
	"reflect"
	"regexp"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/control"
	"assistant-backend/internal/format"
	"assistant-backend/internal/messages"
	"assistant-backend/internal/tax"
)

func msg(id, key string, imp messages.Importance, amount int64, order int) messages.Message {
	return messages.Message{ID: id, Key: key, Importance: imp, Amount: amount, Order: order, Text: id}
}

func ids(in []messages.Message) []string {
	out := make([]string, len(in))
	for i, m := range in {
		out[i] = m.ID
	}
	return out
}

func TestSortByImportanceThenSumThenOrderThenID(t *testing.T) {
	in := []messages.Message{
		msg("e", "e", messages.Info, 0, 2),
		msg("d", "d", messages.Info, 0, 1),
		msg("c", "c", messages.Attention, 100, 0),
		msg("b", "b", messages.Attention, 500, 0),
		msg("a", "a", messages.Important, 1, 9),
		msg("z2", "z2", messages.Info, 0, 3),
		msg("z1", "z1", messages.Info, 0, 3),
	}
	got := ids(messages.Sort(in))
	want := []string{"a", "b", "c", "d", "e", "z1", "z2"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("порядок %v, ждали %v", got, want)
	}
	if in[0].ID != "e" {
		t.Error("Sort изменил вход")
	}
	if len(messages.Sort(nil)) != 0 {
		t.Error("пустой вход")
	}
}

func TestSortEqualImportanceEqualSumKeepsOrderThenID(t *testing.T) {
	in := []messages.Message{msg("b", "b", messages.Info, 5, 0), msg("a", "a", messages.Info, 5, 0)}
	if got := ids(messages.Sort(in)); !reflect.DeepEqual(got, []string{"a", "b"}) {
		t.Fatalf("%v", got)
	}
}

func TestDedupKeepsTheMoreImportantThenTheLargerSum(t *testing.T) {
	cases := []struct {
		name string
		in   []messages.Message
		want []string
	}{
		{"важнее", []messages.Message{msg("x", "k", messages.Info, 10, 0), msg("y", "k", messages.Attention, 1, 0)}, []string{"y"}},
		{"больше сумма при равной важности", []messages.Message{msg("x", "k", messages.Info, 10, 0), msg("y", "k", messages.Info, 11, 0)}, []string{"y"}},
		{"равны: остаётся первое", []messages.Message{msg("x", "k", messages.Info, 10, 0), msg("y", "k", messages.Info, 10, 0)}, []string{"x"}},
		{"менее важное не заменяет", []messages.Message{msg("x", "k", messages.Important, 1, 0), msg("y", "k", messages.Info, 99, 0)}, []string{"x"}},
		{"разные ключи", []messages.Message{msg("x", "k1", messages.Info, 1, 0), msg("y", "k2", messages.Info, 1, 0)}, []string{"x", "y"}},
		{"пусто", nil, []string{}},
	}
	for _, c := range cases {
		if got := ids(messages.Dedup(c.in)); !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s: %v, ждали %v", c.name, got, c.want)
		}
	}
}

func TestLimit(t *testing.T) {
	five := []messages.Message{msg("1", "1", messages.Info, 0, 0), msg("2", "2", messages.Info, 0, 1), msg("3", "3", messages.Info, 0, 2), msg("4", "4", messages.Info, 0, 3), msg("5", "5", messages.Info, 0, 4)}
	cases := []struct {
		n, shown, more int
	}{{3, 3, 2}, {5, 5, 0}, {6, 5, 0}, {4, 4, 1}, {0, 0, 5}, {-1, 0, 5}}
	for _, c := range cases {
		s, more := messages.Limit(five, c.n)
		if len(s) != c.shown || more != c.more {
			t.Errorf("n=%d: показано %d, скрыто %d; ждали %d и %d", c.n, len(s), more, c.shown, c.more)
		}
	}
	if s, more := messages.Limit(nil, 3); len(s) != 0 || more != 0 {
		t.Errorf("пустой список: %d %d", len(s), more)
	}
	if messages.DefaultLimit != 3 {
		t.Errorf("слотов на экране %d, ждали 3", messages.DefaultLimit)
	}
}

func TestImportanceAndScreens(t *testing.T) {
	for _, i := range []messages.Importance{messages.Important, messages.Attention, messages.Info} {
		if !i.Valid() {
			t.Errorf("%s не признан", i)
		}
	}
	if messages.Importance("").Valid() || messages.Importance("critical").Valid() {
		t.Error("лишние значения важности")
	}
	for _, s := range []string{"tax", "tax_usn", "expenses", "control", "money", "overview"} {
		if !messages.ValidScreen(s) {
			t.Errorf("экран %s", s)
		}
	}
	if messages.ValidScreen("") || messages.ValidScreen("settings") {
		t.Error("лишние экраны")
	}
}

// Баннер «расходов без категории»: порог 1% периода, на границе сообщение есть, ниже порога нет; текст из подстановки.
func TestUncategorizedBannerThreshold(t *testing.T) {
	banner := func(bps int) []messages.Message {
		return messages.Compute(messages.ScreenExpenses, messages.Facts{Expenses: &messages.ExpensesFacts{Period: "p", ShareBps: bps, TotalKopecks: 5_000_00}})
	}
	if got := banner(messages.UncategorizedMinBps - 1); len(got) != 0 {
		t.Fatalf("ниже порога: %+v", got)
	}
	got := banner(messages.UncategorizedMinBps)
	if len(got) != 1 || got[0].Text != "1% расходов без категории" || got[0].Importance != messages.Attention || got[0].Amount != 5_000_00 || !got[0].Chat {
		t.Fatalf("на пороге: %+v", got)
	}
	if got := banner(1234); got[0].Text != "12% расходов без категории" {
		t.Errorf("12%%: %q", got[0].Text)
	}
	if got := messages.Compute(messages.ScreenExpenses, messages.Facts{}); len(got) != 0 {
		t.Errorf("без данных: %+v", got)
	}
	// на другом экране ссылка не строится: у проблемы один главный экран, остальные экраны сообщения не получают
	if got := messages.Compute(messages.ScreenTaxUsn, messages.Facts{Expenses: &messages.ExpensesFacts{ShareBps: 5000}}); len(got) != 0 {
		t.Errorf("баннер вне главного экрана: %+v", got)
	}
}

func TestCashGapIsOnlyAReference(t *testing.T) {
	f := messages.Facts{CashGap: &messages.CashGapFacts{Gap: true, Text: "Возможен кассовый разрыв с 3 февраля, до −10 ₽.", Sum: 10}}
	main := messages.Compute(messages.ScreenMoney, f)
	other := messages.Compute(messages.ScreenOverview, f)
	if len(main) != 1 || main[0].Text != f.CashGap.Text || main[0].Link != nil || main[0].Importance != messages.Important {
		t.Fatalf("главный экран: %+v", main)
	}
	if len(other) != 1 || other[0].Link == nil || other[0].Link.Screen != messages.ScreenMoney {
		t.Fatalf("экран-ссылка: %+v", other)
	}
	for _, f := range []messages.Facts{{}, {CashGap: &messages.CashGapFacts{Gap: false, Text: "x"}}, {CashGap: &messages.CashGapFacts{Gap: true}}} {
		if got := messages.Compute(messages.ScreenMoney, f); len(got) != 0 {
			t.Errorf("без причины: %+v", got)
		}
	}
}

func TestControlAdapterKeepsKeysAndOrder(t *testing.T) {
	f := messages.Facts{Findings: []control.Finding{
		{ID: "overdue_payables", Key: "overdue_payables||2026-12", Importance: "important", Title: "Просроченная кредиторка", Headline: "Просрочено"},
		{ID: "recon_gaps", Key: "recon_gaps||2026-12", Importance: "info", Title: "Расхождения сверки", Headline: "Есть"},
	}}
	got := messages.Compute(messages.ScreenControl, f)
	if len(got) != 2 || got[0].ID != "control.overdue_payables" || got[0].Key != "overdue_payables||2026-12" || got[1].Importance != messages.Info {
		t.Fatalf("%+v", got)
	}
	if got[0].Text != "Просроченная кредиторка: Просрочено" {
		t.Errorf("текст: %q", got[0].Text)
	}
	if other := messages.Compute(messages.ScreenOverview, f); len(other) != 0 {
		t.Errorf("находки вне «Контроля»: %+v", other)
	}
}

func TestChatFactsOnlyFlaggedMessages(t *testing.T) {
	in := []messages.Message{{ID: "a", Chat: true}, {ID: "b"}, {ID: "c", Chat: true}}
	if got := ids(messages.ChatFacts(in)); !reflect.DeepEqual(got, []string{"a", "c"}) {
		t.Fatalf("%v", got)
	}
	if len(messages.ChatFacts(nil)) != 0 {
		t.Error("пусто")
	}
}

// Налоговые вопросы приходят адаптером: ключ несёт период, главный экран тот, что запросили, порядок чтения сохраняется среди равных.
func TestTaxAdapter(t *testing.T) {
	qs := tax.Questions(tax.QuestionFacts{RateBps: 500, MinTaxBps: 100, ReviewKopecks: 700_00})
	f := messages.Facts{TaxPeriod: "q1", TaxQuestions: qs}
	got := messages.Compute(messages.ScreenTaxUsn, f)
	if len(got) != 4 || got[0].ID != "tax.review_payments" || got[1].ID != "tax.rate_basis" || got[2].ID != "tax.previous_losses" || got[3].ID != "tax.advances" {
		t.Fatalf("порядок: %v", ids(got))
	}
	if got[0].Key != "tax.review_payments||q1" || got[0].Amount != 700_00 {
		t.Errorf("%+v", got[0])
	}
	if len(messages.Compute(messages.ScreenExpenses, f)) != 0 {
		t.Error("налоговые вопросы на чужом экране")
	}
}

// В шаблонах реестра нет вписанных цифр: числа только подстановкой. Исключения перечислены явно (сейчас их нет).
func TestRegistryTemplatesHaveNoLiteralNumbers(t *testing.T) {
	allowed := map[string]bool{}
	digit := regexp.MustCompile(`[0-9]`)
	for _, e := range messages.Registry {
		if digit.MatchString(e.Template) && !allowed[e.ID] {
			t.Errorf("%s: в шаблоне цифра: %q", e.ID, e.Template)
		}
		if !strings.Contains(e.Template, "{") {
			t.Errorf("%s: у шаблона нет подстановки", e.ID)
		}
		if len(e.Screens) == 0 || !messages.ValidScreen(e.Screens[0]) || !e.Importance.Valid() || e.Cond == nil {
			t.Errorf("%s: неполная запись", e.ID)
		}
		for _, bad := range []string{"успешно", "пожалуйста", "!"} {
			if strings.Contains(strings.ToLower(e.Template), bad) {
				t.Errorf("%s: слово %q вне стиля", e.ID, bad)
			}
		}
	}
	seen := map[string]bool{}
	for _, e := range messages.Registry {
		if seen[e.ID] {
			t.Errorf("повтор ID %s", e.ID)
		}
		seen[e.ID] = true
	}
}

// Защитная ветка «Допущений для проверки не выявлено» доходит до экрана тем же путём, что остальные строки списка.
func TestNoQuestionsBranchReachesTheScreen(t *testing.T) {
	got := messages.Compute(messages.ScreenTaxUsn, messages.Facts{TaxPeriod: "year", TaxQuestions: tax.NoQuestions()})
	if len(got) != 1 || got[0].ID != "tax.none" || got[0].Text != "Допущений для проверки не выявлено." || got[0].Importance != messages.Info {
		t.Fatalf("%+v", got)
	}
	if got[0].Key != "tax.none||year" {
		t.Errorf("ключ: %q", got[0].Key)
	}
}

func deadline(title string, due time.Time, amount *int64) messages.DeadlineFact {
	return messages.DeadlineFact{Title: title, Due: due, Amount: amount}
}

// Срок это сообщение с датой: название, день, при известной сумме сумма; близкий срок важнее; прошедшего срока и срока без даты данных нет.
func TestDeadlinesBecomeMessagesWithDates(t *testing.T) {
	asOf := time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)
	plus := func(d int) time.Time { return asOf.AddDate(0, 0, d) }
	sum := int64(75_000_00)
	f := messages.Facts{AsOf: asOf, Deadlines: []messages.DeadlineFact{
		deadline("Прошедший срок", plus(-1), nil),
		deadline("Сегодня", plus(0), nil),
		deadline("Близкий с суммой", plus(messages.DeadlineSoonDays), &sum),
		deadline("Дальний", plus(messages.DeadlineSoonDays+1), nil),
		deadline("Дальний", plus(messages.DeadlineSoonDays+1), nil),
	}}
	got := messages.Compute(messages.ScreenDeadlines, f)
	byTitle := map[string]messages.Message{}
	for _, m := range got {
		byTitle[m.Title] = m
	}
	if len(got) != 3 {
		t.Fatalf("сообщений %d, ждали 3 (прошедший срок пропущен, повтор схлопнут): %+v", len(got), got)
	}
	if m := byTitle["Сегодня"]; m.DueDate != "2026-09-29" || m.Importance != messages.Attention || m.Text != "Сегодня: срок 29 сентября" {
		t.Errorf("срок сегодня: %+v", m)
	}
	m := byTitle["Близкий с суммой"]
	if m.Importance != messages.Attention || m.Amount != sum || m.DueDate != "2026-10-06" || !strings.HasSuffix(m.Text, ", "+format.Rubles(sum)) {
		t.Errorf("граница «близкого» срока и сумма: %+v", m)
	}
	if m := byTitle["Дальний"]; m.Importance != messages.Info || m.Amount != 0 || strings.Contains(m.Text, "₽") {
		t.Errorf("дальний срок: %+v", m)
	}
	if byTitle["Близкий с суммой"].Key != "deadline.due|Близкий с суммой|2026-10-06" {
		t.Errorf("ключ: %q", byTitle["Близкий с суммой"].Key)
	}
	// на других экранах сроков нет; без даты данных сроков нет
	if len(messages.Compute(messages.ScreenMoney, f)) != 0 {
		t.Error("сроки вне своего экрана")
	}
	if got := messages.Compute(messages.ScreenDeadlines, messages.Facts{Deadlines: f.Deadlines}); len(got) != 0 {
		t.Errorf("без даты данных: %+v", got)
	}
}

// Порог баннера «без категории» задан числом, а не только константой: 0,99% баннера нет, ровно 1% есть.
func TestUncategorizedThresholdIsOnePercent(t *testing.T) {
	for _, c := range []struct {
		bps  int
		want int
	}{{99, 0}, {100, 1}, {101, 1}} {
		got := messages.Compute(messages.ScreenExpenses, messages.Facts{Expenses: &messages.ExpensesFacts{ShareBps: c.bps}})
		if len(got) != c.want {
			t.Errorf("%d б.п.: сообщений %d, ждали %d", c.bps, len(got), c.want)
		}
	}
	if messages.UncategorizedMinBps != 100 {
		t.Errorf("порог %d, ждали 100 б.п. (1%%)", messages.UncategorizedMinBps)
	}
}

// Сроки в сообщениях идут в порядке отчёта «Сроки» (по дате), если важность и сумма равны.
func TestDeadlineMessagesKeepTheReportOrder(t *testing.T) {
	asOf := time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)
	var ds []messages.DeadlineFact
	for i, name := range []string{"А", "Б", "В", "Г"} {
		ds = append(ds, deadline(name, asOf.AddDate(0, 0, 20+i), nil))
	}
	got := messages.Compute(messages.ScreenDeadlines, messages.Facts{AsOf: asOf, Deadlines: ds})
	var titles []string
	for _, m := range got {
		titles = append(titles, m.Title)
	}
	if strings.Join(titles, ",") != "А,Б,В,Г" {
		t.Errorf("порядок сроков: %v", titles)
	}
}
