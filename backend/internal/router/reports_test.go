package router_test

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"reflect"
	"sort"
	"strings"
	"testing"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/subscription"
	"assistant-backend/internal/testutil"
)

// Семь отчётов; маршруты — /v1/reports/<имя>. Этот список — единый источник
// для тестов ниже, а TestReportRoutesAreExactlyTheKnownSeven сверяет его с
// реальным роутером: восьмой отчёт без тестов уронит тест.
var reportNames = []string{"balance", "receivables", "payables", "deadlines", "expenses", "profit", "withdrawals"}

// expenseScreenPaths — маршруты экранов «Расходы»: GET, за подпиской; свои тесты в expenses_screens_test.go.
var expenseScreenPaths = []string{"/v1/reports/expenses/overview", "/v1/reports/expenses/category", "/v1/reports/expenses/review"}

func reportPath(name string) string { return "/v1/reports/" + name }

// ---- вспомогательное ------------------------------------------------------

// seedDemo записывает демо-датасет и возвращает его клиента и действующий токен.
func seedDemo(t *testing.T, db *gorm.DB) (models.Client, string) {
	t.Helper()
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatalf("запись демо-датасета: %v", err)
	}
	var client models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&client).Error; err != nil {
		t.Fatalf("демо-клиент не найден: %v", err)
	}
	// демо-датасет подписку не выдаёт (её выставляет саппорт): без неё защищённые маршруты ответили бы 403
	paid := subscription.Today(time.Now()).AddDays(30)
	testutil.SetPaidUntil(t, db, client.ID, &paid)
	return client, testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), false)
}

func get(t *testing.T, r http.Handler, target, token string) *httptest.ResponseRecorder {
	t.Helper()
	header := ""
	if token != "" {
		header = bearer(token)
	}
	return do(r, http.MethodGet, target, header)
}

func mustOK(t *testing.T, w *httptest.ResponseRecorder, target string) map[string]any {
	t.Helper()
	if w.Code != http.StatusOK {
		t.Fatalf("GET %s: статус %d, ожидался 200; тело: %s", target, w.Code, w.Body.String())
	}
	if ct := w.Header().Get("Content-Type"); !strings.HasPrefix(ct, "application/json") {
		t.Errorf("GET %s: Content-Type %q, ожидался application/json", target, ct)
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("GET %s: Cache-Control %q, ожидался no-store", target, cc)
	}
	var body map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatalf("GET %s: тело не JSON: %v", target, err)
	}
	return body
}

// num достаёт целое поле; nil, отсутствие и нечисло — провал теста.
func num(t *testing.T, m map[string]any, key string) int64 {
	t.Helper()
	v, ok := m[key].(float64)
	if !ok {
		t.Fatalf("поле %q = %v (%T), ожидалось число", key, m[key], m[key])
	}
	return int64(v)
}

func str(t *testing.T, m map[string]any, key string) string {
	t.Helper()
	v, ok := m[key].(string)
	if !ok {
		t.Fatalf("поле %q = %v (%T), ожидалась строка", key, m[key], m[key])
	}
	return v
}

func obj(t *testing.T, m map[string]any, key string) map[string]any {
	t.Helper()
	v, ok := m[key].(map[string]any)
	if !ok {
		t.Fatalf("поле %q = %v (%T), ожидался объект", key, m[key], m[key])
	}
	return v
}

func list(t *testing.T, m map[string]any, key string) []any {
	t.Helper()
	v, ok := m[key].([]any)
	if !ok {
		t.Fatalf("поле %q = %v (%T), ожидался массив", key, m[key], m[key])
	}
	return v
}

// ---- набор маршрутов ------------------------------------------------------

