package loadclient

import (
	"fmt"
	"slices"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/storesales"
)

// Загрузка выручки по сменам кассы (ОФД): docs/design/shift-revenue.md, раздел 3. Те же защиты, что у загрузки продаж: роль базы, клиент по UUID и kind
// real, подтверждение замены, откат во времени, свежая копия базы (проверяет вызывающий), одна транзакция под advisory-локом клиента. Магазин
// называет владелец (--store): это и есть подтверждение связки «касса → магазин»; она записывается при первой загрузке файла кассы и дальше не меняется.
// Файл более поздней загрузки заменяет дни своего периода кассы (решение владельца 2026-12-26: побеждает последняя загрузка). В ошибках и выводе нет
// названий и сумм: только счётчики.

// Отказы загрузки смен (все они частные случаи ErrSales: команда отвечает на них кодом 1).
var (
	ErrShiftOtherStore = fmt.Errorf("%w: эта касса уже связана с другим магазином клиента (проверьте код магазина)", ErrSales)
	ErrShiftFileStore  = fmt.Errorf("%w: этот же файл смен уже загружен для другого магазина клиента (проверьте код магазина)", ErrSales)
	ErrShiftsChanged   = fmt.Errorf("%w: суммы уже загруженных дней кассы изменятся", ErrSales)
	ErrShiftsOlder     = fmt.Errorf("%w: файл смен заканчивается раньше уже загруженных смен кассы", ErrSales)
	ErrShiftsConfirm   = fmt.Errorf("%w: замена данных кассы требует подтверждения", ErrSales)
	ErrShiftsNoFile    = fmt.Errorf("%w: нет файла смен или отпечатка", ErrSales)
	ErrShiftsControl   = fmt.Errorf("%w: контроль смен после записи нашёл расхождение", ErrSales)
	ErrNoShiftSource   = fmt.Errorf("%w: у клиента нет такого источника смен", ErrSales)
)

// ShiftsInput — всё, что нужно загрузке смен: файл уже прочитан и проверен (storesales.ReadShifts), пакет файлов не читает.
type ShiftsInput struct {
	ClientID  uuid.UUID
	StoreCode string
	File      *storesales.ShiftFile
	SHA       string // sha256 нормализованного файла, 64 символа

	Confirm    string
	AcceptDiff bool
	AllowOlder bool
	DryRun     bool
	// Verify вызывается внутри транзакции после внутреннего контроля; ошибка откатывает загрузку. Подменяется только тестами.
	Verify func(tx *gorm.DB) error
}

// ShiftsOutcome — результат загрузки (или пробного прогона): счётчики без сумм.
type ShiftsOutcome struct {
	AlreadyLoaded bool
	DryRun        bool
	SourceID      uuid.UUID
	NewBinding    bool // касса связывается с магазином впервые
	Days          int  // дней со сменами в файле
	Shifts        int
	NewDays       int
	SameDays      int
	ChangedDays   int // дни периода файла, суммы которых изменятся
	RemovedDays   int // дни периода файла, которые есть в базе, а в файле смен нет (будут убраны)
	Changes       []MonthChange
	Superseded    int
	Gaps          int
	LongestGap    int
	// TotalsUnverified: итоговая строка отчёта не сверена с суммой смен (формулы с сохранённым нулём).
	TotalsUnverified bool
}

