package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"assistant-backend/internal/import1c"
	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/models"
)

// Книга без проводок 000: начальные остатки денежных счетов приходят отдельным файлом opening.json (из ОСВ, вне репозитория).

const openingJSON = `{"version":1,"date":"2026-01-01","balances":{"50":20000,"51":500000,"57":7000}}`

func bookNoOpening() []import1c.Entry {
	return []import1c.Entry{
		entry(1, "2026-01-10", "51", "90.01.1", 100000, "", "Розничная торговля"),
		entry(2, "2026-01-31", "90.01.1", "90.09", 100000, "", ""),
		entry(3, "2026-01-31", "90.09", "99.01.1", 100000, "", ""),
	}
}

func writeOpening(t *testing.T, dir, body string) {
	t.Helper()
	if err := os.WriteFile(filepath.Join(dir, "opening.json"), []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
}

func snapshots(t *testing.T, e *env) []models.BalanceSnapshot {
	t.Helper()
	var s []models.BalanceSnapshot
	if err := e.db.Where("client_id = ?", e.client).Order("date").Find(&s).Error; err != nil {
		t.Fatal(err)
	}
	return s
}

func p(v *int64) int64 {
	if v == nil {
		return -1
	}
	return *v
}

func TestLoadAppliesTheOpeningFileAndWritesTheComponents(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, bookNoOpening())
	writeOpening(t, e.dir, openingJSON)
	code, out, errOut := e.load(t)
	if code != 0 {
		t.Fatalf("загрузка: %d %s %s", code, out, errOut)
	}
	s := snapshots(t, e)
	if len(s) != 31 {
		t.Fatalf("снимков %d", len(s))
	}
	first, last := s[0], s[len(s)-1]
	if first.BalanceKopecks != 507000 || p(first.AccountBalanceKopecks) != 500000 || p(first.TransitBalanceKopecks) != 7000 || p(first.CashBalanceKopecks) != 20000 {
		t.Errorf("первый день: %d %d %d %d", first.BalanceKopecks, p(first.AccountBalanceKopecks), p(first.TransitBalanceKopecks), p(first.CashBalanceKopecks))
	}
	if last.BalanceKopecks != 607000 || p(last.AccountBalanceKopecks) != 600000 || p(last.TransitBalanceKopecks) != 7000 || p(last.CashBalanceKopecks) != 20000 {
		t.Errorf("последний день: %d %d %d %d", last.BalanceKopecks, p(last.AccountBalanceKopecks), p(last.TransitBalanceKopecks), p(last.CashBalanceKopecks))
	}
	var run models.LoadRun
	if err := e.db.Where("client_id = ?", e.client).First(&run).Error; err != nil || len(run.RulesSHA) != 64 {
		t.Errorf("отпечаток в журнале должен включать остатки даже без файла правил: %q %v", run.RulesSHA, err)
	}
	for _, text := range []string{out, mustRead(t, filepath.Join(e.dir, "load_report.md"))} {
		if !strings.Contains(text, "начальные остатки: на 2026-01-01, отпечаток ") {
			t.Errorf("нет строки о начальных остатках: %q", text)
		}
		for _, bad := range []string{"500000", "5000", "507000", "20000", "7000"} {
			if strings.Contains(text, bad) {
				t.Errorf("в выводе или отчёте значение остатка %q", bad)
			}
		}
	}
}

func TestLoadWithoutAnOpeningFileStartsFromZeroAndSaysSo(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, bookNoOpening())
	code, out, errOut := e.load(t, "--dry-run")
	if code != 0 || !strings.Contains(out, "начальные остатки: не заданы, остатки считаются с нуля") {
		t.Fatalf("пробный прогон: %d %s %s", code, out, errOut)
	}
	if code, out, errOut = e.load(t); code != 0 {
		t.Fatalf("загрузка: %d %s %s", code, out, errOut)
	}
	if s := snapshots(t, e); s[0].BalanceKopecks != 0 || p(s[0].AccountBalanceKopecks) != 0 || p(s[0].TransitBalanceKopecks) != 0 {
		t.Errorf("без файла остатки с нуля: %d", s[0].BalanceKopecks)
	}
}

