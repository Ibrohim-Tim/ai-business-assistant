package reports

import (
	"fmt"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/testutil"
)

// Тексты графиков: только факты, без оценок. Ожидаемые строки написаны здесь буква в букву; неразрывный пробел (U+00A0),
// знак рубля (U+20BD) и настоящий минус (U+2212) заданы числовыми кодами, а суммы форматирует отдельная функция теста.

var (
	nb     = string(rune(0xA0))
	rubSgn = string(rune(0x20BD))
)

// rub — сумма в целых рублях: «1 500 000 ₽» (между разрядами и перед знаком неразрывный пробел).
func rub(v int64) string {
	s := fmt.Sprint(v)
	var groups []string
	for len(s) > 3 {
		groups = append([]string{s[len(s)-3:]}, groups...)
		s = s[:len(s)-3]
	}
	groups = append([]string{s}, groups...)
	return strings.Join(groups, nb) + nb + rubSgn
}

func rk(rubles int64) int64 { return rubles * 100 }

// dm — «29 сентября» с неразрывным пробелом; ld — «29 сентября 2026 года» для текстов графиков: неразрывные пробелы внутри
// «29 сентября» и внутри «2026 года», между ними обычный пробел (цепочка не длиннее 14 знаков, иначе на крупном шрифте слово рвётся).
func dm(day int, month string) string { return fmt.Sprintf("%d%s%s", day, nb, month) }
func ld(day int, month string, year int) string {
	return fmt.Sprintf("%d%s%s %d%sгода", day, nb, month, year, nb)
}

func TestChartBalanceTexts(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Тексты", "Тест")
	snapshot(t, db, c.ID, date(2026, time.August, 31), rk(1_200_000))
	snapshot(t, db, c.ID, date(2026, time.September, 29), rk(1_500_000))
	svc := chartSvc(db)

	got, err := svc.ChartBalanceSeries(bg, c.ID, "", 3)
	mustNoErr(t, err)
	wantSummary := "Остаток на " + ld(29, "сентября", 2026) + ": " + rub(1_500_000) + "." + " Данные начинаются с " + ld(31, "августа", 2026) + "."
	wantSpeech := "Деньги на счёте. Остаток на конец месяца: июль 2026 — нет данных; август 2026 — " + rub(1_200_000) +
		"; сентябрь 2026, на " + dm(29, "сентября") + " — " + rub(1_500_000) + ". Данные начинаются с " + ld(31, "августа", 2026) + "."
	if got.SummaryText != wantSummary {
		t.Errorf("summary:\n%q\nожидалось:\n%q", got.SummaryText, wantSummary)
	}
	if got.SpeechText != wantSpeech {
		t.Errorf("speech:\n%q\nожидалось:\n%q", got.SpeechText, wantSpeech)
	}

	// без пропусков в начале ряда фразы «Данные начинаются» нет
	two, err := svc.ChartBalanceSeries(bg, c.ID, "", 2)
	mustNoErr(t, err)
	if want := "Остаток на " + ld(29, "сентября", 2026) + ": " + rub(1_500_000) + "."; two.SummaryText != want {
		t.Errorf("summary без пропусков: %q, ожидалось %q", two.SummaryText, want)
	}
	if strings.Contains(two.SpeechText, "Данные начинаются") {
		t.Errorf("speech без пропусков содержит «Данные начинаются»: %q", two.SpeechText)
	}
	// минус на отрицательном остатке — настоящий (U+2212)
	snapshot(t, db, c.ID, date(2026, time.September, 30), -rk(5))
	neg, err := svc.ChartBalanceSeries(bg, c.ID, "", 1)
	mustNoErr(t, err)
	if want := "Остаток на " + ld(30, "сентября", 2026) + ": " + string(rune(0x2212)) + "5" + nb + rubSgn + "."; neg.SummaryText != want {
		t.Errorf("отрицательный остаток: %q, ожидалось %q", neg.SummaryText, want)
	}
}

