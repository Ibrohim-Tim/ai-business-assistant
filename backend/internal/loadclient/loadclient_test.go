package loadclient_test

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/dbidentity"
	"assistant-backend/internal/import1c"
	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Данные выдуманные: клиент «Клиент А», суммы в копейках условные.

func newDB(t *testing.T) *gorm.DB {
	t.Helper()
	db, _ := testutil.NewSchemaDB(t)
	if err := appdb.Migrate(db); err != nil {
		t.Fatal(err)
	}
	return db
}

func realClient(t *testing.T, db *gorm.DB, name string) models.Client {
	t.Helper()
	c := models.Client{Name: name, Industry: "розница", Kind: models.ClientKindReal}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	p := models.TaxProfile{ClientID: c.ID, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 500, MinTaxBps: 100}
	if err := db.Create(&p).Error; err != nil {
		t.Fatal(err)
	}
	return c
}

func day(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 0, 0, 0, 0, time.UTC) }

func sha(c byte) string { return strings.Repeat(string(c), 64) }

// rows: доходы и расходы по месяцам 2026 года; k масштабирует суммы (для проверки изменения закрытых месяцев).
func rows(incomes, expenses map[time.Month]int64) import1c.Rows {
	var r import1c.Rows
	for m, v := range incomes {
		r.Incomes = append(r.Incomes, models.Income{Category: "Категория 1", AmountKopecks: v, Date: day(2026, m, 10)})
	}
	for m, v := range expenses {
		r.Expenses = append(r.Expenses, models.Expense{Category: "Статья 1", AmountKopecks: v, Date: day(2026, m, 12), ExternalKey: "k" + m.String() + "x"})
	}
	return r
}

var base = rows(map[time.Month]int64{1: 100000, 2: 200000}, map[time.Month]int64{1: 40000, 2: 50000})

func TestCheckDatabaseName(t *testing.T) {
	for _, bad := range []string{"", "assistant", "assistant_pilot", "postgres", "template0", "template1", "assistant_test", "x_test", "mut_00112233_test"} {
		if err := loadclient.CheckDatabaseName(bad); !errors.Is(err, loadclient.ErrBadDatabase) {
			t.Errorf("база %q должна отвергаться: %v", bad, err)
		}
	}
	for _, ok := range []string{"assistant_rehearsal", "rehearsal", "assistant_prod"} {
		if err := loadclient.CheckDatabaseName(ok); err != nil {
			t.Errorf("база %q допустима: %v", ok, err)
		}
	}
}

func TestCheckRole(t *testing.T) {
	db := newDB(t)
	if err := loadclient.CheckRole(db, models.DBRoleRehearsal); !errors.Is(err, dbidentity.ErrNoIdentity) {
		t.Errorf("у базы без роли загрузчик не пишет: %v", err)
	}
	if _, err := dbidentity.Init(db, models.DBRoleRehearsal); err != nil {
		t.Fatal(err)
	}
	if err := loadclient.CheckRole(db, models.DBRoleRehearsal); err != nil {
		t.Errorf("роль rehearsal: %v", err)
	}
	for _, other := range []string{models.DBRoleProd, models.DBRoleDev, models.DBRolePilot, "", "any"} {
		if err := loadclient.CheckRole(db, other); !errors.Is(err, loadclient.ErrRoleNotAllowed) {
			t.Errorf("ожидание %q: %v", other, err)
		}
	}
}

func TestCheckRoleRefusesAProdDatabaseEvenWhenExpected(t *testing.T) {
	db := newDB(t)
	if _, err := dbidentity.Init(db, models.DBRoleProd); err != nil {
		t.Fatal(err)
	}
	if err := loadclient.CheckRole(db, models.DBRoleProd); !errors.Is(err, loadclient.ErrRoleNotAllowed) {
		t.Errorf("боевая запись не включена: %v", err)
	}
	if err := loadclient.CheckRole(db, models.DBRoleRehearsal); !errors.Is(err, dbidentity.ErrRoleMismatch) {
		t.Errorf("репетиция в боевой базе: %v", err)
	}
}

func TestConfirmCodeIsTheFirstEightCharacters(t *testing.T) {
	id := uuid.MustParse("12345678-9abc-def0-1234-56789abcdef0")
	if got := loadclient.ConfirmCode(id); got != "12345678" {
		t.Errorf("код %q", got)
	}
}

func TestCheckClient(t *testing.T) {
	db := newDB(t)
	if _, err := loadclient.CheckClient(db, uuid.New()); !errors.Is(err, loadclient.ErrClientNotFound) {
		t.Errorf("нет клиента: %v", err)
	}
	for _, kind := range []string{models.ClientKindDemo, models.ClientKindPilot} {
		c := models.Client{Name: "Клиент " + kind, Kind: kind}
		if err := db.Create(&c).Error; err != nil {
			t.Fatal(err)
		}
		if _, err := loadclient.CheckClient(db, c.ID); !errors.Is(err, loadclient.ErrNotRealClient) {
			t.Errorf("вид %s: %v", kind, err)
		}
	}
	noTax := models.Client{Name: "Клиент без налогов", Kind: models.ClientKindReal}
	if err := db.Create(&noTax).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.CheckClient(db, noTax.ID); !errors.Is(err, loadclient.ErrNoTaxProfile) {
		t.Errorf("без налогового профиля: %v", err)
	}
	ok := realClient(t, db, "Клиент А")
	if c, err := loadclient.CheckClient(db, ok.ID); err != nil || c.ID != ok.ID {
		t.Errorf("настоящий клиент: %v", err)
	}
}

