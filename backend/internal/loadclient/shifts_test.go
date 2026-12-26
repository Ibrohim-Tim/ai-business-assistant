package loadclient_test

import (
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/models"
	"assistant-backend/internal/storesales"
)

// Выдуманные данные: «Клиент А», «Магазин А», «Касса 1», суммы условные.

func key(c byte) string { return strings.Repeat(string(c), 64) }

// shiftFile — файл смен кассы: по одной смене в день на дни from…to марта 2026; k масштабирует выручку (наличные 6000k, безнал 4000k).
func shiftFile(reg byte, from, to int, k int64) *storesales.ShiftFile {
	f := &storesales.ShiftFile{RegisterKey: key(reg), FirstDay: jday(from), LastDay: jday(to), TotalsVerified: true}
	for d := from; d <= to; d++ {
		o := jday(d).Add(9 * time.Hour)
		c := o.Add(12 * time.Hour)
		f.Shifts = append(f.Shifts, storesales.Shift{Opened: o, Closed: &c, Receipts: 10, CashKopecks: 6000 * k, CardKopecks: 4000 * k, TotalKopecks: 10000 * k})
	}
	return f
}

type shiftEnv struct {
	db     *gorm.DB
	client models.Client
	store  models.Store
}

func newShiftEnv(t *testing.T) *shiftEnv {
	t.Helper()
	db := newDB(t)
	c := realClient(t, db, "Клиент А")
	st, err := loadclient.AddStore(db, c.ID, "A", "Магазин А", day(2026, 1, 1))
	if err != nil {
		t.Fatal(err)
	}
	return &shiftEnv{db: db, client: c, store: st}
}

func (e *shiftEnv) in(f *storesales.ShiftFile, sha byte) loadclient.ShiftsInput {
	return loadclient.ShiftsInput{ClientID: e.client.ID, StoreCode: "A", File: f, SHA: strings.Repeat(string(sha), 64)}
}

func (e *shiftEnv) days(t *testing.T) []models.ShiftDaily {
	t.Helper()
	var out []models.ShiftDaily
	if err := e.db.Where("store_id = ?", e.store.ID).Order("day").Find(&out).Error; err != nil {
		t.Fatal(err)
	}
	return out
}

func (e *shiftEnv) sources(t *testing.T) []models.ShiftSource {
	t.Helper()
	var out []models.ShiftSource
	if err := e.db.Where("store_id = ?", e.store.ID).Order("created_at, first_day").Find(&out).Error; err != nil {
		t.Fatal(err)
	}
	return out
}

func (e *shiftEnv) bindings(t *testing.T) []models.RegisterBinding {
	t.Helper()
	var out []models.RegisterBinding
	if err := e.db.Where("client_id = ?", e.client.ID).Find(&out).Error; err != nil {
		t.Fatal(err)
	}
	return out
}

func TestFirstShiftsLoadWritesDaysTheSourceAndTheBinding(t *testing.T) {
	e := newShiftEnv(t)
	out, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a'))
	if err != nil || out.AlreadyLoaded || out.DryRun || !out.NewBinding || out.Days != 5 || out.Shifts != 5 || out.NewDays != 5 || out.SameDays != 0 || out.ChangedDays != 0 || out.Superseded != 0 {
		t.Fatalf("загрузка: %+v %v", out, err)
	}
	d := e.days(t)
	if len(d) != 5 {
		t.Fatalf("дней %d", len(d))
	}
	for i, r := range d {
		if !r.Day.Equal(jday(i+1)) || r.CashKopecks != 6000 || r.CardKopecks != 4000 || r.TotalKopecks != 10000 || r.Receipts != 10 || r.Shifts != 1 ||
			r.SourceID != out.SourceID || r.KeyHash != key('1') || r.ClientID != e.client.ID || r.StoreID != e.store.ID {
			t.Fatalf("день %d: %+v", i, r)
		}
	}
	s := e.sources(t)
	if len(s) != 1 || s[0].ID != out.SourceID || s[0].Status != models.SourceStatusLoaded || s[0].Shifts != 5 || s[0].Days != 5 || s[0].SHA256 != strings.Repeat("a", 64) ||
		!s[0].FirstDay.Equal(jday(1)) || !s[0].LastDay.Equal(jday(5)) || s[0].KeyHash != key('1') {
		t.Fatalf("источник: %+v", s)
	}
	if b := e.bindings(t); len(b) != 1 || b[0].StoreID != e.store.ID || b[0].KeyHash != key('1') {
		t.Fatalf("связка: %+v", b)
	}
}

func TestSeveralShiftsOfADayAreOneDayRow(t *testing.T) {
	e := newShiftEnv(t)
	f := shiftFile('1', 1, 2, 1)
	extra := f.Shifts[0]
	extra.Opened = extra.Opened.Add(13 * time.Hour)
	extra.Closed = nil
	f.Shifts = append(f.Shifts[:1], append([]storesales.Shift{extra}, f.Shifts[1:]...)...)
	out, err := loadclient.LoadShifts(e.db, e.in(f, 'a'))
	if err != nil || out.Days != 2 || out.Shifts != 3 {
		t.Fatalf("загрузка: %+v %v", out, err)
	}
	d := e.days(t)
	if d[0].Shifts != 2 || d[0].TotalKopecks != 20000 || d[0].Receipts != 20 || d[1].Shifts != 1 {
		t.Fatalf("дни: %+v", d)
	}
}

func TestTheSameShiftFileIsAlreadyLoadedAndNothingChanges(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	out, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a'))
	if err != nil || !out.AlreadyLoaded || out.SourceID == uuid.Nil {
		t.Fatalf("повтор: %+v %v", out, err)
	}
	if len(e.days(t)) != 5 || len(e.sources(t)) != 1 || len(e.bindings(t)) != 1 {
		t.Error("повтор ничего не меняет")
	}
}

func TestTheSameShiftFileForAnotherStoreIsRefused(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.AddStore(e.db, e.client.ID, "B", "Магазин Б", day(2026, 1, 1)); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	other := e.in(shiftFile('1', 1, 5, 1), 'a')
	other.StoreCode = "B"
	// касса уже связана с магазином A, поэтому отказ даёт связка; файл без связки (другая касса того же содержимого) даёт проверку отпечатка
	if _, err := loadclient.LoadShifts(e.db, other); !errors.Is(err, loadclient.ErrShiftOtherStore) {
		t.Fatalf("касса уже связана с другим магазином: %v", err)
	}
	if err := e.db.Where("client_id = ?", e.client.ID).Delete(&models.RegisterBinding{}).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadShifts(e.db, other); !errors.Is(err, loadclient.ErrShiftFileStore) {
		t.Fatalf("тот же файл у другого магазина: %v", err)
	}
	if len(e.days(t)) != 5 {
		t.Error("отказы ничего не меняют")
	}
}

