// loadclient — загрузка данных настоящего клиента из книги проводок 1С (docs/design/real-client-loader.md, шаги 2–3).
//
//	loadclient init   --expect-role ROLE --name … --industry … --business-kind K --tax-regime R --rate-bps N [--min-tax-bps N] [--vat payer|not_payer|unknown] --accounting cash|accrual
//	loadclient load   --expect-role ROLE --client UUID --closed-through ГГГГ-ММ [--confirm КОД] [--accept-diff] [--allow-older] [--dry-run] [--no-backup-check] …
//	loadclient status --expect-role ROLE --client UUID
//	loadclient stores add | sales-load | sales-status | sales-unload | sales-suggest   (продажи магазинных баз, см. sales.go)
//	loadclient shifts-load | shifts-status | shifts-unload | shifts-suggest   (выручка по сменам кассы ОФД, см. shifts.go)
//	loadclient forecast-check --expect-role ROLE --client UUID [--months N]   (проверка прогноза остатка задним числом, только чтение, см. forecastcheck.go)
//	loadclient migrate --expect-role ROLE   (обновляет схему базы до моделей; для prod отказ, схема боевой базы меняется при выкладке)
//
// База берётся из LOADER_DATABASE_URL (переменная окружения или файл ~/ClientData/work/loader.env, права 600); DATABASE_URL рабочей базы не читается.
// Загрузчик пишет только в базу с записанной ролью из loadclient.AllowedRoles (сейчас только rehearsal: боевая запись не включена), клиент задаётся
// только UUID. `--closed-through` обязателен и ничего не угадывается: сверка закрытия счёта 90 (С8) идёт только по месяцам до него, остальные месяцы
// загружаются, пишутся в `load_runs` и перечисляются в выводе как несверенные. Перед записью проверяется схема базы (отставшая даёт отказ с
// подсказкой `loadclient migrate`). Сдвига дат и тестовой разбивки по магазинам нет. В выводе и журнале нет названий, имён и сумм: счётчики, месяцы и UUID. Коды
// возврата: 0 готово (в том числе «уже загружено»), 1 отказ защиты или контроля, 2 ошибка запуска.
package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/joho/godotenv"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/db"
	"assistant-backend/internal/dbidentity"
	"assistant-backend/internal/import1c"
	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/models"
)

func main() { os.Exit(run(os.Args[1:], os.Stdout, os.Stderr)) }

func say(w io.Writer, format string, a ...any) { _, _ = fmt.Fprintf(w, format, a...) }

func expand(p string) string {
	if strings.HasPrefix(p, "~/") {
		if h, err := os.UserHomeDir(); err == nil {
			return filepath.Join(h, p[2:])
		}
	}
	return p
}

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

