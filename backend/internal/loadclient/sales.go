package loadclient

import (
	"errors"
	"fmt"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/margin"
	"assistant-backend/internal/models"
	"assistant-backend/internal/storesales"
)

// Загрузка продаж магазинных баз настоящего клиента (docs/design/store-sales-loader.md, шаг 4). Те же защиты, что у загрузки книги: роль базы, клиент
// по UUID и kind real, подтверждение замены, откат во времени, свежая копия базы (проверяет вызывающий), одна транзакция под advisory-локом клиента.
// Журнал загрузок продаж это data_sources (отпечаток, период, счётчики, время): строки load_runs не пишутся, потому что «уже загружено» и отсечка книги
// читают именно их, а продажи на них влиять не должны. В ошибках и выводе нет названий, имён и сумм: только счётчики и месяцы.

// SalesGapDays — наименьшая серия дней без продаж внутри периода файла, которая попадает в отчёт покрытия.
const SalesGapDays = 3

// ErrSales — общее основание отказов загрузки продаж; сообщения отдельных отказов ниже.
var ErrSales = errors.New("loadclient: продажи магазина")

// Отказы загрузки продаж.
var (
	ErrBadStore        = fmt.Errorf("%w: код или название магазина не подходят", ErrSales)
	ErrStoreExists     = fmt.Errorf("%w: магазин с таким кодом уже есть", ErrSales)
	ErrStoresNotUsed   = fmt.Errorf("%w: виду бизнеса клиента магазины не применимы", ErrSales)
	ErrMixedStores     = fmt.Errorf("%w: у клиента уже есть магазины не из продаж баз", ErrSales)
	ErrNoSourceStore   = fmt.Errorf("%w: у клиента нет магазина источника с таким кодом", ErrSales)
	ErrSalesChanged    = fmt.Errorf("%w: суммы уже загруженных дней изменятся", ErrSales)
	ErrOlderSales      = fmt.Errorf("%w: файл заканчивается раньше уже загруженных продаж магазина", ErrSales)
	ErrSalesConfirm    = fmt.Errorf("%w: замена данных требует подтверждения", ErrSales)
	ErrSalesOtherStore = fmt.Errorf("%w: этот же файл уже загружен для другого магазина клиента (проверьте код магазина)", ErrSales)
	ErrSalesControl    = fmt.Errorf("%w: контроль после записи нашёл расхождение", ErrSales)
	ErrNoSource        = fmt.Errorf("%w: у клиента нет такого источника", ErrSales)
	ErrSalesNoFile     = fmt.Errorf("%w: нет файла продаж или отпечатка", ErrSales)
	errSalesBadMargins = fmt.Errorf("%w: порог вероятной ошибки вне диапазона", ErrSales)
)

var storeCodeRe = regexp.MustCompile(`^[A-Z][A-Z0-9]{0,15}$`)

func lock(tx *gorm.DB, id uuid.UUID) error {
	return tx.Exec("SELECT pg_advisory_xact_lock(hashtext(?))", "loadclient:"+id.String()).Error
}

// ValidStoreCode — код магазина: заглавная латинская буква и до 15 заглавных латинских букв или цифр.
func ValidStoreCode(code string) bool { return storeCodeRe.MatchString(code) }

