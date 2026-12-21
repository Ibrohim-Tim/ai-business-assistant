package models

import "time"

// Роли базы данных: чем эта база является. Роль хранится в самой базе (таблица db_identity), а не выводится из строки подключения: хост
// localhost бывает и туннелем к серверу.
const (
	DBRoleDev       = "dev"       // рабочая база разработки (демо)
	DBRolePilot     = "pilot"     // база пилота на выдуманных данных
	DBRoleRehearsal = "rehearsal" // репетиция загрузки настоящего клиента на локальной базе
	DBRoleProd      = "prod"      // боевая база на сервере
)

// DBRoles — допустимые роли.
var DBRoles = []string{DBRoleDev, DBRolePilot, DBRoleRehearsal, DBRoleProd}

// DBIdentity — единственная строка с ролью базы (ID всегда 1). Пишется один раз командой cmd/dbidentity; смена роли уже записанной базы
// командой не делается: это решение владельца и ручная правка.
type DBIdentity struct {
	ID        int       `gorm:"primaryKey;autoIncrement:false;check:chk_db_identity_single,id = 1" json:"-"`
	Role      string    `gorm:"type:varchar(16);not null;check:chk_db_identity_role,role IN ('dev','pilot','rehearsal','prod')" json:"-"`
	CreatedAt time.Time `json:"-"`
}

// TableName задаёт имя таблицы: одно слово в единственном числе, как у единственной строки.
func (DBIdentity) TableName() string { return "db_identity" }