func TestShiftRegisterBoundToAStoreIsNotLoadableIntoAnotherOneOfTheSameClient(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.AddStore(e.db, e.client.ID, "B", "Магазин Б", day(2026, 1, 1)); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	in := e.in(shiftFile('1', 6, 9, 1), 'b')
	in.StoreCode = "B"
	if _, err := loadclient.LoadShifts(e.db, in); !errors.Is(err, loadclient.ErrShiftOtherStore) || !errors.Is(err, loadclient.ErrSales) {
		t.Fatalf("другой файл той же кассы в другой магазин: %v", err)
	}
	// у другого клиента та же касса свободна: связка относится к клиенту
	c2 := realClient(t, e.db, "Клиент Б")
	if _, err := loadclient.AddStore(e.db, c2.ID, "A", "Магазин А", day(2026, 1, 1)); err != nil {
		t.Fatal(err)
	}
	// тот же файл (тот же отпечаток) у другого клиента тоже не мешает
	other := loadclient.ShiftsInput{ClientID: c2.ID, StoreCode: "A", File: shiftFile('1', 1, 5, 1), SHA: strings.Repeat("a", 64)}
	if _, err := loadclient.LoadShifts(e.db, other); err != nil {
		t.Fatalf("у другого клиента та же касса: %v", err)
	}
}

func TestShiftsOfAnotherRegisterOfTheSameStoreAreLoadedBesideTheFirst(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	out, err := loadclient.LoadShifts(e.db, e.in(shiftFile('2', 1, 5, 1), 'b'))
	if err != nil || !out.NewBinding || out.NewDays != 5 {
		t.Fatalf("вторая касса: %+v %v", out, err)
	}
	if len(e.days(t)) != 10 || len(e.bindings(t)) != 2 || len(e.sources(t)) != 2 {
		t.Errorf("две кассы магазина дают по своему ряду дней: %d %d %d", len(e.days(t)), len(e.bindings(t)), len(e.sources(t)))
	}
}

func TestShiftsPartialFileAddsOnlyNewDaysAndKeepsTheOldSource(t *testing.T) {
	e := newShiftEnv(t)
	first, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a'))
	if err != nil {
		t.Fatal(err)
	}
	out, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 4, 8, 1), 'b'))
	if err != nil || out.NewDays != 3 || out.SameDays != 2 || out.ChangedDays != 0 || out.Superseded != 0 || out.NewBinding {
		t.Fatalf("загрузка: %+v %v", out, err)
	}
	d := e.days(t)
	if len(d) != 8 {
		t.Fatalf("дней %d", len(d))
	}
	for _, r := range d {
		want := first.SourceID
		if r.Day.After(jday(5)) {
			want = out.SourceID
		}
		if r.SourceID != want {
			t.Fatalf("день %v принадлежит не тому источнику", r.Day)
		}
	}
	if s := e.sources(t); len(s) != 2 || s[0].Status != models.SourceStatusLoaded || s[1].Status != models.SourceStatusLoaded {
		t.Fatalf("оба источника остаются: %+v", s)
	}
}

func TestACoveringShiftFileSupersedesTheOlderSourceAndTakesItsDays(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 3, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	out, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 8, 1), 'b'))
	if err != nil || out.NewDays != 5 || out.SameDays != 3 || out.Superseded != 1 {
		t.Fatalf("загрузка: %+v %v", out, err)
	}
	for _, r := range e.days(t) {
		if r.SourceID != out.SourceID {
			t.Fatalf("все дни у нового источника: %+v", r)
		}
	}
	s := e.sources(t)
	if len(s) != 2 || s[0].Status != models.SourceStatusSuperseded || s[1].Status != models.SourceStatusLoaded {
		t.Fatalf("источники: %+v", s)
	}
	// замещённый файл можно загрузить снова: его записи удаляются перед созданием
	again := e.in(shiftFile('1', 3, 5, 1), 'a')
	if _, err := loadclient.LoadShifts(e.db, again); !errors.Is(err, loadclient.ErrShiftsOlder) {
		t.Fatalf("файл внутри периода загруженного это откат: %v", err)
	}
	again.AllowOlder = true
	if out2, err := loadclient.LoadShifts(e.db, again); err != nil || out2.AlreadyLoaded || out2.SameDays != 3 || out2.NewDays != 0 {
		t.Fatalf("повторная загрузка замещённого файла: %+v %v", out2, err)
	}
}

func TestChangedShiftDaysNeedAcceptDiffAndConfirmationAndTheLastLoadWins(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	in := e.in(shiftFile('1', 1, 5, 2), 'b')
	out, err := loadclient.LoadShifts(e.db, in)
	if !errors.Is(err, loadclient.ErrShiftsChanged) || out.ChangedDays != 5 || len(out.Changes) != 1 || out.Changes[0].Month != "2026-03" || out.Changes[0].Percent != 100 {
		t.Fatalf("без --accept-diff: %+v %v", out, err)
	}
	in.AcceptDiff = true
	if _, err := loadclient.LoadShifts(e.db, in); !errors.Is(err, loadclient.ErrShiftsConfirm) {
		t.Fatalf("без подтверждения: %v", err)
	}
	in.Confirm = "00000000"
	if _, err := loadclient.LoadShifts(e.db, in); !errors.Is(err, loadclient.ErrShiftsConfirm) {
		t.Fatalf("чужой код: %v", err)
	}
	if d := e.days(t); d[0].TotalKopecks != 10000 || len(e.sources(t)) != 1 {
		t.Fatalf("отказ не меняет данные: %+v", d[0])
	}
	in.Confirm = loadclient.ConfirmCode(e.client.ID)
	out, err = loadclient.LoadShifts(e.db, in)
	if err != nil || out.ChangedDays != 5 || out.NewDays != 0 || out.Superseded != 1 {
		t.Fatalf("с подтверждением: %+v %v", out, err)
	}
	d := e.days(t)
	if len(d) != 5 {
		t.Fatalf("дублей быть не должно: %d", len(d))
	}
	for _, r := range d {
		if r.TotalKopecks != 20000 || r.CashKopecks != 12000 || r.CardKopecks != 8000 || r.SourceID != out.SourceID {
			t.Fatalf("побеждает последняя загрузка: %+v", r)
		}
	}
}

