package router_test

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/subscription"
	"assistant-backend/internal/testutil"
)

// GET /v1/assistant/highlights: плитки карточки наверху «Обзора». Тот же замок, что у остальных маршрутов ассистента (подписка
// проверяется для всех маршрутов в subscription_test.go, protectedRoutes); здесь маршрут, пустые состояния, демо-данные,
// отрицательные суммы, изоляция клиентов, отсутствие имён. Ожидаемые значения демо-клиента посчитаны отдельно от кода по сид-данным
// (остаток 1 529 482 ₽ против 1 660 410 ₽ месяц назад, поступления 23.09–29.09 619 867 ₽, просрочка 920 000 ₽ у трёх должников,
// у одного из них больше 60 дней, ближайший срок 26.10 без суммы). Пробелы в строках неразрывные (U+00A0), минус настоящий (U+2212).

const (
	highlightsURL = "/v1/assistant/highlights"
	nb            = "\u00a0"
	hMin          = "\u2212"
	rubSign       = "\u20bd"
)

type highlightTrend struct {
	Direction string `json:"direction"`
	Text      string `json:"text"`
}

type highlightTile struct {
	ID      string          `json:"id"`
	Value   string          `json:"value"`
	Caption string          `json:"caption"`
	Trend   *highlightTrend `json:"trend"`
	Tone    string          `json:"tone"`
	Target  string          `json:"target"`
}

type highlightsBody struct {
	AsOf  *string         `json:"as_of"`
	Tiles []highlightTile `json:"tiles"`
}

func getHighlights(t *testing.T, db *gorm.DB, token string) (highlightsBody, *httptest.ResponseRecorder) {
	t.Helper()
	w := get(t, newRouter(db), highlightsURL, token)
	mustOK(t, w, highlightsURL)
	var body highlightsBody
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatalf("разбор тела %q: %v", w.Body.String(), err)
	}
	return body, w
}

func TestHighlights_RequiresToken(t *testing.T) {
	db := testutil.NewDB(t)
	r := newRouter(db)
	for name, header := range map[string]string{"без токена": "", "чужой токен": bearer("not-a-token")} {
		w := do(r, http.MethodGet, highlightsURL, header)
		if w.Code != http.StatusUnauthorized || w.Body.String() != unauthorizedBody {
			t.Errorf("%s: статус %d, тело %q", name, w.Code, w.Body.String())
		}
	}
}

func TestHighlights_InactiveSubscription(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	for name, paid := range map[string]*subscription.Date{
		"просрочена":   datePtrOf(subscription.Today(time.Now()).AddDays(-5)),
		"не оформлена": nil,
	} {
		testutil.SetPaidUntil(t, db, client.ID, paid)
		w := get(t, newRouter(db), highlightsURL, token)
		if w.Code != http.StatusForbidden || strings.TrimSpace(w.Body.String()) != `{"error":"subscription_inactive"}` {
			t.Errorf("%s: статус %d, тело %s", name, w.Code, w.Body.String())
		}
		if got := w.Header().Get("Cache-Control"); got != "no-store" {
			t.Errorf("%s: Cache-Control %q", name, got)
		}
	}
}

func datePtrOf(d subscription.Date) *subscription.Date { return &d }

// Клиент без синхронизации: ни одного снимка остатка, плиток нет.
func TestHighlights_NoDataIsEmpty(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Без синхронизации", "Тест")
	token := testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
	_, w := getHighlights(t, db, token)
	if got := strings.TrimSpace(w.Body.String()); got != `{"as_of":null,"tiles":[]}` {
		t.Errorf("тело %s", got)
	}
}

// Одна плитка (только остаток) — меньше двух: карточка без плиток, as_of тоже null.
func TestHighlights_OneTileIsEmpty(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedClientExpenses(t, db, "Только остаток", nil)
	_, w := getHighlights(t, db, token)
	if got := strings.TrimSpace(w.Body.String()); got != `{"as_of":null,"tiles":[]}` {
		t.Errorf("тело %s", got)
	}
}

