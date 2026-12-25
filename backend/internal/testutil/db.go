// Package testutil — хелперы интеграционных тестов на реальном Postgres.
package testutil

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/joho/godotenv"
	"gorm.io/gorm"

	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
	"assistant-backend/internal/subscription"
)

// Pepper — тестовый pepper (>= 32 символов).
const Pepper = "test-pepper-0123456789abcdef-0123456789"

// testDBLockKey — ключ advisory-лока Postgres, ЗАРЕЗЕРВИРОВАННЫЙ под
// сериализацию интеграционных тестов на общей тестовой базе. Не занимать это
// число под другие advisory-локи: иначе тесты начнут блокировать друг друга
// или код, не имеющий к ним отношения. Значение — ASCII-коды "testdb".
const testDBLockKey int64 = 0x746573746462

// lockWaitTimeout — сколько тест ждёт своей очереди на тестовую базу.
const lockWaitTimeout = 2 * time.Minute

var (
	dbNameRe     = regexp.MustCompile(`dbname=(\S+)`)
	testDBNameRe = regexp.MustCompile(`_test$`)
)

var (
	migrateMu sync.Mutex
	// migrated хранит для каждой тестовой базы отпечаток схемы public сразу после миграции в этом процессе.
	migrated = map[string]string{}
	// migrate подменяется в тестах пакета (счётчик вызовов); в остальных тестах это appdb.Migrate.
	migrate = appdb.Migrate
)

// schemaFingerprintSQL: отпечаток схемы public: колонки (имя и тип), имена ограничений и индексов. Это то, что AutoMigrate умеет чинить
// (вернуть колонку, таблицу, ограничение, индекс); изменение пустоты или умолчания он не чинит, поэтому в отпечаток они не входят.
const schemaFingerprintSQL = `SELECT md5(
 coalesce((SELECT string_agg(table_name||'.'||column_name||':'||data_type, ',' ORDER BY table_name, column_name)
           FROM information_schema.columns WHERE table_schema='public'),'') || '|' ||
 coalesce((SELECT string_agg(conrelid::regclass::text||'.'||conname, ',' ORDER BY conrelid::regclass::text, conname)
           FROM pg_constraint WHERE connamespace='public'::regnamespace),'') || '|' ||
 coalesce((SELECT string_agg(tablename||'.'||indexname, ',' ORDER BY tablename, indexname)
           FROM pg_indexes WHERE schemaname='public'),''))`

// ensureMigrated мигрирует схему public один раз на процесс теста и на базу: миграция занимает около секунды, а NewDB вызывается
// в сотнях тестов. Перед каждым следующим тестом сверяется отпечаток схемы (миллисекунды): если тест её сломал (DROP COLUMN,
// RENAME), миграция идёт заново, как и раньше шла перед каждым тестом. Вызывается под локом тестовой базы.
func ensureMigrated(t *testing.T, db *gorm.DB, dsn string) {
	t.Helper()
	if err := migrateIfChanged(db, dsn); err != nil {
		t.Fatal(err)
	}
}

// migrateIfChanged: тело ensureMigrated без *testing.T, чтобы проверять и ветки с ошибками. Ошибка запроса отпечатка не считается
// совпадением: тогда миграция идёт, как до этой оптимизации.
func migrateIfChanged(db *gorm.DB, dsn string) error {
	migrateMu.Lock()
	defer migrateMu.Unlock()
	if want, ok := migrated[dsn]; ok {
		var got string
		if err := db.Raw(schemaFingerprintSQL).Scan(&got).Error; err == nil && got == want {
			return nil
		}
	}
	if err := migrate(db); err != nil {
		return fmt.Errorf("миграции тестовой базы: %w", err)
	}
	var fp string
	if err := db.Raw(schemaFingerprintSQL).Scan(&fp).Error; err != nil {
		return fmt.Errorf("отпечаток схемы тестовой базы: %w", err)
	}
	migrated[dsn] = fp
	return nil
}