func TestShiftDaysAbsentFromALaterFileOfTheSamePeriodAreRemovedAfterConfirmation(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	gap := shiftFile('1', 1, 5, 1)
	gap.Shifts = append(append([]storesales.Shift{}, gap.Shifts[:2]...), gap.Shifts[3:]...) // нет 3-го дня; период файла остаётся 1…5
	in := e.in(gap, 'b')
	if out, err := loadclient.LoadShifts(e.db, in); !errors.Is(err, loadclient.ErrShiftsChanged) || out.RemovedDays != 1 || out.ChangedDays != 0 {
		t.Fatalf("без --accept-diff: %+v %v", out, err)
	}
	in.AcceptDiff = true
	if out, err := loadclient.LoadShifts(e.db, in); !errors.Is(err, loadclient.ErrShiftsConfirm) || out.RemovedDays != 1 || out.ChangedDays != 0 {
		t.Fatalf("без подтверждения: %+v %v", out, err)
	}
	in.Confirm = loadclient.ConfirmCode(e.client.ID)
	out, err := loadclient.LoadShifts(e.db, in)
	if err != nil || out.RemovedDays != 1 {
		t.Fatalf("с подтверждением: %+v %v", out, err)
	}
	d := e.days(t)
	if len(d) != 4 {
		t.Fatalf("дней %d", len(d))
	}
	for _, r := range d {
		if r.Day.Equal(jday(3)) {
			t.Error("пропавший из файла день должен быть убран")
		}
	}
}

func TestAnOlderShiftFileIsRefusedUnlessAllowedOrSameEnd(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 5, 9, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	in := e.in(shiftFile('1', 1, 6, 1), 'b')
	if _, err := loadclient.LoadShifts(e.db, in); !errors.Is(err, loadclient.ErrShiftsOlder) {
		t.Fatalf("откат во времени: %v", err)
	}
	if len(e.days(t)) != 5 {
		t.Fatal("отказ ничего не меняет")
	}
	in.AllowOlder = true
	if out, err := loadclient.LoadShifts(e.db, in); err != nil || out.NewDays != 4 || out.SameDays != 2 {
		t.Fatalf("с --allow-older: %+v %v", out, err)
	}
	// файл, заканчивающийся в тот же день, не откат
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 8, 9, 1), 'c')); err != nil {
		t.Fatalf("конец периода в тот же день не откат: %v", err)
	}
}

func TestShiftsDryRunChecksButWritesNothing(t *testing.T) {
	e := newShiftEnv(t)
	in := e.in(shiftFile('1', 1, 5, 1), 'a')
	in.DryRun = true
	out, err := loadclient.LoadShifts(e.db, in)
	if err != nil || !out.DryRun || out.NewDays != 5 || !out.NewBinding {
		t.Fatalf("пробный прогон: %+v %v", out, err)
	}
	if len(e.days(t)) != 0 || len(e.sources(t)) != 0 || len(e.bindings(t)) != 0 {
		t.Error("пробный прогон ничего не пишет, включая связку")
	}
	// изменение дней и в пробном прогоне требует подтверждения (прогон показывает то же, что покажет запись)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	ch := e.in(shiftFile('1', 1, 5, 2), 'b')
	ch.DryRun = true
	if _, err := loadclient.LoadShifts(e.db, ch); !errors.Is(err, loadclient.ErrShiftsChanged) {
		t.Fatalf("пробный прогон с изменением: %v", err)
	}
}

func TestShiftsFailedVerifyRollsEverythingBack(t *testing.T) {
	e := newShiftEnv(t)
	in := e.in(shiftFile('1', 1, 5, 1), 'a')
	in.Verify = func(*gorm.DB) error { return errors.New("контроль") }
	if _, err := loadclient.LoadShifts(e.db, in); err == nil {
		t.Fatal("ошибка контроля должна откатывать загрузку")
	}
	if len(e.days(t)) != 0 || len(e.sources(t)) != 0 || len(e.bindings(t)) != 0 {
		t.Error("после отката ничего не остаётся")
	}
}

func TestLoadShiftsRefusesBadInputAndForeignStores(t *testing.T) {
	e := newShiftEnv(t)
	good := e.in(shiftFile('1', 1, 5, 1), 'a')
	for name, mod := range map[string]func(*loadclient.ShiftsInput){
		"нет файла":          func(i *loadclient.ShiftsInput) { i.File = nil },
		"нет смен":           func(i *loadclient.ShiftsInput) { i.File = &storesales.ShiftFile{RegisterKey: key('1')} },
		"короткий отпечаток": func(i *loadclient.ShiftsInput) { i.SHA = "abc" },
		"короткий ключ":      func(i *loadclient.ShiftsInput) { f := *i.File; f.RegisterKey = "abc"; i.File = &f },
	} {
		in := good
		mod(&in)
		if _, err := loadclient.LoadShifts(e.db, in); !errors.Is(err, loadclient.ErrShiftsNoFile) {
			t.Errorf("%s: %v", name, err)
		}
	}
	in := good
	in.StoreCode = "Z"
	if _, err := loadclient.LoadShifts(e.db, in); !errors.Is(err, loadclient.ErrNoSourceStore) {
		t.Errorf("нет магазина: %v", err)
	}
	c2 := realClient(t, e.db, "Клиент Б")
	in = good
	in.ClientID = c2.ID
	if _, err := loadclient.LoadShifts(e.db, in); !errors.Is(err, loadclient.ErrNoSourceStore) {
		t.Errorf("магазин другого клиента: %v", err)
	}
	demo := models.Client{Name: "Демо", Industry: "розница", Kind: models.ClientKindDemo}
	if err := e.db.Create(&demo).Error; err != nil {
		t.Fatal(err)
	}
	in = good
	in.ClientID = demo.ID
	if _, err := loadclient.LoadShifts(e.db, in); !errors.Is(err, loadclient.ErrNotRealClient) {
		t.Errorf("не настоящий клиент: %v", err)
	}
	if len(e.days(t)) != 0 {
		t.Error("отказы ничего не пишут")
	}
}

func TestAStoreNotFromASourceIsNotShiftLoadable(t *testing.T) {
	e := newShiftEnv(t)
	if err := e.db.Create(&models.Store{ClientID: e.client.ID, Code: "S1", Name: "Магазин из разбивки", OpenedOn: day(2026, 1, 1), Origin: models.OriginAllocated}).Error; err != nil {
		t.Fatal(err)
	}
	in := e.in(shiftFile('1', 1, 5, 1), 'a')
	in.StoreCode = "S1"
	if _, err := loadclient.LoadShifts(e.db, in); !errors.Is(err, loadclient.ErrNoSourceStore) {
		t.Errorf("магазин разбивки: %v", err)
	}
	if len(e.days(t)) != 0 {
		t.Error("ничего не записано")
	}
}