func wantTile(t *testing.T, got highlightTile, want highlightTile) {
	t.Helper()
	if got.ID != want.ID || got.Value != want.Value || got.Caption != want.Caption || got.Tone != want.Tone || got.Target != want.Target {
		t.Errorf("плитка %s:\n  получено  %+v\n  ожидалось %+v", want.ID, got, want)
	}
	switch {
	case want.Trend == nil && got.Trend != nil:
		t.Errorf("плитка %s: тренд %+v, ожидалось без тренда", want.ID, *got.Trend)
	case want.Trend != nil && (got.Trend == nil || *got.Trend != *want.Trend):
		t.Errorf("плитка %s: тренд %+v, ожидался %+v", want.ID, got.Trend, *want.Trend)
	}
}

// Демо-клиент на 29.09.2026. Запас хода 21 день (остаток 1 529 482 ₽ делится на средние расходы трёх завершённых месяцев, остаток
// за месяц упал): это меньше 30 дней, правило runway срабатывает, и его плитка идёт первой (внимание: 21 ≥ 14). Дальше плитки по
// умолчанию: просрочка 60+ дней (тревога) выше остальных, затем остаток и поступления; четвёртой по порядку стоит ближайший срок,
// но в карточку входят только четыре плитки, и он не помещается.
func TestHighlights_DemoClient(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	body, w := getHighlights(t, db, token)

	if body.AsOf == nil || *body.AsOf != "2026-09-29" {
		t.Errorf("as_of = %v, ожидалось 2026-09-29", body.AsOf)
	}
	want := []highlightTile{
		{ID: "runway", Value: "21" + nb + "день", Caption: "хватит денег", Tone: "attention", Target: "balance"},
		{ID: "overdue_receivables", Value: "920" + nb + "тыс." + nb + rubSign, Caption: "просрочено, 3" + nb + "должника", Tone: "alert", Target: "receivables"},
		{ID: "balance", Value: "1,53" + nb + "млн" + nb + rubSign, Caption: "на счёте", Tone: "neutral", Target: "balance",
			Trend: &highlightTrend{Direction: "down", Text: hMin + "8% за 30 дн."}},
		{ID: "income_7d", Value: "620" + nb + "тыс." + nb + rubSign, Caption: "поступило за 7 дней", Tone: "neutral", Target: "profit"},
	}
	if len(body.Tiles) != len(want) {
		t.Fatalf("плиток %d, ожидалось %d: %s", len(body.Tiles), len(want), w.Body.String())
	}
	for i := range want {
		wantTile(t, body.Tiles[i], want[i])
	}
	for _, tile := range body.Tiles {
		if tile.ID == "next_deadline" {
			t.Errorf("ближайший срок не должен входить в карточку из четырёх плиток: %+v", tile)
		}
	}
	// закрытый набор полей ответа: as_of и tiles, у плитки без тренда ключа trend нет
	var raw map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &raw); err != nil {
		t.Fatal(err)
	}
	if len(raw) != 2 {
		t.Errorf("полей в ответе %d: %v", len(raw), raw)
	}
	for i, tile := range raw["tiles"].([]any) {
		_, hasTrend := tile.(map[string]any)["trend"]
		if hasTrend != (want[i].Trend != nil) {
			t.Errorf("плитка %s: ключ trend есть=%v", want[i].ID, hasTrend)
		}
	}
}

// В ответе нет ни имён должников и кредиторов, ни названия клиента: только суммы, количества и названия сроков.
func TestHighlights_NoCounterpartyNames(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	_, w := getHighlights(t, db, token)
	ds := demodata.Generate()
	names := map[string]bool{demodata.ClientName: true}
	for _, r := range ds.Receivables {
		names[r.CounterpartyName] = true
	}
	for _, p := range ds.Payables {
		names[p.CounterpartyName] = true
	}
	if len(names) < 4 {
		t.Fatalf("в демо-данных слишком мало имён для проверки: %d", len(names))
	}
	body := w.Body.String()
	for name := range names {
		if strings.Contains(body, name) {
			t.Errorf("в ответе имя %q: %s", name, body)
		}
	}
}

