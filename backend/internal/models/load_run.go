package models

import (
	"time"

	"github.com/google/uuid"
)

// LoadRun — журнал успешной загрузки данных настоящего клиента: какая книга (sha256), до какой даты и что записано. Строку пишет загрузчик в
// той же транзакции, что и данные, поэтому неудачная загрузка следа не оставляет. Названий, имён и сумм в строке нет, только отпечаток и
// счётчики.
type LoadRun struct {
	BaseModel
	ClientID  uuid.UUID `gorm:"type:uuid;not null;index:idx_load_runs_client_time,priority:1" json:"-"`
	Client    Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	LedgerSHA string    `gorm:"type:varchar(64);not null;check:chk_load_runs_sha,length(ledger_sha) = 64" json:"-"`
	Cutoff    time.Time `gorm:"type:date;not null" json:"-"`
	Summary   string    `gorm:"type:varchar(500);not null" json:"-"`
	// ClosedThrough — «ГГГГ-ММ» последнего месяца, закрытого бухгалтером (задаёт владелец явным флагом), и UnverifiedMonths — месяцы окна после него через
	// запятую, по которым сверка закрытия счёта 90 не выполнялась. Данные этих месяцев загружены, но не сверены.
	ClosedThrough    string `gorm:"type:varchar(7);not null;default:''" json:"-"`
	UnverifiedMonths string `gorm:"type:text;not null;default:''" json:"-"`
	// RulesSHA — sha256 файла правил категорий клиента на момент загрузки (пусто: файла не было). Та же книга с другими правилами это новая загрузка.
	RulesSHA string `gorm:"type:varchar(64);not null;default:''" json:"-"`
}
