package testutil

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"gorm.io/gorm"

	appdb "assistant-backend/internal/db"
)

// Интеграционные тесты разных пакетов делят одну тестовую базу, а NewDB
// очищает её. Без сериализации тест одного пакета теряет данные из-под ног
// из-за TRUNCATE в другом. Здесь несколько параллельных «тестов» берут
// NewDB одновременно: пока один держит базу, остальные должны ждать, то
// есть одновременно внутри критической секции не больше одного.
func TestNewDBSerializesIntegrationTests(t *testing.T) {
	const workers = 4
	var active, maxActive atomic.Int32

	t.Run("group", func(t *testing.T) {
		for i := 0; i < workers; i++ {
			t.Run(fmt.Sprintf("worker%d", i), func(t *testing.T) {
				t.Parallel()
				NewDB(t)

				n := active.Add(1)
				for {
					m := maxActive.Load()
					if n <= m || maxActive.CompareAndSwap(m, n) {
						break
					}
				}
				time.Sleep(200 * time.Millisecond) // «работа» теста с базой
				active.Add(-1)
			})
		}
	})

	if got := maxActive.Load(); got != 1 {
		t.Fatalf("одновременно работало до %d тестов с базой, ожидалось не больше 1", got)
	}
}

// NewSchemaDB даёт изолированную временную схему: таблицы из неё не видны в public, search_path указывает
// на неё на каждом соединении пула, а после теста схема удалена.
func TestNewSchemaDBIsIsolated(t *testing.T) {
	var name string
	t.Run("использование", func(t *testing.T) {
		db, schema := NewSchemaDB(t)
		name = schema

		var cur string
		if err := db.Raw("SELECT current_schema()").Scan(&cur).Error; err != nil {
			t.Fatalf("current_schema: %v", err)
		}
		if cur != schema {
			t.Fatalf("current_schema() = %q, ожидалась временная схема %q", cur, schema)
		}
		// Несколько соединений пула: параметр search_path должен действовать на каждое.
		sqlDB, err := db.DB()
		if err != nil {
			t.Fatal(err)
		}
		sqlDB.SetMaxOpenConns(3)
		for i := 0; i < 6; i++ {
			if err := db.Raw("SELECT current_schema()").Scan(&cur).Error; err != nil || cur != schema {
				t.Fatalf("запрос %d: схема %q, ошибка %v", i, cur, err)
			}
		}
		if err := db.Exec("CREATE TABLE marker_tmp (x int)").Error; err != nil {
			t.Fatalf("создание таблицы: %v", err)
		}
		var inPublic, inTemp bool
		db.Raw("SELECT to_regclass('public.marker_tmp') IS NOT NULL").Scan(&inPublic)
		db.Raw("SELECT to_regclass(?) IS NOT NULL", schema+".marker_tmp").Scan(&inTemp)
		if inPublic || !inTemp {
			t.Errorf("таблица во временной схеме: %v, в public: %v", inTemp, inPublic)
		}
	})

	db := NewDB(t)
	var left int64
	if err := db.Raw("SELECT count(*) FROM pg_namespace WHERE nspname = ?", name).Scan(&left).Error; err != nil {
		t.Fatalf("pg_namespace: %v", err)
	}
	if left != 0 {
		t.Errorf("временная схема %s осталась после теста", name)
	}
}

// countMigrations подменяет migrate счётчиком вызовов на время теста.
func countMigrations(t *testing.T) *atomic.Int32 {
	t.Helper()
	var n atomic.Int32
	old := migrate
	migrate = func(db *gorm.DB) error {
		n.Add(1)
		return old(db)
	}
	t.Cleanup(func() { migrate = old })
	return &n
}

// forgetMigrated сбрасывает память процесса о миграции: следующий NewDB ведёт себя как первый в новом процессе.
func forgetMigrated(t *testing.T) {
	t.Helper()
	migrateMu.Lock()
	saved := migrated
	migrated = map[string]string{}
	migrateMu.Unlock()
	t.Cleanup(func() {
		migrateMu.Lock()
		migrated = saved
		migrateMu.Unlock()
	})
}

// Миграция идёт на каждую тестовую базу отдельно: известная база не освобождает от миграции другую.
func TestMigrationMemoryIsPerDatabase(t *testing.T) {
	forgetMigrated(t)
	n := countMigrations(t)
	dsn := testDSN(t)
	migrateMu.Lock()
	migrated[dsn+" application_name=other"] = "x"
	migrateMu.Unlock()
	t.Run("a", func(t *testing.T) { NewDB(t) })
	if n.Load() != 1 {
		t.Fatalf("миграций %d, ожидалась 1: чужая запись не должна считаться за эту базу", n.Load())
	}
}

