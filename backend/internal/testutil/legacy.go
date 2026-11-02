package testutil

import (
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
)

// ВРЕМЕННО (вместе с db.PrepareLegacy): удалить после миграции рабочей dev-базы.

// LegacyCodeHash и LegacyTokenHash — выдуманные хэши строк старой схемы: тесты проверяют, что их значения
// не попадают в вывод команды.
const (
	LegacyCodeHash  = "legacy-code-hash-0001"
	LegacyTokenHash = "legacy-token-hash-000"
)

// CreateLegacySchema строит в базе db (временной схеме из NewSchemaDB) старый вид таблиц входа: таблицу
// clients новой формы, access_codes с частичным уникальным индексом idx_access_code_active_client и
// auth_tokens без новых колонок, и кладёт по одной строке в access_codes и по tokens строк в auth_tokens.
// Возвращает id клиента.
func CreateLegacySchema(t *testing.T, db *gorm.DB, tokens int) uuid.UUID {
	t.Helper()
	if err := db.AutoMigrate(&models.Client{}); err != nil {
		t.Fatalf("таблица clients: %v", err)
	}
	ddl := []string{
		`CREATE TABLE access_codes (
			id uuid PRIMARY KEY, created_at timestamptz, updated_at timestamptz,
			client_id uuid NOT NULL REFERENCES clients(id) ON DELETE CASCADE,
			code_hash varchar(64) NOT NULL, label varchar(255), revoked_at timestamptz)`,
		`CREATE UNIQUE INDEX idx_access_codes_code_hash ON access_codes (code_hash)`,
		`CREATE UNIQUE INDEX idx_access_code_active_client ON access_codes (client_id) WHERE revoked_at IS NULL`,
		`CREATE INDEX idx_access_codes_revoked_at ON access_codes (revoked_at)`,
		`CREATE TABLE auth_tokens (
			id uuid PRIMARY KEY, created_at timestamptz, updated_at timestamptz,
			client_id uuid NOT NULL REFERENCES clients(id) ON DELETE CASCADE,
			token_hash varchar(64) NOT NULL, expires_at timestamptz NOT NULL, revoked_at timestamptz)`,
		`CREATE UNIQUE INDEX idx_auth_tokens_token_hash ON auth_tokens (token_hash)`,
		`CREATE INDEX idx_auth_tokens_client_id ON auth_tokens (client_id)`,
		`CREATE INDEX idx_auth_tokens_expires_at ON auth_tokens (expires_at)`,
		`CREATE INDEX idx_auth_tokens_revoked_at ON auth_tokens (revoked_at)`,
	}
	for _, q := range ddl {
		if err := db.Exec(q).Error; err != nil {
			t.Fatalf("старая схема: %v\n%s", err, q)
		}
	}
	client := models.Client{Name: "Старый клиент"}
	if err := db.Create(&client).Error; err != nil {
		t.Fatalf("клиент: %v", err)
	}
	if err := db.Exec(`INSERT INTO access_codes (id, client_id, code_hash, label) VALUES (?, ?, ?, 'старый')`,
		uuid.New(), client.ID, LegacyCodeHash).Error; err != nil {
		t.Fatalf("старый код: %v", err)
	}
	for i := 0; i < tokens; i++ {
		if err := db.Exec(`INSERT INTO auth_tokens (id, client_id, token_hash, expires_at) VALUES (?, ?, ?, ?)`,
			uuid.New(), client.ID, LegacyTokenHash+string(rune('a'+i)), time.Now().Add(time.Hour)).Error; err != nil {
			t.Fatalf("старый токен: %v", err)
		}
	}
	return client.ID
}
