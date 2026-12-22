package golden

import (
	"context"
	"fmt"
	"regexp"
	"strings"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"gorm.io/gorm"

	appdb "assistant-backend/internal/db"
)

var testDBName = regexp.MustCompile(`^[a-z][a-z0-9_]*_test$`)

// forbiddenDatabases — базы, в которые раннер эталонов не пишет ни при каких условиях (рабочая, пилота, репетиции).
var forbiddenDatabases = map[string]bool{"assistant": true, "assistant_pilot": true, "assistant_rehearsal": true, "postgres": true}

// CheckDatabase допускает только тестовую базу: имя оканчивается на _test и не из списка запрещённых.
func CheckDatabase(name string) error {
	if forbiddenDatabases[name] || !testDBName.MatchString(name) {
		return fmt.Errorf("%w: раннер пишет только во временную схему базы *_test (TEST_DATABASE_URL)", ErrBadDB)
	}
	return nil
}

// OpenIsolated создаёт пустую временную схему в тестовой базе dsn (база должна пройти CheckDatabase), мигрирует её и возвращает подключение
// с search_path только на эту схему. cleanup удаляет схему; таблицы остальных схем не затрагиваются.
func OpenIsolated(dsn string) (db *gorm.DB, cleanup func(), err error) {
	cfg, err := pgconn.ParseConfig(dsn)
	if err != nil {
		return nil, nil, fmt.Errorf("%w: строка подключения не разобрана", ErrBadDB)
	}
	if err := CheckDatabase(cfg.Database); err != nil {
		return nil, nil, err
	}
	ctx := context.Background()
	admin, err := pgx.Connect(ctx, dsn)
	if err != nil {
		return nil, nil, fmt.Errorf("golden: нет соединения с тестовой базой")
	}
	defer func() { _ = admin.Close(ctx) }()
	schema := "golden_" + strings.ReplaceAll(uuid.NewString(), "-", "")[:16]
	if _, err := admin.Exec(ctx, "CREATE SCHEMA "+schema); err != nil {
		return nil, nil, fmt.Errorf("golden: схема %s не создана", schema)
	}
	drop := func() {
		if c, err := pgx.Connect(ctx, dsn); err == nil {
			_, _ = c.Exec(ctx, "DROP SCHEMA IF EXISTS "+schema+" CASCADE")
			_ = c.Close(ctx)
		}
	}
	db, err = appdb.Connect(dsn + " search_path=" + schema)
	if err != nil {
		drop()
		return nil, nil, fmt.Errorf("golden: нет подключения к схеме %s", schema)
	}
	if err := appdb.Migrate(db); err != nil {
		drop()
		return nil, nil, fmt.Errorf("golden: миграции схемы %s: %v", schema, err)
	}
	return db, func() {
		if sqlDB, err := db.DB(); err == nil {
			_ = sqlDB.Close()
		}
		drop()
	}, nil
}
