package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Тесты CLI на выдуманной книге проводок и выдуманном конфиге; к базе не подключаются (проверяются отказы и пробный прогон).

const ledger = `{"seq":1,"n":"1","date":"2022-12-31","doc":"Операция","dt":"51","kt":"000","dt_kind":"balance","kt_kind":"opening","amount":100000,"sub_dt":null,"sub_kt":null,"s_dt":[null,null,null],"s_kt":[null,null,null],"qty_dt":null,"qty_kt":null,"note":null}
{"seq":2,"n":"2","date":"2023-02-03","doc":"Поступление на расчетный счет","dt":"51","kt":"90.01.1","dt_kind":"balance","kt_kind":"balance","amount":25000,"sub_dt":null,"sub_kt":null,"s_dt":[null,null,null],"s_kt":["Розничная торговля",null,null],"qty_dt":null,"qty_kt":null,"note":null}
{"seq":3,"n":"3","date":"2023-02-10","doc":"Списание с расчетного счета","dt":"70","kt":"51","dt_kind":"balance","kt_kind":"balance","amount":10000,"sub_dt":null,"sub_kt":null,"s_dt":["Сотрудник 1",null,null],"s_kt":[null,null,null],"qty_dt":null,"qty_kt":null,"note":null}
{"seq":4,"n":"4","date":"2023-02-28","doc":"Регламентная операция","dt":"90.01.1","kt":"90.09","dt_kind":"balance","kt_kind":"balance","amount":25000,"sub_dt":null,"sub_kt":null,"s_dt":[null,null,null],"s_kt":[null,null,null],"qty_dt":null,"qty_kt":null,"note":null}
{"seq":5,"n":"5","date":"2023-02-28","doc":"Регламентная операция","dt":"90.09","kt":"99.01.1","dt_kind":"balance","kt_kind":"balance","amount":25000,"sub_dt":null,"sub_kt":null,"s_dt":[null,null,null],"s_kt":[null,null,null],"qty_dt":null,"qty_kt":null,"note":null}
`

func write(t *testing.T, path, text string, mode os.FileMode) {
	t.Helper()
	if err := os.WriteFile(path, []byte(text), mode); err != nil {
		t.Fatal(err)
	}
}

type env struct {
	dir, cfg, ledger, recon, aliases, report string
}

func setup(t *testing.T, dsn string, mode os.FileMode) env {
	t.Helper()
	d := t.TempDir()
	e := env{dir: d, cfg: filepath.Join(d, "pilot.env"), ledger: filepath.Join(d, "ledger.jsonl"), recon: filepath.Join(d, "recon.md"), aliases: filepath.Join(d, "aliases.json"), report: filepath.Join(d, "load.md")}
	write(t, e.cfg, "PILOT_DATABASE_URL='"+dsn+"'\n", mode)
	if err := os.Chmod(e.cfg, mode); err != nil {
		t.Fatal(err)
	}
	write(t, e.ledger, ledger, 0o600)
	sum := sha256.Sum256([]byte(ledger))
	write(t, e.recon, "Книга проводок: sha256 "+hex.EncodeToString(sum[:])+", строк 5\n\nИТОГ: сошлось (расхождения только из файла исключений)\n", 0o600)
	return e
}

func (e env) args(extra ...string) []string {
	return append([]string{"--config", e.cfg, "--ledger", e.ledger, "--recon", e.recon, "--aliases", e.aliases, "--report", e.report}, extra...)
}

const goodDSN = "host=127.0.0.1 user=u password=SYNTHETIC-pw-1 dbname=assistant_pilot port=5432 sslmode=disable"

func do(args []string) (int, string, string) {
	var out, errw bytes.Buffer
	code := run(args, &out, &errw)
	return code, out.String(), errw.String()
}

func TestDryRunEndToEnd(t *testing.T) {
	e := setup(t, goodDSN, 0o600)
	code, out, errw := do(e.args("--dry-run", "--today", "2026-12-02", "--cutoff", "2023-03-01"))
	if code != 0 {
		t.Fatalf("код %d: %s %s", code, out, errw)
	}
	for _, want := range []string{"as_of пилота: 2025-03-01", "отсечка оригинала 2023-03-01", "сдвиг +2 лет", "расхождений 0"} {
		if !strings.Contains(out, want) {
			t.Errorf("в выводе нет %q: %s", want, out)
		}
	}
	rep, err := os.ReadFile(e.report)
	if err != nil || !strings.Contains(string(rep), "Набор неполный") || !strings.Contains(string(rep), "ИТОГ КОНТРОЛЯ: сошлось") {
		t.Errorf("отчёт загрузки: %v %s", err, rep)
	}
	if st, _ := os.Stat(e.report); st.Mode().Perm() != 0o600 {
		t.Errorf("права отчёта %v", st.Mode().Perm())
	}
	for _, s := range []string{out, errw, string(rep)} {
		if strings.Contains(s, "SYNTHETIC-pw-1") || strings.Contains(s, "Сотрудник 1") {
			t.Error("пароль или имя в выводе")
		}
	}
	if _, err := os.Stat(e.aliases); err == nil {
		t.Error("пробный прогон не должен писать таблицу псевдонимов")
	}
}

