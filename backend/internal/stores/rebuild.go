// Package stores keeps the test split of a client's totals by store, department and employee in the database (docs/design/stores.md):
// it rebuilds the split from the client's rows in the same transaction as the load and reads it back for the screens.
package stores

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"sort"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/dimensions"
	"assistant-backend/internal/models"
)

// fileConfig is stores.json outside the repository (rights 600): the seed and the numbers read from the client's own totals.
type fileConfig struct {
	Seed         uint64   `json:"seed"`
	MinStores    int      `json:"min_stores"`
	Thresholds   [3]int64 `json:"thresholds_kopecks"`
	AvgSalaryKop int64    `json:"avg_salary_kopecks"`
}

// LoadConfig reads stores.json; ok is false when the file does not exist.
func LoadConfig(path string) (cfg dimensions.Config, ok bool, err error) {
	raw, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return cfg, false, nil
	}
	if err != nil {
		return cfg, false, err
	}
	var f fileConfig
	if err := json.Unmarshal(raw, &f); err != nil {
		return cfg, false, fmt.Errorf("stores.json: %w", err)
	}
	return dimensions.Config{Seed: f.Seed, MinStores: f.MinStores, Thresholds: f.Thresholds, AvgSalary: f.AvgSalaryKop}, true, nil
}

// SaveConfig writes stores.json with rights 600.
func SaveConfig(path string, cfg dimensions.Config) error {
	raw, err := json.MarshalIndent(fileConfig{Seed: cfg.Seed, MinStores: cfg.MinStores, Thresholds: cfg.Thresholds, AvgSalaryKop: cfg.AvgSalary}, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, append(raw, '\n'), 0o600)
}

// DeriveConfig takes thresholds from the 25th, 60th and 80th percentiles of the client's monthly revenue (so the number of stores follows
// the revenue curve from two to four, the last two never close) and the typical pay from the median monthly payroll divided by twenty people.
func DeriveConfig(seed uint64, incomes []dimensions.IncomeRow, expenses []dimensions.ExpenseRow) dimensions.Config {
	rev, pay := map[string]int64{}, map[string]int64{}
	for _, r := range incomes {
		rev[r.Date.Format("2006-01")] += r.Amount
	}
	for _, r := range expenses {
		if r.Category == "Зарплата" {
			pay[r.Date.Format("2006-01")] += r.Amount
		}
	}
	quant := func(m map[string]int64, q float64) int64 {
		var v []int64
		for _, x := range m {
			v = append(v, x)
		}
		if len(v) == 0 {
			return 0
		}
		sort.Slice(v, func(i, j int) bool { return v[i] < v[j] })
		return v[int(float64(len(v)-1)*q)]
	}
	cfg := dimensions.Config{Seed: seed, MinStores: 2}
	cfg.Thresholds = [3]int64{quant(rev, 0.25), quant(rev, 0.6), quant(rev, 0.8)}
	cfg.AvgSalary = max(quant(pay, 0.5)/20, 3_000_000)
	return cfg
}

// Rows reads the rows the split is built from.
func Rows(tx *gorm.DB, clientID uuid.UUID) ([]dimensions.IncomeRow, []dimensions.ExpenseRow, map[string]uuid.UUID, map[string]uuid.UUID, error) {
	var incomes []models.Income
	if err := tx.Where("client_id = ?", clientID).Order("date, id").Find(&incomes).Error; err != nil {
		return nil, nil, nil, nil, err
	}
	var expenses []models.Expense
	if err := tx.Where("client_id = ?", clientID).Order("date, id").Find(&expenses).Error; err != nil {
		return nil, nil, nil, nil, err
	}
	inc, exp := make([]dimensions.IncomeRow, 0, len(incomes)), make([]dimensions.ExpenseRow, 0, len(expenses))
	incID, expID := map[string]uuid.UUID{}, map[string]uuid.UUID{}
	for _, r := range incomes {
		k := r.ID.String()
		inc = append(inc, dimensions.IncomeRow{Key: k, Date: day(r.Date), Amount: r.AmountKopecks})
		incID[k] = r.ID
	}
	for _, r := range expenses {
		k := r.ID.String()
		exp = append(exp, dimensions.ExpenseRow{Key: k, Date: day(r.Date), Category: r.Category, Amount: r.AmountKopecks})
		expID[k] = r.ID
	}
	return inc, exp, incID, expID, nil
}