// LoadShifts пишет смены одной кассы в магазин источника одной транзакцией. Порядок отказов: касса связана с другим магазином, «уже загружено» (код
// успеха, записи нет), тот же файл у другого магазина, откат во времени, изменение уже загруженных дней, подтверждение замены.
func LoadShifts(db *gorm.DB, in ShiftsInput) (ShiftsOutcome, error) {
	var out ShiftsOutcome
	if in.File == nil || len(in.File.Shifts) == 0 || len(in.SHA) != 64 || len(in.File.RegisterKey) != 64 {
		return out, ErrShiftsNoFile
	}
	file := in.File
	totals := file.DayTotals()
	out.Days, out.Shifts, out.TotalsUnverified = len(totals), len(file.Shifts), !file.TotalsVerified
	days := make([]time.Time, len(totals))
	for i, t := range totals {
		days[i] = t.Day
	}
	out.Gaps, out.LongestGap = gapsOf(days)

	err := db.Transaction(func(tx *gorm.DB) error {
		if err := lock(tx, in.ClientID); err != nil {
			return err
		}
		if _, err := CheckClient(tx, in.ClientID); err != nil {
			return err
		}
		var found []models.Store
		if err := tx.Where("client_id = ? AND code = ? AND origin = ?", in.ClientID, in.StoreCode, models.OriginSource).Limit(1).Find(&found).Error; err != nil {
			return err
		}
		if len(found) == 0 {
			return ErrNoSourceStore
		}
		store := found[0]
		var bound []models.RegisterBinding
		if err := tx.Where("client_id = ? AND key_hash = ?", in.ClientID, file.RegisterKey).Limit(1).Find(&bound).Error; err != nil {
			return err
		}
		if len(bound) > 0 && bound[0].StoreID != store.ID {
			return ErrShiftOtherStore
		}
		out.NewBinding = len(bound) == 0

		var srcs []models.ShiftSource
		if err := tx.Where("store_id = ? AND key_hash = ?", store.ID, file.RegisterKey).Order("first_day, created_at").Find(&srcs).Error; err != nil {
			return err
		}
		for _, s := range srcs {
			if s.SHA256 == in.SHA && s.Status == models.SourceStatusLoaded {
				out.AlreadyLoaded, out.SourceID = true, s.ID
				return nil
			}
		}
		var elsewhere []models.ShiftSource
		if err := tx.Where("client_id = ? AND sha256 = ? AND store_id <> ?", in.ClientID, in.SHA, store.ID).Limit(1).Find(&elsewhere).Error; err != nil {
			return err
		}
		if len(elsewhere) > 0 {
			return ErrShiftFileStore
		}

		var existing []models.ShiftDaily
		if err := tx.Where("store_id = ? AND key_hash = ? AND day >= ? AND day <= ?", store.ID, file.RegisterKey, file.FirstDay, file.LastDay).Find(&existing).Error; err != nil {
			return err
		}
		have := make(map[time.Time]models.ShiftDaily, len(existing))
		for _, e := range existing {
			have[dayOf(e.Day)] = e
		}
		inFile := make(map[time.Time]bool, len(totals))
		var write []storesales.ShiftDay
		var replaced []time.Time // дни, которые убираются из базы перед записью: изменённые и пропавшие из файла
		oldBy, newBy := map[string]int64{}, map[string]int64{}
		for _, t := range totals {
			inFile[t.Day] = true
			e, ok := have[t.Day]
			switch {
			case !ok:
				out.NewDays++
				write = append(write, t)
			case e.CashKopecks == t.CashKopecks && e.CardKopecks == t.CardKopecks && e.TotalKopecks == t.TotalKopecks && e.Receipts == int(t.Receipts) && e.Shifts == t.Shifts:
				out.SameDays++
			default:
				out.ChangedDays++
				write = append(write, t)
				replaced = append(replaced, t.Day)
				m := t.Day.Format("2006-01")
				oldBy[m] += e.TotalKopecks
				newBy[m] += t.TotalKopecks
			}
		}
		for d, e := range have {
			if !inFile[d] {
				out.RemovedDays++
				replaced = append(replaced, d)
				m := d.Format("2006-01")
				oldBy[m] += e.TotalKopecks
				newBy[m] += 0
			}
		}
		for m, was := range oldBy {
			out.Changes = append(out.Changes, MonthChange{Month: m, Percent: percentChange(was, newBy[m])})
		}
		slices.SortFunc(out.Changes, func(a, b MonthChange) int { return strings.Compare(a.Month, b.Month) })

		var newest time.Time
		for _, s := range srcs {
			if s.LastDay.After(newest) {
				newest = s.LastDay
			}
		}
		if !newest.IsZero() && file.LastDay.Before(newest) && !in.AllowOlder {
			return fmt.Errorf("%w (нужен --allow-older)", ErrShiftsOlder)
		}
		if out.ChangedDays+out.RemovedDays > 0 && !in.AcceptDiff {
			return fmt.Errorf("%w: дней изменится %d, уберётся %d, месяцев %d (нужен --accept-diff после проверки)", ErrShiftsChanged, out.ChangedDays, out.RemovedDays, len(out.Changes))
		}
		if out.ChangedDays+out.RemovedDays > 0 && in.Confirm != ConfirmCode(in.ClientID) {
			return fmt.Errorf("%w: будет заменено дней %d; подтвердите --confirm %s", ErrShiftsConfirm, out.ChangedDays+out.RemovedDays, ConfirmCode(in.ClientID))
		}
		if in.DryRun {
			out.DryRun = true
			return nil
		}

		if err := tx.Where("store_id = ? AND sha256 = ? AND status = ?", store.ID, in.SHA, models.SourceStatusSuperseded).Delete(&models.ShiftSource{}).Error; err != nil {
			return err
		}
		src := models.ShiftSource{ClientID: in.ClientID, StoreID: store.ID, KeyHash: file.RegisterKey, FirstDay: file.FirstDay, LastDay: file.LastDay, SHA256: in.SHA,
			Shifts: len(file.Shifts), Days: len(totals), Status: models.SourceStatusLoaded}
		if err := tx.Create(&src).Error; err != nil {
			return err
		}
		out.SourceID = src.ID
		if len(bound) == 0 {
			if err := tx.Create(&models.RegisterBinding{ClientID: in.ClientID, StoreID: store.ID, KeyHash: file.RegisterKey}).Error; err != nil {
				return err
			}
		}
		for _, chunk := range slices.Collect(slices.Chunk(replaced, 500)) {
			if err := tx.Where("store_id = ? AND key_hash = ? AND day IN ?", store.ID, file.RegisterKey, chunk).Delete(&models.ShiftDaily{}).Error; err != nil {
				return err
			}
		}
		rows := make([]models.ShiftDaily, 0, len(write))
		var wantCash, wantCard, wantTotal int64
		for _, t := range write {
			rows = append(rows, models.ShiftDaily{ClientID: in.ClientID, StoreID: store.ID, KeyHash: file.RegisterKey, Day: t.Day, SourceID: src.ID,
				CashKopecks: t.CashKopecks, CardKopecks: t.CardKopecks, TotalKopecks: t.TotalKopecks, Receipts: int(t.Receipts), Shifts: t.Shifts})
			wantCash += t.CashKopecks
			wantCard += t.CardKopecks
			wantTotal += t.TotalKopecks
		}
		if len(rows) > 0 {
			if err := tx.CreateInBatches(rows, 500).Error; err != nil {
				return err
			}
		}
		if err := verifyShifts(tx, src, len(rows), wantCash, wantCard, wantTotal); err != nil {
			return err
		}
		// старые источники этой кассы, целиком покрытые файлом: их оставшиеся (совпавшие) дни переходят к новому источнику, сам источник остаётся историей
		for _, s := range srcs {
			if s.Status != models.SourceStatusLoaded || s.FirstDay.Before(file.FirstDay) || s.LastDay.After(file.LastDay) {
				continue
			}
			if err := tx.Model(&models.ShiftDaily{}).Where("source_id = ?", s.ID).Update("source_id", src.ID).Error; err != nil {
				return err
			}
			if err := tx.Model(&models.ShiftSource{}).Where("id = ?", s.ID).Update("status", models.SourceStatusSuperseded).Error; err != nil {
				return err
			}
			out.Superseded++
		}
		if in.Verify != nil {
			return in.Verify(tx)
		}
		return nil
	})
	return out, err
}

