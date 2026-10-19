package router_test

import (
	"net/http"
	"strings"
	"testing"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Контракт для клиента, чьи данные начинаются с середины месяца: первый снимок остатка 10.09.2026,
// последний 29.09.2026 (as_of). Расходы есть и в августе, и в сентябре, в том числе раньше первого снимка.

// nbsp ставит неразрывные пробелы вместо «~» (так же, как в format.TestLongDate).
func nbsp(s string) string { return strings.ReplaceAll(s, "~", "\u00a0") }

func routerDay(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 0, 0, 0, 0, time.UTC) }

func seedMidMonthClient(t *testing.T, db *gorm.DB, name string) (clientToken string) {
	t.Helper()
	return seedClientFrom(t, db, name, routerDay(2026, time.September, 10))
}

// seedClientFrom — клиент, у которого первый снимок остатка first, последний 29.09.2026; расходы августа
// (5-го) и сентября (2-го и 15-го) лежат в базе независимо от снимков.
func seedClientFrom(t *testing.T, db *gorm.DB, name string, first time.Time) (clientToken string) {
	t.Helper()
	c := testutil.CreateClient(t, db, name, "Тест")
	for _, d := range []time.Time{routerDay(2026, time.September, 29), first} {
		if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: d, BalanceKopecks: 500_000_00}).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, e := range []models.Expense{
		{ClientID: c.ID, Category: "Аренда", AmountKopecks: 100_000_00, Date: routerDay(2026, time.August, 5)},
		{ClientID: c.ID, Category: "Аренда", AmountKopecks: 120_000_00, Date: routerDay(2026, time.September, 2)},
		{ClientID: c.ID, Category: "Аренда", AmountKopecks: 40_000_00, Date: routerDay(2026, time.September, 15)},
	} {
		if err := db.Create(&e).Error; err != nil {
			t.Fatal(err)
		}
	}
	return testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
}

// Отчёты о расходах и прибыли отдают data_from — дату первого снимка, а не первой операции.
func TestReports_DataFromIsFirstSnapshotDate(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedMidMonthClient(t, db, "С середины месяца")
	r := newRouter(db)
	for _, name := range []string{"expenses", "profit"} {
		w := get(t, r, reportPath(name), token)
		if w.Code != http.StatusOK {
			t.Fatalf("%s: статус %d, тело %s", name, w.Code, w.Body.String())
		}
		if !strings.Contains(w.Body.String(), `"data_from":"2026-09-10"`) {
			t.Errorf("%s: в ответе нет data_from 2026-09-10: %s", name, w.Body.String())
		}
		if !strings.Contains(w.Body.String(), `"as_of":"2026-09-29"`) {
			t.Errorf("%s: в ответе нет as_of 2026-09-29: %s", name, w.Body.String())
		}
	}
}

// Клиент без снимков: data_from равен null (в расходах и в прибыли), а не пропущен и не нулевая дата.
func TestReports_DataFromIsNullWithoutData(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Без данных", "Тест")
	token := testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
	r := newRouter(db)
	for _, name := range []string{"expenses", "profit"} {
		w := get(t, r, reportPath(name), token)
		if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), `"data_from":null`) {
			t.Errorf("%s: статус %d, тело %s", name, w.Code, w.Body.String())
		}
	}
}

// Данные чужого клиента первый день данных не меняют: токен определяет клиента.
func TestReports_DataFromIgnoresOtherClients(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedMidMonthClient(t, db, "Мой")
	other := testutil.CreateClient(t, db, "Чужой", "Тест")
	if err := db.Create(&models.BalanceSnapshot{ClientID: other.ID, Date: routerDay(2025, time.January, 1), BalanceKopecks: 1}).Error; err != nil {
		t.Fatal(err)
	}
	w := get(t, newRouter(db), reportPath("expenses"), token)
	if !strings.Contains(w.Body.String(), `"data_from":"2026-09-10"`) {
		t.Errorf("тело %s", w.Body.String())
	}
}

