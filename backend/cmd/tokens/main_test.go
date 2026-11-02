package main

import (
	"bytes"
	"errors"
	"strings"
	"testing"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
	"assistant-backend/internal/testutil"
)

// Выдуманные значения: настоящих паролей в тестах нет.
const (
	dsnPassword = "SYNTHETIC-pass-9f3c1"
	dsnUser     = "synthetic_user"
	fakeDSN     = "host=db.example.test port=5433 user=" + dsnUser + " password=" + dsnPassword + " dbname=workdb sslmode=disable"
)

func fakeTarget(t *testing.T) db.Target {
	t.Helper()
	target, err := db.TargetOf(fakeDSN)
	if err != nil {
		t.Fatal(err)
	}
	return target
}

// connector возвращает connectFunc к готовой базе и счётчик обращений к ней.
func connector(t *testing.T, gdb *gorm.DB) (connectFunc, *int) {
	t.Helper()
	calls := 0
	target := fakeTarget(t)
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

func exec(t *testing.T, gdb *gorm.DB, args ...string) (code int, out, errOut string) {
	t.Helper()
	connect, _ := connector(t, gdb)
	var o, e bytes.Buffer
	code = run(args, &o, &e, connect)
	return code, o.String(), e.String()
}

// fixture — клиент с токенами и кодами во всех состояниях.
type fixture struct {
	db                                         *gorm.DB
	client                                     models.Client
	activeToken, revokedToken, expiredToken    uuid.UUID
	activePlain                                string
	activeCode, usedCode, revokedCode, oldCode uuid.UUID
}

func newFixture(t *testing.T) fixture {
	t.Helper()
	gdb := newDB(t)
	f := fixture{db: gdb, client: testutil.CreateClient(t, gdb, "ООО «Тёплый Дом»", "")}
	far := "now() + interval '365 days'"
	f.activePlain, f.activeToken = testutil.CreateTokenWithTimes(t, gdb, f.client.ID, testutil.TokenTimes{Expires: "now() + interval '1 hour'", Absolute: far}, false)
	_, f.revokedToken = testutil.CreateTokenWithTimes(t, gdb, f.client.ID, testutil.TokenTimes{Expires: "now() + interval '1 hour'", Absolute: far}, true)
	_, f.expiredToken = testutil.CreateTokenWithTimes(t, gdb, f.client.ID, testutil.TokenTimes{Expires: "now() - interval '1 hour'", Absolute: far}, false)
	gdb.Exec("UPDATE auth_tokens SET label = 'директор', device_label = 'iPhone' WHERE id = ?", f.activeToken)

	mk := func(expires string, used, revoked bool) uuid.UUID {
		id := uuid.New()
		usedAt, revokedAt := "NULL", "NULL"
		if used {
			usedAt = "now()"
		}
		if revoked {
			revokedAt = "now()"
		}
		q := "INSERT INTO activation_codes (id, created_at, updated_at, client_id, code_hash, label, expires_at, used_at, revoked_at) VALUES (?, now(), now(), ?, ?, 'бухгалтер', " +
			expires + ", " + usedAt + ", " + revokedAt + ")"
		if err := gdb.Exec(q, id, f.client.ID, "code-hash-"+id.String()).Error; err != nil {
			t.Fatal(err)
		}
		return id
	}
	f.activeCode = mk("now() + interval '1 hour'", false, false)
	f.usedCode = mk("now() + interval '1 hour'", true, false)
	f.revokedCode = mk("now() + interval '1 hour'", false, true)
	f.oldCode = mk("now() - interval '1 hour'", false, false)
	return f
}

func (f fixture) revokedAt(t *testing.T, id uuid.UUID, table string) bool {
	t.Helper()
	var v bool
	if err := f.db.Raw("SELECT revoked_at IS NOT NULL FROM "+table+" WHERE id = ?", id).Scan(&v).Error; err != nil {
		t.Fatal(err)
	}
	return v
}

func (f fixture) activeTokens(t *testing.T) int64 {
	t.Helper()
	var n int64
	f.db.Raw("SELECT count(*) FROM auth_tokens WHERE client_id = ? AND "+models.ActiveTokenSQL, f.client.ID).Scan(&n)
	return n
}

// Неверное использование: код 2, справка в stderr, база не открывается.
func TestUsageErrorsExitWith2AndDoNotOpenTheDatabase(t *testing.T) {
	gdb := newDB(t)
	id, other := uuid.NewString(), uuid.NewString()
	cases := map[string][]string{
		"без аргументов":                  nil,
		"неизвестная команда":             {"unknown"},
		"list: неверный UUID клиента":     {"list", "--client", "не-uuid"},
		"list: лишний аргумент":           {"list", "extra"},
		"list: неизвестный флаг":          {"list", "--bogus"},
		"list: флаг без значения":         {"list", "--client"},
		"codes: неверный UUID клиента":    {"codes", "--client", "123"},
		"codes: лишний аргумент":          {"codes", id},
		"revoke без id":                   {"revoke"},
		"revoke: неверный id":             {"revoke", "не-uuid"},
		"revoke: два id":                  {"revoke", id, other},
		"revoke: флаг после id":           {"revoke", id, "--all"},
		"revoke --all без --client":       {"revoke", "--all"},
		"revoke --all с id":               {"revoke", "--all", "--client", id, other},
		"revoke --client без --all":       {"revoke", "--client", id, other},
		"revoke --confirm-name без --all": {"revoke", "--confirm-name", "x", id},
		"revoke --all: неверный UUID":     {"revoke", "--all", "--client", "x", "--confirm-name", "y"},
		"revoke-code без id":              {"revoke-code"},
		"revoke-code: неверный id":        {"revoke-code", "x"},
		"revoke-code: два id":             {"revoke-code", id, other},
		"revoke-code: неизвестный флаг":   {"revoke-code", "--all", id},
	}
	for name, args := range cases {
		t.Run(name, func(t *testing.T) {
			connect, calls := connector(t, gdb)
			var o, e bytes.Buffer
			if code := run(args, &o, &e, connect); code != 2 {
				t.Errorf("код %d, ожидался 2", code)
			}
			if *calls != 0 {
				t.Error("база открыта при неверном использовании")
			}
			if !strings.Contains(e.String(), "Использование:") || !strings.Contains(e.String(), "Ошибка:") {
				t.Errorf("в stderr нет сообщения и справки:\n%s", e.String())
			}
			if o.Len() != 0 {
				t.Errorf("в stdout что-то напечатано: %q", o.String())
			}
		})
	}
}

func TestHelpExitsWith0(t *testing.T) {
	gdb := newDB(t)
	for _, args := range [][]string{{"--help"}, {"-h"}, {"help"}, {"list", "-h"}, {"revoke", "--help"}} {
		connect, calls := connector(t, gdb)
		var o, e bytes.Buffer
		if code := run(args, &o, &e, connect); code != 0 || *calls != 0 {
			t.Errorf("%v: код %d, обращений к базе %d", args, code, *calls)
		}
		if !strings.Contains(o.String(), "Использование:") || !strings.Contains(o.String(), "UTC") {
			t.Errorf("%v: справка не напечатана:\n%s", args, o.String())
		}
	}
}

func TestListAndCodesPrintTheDatabaseAndRows(t *testing.T) {
	f := newFixture(t)
	other := testutil.CreateClient(t, f.db, "Другой клиент", "")
	testutil.CreateTokenWithTimes(t, f.db, other.ID, testutil.TokenTimes{Expires: "now() + interval '1 hour'", Absolute: "now() + interval '365 days'"}, false)

	const header = `Работаю на: база "workdb" на db.example.test:5433`
	code, out, errOut := exec(t, f.db, "list")
	if code != 0 || errOut != "" || !strings.HasPrefix(out, header+"\n") {
		t.Fatalf("list: код %d, stderr %q, вывод:\n%s", code, errOut, out)
	}
	for _, want := range []string{"КЛИЕНТ", "ООО «Тёплый Дом»", "Другой клиент", "директор", "iPhone", "точность до суток", "активен", "отозван", "истёк"} {
		if !strings.Contains(out, want) {
			t.Errorf("list без %q:\n%s", want, out)
		}
	}

	_, out, _ = exec(t, f.db, "list", "--client", f.client.ID.String())
	if strings.Contains(out, "КЛИЕНТ") || strings.Contains(out, "Другой клиент") || !strings.Contains(out, "директор") {
		t.Errorf("list --client:\n%s", out)
	}

	code, out, _ = exec(t, f.db, "codes")
	if code != 0 || !strings.HasPrefix(out, header+"\n") || !strings.Contains(out, f.activeCode.String()) || !strings.Contains(out, "бухгалтер") {
		t.Fatalf("codes: код %d:\n%s", code, out)
	}
	for _, id := range []uuid.UUID{f.usedCode, f.revokedCode, f.oldCode} {
		if strings.Contains(out, id.String()) {
			t.Errorf("codes показывает недействующий код %s", id)
		}
	}
}

func TestRevokeTokenExitCodes(t *testing.T) {
	f := newFixture(t)
	run := func(args ...string) (int, string) {
		code, out, errOut := exec(t, f.db, args...)
		return code, out + errOut
	}
	if code, out := run("revoke", f.activeToken.String()); code != 0 || !strings.Contains(out, "Токен отозван") || !f.revokedAt(t, f.activeToken, "auth_tokens") {
		t.Fatalf("активный: код %d:\n%s", code, out)
	}
	if code, out := run("revoke", f.activeToken.String()); code != 0 || !strings.Contains(out, "уже отозван") {
		t.Errorf("повторный: код %d:\n%s", code, out)
	}
	if code, out := run("revoke", f.expiredToken.String()); code != 0 || !strings.Contains(out, "уже истёк") || f.revokedAt(t, f.expiredToken, "auth_tokens") {
		t.Errorf("истёкший: код %d:\n%s", code, out)
	}
	if code, out := run("revoke", uuid.NewString()); code != 1 || !strings.Contains(out, "не найден") {
		t.Errorf("неизвестный: код %d:\n%s", code, out)
	}
}

func TestRevokeCodeExitCodes(t *testing.T) {
	f := newFixture(t)
	run := func(id uuid.UUID) (int, string) {
		code, out, errOut := exec(t, f.db, "revoke-code", id.String())
		return code, out + errOut
	}
	if code, out := run(f.activeCode); code != 0 || !strings.Contains(out, "Код отозван") || !f.revokedAt(t, f.activeCode, "activation_codes") {
		t.Fatalf("действующий: код %d:\n%s", code, out)
	}
	if code, out := run(f.usedCode); code != 1 || !strings.Contains(out, "Отзывайте токен") || f.revokedAt(t, f.usedCode, "activation_codes") {
		t.Errorf("использованный: код %d:\n%s", code, out)
	}
	if code, out := run(f.revokedCode); code != 0 || !strings.Contains(out, "уже отозван") {
		t.Errorf("ранее отозванный: код %d:\n%s", code, out)
	}
	if code, out := run(f.oldCode); code != 0 || !strings.Contains(out, "уже истёк") || f.revokedAt(t, f.oldCode, "activation_codes") {
		t.Errorf("просроченный: код %d:\n%s", code, out)
	}
	if code, out := run(uuid.New()); code != 1 || !strings.Contains(out, "не найден") {
		t.Errorf("неизвестный: код %d:\n%s", code, out)
	}
}

func TestRevokeAllNeedsTheExactClientName(t *testing.T) {
	f := newFixture(t)
	testutil.CreateTokenWithTimes(t, f.db, f.client.ID, testutil.TokenTimes{Expires: "now() + interval '1 hour'", Absolute: "now() + interval '365 days'"}, false)
	if got := f.activeTokens(t); got != 2 {
		t.Fatalf("исходно активных токенов %d", got)
	}
	cid := f.client.ID.String()

	code, out, errOut := exec(t, f.db, "revoke", "--all", "--client", cid)
	if code != 1 || f.activeTokens(t) != 2 || !strings.Contains(out, "активных токенов 2") || !strings.Contains(errOut, "Ничего не изменено") {
		t.Errorf("без подтверждения: код %d, stdout %q, stderr %q", code, out, errOut)
	}
	for _, wrong := range []string{"ооо «тёплый дом»", "ООО «Тёплый Дом» ", "ООО", "Другой"} {
		code, _, errOut = exec(t, f.db, "revoke", "--all", "--client", cid, "--confirm-name", wrong)
		if code != 1 || f.activeTokens(t) != 2 || !strings.Contains(errOut, "Ничего не изменено") {
			t.Errorf("подтверждение %q: код %d, активных %d, stderr %q", wrong, code, f.activeTokens(t), errOut)
		}
	}
	code, out, _ = exec(t, f.db, "revoke", "--all", "--client", uuid.NewString(), "--confirm-name", "x")
	if code != 1 {
		t.Errorf("неизвестный клиент: код %d:\n%s", code, out)
	}

	code, out, errOut = exec(t, f.db, "revoke", "--all", "--client", cid, "--confirm-name", "ООО «Тёплый Дом»")
	if code != 0 || errOut != "" || !strings.Contains(out, "Отозвано токенов: 2") || f.activeTokens(t) != 0 {
		t.Errorf("точное имя: код %d, активных %d, stdout %q, stderr %q", code, f.activeTokens(t), out, errOut)
	}
	if f.revokedAt(t, f.expiredToken, "auth_tokens") {
		t.Error("истёкший токен помечен отозванным")
	}
	code, out, _ = exec(t, f.db, "revoke", "--all", "--client", cid, "--confirm-name", "ООО «Тёплый Дом»")
	if code != 0 || !strings.Contains(out, "Отозвано токенов: 0") {
		t.Errorf("повтор: код %d:\n%s", code, out)
	}
}

// Сбои базы и подключения: код 1, текст ошибки драйвера не печатается.
func TestDatabaseFailures(t *testing.T) {
	t.Run("безопасная ошибка подключения печатается", func(t *testing.T) {
		var o, e bytes.Buffer
		code := run([]string{"list"}, &o, &e, func() (*gorm.DB, db.Target, error) {
			return nil, db.Target{}, safeError("не удалось подключиться к базе (тест)")
		})
		if code != 1 || !strings.Contains(e.String(), "не удалось подключиться к базе (тест)") {
			t.Errorf("код %d, stderr %q", code, e.String())
		}
	})
	t.Run("чужая ошибка подключения не печатается", func(t *testing.T) {
		var o, e bytes.Buffer
		code := run([]string{"list"}, &o, &e, func() (*gorm.DB, db.Target, error) {
			return nil, db.Target{}, errors.New("dial tcp: password=" + dsnPassword + " user=" + dsnUser)
		})
		if code != 1 || strings.Contains(e.String()+o.String(), dsnPassword) || strings.Contains(e.String()+o.String(), dsnUser) {
			t.Errorf("код %d, вывод %q %q", code, o.String(), e.String())
		}
	})
	t.Run("закрытое соединение", func(t *testing.T) {
		gdb := newDB(t)
		sqlDB, _ := gdb.DB()
		sqlDB.Close()
		code, out, errOut := exec(t, gdb, "list")
		if code != 1 || !strings.Contains(errOut, "Ошибка базы данных") || strings.Contains(out+errOut, "closed") {
			t.Errorf("код %d, stdout %q, stderr %q", code, out, errOut)
		}
	})
	t.Run("устаревшая схема", func(t *testing.T) {
		gdb, _ := testutil.NewSchemaDB(t) // без Migrate: таблиц нет
		code, _, errOut := exec(t, gdb, "list")
		if code != 1 || !strings.Contains(errOut, "Схема базы устарела") || !strings.Contains(errOut, "tokens схему не меняет") {
			t.Errorf("код %d, stderr %q", code, errOut)
		}
		var tables int64
		gdb.Raw("SELECT count(*) FROM pg_tables WHERE schemaname = current_schema()").Scan(&tables)
		if tables != 0 {
			t.Errorf("команда создала таблицы: %d (Migrate не должен вызываться)", tables)
		}
	})
}

// Подключение из окружения: ни пароль, ни пользователь не попадают в вывод при любых ошибках.
func TestConnectFromConfigNeverPrintsCredentials(t *testing.T) {
	cases := map[string]string{
		"не задан":              "",
		"не разбирается":        "host=h password=" + dsnPassword + " user=" + dsnUser + " port=notaport",
		"URL не разбирается":    "postgres://" + dsnUser + ":" + dsnPassword + "@h:badport/d",
		"недоступная база":      "host=127.0.0.1 port=1 user=" + dsnUser + " password=" + dsnPassword + " dbname=workdb sslmode=disable connect_timeout=2",
		"недоступная база, URL": "postgres://" + dsnUser + ":" + dsnPassword + "@127.0.0.1:1/workdb?sslmode=disable&connect_timeout=2",
	}
	for name, dsn := range cases {
		t.Run(name, func(t *testing.T) {
			t.Setenv("DATABASE_URL", dsn)
			var o, e bytes.Buffer
			code := run([]string{"list"}, &o, &e, connectFromConfig)
			all := o.String() + e.String()
			if code != 1 {
				t.Errorf("код %d, вывод:\n%s", code, all)
			}
			for _, secret := range []string{dsnPassword, dsnUser} {
				if strings.Contains(all, secret) {
					t.Errorf("в выводе есть %q:\n%s", secret, all)
				}
			}
			if dsn != "" && !strings.Contains(all, "Ошибка:") {
				t.Errorf("сообщение об ошибке не напечатано:\n%s", all)
			}
		})
	}
}

// Весь вывод всех команд, включая ошибки и неверное использование, не содержит хэшей, кодов, токенов,
// пароля и пользователя из DSN, pepper.
func TestNoSecretsInAnyOutput(t *testing.T) {
	f := newFixture(t)
	gdb := f.db
	cid := f.client.ID.String()

	// Метки-хэши: у части строк подставлены явные значения, у части остались настоящие хэши.
	const tokenSentinel, codeSentinel = "SENTINEL-TOKEN-HASH-0001", "SENTINEL-CODE-HASH-0001"
	gdb.Exec("UPDATE auth_tokens SET token_hash = ? WHERE id = ?", tokenSentinel, f.activeToken)
	gdb.Exec("UPDATE activation_codes SET code_hash = ? WHERE id = ?", codeSentinel, f.activeCode)
	plainCode, err := security.GenerateActivationCode()
	if err != nil {
		t.Fatal(err)
	}
	realCodeHash := security.Hash(security.NormalizeActivationCode(plainCode), testutil.Pepper)
	gdb.Exec("UPDATE activation_codes SET code_hash = ? WHERE id = ?", realCodeHash, f.usedCode)
	var realTokenHash string
	gdb.Raw("SELECT token_hash FROM auth_tokens WHERE id = ?", f.revokedToken).Scan(&realTokenHash)

	forbidden := map[string]string{
		"метка-хэш токена": tokenSentinel, "метка-хэш кода": codeSentinel, "настоящий хэш кода": realCodeHash,
		"настоящий хэш токена": realTokenHash, "открытый токен": f.activePlain, "открытый код": plainCode,
		"открытый код без дефисов": strings.ReplaceAll(plainCode, "-", ""), "хэш открытого токена": security.Hash(f.activePlain, testutil.Pepper),
		"пароль из DSN": dsnPassword, "пользователь из DSN": dsnUser, "pepper": testutil.Pepper,
	}

	var all bytes.Buffer
	add := func(args ...string) {
		_, out, errOut := exec(t, gdb, args...)
		all.WriteString(out)
		all.WriteString(errOut)
	}
	for _, args := range [][]string{
		nil, {"unknown"}, {"--help"}, {"list"}, {"list", "--client", cid}, {"list", "--client", "x"},
		{"codes"}, {"codes", "--client", cid}, {"codes", "--client", uuid.NewString()},
		{"revoke"}, {"revoke", "не-uuid"}, {"revoke", uuid.NewString()}, {"revoke", f.expiredToken.String()},
		{"revoke", f.revokedToken.String()}, {"revoke", f.activeToken.String()},
		{"revoke", "--all"}, {"revoke", "--all", "--client", cid}, {"revoke", "--all", "--client", cid, "--confirm-name", "неверное"},
		{"revoke", "--all", "--client", uuid.NewString(), "--confirm-name", "x"},
		{"revoke", "--all", "--client", cid, "--confirm-name", "ООО «Тёплый Дом»"},
		{"revoke-code"}, {"revoke-code", "x"}, {"revoke-code", uuid.NewString()}, {"revoke-code", f.usedCode.String()},
		{"revoke-code", f.oldCode.String()}, {"revoke-code", f.revokedCode.String()}, {"revoke-code", f.activeCode.String()},
	} {
		add(args...)
	}
	// Сбои: чужая ошибка подключения с секретами в тексте, закрытое соединение, окружение с паролем.
	{
		var o, e bytes.Buffer
		run([]string{"list"}, &o, &e, func() (*gorm.DB, db.Target, error) {
			return nil, db.Target{}, errors.New("password=" + dsnPassword + " user=" + dsnUser)
		})
		all.WriteString(o.String() + e.String())
	}
	{
		broken := testutil.NewExtraConn(t) // второй NewSchemaDB в том же тесте ждал бы собственный лок
		sqlDB, _ := broken.DB()
		sqlDB.Close()
		connect, _ := connector(t, broken)
		var o, e bytes.Buffer
		run([]string{"list"}, &o, &e, connect)
		all.WriteString(o.String() + e.String())
	}
	for _, dsn := range []string{
		"host=h password=" + dsnPassword + " user=" + dsnUser + " port=notaport",
		"host=127.0.0.1 port=1 user=" + dsnUser + " password=" + dsnPassword + " dbname=workdb connect_timeout=2",
	} {
		t.Setenv("DATABASE_URL", dsn)
		var o, e bytes.Buffer
		run([]string{"list"}, &o, &e, connectFromConfig)
		all.WriteString(o.String() + e.String())
	}
	// Собранный вывод должен быть непустым и содержать нужное: иначе тест ничего не проверяет.
	text := all.String()
	if len(text) < 2000 || !strings.Contains(text, "Токен отозван") || !strings.Contains(text, "Использование:") || !strings.Contains(text, "Ошибка") {
		t.Fatalf("собрано мало вывода (%d байт), тест бессмыслен", len(text))
	}
	for name, secret := range forbidden {
		if strings.Contains(text, secret) {
			t.Errorf("в выводе команд есть %s (%q)", name, secret)
		}
	}
}