func TestShiftCoverageReportsGapsAndTheUnverifiedTotals(t *testing.T) {
	e := newShiftEnv(t)
	f := shiftFile('1', 1, 9, 1)
	f.TotalsVerified = false
	f.Shifts = append(append([]storesales.Shift{}, f.Shifts[:2]...), f.Shifts[6:]...) // дни 1, 2, 7, 8, 9: пропуск в 4 дня
	out, err := loadclient.LoadShifts(e.db, e.in(f, 'a'))
	if err != nil || out.Days != 5 || out.Gaps != 1 || out.LongestGap != 4 || !out.TotalsUnverified {
		t.Fatalf("загрузка: %+v %v", out, err)
	}
	ok, err := loadclient.LoadShifts(e.db, e.in(shiftFile('2', 1, 3, 1), 'b'))
	if err != nil || ok.TotalsUnverified || ok.Gaps != 0 {
		t.Fatalf("сверенный файл без пропусков: %+v %v", ok, err)
	}
}

func TestShiftsStatusListsSourcesAndCoverageOfThisClientOnly(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('2', 3, 8, 1), 'b')); err != nil {
		t.Fatal(err)
	}
	c2 := realClient(t, e.db, "Клиент Б")
	st2, err := loadclient.AddStore(e.db, c2.ID, "A", "Магазин А", day(2026, 1, 1))
	if err != nil {
		t.Fatal(err)
	}
	other := models.ShiftSource{ClientID: c2.ID, StoreID: st2.ID, KeyHash: key('9'), FirstDay: jday(1), LastDay: jday(2), SHA256: key('9'), Shifts: 2, Days: 2, Status: models.SourceStatusLoaded}
	if err := e.db.Create(&other).Error; err != nil {
		t.Fatal(err)
	}
	v, err := loadclient.ShiftsStatusOf(e.db, e.client.ID)
	if err != nil || len(v) != 1 {
		t.Fatalf("статус: %+v %v", v, err)
	}
	s := v[0]
	if s.Code != "A" || s.Registers != 2 || len(s.Sources) != 2 || s.Days != 8 || !s.FirstDay.Equal(jday(1)) || !s.LastDay.Equal(jday(8)) || s.Gaps != 0 {
		t.Fatalf("магазин: %+v", s)
	}
	if s.Sources[0].KeyShort != strings.Repeat("1", 8) || s.Sources[0].Shifts != 5 || s.Sources[0].Days != 5 || s.Sources[0].Status != models.SourceStatusLoaded {
		t.Fatalf("источник: %+v", s.Sources[0])
	}
	if _, err := loadclient.ShiftsStatusOf(e.db, uuid.New()); !errors.Is(err, loadclient.ErrClientNotFound) {
		t.Errorf("неизвестный клиент: %v", err)
	}
}

func TestUnloadShiftsRemovesTheSourceWithItsDaysAndFreesTheBindingAfterConfirmation(t *testing.T) {
	e := newShiftEnv(t)
	a, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a'))
	if err != nil {
		t.Fatal(err)
	}
	b, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 6, 8, 1), 'b'))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.UnloadShifts(e.db, e.client.ID, a.SourceID, ""); !errors.Is(err, loadclient.ErrShiftsConfirm) {
		t.Fatalf("без подтверждения: %v", err)
	}
	if len(e.days(t)) != 8 {
		t.Fatal("отказ ничего не убирает")
	}
	out, err := loadclient.UnloadShifts(e.db, e.client.ID, a.SourceID, loadclient.ConfirmCode(e.client.ID))
	if err != nil || !out.SourceFound || out.Days != 5 || out.LastOfKey {
		t.Fatalf("снятие первого: %+v %v", out, err)
	}
	if len(e.days(t)) != 3 || len(e.bindings(t)) != 1 {
		t.Fatalf("осталось дней %d, связок %d", len(e.days(t)), len(e.bindings(t)))
	}
	out, err = loadclient.UnloadShifts(e.db, e.client.ID, b.SourceID, loadclient.ConfirmCode(e.client.ID))
	if err != nil || out.Days != 3 || !out.LastOfKey {
		t.Fatalf("снятие последнего: %+v %v", out, err)
	}
	if len(e.days(t)) != 0 || len(e.bindings(t)) != 0 {
		t.Error("связка снята вместе с последним источником кассы")
	}
	if _, err := loadclient.UnloadShifts(e.db, e.client.ID, b.SourceID, loadclient.ConfirmCode(e.client.ID)); !errors.Is(err, loadclient.ErrNoShiftSource) {
		t.Errorf("повторное снятие: %v", err)
	}
}

func TestUnloadShiftsLeavesOtherClientsAlone(t *testing.T) {
	e := newShiftEnv(t)
	a, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a'))
	if err != nil {
		t.Fatal(err)
	}
	c2 := realClient(t, e.db, "Клиент Б")
	if _, err := loadclient.UnloadShifts(e.db, c2.ID, a.SourceID, loadclient.ConfirmCode(c2.ID)); !errors.Is(err, loadclient.ErrNoShiftSource) {
		t.Fatalf("чужой источник: %v", err)
	}
	if len(e.days(t)) != 5 || len(e.sources(t)) != 1 {
		t.Error("чужой клиент ничего не убирает")
	}
}

func TestSuggestRegisterNamesTheStoreWhoseSalesMatchTheDayTotals(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.AddStore(e.db, e.client.ID, "B", "Магазин Б", day(2026, 1, 1)); err != nil {
		t.Fatal(err)
	}
	var a, b models.Store
	e.db.Where("client_id = ? AND code = ?", e.client.ID, "A").First(&a)
	e.db.Where("client_id = ? AND code = ?", e.client.ID, "B").First(&b)
	src := func(st models.Store) models.DataSource {
		d := models.DataSource{ClientID: e.client.ID, StoreID: st.ID, FirstDay: jday(1), LastDay: jday(20), SHA256: key(st.Code[0] + 32), Status: models.SourceStatusLoaded,
			Role: "sales", Kind: "day", Layout: "B", Lines: 20, Days: 20}
		if err := e.db.Create(&d).Error; err != nil {
			t.Fatal(err)
		}
		return d
	}
	sa, sb := src(a), src(b)
	for d := 1; d <= 20; d++ {
		// магазин A: выручка равна кассе ±рубль в 15 днях из 20 (75 %); магазин B не совпадает нигде
		rev := int64(10000)
		if d > 15 {
			rev = 99999
		} else if d%2 == 0 {
			rev += 100
		}
		if err := e.db.Create(&models.SalesDaily{ClientID: e.client.ID, StoreID: a.ID, SourceID: sa.ID, Day: jday(d), RevenueKopecks: rev, Lines: 1}).Error; err != nil {
			t.Fatal(err)
		}
		if err := e.db.Create(&models.SalesDaily{ClientID: e.client.ID, StoreID: b.ID, SourceID: sb.ID, Day: jday(d), RevenueKopecks: 5000, Lines: 1}).Error; err != nil {
			t.Fatal(err)
		}
	}
	got, err := loadclient.SuggestRegister(e.db, e.client.ID, shiftFile('1', 1, 20, 1))
	if err != nil || len(got) != 2 {
		t.Fatalf("подсказка: %+v %v", got, err)
	}
	if got[0].Code != "A" || got[0].CommonDays != 20 || got[0].MatchDays != 15 || !got[0].Suggested {
		t.Errorf("магазин A: %+v", got[0])
	}
	if got[1].Code != "B" || got[1].CommonDays != 20 || got[1].MatchDays != 0 || got[1].Suggested {
		t.Errorf("магазин B: %+v", got[1])
	}
	// граница порога: 14 из 20 это 70 %, и подсказка есть; 13 из 20 — нет
	if err := e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", a.ID, jday(15)).Update("revenue_kopecks", 77777).Error; err != nil {
		t.Fatal(err)
	}
	if g, _ := loadclient.SuggestRegister(e.db, e.client.ID, shiftFile('1', 1, 20, 1)); !g[0].Suggested || g[0].MatchDays != 14 {
		t.Errorf("ровно 70 %%: %+v", g[0])
	}
	if err := e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", a.ID, jday(14)).Update("revenue_kopecks", 77777).Error; err != nil {
		t.Fatal(err)
	}
	if g, _ := loadclient.SuggestRegister(e.db, e.client.ID, shiftFile('1', 1, 20, 1)); g[0].Suggested || g[0].MatchDays != 13 {
		t.Errorf("65 %%: %+v", g[0])
	}
}

