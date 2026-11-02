package db_test

import (
	"strings"
	"testing"
	"time"

	"gorm.io/gorm"

	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Старая схема строится во временной схеме Postgres (testutil.NewSchemaDB), не в public: рабочие таблицы
// тестовой базы эти тесты не трогают.

func count(t *testing.T, db *gorm.DB, query string, args ...any) int64 {
	t.Helper()
	var n int64
	if err := db.Raw(query, args...).Scan(&n).Error; err != nil {
		t.Fatalf("%s: %v", query, err)
	}
	return n
}

func tableExists(t *testing.T, db *gorm.DB, name string) bool {
	t.Helper()
	return count(t, db, "SELECT (to_regclass(?) IS NOT NULL)::int", name) == 1
}

func indexCount(t *testing.T, db *gorm.DB, name string) int64 {
	t.Helper()
	return count(t, db, "SELECT count(*) FROM pg_indexes WHERE schemaname = current_schema() AND indexname = ?", name)
}

func hasColumn(t *testing.T, db *gorm.DB, table, column string) bool {
	t.Helper()
	return count(t, db, `SELECT count(*) FROM information_schema.columns
		WHERE table_schema = current_schema() AND table_name = ? AND column_name = ?`, table, column) == 1
}

// Старая схема → PrepareLegacy → Migrate: access_codes и её частичный индекс исчезли, старые токены удалены,
// новые колонки и таблица кодов на месте, в них можно писать.
func TestPrepareLegacyMovesOldSchemaToNew(t *testing.T) {
	db, _ := testutil.NewSchemaDB(t)
	clientID := testutil.CreateLegacySchema(t, db, 2)

	if indexCount(t, db, "idx_access_code_active_client") != 1 {
		t.Fatal("исходная старая схема собрана без частичного индекса")
	}
	report, err := appdb.PrepareLegacy(db)
	if err != nil {
		t.Fatalf("PrepareLegacy: %v", err)
	}
	want := appdb.LegacyReport{AccessCodesTable: true, AccessCodes: 1, LegacyTokensTable: true, LegacyTokens: 2}
	if report != want {
		t.Errorf("отчёт %+v, ожидался %+v", report, want)
	}
	if tableExists(t, db, "access_codes") {
		t.Error("таблица access_codes осталась")
	}
	if indexCount(t, db, "idx_access_code_active_client") != 0 {
		t.Error("частичный индекс idx_access_code_active_client остался")
	}
	if n := count(t, db, "SELECT count(*) FROM auth_tokens"); n != 0 {
		t.Errorf("старых токенов осталось %d", n)
	}

	if err := appdb.Migrate(db); err != nil {
		t.Fatalf("Migrate после PrepareLegacy: %v", err)
	}
	for _, c := range []string{"absolute_expires_at", "label", "device_label", "last_used_at"} {
		if !hasColumn(t, db, "auth_tokens", c) {
			t.Errorf("нет колонки auth_tokens.%s", c)
		}
	}
	if !tableExists(t, db, "activation_codes") {
		t.Fatal("нет таблицы activation_codes")
	}
	// Клиент пережил очистку; два кода одного клиента теперь допустимы.
	for _, h := range []string{"h1", "h2"} {
		code := models.ActivationCode{ClientID: clientID, CodeHash: h, Label: "бухгалтер", ExpiresAt: time.Now().Add(time.Hour)}
		if err := db.Create(&code).Error; err != nil {
			t.Fatalf("код %s: %v", h, err)
		}
	}
	testutil.CreateToken(t, db, clientID, time.Now().Add(time.Hour), false)
}

func TestPrepareLegacyIsIdempotent(t *testing.T) {
	db, _ := testutil.NewSchemaDB(t)
	testutil.CreateLegacySchema(t, db, 1)
	if _, err := appdb.PrepareLegacy(db); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 2; i++ {
		report, err := appdb.PrepareLegacy(db)
		if err != nil {
			t.Fatalf("повторный вызов %d: %v", i+1, err)
		}
		if report.AccessCodesTable || report.LegacyTokens != 0 {
			t.Errorf("повторный вызов %d нашёл остатки: %+v", i+1, report)
		}
	}
	if err := appdb.Migrate(db); err != nil {
		t.Fatal(err)
	}
	if _, err := appdb.PrepareLegacy(db); err != nil {
		t.Fatalf("после Migrate: %v", err)
	}
}

// На новой схеме PrepareLegacy ничего не удаляет: живые токены остаются.
func TestPrepareLegacyKeepsTokensOfNewSchema(t *testing.T) {
	db, _ := testutil.NewSchemaDB(t)
	if err := appdb.Migrate(db); err != nil {
		t.Fatal(err)
	}
	client := models.Client{Name: "Новый клиент"}
	if err := db.Create(&client).Error; err != nil {
		t.Fatal(err)
	}
	testutil.CreateToken(t, db, client.ID, time.Now().Add(time.Hour), false)

	report, err := appdb.PrepareLegacy(db)
	if err != nil {
		t.Fatal(err)
	}
	if !report.Empty() || report.LegacyTokens != 0 {
		t.Errorf("новая схема признана старой: %+v", report)
	}
	if n := count(t, db, "SELECT count(*) FROM auth_tokens"); n != 1 {
		t.Errorf("токенов %d, ожидался 1: живой токен удалён", n)
	}
}

// Неполные случаи: пустая схема, только access_codes, только старые auth_tokens — без ошибок.
func TestPrepareLegacyOnPartialSchemas(t *testing.T) {
	t.Run("пустая схема", func(t *testing.T) {
		db, _ := testutil.NewSchemaDB(t)
		report, err := appdb.PrepareLegacy(db)
		if err != nil || !report.Empty() {
			t.Fatalf("отчёт %+v, ошибка %v", report, err)
		}
	})
	t.Run("только access_codes", func(t *testing.T) {
		db, _ := testutil.NewSchemaDB(t)
		testutil.CreateLegacySchema(t, db, 0)
		if err := db.Exec("DROP TABLE auth_tokens").Error; err != nil {
			t.Fatal(err)
		}
		report, err := appdb.PrepareLegacy(db)
		if err != nil || !report.AccessCodesTable || report.LegacyTokensTable {
			t.Fatalf("отчёт %+v, ошибка %v", report, err)
		}
		if tableExists(t, db, "access_codes") {
			t.Error("access_codes осталась")
		}
	})
	t.Run("только старые auth_tokens", func(t *testing.T) {
		db, _ := testutil.NewSchemaDB(t)
		testutil.CreateLegacySchema(t, db, 3)
		if err := db.Exec("DROP TABLE access_codes").Error; err != nil {
			t.Fatal(err)
		}
		report, err := appdb.PrepareLegacy(db)
		if err != nil || report.AccessCodesTable || report.LegacyTokens != 3 {
			t.Fatalf("отчёт %+v, ошибка %v", report, err)
		}
		if n := count(t, db, "SELECT count(*) FROM auth_tokens"); n != 0 {
			t.Errorf("токенов осталось %d", n)
		}
	})
}

// Migrate сам ничего не стирает: обычный запуск сервера не уничтожает данные.
func TestMigrateAloneDoesNotDestroyLegacy(t *testing.T) {
	t.Run("старые токены есть: Migrate падает, строки целы", func(t *testing.T) {
		db, _ := testutil.NewSchemaDB(t)
		testutil.CreateLegacySchema(t, db, 2)
		if err := appdb.Migrate(db); err == nil {
			t.Fatal("Migrate на непустой старой таблице токенов не вернул ошибку")
		}
		if n := count(t, db, "SELECT count(*) FROM auth_tokens"); n != 2 {
			t.Errorf("токенов %d, ожидалось 2", n)
		}
		if !tableExists(t, db, "access_codes") || count(t, db, "SELECT count(*) FROM access_codes") != 1 {
			t.Error("access_codes тронута")
		}
	})
	t.Run("токенов нет: Migrate проходит, access_codes остаётся", func(t *testing.T) {
		db, _ := testutil.NewSchemaDB(t)
		testutil.CreateLegacySchema(t, db, 0)
		if err := appdb.Migrate(db); err != nil {
			t.Fatalf("Migrate: %v", err)
		}
		if !tableExists(t, db, "access_codes") || count(t, db, "SELECT count(*) FROM access_codes") != 1 {
			t.Error("Migrate тронула access_codes")
		}
		if indexCount(t, db, "idx_access_code_active_client") != 1 {
			t.Error("Migrate удалила частичный индекс")
		}
		if !hasColumn(t, db, "auth_tokens", "absolute_expires_at") {
			t.Error("колонка absolute_expires_at не добавлена")
		}
	})
}

// Сухой прогон только считает и ничего не меняет.
func TestInspectLegacyChangesNothing(t *testing.T) {
	db, _ := testutil.NewSchemaDB(t)
	testutil.CreateLegacySchema(t, db, 2)

	for i := 0; i < 2; i++ {
		report, err := appdb.InspectLegacy(db)
		if err != nil {
			t.Fatal(err)
		}
		want := appdb.LegacyReport{AccessCodesTable: true, AccessCodes: 1, LegacyTokensTable: true, LegacyTokens: 2}
		if report != want {
			t.Errorf("отчёт %+v, ожидался %+v", report, want)
		}
	}
	if !tableExists(t, db, "access_codes") || count(t, db, "SELECT count(*) FROM auth_tokens") != 2 ||
		count(t, db, "SELECT count(*) FROM access_codes") != 1 {
		t.Error("InspectLegacy изменил схему или данные")
	}
}

// Сбой на последнем шаге откатывает всё: вьюха на access_codes не даёт её удалить, а токены к этому
// моменту уже удалены внутри той же транзакции, и должны вернуться.
func TestPrepareLegacyRollsBackOnFailure(t *testing.T) {
	db, _ := testutil.NewSchemaDB(t)
	testutil.CreateLegacySchema(t, db, 2)
	if err := db.Exec("CREATE VIEW legacy_blocker AS SELECT id FROM access_codes").Error; err != nil {
		t.Fatal(err)
	}

	_, err := appdb.PrepareLegacy(db)
	if err == nil {
		t.Fatal("PrepareLegacy не вернула ошибку при зависимой вьюхе")
	}
	if !strings.Contains(err.Error(), "access_codes") {
		t.Errorf("в ошибке нет названия таблицы: %v", err)
	}
	if n := count(t, db, "SELECT count(*) FROM auth_tokens"); n != 2 {
		t.Errorf("токенов %d, ожидалось 2: удаление не откатилось", n)
	}
	if !tableExists(t, db, "access_codes") {
		t.Error("access_codes удалена вопреки откату")
	}
}
