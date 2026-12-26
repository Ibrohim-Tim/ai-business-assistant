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

func key(c byte) string { return strings.Repeat(string(c), 64) }

func shiftSource(c models.Client, s models.Store, sha string) models.ShiftSource {
	return models.ShiftSource{ClientID: c.ID, StoreID: s.ID, KeyHash: key('k'), FirstDay: srcDay(7, 1), LastDay: srcDay(7, 31), SHA256: sha, Shifts: 40, Days: 31,
		Status: models.SourceStatusLoaded}
}

func shiftRow(c models.Client, s models.Store, src models.ShiftSource, day time.Time) models.ShiftDaily {
	return models.ShiftDaily{ClientID: c.ID, StoreID: s.ID, KeyHash: key('k'), Day: day, SourceID: src.ID, CashKopecks: 700, CardKopecks: 300, TotalKopecks: 1000, Receipts: 12, Shifts: 1}
}

func mustCreate(t *testing.T, db *gorm.DB, v any) {
	t.Helper()
	if err := db.Create(v).Error; err != nil {
		t.Fatal(err)
	}
}

// Ограничения источника смен: ключ, период, отпечаток, счётчики и состояние; каждое проверяется поведением на границе.
func TestShiftSourceConstraints(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	s := srcStore(t, db, c, "S1")
	ok := shiftSource(c, s, sha('a'))
	if err := db.Create(&ok).Error; err != nil {
		t.Fatalf("корректный источник смен: %v", err)
	}
	cases := []struct {
		name string
		mut  func(*models.ShiftSource)
	}{
		{"ключ короче", func(d *models.ShiftSource) { d.KeyHash = key('k')[:63] }},
		{"ключ длиннее", func(d *models.ShiftSource) { d.KeyHash = key('k') + "k" }},
		{"период наоборот", func(d *models.ShiftSource) { d.LastDay = d.FirstDay.AddDate(0, 0, -1) }},
		{"отпечаток короче", func(d *models.ShiftSource) { d.SHA256 = sha('b')[:63] }},
		{"нет смен", func(d *models.ShiftSource) { d.Shifts = 0 }},
		{"нет дней", func(d *models.ShiftSource) { d.Days = 0 }},
		{"состояние", func(d *models.ShiftSource) { d.Status = "deleted" }},
	}
	for i, tc := range cases {
		d := shiftSource(c, s, sha(byte('c'+i)))
		tc.mut(&d)
		if err := db.Create(&d).Error; err == nil {
			t.Errorf("%s: запись принята", tc.name)
		} else if code := pgCode(err); code != pgCheck && code != pgTooLong {
			t.Errorf("%s: код %q: %v", tc.name, code, err)
		}
	}
	edge := shiftSource(c, s, sha('x'))
	edge.LastDay, edge.Shifts, edge.Days, edge.Status = edge.FirstDay, 1, 1, models.SourceStatusSuperseded
	if err := db.Create(&edge).Error; err != nil {
		t.Errorf("границы допустимого (период в один день, одна смена, superseded): %v", err)
	}
}

// Один отпечаток у одного магазина один раз; у другого магазина и у другого клиента тот же файл допустим.
func TestShiftSourceFingerprintIsUniquePerStore(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	other := testutil.CreateClient(t, db, "Другой", "")
	s1, s2, o1 := srcStore(t, db, c, "S1"), srcStore(t, db, c, "S2"), srcStore(t, db, other, "S1")
	first := shiftSource(c, s1, sha('a'))
	mustCreate(t, db, &first)
	dup := shiftSource(c, s1, sha('a'))
	wantCode(t, db.Create(&dup).Error, pgUnique)
	for _, d := range []models.ShiftSource{shiftSource(c, s1, sha('z')), shiftSource(c, s2, sha('a')), shiftSource(other, o1, sha('a'))} {
		d := d
		if err := db.Create(&d).Error; err != nil {
			t.Errorf("допустимый источник отвергнут: %v", err)
		}
	}
}

