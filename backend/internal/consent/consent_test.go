package consent

import (
	"context"
	"testing"
	"time"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func TestCloudConsentLifecycle(t *testing.T) {
	db := testutil.NewDB(t)
	a := testutil.CreateClient(t, db, "Согласие А", "")
	b := testutil.CreateClient(t, db, "Согласие Б", "")
	at := time.Date(2026, 12, 3, 9, 0, 0, 0, time.UTC)
	s := &Service{DB: db, Now: func() time.Time { return at }}
	ctx := context.Background()

	if ok, err := s.Given(ctx, a.ID); err != nil || ok {
		t.Fatalf("без записи не дано: %v %v", ok, err)
	}
	if err := s.SetCloud(ctx, a.ID, true, "другая"); err != ErrVersionMismatch {
		t.Fatalf("чужая версия: %v", err)
	}
	if err := s.SetCloud(ctx, a.ID, true, CloudTextVersion); err != nil {
		t.Fatal(err)
	}
	st, _ := s.Cloud(ctx, a.ID)
	if !st.Given || st.RequiredVersion != CloudTextVersion || st.ChangedAt == nil || *st.ChangedAt != "2026-12-03T09:00:00Z" {
		t.Errorf("состояние: %+v", st)
	}
	if ok, _ := s.Given(ctx, b.ID); ok {
		t.Error("согласие А дало согласие Б")
	}
	// после правки текста прежнее согласие не действует
	db.Model(&models.ClientConsent{}).Where("client_id = ?", a.ID).Update("text_version", "прежний-текст")
	if ok, _ := s.Given(ctx, a.ID); ok {
		t.Error("согласие на прежний текст считается данным")
	}
	// отзыв без версии
	if err := s.SetCloud(ctx, a.ID, false, ""); err != nil {
		t.Fatal(err)
	}
	if ok, _ := s.Given(ctx, a.ID); ok {
		t.Error("после отзыва согласие осталось")
	}
}
