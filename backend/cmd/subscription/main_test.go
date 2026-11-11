package main

import (
	"bytes"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"
	"gorm.io/gorm"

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

// 10 ноября 2026, полдень по Москве.
var now = func() time.Time { return time.Date(2026, 11, 10, 9, 0, 0, 0, time.UTC) }

func connector(t *testing.T, gdb *gorm.DB) (connectFunc, *int) {
	t.Helper()
	target, err := db.TargetOf(fakeDSN)
	if err != nil {
		t.Fatal(err)
	}
	calls := 0
	return func() (*gorm.DB, db.Target, error) { calls++; return gdb, target, nil }, &calls
}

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
	connect, calls := connector(t, gdb)
	var o, e bytes.Buffer
	code = run(args, &o, &e, connect, now)
	return code, o.String(), e.String(), *calls
}

func client(t *testing.T, gdb *gorm.DB, name string, paid *time.Time) models.Client {
	t.Helper()
	c := models.Client{Name: name, Industry: "тест", PaidUntil: paid}
	if err := gdb.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	return c
}

func paidOf(t *testing.T, gdb *gorm.DB, id uuid.UUID) string {
	t.Helper()
	var rows []struct{ PaidUntil *time.Time }
	if err := gdb.Raw("SELECT paid_until FROM clients WHERE id = ?", id).Scan(&rows).Error; err != nil || len(rows) != 1 {
		t.Fatalf("чтение paid_until: %v, строк %d", err, len(rows))
	}
	if rows[0].PaidUntil == nil {
		return ""
	}
	return rows[0].PaidUntil.Format("2006-01-02")
}

func utc(y int, m time.Month, d int) *time.Time {
	v := time.Date(y, m, d, 0, 0, 0, 0, time.UTC)
	return &v
}

func TestShow(t *testing.T) {
	gdb := newDB(t)
	c := client(t, gdb, "ООО Ромашка", utc(2026, 11, 10))
	code, out, errOut, _ := exec(t, gdb, "show", "--client", c.ID.String())
	if code != 0 || errOut != "" {
		t.Fatalf("код %d, ошибки %q", code, errOut)
	}
	for _, want := range []string{"ООО Ромашка", "Оплачено до: 2026-11-10", "Сегодня (Москва): 2026-11-10", "Статус: active"} {
		if !strings.Contains(out, want) {
			t.Errorf("в выводе нет %q:\n%s", want, out)
		}
	}
	if strings.Contains(out, "Подписка не активна") {
		t.Errorf("для активной подписки не должно быть предупреждения:\n%s", out)
	}
	if paidOf(t, gdb, c.ID) != "2026-11-10" {
		t.Error("show изменил данные")
	}
}

func TestShowStatuses(t *testing.T) {
	gdb := newDB(t)
	for _, tc := range []struct {
		name   string
		paid   *time.Time
		status string
		date   string
	}{
		{"К1", utc(2026, 11, 9), "expired", "2026-11-09"},
		{"К2", nil, "none", "не задано"},
		{"К3", utc(2026, 11, 11), "active", "2026-11-11"},
	} {
		c := client(t, gdb, tc.name, tc.paid)
		_, out, _, _ := exec(t, gdb, "show", "--client", c.ID.String())
		if !strings.Contains(out, "Статус: "+tc.status) || !strings.Contains(out, "Оплачено до: "+tc.date) {
			t.Errorf("%s:\n%s", tc.name, out)
		}
		if tc.status != "active" && !strings.Contains(out, "subscription_inactive") {
			t.Errorf("%s: нет предупреждения о закрытом доступе:\n%s", tc.name, out)
		}
	}
}

// set меняет только paid_until этого клиента; остальные клиенты и остальные поля не затронуты.
func TestSetChangesOnlyThatClient(t *testing.T) {
	gdb := newDB(t)
	target := client(t, gdb, "Целевой", nil)
	other := client(t, gdb, "Другой", utc(2026, 12, 1))
	before := models.Client{}
	gdb.First(&before, "id = ?", target.ID)

	code, out, errOut, _ := exec(t, gdb, "set", "--client", target.ID.String(), "--until", "2026-12-10")
	if code != 0 || errOut != "" {
		t.Fatalf("код %d, ошибки %q", code, errOut)
	}
	if paidOf(t, gdb, target.ID) != "2026-12-10" {
		t.Errorf("paid_until клиента: %q", paidOf(t, gdb, target.ID))
	}
	if paidOf(t, gdb, other.ID) != "2026-12-01" {
		t.Errorf("затронут другой клиент: %q", paidOf(t, gdb, other.ID))
	}
	var after models.Client
	gdb.First(&after, "id = ?", target.ID)
	if after.Name != before.Name || after.Industry != before.Industry || !after.CreatedAt.Equal(before.CreatedAt) {
		t.Errorf("изменились другие поля клиента: %+v -> %+v", before, after)
	}
	for _, want := range []string{"Было: оплачено до не задано", "Оплачено до: 2026-12-10", "Статус: active"} {
		if !strings.Contains(out, want) {
			t.Errorf("в выводе нет %q:\n%s", want, out)
		}
	}
	// повторный set меняет дату и показывает прежнюю
	_, out, _, _ = exec(t, gdb, "set", "--client", target.ID.String(), "--until", "2026-11-09")
	if !strings.Contains(out, "Было: оплачено до 2026-12-10") || !strings.Contains(out, "Статус: expired") {
		t.Errorf("второй set:\n%s", out)
	}
}