// /ask по расходам за сентябрь: период начинается раньше первого дня данных. Ответ называет дату
// читаемо, не сравнивает с августом и не называет сумм; формулировка только по шаблону.
func TestAsk_ExpensesPeriodStartsBeforeDataFrom(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedMidMonthClient(t, db, "С середины месяца")
	w := post(newRouter(db), askURL, token, `{"report":"expenses","period":"this_month"}`)
	if w.Code != http.StatusOK {
		t.Fatalf("статус %d, тело %s", w.Code, w.Body.String())
	}
	body := w.Body.String() // без plainSpaces: даты идут с неразрывными пробелами
	for _, want := range []string{
		`"status":"ok"`, `"report":"expenses"`, `"as_of":"2026-09-29"`, `"source":"template"`,
		`"kind":"expenses_data_from"`,
		nbsp(`Данные начинаются с 10~сентября~2026~года, поэтому расходы за этот период неполные, а сравнить их с прошлым периодом нельзя.`),
	} {
		if !strings.Contains(body, want) {
			t.Errorf("в ответе нет %q: %s", want, body)
		}
	}
	for _, bad := range []string{"expenses_change", "₽", "%", "Аренда"} {
		if strings.Contains(body, bad) {
			t.Errorf("в ответе не должно быть %q: %s", bad, body)
		}
	}
}

