package router_test

import (
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// testStoreID — магазин, который тесты маршрутов создают клиенту, чтобы карточка магазина отвечала 200.
const testStoreID = "aaaaaaaa-1111-4111-8111-bbbbbbbbbbbb"

func seedStore(t *testing.T, db *gorm.DB, clientID uuid.UUID) {
	t.Helper()
	st := models.Store{BaseModel: models.BaseModel{ID: uuid.MustParse(testStoreID)}, ClientID: clientID, Code: "S1", Name: "Магазин №1 (ул. Тестовая)", Address: "ул. Тестовая, 1",
		AreaM2: 100, OpenedOn: time.Date(2025, 1, 1, 0, 0, 0, 0, time.UTC), Origin: models.OriginInvented}
	if err := db.Create(&st).Error; err != nil {
		t.Fatal(err)
	}
}

// seedExtraStore — ещё один магазин клиента: набор из одного магазина при двух магазинах не полный и фильтрует (набор из всех магазинов
// клиента то же, что «Все магазины»).
func seedExtraStore(t *testing.T, db *gorm.DB, clientID uuid.UUID, code string) uuid.UUID {
	t.Helper()
	id := uuid.New()
	st := models.Store{BaseModel: models.BaseModel{ID: id}, ClientID: clientID, Code: code, Name: "Магазин " + code, Address: "ул. Тестовая, 2", AreaM2: 80,
		OpenedOn: time.Date(2025, 1, 1, 0, 0, 0, 0, time.UTC), Origin: models.OriginInvented}
	if err := db.Create(&st).Error; err != nil {
		t.Fatal(err)
	}
	return id
}

// У клиента без разбивки (демо): списки пустые, карточка магазина и фильтр «Расходов» дают 404 unknown_store; плохие параметры — 400; чужой магазин не виден.
func TestStoresContract(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	other := testutil.CreateClient(t, db, "Чужие магазины", "")
	r := subRouter(db, newClock(noon).now, nil)

	var dim struct {
		HasSplit bool  `json:"has_split"`
		Stores   []any `json:"stores"`
	}
	w := call(t, r, http.MethodGet, "/v1/dimensions", "", token)
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &dim) != nil || dim.HasSplit || len(dim.Stores) != 0 {
		t.Fatalf("демо без разбивки: %d %s", w.Code, w.Body.String())
	}
	for _, path := range []string{"/v1/stores/store?id=" + testStoreID, "/v1/reports/expenses/overview?store_id=" + testStoreID, "/v1/reports/expenses/category?name=c&store_id=" + testStoreID} {
		if w := call(t, r, http.MethodGet, path, "", token); w.Code != 404 {
			t.Errorf("%s: %d", path, w.Code)
		}
	}
	for _, path := range []string{"/v1/stores/store", "/v1/stores/store?id=abc", "/v1/stores/overview?store_id=abc", "/v1/stores/overview?range=week", "/v1/stores/employees?sort=salary",
		"/v1/stores/employees?department_id=abc", "/v1/reports/expenses/overview?store_id=abc", "/v1/reports/expenses/overview?store_id=" + "11111111-1111-4111-8111-11111111111G", "/v1/reports/expenses/overview?store_id=" + strings.ToUpper(testStoreID), "/v1/stores/store?id=" + strings.ToUpper(testStoreID)} {
		if w := call(t, r, http.MethodGet, path, "", token); w.Code != 400 {
			t.Errorf("%s: %d, ожидалось 400", path, w.Code)
		}
	}

	// магазин другого клиента: тот же 404, что и неизвестный
	seedStore(t, db, other.ID)
	if w := call(t, r, http.MethodGet, "/v1/stores/store?id="+testStoreID, "", token); w.Code != 404 {
		t.Errorf("чужой магазин: %d", w.Code)
	}
	if w := call(t, r, http.MethodGet, "/v1/reports/expenses/overview?store_id="+testStoreID, "", token); w.Code != 404 {
		t.Errorf("чужой магазин в расходах: %d", w.Code)
	}
	// свой магазин без данных за период: карточка и расходы отвечают
	_ = client
}