func TestTotalsOf(t *testing.T) {
	got := loadclient.TotalsOf(base)
	if got["2026-01"] != [2]int64{100000, 40000} || got["2026-02"] != [2]int64{200000, 50000} || len(got) != 2 {
		t.Errorf("итоги: %v", got)
	}
}

func TestDiffClosedMonths(t *testing.T) {
	old := loadclient.MonthTotals{"2026-01": {100000, 40000}, "2026-02": {200000, 50000}, "2026-03": {10, 10}}
	prev := day(2026, 3, 15) // январь и февраль закрыты, март нет
	same := loadclient.MonthTotals{"2026-01": {100000, 40000}, "2026-02": {200000, 50000}, "2026-03": {999, 999}}
	if d := loadclient.DiffClosedMonths(old, same, prev); len(d) != 0 {
		t.Errorf("открытый месяц не сравнивается: %v", d)
	}
	cases := []struct {
		name string
		next loadclient.MonthTotals
		want int
	}{
		{"ровно 1 процент", loadclient.MonthTotals{"2026-01": {101000, 40000}, "2026-02": {200000, 50000}}, 0},
		{"1 процент плюс копейка", loadclient.MonthTotals{"2026-01": {101001, 40000}, "2026-02": {200000, 50000}}, 1},
		{"уменьшение больше 1 процента", loadclient.MonthTotals{"2026-01": {98999, 40000}, "2026-02": {200000, 50000}}, 1},
		{"расходы больше 1 процента", loadclient.MonthTotals{"2026-01": {100000, 40401}, "2026-02": {200000, 50000}}, 1},
		{"месяц исчез", loadclient.MonthTotals{"2026-01": {100000, 40000}}, 2},
		{"в двух месяцах", loadclient.MonthTotals{"2026-01": {200000, 40000}, "2026-02": {1, 50000}}, 2},
	}
	for _, c := range cases {
		if got := loadclient.DiffClosedMonths(old, c.next, prev); len(got) != c.want {
			t.Errorf("%s: %d находок, ожидалось %d: %v", c.name, len(got), c.want, got)
		}
	}
	// закрытый месяц, в котором раньше был ноль: любое появление суммы это изменение
	zero := loadclient.MonthTotals{"2026-01": {0, 0}}
	d := loadclient.DiffClosedMonths(zero, loadclient.MonthTotals{"2026-01": {5, 0}}, prev)
	if len(d) != 1 || d[0].Percent != 100 || d[0].Kind != "доходы" || d[0].Month != "2026-01" {
		t.Errorf("появление суммы при нуле: %v", d)
	}
	// граница закрытия: месяц, закончившийся ровно в день отсечки, закрыт; на день раньше не закрыт
	end := loadclient.MonthTotals{"2026-02": {200000, 50000}}
	moved := loadclient.MonthTotals{"2026-02": {1, 50000}}
	if got := loadclient.DiffClosedMonths(end, moved, day(2026, 2, 28)); len(got) != 1 {
		t.Errorf("месяц закрыт в последний день: %v", got)
	}
	if got := loadclient.DiffClosedMonths(end, moved, day(2026, 2, 27)); len(got) != 0 {
		t.Errorf("месяц ещё не закрыт: %v", got)
	}
	// процент округляется вверх: 1,001% это 2, а не 1
	r := loadclient.DiffClosedMonths(old, loadclient.MonthTotals{"2026-01": {101001, 40000}, "2026-02": {200000, 50000}}, prev)
	if len(r) != 1 || r[0].Percent != 2 {
		t.Errorf("округление процента: %v", r)
	}
	r = loadclient.DiffClosedMonths(old, loadclient.MonthTotals{"2026-01": {100000, 40000}, "2026-02": {250000, 50000}}, prev)
	if len(r) != 1 || r[0].Percent != 25 {
		t.Errorf("ровно 25 процентов: %v", r)
	}
	// месяц, которого раньше не было (закрытый), с суммой: это изменение
	appeared := loadclient.DiffClosedMonths(loadclient.MonthTotals{"2026-02": {200000, 50000}}, loadclient.MonthTotals{"2026-01": {7, 0}, "2026-02": {200000, 50000}}, prev)
	if len(appeared) != 1 || appeared[0].Month != "2026-01" || appeared[0].Percent != 100 {
		t.Errorf("новый закрытый месяц: %v", appeared)
	}
	// результат упорядочен по месяцу: двенадцать месяцев, в каждом изменены доходы и расходы
	oldYear, nextYear := loadclient.MonthTotals{}, loadclient.MonthTotals{}
	for m := 1; m <= 12; m++ {
		k := day(2026, time.Month(m), 1).Format("2006-01")
		oldYear[k], nextYear[k] = [2]int64{1000, 1000}, [2]int64{5000, 5000}
	}
	all := loadclient.DiffClosedMonths(oldYear, nextYear, day(2027, 1, 31))
	if len(all) != 24 {
		t.Fatalf("находок %d, ожидалось 24", len(all))
	}
	for i := 1; i < len(all); i++ {
		if all[i-1].Month > all[i].Month {
			t.Fatalf("порядок нарушен: %v", all)
		}
	}
	// результат упорядочен по месяцу
	two := loadclient.DiffClosedMonths(old, loadclient.MonthTotals{"2026-01": {1, 40000}, "2026-02": {1, 50000}}, prev)
	if len(two) != 2 || two[0].Month != "2026-01" || two[1].Month != "2026-02" {
		t.Errorf("порядок: %v", two)
	}
}

