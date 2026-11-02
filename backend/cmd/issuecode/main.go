// issuecode — CLI для ручного онбординга: создаёт клиента (если его ещё нет) и выдаёт одноразовый
// код активации на одного человека в его компании. Код действует 24 часа; в базу пишется только хэш
// нормализованного кода, сам код печатается в stdout один раз и больше нигде не сохраняется.
//
// Код другого человека, ранее выданные коды и токены клиента команда не трогает.
package main

import (
	"errors"
	"flag"
	"fmt"
	"log"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"assistant-backend/internal/config"
	"assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
)

// activationCodeTTL — срок действия кода активации.
const activationCodeTTL = 24 * time.Hour

func main() {
	name := flag.String("name", "", "имя клиента (обязательно)")
	industry := flag.String("industry", "", "сфера деятельности клиента")
	label := flag.String("label", "", "роль человека, которому выдаётся код, например «директор» (обязательно, до 64 символов, без ФИО)")
	flag.Parse()

	trimmedName := strings.TrimSpace(*name)
	if trimmedName == "" {
		log.Fatal("--name обязателен")
	}
	roleLabel, err := models.NormalizeLabel(*label, false)
	if err != nil {
		log.Fatalf("--label: %v", err)
	}

	cfg, err := config.Load()
	if err != nil {
		log.Fatalf("конфигурация: %v", err)
	}

	gormDB, err := db.Connect(cfg.DatabaseDSN)
	if err != nil {
		log.Fatalf("не удалось подключиться к базе: %v", err)
	}
	if err := db.Migrate(gormDB); err != nil {
		log.Fatalf("не удалось выполнить миграции: %v", err)
	}

	client, err := findOrCreateClient(gormDB, trimmedName, *industry)
	if err != nil {
		log.Fatalf("клиент: %v", err)
	}

	plainCode, expiresAt, err := issueActivationCode(gormDB, client.ID, roleLabel, cfg.AuthHashPepper, time.Now())
	if err != nil {
		log.Fatalf("выдача кода: %v", err)
	}

	fmt.Println("Код активации выдан. Он одноразовый и нигде не хранится в открытом виде — передайте его человеку лично или на видеозвонке и не оставляйте в логах/тикетах.")
	fmt.Printf("client_id:  %s\n", client.ID)
	fmt.Printf("label:      %s\n", roleLabel)
	fmt.Printf("действует до: %s\n", expiresAt.Format("2006-01-02 15:04 MST"))
	fmt.Printf("code:       %s\n", plainCode)
}

// issueActivationCode создаёт код активации клиента: хэш нормализованного кода и срок activationCodeTTL от now.
// Возвращает открытый код (с дефисами) и момент истечения. Других кодов и токенов клиента не трогает.
func issueActivationCode(gormDB *gorm.DB, clientID uuid.UUID, label, pepper string, now time.Time) (string, time.Time, error) {
	plainCode, err := security.GenerateActivationCode()
	if err != nil {
		return "", time.Time{}, fmt.Errorf("генерация кода: %w", err)
	}
	code := models.ActivationCode{
		ClientID:  clientID,
		CodeHash:  security.Hash(security.NormalizeActivationCode(plainCode), pepper),
		Label:     label,
		ExpiresAt: now.Add(activationCodeTTL),
	}
	if err := gormDB.Create(&code).Error; err != nil {
		return "", time.Time{}, err
	}
	return plainCode, code.ExpiresAt, nil
}

func findOrCreateClient(gormDB *gorm.DB, name, industry string) (models.Client, error) {
	var client models.Client
	// Silent-логгер на этот запрос: "not found" здесь — ожидаемый штатный
	// исход ("клиента ещё нет, создаём"), а не ошибка, которую стоит видеть в логе.
	quiet := gormDB.Session(&gorm.Session{Logger: gormDB.Logger.LogMode(logger.Silent)})
	err := quiet.Where("name = ?", name).First(&client).Error
	if err == nil {
		return client, nil
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return models.Client{}, err
	}

	client = models.Client{Name: name, Industry: industry}
	if err := gormDB.Create(&client).Error; err != nil {
		return models.Client{}, err
	}
	return client, nil
}
