package main

import (
	"bytes"
	"encoding/json"
	"flag"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/dbidentity"
	"assistant-backend/internal/import1c"
	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Выдуманные данные: «Клиент А», суммы условные, пароль в строках подключения синтетический.

type env struct {
	db     *gorm.DB
	dsn    string
	dir    string
	client uuid.UUID
}

func str(s string) *string { return &s }

func entry(seq int, date, dt, kt string, kop int64, sd, sk string) import1c.Entry {
	kind := func(c string) string {
		if c == "000" {
			return import1c.KindOpening
		}
		return import1c.KindBalance
	}
	e := import1c.Entry{Seq: seq, Date: date, Dt: str(dt), Kt: str(kt), DtKind: kind(dt), KtKind: kind(kt), Amount: &kop}
	if sd != "" {
		e.SDt[0] = str(sd)
	}
	if sk != "" {
		e.SKt[0] = str(sk)
	}
	return e
}

// writeBook пишет книгу и отчёт сверки (с подходящим отпечатком) в каталог клиента.
func writeBook(t *testing.T, dir string, entries []import1c.Entry) string {
	t.Helper()
	var buf bytes.Buffer
	for _, e := range entries {
		b, err := json.Marshal(e)
		if err != nil {
			t.Fatal(err)
		}
		buf.Write(b)
		buf.WriteByte('\n')
	}
	path := filepath.Join(dir, "ledger.jsonl")
	if err := os.WriteFile(path, buf.Bytes(), 0o600); err != nil {
		t.Fatal(err)
	}
	_, sha, err := import1c.ReadLedger(path)
	if err != nil {
		t.Fatal(err)
	}
	recon := "Книга проводок: sha256 " + sha + ", строк " + string(rune('0'+len(entries)%10)) + "\nИТОГ: сошлось\n"
	if err := os.WriteFile(filepath.Join(dir, "recon_report.md"), []byte(recon), 0o600); err != nil {
		t.Fatal(err)
	}
	return sha
}

func book(extra ...import1c.Entry) []import1c.Entry {
	es := []import1c.Entry{
		entry(1, "2025-12-31", "51", "000", 50000000, "", ""),
		entry(5, "2025-12-15", "50.01", "90.01.1", 700000, "", "Розничная торговля"),
		entry(6, "2025-12-31", "90.01.1", "90.09", 700000, "", ""),
		entry(7, "2025-12-31", "90.09", "99.01.1", 700000, "", ""),
		entry(2, "2026-01-10", "50.01", "90.01.1", 3000000, "", "Розничная торговля"),
		entry(3, "2026-01-31", "90.01.1", "90.09", 3000000, "", ""),
		entry(4, "2026-01-31", "90.09", "99.01.1", 3000000, "", ""),
	}
	return append(es, extra...)
}

func setup(t *testing.T) *env {
	t.Helper()
	db, schema := testutil.NewSchemaDB(t)
	if err := appdb.Migrate(db); err != nil {
		t.Fatal(err)
	}
	if _, err := dbidentity.Init(db, models.DBRoleRehearsal); err != nil {
		t.Fatal(err)
	}
	base := os.Getenv("TEST_DATABASE_URL")
	if base == "" {
		_ = testutil.NewDB // загрузка .env тестовой базы делает testutil при первом обращении
		base = os.Getenv("TEST_DATABASE_URL")
	}
	e := &env{db: db, dsn: base + " search_path=" + schema, dir: t.TempDir()}
	t.Setenv("LOADER_DATABASE_URL", e.dsn)
	old := checkName
	checkName = func(string) error { return nil } // база теста называется *_test, настоящая проверка имени проверяется отдельно
	t.Cleanup(func() { checkName = old })
	return e
}

func (e *env) newClient(t *testing.T, args ...string) uuid.UUID {
	t.Helper()
	full := append([]string{"init", "--expect-role", "rehearsal", "--name", "Клиент А", "--industry", "розница", "--business-kind", "retail",
		"--tax-regime", "usn_income_expense", "--rate-bps", "500", "--min-tax-bps", "100", "--vat", "not_payer", "--accounting", "cash"}, args...)
	var out, errOut bytes.Buffer
	if code := run(full, &out, &errOut); code != 0 {
		t.Fatalf("init: %d %s", code, errOut.String())
	}
	var c models.Client
	if err := e.db.Where("kind = ?", models.ClientKindReal).First(&c).Error; err != nil {
		t.Fatal(err)
	}
	e.client = c.ID
	return c.ID
}

func (e *env) load(t *testing.T, args ...string) (int, string, string) {
	t.Helper()
	full := append([]string{"load", "--expect-role", "rehearsal", "--client", e.client.String(), "--dir", e.dir, "--no-backup-check", "--today", "2026-02-05"}, args...)
	var out, errOut bytes.Buffer
	code := run(full, &out, &errOut)
	return code, out.String(), errOut.String()
}

func TestInitCreatesARealClientWithProfiles(t *testing.T) {
	e := setup(t)
	id := e.newClient(t)
	var c models.Client
	if err := e.db.First(&c, "id = ?", id).Error; err != nil || c.Kind != models.ClientKindReal {
		t.Fatalf("клиент: %+v %v", c, err)
	}
	var tp models.TaxProfile
	if err := e.db.Where("client_id = ?", id).First(&tp).Error; err != nil || tp.Regime != models.TaxRegimeUSNIncomeExpense || tp.RateBps != 500 {
		t.Errorf("налоговый профиль: %+v %v", tp, err)
	}
	var cp models.ClientProfile
	if err := e.db.Where("client_id = ?", id).First(&cp).Error; err != nil || cp.BusinessKind != "retail" || cp.AccountingMethod != "cash" {
		t.Errorf("профиль клиента: %+v %v", cp, err)
	}
	if c.PaidUntil != nil {
		t.Error("подписка не должна выдаваться загрузчиком")
	}
	var out, errOut bytes.Buffer
	args := []string{"init", "--expect-role", "rehearsal", "--name", "Клиент А", "--business-kind", "retail", "--tax-regime", "usn_income_expense", "--rate-bps", "500", "--accounting", "cash"}
	if code := run(args, &out, &errOut); code != 1 || strings.Contains(out.String()+errOut.String(), "Клиент А") {
		t.Errorf("повторное имя: %d %q (название в вывод не попадает)", code, out.String()+errOut.String())
	}
}

func TestInitRefusesBadArguments(t *testing.T) {
	e := setup(t)
	good := []string{"init", "--expect-role", "rehearsal", "--name", "Клиент А", "--business-kind", "retail", "--tax-regime", "usn_income_expense", "--rate-bps", "500", "--accounting", "cash"}
	cases := map[string][]string{
		"без имени":      {"init", "--expect-role", "rehearsal", "--business-kind", "retail", "--tax-regime", "usn_income_expense", "--rate-bps", "500", "--accounting", "cash"},
		"без ставки":     {"init", "--expect-role", "rehearsal", "--name", "А", "--business-kind", "retail", "--tax-regime", "usn_income_expense", "--accounting", "cash"},
		"плохой режим":   append(append([]string{}, good...), "--tax-regime", "nonsense"),
		"плохой вид":     append(append([]string{}, good...), "--business-kind", "nonsense"),
		"плохой НДС":     append(append([]string{}, good...), "--vat", "maybe"),
		"боевая роль":    append(append([]string{}, good...), "--expect-role", "prod"),
		"роль не задана": append(append([]string{}, good...), "--expect-role", ""),
	}
	for name, args := range cases {
		var out, errOut bytes.Buffer
		code := run(args, &out, &errOut)
		if code == 0 {
			t.Errorf("%s: код 0", name)
		}
		if (name == "без имени" || name == "без ставки") && (code != 2 || !strings.Contains(errOut.String(), "init требует")) {
			t.Errorf("%s: код %d %q (нужен отказ запуска, не ошибка значения)", name, code, errOut.String())
		}
	}
	var n int64
	e.db.Model(&models.Client{}).Count(&n)
	if n != 0 {
		t.Errorf("отказы создали клиентов: %d", n)
	}
}

func TestLoadFirstThenAlreadyLoadedThenConfirm(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	sha1 := writeBook(t, e.dir, book())
	code, out, errOut := e.load(t)
	if code != 0 || !strings.Contains(out, "записано") {
		t.Fatalf("первая загрузка: %d %s %s", code, out, errOut)
	}
	var runs []models.LoadRun
	e.db.Where("client_id = ?", e.client).Find(&runs)
	if len(runs) != 1 || runs[0].LedgerSHA != sha1 || !runs[0].Cutoff.Equal(time.Date(2026, 1, 31, 0, 0, 0, 0, time.UTC)) {
		t.Fatalf("журнал: %+v", runs)
	}
	var incomes []models.Income
	e.db.Where("client_id = ?", e.client).Find(&incomes)
	if len(incomes) == 0 || incomes[len(incomes)-1].Date.Year() != 2026 {
		t.Errorf("даты без сдвига: %+v", incomes)
	}
	var stores int64
	e.db.Model(&models.Store{}).Where("client_id = ?", e.client).Count(&stores)
	if stores != 0 {
		t.Errorf("тестовая разбивка по магазинам не должна создаваться: %d", stores)
	}
	if st, err := os.Stat(filepath.Join(e.dir, "load_report.md")); err != nil || st.Mode().Perm() != 0o600 {
		t.Errorf("отчёт: %v", err)
	}
	// повтор той же книги
	code, out, _ = e.load(t)
	if code != 0 || !strings.Contains(out, "уже загружено") {
		t.Errorf("повтор: %d %s", code, out)
	}
	// другая книга: нужно подтверждение
	writeBook(t, e.dir, book(entry(5, "2026-01-20", "50.01", "90.01.1", 100000, "", "Розничная торговля"), entry(6, "2026-01-31", "90.01.1", "90.09", 100000, "", ""), entry(7, "2026-01-31", "90.09", "99.01.1", 100000, "", "")))
	code, _, errOut = e.load(t, "--accept-diff")
	if code != 1 || !strings.Contains(errOut, "подтвердите --confirm "+loadclient.ConfirmCode(e.client)) {
		t.Errorf("без подтверждения: %d %s", code, errOut)
	}
	code, out, errOut = e.load(t, "--accept-diff", "--confirm", loadclient.ConfirmCode(e.client))
	if code != 0 {
		t.Errorf("с подтверждением: %d %s %s", code, out, errOut)
	}
}

func TestLoadDryRunWritesNothing(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, book())
	code, out, errOut := e.load(t, "--dry-run")
	if code != 0 || !strings.Contains(out, "пробный прогон") {
		t.Fatalf("пробный: %d %s %s", code, out, errOut)
	}
	var n int64
	e.db.Model(&models.Income{}).Where("client_id = ?", e.client).Count(&n)
	var r int64
	e.db.Model(&models.LoadRun{}).Where("client_id = ?", e.client).Count(&r)
	if n != 0 || r != 0 {
		t.Errorf("пробный прогон записал: данные %d, журнал %d", n, r)
	}
	if _, err := os.Stat(filepath.Join(e.dir, "load_report.md")); err == nil {
		t.Error("пробный прогон записал отчёт")
	}
}

