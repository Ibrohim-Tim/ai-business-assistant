package testutil

import (
	"fmt"
	"sync/atomic"
	"testing"
	"time"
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
