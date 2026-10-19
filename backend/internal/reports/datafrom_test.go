package reports

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// «Первый день данных» (data_from) — дата первого снимка остатка клиента: с неё данные есть, раньше нет.
// Операции (доходы, расходы) с более ранней датой её не сдвигают. Нет снимков — данных нет вообще.

func ymd(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 0, 0, 0, 0, time.UTC) }

func seedDataFromClient(t *testing.T, db *gorm.DB, name string, snapshotDates ...time.Time) models.Client {
	t.Helper()
	client := testutil.CreateClient(t, db, name, "Тест")
	for _, d := range snapshotDates {
		if err := db.Create(&models.BalanceSnapshot{ClientID: client.ID, Date: d, BalanceKopecks: 100_000_00}).Error; err != nil {
			t.Fatalf("снимок: %v", err)
		}
	}
	return client
}

func TestDataFromIsTheFirstSnapshotDate(t *testing.T) {
	db := testutil.NewDB(t)
	client := seedDataFromClient(t, db, "Первый", ymd(2026, time.September, 10), ymd(2026, time.March, 20), ymd(2026, time.September, 29))
	// операции раньше первого снимка первый день данных не сдвигают
	if err := db.Create(&models.Expense{ClientID: client.ID, Category: "Аренда", AmountKopecks: 5_000_00, Date: ymd(2026, time.March, 5)}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.Income{ClientID: client.ID, Category: "Продажи", AmountKopecks: 9_000_00, Date: ymd(2026, time.February, 1)}).Error; err != nil {
		t.Fatal(err)
	}
	got, ok, err := (&Service{DB: db}).DataFrom(context.Background(), client.ID)
	if err != nil || !ok || !got.Equal(ymd(2026, time.March, 20)) {
		t.Errorf("DataFrom = %v, %v, %v; ожидалось 2026-03-20, true, nil", got, ok, err)
	}
}

func TestDataFromWithoutSnapshots(t *testing.T) {
	db := testutil.NewDB(t)
	client := seedDataFromClient(t, db, "Без снимков")
	if err := db.Create(&models.Expense{ClientID: client.ID, Category: "Аренда", AmountKopecks: 5_000_00, Date: ymd(2026, time.March, 5)}).Error; err != nil {
		t.Fatal(err)
	}
	got, ok, err := (&Service{DB: db}).DataFrom(context.Background(), client.ID)
	if err != nil || ok || !got.IsZero() {
		t.Errorf("DataFrom = %v, %v, %v; ожидалось нулевая дата, false, nil", got, ok, err)
	}
}

func TestDataFromIgnoresOtherClients(t *testing.T) {
	db := testutil.NewDB(t)
	mine := seedDataFromClient(t, db, "Мой", ymd(2026, time.September, 10))
	seedDataFromClient(t, db, "Чужой", ymd(2026, time.January, 1))
	got, ok, err := (&Service{DB: db}).DataFrom(context.Background(), mine.ID)
	if err != nil || !ok || !got.Equal(ymd(2026, time.September, 10)) {
		t.Errorf("DataFrom = %v, %v, %v; ожидалось 2026-09-10 (снимки чужого клиента не в счёт)", got, ok, err)
	}
}

// Отчёты о расходах и прибыли отдают data_from; нет данных — null.
func TestReportsCarryDataFrom(t *testing.T) {
	db := testutil.NewDB(t)
	client := seedDataFromClient(t, db, "Клиент", ymd(2026, time.March, 20), ymd(2026, time.September, 29))
	empty := seedDataFromClient(t, db, "Пустой")
	s := &Service{DB: db}
	ctx := context.Background()

	expenses, err := s.Expenses(ctx, client.ID, "this_month")
	if err != nil {
		t.Fatal(err)
	}
	profit, err := s.Profit(ctx, client.ID, "this_month")
	if err != nil {
		t.Fatal(err)
	}
	for name, df := range map[string]*Date{"расходы": expenses.DataFrom, "прибыль": profit.DataFrom} {
		if df == nil || !df.Time().Equal(ymd(2026, time.March, 20)) {
			t.Errorf("%s: data_from = %v, ожидалось 2026-03-20", name, df)
		}
	}
	for name, v := range map[string]any{"расходы": expenses, "прибыль": profit} {
		b, _ := json.Marshal(v)
		if !strings.Contains(string(b), `"data_from":"2026-03-20"`) {
			t.Errorf("%s: в JSON нет data_from: %s", name, b)
		}
	}

	noExpenses, err := s.Expenses(ctx, empty.ID, "this_month")
	if err != nil {
		t.Fatal(err)
	}
	noProfit, err := s.Profit(ctx, empty.ID, "this_month")
	if err != nil {
		t.Fatal(err)
	}
	if noExpenses.DataFrom != nil || noProfit.DataFrom != nil {
		t.Errorf("без данных data_from должен быть nil: %v и %v", noExpenses.DataFrom, noProfit.DataFrom)
	}
	for name, v := range map[string]any{"расходы": noExpenses, "прибыль": noProfit} {
		b, _ := json.Marshal(v)
		if !strings.Contains(string(b), `"data_from":null`) {
			t.Errorf("%s: без данных в JSON должно быть \"data_from\":null: %s", name, b)
		}
	}
}