// NewDB подключается к базе из TEST_DATABASE_URL (не DATABASE_URL), мигрирует
// схему (один раз на процесс, см. ensureMigrated) и очищает данные. Если переменная не задана — тест падает, а не
// пропускается. Защита: имя базы должно оканчиваться на _test, иначе
// TRUNCATE мог бы стереть рабочую базу.
//
// Тесты разных пакетов go test запускает параллельно, а база одна и
// очищается в начале каждого теста. Поэтому NewDB берёт эксклюзивный лок на
// всё время теста (снимается в t.Cleanup): остальные интеграционные тесты,
// в том числе из других пакетов и процессов, ждут своей очереди. Вызывать
// NewDB нужно не более одного раза за тест — повторный вызов в том же тесте
// будет ждать собственный лок.
func NewDB(t *testing.T) *gorm.DB {
	t.Helper()

	dsn := testDSN(t)

	// Лок берётся ДО подключения пула и регистрирует cleanup первым, а
	// cleanup'ы идут в обратном порядке: сначала закроется пул теста, и
	// только потом лок освободится.
	lockTestDB(t, dsn)

	db, err := appdb.Connect(dsn)
	if err != nil {
		t.Fatalf("подключение к тестовой базе: %v", err)
	}
	t.Cleanup(func() {
		if sqlDB, err := db.DB(); err == nil {
			_ = sqlDB.Close()
		}
	})

	ensureMigrated(t, db, dsn)
	if err := db.Exec("TRUNCATE TABLE clients CASCADE").Error; err != nil {
		t.Fatalf("очистка тестовой базы: %v", err)
	}
	return db
}

// NewSchemaDB даёт пустую временную схему Postgres в тестовой базе и подключение, у которого search_path
// указывает только на неё (параметр передаётся в DSN, поэтому действует на каждое соединение пула).
// Для тестов, которым нужна своя форма таблиц (например, старая схема): таблицы схемы public не
// затрагиваются. Схема удаляется в t.Cleanup. Берёт тот же лок, что и NewDB: в одном тесте вызывать что-то
// одно из двух.
func NewSchemaDB(t *testing.T) (*gorm.DB, string) {
	t.Helper()

	dsn := testDSN(t)
	lockTestDB(t, dsn)

	schema := "tmp_" + strings.ReplaceAll(uuid.NewString(), "-", "")[:16]
	ctx := context.Background()
	admin, err := pgx.Connect(ctx, dsn)
	if err != nil {
		t.Fatalf("соединение для создания схемы: %v", err)
	}
	defer admin.Close(ctx)
	if _, err := admin.Exec(ctx, "CREATE SCHEMA "+schema); err != nil {
		t.Fatalf("создание схемы %s: %v", schema, err)
	}
	t.Cleanup(func() {
		conn, err := pgx.Connect(context.Background(), dsn)
		if err != nil {
			t.Errorf("соединение для удаления схемы %s: %v", schema, err)
			return
		}
		defer conn.Close(context.Background())
		if _, err := conn.Exec(context.Background(), "DROP SCHEMA IF EXISTS "+schema+" CASCADE"); err != nil {
			t.Errorf("удаление схемы %s: %v", schema, err)
		}
	})

	db, err := appdb.Connect(dsn + " search_path=" + schema)
	if err != nil {
		t.Fatalf("подключение к схеме %s: %v", schema, err)
	}
	t.Cleanup(func() {
		if sqlDB, err := db.DB(); err == nil {
			_ = sqlDB.Close()
		}
	})
	return db, schema
}

// testDSN читает TEST_DATABASE_URL и проверяет защиту: переменная задана, это не рабочая база, имя базы
// оканчивается на _test.
func testDSN(t *testing.T) string {
	t.Helper()

	loadDotEnv()

	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		t.Fatal("TEST_DATABASE_URL не задан (ожидается в backend/.env или в окружении)")
	}
	if dsn == os.Getenv("DATABASE_URL") {
		t.Fatal("TEST_DATABASE_URL совпадает с DATABASE_URL — отказ работать с рабочей базой")
	}
	m := dbNameRe.FindStringSubmatch(dsn)
	if m == nil || !testDBNameRe.MatchString(m[1]) {
		t.Fatal("имя тестовой базы (dbname=...) в TEST_DATABASE_URL должно оканчиваться на _test")
	}
	return dsn
}