func TestChartCashflowTexts(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Тексты потока", "Тест")
	snapshot(t, db, c.ID, date(2026, time.July, 1), 1)
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1)
	incomeRow(t, db, c.ID, rk(300_000), date(2026, time.August, 10))
	expense(t, db, c.ID, "Аренда", rk(100_000), date(2026, time.August, 11))
	incomeRow(t, db, c.ID, rk(500_000), date(2026, time.September, 10))
	expense(t, db, c.ID, "Аренда", rk(700_000), date(2026, time.September, 11))
	svc := chartSvc(db)

	got, err := svc.ChartCashflowSeries(bg, c.ID, "", 2)
	mustNoErr(t, err)
	wantSummary := "С 1 по " + dm(29, "сентября") + ": доходы " + rub(500_000) + ", расходы " + rub(700_000) + ", убыток " + rub(200_000) + "."
	wantSpeech := "Доходы, расходы и прибыль по месяцам: август 2026 — доходы " + rub(300_000) + ", расходы " + rub(100_000) + ", прибыль " + rub(200_000) +
		"; сентябрь 2026, данные на " + dm(29, "сентября") + " — доходы " + rub(500_000) + ", расходы " + rub(700_000) + ", убыток " + rub(200_000) + "."
	if got.SummaryText != wantSummary {
		t.Errorf("summary:\n%q\nожидалось:\n%q", got.SummaryText, wantSummary)
	}
	if got.SpeechText != wantSpeech {
		t.Errorf("speech:\n%q\nожидалось:\n%q", got.SpeechText, wantSpeech)
	}

	// целый месяц: «В августе», прибыль нулевая — «прибыль 0 ₽», а не «убыток»
	aug, err := svc.ChartCashflowSeries(bg, c.ID, "2026-08", 1)
	mustNoErr(t, err)
	if want := "В августе: доходы " + rub(300_000) + ", расходы " + rub(100_000) + ", прибыль " + rub(200_000) + "."; aug.SummaryText != want {
		t.Errorf("целый месяц: %q, ожидалось %q", aug.SummaryText, want)
	}
	incomeRow(t, db, c.ID, rk(10), date(2026, time.July, 10))
	expense(t, db, c.ID, "Х", rk(10), date(2026, time.July, 11))
	jul, err := svc.ChartCashflowSeries(bg, c.ID, "2026-07", 1)
	mustNoErr(t, err)
	if want := "В июле: доходы " + rub(10) + ", расходы " + rub(10) + ", прибыль " + rub(0) + "."; jul.SummaryText != want {
		t.Errorf("нулевая прибыль: %q, ожидалось %q", jul.SummaryText, want)
	}

	// все месяцы ряда до первого снимка: данных нет, названа дата начала
	old, err := svc.ChartCashflowSeries(bg, c.ID, "2026-05", 2)
	mustNoErr(t, err)
	if want := "За эти месяцы данных ещё нет. Данные начинаются с " + ld(1, "июля", 2026) + "."; old.SummaryText != want {
		t.Errorf("до первого снимка: %q, ожидалось %q", old.SummaryText, want)
	}
	if want := "Доходы, расходы и прибыль по месяцам: апрель 2026 — нет данных; май 2026 — нет данных."; old.SpeechText != want {
		t.Errorf("speech до первого снимка: %q, ожидалось %q", old.SpeechText, want)
	}
}

