package router_test

import (
	"database/sql"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func ptrInt(v int) *int { return &v }

// «Доходы» с ставкой из профиля: /me отдаёт режим и ставку, экраны «Налоги» отвечают 200 с режимом в расчёте; смена «с даты» вступает в силу в
// день даты данных клиента, а не раньше; неподдерживаемый режим с даты скрывает блок.
func TestTaxProfileHistoryThroughTheAPI(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)

	var last sql.NullTime
	if err := db.Model(&models.BalanceSnapshot{}).Where("client_id = ?", client.ID).Select("MAX(date)").Scan(&last).Error; err != nil || !last.Valid {
		t.Fatalf("дата данных: %v", err)
	}
	asOf := time.Date(last.Time.Year(), last.Time.Month(), last.Time.Day(), 0, 0, 0, 0, time.UTC)

	if _, err := clientprofile.Set(db, client.ID, clientprofile.Change{TaxRegime: ptrStr(models.TaxRegimeUSNIncome), RateBps: ptrInt(150)}); err != nil {
		t.Fatal(err)
	}
	me := getMe(t, r, token)
	if me.TaxProfile["regime"] != "usn_income" || me.TaxProfile["rate_bps"] != float64(150) || me.TaxProfile["min_tax_bps"] != float64(0) {
		t.Fatalf("/me «доходы»: %v", me.TaxProfile)
	}
	for _, path := range taxPaths {
		if w := call(t, r, http.MethodGet, path, "", token); w.Code != 200 {
			t.Errorf("%s: %d %s", path, w.Code, w.Body.String())
		}
	}
	w := call(t, r, http.MethodGet, "/v1/tax/usn?period=year", "", token)
	var usn map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &usn); err != nil || usn["regime"] != "usn_income" || usn["rate_bps"] != float64(150) || usn["min_tax_bps"] != float64(0) {
		t.Errorf("расчёт: %s", w.Body.String())
	}

	// период со следующего дня после даты данных ещё не действует, со дня данных действует
	if err := clientprofile.SetPeriod(db, client.ID, clientprofile.PeriodChange{From: asOf.AddDate(0, 0, 1), Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 1500, MinTaxBps: 100}); err != nil {
		t.Fatal(err)
	}
	if me := getMe(t, r, token); me.TaxProfile["regime"] != "usn_income" || me.ClientProfile["tax_regime"] != "usn_income" {
		t.Errorf("будущий период уже действует: %v %v", me.TaxProfile, me.ClientProfile)
	}
	if err := clientprofile.RemovePeriod(db, client.ID, asOf.AddDate(0, 0, 1)); err != nil {
		t.Fatal(err)
	}
	if err := clientprofile.SetPeriod(db, client.ID, clientprofile.PeriodChange{From: asOf, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 1500, MinTaxBps: 100, VAT: &clientprofile.VATChange{Payer: true}}); err != nil {
		t.Fatal(err)
	}
	me = getMe(t, r, token)
	if me.TaxProfile["regime"] != "usn_income_expense" || me.TaxProfile["rate_bps"] != float64(1500) || me.TaxProfile["min_tax_bps"] != float64(100) {
		t.Errorf("период со дня данных не действует: %v", me.TaxProfile)
	}
	if me.ClientProfile["tax_regime"] != "usn_income_expense" || me.ClientProfile["vat_payer"] != true {
		t.Errorf("client_profile на дату: %v", me.ClientProfile)
	}

	// ОСНО с даты данных: блок скрыт и в /me, и в маршрутах
	if err := clientprofile.SetPeriod(db, client.ID, clientprofile.PeriodChange{From: asOf, Regime: models.TaxRegimeOSNO}); err != nil {
		t.Fatal(err)
	}
	if me := getMe(t, r, token); me.TaxProfile != nil {
		t.Errorf("ОСНО: /me отдаёт tax_profile %v", me.TaxProfile)
	}
	for _, path := range taxPaths {
		if w := call(t, r, http.MethodGet, path, "", token); w.Code != 422 || !strings.Contains(w.Body.String(), `"tax_regime_unsupported"`) || strings.Contains(w.Body.String(), "kopecks") {
			t.Errorf("%s: %d %s", path, w.Code, w.Body.String())
		}
	}
}
