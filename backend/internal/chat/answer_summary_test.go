package chat

import (
	"context"
	"errors"
	"strings"
	"testing"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// Итоги периода («как прошёл месяц»): доходы, расходы, прибыль, изменение к прошлому периоду, остаток и главное изменение расходов.

func TestИтогиЭтогоМесяца(t *testing.T) {
	a := ask(t, spendReports(), "Как прошёл месяц?", todayDate)
	if a.Intent != PeriodSummary || a.Status != AnswerOK || a.Period != PeriodThisMonth {
		t.Fatalf("ответ: %+v", a)
	}
	if a.Title != "Показываю: итоги за этот месяц" {
		t.Errorf("заголовок: %q", a.Title)
	}
	sameHeadline(t, a.Headline, "Прибыль с 1 по 29 сентября", nb("250 000 ₽"))
	sameNotes(t, a.Notes,
		"Доходы: "+nb("450 000 ₽")+", расходы: "+nb("200 000 ₽")+".",
		"К предыдущему периоду (с 1 по 29 августа): прибыль существенно не изменилась: +"+nb("10 000 ₽")+" (+4%).",
		"Остаток на счетах на "+nb("29 сентября")+": "+nb("412 300 ₽")+".")
	if len(a.Items) != 1 || a.Items[0].Name != "Зарплата" ||
		a.Items[0].Detail != "главное изменение расходов: было "+nb("45 000 ₽")+", стало "+nb("70 000 ₽") || a.Items[0].Amount != "+"+nb("25 000 ₽") {
		t.Errorf("главное изменение: %+v", a.Items)
	}
	if a.DataLine != "Данные на "+nb("29 сентября 2026 года") || len(a.Suggestions) < 3 {
		t.Errorf("данные и чипы: %q, %d", a.DataLine, len(a.Suggestions))
	}
}

func TestИтогиПрошлогоМесяцаБезСравнения(t *testing.T) {
	a := ask(t, spendReports(), "Как прошёл предыдущий месяц?", todayDate)
	if a.Period != PeriodLastMonth {
		t.Fatalf("период %q", a.Period)
	}
	sameHeadline(t, a.Headline, "Прибыль за август 2026", nb("207 000 ₽"))
	sameNotes(t, a.Notes,
		"Доходы: "+nb("300 000 ₽")+", расходы: "+nb("93 000 ₽")+".",
		noHistoryChangeMsg,
		"Остаток на счетах на "+nb("29 сентября")+": "+nb("412 300 ₽")+".")
	// главное изменение берётся из расходов того же периода
	if len(a.Items) != 1 || a.Items[0].Name != "Зарплата" || a.Items[0].Amount != "+"+nb("10 000 ₽") {
		t.Errorf("главное изменение: %+v", a.Items)
	}
}

func TestИтогиЧисловыеСлучаиСравнения(t *testing.T) {
	set := func(f *fakeReports, change int64, bps *int, prev int64) {
		rep := f.prof[PeriodThisMonth]
		cmp := *rep.Comparison
		cmp.ProfitChangeKopecks, cmp.ProfitChangeBps, cmp.ProfitKopecks = change, bps, prev
		rep.Comparison = &cmp
		f.prof[PeriodThisMonth] = rep
	}
	cases := []struct {
		name   string
		change int64
		bps    *int
		want   string
	}{
		{"рост", 12_000_000, ip(10000), "результат вырос на " + nb("120 000 ₽") + " (+100%)."},
		{"снижение", -8_000_000, ip(-3333), "результат снизился на " + nb("80 000 ₽") + " (\u221233%)."},
		{"у самого порога вниз", -3_000_000, ip(-1500), "прибыль существенно не изменилась: \u2212" + nb("30 000 ₽") + " (\u221215%)."},
		{"за порогом вверх", 3_100_000, ip(1501), "результат вырос на " + nb("31 000 ₽") + " (+15%)."},
		{"прошлая прибыль нуль", 25_000_000, nil, "прошлая прибыль равна нулю, изменение +" + nb("250 000 ₽") + "."},
	}
	for _, c := range cases {
		f := spendReports()
		set(f, c.change, c.bps, 24_000_000)
		a := ask(t, f, "Итоги месяца", todayDate)
		got := a.Notes[1]
		if !strings.HasSuffix(got, c.want) || !strings.HasPrefix(got, "К предыдущему периоду (с 1 по 29 августа): ") {
			t.Errorf("%s: %q, ждали окончание %q", c.name, got, c.want)
		}
	}
}

func TestИтогиБезДанных(t *testing.T) {
	// нет снимков остатка: данных нет
	f := spendReports()
	rep := f.prof[PeriodThisMonth]
	rep.AsOf = nil
	f.prof[PeriodThisMonth] = rep
	if a := ask(t, f, "Итоги месяца", todayDate); a.Status != AnswerNoData || a.Headline != nil || a.Message != noDataText {
		t.Errorf("нет as_of: %+v", a)
	}
	// период до начала данных
	g := spendReports()
	rep = g.prof[PeriodLastMonth]
	d := reports.Date(rd(2026, 9, 1).Time())
	rep.DataFrom = &d
	g.prof[PeriodLastMonth] = rep
	a := ask(t, g, "Как прошёл прошлый месяц?", todayDate)
	if a.Headline != nil || !strings.HasPrefix(a.Message, "Данные начинаются с "+nb("1 сентября 2026 года")) {
		t.Errorf("период до данных: %+v", a)
	}
	// ни доходов, ни расходов
	h := spendReports()
	rep = h.prof[PeriodThisMonth]
	rep.IncomeKopecks, rep.ExpenseKopecks, rep.ProfitKopecks = i64(0), i64(0), i64(0)
	h.prof[PeriodThisMonth] = rep
	if a := ask(t, h, "Итоги месяца", todayDate); a.Headline != nil || a.Message != "Поступлений и расходов с 1 по 29 сентября нет." {
		t.Errorf("пустой период: %+v", a)
	}
	// месяц, которого отчёт не знает
	k := spendReports()
	if a := ask(t, k, "Как прошёл июнь 2026?", todayDate); a.Status != AnswerNoData || a.Message != noPeriodDataText {
		t.Errorf("неизвестный период: %+v", a)
	}
}

func TestИтогиОшибкиОтчётовНеСкрываются(t *testing.T) {
	boom := errors.New("база недоступна")
	f := spendReports()
	f.err = boom
	r := Result{Status: StatusRouted, Intent: PeriodSummary, Period: PeriodThisMonth}
	if _, err := NewAssembler(f).Answer(context.Background(), testClient, r, todayDate); !errors.Is(err, boom) {
		t.Errorf("ошибка отчёта: %v", err)
	}
}

func TestИтогиБезСтатьиИОстатка(t *testing.T) {
	f := spendReports()
	f.bal.AsOf = nil
	rep := f.exp[PeriodThisMonth]
	rep.Comparison = nil
	f.exp[PeriodThisMonth] = rep
	a := ask(t, f, "Итоги месяца", todayDate)
	for _, n := range a.Notes {
		if strings.Contains(n, "Остаток на счетах") {
			t.Errorf("остатка нет, но заметка есть: %q", n)
		}
	}
	if len(a.Items) != 0 {
		t.Errorf("сравнения расходов нет, а статья показана: %+v", a.Items)
	}
}

func TestИтогиИсчезнувшаяИНоваяСтатья(t *testing.T) {
	f := spendReports()
	rep := f.exp[PeriodThisMonth]
	rep.Categories = []reports.ExpenseCategory{cat("Командировки", 0, 900_000, 0, ip(-10000)), cat("Аренда", 8_000_000, 8_000_000, 4000, ip(0))}
	f.exp[PeriodThisMonth] = rep
	if a := ask(t, f, "Итоги месяца", todayDate); len(a.Items) != 1 || a.Items[0].Detail != "главное изменение расходов: статьи больше нет, было "+nb("9 000 ₽") {
		t.Errorf("исчезнувшая: %+v", a.Items)
	}
	rep.Categories = []reports.ExpenseCategory{cat("Реклама", 1_000_000, 0, 500, nil)}
	f.exp[PeriodThisMonth] = rep
	if a := ask(t, f, "Итоги месяца", todayDate); len(a.Items) != 1 || a.Items[0].Detail != "главное изменение расходов: новая статья, стало "+nb("10 000 ₽") {
		t.Errorf("новая: %+v", a.Items)
	}
	// статей без изменения нет: строки нет
	rep.Categories = []reports.ExpenseCategory{cat("Аренда", 8_000_000, 8_000_000, 4000, ip(0))}
	f.exp[PeriodThisMonth] = rep
	if a := ask(t, f, "Итоги месяца", todayDate); len(a.Items) != 0 {
		t.Errorf("без изменений: %+v", a.Items)
	}
}

// Чип с интентом period_summary принимается и собирает тот же ответ, что вопрос текстом.
func TestИтогиЧипомИТекстомОдинаково(t *testing.T) {
	r, err := FromChip("period_summary", "last_month")
	if err != nil {
		t.Fatal(err)
	}
	fromChip := answerFor(t, spendReports(), r, todayDate)
	fromText := ask(t, spendReports(), "Итоги за прошлый месяц", todayDate)
	if fromChip.Headline.Value != fromText.Headline.Value || fromChip.Title != fromText.Title || len(fromChip.Notes) != len(fromText.Notes) {
		t.Errorf("чип %+v, текст %+v", fromChip, fromText)
	}
	if _, err := FromChip("period_summary", "2026-13"); !errors.Is(err, ErrInvalidPeriod) {
		t.Errorf("неверный период чипа: %v", err)
	}
}

// Форматы суммы в заметках те же, что у format: неразрывные пробелы и знак рубля (страховка от литералов в тесте).
func TestИтогиСуммыФорматаFormat(t *testing.T) {
	a := ask(t, spendReports(), "Итоги месяца", todayDate)
	if a.Headline.Value != format.Rubles(25_000_000) {
		t.Errorf("значение %q, ждали %q", a.Headline.Value, format.Rubles(25_000_000))
	}
}

// Период начинается раньше первого дня данных: итог может быть неполным, и ответ это говорит.
func TestИтогиПериодНачинаетсяРаньшеДанных(t *testing.T) {
	f := spendReports()
	rep := f.prof[PeriodThisMonth]
	rep.DataFrom = rd(2026, 9, 10)
	f.prof[PeriodThisMonth] = rep
	a := ask(t, f, "Итоги месяца", todayDate)
	want := "Данные начинаются с " + nb("10 сентября 2026 года") + ", поэтому итог может быть неполным."
	if len(a.Notes) < 2 || a.Notes[1] != want {
		t.Errorf("заметки: %q", a.Notes)
	}
}

// Только доходов или только расходов нет: итоги показываются (убыток или прибыль без расходов), пустой период это оба нуля.
func TestИтогиЕслиНетТолькоОдногоИзДвухПотоков(t *testing.T) {
	f := spendReports()
	rep := f.prof[PeriodThisMonth]
	rep.IncomeKopecks, rep.ExpenseKopecks, rep.ProfitKopecks = i64(0), i64(5_000_000), i64(-5_000_000)
	f.prof[PeriodThisMonth] = rep
	a := ask(t, f, "Итоги месяца", todayDate)
	sameHeadline(t, a.Headline, "Убыток с 1 по 29 сентября", nb("50 000 ₽"))
	g := spendReports()
	rep = g.prof[PeriodThisMonth]
	rep.IncomeKopecks, rep.ExpenseKopecks, rep.ProfitKopecks = i64(5_000_000), i64(0), i64(5_000_000)
	g.prof[PeriodThisMonth] = rep
	a = ask(t, g, "Итоги месяца", todayDate)
	sameHeadline(t, a.Headline, "Прибыль с 1 по 29 сентября", nb("50 000 ₽"))
	if a.Notes[0] != "Доходы: "+nb("50 000 ₽")+", расходы: "+nb("0 ₽")+"." {
		t.Errorf("заметка: %q", a.Notes[0])
	}
}

// failingReports — отчёты, у которых отказывает только один из двух дополнительных запросов итогов (остаток или расходы).
type failingReports struct {
	*fakeReports
	balanceErr, expensesErr error
}

func (f failingReports) Balance(ctx context.Context, id uuid.UUID) (reports.BalanceReport, error) {
	if f.balanceErr != nil {
		return reports.BalanceReport{}, f.balanceErr
	}
	return f.fakeReports.Balance(ctx, id)
}

func (f failingReports) Expenses(ctx context.Context, id uuid.UUID, period string) (reports.ExpensesReport, error) {
	if f.expensesErr != nil {
		return reports.ExpensesReport{}, f.expensesErr
	}
	return f.fakeReports.Expenses(ctx, id, period)
}

func TestИтогиОшибкаОстаткаИлиРасходовНеСкрывается(t *testing.T) {
	boom := errors.New("база недоступна")
	r := Result{Status: StatusRouted, Intent: PeriodSummary, Period: PeriodThisMonth}
	for name, f := range map[string]failingReports{
		"остаток": {fakeReports: spendReports(), balanceErr: boom},
		"расходы": {fakeReports: spendReports(), expensesErr: boom},
	} {
		if _, err := NewAssembler(f).Answer(context.Background(), testClient, r, todayDate); !errors.Is(err, boom) {
			t.Errorf("%s: ошибка %v", name, err)
		}
	}
	// отчёт расходов не знает период, а отчёт прибыли знает: итоги без главного изменения, не ошибка
	f := spendReports()
	delete(f.exp, PeriodThisMonth)
	a := ask(t, f, "Итоги месяца", todayDate)
	if a.Status != AnswerOK || len(a.Items) != 0 {
		t.Errorf("расходы за период неизвестны: %+v", a)
	}
}
