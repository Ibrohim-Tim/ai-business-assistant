// import1c — загрузчик тестовых данных 1С в пилотную базу assistant_pilot (docs/import-1c.md, README, раздел «Пилот: данные 1С»).
//
// Читает книгу проводок (ledger.jsonl) и отчёт сверки, которые пишет backend/tools/import1c; без чистого отчёта сверки (нет непринятых расхождений и
// несработавших исключений, отпечаток книги совпадает) не загружает ничего. Считает остаток 51+57 по дням, доходы и расходы кассовым методом,
// долги по FIFO и сроки; заменяет данные пилотного клиента в одной транзакции; сверяет базу с книгой независимым пересчётом (С6–С8) и при расхождении откатывает запись.
//
// Набор неполный: прибыль и расходы не отражают реальный бизнес; набор нужен для проверки механики приложения.
// Все даты сдвигаются на +2 года (29 февраля на 28 февраля), отсечка --cutoff по умолчанию «дата запуска минус 2 года», поэтому as_of пилота равен дате запуска.
//
// Конфиг вне репозитория (по умолчанию ~/ClientData/work/pilot.env, права 600): PILOT_DATABASE_URL (база только assistant_pilot), необязательные
// PILOT_SHIFT_YEARS, PILOT_DEBT_TERM_DAYS, PILOT_WINDOW_START. DATABASE_URL рабочей базы не читается. Коды возврата: 0 готово, 1 контроль нашёл расхождения
// (записи нет), 2 ошибка запуска или шлюз закрыт.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/joho/godotenv"
	"gorm.io/gorm"

	"assistant-backend/internal/db"
	"assistant-backend/internal/import1c"
	"assistant-backend/internal/stores"
)

func main() { os.Exit(run(os.Args[1:], os.Stdout, os.Stderr)) }

// say пишет в поток вывода; ошибка записи в терминал здесь не обрабатывается.
func say(w io.Writer, format string, a ...any) { _, _ = fmt.Fprintf(w, format, a...) }

func expand(p string) string {
	if strings.HasPrefix(p, "~/") {
		if h, err := os.UserHomeDir(); err == nil {
			return filepath.Join(h, p[2:])
		}
	}
	return p
}

// repoRoot ищет каталог с .git выше текущего.
func repoRoot() string {
	d, err := os.Getwd()
	if err != nil {
		return ""
	}
	for {
		if _, err := os.Stat(filepath.Join(d, ".git")); err == nil {
			r, _ := filepath.EvalSymlinks(d)
			return r
		}
		if p := filepath.Dir(d); p != d {
			d = p
			continue
		}
		return ""
	}
}

func insideRepo(path, root string) bool {
	if root == "" {
		return false
	}
	abs, err := filepath.Abs(path)
	if err != nil {
		return true
	}
	if r, err := filepath.EvalSymlinks(filepath.Dir(abs)); err == nil {
		abs = filepath.Join(r, filepath.Base(abs))
	}
	return abs == root || strings.HasPrefix(abs, root+string(filepath.Separator))
}

func moscowToday(now time.Time) time.Time {
	loc, err := time.LoadLocation("Europe/Moscow")
	if err != nil {
		loc = time.FixedZone("MSK", 3*3600)
	}
	n := now.In(loc)
	return import1c.Day(n.Year(), n.Month(), n.Day())
}

