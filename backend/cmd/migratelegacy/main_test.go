package main

import (
	"bytes"
	"strings"
	"testing"

	"assistant-backend/internal/db"
	"assistant-backend/internal/testutil"
)

// Выдуманные значения: настоящих паролей и имён баз в тестах нет.
const (
	fakePassword = "SYNTHETIC-pass-9f3c1"
	fakeDSN      = "host=db.example.test port=5433 user=synthetic_user password=" + fakePassword + " dbname=workdb sslmode=disable"
)

func fakeTarget(t *testing.T) db.Target {
	t.Helper()
	target, err := db.TargetOf(fakeDSN)
	if err != nil {
		t.Fatalf("TargetOf: %v", err)
	}
	return target
}

func noSecrets(t *testing.T, text string) {
	t.Helper()
	for _, secret := range []string{fakePassword, "synthetic_user", testutil.LegacyCodeHash, testutil.LegacyTokenHash} {
		if strings.Contains(text, secret) {
			t.Errorf("в выводе есть %q:\n%s", secret, text)
		}
	}
}

func legacyDB(t *testing.T) (*bytes.Buffer, func() db.LegacyReport, func(apply bool, confirm string) error) {
	t.Helper()
	sdb, _ := testutil.NewSchemaDB(t)
	testutil.CreateLegacySchema(t, sdb, 2)
	var out bytes.Buffer
	inspect := func() db.LegacyReport {
		r, err := db.InspectLegacy(sdb)
		if err != nil {
			t.Fatal(err)
		}
		return r
	}
	return &out, inspect, func(apply bool, confirm string) error {
		return run(sdb, fakeTarget(t), apply, confirm, &out)
	}
}

// Сухой прогон показывает базу и счётчики, ничего не меняет и не печатает секретов.
func TestRunDryRunShowsDatabaseAndChangesNothing(t *testing.T) {
	out, inspect, do := legacyDB(t)
	if err := do(false, ""); err != nil {
		t.Fatalf("run: %v", err)
	}
	text := out.String()
	for _, want := range []string{`база "workdb" на db.example.test:5433`, "строк 1", "строки: 2", "Сухой прогон"} {
		if !strings.Contains(text, want) {
			t.Errorf("в выводе нет %q:\n%s", want, text)
		}
	}
	noSecrets(t, text)
	if r := inspect(); !r.AccessCodesTable || r.LegacyTokens != 2 {
		t.Errorf("сухой прогон изменил базу: %+v", r)
	}
}

// --apply без --db и с чужим именем ничего не удаляет и возвращает ошибку.
func TestApplyRequiresMatchingDatabaseName(t *testing.T) {
	cases := []struct{ name, confirm string }{
		{"без --db", ""},
		{"чужое имя", "otherdb"},
		{"имя другого регистра", "WORKDB"},
		{"имя с пробелом", "workdb "},
		{"префикс реального имени", "work"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			out, inspect, do := legacyDB(t)
			err := do(true, c.confirm)
			if err == nil {
				t.Fatal("--apply прошёл без совпадающего --db")
			}
			if !strings.Contains(err.Error(), "ничего не изменено") {
				t.Errorf("в ошибке нет «ничего не изменено»: %v", err)
			}
			noSecrets(t, out.String()+err.Error())
			if r := inspect(); !r.AccessCodesTable || r.LegacyTokens != 2 {
				t.Errorf("при отказе что-то удалено: %+v", r)
			}
			if strings.Contains(out.String(), "Готово") {
				t.Errorf("при отказе напечатано «Готово»:\n%s", out.String())
			}
		})
	}
}

// Указанный --db проверяется и без --apply: опечатка видна сразу, чтения данных не происходит.
func TestWrongDBFlagFailsEvenWithoutApply(t *testing.T) {
	out, _, do := legacyDB(t)
	if err := do(false, "otherdb"); err == nil {
		t.Fatal("несовпадающий --db принят")
	}
	if strings.Contains(out.String(), "access_codes") {
		t.Errorf("до проверки --db команда уже читала схему:\n%s", out.String())
	}
}

func TestApplyWithMatchingDatabaseRemovesLegacy(t *testing.T) {
	out, inspect, do := legacyDB(t)
	if err := do(true, "workdb"); err != nil {
		t.Fatalf("run --apply --db workdb: %v", err)
	}
	if !strings.Contains(out.String(), "Готово") {
		t.Errorf("нет сообщения об окончании:\n%s", out.String())
	}
	noSecrets(t, out.String())
	if r := inspect(); r.AccessCodesTable || r.LegacyTokens != 0 {
		t.Errorf("после --apply остались следы: %+v", r)
	}

	// Повторный запуск: делать нечего.
	out.Reset()
	if err := do(true, "workdb"); err != nil {
		t.Fatalf("повторный run: %v", err)
	}
	if !strings.Contains(out.String(), "делать нечего") {
		t.Errorf("повторный запуск:\n%s", out.String())
	}
}

// На пустой базе команда ничего не создаёт и не падает.
func TestRunOnEmptyDatabase(t *testing.T) {
	db, _ := testutil.NewSchemaDB(t)
	var out bytes.Buffer
	if err := run(db, fakeTarget(t), true, "workdb", &out); err != nil {
		t.Fatalf("run: %v", err)
	}
	if !strings.Contains(out.String(), "делать нечего") {
		t.Errorf("вывод:\n%s", out.String())
	}
	var tables int64
	db.Raw("SELECT count(*) FROM pg_tables WHERE schemaname = current_schema()").Scan(&tables)
	if tables != 0 {
		t.Errorf("команда создала таблицы: %d", tables)
	}
}
