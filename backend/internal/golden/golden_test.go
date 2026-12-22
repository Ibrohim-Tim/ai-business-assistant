package golden

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"testing"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/clientprofile"
	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/import1c"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

const realRoot = "scenarios"

// copyScenarios копирует каталог сценариев во временный, чтобы менять файлы, не трогая настоящие.
func copyScenarios(t *testing.T) string {
	t.Helper()
	dst := t.TempDir()
	err := filepath.WalkDir(realRoot, func(p string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, _ := filepath.Rel(realRoot, p)
		if d.IsDir() {
			return os.MkdirAll(filepath.Join(dst, rel), 0o755)
		}
		b, err := os.ReadFile(p)
		if err != nil {
			return err
		}
		return os.WriteFile(filepath.Join(dst, rel), b, 0o644)
	})
	if err != nil {
		t.Fatal(err)
	}
	return dst
}

// rewriteManifest пересчитывает манифест каталога root (как делает scripts/golden_check.py update), чтобы проверить сам раннер, а не охрану.
func rewriteManifest(t *testing.T, root string) {
	t.Helper()
	var paths []string
	sums := map[string]string{}
	_ = filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		rel, _ := filepath.Rel(root, p)
		rel = filepath.ToSlash(rel)
		if rel == ManifestName || rel == "CHANGES.md" {
			return nil
		}
		b, _ := os.ReadFile(p)
		s := sha256.Sum256(b)
		sums[rel] = hex.EncodeToString(s[:])
		paths = append(paths, rel)
		return nil
	})
	sort.Strings(paths)
	var buf bytes.Buffer
	for _, p := range paths {
		buf.WriteString(sums[p] + "  " + p + "\n")
	}
	if err := os.WriteFile(filepath.Join(root, ManifestName), buf.Bytes(), 0o644); err != nil {
		t.Fatal(err)
	}
}

func migrate(db *gorm.DB) error { return appdb.Migrate(db) }

func isolated(t *testing.T) *gorm.DB {
	t.Helper()
	db, _ := testutil.NewSchemaDB(t)
	if err := migrate(db); err != nil {
		t.Fatal(err)
	}
	return db
}

func mustLoad(t *testing.T, root, id string) Scenario {
	t.Helper()
	sc, err := Load(filepath.Join(root, id))
	if err != nil {
		t.Fatal(err)
	}
	return sc
}

const fullID = "usn_income_rate_change"

func TestAllScenariosMatchTheirExpectedNumbers(t *testing.T) {
	db := isolated(t)
	ids, err := List(realRoot)
	if err != nil || len(ids) < 6 || len(ids) > 10 {
		t.Fatalf("сценариев %d (нужно 6–10): %v %v", len(ids), ids, err)
	}
	full, stubs, checks := 0, 0, 0
	for _, id := range ids {
		sc := mustLoad(t, realRoot, id)
		rows, err := Run(context.Background(), db, realRoot, sc)
		if err != nil {
			t.Fatalf("%s: %v", id, err)
		}
		if sc.Status == StatusStub {
			stubs++
			if len(rows) != 0 {
				t.Errorf("%s: у заготовки есть проверки", id)
			}
			continue
		}
		full++
		for _, r := range rows {
			checks++
			if !r.OK || r.Err != "" {
				t.Errorf("%s/%s: ожидалось %d, получено %d %s", r.Scenario, r.Check, r.Expected, r.Got, r.Err)
			}
			if r.Independent {
				t.Errorf("%s/%s: числа помечены проверенными независимо, но их не считала отдельная сессия", r.Scenario, r.Check)
			}
		}
	}
	if full != 2 || stubs != len(ids)-2 || checks < 60 {
		t.Errorf("полных %d, заготовок %d, проверок %d", full, stubs, checks)
	}
}

