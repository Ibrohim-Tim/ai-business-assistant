// Package loadclient — защиты и запись загрузки настоящего клиента (docs/design/real-client-loader.md, шаги 2 и 3). Пакет не читает файлы клиента и
// ничего не знает про 1С: он получает готовый набор строк (import1c.Rows), проверяет, что запись допустима, и пишет её одной транзакцией.
// Сдвига дат и тестовой разбивки по магазинам здесь нет по построению. В выводе и ошибках нет названий, имён и сумм клиента: только счётчики и
// месяцы.
package loadclient

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/dbidentity"
	"assistant-backend/internal/import1c"
	"assistant-backend/internal/models"
)

// AllowedRoles — роли баз, в которые загрузчик настоящих клиентов пишет. Роль prod здесь сознательно нет: боевая запись включается отдельным
// решением владельца после выкладки сервера, до тех пор загрузчик в неё не пишет, что бы ни стояло в флагах.
var AllowedRoles = []string{models.DBRoleRehearsal}

// DiffLimitPercent — изменение суммы закрытого месяца (в процентах от прежней), выше которого нужен --accept-diff.
const DiffLimitPercent = 1

// BackupMaxAge — предельный возраст резервной копии базы перед записью.
const BackupMaxAge = 24 * time.Hour

// Ошибки отказа. Тексты не содержат строк подключения и данных клиента.
var (
	ErrRoleNotAllowed  = errors.New("loadclient: в базу с такой ролью загрузчик не пишет")
	ErrBadDatabase     = errors.New("loadclient: имя базы не подходит для загрузки настоящего клиента")
	ErrClientNotFound  = errors.New("loadclient: клиента с таким UUID нет")
	ErrNotRealClient   = errors.New("loadclient: клиент не помечен как настоящий (kind real)")
	ErrNoTaxProfile    = errors.New("loadclient: у клиента нет налогового профиля (loadclient init)")
	ErrConfirmRequired = errors.New("loadclient: замена данных требует подтверждения")
	ErrOlderCutoff     = errors.New("loadclient: отсечка раньше уже загруженной")
	ErrDiffTooBig      = errors.New("loadclient: закрытые месяцы изменились больше допустимого")
	ErrNoBackup        = errors.New("loadclient: нет свежей резервной копии базы")
	ErrBackupLocked    = errors.New("loadclient: проверку резервной копии для этой роли базы отключить нельзя")
	ErrNoCutoff        = errors.New("loadclient: не задана отсечка")
	ErrSchemaOutdated  = errors.New("loadclient: схема базы отстала от приложения")
	ErrMigrateProd     = errors.New("loadclient: схему боевой базы этот загрузчик не обновляет")
)

// CheckSchema сверяет таблицы и столбцы базы с моделями приложения (по information_schema, одним запросом) и до любой записи отказывает с перечнем
// недостающего. Проверяются таблицы и столбцы, не индексы и ограничения. Обновление схемы это отдельная команда (MigrateSchema).
func CheckSchema(db *gorm.DB) error {
	var rows []struct{ TableName, ColumnName string }
	if err := db.Raw("SELECT table_name AS table_name, column_name AS column_name FROM information_schema.columns WHERE table_schema = current_schema()").Scan(&rows).Error; err != nil {
		return err
	}
	have := map[string]map[string]bool{}
	for _, r := range rows {
		if have[r.TableName] == nil {
			have[r.TableName] = map[string]bool{}
		}
		have[r.TableName][r.ColumnName] = true
	}
	var missing []string
	for _, m := range models.AllModels() {
		stmt := &gorm.Statement{DB: db}
		if err := stmt.Parse(m); err != nil {
			return err
		}
		cols, ok := have[stmt.Schema.Table]
		if !ok {
			missing = append(missing, stmt.Schema.Table+" (таблицы нет)")
			continue
		}
		for _, n := range stmt.Schema.DBNames {
			if !cols[n] {
				missing = append(missing, stmt.Schema.Table+"."+n)
			}
		}
	}
	if len(missing) == 0 {
		return nil
	}
	shown := missing
	if len(shown) > 8 {
		shown = shown[:8]
	}
	return fmt.Errorf("%w: не хватает %s (всего %d); выполните loadclient migrate", ErrSchemaOutdated, strings.Join(shown, ", "), len(missing))
}

// MigrateSchema обновляет схему базы до моделей приложения (AutoMigrate). Боевую роль не трогает: схема prod меняется при выкладке, не загрузчиком.
func MigrateSchema(db *gorm.DB, role string) error {
	if role == models.DBRoleProd {
		return ErrMigrateProd
	}
	if err := CheckRole(db, role); err != nil {
		return err
	}
	return appdb.Migrate(db)
}

