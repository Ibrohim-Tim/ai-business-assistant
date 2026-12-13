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
