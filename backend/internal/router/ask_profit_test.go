package router_test

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// /ask по прибыли через весь роутер на настоящей БД (assistant_test). Клиент засеян вручную, ожидаемые
// ответы посчитаны от сид-данных ниже без кода отчётов:
//
//	месяц  доходы   расходы  прибыль      (тыс. ₽)
//	март   350      300      50
//	апрель 360      300      60
//	май    370      300      70
//	июнь   380      300      80
//	июль   400      300      100
//	август 500      300      200
//	сентябрь (до 29-го) 300  100  200
//
// Первый снимок остатка 01.01.2026, последний 29.09.2026 (as_of): данные покрывают все месяцы.

type profitMonthRow struct {
	m               time.Month
	income, expense int64 // рубли
}

func seedProfitClient(t *testing.T, db *gorm.DB, name string, rows []profitMonthRow) (clientToken string) {
	t.Helper()
	c := testutil.CreateClient(t, db, name, "Тест")
	for _, d := range []time.Time{routerDay(2026, time.September, 29), routerDay(2026, time.January, 1)} {
		if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: d, BalanceKopecks: 500_000_00}).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, r := range rows {
		day := 15
		if r.m == time.September {
			day = 3
		}
		if err := db.Create(&models.Income{ClientID: c.ID, Category: "Выручка", AmountKopecks: r.income * 100, Date: routerDay(2026, r.m, day)}).Error; err != nil {
			t.Fatal(err)
		}
		if err := db.Create(&models.Expense{ClientID: c.ID, Category: "Аренда", AmountKopecks: r.expense * 100, Date: routerDay(2026, r.m, day+7)}).Error; err != nil {
			t.Fatal(err)
		}
	}
	return testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
}

func profitRows() []profitMonthRow {
	return []profitMonthRow{
		{time.March, 350_000, 300_000}, {time.April, 360_000, 300_000}, {time.May, 370_000, 300_000},
		{time.June, 380_000, 300_000}, {time.July, 400_000, 300_000}, {time.August, 500_000, 300_000},
		{time.September, 300_000, 100_000},
	}
}

// Август: прибыль 200 тыс. против 100 тыс. в июле, +100%; доходы +100 тыс., расходы те же; серии снижений нет.
func TestAsk_ProfitCompleteMonth(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedProfitClient(t, db, "Прибыльный", profitRows())
	w := post(newRouter(db), askURL, token, `{"report":"profit","period":"last_month"}`)
	const want = `{"status":"ok","report":"profit","findings":[` +
		`{"kind":"profit_change","text":"Прибыль за месяц выросла на 100%: 200 тыс. ₽ против 100 тыс. ₽ месяцем ранее."},` +
		`{"kind":"profit_drivers","text":"Доходы выросли на 100 тыс. ₽, расходы не изменились."}],` +
		`"source":"template","notes":["Период: август 2026 (весь месяц); сравнение с июлем 2026."],"as_of":"2026-09-29"}`
	if got := plainSpaces(w.Body.String()); w.Code != http.StatusOK || got != want {
		t.Errorf("статус %d, тело %s", w.Code, got)
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("Cache-Control %q, ожидался no-store", cc)
	}
}

// Сентябрь на 29-е: неполный месяц, только итог без вердикта о направлении.
func TestAsk_ProfitPartialMonth(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedProfitClient(t, db, "Прибыльный", profitRows())
	w := post(newRouter(db), askURL, token, `{"report":"profit"}`)
	const want = `{"status":"ok","report":"profit","findings":[` +
		`{"kind":"profit_total","text":"Прибыль за 1–29 сентября — 200 тыс. ₽."}],` +
		`"source":"template","notes":["Период: 1–29 сентября 2026, месяц не закончен; прибыль за неполный месяц с прошлым периодом не сравнивается."],"as_of":"2026-09-29"}`
	if got := plainSpaces(w.Body.String()); w.Code != http.StatusOK || got != want {
		t.Errorf("статус %d, тело %s", w.Code, got)
	}
}

// Данные чужого клиента в ответ не попадают: токен определяет клиента.
func TestAsk_ProfitIsPerClient(t *testing.T) {
	db := testutil.NewDB(t)
	mine := seedProfitClient(t, db, "Мой", profitRows())
	other := profitRows()
	other[5] = profitMonthRow{time.August, 900_000, 100_000} // прибыль чужого клиента в августе 800 тыс. ₽
	seedProfitClient(t, db, "Чужой", other)
	w := post(newRouter(db), askURL, mine, `{"report":"profit","period":"last_month"}`)
	body := plainSpaces(w.Body.String())
	if w.Code != http.StatusOK || !strings.Contains(body, "200 тыс. ₽ против 100 тыс. ₽") || strings.Contains(body, "800") {
		t.Errorf("статус %d, тело %s", w.Code, body)
	}
}