func TestSuggestRegisterNeedsEnoughCommonDaysAndToleratesExactlyOneRuble(t *testing.T) {
	e := newShiftEnv(t)
	var a models.Store
	e.db.Where("client_id = ? AND code = ?", e.client.ID, "A").First(&a)
	d := models.DataSource{ClientID: e.client.ID, StoreID: a.ID, FirstDay: jday(1), LastDay: jday(20), SHA256: key('s'), Status: models.SourceStatusLoaded,
		Role: "sales", Kind: "day", Layout: "B", Lines: 20, Days: 20}
	if err := e.db.Create(&d).Error; err != nil {
		t.Fatal(err)
	}
	for i := 1; i <= 9; i++ {
		e.db.Create(&models.SalesDaily{ClientID: e.client.ID, StoreID: a.ID, SourceID: d.ID, Day: jday(i), RevenueKopecks: 10000, Lines: 1})
	}
	g, err := loadclient.SuggestRegister(e.db, e.client.ID, shiftFile('1', 1, 20, 1))
	if err != nil || g[0].CommonDays != 9 || g[0].MatchDays != 9 || g[0].Suggested {
		t.Fatalf("девяти общих дней мало: %+v %v", g, err)
	}
	e.db.Create(&models.SalesDaily{ClientID: e.client.ID, StoreID: a.ID, SourceID: d.ID, Day: jday(10), RevenueKopecks: 10100, Lines: 1})
	g, _ = loadclient.SuggestRegister(e.db, e.client.ID, shiftFile('1', 1, 20, 1))
	if g[0].CommonDays != 10 || g[0].MatchDays != 10 || !g[0].Suggested {
		t.Fatalf("десять общих дней и разница ровно в рубль: %+v", g[0])
	}
	e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", a.ID, jday(10)).Update("revenue_kopecks", 10101)
	g, _ = loadclient.SuggestRegister(e.db, e.client.ID, shiftFile('1', 1, 20, 1))
	if g[0].MatchDays != 9 {
		t.Fatalf("разница в рубль и копейку не совпадение: %+v", g[0])
	}
	e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", a.ID, jday(10)).Update("revenue_kopecks", 9900)
	g, _ = loadclient.SuggestRegister(e.db, e.client.ID, shiftFile('1', 1, 20, 1))
	if g[0].MatchDays != 10 {
		t.Fatalf("разница в рубль в меньшую сторону совпадение: %+v", g[0])
	}
	if _, err := loadclient.SuggestRegister(e.db, e.client.ID, nil); !errors.Is(err, loadclient.ErrShiftsNoFile) {
		t.Errorf("без файла: %v", err)
	}
}

// Совпадение дня определяют все поля дня, а не только сумма: изменившиеся только число чеков или только число смен тоже изменение.
func TestShiftDayChangedOnlyByReceiptsOrOnlyByShiftCountIsAChange(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 3, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	moreReceipts := shiftFile('1', 1, 3, 1)
	moreReceipts.Shifts[1].Receipts = 11
	out, err := loadclient.LoadShifts(e.db, e.in(moreReceipts, 'b'))
	if !errors.Is(err, loadclient.ErrShiftsChanged) || out.ChangedDays != 1 || out.SameDays != 2 {
		t.Fatalf("только чеки: %+v %v", out, err)
	}
	extra := shiftFile('1', 1, 3, 1)
	empty := extra.Shifts[0]
	empty.Opened = empty.Opened.Add(13 * time.Hour)
	empty.Closed = nil
	empty.Receipts, empty.CashKopecks, empty.CardKopecks, empty.TotalKopecks = 0, 0, 0, 0
	extra.Shifts = append([]storesales.Shift{extra.Shifts[0], empty}, extra.Shifts[1:]...)
	out, err = loadclient.LoadShifts(e.db, e.in(extra, 'c'))
	if !errors.Is(err, loadclient.ErrShiftsChanged) || out.ChangedDays != 1 || out.SameDays != 2 {
		t.Fatalf("только число смен: %+v %v", out, err)
	}
}

// Откат во времени считается по самому позднему последнему дню загруженных смен, а не по самому позднему первому.
func TestShiftNewestLoadedDayIsTheLatestLastDayNotTheLatestFirstDay(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 10, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 12, 14, 1), 'b')); err != nil {
		t.Fatal(err)
	}
	// файл 1…13 заканчивается раньше дня 14 (позднейшая загрузка по концу), хотя позже начала (12) последнего файла
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 13, 1), 'c')); !errors.Is(err, loadclient.ErrShiftsOlder) {
		t.Fatalf("файл до дня 13 при загруженных сменах до дня 14: %v", err)
	}
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 14, 1), 'd')); err != nil {
		t.Fatalf("файл до дня 14 не откат: %v", err)
	}
}

