// Package testutil — хелперы интеграционных тестов на реальном Postgres.
package testutil

import (
	"os"
	"path/filepath"
	"regexp"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/joho/godotenv"
	"gorm.io/gorm"

	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
)

// Pepper — тестовый pepper (>= 32 символов).
const Pepper = "test-pepper-0123456789abcdef-0123456789"

var (
	dbNameRe     = regexp.MustCompile(`dbname=(\S+)`)
	testDBNameRe = regexp.MustCompile(`_test$`)
)

// NewDB подключается к базе из TEST_DATABASE_URL (не DATABASE_URL), мигрирует
// схему и очищает данные. Если переменная не задана — тест падает, а не
// пропускается. Защита: имя базы должно оканчиваться на _test, иначе
// TRUNCATE мог бы стереть рабочую базу.
func NewDB(t *testing.T) *gorm.DB {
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

	db, err := appdb.Connect(dsn)
	if err != nil {
		t.Fatalf("подключение к тестовой базе: %v", err)
	}
	t.Cleanup(func() {
		if sqlDB, err := db.DB(); err == nil {
			_ = sqlDB.Close()
		}
	})

	if err := appdb.Migrate(db); err != nil {
		t.Fatalf("миграции тестовой базы: %v", err)
	}
	if err := db.Exec("TRUNCATE TABLE clients CASCADE").Error; err != nil {
		t.Fatalf("очистка тестовой базы: %v", err)
	}
	return db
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

func CreateClient(t *testing.T, db *gorm.DB, name, industry string) models.Client {
	t.Helper()
	client := models.Client{Name: name, Industry: industry}
	if err := db.Create(&client).Error; err != nil {
		t.Fatalf("создание клиента: %v", err)
	}
	return client
}

// CreateToken создаёт AuthToken и возвращает открытый токен.
// revoked=true — токен сразу отозван.
func CreateToken(t *testing.T, db *gorm.DB, clientID uuid.UUID, expiresAt time.Time, revoked bool) string {
	t.Helper()
	plain, err := security.GenerateAuthToken()
	if err != nil {
		t.Fatalf("генерация токена: %v", err)
	}
	tok := models.AuthToken{
		ClientID:  clientID,
		TokenHash: security.Hash(plain, Pepper),
		ExpiresAt: expiresAt,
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