func TestLoadRefusesWithoutAFreshBackupUnlessSkippedOnRehearsal(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, book())
	empty := t.TempDir()
	run1 := func(extra ...string) (int, string) {
		args := append([]string{"load", "--expect-role", "rehearsal", "--client", e.client.String(), "--dir", e.dir, "--backup-dir", empty, "--today", "2026-02-05"}, extra...)
		var out, errOut bytes.Buffer
		return run(args, &out, &errOut), errOut.String()
	}
	if code, msg := run1(); code != 1 || !strings.Contains(msg, "резервной копии") {
		t.Errorf("без копии: %d %s", code, msg)
	}
	if err := os.WriteFile(filepath.Join(empty, "assistant_rehearsal.sql"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	if code, msg := run1(); code != 0 {
		t.Errorf("со свежей копией: %d %s", code, msg)
	}
}

func TestLoadRefusesInvalidClientsAndPaths(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, book())
	demo := models.Client{Name: "Демо", Kind: models.ClientKindDemo}
	if err := e.db.Create(&demo).Error; err != nil {
		t.Fatal(err)
	}
	for name, id := range map[string]string{"demo": demo.ID.String(), "нет такого": uuid.NewString()} {
		var out, errOut bytes.Buffer
		args := []string{"load", "--expect-role", "rehearsal", "--client", id, "--dir", e.dir, "--no-backup-check"}
		if code := run(args, &out, &errOut); code != 1 {
			t.Errorf("%s: код %d %s", name, code, errOut.String())
		}
	}
	for name, id := range map[string]string{"не UUID": "client-a", "пусто": "", "nil UUID": uuid.Nil.String()} {
		var out, errOut bytes.Buffer
		if code := run([]string{"load", "--expect-role", "rehearsal", "--client", id, "--dir", e.dir, "--no-backup-check"}, &out, &errOut); code != 2 {
			t.Errorf("%s: код %d", name, code)
		}
	}
	// путь внутри репозитория запрещён
	var out, errOut bytes.Buffer
	cwd, _ := os.Getwd()
	args := []string{"load", "--expect-role", "rehearsal", "--client", e.client.String(), "--dir", cwd, "--no-backup-check"}
	if code := run(args, &out, &errOut); code != 2 || !strings.Contains(errOut.String(), "внутри репозитория") {
		t.Errorf("путь в репозитории: %d %s", code, errOut.String())
	}
}