// lockTestDB берёт session-level advisory-лок на ОТДЕЛЬНОМ соединении,
// открытом только под лок. Через пул GORM брать лок нельзя: пул может
// отдать следующий запрос другому физическому соединению, и лок не защитит
// ничего. Лок живёт, пока жива сессия этого соединения; в t.Cleanup он
// снимается явно, а закрытие соединения — подстраховка.
func lockTestDB(t *testing.T, dsn string) {
	t.Helper()

	ctx, cancel := context.WithTimeout(context.Background(), lockWaitTimeout)
	defer cancel()

	conn, err := pgx.Connect(ctx, dsn)
	if err != nil {
		t.Fatalf("соединение для лока тестовой базы: %v", err)
	}
	if _, err := conn.Exec(ctx, "SELECT pg_advisory_lock($1)", testDBLockKey); err != nil {
		_ = conn.Close(context.Background())
		t.Fatalf("не удалось получить лок тестовой базы за %v: %v", lockWaitTimeout, err)
	}
	t.Cleanup(func() {
		bg := context.Background()
		_, _ = conn.Exec(bg, "SELECT pg_advisory_unlock($1)", testDBLockKey)
		_ = conn.Close(bg)
	})
}

// loadDotEnv ищет .env вверх от текущей директории до корня модуля
// (go test запускается в директории пакета, а не backend/).
func loadDotEnv() {
	dir, err := os.Getwd()
	if err != nil {
		return
	}
	for {
		if _, err := os.Stat(filepath.Join(dir, "go.mod")); err == nil {
			_ = godotenv.Load(filepath.Join(dir, ".env"))
			return
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			return
		}
		dir = parent
	}
}

// CreateClient создаёт клиента с АКТИВНОЙ подпиской (оплачено на 30 дней вперёд по Москве): иначе защищённые
// маршруты ответили бы 403, и тесты отчётов, ассистента и токенов проверяли бы не то. Для статусов expired и none
// есть SetPaidUntil.
func CreateClient(t *testing.T, db *gorm.DB, name, industry string) models.Client {
	t.Helper()
	paid := subscription.Today(time.Now()).AddDays(30).Time()
	client := models.Client{Name: name, Industry: industry, PaidUntil: &paid}
	if err := db.Create(&client).Error; err != nil {
		t.Fatalf("создание клиента: %v", err)
	}
	return client
}

// SetPaidUntil выставляет клиенту дату «оплачено до»; nil — подписка не оформлялась.
func SetPaidUntil(t *testing.T, db *gorm.DB, clientID uuid.UUID, d *subscription.Date) {
	t.Helper()
	var v any
	if d != nil {
		v = d.Time()
	}
	if err := db.Exec("UPDATE clients SET paid_until = ? WHERE id = ?", v, clientID).Error; err != nil {
		t.Fatalf("paid_until: %v", err)
	}
}

// CreateToken создаёт AuthToken и возвращает открытый токен.
// revoked=true — токен сразу отозван. Потолок срока (AbsoluteExpiresAt) — 365 дней от создания, но не
// раньше expiresAt: ограничение expires_at <= absolute_expires_at держит сама база.
func CreateToken(t *testing.T, db *gorm.DB, clientID uuid.UUID, expiresAt time.Time, revoked bool) string {
	t.Helper()
	plain, err := security.GenerateAuthToken()
	if err != nil {
		t.Fatalf("генерация токена: %v", err)
	}
	absolute := time.Now().Add(365 * 24 * time.Hour)
	if expiresAt.After(absolute) {
		absolute = expiresAt
	}
	tok := models.AuthToken{
		ClientID:          clientID,
		TokenHash:         security.Hash(plain, Pepper),
		ExpiresAt:         expiresAt,
		AbsoluteExpiresAt: absolute,
	}
	if revoked {
		now := time.Now()
		tok.RevokedAt = &now
	}
	if err := db.Create(&tok).Error; err != nil {
		t.Fatalf("создание токена: %v", err)
	}
	return plain
}

