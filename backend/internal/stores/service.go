package stores

import (
	"context"
	"errors"
	"sort"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

// Ошибки запроса: сервер переводит их в 400 и 404.
var (
	ErrUnknownStore = errors.New("stores: у клиента нет такого магазина")
	ErrInvalidSort  = errors.New("stores: неизвестная сортировка")
	ErrUnknownDept  = errors.New("stores: у клиента нет такого отдела")
)

// Service читает тестовую разбивку клиента. Всё только чтение, клиент только из токена, каждая запись с признаком происхождения.
type Service struct {
	DB      *gorm.DB
	Reports *reports.Service
}

// Date — календарная дата в ответе (YYYY-MM-DD).
type Date = reports.Date

// StoreView — магазин в справочнике.
type StoreView struct {
	ID       uuid.UUID `json:"id"`
	Code     string    `json:"code"`
	Name     string    `json:"name"`
	Address  string    `json:"address"`
	AreaM2   int       `json:"area_m2"`
	OpenedOn Date      `json:"opened_on"`
	ClosedOn *Date     `json:"closed_on"`
	Status   string    `json:"status"`
	Origin   string    `json:"origin"`
}

// DepartmentView — отдел.
type DepartmentView struct {
	ID      uuid.UUID  `json:"id"`
	Code    string     `json:"code"`
	Kind    string     `json:"kind"`
	Name    string     `json:"name"`
	StoreID *uuid.UUID `json:"store_id"`
	Origin  string     `json:"origin"`
}

// EmployeeView — сотрудник в справочнике и в списке «Сотрудники».
type EmployeeView struct {
	ID             uuid.UUID `json:"id"`
	Name           string    `json:"name"`
	Position       string    `json:"position"`
	DepartmentID   uuid.UUID `json:"department_id"`
	DepartmentName string    `json:"department_name"`
	HiredOn        Date      `json:"hired_on"`
	FiredOn        *Date     `json:"fired_on"`
	PayrollKopecks int64     `json:"payroll_kopecks"`
	Origin         string    `json:"origin"`
}

// DimensionsReport — GET /v1/dimensions: у клиента без разбивки списки пустые и has_split false.
type DimensionsReport struct {
	HasSplit bool `json:"has_split"`
	// Method — «allocated» (разбивка правилом, расходы и сотрудники есть) или «sales» (продажи баз: только выручка и валовая прибыль).
	Method      string           `json:"method"`
	Stores      []StoreView      `json:"stores"`
	Departments []DepartmentView `json:"departments"`
	Employees   []EmployeeView   `json:"employees"`
	// HasStaff — у бизнеса есть штат (есть сотрудники, зарплата в учёте или отметка в профиле): приложение показывает раздел «Сотрудники».
	// Не зависит от магазинов, поэтому заполнено и у клиента без разбивки.
	HasStaff bool `json:"has_staff"`
}

func storeStatus(closed *time.Time) string {
	if closed != nil {
		return "closed"
	}
	return "open"
}

func toDate(t time.Time) Date { return reports.NewDate(t) }

func toDatePtr(t *time.Time) *Date {
	if t == nil {
		return nil
	}
	d := toDate(*t)
	return &d
}

func storeViewOf(s models.Store) StoreView {
	return StoreView{ID: s.ID, Code: s.Code, Name: s.Name, Address: s.Address, AreaM2: s.AreaM2, OpenedOn: toDate(s.OpenedOn), ClosedOn: toDatePtr(s.ClosedOn),
		Status: storeStatus(s.ClosedOn), Origin: s.Origin}
}

func (s *Service) loadStores(ctx context.Context, clientID uuid.UUID) ([]models.Store, error) {
	var rows []models.Store
	// Вид бизнеса без магазинов (услуги, онлайн): разбивки для клиента нет, как у клиента без неё.
	if on, err := clientprofile.StoresEnabled(s.DB.WithContext(ctx), clientID); err != nil || !on {
		return rows, err
	}
	err := s.DB.WithContext(ctx).Where("client_id = ?", clientID).Order("code").Find(&rows).Error
	if err == nil {
		rows, err = s.withoutEmptySources(ctx, clientID, rows)
	}
	// S10 после S9: порядок по номеру, а не по строке
	sort.SliceStable(rows, func(i, j int) bool {
		return len(rows[i].Code) < len(rows[j].Code) || (len(rows[i].Code) == len(rows[j].Code) && rows[i].Code < rows[j].Code)
	})
	return rows, err
}

// Способ получения выручки магазинов: делит строки журнала правило (разбивка пилота и демо) или она взята из продаж баз магазинов.
const (
	MethodAllocated = "allocated"
	MethodSales     = "sales"
)

const originSales = "sales"

// salesMode — у клиента магазины источника (заведены командой, выручка из продаж баз): расходов, прибыли, отделов и сотрудников по ним в данных нет.
func salesMode(stores []models.Store) bool {
	for _, st := range stores {
		if st.Origin == models.OriginSource {
			return true
		}
	}
	return false
}

func methodOf(stores []models.Store) string {
	if salesMode(stores) {
		return MethodSales
	}
	return MethodAllocated
}

// withoutEmptySources убирает магазины источника, по которым не загружено ни одного дня продаж: магазин без данных не показывается (а не нулём).
func (s *Service) withoutEmptySources(ctx context.Context, clientID uuid.UUID, rows []models.Store) ([]models.Store, error) {
	if !salesMode(rows) {
		return rows, nil
	}
	var have []uuid.UUID
	if err := s.DB.WithContext(ctx).Raw(`SELECT DISTINCT store_id FROM sales_daily WHERE client_id = ?`, clientID).Scan(&have).Error; err != nil {
		return nil, err
	}
	has := make(map[uuid.UUID]bool, len(have))
	for _, id := range have {
		has[id] = true
	}
	// магазин, у которого загружены только смены связанной кассы, тоже показывается: выручка по кассе у него есть
	withRegister, err := s.registerStores(ctx, clientID)
	if err != nil {
		return nil, err
	}
	for id := range withRegister {
		has[id] = true
	}
	kept := rows[:0:0]
	for _, st := range rows {
		if st.Origin == models.OriginSource && !has[st.ID] {
			continue
		}
		kept = append(kept, st)
	}
	return kept, nil
}

// Dimensions — справочники клиента.
func (s *Service) Dimensions(ctx context.Context, clientID uuid.UUID) (DimensionsReport, error) {
	out := DimensionsReport{Method: MethodAllocated, Stores: []StoreView{}, Departments: []DepartmentView{}, Employees: []EmployeeView{}}
	staff, err := s.StaffOf(ctx, clientID)
	if err != nil {
		return out, err
	}
	out.HasStaff = staff.HasStaff
	stores, err := s.loadStores(ctx, clientID)
	if err != nil || len(stores) == 0 {
		return out, err
	}
	out.HasSplit = true
	out.Method = methodOf(stores)
	for _, st := range stores {
		out.Stores = append(out.Stores, storeViewOf(st))
	}
	var depts []models.Department
	if err := s.DB.WithContext(ctx).Where("client_id = ?", clientID).Order("code").Find(&depts).Error; err != nil {
		return out, err
	}
	names := map[uuid.UUID]string{}
	for _, d := range depts {
		names[d.ID] = d.Name
		out.Departments = append(out.Departments, DepartmentView{ID: d.ID, Code: d.Code, Kind: d.Kind, Name: d.Name, StoreID: d.StoreID, Origin: d.Origin})
	}
	var emps []models.Employee
	if err := s.DB.WithContext(ctx).Where("client_id = ?", clientID).Order("hired_on, id").Find(&emps).Error; err != nil {
		return out, err
	}
	for _, e := range emps {
		out.Employees = append(out.Employees, EmployeeView{ID: e.ID, Name: e.Name, Position: e.Position, DepartmentID: e.DepartmentID, DepartmentName: names[e.DepartmentID],
			HiredOn: toDate(e.HiredOn), FiredOn: toDatePtr(e.FiredOn), Origin: e.Origin})
	}
	return out, nil
}

// StoreRow — строка списка «Магазины» за период.
type StoreRow struct {
	StoreView
	RevenueKopecks  int64 `json:"revenue_kopecks"`
	ExpensesKopecks int64 `json:"expenses_kopecks"`
	ProfitKopecks   int64 `json:"profit_kopecks"`
	Employees       int   `json:"employees"`
	// Margin — валовая прибыль магазина за окно; null, если свёртки продаж с себестоимостью в окне нет.
	Margin *MarginView `json:"margin"`
	// DataUntil — последний день загруженных продаж магазина, если он раньше конца окна (данные кончаются раньше других); иначе null. Только при method = sales.
	DataUntil *Date `json:"data_until"`
	// Register — выручка магазина по кассе ОФД за окно (смены связанных касс); null, если смен в окне нет. Только при method = sales.
	Register *RegisterView `json:"register"`
}

// StoreMonth — выручка месяца по магазинам для столбцов.
type StoreMonth struct {
	Month   string           `json:"month"`
	ByStore []StoreMonthPart `json:"by_store"`
}

// StoreMonthPart — выручка одного магазина в месяце.
type StoreMonthPart struct {
	StoreID        uuid.UUID `json:"store_id"`
	RevenueKopecks int64     `json:"revenue_kopecks"`
	// RegisterKopecks — выручка магазина по кассе ОФД за месяц (ноль, если смен нет); месяц без товарных продаж остаётся в списке с нулевой выручкой по продажам.
	RegisterKopecks int64 `json:"register_kopecks"`
}

// Totals — итоги периода.
type Totals struct {
	RevenueKopecks  int64 `json:"revenue_kopecks"`
	ExpensesKopecks int64 `json:"expenses_kopecks"`
	ProfitKopecks   int64 `json:"profit_kopecks"`
}

// OverviewReport — GET /v1/stores/overview. Итоги компании равны настоящим: Σ выручки по магазинам = выручка периода, Σ расходов по магазинам и
// общим подразделениям (склад и офис) = расходы периода.
type OverviewReport struct {
	AsOf     *Date `json:"as_of"`
	HasSplit bool  `json:"has_split"`
	// Method — «allocated» или «sales» (см. DimensionsReport). При «sales» расходы, прибыль, общие расходы и сотрудники равны нулю и не показываются.
	Method  string       `json:"method"`
	Range   string       `json:"range"`
	Period  string       `json:"period"`
	Label   string       `json:"label"`
	From    *Date        `json:"from"`
	To      *Date        `json:"to"`
	Partial bool         `json:"partial"`
	Stores  []StoreRow   `json:"stores"`
	Months  []StoreMonth `json:"months"`
	// Shared — расходы склада и офиса: они не принадлежат ни одному магазину и не входят в прибыль магазинов.
	SharedExpensesKopecks int64  `json:"shared_expenses_kopecks"`
	Total                 Totals `json:"total"`
	// Filtered — выбран один магазин: список, столбцы и итог только по нему, склад и офис не показываются.
	Filtered bool `json:"filtered"`
	// Margin — валовая прибыль выбранного набора магазинов за окно (сумма строк Stores.Margin); null, если свёртки в окне нет ни у одного магазина.
	Margin *MarginView `json:"margin"`
	// Register — выручка по кассе ОФД у показанных магазинов; null, если ни у одного нет смен в окне.
	Register *RegisterTotals `json:"register"`
	Origin   string          `json:"origin"`
	Message  string          `json:"message,omitempty"`
}

const originTest = "test"

type moneyRow struct {
	StoreID uuid.UUID
	Amount  int64
}

// Overview — список магазинов с выручкой, расходами и прибылью за период, выручка по месяцам по магазинам.
// only — набор магазинов (пусто: все); набор, в который вошли все магазины клиента, то же, что «Все магазины».
func (s *Service) Overview(ctx context.Context, clientID uuid.UUID, rng, period string, only []uuid.UUID) (OverviewReport, error) {
	out := OverviewReport{Method: MethodAllocated, Stores: []StoreRow{}, Months: []StoreMonth{}, Origin: originTest}
	stores, err := s.loadStores(ctx, clientID)
	if err != nil {
		return out, err
	}
	sales := salesMode(stores)
	if sales {
		out.Method, out.Origin = MethodSales, originSales
	}
	w, ok, err := s.Reports.PeriodWindow(ctx, clientID, rng, period)
	if err != nil {
		return out, err
	}
	if len(stores) == 0 {
		out.Message = "Разбивки по магазинам нет"
		return out, nil
	}
	pick := map[uuid.UUID]bool{}
	if len(only) > 0 {
		mine := map[uuid.UUID]bool{}
		for _, st := range stores {
			mine[st.ID] = true
		}
		for _, id := range only {
			if !mine[id] {
				return out, ErrUnknownStore
			}
			pick[id] = true
		}
		if len(pick) == len(mine) {
			pick = map[uuid.UUID]bool{}
		}
	}
	out.HasSplit = true
	if !ok {
		out.Message = "Данных пока нет"
		return out, nil
	}
	out.AsOf, out.Range, out.Period, out.Label = datePtrOf(w.AsOf), rng, w.Key, w.Label
	out.From, out.To, out.Partial = datePtrOf(w.From), datePtrOf(w.To), w.Partial
	out.Filtered = len(pick) > 0

	var rev, exp []moneyRow
	if sales {
		if err := s.DB.WithContext(ctx).Raw(`SELECT store_id AS store_id, CAST(COALESCE(SUM(revenue_kopecks),0) AS bigint) AS amount FROM sales_daily
			WHERE client_id = ? AND day >= ? AND day <= ? GROUP BY store_id`, clientID, w.From, w.To).Scan(&rev).Error; err != nil {
			return out, err
		}
	} else {
		if err := s.DB.WithContext(ctx).Raw(`SELECT a.store_id AS store_id, CAST(COALESCE(SUM(a.amount_kopecks),0) AS bigint) AS amount FROM income_allocations a
		JOIN incomes i ON i.id = a.income_id WHERE a.client_id = ? AND i.date >= ? AND i.date <= ? GROUP BY a.store_id`, clientID, w.From, w.To).Scan(&rev).Error; err != nil {
			return out, err
		}
		if err := s.DB.WithContext(ctx).Raw(`SELECT a.store_id AS store_id, CAST(COALESCE(SUM(a.amount_kopecks),0) AS bigint) AS amount FROM expense_allocations a
		JOIN expenses x ON x.id = a.expense_id WHERE a.client_id = ? AND a.store_id IS NOT NULL AND x.date >= ? AND x.date <= ? GROUP BY a.store_id`, clientID, w.From, w.To).Scan(&exp).Error; err != nil {
			return out, err
		}
		if err := s.DB.WithContext(ctx).Raw(`SELECT CAST(COALESCE(SUM(a.amount_kopecks),0) AS bigint) FROM expense_allocations a
		JOIN expenses x ON x.id = a.expense_id WHERE a.client_id = ? AND a.store_id IS NULL AND x.date >= ? AND x.date <= ?`, clientID, w.From, w.To).Scan(&out.SharedExpensesKopecks).Error; err != nil {
			return out, err
		}
	}
	revBy, expBy := map[uuid.UUID]int64{}, map[uuid.UUID]int64{}
	for _, r := range rev {
		revBy[r.StoreID] = r.Amount
	}
	for _, r := range exp {
		expBy[r.StoreID] = r.Amount
	}
	staff := map[uuid.UUID]int{}
	until := map[uuid.UUID]time.Time{}
	regSum := map[uuid.UUID]registerSum{}
	regUntil := map[uuid.UUID]time.Time{}
	if sales {
		if until, err = s.salesUntil(ctx, clientID, w.To); err != nil {
			return out, err
		}
		if regSum, err = s.registerSums(ctx, clientID, w.From, w.To); err != nil {
			return out, err
		}
		if regUntil, err = s.registerUntil(ctx, clientID, w.To); err != nil {
			return out, err
		}
	} else if staff, err = s.activeStaff(ctx, clientID, w.To); err != nil {
		return out, err
	}
	for _, st := range stores {
		if len(pick) > 0 && !pick[st.ID] {
			continue
		}
		// магазин без выручки и расходов в окне (ещё не открыт или уже закрыт до окна) в списке периода не показывается; магазин источника, у которого
		// данные кончились до окна, а сам он работает, показывается с подписью «данные до …»
		_, hasRegister := regSum[st.ID]
		if revBy[st.ID] == 0 && expBy[st.ID] == 0 && !hasRegister && (!sales || !dataEndedBefore(st, until, w.From, w.To)) {
			continue
		}
		row := StoreRow{StoreView: storeViewOf(st), RevenueKopecks: revBy[st.ID], ExpensesKopecks: expBy[st.ID], ProfitKopecks: revBy[st.ID] - expBy[st.ID], Employees: staff[st.ID]}
		if sales {
			row.ProfitKopecks = 0 // прибыли магазина в данных нет: расходов по магазину нет, показывать её нельзя
			row.DataUntil = dataUntilOf(until, st.ID, w.To)
			_, hasSales := revBy[st.ID]
			if row.Register = registerViewOf(regSum, regUntil, st.ID, w.To, hasSales); row.Register != nil {
				if out.Register == nil {
					out.Register = &RegisterTotals{}
				}
				out.Register.CashKopecks += row.Register.CashKopecks
				out.Register.CardKopecks += row.Register.CardKopecks
				out.Register.TotalKopecks += row.Register.TotalKopecks
			}
		}
		out.Stores = append(out.Stores, row)
		out.Total.RevenueKopecks += row.RevenueKopecks
		out.Total.ExpensesKopecks += row.ExpensesKopecks
	}
	if len(pick) == 0 {
		out.Total.ExpensesKopecks += out.SharedExpensesKopecks
	} else {
		out.SharedExpensesKopecks = 0
	}
	if !sales {
		out.Total.ProfitKopecks = out.Total.RevenueKopecks - out.Total.ExpensesKopecks
	}
	if err := s.attachMargin(ctx, clientID, w.From, w.To, &out); err != nil {
		return out, err
	}

	// столбцы: месяцы окна (у месяца — двенадцать последних месяцев до него включительно)
	from := w.From
	if rng == "" || rng == reports.RangeMonth {
		from = time.Date(w.To.Year(), w.To.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, -11, 0)
	}
	var mrows []struct {
		Month   string
		StoreID uuid.UUID
		Amount  int64
	}
	monthsSQL := `SELECT to_char(i.date, 'YYYY-MM') AS month, a.store_id AS store_id, CAST(SUM(a.amount_kopecks) AS bigint) AS amount FROM income_allocations a
		JOIN incomes i ON i.id = a.income_id WHERE a.client_id = ? AND i.date >= ? AND i.date <= ? GROUP BY 1, 2 ORDER BY 1`
	if sales {
		monthsSQL = `SELECT to_char(day, 'YYYY-MM') AS month, store_id AS store_id, CAST(SUM(revenue_kopecks) AS bigint) AS amount FROM sales_daily
		WHERE client_id = ? AND day >= ? AND day <= ? GROUP BY 1, 2 ORDER BY 1`
	}
	if err := s.DB.WithContext(ctx).Raw(monthsSQL, clientID, from, w.To).Scan(&mrows).Error; err != nil {
		return out, err
	}
	index := map[string]int{}
	add := func(month string, part StoreMonthPart) {
		i, ok := index[month]
		if !ok {
			i = len(out.Months)
			index[month] = i
			out.Months = append(out.Months, StoreMonth{Month: month, ByStore: []StoreMonthPart{}})
		}
		out.Months[i].ByStore = append(out.Months[i].ByStore, part)
	}
	for _, m := range mrows {
		if len(pick) > 0 && !pick[m.StoreID] {
			continue
		}
		add(m.Month, StoreMonthPart{StoreID: m.StoreID, RevenueKopecks: m.Amount})
	}
	if sales {
		// выручка по кассе по месяцам: к месяцу с продажами добавляется её сумма, месяц без товарных продаж появляется с нулевой выручкой по продажам
		regMonths, err := s.registerMonths(ctx, clientID, from, w.To)
		if err != nil {
			return out, err
		}
		months := make([]string, 0, len(regMonths))
		for m := range regMonths {
			months = append(months, m)
		}
		sort.Strings(months)
		for _, month := range months {
			ids := make([]uuid.UUID, 0, len(regMonths[month]))
			for id := range regMonths[month] {
				ids = append(ids, id)
			}
			sort.Slice(ids, func(a, b int) bool { return ids[a].String() < ids[b].String() })
			for _, id := range ids {
				if len(pick) > 0 && !pick[id] {
					continue
				}
				kop := regMonths[month][id].Total
				if i, ok := index[month]; ok {
					set := false
					for k := range out.Months[i].ByStore {
						if out.Months[i].ByStore[k].StoreID == id {
							out.Months[i].ByStore[k].RegisterKopecks = kop
							set = true
						}
					}
					if set {
						continue
					}
				}
				add(month, StoreMonthPart{StoreID: id, RegisterKopecks: kop})
			}
		}
		sort.SliceStable(out.Months, func(a, b int) bool { return out.Months[a].Month < out.Months[b].Month })
	}
	return out, nil
}

// salesUntil — последний день загруженных продаж по магазинам на конец окна включительно.
func (s *Service) salesUntil(ctx context.Context, clientID uuid.UUID, to time.Time) (map[uuid.UUID]time.Time, error) {
	var rows []struct {
		StoreID uuid.UUID
		Last    time.Time
	}
	if err := s.DB.WithContext(ctx).Raw(`SELECT store_id AS store_id, MAX(day) AS last FROM sales_daily WHERE client_id = ? AND day <= ? GROUP BY store_id`,
		clientID, to).Scan(&rows).Error; err != nil {
		return nil, err
	}
	out := make(map[uuid.UUID]time.Time, len(rows))
	for _, r := range rows {
		out[r.StoreID] = r.Last
	}
	return out, nil
}

// dataUntilOf — последний день продаж магазина, если он раньше конца окна; иначе nil (данные доходят до конца окна или их нет).
func dataUntilOf(until map[uuid.UUID]time.Time, id uuid.UUID, to time.Time) *Date {
	last, ok := until[id]
	if !ok || !last.Before(to) {
		return nil
	}
	return datePtrOf(last)
}

// dataEndedBefore — у работающего в окне магазина данные кончились до начала окна: строка нужна, чтобы показать «данные до …», а не скрыть магазин.
func dataEndedBefore(st models.Store, until map[uuid.UUID]time.Time, from, to time.Time) bool {
	last, ok := until[st.ID]
	if !ok || !last.Before(from) || st.OpenedOn.After(to) {
		return false
	}
	return st.ClosedOn == nil || !st.ClosedOn.Before(from)
}

// activeStaff — число сотрудников магазинов на дату (в отделах магазинов).
func (s *Service) activeStaff(ctx context.Context, clientID uuid.UUID, on time.Time) (map[uuid.UUID]int, error) {
	var rows []struct {
		StoreID uuid.UUID
		N       int
	}
	err := s.DB.WithContext(ctx).Raw(`SELECT d.store_id AS store_id, COUNT(*) AS n FROM employees e JOIN departments d ON d.id = e.department_id
		WHERE e.client_id = ? AND d.store_id IS NOT NULL AND e.hired_on <= ? AND (e.fired_on IS NULL OR e.fired_on >= ?) GROUP BY d.store_id`, clientID, on, on).Scan(&rows).Error
	out := map[uuid.UUID]int{}
	for _, r := range rows {
		out[r.StoreID] = r.N
	}
	return out, err
}

func datePtrOf(t time.Time) *Date {
	d := toDate(t)
	return &d
}

// CategoryLine — расход магазина по статье.
type CategoryLine struct {
	Category        string `json:"category"`
	AmountKopecks   int64  `json:"amount_kopecks"`
	ShareBasisPoint int    `json:"share_bps"`
}

// Compare — сравнение магазина со средним по магазинам, работавшим в периоде (выручка на метр и на сотрудника).
type Compare struct {
	RevenuePerM2Kopecks       int64 `json:"revenue_per_m2_kopecks"`
	AvgRevenuePerM2Kopecks    int64 `json:"avg_revenue_per_m2_kopecks"`
	RevenuePerEmployee        int64 `json:"revenue_per_employee_kopecks"`
	AvgRevenuePerEmployee     int64 `json:"avg_revenue_per_employee_kopecks"`
	StoresInAverage           int   `json:"stores_in_average"`
	HasRevenuePerEmployeeData bool  `json:"has_revenue_per_employee"`
}

// StoreReport — GET /v1/stores/store: карточка магазина.
type StoreReport struct {
	AsOf *Date `json:"as_of"`
	// Method и DataUntil — как у OverviewReport и StoreRow.
	Method          string    `json:"method"`
	DataUntil       *Date     `json:"data_until"`
	Store           StoreView `json:"store"`
	Range           string    `json:"range"`
	Period          string    `json:"period"`
	Label           string    `json:"label"`
	From            *Date     `json:"from"`
	To              *Date     `json:"to"`
	Partial         bool      `json:"partial"`
	RevenueKopecks  int64     `json:"revenue_kopecks"`
	ExpensesKopecks int64     `json:"expenses_kopecks"`
	ProfitKopecks   int64     `json:"profit_kopecks"`
	Employees       int       `json:"employees"`
	// Margin — валовая прибыль магазина за окно, MarginMonths — по месяцам окна; null и пустой список, если свёртки продаж с себестоимостью нет.
	Margin       *MarginView   `json:"margin"`
	MarginMonths []MarginMonth `json:"margin_months"`
	// Register — выручка магазина по кассе ОФД за окно, RegisterMonths — по месяцам окна (месяц без товарных продаж помечен); null и пустой список, если смен в окне нет.
	Register       *RegisterView   `json:"register"`
	RegisterMonths []RegisterMonth `json:"register_months"`
	Categories     []CategoryLine  `json:"categories"`
	Compare        Compare         `json:"compare"`
	Origin         string          `json:"origin"`
	Message        string          `json:"message,omitempty"`
}

// Store — карточка магазина за период; категории те же эффективные, что на экране «Расходы» (с решениями пользователя).
func (s *Service) Store(ctx context.Context, clientID, storeID uuid.UUID, rng, period string) (StoreReport, error) {
	out := StoreReport{Method: MethodAllocated, Categories: []CategoryLine{}, MarginMonths: []MarginMonth{}, RegisterMonths: []RegisterMonth{}, Origin: originTest}
	all, err := s.loadStores(ctx, clientID)
	if err != nil {
		return out, err
	}
	var st models.Store
	found := false
	for _, c := range all {
		if c.ID == storeID {
			st, found = c, true
		}
	}
	if !found {
		return out, ErrUnknownStore
	}
	sales := salesMode(all)
	if sales {
		out.Method, out.Origin = MethodSales, originSales
	}
	out.Store = storeViewOf(st)
	ov, err := s.Overview(ctx, clientID, rng, period, nil)
	if err != nil {
		return out, err
	}
	if ov.AsOf == nil {
		out.Message = ov.Message
		return out, nil
	}
	out.AsOf, out.Range, out.Period, out.Label, out.From, out.To, out.Partial = ov.AsOf, ov.Range, ov.Period, ov.Label, ov.From, ov.To, ov.Partial
	totalsFor := func(id uuid.UUID) (StoreRow, bool) {
		for _, r := range ov.Stores {
			if r.ID == id {
				return r, true
			}
		}
		return StoreRow{}, false
	}
	if row, ok := totalsFor(storeID); ok {
		out.RevenueKopecks, out.ExpensesKopecks, out.ProfitKopecks, out.Employees = row.RevenueKopecks, row.ExpensesKopecks, row.ProfitKopecks, row.Employees
		out.Margin, out.DataUntil, out.Register = row.Margin, row.DataUntil, row.Register
	}
	from, to := ov.From.Time(), ov.To.Time()
	if sales {
		monthsFrom := from
		if rng == "" || rng == reports.RangeMonth {
			monthsFrom = time.Date(to.Year(), to.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, -11, 0)
		}
		if out.RegisterMonths, err = s.registerMonthsOf(ctx, clientID, storeID, monthsFrom, to); err != nil {
			return out, err
		}
	}
	if out.Margin != nil {
		monthsFrom := from
		if rng == "" || rng == reports.RangeMonth {
			monthsFrom = time.Date(to.Year(), to.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, -11, 0)
		}
		if out.MarginMonths, err = s.marginMonths(ctx, clientID, storeID, monthsFrom, to); err != nil {
			return out, err
		}
	}
	if sales {
		return out, nil // расходов по магазину в данных нет: статей и сравнения на метр и сотрудника нет
	}
	var lines []struct {
		Category string
		Amount   int64
	}
	if err := s.DB.WithContext(ctx).Raw(`SELECT x.category AS category, CAST(SUM(a.amount_kopecks) AS bigint) AS amount FROM expense_allocations a
		JOIN `+reports.EffectiveExpensesSQL+` x ON x.id = a.expense_id WHERE a.store_id = ? AND x.date >= ? AND x.date <= ? GROUP BY x.category HAVING SUM(a.amount_kopecks) <> 0
		ORDER BY amount DESC, category`, clientID, storeID, from, to).Scan(&lines).Error; err != nil {
		return out, err
	}
	var total int64
	for _, l := range lines {
		total += l.Amount
	}
	for _, l := range lines {
		bps := 0
		if total > 0 && l.Amount > 0 {
			bps = int((l.Amount*10000 + total/2) / total)
		}
		out.Categories = append(out.Categories, CategoryLine{Category: l.Category, AmountKopecks: l.Amount, ShareBasisPoint: bps})
	}
	// сравнение: среднее по магазинам, у которых в окне была выручка
	var sumM2, sumEmp, countM2, countEmp int64
	for _, r := range ov.Stores {
		if r.RevenueKopecks <= 0 || r.AreaM2 <= 0 {
			continue
		}
		sumM2 += r.RevenueKopecks / int64(r.AreaM2)
		countM2++
		if r.Employees > 0 {
			sumEmp += r.RevenueKopecks / int64(r.Employees)
			countEmp++
		}
	}
	if countM2 > 0 {
		out.Compare.AvgRevenuePerM2Kopecks = sumM2 / countM2
		out.Compare.StoresInAverage = int(countM2)
	}
	if countEmp > 0 {
		out.Compare.AvgRevenuePerEmployee = sumEmp / countEmp
	}
	if st.AreaM2 > 0 {
		out.Compare.RevenuePerM2Kopecks = out.RevenueKopecks / int64(st.AreaM2)
	}
	if out.Employees > 0 {
		out.Compare.RevenuePerEmployee = out.RevenueKopecks / int64(out.Employees)
		out.Compare.HasRevenuePerEmployeeData = true
	}
	return out, nil
}

// DepartmentGroup — отдел в списке «Сотрудники»: число людей и ФОТ за месяц.
type DepartmentGroup struct {
	DepartmentID   uuid.UUID `json:"department_id"`
	Name           string    `json:"name"`
	Kind           string    `json:"kind"`
	Count          int       `json:"count"`
	PayrollKopecks int64     `json:"payroll_kopecks"`
}

// EmployeesReport — GET /v1/stores/employees.
type EmployeesReport struct {
	AsOf           *Date             `json:"as_of"`
	HasSplit       bool              `json:"has_split"`
	Period         string            `json:"period"`
	Label          string            `json:"label"`
	Sort           string            `json:"sort"`
	PayrollKopecks int64             `json:"payroll_kopecks"`
	Departments    []DepartmentGroup `json:"departments"`
	Employees      []EmployeeView    `json:"employees"`
	Origin         string            `json:"origin"`
	Message        string            `json:"message,omitempty"`
	// Placeholder — заглушка, когда данных по сотрудникам нет вообще (не путать с «в этом месяце никого» и с ошибкой загрузки, это отдельные случаи).
	Placeholder *Placeholder `json:"placeholder,omitempty"`
}

// Сортировки списка сотрудников.
const (
	SortName    = "name"
	SortPayroll = "payroll"
	SortPos     = "position"
)

var positionOrder = map[string]int{"директор": 0, "заведующий": 1, "бухгалтер": 2, "товаровед": 3, "старший продавец": 4, "продавец-кассир": 5, "водитель": 6, "грузчик": 7}

// Employees — сотрудники, работавшие в месяце, с ФОТ месяца. Поиск по части имени или должности без учёта регистра, фильтр по отделу, сортировка из
// закрытого списка. ФИО выдуманные и в чат, журналы и запросы к модели не попадают.
func (s *Service) Employees(ctx context.Context, clientID uuid.UUID, q string, dept *uuid.UUID, sortBy, period string) (EmployeesReport, error) {
	if sortBy == "" {
		sortBy = SortName
	}
	if sortBy != SortName && sortBy != SortPayroll && sortBy != SortPos {
		return EmployeesReport{}, ErrInvalidSort
	}
	out := EmployeesReport{Sort: sortBy, Departments: []DepartmentGroup{}, Employees: []EmployeeView{}, Origin: originTest}
	staff, err := s.StaffOf(ctx, clientID)
	if err != nil {
		return out, err
	}
	if !staff.HasEmployees {
		out.Placeholder = noEmployeesPlaceholder(staff.Trading)
		return out, nil
	}
	dim, err := s.Dimensions(ctx, clientID)
	if err != nil {
		return out, err
	}
	if !dim.HasSplit || dim.Method == MethodSales {
		out.Message = "Разбивки по сотрудникам нет"
		return out, nil
	}
	out.HasSplit = true
	w, ok, err := s.Reports.PeriodWindow(ctx, clientID, reports.RangeMonth, period)
	if err != nil {
		return out, err
	}
	if !ok {
		out.Message = "Данных пока нет"
		return out, nil
	}
	out.AsOf, out.Period, out.Label = datePtrOf(w.AsOf), w.Key, w.Label
	known := map[uuid.UUID]DepartmentView{}
	for _, d := range dim.Departments {
		known[d.ID] = d
	}
	if dept != nil {
		if _, ok := known[*dept]; !ok {
			return out, ErrUnknownDept
		}
	}
	monthFrom := time.Date(w.From.Year(), w.From.Month(), 1, 0, 0, 0, 0, time.UTC)
	monthTo := monthFrom.AddDate(0, 1, -1)
	var pay []struct {
		EmployeeID uuid.UUID
		Amount     int64
	}
	if err := s.DB.WithContext(ctx).Raw(`SELECT a.employee_id AS employee_id, CAST(SUM(a.amount_kopecks) AS bigint) AS amount FROM expense_allocations a
		JOIN expenses x ON x.id = a.expense_id WHERE a.client_id = ? AND a.employee_id IS NOT NULL AND x.date >= ? AND x.date <= ? GROUP BY a.employee_id`, clientID, monthFrom, monthTo).Scan(&pay).Error; err != nil {
		return out, err
	}
	payroll := map[uuid.UUID]int64{}
	for _, p := range pay {
		payroll[p.EmployeeID] = p.Amount
	}
	needle := strings.ToLower(strings.TrimSpace(q))
	groups := map[uuid.UUID]*DepartmentGroup{}
	for _, e := range dim.Employees {
		worked := !e.HiredOn.Time().After(monthTo) && (e.FiredOn == nil || !e.FiredOn.Time().Before(monthFrom))
		if !worked || (dept != nil && e.DepartmentID != *dept) {
			continue
		}
		if needle != "" && !strings.Contains(strings.ToLower(e.Name), needle) && !strings.Contains(strings.ToLower(e.Position), needle) {
			continue
		}
		e.PayrollKopecks = payroll[e.ID]
		out.Employees = append(out.Employees, e)
		out.PayrollKopecks += e.PayrollKopecks
		g := groups[e.DepartmentID]
		if g == nil {
			d := known[e.DepartmentID]
			g = &DepartmentGroup{DepartmentID: d.ID, Name: d.Name, Kind: d.Kind}
			groups[e.DepartmentID] = g
		}
		g.Count++
		g.PayrollKopecks += e.PayrollKopecks
	}
	switch sortBy {
	case SortPayroll:
		sort.SliceStable(out.Employees, func(i, j int) bool {
			if out.Employees[i].PayrollKopecks != out.Employees[j].PayrollKopecks {
				return out.Employees[i].PayrollKopecks > out.Employees[j].PayrollKopecks
			}
			return out.Employees[i].Name < out.Employees[j].Name
		})
	case SortPos:
		sort.SliceStable(out.Employees, func(i, j int) bool {
			a, b := positionOrder[out.Employees[i].Position], positionOrder[out.Employees[j].Position]
			if a != b {
				return a < b
			}
			return out.Employees[i].Name < out.Employees[j].Name
		})
	default:
		sort.SliceStable(out.Employees, func(i, j int) bool { return out.Employees[i].Name < out.Employees[j].Name })
	}
	for _, d := range dim.Departments {
		if g := groups[d.ID]; g != nil {
			out.Departments = append(out.Departments, *g)
		}
	}
	return out, nil
}