// Связка снимается вместе с последним источником своей кассы, а не магазина: у другой кассы того же магазина она остаётся; связка той же кассы у другого
// клиента не затрагивается.
func TestUnloadShiftsFreesOnlyTheBindingOfItsOwnRegisterAndClient(t *testing.T) {
	e := newShiftEnv(t)
	a, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a'))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('2', 1, 5, 1), 'b')); err != nil {
		t.Fatal(err)
	}
	c2 := realClient(t, e.db, "Клиент Б")
	if _, err := loadclient.AddStore(e.db, c2.ID, "A", "Магазин А", day(2026, 1, 1)); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadShifts(e.db, loadclient.ShiftsInput{ClientID: c2.ID, StoreCode: "A", File: shiftFile('1', 1, 5, 1), SHA: key('c')}); err != nil {
		t.Fatal(err)
	}
	out, err := loadclient.UnloadShifts(e.db, e.client.ID, a.SourceID, loadclient.ConfirmCode(e.client.ID))
	if err != nil || !out.LastOfKey {
		t.Fatalf("снятие: %+v %v", out, err)
	}
	var mine, theirs []models.RegisterBinding
	e.db.Where("client_id = ?", e.client.ID).Find(&mine)
	e.db.Where("client_id = ?", c2.ID).Find(&theirs)
	if len(mine) != 1 || mine[0].KeyHash != key('2') {
		t.Errorf("у клиента осталась связка только второй кассы: %+v", mine)
	}
	if len(theirs) != 1 || theirs[0].KeyHash != key('1') {
		t.Errorf("связка той же кассы у другого клиента не затрагивается: %+v", theirs)
	}
}

func TestUnloadShiftsChecksTheClientKind(t *testing.T) {
	e := newShiftEnv(t)
	demo := models.Client{Name: "Демо", Industry: "розница", Kind: models.ClientKindDemo}
	if err := e.db.Create(&demo).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.UnloadShifts(e.db, demo.ID, uuid.New(), loadclient.ConfirmCode(demo.ID)); !errors.Is(err, loadclient.ErrNotRealClient) {
		t.Errorf("не настоящий клиент: %v", err)
	}
}

func TestVerifyShiftsCatchesEveryKindOfMismatch(t *testing.T) {
	e := newShiftEnv(t)
	out, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 3, 1), 'a'))
	if err != nil {
		t.Fatal(err)
	}
	src := e.sources(t)[0]
	if src.ID != out.SourceID {
		t.Fatal("источник")
	}
	check := func(rows int, cash, card, total int64) error {
		return loadclient.VerifyShiftsForTest(e.db, src, rows, cash, card, total)
	}
	// записано: 3 дня, наличные 3×6000, безналичные 3×4000, итого 3×10000
	if err := check(3, 18000, 12000, 30000); err != nil {
		t.Fatalf("здоровая запись: %v", err)
	}
	for name, err := range map[string]error{
		"дней меньше":   check(2, 18000, 12000, 30000),
		"дней больше":   check(4, 18000, 12000, 30000),
		"наличные":      check(3, 18001, 12000, 30000),
		"безналичные":   check(3, 18000, 12001, 30000),
		"итого":         check(3, 18000, 12000, 30001),
		"всё вместе":    check(3, 18001, 12001, 30001),
		"нули":          check(0, 0, 0, 0),
		"наличные ноль": check(3, 0, 12000, 30000),
	} {
		if !errors.Is(err, loadclient.ErrShiftsControl) {
			t.Errorf("%s: %v", name, err)
		}
	}
	// чужие дни того же клиента и магазина другого источника контроль не считает
	other := models.ShiftSource{ClientID: e.client.ID, StoreID: e.store.ID, KeyHash: key('2'), FirstDay: jday(1), LastDay: jday(1), SHA256: key('z'), Shifts: 1, Days: 1, Status: models.SourceStatusLoaded}
	if err := e.db.Create(&other).Error; err != nil {
		t.Fatal(err)
	}
	if err := e.db.Create(&models.ShiftDaily{ClientID: e.client.ID, StoreID: e.store.ID, KeyHash: key('2'), Day: jday(20), SourceID: other.ID, CashKopecks: 5, TotalKopecks: 5, Receipts: 1, Shifts: 1}).Error; err != nil {
		t.Fatal(err)
	}
	if err := check(3, 18000, 12000, 30000); err != nil {
		t.Errorf("дни другого источника не входят в контроль: %v", err)
	}
}

// Источник, не покрытый новым файлом целиком (старый дольше справа), остаётся загруженным и сохраняет свои дни.
func TestShiftSourceNotFullyCoveredByTheNewFileStaysLoadedWithItsDays(t *testing.T) {
	e := newShiftEnv(t)
	old, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 3, 9, 1), 'a'))
	if err != nil {
		t.Fatal(err)
	}
	in := e.in(shiftFile('1', 1, 5, 1), 'b')
	in.AllowOlder = true
	out, err := loadclient.LoadShifts(e.db, in)
	if err != nil || out.Superseded != 0 || out.NewDays != 2 || out.SameDays != 3 {
		t.Fatalf("загрузка: %+v %v", out, err)
	}
	for _, s := range e.sources(t) {
		if s.Status != models.SourceStatusLoaded {
			t.Errorf("источник %v не должен быть замещён: %s", s.FirstDay, s.Status)
		}
	}
	for _, d := range e.days(t) {
		want := old.SourceID
		if d.Day.Before(jday(3)) {
			want = out.SourceID
		}
		if d.SourceID != want {
			t.Errorf("день %v у не того источника", d.Day)
		}
	}
}

func TestShiftSupersededSourceIsNotSupersededTwice(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 3, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	if out, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 9, 1), 'b')); err != nil || out.Superseded != 1 {
		t.Fatalf("%+v %v", out, err)
	}
	out, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 12, 1), 'c'))
	if err != nil || out.Superseded != 1 {
		t.Errorf("замещается только загруженный источник: %+v %v", out, err)
	}
}

// Замена изменённых дней одной кассы не трогает ни другую кассу того же магазина, ни ту же кассу у другого клиента.
func TestShiftReplacementTouchesOnlyTheDaysOfItsOwnRegisterAndClient(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 5, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('2', 1, 5, 1), 'b')); err != nil {
		t.Fatal(err)
	}
	c2 := realClient(t, e.db, "Клиент Б")
	if _, err := loadclient.AddStore(e.db, c2.ID, "A", "Магазин А", day(2026, 1, 1)); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadShifts(e.db, loadclient.ShiftsInput{ClientID: c2.ID, StoreCode: "A", File: shiftFile('1', 1, 5, 1), SHA: key('c')}); err != nil {
		t.Fatal(err)
	}
	in := e.in(shiftFile('1', 1, 5, 3), 'd')
	in.AcceptDiff, in.Confirm = true, loadclient.ConfirmCode(e.client.ID)
	if out, err := loadclient.LoadShifts(e.db, in); err != nil || out.ChangedDays != 5 {
		t.Fatalf("замена: %+v %v", out, err)
	}
	var n2, n3 int64
	e.db.Model(&models.ShiftDaily{}).Where("client_id = ? AND key_hash = ? AND total_kopecks = ?", e.client.ID, key('2'), 10000).Count(&n2)
	e.db.Model(&models.ShiftDaily{}).Where("client_id = ? AND total_kopecks = ?", c2.ID, 10000).Count(&n3)
	if n2 != 5 || n3 != 5 {
		t.Errorf("чужие дни: вторая касса %d из 5, другой клиент %d из 5", n2, n3)
	}
}