// CreateActivationCode создаёт код активации клиента с ролью label, действующий до expiresAt, и возвращает
// открытый код (с дефисами). В базе только хэш нормализованного кода, как у cmd/issuecode.
func CreateActivationCode(t *testing.T, db *gorm.DB, clientID uuid.UUID, label string, expiresAt time.Time) string {
	t.Helper()
	return CreateActivationCodeWithName(t, db, clientID, label, "", expiresAt)
}

// CreateActivationCodeWithName — то же, что CreateActivationCode, но с именем человека для приветствия (firstName уже
// нормализован; пустое — имя не указано). Имена в тестах только выдуманные.
func CreateActivationCodeWithName(t *testing.T, db *gorm.DB, clientID uuid.UUID, label, firstName string, expiresAt time.Time) string {
	t.Helper()
	plain, err := security.GenerateActivationCode()
	if err != nil {
		t.Fatalf("генерация кода активации: %v", err)
	}
	code := models.ActivationCode{
		ClientID:  clientID,
		CodeHash:  security.Hash(security.NormalizeActivationCode(plain), Pepper),
		Label:     label,
		FirstName: firstName,
		ExpiresAt: expiresAt,
	}
	if err := db.Create(&code).Error; err != nil {
		t.Fatalf("создание кода активации: %v", err)
	}
	return plain
}

// NewExtraConn открывает ещё один пул к той же тестовой базе (например, чтобы закрыть его и проверить
// поведение при сбое БД). Вызывать только в тесте, который уже взял базу через NewDB: лок не берёт,
// миграций и очистки не делает. Пул закрывается в t.Cleanup.
func NewExtraConn(t *testing.T) *gorm.DB {
	t.Helper()
	db, err := appdb.Connect(testDSN(t))
	if err != nil {
		t.Fatalf("дополнительное подключение к тестовой базе: %v", err)
	}
	t.Cleanup(func() {
		if sqlDB, err := db.DB(); err == nil {
			_ = sqlDB.Close()
		}
	})
	return db
}

// TokenTimes — моменты токена в виде SQL-выражений, которые считает база (например "now() + interval '1 day'").
// Пустая строка у LastUsed означает NULL.
type TokenTimes struct {
	Expires  string
	Absolute string
	LastUsed string
}

// CreateTokenWithTimes создаёт токен с заданными моментами (выражения вычисляет база) и возвращает открытый
// токен и id строки. Вместе с транзакцией (db может быть tx) даёт точные границы: now() внутри транзакции
// неизменен.
func CreateTokenWithTimes(t *testing.T, db *gorm.DB, clientID uuid.UUID, times TokenTimes, revoked bool) (string, uuid.UUID) {
	t.Helper()
	plain, err := security.GenerateAuthToken()
	if err != nil {
		t.Fatalf("генерация токена: %v", err)
	}
	lastUsed := "NULL"
	if times.LastUsed != "" {
		lastUsed = times.LastUsed
	}
	revokedAt := "NULL"
	if revoked {
		revokedAt = "now()"
	}
	id := uuid.New()
	q := "INSERT INTO auth_tokens (id, created_at, updated_at, client_id, token_hash, label, device_label, expires_at, absolute_expires_at, last_used_at, revoked_at) " +
		"VALUES (?, now(), now(), ?, ?, '', '', " + times.Expires + ", " + times.Absolute + ", " + lastUsed + ", " + revokedAt + ")"
	if err := db.Exec(q, id, clientID, security.Hash(plain, Pepper)).Error; err != nil {
		t.Fatalf("создание токена с заданными моментами: %v", err)
	}
	return plain, id
}