func TestStubsHaveNoNumbersAndFullClientsAreFictional(t *testing.T) {
	big := regexp.MustCompile(`\d{4,}`)
	fiction := regexp.MustCompile(`^Клиент [А-Я] \(эталон\)$`)
	fullNames := map[string]string{}
	ids, _ := List(realRoot)
	future := 0
	for _, id := range ids {
		sc := mustLoad(t, realRoot, id)
		if sc.Future {
			future++
		}
		switch sc.Status {
		case StatusStub:
			if big.MatchString(sc.Description) || big.MatchString(sc.Title) {
				t.Errorf("%s: в заготовке числа с четырьмя цифрами и больше", id)
			}
			for _, f := range []string{"expected.json", "ledger.jsonl", "recon_report.md"} {
				if _, err := os.Stat(filepath.Join(sc.Dir, f)); err == nil {
					t.Errorf("%s: у заготовки есть %s", id, f)
				}
			}
			if sc.Description == "" {
				t.Errorf("%s: у заготовки нет описания правил", id)
			}
		case StatusFull:
			if !fiction.MatchString(sc.Client.Name) {
				t.Errorf("%s: имя клиента %q не вымышленное по шаблону «Клиент А (эталон)»", id, sc.Client.Name)
			}
			// все сценарии идут в одну тестовую схему, а имя клиента в ней уникально: два полных сценария с одним именем не запустятся
			if other, dup := fullNames[sc.Client.Name]; dup {
				t.Errorf("%s: имя клиента %q уже у сценария %s", id, sc.Client.Name, other)
			}
			fullNames[sc.Client.Name] = id
		}
	}
	if future != 1 {
		t.Errorf("сценариев о будущем %d, нужен один (прибыль по начислению и НДС по группам)", future)
	}
}

func TestChangedExpectedNumberIsRefusedWithoutAManifestUpdate(t *testing.T) {
	root := copyScenarios(t)
	p := filepath.Join(root, fullID, "expected.json")
	b, _ := os.ReadFile(p)
	if err := os.WriteFile(p, bytes.Replace(b, []byte("2722223"), []byte("2722224"), 1), 0o644); err != nil {
		t.Fatal(err)
	}
	_, err := Run(context.Background(), isolated(t), root, mustLoad(t, root, fullID))
	if !errors.Is(err, ErrManifest) {
		t.Fatalf("подогнанное ожидаемое число принято: %v", err)
	}
}

func TestManifestGuardsEveryFileOfAScenario(t *testing.T) {
	for _, tc := range []struct {
		name   string
		break_ func(t *testing.T, root string)
	}{
		{"книга изменена", func(t *testing.T, root string) {
			p := filepath.Join(root, fullID, "ledger.jsonl")
			b, _ := os.ReadFile(p)
			_ = os.WriteFile(p, append(b, '\n'), 0o644)
		}},
		{"описание сценария изменено", func(t *testing.T, root string) {
			p := filepath.Join(root, fullID, "scenario.json")
			b, _ := os.ReadFile(p)
			_ = os.WriteFile(p, bytes.Replace(b, []byte(`"rate_bps": 300`), []byte(`"rate_bps": 301`), 1), 0o644)
		}},
		{"лишний файл", func(t *testing.T, root string) {
			_ = os.WriteFile(filepath.Join(root, fullID, "extra.json"), []byte("{}"), 0o644)
		}},
		{"файл удалён", func(t *testing.T, root string) { _ = os.Remove(filepath.Join(root, fullID, "recon_report.md")) }},
		{"манифест удалён", func(t *testing.T, root string) { _ = os.Remove(filepath.Join(root, ManifestName)) }},
		{"заготовка изменена", func(t *testing.T, root string) {
			p := filepath.Join(root, "reload_same_data", "scenario.json")
			b, _ := os.ReadFile(p)
			_ = os.WriteFile(p, append(b, ' '), 0o644)
		}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			root := copyScenarios(t)
			sc := mustLoad(t, root, fullID)
			tc.break_(t, root)
			id := fullID
			if tc.name == "заготовка изменена" {
				sc, id = mustLoad(t, root, "reload_same_data"), "reload_same_data"
			}
			if err := VerifyScenario(root, id); err == nil {
				t.Fatal("изменение не замечено")
			}
			if _, err := Run(context.Background(), isolated(t), root, sc); err == nil {
				t.Fatal("раннер запустил изменённый сценарий")
			}
		})
	}
}