// Отрицательные суммы: остаток −85 тыс. ₽ (месяц назад +50 тыс. ₽), убыток августа −90 тыс. ₽, расходы сентября выросли на 25%.
// Минус настоящий, тревога у остатка, плитка прибыли с вниманием, у расходов рост с вниманием.
func TestHighlights_NegativeAmounts(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedNegativeHighlights(t, db, "Отрицательные суммы")
	body, w := getHighlights(t, db, token)

	if body.AsOf == nil || *body.AsOf != "2026-09-29" {
		t.Errorf("as_of = %v", body.AsOf)
	}
	want := []highlightTile{
		{ID: "balance", Value: hMin + "85" + nb + "тыс." + nb + rubSign, Caption: "на счёте", Tone: "alert", Target: "balance",
			Trend: &highlightTrend{Direction: "down", Text: hMin + "270% за 30 дн."}},
		{ID: "income_7d", Value: "40" + nb + "тыс." + nb + rubSign, Caption: "поступило за 7 дней", Tone: "neutral", Target: "profit"},
		{ID: "profit_month", Value: hMin + "90" + nb + "тыс." + nb + rubSign, Caption: "прибыль за август", Tone: "attention", Target: "profit"},
		{ID: "expenses_month_change", Value: "150" + nb + "тыс." + nb + rubSign, Caption: "расходы в этом месяце", Tone: "attention", Target: "expenses",
			Trend: &highlightTrend{Direction: "up", Text: "+25% к прошлому месяцу"}},
	}
	if len(body.Tiles) != len(want) {
		t.Fatalf("плиток %d, ожидалось %d: %s", len(body.Tiles), len(want), w.Body.String())
	}
	for i := range want {
		wantTile(t, body.Tiles[i], want[i])
	}
	for _, tile := range body.Tiles {
		if strings.ContainsAny(tile.Value+tile.Caption, "-") {
			t.Errorf("дефис вместо минуса или лишний дефис в %+v", tile)
		}
	}
}

