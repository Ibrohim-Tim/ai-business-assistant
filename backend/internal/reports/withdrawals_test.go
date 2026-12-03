package reports

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func withdrawal(t *testing.T, db *gorm.DB, clientID uuid.UUID, month time.Time, kind string, amount int64) {
	t.Helper()
	if err := db.Create(&models.CashWithdrawal{ClientID: clientID, Month: month, Kind: kind, AmountKopecks: amount}).Error; err != nil {
		t.Fatalf("изъятие: %v", err)
	}
}

func withdrawalClient(t *testing.T) (*gorm.DB, uuid.UUID) {
	t.Helper()
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Изъятия", "")
	snapshot(t, db, c.ID, date(2026, 5, 31), 100)
	snapshot(t, db, c.ID, date(2026, 6, 15), 100) // as_of 15 июня: июнь неполный
	return db, c.ID
}

func TestWithdrawalsEmptyForClientWithoutRows(t *testing.T) {
	db, id := withdrawalClient(t)
	rep, err := (&Service{DB: db}).Withdrawals(context.Background(), id, "")
	if err != nil {
		t.Fatal(err)
	}
	if rep.Shown || rep.TotalKopecks != 0 || rep.WindowTotalKopecks != 0 || rep.Headline != "" || len(rep.Kinds) != 0 || len(rep.Months) != 12 {
		t.Errorf("пустой клиент: %+v", rep)
	}
}

func TestWithdrawalsPeriodWindowAndSeries(t *testing.T) {
	db, id := withdrawalClient(t)
	// 2026-03 вне окна из трёх месяцев, 04–06 внутри; прочие движения в отчёт не входят
	withdrawal(t, db, id, date(2026, 3, 1), models.WithdrawalCashNotBooked, 7_000_00)
	withdrawal(t, db, id, date(2026, 4, 1), models.WithdrawalCashNotBooked, 1_000_00)
	withdrawal(t, db, id, date(2026, 5, 1), models.WithdrawalCashNotBooked, 2_000_00)
	withdrawal(t, db, id, date(2026, 6, 1), models.WithdrawalCashNotBooked, 300_00)
	withdrawal(t, db, id, date(2026, 6, 1), models.WithdrawalOwnerPayout, 50_00)
	withdrawal(t, db, id, date(2026, 6, 1), models.WithdrawalOtherMovement, 9_999_00)
	rep, err := (&Service{DB: db}).Withdrawals(context.Background(), id, "")
	if err != nil {
		t.Fatal(err)
	}
	if rep.TotalKopecks != 350_00 || rep.WindowTotalKopecks != 3_350_00 || !rep.Shown {
		t.Errorf("период %d, окно %d, показано %v", rep.TotalKopecks, rep.WindowTotalKopecks, rep.Shown)
	}
	if len(rep.Kinds) != 2 || rep.Kinds[0].Kind != models.WithdrawalCashNotBooked || rep.Kinds[0].AmountKopecks != 300_00 || rep.Kinds[1].AmountKopecks != 50_00 {
		t.Errorf("виды: %+v", rep.Kinds)
	}
	if len(rep.Months) != 12 || rep.Months[11].Key != "2026-06" || rep.Months[11].AmountKopecks != 350_00 || rep.Months[8].Key != "2026-03" || rep.Months[8].AmountKopecks != 7_000_00 {
		t.Errorf("ряд: %+v", rep.Months)
	}
	if want := "Изъято из кассы за 3\u00a0месяца: 3\u00a0тыс.\u00a0\u20bd"; rep.Headline != want {
		t.Errorf("строка %q, ожидалось %q", rep.Headline, want)
	}
	if rep.Explanation != WithdrawalsExplanation {
		t.Errorf("пояснение: %q", rep.Explanation)
	}
}

func TestWithdrawalsNegativeNetIsPaidIn(t *testing.T) {
	db, id := withdrawalClient(t)
	withdrawal(t, db, id, date(2026, 6, 1), models.WithdrawalCashNotBooked, -2_000_00)
	rep, err := (&Service{DB: db}).Withdrawals(context.Background(), id, "")
	if err != nil {
		t.Fatal(err)
	}
	if !rep.Shown || rep.WindowTotalKopecks != -2_000_00 || !strings.HasPrefix(rep.Headline, "Внесено в кассу за 3\u00a0месяца: ") || strings.Contains(rep.Headline, "-") || strings.Contains(rep.Headline, "−") {
		t.Errorf("нетто со знаком минус: %+v", rep)
	}
}