// verifyShifts — контроль по базе после записи: число и суммы записанных дней источника равны ожидаемым. Разница откатывает загрузку.
func verifyShifts(tx *gorm.DB, src models.ShiftSource, wantRows int, wantCash, wantCard, wantTotal int64) error {
	var got struct {
		N                 int64
		Cash, Card, Total int64
	}
	if err := tx.Raw(`SELECT COUNT(*) AS n, CAST(COALESCE(SUM(cash_kopecks),0) AS bigint) AS cash, CAST(COALESCE(SUM(card_kopecks),0) AS bigint) AS card,
		CAST(COALESCE(SUM(total_kopecks),0) AS bigint) AS total FROM shift_daily WHERE source_id = ? AND client_id = ? AND store_id = ?`, src.ID, src.ClientID, src.StoreID).Scan(&got).Error; err != nil {
		return err
	}
	if got.N != int64(wantRows) {
		return fmt.Errorf("%w: записано дней %d, ожидалось %d", ErrShiftsControl, got.N, wantRows)
	}
	if got.Cash != wantCash || got.Card != wantCard || got.Total != wantTotal {
		return fmt.Errorf("%w: суммы записанных дней не равны суммам файла", ErrShiftsControl)
	}
	return nil
}

// ShiftSourceView — источник смен в статусе: период, счётчики, состояние; без названий и сумм.
type ShiftSourceView struct {
	ID       uuid.UUID
	KeyShort string // первые 8 знаков ключа кассы: различает кассы магазина, названия кассы не раскрывает
	FirstDay time.Time
	LastDay  time.Time
	Shifts   int
	Days     int
	Status   string
	LoadedAt time.Time
}

