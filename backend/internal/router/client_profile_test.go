package router_test

import (
	"bytes"
	"encoding/json"
	"log"
	"net/http"
	"strings"
	"testing"

	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/demoenrich"
	"assistant-backend/internal/testutil"
)

func ptrStr(s string) *string { return &s }

type meProfile struct {
	TaxProfile    map[string]any `json:"tax_profile"`
	ClientProfile map[string]any `json:"client_profile"`
}

func getMe(t *testing.T, r http.Handler, token string) meProfile {
	t.Helper()
	w := call(t, r, http.MethodGet, "/v1/me", "", token)
	var out meProfile
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &out) != nil {
		t.Fatalf("/me: %d %s", w.Code, w.Body.String())
	}
	return out
}

var taxPaths = []string{"/v1/tax/overview", "/v1/tax/usn?period=year", "/v1/tax/calendar"}

// Профиль клиента приходит в /me; у клиента без профиля там null, у посева демо он есть.
func TestClientProfileInMe(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)

	if cp := getMe(t, r, token).ClientProfile; cp == nil || cp["tax_regime"] != "usn_income_expense" || cp["business_kind"] != "" {
		t.Fatalf("до задания профиля: в /me режим из налогового профиля, остальное не задано: %v", cp)
	}
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	cp := getMe(t, r, token).ClientProfile
	if cp["business_kind"] != "mixed" || cp["tax_regime"] != "usn_income_expense" || cp["accounting_method"] != "cash" || cp["vat_payer"] != false {
		t.Fatalf("профиль демо после посева: %v", cp)
	}
	if _, err := clientprofile.Set(db, client.ID, clientprofile.Change{VAT: &clientprofile.VATChange{Unknown: true}}); err != nil {
		t.Fatal(err)
	}
	if cp := getMe(t, r, token).ClientProfile; cp["vat_payer"] != nil {
		t.Errorf("НДС неизвестен: ждали null, получили %v", cp["vat_payer"])
	}
}

// Неподдерживаемый режим: /me не отдаёт tax_profile (приложение блок не показывает), маршруты налогов и сообщения «Налоги» отвечают 422
// tax_regime_unsupported без цифр, остальные отчёты работают. Поддерживаемый режим снова даёт налоги.
func TestUnsupportedTaxRegimeHidesTaxes(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)

	for _, regime := range []string{"usn_income", "osno", "patent", "npd"} {
		if _, err := clientprofile.Set(db, client.ID, clientprofile.Change{TaxRegime: ptrStr(regime)}); err != nil {
			t.Fatal(err)
		}
		me := getMe(t, r, token)
		if me.TaxProfile != nil {
			t.Errorf("%s: /me отдаёт tax_profile %v", regime, me.TaxProfile)
		}
		if me.ClientProfile["tax_regime"] != regime {
			t.Errorf("%s: client_profile.tax_regime = %v", regime, me.ClientProfile["tax_regime"])
		}
		for _, path := range append(taxPaths, "/v1/messages?screen=tax", "/v1/messages?screen=tax_usn") {
			w := call(t, r, http.MethodGet, path, "", token)
			if w.Code != 422 || !strings.Contains(w.Body.String(), `"tax_regime_unsupported"`) || strings.Contains(w.Body.String(), "kopecks") {
				t.Errorf("%s %s: %d %s", regime, path, w.Code, w.Body.String())
			}
			if w.Header().Get("Cache-Control") != "no-store" {
				t.Errorf("%s %s: нет no-store", regime, path)
			}
		}
		// остальное работает
		for _, path := range []string{"/v1/reports/balance", "/v1/reports/profit", "/v1/reports/deadlines"} {
			if w := call(t, r, http.MethodGet, path, "", token); w.Code != 200 {
				t.Errorf("%s %s: %d", regime, path, w.Code)
			}
		}
	}

	if _, err := clientprofile.Set(db, client.ID, clientprofile.Change{TaxRegime: ptrStr("usn_income_expense")}); err != nil {
		t.Fatal(err)
	}
	if getMe(t, r, token).TaxProfile == nil {
		t.Error("режим вернули, а tax_profile нет")
	}
	for _, path := range taxPaths {
		if w := call(t, r, http.MethodGet, path, "", token); w.Code != 200 {
			t.Errorf("%s после возврата режима: %d", path, w.Code)
		}
	}
}