func run(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("import1c", flag.ContinueOnError)
	fs.SetOutput(errw)
	work := "~/ClientData/work"
	cfgPath := fs.String("config", work+"/pilot.env", "конфиг пилота (вне репозитория, права 600)")
	ledgerPath := fs.String("ledger", work+"/ledger.jsonl", "книга проводок")
	reconPath := fs.String("recon", work+"/recon_report.md", "отчёт сверки")
	aliasPath := fs.String("aliases", work+"/aliases.json", "таблица псевдонимов контрагентов (права 600)")
	reportPath := fs.String("report", work+"/load_report.md", "куда записать отчёт загрузки")
	storesPath := fs.String("stores", work+"/stores.json", "зерно и пороги тестовой разбивки по магазинам (вне репозитория, права 600; нет файла: выводится из итогов и записывается)")
	cutoffStr := fs.String("cutoff", "", "отсечка в терминах оригинала ГГГГ-ММ-ДД (по умолчанию дата запуска минус сдвиг)")
	todayStr := fs.String("today", "", "дата запуска ГГГГ-ММ-ДД (для проверок; по умолчанию сегодня по Москве)")
	shift := fs.Int("shift-years", -1, "сдвиг дат в годах (по умолчанию PILOT_SHIFT_YEARS или 2)")
	allowRemote := fs.Bool("allow-remote", false, "разрешить нелокальный хост базы")
	dry := fs.Bool("dry-run", false, "посчитать и вывести отчёт, в базу не писать")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	fail := func(format string, a ...any) int {
		say(errw, format+"\n", a...)
		return 2
	}

	root := repoRoot()
	for _, p := range []string{*cfgPath, *ledgerPath, *reconPath, *aliasPath, *reportPath, *storesPath} {
		if insideRepo(expand(p), root) {
			return fail("путь внутри репозитория запрещён: данные клиента не должны попадать в репозиторий")
		}
	}

	// конфиг: права 600, DATABASE_URL рабочей базы не читается
	cp := expand(*cfgPath)
	st, err := os.Stat(cp)
	if err != nil {
		return fail("нет конфига пилота: создайте %s (PILOT_DATABASE_URL, права 600)", *cfgPath)
	}
	if st.Mode().Perm()&0o077 != 0 {
		return fail("конфиг пилота доступен другим пользователям: chmod 600")
	}
	env, err := godotenv.Read(cp)
	if err != nil {
		return fail("конфиг пилота не читается")
	}
	dsn := strings.TrimSpace(env["PILOT_DATABASE_URL"])
	if dsn == "" {
		return fail("в конфиге нет PILOT_DATABASE_URL")
	}
	host, err := import1c.CheckTarget(dsn, *allowRemote)
	if err != nil {
		return fail("отказ: %v", err)
	}

	opts := import1c.Options{ShiftYears: 2, DebtTermDays: 14}
	if v := env["PILOT_SHIFT_YEARS"]; v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 0 || n > 10 {
			return fail("PILOT_SHIFT_YEARS должно быть целым от 0 до 10")
		}
		opts.ShiftYears = n
	}
	if *shift >= 0 {
		opts.ShiftYears = *shift
	}
	if v := env["PILOT_DEBT_TERM_DAYS"]; v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 0 || n > 365 {
			return fail("PILOT_DEBT_TERM_DAYS должно быть целым от 0 до 365")
		}
		opts.DebtTermDays = n
	}
	opts.WindowStart = import1c.Day(2023, 1, 1)
	if v := env["PILOT_WINDOW_START"]; v != "" {
		d, err := time.Parse("2006-01-02", v)
		if err != nil {
			return fail("PILOT_WINDOW_START: нужна дата ГГГГ-ММ-ДД")
		}
		opts.WindowStart = d
	}
	today := moscowToday(time.Now())
	if *todayStr != "" {
		d, err := time.Parse("2006-01-02", *todayStr)
		if err != nil {
			return fail("--today: нужна дата ГГГГ-ММ-ДД")
		}
		today = d
	}
	opts.Cutoff = import1c.DefaultCutoff(today, opts.ShiftYears)
	if *cutoffStr != "" {
		d, err := time.Parse("2006-01-02", *cutoffStr)
		if err != nil {
			return fail("--cutoff: нужна дата ГГГГ-ММ-ДД")
		}
		opts.Cutoff = d
	}

	entries, sha, err := import1c.ReadLedger(expand(*ledgerPath))
	if err != nil {
		return fail("%v", err)
	}
	if err := import1c.CheckGate(expand(*reconPath), sha); err != nil {
		return fail("%v", err)
	}
	res, err := import1c.Run(entries, opts)
	if err != nil {
		return fail("%v", err)
	}
	al, err := import1c.LoadAliases(expand(*aliasPath))
	if err != nil {
		return fail("%v", err)
	}
	al.Assign(res)
	rows := import1c.BuildRows(res, al)
	// сведения для «Контроля учёта»: дата загрузки и итог сверки загрузчика на строках в памяти (после записи контроль идёт ещё раз по базе)
	rows.Facts = import1c.WithLoadedAt(rows.Facts, today)
	rows.Facts = append(rows.Facts, import1c.ControlFact(import1c.Control(entries, opts, res, al, rows)))
	// итоги сверки с отчётами 1С (отчёт сверки уже проверен шлюзом): сколько сверено, расхождений и разобрано вручную
	if recon, err := import1c.ReadRecon(expand(*reconPath)); err == nil {
		rows.Facts = append(rows.Facts, import1c.ReconFacts(recon)...)
	}

	in := import1c.ReportInput{Run: today, DryRun: *dry, LedgerRows: len(entries), LedgerSHA: sha, Res: res, Rows: rows, Counts: import1c.CountsOf(rows)}
	var runErr error
	clientID := ""
	if *dry {
		in.Control = import1c.Control(entries, opts, res, al, rows)
	} else {
		ctx := context.Background()
		created, err := import1c.EnsureDatabase(ctx, dsn)
		if err != nil {
			return fail("%v", err)
		}
		in.Created = created
		g, err := db.Connect(dsn)
		if err != nil {
			return fail("не удалось подключиться к базе пилота")
		}
		if sqlDB, err := g.DB(); err == nil {
			defer func() { _ = sqlDB.Close() }()
		}
		if err := db.Migrate(g); err != nil {
			return fail("не удалось выполнить миграции пилотной базы")
		}
		paidUntil := today.AddDate(1, 0, 0)
		id, counts, err := import1c.Replace(g, rows, paidUntil, func(tx *gorm.DB, id uuid.UUID, stored import1c.Rows) error {
			in.Control = import1c.Control(entries, opts, res, al, stored)
			if len(in.Control.Findings) > 0 {
				return import1c.ErrControlFailed
			}
			// тестовая разбивка по магазинам, отделам и сотрудникам: тот же шаг, та же транзакция (docs/design/stores.md)
			return rebuildStores(tx, id, expand(*storesPath))
		})
		in.Counts = counts
		clientID = id.String()
		runErr = err
	}
	text := import1c.Report(in)
	if err := writePrivate(expand(*reportPath), text); err != nil {
		return fail("отчёт загрузки не записан")
	}
	say(out, "база: %s на %s\n", import1c.PilotDatabase, host)
	say(out, "строк: %s\n", in.Counts)
	if clientID != "" && clientID != "00000000-0000-0000-0000-000000000000" {
		say(out, "клиент пилота: %s, id %s\n", import1c.ClientName, clientID)
	}
	say(out, "контроль: расхождений %d; отчёт: %s\n", len(in.Control.Findings), *reportPath)
	switch {
	case errors.Is(runErr, import1c.ErrControlFailed):
		say(errw, "%s\n", "контроль после загрузки нашёл расхождения: запись отменена (подробности в отчёте)")
		return 1
	case runErr != nil:
		return fail("загрузка не выполнена: %v", sanitize(runErr))
	}
	if !*dry {
		if err := al.Save(expand(*aliasPath)); err != nil {
			return fail("%v", err)
		}
	}
	say(out, "as_of пилота: %s (отсечка оригинала %s, сдвиг +%d лет)\n", import1c.AsOf(opts).Format("2006-01-02"), opts.Cutoff.Format("2006-01-02"), opts.ShiftYears)
	return 0
}

