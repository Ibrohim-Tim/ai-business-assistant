package import1c

import (
	"context"
	"errors"
	"fmt"
	"net"
	"regexp"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/stdlib"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/debts"
	"assistant-backend/internal/models"
)

const (
	// PilotDatabase — единственное имя базы, в которую пишет загрузчик. Рабочая база (assistant) и тестовые (…_test) отвергаются.
	PilotDatabase = "assistant_pilot"
	// ClientName и ClientIndustry — вымышленный клиент пилота; пометка «(тест)» обязательна (docs/import-1c.md, раздел 8).
	ClientName     = "ООО «Продмаркет» (тест)"
	ClientIndustry = "Розничная торговля продуктами (тест)"
	batchSize      = 500
)

// ErrNotPilotClient — клиент с именем пилота помечен настоящим (kind real): загрузчик пилота его не трогает.
var ErrNotPilotClient = errors.New("клиент с таким именем помечен как настоящий: загрузчик пилота его не меняет")

var ErrControlFailed = errors.New("контроль после загрузки нашёл расхождения: данные не записаны")

// CheckTarget проверяет строку подключения пилота: база только assistant_pilot, хост локальный (если не разрешён удалённый). Текст ошибки не содержит DSN.
func CheckTarget(dsn string, allowRemote bool) (host string, err error) {
	cfg, perr := pgconn.ParseConfig(dsn)
	if perr != nil {
		return "", errors.New("не удалось разобрать PILOT_DATABASE_URL (значение не показывается)")
	}
	if cfg.Database != PilotDatabase {
		return cfg.Host, fmt.Errorf("загрузчик пишет только в базу %q, а в PILOT_DATABASE_URL указана %q", PilotDatabase, cfg.Database)
	}
	if !isLocalHost(cfg.Host) && !allowRemote {
		return cfg.Host, fmt.Errorf("хост %q не локальный: нужен --allow-remote", cfg.Host)
	}
	return cfg.Host, nil
}