func TestChartExpensesTexts(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Тексты расходов", "Тест")
	snapshot(t, db, c.ID, date(2026, time.August, 1), 1)
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1)
	expense(t, db, c.ID, "Аренда", rk(600_000), date(2026, time.September, 5))
	expense(t, db, c.ID, "Зарплата", rk(400_000), date(2026, time.September, 6))
	expense(t, db, c.ID, "Аренда", rk(500_000), date(2026, time.August, 5))
	expense(t, db, c.ID, "Зарплата", rk(400_000), date(2026, time.August, 6))
	svc := chartSvc(db)

	got, err := svc.ChartExpensesByCategorySeries(bg, c.ID, "", 6)
	mustNoErr(t, err)
	wantSummary := "С 1 по " + dm(29, "сентября") + " расходы: " + rub(1_000_000) + ". Больше всего — «Аренда»: " + rub(600_000) + ", 60%."
	wantSpeech := "Расходы по статьям. С 1 по " + dm(29, "сентября") + " всего " + rub(1_000_000) + "." +
		" «Аренда» — " + rub(600_000) + ", 60% всех расходов, в прошлом периоде " + rub(500_000) + "." +
		" «Зарплата» — " + rub(400_000) + ", 40% всех расходов, в прошлом периоде " + rub(400_000) + "."
	if got.SummaryText != wantSummary {
		t.Errorf("summary:\n%q\nожидалось:\n%q", got.SummaryText, wantSummary)
	}
	if got.SpeechText != wantSpeech {
		t.Errorf("speech:\n%q\nожидалось:\n%q", got.SpeechText, wantSpeech)
	}

	// свёртка: «Остальные статьи (1 статья)»
	top1, err := svc.ChartExpensesByCategorySeries(bg, c.ID, "", 1)
	mustNoErr(t, err)
	if want := " Остальные статьи (1" + nb + "статья) — " + rub(400_000) + ", 40% всех расходов, в прошлом периоде " + rub(400_000) + "."; !strings.HasSuffix(top1.SpeechText, want) {
		t.Errorf("свёртка в речи: %q, ожидался хвост %q", top1.SpeechText, want)
	}

	// целый месяц: «В августе»; первая дата данных 1 августа не позже начала месяца — фразы про начало данных нет
	aug, err := svc.ChartExpensesByCategorySeries(bg, c.ID, "2026-08", 6)
	mustNoErr(t, err)
	if want := "В августе расходы: " + rub(900_000) + ". Больше всего — «Аренда»: " + rub(500_000) + ", 56%."; aug.SummaryText != want {
		t.Errorf("август: %q, ожидалось %q", aug.SummaryText, want)
	}
	if strings.Contains(aug.SummaryText, "Данные начинаются") {
		t.Errorf("в августе данные начинаются с 1 августа, фраза про начало данных лишняя: %q", aug.SummaryText)
	}
	// данные начались позже начала периода: сказано об этом
	late := testutil.CreateClient(t, db, "Данные с середины", "Тест")
	snapshot(t, db, late.ID, date(2026, time.September, 15), 1)
	expense(t, db, late.ID, "Аренда", rk(10), date(2026, time.September, 16))
	l, err := svc.ChartExpensesByCategorySeries(bg, late.ID, "", 6)
	mustNoErr(t, err)
	if !strings.HasSuffix(l.SummaryText, " Данные начинаются с "+ld(15, "сентября", 2026)+".") || !strings.HasSuffix(l.SpeechText, " Данные начинаются с "+ld(15, "сентября", 2026)+".") {
		t.Errorf("данные с середины месяца: summary %q, speech %q", l.SummaryText, l.SpeechText)
	}
	// расходов нет
	none := testutil.CreateClient(t, db, "Без расходов", "Тест")
	snapshot(t, db, none.ID, date(2026, time.September, 29), 1)
	n, err := svc.ChartExpensesByCategorySeries(bg, none.ID, "", 6)
	mustNoErr(t, err)
	if want := "С 1 по " + dm(29, "сентября") + " расходов не было."; !strings.HasPrefix(n.SummaryText, want) {
		t.Errorf("без расходов: %q, ожидалось начало %q", n.SummaryText, want)
	}
}