func TestNoOpeningFlagIgnoresTheFile(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, bookNoOpening())
	writeOpening(t, e.dir, openingJSON)
	if code, out, errOut := e.load(t, "--no-opening"); code != 0 {
		t.Fatalf("загрузка: %d %s %s", code, out, errOut)
	}
	if s := snapshots(t, e); s[0].BalanceKopecks != 0 {
		t.Errorf("--no-opening не отключил файл: %d", s[0].BalanceKopecks)
	}
}

func TestOpeningFileWithAWrongDateOrContentRefusesWithoutWriting(t *testing.T) {
	cases := map[string]string{
		"дата не первый день окна": `{"version":1,"date":"2026-01-02","balances":{"51":1}}`,
		"чужой счёт":               `{"version":1,"date":"2026-01-01","balances":{"41":1}}`,
		"битый файл":               `не json`,
	}
	for name, body := range cases {
		t.Run(name, func(t *testing.T) {
			e := setup(t)
			e.newClient(t)
			writeBook(t, e.dir, bookNoOpening())
			writeOpening(t, e.dir, body)
			code, _, errOut := e.load(t)
			if code != 2 || !strings.Contains(errOut, "начальные остатки") {
				t.Errorf("%d %q", code, errOut)
			}
			if n := len(snapshots(t, e)); n != 0 {
				t.Errorf("в базу записано %d снимков", n)
			}
		})
	}
}

func TestMissingOpeningFileIsAnErrorOnlyWhenNamedExplicitly(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, bookNoOpening())
	code, _, errOut := e.load(t, "--opening", filepath.Join(e.dir, "нет.json"))
	if code != 2 || !strings.Contains(errOut, "начальные остатки") {
		t.Errorf("указанного файла нет: %d %q", code, errOut)
	}
}

func TestOpeningFileInsideTheRepositoryIsRefused(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, bookNoOpening())
	code, _, errOut := e.load(t, "--opening", filepath.Join(repoRoot(), "backend", "opening.json"))
	if code != 2 || !strings.Contains(errOut, "внутри репозитория") {
		t.Errorf("%d %q", code, errOut)
	}
}

func TestOpeningFileAddedToTheSameBookIsAReplacementNeedingConfirmation(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, bookNoOpening())
	if code, out, errOut := e.load(t); code != 0 {
		t.Fatalf("без остатков: %d %s %s", code, out, errOut)
	}
	writeOpening(t, e.dir, openingJSON)
	code, out, errOut := e.load(t)
	if code != 1 || strings.Contains(out, "уже загружено") || !strings.Contains(errOut, "подтвердите --confirm") {
		t.Fatalf("та же книга, но остатки появились: %d %q %q", code, out, errOut)
	}
	if code, out, errOut = e.load(t, "--accept-diff", "--confirm", loadclient.ConfirmCode(e.client)); code != 0 {
		t.Fatalf("с подтверждением: %d %s %s", code, out, errOut)
	}
	if s := snapshots(t, e); s[0].BalanceKopecks != 507000 {
		t.Errorf("после замены: %d", s[0].BalanceKopecks)
	}
	if code, out, _ = e.load(t); code != 0 || !strings.Contains(out, "уже загружено") {
		t.Errorf("повтор с теми же остатками: %d %s", code, out)
	}
}

func TestOpeningFileWithABookThatAlreadyHasOpeningEntriesIsRefused(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	writeBook(t, e.dir, book()) // в этой книге есть проводка Дт 51 Кт 000
	writeOpening(t, e.dir, `{"version":1,"date":"2025-01-01","balances":{"51":1}}`)
	code, _, errOut := e.load(t)
	if code != 2 || !strings.Contains(errOut, "начальные остатки") {
		t.Errorf("остатки заданы дважды: %d %q", code, errOut)
	}
}