func TestSetAcceptsLeapDayAndPast(t *testing.T) {
	gdb := newDB(t)
	c := client(t, gdb, "К", nil)
	for _, d := range []string{"2028-02-29", "2020-01-01"} {
		if code, _, errOut, _ := exec(t, gdb, "set", "--client", c.ID.String(), "--until", d); code != 0 {
			t.Fatalf("%s: код %d, %s", d, code, errOut)
		}
		if paidOf(t, gdb, c.ID) != d {
			t.Errorf("записано %q, ожидалось %s", paidOf(t, gdb, c.ID), d)
		}
	}
}

func TestClear(t *testing.T) {
	gdb := newDB(t)
	c := client(t, gdb, "К", utc(2026, 12, 1))
	other := client(t, gdb, "Другой", utc(2026, 12, 2))
	code, out, _, _ := exec(t, gdb, "clear", "--client", c.ID.String())
	if code != 0 || paidOf(t, gdb, c.ID) != "" || paidOf(t, gdb, other.ID) != "2026-12-02" {
		t.Fatalf("код %d, paid=%q, other=%q", code, paidOf(t, gdb, c.ID), paidOf(t, gdb, other.ID))
	}
	if !strings.Contains(out, "Было: оплачено до 2026-12-01") || !strings.Contains(out, "Статус: none") {
		t.Errorf("вывод clear:\n%s", out)
	}
}

func TestUnknownClient(t *testing.T) {
	gdb := newDB(t)
	c := client(t, gdb, "К", utc(2026, 12, 1))
	missing := uuid.New().String()
	for _, args := range [][]string{
		{"show", "--client", missing},
		{"set", "--client", missing, "--until", "2026-12-10"},
		{"clear", "--client", missing},
	} {
		code, _, errOut, _ := exec(t, gdb, args...)
		if code != 1 || !strings.Contains(errOut, "не найден") {
			t.Errorf("%v: код %d, ошибки %q", args, code, errOut)
		}
	}
	if paidOf(t, gdb, c.ID) != "2026-12-01" {
		t.Error("у существующего клиента что-то изменилось")
	}
}

// Неверное использование: код 2, к базе не обращаемся.
func TestUsageErrors(t *testing.T) {
	gdb := newDB(t)
	id := uuid.New().String()
	cases := [][]string{
		{},
		{"nope"},
		{"show"},
		{"show", "--client", "не-uuid"},
		{"show", "--client", id, "лишнее"},
		{"set", "--client", id},
		{"set", "--until", "2026-12-10"},
		{"set", "--client", id, "--until", "2026-02-30"},
		{"set", "--client", id, "--until", "10.12.2026"},
		{"set", "--client", id, "--until", "2026-12-10T00:00:00Z"},
		{"set", "--client", id, "--until", ""},
		{"show", "--client", id, "--until", "2026-12-10"},
		{"clear", "--client", id, "--until", "2026-12-10"},
		{"set", "--client", id, "--unknown", "x"},
	}
	for _, args := range cases {
		code, _, errOut, calls := exec(t, gdb, args...)
		if code != 2 || calls != 0 || !strings.Contains(errOut, "Использование") {
			t.Errorf("%q: код %d, обращений к базе %d, ошибки %q", args, code, calls, errOut)
		}
	}
	if code, out, _, calls := exec(t, gdb, "help"); code != 0 || calls != 0 || !strings.Contains(out, "Использование") {
		t.Errorf("help: код %d, обращений %d", code, calls)
	}
}

// Вывод и ошибки не содержат пароль и пользователя подключения; ошибка подключения не показывает текст драйвера.
func TestOutputHasNoCredentials(t *testing.T) {
	gdb := newDB(t)
	c := client(t, gdb, "К", nil)
	_, out, errOut, _ := exec(t, gdb, "set", "--client", c.ID.String(), "--until", "2026-12-10")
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
	if code := run([]string{"show", "--client", c.ID.String()}, &o, &e, bad, now); code != 1 || !strings.Contains(e.String(), "не удалось подключиться") {
		t.Errorf("ошибка подключения: код %d, %q", code, e.String())
	}
}

