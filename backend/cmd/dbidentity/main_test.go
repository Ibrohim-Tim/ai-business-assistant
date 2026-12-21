package main

import (
	"bytes"
	"strings"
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

func call(t *testing.T, gdb *gorm.DB, database, command, role, confirm string) (int, string, string) {
	t.Helper()
	var out, errOut bytes.Buffer
	code := execute(gdb, database, command, role, confirm, &out, &errOut)
	return code, out.String(), errOut.String()
}

func TestShowWithoutAndWithRole(t *testing.T) {
	gdb := newDB(t)
	if code, out, _ := call(t, gdb, "workdb", "show", "", ""); code != 0 || !strings.Contains(out, "не записана") {
		t.Errorf("пустая база: %d %q", code, out)
	}
	if code, out, _ := call(t, gdb, "workdb", "init", models.DBRoleRehearsal, "workdb"); code != 0 || !strings.Contains(out, "записана: rehearsal") {
		t.Fatalf("запись: %d %q", code, out)
	}
	if code, out, _ := call(t, gdb, "workdb", "show", "", ""); code != 0 || !strings.Contains(out, "Роль базы: rehearsal") {
		t.Errorf("показ: %d %q", code, out)
	}
}

func TestInitRefusesWithoutMatchingConfirmation(t *testing.T) {
	gdb := newDB(t)
	for _, confirm := range []string{"", "other", "WORKDB", "workdb "} {
		code, _, errOut := call(t, gdb, "workdb", "init", models.DBRoleRehearsal, confirm)
		if code != 1 || !strings.Contains(errOut, "--confirm-db") || !strings.Contains(errOut, "Ничего не изменено") {
			t.Errorf("подтверждение %q: код %d, %q", confirm, code, errOut)
		}
	}
	if _, err := dbidentity.Read(gdb); err == nil {
		t.Error("роль записана без подтверждения")
	}
}

func TestInitRefusesBadAndConflictingRoles(t *testing.T) {
	gdb := newDB(t)
	if code, _, errOut := call(t, gdb, "workdb", "init", "production", "workdb"); code != 1 || !strings.Contains(errOut, "роль из списка") {
		t.Errorf("неизвестная роль: %d %q", code, errOut)
	}
	if code, _, _ := call(t, gdb, "workdb", "init", models.DBRoleDev, "workdb"); code != 0 {
		t.Fatalf("запись dev: %d", code)
	}
	if code, out, _ := call(t, gdb, "workdb", "init", models.DBRoleDev, "workdb"); code != 0 || !strings.Contains(out, "уже была") {
		t.Errorf("повтор: %d %q", code, out)
	}
	if code, _, errOut := call(t, gdb, "workdb", "init", models.DBRoleProd, "workdb"); code != 1 || !strings.Contains(errOut, "уже записана другая роль") {
		t.Errorf("смена роли: %d %q", code, errOut)
	}
	if have, _ := dbidentity.Read(gdb); have != models.DBRoleDev {
		t.Errorf("роль после отказа: %q", have)
	}
}

func TestUsageAndBadCommand(t *testing.T) {
	var out, errOut bytes.Buffer
	for _, args := range [][]string{nil, {"drop"}, {"init", "--bogus"}} {
		if code := run(args, &out, &errOut); code != 2 {
			t.Errorf("%v: код %d, ожидался 2", args, code)
		}
	}
}