// Мета-тест: множество маршрутов /v1/reports/* в роутере совпадает с
// известным списком семи отчётов, и все они — GET. Добавленный без тестов
// седьмой отчёт (или маршрут, зарегистрированный не там) уронит этот тест.
func TestReportRoutesAreExactlyTheKnownSeven(t *testing.T) {
	db := testutil.NewDB(t)
	r := newRouter(db)

	var got []string
	for _, ri := range r.Routes() {
		if strings.HasPrefix(ri.Path, "/v1/reports") {
			if ri.Method != http.MethodGet {
				t.Errorf("маршрут отчёта %s %s: ожидался только GET", ri.Method, ri.Path)
			}
			got = append(got, ri.Path)
		}
	}
	sort.Strings(got)

	want := make([]string, len(reportNames))
	for i, name := range reportNames {
		want[i] = reportPath(name)
	}
	want = append(want, expenseScreenPaths...) // экраны «Расходов» (свои тесты в expenses_screens_test.go)
	sort.Strings(want)

	if !reflect.DeepEqual(got, want) {
		t.Fatalf("маршруты отчётов в роутере:\n%v\nожидалось:\n%v\nновый отчёт нужно добавить в reportNames и покрыть тестами", got, want)
	}
}

// ---- авторизация ------------------------------------------------------------

// Любой отказ аутентификации на любом из шести — один и тот же 401 без
// подробностей: нет заголовка, чужая схема, неизвестный, просроченный и
// отозванный токен.
func TestReportsRequireAuth(t *testing.T) {
	db := testutil.NewDB(t)
	client := testutil.CreateClient(t, db, "Клиент", "Сфера")
	valid := testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), false)
	expired := testutil.CreateToken(t, db, client.ID, time.Now().Add(-time.Hour), false)
	revoked := testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), true)
	r := newRouter(db)

	cases := []struct{ name, header string }{
		{"нет заголовка", ""},
		{"чужая схема", "Basic " + valid},
		{"схема без токена", "Bearer"},
		{"неизвестный токен", bearer("no-such-token")},
		{"просроченный токен", bearer(expired)},
		{"отозванный токен", bearer(revoked)},
	}
	for _, name := range reportNames {
		for _, tc := range cases {
			t.Run(name+"/"+tc.name, func(t *testing.T) {
				w := do(r, http.MethodGet, reportPath(name)+"?period=2026-09", tc.header)
				if w.Code != http.StatusUnauthorized {
					t.Fatalf("статус %d, ожидался 401; тело: %s", w.Code, w.Body.String())
				}
				if body := strings.TrimSpace(w.Body.String()); body != unauthorizedBody {
					t.Fatalf("тело %s, ожидалось %s", body, unauthorizedBody)
				}
			})
		}
	}
}

// ---- опорные значения демо-датасета ------------------------------------------