func TestShiftDailyConstraints(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	s := srcStore(t, db, c, "S1")
	src := shiftSource(c, s, sha('a'))
	mustCreate(t, db, &src)

	neg := shiftRow(c, s, src, srcDay(7, 1))
	neg.CashKopecks, neg.CardKopecks, neg.TotalKopecks = -500, 200, -300
	if err := db.Create(&neg).Error; err != nil {
		t.Fatalf("день с отрицательной выручкой (возвраты больше продаж) допустим: %v", err)
	}
	dup := shiftRow(c, s, src, srcDay(7, 1))
	wantCode(t, db.Create(&dup).Error, pgUnique)
	otherReg := shiftRow(c, s, src, srcDay(7, 1))
	otherReg.KeyHash = key('m')
	if err := db.Create(&otherReg).Error; err != nil {
		t.Errorf("тот же день другой кассы того же магазина допустим: %v", err)
	}
	bad := func(name string, mut func(*models.ShiftDaily), code string) {
		r := shiftRow(c, s, src, srcDay(7, 2))
		mut(&r)
		if err := db.Create(&r).Error; err == nil {
			t.Errorf("%s: запись принята", name)
		} else if got := pgCode(err); got != code {
			t.Errorf("%s: код %q, ожидался %q: %v", name, got, code, err)
		}
	}
	bad("итого не равно сумме", func(r *models.ShiftDaily) { r.TotalKopecks = 1001 }, pgCheck)
	bad("итого на копейку меньше", func(r *models.ShiftDaily) { r.TotalKopecks = 999 }, pgCheck)
	bad("чеков меньше нуля", func(r *models.ShiftDaily) { r.Receipts = -1 }, pgCheck)
	bad("нет смен", func(r *models.ShiftDaily) { r.Shifts = 0 }, pgCheck)
	bad("ключ короткий", func(r *models.ShiftDaily) { r.KeyHash = "abc" }, pgCheck)
	bad("нет источника", func(r *models.ShiftDaily) { r.SourceID = uuid.New() }, pgForeign)
	bad("нет магазина", func(r *models.ShiftDaily) { r.StoreID = uuid.New() }, pgForeign)
	edge := shiftRow(c, s, src, srcDay(7, 3))
	edge.Receipts, edge.Shifts = 0, 1
	if err := db.Create(&edge).Error; err != nil {
		t.Errorf("ноль чеков при одной смене допустим: %v", err)
	}
}

func TestRegisterBindingIsUniquePerClientAndKey(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	other := testutil.CreateClient(t, db, "Другой", "")
	s1, s2, o1 := srcStore(t, db, c, "S1"), srcStore(t, db, c, "S2"), srcStore(t, db, other, "S1")
	first := models.RegisterBinding{ClientID: c.ID, StoreID: s1.ID, KeyHash: key('k')}
	mustCreate(t, db, &first)
	sameKeyOtherStore := models.RegisterBinding{ClientID: c.ID, StoreID: s2.ID, KeyHash: key('k')}
	wantCode(t, db.Create(&sameKeyOtherStore).Error, pgUnique)
	second := models.RegisterBinding{ClientID: c.ID, StoreID: s1.ID, KeyHash: key('m')}
	if err := db.Create(&second).Error; err != nil {
		t.Errorf("вторая касса того же магазина: %v", err)
	}
	foreign := models.RegisterBinding{ClientID: other.ID, StoreID: o1.ID, KeyHash: key('k')}
	if err := db.Create(&foreign).Error; err != nil {
		t.Errorf("тот же ключ у другого клиента: %v", err)
	}
	short := models.RegisterBinding{ClientID: c.ID, StoreID: s1.ID, KeyHash: "abc"}
	wantCode(t, db.Create(&short).Error, pgCheck)
	ghost := models.RegisterBinding{ClientID: uuid.New(), StoreID: s1.ID, KeyHash: key('q')}
	wantCode(t, db.Create(&ghost).Error, pgForeign)
}