func TestRoleGuards(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, book())
	for _, role := range []string{"prod", "dev", "pilot", "", "any"} {
		var out, errOut bytes.Buffer
		args := []string{"load", "--expect-role", role, "--client", e.client.String(), "--dir", e.dir, "--no-backup-check"}
		if code := run(args, &out, &errOut); code != 1 || !strings.Contains(errOut.String(), "не пишет") {
			t.Errorf("роль %q: %d %s", role, code, errOut.String())
		}
	}
	// база с другой ролью, чем ожидает вызывающий, и база без роли
	for _, role := range []string{models.DBRoleDev, models.DBRoleProd, ""} {
		e.db.Exec("DELETE FROM db_identity")
		if role != "" {
			if _, err := dbidentity.Init(e.db, role); err != nil {
				t.Fatal(err)
			}
		}
		var out, errOut bytes.Buffer
		args := []string{"load", "--expect-role", "rehearsal", "--client", e.client.String(), "--dir", e.dir, "--no-backup-check"}
		if code := run(args, &out, &errOut); code != 1 {
			t.Errorf("роль базы %q: код %d %s", role, code, errOut.String())
		}
	}
	var n int64
	e.db.Model(&models.Income{}).Where("client_id = ?", e.client).Count(&n)
	if n != 0 {
		t.Errorf("при отказе по роли записано строк: %d", n)
	}
}

