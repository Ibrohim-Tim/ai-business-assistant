package models_test

import (
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func srcDay(m time.Month, d int) time.Time { return time.Date(2026, m, d, 0, 0, 0, 0, time.UTC) }

func srcStore(t *testing.T, db *gorm.DB, c models.Client, code string) models.Store {
	t.Helper()
	s := models.Store{ClientID: c.ID, Code: code, Name: "Магазин " + code, OpenedOn: srcDay(1, 1), Origin: models.OriginSource}
	if err := db.Create(&s).Error; err != nil {
		t.Fatal(err)
	}
	return s
}

func newSource(c models.Client, s models.Store, sha string) models.DataSource {
	return models.DataSource{ClientID: c.ID, StoreID: s.ID, Role: models.SourceRoleSales, Kind: models.SourceKindItem, Layout: "A",
		FirstDay: srcDay(3, 1), LastDay: srcDay(3, 31), SHA256: sha, Lines: 120, Days: 31, Status: models.SourceStatusLoaded}
}

func sha(c byte) string { return strings.Repeat(string(c), 64) }

func count(t *testing.T, db *gorm.DB, model any, where string, args ...any) int64 {
	t.Helper()
	var n int64
	if err := db.Model(model).Where(where, args...).Count(&n).Error; err != nil {
		t.Fatal(err)
	}
	return n
}

// Ограничения источника: роль, вид, раскладка, период, отпечаток, счётчики и состояние. Каждое проверяется поведением на границе.
func TestDataSourceConstraints(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	s := srcStore(t, db, c, "S1")

	ok := newSource(c, s, sha('a'))
	if err := db.Create(&ok).Error; err != nil {
		t.Fatalf("корректный источник: %v", err)
	}
	cases := []struct {
		name string
		mut  func(*models.DataSource)
	}{
		{"роль", func(d *models.DataSource) { d.Role = "ledger" }},
		{"вид", func(d *models.DataSource) { d.Kind = "week" }},
		{"раскладка", func(d *models.DataSource) { d.Layout = "C" }},
		{"период наоборот", func(d *models.DataSource) { d.LastDay = d.FirstDay.AddDate(0, 0, -1) }},
		{"отпечаток короче", func(d *models.DataSource) { d.SHA256 = sha('b')[:63] }},
		{"отпечаток длиннее", func(d *models.DataSource) { d.SHA256 = sha('b') + "b" }},
		{"нет строк", func(d *models.DataSource) { d.Lines = 0 }},
		{"нет дней", func(d *models.DataSource) { d.Days = 0 }},
		{"состояние", func(d *models.DataSource) { d.Status = "deleted" }},
	}
	for i, tc := range cases {
		d := newSource(c, s, sha(byte('c'+i)))
		tc.mut(&d)
		if err := db.Create(&d).Error; err == nil {
			t.Errorf("%s: запись принята", tc.name)
		} else if code := pgCode(err); code != pgCheck && code != pgTooLong {
			t.Errorf("%s: код %q: %v", tc.name, code, err)
		}
	}
	// границы допустимого
	edge := newSource(c, s, sha('x'))
	edge.LastDay, edge.Lines, edge.Days, edge.Kind, edge.Layout, edge.Status = edge.FirstDay, 1, 1, models.SourceKindDay, "B", models.SourceStatusSuperseded
	if err := db.Create(&edge).Error; err != nil {
		t.Errorf("границы допустимого (период в один день, одна строка, вид day, раскладка B, superseded): %v", err)
	}
}

// Один отпечаток у одного магазина один раз; у другого магазина и у другого клиента тот же файл допустим.
func TestDataSourceFingerprintIsUniquePerStore(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	other := testutil.CreateClient(t, db, "Другой", "")
	s1, s2, o1 := srcStore(t, db, c, "S1"), srcStore(t, db, c, "S2"), srcStore(t, db, other, "S1")
	first := newSource(c, s1, sha('a'))
	if err := db.Create(&first).Error; err != nil {
		t.Fatal(err)
	}
	dup := newSource(c, s1, sha('a'))
	wantCode(t, db.Create(&dup).Error, pgUnique)
	next := newSource(c, s1, sha('z')) // другой файл того же магазина (дозагрузка, замена) допустим
	if err := db.Create(&next).Error; err != nil {
		t.Errorf("другой файл того же магазина: %v", err)
	}
	for _, d := range []models.DataSource{newSource(c, s2, sha('a')), newSource(other, o1, sha('a'))} {
		d := d
		if err := db.Create(&d).Error; err != nil {
			t.Errorf("тот же файл у другого магазина: %v", err)
		}
	}
}

func TestDataSourceRequiresExistingClientAndStore(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	s := srcStore(t, db, c, "S1")
	ghostClient := newSource(c, s, sha('a'))
	ghostClient.ClientID = uuid.New()
	wantCode(t, db.Create(&ghostClient).Error, pgForeign)
	ghostStore := newSource(c, s, sha('b'))
	ghostStore.StoreID = uuid.New()
	wantCode(t, db.Create(&ghostStore).Error, pgForeign)
}

func TestSalesDailyConstraints(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	s := srcStore(t, db, c, "S1")
	src := newSource(c, s, sha('a'))
	if err := db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}
	row := func(day time.Time) models.SalesDaily {
		return models.SalesDaily{ClientID: c.ID, StoreID: s.ID, SourceID: src.ID, Day: day, RevenueKopecks: -500, CostKopecks: 0, QtyMilli: -1000, Lines: 1}
	}
	r1 := row(srcDay(3, 1))
	if err := db.Create(&r1).Error; err != nil {
		t.Fatalf("день с отрицательной выручкой (возврат больше продаж) допустим: %v", err)
	}
	dup := row(srcDay(3, 1))
	wantCode(t, db.Create(&dup).Error, pgUnique)
	zero := row(srcDay(3, 2))
	zero.Lines = 0
	wantCode(t, db.Create(&zero).Error, pgCheck)
	noSrc := row(srcDay(3, 3))
	noSrc.SourceID = uuid.New()
	wantCode(t, db.Create(&noSrc).Error, pgForeign)
	noStore := row(srcDay(3, 4))
	noStore.StoreID = uuid.New()
	wantCode(t, db.Create(&noStore).Error, pgForeign)
}