// Тот же клиент, август: период целиком раньше первого дня данных.
func TestAsk_ExpensesPeriodBeforeDataFrom(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedMidMonthClient(t, db, "С середины месяца")
	w := post(newRouter(db), askURL, token, `{"report":"expenses","period":"2026-08"}`)
	if w.Code != http.StatusOK {
		t.Fatalf("статус %d, тело %s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	for _, want := range []string{
		`"kind":"expenses_no_data_yet"`,
		nbsp(`Данных за этот период ещё не было: они начинаются с 10~сентября~2026~года.`),
	} {
		if !strings.Contains(body, want) {
			t.Errorf("в ответе нет %q: %s", want, body)
		}
	}
	if strings.Contains(body, "₽") {
		t.Errorf("в ответе не должно быть сумм: %s", body)
	}
}

// Клиент без снимков: как и раньше, «данных пока нет» (as_of неизвестен), data_from тут не нужен.
func TestAsk_ExpensesWithoutDataStaysNoData(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Без данных", "Тест")
	token := testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
	w := post(newRouter(db), askURL, token, `{"report":"expenses","period":"this_month"}`)
	body := plainSpaces(w.Body.String())
	if w.Code != http.StatusOK || !strings.Contains(body, `"status":"no_data"`) || !strings.Contains(body, `"source":"template"`) || strings.Contains(body, "expenses_data_") {
		t.Errorf("статус %d, тело %s", w.Code, body)
	}
}

// Демо-клиент: снимки с начала истории, data_from есть, и ответ по расходам за прошлый месяц прежний
// (вердикт с суммами), а не заглушка о данных.
func TestAsk_ExpensesDemoClientKeepsVerdict(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	w := get(t, newRouter(db), reportPath("expenses"), token)
	if w.Code != http.StatusOK || strings.Contains(w.Body.String(), `"data_from":null`) || !strings.Contains(w.Body.String(), `"data_from":"`) {
		t.Fatalf("отчёт: статус %d, тело %s", w.Code, w.Body.String())
	}
	w = post(newRouter(db), askURL, token, `{"report":"expenses","period":"last_month"}`)
	body := plainSpaces(w.Body.String())
	if w.Code != http.StatusOK || !strings.Contains(body, `"kind":"expenses_change"`) || strings.Contains(body, "expenses_data_") {
		t.Errorf("ask: статус %d, тело %s", w.Code, body)
	}
}

// Первый снимок 15.08.2026: сентябрь (this_month) сравнивается с полным августом, который начинается раньше
// данных. Сравнения нет, названа дата начала данных; ни процента, ни «выросли», ни сравнительной суммы.
func TestAsk_ExpensesBaseCoveredPartially(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedClientFrom(t, db, "С 15 августа", routerDay(2026, time.August, 15))
	w := post(newRouter(db), askURL, token, `{"report":"expenses","period":"this_month"}`)
	if w.Code != http.StatusOK {
		t.Fatalf("статус %d, тело %s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	total := nbsp("Расходы за 1\u201329~сентября \u2014 160~тыс.~₽.")
	base := nbsp(`Сравнить нельзя: данные за прошлый период начинаются с 15~августа~2026~года.`)
	for _, want := range []string{
		`"status":"ok"`, `"as_of":"2026-09-29"`, `"source":"template"`,
		`"kind":"expenses_total"`, `"kind":"expenses_base_incomplete"`, total, base,
	} {
		if !strings.Contains(body, want) {
			t.Errorf("в ответе нет %q: %s", want, body)
		}
	}
	// Порядок: итог периода без сравнения, затем фраза о базе.
	if i, j := strings.Index(body, total), strings.Index(body, base); i < 0 || j < 0 || i > j {
		t.Errorf("итог должен идти перед фразой о базе: %s", body)
	}
	for _, bad := range []string{`"kind":"expenses_change"`, `"kind":"category_change"`, "больше, чем за весь"} {
		if strings.Contains(body, bad) {
			t.Errorf("в ответе не должно быть %q: %s", bad, body)
		}
	}
}

// Первый снимок 01.08.2026: август (last_month) покрыт целиком, а июль, с которым он сравнивается, нет.
func TestAsk_ExpensesBaseBeforeDataFrom(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedClientFrom(t, db, "С 1 августа", routerDay(2026, time.August, 1))
	w := post(newRouter(db), askURL, token, `{"report":"expenses","period":"last_month"}`)
	if w.Code != http.StatusOK {
		t.Fatalf("статус %d, тело %s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	total := nbsp("Расходы за август \u2014 100~тыс.~₽.")
	base := nbsp(`Сравнить не с чем: данных за прошлый период ещё не было, они начинаются с 1~августа~2026~года.`)
	for _, want := range []string{
		`"status":"ok"`, `"as_of":"2026-09-29"`, `"source":"template"`,
		`"kind":"expenses_total"`, `"kind":"expenses_base_before_data"`, total, base,
	} {
		if !strings.Contains(body, want) {
			t.Errorf("в ответе нет %q: %s", want, body)
		}
	}
	if i, j := strings.Index(body, total), strings.Index(body, base); i < 0 || j < 0 || i > j {
		t.Errorf("итог должен идти перед фразой о базе: %s", body)
	}
	// Прежний вид («расходов за прошлый период в данных нет») был бы неправдой: расходов не нет, данных не было.
	for _, bad := range []string{`"kind":"expenses_no_base"`, `"kind":"expenses_change"`, "расходов за прошлый период в данных нет"} {
		if strings.Contains(body, bad) {
			t.Errorf("в ответе не должно быть %q: %s", bad, body)
		}
	}
}

// Существующая ветка «база пуста» при полном покрытии данных: тоже начинается с итога периода.
func TestAsk_ExpensesNoBaseStartsWithTotal(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedClientFrom(t, db, "С 1 июля", routerDay(2026, time.July, 1))
	w := post(newRouter(db), askURL, token, `{"report":"expenses","period":"2026-08"}`)
	if w.Code != http.StatusOK {
		t.Fatalf("статус %d, тело %s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	total := nbsp("Расходы за август — 100~тыс.~₽.")
	base := "Сравнить не с чем: расходов за прошлый период в данных нет."
	for _, want := range []string{`"kind":"expenses_total"`, `"kind":"expenses_no_base"`, total, base} {
		if !strings.Contains(body, want) {
			t.Errorf("в ответе нет %q: %s", want, body)
		}
	}
	if i, j := strings.Index(body, total), strings.Index(body, base); i < 0 || j < 0 || i > j {
		t.Errorf("итог должен идти перед фразой о базе: %s", body)
	}
}
