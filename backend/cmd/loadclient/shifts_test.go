package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/models"
)

// Выдуманные данные: «Клиент А», «Магазин А», «Касса 1», суммы условные.

var shiftKey = strings.Repeat("ab", 32)

// writeShifts пишет нормализованный файл смен (формат docs/design/shift-revenue.md): по одной смене в день марта 2026 на дни from…to, k масштабирует выручку.
func writeShifts(t *testing.T, path string, from, to int, k int64, verified bool) {
	t.Helper()
	var lines [][]byte
	var cash, card, total, receipts int64
	for d := from; d <= to; d++ {
		o := time.Date(2026, 3, d, 9, 0, 0, 0, time.UTC)
		c := o.Add(12 * time.Hour).Format("2006-01-02T15:04:05")
		l, _ := json.Marshal(map[string]any{"type": "shift", "opened": o.Format("2006-01-02T15:04:05"), "closed": c, "receipts": 10, "cash_kopecks": 6000 * k, "card_kopecks": 4000 * k, "total_kopecks": 10000 * k})
		lines = append(lines, l)
		cash += 6000 * k
		card += 4000 * k
		total += 10000 * k
		receipts += 10
	}
	meta, _ := json.Marshal(map[string]any{"type": "meta", "version": 1, "kind": "shifts", "register_key": shiftKey, "first_day": fmt.Sprintf("2026-03-%02d", from),
		"last_day": fmt.Sprintf("2026-03-%02d", to), "days": to - from + 1, "shifts": to - from + 1, "receipts": receipts, "cash_kopecks": cash, "card_kopecks": card,
		"total_kopecks": total, "totals_verified": verified})
	b := bytes.Join(append([][]byte{meta}, lines...), []byte("\n"))
	if err := os.WriteFile(path, append(b, '\n'), 0o600); err != nil {
		t.Fatal(err)
	}
}

func (e *env) shiftsFile(t *testing.T, name string, from, to int, k int64, verified bool) string {
	t.Helper()
	p := filepath.Join(e.dir, name)
	writeShifts(t, p, from, to, k, verified)
	return p
}

func (e *env) shiftsLoad(t *testing.T, file string, args ...string) (int, string, string) {
	t.Helper()
	full := append([]string{"shifts-load", "--client", e.client.String(), "--store", "A", "--file", file, "--no-backup-check"}, args...)
	return e.sales(t, full...)
}