func TestStatusPrintsNoNamesOrAmounts(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, book())
	if code, _, msg := e.load(t); code != 0 {
		t.Fatalf("загрузка: %d %s", code, msg)
	}
	var out, errOut bytes.Buffer
	if code := run([]string{"status", "--expect-role", "rehearsal", "--client", e.client.String()}, &out, &errOut); code != 0 {
		t.Fatalf("status: %d %s", code, errOut.String())
	}
	text := out.String()
	for _, want := range []string{"kind real", "загрузка ", "строк:"} {
		if !strings.Contains(text, want) {
			t.Errorf("в статусе нет %q: %s", want, text)
		}
	}
	for _, bad := range []string{"Клиент А", "розница", "50000000"} {
		if strings.Contains(text, bad) {
			t.Errorf("в статусе %q", bad)
		}
	}
}

func TestOpenRefusesWrongDatabasesBeforeConnecting(t *testing.T) {
	old := checkName
	checkName = loadclient.CheckDatabaseName // настоящая проверка имени
	defer func() { checkName = old }()
	for _, name := range []string{"assistant", "assistant_pilot", "assistant_test", "postgres"} {
		t.Setenv("LOADER_DATABASE_URL", "host=127.0.0.1 user=u password=SYNTHETIC-pw dbname="+name+" port=1")
		var out, errOut bytes.Buffer
		code := run([]string{"status", "--expect-role", "rehearsal", "--client", uuid.NewString()}, &out, &errOut)
		if code != 1 || !strings.Contains(errOut.String(), "имя базы не подходит") || strings.Contains(errOut.String()+out.String(), "SYNTHETIC-pw") {
			t.Errorf("база %s: %d %q", name, code, errOut.String())
		}
	}
	t.Setenv("LOADER_DATABASE_URL", "host=db.example.test user=u password=SYNTHETIC-pw dbname=rehearsal port=1")
	var out, errOut bytes.Buffer
	if code := run([]string{"status", "--expect-role", "rehearsal", "--client", uuid.NewString()}, &out, &errOut); code != 2 || !strings.Contains(errOut.String(), "--allow-remote") {
		t.Errorf("удалённый хост: %d %q", code, errOut.String())
	}
}