func TestBackupFresh(t *testing.T) {
	now := time.Date(2026, 12, 21, 12, 0, 0, 0, time.UTC)
	mk := func(dir, name string, size int, age time.Duration) {
		p := filepath.Join(dir, name)
		if err := os.WriteFile(p, []byte(strings.Repeat("x", size)), 0o600); err != nil {
			t.Fatal(err)
		}
		if err := os.Chtimes(p, now.Add(-age), now.Add(-age)); err != nil {
			t.Fatal(err)
		}
	}
	dir := t.TempDir()
	if err := loadclient.BackupFresh(filepath.Join(dir, "нет"), now); !errors.Is(err, loadclient.ErrNoBackup) {
		t.Errorf("нет каталога: %v", err)
	}
	if err := loadclient.BackupFresh(dir, now); !errors.Is(err, loadclient.ErrNoBackup) {
		t.Errorf("пустой каталог: %v", err)
	}
	mk(dir, "old.sql", 10, 25*time.Hour)
	mk(dir, "empty.dump", 0, time.Hour)
	mk(dir, "repo.bundle", 10, time.Hour)
	mk(dir, ".hidden.sql", 10, time.Hour)
	mk(dir, "notes.txt", 10, time.Hour)
	mk(dir, "future.sql", 10, -time.Hour)
	if err := loadclient.BackupFresh(dir, now); !errors.Is(err, loadclient.ErrNoBackup) {
		t.Errorf("старые, пустые, чужие и из будущего не считаются: %v", err)
	}
	if err := os.Mkdir(filepath.Join(dir, "sub.sql"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := loadclient.BackupFresh(dir, now); !errors.Is(err, loadclient.ErrNoBackup) {
		t.Errorf("каталог с именем .sql не копия: %v", err)
	}
	for _, name := range []string{"a.sql", "b.sql.gz", "c.dump", "d.pgdump"} {
		d := t.TempDir()
		mk(d, name, 5, time.Hour)
		if err := loadclient.BackupFresh(d, now); err != nil {
			t.Errorf("%s: %v", name, err)
		}
	}
	edge := t.TempDir()
	mk(edge, "e.sql", 5, loadclient.BackupMaxAge)
	if err := loadclient.BackupFresh(edge, now); err != nil {
		t.Errorf("ровно 24 часа ещё свежая: %v", err)
	}
	late := t.TempDir()
	mk(late, "e.sql", 5, loadclient.BackupMaxAge+time.Second)
	if err := loadclient.BackupFresh(late, now); !errors.Is(err, loadclient.ErrNoBackup) {
		t.Errorf("24 часа и секунда уже старая: %v", err)
	}
}

func TestBackupCheckSkippableOnlyForRehearsal(t *testing.T) {
	if !loadclient.BackupCheckSkippable(models.DBRoleRehearsal) {
		t.Error("на репетиции проверку можно отключить")
	}
	for _, r := range []string{models.DBRoleProd, models.DBRoleDev, models.DBRolePilot, ""} {
		if loadclient.BackupCheckSkippable(r) {
			t.Errorf("роль %q: отключать нельзя", r)
		}
	}
}

func count(t *testing.T, db *gorm.DB, model any, id uuid.UUID) int64 {
	t.Helper()
	var n int64
	if err := db.Model(model).Where("client_id = ?", id).Count(&n).Error; err != nil {
		t.Fatal(err)
	}
	return n
}

func TestFirstLoadWritesAndJournals(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	out, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28)})
	if err != nil {
		t.Fatal(err)
	}
	if out.AlreadyLoaded || out.Replaced != 0 || out.Counts.Incomes != 2 || out.Counts.Expenses != 2 {
		t.Errorf("итог: %+v", out)
	}
	if count(t, db, &models.Income{}, c.ID) != 2 || count(t, db, &models.Expense{}, c.ID) != 2 {
		t.Error("данные не записаны")
	}
	var runs []models.LoadRun
	db.Where("client_id = ?", c.ID).Find(&runs)
	if len(runs) != 1 || runs[0].LedgerSHA != sha('a') || !runs[0].Cutoff.Equal(day(2026, 2, 28)) || !strings.Contains(runs[0].Summary, "записано 4") {
		t.Errorf("журнал: %+v", runs)
	}
	for _, r := range runs {
		if strings.Contains(r.Summary, "Клиент") {
			t.Errorf("в журнале название клиента: %q", r.Summary)
		}
	}
}

func TestSameBookIsAlreadyLoadedAndNothingChanges(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	in := loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28)}
	if _, err := loadclient.Run(db, in); err != nil {
		t.Fatal(err)
	}
	// те же данные без подтверждения: не отказ «нужен confirm», а «уже загружено»
	out, err := loadclient.Run(db, in)
	if err != nil || !out.AlreadyLoaded {
		t.Fatalf("повтор: %+v %v", out, err)
	}
	if n := count(t, db, &models.LoadRun{}, c.ID); n != 1 {
		t.Errorf("повтор записал журнал: %d", n)
	}
	if count(t, db, &models.Income{}, c.ID) != 2 {
		t.Error("повтор изменил данные")
	}
}