func TestRunnerReportsAMismatchInsteadOfPassing(t *testing.T) {
	root := copyScenarios(t)
	p := filepath.Join(root, fullID, "expected.json")
	b, _ := os.ReadFile(p)
	var ex Expected
	if err := json.Unmarshal(b, &ex); err != nil {
		t.Fatal(err)
	}
	for i := range ex.Checks {
		if ex.Checks[i].ID == "year_tax" {
			ex.Checks[i].Expected++ // на копейку
		}
	}
	nb, _ := json.MarshalIndent(ex, "", " ")
	_ = os.WriteFile(p, nb, 0o644)
	rewriteManifest(t, root) // как после явного update: охрана пройдена, раннер обязан сам увидеть расхождение
	rows, err := Run(context.Background(), isolated(t), root, mustLoad(t, root, fullID))
	if err != nil {
		t.Fatal(err)
	}
	bad := 0
	for _, r := range rows {
		if !r.OK {
			bad++
			if r.Check != "year_tax" || r.Got != r.Expected-1 {
				t.Errorf("расхождение не там: %+v", r)
			}
		}
	}
	if bad != 1 {
		t.Errorf("расхождений %d, нужно ровно одно (на копейку)", bad)
	}
	var out bytes.Buffer
	if n := Table(&out, rows); n != 1 || !strings.Contains(out.String(), "РАСХОЖДЕНИЕ") || !strings.Contains(out.String(), "не проверено независимо") {
		t.Errorf("таблица: расхождений %d\n%s", n, out.String())
	}
}

func TestUnknownReportAndFieldAreErrorsNotPasses(t *testing.T) {
	root := copyScenarios(t)
	p := filepath.Join(root, fullID, "expected.json")
	b, _ := os.ReadFile(p)
	var ex Expected
	_ = json.Unmarshal(b, &ex)
	ex.Checks = []Check{
		{ID: "a", Report: "no_such_report", Field: "x", Expected: 0},
		{ID: "b", Report: "tax_usn", Params: map[string]any{"period": "year", "year": float64(2026)}, Field: "no_such_field", Expected: 0},
		{ID: "c", Report: "tax_usn", Params: map[string]any{"period": "bad", "year": float64(2026)}, Field: "income_kopecks", Expected: 0},
	}
	nb, _ := json.Marshal(ex)
	_ = os.WriteFile(p, nb, 0o644)
	rewriteManifest(t, root)
	rows, err := Run(context.Background(), isolated(t), root, mustLoad(t, root, fullID))
	if err != nil {
		t.Fatal(err)
	}
	if len(rows) != 3 {
		t.Fatalf("строк %d", len(rows))
	}
	for _, r := range rows {
		if r.OK || r.Err == "" {
			t.Errorf("%s: ошибка отчёта принята за совпадение: %+v", r.Check, r)
		}
	}
	if n := Table(&bytes.Buffer{}, rows); n != 3 {
		t.Errorf("ошибки не посчитаны как расхождения: %d", n)
	}
}