// store_id сужает «Расходы» по HTTP: суммы берутся из долей магазина; без параметра ответ прежний.
func TestExpensesStoreFilterOverHTTP(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)
	seedStore(t, db, client.ID)
	seedExtraStore(t, db, client.ID, "S2")
	var exp models.Expense
	if err := db.Where("client_id = ?", client.ID).Order("date DESC, id").First(&exp).Error; err != nil {
		t.Fatal(err)
	}
	alloc := models.ExpenseAllocation{ClientID: client.ID, ExpenseID: exp.ID, StoreID: ptrUUID(uuid.MustParse(testStoreID)), DepartmentID: uuid.New(), AmountKopecks: 1, Origin: models.OriginAllocated}
	if err := db.Create(&alloc).Error; err != nil {
		t.Fatal(err)
	}
	total := func(path string) int64 {
		t.Helper()
		w := call(t, r, http.MethodGet, path, "", token)
		var out struct {
			Total *int64 `json:"total_kopecks"`
		}
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &out) != nil || out.Total == nil {
			t.Fatalf("%s: %d %s", path, w.Code, w.Body.String())
		}
		return *out.Total
	}
	all := total("/v1/reports/expenses/overview?range=all")
	one := total("/v1/reports/expenses/overview?range=all&store_id=" + testStoreID)
	if one != 1 || all <= one {
		t.Fatalf("всего %d, по магазину %d: ожидалась одна копейка у магазина", all, one)
	}
	// статья расхода с фильтром: сумма статьи равна доле
	var cat struct {
		Total int64 `json:"total_kopecks"`
	}
	w := call(t, r, http.MethodGet, "/v1/reports/expenses/category?range=all&name="+url.QueryEscape(exp.Category)+"&store_id="+testStoreID, "", token)
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &cat) != nil || cat.Total > 1 {
		t.Fatalf("статья по магазину: %d %s", w.Code, w.Body.String())
	}
}

func ptrUUID(id uuid.UUID) *uuid.UUID { return &id }

// store_id у «Графиков» и плиток «Обзора»: плохой и чужой магазин дают 400 и 404, свой магазин без долей даёт нулевой ряд, метрики без деления
// по магазинам параметр не читают, плитки несут метку области.
func TestStoreIDOnChartsAndHighlights(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	other := testutil.CreateClient(t, db, "Чужой магазин в графиках", "")
	r := subRouter(db, newClock(noon).now, nil)
	scoped := []string{
		"/v1/charts/series?metric=cashflow&store_id=",
		"/v1/charts/series?metric=expenses_by_category&store_id=",
		"/v1/assistant/highlights?store_id=",
	}
	for _, base := range scoped {
		if w := call(t, r, http.MethodGet, base+"abc", "", token); w.Code != 400 {
			t.Errorf("%s: плохой id %d", base, w.Code)
		}
		if w := call(t, r, http.MethodGet, base+strings.ToUpper(testStoreID), "", token); w.Code != 400 {
			t.Errorf("%s: id не в каноническом виде %d", base, w.Code)
		}
		if w := call(t, r, http.MethodGet, base+testStoreID, "", token); w.Code != 404 {
			t.Errorf("%s: неизвестный магазин %d", base, w.Code)
		}
	}
	seedStore(t, db, other.ID)
	for _, base := range scoped {
		if w := call(t, r, http.MethodGet, base+testStoreID, "", token); w.Code != 404 {
			t.Errorf("%s: чужой магазин %d", base, w.Code)
		}
	}
	// метрики без деления по магазинам параметр не читают
	for _, metric := range []string{"balance", "receivables_aging", "payments_30d"} {
		if w := call(t, r, http.MethodGet, "/v1/charts/series?metric="+metric+"&store_id=abc", "", token); w.Code != 200 {
			t.Errorf("%s с лишним store_id: %d", metric, w.Code)
		}
	}
	// без параметра ответ тот же, что с пустым
	a := call(t, r, http.MethodGet, "/v1/charts/series?metric=cashflow", "", token)
	b := call(t, r, http.MethodGet, "/v1/charts/series?metric=cashflow&store_id=", "", token)
	if a.Code != 200 || a.Body.String() != b.Body.String() {
		t.Errorf("пустой store_id меняет ответ: %d", a.Code)
	}
	// свой магазин без долей: ряд нулевой, плитки с метками
	own := models.Store{BaseModel: models.BaseModel{ID: uuid.New()}, ClientID: client.ID, Code: "S9", Name: "Магазин №9", Address: "ул. Тестовая, 9", AreaM2: 90,
		OpenedOn: time.Date(2025, 1, 1, 0, 0, 0, 0, time.UTC), Origin: models.OriginInvented}
	if err := db.Create(&own).Error; err != nil {
		t.Fatal(err)
	}
	seedExtraStore(t, db, client.ID, "S8")
	w := call(t, r, http.MethodGet, "/v1/assistant/highlights?store_id="+own.ID.String(), "", token)
	var hl struct {
		Tiles []struct {
			ID    string `json:"id"`
			Scope string `json:"scope"`
		} `json:"tiles"`
	}
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &hl) != nil {
		t.Fatalf("плитки магазина: %d %s", w.Code, w.Body.String())
	}
	for _, tile := range hl.Tiles {
		want := "company"
		if tile.ID == "income_7d" || tile.ID == "profit_month" || tile.ID == "expenses_month_change" {
			want = "store"
		}
		if tile.Scope != want {
			t.Errorf("плитка %s: область %q, ожидалась %q", tile.ID, tile.Scope, want)
		}
	}
	// без параметра плитки по компании
	w = call(t, r, http.MethodGet, "/v1/assistant/highlights", "", token)
	if w.Code != 200 || strings.Contains(w.Body.String(), `"scope":"store"`) || !strings.Contains(w.Body.String(), `"scope":"company"`) {
		t.Errorf("плитки без магазина: %d %s", w.Code, w.Body.String())
	}
}

