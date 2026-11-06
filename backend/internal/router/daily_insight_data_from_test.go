package router_test

import (
	"encoding/json"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Карточка «Обзор» (GET /v1/assistant/daily-insight) при разных первых днях данных. Клиент: только снимки остатка
// и операции, без дебиторки и кредиторки, остаток большой (запас хода не срабатывает).

type diOp struct {
	income bool
	cat    string
	amount int64 // копейки
	date   time.Time
}

func diDay(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 0, 0, 0, 0, time.UTC) }
func diExp(cat string, thousand int64, d time.Time) diOp {
	return diOp{false, cat, thousand * 100_000, d}
}
func diInc(cat string, thousand int64, d time.Time) diOp {
	return diOp{true, cat, thousand * 100_000, d}
}

type diWant struct {
	status   string
	rule     string   // "" — карточка без флага
	exact    string   // полный текст, если задан
	contains []string // подстроки текста
	absent   []string // чего в тексте быть не должно
}

type diCase struct {
	name     string
	asOf     time.Time
	dataFrom *time.Time
	ops      []diOp
	want     diWant
}

// dailyInsightBody — сырое тело ответа карточки для клиента с данными случая c.
func dailyInsightBody(t *testing.T, c diCase) string {
	t.Helper()
	db := testutil.NewDB(t)
	cl := testutil.CreateClient(t, db, "Обзор "+c.name, "Тест")
	if c.dataFrom != nil {
		days := map[time.Time]bool{*c.dataFrom: true, c.asOf: true}
		for d := c.asOf.AddDate(0, 0, -45); !d.After(c.asOf); d = d.AddDate(0, 0, 1) {
			if !d.Before(*c.dataFrom) {
				days[d] = true
			}
		}
		for d := range days {
			if err := db.Create(&models.BalanceSnapshot{ClientID: cl.ID, Date: d, BalanceKopecks: 20_000_000_000}).Error; err != nil {
				t.Fatal(err)
			}
		}
	}
	for _, o := range c.ops {
		var err error
		if o.income {
			err = db.Create(&models.Income{ClientID: cl.ID, Category: o.cat, AmountKopecks: o.amount, Date: o.date}).Error
		} else {
			err = db.Create(&models.Expense{ClientID: cl.ID, Category: o.cat, AmountKopecks: o.amount, Date: o.date}).Error
		}
		if err != nil {
			t.Fatal(err)
		}
	}
	token := testutil.CreateToken(t, db, cl.ID, time.Now().Add(time.Hour), false)
	w := get(t, newRouter(db), insightURL, token)
	if w.Code != 200 {
		t.Fatalf("статус %d, тело %s", w.Code, w.Body.String())
	}
	return w.Body.String()
}

func runDailyInsightCase(t *testing.T, c diCase) {
	t.Helper()
	body := dailyInsightBody(t, c)
	var got struct {
		Status string   `json:"status"`
		Rule   string   `json:"rule"`
		Main   string   `json:"main"`
		Others []string `json:"others"`
	}
	if err := json.Unmarshal([]byte(plainSpaces(body)), &got); err != nil {
		t.Fatal(err)
	}
	fail := func(why string) {
		t.Errorf("%s: карточка: статус %q, правило %q, текст %q, прочих %d", why, got.Status, got.Rule, got.Main, len(got.Others))
	}
	if got.Status != c.want.status || got.Rule != c.want.rule {
		fail("ожидались статус " + c.want.status + " и правило «" + c.want.rule + "»")
		return
	}
	if c.want.exact != "" && got.Main != c.want.exact {
		fail("ожидался текст «" + c.want.exact + "»")
	}
	for _, s := range c.want.contains {
		if !strings.Contains(got.Main, s) {
			fail("в тексте нет «" + s + "»")
		}
	}
	for _, s := range c.want.absent {
		if strings.Contains(got.Main, s) {
			fail("в тексте не должно быть «" + s + "»")
		}
	}
	if len(got.Others) != 0 {
		fail("прочих карточек быть не должно")
	}
}