func TestShiftsLoadWritesAndPrintsOnlyCounters(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.shiftsFile(t, "s.jsonl", 1, 5, 1, true)
	code, out, errOut := e.shiftsLoad(t, f)
	if code != 0 {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
	for _, want := range []string{"магазин A: касса abababab…, период 2026-03-01 … 2026-03-05, дней 5, смен 5", "записано; источник", "дней: новых 5, без изменений 0, изменённых 0, убранных 0",
		"касса связывается с магазином A впервые"} {
		if !strings.Contains(out, want) {
			t.Errorf("в выводе нет %q:\n%s", want, out)
		}
	}
	plain := randomIDs.ReplaceAllString(out+errOut, "")
	if strings.Contains(plain, "Магазин") || strings.Contains(plain, "Клиент") || strings.Contains(plain, "50000") || strings.Contains(plain, "6000") || strings.Contains(plain, shiftKey) {
		t.Errorf("в выводе названия, суммы или полный ключ кассы:\n%s", out+errOut)
	}
	if strings.Contains(out, "ИТОГ НЕ СВЕРЕН") || strings.Contains(out, "пустые серии") {
		t.Errorf("сверенный файл без пропусков не даёт предупреждений:\n%s", out)
	}
	if count(e, &models.ShiftDaily{}, "client_id = ?", e.client) != 5 || count(e, &models.ShiftSource{}, "client_id = ?", e.client) != 1 || count(e, &models.RegisterBinding{}, "client_id = ?", e.client) != 1 {
		t.Error("записано не то")
	}
	raw, _ := os.ReadFile(f)
	sum := sha256.Sum256(raw)
	var src models.ShiftSource
	e.db.Where("client_id = ?", e.client).First(&src)
	if src.SHA256 != hex.EncodeToString(sum[:]) || !strings.Contains(out, "отпечаток "+hex.EncodeToString(sum[:])[:12]+"…") {
		t.Errorf("отпечаток: %s\n%s", src.SHA256, out)
	}
}

func TestShiftsLoadSaysAlreadyLoadedWithCodeZeroAndWarnsAboutUnverifiedTotals(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.shiftsFile(t, "s.jsonl", 1, 3, 1, false)
	code, out, errOut := e.shiftsLoad(t, f)
	if code != 0 || !strings.Contains(out, "ИТОГ НЕ СВЕРЕН") {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
	code, out, errOut = e.shiftsLoad(t, f)
	if code != 0 || !strings.Contains(out, "уже загружено") || strings.Contains(out, "записано; источник") {
		t.Fatalf("повтор: %d %s %s", code, out, errOut)
	}
	if count(e, &models.ShiftDaily{}, "client_id = ?", e.client) != 3 || count(e, &models.ShiftSource{}, "client_id = ?", e.client) != 1 {
		t.Error("повтор ничего не меняет")
	}
}

func TestShiftsLoadReportsGaps(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.shiftsFile(t, "s.jsonl", 1, 9, 1, true)
	raw, _ := os.ReadFile(f)
	lines := strings.Split(strings.TrimSpace(string(raw)), "\n")
	// метка шапки согласуется с оставшимися сменами: дни 1, 2, 7, 8, 9
	meta := map[string]any{}
	_ = json.Unmarshal([]byte(lines[0]), &meta)
	meta["days"], meta["shifts"], meta["receipts"], meta["cash_kopecks"], meta["card_kopecks"], meta["total_kopecks"] = 5, 5, 50, 30000, 20000, 50000
	mb, _ := json.Marshal(meta)
	kept := append([]string{string(mb)}, append(lines[1:3], lines[7:]...)...)
	if err := os.WriteFile(f, []byte(strings.Join(kept, "\n")+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	code, out, errOut := e.shiftsLoad(t, f)
	if code != 0 || !strings.Contains(out, "пустые серии дней внутри периода (от 3 дней): 1, самая длинная 4 дн.") {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
}

func TestShiftsLoadRefusesChangedDaysUntilAcceptedAndConfirmed(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	if code, _, errOut := e.shiftsLoad(t, e.shiftsFile(t, "a.jsonl", 1, 5, 1, true)); code != 0 {
		t.Fatal(errOut)
	}
	b := e.shiftsFile(t, "b.jsonl", 1, 5, 2, true)
	code, out, errOut := e.shiftsLoad(t, b)
	if code != 1 || !strings.Contains(out, "месяц 2026-03: выручка уже загруженных дней изменится на 100%") || !strings.Contains(errOut, "--accept-diff") {
		t.Fatalf("без --accept-diff: %d %s %s", code, out, errOut)
	}
	if code, _, errOut = e.shiftsLoad(t, b, "--accept-diff"); code != 1 || !strings.Contains(errOut, "--confirm") {
		t.Fatalf("без подтверждения: %d %s", code, errOut)
	}
	var d models.ShiftDaily
	e.db.Where("client_id = ?", e.client).Order("day").First(&d)
	if d.TotalKopecks != 10000 {
		t.Fatal("отказы не меняют данные")
	}
	if code, out, errOut = e.shiftsLoad(t, b, "--accept-diff", "--confirm", loadclient.ConfirmCode(e.client)); code != 0 || !strings.Contains(out, "изменённых 5") {
		t.Fatalf("с подтверждением: %d %s %s", code, out, errOut)
	}
	var d2 models.ShiftDaily
	e.db.Where("client_id = ?", e.client).Order("day").First(&d2)
	if d2.TotalKopecks != 20000 {
		t.Errorf("побеждает последняя загрузка: %d", d2.TotalKopecks)
	}
}

func TestShiftsLoadOlderFileNeedsAllowOlderAndDryRunWritesNothingAndNeedsNoBackup(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	if code, _, errOut := e.shiftsLoad(t, e.shiftsFile(t, "a.jsonl", 5, 9, 1, true)); code != 0 {
		t.Fatal(errOut)
	}
	older := e.shiftsFile(t, "o.jsonl", 1, 6, 1, true)
	if code, _, errOut := e.shiftsLoad(t, older); code != 1 || !strings.Contains(errOut, "--allow-older") {
		t.Fatalf("откат: %d %s", code, errOut)
	}
	var out, errOut bytes.Buffer
	args := []string{"shifts-load", "--expect-role", "rehearsal", "--client", e.client.String(), "--store", "A", "--file", older, "--allow-older", "--dry-run", "--backup-dir", e.dir}
	if code := run(args, &out, &errOut); code != 0 || !strings.Contains(out.String(), "пробный прогон, в базу не писалось") {
		t.Fatalf("пробный прогон: %d %s %s", code, out.String(), errOut.String())
	}
	if count(e, &models.ShiftDaily{}, "client_id = ?", e.client) != 5 {
		t.Error("пробный прогон не пишет")
	}
	if code, out, errOut := e.shiftsLoad(t, older, "--allow-older"); code != 0 || !strings.Contains(out, "дней: новых 4, без изменений 2") {
		t.Fatalf("с --allow-older: %d %s %s", code, out, errOut)
	}
}

func TestShiftsLoadNeedsAFreshBackupUnlessSkipped(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.shiftsFile(t, "s.jsonl", 1, 3, 1, true)
	dir := t.TempDir()
	var out, errOut bytes.Buffer
	args := []string{"shifts-load", "--expect-role", "rehearsal", "--client", e.client.String(), "--store", "A", "--file", f, "--backup-dir", dir}
	if code := run(args, &out, &errOut); code != 1 || !strings.Contains(errOut.String(), "нет свежей резервной копии") {
		t.Fatalf("без копии: %d %s", code, errOut.String())
	}
	if err := os.WriteFile(filepath.Join(dir, "db.sql"), []byte("-- копия"), 0o600); err != nil {
		t.Fatal(err)
	}
	out.Reset()
	errOut.Reset()
	if code := run(args, &out, &errOut); code != 0 {
		t.Fatalf("со свежей копией: %d %s", code, errOut.String())
	}
}

func TestShiftsLoadRefusesBadArgumentsAndUnsafePlaces(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	good := e.shiftsFile(t, "s.jsonl", 1, 3, 1, true)
	id := e.client.String()
	empty := filepath.Join(e.dir, "empty.jsonl")
	if err := os.WriteFile(empty, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	garbage := filepath.Join(e.dir, "garbage.jsonl")
	if err := os.WriteFile(garbage, []byte("не json\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cases := map[string]struct {
		args []string
		code int
		msg  string
	}{
		"без магазина":         {[]string{"--client", id, "--file", good}, 2, "нужен --store"},
		"плохой магазин":       {[]string{"--client", id, "--store", "a b", "--file", good}, 2, "нужен --store"},
		"без файла":            {[]string{"--client", id, "--store", "A"}, 2, "нужен --file"},
		"нет файла":            {[]string{"--client", id, "--store", "A", "--file", filepath.Join(e.dir, "нет.jsonl")}, 2, "файл смен не найден"},
		"каталог вместо файла": {[]string{"--client", id, "--store", "A", "--file", e.dir}, 2, "файл смен не найден"},
		"пустой файл":          {[]string{"--client", id, "--store", "A", "--file", empty}, 2, "файл смен пуст"},
		"мусор":                {[]string{"--client", id, "--store", "A", "--file", garbage}, 2, "формат"},
		"нет магазина":         {[]string{"--client", id, "--store", "Z", "--file", good}, 1, "нет магазина"},
		"клиент не UUID":       {[]string{"--client", "Клиент А", "--store", "A", "--file", good}, 2, "нужен --client"},
		"нет клиента":          {[]string{"--client", "00000000-0000-0000-0000-000000000001", "--store", "A", "--file", good}, 1, ""},
		"файл в репозитории":   {[]string{"--client", id, "--store", "A", "--file", filepath.Join(repoRoot(), "go.mod")}, 2, "путь внутри репозитория запрещён"},
		"копии в репозитории":  {[]string{"--client", id, "--store", "A", "--file", good, "--backup-dir", repoRoot()}, 2, "путь внутри репозитория запрещён"},
	}
	for name, c := range cases {
		var out, errOut bytes.Buffer
		args := append([]string{"shifts-load", "--expect-role", "rehearsal", "--no-backup-check"}, c.args...)
		code := run(args, &out, &errOut)
		if code != c.code {
			t.Errorf("%s: код %d, нужен %d (%s)", name, code, c.code, errOut.String())
		}
		if !strings.Contains(errOut.String(), c.msg) {
			t.Errorf("%s: в отказе нет %q: %q", name, c.msg, errOut.String())
		}
		if strings.Contains(out.String()+errOut.String(), "не json") {
			t.Errorf("%s: содержимое файла в выводе", name)
		}
	}
	var out, errOut bytes.Buffer
	args := []string{"shifts-load", "--expect-role", "prod", "--client", id, "--store", "A", "--file", good, "--no-backup-check"}
	if code := run(args, &out, &errOut); code != 1 {
		t.Errorf("боевая роль: %d", code)
	}
	if count(e, &models.ShiftDaily{}, "client_id = ?", e.client) != 0 {
		t.Error("отказы ничего не пишут")
	}
}

func TestShiftsLoadRefusesATooLargeFile(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.shiftsFile(t, "s.jsonl", 1, 3, 1, true)
	old := maxShiftsFile
	maxShiftsFile = 10
	t.Cleanup(func() { maxShiftsFile = old })
	if code, _, errOut := e.shiftsLoad(t, f); code != 2 || !strings.Contains(errOut, "слишком велик") {
		t.Errorf("%d %s", code, errOut)
	}
}

func TestShiftsLoadRefusesTheSameRegisterInAnotherStore(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	e.addStore(t, "B", "Магазин Б")
	f := e.shiftsFile(t, "s.jsonl", 1, 3, 1, true)
	if code, _, errOut := e.shiftsLoad(t, f); code != 0 {
		t.Fatal(errOut)
	}
	g := e.shiftsFile(t, "g.jsonl", 4, 6, 1, true)
	code, out, errOut := e.sales(t, "shifts-load", "--client", e.client.String(), "--store", "B", "--file", g, "--no-backup-check")
	if code != 1 || !strings.Contains(errOut, "другим магазином") || strings.Contains(out+errOut, "Магазин") {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
}

func TestShiftsStatusListsSourcesWithoutNamesAndShiftsUnloadRemovesOne(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	code, out, _ := e.sales(t, "shifts-status", "--client", e.client.String())
	if code != 0 || !strings.Contains(out, "магазин A: смен нет, касс 0") {
		t.Fatalf("пустой статус: %d %s", code, out)
	}
	if c, _, errOut := e.shiftsLoad(t, e.shiftsFile(t, "s.jsonl", 1, 5, 1, true)); c != 0 {
		t.Fatal(errOut)
	}
	code, out, errOut := e.sales(t, "shifts-status", "--client", e.client.String())
	if code != 0 || !strings.Contains(out, "магазин A: касс 1, дней 5, период 2026-03-01 … 2026-03-05, пустых серий 0") || !strings.Contains(out, "касса abababab…") ||
		!strings.Contains(out, "дней 5, смен 5, loaded") {
		t.Fatalf("статус: %d %s %s", code, out, errOut)
	}
	if strings.Contains(out, "Магазин") || strings.Contains(out, "Клиент") || strings.Contains(out, shiftKey) {
		t.Errorf("названия или полный ключ в статусе: %s", out)
	}
	var src models.ShiftSource
	e.db.Where("client_id = ?", e.client).First(&src)
	if code, _, errOut := e.sales(t, "shifts-unload", "--client", e.client.String(), "--source", src.ID.String()); code != 1 || !strings.Contains(errOut, "--confirm") {
		t.Fatalf("без подтверждения: %d %s", code, errOut)
	}
	code, out, errOut = e.sales(t, "shifts-unload", "--client", e.client.String(), "--source", src.ID.String(), "--confirm", loadclient.ConfirmCode(e.client))
	if code != 0 || !strings.Contains(out, "убрано дней 5") || !strings.Contains(out, "связка кассы с магазином снята") {
		t.Fatalf("снятие: %d %s %s", code, out, errOut)
	}
	if count(e, &models.ShiftDaily{}, "client_id = ?", e.client) != 0 || count(e, &models.RegisterBinding{}, "client_id = ?", e.client) != 0 {
		t.Error("дни или связка остались")
	}
	for name, args := range map[string][]string{
		"источник не UUID": {"shifts-unload", "--client", e.client.String(), "--source", "x"},
		"нет источника":    {"shifts-unload", "--client", e.client.String(), "--source", src.ID.String(), "--confirm", loadclient.ConfirmCode(e.client)},
		"клиент не UUID":   {"shifts-status", "--client", "Клиент А"},
	} {
		code, _, _ := e.sales(t, args...)
		want := 2
		if name == "нет источника" {
			want = 1
		}
		if code != want {
			t.Errorf("%s: код %d, нужен %d", name, code, want)
		}
	}
}

var suggestLine = regexp.MustCompile(`магазин (\w+): общих дней (\d+), суммы совпали (\d+)(  ← подходит)?`)

func TestShiftsSuggestPrintsOnlyCountersAndWritesNothing(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	e.addStore(t, "B", "Магазин Б")
	// товарные продажи магазина A: по 15000 в день на дни 1…12 (по 10000+5000 из itemLines), кассу собираем на те же дни
	if c, _, errOut := e.salesLoad(t, e.file(t, "a.jsonl", "item", "A", itemLines(1, 12, 1))); c != 0 {
		t.Fatal(errOut)
	}
	f := e.shiftsFile(t, "s.jsonl", 1, 12, 1, true)
	// у кассы 10000 в день, у продаж 15000: не сходится
	code, out, errOut := e.sales(t, "shifts-suggest", "--client", e.client.String(), "--file", f)
	if code != 0 {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
	got := map[string][3]string{}
	for _, m := range suggestLine.FindAllStringSubmatch(out, -1) {
		got[m[1]] = [3]string{m[2], m[3], m[4]}
	}
	if got["A"][0] != "12" || got["A"][1] != "0" || got["A"][2] != "" || got["B"][0] != "0" {
		t.Fatalf("счётчики: %v\n%s", got, out)
	}
	if !strings.Contains(out, "подсказки нет") || !strings.Contains(out, "подсказка ничего не записала") || strings.Contains(out, "Магазин") || strings.Contains(out, shiftKey) {
		t.Errorf("вывод:\n%s", out)
	}
	// касса того же размера, что продажи (15000 в день на k=1.5 нельзя: берём файл смен с k, дающим 15000, через масштаб 3/2 нельзя, поэтому правим сами продажи)
	if err := e.db.Model(&models.SalesDaily{}).Where("client_id = ?", e.client).Update("revenue_kopecks", 10000).Error; err != nil {
		t.Fatal(err)
	}
	code, out, errOut = e.sales(t, "shifts-suggest", "--client", e.client.String(), "--file", f)
	if code != 0 || !strings.Contains(out, "магазин A: общих дней 12, суммы совпали 12  ← подходит") || strings.Contains(out, "подсказки нет") ||
		strings.Contains(out, "больше одного") {
		t.Fatalf("подходящий магазин: %d %s %s", code, out, errOut)
	}
	if count(e, &models.ShiftDaily{}, "client_id = ?", e.client) != 0 || count(e, &models.RegisterBinding{}, "client_id = ?", e.client) != 0 {
		t.Error("подсказка ничего не пишет")
	}
	// второй магазин с теми же суммами: подходят оба, выбирает владелец
	var a, b models.Store
	e.db.Where("client_id = ? AND code = ?", e.client, "A").First(&a)
	e.db.Where("client_id = ? AND code = ?", e.client, "B").First(&b)
	var src models.DataSource
	e.db.Where("store_id = ?", a.ID).First(&src)
	srcB := models.DataSource{ClientID: e.client, StoreID: b.ID, Role: "sales", Kind: "day", Layout: "B", FirstDay: src.FirstDay, LastDay: src.LastDay, SHA256: strings.Repeat("e", 64), Lines: 12, Days: 12, Status: models.SourceStatusLoaded}
	if err := e.db.Create(&srcB).Error; err != nil {
		t.Fatal(err)
	}
	for d := 1; d <= 12; d++ {
		if err := e.db.Create(&models.SalesDaily{ClientID: e.client, StoreID: b.ID, SourceID: srcB.ID, Day: time.Date(2026, 3, d, 0, 0, 0, 0, time.UTC), RevenueKopecks: 10000, Lines: 1}).Error; err != nil {
			t.Fatal(err)
		}
	}
	code, out, _ = e.sales(t, "shifts-suggest", "--client", e.client.String(), "--file", f)
	if code != 0 || !strings.Contains(out, "подходит больше одного магазина: связку выбирает владелец") {
		t.Fatalf("два магазина: %d %s", code, out)
	}
}

func TestShiftsSuggestRefusals(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.shiftsFile(t, "s.jsonl", 1, 3, 1, true)
	id := e.client.String()
	for name, c := range map[string]struct {
		args []string
		code int
		msg  string
	}{
		"без файла":          {[]string{"--client", id}, 2, "нужен --file"},
		"нет файла":          {[]string{"--client", id, "--file", filepath.Join(e.dir, "нет.jsonl")}, 2, "файл смен не найден"},
		"файл в репозитории": {[]string{"--client", id, "--file", filepath.Join(repoRoot(), "go.mod")}, 2, "путь внутри репозитория запрещён"},
		"клиент не UUID":     {[]string{"--client", "Клиент А", "--file", f}, 2, "нужен --client"},
		"нет клиента":        {[]string{"--client", "00000000-0000-0000-0000-000000000001", "--file", f}, 1, ""},
	} {
		var out, errOut bytes.Buffer
		args := append([]string{"shifts-suggest", "--expect-role", "rehearsal"}, c.args...)
		if code := run(args, &out, &errOut); code != c.code || !strings.Contains(errOut.String(), c.msg) {
			t.Errorf("%s: код %d, нужен %d (%s)", name, code, c.code, errOut.String())
		}
	}
}

func TestShiftCommandsAreListedInUsage(t *testing.T) {
	var out, errOut bytes.Buffer
	if code := run(nil, &out, &errOut); code != 2 || !strings.Contains(errOut.String(), "shifts-load|shifts-status|shifts-unload|shifts-suggest") {
		t.Errorf("использование: %d %q", code, errOut.String())
	}
	errOut.Reset()
	if code := run([]string{"nonsense"}, &out, &errOut); code != 2 || !strings.Contains(errOut.String(), "shifts-load, shifts-status, shifts-unload, shifts-suggest или forecast-check") {
		t.Errorf("неизвестная команда: %d %q", code, errOut.String())
	}
}

// Все команды смен сверяют схему базы до чтения и записи: у базы без таблицы дней смен они отказывают и называют миграцию.
func TestShiftCommandsRefuseADatabaseWithAnOutdatedSchema(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.shiftsFile(t, "s.jsonl", 1, 3, 1, true)
	if err := e.db.Exec("DROP TABLE shift_daily").Error; err != nil {
		t.Fatal(err)
	}
	id := e.client.String()
	for name, args := range map[string][]string{
		"shifts-load":    {"shifts-load", "--client", id, "--store", "A", "--file", f, "--no-backup-check"},
		"shifts-status":  {"shifts-status", "--client", id},
		"shifts-unload":  {"shifts-unload", "--client", id, "--source", uuid.NewString(), "--confirm", loadclient.ConfirmCode(e.client)},
		"shifts-suggest": {"shifts-suggest", "--client", id, "--file", f},
	} {
		code, out, errOut := e.sales(t, args...)
		if code != 1 || !strings.Contains(errOut, "loadclient migrate") || strings.Contains(out, "записано") {
			t.Errorf("%s: код %d, вывод %q, отказ %q", name, code, out, errOut)
		}
	}
}

// Клиент проверяется до чтения резервных копий: у демо-клиента отказ называет клиента, а не копию.
func TestShiftsLoadChecksTheClientBeforeTheBackup(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	demo := models.Client{Name: "Демо", Industry: "розница", Kind: models.ClientKindDemo}
	if err := e.db.Create(&demo).Error; err != nil {
		t.Fatal(err)
	}
	f := e.shiftsFile(t, "s.jsonl", 1, 3, 1, true)
	var out, errOut bytes.Buffer
	args := []string{"shifts-load", "--expect-role", "rehearsal", "--client", demo.ID.String(), "--store", "A", "--file", f, "--backup-dir", t.TempDir()}
	if code := run(args, &out, &errOut); code != 1 || strings.Contains(errOut.String(), "резервной копии") || !strings.Contains(errOut.String(), "настоящ") {
		t.Errorf("демо-клиент: %d %q", code, errOut.String())
	}
}

// Код магазина с пробелами по краям это тот же код: пробелы обрезаются и в shifts-load.
func TestShiftsLoadTrimsTheStoreCode(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.shiftsFile(t, "s.jsonl", 1, 3, 1, true)
	if code, out, errOut := e.sales(t, "shifts-load", "--client", e.client.String(), "--store", " A ", "--file", f, "--no-backup-check"); code != 0 || !strings.Contains(out, "магазин A:") {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
}