// CheckDatabaseName отвергает базы, в которые загрузчик не пишет ни при какой роли: рабочую (демо), пилота, тестовые и служебные.
func CheckDatabaseName(name string) error {
	switch {
	case name == "", name == "assistant", name == "assistant_pilot", name == "postgres", strings.HasPrefix(name, "template"):
		return ErrBadDatabase
	case strings.HasSuffix(name, "_test"):
		return ErrBadDatabase
	}
	return nil
}

// CheckRole сверяет роль, ожидаемую вызывающим, и роль самой базы. Ожидание вне AllowedRoles это отказ до любого чтения данных.
func CheckRole(db *gorm.DB, expected string) error {
	if !slices.Contains(AllowedRoles, expected) {
		return fmt.Errorf("%w: %q", ErrRoleNotAllowed, expected)
	}
	return dbidentity.Require(db, expected)
}

// ConfirmCode — код подтверждения замены: первые 8 символов UUID клиента.
func ConfirmCode(id uuid.UUID) string { return id.String()[:8] }

// CheckClient проверяет, что клиент существует, настоящий и имеет налоговый профиль. Загрузка по имени невозможна: только по UUID.
func CheckClient(db *gorm.DB, id uuid.UUID) (models.Client, error) {
	var found []models.Client
	if err := db.Where("id = ?", id).Limit(1).Find(&found).Error; err != nil {
		return models.Client{}, err
	}
	if len(found) == 0 {
		return models.Client{}, ErrClientNotFound
	}
	if found[0].Kind != models.ClientKindReal {
		return models.Client{}, ErrNotRealClient
	}
	var n int64
	if err := db.Model(&models.TaxProfile{}).Where("client_id = ?", id).Count(&n).Error; err != nil {
		return models.Client{}, err
	}
	if n == 0 {
		return models.Client{}, ErrNoTaxProfile
	}
	return found[0], nil
}

// MonthTotals — суммы доходов и расходов по месяцам («ГГГГ-ММ» → {доходы, расходы}).
type MonthTotals map[string][2]int64

// TotalsOf считает месячные суммы набора строк.
func TotalsOf(r import1c.Rows) MonthTotals {
	t := MonthTotals{}
	for _, x := range r.Incomes {
		k := x.Date.Format("2006-01")
		v := t[k]
		v[0] += x.AmountKopecks
		t[k] = v
	}
	for _, x := range r.Expenses {
		k := x.Date.Format("2006-01")
		v := t[k]
		v[1] += x.AmountKopecks
		t[k] = v
	}
	return t
}

// StoredTotals — месячные суммы того, что сейчас в базе у клиента.
func StoredTotals(tx *gorm.DB, id uuid.UUID) (MonthTotals, error) {
	rows, err := import1c.ReadRows(tx, id)
	if err != nil {
		return nil, err
	}
	return TotalsOf(rows), nil
}

// MonthDiff — закрытый месяц, в котором сумма изменилась больше допустимого. Суммы наружу не отдаются: только вид показателя и процент.
type MonthDiff struct {
	Month   string
	Kind    string // «доходы» или «расходы»
	Percent int64  // изменение в процентах от прежней суммы, 100 для нового значения при прежнем нуле
}

// DiffClosedMonths сравнивает закрытые месяцы: месяц закрыт, если закончился не позже prevCutoff (последней загруженной отсечки). Изменение суммы
// больше DiffLimitPercent процентов от прежней (и любое появление суммы там, где был ноль) попадает в результат. Результат упорядочен по месяцу.
func DiffClosedMonths(old, next MonthTotals, prevCutoff time.Time) []MonthDiff {
	months := map[string]bool{}
	for k := range old {
		months[k] = true
	}
	for k := range next {
		months[k] = true
	}
	keys := make([]string, 0, len(months))
	for k := range months {
		keys = append(keys, k)
	}
	slices.Sort(keys)
	var out []MonthDiff
	for _, k := range keys {
		start, err := time.Parse("2006-01", k)
		if err != nil {
			continue
		}
		if start.AddDate(0, 1, -1).After(prevCutoff) {
			continue // месяц ещё не закрыт на момент прошлой загрузки
		}
		for i, kind := range []string{"доходы", "расходы"} {
			was, now := old[k][i], next[k][i]
			if was == now {
				continue
			}
			delta := now - was
			if delta < 0 {
				delta = -delta
			}
			base := was
			if base < 0 {
				base = -base
			}
			var pct int64 = 100
			if base != 0 {
				pct = delta * 100 / base
				if delta*100%base != 0 {
					pct++ // округление вверх: 1,01% это уже больше предела
				}
			}
			if base == 0 || delta*100 > base*DiffLimitPercent {
				out = append(out, MonthDiff{Month: k, Kind: kind, Percent: pct})
			}
		}
	}
	return out
}