func TestChartAgingTexts(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Тексты долгов", "Тест")
	asOf := date(2026, time.September, 29)
	snapshot(t, db, c.ID, asOf, 1)
	svc := chartSvc(db)

	empty, err := svc.ChartReceivablesAgingSeries(bg, c.ID)
	mustNoErr(t, err)
	if empty.SummaryText != "Долгов клиентов перед вами нет." || empty.SpeechText != empty.SummaryText {
		t.Errorf("нет долгов: %q / %q", empty.SummaryText, empty.SpeechText)
	}

	soon, late := asOf.AddDate(0, 0, 5), asOf.AddDate(0, 0, -40)
	receivable(t, db, c.ID, "А", rk(100_000), &soon)
	receivable(t, db, c.ID, "Б", rk(50_000), &late)
	got, err := svc.ChartReceivablesAgingSeries(bg, c.ID)
	mustNoErr(t, err)
	if want := "Вам должны " + rub(150_000) + ", из них просрочено " + rub(50_000) + "."; got.SummaryText != want {
		t.Errorf("summary: %q, ожидалось %q", got.SummaryText, want)
	}
	if want := "Кто должен. Вам должны всего " + rub(150_000) + ": не просрочено — " + rub(100_000) + "; просрочка от 31 до 60 дней — " + rub(50_000) + "."; got.SpeechText != want {
		t.Errorf("speech: %q, ожидалось %q", got.SpeechText, want)
	}

	// без снимков просрочку не посчитать, и текст так и говорит (а не «просрочено 0 ₽»)
	blind := testutil.CreateClient(t, db, "Без снимков", "Тест")
	d := date(2026, time.September, 1)
	receivable(t, db, blind.ID, "В", rk(7), &d)
	b, err := svc.ChartReceivablesAgingSeries(bg, blind.ID)
	mustNoErr(t, err)
	if want := "Вам должны " + rub(7) + ". Просрочку посчитать нельзя: данных об остатке ещё нет."; b.SummaryText != want {
		t.Errorf("без снимков: %q, ожидалось %q", b.SummaryText, want)
	}
}

func TestChartPaymentsTexts(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Тексты платежей", "Тест")
	asOf := date(2026, time.September, 29)
	snapshot(t, db, c.ID, asOf, 1)
	svc := chartSvc(db)
	at := func(off int) *time.Time { d := asOf.AddDate(0, 0, off); return &d }

	empty, err := svc.ChartPayments30dSeries(bg, c.ID)
	mustNoErr(t, err)
	if want := "Известных платежей на 30 дней по " + ld(29, "октября", 2026) + " нет."; empty.SummaryText != want {
		t.Errorf("нет платежей: %q, ожидалось %q", empty.SummaryText, want)
	}

	payable(t, db, c.ID, "А", rk(100_000), at(3))
	payable(t, db, c.ID, "Б", rk(50_000), at(10))
	payable(t, db, c.ID, "В", rk(20_000), at(-4))
	payable(t, db, c.ID, "Г", rk(30_000), nil)
	deadline(t, db, c.ID, "РСВ", *at(17), nil)
	got, err := svc.ChartPayments30dSeries(bg, c.ID)
	mustNoErr(t, err)

	extras := " Просрочено: " + rub(20_000) + " (1" + nb + "платёж)." +
		" Без срока оплаты, в расчёт не входит: " + rub(30_000) + " (1" + nb + "платёж)." +
		" 1" + nb + "срок без известной суммы."
	wantSummary := "Известные платежи на 30 дней по " + ld(29, "октября", 2026) + ": " + rub(150_000) + "." + extras
	wantSpeech := "Платежи на 30 дней. Известные платежи с " + dm(29, "сентября") + " по " + ld(29, "октября", 2026) + " включительно: " + rub(150_000) + "." +
		" По неделям: с " + dm(29, "сентября") + " — " + rub(100_000) + "; с " + dm(6, "октября") + " — " + rub(50_000) +
		"; с " + dm(13, "октября") + " — " + rub(0) + " и 1" + nb + "срок без известной суммы; с " + dm(20, "октября") + " — " + rub(0) +
		"; с " + dm(27, "октября") + " — " + rub(0) + "." + extras
	if got.SummaryText != wantSummary {
		t.Errorf("summary:\n%q\nожидалось:\n%q", got.SummaryText, wantSummary)
	}
	if got.SpeechText != wantSpeech {
		t.Errorf("speech:\n%q\nожидалось:\n%q", got.SpeechText, wantSpeech)
	}
}