// ShiftStoreView — магазин источника: источники смен и покрытие по загруженным дням (по всем кассам магазина).
type ShiftStoreView struct {
	Code       string
	Registers  int
	Sources    []ShiftSourceView
	Days       int
	FirstDay   time.Time
	LastDay    time.Time
	Gaps       int
	LongestGap int
}

// ShiftsStatusOf читает состояние смен клиента по UUID: по каждому магазину источника кассы, источники и покрытие.
func ShiftsStatusOf(db *gorm.DB, clientID uuid.UUID) ([]ShiftStoreView, error) {
	var found []models.Client
	if err := db.Where("id = ?", clientID).Limit(1).Find(&found).Error; err != nil {
		return nil, err
	}
	if len(found) == 0 {
		return nil, ErrClientNotFound
	}
	var stores []models.Store
	if err := db.Where("client_id = ? AND origin = ?", clientID, models.OriginSource).Order("code").Find(&stores).Error; err != nil {
		return nil, err
	}
	out := make([]ShiftStoreView, 0, len(stores))
	for _, st := range stores {
		v := ShiftStoreView{Code: st.Code}
		var n int64
		if err := db.Model(&models.RegisterBinding{}).Where("store_id = ?", st.ID).Count(&n).Error; err != nil {
			return nil, err
		}
		v.Registers = int(n)
		var srcs []models.ShiftSource
		if err := db.Where("store_id = ?", st.ID).Order("first_day, created_at").Find(&srcs).Error; err != nil {
			return nil, err
		}
		for _, s := range srcs {
			v.Sources = append(v.Sources, ShiftSourceView{ID: s.ID, KeyShort: s.KeyHash[:8], FirstDay: s.FirstDay, LastDay: s.LastDay, Shifts: s.Shifts, Days: s.Days, Status: s.Status, LoadedAt: s.CreatedAt})
		}
		var days []time.Time
		if err := db.Model(&models.ShiftDaily{}).Where("store_id = ?", st.ID).Distinct().Order("day").Pluck("day", &days).Error; err != nil {
			return nil, err
		}
		for i := range days {
			days[i] = dayOf(days[i])
		}
		v.Days = len(days)
		if len(days) > 0 {
			v.FirstDay, v.LastDay = days[0], days[len(days)-1]
		}
		v.Gaps, v.LongestGap = gapsOf(days)
		out = append(out, v)
	}
	return out, nil
}

// ShiftsUnloadOutcome — сколько дней убрано при снятии источника.
type ShiftsUnloadOutcome struct {
	Days        int
	SourceFound bool
	LastOfKey   bool // у кассы не осталось ни одного источника: связка кассы с магазином снята
}

