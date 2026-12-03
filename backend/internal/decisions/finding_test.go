package decisions

import (
	"context"
	"testing"
	"time"

	"assistant-backend/internal/control"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Статус находки ставится по тем же ключам, что и считает сервис находок: порог мелких долгов приходит из общей настройки.
func TestSetFindingStatusUsesTheSameKeysAsTheFindingsService(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Статусы", "")
	asOf := time.Date(2026, 9, 30, 0, 0, 0, 0, time.UTC)
	db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: asOf, BalanceKopecks: 1})
	due := asOf.AddDate(0, 0, -300)
	db.Create(&models.Receivable{ClientID: c.ID, CounterpartyName: "Покупатель 009", AmountKopecks: 500_00, DueDate: &due})
	const smallKey = "old_receivable|small|"
	const perCustomerKey = "old_receivable|Покупатель 009|"
	ctx := context.Background()

	withMin := &Service{DB: db, Control: control.Config{MinDebtKopecks: 1000_00}}
	if err := withMin.SetFindingStatus(ctx, c.ID, smallKey, control.StatusHidden); err != nil {
		t.Errorf("группа мелких при пороге 1000 ₽: %v", err)
	}
	if err := withMin.SetFindingStatus(ctx, c.ID, perCustomerKey, control.StatusHidden); err != ErrNotFound {
		t.Errorf("отдельной находки на мелкий долг при пороге нет: %v", err)
	}
	// без порога наоборот: группы мелких нет, находка отдельная
	noMin := &Service{DB: db}
	if err := noMin.SetFindingStatus(ctx, c.ID, smallKey, control.StatusHidden); err != ErrNotFound {
		t.Errorf("группа мелких без порога: %v", err)
	}
	if err := noMin.SetFindingStatus(ctx, c.ID, perCustomerKey, control.StatusChecked); err != nil {
		t.Errorf("отдельная находка без порога: %v", err)
	}
	if err := noMin.SetFindingStatus(ctx, c.ID, perCustomerKey, "bogus"); err != ErrInvalidStatus {
		t.Errorf("неверный статус: %v", err)
	}
}