func TestSecondDifferentBookNeedsConfirmation(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28)}); err != nil {
		t.Fatal(err)
	}
	more := rows(map[time.Month]int64{1: 100000, 2: 200000, 3: 300000}, map[time.Month]int64{1: 40000, 2: 50000})
	next := loadclient.Input{ClientID: c.ID, Rows: more, LedgerSHA: sha('b'), Cutoff: day(2026, 3, 31)}
	code := c.ID.String()[:8]
	// «неверные» коды отличаются от верного всегда, при любом UUID (в том числе из одних цифр, где верхний регистр совпал бы с кодом)
	for _, bad := range []string{"", "00000000", code[:7], code + "0", "Z" + code[1:], code[:7] + "Z"} {
		next.Confirm = bad
		if _, err := loadclient.Run(db, next); !errors.Is(err, loadclient.ErrConfirmRequired) {
			t.Errorf("подтверждение %q: %v", bad, err)
		}
	}
	if count(t, db, &models.Income{}, c.ID) != 2 || count(t, db, &models.LoadRun{}, c.ID) != 1 {
		t.Error("отказ изменил данные или журнал")
	}
	next.Confirm = loadclient.ConfirmCode(c.ID)
	out, err := loadclient.Run(db, next)
	if err != nil || out.Replaced != 4 || out.Counts.Incomes != 3 {
		t.Fatalf("с подтверждением: %+v %v", out, err)
	}
	if count(t, db, &models.Income{}, c.ID) != 3 || count(t, db, &models.LoadRun{}, c.ID) != 2 {
		t.Error("данные или журнал не обновились")
	}
}

func TestOlderCutoffIsRefused(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 3, 31)}); err != nil {
		t.Fatal(err)
	}
	older := loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('b'), Cutoff: day(2026, 3, 30), Confirm: loadclient.ConfirmCode(c.ID)}
	if _, err := loadclient.Run(db, older); !errors.Is(err, loadclient.ErrOlderCutoff) {
		t.Fatalf("откат на день раньше: %v", err)
	}
	same := older
	same.Cutoff = day(2026, 3, 31)
	if _, err := loadclient.Run(db, same); err != nil {
		t.Errorf("та же отсечка и другая книга допустимы: %v", err)
	}
	older.AllowOlder = true
	older.LedgerSHA = sha('c')
	if _, err := loadclient.Run(db, older); err != nil {
		t.Errorf("с --allow-older: %v", err)
	}
	// после разрешённого отката сравнение идёт с самой поздней загруженной отсечкой, а не с последней
	again := older
	again.AllowOlder = false
	again.LedgerSHA = sha('d')
	again.Cutoff = day(2026, 3, 30) // равна последней загруженной, но раньше самой поздней (31 марта)
	if _, err := loadclient.Run(db, again); !errors.Is(err, loadclient.ErrOlderCutoff) {
		t.Errorf("поздняя отсечка остаётся эталоном: %v", err)
	}
}

func TestTheSameBookWithAnotherCutoffOrClosedMonthIsANewLoad(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	code := loadclient.ConfirmCode(c.ID)
	first := loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28), ClosedThrough: "2026-01"}
	if _, err := loadclient.Run(db, first); err != nil {
		t.Fatal(err)
	}
	later := first
	later.Cutoff = day(2026, 3, 31)
	later.Confirm = code
	out, err := loadclient.Run(db, later)
	if err != nil || out.AlreadyLoaded {
		t.Fatalf("та же книга с более поздней отсечкой это новая загрузка: %+v %v", out, err)
	}
	more := later
	more.ClosedThrough = "2026-02"
	out, err = loadclient.Run(db, more)
	if err != nil || out.AlreadyLoaded {
		t.Fatalf("тот же набор с другим закрытым месяцем это новая загрузка: %+v %v", out, err)
	}
	out, err = loadclient.Run(db, more)
	if err != nil || !out.AlreadyLoaded {
		t.Fatalf("полный повтор: %+v %v", out, err)
	}
	if n := count(t, db, &models.LoadRun{}, c.ID); n != 3 {
		t.Errorf("записей журнала %d, ожидалось 3", n)
	}
}

func TestAnOlderBookAfterANewerOneIsNotAlreadyLoaded(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	code := loadclient.ConfirmCode(c.ID)
	steps := []loadclient.Input{
		{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28)},
		{ClientID: c.ID, Rows: base, LedgerSHA: sha('b'), Cutoff: day(2026, 3, 31), Confirm: code},
	}
	for _, s := range steps {
		if _, err := loadclient.Run(db, s); err != nil {
			t.Fatal(err)
		}
	}
	// книга A после B: в базе данные B, поэтому это не «уже загружено», а откат во времени
	out, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28), Confirm: code})
	if out.AlreadyLoaded || !errors.Is(err, loadclient.ErrOlderCutoff) {
		t.Errorf("откат на прежнюю книгу: %+v %v", out, err)
	}
}