func TestShiftsStatusCountsGapsAndSkipsStoresNotFromASource(t *testing.T) {
	e := newShiftEnv(t)
	f := shiftFile('1', 1, 9, 1)
	f.Shifts = append(append([]storesales.Shift{}, f.Shifts[:2]...), f.Shifts[6:]...) // дни 1, 2, 7, 8, 9: пропуск в 4 дня
	if _, err := loadclient.LoadShifts(e.db, e.in(f, 'a')); err != nil {
		t.Fatal(err)
	}
	if err := e.db.Create(&models.Store{ClientID: e.client.ID, Code: "S1", Name: "Магазин из разбивки", OpenedOn: day(2026, 1, 1), Origin: models.OriginAllocated}).Error; err != nil {
		t.Fatal(err)
	}
	v, err := loadclient.ShiftsStatusOf(e.db, e.client.ID)
	if err != nil || len(v) != 1 || v[0].Code != "A" {
		t.Fatalf("только магазины источника: %+v %v", v, err)
	}
	if v[0].Days != 5 || v[0].Gaps != 1 || v[0].LongestGap != 4 || !v[0].FirstDay.Equal(jday(1)) || !v[0].LastDay.Equal(jday(9)) {
		t.Errorf("покрытие: %+v", v[0])
	}
}

func TestSuggestRegisterIgnoresDaysWithoutShiftsAndStoresNotFromASource(t *testing.T) {
	e := newShiftEnv(t)
	var a models.Store
	e.db.Where("client_id = ? AND code = ?", e.client.ID, "A").First(&a)
	d := models.DataSource{ClientID: e.client.ID, StoreID: a.ID, FirstDay: jday(1), LastDay: jday(30), SHA256: key('s'), Status: models.SourceStatusLoaded, Role: "sales", Kind: "day", Layout: "B", Lines: 30, Days: 30}
	if err := e.db.Create(&d).Error; err != nil {
		t.Fatal(err)
	}
	// продажи 30 дней; смены только в 12 из них (1…12), у остальных 18 дней смен нет
	for i := 1; i <= 30; i++ {
		e.db.Create(&models.SalesDaily{ClientID: e.client.ID, StoreID: a.ID, SourceID: d.ID, Day: jday(i), RevenueKopecks: 10000, Lines: 1})
	}
	other := models.Store{ClientID: e.client.ID, Code: "S1", Name: "Магазин из разбивки", OpenedOn: day(2026, 1, 1), Origin: models.OriginAllocated}
	if err := e.db.Create(&other).Error; err != nil {
		t.Fatal(err)
	}
	file := shiftFile('1', 1, 30, 1)
	file.Shifts = file.Shifts[:12]
	file.LastDay = jday(12)
	g, err := loadclient.SuggestRegister(e.db, e.client.ID, file)
	if err != nil || len(g) != 1 || g[0].Code != "A" {
		t.Fatalf("только магазины источника: %+v %v", g, err)
	}
	if g[0].CommonDays != 12 || g[0].MatchDays != 12 {
		t.Errorf("общие дни считаются по дням со сменами: %+v", g[0])
	}
}

// Граница доли совпавших дней: 69 из 100 это ещё не подсказка, 70 из 100 подсказка.
func TestSuggestRegisterShareBoundaryAtSeventyOfAHundred(t *testing.T) {
	e := newShiftEnv(t)
	var a models.Store
	e.db.Where("client_id = ? AND code = ?", e.client.ID, "A").First(&a)
	d := models.DataSource{ClientID: e.client.ID, StoreID: a.ID, FirstDay: day(2026, 1, 1), LastDay: day(2026, 4, 10), SHA256: key('s'), Status: models.SourceStatusLoaded, Role: "sales", Kind: "day", Layout: "B", Lines: 100, Days: 100}
	if err := e.db.Create(&d).Error; err != nil {
		t.Fatal(err)
	}
	file := &storesales.ShiftFile{RegisterKey: key('1'), FirstDay: day(2026, 1, 1), LastDay: day(2026, 4, 10), TotalsVerified: true}
	for i := 0; i < 100; i++ {
		dd := day(2026, 1, 1).AddDate(0, 0, i)
		o := dd.Add(9 * time.Hour)
		file.Shifts = append(file.Shifts, storesales.Shift{Opened: o, CashKopecks: 10000, TotalKopecks: 10000, Receipts: 1})
		rev := int64(10000)
		if i >= 69 {
			rev = 55555 // 69 совпавших дней из 100
		}
		e.db.Create(&models.SalesDaily{ClientID: e.client.ID, StoreID: a.ID, SourceID: d.ID, Day: dd, RevenueKopecks: rev, Lines: 1})
	}
	g, err := loadclient.SuggestRegister(e.db, e.client.ID, file)
	if err != nil || g[0].CommonDays != 100 || g[0].MatchDays != 69 || g[0].Suggested {
		t.Fatalf("69 из 100: %+v %v", g, err)
	}
	e.db.Model(&models.SalesDaily{}).Where("store_id = ? AND day = ?", a.ID, day(2026, 1, 1).AddDate(0, 0, 69)).Update("revenue_kopecks", 10000)
	g, _ = loadclient.SuggestRegister(e.db, e.client.ID, file)
	if g[0].MatchDays != 70 || !g[0].Suggested {
		t.Errorf("70 из 100: %+v", g[0])
	}
}

// Самая поздняя загрузка определяется по концу периода среди всех источников кассы, а не по источнику с самым поздним началом: файл 2…20 замещает
// файл 1…3, у замещённого начало раньше, у замещающего конец позже.
func TestShiftNewestLoadedDayLooksAtEverySourceNotOnlyTheLastStarted(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 3, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 2, 20, 1), 'b')); err != nil {
		t.Fatal(err)
	}
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 19, 1), 'c')); !errors.Is(err, loadclient.ErrShiftsOlder) {
		t.Fatalf("файл до дня 19 при загруженных сменах до дня 20: %v", err)
	}
}

