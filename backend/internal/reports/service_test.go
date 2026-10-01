package reports

import (
	"context"
	"testing"
	"time"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/testutil"
)

func TestAsOfWithoutSnapshots(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент без данных", "Сфера")

	asOf, ok, err := (&Service{DB: db}).AsOf(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("AsOf: %v", err)
	}
	if ok || !asOf.IsZero() {
		t.Fatalf("ожидалось ok=false и нулевая дата, получено ok=%v, %v", ok, asOf)
	}
}

func TestAsOfIsLatestSnapshotDate(t *testing.T) {
	db, clientID, _ := seedDemo(t)

	asOf, ok, err := (&Service{DB: db}).AsOf(context.Background(), clientID)
	if err != nil {
		t.Fatalf("AsOf: %v", err)
	}
	if !ok || !asOf.Equal(demodata.AnchorToday) {
		t.Fatalf("AsOf = %v (ok=%v), ожидалось %v", asOf, ok, demodata.AnchorToday)
	}
}

// Снимок другого клиента, в том числе более свежий, не влияет на as_of.
func TestAsOfIgnoresOtherClients(t *testing.T) {
	db, demoID, _ := seedDemo(t)
	svc := &Service{DB: db}

	other := testutil.CreateClient(t, db, "Другой клиент", "Другая сфера")
	later := date(2026, time.October, 15)
	snapshot(t, db, other.ID, later, 1_000)

	asOf, _, err := svc.AsOf(context.Background(), demoID)
	if err != nil {
		t.Fatalf("AsOf: %v", err)
	}
	if !asOf.Equal(demodata.AnchorToday) {
		t.Fatalf("as_of демо-клиента изменился из-за чужого снимка: %v", asOf)
	}

	otherAsOf, ok, err := svc.AsOf(context.Background(), other.ID)
	if err != nil {
		t.Fatalf("AsOf другого клиента: %v", err)
	}
	if !ok || !otherAsOf.Equal(later) {
		t.Fatalf("as_of другого клиента = %v (ok=%v), ожидалось %v", otherAsOf, ok, later)
	}
}
