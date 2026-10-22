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

// seedClientExpenses — клиент с первым снимком 1.01.2026, последним 29.09.2026 и заданными расходами.
func seedClientExpenses(t *testing.T, db *gorm.DB, name string, exps []models.Expense) (clientToken string) {
	t.Helper()
	c := testutil.CreateClient(t, db, name, "Тест")
	for _, d := range []time.Time{routerDay(2026, time.September, 29), routerDay(2026, time.January, 1)} {
		if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: d, BalanceKopecks: 500_000_00}).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, e := range exps {
		e.ClientID = c.ID
		if err := db.Create(&e).Error; err != nil {
			t.Fatal(err)
		}
	}
	return testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
}

func assertHas(t *testing.T, body string, want ...string) {
	t.Helper()
	for _, w := range want {
		if !strings.Contains(body, w) {
			t.Errorf("в ответе нет %q: %s", w, body)
		}
	}
}

func assertNo(t *testing.T, body string, bad ...string) {
	t.Helper()
	for _, b := range bad {
		if strings.Contains(body, b) {
			t.Errorf("в ответе не должно быть %q: %s", b, body)
		}
	}
}

// N1 на настоящей БД: сентябрь не закончен, в августе возврат, роста нет. Итог периода и честное «статьи не сравнивались».
func TestAsk_ExpensesN1ReturnInBaseNoGrowth(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedClientExpenses(t, db, "Возврат в базе", []models.Expense{
		{Category: "Аренда", AmountKopecks: 100_000_00, Date: routerDay(2026, time.August, 5)},
		{Category: "Возврат", AmountKopecks: -20_000_00, Date: routerDay(2026, time.August, 10)},
		{Category: "Аренда", AmountKopecks: 70_000_00, Date: routerDay(2026, time.September, 2)},
	})
	w := post(newRouter(db), askURL, token, `{"report":"expenses","period":"this_month"}`)
	if w.Code != http.StatusOK {
		t.Fatalf("статус %d, тело %s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	assertHas(t, body, `"status":"ok"`, `"source":"template"`, `"kind":"expenses_total"`, `"kind":"expenses_categories_unassessed"`,
		nbsp("Расходы за 1–29~сентября — 70~тыс.~₽."), "По статьям расходов сравнение не проводилось.")
	assertNo(t, body, `"kind":"expenses_stable"`, `"kind":"expenses_change"`, `"kind":"category_change"`, "ни по статьям")
}

// N3 на настоящей БД: итог прошлого месяца отрицателен (в июле только возврат), итог августа положителен.
func TestAsk_ExpensesN3NegativeBaseTotal(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedClientExpenses(t, db, "Отрицательная база", []models.Expense{
		{Category: "Возврат", AmountKopecks: -50_000_00, Date: routerDay(2026, time.July, 10)},
		{Category: "Аренда", AmountKopecks: 100_000_00, Date: routerDay(2026, time.August, 5)},
	})
	w := post(newRouter(db), askURL, token, `{"report":"expenses","period":"last_month"}`)
	if w.Code != http.StatusOK {
		t.Fatalf("статус %d, тело %s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	assertHas(t, body, `"status":"ok"`, `"source":"template"`, `"kind":"expenses_total"`, `"kind":"expenses_not_comparable"`,
		nbsp("Расходы за август — 100~тыс.~₽."), "Сравнить расходы с прошлым периодом нельзя: итог периода или прошлого периода не положителен.")
	assertNo(t, body, `"kind":"expenses_change"`, "выросли", "−", "%")
	if i, j := strings.Index(body, `"kind":"expenses_total"`), strings.Index(body, `"kind":"expenses_not_comparable"`); i < 0 || j < 0 || i > j {
		t.Errorf("итог периода должен идти перед фразой о несравнимости: %s", body)
	}
}
