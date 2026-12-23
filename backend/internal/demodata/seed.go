package demodata

import (
	"errors"
	"fmt"
	"net"
	"strings"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
)

const batchSize = 500

// ErrDataExists — у демо-клиента уже есть данные, а --reset не указан.
// Seed в этом случае ничего не меняет.
var ErrDataExists = errors.New("у демо-клиента уже есть данные")

// ErrNotDemoClient — клиент с именем демо помечен настоящим (kind real): посев демо его не трогает.
var ErrNotDemoClient = errors.New("клиент с таким именем помечен как настоящий: посев демо его не меняет")

// Counts — количество строк демо-клиента по восьми таблицам.
type Counts struct {
	BalanceSnapshots int
	Incomes          int
	Expenses         int
	Receivables      int
	Payables         int
	Deadlines        int
	Withdrawals      int
	TaxProfiles      int
}

func (c Counts) Total() int {
	return c.BalanceSnapshots + c.Incomes + c.Expenses + c.Receivables + c.Payables + c.Deadlines + c.Withdrawals + c.TaxProfiles
}

func (c Counts) String() string {
	return fmt.Sprintf("balance_snapshots=%d incomes=%d expenses=%d receivables=%d payables=%d deadlines=%d cash_withdrawals=%d tax_profiles=%d",
		c.BalanceSnapshots, c.Incomes, c.Expenses, c.Receivables, c.Payables, c.Deadlines, c.Withdrawals, c.TaxProfiles)
}

// CountsOf — размеры датасета.
func CountsOf(ds Dataset) Counts {
	return Counts{
		BalanceSnapshots: len(ds.Balances),
		Incomes:          len(ds.Incomes),
		Expenses:         len(ds.Expenses),
		Receivables:      len(ds.Receivables),
		Payables:         len(ds.Payables),
		Deadlines:        len(ds.Deadlines),
		Withdrawals:      len(ds.Withdrawals),
		TaxProfiles:      len(ds.TaxProfiles),
	}
}

// Seed записывает датасет демо-клиента одной транзакцией: любая ошибка
// откатывает всё, включая создание самого клиента.
//
// Если у клиента уже есть данные, а reset == false, возвращает
// ErrDataExists и текущие счётчики — ничего не перезаписывается молча.
// С reset == true удаляются только строки этого клиента в восьми таблицах
// данных (activation_codes и auth_tokens не трогаются — выданные коды и токены
// продолжают работать), затем датасет записывается заново.
func Seed(db *gorm.DB, ds Dataset, reset bool) (Counts, error) {
	return SeedAs(db, ClientName, ClientIndustry, ds, reset)
}

// SeedAs — то же для клиента с другим именем (второй демо-клиент): клиент ищется по имени и создаётся с видом «демо».
func SeedAs(db *gorm.DB, name, industry string, ds Dataset, reset bool) (Counts, error) {
	var result Counts

	err := db.Transaction(func(tx *gorm.DB) error {
		client, err := findOrCreateClient(tx, name, industry)
		if err != nil {
			return err
		}

		existing, err := countRows(tx, client.ID)
		if err != nil {
			return err
		}
		if existing.Total() > 0 {
			if !reset {
				result = existing
				return ErrDataExists
			}
			if err := deleteRows(tx, client.ID); err != nil {
				return err
			}
		}

		if err := insertAll(tx, client.ID, ds); err != nil {
			return err
		}

		got, err := countRows(tx, client.ID)
		if err != nil {
			return err
		}
		if want := CountsOf(ds); got != want {
			return fmt.Errorf("после записи счётчики не сходятся: в базе %s, ожидалось %s", got, want)
		}
		result = got
		return nil
	})
	return result, err
}

// findOrCreateClient ищет клиента по уникальному имени. Find + Limit вместо
// First: "не найден" — штатный исход, а не ошибка, и в транзакции Postgres
// не нужно различать ErrRecordNotFound.
func findOrCreateClient(tx *gorm.DB, name, industry string) (models.Client, error) {
	var found []models.Client
	if err := tx.Where("name = ?", name).Limit(1).Find(&found).Error; err != nil {
		return models.Client{}, err
	}
	if len(found) == 1 {
		if found[0].Kind == models.ClientKindReal {
			return models.Client{}, ErrNotDemoClient
		}
		return found[0], nil
	}

	client := models.Client{Name: name, Industry: industry, Kind: models.ClientKindDemo}
	if err := tx.Create(&client).Error; err != nil {
		return models.Client{}, err
	}
	return client, nil
}

// dataTables — восемь таблиц данных демо-клиента (без clients, activation_codes,
// auth_tokens).
func dataTables(c *Counts) []struct {
	model any
	n     *int
} {
	return []struct {
		model any
		n     *int
	}{
		{&models.BalanceSnapshot{}, &c.BalanceSnapshots},
		{&models.Income{}, &c.Incomes},
		{&models.Expense{}, &c.Expenses},
		{&models.Receivable{}, &c.Receivables},
		{&models.Payable{}, &c.Payables},
		{&models.Deadline{}, &c.Deadlines},
		{&models.CashWithdrawal{}, &c.Withdrawals},
		{&models.TaxProfile{}, &c.TaxProfiles},
	}
}