// Ошибки не прячутся: если запрос отпечатка не прошёл, миграция идёт (память о базе не считается совпадением), а ошибка
// миграции или отпечатка после неё доходит до теста.
func TestMigrateIfChangedReportsErrors(t *testing.T) {
	forgetMigrated(t)
	t.Run("подготовка", func(t *testing.T) { NewDB(t) })
	dsn := testDSN(t)
	migrateMu.Lock()
	known := migrated[dsn]
	migrateMu.Unlock()
	if known == "" {
		t.Fatal("после первого NewDB отпечаток базы не запомнен")
	}

	closed := func(t *testing.T) *gorm.DB {
		db, err := appdb.Connect(dsn)
		if err != nil {
			t.Fatal(err)
		}
		sqlDB, _ := db.DB()
		_ = sqlDB.Close()
		return db
	}
	old := migrate
	t.Cleanup(func() { migrate = old })

	var calls int
	migrate = func(db *gorm.DB) error { calls++; return errors.New("сбой миграции") }
	err := migrateIfChanged(closed(t), dsn)
	if calls != 1 || err == nil || !strings.Contains(err.Error(), "миграции тестовой базы") || !strings.Contains(err.Error(), "сбой миграции") {
		t.Fatalf("закрытое соединение, миграция падает: вызовов %d, ошибка %v", calls, err)
	}

	calls = 0
	migrate = func(db *gorm.DB) error { calls++; return nil } // миграция «проходит», а отпечаток прочитать нельзя
	err = migrateIfChanged(closed(t), dsn)
	if calls != 1 || err == nil || !strings.Contains(err.Error(), "отпечаток схемы") {
		t.Fatalf("закрытое соединение, миграция проходит: вызовов %d, ошибка %v", calls, err)
	}
	migrateMu.Lock()
	still := migrated[dsn]
	migrateMu.Unlock()
	if still != known {
		t.Fatal("при ошибке отпечатка память о базе изменилась")
	}
}

// Каждый NewDB отдаёт пустую базу: данные прошлого теста стёрты, даже когда миграцию пропустили.
func TestNewDBStillStartsEmptyWhenMigrationIsSkipped(t *testing.T) {
	t.Run("создаёт", func(t *testing.T) {
		db := NewDB(t)
		CreateClient(t, db, "Клиент", "")
	})
	t.Run("видит пусто", func(t *testing.T) {
		db := NewDB(t)
		var n int
		if err := db.Raw("SELECT count(*) FROM clients").Scan(&n).Error; err != nil || n != 0 {
			t.Fatalf("клиентов после NewDB: %d, ошибка %v", n, err)
		}
	})
}

// Тесты ниже сравнивают число миграций, поэтому всё, что они делают, идёт под ОДНИМ локом тестовой базы (один NewDB): в CI пакеты go test
// идут параллельно, и между двумя NewDB другой процесс успевает мигрировать или сломать схему. Проверка самой функции migrateIfChanged
// под локом равна проверке NewDB: NewDB только вызывает её.

// Первый NewDB процесса мигрирует (процесс не знает, в каком состоянии оставил базу прошлый), следующие вызовы при целой схеме
// миграцию не повторяют.
func TestNewDBMigratesOncePerProcess(t *testing.T) {
	forgetMigrated(t)
	n := countMigrations(t)
	db := NewDB(t)
	if got := n.Load(); got != 1 {
		t.Fatalf("миграций за первый NewDB процесса: %d, ожидалась 1", got)
	}
	dsn := testDSN(t)
	for i := 0; i < 3; i++ {
		if err := migrateIfChanged(db, dsn); err != nil {
			t.Fatal(err)
		}
	}
	if got := n.Load(); got != 1 {
		t.Fatalf("миграций после трёх проверок целой схемы: %d, ожидалась 1", got)
	}
}

