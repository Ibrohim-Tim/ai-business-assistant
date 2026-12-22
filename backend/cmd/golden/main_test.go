package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"testing"

	"assistant-backend/internal/golden"
	"assistant-backend/internal/testutil"
)

const root = "../../internal/golden/scenarios"

func TestListShowsAllScenariosWithoutADatabase(t *testing.T) {
	t.Setenv("TEST_DATABASE_URL", "")
	var out, errOut bytes.Buffer
	if code := run([]string{"--root", root, "--list"}, &out, &errOut); code != 0 {
		t.Fatalf("код %d %s", code, errOut.String())
	}
	if n := strings.Count(out.String(), "\n"); n < 6 || n > 10 || !strings.Contains(out.String(), "usn_income_rate_change") || !strings.Contains(out.String(), "full") {
		t.Errorf("перечень: %q", out.String())
	}
}

func TestRefusesWorkingDatabasesAndMissingConfig(t *testing.T) {
	for name, tc := range map[string]struct{ env, want string }{
		"нет строки подключения": {"", "TEST_DATABASE_URL не задан"},
		"рабочая база":           {"postgres://u:p@localhost:1/assistant", "не подходит"},
		"база пилота":            {"postgres://u:p@localhost:1/assistant_pilot", "не подходит"},
		"база репетиции":         {"postgres://u:p@localhost:1/assistant_rehearsal", "не подходит"},
	} {
		t.Setenv("TEST_DATABASE_URL", tc.env)
		var out, errOut bytes.Buffer
		if code := run([]string{"--root", root}, &out, &errOut); code != 2 || !strings.Contains(errOut.String(), tc.want) {
			t.Errorf("%s: код %d %q", name, code, errOut.String())
		}
		if strings.Contains(errOut.String(), "p@") || strings.Contains(out.String(), "localhost") {
			t.Errorf("%s: в выводе строка подключения", name)
		}
	}
}

func TestUnknownScenarioAndBadFlags(t *testing.T) {
	var out, errOut bytes.Buffer
	if code := run([]string{"--root", root, "--scenario", "no_such"}, &out, &errOut); code != 2 {
		t.Errorf("неизвестный сценарий: код %d", code)
	}
	if code := run([]string{"--root", "no/such/dir"}, &out, &errOut); code != 2 {
		t.Errorf("нет каталога: код %d", code)
	}
	if code := run([]string{"--bad"}, &out, &errOut); code != 2 {
		t.Errorf("плохой флаг: код %d", code)
	}
}

func TestFullRunPrintsTheTableAndMatches(t *testing.T) {
	_, _ = testutil.NewSchemaDB(t) // загружает backend/.env и держит лок тестовой базы
	var out, errOut bytes.Buffer
	if code := run([]string{"--root", root, "--scenario", "usn_income_rate_change"}, &out, &errOut); code != 0 {
		t.Fatalf("код %d\n%s\n%s", code, out.String(), errOut.String())
	}
	text := out.String()
	if !strings.Contains(text, "ожидалось") || !strings.Contains(text, "получено") || strings.Contains(text, "РАСХОЖДЕНИЕ") ||
		!strings.Contains(text, "расхождений: 0") || !strings.Contains(text, "не проверено независимо") {
		t.Errorf("таблица:\n%s", text)
	}
}