func countRows(tx *gorm.DB, clientID uuid.UUID) (Counts, error) {
	var c Counts
	for _, t := range dataTables(&c) {
		var n int64
		if err := tx.Model(t.model).Where("client_id = ?", clientID).Count(&n).Error; err != nil {
			return Counts{}, err
		}
		*t.n = int(n)
	}
	return c, nil
}

func deleteRows(tx *gorm.DB, clientID uuid.UUID) error {
	// Разбивка по магазинам (demoenrich) стоит на строках доходов и расходов: доли уходят вместе с ними каскадом, а сами магазины, отделы и
	// сотрудники остались бы без долей. Поэтому она убирается целиком, до самих строк; после сброса её снова строит seeddemo.
	for _, m := range []any{&models.ExpenseAllocation{}, &models.IncomeAllocation{}, &models.Employee{}, &models.Department{}, &models.Store{}} {
		if err := tx.Where("client_id = ?", clientID).Delete(m).Error; err != nil {
			return err
		}
	}
	var c Counts
	for _, t := range dataTables(&c) {
		if err := tx.Where("client_id = ?", clientID).Delete(t.model).Error; err != nil {
			return err
		}
	}
	return nil
}

// insertAll пишет восемь типов данных. Внешние ключи у всех идут только на
// clients, поэтому порядок между таблицами не критичен — идём от остатков к
// справочным данным, чтобы вывод читался.
func insertAll(tx *gorm.DB, clientID uuid.UUID, ds Dataset) error {
	if err := createAll(tx, ds.Balances, func(r *models.BalanceSnapshot) { r.ClientID = clientID }); err != nil {
		return fmt.Errorf("balance_snapshots: %w", err)
	}
	if err := createAll(tx, ds.Incomes, func(r *models.Income) { r.ClientID = clientID }); err != nil {
		return fmt.Errorf("incomes: %w", err)
	}
	if err := createAll(tx, ds.Expenses, func(r *models.Expense) { r.ClientID = clientID }); err != nil {
		return fmt.Errorf("expenses: %w", err)
	}
	if err := createAll(tx, ds.Receivables, func(r *models.Receivable) { r.ClientID = clientID }); err != nil {
		return fmt.Errorf("receivables: %w", err)
	}
	if err := createAll(tx, ds.Payables, func(r *models.Payable) { r.ClientID = clientID }); err != nil {
		return fmt.Errorf("payables: %w", err)
	}
	if err := createAll(tx, ds.Deadlines, func(r *models.Deadline) { r.ClientID = clientID }); err != nil {
		return fmt.Errorf("deadlines: %w", err)
	}
	if err := createAll(tx, ds.Withdrawals, func(r *models.CashWithdrawal) { r.ClientID = clientID }); err != nil {
		return fmt.Errorf("cash_withdrawals: %w", err)
	}
	if err := createAll(tx, ds.TaxProfiles, func(r *models.TaxProfile) { r.ClientID = clientID }); err != nil {
		return fmt.Errorf("tax_profiles: %w", err)
	}
	return nil
}

// createAll пишет копию строк батчами; исходный Dataset не меняется
// (ClientID проставляется только у копий).
func createAll[T any](tx *gorm.DB, rows []T, bind func(*T)) error {
	if len(rows) == 0 {
		return nil
	}
	cp := make([]T, len(rows))
	copy(cp, rows)
	for i := range cp {
		bind(&cp[i])
	}
	return tx.CreateInBatches(cp, batchSize).Error
}

// CheckTarget проверяет, что DSN указывает на допустимую базу для
// демо-данных, и возвращает host и имя базы для печати (без пароля).
// Отказывает, если это тестовая база (имя оканчивается на _test — она только
// для тестов) или хост не локальный, а allowRemote не указан.
func CheckTarget(dsn string, allowRemote bool) (host, dbname string, err error) {
	cfg, err := pgconn.ParseConfig(dsn)
	if err != nil {
		// Не подставляем текст ошибки: pgx может процитировать часть DSN.
		return "", "", errors.New("не удалось разобрать DATABASE_URL")
	}
	host, dbname = cfg.Host, cfg.Database

	if strings.HasSuffix(dbname, "_test") {
		return host, dbname, fmt.Errorf("база %q — тестовая, демо-данные в неё не пишутся", dbname)
	}
	if !isLocalHost(host) && !allowRemote {
		return host, dbname, fmt.Errorf("хост %q не локальный: чтобы записать демо-данные, укажите --allow-remote", host)
	}
	return host, dbname, nil
}

func isLocalHost(host string) bool {
	if host == "" || host == "localhost" || strings.HasPrefix(host, "/") {
		return true // пустой host и unix-сокет — локальное подключение
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}