// UnloadShifts убирает источник смен клиента вместе с его днями одной транзакцией (ошибочный файл, не тот магазин). Нужно подтверждение. Если у
// кассы не осталось источников и дней, связка «касса → магазин» тоже снимается, и кассу можно связать заново.
func UnloadShifts(db *gorm.DB, clientID, sourceID uuid.UUID, confirm string) (ShiftsUnloadOutcome, error) {
	var out ShiftsUnloadOutcome
	err := db.Transaction(func(tx *gorm.DB) error {
		if err := lock(tx, clientID); err != nil {
			return err
		}
		if _, err := CheckClient(tx, clientID); err != nil {
			return err
		}
		var found []models.ShiftSource
		if err := tx.Where("id = ? AND client_id = ?", sourceID, clientID).Limit(1).Find(&found).Error; err != nil {
			return err
		}
		if len(found) == 0 {
			return ErrNoShiftSource
		}
		var d int64
		if err := tx.Model(&models.ShiftDaily{}).Where("source_id = ?", sourceID).Count(&d).Error; err != nil {
			return err
		}
		if confirm != ConfirmCode(clientID) {
			return fmt.Errorf("%w: будет убрано дней %d; подтвердите --confirm %s", ErrShiftsConfirm, d, ConfirmCode(clientID))
		}
		src := found[0]
		if err := tx.Delete(&models.ShiftSource{}, "id = ?", sourceID).Error; err != nil {
			return err
		}
		var rest int64
		if err := tx.Model(&models.ShiftSource{}).Where("store_id = ? AND key_hash = ?", src.StoreID, src.KeyHash).Count(&rest).Error; err != nil {
			return err
		}
		if rest == 0 {
			if err := tx.Delete(&models.RegisterBinding{}, "client_id = ? AND key_hash = ?", clientID, src.KeyHash).Error; err != nil {
				return err
			}
		}
		out = ShiftsUnloadOutcome{Days: int(d), SourceFound: true, LastOfKey: rest == 0}
		return nil
	})
	return out, err
}

// Подбор магазина для кассы по совпадению сумм (shifts-suggest): те же пороги, что у `storesales.py compare-ofd`.
const (
	SuggestTolKopecks = 100 // суммы дня совпадают, если разница не больше рубля
	SuggestMinDays    = 10  // общих дней, с которых вообще сопоставляется касса
	SuggestMinShare   = 70  // процентов общих дней с совпавшей суммой, с которых касса считается принадлежащей магазину
)

// ShiftSuggestion — как выручка кассы по дням сходится с продажами одного магазина источника: только счётчики.
type ShiftSuggestion struct {
	Code       string
	CommonDays int
	MatchDays  int
	Suggested  bool
}

// SuggestRegister сравнивает выручку кассы по дням с продажами каждого магазина источника клиента на общих днях и называет магазин, у которого
// сошлось не меньше SuggestMinShare процентов не менее чем SuggestMinDays общих дней. Подтверждает связку владелец (--store при загрузке): это только подсказка,
// она ничего не пишет. Если общих дней нет (товарные продажи магазина кончились раньше начала смен), подсказки нет.
func SuggestRegister(db *gorm.DB, clientID uuid.UUID, file *storesales.ShiftFile) ([]ShiftSuggestion, error) {
	if file == nil || len(file.Shifts) == 0 {
		return nil, ErrShiftsNoFile
	}
	var stores []models.Store
	if err := db.Where("client_id = ? AND origin = ?", clientID, models.OriginSource).Order("code").Find(&stores).Error; err != nil {
		return nil, err
	}
	byDay := map[time.Time]int64{}
	for _, t := range file.DayTotals() {
		byDay[t.Day] = t.TotalKopecks
	}
	out := make([]ShiftSuggestion, 0, len(stores))
	for _, st := range stores {
		var rows []models.SalesDaily
		if err := db.Where("store_id = ? AND day >= ? AND day <= ?", st.ID, file.FirstDay, file.LastDay).Find(&rows).Error; err != nil {
			return nil, err
		}
		s := ShiftSuggestion{Code: st.Code}
		for _, r := range rows {
			o, ok := byDay[dayOf(r.Day)]
			if !ok {
				continue
			}
			s.CommonDays++
			if d := r.RevenueKopecks - o; d >= -SuggestTolKopecks && d <= SuggestTolKopecks {
				s.MatchDays++
			}
		}
		s.Suggested = s.CommonDays >= SuggestMinDays && s.MatchDays*100 >= SuggestMinShare*s.CommonDays
		out = append(out, s)
	}
	return out, nil
}