// Клиент с данными с 10 сентября: сентябрь начинается раньше данных, август целиком раньше.
func TestAsk_ProfitPeriodStartsBeforeDataFrom(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedMidMonthClient(t, db, "С середины месяца")
	r := newRouter(db)

	w := post(r, askURL, token, `{"report":"profit","period":"this_month"}`)
	const wantThis = `{"status":"ok","report":"profit","findings":[` +
		`{"kind":"profit_data_from","text":"Данные начинаются с 10 сентября 2026 года, поэтому прибыль за этот период неполная, а сравнить её с прошлым периодом нельзя."}],` +
		`"source":"template","notes":[],"as_of":"2026-09-29"}`
	if got := plainSpaces(w.Body.String()); w.Code != http.StatusOK || got != wantThis {
		t.Errorf("this_month: статус %d, тело %s", w.Code, got)
	}

	w = post(r, askURL, token, `{"report":"profit","period":"2026-08"}`)
	const wantAug = `{"status":"ok","report":"profit","findings":[` +
		`{"kind":"profit_no_data_yet","text":"Данных за этот период ещё не было: они начинаются с 10 сентября 2026 года."}],` +
		`"source":"template","notes":[],"as_of":"2026-09-29"}`
	if got := plainSpaces(w.Body.String()); w.Code != http.StatusOK || got != wantAug {
		t.Errorf("2026-08: статус %d, тело %s", w.Code, got)
	}
}

// Клиент без снимков: «данных пока нет» (as_of неизвестен).
func TestAsk_ProfitWithoutDataStaysNoData(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Без данных", "Тест")
	token := testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
	w := post(newRouter(db), askURL, token, `{"report":"profit","period":"this_month"}`)
	body := plainSpaces(w.Body.String())
	if w.Code != http.StatusOK || !strings.Contains(body, `"status":"no_data"`) || !strings.Contains(body, `"source":"template"`) || strings.Contains(body, "profit_") {
		t.Errorf("статус %d, тело %s", w.Code, body)
	}
}

// Демо-клиент: форма ответа по каждому периоду без привязки к суммам (сверка сумм с независимым
// расчётом по сид-данным делается отдельно): виды из закрытого списка, до трёх находок, период в notes.
func TestAsk_ProfitDemoClientShape(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)
	closed := map[string]bool{
		"profit_data_unknown": true, "profit_no_data_yet": true, "profit_data_from": true, "profit_base_incomplete": true,
		"profit_base_before_data": true, "profit_total": true, "profit_change": true, "profit_to_zero": true,
		"profit_turned_loss": true, "profit_from_zero": true, "profit_zero": true, "profit_loss_from_zero": true,
		"profit_turned_profit": true, "profit_loss_to_zero": true, "profit_loss_change": true, "profit_drivers": true,
		"profit_decline": true,
	}
	for _, period := range []string{"this_month", "last_month", "2026-07", "2026-06"} {
		w := post(r, askURL, token, `{"report":"profit","period":"`+period+`"}`)
		if w.Code != http.StatusOK {
			t.Fatalf("%s: статус %d, тело %s", period, w.Code, w.Body.String())
		}
		var resp struct {
			Status   string `json:"status"`
			Report   string `json:"report"`
			Source   string `json:"source"`
			Findings []struct {
				Kind string `json:"kind"`
				Text string `json:"text"`
			} `json:"findings"`
			Notes []string `json:"notes"`
			AsOf  *string  `json:"as_of"`
		}
		if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
			t.Fatalf("%s: тело не разбирается: %v", period, err)
		}
		if resp.Status != "ok" || resp.Report != "profit" || resp.Source != "template" || resp.AsOf == nil || *resp.AsOf != "2026-09-29" {
			t.Errorf("%s: ответ %+v", period, resp)
		}
		if n := len(resp.Findings); n < 1 || n > 3 {
			t.Errorf("%s: находок %d, ожидалось от 1 до 3", period, n)
		}
		for _, f := range resp.Findings {
			if !closed[f.Kind] || strings.TrimSpace(f.Text) == "" {
				t.Errorf("%s: находка %+v", period, f)
			}
		}
	}
}