// Удаление источника убирает его дни, удаление магазина и клиента убирает всё своё; чужое не затрагивается.
func TestShiftCascades(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	other := testutil.CreateClient(t, db, "Другой", "")
	s1, s2, o1 := srcStore(t, db, c, "S1"), srcStore(t, db, c, "S2"), srcStore(t, db, other, "S1")
	fill := func(cl models.Client, st models.Store, ch byte) models.ShiftSource {
		src := shiftSource(cl, st, sha(ch))
		mustCreate(t, db, &src)
		row := shiftRow(cl, st, src, srcDay(7, 1))
		mustCreate(t, db, &row)
		b := models.RegisterBinding{ClientID: cl.ID, StoreID: st.ID, KeyHash: key(ch)}
		mustCreate(t, db, &b)
		return src
	}
	a, _, _ := fill(c, s1, 'a'), fill(c, s2, 'b'), fill(other, o1, 'c')

	if err := db.Exec("DELETE FROM shift_sources WHERE id = ?", a.ID).Error; err != nil {
		t.Fatal(err)
	}
	if n := count(t, db, &models.ShiftDaily{}, "source_id = ?", a.ID); n != 0 {
		t.Errorf("дни удалённого источника остались: %d", n)
	}
	if n := count(t, db, &models.ShiftDaily{}, "client_id = ?", c.ID); n != 1 {
		t.Errorf("дни соседнего магазина: %d, ожидался 1", n)
	}
	if err := db.Exec("DELETE FROM stores WHERE id = ?", s2.ID).Error; err != nil {
		t.Fatal(err)
	}
	if n := count(t, db, &models.ShiftSource{}, "store_id = ?", s2.ID) + count(t, db, &models.ShiftDaily{}, "store_id = ?", s2.ID) +
		count(t, db, &models.RegisterBinding{}, "store_id = ?", s2.ID); n != 0 {
		t.Errorf("после удаления магазина остались источники, дни и связки: %d", n)
	}
	if err := db.Exec("DELETE FROM clients WHERE id = ?", c.ID).Error; err != nil {
		t.Fatal(err)
	}
	if n := count(t, db, &models.ShiftDaily{}, "client_id = ?", c.ID) + count(t, db, &models.RegisterBinding{}, "client_id = ?", c.ID); n != 0 {
		t.Errorf("после удаления клиента остались данные: %d", n)
	}
	if n := count(t, db, &models.ShiftDaily{}, "client_id = ?", other.ID); n != 1 {
		t.Errorf("каскад затронул чужого клиента: %d", n)
	}
}

// Строка дня привязана к клиенту прямо: она исчезает вместе с клиентом, даже если её магазин и источник чужие (каскад через магазин её бы не убрал).
func TestShiftDailyIsRemovedWithItsClientEvenWithForeignStoreAndSource(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	other := testutil.CreateClient(t, db, "Другой", "")
	os1 := srcStore(t, db, other, "S1")
	src := shiftSource(other, os1, sha('a'))
	mustCreate(t, db, &src)
	row := shiftRow(c, os1, src, srcDay(7, 1))
	mustCreate(t, db, &row)
	if err := db.Exec("DELETE FROM clients WHERE id = ?", c.ID).Error; err != nil {
		t.Fatal(err)
	}
	if n := count(t, db, &models.ShiftDaily{}, "id = ?", row.ID); n != 0 {
		t.Errorf("строка дня удалённого клиента осталась: %d", n)
	}
	if n := count(t, db, &models.ShiftSource{}, "id = ?", src.ID); n != 1 {
		t.Errorf("источник чужого клиента пропал: %d", n)
	}
}

// Типы и допустимость пустого значения колонок (из information_schema, отдельно от тегов моделей).
func TestShiftColumns(t *testing.T) {
	db := testutil.NewDB(t)
	type col struct{ Table, Name, Type, Null string }
	var rows []col
	if err := db.Raw(`SELECT table_name AS "table", column_name AS name, data_type AS type, is_nullable AS "null"
		FROM information_schema.columns WHERE table_schema = current_schema() AND table_name IN ('register_bindings', 'shift_sources', 'shift_daily')`).Scan(&rows).Error; err != nil {
		t.Fatal(err)
	}
	got := map[string]string{}
	for _, r := range rows {
		got[r.Table+"."+r.Name] = r.Type + "/" + r.Null
	}
	want := map[string]string{
		"register_bindings.client_id": "uuid/NO", "register_bindings.store_id": "uuid/NO", "register_bindings.key_hash": "character varying/NO",
		"shift_sources.client_id": "uuid/NO", "shift_sources.store_id": "uuid/NO", "shift_sources.key_hash": "character varying/NO",
		"shift_sources.first_day": "date/NO", "shift_sources.last_day": "date/NO", "shift_sources.sha256": "character varying/NO",
		"shift_sources.shifts": "bigint/NO", "shift_sources.days": "bigint/NO", "shift_sources.status": "character varying/NO",
		"shift_daily.client_id": "uuid/NO", "shift_daily.store_id": "uuid/NO", "shift_daily.key_hash": "character varying/NO", "shift_daily.day": "date/NO",
		"shift_daily.source_id": "uuid/NO", "shift_daily.cash_kopecks": "bigint/NO", "shift_daily.card_kopecks": "bigint/NO",
		"shift_daily.total_kopecks": "bigint/NO", "shift_daily.receipts": "bigint/NO", "shift_daily.shifts": "bigint/NO",
	}
	for k, v := range want {
		if got[k] != v {
			t.Errorf("%s: %q, ожидалось %q", k, got[k], v)
		}
	}
	for k := range got {
		if _, ok := want[k]; !ok && !strings.HasSuffix(k, ".id") && !strings.HasSuffix(k, "_at") {
			t.Errorf("лишняя колонка %s", k)
		}
	}
}
