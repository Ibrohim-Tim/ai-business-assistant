package models

import (
	"time"

	"github.com/google/uuid"
)

// Роль, вид и состояние источника данных (docs/design/store-sales-loader.md, разделы 5 и 10; multi-source.md §3).
const (
	SourceRoleSales = "sales" // продажи магазинной базы

	SourceKindItem = "item" // отчёт по позициям дня
	SourceKindDay  = "day"  // отчёт только по дням

	SourceStatusLoaded     = "loaded"
	SourceStatusSuperseded = "superseded" // новый файл целиком покрыл этот

	// OriginSource — магазин, заведённый командой на нашей стороне: выручка берётся из продаж баз (sales_daily), расходов по магазину нет.
	OriginSource = "source"
)

// DataSource — один загруженный файл продаж одного магазина. Названий позиций, складов и файлов здесь нет: только отпечаток, период по содержимому
// и счётчики. Один и тот же файл у того же магазина второй раз не записывается (уникальность по отпечатку).
type DataSource struct {
	BaseModel
	ClientID uuid.UUID `gorm:"type:uuid;not null;index:idx_data_sources_client" json:"-"`
	Client   Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	StoreID  uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:uq_data_sources_store_sha,priority:1" json:"-"`
	Store    Store     `gorm:"foreignKey:StoreID;constraint:OnDelete:CASCADE" json:"-"`
	Role     string    `gorm:"type:varchar(16);not null;check:chk_data_sources_role,role = 'sales'" json:"-"`
	Kind     string    `gorm:"type:varchar(8);not null;check:chk_data_sources_kind,kind IN ('item','day')" json:"-"`
	Layout   string    `gorm:"type:varchar(1);not null;check:chk_data_sources_layout,layout IN ('A','B')" json:"-"`
	// FirstDay и LastDay — первый и последний день с данными по содержимому файла, не по шапке отчёта.
	FirstDay time.Time `gorm:"type:date;not null" json:"-"`
	LastDay  time.Time `gorm:"type:date;not null;check:chk_data_sources_period,last_day >= first_day" json:"-"`
	// ExpectedFrom и ExpectedTo — период, который оператор заявил при загрузке (пусто: не заявлял); по ним вывод и экран сообщают, что данные кончаются раньше.
	ExpectedFrom *time.Time `gorm:"type:date" json:"-"`
	ExpectedTo   *time.Time `gorm:"type:date" json:"-"`
	SHA256       string     `gorm:"column:sha256;type:varchar(64);not null;uniqueIndex:uq_data_sources_store_sha,priority:2;check:chk_data_sources_sha,length(sha256) = 64" json:"-"`
	Lines        int        `gorm:"not null;check:chk_data_sources_lines,lines >= 1" json:"-"`
	Days         int        `gorm:"not null;check:chk_data_sources_days,days >= 1" json:"-"`
	Status       string     `gorm:"type:varchar(16);not null;check:chk_data_sources_status,status IN ('loaded','superseded')" json:"-"`
}

// SalesDaily — продажи магазина за день по базе: выручка нетто (возвраты уже вычтены), себестоимость строк, где она была, количество в тысячных
// и число строк. По одной строке на магазин и день; источник это файл, записавший день последним. Удаление источника убирает его дни.
type SalesDaily struct {
	BaseModel
	ClientID       uuid.UUID  `gorm:"type:uuid;not null;index:idx_sales_daily_client_day,priority:1" json:"-"`
	Client         Client     `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	StoreID        uuid.UUID  `gorm:"type:uuid;not null;uniqueIndex:uq_sales_daily_store_day,priority:1" json:"-"`
	Store          Store      `gorm:"foreignKey:StoreID;constraint:OnDelete:CASCADE" json:"-"`
	Day            time.Time  `gorm:"type:date;not null;uniqueIndex:uq_sales_daily_store_day,priority:2;index:idx_sales_daily_client_day,priority:2" json:"-"`
	SourceID       uuid.UUID  `gorm:"type:uuid;not null;index:idx_sales_daily_source" json:"-"`
	Source         DataSource `gorm:"foreignKey:SourceID;constraint:OnDelete:CASCADE" json:"-"`
	RevenueKopecks int64      `gorm:"not null" json:"-"`
	CostKopecks    int64      `gorm:"not null" json:"-"`
	QtyMilli       int64      `gorm:"not null" json:"-"`
	Lines          int        `gorm:"not null;check:chk_sales_daily_lines,lines >= 1" json:"-"`
}

// TableName задаёт имя явно: множественное число GORM для «daily» даёт «dailies».
func (SalesDaily) TableName() string { return "sales_daily" }

// Состояния исключения из сверки (SalesExclusion.State): подтверждено строкой файла, неоднозначно (строк с такой выручкой несколько),
// нет в файле (день покрыт файлом, строки с такой выручкой нет), ждёт (день ещё не покрыт файлом продаж или отчёт только по дням). Сверка применяет
// только подтверждённые.
const (
	ExclusionPending   = "pending"
	ExclusionMatched   = "matched"
	ExclusionAmbiguous = "ambiguous"
	ExclusionMissing   = "missing"
)

// SalesExclusion — отгрузка юрлицу, прошедшая строкой продаж магазина и исключаемая из сверки «база против учёта» (docs/design/store-sales-loader.md,
// раздел 9). Список ведёт владелец с бухгалтером в файле правил клиента; `sales-load` синхронизирует его с базой и ставит состояние по строкам файла.
type SalesExclusion struct {
	BaseModel
	ClientID      uuid.UUID `gorm:"type:uuid;not null;index:idx_sales_exclusions_client" json:"-"`
	Client        Client    `gorm:"foreignKey:ClientID;constraint:OnDelete:CASCADE" json:"-"`
	StoreID       uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:uq_sales_exclusions_store_day_amount,priority:1" json:"-"`
	Store         Store     `gorm:"foreignKey:StoreID;constraint:OnDelete:CASCADE" json:"-"`
	Day           time.Time `gorm:"type:date;not null;uniqueIndex:uq_sales_exclusions_store_day_amount,priority:2" json:"-"`
	AmountKopecks int64     `gorm:"not null;uniqueIndex:uq_sales_exclusions_store_day_amount,priority:3;check:chk_sales_exclusions_amount,amount_kopecks >= 1" json:"-"`
	State         string    `gorm:"type:varchar(10);not null;default:'pending';check:chk_sales_exclusions_state,state IN ('pending','matched','ambiguous','missing')" json:"-"`
}
