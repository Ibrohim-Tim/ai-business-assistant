package dbidentity_test

import (
	"errors"
	"testing"

	"gorm.io/gorm"

	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/dbidentity"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func newDB(t *testing.T) *gorm.DB {
	t.Helper()
	gdb, _ := testutil.NewSchemaDB(t)
	if err := appdb.Migrate(gdb); err != nil {
		t.Fatal(err)
	}
	return gdb
}

func TestReadWithoutIdentity(t *testing.T) {
	db := newDB(t)
	if _, err := dbidentity.Read(db); !errors.Is(err, dbidentity.ErrNoIdentity) {
		t.Errorf("у пустой базы нет роли: %v", err)
	}
	if err := dbidentity.Require(db, models.DBRoleRehearsal); !errors.Is(err, dbidentity.ErrNoIdentity) {
		t.Errorf("без роли загрузчик не пишет: %v", err)
	}
}

func TestInitWritesOnceAndNeverChangesTheRole(t *testing.T) {
	db := newDB(t)
	created, err := dbidentity.Init(db, models.DBRoleRehearsal)
	if err != nil || !created {
		t.Fatalf("первая запись: created=%v err=%v", created, err)
	}
	again, err := dbidentity.Init(db, models.DBRoleRehearsal)
	if err != nil || again {
		t.Errorf("повтор той же роли ничего не меняет: created=%v err=%v", again, err)
	}
	for _, other := range []string{models.DBRoleProd, models.DBRoleDev, models.DBRolePilot} {
		if _, err := dbidentity.Init(db, other); !errors.Is(err, dbidentity.ErrRoleConflict) {
			t.Errorf("роль %q поверх записанной: %v", other, err)
		}
	}
	if have, err := dbidentity.Read(db); err != nil || have != models.DBRoleRehearsal {
		t.Errorf("роль после отказов: %q %v", have, err)
	}
	var n int64
	db.Model(&models.DBIdentity{}).Count(&n)
	if n != 1 {
		t.Errorf("строк роли %d, ожидалась одна", n)
	}
}

func TestInitRejectsUnknownRoles(t *testing.T) {
	db := newDB(t)
	for _, bad := range []string{"", "test", "PROD", "production", " dev"} {
		if _, err := dbidentity.Init(db, bad); !errors.Is(err, dbidentity.ErrBadRole) {
			t.Errorf("роль %q: %v", bad, err)
		}
	}
	if _, err := dbidentity.Read(db); !errors.Is(err, dbidentity.ErrNoIdentity) {
		t.Errorf("после отказов роль появилась: %v", err)
	}
}

func TestRequireComparesExactly(t *testing.T) {
	db := newDB(t)
	if _, err := dbidentity.Init(db, models.DBRoleRehearsal); err != nil {
		t.Fatal(err)
	}
	if err := dbidentity.Require(db, models.DBRoleRehearsal); err != nil {
		t.Errorf("совпадение: %v", err)
	}
	for _, want := range []string{models.DBRoleProd, models.DBRoleDev, models.DBRolePilot} {
		if err := dbidentity.Require(db, want); !errors.Is(err, dbidentity.ErrRoleMismatch) {
			t.Errorf("ожидалась %q при роли rehearsal: %v", want, err)
		}
	}
	for _, bad := range []string{"", "any", "*"} {
		if err := dbidentity.Require(db, bad); !errors.Is(err, dbidentity.ErrBadRole) {
			t.Errorf("ожидание %q это ошибка вызывающего: %v", bad, err)
		}
	}
}

// Схема не допускает второй строки (первичный ключ и CHECK id = 1), поэтому для проверки защитной ветки ограничения снимаются во временной
// схеме теста.
func TestReadRefusesMoreThanOneRow(t *testing.T) {
	db := newDB(t)
	if err := db.Exec(`INSERT INTO db_identity (id, role, created_at) VALUES (2, 'prod', now())`).Error; err == nil {
		t.Fatal("схема должна отвергать вторую строку роли")
	}
	for _, q := range []string{
		`ALTER TABLE db_identity DROP CONSTRAINT chk_db_identity_single`,
		`ALTER TABLE db_identity DROP CONSTRAINT db_identity_pkey`,
	} {
		if err := db.Exec(q).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, q := range []string{
		`INSERT INTO db_identity (id, role, created_at) VALUES (1, 'dev', now())`,
		`INSERT INTO db_identity (id, role, created_at) VALUES (1, 'prod', now())`,
	} {
		if err := db.Exec(q).Error; err != nil {
			t.Fatal(err)
		}
	}
	if _, err := dbidentity.Read(db); err == nil || errors.Is(err, dbidentity.ErrNoIdentity) {
		t.Errorf("две строки роли должны давать ошибку: %v", err)
	}
	if err := dbidentity.Require(db, models.DBRoleProd); err == nil {
		t.Error("при двух строках Require не должен пропускать загрузку")
	}
}

func TestErrorsDoNotCarryConnectionStrings(t *testing.T) {
	db := newDB(t)
	_, err := dbidentity.Init(db, "nope")
	for _, e := range []error{err, dbidentity.Require(db, models.DBRoleProd)} {
		if e == nil {
			t.Fatal("ожидалась ошибка")
		}
		for _, secret := range []string{"password", "postgres://", "host="} {
			if containsFold(e.Error(), secret) {
				t.Errorf("в тексте ошибки %q есть %q", e, secret)
			}
		}
	}
}

func containsFold(s, sub string) bool {
	for i := 0; i+len(sub) <= len(s); i++ {
		match := true
		for j := 0; j < len(sub); j++ {
			a, b := s[i+j], sub[j]
			if a >= 'A' && a <= 'Z' {
				a += 'a' - 'A'
			}
			if a != b {
				match = false
				break
			}
		}
		if match {
			return true
		}
	}
	return false
}
