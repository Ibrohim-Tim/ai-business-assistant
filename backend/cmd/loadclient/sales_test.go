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

	"assistant-backend/internal/import1c"
	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/models"
)

// Выдуманные данные: «Клиент А», магазины «Магазин А» и «Магазин Б», суммы условные.

type sline struct {
	day            string
	qty, rev, cost int64
	hasCost        bool
}

// writeSales пишет нормализованный файл продаж (формат docs/design/store-sales-loader.md) с верной шапкой.
func writeSales(t *testing.T, path, gran, layout string, lines []sline) {
	t.Helper()
	days := map[string]bool{}
	var qty, rev, cost int64
	first, last := lines[0].day, lines[0].day
	for _, l := range lines {
		days[l.day] = true
		qty += l.qty
		rev += l.rev
		cost += l.cost
		if l.day < first {
			first = l.day
		}
		if l.day > last {
			last = l.day
		}
	}
	var b bytes.Buffer
	meta := map[string]any{"type": "meta", "version": 1, "layout": layout, "granularity": gran, "first_day": first, "last_day": last, "days": len(days),
		"lines": len(lines), "qty_milli": qty, "revenue_kopecks": rev, "cost_kopecks": cost}
	mb, _ := json.Marshal(meta)
	b.Write(mb)
	b.WriteByte('\n')
	kind := "line"
	if gran == "day" {
		kind = "day"
	}
	for _, l := range lines {
		m := map[string]any{"type": kind, "day": l.day, "qty_milli": l.qty, "revenue_kopecks": l.rev}
		if l.hasCost {
			m["cost_kopecks"] = l.cost
		}
		lb, _ := json.Marshal(m)
		b.Write(lb)
		b.WriteByte('\n')
	}
	if err := os.WriteFile(path, b.Bytes(), 0o600); err != nil {
		t.Fatal(err)
	}
}

// itemLines — по две строки в день марта на дни from…to: с себестоимостью и без; k масштабирует выручку.
func itemLines(from, to int, k int64) []sline {
	var out []sline
	for d := from; d <= to; d++ {
		ds := fmt.Sprintf("2026-03-%02d", d)
		out = append(out, sline{ds, 1000, 10000 * k, 6000, true}, sline{ds, 2000, 5000 * k, 0, false})
	}
	return out
}

func (e *env) sales(t *testing.T, args ...string) (int, string, string) {
	t.Helper()
	var out, errOut bytes.Buffer
	head := 1
	if args[0] == "stores" && len(args) > 1 {
		head = 2 // у stores подкоманда стоит перед флагами
	}
	code := run(append(append(append([]string{}, args[:head]...), "--expect-role", "rehearsal"), args[head:]...), &out, &errOut)
	return code, out.String(), errOut.String()
}

func (e *env) addStore(t *testing.T, code, name string) {
	t.Helper()
	c, out, errOut := e.sales(t, "stores", "add", "--client", e.client.String(), "--code", code, "--name", name, "--opened-on", "2026-01-01")
	if c != 0 {
		t.Fatalf("stores add: %d %s %s", c, out, errOut)
	}
}

func (e *env) salesLoad(t *testing.T, file string, args ...string) (int, string, string) {
	t.Helper()
	full := append([]string{"sales-load", "--client", e.client.String(), "--store", "A", "--file", file, "--dir", e.dir, "--no-backup-check"}, args...)
	return e.sales(t, full...)
}

func (e *env) salesEnv(t *testing.T) *env {
	t.Helper()
	e.newClient(t)
	e.addStore(t, "A", "Магазин А")
	return e
}

func (e *env) file(t *testing.T, name, gran, layout string, lines []sline) string {
	t.Helper()
	p := filepath.Join(e.dir, name)
	writeSales(t, p, gran, layout, lines)
	return p
}

func count(e *env, model any, where string, args ...any) int64 {
	var n int64
	e.db.Model(model).Where(where, args...).Count(&n)
	return n
}