// Ни в одном тексте нет оценок и прогнозов: список слов-оценок написан здесь и проверяется на демо-датасете по всем метрикам.
func TestChartTextsAreFactsOnly(t *testing.T) {
	db, id, _ := seedDemo(t)
	svc := chartSvc(db)
	b, _ := svc.ChartBalanceSeries(bg, id, "", 12)
	cf, _ := svc.ChartCashflowSeries(bg, id, "", 12)
	ex, _ := svc.ChartExpensesByCategorySeries(bg, id, "", 6)
	ag, _ := svc.ChartReceivablesAgingSeries(bg, id)
	pm, _ := svc.ChartPayments30dSeries(bg, id)
	texts := map[string]string{
		"balance.summary": b.SummaryText, "balance.speech": b.SpeechText,
		"cashflow.summary": cf.SummaryText, "cashflow.speech": cf.SpeechText,
		"expenses.summary": ex.SummaryText, "expenses.speech": ex.SpeechText,
		"aging.summary": ag.SummaryText, "aging.speech": ag.SpeechText,
		"payments.summary": pm.SummaryText, "payments.speech": pm.SpeechText,
	}
	for name, text := range texts {
		if text == "" {
			t.Errorf("%s: пустой текст", name)
		}
		lower := strings.ToLower(text)
		for _, bad := range []string{"растёт", "растут", "снижа", "падает", "прогноз", "хватит", "скорее всего", "рекоменд", "стоит ", "следует", "быстрее", "медленнее", "опасн", "хорош", "плох"} {
			if strings.Contains(lower, bad) {
				t.Errorf("%s: оценочное слово %q в тексте %q", name, bad, text)
			}
		}
	}
}

// Карточка «Кто должен» по возрасту счетов («Долги»): тексты без базы, фраза называет корзины возраста, пустые корзины пропущены.
func TestAgingByAgeTexts(t *testing.T) {
	asOf := NewDate(date(2026, time.September, 29))
	overdue := rk(50_000)
	buckets := []AgingBucket{
		{Key: "0_30", AmountKopecks: rk(100_000), Count: 2},
		{Key: "31_60"},
		{Key: "61_90"},
		{Key: "91_180", AmountKopecks: rk(50_000), Count: 1},
		{Key: "181_365"},
		{Key: "365_plus"},
		{Key: "no_date"},
	}
	got := AgingChartByAge(&asOf, rk(150_000), &overdue, buckets)
	if got.Metric != ChartReceivablesAging || got.TotalKopecks != rk(150_000) || len(got.Buckets) != 7 {
		t.Fatalf("chart: %+v", got)
	}
	if want := "Вам должны " + rub(150_000) + ", из них просрочено " + rub(50_000) + "."; got.SummaryText != want {
		t.Errorf("summary: %q, ожидалось %q", got.SummaryText, want)
	}
	want := "Кто должен. Вам должны всего " + rub(150_000) + ", по возрасту счетов: до 30 дней — " + rub(100_000) + "; от 91 до 180 дней — " + rub(50_000) + "."
	if got.SpeechText != want {
		t.Errorf("speech: %q, ожидалось %q", got.SpeechText, want)
	}
	// без даты данных просрочку не посчитать, и текст так и говорит
	blind := AgingChartByAge(nil, rk(7), nil, buckets[:1])
	if !strings.Contains(blind.SummaryText, "Просрочку посчитать нельзя") {
		t.Errorf("без даты: %q", blind.SummaryText)
	}
	// долгов нет
	none := AgingChartByAge(&asOf, 0, &overdue, nil)
	if none.SummaryText != "Долгов клиентов перед вами нет." || none.SpeechText != none.SummaryText {
		t.Errorf("пусто: %q / %q", none.SummaryText, none.SpeechText)
	}
}