func TestConfigIsNotReadFromTheWorkingDatabaseVariable(t *testing.T) {
	t.Setenv("LOADER_DATABASE_URL", "")
	t.Setenv("DATABASE_URL", "host=127.0.0.1 user=u password=SYNTHETIC-pw dbname=rehearsal port=1")
	var out, errOut bytes.Buffer
	cfg := filepath.Join(t.TempDir(), "нет.env")
	if code := run([]string{"status", "--config", cfg, "--expect-role", "rehearsal", "--client", uuid.NewString()}, &out, &errOut); code != 2 || !strings.Contains(errOut.String(), "LOADER_DATABASE_URL") {
		t.Errorf("DATABASE_URL не должна подхватываться: %d %q", code, errOut.String())
	}
	// конфиг с широкими правами отвергается
	loose := filepath.Join(t.TempDir(), "loader.env")
	if err := os.WriteFile(loose, []byte("LOADER_DATABASE_URL='host=127.0.0.1 dbname=rehearsal'\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if code := run([]string{"status", "--config", loose, "--expect-role", "rehearsal", "--client", uuid.NewString()}, &out, &errOut); code != 2 || !strings.Contains(errOut.String(), "chmod 600") {
		t.Errorf("широкие права: %d %q", code, errOut.String())
	}
}

func TestUsage(t *testing.T) {
	var out, errOut bytes.Buffer
	for _, args := range [][]string{nil, {"drop"}} {
		if code := run(args, &out, &errOut); code != 2 {
			t.Errorf("%v: %d", args, code)
		}
	}
}

func TestLoadWindowStartsAtJanuaryOfTheFirstBookYear(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, book())
	if code, _, msg := e.load(t); code != 0 {
		t.Fatalf("загрузка: %d %s", code, msg)
	}
	var incomes []models.Income
	e.db.Where("client_id = ?", e.client).Order("date").Find(&incomes)
	if len(incomes) < 2 || incomes[0].Date.Format("2006-01-02") != "2025-12-15" || incomes[len(incomes)-1].Date.Format("2006-01-02") != "2026-01-10" {
		t.Errorf("окно по умолчанию должно включать декабрь 2025: %+v", incomes)
	}
}

func TestLoadExplicitWindowAndCutoff(t *testing.T) {
	e2 := setup(t)
	e2.newClient(t)
	writeBook(t, e2.dir, book())
	if code, _, msg := e2.load(t, "--window-start", "2026-01-01", "--cutoff", "2026-01-31"); code != 0 {
		t.Fatalf("загрузка с окном: %d %s", code, msg)
	}
	var n int64
	e2.db.Model(&models.Income{}).Where("client_id = ? AND date < ?", e2.client, "2026-01-01").Count(&n)
	if n != 0 {
		t.Errorf("явное окно не учтено: строк до окна %d", n)
	}
}

func TestLoadRefusesABookWithAMismatchingReconciliation(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, book())
	recon := filepath.Join(e.dir, "recon_report.md")
	for name, body := range map[string]string{
		"другая книга":    "Книга проводок: sha256 " + strings.Repeat("0", 64) + ", строк 4\nИТОГ: сошлось\n",
		"итог не сошёлся": strings.Replace(mustRead(t, recon), "ИТОГ: сошлось", "ИТОГ: НЕ СОШЛОСЬ", 1),
	} {
		if err := os.WriteFile(recon, []byte(body), 0o600); err != nil {
			t.Fatal(err)
		}
		if code, _, msg := e.load(t); code != 2 || msg == "" {
			t.Errorf("%s: код %d %q", name, code, msg)
		}
	}
	var n int64
	e.db.Model(&models.Income{}).Where("client_id = ?", e.client).Count(&n)
	if n != 0 {
		t.Errorf("при отказе шлюза записано строк: %d", n)
	}
}