// AddStore заводит магазин настоящего клиента (origin = source): код и название задаёт владелец, а не файл, число магазинов из файлов не выводится.
// Идентификатор магазина дальше не меняется. Смешивать магазины источника с магазинами разбивки правилом нельзя: у клиента либо то, либо другое.
func AddStore(db *gorm.DB, clientID uuid.UUID, code, name string, openedOn time.Time) (models.Store, error) {
	name = strings.TrimSpace(name)
	if !ValidStoreCode(code) || name == "" || utf8.RuneCountInString(name) > 255 || strings.IndexFunc(name, unicode.IsControl) >= 0 {
		return models.Store{}, ErrBadStore
	}
	if y := openedOn.Year(); openedOn.IsZero() || y < 2000 || y > 2100 {
		return models.Store{}, ErrBadStore
	}
	var st models.Store
	err := db.Transaction(func(tx *gorm.DB) error {
		if err := lock(tx, clientID); err != nil {
			return err
		}
		if _, err := CheckClient(tx, clientID); err != nil {
			return err
		}
		if on, err := clientprofile.StoresEnabled(tx, clientID); err != nil {
			return err
		} else if !on {
			return ErrStoresNotUsed
		}
		var have []models.Store
		if err := tx.Where("client_id = ?", clientID).Find(&have).Error; err != nil {
			return err
		}
		for _, h := range have {
			if h.Origin != models.OriginSource {
				return ErrMixedStores
			}
			if h.Code == code {
				return ErrStoreExists
			}
		}
		st = models.Store{ClientID: clientID, Code: code, Name: name, OpenedOn: openedOn, Origin: models.OriginSource}
		return tx.Create(&st).Error
	})
	return st, err
}

// SalesInput — всё, что нужно загрузке продаж: файл уже прочитан и проверен (storesales.Read), пакет файлов не читает.
type SalesInput struct {
	ClientID  uuid.UUID
	StoreCode string
	File      *storesales.File
	SHA       string // sha256 нормализованного файла, 64 символа
	// ExpectFrom и ExpectTo — период, который заявил оператор (необязательно); данные, кончающиеся раньше заявленного, отмечаются в итоге и в источнике.
	ExpectFrom, ExpectTo *time.Time
	Thresholds           margin.Thresholds // нулевое значение — порог по умолчанию (margin.DefaultSuspectFactor)

	// SyncExclusions включает синхронизацию списка исключений магазина с базой: Exclusions это весь список магазина из файла правил клиента (пусто
	// значит «записей нет», старые убираются); без флага список в базе не меняется.
	SyncExclusions bool
	Exclusions     []SalesExclusionRule

	Confirm    string
	AcceptDiff bool
	AllowOlder bool
	DryRun     bool
	// Verify вызывается внутри транзакции после внутреннего контроля; ошибка откатывает загрузку. Подменяется только тестами.
	Verify func(tx *gorm.DB) error
}

// SalesExclusionRule — запись списка исключений: день и выручка строки в копейках (магазин задан SalesInput.StoreCode).
type SalesExclusionRule struct {
	Day           time.Time
	AmountKopecks int64
}

// ExclusionCounts — сколько записей списка в каждом состоянии после синхронизации (без дат и сумм).
type ExclusionCounts struct {
	Matched, Ambiguous, Missing, Pending int
}

// Total — число записей списка.
func (c ExclusionCounts) Total() int { return c.Matched + c.Ambiguous + c.Missing + c.Pending }

// MonthChange — месяц, выручка уже загруженных дней которого изменится: только месяц и процент.
type MonthChange struct {
	Month   string
	Percent int64
}

// SalesOutcome — результат загрузки (или пробного прогона): счётчики без сумм.
type SalesOutcome struct {
	AlreadyLoaded bool
	DryRun        bool
	SourceID      uuid.UUID
	Granularity   string
	Days          int // дней в файле
	NewDays       int
	SameDays      int
	ChangedDays   int
	Changes       []MonthChange
	Superseded    int // старых источников магазина, целиком покрытых файлом
	Lines         int // строк продаж по классам (только отчёт по позициям)
	NoCostLines   int
	LossLines     int
	SuspectLines  int
	Exclusions    ExclusionCounts // список исключений из сверки после синхронизации (нули, если синхронизации не было)
	Gaps          int             // серий пустых дней длиннее или равных SalesGapDays внутри периода файла
	LongestGap    int
	EndsEarlyDays int // на сколько дней данные кончаются раньше заявленного (0, если заявленного нет или данные не короче)
}

func dayOf(t time.Time) time.Time {
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
}