// Тест, сломавший схему public, не должен ломать следующие: отпечаток меняется, и следующая проверка мигрирует заново, а после
// починки снова пропускает миграцию.
func TestNewDBRepairsASchemaBrokenByAnEarlierTest(t *testing.T) {
	forgetMigrated(t)
	db := NewDB(t)
	dsn := testDSN(t)
	n := countMigrations(t)
	// Переименованная таблица после миграции остаётся рядом с новой пустой: убираем её, чтобы прогон повторялся.
	dropBroken := func() { _ = db.Exec("DROP TABLE IF EXISTS balance_snapshots_broken").Error }
	dropBroken()
	t.Cleanup(dropBroken)

	var index string // любой обычный (не первичный и не уникальный по ограничению) индекс схемы public
	if err := db.Raw(`SELECT i.indexname FROM pg_indexes i WHERE i.schemaname='public' AND i.indexname NOT LIKE '%pkey'
		AND NOT EXISTS (SELECT 1 FROM pg_constraint c WHERE c.conname = i.indexname) ORDER BY i.indexname LIMIT 1`).Scan(&index).Error; err != nil || index == "" {
		t.Fatalf("индекс для проверки не найден: %q %v", index, err)
	}
	breakers := []struct{ name, sql, check string }{
		{"колонка", "ALTER TABLE activation_codes DROP COLUMN first_name",
			"SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='activation_codes' AND column_name='first_name'"},
		{"таблица", "ALTER TABLE balance_snapshots RENAME TO balance_snapshots_broken",
			"SELECT count(*) FROM information_schema.tables WHERE table_schema='public' AND table_name='balance_snapshots'"},
		{"ограничение", "ALTER TABLE db_identity DROP CONSTRAINT chk_db_identity_single",
			"SELECT count(*) FROM pg_constraint WHERE conname='chk_db_identity_single' AND connamespace='public'::regnamespace"},
		{"тип колонки", "ALTER TABLE activation_codes ALTER COLUMN first_name TYPE text",
			"SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='activation_codes' AND column_name='first_name' AND data_type='character varying'"},
		{"индекс", "DROP INDEX " + index,
			"SELECT count(*) FROM pg_indexes WHERE schemaname='public' AND indexname='" + index + "'"},
	}
	for _, b := range breakers {
		// Убранная переименованная таблица тоже меняет отпечаток: запоминаем схему без неё до замера, иначе миграция «от неё» засчитается поломке.
		dropBroken()
		if err := migrateIfChanged(db, dsn); err != nil {
			t.Fatalf("%s: %v", b.name, err)
		}
		before := n.Load()
		if err := db.Exec(b.sql).Error; err != nil {
			t.Fatalf("%s: поломка схемы: %v", b.name, err)
		}
		if err := migrateIfChanged(db, dsn); err != nil {
			t.Fatalf("%s: %v", b.name, err)
		}
		var cnt int
		if err := db.Raw(b.check).Scan(&cnt).Error; err != nil || cnt != 1 {
			t.Fatalf("%s: после проверки схема не починена: найдено %d, ошибка %v", b.name, cnt, err)
		}
		if got := n.Load() - before; got != 1 {
			t.Fatalf("%s: миграций после поломки %d, ожидалась ровно 1", b.name, got)
		}
		if err := migrateIfChanged(db, dsn); err != nil {
			t.Fatalf("%s: %v", b.name, err)
		}
		if got := n.Load() - before; got != 1 {
			t.Fatalf("%s: после починки миграция идёт снова (%d)", b.name, got)
		}
	}
}

// В отпечаток входит только схема public: чужие схемы (временные схемы других тестов, остатки прогонов) не должны заставлять
// каждый NewDB мигрировать заново.
func TestForeignSchemasDoNotChangeTheFingerprint(t *testing.T) {
	forgetMigrated(t)
	db := NewDB(t)
	dsn := testDSN(t)
	n := countMigrations(t)
	ctx := context.Background()
	exec := func(sql string) {
		conn, err := pgx.Connect(ctx, dsn)
		if err != nil {
			t.Fatal(err)
		}
		defer func() { _ = conn.Close(ctx) }()
		if _, err := conn.Exec(ctx, sql); err != nil {
			t.Fatalf("%s: %v", sql, err)
		}
	}
	exec("DROP SCHEMA IF EXISTS zz_fp_other CASCADE")
	t.Cleanup(func() { exec("DROP SCHEMA IF EXISTS zz_fp_other CASCADE") })
	if err := migrateIfChanged(db, dsn); err != nil { // отпечаток без чужой схемы
		t.Fatal(err)
	}
	base := n.Load()
	exec(`CREATE SCHEMA zz_fp_other; CREATE TABLE zz_fp_other.t (id int PRIMARY KEY, v int NOT NULL CHECK (v > 0)); CREATE INDEX zz_fp_other_v ON zz_fp_other.t (v)`)
	if err := migrateIfChanged(db, dsn); err != nil {
		t.Fatal(err)
	}
	if got := n.Load() - base; got != 0 {
		t.Fatalf("миграций после появления чужой схемы: %d, ожидалось 0", got)
	}
}
