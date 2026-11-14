package reports

import (
	"fmt"
	"strings"
	"testing"
	"time"
	"unicode/utf8"

	"assistant-backend/internal/format"
	"assistant-backend/internal/testutil"
)

// Неразрывная цепочка в текстах графиков: знаки между обычными пробелами (вместе с пунктуацией) не длиннее format.MaxNoBreakRun.
// Иначе на крупном шрифте слово не помещается в строку и рвётся посреди слова («2026 год / а:»). Тексты считаются на всех пяти
// метриках, при разных датах (неполный месяц, одна точка, январь, февраль, високосный день, декабрь, смена года) и периодах.

// longestRun — самая длинная цепочка знаков без обычного пробела и перевода строки (неразрывный пробел цепочку не разрывает).
func longestRun(s string) (int, string) {
	best, bestWord := 0, ""
	for _, w := range strings.FieldsFunc(s, func(r rune) bool { return r == ' ' || r == '\n' || r == '\t' }) {
		if n := utf8.RuneCountInString(w); n > best {
			best, bestWord = n, w
		}
	}
	return best, bestWord
}

func TestLongestRunCounts(t *testing.T) {
	cases := []struct {
		in   string
		want int
	}{
		{"", 0},
		{"а б вв", 2},
		{"29" + nb + "сентября 2026" + nb + "года:", 11}, // «29 сентября» — 11 знаков, «2026 года:» — 10, между ними обычный пробел
		{"29" + nb + "сентября" + nb + "2026" + nb + "года:", 22},
		{"тире—и\nперенос", 7},
	}
	for _, c := range cases {
		got, _ := longestRun(c.in)
		if got != c.want {
			t.Errorf("longestRun(%q) = %d, ожидалось %d", c.in, got, c.want)
		}
	}
}

// Положительный контроль: старая длинная дата и вправду длиннее порога, новая — нет, поэтому тест ниже что-то доказывает.
func TestLongDateVariantsAgainstThreshold(t *testing.T) {
	for _, d := range []time.Time{
		date(2026, time.January, 1), date(2026, time.May, 5), date(2028, time.February, 29),
		date(2026, time.September, 29), date(2026, time.December, 31),
	} {
		oldRun, _ := longestRun(format.LongDate(d) + ":")
		newRun, _ := longestRun(format.LongDateBreakable(d) + ":")
		if oldRun <= format.MaxNoBreakRun {
			t.Errorf("%s: прежняя дата %d знаков, ожидалось длиннее %d", d.Format("2006-01-02"), oldRun, format.MaxNoBreakRun)
		}
		if newRun > format.MaxNoBreakRun {
			t.Errorf("%s: новая дата %d знаков, больше %d", d.Format("2006-01-02"), newRun, format.MaxNoBreakRun)
		}
	}
}

func TestChartTextsHaveNoLongNoBreakRuns(t *testing.T) {
	asOfs := []struct {
		name string
		at   time.Time
	}{
		{"1 января, неполный месяц из одного дня", date(2026, time.January, 1)},
		{"конец февраля", date(2026, time.February, 28)},
		{"високосное 29 февраля", date(2028, time.February, 29)},
		{"1 мая: короткое название месяца", date(2026, time.May, 1)},
		{"29 сентября", date(2026, time.September, 29)},
		{"31 декабря, смена года впереди", date(2026, time.December, 31)},
	}
	for _, a := range asOfs {
		for _, months := range []int{1, 3, 12} {
			for _, history := range []string{"долгая история", "короткая история"} {
				t.Run(fmt.Sprintf("%s, %d мес, %s", a.name, months, history), func(t *testing.T) {
					db := testutil.NewDB(t)
					c := testutil.CreateClient(t, db, "Цепочки", "Тест")
					first := a.at.AddDate(-2, 0, 0)
					if history == "короткая история" {
						first = a.at.AddDate(0, 0, -20)
					}
					snapshot(t, db, c.ID, first, rk(3_500_000))
					snapshot(t, db, c.ID, a.at, rk(1_529_482))
					for i := 0; i < 3; i++ {
						day := a.at.AddDate(0, -i, 0)
						expense(t, db, c.ID, "Аренда", rk(600_000), day)
						expense(t, db, c.ID, "Зарплата", rk(400_000), day)
						incomeRow(t, db, c.ID, rk(2_500_000), day)
					}
					receivable(t, db, c.ID, "Покупатель", rk(1_080_000), ptrTime(a.at.AddDate(0, 0, -40)))
					receivable(t, db, c.ID, "Другой", rk(99_999_999), nil)
					receivable(t, db, c.ID, "Новый", rk(1_234_567), ptrTime(a.at.AddDate(0, 0, 5)))
					receivable(t, db, c.ID, "Месяц", rk(77_000), ptrTime(a.at.AddDate(0, 0, -12)))
					receivable(t, db, c.ID, "Давний", rk(3_500_000), ptrTime(a.at.AddDate(0, 0, -100)))
					receivable(t, db, c.ID, "Ещё давний", rk(1_000), ptrTime(a.at.AddDate(0, 0, -400)))
					payable(t, db, c.ID, "Поставщик", rk(380_000), ptrTime(a.at.AddDate(0, 0, 3)))
					payable(t, db, c.ID, "Просрочка", rk(20_000), ptrTime(a.at.AddDate(0, 0, -4)))
					payable(t, db, c.ID, "Без срока", rk(30_000), nil)
					deadline(t, db, c.ID, "РСВ", a.at.AddDate(0, 0, 17), nil)
					svc := chartSvc(db)

					type text struct{ name, body string }
					var texts []text
					bal, err := svc.ChartBalanceSeries(bg, c.ID, "", months)
					mustNoErr(t, err)
					texts = append(texts, text{"остаток: строка", bal.SummaryText}, text{"остаток: озвучка", bal.SpeechText})
					flow, err := svc.ChartCashflowSeries(bg, c.ID, "", months)
					mustNoErr(t, err)
					texts = append(texts, text{"поток: строка", flow.SummaryText}, text{"поток: озвучка", flow.SpeechText})
					exp, err := svc.ChartExpensesByCategorySeries(bg, c.ID, "", 6)
					mustNoErr(t, err)
					texts = append(texts, text{"статьи: строка", exp.SummaryText}, text{"статьи: озвучка", exp.SpeechText})
					aging, err := svc.ChartReceivablesAgingSeries(bg, c.ID)
					mustNoErr(t, err)
					texts = append(texts, text{"долги: строка", aging.SummaryText}, text{"долги: озвучка", aging.SpeechText})
					pay, err := svc.ChartPayments30dSeries(bg, c.ID)
					mustNoErr(t, err)
					texts = append(texts, text{"платежи: строка", pay.SummaryText}, text{"платежи: озвучка", pay.SpeechText})
					for _, bucket := range agingBucketOrder {
						deb, err := svc.ChartReceivablesDebtorsSeries(bg, c.ID, bucket)
						mustNoErr(t, err)
						texts = append(texts, text{"должники " + bucket + ": строка", deb.SummaryText}, text{"должники " + bucket + ": озвучка", deb.SpeechText})
					}

					for _, tx := range texts {
						if n, word := longestRun(tx.body); n > format.MaxNoBreakRun {
							t.Errorf("%s: неразрывная цепочка %d знаков (больше %d): %q", tx.name, n, format.MaxNoBreakRun, word)
						}
					}
				})
			}
		}
	}
}

func ptrTime(t time.Time) *time.Time { return &t }