// Вид бизнеса без магазинов гасит разбивку: справочник пуст, «Магазины» и «Сотрудники» без разбивки, карточка и набор магазинов 404; смешанный
// и розница, как до профиля, магазины показывают.
func TestStoresFollowTheBusinessKind(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	r := subRouter(db, newClock(noon).now, nil)

	var dim struct {
		HasSplit bool `json:"has_split"`
		Stores   []struct {
			ID string `json:"id"`
		} `json:"stores"`
		Employees []any `json:"employees"`
	}
	getDim := func() {
		t.Helper()
		dim.Stores, dim.Employees = nil, nil
		w := call(t, r, http.MethodGet, "/v1/dimensions", "", token)
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &dim) != nil {
			t.Fatalf("/dimensions: %d %s", w.Code, w.Body.String())
		}
	}
	getDim()
	if !dim.HasSplit || len(dim.Stores) != 4 {
		t.Fatalf("демо со смешанным видом: %+v", dim)
	}
	firstStore := dim.Stores[0].ID
	storeQuery := "/v1/reports/expenses/overview?range=all&store_id=" + firstStore
	if w := call(t, r, http.MethodGet, storeQuery, "", token); w.Code != 200 {
		t.Fatalf("фильтр магазина у смешанного: %d", w.Code)
	}

	for _, kind := range []string{"services", "marketplace"} {
		if _, err := clientprofile.Set(db, client.ID, clientprofile.Change{BusinessKind: ptrStr(kind)}); err != nil {
			t.Fatal(err)
		}
		getDim()
		if dim.HasSplit || len(dim.Stores) != 0 || len(dim.Employees) != 0 {
			t.Errorf("%s: справочник не пуст: %+v", kind, dim)
		}
		var ov struct {
			HasSplit bool  `json:"has_split"`
			Stores   []any `json:"stores"`
			Message  string
		}
		w := call(t, r, http.MethodGet, "/v1/stores/overview?range=all", "", token)
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &ov) != nil || ov.HasSplit || len(ov.Stores) != 0 {
			t.Errorf("%s: обзор магазинов: %d %s", kind, w.Code, w.Body.String())
		}
		var emp struct {
			HasSplit bool `json:"has_split"`
		}
		w = call(t, r, http.MethodGet, "/v1/stores/employees", "", token)
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &emp) != nil || emp.HasSplit {
			t.Errorf("%s: сотрудники: %d %s", kind, w.Code, w.Body.String())
		}
		if w := call(t, r, http.MethodGet, "/v1/stores/store?id="+firstStore+"&range=all", "", token); w.Code != 404 {
			t.Errorf("%s: карточка магазина: %d", kind, w.Code)
		}
		if w := call(t, r, http.MethodGet, storeQuery, "", token); w.Code != 404 || !strings.Contains(w.Body.String(), "unknown_store") {
			t.Errorf("%s: фильтр магазина: %d %s", kind, w.Code, w.Body.String())
		}
		// отчёты по компании остаются
		if w := call(t, r, http.MethodGet, "/v1/reports/expenses/overview?range=all", "", token); w.Code != 200 {
			t.Errorf("%s: расходы компании: %d", kind, w.Code)
		}
	}

	for _, kind := range []string{"retail", "wholesale", "catering", "mixed"} {
		if _, err := clientprofile.Set(db, client.ID, clientprofile.Change{BusinessKind: ptrStr(kind)}); err != nil {
			t.Fatal(err)
		}
		getDim()
		if !dim.HasSplit || len(dim.Stores) != 4 {
			t.Errorf("%s: магазины пропали: %+v", kind, dim)
		}
		if w := call(t, r, http.MethodGet, storeQuery, "", token); w.Code != 200 {
			t.Errorf("%s: фильтр магазина: %d", kind, w.Code)
		}
	}
}

// У клиента без профиля и без налогового профиля /me, налоги и магазины отвечают как раньше, а журнал базы не получает «record not found».
func TestNoProfileRowsLeaveTheDatabaseLogQuiet(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	if err := db.Exec("DELETE FROM tax_profiles").Error; err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	qdb := db.Session(&gorm.Session{Logger: logger.New(log.New(&buf, "", 0), logger.Config{LogLevel: logger.Error})})
	r := subRouter(qdb, newClock(noon).now, nil)

	me := getMe(t, r, token)
	if me.TaxProfile != nil || me.ClientProfile != nil {
		t.Errorf("/me без профилей: %+v", me)
	}
	if w := call(t, r, http.MethodGet, "/v1/tax/overview", "", token); w.Code != 404 || !strings.Contains(w.Body.String(), "no_tax_profile") {
		t.Errorf("налоги без профиля: %d %s", w.Code, w.Body.String())
	}
	if w := call(t, r, http.MethodGet, "/v1/dimensions", "", token); w.Code != 200 {
		t.Errorf("dimensions: %d", w.Code)
	}
	if strings.Contains(buf.String(), "record not found") {
		t.Errorf("в журнале базы «record not found»:\n%s", buf.String())
	}
}