// gapsOf — серии пустых дней длиной не меньше SalesGapDays между соседними днями с данными.
func gapsOf(days []time.Time) (count, longest int) {
	for i := 1; i < len(days); i++ {
		g := int(days[i].Sub(days[i-1]).Hours()/24) - 1
		if g >= SalesGapDays {
			count++
			longest = max(longest, g)
		}
	}
	return count, longest
}

// LoadSales пишет продажи одного магазина одной транзакцией. Порядок отказов: «уже загружено» (код успеха, записи нет), откат во времени,
// изменение сумм уже загруженных дней, подтверждение замены. Дни, которых у магазина нет, добавляются; дни с теми же суммами пропускаются; дни с
// другими суммами заменяются только с AcceptDiff и подтверждением. Роль базы и клиента проверяет вызывающий, клиента проверяет и транзакция.
func LoadSales(db *gorm.DB, in SalesInput) (SalesOutcome, error) {
	var out SalesOutcome
	if in.File == nil || len(in.File.Lines) == 0 || len(in.SHA) != 64 {
		return out, ErrSalesNoFile
	}
	th := in.Thresholds
	if th.SuspectFactor == 0 {
		th = margin.Default()
	}
	if err := th.Validate(); err != nil {
		return out, errSalesBadMargins
	}
	file := in.File
	out.Granularity = file.Granularity
	totals := file.DayTotals()
	out.Days = len(totals)

	byDay := map[time.Time]margin.Day{}
	if file.Granularity == storesales.GranItem {
		res, err := file.Summarize(th)
		if err != nil {
			return out, err
		}
		for _, r := range res {
			byDay[r.Day] = r.Margin
			out.Lines += r.Margin.Lines
			out.NoCostLines += r.Margin.NoCostLines
			out.LossLines += r.Margin.LossLines
			out.SuspectLines += r.Margin.SuspectLines
		}
	}
	days := make([]time.Time, len(totals))
	for i, t := range totals {
		days[i] = t.Day
	}
	out.Gaps, out.LongestGap = gapsOf(days)
	if in.ExpectTo != nil && file.LastDay.Before(*in.ExpectTo) {
		out.EndsEarlyDays = int(in.ExpectTo.Sub(file.LastDay).Hours() / 24)
	}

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
		var srcs []models.DataSource
		if err := tx.Where("store_id = ?", store.ID).Order("first_day, created_at").Find(&srcs).Error; err != nil {
			return err
		}
		for _, s := range srcs {
			if s.SHA256 == in.SHA && s.Status == models.SourceStatusLoaded {
				out.AlreadyLoaded, out.SourceID = true, s.ID
				if in.SyncExclusions {
					var err error
					out.Exclusions, err = syncExclusions(tx, in, store, in.DryRun)
					return err
				}
				return nil
			}
		}

		// тот же файл у другого магазина клиента (любой статус источника): выбран не тот код магазина, выручка сети задвоилась бы; обхода флагом нет
		var elsewhere []models.DataSource
		if err := tx.Where("client_id = ? AND sha256 = ? AND store_id <> ?", in.ClientID, in.SHA, store.ID).Limit(1).Find(&elsewhere).Error; err != nil {
			return err
		}
		if len(elsewhere) > 0 {
			return ErrSalesOtherStore
		}

		var existing []models.SalesDaily
		if err := tx.Where("store_id = ? AND day >= ? AND day <= ?", store.ID, file.FirstDay, file.LastDay).Find(&existing).Error; err != nil {
			return err
		}
		have := make(map[time.Time]models.SalesDaily, len(existing))
		for _, e := range existing {
			have[dayOf(e.Day)] = e
		}
		var write []storesales.DayTotal
		var changedDays []time.Time
		oldBy, newBy := map[string]int64{}, map[string]int64{}
		for _, t := range totals {
			e, ok := have[t.Day]
			switch {
			case !ok:
				out.NewDays++
				write = append(write, t)
			case e.RevenueKopecks == t.RevenueKopecks && e.CostKopecks == t.CostKopecks && e.QtyMilli == t.QtyMilli:
				out.SameDays++
			default:
				out.ChangedDays++
				write = append(write, t)
				changedDays = append(changedDays, t.Day)
				m := t.Day.Format("2006-01")
				oldBy[m] += e.RevenueKopecks
				newBy[m] += t.RevenueKopecks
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
			return fmt.Errorf("%w (нужен --allow-older)", ErrOlderSales)
		}
		if out.ChangedDays > 0 && !in.AcceptDiff {
			return fmt.Errorf("%w: дней %d, месяцев %d (нужен --accept-diff после проверки)", ErrSalesChanged, out.ChangedDays, len(out.Changes))
		}
		if out.ChangedDays > 0 && in.Confirm != ConfirmCode(in.ClientID) {
			return fmt.Errorf("%w: будет заменено дней %d; подтвердите --confirm %s", ErrSalesConfirm, out.ChangedDays, ConfirmCode(in.ClientID))
		}
		if in.SyncExclusions {
			var err error
			if out.Exclusions, err = syncExclusions(tx, in, store, in.DryRun); err != nil {
				return err
			}
		}
		if in.DryRun {
			out.DryRun = true
			return nil
		}

		// тот же файл, когда-то замещённый более новым: старая запись только история, без дней; файл грузится заново по общим правилам
		if err := tx.Where("store_id = ? AND sha256 = ? AND status = ?", store.ID, in.SHA, models.SourceStatusSuperseded).Delete(&models.DataSource{}).Error; err != nil {
			return err
		}
		src := models.DataSource{ClientID: in.ClientID, StoreID: store.ID, Role: models.SourceRoleSales, Kind: file.Granularity, Layout: file.Layout,
			FirstDay: file.FirstDay, LastDay: file.LastDay, ExpectedFrom: in.ExpectFrom, ExpectedTo: in.ExpectTo, SHA256: in.SHA,
			Lines: len(file.Lines), Days: len(totals), Status: models.SourceStatusLoaded}
		if err := tx.Create(&src).Error; err != nil {
			return err
		}
		out.SourceID = src.ID

		if len(changedDays) > 0 {
			for _, chunk := range slices.Collect(slices.Chunk(changedDays, 500)) {
				if err := tx.Where("store_id = ? AND day IN ?", store.ID, chunk).Delete(&models.SalesDaily{}).Error; err != nil {
					return err
				}
				if err := tx.Where("store_id = ? AND date IN ?", store.ID, chunk).Delete(&models.StoreMarginDay{}).Error; err != nil {
					return err
				}
			}
		}
		linesOf := map[time.Time]int{}
		for _, l := range file.Lines {
			linesOf[l.Day]++
		}
		sales := make([]models.SalesDaily, 0, len(write))
		margins := make([]models.StoreMarginDay, 0, len(write))
		var wantRev, wantCost, wantQty int64
		for _, t := range write {
			sales = append(sales, models.SalesDaily{ClientID: in.ClientID, StoreID: store.ID, SourceID: src.ID, Day: t.Day, RevenueKopecks: t.RevenueKopecks,
				CostKopecks: t.CostKopecks, QtyMilli: t.QtyMilli, Lines: linesOf[t.Day]})
			wantRev += t.RevenueKopecks
			wantCost += t.CostKopecks
			wantQty += t.QtyMilli
			if d, ok := byDay[t.Day]; ok {
				id := src.ID
				margins = append(margins, models.StoreMarginDay{ClientID: in.ClientID, StoreID: store.ID, Date: t.Day, Lines: d.Lines,
					RevenueCostedKopecks: d.RevenueCostedKopecks, CostKopecks: d.CostKopecks, RevenueNoCostKopecks: d.RevenueNoCostKopecks,
					RevenueSuspectKopecks: d.RevenueSuspectKopecks, CostSuspectKopecks: d.CostSuspectKopecks, LossLines: d.LossLines, LossKopecks: d.LossKopecks,
					SuspectLines: d.SuspectLines, NoCostLines: d.NoCostLines, Origin: models.OriginSource, SourceID: &id})
			}
		}
		if len(sales) > 0 {
			if err := tx.CreateInBatches(sales, 500).Error; err != nil {
				return err
			}
		}
		if len(margins) > 0 {
			if err := tx.CreateInBatches(margins, 500).Error; err != nil {
				return err
			}
		}

		if err := verifySales(tx, src, len(sales), wantRev, wantCost, wantQty, file.Granularity == storesales.GranItem); err != nil {
			return err
		}
		// старые источники магазина, целиком покрытые файлом: их оставшиеся дни переходят к новому источнику, сам источник остаётся историей
		for _, s := range srcs {
			if s.Status != models.SourceStatusLoaded || s.FirstDay.Before(file.FirstDay) || s.LastDay.After(file.LastDay) {
				continue
			}
			if err := tx.Model(&models.SalesDaily{}).Where("source_id = ?", s.ID).Update("source_id", src.ID).Error; err != nil {
				return err
			}
			if err := tx.Model(&models.StoreMarginDay{}).Where("source_id = ?", s.ID).Update("source_id", src.ID).Error; err != nil {
				return err
			}
			if err := tx.Model(&models.DataSource{}).Where("id = ?", s.ID).Update("status", models.SourceStatusSuperseded).Error; err != nil {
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

// percentChange — изменение суммы в процентах от прежней, округлённое вверх; при прежнем нуле 100.
func percentChange(was, now int64) int64 {
	delta := now - was
	if delta < 0 {
		delta = -delta
	}
	base := was
	if base < 0 {
		base = -base
	}
	if base == 0 {
		return 100
	}
	p := delta * 100 / base
	if delta*100%base != 0 {
		p++
	}
	return p
}

// verifySales — контроль по базе после записи: число и суммы записанных дней источника равны ожидаемым; у отчёта по позициям три класса выручки
// в сумме равны выручке дня. Разница откатывает загрузку.
func verifySales(tx *gorm.DB, src models.DataSource, wantRows int, wantRev, wantCost, wantQty int64, items bool) error {
	var got struct {
		N         int64
		Rev, Cost int64
		Qty       int64
	}
	if err := tx.Raw(`SELECT COUNT(*) AS n, CAST(COALESCE(SUM(revenue_kopecks),0) AS bigint) AS rev, CAST(COALESCE(SUM(cost_kopecks),0) AS bigint) AS cost,
		CAST(COALESCE(SUM(qty_milli),0) AS bigint) AS qty FROM sales_daily WHERE source_id = ? AND client_id = ? AND store_id = ?`, src.ID, src.ClientID, src.StoreID).Scan(&got).Error; err != nil {
		return err
	}
	if got.N != int64(wantRows) {
		return fmt.Errorf("%w: записано дней %d, ожидалось %d", ErrSalesControl, got.N, wantRows)
	}
	if got.Rev != wantRev || got.Cost != wantCost || got.Qty != wantQty {
		return fmt.Errorf("%w: суммы записанных дней не равны суммам файла", ErrSalesControl)
	}
	if !items {
		return nil
	}
	var classes int64
	if err := tx.Raw(`SELECT CAST(COALESCE(SUM(revenue_costed_kopecks + revenue_no_cost_kopecks + revenue_suspect_kopecks),0) AS bigint)
		FROM store_margin_days WHERE source_id = ?`, src.ID).Scan(&classes).Error; err != nil {
		return err
	}
	if classes != wantRev {
		return fmt.Errorf("%w: три класса выручки не равны выручке дней", ErrSalesControl)
	}
	return nil
}

// SalesSourceView — источник продаж в статусе: период, вид, счётчики, состояние; без названий и сумм.
type SalesSourceView struct {
	ID        uuid.UUID
	Kind      string
	Layout    string
	FirstDay  time.Time
	LastDay   time.Time
	Lines     int
	Days      int
	Status    string
	LoadedAt  time.Time
	EndsEarly int // на сколько дней данные кончаются раньше заявленного
}

// SalesStoreView — магазин источника: источники и покрытие по загруженным дням.
type SalesStoreView struct {
	Code       string
	Sources    []SalesSourceView
	Days       int
	FirstDay   time.Time
	LastDay    time.Time
	Gaps       int
	LongestGap int
	Exclusions ExclusionCounts
}

// SalesStatusOf читает состояние продаж клиента по UUID: по каждому магазину источника источники и покрытие.
func SalesStatusOf(db *gorm.DB, clientID uuid.UUID) ([]SalesStoreView, error) {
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
	out := make([]SalesStoreView, 0, len(stores))
	for _, st := range stores {
		v := SalesStoreView{Code: st.Code}
		var srcs []models.DataSource
		if err := db.Where("store_id = ?", st.ID).Order("first_day, created_at").Find(&srcs).Error; err != nil {
			return nil, err
		}
		for _, s := range srcs {
			sv := SalesSourceView{ID: s.ID, Kind: s.Kind, Layout: s.Layout, FirstDay: s.FirstDay, LastDay: s.LastDay, Lines: s.Lines, Days: s.Days, Status: s.Status, LoadedAt: s.CreatedAt}
			if s.ExpectedTo != nil && s.LastDay.Before(*s.ExpectedTo) {
				sv.EndsEarly = int(s.ExpectedTo.Sub(s.LastDay).Hours() / 24)
			}
			v.Sources = append(v.Sources, sv)
		}
		var days []time.Time
		if err := db.Model(&models.SalesDaily{}).Where("store_id = ?", st.ID).Order("day").Pluck("day", &days).Error; err != nil {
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
		var states []struct {
			State string
			N     int
		}
		if err := db.Model(&models.SalesExclusion{}).Select("state, CAST(COUNT(*) AS int) AS n").Where("store_id = ?", st.ID).Group("state").Scan(&states).Error; err != nil {
			return nil, err
		}
		for _, x := range states {
			switch x.State {
			case models.ExclusionMatched:
				v.Exclusions.Matched = x.N
			case models.ExclusionAmbiguous:
				v.Exclusions.Ambiguous = x.N
			case models.ExclusionMissing:
				v.Exclusions.Missing = x.N
			default:
				v.Exclusions.Pending += x.N
			}
		}
		out = append(out, v)
	}
	return out, nil
}

// SalesUnloadOutcome — сколько строк убрано при снятии источника.
type SalesUnloadOutcome struct {
	SalesDays   int
	MarginDays  int
	SourceFound bool
}

// UnloadSales убирает источник продаж клиента вместе с его днями и строками маржи одной транзакцией (ошибочный файл, не тот магазин). Нужно
// подтверждение. Старые источники магазина, замещённые этим, остаются историей без дней: их файлы можно загрузить заново.
func UnloadSales(db *gorm.DB, clientID, sourceID uuid.UUID, confirm string) (SalesUnloadOutcome, error) {
	var out SalesUnloadOutcome
	err := db.Transaction(func(tx *gorm.DB) error {
		if err := lock(tx, clientID); err != nil {
			return err
		}
		if _, err := CheckClient(tx, clientID); err != nil {
			return err
		}
		var found []models.DataSource
		if err := tx.Where("id = ? AND client_id = ?", sourceID, clientID).Limit(1).Find(&found).Error; err != nil {
			return err
		}
		if len(found) == 0 {
			return ErrNoSource
		}
		var d, m int64
		if err := tx.Model(&models.SalesDaily{}).Where("source_id = ?", sourceID).Count(&d).Error; err != nil {
			return err
		}
		if err := tx.Model(&models.StoreMarginDay{}).Where("source_id = ?", sourceID).Count(&m).Error; err != nil {
			return err
		}
		if confirm != ConfirmCode(clientID) {
			return fmt.Errorf("%w: будет убрано дней %d; подтвердите --confirm %s", ErrSalesConfirm, d, ConfirmCode(clientID))
		}
		// записи списка исключений за период снятого файла больше не подтверждены его строками
		if err := tx.Model(&models.SalesExclusion{}).Where("store_id = ? AND day >= ? AND day <= ?", found[0].StoreID, found[0].FirstDay, found[0].LastDay).
			Update("state", models.ExclusionPending).Error; err != nil {
			return err
		}
		if err := tx.Delete(&models.DataSource{}, "id = ?", sourceID).Error; err != nil {
			return err
		}
		out = SalesUnloadOutcome{SalesDays: int(d), MarginDays: int(m), SourceFound: true}
		return nil
	})
	return out, err
}

// exclusionState — состояние записи списка по строкам файла: день внутри периода файла и отчёт по позициям дают «подтверждено» (одна строка с такой
// выручкой), «неоднозначно» (несколько) или «нет в файле» (ни одной); день вне периода или отчёт только по дням ничего не доказывает (prior).
func exclusionState(file *storesales.File, rule SalesExclusionRule, prior string) string {
	if file.Granularity != storesales.GranItem || rule.Day.Before(file.FirstDay) || rule.Day.After(file.LastDay) {
		return prior
	}
	n := 0
	for _, l := range file.Lines {
		if l.Day.Equal(rule.Day) && l.RevenueKopecks == rule.AmountKopecks {
			n++
		}
	}
	switch n {
	case 0:
		return models.ExclusionMissing
	case 1:
		return models.ExclusionMatched
	}
	return models.ExclusionAmbiguous
}

// syncExclusions приводит список исключений магазина в базе к списку из файла правил: убирает записи, которых в списке нет, добавляет новые и ставит
// состояния по строкам файла продаж. Состояние записи вне периода файла сохраняется прежним (новая запись ждёт). dry только считает.
func syncExclusions(tx *gorm.DB, in SalesInput, store models.Store, dry bool) (ExclusionCounts, error) {
	var have []models.SalesExclusion
	if err := tx.Where("store_id = ?", store.ID).Find(&have).Error; err != nil {
		return ExclusionCounts{}, err
	}
	type key struct {
		day time.Time
		kop int64
	}
	byKey := make(map[key]models.SalesExclusion, len(have))
	for _, h := range have {
		byKey[key{dayOf(h.Day), h.AmountKopecks}] = h
	}
	var counts ExclusionCounts
	wanted := make(map[key]bool, len(in.Exclusions))
	for _, r := range in.Exclusions {
		k := key{dayOf(r.Day), r.AmountKopecks}
		if wanted[k] {
			continue // повтор записи в списке это одна запись
		}
		wanted[k] = true
		prior := models.ExclusionPending
		old, exists := byKey[k]
		if exists {
			prior = old.State
		}
		state := exclusionState(in.File, SalesExclusionRule{Day: k.day, AmountKopecks: k.kop}, prior)
		switch state {
		case models.ExclusionMatched:
			counts.Matched++
		case models.ExclusionAmbiguous:
			counts.Ambiguous++
		case models.ExclusionMissing:
			counts.Missing++
		default:
			counts.Pending++
		}
		if dry {
			continue
		}
		switch {
		case !exists:
			if err := tx.Create(&models.SalesExclusion{ClientID: in.ClientID, StoreID: store.ID, Day: k.day, AmountKopecks: k.kop, State: state}).Error; err != nil {
				return counts, err
			}
		case old.State != state:
			if err := tx.Model(&models.SalesExclusion{}).Where("id = ?", old.ID).Update("state", state).Error; err != nil {
				return counts, err
			}
		}
	}
	if dry {
		return counts, nil
	}
	for k, h := range byKey {
		if !wanted[k] {
			if err := tx.Delete(&models.SalesExclusion{}, "id = ?", h.ID).Error; err != nil {
				return counts, err
			}
		}
	}
	return counts, nil
}