func TestReportsDemoDatasetReferenceValues(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)

	t.Run("balance", func(t *testing.T) {
		b := mustOK(t, get(t, r, reportPath("balance"), token), "balance")
		if str(t, b, "as_of") != "2026-09-29" || num(t, b, "balance_kopecks") != 152_948_200 ||
			num(t, b, "change_30d_kopecks") != -13_092_800 || len(list(t, b, "history")) != 30 {
			t.Errorf("баланс: %v", b)
		}
	})

	t.Run("receivables", func(t *testing.T) {
		b := mustOK(t, get(t, r, reportPath("receivables"), token), "receivables")
		if num(t, b, "total_kopecks") != 180_000_000 || num(t, b, "overdue_kopecks") != 92_000_000 ||
			num(t, b, "overdue_30_kopecks") != 82_500_000 || num(t, b, "overdue_60_kopecks") != 64_000_000 ||
			num(t, b, "risk_share_bps") != 4583 {
			t.Errorf("дебиторка: %v", b)
		}
		items := list(t, b, "items")
		first := items[0].(map[string]any)
		if len(items) != 6 || first["counterparty"] != "ООО «СтройАльянс»" || num(t, first, "days_overdue") != 62 ||
			first["bucket"] != "overdue_60_plus" {
			t.Errorf("первая строка дебиторки: %v (всего %d)", first, len(items))
		}
	})

	t.Run("payables", func(t *testing.T) {
		b := mustOK(t, get(t, r, reportPath("payables"), token), "payables")
		if num(t, b, "total_kopecks") != 86_500_000 || num(t, b, "overdue_kopecks") != 0 ||
			num(t, b, "due_within_7d_kopecks") != 38_000_000 || num(t, b, "due_within_30d_kopecks") != 80_500_000 ||
			len(list(t, b, "items")) != 5 {
			t.Errorf("кредиторка: %v", b)
		}
	})

	t.Run("deadlines", func(t *testing.T) {
		b := mustOK(t, get(t, r, reportPath("deadlines"), token), "deadlines")
		items := list(t, b, "items")
		first := items[0].(map[string]any)
		if len(items) != 5 || num(t, first, "days_until_due") != 27 || first["is_nearest"] != true ||
			first["amount_kopecks"] != nil || str(t, first, "due_date") != "2026-10-26" {
			t.Errorf("сроки: первая строка %v (всего %d)", first, len(items))
		}
	})

	t.Run("expenses: период по умолчанию — текущий месяц", func(t *testing.T) {
		b := mustOK(t, get(t, r, reportPath("expenses"), token), "expenses")
		p, cmp := obj(t, b, "period"), obj(t, obj(t, b, "comparison"), "period")
		if str(t, p, "key") != "2026-09" || p["partial"] != true || str(t, p, "to") != "2026-09-29" ||
			str(t, cmp, "key") != "2026-08" || str(t, cmp, "to") != "2026-08-29" {
			t.Errorf("периоды: %v / %v", p, cmp)
		}
		var rent map[string]any
		for _, c := range list(t, b, "categories") {
			if cat := c.(map[string]any); cat["category"] == "Аренда" {
				rent = cat
			}
		}
		if rent == nil || num(t, rent, "amount_kopecks") != 24_000_000 || num(t, rent, "previous_amount_kopecks") != 18_000_000 ||
			num(t, rent, "change_bps") != 3333 {
			t.Errorf("аренда: %v", rent)
		}
	})

	t.Run("expenses: last_month — целый август", func(t *testing.T) {
		b := mustOK(t, get(t, r, reportPath("expenses")+"?period=last_month", token), "expenses")
		if p := obj(t, b, "period"); str(t, p, "key") != "2026-08" || p["partial"] != false || str(t, p, "to") != "2026-08-31" {
			t.Errorf("период: %v", p)
		}
	})

	t.Run("profit: период по умолчанию", func(t *testing.T) {
		b := mustOK(t, get(t, r, reportPath("profit"), token), "profit")
		if num(t, b, "income_kopecks") != 250_000_000 || num(t, b, "profit_kopecks") != 25_841_400 ||
			num(t, b, "margin_bps") != 1034 {
			t.Errorf("прибыль за сентябрь: %v", b)
		}
		months := list(t, b, "months")
		last := months[len(months)-1].(map[string]any)
		if len(months) != 6 || str(t, last, "key") != "2026-09" || last["partial"] != true {
			t.Errorf("ряд: %d точек, последняя %v", len(months), last)
		}
	})

	t.Run("profit: last_month", func(t *testing.T) {
		b := mustOK(t, get(t, r, reportPath("profit")+"?period=last_month", token), "profit")
		if num(t, b, "income_kopecks") != 250_200_000 || num(t, b, "profit_kopecks") != 34_304_800 ||
			num(t, b, "margin_bps") != 1371 {
			t.Errorf("прибыль за август: %v", b)
		}
	})

	t.Run("profit: убыточный январь, маржа −1337,5 → −1338", func(t *testing.T) {
		b := mustOK(t, get(t, r, reportPath("profit")+"?period=2026-01", token), "profit")
		if num(t, b, "profit_kopecks") != -21_400_000 || num(t, b, "margin_bps") != -1338 {
			t.Errorf("прибыль за январь: %v", b)
		}
	})
}

// ---- параметр period -------------------------------------------------------

