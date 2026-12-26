package main

import (
	"bytes"
	"errors"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"
	"gorm.io/gorm"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Выдуманные значения: настоящих паролей в тестах нет.
const (
	dsnPassword = "SYNTHETIC-pass-9f3c1"
	dsnUser     = "synthetic_user"
	fakeDSN     = "host=db.example.test port=5433 user=" + dsnUser + " password=" + dsnPassword + " dbname=workdb sslmode=disable"
)

func newDB(t *testing.T) *gorm.DB {
	t.Helper()
	gdb, _ := testutil.NewSchemaDB(t)
	if err := db.Migrate(gdb); err != nil {
		t.Fatal(err)
	}
	return gdb
}

func exec(t *testing.T, gdb *gorm.DB, args ...string) (code int, out, errOut string, dbCalls int) {
	t.Helper()
	target, err := db.TargetOf(fakeDSN)
	if err != nil {
		t.Fatal(err)
	}
	calls := 0
	connect := func() (*gorm.DB, db.Target, error) { calls++; return gdb, target, nil }
	var o, e bytes.Buffer
	code = run(args, &o, &e, connect)
	return code, o.String(), e.String(), calls
}

func mkClient(t *testing.T, gdb *gorm.DB, name string) models.Client {
	t.Helper()
	c := models.Client{Name: name, Industry: "тест"}
	if err := gdb.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	return c
}

func TestShowWithoutProfile(t *testing.T) {
	gdb := newDB(t)
	c := mkClient(t, gdb, "Клиент 1")
	code, out, errOut, _ := exec(t, gdb, "show", "--client", c.ID.String())
	if code != 0 || errOut != "" {
		t.Fatalf("код %d, ошибки %q", code, errOut)
	}
	for _, want := range []string{"Клиент 1", "Вид бизнеса: не задано", "Налоговый режим: не задано", "НДС: неизвестно", "Метод учёта: не задано"} {
		if !strings.Contains(out, want) {
			t.Errorf("в выводе нет %q:\n%s", want, out)
		}
	}
	var n int64
	gdb.Model(&models.ClientProfile{}).Count(&n)
	if n != 0 {
		t.Error("show создал строку профиля")
	}
}

func TestSetAndShow(t *testing.T) {
	gdb := newDB(t)
	c := mkClient(t, gdb, "Клиент 1")
	other := mkClient(t, gdb, "Клиент 2")
	code, out, errOut, _ := exec(t, gdb, "set", "--client", c.ID.String(), "--kind", "wholesale", "--tax-regime", "usn_income_expense", "--vat", "not_payer", "--accounting", "cash")
	if code != 0 || errOut != "" {
		t.Fatalf("код %d, ошибки %q", code, errOut)
	}
	for _, want := range []string{"Вид бизнеса: wholesale", "Налоговый режим: usn_income_expense", "НДС: не плательщик", "Метод учёта: cash"} {
		if !strings.Contains(out, want) {
			t.Errorf("в выводе нет %q:\n%s", want, out)
		}
	}
	// второй set меняет только названное
	code, out, _, _ = exec(t, gdb, "set", "--client", c.ID.String(), "--vat", "payer")
	if code != 0 || !strings.Contains(out, "НДС: плательщик") || !strings.Contains(out, "Вид бизнеса: wholesale") || !strings.Contains(out, "Метод учёта: cash") {
		t.Errorf("частичный set: %d\n%s", code, out)
	}
	code, out, _, _ = exec(t, gdb, "set", "--client", c.ID.String(), "--vat", "unknown")
	if code != 0 || !strings.Contains(out, "НДС: неизвестно") {
		t.Errorf("vat unknown: %d\n%s", code, out)
	}
	// чужой клиент не затронут
	p, _ := clientprofile.Get(gdb, other.ID)
	if p.HasRow || p.TaxRegime != "" {
		t.Errorf("set затронул другого клиента: %+v", p)
	}
}

func TestNotesForUnsupportedRegimeAndNoStores(t *testing.T) {
	gdb := newDB(t)
	c := mkClient(t, gdb, "Клиент 1")
	_, out, _, _ := exec(t, gdb, "set", "--client", c.ID.String(), "--kind", "services", "--tax-regime", "osno")
	for _, want := range []string{"не поддерживается расчётом", "магазинов нет"} {
		if !strings.Contains(out, want) {
			t.Errorf("в выводе нет %q:\n%s", want, out)
		}
	}
	_, out, _, _ = exec(t, gdb, "set", "--client", c.ID.String(), "--kind", "retail", "--tax-regime", "usn_income_expense")
	if strings.Contains(out, "не поддерживается") || strings.Contains(out, "магазинов нет") {
		t.Errorf("лишние пометки у поддерживаемого профиля:\n%s", out)
	}
}

func TestUnknownClientChangesNothing(t *testing.T) {
	gdb := newDB(t)
	id := uuid.New().String()
	for _, args := range [][]string{{"show", "--client", id}, {"set", "--client", id, "--kind", "retail"}} {
		code, _, errOut, _ := exec(t, gdb, args...)
		if code != 1 || !strings.Contains(errOut, "не найден") {
			t.Errorf("%v: код %d, ошибки %q", args, code, errOut)
		}
	}
	var n int64
	gdb.Model(&models.ClientProfile{}).Count(&n)
	if n != 0 {
		t.Errorf("создана строка для неизвестного клиента: %d", n)
	}
}

func TestUsageErrors(t *testing.T) {
	gdb := newDB(t)
	c := mkClient(t, gdb, "Клиент 1").ID.String()
	cases := []struct {
		args []string
		want string
	}{
		{nil, "не указана команда"},
		{[]string{"drop"}, "неизвестная команда"},
		{[]string{"show"}, "--client обязателен"},
		{[]string{"show", "--client", "не-uuid"}, "UUID"},
		{[]string{"set", "--client", c}, "хотя бы одно поле"},
		{[]string{"set", "--client", c, "--kind", "shop"}, "недопустимое значение"},
		{[]string{"set", "--client", c, "--kind", ""}, "недопустимое значение"},
		{[]string{"set", "--client", c, "--tax-regime", "usn"}, "недопустимое значение"},
		{[]string{"set", "--client", c, "--accounting", "both"}, "недопустимое значение"},
		{[]string{"set", "--client", c, "--vat", "maybe"}, "--vat"},
		{[]string{"set", "--client", c, "--staff", "maybe"}, "--staff"},
		{[]string{"set", "--client", c, "--staff", ""}, "--staff"},
		{[]string{"show", "--client", c, "лишнее"}, "лишние аргументы"},
		{[]string{"show", "--client", c, "--kind", "retail"}, "flag provided but not defined"},
	}
	for _, tc := range cases {
		code, _, errOut, dbCalls := exec(t, gdb, tc.args...)
		if code != 2 || !strings.Contains(errOut, tc.want) || dbCalls != 0 {
			t.Errorf("%v: код %d, база открыта %d раз, ошибки %q (ждали %q)", tc.args, code, dbCalls, errOut, tc.want)
		}
	}
	if code, out, _, _ := exec(t, gdb, "--help"); code != 0 || !strings.Contains(out, "Использование") {
		t.Errorf("справка: %d %q", code, out)
	}
	var n int64
	gdb.Model(&models.ClientProfile{}).Count(&n)
	if n != 0 {
		t.Errorf("ошибка использования что-то записала: %d", n)
	}
}

func TestOutputHasNoCredentials(t *testing.T) {
	gdb := newDB(t)
	c := mkClient(t, gdb, "К")
	_, out, errOut, _ := exec(t, gdb, "set", "--client", c.ID.String(), "--kind", "retail")
	for _, text := range []string{out, errOut} {
		if strings.Contains(text, dsnPassword) || strings.Contains(text, dsnUser) {
			t.Errorf("в выводе есть данные подключения:\n%s", text)
		}
	}
	if !strings.Contains(out, "Работаю на:") {
		t.Errorf("нет строки о базе:\n%s", out)
	}
	var o, e bytes.Buffer
	bad := func() (*gorm.DB, db.Target, error) {
		return nil, db.Target{}, safeError("не удалось подключиться к базе (host=x)")
	}
	if code := run([]string{"show", "--client", c.ID.String()}, &o, &e, bad); code != 1 || !strings.Contains(e.String(), "не удалось подключиться") {
		t.Errorf("ошибка подключения: код %d, %q", code, e.String())
	}
	unsafe := func() (*gorm.DB, db.Target, error) { return nil, db.Target{}, errors.New(dsnPassword) }
	o.Reset()
	e.Reset()
	if code := run([]string{"show", "--client", c.ID.String()}, &o, &e, unsafe); code != 1 || strings.Contains(e.String(), dsnPassword) {
		t.Errorf("небезопасная ошибка подключения: код %d, %q", code, e.String())
	}
}

func TestOldSchemaMessage(t *testing.T) {
	gdb := newDB(t)
	c := mkClient(t, gdb, "К")
	if err := gdb.Exec("DROP TABLE client_profiles").Error; err != nil {
		t.Fatal(err)
	}
	for _, args := range [][]string{{"show", "--client", c.ID.String()}, {"set", "--client", c.ID.String(), "--kind", "retail"}} {
		code, _, errOut, _ := exec(t, gdb, args...)
		if code != 1 || !strings.Contains(errOut, "client_profiles") || !strings.Contains(errOut, "сервера или issuecode") {
			t.Errorf("%v: код %d, ошибки %q", args, code, errOut)
		}
	}
}

func TestDatabaseErrorTextIsNeverPrinted(t *testing.T) {
	const secret = "SECRET-TEXT-7f3a"
	gdb := newDB(t)
	c := mkClient(t, gdb, "К")
	var injected error
	name := "test:inject_error"
	inject := func(tx *gorm.DB) {
		if injected != nil {
			_ = tx.AddError(injected)
		}
	}
	if err := gdb.Callback().Query().Before("gorm:query").Register(name, inject); err != nil {
		t.Fatal(err)
	}
	if err := gdb.Callback().Row().Before("gorm:row").Register(name, inject); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = gdb.Callback().Query().Remove(name)
		_ = gdb.Callback().Row().Remove(name)
	})
	for _, tc := range []struct {
		name string
		err  error
		want string
	}{
		{"обычная ошибка", errors.New(secret), "Ошибка базы данных."},
		{"ошибка Postgres", &pgconn.PgError{Code: "23505", Message: secret}, "SQLSTATE 23505"},
	} {
		injected = tc.err
		code, out, errOut, _ := exec(t, gdb, "show", "--client", c.ID.String())
		if code != 1 || strings.Contains(out+errOut, secret) || !strings.Contains(errOut, tc.want) {
			t.Errorf("%s: код %d\n%s%s", tc.name, code, out, errOut)
		}
	}
}