func day(t time.Time) time.Time { return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC) }

// allocate — движок разбивки; переменная нужна тесту, который подставляет ломаный результат и проверяет откат.
var allocate = dimensions.Allocate

// Rebuild replaces the client's split with a new one made from its current rows. It runs in the transaction of the load: the
// invariants are checked before the write, a failed check returns the error and the load is rolled back.
func Rebuild(tx *gorm.DB, clientID uuid.UUID, cfg dimensions.Config) (dimensions.Result, error) {
	inc, exp, incID, expID, err := Rows(tx, clientID)
	if err != nil {
		return dimensions.Result{}, err
	}
	res, err := allocate(cfg, inc, exp)
	if err != nil {
		return res, err
	}
	if err := dimensions.Check(res, inc, exp); err != nil {
		return res, fmt.Errorf("разбивка по магазинам: %w", err)
	}
	for _, m := range []any{&models.IncomeAllocation{}, &models.ExpenseAllocation{}, &models.Employee{}, &models.Department{}, &models.Store{}} {
		if err := tx.Where("client_id = ?", clientID).Delete(m).Error; err != nil {
			return res, err
		}
	}
	storeID := map[string]uuid.UUID{}
	for _, s := range res.Stores {
		row := models.Store{ClientID: clientID, Code: s.Code, Name: s.Name, Address: s.Address, AreaM2: s.Area, OpenedOn: s.OpenedOn, ClosedOn: s.ClosedOn, Origin: models.OriginInvented}
		if err := tx.Create(&row).Error; err != nil {
			return res, err
		}
		storeID[s.Code] = row.ID
	}
	deptID := map[string]uuid.UUID{}
	for _, d := range res.Departments {
		row := models.Department{ClientID: clientID, Code: d.Code, Kind: d.Kind, Name: d.Name, Origin: models.OriginInvented}
		if d.StoreCode != "" {
			id := storeID[d.StoreCode]
			row.StoreID = &id
		}
		if err := tx.Create(&row).Error; err != nil {
			return res, err
		}
		deptID[d.Code] = row.ID
	}
	empID := make([]uuid.UUID, len(res.Employees))
	for i, e := range res.Employees {
		row := models.Employee{ClientID: clientID, Name: e.Name, Position: e.Position, DepartmentID: deptID[e.DeptCode], HiredOn: e.HiredOn, FiredOn: e.FiredOn, Origin: models.OriginInvented}
		if err := tx.Create(&row).Error; err != nil {
			return res, err
		}
		empID[i] = row.ID
	}
	incomeRows := make([]models.IncomeAllocation, 0, len(res.IncomeShares))
	for _, s := range res.IncomeShares {
		incomeRows = append(incomeRows, models.IncomeAllocation{ClientID: clientID, IncomeID: incID[s.Key], StoreID: storeID[s.Store], AmountKopecks: s.Amount, Origin: models.OriginAllocated})
	}
	if len(incomeRows) > 0 {
		if err := tx.CreateInBatches(incomeRows, 500).Error; err != nil {
			return res, err
		}
	}
	expenseRows := make([]models.ExpenseAllocation, 0, len(res.ExpenseShares))
	for _, s := range res.ExpenseShares {
		row := models.ExpenseAllocation{ClientID: clientID, ExpenseID: expID[s.Key], DepartmentID: deptID[s.Dept], AmountKopecks: s.Amount, Origin: models.OriginAllocated}
		if s.Store != "" {
			id := storeID[s.Store]
			row.StoreID = &id
		}
		if s.Employee >= 0 {
			id := empID[s.Employee]
			row.EmployeeID = &id
		}
		expenseRows = append(expenseRows, row)
	}
	if len(expenseRows) > 0 {
		if err := tx.CreateInBatches(expenseRows, 500).Error; err != nil {
			return res, err
		}
	}
	return res, nil
}