// Убранные из нового файла дни входят в процент изменения месяца: день 1 вырос на 10 000, день 3 убран (минус 10 000), в сумме по затронутым дням
// ничего не изменилось, 0%; если убранный день не учесть, получится 100%.
func TestShiftRemovedDaysCountInTheMonthPercent(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 3, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	f := shiftFile('1', 1, 3, 1)
	f.Shifts[0].CashKopecks, f.Shifts[0].CardKopecks, f.Shifts[0].TotalKopecks = 12000, 8000, 20000
	f.Shifts = f.Shifts[:2] // дня 3 в файле нет, период файла остаётся 1…3
	out, err := loadclient.LoadShifts(e.db, e.in(f, 'b'))
	if !errors.Is(err, loadclient.ErrShiftsChanged) || out.ChangedDays != 1 || out.RemovedDays != 1 || len(out.Changes) != 1 || out.Changes[0].Percent != 0 {
		t.Errorf("убранные дни: %+v %v", out, err)
	}
}

// Месяцы изменений идут по возрастанию при любом их числе (порядок обхода карты случаен, поэтому месяцев много).
func TestShiftChangedMonthsAreListedInAscendingOrder(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 900, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	out, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 900, 2), 'b'))
	if !errors.Is(err, loadclient.ErrShiftsChanged) || len(out.Changes) < 24 {
		t.Fatalf("изменения: %+v %v", out, err)
	}
	for i := 1; i < len(out.Changes); i++ {
		if out.Changes[i-1].Month >= out.Changes[i].Month {
			t.Fatalf("месяцы не по возрастанию: %+v", out.Changes)
		}
	}
}

// Замена больше пятисот дней идёт частями и ничего не теряет: все дни нового файла записаны, старых нет.
func TestShiftReplacementOfMoreThanFiveHundredDaysKeepsEveryDay(t *testing.T) {
	e := newShiftEnv(t)
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 520, 1), 'a')); err != nil {
		t.Fatal(err)
	}
	in := e.in(shiftFile('1', 1, 520, 2), 'b')
	in.AcceptDiff, in.Confirm = true, loadclient.ConfirmCode(e.client.ID)
	if out, err := loadclient.LoadShifts(e.db, in); err != nil || out.ChangedDays != 520 {
		t.Fatalf("замена: %+v %v", out, err)
	}
	days := e.days(t)
	if len(days) != 520 {
		t.Fatalf("дней %d, нужно 520", len(days))
	}
	for _, d := range days {
		if d.TotalKopecks != 20000 {
			t.Fatalf("день %v не заменён: %d", d.Day, d.TotalKopecks)
		}
	}
}

// Контроль записи вызывается: если запись дней расходится с файлом (здесь триггер базы прибавляет копейку к каждому дню), загрузка откатывается.
func TestShiftWriteControlRunsAndRollsBackAMismatchedWrite(t *testing.T) {
	e := newShiftEnv(t)
	if err := e.db.Exec(`CREATE OR REPLACE FUNCTION zz_shift_skew() RETURNS trigger AS $$ BEGIN NEW.cash_kopecks := NEW.cash_kopecks + 1; NEW.total_kopecks := NEW.total_kopecks + 1; RETURN NEW; END $$ LANGUAGE plpgsql`).Error; err != nil {
		t.Fatal(err)
	}
	if err := e.db.Exec(`CREATE TRIGGER zz_shift_skew BEFORE INSERT ON shift_daily FOR EACH ROW EXECUTE FUNCTION zz_shift_skew()`).Error; err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		e.db.Exec(`DROP TRIGGER IF EXISTS zz_shift_skew ON shift_daily`)
		e.db.Exec(`DROP FUNCTION IF EXISTS zz_shift_skew()`)
	})
	if _, err := loadclient.LoadShifts(e.db, e.in(shiftFile('1', 1, 3, 1), 'a')); !errors.Is(err, loadclient.ErrShiftsControl) {
		t.Fatalf("расхождение записи с файлом: %v", err)
	}
	if n := len(e.days(t)); n != 0 {
		t.Errorf("после отката записано дней: %d", n)
	}
	if n := len(e.sources(t)); n != 0 {
		t.Errorf("после отката остался источник: %d", n)
	}
}

// Покрытие в статусе считается по дням в порядке возрастания и при многих днях (при большом числе строк база может отдать различающиеся дни в любом
// порядке, если порядок не запрошен): первый и последний день и пропуски должны быть верными.
func TestShiftsStatusOrdersManyDaysBeforeCountingCoverage(t *testing.T) {
	e := newShiftEnv(t)
	f := shiftFile('1', 1, 1500, 1)
	f.Shifts = append(append([]storesales.Shift{}, f.Shifts[:700]...), f.Shifts[705:]...) // нет дней 701…705: один пропуск в пять дней
	if _, err := loadclient.LoadShifts(e.db, e.in(f, 'a')); err != nil {
		t.Fatal(err)
	}
	v, err := loadclient.ShiftsStatusOf(e.db, e.client.ID)
	if err != nil || len(v) != 1 {
		t.Fatalf("статус: %+v %v", v, err)
	}
	if v[0].Days != 1495 || !v[0].FirstDay.Equal(jday(1)) || !v[0].LastDay.Equal(jday(1500)) || v[0].Gaps != 1 || v[0].LongestGap != 5 {
		t.Errorf("покрытие: %+v", v[0])
	}
}

// День продаж внутри периода файла, за который в файле смен нет, это не общий день: он не снижает долю совпавших.
func TestSuggestRegisterIgnoresSalesDaysAbsentFromTheShiftFile(t *testing.T) {
	e := newShiftEnv(t)
	var a models.Store
	e.db.Where("client_id = ? AND code = ?", e.client.ID, "A").First(&a)
	d := models.DataSource{ClientID: e.client.ID, StoreID: a.ID, FirstDay: jday(1), LastDay: jday(30), SHA256: key('s'), Status: models.SourceStatusLoaded,
		Role: "sales", Kind: "day", Layout: "B", Lines: 30, Days: 30}
	if err := e.db.Create(&d).Error; err != nil {
		t.Fatal(err)
	}
	for i := 1; i <= 30; i++ {
		e.db.Create(&models.SalesDaily{ClientID: e.client.ID, StoreID: a.ID, SourceID: d.ID, Day: jday(i), RevenueKopecks: 10000, Lines: 1})
	}
	f := shiftFile('1', 1, 30, 1)
	f.Shifts = append(append([]storesales.Shift{}, f.Shifts[:10]...), f.Shifts[24:]...) // смен нет за дни 11…24, период файла 1…30
	g, err := loadclient.SuggestRegister(e.db, e.client.ID, f)
	if err != nil || g[0].CommonDays != 16 || g[0].MatchDays != 16 || !g[0].Suggested {
		t.Errorf("общие дни считаются по сменам: %+v %v", g, err)
	}
}
