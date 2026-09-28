// issuecode — CLI для ручного онбординга клиента: создаёт клиента (если
// его ещё нет) и выдаёт новый код доступа. В базу пишется только хэш кода,
// сам код печатается в stdout один раз и больше нигде не сохраняется.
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

func main() {
	name := flag.String("name", "", "имя клиента (обязательно)")
	industry := flag.String("industry", "", "сфера деятельности клиента")
	label := flag.String("label", "", "метка кода доступа (например, дата онбординга)")
	revokeTokens := flag.Bool("revoke-tokens", true, "отозвать все активные токены клиента при переиздании кода")
	flag.Parse()

	trimmedName := strings.TrimSpace(*name)
	if trimmedName == "" {
		log.Fatal("--name обязателен")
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

	plainCode, err := security.GenerateAccessCode()
	if err != nil {
		log.Fatalf("генерация кода: %v", err)
	}
	codeHash := security.Hash(plainCode, cfg.AuthHashPepper)

	err = gormDB.Transaction(func(tx *gorm.DB) error {
		if err := revokeActiveAccessCode(tx, client.ID); err != nil {
			return err
		}
		if *revokeTokens {
			if err := revokeActiveAuthTokens(tx, client.ID); err != nil {
				return err
			}
		}
		accessCode := models.AccessCode{
			ClientID: client.ID,
			CodeHash: codeHash,
			Label:    *label,
		}
		return tx.Create(&accessCode).Error
	})
	if err != nil {
		log.Fatalf("выдача кода: %v", err)
	}

	fmt.Println("Код доступа выдан. Он больше нигде не хранится в открытом виде — сохраните его сейчас и не оставляйте в логах/тикетах.")
	fmt.Printf("client_id: %s\n", client.ID)
	fmt.Printf("code:      %s\n", plainCode)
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

func revokeActiveAccessCode(tx *gorm.DB, clientID uuid.UUID) error {
	now := time.Now()
	return tx.Model(&models.AccessCode{}).
		Where("client_id = ? AND revoked_at IS NULL", clientID).
		Update("revoked_at", now).Error
}

func revokeActiveAuthTokens(tx *gorm.DB, clientID uuid.UUID) error {
	now := time.Now()
	return tx.Model(&models.AuthToken{}).
		Where("client_id = ? AND revoked_at IS NULL", clientID).
		Update("revoked_at", now).Error
}