func TestDailyInsight_DataFromScenarios(t *testing.T) {
	sep29, sep30 := diDay(2026, 9, 29), diDay(2026, 9, 30)
	df := func(y int, m time.Month, d int) *time.Time { v := diDay(y, m, d); return &v }
	notChecked := diWant{status: "inconclusive", contains: []string{"Не проверялось:", "изменения расходов"}, absent: []string{"Расходы по статье", "Появилась новая статья", "скачок"}}
	month := func(m time.Month, income, expense int64) []diOp {
		return []diOp{diInc("Продажи", income, diDay(2026, m, 5)), diExp("Аренда", expense, diDay(2026, m, 10))}
	}
	join := func(parts ...[]diOp) []diOp {
		var out []diOp
		for _, p := range parts {
			out = append(out, p...)
		}
		return out
	}

	cases := []diCase{
		// --- контроли: правда и до, и после ---
		{"K1 норма", sep29, df(2026, 1, 1), []diOp{diExp("Аренда", 100, diDay(2026, 8, 5)), diExp("Аренда", 160, diDay(2026, 9, 3))},
			diWant{status: "flag", rule: "category_change", exact: "Расходы по статье «Аренда» уже 160 тыс. ₽ — на 60% больше, чем за весь прошлый месяц (100 тыс. ₽)."}},
		{"K2a период начинается раньше data_from, августа нет", sep29, df(2026, 9, 10), []diOp{diExp("Аренда", 160, diDay(2026, 9, 15))}, notChecked},
		{"K3a база целиком до data_from, августа нет", sep29, df(2026, 9, 1), []diOp{diExp("Аренда", 160, diDay(2026, 9, 3))}, notChecked},
		{"K5 снимков нет", sep29, nil, []diOp{diExp("Аренда", 100, diDay(2026, 8, 5)), diExp("Аренда", 160, diDay(2026, 9, 3))},
			diWant{status: "no_data", exact: "Данных пока нет: синхронизация ещё не прошла."}},
		{"K6a база ноль: в августе расходов нет", sep29, df(2026, 1, 1), []diOp{diExp("Аренда", 160, diDay(2026, 9, 3))}, notChecked},
		{"K6b новая статья при полной базе", sep29, df(2026, 1, 1), []diOp{diExp("Аренда", 100, diDay(2026, 8, 5)), diExp("Аренда", 100, diDay(2026, 9, 3)), diExp("Налоги", 80, diDay(2026, 9, 20))},
			diWant{status: "flag", rule: "category_change", exact: "Появилась новая статья расходов «Налоги»: 80 тыс. ₽."}},
		{"K9 недобор: месяц на дату ниже прошлого", sep29, df(2026, 1, 1), []diOp{diExp("Аренда", 100, diDay(2026, 8, 5)), diExp("Аренда", 60, diDay(2026, 9, 3))},
			diWant{status: "all_clear", exact: "Всё стабильно: ничего тревожного не найдено."}},
		{"X2 контроль к X1: данные с 1 августа, налоги в августе записаны", sep29, df(2026, 8, 1),
			[]diOp{diExp("Налоги", 80, diDay(2026, 8, 5)), diExp("Аренда", 100, diDay(2026, 8, 20)), diExp("Аренда", 100, diDay(2026, 9, 3)), diExp("Налоги", 80, diDay(2026, 9, 5))},
			diWant{status: "inconclusive", contains: []string{"динамика прибыли"}, absent: []string{"Налоги"}}},
		{"P1 норма: прибыль 400, 300, 200, 100", sep29, df(2026, 1, 1), join(month(5, 500, 100), month(6, 400, 100), month(7, 300, 100), month(8, 200, 100)),
			diWant{status: "flag", rule: "profit_decline", exact: "Прибыль снижается 3 месяца подряд: с 400 тыс. ₽ в мае до 100 тыс. ₽ в августе."}},
		{"P2c контроль: данные с 1 мая, май известен целиком", sep29, df(2026, 5, 1), []diOp{
			diInc("Продажи", 300, diDay(2026, 5, 25)), diExp("Аренда", 50, diDay(2026, 5, 28)),
			diInc("Продажи", 300, diDay(2026, 6, 5)), diExp("Аренда", 100, diDay(2026, 6, 10)),
			diInc("Продажи", 250, diDay(2026, 7, 5)), diExp("Аренда", 100, diDay(2026, 7, 10)),
			diInc("Продажи", 200, diDay(2026, 8, 5)), diExp("Аренда", 100, diDay(2026, 8, 10))},
			diWant{status: "flag", rule: "profit_decline", exact: "Прибыль снижается 3 месяца подряд: с 250 тыс. ₽ в мае до 100 тыс. ₽ в августе."}},
		{"P3 данные с 10 июня", sep29, df(2026, 6, 10), join(month(6, 400, 100), month(7, 300, 100), month(8, 200, 100)),
			diWant{status: "inconclusive", contains: []string{"динамика прибыли"}}},
		{"P4 снимков нет", sep29, nil, join(month(5, 500, 100), month(6, 400, 100), month(7, 300, 100), month(8, 200, 100)),
			diWant{status: "no_data", exact: "Данных пока нет: синхронизация ещё не прошла."}},
		{"P5 отрицательная прибыль", sep29, df(2026, 1, 1), []diOp{diExp("Аренда", 100, diDay(2026, 5, 10)), diExp("Аренда", 200, diDay(2026, 6, 10)), diExp("Аренда", 300, diDay(2026, 7, 10)), diExp("Аренда", 400, diDay(2026, 8, 10))},
			diWant{status: "flag", rule: "profit_decline", exact: "Прибыль снижается 4 месяца подряд: с 0 ₽ в апреле до −400 тыс. ₽ в августе."}},

		// --- красные на текущем коде: карточка говорит больше известного ---
		{"K2b период начинается раньше data_from, август импортирован", sep29, df(2026, 9, 10), []diOp{diExp("Аренда", 100, diDay(2026, 8, 5)), diExp("Аренда", 160, diDay(2026, 9, 15))}, notChecked},
		{"K3b база целиком до data_from, август импортирован", sep29, df(2026, 9, 1), []diOp{diExp("Аренда", 100, diDay(2026, 8, 5)), diExp("Аренда", 160, diDay(2026, 9, 3))}, notChecked},
		{"K4 база частично до data_from: в августе только вторая половина", sep29, df(2026, 8, 15), []diOp{diExp("Аренда", 50, diDay(2026, 8, 20)), diExp("Аренда", 160, diDay(2026, 9, 3))}, notChecked},
		{"K8 то же при завершённом месяце (as_of 30.09)", sep30, df(2026, 8, 15), []diOp{diExp("Аренда", 50, diDay(2026, 8, 20)), diExp("Аренда", 160, diDay(2026, 9, 3))}, notChecked},
		{"X1 «новая статья» из-за неполной базы", sep29, df(2026, 8, 15), []diOp{diExp("Аренда", 100, diDay(2026, 8, 20)), diExp("Аренда", 100, diDay(2026, 9, 3)), diExp("Налоги", 80, diDay(2026, 9, 5))},
			diWant{status: "inconclusive", contains: []string{"изменения расходов"}, absent: []string{"Налоги", "Появилась новая статья"}}},
		{"K7a база статьи отрицательная (возврат)", sep29, df(2026, 1, 1), []diOp{diExp("Аренда", 100, diDay(2026, 8, 5)), diExp("Материалы", -50, diDay(2026, 8, 6)), diExp("Аренда", 100, diDay(2026, 9, 3)), diExp("Материалы", 40, diDay(2026, 9, 10))}, notChecked},
		{"K7b то же, в сентябре 5 против −50", sep29, df(2026, 1, 1), []diOp{diExp("Аренда", 100, diDay(2026, 8, 5)), diExp("Материалы", -50, diDay(2026, 8, 6)), diExp("Аренда", 100, diDay(2026, 9, 3)), diExp("Материалы", 5, diDay(2026, 9, 10))}, notChecked},
		// K7c: возврат (отрицательная сумма) в статье ВНУТРИ текущего периода, база (август) без возвратов, итог периода
		// положительный (160 − 30 = 130 против 100). Если бы правило оценивалось, «Аренда» +60% дала бы флаг: правило по
		// статьям не оценивается, карточка не утверждает ничего о статьях.
		{"K7c отрицательная статья в текущем периоде (возврат), база без возвратов", sep29, df(2026, 1, 1), []diOp{diExp("Аренда", 100, diDay(2026, 8, 5)), diExp("Аренда", 160, diDay(2026, 9, 3)), diExp("Материалы", -30, diDay(2026, 9, 10))}, notChecked},
		{"P2 май записан лишь с 20-го (data_from 20.05)", sep29, df(2026, 5, 20), []diOp{
			diInc("Продажи", 300, diDay(2026, 5, 25)), diExp("Аренда", 50, diDay(2026, 5, 28)),
			diInc("Продажи", 300, diDay(2026, 6, 5)), diExp("Аренда", 100, diDay(2026, 6, 10)),
			diInc("Продажи", 250, diDay(2026, 7, 5)), diExp("Аренда", 100, diDay(2026, 7, 10)),
			diInc("Продажи", 200, diDay(2026, 8, 5)), diExp("Аренда", 100, diDay(2026, 8, 10))},
			diWant{status: "inconclusive", contains: []string{"динамика прибыли"}, absent: []string{"Прибыль снижается"}}},
	}
	for _, c := range cases {
		c := c
		t.Run(strings.SplitN(c.name, " ", 2)[0], func(t *testing.T) { runDailyInsightCase(t, c) })
	}
}