func TestClosedMonthChangeNeedsAcceptDiff(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	code := loadclient.ConfirmCode(c.ID)
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28)}); err != nil {
		t.Fatal(err)
	}
	other := rows(map[time.Month]int64{1: 100000, 2: 150000}, map[time.Month]int64{1: 40000, 2: 50000}) // февраль -25%
	in := loadclient.Input{ClientID: c.ID, Rows: other, LedgerSHA: sha('b'), Cutoff: day(2026, 3, 31), Confirm: code}
	out, err := loadclient.Run(db, in)
	if !errors.Is(err, loadclient.ErrDiffTooBig) || len(out.Diffs) != 1 || out.Diffs[0].Month != "2026-02" || out.Diffs[0].Percent != 25 {
		t.Fatalf("изменение закрытого месяца: %+v %v", out, err)
	}
	if count(t, db, &models.LoadRun{}, c.ID) != 1 {
		t.Error("отказ записал журнал")
	}
	// прежние данные в закрытых месяцах проходят без флага
	in.Rows = base
	in.LedgerSHA = sha('c')
	if _, err := loadclient.Run(db, in); err != nil {
		t.Errorf("месяцы не изменились: %v", err)
	}
	in2 := loadclient.Input{ClientID: c.ID, Rows: other, LedgerSHA: sha('d'), Cutoff: day(2026, 4, 30), Confirm: code, AcceptDiff: true}
	if _, err := loadclient.Run(db, in2); err != nil {
		t.Errorf("с --accept-diff: %v", err)
	}
}

func TestDryRunChecksButWritesNothing(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	out, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28), DryRun: true})
	if err != nil || !out.DryRun || out.Counts.Incomes != 2 {
		t.Fatalf("пробный прогон: %+v %v", out, err)
	}
	if count(t, db, &models.Income{}, c.ID) != 0 || count(t, db, &models.LoadRun{}, c.ID) != 0 {
		t.Error("пробный прогон записал данные или журнал")
	}
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28)}); err != nil {
		t.Fatal(err)
	}
	// пробный прогон соблюдает те же отказы: замена без подтверждения
	more := rows(map[time.Month]int64{1: 100000, 2: 200000, 3: 3}, map[time.Month]int64{1: 40000, 2: 50000})
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: more, LedgerSHA: sha('b'), Cutoff: day(2026, 3, 31), DryRun: true}); !errors.Is(err, loadclient.ErrConfirmRequired) {
		t.Errorf("пробный прогон без подтверждения: %v", err)
	}
}

func TestFailedVerifyRollsEverythingBack(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	boom := errors.New("контроль не сошёлся")
	_, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28),
		Verify: func(tx *gorm.DB, stored import1c.Rows) error {
			if len(stored.Incomes) != 2 {
				t.Errorf("проверка видит записанное: %d", len(stored.Incomes))
			}
			return boom
		}})
	if !errors.Is(err, boom) {
		t.Fatalf("ошибка проверки: %v", err)
	}
	if count(t, db, &models.Income{}, c.ID) != 0 || count(t, db, &models.LoadRun{}, c.ID) != 0 {
		t.Error("после отказа проверки остались данные или журнал")
	}
}

func TestRunRefusesBadInputAndNonRealClients(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a')}); !errors.Is(err, loadclient.ErrNoCutoff) {
		t.Errorf("без отсечки: %v", err)
	}
	for _, bad := range []string{"", "abc", strings.Repeat("a", 63), strings.Repeat("a", 65)} {
		if _, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: bad, Cutoff: day(2026, 2, 28)}); err == nil || !strings.Contains(err.Error(), "нет отпечатка книги") {
			t.Errorf("отпечаток %q должен отвергаться до записи: %v", bad, err)
		}
	}
	demo := models.Client{Name: "Демо", Kind: models.ClientKindDemo}
	if err := db.Create(&demo).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: demo.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28)}); !errors.Is(err, loadclient.ErrNotRealClient) {
		t.Errorf("клиент demo: %v", err)
	}
	if count(t, db, &models.Income{}, demo.ID) != 0 {
		t.Error("в клиента demo что-то записано")
	}
}

func TestOtherClientsAndTheirDecisionsAreUntouched(t *testing.T) {
	db := newDB(t)
	a := realClient(t, db, "Клиент А")
	b := realClient(t, db, "Клиент Б")
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: b.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28)}); err != nil {
		t.Fatal(err)
	}
	fix := models.DebtTerm{ClientID: a.ID, Side: models.DebtSideSupplier, Counterparty: "Контрагент 1", Days: 9}
	if err := db.Create(&fix).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: a.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28)}); err != nil {
		t.Fatal(err)
	}
	if count(t, db, &models.Income{}, b.ID) != 2 || count(t, db, &models.LoadRun{}, b.ID) != 1 {
		t.Error("загрузка клиента А тронула клиента Б")
	}
	if count(t, db, &models.DebtTerm{}, a.ID) != 1 {
		t.Error("загрузка стёрла решение пользователя")
	}
	// тот же отпечаток у другого клиента это не «уже загружено»: журнал по клиенту
	if count(t, db, &models.Income{}, a.ID) != 2 {
		t.Error("отпечаток другого клиента принят за свой")
	}
}

func TestStatusShowsKindCountsAndRunsWithoutNames(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	if _, err := loadclient.StatusOf(db, uuid.New()); !errors.Is(err, loadclient.ErrClientNotFound) {
		t.Errorf("нет клиента: %v", err)
	}
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28)}); err != nil {
		t.Fatal(err)
	}
	st, err := loadclient.StatusOf(db, c.ID)
	if err != nil || st.Kind != models.ClientKindReal || st.Counts.Incomes != 2 || len(st.Runs) != 1 {
		t.Errorf("статус: %+v %v", st, err)
	}
}