func TestClientNameIsSanitized(t *testing.T) {
	gdb := newDB(t)
	c := mkClient(t, gdb, "ООО\x1b[31m Красный\r\nвторая строка")
	_, out, _, _ := exec(t, gdb, "show", "--client", c.ID.String())
	if strings.ContainsAny(out, "\x1b\r") || !strings.Contains(out, "Красный") {
		t.Errorf("имя клиента не очищено: %q", out)
	}
}

// Смена объекта налогообложения внутри года отвергается с кодом 1 и понятным отказом, ничего не меняется; с 1 января можно.
func TestPeriodSetRefusesAnObjectChangeInsideTheYear(t *testing.T) {
	gdb := newDB(t)
	c := mkClient(t, gdb, "Клиент 1")
	if code, _, errOut, _ := exec(t, gdb, "set", "--client", c.ID.String(), "--tax-regime", "usn_income_expense"); code != 0 {
		t.Fatalf("база: %d %q", code, errOut)
	}
	code, out, errOut, _ := exec(t, gdb, "period-set", "--client", c.ID.String(), "--from", "2026-07-01", "--tax-regime", "usn_income", "--rate-bps", "100")
	if code != 1 || strings.Contains(out, "Налоговый режим") || !strings.Contains(errOut, "нельзя менять внутри года (2026)") || !strings.Contains(errOut, "Ничего не изменено") {
		t.Fatalf("смена с 1 июля: код %d, вывод %q, ошибки %q", code, out, errOut)
	}
	if rows, _ := clientprofile.ListPeriods(gdb, c.ID); len(rows) != 0 {
		t.Errorf("отказ оставил период: %d", len(rows))
	}
	if code, _, errOut, _ := exec(t, gdb, "period-set", "--client", c.ID.String(), "--from", "2027-01-01", "--tax-regime", "usn_income", "--rate-bps", "100"); code != 0 {
		t.Errorf("смена с 1 января: код %d, %q", code, errOut)
	}
}

