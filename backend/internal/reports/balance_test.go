package reports

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func TestDateMarshalsAsPlainDate(t *testing.T) {
	got, err := json.Marshal(newDate(time.Date(2026, time.September, 29, 15, 4, 0, 0, time.UTC)))
	if err != nil {
		t.Fatalf("Marshal: %v", err)
	}
	if string(got) != `"2026-09-29"` {
		t.Fatalf("дата в JSON: %s, ожидалось \"2026-09-29\"", got)
	}
}

// Опорные значения демо-датасета: остаток на сегодня 1 529 482 ₽, 30 дней
// назад (30.08.2026) — 1 660 410 ₽, то есть −130 928 ₽.
func TestBalanceDemoDataset(t *testing.T) {
	db, clientID, ds := seedDemo(t)
	svc := &Service{DB: db}

	r, err := svc.Balance(context.Background(), clientID)
	if err != nil {
		t.Fatalf("Balance: %v", err)
	}

	if r.AsOf == nil || !r.AsOf.Time().Equal(demodata.AnchorToday) {
		t.Fatalf("as_of = %v, ожидалось %v", r.AsOf, demodata.AnchorToday)
	}

	// Сверка с датасетом (независимо от SQL) и с опорным значением.
	byDate := map[time.Time]int64{}
	for _, b := range ds.Balances {
		byDate[day(b.Date)] = b.BalanceKopecks
	}
	wantBalance := byDate[demodata.AnchorToday]
	if r.BalanceKopecks != wantBalance {
		t.Errorf("остаток %d, в датасете %d", r.BalanceKopecks, wantBalance)
	}
	if r.BalanceKopecks != 152_948_200 {
		t.Errorf("остаток %d коп., ожидалось 1 529 482 ₽ (152 948 200 коп.)", r.BalanceKopecks)
	}

	if len(r.History) != 30 {
		t.Fatalf("в графике %d точек, ожидалось 30", len(r.History))
	}
	if first := r.History[0].Date.Time(); !first.Equal(date(2026, time.August, 31)) {
		t.Errorf("график начинается с %v, ожидалось 2026-08-31", first)
	}
	if last := r.History[29].Date.Time(); !last.Equal(demodata.AnchorToday) {
		t.Errorf("график заканчивается на %v, ожидалось %v", last, demodata.AnchorToday)
	}
	for i, p := range r.History {
		if i > 0 && !p.Date.Time().After(r.History[i-1].Date.Time()) {
			t.Errorf("график не по возрастанию на точке %d", i)
		}
		if want := byDate[p.Date.Time()]; p.BalanceKopecks != want {
			t.Errorf("точка %v: %d, в датасете %d", p.Date.Time(), p.BalanceKopecks, want)
		}
	}

	if r.Change30dKopecks == nil {
		t.Fatal("изменение за 30 дней не посчитано")
	}
	wantChange := wantBalance - byDate[demodata.AnchorToday.AddDate(0, 0, -30)]
	if *r.Change30dKopecks != wantChange {
		t.Errorf("изменение %d, по датасету %d", *r.Change30dKopecks, wantChange)
	}
	if *r.Change30dKopecks != -13_092_800 {
		t.Errorf("изменение %d коп., ожидалось −130 928 ₽ (−13 092 800 коп.)", *r.Change30dKopecks)
	}
}

func TestBalanceJSONShape(t *testing.T) {
	db, clientID, _ := seedDemo(t)

	r, err := (&Service{DB: db}).Balance(context.Background(), clientID)
	if err != nil {
		t.Fatalf("Balance: %v", err)
	}
	raw, err := json.Marshal(r)
	if err != nil {
		t.Fatalf("Marshal: %v", err)
	}

	var got struct {
		AsOf    string `json:"as_of"`
		History []struct {
			Date string `json:"date"`
		} `json:"history"`
	}
	if err := json.Unmarshal(raw, &got); err != nil {
		t.Fatalf("Unmarshal: %v", err)
	}
	if got.AsOf != "2026-09-29" || got.History[0].Date != "2026-08-31" {
		t.Fatalf("неверный формат дат: as_of=%q, history[0].date=%q", got.AsOf, got.History[0].Date)
	}
}

