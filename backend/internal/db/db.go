package db

import (
	"gorm.io/driver/postgres"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
)

func Connect(dsn string) (*gorm.DB, error) {
	return gorm.Open(postgres.Open(dsn), &gorm.Config{})
}

func Migrate(db *gorm.DB) error {
	return db.AutoMigrate(models.AllModels()...)
}