// BackupFresh проверяет, что в каталоге есть непустая резервная копия базы не старше BackupMaxAge: файл *.sql, *.sql.gz, *.dump или *.pgdump.
// Содержимое не читается. Резервные копии репозитория (*.bundle) и скрытые файлы не считаются.
func BackupFresh(dir string, now time.Time) error {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return ErrNoBackup
	}
	for _, e := range entries {
		name := e.Name()
		if e.IsDir() || strings.HasPrefix(name, ".") {
			continue
		}
		switch {
		case strings.HasSuffix(name, ".sql"), strings.HasSuffix(name, ".sql.gz"), strings.HasSuffix(name, ".dump"), strings.HasSuffix(name, ".pgdump"):
		default:
			continue
		}
		info, err := os.Stat(filepath.Join(dir, name))
		if err != nil || !info.Mode().IsRegular() || info.Size() == 0 {
			continue
		}
		age := now.Sub(info.ModTime())
		if age >= 0 && age <= BackupMaxAge {
			return nil
		}
	}
	return ErrNoBackup
}

// Input — всё, что нужно записи: набор строк уже построен вызывающим из файлов, пакет файлов не читает.
type Input struct {
	ClientID  uuid.UUID
	Rows      import1c.Rows
	LedgerSHA string // sha256 книги, 64 символа
	Cutoff    time.Time
	// Verify вызывается внутри транзакции после записи (контроль по базе); ошибка откатывает загрузку.
	Verify func(tx *gorm.DB, stored import1c.Rows) error

	// ClosedThrough — «ГГГГ-ММ» последнего закрытого месяца и UnverifiedMonths — месяцы после него (import1c.UnverifiedMonths); оба пишутся в журнал загрузки.
	ClosedThrough    string
	UnverifiedMonths []string

	// Settings и RulesSHA — признаки новых категорий расходов и отпечаток файла правил клиента (пусто, если файла нет). Та же книга с другим отпечатком
	// правил это новая загрузка: категории платежей изменятся.
	Settings []models.ExpenseCategorySetting
	RulesSHA string

	Confirm    string // код подтверждения замены
	AcceptDiff bool
	AllowOlder bool
	DryRun     bool
}

// Outcome — результат записи (или пробного прогона).
type Outcome struct {
	AlreadyLoaded bool
	DryRun        bool
	Replaced      int // строк, которые заменяются (уже были у клиента)
	Counts        import1c.Counts
	Diffs         []MonthDiff
}