func TestWithdrawalsRejectsBadPeriodAndIsolatesClients(t *testing.T) {
	db, id := withdrawalClient(t)
	other := testutil.CreateClient(t, db, "Чужой", "")
	snapshot(t, db, other.ID, date(2026, 6, 15), 1)
	withdrawal(t, db, other.ID, date(2026, 6, 1), models.WithdrawalCashNotBooked, 123_00)
	svc := &Service{DB: db}
	if _, err := svc.Withdrawals(context.Background(), id, "2026-13"); err != ErrInvalidPeriod {
		t.Errorf("неверный период: %v", err)
	}
	rep, err := svc.Withdrawals(context.Background(), id, "")
	if err != nil || rep.Shown || rep.TotalKopecks != 0 {
		t.Errorf("чужие изъятия попали в отчёт: %+v %v", rep, err)
	}
}

func TestWithdrawalsWithoutSnapshotsAreEmptyNotZeroPeriod(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Без снимков", "")
	rep, err := (&Service{DB: db}).Withdrawals(context.Background(), c.ID, "")
	if err != nil || rep.AsOf != nil || rep.Period != nil || rep.Shown {
		t.Errorf("без снимков: %+v %v", rep, err)
	}
}

func TestBalanceChartCarriesWithdrawalsNoteOnlyWhenNonZero(t *testing.T) {
	db, id := withdrawalClient(t)
	svc := &Service{DB: db}
	chart, err := svc.ChartBalanceSeries(context.Background(), id, "", 6)
	if err != nil || chart.WithdrawalsNote != nil {
		t.Fatalf("без изъятий примечание есть: %+v %v", chart.WithdrawalsNote, err)
	}
	withdrawal(t, db, id, date(2026, 1, 1), models.WithdrawalCashNotBooked, 5_000_00)  // январь за пределами ряда из 6 месяцев (янв–июнь: окно включает январь)
	withdrawal(t, db, id, date(2025, 12, 1), models.WithdrawalCashNotBooked, 9_000_00) // декабрь вне ряда
	chart, err = svc.ChartBalanceSeries(context.Background(), id, "", 6)
	if err != nil {
		t.Fatal(err)
	}
	if chart.WithdrawalsNote == nil || chart.WithdrawalsNote.TotalKopecks != 5_000_00 || !strings.Contains(chart.WithdrawalsNote.Text, WithdrawalsExplanation) || !strings.HasPrefix(chart.WithdrawalsNote.Text, "Изъято из кассы за период ряда: ") {
		t.Errorf("примечание: %+v", chart.WithdrawalsNote)
	}
}

func TestWithdrawalsShownByWindowNotByPeriodMonth(t *testing.T) {
	db, id := withdrawalClient(t)
	withdrawal(t, db, id, date(2026, 4, 1), models.WithdrawalCashNotBooked, 800_00) // в окне из трёх месяцев, июнь пуст
	rep, err := (&Service{DB: db}).Withdrawals(context.Background(), id, "")
	if err != nil {
		t.Fatal(err)
	}
	if rep.TotalKopecks != 0 || rep.WindowTotalKopecks != 800_00 || !rep.Shown || rep.Headline == "" {
		t.Errorf("период пуст, окно нет: %+v", rep)
	}
}

func TestBalanceChartNoteIgnoresOtherMovementsAndForeignClientsAndKeepsNegative(t *testing.T) {
	db, id := withdrawalClient(t)
	other := testutil.CreateClient(t, db, "Чужой", "")
	snapshot(t, db, other.ID, date(2026, 6, 15), 1)
	withdrawal(t, db, id, date(2026, 5, 1), models.WithdrawalOtherMovement, 9_000_00)
	withdrawal(t, db, other.ID, date(2026, 5, 1), models.WithdrawalCashNotBooked, 7_000_00)
	svc := &Service{DB: db}
	chart, err := svc.ChartBalanceSeries(context.Background(), id, "", 6)
	if err != nil || chart.WithdrawalsNote != nil {
		t.Fatalf("прочие движения или чужие строки дали примечание: %+v %v", chart.WithdrawalsNote, err)
	}
	withdrawal(t, db, id, date(2026, 5, 1), models.WithdrawalCashNotBooked, -1_500_00)
	chart, err = svc.ChartBalanceSeries(context.Background(), id, "", 6)
	if err != nil || chart.WithdrawalsNote == nil {
		t.Fatalf("отрицательное нетто: примечания нет (%v)", err)
	}
	if chart.WithdrawalsNote.TotalKopecks != -1_500_00 || !strings.HasPrefix(chart.WithdrawalsNote.Text, "Внесено в кассу за период ряда: ") {
		t.Errorf("примечание: %+v", chart.WithdrawalsNote)
	}
}