// Клиент видит только свои данные: у каждого свой набор плиток (сравнение по id, порядок не важен), у пустого клиента плиток нет,
// значения одного клиента не встречаются у другого.
func TestHighlights_ClientIsolation(t *testing.T) {
	db := testutil.NewDB(t)
	_, demoToken := seedDemo(t, db)
	negToken := seedNegativeHighlights(t, db, "Другой клиент")
	empty := testutil.CreateClient(t, db, "Пустой клиент", "Тест")
	emptyToken := testutil.CreateToken(t, db, empty.ID, time.Now().Add(time.Hour), false)

	demo, _ := getHighlights(t, db, demoToken)
	neg, _ := getHighlights(t, db, negToken)
	none, w := getHighlights(t, db, emptyToken)

	if len(none.Tiles) != 0 || none.AsOf != nil {
		t.Errorf("у пустого клиента плитки: %s", w.Body.String())
	}
	byID := func(b highlightsBody) map[string]highlightTile {
		m := map[string]highlightTile{}
		for _, tile := range b.Tiles {
			m[tile.ID] = tile
		}
		return m
	}
	d, n := byID(demo), byID(neg)

	// плитки демо-клиента: только его значения, и только его плитки (просрочка, запас хода)
	for id, value := range map[string]string{
		"runway":              "21" + nb + "день",
		"overdue_receivables": "920" + nb + "тыс." + nb + rubSign,
		"balance":             "1,53" + nb + "млн" + nb + rubSign,
		"income_7d":           "620" + nb + "тыс." + nb + rubSign,
	} {
		if d[id].Value != value {
			t.Errorf("у демо-клиента плитка %s = %q, ожидалось %q", id, d[id].Value, value)
		}
	}
	// плитки второго клиента: его остаток, поступления, прибыль и расходы
	for id, value := range map[string]string{
		"balance":               hMin + "85" + nb + "тыс." + nb + rubSign,
		"income_7d":             "40" + nb + "тыс." + nb + rubSign,
		"profit_month":          hMin + "90" + nb + "тыс." + nb + rubSign,
		"expenses_month_change": "150" + nb + "тыс." + nb + rubSign,
	} {
		if n[id].Value != value {
			t.Errorf("у второго клиента плитка %s = %q, ожидалось %q", id, n[id].Value, value)
		}
	}
	// чужого нет: у второго клиента нет дебиторки, запаса хода и сроков демо-клиента; одинаковых id со значениями другого нет
	for _, id := range []string{"overdue_receivables", "runway", "next_deadline"} {
		if _, ok := n[id]; ok {
			t.Errorf("у второго клиента плитка демо-клиента: %+v", n[id])
		}
	}
	for id, tile := range d {
		if other, ok := n[id]; ok && other.Value == tile.Value {
			t.Errorf("плитка %s у обоих клиентов с одним значением %q: данные могли смешаться", id, tile.Value)
		}
	}
	if demo.AsOf == nil || neg.AsOf == nil || *demo.AsOf != "2026-09-29" || *neg.AsOf != "2026-09-29" {
		t.Errorf("as_of: %v и %v", demo.AsOf, neg.AsOf)
	}
}

// seedNegativeHighlights — клиент с первым снимком 1.08.2026 и последним 29.09.2026: остаток 50 тыс. ₽ до 30.08 и −85 тыс. ₽
// с 31.08; август: доход 30 тыс. ₽ и расход 120 тыс. ₽ (убыток −90 тыс. ₽); сентябрь: расход 150 тыс. ₽ и поступления 40 тыс. ₽
// 25.09 (внутри окна 23–29.09).
func seedNegativeHighlights(t *testing.T, db *gorm.DB, name string) string {
	t.Helper()
	c := testutil.CreateClient(t, db, name, "Тест")
	for d := routerDay(2026, time.August, 1); !d.After(routerDay(2026, time.September, 29)); d = d.AddDate(0, 0, 1) {
		balance := int64(5_000_000)
		if !d.Before(routerDay(2026, time.August, 31)) {
			balance = -8_500_000
		}
		if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: d, BalanceKopecks: balance}).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, in := range []models.Income{
		{Category: "Продажи", AmountKopecks: 3_000_000, Date: routerDay(2026, time.August, 10)},
		{Category: "Продажи", AmountKopecks: 4_000_000, Date: routerDay(2026, time.September, 25)},
	} {
		in.ClientID = c.ID
		if err := db.Create(&in).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, e := range []models.Expense{
		{Category: "Аренда", AmountKopecks: 12_000_000, Date: routerDay(2026, time.August, 15)},
		{Category: "Аренда", AmountKopecks: 15_000_000, Date: routerDay(2026, time.September, 10)},
	} {
		e.ClientID = c.ID
		if err := db.Create(&e).Error; err != nil {
			t.Fatal(err)
		}
	}
	return testutil.CreateToken(t, db, c.ID, time.Now().Add(time.Hour), false)
}

