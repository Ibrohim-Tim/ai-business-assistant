package router_test

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

type messagesReply struct {
	Screen string `json:"screen"`
	Items  []struct {
		ID         string `json:"id"`
		Key        string `json:"key"`
		Importance string `json:"importance"`
		Text       string `json:"text"`
		Link       *struct {
			Screen string `json:"screen"`
		} `json:"link"`
	} `json:"items"`
	More int `json:"more"`
}

func getMessages(t *testing.T, r http.Handler, query, token string) (int, messagesReply, string) {
	t.Helper()
	w := call(t, r, http.MethodGet, "/v1/messages"+query, "", token)
	var out messagesReply
	if w.Code == 200 {
		if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil {
			t.Fatalf("%s: %v", query, err)
		}
	}
	return w.Code, out, w.Body.String()
}

// Маршрут сообщений: строгие параметры, список вопросов налогов по профилю клиента (ставка из профиля, «Контроль» как адаптер),
// не больше трёх сообщений и «Ещё N», all=1 отдаёт все; у демо без профиля налогов 404, как у «Налогов».
func TestMessagesRoute(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)

	for _, q := range []string{"", "?screen=nope", "?screen=tax&all=2", "?screen=tax_usn&period=q2", "?screen=tax_usn&year=abc"} {
		if code, _, body := getMessages(t, r, q, token); code != 400 && (!strings.HasPrefix(q, "?screen=tax") || code != 404) {
			t.Errorf("%q: %d %s", q, code, body)
		}
	}
	if code, _, body := getMessages(t, r, "?screen=tax", token); code != 404 || !strings.Contains(body, "no_tax_profile") {
		t.Fatalf("демо без профиля: %d %s", code, body)
	}
	if err := db.Create(&models.TaxProfile{ClientID: client.ID, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 600, MinTaxBps: 200}).Error; err != nil {
		t.Fatal(err)
	}
	// с профилем плохой all отвергается так же, как у остальных экранов
	if code, _, body := getMessages(t, r, "?screen=tax&all=2", token); code != 400 {
		t.Errorf("all=2: %d %s", code, body)
	}
	code, rep, body := getMessages(t, r, "?screen=tax", token)
	if code != 200 || rep.Screen != "tax" {
		t.Fatalf("налоги: %d %s", code, body)
	}
	if len(rep.Items) != 3 || rep.More < 1 {
		t.Fatalf("ждали три сообщения и «Ещё N»: %d, more %d: %s", len(rep.Items), rep.More, body)
	}
	_, all, _ := getMessages(t, r, "?screen=tax&all=1", token)
	if len(all.Items) != len(rep.Items)+rep.More || all.More != 0 {
		t.Fatalf("all=1: %d элементов, more %d", len(all.Items), all.More)
	}
	var rate string
	for _, it := range all.Items {
		if it.ID == "tax.rate_basis" {
			rate = it.Text
		}
		if strings.Contains(it.Text, "5% и 1%") {
			t.Errorf("вписанная ставка: %q", it.Text)
		}
	}
	if !strings.Contains(rate, "Ставка 6% и минимальный налог 2%") {
		t.Errorf("ставка не из профиля: %q", rate)
	}
	// экран «Налоги» всегда считает год нарастающим итогом: период из запроса игнорируется
	if _, yearOnly, _ := getMessages(t, r, "?screen=tax&period=q1&all=1", token); len(yearOnly.Items) == 0 || !strings.HasSuffix(yearOnly.Items[0].Key, "|year") {
		t.Errorf("«Налоги» с периодом в запросе: %+v", yearOnly.Items)
	}
	// год в запросе нужен только «Расчёту УСН»: у «Налогов» плохой год не проверяется
	if code, _, _ := getMessages(t, r, "?screen=tax&year=abc", token); code != 200 {
		t.Errorf("год у «Налогов» не читается: %d", code)
	}
	// «Расчёт УСН» за период: те же сообщения по периоду, ключ несёт период
	_, usn, _ := getMessages(t, r, "?screen=tax_usn&period=q1&all=1", token)
	if len(usn.Items) == 0 || !strings.HasSuffix(usn.Items[0].Key, "|q1") {
		t.Errorf("период в ключе: %+v", usn.Items)
	}
	// «Контроль» и «Расходы» на демо отвечают без ошибок; пустой результат — пустой список, не null
	for _, q := range []string{"?screen=control", "?screen=expenses", "?screen=money", "?screen=overview"} {
		code, rep, body := getMessages(t, r, q, token)
		if code != 200 || rep.Items == nil {
			t.Errorf("%s: %d %s", q, code, body)
		}
	}
	if w := call(t, r, http.MethodGet, "/v1/messages?screen=control", "", token); w.Header().Get("Cache-Control") != "no-store" {
		t.Error("ответ без no-store")
	}
}

// Баннер «расходов без категории» из реестра и из отчёта «Расходы» совпадают: сообщение есть ровно тогда, когда отчёт отдаёт плашку,
// и процент в тексте тот же.
func TestMessagesExpensesBannerMatchesTheReport(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)

	type overview struct {
		Uncategorized *struct {
			ShareBps int `json:"share_bps"`
		} `json:"uncategorized"`
		AsOf *string `json:"as_of"`
	}
	check := func(label string) (shown bool, text string) {
		w := call(t, r, http.MethodGet, "/v1/reports/expenses/overview?range=all", "", token)
		var o overview
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &o) != nil {
			t.Fatalf("%s: отчёт %d %s", label, w.Code, w.Body.String())
		}
		code, rep, body := getMessages(t, r, "?screen=expenses&range=all", token)
		if code != 200 {
			t.Fatalf("%s: сообщения %d %s", label, code, body)
		}
		if (o.Uncategorized != nil) != (len(rep.Items) == 1) {
			t.Fatalf("%s: плашка отчёта %v, сообщений %d", label, o.Uncategorized != nil, len(rep.Items))
		}
		if o.Uncategorized == nil {
			return false, ""
		}
		return true, rep.Items[0].Text
	}
	shown, _ := check("демо")
	if shown {
		t.Fatal("в демо платежей без категории быть не должно")
	}
	var last models.Expense
	if err := db.Where("client_id = ?", client.ID).Order("date DESC").First(&last).Error; err != nil {
		t.Fatal(err)
	}
	var total int64
	if err := db.Model(&models.Expense{}).Where("client_id = ?", client.ID).Select("COALESCE(SUM(amount_kopecks), 0)").Scan(&total).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Expense{ClientID: client.ID, Date: last.Date, Category: models.ExpenseNeedsReview, AmountKopecks: total / 5, Counterparty: "Тестовый поставщик"}).Error; err != nil {
		t.Fatal(err)
	}
	shown, text := check("после платежа без категории")
	if !shown || !strings.HasSuffix(text, "% расходов без категории") {
		t.Fatalf("плашка и сообщение: %v %q", shown, text)
	}
}