func TestStaffMarkSetShowAndKeepsTheRest(t *testing.T) {
	gdb := newDB(t)
	c := mkClient(t, gdb, "Клиент 1")
	other := mkClient(t, gdb, "Клиент 2")
	code, out, _, _ := exec(t, gdb, "show", "--client", c.ID.String())
	if code != 0 || !strings.Contains(out, "Штат: не задано") {
		t.Fatalf("без отметки: %d\n%s", code, out)
	}
	for _, tc := range []struct{ flag, want string }{{"yes", "Штат: есть"}, {"no", "Штат: отметки нет"}, {"unknown", "Штат: не задано"}, {"yes", "Штат: есть"}} {
		code, out, errOut, _ := exec(t, gdb, "set", "--client", c.ID.String(), "--staff", tc.flag)
		if code != 0 || errOut != "" || !strings.Contains(out, tc.want) {
			t.Fatalf("--staff %s: %d %q\n%s", tc.flag, code, errOut, out)
		}
	}
	// другие поля не затираются и сами не затирают отметку
	code, out, _, _ = exec(t, gdb, "set", "--client", c.ID.String(), "--kind", "services")
	if code != 0 || !strings.Contains(out, "Штат: есть") || !strings.Contains(out, "Вид бизнеса: services") {
		t.Errorf("set другого поля: %d\n%s", code, out)
	}
	if p, _ := clientprofile.Get(gdb, other.ID); p.HasRow || p.HasStaff != nil {
		t.Errorf("отметка затронула другого клиента: %+v", p)
	}
}