func mustRead(t *testing.T, p string) string {
	t.Helper()
	b, err := os.ReadFile(p)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestLoadRollsBackWhenTheControlFindsADifference(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, book())
	old := controlFn
	controlFn = func(en []import1c.Entry, o import1c.Options, r *import1c.Result, al *import1c.Aliases, db import1c.Rows) import1c.ControlResult {
		c := old(en, o, r, al, db)
		if len(db.Incomes) > 0 && db.Incomes[0].ID != uuid.Nil { // вызов по данным из базы (у строк есть id), не по набору в памяти
			c.Findings = append(c.Findings, import1c.Finding{})
		}
		return c
	}
	defer func() { controlFn = old }()
	code, _, msg := e.load(t)
	if code != 1 || !strings.Contains(msg, "контроль после загрузки нашёл расхождений") {
		t.Fatalf("расхождение контроля: %d %q", code, msg)
	}
	var n, r int64
	e.db.Model(&models.Income{}).Where("client_id = ?", e.client).Count(&n)
	e.db.Model(&models.LoadRun{}).Where("client_id = ?", e.client).Count(&r)
	if n != 0 || r != 0 {
		t.Errorf("после отказа контроля остались данные %d или журнал %d", n, r)
	}
	if _, err := os.Stat(filepath.Join(e.dir, "load_report.md")); err == nil {
		t.Error("при отказе контроля записан отчёт")
	}
}

func TestConfigInsideTheRepositoryIsRefused(t *testing.T) {
	t.Setenv("LOADER_DATABASE_URL", "")
	cwd, _ := os.Getwd()
	var out, errOut bytes.Buffer
	if code := run([]string{"status", "--config", filepath.Join(cwd, "loader.env"), "--expect-role", "rehearsal", "--client", uuid.NewString()}, &out, &errOut); code != 2 || !strings.Contains(errOut.String(), "внутри репозитория") {
		t.Errorf("конфиг в репозитории: %d %q", code, errOut.String())
	}
}

func TestReportIsPrivateAndHasNoNames(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, book())
	if code, _, msg := e.load(t); code != 0 {
		t.Fatalf("загрузка: %d %s", code, msg)
	}
	st, err := os.Stat(filepath.Join(e.dir, "load_report.md"))
	if err != nil || st.Mode().Perm() != 0o600 {
		t.Errorf("права отчёта: %v %v", st, err)
	}
	text := mustRead(t, filepath.Join(e.dir, "load_report.md"))
	for _, bad := range []string{"Клиент А", "Розничная торговля"} {
		if strings.Contains(text, bad) {
			t.Errorf("в отчёте %q", bad)
		}
	}
	if st, err := os.Stat(filepath.Join(e.dir, "aliases.json")); err != nil || st.Mode().Perm() != 0o600 {
		t.Errorf("права таблицы псевдонимов: %v %v", st, err)
	}
}

func TestDryRunNeedsNoBackupButARealLoadDoes(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, book())
	empty := t.TempDir()
	base := []string{"load", "--expect-role", "rehearsal", "--client", e.client.String(), "--dir", e.dir, "--backup-dir", empty, "--today", "2026-02-05"}
	var out, errOut bytes.Buffer
	if code := run(append(append([]string{}, base...), "--dry-run"), &out, &errOut); code != 0 {
		t.Errorf("пробный прогон без копии: %d %s", code, errOut.String())
	}
	if code := run(base, &out, &errOut); code != 1 {
		t.Errorf("запись без копии: %d", code)
	}
	var n int64
	e.db.Model(&models.Income{}).Where("client_id = ?", e.client).Count(&n)
	if n != 0 {
		t.Errorf("записано строк: %d", n)
	}
}

// Журнал GORM печатает неудавшийся запрос вместе со значениями (суммы и даты клиента); у загрузчика он выключен.
func TestTheDatabaseLoggerOfTheLoaderIsSilent(t *testing.T) {
	setup(t)
	fs := flag.NewFlagSet("t", flag.ContinueOnError)
	c := addCommon(fs)
	if err := fs.Parse([]string{"--expect-role", "rehearsal"}); err != nil {
		t.Fatal(err)
	}
	var errOut bytes.Buffer
	s, code := open(c, repoRoot(), &errOut)
	if s == nil {
		t.Fatalf("open: %d %s", code, errOut.String())
	}
	defer s.close()
	if s.gorm.Logger != logger.Discard {
		t.Error("журнал GORM у загрузчика должен быть выключен: он печатает значения запросов")
	}
}