func TestLoadValidatesScenarioFiles(t *testing.T) {
	write := func(t *testing.T, id, body string) string {
		root := t.TempDir()
		if err := os.MkdirAll(filepath.Join(root, id), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(root, id, "scenario.json"), []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
		return filepath.Join(root, id)
	}
	for name, tc := range map[string]struct{ id, body string }{
		"id не совпал с каталогом": {"a", `{"id":"b","status":"stub"}`},
		"пустой id":          {"a", `{"id":"","status":"stub"}`},
		"лишнее поле":        {"a", `{"id":"a","status":"stub","typo":1}`},
		"неизвестный статус": {"a", `{"id":"a","status":"draft"}`},
		"full без клиента":   {"a", `{"id":"a","status":"full","tax_periods":[{"from":"2026-01-01","regime":"usn_income"}]}`},
		"full без периодов":  {"a", `{"id":"a","status":"full","client":{"name":"Клиент А (эталон)"}}`},
		"мусор после JSON":   {"a", `{"id":"a","status":"stub"} {}`},
	} {
		if _, err := Load(write(t, tc.id, tc.body)); err == nil {
			t.Errorf("%s: принято", name)
		}
	}
	if _, err := Load(write(t, "a", `{"id":"a","status":"stub"}`)); err != nil {
		t.Errorf("верная заготовка отвергнута: %v", err)
	}
	if _, err := Load(t.TempDir()); err == nil {
		t.Error("каталог без scenario.json принят")
	}
}

func TestLoadExpectedValidation(t *testing.T) {
	root := t.TempDir()
	sc := Scenario{ID: "a", Dir: root}
	put := func(body string) {
		if err := os.WriteFile(filepath.Join(root, "expected.json"), []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	for name, body := range map[string]string{
		"чужой сценарий": `{"scenario":"b","checks":[{"id":"x","report":"tax_usn","field":"f","expected":1}]}`,
		"нет проверок":   `{"scenario":"a","checks":[]}`,
		"повтор id":      `{"scenario":"a","checks":[{"id":"x","report":"r","field":"f"},{"id":"x","report":"r","field":"f"}]}`,
		"нет поля":       `{"scenario":"a","checks":[{"id":"x","report":"r"}]}`,
		"нет отчёта":     `{"scenario":"a","checks":[{"id":"x","field":"f"}]}`,
		"нет id":         `{"scenario":"a","checks":[{"report":"r","field":"f"}]}`,
		"лишнее поле":    `{"scenario":"a","extra":1,"checks":[{"id":"x","report":"r","field":"f"}]}`,
	} {
		put(body)
		if _, err := LoadExpected(sc); err == nil {
			t.Errorf("%s: принято", name)
		}
	}
	put(`{"scenario":"a","independent":true,"checks":[{"id":"x","report":"r","field":"f","expected":5}]}`)
	ex, err := LoadExpected(sc)
	if err != nil || !ex.Independent || ex.Checks[0].Expected != 5 {
		t.Errorf("верный файл: %+v %v", ex, err)
	}
	if err := os.Remove(filepath.Join(root, "expected.json")); err != nil {
		t.Fatal(err)
	}
	if _, err := LoadExpected(sc); err == nil {
		t.Error("нет файла, а ошибки нет")
	}
}

func TestPick(t *testing.T) {
	doc := map[string]any{"a": float64(12), "t": true, "f": false, "x": 1.5, "s": "text", "n": map[string]any{"v": float64(-7)},
		"l": []any{map[string]any{"v": float64(3)}, map[string]any{"v": float64(4)}}}
	for path, want := range map[string]int64{"a": 12, "t": 1, "f": 0, "n.v": -7, "l.0.v": 3, "l.1.v": 4} {
		if got, err := pick(doc, path); err != nil || got != want {
			t.Errorf("%s: %d %v, ожидалось %d", path, got, err, want)
		}
	}
	for _, path := range []string{"zzz", "x", "s", "n", "l.2.v", "l.x.v", "a.b", "n.zzz", "l"} {
		if _, err := pick(doc, path); err == nil {
			t.Errorf("%s: принято", path)
		}
	}
}

func TestCheckDatabaseAllowsOnlyTestDatabases(t *testing.T) {
	for _, bad := range []string{"assistant", "assistant_pilot", "assistant_rehearsal", "postgres", "", "assistant_prod", "test", "x_test2", "Assistant_test", "_test"} {
		if err := CheckDatabase(bad); !errors.Is(err, ErrBadDB) {
			t.Errorf("%q допущена", bad)
		}
	}
	for _, ok := range []string{"assistant_test", "my_db_test", "a_test"} {
		if err := CheckDatabase(ok); err != nil {
			t.Errorf("%q отвергнута: %v", ok, err)
		}
	}
	for _, dsn := range []string{"postgres://u:p@localhost:1/assistant", "postgres://u:p@localhost:1/assistant_pilot", "postgres://u:p@localhost:1/assistant_rehearsal", "не строка подключения %%"} {
		if _, _, err := OpenIsolated(dsn); !errors.Is(err, ErrBadDB) {
			t.Errorf("%q: %v", dsn, err)
		}
	}
}

func TestOpenIsolatedUsesItsOwnSchemaAndDropsIt(t *testing.T) {
	dbase, schema := testutil.NewSchemaDB(t) // лок тестовой базы и её строка подключения; дальше раннер получает свою схему
	if err := migrate(dbase); err != nil {   // таблицы есть и в соседней схеме: проверка «запись не попала туда» не пустая
		t.Fatal(err)
	}
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("нет TEST_DATABASE_URL")
	}
	count := func() int {
		var n int
		if err := dbase.Raw("SELECT count(*) FROM information_schema.schemata WHERE schema_name LIKE 'golden\\_%'").Scan(&n).Error; err != nil {
			t.Fatal(err)
		}
		return n
	}
	before := count()
	db, cleanup, err := OpenIsolated(dsn)
	if err != nil {
		t.Fatal(err)
	}
	if count() != before+1 {
		t.Error("временная схема не создана")
	}
	var cur string
	if err := db.Raw("SELECT current_schema()").Scan(&cur).Error; err != nil || !strings.HasPrefix(cur, "golden_") {
		t.Errorf("схема подключения %q %v", cur, err)
	}
	if err := db.Create(&models.Client{Name: "Клиент А (эталон)", Kind: models.ClientKindReal}).Error; err != nil {
		t.Fatal(err)
	}
	var pub int64
	if err := dbase.Raw("SELECT count(*) FROM "+schema+".clients WHERE name = ?", "Клиент А (эталон)").Scan(&pub).Error; err != nil || pub != 0 {
		t.Errorf("запись попала в чужую схему: %d %v", pub, err)
	}
	cleanup()
	if count() != before {
		t.Error("временная схема не удалена")
	}
}

func TestLoadBookUsesTheLoaderCoreAndIsRepeatable(t *testing.T) {
	db := isolated(t)
	sc := mustLoad(t, realRoot, fullID)
	id, err := createClient(db, sc)
	if err != nil {
		t.Fatal(err)
	}
	if err := loadBook(db, id, sc); err != nil {
		t.Fatal(err)
	}
	var runs int64
	db.Model(&models.LoadRun{}).Where("client_id = ?", id).Count(&runs)
	var kind string
	db.Model(&models.Client{}).Where("id = ?", id).Select("kind").Scan(&kind)
	if runs != 1 || kind != models.ClientKindReal {
		t.Errorf("журнал загрузок %d, вид клиента %q", runs, kind)
	}
	var periods int64
	db.Model(&models.TaxProfilePeriod{}).Where("client_id = ?", id).Count(&periods)
	if periods != 1 { // период «с 1 июля» поверх базового профиля
		t.Errorf("периодов налогового профиля %d", periods)
	}
	var n1, n2 int64
	db.Model(&models.Income{}).Where("client_id = ?", id).Count(&n1)
	if err := loadBook(db, id, sc); err != nil { // та же книга: «уже загружено», данные те же
		t.Fatal(err)
	}
	db.Model(&models.Income{}).Where("client_id = ?", id).Count(&n2)
	db.Model(&models.LoadRun{}).Where("client_id = ?", id).Count(&runs)
	if n1 == 0 || n1 != n2 || runs != 1 {
		t.Errorf("повторная загрузка: поступлений %d → %d, журнал %d", n1, n2, runs)
	}
}

func TestCreateClientRejectsABadVATAndDate(t *testing.T) {
	db := isolated(t)
	sc := mustLoad(t, realRoot, fullID)
	sc.Client.VAT = "maybe"
	if _, err := createClient(db, sc); err == nil {
		t.Error("НДС maybe принят")
	}
	sc = mustLoad(t, realRoot, fullID)
	sc.TaxPeriods[1].From = "01.07.2026"
	if _, err := createClient(db, sc); err == nil {
		t.Error("дата периода не в ISO принята")
	}
	var n int64
	db.Model(&models.Client{}).Count(&n)
	if n != 0 {
		t.Errorf("клиентов после отказов %d: транзакция не откатилась", n)
	}
}

func TestStubWithBookIsRefused(t *testing.T) {
	root := copyScenarios(t)
	if err := os.WriteFile(filepath.Join(root, "reload_same_data", "expected.json"), []byte("{}"), 0o644); err != nil {
		t.Fatal(err)
	}
	rewriteManifest(t, root)
	if _, err := Run(context.Background(), isolated(t), root, mustLoad(t, root, "reload_same_data")); !errors.Is(err, ErrStubChecks) {
		t.Errorf("заготовка с числами принята: %v", err)
	}
}

func TestControlFindingsRollBackTheLoad(t *testing.T) {
	db := isolated(t)
	sc := mustLoad(t, realRoot, fullID)
	id, err := createClient(db, sc)
	if err != nil {
		t.Fatal(err)
	}
	old := controlFn
	controlFn = func(en []import1c.Entry, o import1c.Options, r *import1c.Result, al *import1c.Aliases, rows import1c.Rows) import1c.ControlResult {
		c := old(en, o, r, al, rows)
		if len(rows.Incomes) > 0 && rows.Incomes[0].ID != uuid.Nil { // вызов по данным из базы, не по набору в памяти
			c.Findings = append(c.Findings, import1c.Finding{})
		}
		return c
	}
	defer func() { controlFn = old }()
	err = loadBook(db, id, sc)
	if err == nil || !strings.Contains(err.Error(), "контроль после загрузки нашёл расхождений: 1") {
		t.Fatalf("расхождение контроля: %v", err)
	}
	var n, runs int64
	db.Model(&models.Income{}).Where("client_id = ?", id).Count(&n)
	db.Model(&models.LoadRun{}).Where("client_id = ?", id).Count(&runs)
	if n != 0 || runs != 0 {
		t.Errorf("после отказа контроля остались данные %d или журнал %d", n, runs)
	}
}

func TestFinderIgnoresDSStoreAndTableMarksIndependentNumbers(t *testing.T) {
	root := copyScenarios(t)
	if err := os.WriteFile(filepath.Join(root, fullID, ".DS_Store"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := VerifyScenario(root, fullID); err != nil {
		t.Errorf(".DS_Store мешает: %v", err)
	}
	var out bytes.Buffer
	if n := Table(&out, []Row{{Scenario: "s", Check: "c", Field: "f", Expected: 5, Got: 5, OK: true, Independent: true}}); n != 0 ||
		strings.Contains(out.String(), "не проверено независимо") || !strings.Contains(out.String(), "совпало") {
		t.Errorf("таблица: %d\n%s", n, out.String())
	}
}

func TestVerdictsInTheTable(t *testing.T) {
	var out bytes.Buffer
	n := Table(&out, []Row{{Scenario: "s", Check: "ok", Expected: 1, Got: 1, OK: true}, {Scenario: "s", Check: "bad", Expected: 1, Got: 2}, {Scenario: "s", Check: "err", Err: "поломка"}})
	text := out.String()
	if n != 2 || strings.Count(text, "РАСХОЖДЕНИЕ") != 1 || !strings.Contains(text, "ОШИБКА: поломка") || strings.Count(text, "совпало") != 1 {
		t.Errorf("расхождений %d\n%s", n, text)
	}
}

func TestScenarioListIsSortedAndSkipsFoldersWithoutAScenario(t *testing.T) {
	root := t.TempDir()
	for _, d := range []string{"b", "a", "empty"} {
		_ = os.MkdirAll(filepath.Join(root, d), 0o755)
	}
	for _, d := range []string{"b", "a"} {
		_ = os.WriteFile(filepath.Join(root, d, "scenario.json"), []byte("{}"), 0o644)
	}
	_ = os.WriteFile(filepath.Join(root, "file.txt"), []byte("x"), 0o644)
	ids, err := List(root)
	if err != nil || len(ids) != 2 || ids[0] != "a" || ids[1] != "b" {
		t.Errorf("перечень %v %v", ids, err)
	}
	if _, err := List(filepath.Join(root, "no")); err == nil {
		t.Error("нет каталога, а ошибки нет")
	}
}

func TestManifestParsing(t *testing.T) {
	root := t.TempDir()
	good := strings.Repeat("a", 64) + "  x/y.json\n\n"
	_ = os.WriteFile(filepath.Join(root, ManifestName), []byte(good), 0o644)
	m, err := ReadManifest(root)
	if err != nil || len(m) != 1 || m["x/y.json"] != strings.Repeat("a", 64) {
		t.Errorf("верный манифест: %v %v", m, err)
	}
	for _, bad := range []string{"abc  x\n", strings.Repeat("a", 64) + " x\n", strings.Repeat("a", 64) + "  \n", strings.Repeat("a", 65) + "  x\n", "мусор\n"} {
		_ = os.WriteFile(filepath.Join(root, ManifestName), []byte(bad), 0o644)
		if _, err := ReadManifest(root); err == nil {
			t.Errorf("принято: %q", bad)
		}
	}
	_ = os.Remove(filepath.Join(root, ManifestName))
	if _, err := ReadManifest(root); err == nil {
		t.Error("нет манифеста, а ошибки нет")
	}
}

func boolOf(p *bool) string {
	switch {
	case p == nil:
		return "unknown"
	case *p:
		return "payer"
	}
	return "not_payer"
}

func TestVATOfTheClientAndOfItsPeriods(t *testing.T) {
	for _, tc := range []struct {
		name         string
		client, per  string
		wantClient   string
		wantPeriod   string
		periodVATSet bool
	}{
		{"плательщик, период наследует", "payer", "", "payer", "payer", false},
		{"не плательщик, период наследует", "not_payer", "", "not_payer", "not_payer", false},
		{"неизвестно, период наследует", "unknown", "", "unknown", "unknown", false},
		{"период переопределяет", "not_payer", "payer", "not_payer", "payer", true},
		{"пустое значение клиента это неизвестно", "", "", "unknown", "unknown", false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			db := isolated(t)
			sc := mustLoad(t, realRoot, fullID)
			sc.Client.VAT = tc.client
			sc.TaxPeriods[0].VAT = ""
			sc.TaxPeriods[1].VAT = tc.per
			id, err := createClient(db, sc)
			if err != nil {
				t.Fatal(err)
			}
			prof, err := clientprofile.Get(db, id)
			if err != nil || boolOf(prof.VATPayer) != tc.wantClient {
				t.Errorf("НДС клиента %q, ожидалось %q (%v)", boolOf(prof.VATPayer), tc.wantClient, err)
			}
			var p models.TaxProfilePeriod
			if err := db.Where("client_id = ?", id).First(&p).Error; err != nil {
				t.Fatal(err)
			}
			if boolOf(p.VATPayer) != tc.wantPeriod {
				t.Errorf("НДС периода %q, ожидалось %q", boolOf(p.VATPayer), tc.wantPeriod)
			}
		})
	}
}

func TestBookMustMatchItsReconciliationAndBeNonEmpty(t *testing.T) {
	t.Run("отчёт сверки от другой книги", func(t *testing.T) {
		root := copyScenarios(t)
		recon := filepath.Join(root, fullID, "recon_report.md")
		b, _ := os.ReadFile(recon)
		_ = os.WriteFile(recon, bytes.Replace(b, []byte("sha256 "), []byte("sha256 00"), 1), 0o644)
		rewriteManifest(t, root)
		if _, err := Run(context.Background(), isolated(t), root, mustLoad(t, root, fullID)); err == nil || strings.Contains(err.Error(), "манифест") {
			t.Errorf("отчёт сверки от другой книги принят: %v", err)
		}
	})
	t.Run("пустая книга", func(t *testing.T) {
		root := copyScenarios(t)
		_ = os.WriteFile(filepath.Join(root, fullID, "ledger.jsonl"), nil, 0o644)
		sum := sha256.Sum256(nil)
		_ = os.WriteFile(filepath.Join(root, fullID, "recon_report.md"), []byte("Книга проводок: sha256 "+hex.EncodeToString(sum[:])+", строк 0\nИТОГ: сошлось\n"), 0o644)
		rewriteManifest(t, root)
		_, err := Run(context.Background(), isolated(t), root, mustLoad(t, root, fullID))
		if err == nil || !strings.Contains(err.Error(), "нет проводок") {
			t.Errorf("пустая книга: %v", err)
		}
	})
}