func TestDefaultCutoffIsRunDateMinusShift(t *testing.T) {
	e := setup(t, goodDSN, 0o600)
	code, out, errw := do(e.args("--dry-run", "--today", "2026-12-02"))
	if code != 0 {
		t.Fatalf("код %d: %s %s", code, out, errw)
	}
	if !strings.Contains(out, "as_of пилота: 2026-12-02 (отсечка оригинала 2024-12-02") {
		t.Errorf("по умолчанию as_of равен дате запуска: %s", out)
	}
	code, out, _ = do(e.args("--dry-run", "--today", "2026-12-02", "--shift-years", "1"))
	if code != 0 || !strings.Contains(out, "отсечка оригинала 2025-12-02, сдвиг +1 лет") {
		t.Errorf("сдвиг как параметр: %d %s", code, out)
	}
}

func TestRefusals(t *testing.T) {
	cases := []struct {
		name  string
		setup func() env
		args  []string
		want  string
	}{
		{"права конфига", func() env { return setup(t, goodDSN, 0o644) }, nil, "chmod 600"},
		{"рабочая база", func() env { return setup(t, strings.Replace(goodDSN, "assistant_pilot", "assistant", 1), 0o600) }, nil, "assistant_pilot"},
		{"тестовая база", func() env { return setup(t, strings.Replace(goodDSN, "assistant_pilot", "assistant_test", 1), 0o600) }, nil, "assistant_pilot"},
		{"удалённый хост", func() env { return setup(t, strings.Replace(goodDSN, "127.0.0.1", "db.example.test", 1), 0o600) }, nil, "не локальный"},
		{"нет конфига", func() env { e := setup(t, goodDSN, 0o600); _ = os.Remove(e.cfg); return e }, nil, "нет конфига"},
		{"неверная дата отсечки", func() env { return setup(t, goodDSN, 0o600) }, []string{"--cutoff", "02.03.2023"}, "--cutoff"},
	}
	for _, c := range cases {
		e := c.setup()
		code, out, errw := do(e.args(append([]string{"--dry-run", "--today", "2026-12-02"}, c.args...)...))
		if code != 2 || !strings.Contains(errw, c.want) {
			t.Errorf("%s: код %d, вывод %q", c.name, code, errw)
		}
		if strings.Contains(out+errw, "SYNTHETIC-pw-1") {
			t.Errorf("%s: пароль в выводе", c.name)
		}
		if _, err := os.Stat(e.report); err == nil {
			t.Errorf("%s: отчёт записан при отказе", c.name)
		}
	}
}

func TestGateBlocksTheLoad(t *testing.T) {
	for name, text := range map[string]string{
		"нет итога":                "Книга проводок: sha256 %s\n\nИТОГ: НЕ СОШЛОСЬ\n",
		"непринятое расхождение":   "Книга проводок: sha256 %s\n- [РАСХОЖДЕНИЕ] С1 | 41\nИТОГ: сошлось\n",
		"несработавшее исключение": "Книга проводок: sha256 %s\n- [НЕ СРАБОТАЛО] С1\nИТОГ: сошлось\n",
		"чужая книга":              "Книга проводок: sha256 " + strings.Repeat("0", 64) + "\nИТОГ: сошлось\n",
	} {
		e := setup(t, goodDSN, 0o600)
		sum := sha256.Sum256([]byte(ledger))
		body := text
		if strings.Contains(text, "%s") {
			body = strings.Replace(text, "%s", hex.EncodeToString(sum[:]), 1)
		}
		write(t, e.recon, body, 0o600)
		code, _, errw := do(e.args("--dry-run", "--today", "2026-12-02"))
		if code != 2 || !strings.Contains(errw, "загрузка запрещена") && !strings.Contains(errw, "другой книге") {
			t.Errorf("%s: код %d, вывод %q", name, code, errw)
		}
		if _, err := os.Stat(e.report); err == nil {
			t.Errorf("%s: отчёт записан при закрытом шлюзе", name)
		}
	}
}

func TestPathsInsideTheRepoAreRefused(t *testing.T) {
	e := setup(t, goodDSN, 0o600)
	wd, _ := os.Getwd()
	inside := filepath.Join(wd, "load_report_test_output.md")
	defer func() { _ = os.Remove(inside) }()
	code, _, errw := do(e.args("--dry-run", "--today", "2026-12-02", "--report", inside))
	if code != 2 || !strings.Contains(errw, "внутри репозитория") {
		t.Errorf("код %d, вывод %q", code, errw)
	}
	if _, err := os.Stat(inside); err == nil {
		t.Error("отчёт записан внутрь репозитория")
	}
}