// copyRoot копирует каталог сценариев во временный, чтобы испортить копию и не трогать настоящие файлы.
func copyRoot(t *testing.T) string {
	t.Helper()
	dst := t.TempDir()
	err := filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, _ := filepath.Rel(root, p)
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

func TestAllScenariosRunCountStubsAndLeaveNoSchema(t *testing.T) {
	db, _ := testutil.NewSchemaDB(t)
	count := func() int {
		var n int
		if err := db.Raw("SELECT count(*) FROM information_schema.schemata WHERE schema_name LIKE 'golden\\_%'").Scan(&n).Error; err != nil {
			t.Fatal(err)
		}
		return n
	}
	before := count()
	var out, errOut bytes.Buffer
	if code := run([]string{"--root", root}, &out, &errOut); code != 0 {
		t.Fatalf("код %d\n%s\n%s", code, out.String(), errOut.String())
	}
	if !strings.Contains(out.String(), "сценариев: 9 (заготовок без чисел: 7)") || !strings.Contains(out.String(), "расхождений: 0, не запущено: 0") {
		t.Errorf("итог:\n%s", out.String())
	}
	if count() != before {
		t.Errorf("после прогона осталась временная схема: было %d, стало %d", before, count())
	}
}

func TestFilterRunsOnlyTheChosenScenario(t *testing.T) {
	_, _ = testutil.NewSchemaDB(t)
	var out, errOut bytes.Buffer
	if code := run([]string{"--root", root, "--scenario", "reload_same_data"}, &out, &errOut); code != 0 {
		t.Fatalf("код %d %s", code, errOut.String())
	}
	if !strings.Contains(out.String(), "сценариев: 1 (заготовок без чисел: 1), проверок: 0") {
		t.Errorf("итог:\n%s", out.String())
	}
}

func TestMismatchAndUnrunnableScenarioBothFailTheRun(t *testing.T) {
	_, _ = testutil.NewSchemaDB(t)
	// расхождение: ожидаемое число изменено на копейку, манифест пересчитан (как после явного update)
	bad := copyRoot(t)
	p := filepath.Join(bad, "usn_income_rate_change", "expected.json")
	b, _ := os.ReadFile(p)
	_ = os.WriteFile(p, bumpFirstExpected(t, b), 0o644)
	rewrite(t, bad)
	var out, errOut bytes.Buffer
	if code := run([]string{"--root", bad, "--scenario", "usn_income_rate_change"}, &out, &errOut); code != 1 || !strings.Contains(out.String(), "РАСХОЖДЕНИЕ") ||
		!strings.Contains(out.String(), "не запущено: 0") {
		t.Errorf("расхождение: код %d\n%s", code, out.String())
	}
	// сценарий не запускается (файл изменён без манифеста): код 1 и счётчик «не запущено»
	broken := copyRoot(t)
	p = filepath.Join(broken, "usn_income_rate_change", "expected.json")
	b, _ = os.ReadFile(p)
	_ = os.WriteFile(p, bumpFirstExpected(t, b), 0o644)
	out.Reset()
	errOut.Reset()
	if code := run([]string{"--root", broken, "--scenario", "usn_income_rate_change"}, &out, &errOut); code != 1 || !strings.Contains(out.String(), "расхождений: 0, не запущено: 1") ||
		!strings.Contains(errOut.String(), "не запущен") {
		t.Errorf("не запущен: код %d\n%s\n%s", code, out.String(), errOut.String())
	}
}

func TestBadScenarioFileAndEmptyRootAreStartErrors(t *testing.T) {
	bad := copyRoot(t)
	_ = os.WriteFile(filepath.Join(bad, "reload_same_data", "scenario.json"), []byte("{не json"), 0o644)
	var out, errOut bytes.Buffer
	if code := run([]string{"--root", bad, "--list"}, &out, &errOut); code != 2 || out.Len() != 0 {
		t.Errorf("битый scenario.json: код %d, вывод %q", code, out.String())
	}
	errOut.Reset()
	if code := run([]string{"--root", t.TempDir()}, &out, &errOut); code != 2 || !strings.Contains(errOut.String(), "нет сценариев в") {
		t.Errorf("пустой каталог: код %d %q", code, errOut.String())
	}
}

// rewrite пересчитывает манифест каталога, как это делает golden_check.py update.
func rewrite(t *testing.T, dir string) {
	t.Helper()
	var paths []string
	sums := map[string]string{}
	_ = filepath.WalkDir(dir, func(p string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		rel, _ := filepath.Rel(dir, p)
		rel = filepath.ToSlash(rel)
		if rel == golden.ManifestName || rel == "CHANGES.md" {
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
	_ = os.WriteFile(filepath.Join(dir, golden.ManifestName), buf.Bytes(), 0o644)
}

var expectedNumber = regexp.MustCompile(`"expected": (\d+)`)

// bumpFirstExpected увеличивает первое ожидаемое число на копейку, не зная его значения: тест не привязан к цифрам сценария.
func bumpFirstExpected(t *testing.T, body []byte) []byte {
	t.Helper()
	m := expectedNumber.FindSubmatchIndex(body)
	if m == nil {
		t.Fatal("в expected.json нет ожидаемого числа")
	}
	n, err := strconv.ParseInt(string(body[m[2]:m[3]]), 10, 64)
	if err != nil {
		t.Fatal(err)
	}
	out := append([]byte(nil), body[:m[2]]...)
	out = append(out, []byte(strconv.FormatInt(n+1, 10))...)
	return append(out, body[m[3]:]...)
}
