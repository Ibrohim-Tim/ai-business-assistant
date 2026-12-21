package models_test

import (
	"encoding/json"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Вид клиента, роль базы и журнал загрузок (блок 2, шаг 1). Данные выдуманные.

func TestClientKindDefaultsToDemoAndIsLimited(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент А", "")
	var got models.Client
	if err := db.First(&got, "id = ?", c.ID).Error; err != nil {
		t.Fatal(err)
	}
	if got.Kind != models.ClientKindDemo {
		t.Errorf("вид по умолчанию %q, ожидался %q: настоящим клиент становится только явно", got.Kind, models.ClientKindDemo)
	}
	for _, kind := range models.ClientKinds {
		if err := db.Model(&models.Client{}).Where("id = ?", c.ID).Update("kind", kind).Error; err != nil {
			t.Errorf("вид %q допустим: %v", kind, err)
		}
	}
	for _, bad := range []string{"", "prod", "REAL", "test"} {
		wantCode(t, db.Model(&models.Client{}).Where("id = ?", c.ID).Update("kind", bad).Error, pgCheck)
	}
	// пустого значения в колонке быть не может: CHECK пропускает NULL, держит только NOT NULL
	wantCode(t, db.Exec("UPDATE clients SET kind = NULL WHERE id = ?", c.ID).Error, pgNotNull)
}

func TestClientKindIsNotInJSON(t *testing.T) {
	b, err := json.Marshal(models.Client{Name: "Клиент А", Kind: models.ClientKindReal})
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(b), "real") || strings.Contains(string(b), "kind") {
		t.Errorf("вид клиента не должен уходить наружу: %s", b)
	}
}

func TestDBIdentityIsASingleLimitedRow(t *testing.T) {
	db := testutil.NewDB(t)
	// таблица общая для всей тестовой базы и TRUNCATE clients её не очищает: убираем за собой
	t.Cleanup(func() { db.Exec("DELETE FROM db_identity") })
	db.Exec("DELETE FROM db_identity")
	for _, role := range models.DBRoles {
		db.Exec("DELETE FROM db_identity")
		if err := db.Create(&models.DBIdentity{ID: 1, Role: role}).Error; err != nil {
			t.Errorf("роль %q допустима: %v", role, err)
		}
	}
	wantCode(t, db.Create(&models.DBIdentity{ID: 1, Role: models.DBRoleDev}).Error, pgUnique)
	wantCode(t, db.Create(&models.DBIdentity{ID: 2, Role: models.DBRoleDev}).Error, pgCheck)
	db.Exec("DELETE FROM db_identity")
	for _, bad := range []string{"", "test", "PROD", "production"} {
		wantCode(t, db.Create(&models.DBIdentity{ID: 1, Role: bad}).Error, pgCheck)
	}
	// у колонки id нет значения по умолчанию: строка без явного id не создаётся
	wantCode(t, db.Exec("INSERT INTO db_identity (role, created_at) VALUES ('dev', now())").Error, pgNotNull)
	var tbl string
	if err := db.Raw("SELECT to_regclass('db_identity')::text").Scan(&tbl).Error; err != nil || tbl != "db_identity" {
		t.Errorf("таблица роли называется %q (%v)", tbl, err)
	}
}

func TestLoadRunBoundsAndCascade(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент А", "")
	sha := strings.Repeat("a", 64)
	run := models.LoadRun{ClientID: c.ID, LedgerSHA: sha, Cutoff: time.Date(2026, 11, 30, 0, 0, 0, 0, time.UTC), Summary: "строк 10"}
	if err := db.Create(&run).Error; err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{"", "abc", strings.Repeat("a", 63)} {
		r := models.LoadRun{ClientID: c.ID, LedgerSHA: bad, Cutoff: run.Cutoff, Summary: "x"}
		wantCode(t, db.Create(&r).Error, pgCheck)
	}
	r := models.LoadRun{ClientID: c.ID, LedgerSHA: strings.Repeat("b", 65), Cutoff: run.Cutoff, Summary: "x"}
	wantCode(t, db.Create(&r).Error, pgTooLong)
	r = models.LoadRun{ClientID: c.ID, LedgerSHA: sha, Cutoff: run.Cutoff, Summary: strings.Repeat("я", 501)}
	wantCode(t, db.Create(&r).Error, pgTooLong)
	// повторная загрузка той же книги журналом не запрещена: «уже загружено» решает загрузчик, а не схема
	again := models.LoadRun{ClientID: c.ID, LedgerSHA: sha, Cutoff: run.Cutoff, Summary: "повтор"}
	if err := db.Create(&again).Error; err != nil {
		t.Errorf("вторая запись журнала: %v", err)
	}
	if err := db.Delete(&models.Client{}, "id = ?", c.ID).Error; err != nil {
		t.Fatal(err)
	}
	var n int64
	db.Model(&models.LoadRun{}).Where("client_id = ?", c.ID).Count(&n)
	if n != 0 {
		t.Errorf("журнал загрузок пережил удаление клиента: %d строк", n)
	}
	wantCode(t, db.Create(&models.LoadRun{ClientID: c.ID, LedgerSHA: sha, Cutoff: run.Cutoff, Summary: "x"}).Error, pgForeign)
}

func TestAllModelsHasRealClientTables(t *testing.T) {
	names := map[string]bool{}
	for _, m := range models.AllModels() {
		switch m.(type) {
		case *models.DBIdentity:
			names["db_identity"] = true
		case *models.LoadRun:
			names["load_runs"] = true
		}
	}
	if !names["db_identity"] || !names["load_runs"] {
		t.Errorf("в AllModels нет таблиц роли базы или журнала загрузок: %v", names)
	}
}