// rebuildStores пересоздаёт тестовую разбивку пилота в транзакции загрузки. Конфиг (зерно, пороги по кривой выручки, средняя зарплата) лежит вне
// репозитория; если файла нет, он выводится из итогов клиента и записывается с правами 600 (дальше значения не меняются сами).
func rebuildStores(tx *gorm.DB, clientID uuid.UUID, path string) error {
	cfg, ok, err := stores.LoadConfig(path)
	if err != nil {
		return err
	}
	if !ok {
		inc, exp, _, _, err := stores.Rows(tx, clientID)
		if err != nil {
			return err
		}
		cfg = stores.DeriveConfig(20261214, inc, exp)
		if err := stores.SaveConfig(path, cfg); err != nil {
			return err
		}
	}
	_, err = stores.Rebuild(tx, clientID, cfg)
	return err
}

// sanitize не пропускает в вывод текст ошибок драйвера БД (он может содержать значения).
func sanitize(err error) string {
	s := err.Error()
	if strings.Contains(s, "SQLSTATE") || strings.Contains(s, "pq:") || strings.Contains(s, "ERROR:") {
		return "ошибка базы данных (подробности скрыты)"
	}
	return s
}

func writePrivate(path, text string) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, []byte(text), 0o600); err != nil {
		return err
	}
	if err := os.Chmod(tmp, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}