func TestReportsPeriodParameter(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := newRouter(db)

	// Неверный period — 400 invalid_period на expenses и profit, тело строго
	// такое, и no-store стоит и на ошибке.
	for _, name := range []string{"expenses", "profit", "withdrawals"} {
		for _, raw := range []string{"garbage", "2026-10", "2026-9", "last-month", "this_month%20", "THIS_MONTH"} {
			target := reportPath(name) + "?period=" + raw
			t.Run(target, func(t *testing.T) {
				w := get(t, r, target, token)
				if w.Code != http.StatusBadRequest {
					t.Fatalf("статус %d, ожидался 400; тело: %s", w.Code, w.Body.String())
				}
				var got map[string]any
				if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil ||
					!reflect.DeepEqual(got, map[string]any{"error": "invalid_period"}) {
					t.Errorf("тело %s, ожидалось строго {\"error\":\"invalid_period\"}", w.Body.String())
				}
				if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
					t.Errorf("Cache-Control %q на 400, ожидался no-store", cc)
				}
			})
		}
	}

	// Остальные четыре отчёта period не читают: любой мусор игнорируется.
	for _, name := range []string{"balance", "receivables", "payables", "deadlines"} {
		target := reportPath(name) + "?period=garbage"
		t.Run("игнорируется: "+target, func(t *testing.T) {
			if w := get(t, r, target, token); w.Code != http.StatusOK {
				t.Fatalf("статус %d, ожидался 200; тело: %s", w.Code, w.Body.String())
			}
		})
	}

	// Отсутствие параметра, пустой параметр и this_month — один и тот же
	// отчёт: дефолт живёт в ParsePeriod, хендлер ничего не подставляет.
	for _, name := range []string{"expenses", "profit", "withdrawals"} {
		t.Run("дефолт: "+name, func(t *testing.T) {
			absent := get(t, r, reportPath(name), token).Body.String()
			empty := get(t, r, reportPath(name)+"?period=", token).Body.String()
			explicit := get(t, r, reportPath(name)+"?period=this_month", token).Body.String()
			if absent != empty || absent != explicit {
				t.Errorf("отчёты различаются:\nбез параметра: %s\nпустой:        %s\nthis_month:    %s", absent, empty, explicit)
			}
			if !strings.Contains(absent, `"key":"2026-09"`) {
				t.Errorf("период по умолчанию не 2026-09: %s", absent)
			}
		})
	}
}

// ---- изоляция клиентов ------------------------------------------------------

// Токен клиента Б открывает только данные Б — на всех шести отчётах — и ни
// одной строки клиента А; и наоборот. Клиент без данных получает 200 с
// пустым состоянием, а не чужие цифры.
func TestReportsIsolationBetweenClients(t *testing.T) {
	db := testutil.NewDB(t)
	_, tokenA := seedDemo(t, db)

	b := testutil.CreateClient(t, db, "Клиент Б", "Сфера Б")
	tokenB := testutil.CreateToken(t, db, b.ID, time.Now().Add(time.Hour), false)
	day := time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC)
	due := time.Date(2026, time.October, 5, 0, 0, 0, 0, time.UTC)
	amount := int64(1_234_500)
	for _, row := range []any{
		&models.BalanceSnapshot{ClientID: b.ID, Date: day, BalanceKopecks: 500_000},
		&models.Receivable{ClientID: b.ID, CounterpartyName: "Должник Б", AmountKopecks: 70_000, DueDate: &due},
		&models.Payable{ClientID: b.ID, CounterpartyName: "Кредитор Б", AmountKopecks: 80_000, DueDate: &due},
		&models.Deadline{ClientID: b.ID, Title: "Срок Б", DueDate: due, AmountKopecks: &amount},
		&models.Income{ClientID: b.ID, Category: "Выручка Б", AmountKopecks: 900_000, Date: day},
		&models.Expense{ClientID: b.ID, Category: "Категория Б", AmountKopecks: 300_000, Date: day},
	} {
		if err := db.Create(row).Error; err != nil {
			t.Fatalf("данные клиента Б: %v", err)
		}
	}
	empty := testutil.CreateClient(t, db, "Клиент без данных", "Сфера")
	tokenEmpty := testutil.CreateToken(t, db, empty.ID, time.Now().Add(time.Hour), false)
	r := newRouter(db)

	markersA := []string{"СтройАльянс", "ЛесТорг", "Авансовый платёж", "Аренда", "152948200", "ООО «Тёплый Дом»"}
	markersB := []string{"Должник Б", "Кредитор Б", "Срок Б", "Категория Б"}

	for _, name := range reportNames {
		t.Run(name, func(t *testing.T) {
			bodyA := mustBody(t, r, reportPath(name), tokenA)
			bodyB := mustBody(t, r, reportPath(name), tokenB)

			for _, m := range markersA {
				if strings.Contains(bodyB, m) {
					t.Errorf("в отчёте клиента Б есть данные клиента А (%q): %s", m, bodyB)
				}
			}
			for _, m := range markersB {
				if strings.Contains(bodyA, m) {
					t.Errorf("в отчёте клиента А есть данные клиента Б (%q)", m)
				}
			}

			// Клиент без данных: 200 и пустое состояние, никаких чужих строк.
			bodyEmpty := mustBody(t, r, reportPath(name), tokenEmpty)
			if !strings.Contains(bodyEmpty, `"as_of":null`) {
				t.Errorf("у клиента без данных as_of должен быть null: %s", bodyEmpty)
			}
			for _, m := range append(append([]string{}, markersA...), markersB...) {
				if strings.Contains(bodyEmpty, m) {
					t.Errorf("в отчёте клиента без данных есть чужие данные (%q): %s", m, bodyEmpty)
				}
			}
		})
	}

	// Опорные значения клиента Б: свои цифры, не демо-клиента.
	if got := mustOK(t, get(t, r, reportPath("balance"), tokenB), "balance"); num(t, got, "balance_kopecks") != 500_000 {
		t.Errorf("остаток клиента Б: %v", got)
	}
	if got := mustOK(t, get(t, r, reportPath("receivables"), tokenB), "receivables"); num(t, got, "total_kopecks") != 70_000 {
		t.Errorf("дебиторка клиента Б: %v", got)
	}
	if got := mustOK(t, get(t, r, reportPath("payables"), tokenB), "payables"); num(t, got, "total_kopecks") != 80_000 {
		t.Errorf("кредиторка клиента Б: %v", got)
	}
	if got := mustOK(t, get(t, r, reportPath("profit"), tokenB), "profit"); num(t, got, "profit_kopecks") != 600_000 {
		t.Errorf("прибыль клиента Б: %v", got)
	}
	// А после появления Б видит прежние цифры.
	if got := mustOK(t, get(t, r, reportPath("balance"), tokenA), "balance"); num(t, got, "balance_kopecks") != 152_948_200 {
		t.Errorf("остаток клиента А изменился: %v", got)
	}
}

