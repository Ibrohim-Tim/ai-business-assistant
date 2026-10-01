package reports

import (
	"testing"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// seedDemo поднимает тестовую БД, записывает демо-датасет и возвращает базу,
// ID демо-клиента и сам датасет — эталон для независимой сверки результатов
// запросов с тем, что было записано.
func seedDemo(t *testing.T) (*gorm.DB, uuid.UUID, demodata.Dataset) {
	t.Helper()

	db := testutil.NewDB(t)
	ds := demodata.Generate()
	if _, err := demodata.Seed(db, ds, false); err != nil {
		t.Fatalf("запись демо-датасета: %v", err)
	}

	var client models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&client).Error; err != nil {
		t.Fatalf("демо-клиент не найден: %v", err)
	}
	return db, client.ID, ds
}