func isLocalHost(host string) bool {
	if host == "" || host == "localhost" || strings.HasPrefix(host, "/") {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

func moscowToday(now time.Time) time.Time {
	loc, err := time.LoadLocation("Europe/Moscow")
	if err != nil {
		loc = time.FixedZone("MSK", 3*3600)
	}
	n := now.In(loc)
	return import1c.Day(n.Year(), n.Month(), n.Day())
}

// sanitize не пропускает в вывод текст ошибок драйвера БД (он может содержать значения).
func sanitize(err error) string {
	s := err.Error()
	if strings.Contains(s, "SQLSTATE") || strings.Contains(s, "pq:") || strings.Contains(s, "ERROR:") {
		return "ошибка базы данных (подробности скрыты)"
	}
	return s
}

// session — подключение к базе загрузчика после всех проверок цели и роли.
type session struct {
	gorm *gorm.DB
	host string
	name string
}

type common struct {
	config      *string
	expectRole  *string
	allowRemote *bool
}

func addCommon(fs *flag.FlagSet) common {
	return common{
		config:      fs.String("config", "~/ClientData/work/loader.env", "конфиг загрузчика (вне репозитория, права 600): LOADER_DATABASE_URL"),
		expectRole:  fs.String("expect-role", "", "роль базы, в которую вы собираетесь писать (сверяется с самой базой)"),
		allowRemote: fs.Bool("allow-remote", false, "разрешить нелокальный хост базы"),
	}
}

// open читает LOADER_DATABASE_URL (окружение важнее файла), проверяет цель и роль базы до любого чтения данных клиента.
func open(c common, root string, errw io.Writer) (*session, int) {
	fail := func(format string, a ...any) (*session, int) {
		say(errw, format+"\n", a...)
		return nil, 2
	}
	dsn := strings.TrimSpace(os.Getenv("LOADER_DATABASE_URL"))
	if dsn == "" {
		cp := expand(*c.config)
		if insideRepo(cp, root) {
			return fail("путь внутри репозитория запрещён: данные клиента не должны попадать в репозиторий")
		}
		st, err := os.Stat(cp)
		if err != nil {
			return fail("нет конфига загрузчика: задайте LOADER_DATABASE_URL или создайте %s (права 600)", *c.config)
		}
		if st.Mode().Perm()&0o077 != 0 {
			return fail("конфиг загрузчика доступен другим пользователям: chmod 600")
		}
		env, err := godotenv.Read(cp)
		if err != nil {
			return fail("конфиг загрузчика не читается")
		}
		dsn = strings.TrimSpace(env["LOADER_DATABASE_URL"])
	}
	if dsn == "" {
		return fail("LOADER_DATABASE_URL не задан")
	}
	target, err := db.TargetOf(dsn)
	if err != nil {
		return fail("%v", err)
	}
	if err := checkName(target.Database); err != nil {
		return nil, refuse(errw, err)
	}
	if !isLocalHost(target.Host) && !*c.allowRemote {
		return fail("хост %q не локальный: нужен --allow-remote", target.Host)
	}
	g, err := db.Connect(dsn)
	if err != nil {
		return fail("не удалось подключиться к базе")
	}
	// журнал GORM печатает неудавшийся запрос вместе со значениями (суммы и даты клиента): загрузчик его молчит, ошибки показывает sanitize
	g.Logger = logger.Discard
	if err := loadclient.CheckRole(g, *c.expectRole); err != nil {
		if sqlDB, e := g.DB(); e == nil {
			_ = sqlDB.Close()
		}
		return nil, refuse(errw, err)
	}
	return &session{gorm: g, host: target.Host, name: target.Database}, 0
}

// checkName подменяется только тестами: их база называется *_test, а загрузчик такие базы отвергает.
var checkName = loadclient.CheckDatabaseName

// controlFn — контроль по базе после записи; подменяется только тестами, чтобы получить расхождение.
var controlFn = import1c.Control

func (s *session) close() {
	if sqlDB, err := s.gorm.DB(); err == nil {
		_ = sqlDB.Close()
	}
}

// refuse печатает отказ защиты и возвращает код 1 (ошибки запуска и базы дают 2).
func refuse(errw io.Writer, err error) int {
	say(errw, "отказ: %s\n", sanitize(err))
	if errors.Is(err, loadclient.ErrConfirmRequired) || errors.Is(err, loadclient.ErrOlderCutoff) || errors.Is(err, loadclient.ErrDiffTooBig) ||
		errors.Is(err, loadclient.ErrRoleNotAllowed) || errors.Is(err, loadclient.ErrBadDatabase) || errors.Is(err, loadclient.ErrNoBackup) ||
		errors.Is(err, loadclient.ErrNotRealClient) || errors.Is(err, loadclient.ErrSchemaOutdated) || errors.Is(err, loadclient.ErrMigrateProd) || errors.Is(err, loadclient.ErrClientNotFound) || errors.Is(err, loadclient.ErrNoTaxProfile) || errors.Is(err, loadclient.ErrSales) ||
		errors.Is(err, dbidentity.ErrRoleMismatch) || errors.Is(err, dbidentity.ErrNoIdentity) || errors.Is(err, dbidentity.ErrBadRole) {
		return 1
	}
	return 2
}

func parseClient(raw string, errw io.Writer) (uuid.UUID, bool) {
	id, err := uuid.Parse(strings.TrimSpace(raw))
	if err != nil || id == uuid.Nil {
		say(errw, "нужен --client с UUID клиента (по названию клиент не выбирается)\n")
		return uuid.Nil, false
	}
	return id, true
}

func run(args []string, out, errw io.Writer) int {
	if len(args) == 0 {
		say(errw, "использование: loadclient init|load|status|migrate|stores|sales-load|sales-status|sales-unload|shifts-load|shifts-status|shifts-unload|shifts-suggest|forecast-check --expect-role ROLE …\n")
		return 2
	}
	switch args[0] {
	case "init":
		return runInit(args[1:], out, errw)
	case "load":
		return runLoad(args[1:], out, errw)
	case "status":
		return runStatus(args[1:], out, errw)
	case "migrate":
		return runMigrate(args[1:], out, errw)
	case "rules-suggest":
		return runSuggest(args[1:], out, errw)
	case "stores":
		return runStores(args[1:], out, errw)
	case "sales-load":
		return runSalesLoad(args[1:], out, errw)
	case "sales-status":
		return runSalesStatus(args[1:], out, errw)
	case "sales-unload":
		return runSalesUnload(args[1:], out, errw)
	case "sales-suggest":
		return runSalesSuggest(args[1:], out, errw)
	case "shifts-load":
		return runShiftsLoad(args[1:], out, errw)
	case "shifts-status":
		return runShiftsStatus(args[1:], out, errw)
	case "shifts-unload":
		return runShiftsUnload(args[1:], out, errw)
	case "shifts-suggest":
		return runShiftsSuggest(args[1:], out, errw)
	case "forecast-check":
		return runForecastCheck(args[1:], out, errw)
	}
	say(errw, "неизвестная команда %q: init, load, status, migrate, rules-suggest, stores, sales-load, sales-status, sales-unload, sales-suggest, shifts-load, shifts-status, shifts-unload, shifts-suggest или forecast-check\n", args[0])
	return 2
}

func runInit(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("init", flag.ContinueOnError)
	fs.SetOutput(errw)
	c := addCommon(fs)
	name := fs.String("name", "", "название клиента (уникально; не печатается)")
	industry := fs.String("industry", "", "отрасль")
	kind := fs.String("business-kind", "", "вид бизнеса")
	regime := fs.String("tax-regime", "", "налоговый режим")
	rate := fs.Int("rate-bps", -1, "ставка в базисных пунктах (обязательна)")
	minTax := fs.Int("min-tax-bps", -1, "минимальный налог в базисных пунктах")
	vat := fs.String("vat", "unknown", "payer, not_payer или unknown")
	accounting := fs.String("accounting", "", "метод учёта: cash или accrual")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	if strings.TrimSpace(*name) == "" || *kind == "" || *regime == "" || *accounting == "" || *rate < 0 {
		say(errw, "init требует --name, --business-kind, --tax-regime, --rate-bps и --accounting\n")
		return 2
	}
	var vc clientprofile.VATChange
	switch *vat {
	case "payer":
		vc = clientprofile.VATChange{Payer: true}
	case "not_payer":
	case "unknown":
		vc = clientprofile.VATChange{Unknown: true}
	default:
		say(errw, "--vat: payer, not_payer или unknown\n")
		return 2
	}
	change := clientprofile.Change{BusinessKind: kind, TaxRegime: regime, VAT: &vc, AccountingMethod: accounting, RateBps: rate}
	if *minTax >= 0 {
		change.MinTaxBps = minTax
	}
	if err := change.Validate(); err != nil {
		say(errw, "отказ: %v\n", err)
		return 1
	}
	s, code := open(c, repoRoot(), errw)
	if s == nil {
		return code
	}
	defer s.close()
	if err := loadclient.CheckSchema(s.gorm); err != nil {
		return refuse(errw, err)
	}
	var id uuid.UUID
	err := s.gorm.Transaction(func(tx *gorm.DB) error {
		cl := models.Client{Name: strings.TrimSpace(*name), Industry: *industry, Kind: models.ClientKindReal}
		if err := tx.Create(&cl).Error; err != nil {
			return err
		}
		id = cl.ID
		_, err := clientprofile.Set(tx, cl.ID, change)
		return err
	})
	if err != nil {
		if strings.Contains(err.Error(), "SQLSTATE 23505") || strings.Contains(err.Error(), "duplicate key") {
			say(errw, "отказ: клиент с таким названием уже есть (ничего не создано)\n")
			return 1
		}
		say(errw, "клиент не создан: %s\n", sanitize(err))
		return 2
	}
	say(out, "база: %s на %s, роль %s\n", s.name, s.host, *c.expectRole)
	say(out, "клиент создан: %s (kind real); подписка и коды активации не выдавались\n", id)
	return 0
}

// runMigrate обновляет схему базы репетиции до моделей приложения. Это отдельная команда: init, load и status схему не меняют, а при отставшей схеме
// отказывают. Боевую базу (роль prod) команда не обновляет.
func runMigrate(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("migrate", flag.ContinueOnError)
	fs.SetOutput(errw)
	c := addCommon(fs)
	if err := fs.Parse(args); err != nil {
		return 2
	}
	if *c.expectRole == models.DBRoleProd {
		return refuse(errw, loadclient.ErrMigrateProd)
	}
	s, code := open(c, repoRoot(), errw)
	if s == nil {
		return code
	}
	defer s.close()
	if err := loadclient.MigrateSchema(s.gorm, *c.expectRole); err != nil {
		return refuse(errw, err)
	}
	if err := loadclient.CheckSchema(s.gorm); err != nil {
		return refuse(errw, err)
	}
	say(out, "база: %s на %s, роль %s: схема обновлена до моделей приложения\n", s.name, s.host, *c.expectRole)
	return 0
}

func runStatus(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("status", flag.ContinueOnError)
	fs.SetOutput(errw)
	c := addCommon(fs)
	client := fs.String("client", "", "UUID клиента")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	id, ok := parseClient(*client, errw)
	if !ok {
		return 2
	}
	s, code := open(c, repoRoot(), errw)
	if s == nil {
		return code
	}
	defer s.close()
	if err := loadclient.CheckSchema(s.gorm); err != nil {
		return refuse(errw, err)
	}
	st, err := loadclient.StatusOf(s.gorm, id)
	if err != nil {
		return refuse(errw, err)
	}
	say(out, "база: %s на %s, роль %s\n", s.name, s.host, *c.expectRole)
	say(out, "клиент %s: kind %s\n", id, st.Kind)
	say(out, "строк: %s\n", st.Counts)
	if len(st.Runs) == 0 {
		say(out, "загрузок не было\n")
	}
	for _, r := range st.Runs {
		say(out, "загрузка %s: отсечка %s, книга sha256 %s…, %s\n", r.CreatedAt.Format("2006-01-02 15:04"), r.Cutoff.Format("2006-01-02"), r.LedgerSHA[:12], r.Summary)
		if r.UnverifiedMonths != "" {
			say(out, "  не сверено по С8 (закрыто по %s): %s\n", r.ClosedThrough, strings.ReplaceAll(r.UnverifiedMonths, ",", ", "))
		}
	}
	return 0
}