func isLocalHost(host string) bool {
	if host == "" || host == "localhost" || strings.HasPrefix(host, "/") {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

var identRE = regexp.MustCompile(`^[a-z][a-z0-9_]{0,62}$`)

// EnsureDatabase создаёт базу PilotDatabase, если её нет. Подключается к служебной базе postgres с теми же учётными данными; рабочую базу и том не
// затрагивает. Возвращает true, если база создана сейчас.
func EnsureDatabase(ctx context.Context, dsn string) (bool, error) {
	cfg, err := pgx.ParseConfig(dsn)
	if err != nil {
		return false, errors.New("не удалось разобрать PILOT_DATABASE_URL (значение не показывается)")
	}
	name := cfg.Database
	if name != PilotDatabase || !identRE.MatchString(name) {
		return false, fmt.Errorf("создаётся только база %q", PilotDatabase)
	}
	cfg.Database = "postgres"
	db := stdlib.OpenDB(*cfg)
	defer func() { _ = db.Close() }()
	var exists bool
	if err := db.QueryRowContext(ctx, `SELECT EXISTS (SELECT 1 FROM pg_database WHERE datname = $1)`, name).Scan(&exists); err != nil {
		return false, errors.New("не удалось проверить наличие базы пилота")
	}
	if exists {
		return false, nil
	}
	if _, err := db.ExecContext(ctx, `CREATE DATABASE `+name); err != nil {
		return false, errors.New("не удалось создать базу пилота (нужны права на создание баз)")
	}
	return true, nil
}

// Counts — число строк по таблицам данных.
type Counts struct{ Balances, Incomes, Expenses, Receivables, Payables, Deadlines, Withdrawals, Facts int }

func (c Counts) String() string {
	return fmt.Sprintf("balance_snapshots %d, incomes %d, expenses %d, receivables %d, payables %d, deadlines %d, cash_withdrawals %d, data_facts %d", c.Balances, c.Incomes, c.Expenses, c.Receivables, c.Payables, c.Deadlines, c.Withdrawals, c.Facts)
}

// Total — общее число строк по всем таблицам.
func (c Counts) Total() int {
	return c.Balances + c.Incomes + c.Expenses + c.Receivables + c.Payables + c.Deadlines + c.Withdrawals + c.Facts
}

// CountsOf — число строк набора.
func CountsOf(r Rows) Counts {
	return Counts{len(r.Balances), len(r.Incomes), len(r.Expenses), len(r.Receivables), len(r.Payables), len(r.Deadlines), len(r.Withdrawals), len(r.Facts)}
}

// ReadRows читает данные клиента из базы (в том числе из транзакции).
func ReadRows(tx *gorm.DB, clientID uuid.UUID) (Rows, error) {
	var r Rows
	for _, q := range []struct {
		dst   any
		order string
	}{
		{&r.Balances, "date"}, {&r.Incomes, "date, category"}, {&r.Expenses, "date, category, external_key, id"},
		{&r.Receivables, "due_date, amount_kopecks"}, {&r.Payables, "due_date, amount_kopecks"}, {&r.Deadlines, "due_date, title"}, {&r.Withdrawals, "month, kind"}, {&r.Facts, "key"},
	} {
		if err := tx.Where("client_id = ?", clientID).Order(q.order).Find(q.dst).Error; err != nil {
			return Rows{}, err
		}
	}
	return r, nil
}

func dataModels() []any {
	return []any{&models.BalanceSnapshot{}, &models.Income{}, &models.Expense{}, &models.Receivable{}, &models.Payable{}, &models.Deadline{}, &models.CashWithdrawal{}, &models.DataFact{}, &models.DebtHistory{}}
}

func findOrCreateClient(tx *gorm.DB, paidUntil time.Time) (models.Client, error) {
	var found []models.Client
	if err := tx.Where("name = ?", ClientName).Limit(1).Find(&found).Error; err != nil {
		return models.Client{}, err
	}
	if len(found) == 1 {
		c := found[0]
		if c.Kind == models.ClientKindReal {
			return models.Client{}, ErrNotPilotClient
		}
		if c.Kind != models.ClientKindPilot {
			if err := tx.Model(&c).Update("kind", models.ClientKindPilot).Error; err != nil {
				return models.Client{}, err
			}
		}
		if c.PaidUntil == nil || c.PaidUntil.Before(paidUntil) {
			if err := tx.Model(&c).Update("paid_until", paidUntil).Error; err != nil {
				return models.Client{}, err
			}
		}
		return c, nil
	}
	c := models.Client{Name: ClientName, Industry: ClientIndustry, PaidUntil: &paidUntil, Kind: models.ClientKindPilot}
	if err := tx.Create(&c).Error; err != nil {
		return models.Client{}, err
	}
	return c, nil
}

// Replace заменяет данные пилотного клиента в одной транзакции: удаляет его строки в шести таблицах (чужих клиентов, коды активации и токены не
// трогает), пишет набор заново, читает базу обратно и вызывает verify; ошибка verify откатывает всё. Повторный запуск даёт то же состояние.
func Replace(db *gorm.DB, rows Rows, paidUntil time.Time, verify func(tx *gorm.DB, clientID uuid.UUID, stored Rows) error) (uuid.UUID, Counts, error) {
	var id uuid.UUID
	var counts Counts
	err := db.Transaction(func(tx *gorm.DB) error {
		c, err := findOrCreateClient(tx, paidUntil)
		if err != nil {
			return err
		}
		id = c.ID
		if _, err := ReplaceData(tx, c.ID, rows); err != nil {
			return err
		}
		// налоговый профиль пилота (УСН «доходы минус расходы», 5% и минимальный 1%); позднее изменённый профиль загрузка не затирает
		profile := models.TaxProfile{ClientID: c.ID, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: models.DefaultTaxRateBps, MinTaxBps: models.DefaultMinTaxBps}
		if err := tx.Clauses(clause.OnConflict{DoNothing: true}).Create(&profile).Error; err != nil {
			return fmt.Errorf("tax_profiles: %w", err)
		}
		// профиль клиента пилота: розница, учёт по оплате (НДС не известен); готовый не затирается
		if _, err := clientprofile.Seed(tx, c.ID, models.BusinessRetail, nil, models.AccountingCash); err != nil {
			return fmt.Errorf("client_profiles: %w", err)
		}
		stored, err := ReadRows(tx, c.ID)
		if err != nil {
			return err
		}
		counts = CountsOf(stored)
		if verify != nil {
			return verify(tx, c.ID, stored)
		}
		return nil
	})
	return id, counts, err
}

// ReplaceData заменяет в транзакции tx данные клиента набором строк: удаляет его строки в таблицах данных (чужих клиентов, решения пользователя,
// коды активации и токены не трогает), пишет набор, читает базу обратно и сверяет счётчики; расхождение это ошибка (транзакцию откатывает
// вызывающий). Клиента, профили и журнал загрузок не создаёт: это дело вызывающего.
func ReplaceData(tx *gorm.DB, clientID uuid.UUID, rows Rows) (Counts, error) {
	for _, m := range dataModels() {
		if err := tx.Where("client_id = ?", clientID).Delete(m).Error; err != nil {
			return Counts{}, err
		}
	}
	if err := insertAll(tx, clientID, rows); err != nil {
		return Counts{}, err
	}
	stored, err := ReadRows(tx, clientID)
	if err != nil {
		return Counts{}, err
	}
	counts := CountsOf(stored)
	if want := CountsOf(rows); counts != want {
		return counts, fmt.Errorf("после записи счётчики не сходятся: в базе %s, ожидалось %s", counts, want)
	}
	return counts, nil
}

func insertAll(tx *gorm.DB, clientID uuid.UUID, r Rows) error {
	if err := createAll(tx, r.Balances, func(x *models.BalanceSnapshot) { x.ClientID = clientID }); err != nil {
		return fmt.Errorf("balance_snapshots: %w", err)
	}
	if err := createAll(tx, r.Incomes, func(x *models.Income) { x.ClientID = clientID }); err != nil {
		return fmt.Errorf("incomes: %w", err)
	}
	if err := createAll(tx, r.Expenses, func(x *models.Expense) { x.ClientID = clientID }); err != nil {
		return fmt.Errorf("expenses: %w", err)
	}
	if err := createAll(tx, r.Receivables, func(x *models.Receivable) { x.ClientID = clientID }); err != nil {
		return fmt.Errorf("receivables: %w", err)
	}
	if err := createAll(tx, r.Payables, func(x *models.Payable) { x.ClientID = clientID }); err != nil {
		return fmt.Errorf("payables: %w", err)
	}
	if err := createAll(tx, r.Deadlines, func(x *models.Deadline) { x.ClientID = clientID }); err != nil {
		return fmt.Errorf("deadlines: %w", err)
	}
	if err := createAll(tx, r.Withdrawals, func(x *models.CashWithdrawal) { x.ClientID = clientID }); err != nil {
		return fmt.Errorf("cash_withdrawals: %w", err)
	}
	if err := createAll(tx, r.Facts, func(x *models.DataFact) { x.ClientID = clientID }); err != nil {
		return fmt.Errorf("data_facts: %w", err)
	}
	if err := createAll(tx, r.DebtHistory, func(x *models.DebtHistory) { x.ClientID = clientID }); err != nil {
		return fmt.Errorf("debt_history: %w", err)
	}
	// срок оплаты долгов считается по настройке клиента и по срокам контрагентов, которые загрузка не стирает
	if err := debts.Recompute(tx, clientID); err != nil {
		return fmt.Errorf("срок оплаты долгов: %w", err)
	}
	return nil
}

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