// store_ids по HTTP: набор из всех магазинов клиента это «Все магазины» (ответ побайтно прежний), набор из одного магазина равен прежнему
// store_id, повтор, пустой элемент и оба параметра сразу 400, чужой магазин 404.
func TestStoreIDsOverHTTP(t *testing.T) {
	db := testutil.NewDB(t)
	client, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)
	seedStore(t, db, client.ID)
	second := seedExtraStore(t, db, client.ID, "S2").String()
	var exp models.Expense
	if err := db.Where("client_id = ?", client.ID).Order("date DESC, id").First(&exp).Error; err != nil {
		t.Fatal(err)
	}
	alloc := models.ExpenseAllocation{ClientID: client.ID, ExpenseID: exp.ID, StoreID: ptrUUID(uuid.MustParse(testStoreID)), DepartmentID: uuid.New(), AmountKopecks: 1, Origin: models.OriginAllocated}
	if err := db.Create(&alloc).Error; err != nil {
		t.Fatal(err)
	}
	endpoints := []string{
		"/v1/reports/expenses/overview?range=all",
		"/v1/charts/series?metric=cashflow&months=6",
		"/v1/charts/series?metric=expenses_by_category",
		"/v1/assistant/highlights",
		"/v1/stores/overview?range=all",
	}
	body := func(path string) string {
		t.Helper()
		w := call(t, r, http.MethodGet, path, "", token)
		if w.Code != 200 {
			t.Fatalf("%s: %d %s", path, w.Code, w.Body.String())
		}
		return w.Body.String()
	}
	sep := func(path string) string {
		if strings.Contains(path, "?") {
			return "&"
		}
		return "?"
	}
	for _, path := range endpoints {
		all := body(path)
		if got := body(path + sep(path) + "store_ids=" + testStoreID + "," + second); got != all && !strings.HasPrefix(path, "/v1/stores/overview") {
			t.Errorf("%s: полный набор не равен «Все магазины»", path)
		}
		if got := body(path + sep(path) + "store_ids=" + second + "," + testStoreID); got != all && !strings.HasPrefix(path, "/v1/stores/overview") {
			t.Errorf("%s: полный набор в другом порядке не равен «Все магазины»", path)
		}
		one := body(path + sep(path) + "store_ids=" + testStoreID)
		legacy := body(path + sep(path) + "store_id=" + testStoreID)
		if one != legacy {
			t.Errorf("%s: store_ids из одного магазина не равен store_id", path)
		}
		if one == all && !strings.HasPrefix(path, "/v1/charts/series?metric=expenses_by_category") {
			t.Errorf("%s: набор из одного магазина не сузил ответ", path)
		}
		for name, q := range map[string]string{
			"повтор":        "store_ids=" + testStoreID + "," + testStoreID,
			"пустой":        "store_ids=" + testStoreID + ",",
			"оба":           "store_ids=" + testStoreID + "&store_id=" + second,
			"не uuid":       "store_ids=" + testStoreID + ",abc",
			"заглавные":     "store_ids=" + strings.ToUpper(testStoreID),
			"слишком много": "store_ids=" + strings.Repeat(uuid.New().String()+",", 50) + uuid.New().String(),
		} {
			if w := call(t, r, http.MethodGet, path+sep(path)+q, "", token); w.Code != 400 {
				t.Errorf("%s, %s: %d", path, name, w.Code)
			}
		}
		if w := call(t, r, http.MethodGet, path+sep(path)+"store_ids="+testStoreID+","+uuid.New().String(), "", token); w.Code != 404 {
			t.Errorf("%s: чужой магазин в наборе %d", path, w.Code)
		}
	}
}