func TestCheckBackupPolicy(t *testing.T) {
	now := time.Date(2026, 12, 21, 12, 0, 0, 0, time.UTC)
	empty := t.TempDir()
	fresh := t.TempDir()
	if err := os.WriteFile(filepath.Join(fresh, "a.sql"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(filepath.Join(fresh, "a.sql"), now.Add(-time.Hour), now.Add(-time.Hour)); err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		name      string
		role      string
		skip, dry bool
		dir       string
		want      error
	}{
		{"пробный прогон без копии", models.DBRoleRehearsal, false, true, empty, nil},
		{"пробный прогон боевой роли без копии", models.DBRoleProd, false, true, empty, nil},
		{"репетиция, копии нет", models.DBRoleRehearsal, false, false, empty, loadclient.ErrNoBackup},
		{"репетиция, копия свежая", models.DBRoleRehearsal, false, false, fresh, nil},
		{"репетиция, проверка отключена", models.DBRoleRehearsal, true, false, empty, nil},
		{"боевая роль, отключить нельзя", models.DBRoleProd, true, false, fresh, loadclient.ErrBackupLocked},
		{"боевая роль, копии нет", models.DBRoleProd, false, false, empty, loadclient.ErrNoBackup},
		{"боевая роль, копия свежая", models.DBRoleProd, false, false, fresh, nil},
	}
	for _, c := range cases {
		if err := loadclient.CheckBackup(c.role, c.skip, c.dry, c.dir, now); !errors.Is(err, c.want) || (c.want == nil && err != nil) {
			t.Errorf("%s: %v, ожидалось %v", c.name, err, c.want)
		}
	}
}

// Две загрузки одного клиента не идут одновременно: Run ждёт, пока другая транзакция держит блокировку клиента.
func TestRunWaitsForTheClientLock(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	holder := db.Begin()
	if err := holder.Exec("SELECT pg_advisory_xact_lock(hashtext(?))", "loadclient:"+c.ID.String()).Error; err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() {
		_, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28)})
		done <- err
	}()
	select {
	case err := <-done:
		holder.Rollback()
		t.Fatalf("загрузка не дождалась блокировки клиента: %v", err)
	case <-time.After(700 * time.Millisecond):
	}
	if err := holder.Commit().Error; err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-done:
		if err != nil {
			t.Errorf("после снятия блокировки: %v", err)
		}
	case <-time.After(20 * time.Second):
		t.Fatal("загрузка не продолжилась после снятия блокировки")
	}
	// блокировка другого клиента не мешает
	other := realClient(t, db, "Клиент Б")
	h2 := db.Begin()
	defer h2.Rollback()
	if err := h2.Exec("SELECT pg_advisory_xact_lock(hashtext(?))", "loadclient:"+c.ID.String()).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: other.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28)}); err != nil {
		t.Errorf("блокировка клиента А остановила клиента Б: %v", err)
	}
}

func TestStatusShowsOnlyThisClientsRuns(t *testing.T) {
	db := newDB(t)
	a := realClient(t, db, "Клиент А")
	b := realClient(t, db, "Клиент Б")
	for i, c := range []models.Client{a, b, b} {
		in := loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha(byte('a' + i)), Cutoff: day(2026, 2, 28), Confirm: loadclient.ConfirmCode(c.ID)}
		if _, err := loadclient.Run(db, in); err != nil {
			t.Fatal(err)
		}
	}
	st, err := loadclient.StatusOf(db, a.ID)
	if err != nil || len(st.Runs) != 1 || st.Runs[0].ClientID != a.ID {
		t.Errorf("журнал клиента А: %+v %v", st.Runs, err)
	}
	st, _ = loadclient.StatusOf(db, b.ID)
	if len(st.Runs) != 2 {
		t.Errorf("журнал клиента Б: %d", len(st.Runs))
	}
}

func TestRunWritesTheClosedMonthAndTheUnverifiedMonthsToTheJournal(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	in := loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 4, 30),
		ClosedThrough: "2026-02", UnverifiedMonths: []string{"2026-03", "2026-04"}}
	if _, err := loadclient.Run(db, in); err != nil {
		t.Fatal(err)
	}
	var runs []models.LoadRun
	if err := db.Where("client_id = ?", c.ID).Find(&runs).Error; err != nil || len(runs) != 1 {
		t.Fatalf("журнал: %v %v", runs, err)
	}
	if runs[0].ClosedThrough != "2026-02" || runs[0].UnverifiedMonths != "2026-03,2026-04" {
		t.Errorf("в журнале: %q и %q", runs[0].ClosedThrough, runs[0].UnverifiedMonths)
	}
	if !strings.Contains(runs[0].Summary, "2026-02") || !strings.Contains(runs[0].Summary, "не сверено месяцев 2") {
		t.Errorf("краткая запись не говорит о несверенных месяцах: %q", runs[0].Summary)
	}
}

func TestRunWithAllMonthsVerifiedLeavesTheUnverifiedFieldEmpty(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('b'), Cutoff: day(2026, 2, 28), ClosedThrough: "2026-02"}); err != nil {
		t.Fatal(err)
	}
	var run models.LoadRun
	if err := db.Where("client_id = ?", c.ID).First(&run).Error; err != nil {
		t.Fatal(err)
	}
	if run.UnverifiedMonths != "" || strings.Contains(run.Summary, "не сверено") || run.ClosedThrough != "2026-02" {
		t.Errorf("все месяцы сверены, а в журнале %q, %q, %q", run.ClosedThrough, run.UnverifiedMonths, run.Summary)
	}
}