// Run проверяет защиты и пишет данные. Порядок отказов: «уже загружено» (код успеха, записи нет), откат во времени, изменение закрытых месяцев,
// подтверждение замены; запись одной транзакцией под advisory-локом клиента вместе со строкой журнала. Роль и клиент проверяются вызывающим
// (CheckRole, CheckClient) до Run; Run проверяет клиента ещё раз внутри транзакции.
func Run(db *gorm.DB, in Input) (Outcome, error) {
	var out Outcome
	if in.Cutoff.IsZero() {
		return out, ErrNoCutoff
	}
	if len(in.LedgerSHA) != 64 {
		return out, errors.New("loadclient: нет отпечатка книги")
	}
	err := db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Exec("SELECT pg_advisory_xact_lock(hashtext(?))", "loadclient:"+in.ClientID.String()).Error; err != nil {
			return err
		}
		if _, err := CheckClient(tx, in.ClientID); err != nil {
			return err
		}
		var runs []models.LoadRun
		if err := tx.Where("client_id = ?", in.ClientID).Order("created_at DESC, id").Find(&runs).Error; err != nil {
			return err
		}
		// «уже загружено» это совпадение с ПОСЛЕДНЕЙ загрузкой: в базе лежат её данные. Более старая книга после новой это откат, его ловит отсечка.
		if len(runs) > 0 && runs[0].LedgerSHA == in.LedgerSHA && runs[0].RulesSHA == in.RulesSHA &&
			runs[0].Cutoff.Equal(in.Cutoff) && runs[0].ClosedThrough == in.ClosedThrough {
			out.AlreadyLoaded = true
			return nil
		}
		stored, err := import1c.ReadRows(tx, in.ClientID)
		if err != nil {
			return err
		}
		out.Replaced = import1c.CountsOf(stored).Total()
		out.Counts = import1c.CountsOf(in.Rows)
		if len(runs) > 0 {
			prev := runs[0].Cutoff // данные в базе соответствуют последней загрузке
			newest := prev
			for _, r := range runs {
				if r.Cutoff.After(newest) {
					newest = r.Cutoff
				}
			}
			if in.Cutoff.Before(newest) && !in.AllowOlder {
				return fmt.Errorf("%w: новая %s, загруженная %s (нужен --allow-older)", ErrOlderCutoff, in.Cutoff.Format("2006-01-02"), newest.Format("2006-01-02"))
			}
			out.Diffs = DiffClosedMonths(TotalsOf(stored), TotalsOf(in.Rows), prev)
			if len(out.Diffs) > 0 && !in.AcceptDiff {
				return fmt.Errorf("%w: месяцев %d (нужен --accept-diff после проверки)", ErrDiffTooBig, len(out.Diffs))
			}
		}
		if out.Replaced > 0 && in.Confirm != ConfirmCode(in.ClientID) {
			return fmt.Errorf("%w: будет заменено строк %d, записано %d; подтвердите --confirm %s", ErrConfirmRequired, out.Replaced, out.Counts.Total(), ConfirmCode(in.ClientID))
		}
		if in.DryRun {
			out.DryRun = true
			return nil
		}
		counts, err := import1c.ReplaceData(tx, in.ClientID, in.Rows)
		if err != nil {
			return err
		}
		if err := replaceSettings(tx, in.ClientID, in.Settings); err != nil {
			return err
		}
		out.Counts = counts
		if in.Verify != nil {
			stored, err := import1c.ReadRows(tx, in.ClientID)
			if err != nil {
				return err
			}
			if err := in.Verify(tx, stored); err != nil {
				return err
			}
		}
		summary := fmt.Sprintf("заменено строк %d, записано %d; отсечка %s", out.Replaced, counts.Total(), in.Cutoff.Format("2006-01-02"))
		if len(in.UnverifiedMonths) > 0 {
			summary += fmt.Sprintf("; закрыто по %s, не сверено месяцев %d", in.ClosedThrough, len(in.UnverifiedMonths))
		}
		return tx.Create(&models.LoadRun{ClientID: in.ClientID, LedgerSHA: in.LedgerSHA, Cutoff: in.Cutoff, Summary: summary,
			ClosedThrough: in.ClosedThrough, UnverifiedMonths: strings.Join(in.UnverifiedMonths, ","), RulesSHA: in.RulesSHA}).Error
	})
	return out, err
}

// Status — сведения о клиенте без названия и без сумм: вид, счётчики таблиц, журнал загрузок.
type Status struct {
	Kind   string
	Counts import1c.Counts
	Runs   []models.LoadRun
}

// StatusOf читает состояние клиента по UUID.
func StatusOf(db *gorm.DB, id uuid.UUID) (Status, error) {
	var found []models.Client
	if err := db.Where("id = ?", id).Limit(1).Find(&found).Error; err != nil {
		return Status{}, err
	}
	if len(found) == 0 {
		return Status{}, ErrClientNotFound
	}
	rows, err := import1c.ReadRows(db, id)
	if err != nil {
		return Status{}, err
	}
	var runs []models.LoadRun
	if err := db.Where("client_id = ?", id).Order("created_at DESC").Limit(10).Find(&runs).Error; err != nil {
		return Status{}, err
	}
	return Status{Kind: found[0].Kind, Counts: import1c.CountsOf(rows), Runs: runs}, nil
}

// CheckBackup — политика проверки резервной копии перед записью: пробный прогон ничего не пишет и копию не требует; явный отказ от проверки
// допустим только там, где BackupCheckSkippable; иначе нужна свежая копия в каталоге dir.
func CheckBackup(role string, skip, dry bool, dir string, now time.Time) error {
	if dry {
		return nil
	}
	if skip {
		if !BackupCheckSkippable(role) {
			return ErrBackupLocked
		}
		return nil
	}
	return BackupFresh(dir, now)
}

// BackupCheckSkippable — можно ли явным флагом отключить проверку резервной копии для базы с этой ролью. Только репетиция: для боевой базы
// проверка обязательна всегда.
func BackupCheckSkippable(role string) bool { return role == models.DBRoleRehearsal }

// replaceSettings заменяет признаки новых категорий клиента набором из файла правил (нет файла — признаков нет).
func replaceSettings(tx *gorm.DB, id uuid.UUID, set []models.ExpenseCategorySetting) error {
	if err := tx.Where("client_id = ?", id).Delete(&models.ExpenseCategorySetting{}).Error; err != nil {
		return err
	}
	for i := range set {
		set[i].ClientID = id
		set[i].ID = uuid.Nil
	}
	if len(set) == 0 {
		return nil
	}
	return tx.Create(&set).Error
}