// Устаревшая схема (нет колонки paid_until): понятное сообщение без текста ошибки базы, ничего не меняется.
func TestOldSchemaMessage(t *testing.T) {
	gdb := newDB(t)
	c := client(t, gdb, "К", nil)
	if err := gdb.Exec("ALTER TABLE clients DROP COLUMN paid_until").Error; err != nil {
		t.Fatal(err)
	}
	for _, args := range [][]string{
		{"show", "--client", c.ID.String()},
		{"set", "--client", c.ID.String(), "--until", "2026-12-10"},
	} {
		code, _, errOut, _ := exec(t, gdb, args...)
		if code != 1 || !strings.Contains(errOut, "paid_until") || !strings.Contains(errOut, "сервера или issuecode") {
			t.Errorf("%v: код %d, ошибки %q", args, code, errOut)
		}
		if strings.Contains(errOut, "SQLSTATE") && !strings.Contains(errOut, "устарела") {
			t.Errorf("текст ошибки базы: %q", errOut)
		}
	}
}

// Каждая ошибка использования называет свою причину: «не указан клиент» не подменяется «клиент не UUID» (оба дают код 2).
func TestUsageErrorReasons(t *testing.T) {
	gdb := newDB(t)
	id := uuid.New().String()
	for _, tc := range []struct {
		args []string
		want string
	}{
		{[]string{"show"}, "--client обязателен"},
		{[]string{"clear"}, "--client обязателен"},
		{[]string{"show", "--client", "не-uuid"}, "--client должен быть UUID"},
		{[]string{"set", "--client", id}, "--until обязателен"},
		{[]string{"set", "--client", id, "--until", "2026-02-30"}, "--until:"},
		{[]string{"show", "--client", id, "лишнее"}, "лишние аргументы"},
		{[]string{}, "не указана команда"},
		{[]string{"nope"}, "неизвестная команда"},
	} {
		code, _, errOut, calls := exec(t, gdb, tc.args...)
		if code != 2 || calls != 0 || !strings.Contains(errOut, tc.want) {
			t.Errorf("%q: код %d, обращений %d, ошибки %q; ожидалось «%s»", tc.args, code, calls, errOut, tc.want)
		}
	}
}

// «Было» печатается только там, где что-то меняется (set, clear), не у show.
func TestWasLineOnlyForChanges(t *testing.T) {
	gdb := newDB(t)
	c := client(t, gdb, "К", utc(2026, 11, 20))
	id := c.ID.String()
	for _, tc := range []struct {
		args    []string
		wantWas bool
	}{
		{[]string{"show", "--client", id}, false},
		{[]string{"set", "--client", id, "--until", "2026-12-01"}, true},
		{[]string{"clear", "--client", id}, true},
	} {
		code, out, _, _ := exec(t, gdb, tc.args...)
		if code != 0 {
			t.Fatalf("%v: код %d", tc.args, code)
		}
		if got := strings.Contains(out, "Было:"); got != tc.wantWas {
			t.Errorf("%v: строка «Было» есть=%v, ожидалось %v:\n%s", tc.args, got, tc.wantWas, out)
		}
	}
}

// Текст ошибки базы (в нём значения запроса и параметры подключения) не печатается ни для обычной ошибки, ни для ошибки
// Postgres: только фиксированная фраза и SQLSTATE.
func TestDatabaseErrorTextIsNeverPrinted(t *testing.T) {
	const secret = "SECRET-TEXT-7f3a"
	gdb := newDB(t)
	c := client(t, gdb, "К", nil)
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
	if err := gdb.Callback().Raw().Before("gorm:raw").Register(name, inject); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = gdb.Callback().Query().Remove(name)
		_ = gdb.Callback().Row().Remove(name)
		_ = gdb.Callback().Raw().Remove(name)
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
		for _, args := range [][]string{
			{"show", "--client", c.ID.String()},
			{"set", "--client", c.ID.String(), "--until", "2026-12-10"},
		} {
			code, out, errOut, _ := exec(t, gdb, args...)
			if code != 1 {
				t.Errorf("%s, %v: код %d, ожидался 1", tc.name, args, code)
			}
			if strings.Contains(out+errOut, secret) {
				t.Errorf("%s, %v: в выводе текст ошибки базы:\n%s%s", tc.name, args, out, errOut)
			}
			if !strings.Contains(errOut, tc.want) {
				t.Errorf("%s, %v: в ошибках нет «%s»: %q", tc.name, args, tc.want, errOut)
			}
		}
	}
}

// Имя клиента печатается очищенным: управляющие знаки (в том числе ESC) терминал не получает.
func TestClientNameIsSanitized(t *testing.T) {
	gdb := newDB(t)
	c := client(t, gdb, "ООО\x1b[31m Красный\r\nвторая строка", nil)
	_, out, _, _ := exec(t, gdb, "show", "--client", c.ID.String())
	if strings.ContainsAny(out, "\x1b\r") {
		t.Errorf("в выводе управляющие знаки: %q", out)
	}
	if !strings.Contains(out, "Красный") {
		t.Errorf("имя клиента пропало:\n%s", out)
	}
}