// Удаление источника убирает его дни и строки маржи, соседний источник остаётся; удаление магазина и клиента убирает всё своё.
func TestSourceCascades(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	other := testutil.CreateClient(t, db, "Другой", "")
	s1, s2, o1 := srcStore(t, db, c, "S1"), srcStore(t, db, c, "S2"), srcStore(t, db, other, "S1")
	fill := func(cl models.Client, st models.Store, ch byte) models.DataSource {
		src := newSource(cl, st, sha(ch))
		if err := db.Create(&src).Error; err != nil {
			t.Fatal(err)
		}
		sd := models.SalesDaily{ClientID: cl.ID, StoreID: st.ID, SourceID: src.ID, Day: srcDay(3, 1), RevenueKopecks: 100, Lines: 1}
		md := models.StoreMarginDay{ClientID: cl.ID, StoreID: st.ID, Date: srcDay(3, 1), Lines: 1, Origin: "source", SourceID: &src.ID}
		if err := db.Create(&sd).Error; err != nil {
			t.Fatal(err)
		}
		if err := db.Create(&md).Error; err != nil {
			t.Fatal(err)
		}
		return src
	}
	a, _, _ := fill(c, s1, 'a'), fill(c, s2, 'b'), fill(other, o1, 'c')
	demo := models.StoreMarginDay{ClientID: c.ID, StoreID: s1.ID, Date: srcDay(3, 2), Lines: 1, Origin: "invented"}
	if err := db.Create(&demo).Error; err != nil {
		t.Fatalf("строка маржи без источника (демо): %v", err)
	}

	if err := db.Exec("DELETE FROM data_sources WHERE id = ?", a.ID).Error; err != nil {
		t.Fatal(err)
	}
	if n := count(t, db, &models.SalesDaily{}, "source_id = ?", a.ID); n != 0 {
		t.Errorf("дни удалённого источника остались: %d", n)
	}
	if n := count(t, db, &models.StoreMarginDay{}, "source_id = ?", a.ID); n != 0 {
		t.Errorf("строки маржи удалённого источника остались: %d", n)
	}
	if n := count(t, db, &models.StoreMarginDay{}, "store_id = ? AND source_id IS NULL", s1.ID); n != 1 {
		t.Errorf("строка маржи демо (без источника) должна остаться: %d", n)
	}
	if n := count(t, db, &models.SalesDaily{}, "client_id = ?", c.ID); n != 1 {
		t.Errorf("дни соседнего магазина: %d, ожидался 1", n)
	}

	if err := db.Exec("DELETE FROM stores WHERE id = ?", s2.ID).Error; err != nil {
		t.Fatal(err)
	}
	if n := count(t, db, &models.DataSource{}, "store_id = ?", s2.ID) + count(t, db, &models.SalesDaily{}, "store_id = ?", s2.ID); n != 0 {
		t.Errorf("после удаления магазина остались источники и дни: %d", n)
	}

	if err := db.Exec("DELETE FROM clients WHERE id = ?", c.ID).Error; err != nil {
		t.Fatal(err)
	}
	if n := count(t, db, &models.SalesDaily{}, "client_id = ?", c.ID) + count(t, db, &models.DataSource{}, "client_id = ?", c.ID); n != 0 {
		t.Errorf("после удаления клиента остались данные: %d", n)
	}
	if n := count(t, db, &models.SalesDaily{}, "client_id = ?", other.ID); n != 1 {
		t.Errorf("каскад затронул чужого клиента: %d", n)
	}
}