func TestCheckSchemaPassesOnAMigratedDatabase(t *testing.T) {
	if err := loadclient.CheckSchema(newDB(t)); err != nil {
		t.Errorf("свежая схема: %v", err)
	}
}

func TestCheckSchemaNamesWhatIsMissing(t *testing.T) {
	db := newDB(t)
	for _, q := range []string{"ALTER TABLE incomes DROP COLUMN vat_kopecks", "ALTER TABLE load_runs DROP COLUMN closed_through", "DROP TABLE db_identity"} {
		if err := db.Exec(q).Error; err != nil {
			t.Fatal(err)
		}
	}
	err := loadclient.CheckSchema(db)
	if !errors.Is(err, loadclient.ErrSchemaOutdated) {
		t.Fatalf("ожидался отказ по схеме: %v", err)
	}
	for _, want := range []string{"incomes.vat_kopecks", "load_runs.closed_through", "db_identity (таблицы нет)", "loadclient migrate"} {
		if !strings.Contains(err.Error(), want) {
			t.Errorf("в отказе нет %q: %v", want, err)
		}
	}
}

// База репетиции, созданная до блока продаж магазинов, не имеет таблиц источников, дней продаж и колонки источника у маржи: проверка называет их,
// а migrate их создаёт.
func TestCheckSchemaNamesTheSalesTablesAndMigrateRepairsThem(t *testing.T) {
	db := newDB(t)
	if _, err := dbidentity.Init(db, models.DBRoleRehearsal); err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{"DROP TABLE sales_exclusions", "DROP TABLE sales_daily", "ALTER TABLE store_margin_days DROP COLUMN source_id", "DROP TABLE data_sources CASCADE"} {
		if err := db.Exec(q).Error; err != nil {
			t.Fatal(err)
		}
	}
	err := loadclient.CheckSchema(db)
	if !errors.Is(err, loadclient.ErrSchemaOutdated) {
		t.Fatalf("схема должна отставать: %v", err)
	}
	for _, want := range []string{"data_sources (таблицы нет)", "sales_daily (таблицы нет)", "sales_exclusions (таблицы нет)", "store_margin_days.source_id"} {
		if !strings.Contains(err.Error(), want) {
			t.Errorf("в отказе нет %q: %v", want, err)
		}
	}
	if err := loadclient.MigrateSchema(db, models.DBRoleRehearsal); err != nil {
		t.Fatal(err)
	}
	if err := loadclient.CheckSchema(db); err != nil {
		t.Errorf("после migrate схема должна быть полной: %v", err)
	}
}

func TestCheckSchemaCutsALongListButCountsAll(t *testing.T) {
	db := newDB(t)
	dropped := []string{"load_runs", "db_identity", "deadlines", "cash_withdrawals", "data_facts", "balance_snapshots", "store_margin_days",
		"income_allocations", "expense_allocations", "employees", "departments", "stores"}
	if err := db.Exec("DROP TABLE " + strings.Join(dropped, ", ") + " CASCADE").Error; err != nil {
		t.Fatal(err)
	}
	err := loadclient.CheckSchema(db)
	if !errors.Is(err, loadclient.ErrSchemaOutdated) {
		t.Fatalf("%v", err)
	}
	msg := err.Error()
	if !strings.Contains(msg, "(всего 12)") {
		t.Errorf("общее число недостающих (12) должно быть названо: %v", msg)
	}
	if got := strings.Count(msg, "(таблицы нет)"); got != 8 {
		t.Errorf("в перечне должно быть ровно 8 из 12 недостающих, названо %d: %v", got, msg)
	}
	if !strings.Contains(msg, "loadclient migrate") {
		t.Errorf("подсказки про migrate нет: %v", msg)
	}
}

func TestMigrateSchemaRepairsARehearsalDatabaseAndNeverTouchesProd(t *testing.T) {
	db := newDB(t)
	if _, err := dbidentity.Init(db, models.DBRoleRehearsal); err != nil {
		t.Fatal(err)
	}
	if err := db.Exec("ALTER TABLE incomes DROP COLUMN vat_kopecks").Error; err != nil {
		t.Fatal(err)
	}
	if err := loadclient.CheckSchema(db); !errors.Is(err, loadclient.ErrSchemaOutdated) {
		t.Fatalf("схема должна отставать: %v", err)
	}
	if err := loadclient.MigrateSchema(db, models.DBRoleProd); !errors.Is(err, loadclient.ErrMigrateProd) {
		t.Errorf("боевую роль загрузчик не мигрирует: %v", err)
	}
	if err := loadclient.CheckSchema(db); !errors.Is(err, loadclient.ErrSchemaOutdated) {
		t.Errorf("отказ по prod не должен менять схему: %v", err)
	}
	if err := loadclient.MigrateSchema(db, models.DBRoleDev); !errors.Is(err, loadclient.ErrRoleNotAllowed) {
		t.Errorf("роль dev: %v", err)
	}
	if err := loadclient.MigrateSchema(db, models.DBRoleRehearsal); err != nil {
		t.Fatal(err)
	}
	if err := loadclient.CheckSchema(db); err != nil {
		t.Errorf("после migrate схема должна быть полной: %v", err)
	}
}