func TestStoresAddCreatesTheStoreAndNeverPrintsTheName(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	code, out, errOut := e.sales(t, "stores", "add", "--client", e.client.String(), "--code", "A", "--name", "Магазин А", "--opened-on", "2026-01-01")
	if code != 0 || !strings.Contains(out, "магазин A создан") {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
	if strings.Contains(out+errOut, "Магазин А") {
		t.Errorf("название магазина в выводе: %q", out+errOut)
	}
	var st models.Store
	if err := e.db.Where("client_id = ?", e.client).First(&st).Error; err != nil || st.Name != "Магазин А" || st.Origin != models.OriginSource || st.Code != "A" {
		t.Errorf("магазин: %+v %v", st, err)
	}
}

func TestStoresAddRefusesBadArguments(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	id := e.client.String()
	cases := map[string]struct {
		args []string
		code int
	}{
		"без подкоманды":     {[]string{"stores"}, 2},
		"неизвестная":        {[]string{"stores", "remove"}, 2},
		"без кода":           {[]string{"stores", "add", "--client", id, "--name", "Н", "--opened-on", "2026-01-01"}, 2},
		"без названия":       {[]string{"stores", "add", "--client", id, "--code", "A", "--opened-on", "2026-01-01"}, 2},
		"без даты":           {[]string{"stores", "add", "--client", id, "--code", "A", "--name", "Н"}, 2},
		"плохая дата":        {[]string{"stores", "add", "--client", id, "--code", "A", "--name", "Н", "--opened-on", "01.01.2026"}, 2},
		"клиент не UUID":     {[]string{"stores", "add", "--client", "Клиент А", "--code", "A", "--name", "Н", "--opened-on", "2026-01-01"}, 2},
		"плохой код":         {[]string{"stores", "add", "--client", id, "--code", "a-1", "--name", "Н", "--opened-on", "2026-01-01"}, 1},
		"нет такого клиента": {[]string{"stores", "add", "--client", "00000000-0000-0000-0000-000000000001", "--code", "A", "--name", "Н", "--opened-on", "2026-01-01"}, 1},
		"боевая роль":        {[]string{"stores", "add", "--expect-role", "prod", "--client", id, "--code", "A", "--name", "Н", "--opened-on", "2026-01-01"}, 1},
	}
	for name, c := range cases {
		var out, errOut bytes.Buffer
		args := c.args
		if len(args) > 1 && args[1] == "add" {
			args = append([]string{"stores", "add", "--expect-role", "rehearsal"}, args[2:]...)
		} else {
			args = append([]string{args[0], "--expect-role", "rehearsal"}, args[1:]...)
		}
		if name == "боевая роль" {
			args = c.args
		}
		if code := run(args, &out, &errOut); code != c.code {
			t.Errorf("%s: код %d, нужен %d (%s)", name, code, c.code, errOut.String())
		}
	}
	if n := count(e, &models.Store{}, "client_id = ?", e.client); n != 0 {
		t.Errorf("отказы создали магазины: %d", n)
	}
	e.addStore(t, "A", "Магазин А")
	code, _, errOut := e.sales(t, "stores", "add", "--client", id, "--code", "A", "--name", "Магазин Б", "--opened-on", "2026-01-01")
	if code != 1 || !strings.Contains(errOut, "уже есть") || strings.Contains(errOut, "Магазин Б") {
		t.Errorf("повторный код: %d %q", code, errOut)
	}
}

// randomIDs — UUID и отпечаток файла из вывода: случайные шестнадцатеричные значения.
var randomIDs = regexp.MustCompile(`[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|отпечаток [0-9a-f]+…`)

func TestSalesLoadWritesAndPrintsOnlyCounters(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.file(t, "a.jsonl", "item", "A", itemLines(1, 5, 1))
	code, out, errOut := e.salesLoad(t, f)
	if code != 0 {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
	for _, want := range []string{"магазин A: файл item, раскладка A, период 2026-03-01 … 2026-03-05, дней 5, строк 10", "записано; источник", "дней: новых 5, без изменений 0, изменённых 0",
		"строк без себестоимости 5, с себестоимостью выше цены 0, вероятных ошибок себестоимости 0"} {
		if !strings.Contains(out, want) {
			t.Errorf("в выводе нет %q:\n%s", want, out)
		}
	}
	// случайные идентификатор источника и отпечаток файла в вывод входят и могут случайно содержать «150»: проверка сумм идёт без них
	plain := randomIDs.ReplaceAllString(out+errOut, "")
	if strings.Contains(plain, "Магазин") || strings.Contains(plain, "Клиент") || strings.Contains(plain, "150") {
		t.Errorf("в выводе названия или суммы:\n%s", out+errOut)
	}
	if count(e, &models.SalesDaily{}, "client_id = ?", e.client) != 5 || count(e, &models.StoreMarginDay{}, "client_id = ?", e.client) != 5 ||
		count(e, &models.DataSource{}, "client_id = ?", e.client) != 1 {
		t.Error("записано не то")
	}
	if strings.Contains(out, "ДАННЫЕ КОНЧАЮТСЯ") || strings.Contains(out, "пустые серии") {
		t.Errorf("без заявленного периода и пропусков этих строк нет:\n%s", out)
	}
	raw, _ := os.ReadFile(f)
	sum := sha256.Sum256(raw)
	if !strings.Contains(out, "отпечаток "+hex.EncodeToString(sum[:])[:12]+"…") {
		t.Errorf("отпечаток файла в выводе не равен sha256 его байтов:\n%s", out)
	}
	var src models.DataSource
	e.db.Where("client_id = ?", e.client).First(&src)
	if src.SHA256 != hex.EncodeToString(sum[:]) {
		t.Errorf("отпечаток источника: %s", src.SHA256)
	}
}

func TestSalesLoadRefusesATooLargeFile(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.file(t, "a.jsonl", "item", "A", itemLines(1, 3, 1))
	old := maxSalesFile
	maxSalesFile = 10
	t.Cleanup(func() { maxSalesFile = old })
	if code, _, errOut := e.salesLoad(t, f); code != 2 || !strings.Contains(errOut, "слишком велик") {
		t.Errorf("%d %s", code, errOut)
	}
	maxSalesFile = old
	empty := filepath.Join(e.dir, "e.jsonl")
	if err := os.WriteFile(empty, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	if code, _, errOut := e.salesLoad(t, empty); code != 2 || !strings.Contains(errOut, "пуст") {
		t.Errorf("пустой: %d %s", code, errOut)
	}
}

func TestStoresAddTrimsTheCodeAndStatusShowsNoEarlyEndWithoutAnExpectation(t *testing.T) {
	e := setup(t)
	e.newClient(t)
	if code, out, errOut := e.sales(t, "stores", "add", "--client", e.client.String(), "--code", " A ", "--name", "Магазин А", "--opened-on", "2026-01-01"); code != 0 {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
	if code, _, errOut := e.salesLoad(t, e.file(t, "a.jsonl", "item", "A", itemLines(1, 3, 1))); code != 0 {
		t.Fatal(errOut)
	}
	_, out, _ := e.sales(t, "sales-status", "--client", e.client.String())
	if strings.Contains(out, "кончаются") {
		t.Errorf("без заявленного периода такой строки нет:\n%s", out)
	}
}

func TestSalesLoadTwiceSaysAlreadyLoadedWithCodeZero(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.file(t, "a.jsonl", "item", "A", itemLines(1, 5, 1))
	if code, _, errOut := e.salesLoad(t, f); code != 0 {
		t.Fatal(errOut)
	}
	code, out, errOut := e.salesLoad(t, f)
	if code != 0 || !strings.Contains(out, "уже загружено") {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
	if count(e, &models.DataSource{}, "client_id = ?", e.client) != 1 {
		t.Error("повтор не должен создавать источник")
	}
}

func TestSalesLoadRefusesChangedDaysUntilAcceptedAndConfirmed(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	if code, _, errOut := e.salesLoad(t, e.file(t, "a.jsonl", "item", "A", itemLines(1, 5, 1))); code != 0 {
		t.Fatal(errOut)
	}
	changed := e.file(t, "b.jsonl", "item", "A", itemLines(1, 5, 2))
	code, out, errOut := e.salesLoad(t, changed)
	if code != 1 || !strings.Contains(errOut, "--accept-diff") || !strings.Contains(out, "месяц 2026-03: выручка уже загруженных дней изменится на 100%") {
		t.Fatalf("без --accept-diff: %d %s %s", code, out, errOut)
	}
	code, _, errOut = e.salesLoad(t, changed, "--accept-diff")
	if code != 1 || !strings.Contains(errOut, "--confirm "+loadclient.ConfirmCode(e.client)) {
		t.Fatalf("без подтверждения: %d %s", code, errOut)
	}
	code, out, errOut = e.salesLoad(t, changed, "--accept-diff", "--confirm", loadclient.ConfirmCode(e.client))
	if code != 0 || !strings.Contains(out, "изменённых 5") {
		t.Fatalf("с подтверждением: %d %s %s", code, out, errOut)
	}
	var d models.SalesDaily
	e.db.Where("client_id = ?", e.client).Order("day").First(&d)
	if d.RevenueKopecks != 30000 {
		t.Errorf("выручка дня %d", d.RevenueKopecks)
	}
}

func TestSalesLoadOlderFileNeedsAllowOlder(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	if code, _, errOut := e.salesLoad(t, e.file(t, "a.jsonl", "item", "A", itemLines(1, 9, 1))); code != 0 {
		t.Fatal(errOut)
	}
	short := e.file(t, "b.jsonl", "item", "A", itemLines(1, 5, 1))
	if code, _, errOut := e.salesLoad(t, short); code != 1 || !strings.Contains(errOut, "--allow-older") {
		t.Fatalf("откат: %d %s", code, errOut)
	}
	if code, _, errOut := e.salesLoad(t, short, "--allow-older"); code != 0 {
		t.Fatalf("с --allow-older: %d %s", code, errOut)
	}
}

func TestSalesLoadDryRunWritesNothingAndNeedsNoBackup(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.file(t, "a.jsonl", "item", "A", itemLines(1, 5, 1))
	var out, errOut bytes.Buffer
	args := []string{"sales-load", "--expect-role", "rehearsal", "--client", e.client.String(), "--store", "A", "--file", f, "--dir", e.dir, "--dry-run", "--backup-dir", e.dir}
	if code := run(args, &out, &errOut); code != 0 || !strings.Contains(out.String(), "пробный прогон, в базу не писалось") {
		t.Fatalf("%d %s %s", code, out.String(), errOut.String())
	}
	if count(e, &models.SalesDaily{}, "client_id = ?", e.client) != 0 || count(e, &models.DataSource{}, "client_id = ?", e.client) != 0 {
		t.Error("пробный прогон не должен писать")
	}
}

func TestSalesLoadNeedsAFreshBackupUnlessSkipped(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.file(t, "a.jsonl", "item", "A", itemLines(1, 3, 1))
	empty := t.TempDir()
	var out, errOut bytes.Buffer
	args := []string{"sales-load", "--expect-role", "rehearsal", "--client", e.client.String(), "--store", "A", "--file", f, "--dir", e.dir, "--backup-dir", empty}
	if code := run(args, &out, &errOut); code != 1 || !strings.Contains(errOut.String(), "нет свежей резервной копии") {
		t.Fatalf("без копии: %d %s", code, errOut.String())
	}
	if err := os.WriteFile(filepath.Join(empty, "db.sql"), []byte("-- копия"), 0o600); err != nil {
		t.Fatal(err)
	}
	out.Reset()
	errOut.Reset()
	if code := run(args, &out, &errOut); code != 0 {
		t.Fatalf("со свежей копией: %d %s", code, errOut.String())
	}
}

func TestSalesLoadRefusesBadArgumentsAndUnsafePlaces(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	good := e.file(t, "a.jsonl", "item", "A", itemLines(1, 3, 1))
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
	}{
		"без магазина":       {[]string{"--client", id, "--file", good}, 2},
		"плохой магазин":     {[]string{"--client", id, "--store", "a b", "--file", good}, 2},
		"без файла":          {[]string{"--client", id, "--store", "A"}, 2},
		"нет файла":          {[]string{"--client", id, "--store", "A", "--file", filepath.Join(e.dir, "нет.jsonl")}, 2},
		"пустой файл":        {[]string{"--client", id, "--store", "A", "--file", empty}, 2},
		"мусор":              {[]string{"--client", id, "--store", "A", "--file", garbage}, 2},
		"плохая дата":        {[]string{"--client", id, "--store", "A", "--file", good, "--expect-to", "завтра"}, 2},
		"период наоборот":    {[]string{"--client", id, "--store", "A", "--file", good, "--expect-from", "2026-03-10", "--expect-to", "2026-03-01"}, 2},
		"нет магазина":       {[]string{"--client", id, "--store", "Z", "--file", good}, 1},
		"клиент не UUID":     {[]string{"--client", "Клиент А", "--store", "A", "--file", good}, 2},
		"нет клиента":        {[]string{"--client", "00000000-0000-0000-0000-000000000001", "--store", "A", "--file", good}, 1},
		"файл в репозитории": {[]string{"--client", id, "--store", "A", "--file", filepath.Join(repoRoot(), "go.mod")}, 2},
	}
	for name, c := range cases {
		var out, errOut bytes.Buffer
		args := append([]string{"sales-load", "--expect-role", "rehearsal", "--dir", e.dir, "--no-backup-check"}, c.args...)
		code := run(args, &out, &errOut)
		if code != c.code {
			t.Errorf("%s: код %d, нужен %d (%s)", name, code, c.code, errOut.String())
		}
		if name == "файл в репозитории" && !strings.Contains(errOut.String(), "путь внутри репозитория запрещён") {
			t.Errorf("%s: нужен отказ по пути, а не по разбору: %q", name, errOut.String())
		}
		if strings.Contains(out.String()+errOut.String(), "не json") {
			t.Errorf("%s: содержимое файла в выводе", name)
		}
	}
	var out, errOut bytes.Buffer
	args := []string{"sales-load", "--expect-role", "prod", "--client", id, "--store", "A", "--file", good, "--dir", e.dir, "--no-backup-check"}
	if code := run(args, &out, &errOut); code != 1 {
		t.Errorf("боевая роль: %d", code)
	}
	if count(e, &models.SalesDaily{}, "client_id = ?", e.client) != 0 {
		t.Error("отказы ничего не пишут")
	}
}

func TestSalesLoadReportsGapsAndEarlyEndAndDayOnlyFiles(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	lines := append(itemLines(1, 2, 1), itemLines(8, 8, 1)...)
	code, out, errOut := e.salesLoad(t, e.file(t, "a.jsonl", "item", "A", lines), "--expect-from", "2026-03-01", "--expect-to", "2026-03-20")
	if code != 0 || !strings.Contains(out, "пустые серии дней внутри периода (от 3 дней): 1, самая длинная 5 дн.") || !strings.Contains(out, "ДАННЫЕ КОНЧАЮТСЯ РАНЬШЕ ЗАЯВЛЕННОГО на 12 дн.") {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
	var src models.DataSource
	e.db.Where("client_id = ?", e.client).First(&src)
	if src.ExpectedFrom == nil || src.ExpectedFrom.Format("2006-01-02") != "2026-03-01" || src.ExpectedTo == nil || src.ExpectedTo.Format("2006-01-02") != "2026-03-20" {
		t.Errorf("заявленный период не записан: %+v", src)
	}
	e.addStore(t, "B", "Магазин Б")
	day := e.file(t, "d.jsonl", "day", "B", []sline{{"2026-03-01", 100, 5000, 0, false}, {"2026-03-02", 100, 6000, 0, false}})
	code, out, errOut = e.sales(t, "sales-load", "--client", e.client.String(), "--store", "B", "--file", day, "--dir", e.dir, "--no-backup-check")
	if code != 0 || !strings.Contains(out, "отчёт только по дням: в маржу не входит, идёт в сверку") {
		t.Fatalf("день: %d %s %s", code, out, errOut)
	}
	if strings.Contains(out, "строк без себестоимости") {
		t.Error("у отчёта по дням классов строк нет")
	}
}

func TestSalesStatusListsSourcesWithoutNamesAndSalesUnloadRemovesOne(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	code, out, _ := e.sales(t, "sales-status", "--client", e.client.String())
	if code != 0 || !strings.Contains(out, "магазин A: дней продаж нет") {
		t.Fatalf("пустой статус: %d %s", code, out)
	}
	if c, _, errOut := e.salesLoad(t, e.file(t, "a.jsonl", "item", "A", itemLines(1, 5, 1)), "--expect-to", "2026-03-09"); c != 0 {
		t.Fatal(errOut)
	}
	code, out, errOut := e.sales(t, "sales-status", "--client", e.client.String())
	if code != 0 || !strings.Contains(out, "магазин A: дней 5, период 2026-03-01 … 2026-03-05, пустых серий 0") || !strings.Contains(out, "item, раскладка A") ||
		!strings.Contains(out, "loaded") || !strings.Contains(out, "данные кончаются раньше заявленного на 4 дн.") {
		t.Fatalf("статус: %d %s %s", code, out, errOut)
	}
	if strings.Contains(out, "Магазин") || strings.Contains(out, "Клиент") {
		t.Errorf("названия в статусе: %s", out)
	}
	var src models.DataSource
	e.db.Where("client_id = ?", e.client).First(&src)
	if code, _, errOut := e.sales(t, "sales-unload", "--client", e.client.String(), "--source", src.ID.String()); code != 1 || !strings.Contains(errOut, "--confirm") {
		t.Fatalf("без подтверждения: %d %s", code, errOut)
	}
	code, out, errOut = e.sales(t, "sales-unload", "--client", e.client.String(), "--source", src.ID.String(), "--confirm", loadclient.ConfirmCode(e.client))
	if code != 0 || !strings.Contains(out, "убрано дней продаж 5, строк маржи 5") {
		t.Fatalf("снятие: %d %s %s", code, out, errOut)
	}
	if count(e, &models.SalesDaily{}, "client_id = ?", e.client) != 0 {
		t.Error("дни остались")
	}
	for name, args := range map[string][]string{
		"источник не UUID": {"sales-unload", "--client", e.client.String(), "--source", "x"},
		"нет источника":    {"sales-unload", "--client", e.client.String(), "--source", src.ID.String(), "--confirm", loadclient.ConfirmCode(e.client)},
		"клиент не UUID":   {"sales-status", "--client", "Клиент А"},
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

func TestSalesLoadAcceptsTheCommittedSampleFiles(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	e.addStore(t, "B", "Магазин Б")
	copyOut := func(name string) string { // файлы из репозитория копируются во временный каталог: загрузчик не читает файлы внутри репозитория
		raw, err := os.ReadFile(filepath.Join("..", "..", "internal", "storesales", "testdata", name))
		if err != nil {
			t.Fatal(err)
		}
		p := filepath.Join(e.dir, name)
		if err := os.WriteFile(p, raw, 0o600); err != nil {
			t.Fatal(err)
		}
		return p
	}
	item, day := copyOut("sample_item_A.jsonl"), copyOut("sample_day_B.jsonl")
	if code, out, errOut := e.salesLoad(t, item); code != 0 {
		t.Fatalf("позиции: %d %s %s", code, out, errOut)
	}
	code, out, errOut := e.sales(t, "sales-load", "--client", e.client.String(), "--store", "B", "--file", day, "--dir", e.dir, "--no-backup-check")
	if code != 0 {
		t.Fatalf("дни: %d %s %s", code, out, errOut)
	}
}

func TestSalesLoadTrimsTheStoreCode(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.file(t, "a.jsonl", "item", "A", itemLines(1, 3, 1))
	code, out, errOut := e.sales(t, "sales-load", "--client", e.client.String(), "--store", " A ", "--file", f, "--dir", e.dir, "--no-backup-check")
	if code != 0 {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
}

func (e *env) rules(t *testing.T, body string) {
	t.Helper()
	if err := os.WriteFile(filepath.Join(e.dir, "categories.json"), []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestSalesLoadSyncsExclusionsFromTheRulesFileAndPrintsOnlyCounters(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	e.rules(t, `{"version":1,"sales_exclusions":[`+
		`{"store":"A","date":"2026-03-03","amount_kopecks":10000},{"store":"A","date":"2026-03-04","amount_kopecks":77777},`+
		`{"store":"A","date":"2026-03-30","amount_kopecks":10000},{"store":"B","date":"2026-03-03","amount_kopecks":10000}]}`)
	code, out, errOut := e.salesLoad(t, e.file(t, "a.jsonl", "item", "A", itemLines(1, 5, 1)))
	if code != 0 {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
	if !strings.Contains(out, "исключения из сверки: подтверждено 1, неоднозначно 0, нет строки в файле 1, ждут файла 1") ||
		!strings.Contains(out, "ВНИМАНИЕ: записей списка, которые сверка не применит: 1 (неоднозначно 0, нет строки 1)") {
		t.Errorf("итог по исключениям:\n%s", out)
	}
	for _, leak := range []string{"77777", "10000", "2026-03-03"} {
		if strings.Contains(out+errOut, leak) {
			t.Errorf("в выводе значение %q из файла правил", leak)
		}
	}
	if n := count(e, &models.SalesExclusion{}, "client_id = ?", e.client); n != 3 {
		t.Errorf("записей магазина A должно быть 3 (запись магазина B не берётся): %d", n)
	}
	code, out, _ = e.sales(t, "sales-status", "--client", e.client.String())
	if code != 0 || !strings.Contains(out, "исключения из сверки: подтверждено 1, неоднозначно 0, нет строки 1, ждут 1") {
		t.Errorf("статус: %s", out)
	}
	// тот же файл при изменённом списке обновляет список
	e.rules(t, `{"version":1,"sales_exclusions":[{"store":"A","date":"2026-03-03","amount_kopecks":10000}]}`)
	code, out, _ = e.salesLoad(t, e.file(t, "a.jsonl", "item", "A", itemLines(1, 5, 1)))
	if code != 0 || !strings.Contains(out, "уже загружено") || !strings.Contains(out, "исключения из сверки: подтверждено 1, неоднозначно 0, нет строки в файле 0, ждут файла 0") ||
		strings.Contains(out, "ВНИМАНИЕ") {
		t.Errorf("повтор: %d\n%s", code, out)
	}
}

func TestSalesLoadWithoutARulesFileSaysTheListWasNotChangedAndABadFileStops(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.file(t, "a.jsonl", "item", "A", itemLines(1, 3, 1))
	code, out, _ := e.salesLoad(t, f)
	if code != 0 || !strings.Contains(out, "файла правил клиента нет: список исключений из сверки не менялся") {
		t.Errorf("%d %s", code, out)
	}
	e.rules(t, `{"version":1,"sales_exclusions":[{"store":"A","date":"2026-03-03","amount_kopecks":0}]}`)
	code, _, errOut := e.salesLoad(t, e.file(t, "b.jsonl", "item", "A", itemLines(1, 4, 1)))
	if code != 2 || strings.Contains(errOut, "2026-03-03") {
		t.Errorf("плохой файл правил: %d %q", code, errOut)
	}
	if count(e, &models.DataSource{}, "client_id = ?", e.client) != 1 {
		t.Error("при плохих правилах ничего не загружается")
	}
}

func (e *env) ledger(t *testing.T, docs ...[2]any) {
	t.Helper()
	var es []import1c.Entry
	for i, d := range docs {
		kop := d[1].(int64)
		name := "Реализация (акт, накладная, УПД) 00" + string(rune('1'+i)) + " от 05.03.2026"
		x := entry(10+i, d[0].(string), "62.01", "90.01.1", kop, "", "")
		x.Doc = &name
		es = append(es, x)
	}
	// документ реализации, проведённый не на выручку (62 → 91): покупателю, но не выручка, кандидатом не считается
	otherName := "Реализация (акт, накладная, УПД) 008 от 09.03.2026"
	other := entry(70, "2026-03-09", "62.01", "91.01.1", 9000000, "", "")
	other.Doc = &otherName
	es = append(es, other)
	// документ реализации на выручку, но не с расчётов с покупателями (76 → 90): кандидатом не считается
	thirdName := "Реализация (акт, накладная, УПД) 010 от 09.03.2026"
	third := entry(80, "2026-03-09", "76.09", "90.01.1", 9000000, "", "")
	third.Doc = &thirdName
	es = append(es, third)
	// проводка реализации с нулевой суммой документом не считается
	zeroName := "Реализация (акт, накладная, УПД) 009 от 05.03.2026"
	zero := entry(60, "2026-03-05", "62.01", "90.01.1", 0, "", "")
	zero.Doc = &zeroName
	es = append(es, zero)
	// розничная проводка того же дня, которая документом реализации покупателю не считается
	es = append(es, entry(50, "2026-03-05", "50.01", "90.01.1", 6000000, "", ""))
	writeBook(t, e.dir, es)
}

func TestSalesSuggestWritesCandidatesToAPrivateFileAndPrintsCounters(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	lines := append(itemLines(1, 3, 1), sline{"2026-03-05", 1000, 6000000, 3000000, true}, sline{"2026-03-06", 1000, 7000000, 3500000, true}, sline{"2026-03-08", 1000, 8000000, 4000000, true},
		sline{"2026-03-09", 1000, 9000000, 4500000, true})
	f := e.file(t, "a.jsonl", "item", "A", lines)
	e.ledger(t, [2]any{"2026-03-05", int64(6000000)}, [2]any{"2026-03-07", int64(7000000)}, [2]any{"2026-03-08", int64(8000000)})
	e.rules(t, `{"version":1,"sales_exclusions":[{"store":"A","date":"2026-03-08","amount_kopecks":8000000}]}`)
	var outb, errb bytes.Buffer
	code := run([]string{"sales-suggest", "--client", e.client.String(), "--store", "A", "--file", f, "--dir", e.dir}, &outb, &errb)
	out, errOut := outb.String(), errb.String()
	if code != 0 || !strings.Contains(out, "строк не меньше порога 4, документов реализации покупателям в книге 3, кандидатов 2 на сумму 130000 ₽, неоднозначных 0") {
		t.Fatalf("%d %s %s", code, out, errOut)
	}
	for _, leak := range []string{"2026-03-05", "6000000", "7000000"} {
		if strings.Contains(out, leak) {
			t.Errorf("в выводе значение %q", leak)
		}
	}
	dest := filepath.Join(e.dir, "sales_suggest.md")
	raw, err := os.ReadFile(dest)
	if err != nil || !strings.Contains(string(raw), `{"store": "A", "date": "2026-03-05", "amount_kopecks": 6000000}`) ||
		!strings.Contains(string(raw), `{"store": "A", "date": "2026-03-06", "amount_kopecks": 7000000}`) || strings.Contains(string(raw), "8000000") {
		t.Fatalf("файл кандидатов: %v\n%s", err, raw)
	}
	if st, _ := os.Stat(dest); st.Mode().Perm() != 0o600 {
		t.Errorf("права файла %v", st.Mode().Perm())
	}
}

func TestSalesSuggestRefusals(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	item := e.file(t, "a.jsonl", "item", "A", itemLines(1, 3, 1))
	day := e.file(t, "d.jsonl", "day", "B", []sline{{"2026-03-01", 100, 5000, 0, false}})
	e.ledger(t, [2]any{"2026-03-05", int64(6000000)})
	id := e.client.String()
	cases := map[string][]string{
		"без магазина":          {"--client", id, "--file", item},
		"плохой магазин":        {"--client", id, "--store", "a", "--file", item},
		"без файла":             {"--client", id, "--store", "A"},
		"нет файла":             {"--client", id, "--store", "A", "--file", filepath.Join(e.dir, "нет.jsonl")},
		"отчёт по дням":         {"--client", id, "--store", "A", "--file", day},
		"плохой порог":          {"--client", id, "--store", "A", "--file", item, "--min-amount-kopecks", "0"},
		"клиент не UUID":        {"--client", "Клиент А", "--store", "A", "--file", item},
		"файл в репозитории":    {"--client", id, "--store", "A", "--file", filepath.Join(repoRoot(), "go.mod")},
		"нет книги":             {"--client", id, "--store", "A", "--file", item, "--ledger", filepath.Join(e.dir, "нет.jsonl")},
		"правила в репозитории": {"--client", id, "--store", "A", "--file", item, "--rules", filepath.Join(repoRoot(), "go.mod")},
		"вывод в репозитории":   {"--client", id, "--store", "A", "--file", item, "--out", filepath.Join(repoRoot(), "zz_suggest.md")},
	}
	for name, a := range cases {
		var out, errOut bytes.Buffer
		if code := run(append([]string{"sales-suggest", "--dir", e.dir}, a...), &out, &errOut); code != 2 {
			t.Errorf("%s: код %d (%s)", name, code, errOut.String())
		}
	}
	if _, err := os.Stat(filepath.Join(e.dir, "sales_suggest.md")); err == nil {
		t.Error("отказы файл не пишут")
	}
}

func TestSalesSuggestThresholdIsInclusiveAndAmbiguousPlacesAreMarked(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	lines := []sline{{"2026-03-05", 1000, 6000000, 1, true}, {"2026-03-05", 1000, 6000000, 1, true}, {"2026-03-06", 1000, 7000000, 1, true}}
	f := e.file(t, "a.jsonl", "item", "A", lines)
	e.ledger(t, [2]any{"2026-03-05", int64(6000000)}, [2]any{"2026-03-05", int64(6000000)}, [2]any{"2026-03-06", int64(7000000)})
	var out, errOut bytes.Buffer
	code := run([]string{"sales-suggest", "--client", e.client.String(), "--store", "A", "--file", f, "--dir", e.dir, "--min-amount-kopecks", "6000000"}, &out, &errOut)
	if code != 0 || !strings.Contains(out.String(), "строк не меньше порога 3, документов реализации покупателям в книге 3, кандидатов 2 на сумму 130000 ₽, неоднозначных 1") {
		t.Fatalf("%d %s %s", code, out.String(), errOut.String())
	}
	raw, _ := os.ReadFile(filepath.Join(e.dir, "sales_suggest.md"))
	if !strings.Contains(string(raw), "неоднозначно: сверка такую запись не применит") {
		t.Errorf("неоднозначная запись не помечена:\n%s", raw)
	}
	out.Reset()
	errOut.Reset()
	code = run([]string{"sales-suggest", "--client", e.client.String(), "--store", "A", "--file", f, "--dir", e.dir, "--min-amount-kopecks", "6000001"}, &out, &errOut)
	if code != 0 || !strings.Contains(out.String(), "строк не меньше порога 1, ") || !strings.Contains(out.String(), "кандидатов 1 ") {
		t.Errorf("порог 6000001: %d %s", code, out.String())
	}
}

func TestSalesLoadRefusesRulesAndDirectoryInsideTheRepository(t *testing.T) {
	e := setup(t)
	e.salesEnv(t)
	f := e.file(t, "a.jsonl", "item", "A", itemLines(1, 3, 1))
	for name, extra := range map[string][]string{
		"правила в репозитории": {"--rules", filepath.Join(repoRoot(), "go.mod")},
		"каталог в репозитории": {"--dir", filepath.Join(repoRoot(), "zz_clientdir")},
	} {
		var out, errOut bytes.Buffer
		args := append([]string{"sales-load", "--client", e.client.String(), "--store", "A", "--file", f, "--no-backup-check", "--dir", e.dir}, extra...)
		if code := run(args, &out, &errOut); code != 2 || !strings.Contains(errOut.String(), "внутри репозитория") {
			t.Errorf("%s: код %d: %s", name, code, errOut.String())
		}
	}
	if count(e, &models.DataSource{}, "client_id = ?", e.client) != 0 {
		t.Error("при отказе ничего не загружается")
	}
}