// Типы и допустимость пустого значения новых колонок (из information_schema, отдельно от тегов моделей).
func TestSalesSourceColumns(t *testing.T) {
	db := testutil.NewDB(t)
	type col struct{ Table, Name, Type, Null string }
	var rows []col
	if err := db.Raw(`SELECT table_name AS "table", column_name AS name, data_type AS type, is_nullable AS "null"
		FROM information_schema.columns WHERE table_schema = current_schema()
		AND (table_name IN ('data_sources', 'sales_daily') OR (table_name = 'store_margin_days' AND column_name = 'source_id'))`).Scan(&rows).Error; err != nil {
		t.Fatal(err)
	}
	got := map[string]string{}
	for _, r := range rows {
		got[r.Table+"."+r.Name] = r.Type + "/" + r.Null
	}
	want := map[string]string{
		"data_sources.client_id": "uuid/NO", "data_sources.store_id": "uuid/NO", "data_sources.role": "character varying/NO",
		"data_sources.kind": "character varying/NO", "data_sources.layout": "character varying/NO",
		"data_sources.first_day": "date/NO", "data_sources.last_day": "date/NO",
		"data_sources.expected_from": "date/YES", "data_sources.expected_to": "date/YES",
		"data_sources.sha256": "character varying/NO", "data_sources.lines": "bigint/NO", "data_sources.days": "bigint/NO",
		"data_sources.status":   "character varying/NO",
		"sales_daily.client_id": "uuid/NO", "sales_daily.store_id": "uuid/NO", "sales_daily.source_id": "uuid/NO", "sales_daily.day": "date/NO",
		"sales_daily.revenue_kopecks": "bigint/NO", "sales_daily.cost_kopecks": "bigint/NO", "sales_daily.qty_milli": "bigint/NO",
		"sales_daily.lines":           "bigint/NO",
		"store_margin_days.source_id": "uuid/YES",
	}
	for k, v := range want {
		if got[k] != v {
			t.Errorf("%s: %q, ожидалось %q", k, got[k], v)
		}
	}
}

func TestOriginSourceIsAcceptedForStores(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	s := srcStore(t, db, c, "S1")
	var origin string
	if err := db.Raw("SELECT origin FROM stores WHERE id = ?", s.ID).Scan(&origin).Error; err != nil || origin != "source" {
		t.Fatalf("origin %q: %v", origin, err)
	}
	if models.OriginSource != "source" || models.OriginInvented == models.OriginSource || models.OriginAllocated == models.OriginSource {
		t.Fatal("значение origin магазина источника")
	}
}