func TestMigrateSchemaRefusesADatabaseWithAnotherRole(t *testing.T) {
	db := newDB(t)
	if _, err := dbidentity.Init(db, models.DBRoleProd); err != nil {
		t.Fatal(err)
	}
	if err := db.Exec("ALTER TABLE incomes DROP COLUMN vat_kopecks").Error; err != nil {
		t.Fatal(err)
	}
	if err := loadclient.MigrateSchema(db, models.DBRoleRehearsal); !errors.Is(err, dbidentity.ErrRoleMismatch) {
		t.Errorf("база с ролью prod при ожидании rehearsal: %v", err)
	}
	if err := loadclient.CheckSchema(db); !errors.Is(err, loadclient.ErrSchemaOutdated) {
		t.Errorf("схема не должна измениться: %v", err)
	}
}

func settingsOf(t *testing.T, db *gorm.DB, id uuid.UUID) map[string]string {
	t.Helper()
	var set []models.ExpenseCategorySetting
	if err := db.Where("client_id = ?", id).Find(&set).Error; err != nil {
		t.Fatal(err)
	}
	m := map[string]string{}
	for _, s := range set {
		m[s.Category] = s.Deductible
	}
	return m
}

func TestRunWritesTheRulesFlagsAndTheRulesFingerprintToTheJournal(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	in := loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28), RulesSHA: sha('r'),
		Settings: []models.ExpenseCategorySetting{{Category: "Топливо", Deductible: "yes"}, {Category: "Подарки", Deductible: "ask"}}}
	if _, err := loadclient.Run(db, in); err != nil {
		t.Fatal(err)
	}
	got := settingsOf(t, db, c.ID)
	if len(got) != 2 || got["Топливо"] != "yes" || got["Подарки"] != "ask" {
		t.Errorf("признаки категорий: %v", got)
	}
	var run models.LoadRun
	if err := db.Where("client_id = ?", c.ID).First(&run).Error; err != nil || run.RulesSHA != sha('r') {
		t.Errorf("журнал: %q %v", run.RulesSHA, err)
	}
}

func TestSameBookWithOtherRulesIsANewLoadAndReplacesTheFlags(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	first := loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28), RulesSHA: sha('1'),
		Settings: []models.ExpenseCategorySetting{{Category: "Топливо", Deductible: "yes"}}}
	if _, err := loadclient.Run(db, first); err != nil {
		t.Fatal(err)
	}
	// те же правила и книга: уже загружено
	if out, err := loadclient.Run(db, first); err != nil || !out.AlreadyLoaded {
		t.Fatalf("повтор с теми же правилами: %+v %v", out, err)
	}
	// та же книга, другие правила: новая загрузка (платежи получат другие категории), нужно подтверждение замены
	second := first
	second.RulesSHA = sha('2')
	second.Settings = []models.ExpenseCategorySetting{{Category: "Подарки", Deductible: "no"}}
	if _, err := loadclient.Run(db, second); !errors.Is(err, loadclient.ErrConfirmRequired) {
		t.Fatalf("другие правила при той же книге это замена данных: %v", err)
	}
	second.Confirm = loadclient.ConfirmCode(c.ID)
	if out, err := loadclient.Run(db, second); err != nil || out.AlreadyLoaded {
		t.Fatalf("загрузка с другими правилами: %+v %v", out, err)
	}
	got := settingsOf(t, db, c.ID)
	if len(got) != 1 || got["Подарки"] != "no" {
		t.Errorf("признаки заменены целиком: %v", got)
	}
	if n := count(t, db, &models.LoadRun{}, c.ID); n != 2 {
		t.Errorf("записей журнала %d, ожидалось 2", n)
	}
}

func TestLoadWithoutRulesClearsTheFlagsAndKeepsOtherClients(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	other := realClient(t, db, "Клиент Б")
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: other.ID, Rows: base, LedgerSHA: sha('o'), Cutoff: day(2026, 2, 28), RulesSHA: sha('x'),
		Settings: []models.ExpenseCategorySetting{{Category: "Топливо", Deductible: "yes"}}}); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.Run(db, loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28), RulesSHA: sha('1'),
		Settings: []models.ExpenseCategorySetting{{Category: "Топливо", Deductible: "no"}}}); err != nil {
		t.Fatal(err)
	}
	in := loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('b'), Cutoff: day(2026, 2, 28), Confirm: loadclient.ConfirmCode(c.ID)}
	if _, err := loadclient.Run(db, in); err != nil {
		t.Fatal(err)
	}
	if got := settingsOf(t, db, c.ID); len(got) != 0 {
		t.Errorf("файла правил нет, признаков быть не должно: %v", got)
	}
	if got := settingsOf(t, db, other.ID); got["Топливо"] != "yes" {
		t.Errorf("признаки чужого клиента изменены: %v", got)
	}
}

func TestDryRunDoesNotTouchTheFlags(t *testing.T) {
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	in := loadclient.Input{ClientID: c.ID, Rows: base, LedgerSHA: sha('a'), Cutoff: day(2026, 2, 28), RulesSHA: sha('1'), DryRun: true,
		Settings: []models.ExpenseCategorySetting{{Category: "Топливо", Deductible: "yes"}}}
	if _, err := loadclient.Run(db, in); err != nil {
		t.Fatal(err)
	}
	if got := settingsOf(t, db, c.ID); len(got) != 0 {
		t.Errorf("пробный прогон записал признаки: %v", got)
	}
}