func TestBalanceEmptyClient(t *testing.T) {
	db := testutil.NewDB(t)
	empty := testutil.CreateClient(t, db, "Клиент без данных", "Сфера")

	r, err := (&Service{DB: db}).Balance(context.Background(), empty.ID)
	if err != nil {
		t.Fatalf("Balance: %v", err)
	}

	if r.AsOf != nil || r.BalanceKopecks != 0 || r.Change30dKopecks != nil || r.History == nil || len(r.History) != 0 {
		t.Fatalf("пустое состояние: %+v", r)
	}
	raw, err := json.Marshal(r)
	if err != nil {
		t.Fatalf("Marshal: %v", err)
	}
	for _, want := range []string{`"as_of":null`, `"change_30d_kopecks":null`, `"history":[]`} {
		if !strings.Contains(string(raw), want) {
			t.Errorf("в JSON нет %s: %s", want, raw)
		}
	}
}

// Данные другого клиента, в том числе более свежие, не влияют на результат.
func TestBalanceIgnoresOtherClients(t *testing.T) {
	db, demoID, _ := seedDemo(t)
	svc := &Service{DB: db}

	before, err := svc.Balance(context.Background(), demoID)
	if err != nil {
		t.Fatalf("Balance: %v", err)
	}

	other := testutil.CreateClient(t, db, "Другой клиент", "Другая сфера")
	snapshot(t, db, other.ID, date(2026, time.October, 15), 99_900)

	after, err := svc.Balance(context.Background(), demoID)
	if err != nil {
		t.Fatalf("Balance: %v", err)
	}
	if before.BalanceKopecks != after.BalanceKopecks || !after.AsOf.Time().Equal(demodata.AnchorToday) ||
		len(before.History) != len(after.History) {
		t.Fatalf("данные другого клиента изменили отчёт: было %+v, стало %+v", before, after)
	}

	got, err := svc.Balance(context.Background(), other.ID)
	if err != nil {
		t.Fatalf("Balance другого клиента: %v", err)
	}
	if got.AsOf == nil || !got.AsOf.Time().Equal(date(2026, time.October, 15)) ||
		got.BalanceKopecks != 99_900 || len(got.History) != 1 || got.Change30dKopecks != nil {
		t.Fatalf("отчёт другого клиента: %+v", got)
	}
}

func TestBalanceChangeNeedsSnapshotExactly30DaysEarlier(t *testing.T) {
	asOf := date(2026, time.September, 29)

	t.Run("снимка 30 дней назад нет — изменение не считается", func(t *testing.T) {
		db := testutil.NewDB(t)
		c := testutil.CreateClient(t, db, "Клиент", "Сфера")
		for i, days := range []int{2, 1, 0} {
			snapshot(t, db, c.ID, asOf.AddDate(0, 0, -days), int64(100_000+i*1_000))
		}

		r, err := (&Service{DB: db}).Balance(context.Background(), c.ID)
		if err != nil {
			t.Fatalf("Balance: %v", err)
		}
		if r.Change30dKopecks != nil {
			t.Errorf("изменение %d, ожидалось nil", *r.Change30dKopecks)
		}
		if len(r.History) != 3 {
			t.Errorf("в графике %d точек, ожидалось 3", len(r.History))
		}
	})

	t.Run("пропуски в графике сохраняются, изменение считается", func(t *testing.T) {
		db := testutil.NewDB(t)
		c := testutil.CreateClient(t, db, "Клиент", "Сфера")
		snapshot(t, db, c.ID, asOf.AddDate(0, 0, -45), 50_000) // вне окна
		snapshot(t, db, c.ID, asOf.AddDate(0, 0, -30), 100_000)
		snapshot(t, db, c.ID, asOf, 130_000)

		r, err := (&Service{DB: db}).Balance(context.Background(), c.ID)
		if err != nil {
			t.Fatalf("Balance: %v", err)
		}
		if r.Change30dKopecks == nil || *r.Change30dKopecks != 30_000 {
			t.Errorf("изменение %v, ожидалось 30 000", r.Change30dKopecks)
		}
		// В график (30 дней) попадает только as_of: точка 30 дней назад —
		// на границе окна и в график не входит, 45 дней назад — тем более.
		if len(r.History) != 1 || r.History[0].BalanceKopecks != 130_000 {
			t.Errorf("график: %+v, ожидалась одна точка as_of", r.History)
		}
	})
}

func snapshot(t *testing.T, db *gorm.DB, clientID uuid.UUID, d time.Time, balance int64) {
	t.Helper()
	if err := db.Create(&models.BalanceSnapshot{ClientID: clientID, Date: d, BalanceKopecks: balance}).Error; err != nil {
		t.Fatalf("снимок остатка: %v", err)
	}
}
