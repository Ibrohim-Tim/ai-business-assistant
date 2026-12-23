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
	HasSplit    bool             `json:"has_split"`
	Stores      []StoreView      `json:"stores"`
	Departments []DepartmentView `json:"departments"`
	Employees   []EmployeeView   `json:"employees"`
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
	// S10 после S9: порядок по номеру, а не по строке
	sort.SliceStable(rows, func(i, j int) bool {
		return len(rows[i].Code) < len(rows[j].Code) || (len(rows[i].Code) == len(rows[j].Code) && rows[i].Code < rows[j].Code)
	})
	return rows, err
}

// Dimensions — справочники клиента.
func (s *Service) Dimensions(ctx context.Context, clientID uuid.UUID) (DimensionsReport, error) {
	out := DimensionsReport{Stores: []StoreView{}, Departments: []DepartmentView{}, Employees: []EmployeeView{}}
	stores, err := s.loadStores(ctx, clientID)
	if err != nil || len(stores) == 0 {
		return out, err
	}
	out.HasSplit = true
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
	AsOf     *Date        `json:"as_of"`
	HasSplit bool         `json:"has_split"`
	Range    string       `json:"range"`
	Period   string       `json:"period"`
	Label    string       `json:"label"`
	From     *Date        `json:"from"`
	To       *Date        `json:"to"`
	Partial  bool         `json:"partial"`
	Stores   []StoreRow   `json:"stores"`
	Months   []StoreMonth `json:"months"`
	// Shared — расходы склада и офиса: они не принадлежат ни одному магазину и не входят в прибыль магазинов.
	SharedExpensesKopecks int64  `json:"shared_expenses_kopecks"`
	Total                 Totals `json:"total"`
	// Filtered — выбран один магазин: список, столбцы и итог только по нему, склад и офис не показываются.
	Filtered bool `json:"filtered"`
	// Margin — валовая прибыль выбранного набора магазинов за окно (сумма строк Stores.Margin); null, если свёртки в окне нет ни у одного магазина.
	Margin  *MarginView `json:"margin"`
	Origin  string      `json:"origin"`
	Message string      `json:"message,omitempty"`
}

const originTest = "test"

type moneyRow struct {
	StoreID uuid.UUID
	Amount  int64
}

// Overview — список магазинов с выручкой, расходами и прибылью за период, выручка по месяцам по магазинам.
// only — набор магазинов (пусто: все); набор, в который вошли все магазины клиента, то же, что «Все магазины».
func (s *Service) Overview(ctx context.Context, clientID uuid.UUID, rng, period string, only []uuid.UUID) (OverviewReport, error) {
	out := OverviewReport{Stores: []StoreRow{}, Months: []StoreMonth{}, Origin: originTest}
	stores, err := s.loadStores(ctx, clientID)
	if err != nil {
		return out, err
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
	revBy, expBy := map[uuid.UUID]int64{}, map[uuid.UUID]int64{}
	for _, r := range rev {
		revBy[r.StoreID] = r.Amount
	}
	for _, r := range exp {
		expBy[r.StoreID] = r.Amount
	}
	staff, err := s.activeStaff(ctx, clientID, w.To)
	if err != nil {
		return out, err
	}
	for _, st := range stores {
		if len(pick) > 0 && !pick[st.ID] {
			continue
		}
		// магазин без выручки и расходов в окне (ещё не открыт или уже закрыт до окна) в списке периода не показывается
		if revBy[st.ID] == 0 && expBy[st.ID] == 0 {
			continue
		}
		row := StoreRow{StoreView: storeViewOf(st), RevenueKopecks: revBy[st.ID], ExpensesKopecks: expBy[st.ID], ProfitKopecks: revBy[st.ID] - expBy[st.ID], Employees: staff[st.ID]}
		out.Stores = append(out.Stores, row)
		out.Total.RevenueKopecks += row.RevenueKopecks
		out.Total.ExpensesKopecks += row.ExpensesKopecks
	}
	if len(pick) == 0 {
		out.Total.ExpensesKopecks += out.SharedExpensesKopecks
	} else {
		out.SharedExpensesKopecks = 0
	}
	out.Total.ProfitKopecks = out.Total.RevenueKopecks - out.Total.ExpensesKopecks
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
	if err := s.DB.WithContext(ctx).Raw(`SELECT to_char(i.date, 'YYYY-MM') AS month, a.store_id AS store_id, CAST(SUM(a.amount_kopecks) AS bigint) AS amount FROM income_allocations a
		JOIN incomes i ON i.id = a.income_id WHERE a.client_id = ? AND i.date >= ? AND i.date <= ? GROUP BY 1, 2 ORDER BY 1`, clientID, from, w.To).Scan(&mrows).Error; err != nil {
		return out, err
	}
	index := map[string]int{}
	for _, m := range mrows {
		if len(pick) > 0 && !pick[m.StoreID] {
			continue
		}
		i, ok := index[m.Month]
		if !ok {
			i = len(out.Months)
			index[m.Month] = i
			out.Months = append(out.Months, StoreMonth{Month: m.Month, ByStore: []StoreMonthPart{}})
		}
		out.Months[i].ByStore = append(out.Months[i].ByStore, StoreMonthPart{StoreID: m.StoreID, RevenueKopecks: m.Amount})
	}
	return out, nil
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
	AsOf            *Date     `json:"as_of"`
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
	Margin       *MarginView    `json:"margin"`
	MarginMonths []MarginMonth  `json:"margin_months"`
	Categories   []CategoryLine `json:"categories"`
	Compare      Compare        `json:"compare"`
	Origin       string         `json:"origin"`
	Message      string         `json:"message,omitempty"`
}

// Store — карточка магазина за период; категории те же эффективные, что на экране «Расходы» (с решениями пользователя).
func (s *Service) Store(ctx context.Context, clientID, storeID uuid.UUID, rng, period string) (StoreReport, error) {
	out := StoreReport{Categories: []CategoryLine{}, MarginMonths: []MarginMonth{}, Origin: originTest}
	if on, err := clientprofile.StoresEnabled(s.DB.WithContext(ctx), clientID); err != nil {
		return out, err
	} else if !on {
		return out, ErrUnknownStore
	}
	var st models.Store
	if err := s.DB.WithContext(ctx).Where("client_id = ? AND id = ?", clientID, storeID).First(&st).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return out, ErrUnknownStore
		}
		return out, err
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
		out.Margin = row.Margin
	}
	from, to := ov.From.Time(), ov.To.Time()
	if out.Margin != nil {
		monthsFrom := from
		if rng == "" || rng == reports.RangeMonth {
			monthsFrom = time.Date(to.Year(), to.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, -11, 0)
		}
		if out.MarginMonths, err = s.marginMonths(ctx, clientID, storeID, monthsFrom, to); err != nil {
			return out, err
		}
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
	dim, err := s.Dimensions(ctx, clientID)
	if err != nil {
		return out, err
	}
	if !dim.HasSplit {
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