func mustBody(t *testing.T, r http.Handler, target, token string) string {
	t.Helper()
	w := get(t, r, target, token)
	if w.Code != http.StatusOK {
		t.Fatalf("GET %s: статус %d; тело: %s", target, w.Code, w.Body.String())
	}
	return w.Body.String()
}

// ---- сбой БД ------------------------------------------------------------------

// Токен проходит проверку (auth_tokens цела), а сам отчёт падает на запросе к
// balance_snapshots. Ответ — строго {"error":"internal_error"}: ни SQL, ни
// имён таблиц, ни текста ошибки Postgres, ни UUID клиента в теле. Подробности
// остаются только в серверном логе.
func TestReportsDatabaseErrorIsInternalErrorWithoutLeak(t *testing.T) {
	db := testutil.NewDB(t)
	client := testutil.CreateClient(t, db, "Клиент", "Сфера")
	token := testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), false)
	r := newRouter(db)

	// Ломаем только таблицу снимков; восстанавливаем до освобождения лока
	// тестовой базы (cleanup идёт в обратном порядке регистрации).
	if err := db.Exec("ALTER TABLE balance_snapshots RENAME TO balance_snapshots_broken").Error; err != nil {
		t.Fatalf("поломка таблицы: %v", err)
	}
	t.Cleanup(func() {
		_ = db.Exec("ALTER TABLE IF EXISTS balance_snapshots_broken RENAME TO balance_snapshots").Error
	})

	forbidden := []string{"sql", "SQL", "relation", "balance_snapshots", "SQLSTATE", "does not exist", client.ID.String(), "ERROR"}
	for _, name := range reportNames {
		t.Run(name, func(t *testing.T) {
			w := get(t, r, reportPath(name), token)

			if w.Code != http.StatusInternalServerError {
				t.Fatalf("статус %d, ожидался 500; тело: %s", w.Code, w.Body.String())
			}
			var got map[string]any
			if err := json.Unmarshal(w.Body.Bytes(), &got); err != nil ||
				!reflect.DeepEqual(got, map[string]any{"error": "internal_error"}) {
				t.Errorf("тело %s, ожидалось строго {\"error\":\"internal_error\"}", w.Body.String())
			}
			for _, bad := range forbidden {
				if strings.Contains(w.Body.String(), bad) {
					t.Errorf("в теле 500 утекло %q: %s", bad, w.Body.String())
				}
			}
			if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
				t.Errorf("Cache-Control %q на 500, ожидался no-store", cc)
			}
		})
	}
}