// Поступления окна считаются от даты данных, а не от сегодняшней: клиент с данными за 2026 год, а время сервера другое.
func TestHighlights_IncomeWindowEndsAtDataDate(t *testing.T) {
	db := testutil.NewDB(t)
	token := seedNegativeHighlights(t, db, "Окно от даты данных")
	// поступление 22.09 (за окном 23–29.09) и 29.09 (на границе): в окно входит только второе
	c := models.Client{}
	if err := db.Where("name = ?", "Окно от даты данных").First(&c).Error; err != nil {
		t.Fatal(err)
	}
	for _, in := range []models.Income{
		{Category: "Продажи", AmountKopecks: 1_000_000, Date: routerDay(2026, time.September, 22)},
		{Category: "Продажи", AmountKopecks: 2_000_000, Date: routerDay(2026, time.September, 29)},
	} {
		in.ClientID = c.ID
		if err := db.Create(&in).Error; err != nil {
			t.Fatal(err)
		}
	}
	body, _ := getHighlights(t, db, token)
	var income *highlightTile
	for i := range body.Tiles {
		if body.Tiles[i].ID == "income_7d" {
			income = &body.Tiles[i]
		}
	}
	if income == nil || income.Value != "60"+nb+"тыс."+nb+rubSign { // 40 000 + 20 000 ₽, без 10 000 ₽ от 22.09
		t.Errorf("поступления окна: %+v", income)
	}
}

// Строка «Изъято из кассы»: появляется только при ненулевой сумме за три месяца (у демо ключа нет, это проверяет
// TestHighlights_DemoClient), считает только строки этого клиента и не ломает плитки.
func TestHighlights_WithdrawalsLine(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	other := testutil.CreateClient(t, db, "Чужой клиент", "")
	// в демо выплаты собственнику записаны прочими движениями: тест кладёт свою строку этого вида, прежние убираются
	if err := db.Where("client_id = ? AND kind = ?", client.ID, models.WithdrawalOtherMovement).Delete(&models.CashWithdrawal{}).Error; err != nil {
		t.Fatal(err)
	}
	rows := []models.CashWithdrawal{
		{ClientID: client.ID, Month: time.Date(2026, 9, 1, 0, 0, 0, 0, time.UTC), Kind: models.WithdrawalCashNotBooked, AmountKopecks: 400_000_00},
		{ClientID: client.ID, Month: time.Date(2026, 8, 1, 0, 0, 0, 0, time.UTC), Kind: models.WithdrawalCashNotBooked, AmountKopecks: 150_000_00},
		{ClientID: client.ID, Month: time.Date(2026, 9, 1, 0, 0, 0, 0, time.UTC), Kind: models.WithdrawalOtherMovement, AmountKopecks: 77_000_000_00},
		{ClientID: client.ID, Month: time.Date(2026, 5, 1, 0, 0, 0, 0, time.UTC), Kind: models.WithdrawalCashNotBooked, AmountKopecks: 88_000_000_00}, // вне окна
		{ClientID: other.ID, Month: time.Date(2026, 9, 1, 0, 0, 0, 0, time.UTC), Kind: models.WithdrawalCashNotBooked, AmountKopecks: 99_000_000_00},
	}
	if err := db.Create(&rows).Error; err != nil {
		t.Fatal(err)
	}
	_, w := getHighlights(t, db, token)
	var raw struct {
		Tiles       []highlightTile `json:"tiles"`
		Withdrawals *struct {
			Headline    string `json:"headline"`
			Explanation string `json:"explanation"`
			Target      string `json:"target"`
		} `json:"withdrawals"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &raw); err != nil {
		t.Fatal(err)
	}
	if len(raw.Tiles) != 4 {
		t.Errorf("плиток %d, ожидалось 4", len(raw.Tiles))
	}
	if raw.Withdrawals == nil {
		t.Fatalf("строки изъятий нет: %s", w.Body.String())
	}
	if want := "Изъято из кассы за 3" + nb + "месяца: 550" + nb + "тыс." + nb + rubSign; raw.Withdrawals.Headline != want {
		t.Errorf("строка %q, ожидалось %q", raw.Withdrawals.Headline, want)
	}
	if raw.Withdrawals.Target != "balance" || raw.Withdrawals.Explanation == "" {
		t.Errorf("цель или пояснение: %+v", raw.Withdrawals)
	}
}
