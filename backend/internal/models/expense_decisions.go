package models

import "github.com/google/uuid"

// Решения пользователя по категориям расходов. Живут в отдельных таблицах, которые загрузчик импорта не трогает: перезагрузка данных
// заменяет платежи, а исправления и правила остаются и применяются при чтении (docs/design/expenses.md).

// ExpenseFix — категория, назначенная одному платежу (ключ платежа Expense.ExternalKey).
type ExpenseFix struct {
	BaseModel
	ClientID    uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_expense_fix_client_key,priority:1" json:"client_id"`
	Client      Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	ExternalKey string    `gorm:"type:varchar(64);not null;uniqueIndex:idx_expense_fix_client_key,priority:2" json:"external_key"`
	Category    string    `gorm:"type:varchar(255);not null" json:"category"`
}

// ExpenseRule — «запомнить для этого поставщика»: категория для платежей поставщика, у которых категории нет.
type ExpenseRule struct {
	BaseModel
	ClientID     uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_expense_rule_client_cp,priority:1" json:"client_id"`
	Client       Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Counterparty string    `gorm:"type:varchar(255);not null;uniqueIndex:idx_expense_rule_client_cp,priority:2" json:"counterparty"`
	Category     string    `gorm:"type:varchar(255);not null" json:"category"`
}

// FindingState — решение пользователя по находке контроля учёта: проверена или скрыта (ключ находки: правило|предмет|период).
type FindingState struct {
	BaseModel
	ClientID uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_finding_state_client_key,priority:1" json:"client_id"`
	Client   Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Key      string    `gorm:"type:varchar(160);not null;uniqueIndex:idx_finding_state_client_key,priority:2" json:"key"`
	Status   string    `gorm:"type:varchar(16);not null" json:"status"`
}

// DebtTermUnknownNote — подпись у долга, срок оплаты которого загрузчик не знал и взял по умолчанию; по ней «Качество данных» отличает
// долги со сроком по договору.
const DebtTermUnknownNote = " (срок по договору неизвестен)"

// Ключи сведений загрузчика (DataFact.Key).
const (
	FactSource           = "source"
	FactLoadedAt         = "loaded_at"
	FactSupplierAdvances = "supplier_advance_open"
	FactDuplicateEntries = "duplicate_entries"
	FactLoaderControl    = "loader_control"
	FactReconOSV         = "recon_osv"
	FactReconBank        = "recon_bank"
	FactReconReports     = "recon_reports" // карточка счёта 51, анализ счетов 90 и 44
	FactReconManual      = "recon_manual"  // Count: расхождений разобрано вручную (принятых исключений)
)

// DataFact — сведение, которое знает только загрузчик (авансы поставщикам, дубли проводок, результат сверок, источник). Нет строки: сведения нет.
type DataFact struct {
	BaseModel
	ClientID      uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_data_fact_client_key,priority:1" json:"client_id"`
	Client        Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	Key           string    `gorm:"type:varchar(64);not null;uniqueIndex:idx_data_fact_client_key,priority:2" json:"key"`
	Count         int       `gorm:"not null;default:0" json:"count"`
	AmountKopecks int64     `gorm:"not null;default:0" json:"amount_kopecks"`
	Note          string    `gorm:"type:varchar(255)" json:"note,omitempty"`
}
