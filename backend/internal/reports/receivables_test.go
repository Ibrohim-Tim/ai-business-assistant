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

func receivable(t *testing.T, db *gorm.DB, clientID uuid.UUID, name string, amount int64, due *time.Time) {
	t.Helper()
	err := db.Create(&models.Receivable{
		ClientID: clientID, CounterpartyName: name, AmountKopecks: amount, DueDate: due,
	}).Error
	if err != nil {
		t.Fatalf("дебиторка: %v", err)
	}
}

func dueDate(y int, m time.Month, d int) *time.Time {
	v := date(y, m, d)
	return &v
}

// Опорные значения демо-датасета: дебиторка 1 800 000 ₽, просрочено 920 000 ₽
// (СтройАльянс 62 дня, Крылов 35, Домовой 7), более 30 дней — 825 000 ₽,
// более 60 дней — 640 000 ₽, доля риска 825/1800 = 4583 б. п.
func TestReceivablesDemoDataset(t *testing.T) {
	db, clientID, ds := seedDemo(t)

	r, err := (&Service{DB: db}).Receivables(context.Background(), clientID)
	if err != nil {
		t.Fatalf("Receivables: %v", err)
	}

	if r.AsOf == nil || !r.AsOf.Time().Equal(demodata.AnchorToday) {
		t.Fatalf("as_of = %v, ожидалось %v", r.AsOf, demodata.AnchorToday)
	}

	// Независимая сверка с датасетом.
	var wantTotal, wantOverdue, wantOverdue30, wantOverdue60 int64
	for _, x := range ds.Receivables {
		wantTotal += x.AmountKopecks
		days := DaysBetween(*x.DueDate, demodata.AnchorToday)
		if days > 0 {
			wantOverdue += x.AmountKopecks
		}
		if days > 30 {
			wantOverdue30 += x.AmountKopecks
		}
		if days > 60 {
			wantOverdue60 += x.AmountKopecks
		}
	}
	if r.TotalKopecks != wantTotal || *r.OverdueKopecks != wantOverdue ||
		*r.Overdue30Kopecks != wantOverdue30 || *r.Overdue60Kopecks != wantOverdue60 {
		t.Errorf("итоги %d / %d / %d / %d не совпали с датасетом %d / %d / %d / %d",
			r.TotalKopecks, *r.OverdueKopecks, *r.Overdue30Kopecks, *r.Overdue60Kopecks,
			wantTotal, wantOverdue, wantOverdue30, wantOverdue60)
	}

	// Опорные значения.
	if r.TotalKopecks != 180_000_000 || *r.OverdueKopecks != 92_000_000 ||
		*r.Overdue30Kopecks != 82_500_000 || *r.Overdue60Kopecks != 64_000_000 {
		t.Errorf("опорные значения: всего %d, просрочено %d, >30 %d, >60 %d",
			r.TotalKopecks, *r.OverdueKopecks, *r.Overdue30Kopecks, *r.Overdue60Kopecks)
	}
	if *r.RiskShareBps != 4583 {
		t.Errorf("доля риска %d б. п., ожидалось 4583", *r.RiskShareBps)
	}

	wantItems := []struct {
		name   string
		days   int
		bucket string
	}{
		{"ООО «СтройАльянс»", 62, BucketOverdue60Plus},
		{"ИП Крылов А.В.", 35, BucketOverdue31to60},
		{"ООО «Домовой»", 7, BucketOverdue1to30},
		{"ООО «Меридиан»", 0, BucketCurrent},   // 420 000
		{"АО «Ремстрой-Юг»", 0, BucketCurrent}, // 310 000
		{"ИП Соколова Н.Г.", 0, BucketCurrent}, // 150 000
	}
	if len(r.Items) != len(wantItems) {
		t.Fatalf("строк %d, ожидалось %d", len(r.Items), len(wantItems))
	}
	for i, w := range wantItems {
		got := r.Items[i]
		if got.Counterparty != w.name || got.DaysOverdue == nil || *got.DaysOverdue != w.days || got.Bucket != w.bucket {
			t.Errorf("строка %d: %+v, ожидалось %s, %d дн., %s", i, got, w.name, w.days, w.bucket)
		}
	}
}

// Граница каждой корзины: в день срока долг ещё не просрочен, 30 дней — ещё
// первая корзина, 31 — вторая, 60 — ещё вторая, 61 — последняя.
func TestReceivablesBucketBoundaries(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)

	cases := []struct {
		name   string
		due    *time.Time
		days   int
		bucket string
	}{
		{"В день срока", dueDate(2026, time.September, 29), 0, BucketCurrent},
		{"Срок завтра", dueDate(2026, time.September, 30), 0, BucketCurrent},
		{"1 день", dueDate(2026, time.September, 28), 1, BucketOverdue1to30},
		{"30 дней", dueDate(2026, time.August, 30), 30, BucketOverdue1to30},
		{"31 день", dueDate(2026, time.August, 29), 31, BucketOverdue31to60},
		{"60 дней", dueDate(2026, time.July, 31), 60, BucketOverdue31to60},
		{"61 день", dueDate(2026, time.July, 30), 61, BucketOverdue60Plus},
	}
	for _, tc := range cases {
		receivable(t, db, c.ID, tc.name, 100, tc.due)
	}

	r, err := (&Service{DB: db}).Receivables(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("Receivables: %v", err)
	}

	byName := map[string]ReceivableItem{}
	for _, it := range r.Items {
		byName[it.Counterparty] = it
	}
	for _, tc := range cases {
		got := byName[tc.name]
		if got.DaysOverdue == nil || *got.DaysOverdue != tc.days || got.Bucket != tc.bucket {
			t.Errorf("%s: %+v, ожидалось %d дн., %s", tc.name, got, tc.days, tc.bucket)
		}
	}
	// 1, 30, 31, 60, 61 дней просрочены; >30: 31, 60, 61; >60: 61.
	if *r.OverdueKopecks != 500 || *r.Overdue30Kopecks != 300 || *r.Overdue60Kopecks != 100 {
		t.Errorf("итоги просрочки %d / %d / %d, ожидалось 500 / 300 / 100",
			*r.OverdueKopecks, *r.Overdue30Kopecks, *r.Overdue60Kopecks)
	}
}

func TestReceivablesWithoutDueDate(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
	receivable(t, db, c.ID, "Без срока", 700, nil)
	receivable(t, db, c.ID, "Просрочен", 300, dueDate(2026, time.August, 1))

	r, err := (&Service{DB: db}).Receivables(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("Receivables: %v", err)
	}

	if r.TotalKopecks != 1000 || *r.OverdueKopecks != 300 || *r.Overdue30Kopecks != 300 {
		t.Errorf("долг без срока входит в итог, но не в просрочку: %d / %d / %d",
			r.TotalKopecks, *r.OverdueKopecks, *r.Overdue30Kopecks)
	}
	// Без срока — после всех строк со сроком, даже если сумма больше.
	if r.Items[0].Counterparty != "Просрочен" || r.Items[1].Counterparty != "Без срока" {
		t.Fatalf("порядок строк: %+v", r.Items)
	}
	u := r.Items[1]
	if u.Bucket != BucketNoDueDate || u.DaysOverdue != nil || u.DueDate != nil {
		t.Errorf("строка без срока: %+v", u)
	}
}

// Долги есть, снимков остатка нет: просрочку посчитать нельзя — «неизвестно»,
// а не «не просрочено».
func TestReceivablesWithoutAsOf(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	receivable(t, db, c.ID, "Со сроком", 600, dueDate(2026, time.August, 1))
	receivable(t, db, c.ID, "Без срока", 400, nil)

	r, err := (&Service{DB: db}).Receivables(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("Receivables: %v", err)
	}

	if r.AsOf != nil || r.OverdueKopecks != nil || r.Overdue30Kopecks != nil ||
		r.Overdue60Kopecks != nil || r.RiskShareBps != nil {
		t.Fatalf("при неизвестном as_of поля просрочки должны быть nil: %+v", r)
	}
	if r.TotalKopecks != 1000 || len(r.Items) != 2 {
		t.Fatalf("итог и строки должны сохраняться: %+v", r)
	}
	for _, it := range r.Items {
		if it.DaysOverdue != nil {
			t.Errorf("%s: days_overdue должен быть nil", it.Counterparty)
		}
		want := BucketUnknown
		if it.Counterparty == "Без срока" {
			want = BucketNoDueDate
		}
		if it.Bucket != want {
			t.Errorf("%s: bucket %q, ожидалось %q", it.Counterparty, it.Bucket, want)
		}
	}

	raw, err := json.Marshal(r)
	if err != nil {
		t.Fatalf("Marshal: %v", err)
	}
	for _, want := range []string{`"as_of":null`, `"overdue_kopecks":null`, `"risk_share_bps":null`, `"bucket":"unknown"`} {
		if !strings.Contains(string(raw), want) {
			t.Errorf("в JSON нет %s: %s", want, raw)
		}
	}
}

func TestReceivablesEmptyStates(t *testing.T) {
	t.Run("ни снимков, ни долгов", func(t *testing.T) {
		db := testutil.NewDB(t)
		c := testutil.CreateClient(t, db, "Клиент", "Сфера")

		r, err := (&Service{DB: db}).Receivables(context.Background(), c.ID)
		if err != nil {
			t.Fatalf("Receivables: %v", err)
		}
		if r.AsOf != nil || r.TotalKopecks != 0 || r.Items == nil || len(r.Items) != 0 {
			t.Fatalf("пустое состояние: %+v", r)
		}
		raw, _ := json.Marshal(r)
		if !strings.Contains(string(raw), `"items":[]`) {
			t.Errorf("items должен быть пустым массивом: %s", raw)
		}
	})

	t.Run("есть снимки, долгов нет — просрочка известна и равна нулю", func(t *testing.T) {
		db := testutil.NewDB(t)
		c := testutil.CreateClient(t, db, "Клиент", "Сфера")
		snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)

		r, err := (&Service{DB: db}).Receivables(context.Background(), c.ID)
		if err != nil {
			t.Fatalf("Receivables: %v", err)
		}
		if r.AsOf == nil || r.OverdueKopecks == nil || *r.OverdueKopecks != 0 ||
			r.RiskShareBps == nil || *r.RiskShareBps != 0 || len(r.Items) != 0 {
			t.Fatalf("долгов нет, но as_of известен: %+v", r)
		}
	})
}

func TestReceivablesIgnoreOtherClients(t *testing.T) {
	db, demoID, _ := seedDemo(t)
	svc := &Service{DB: db}

	other := testutil.CreateClient(t, db, "Другой клиент", "Другая сфера")
	snapshot(t, db, other.ID, date(2026, time.September, 29), 1_000)
	receivable(t, db, other.ID, "Чужой должник", 999_999, dueDate(2026, time.January, 1))

	r, err := svc.Receivables(context.Background(), demoID)
	if err != nil {
		t.Fatalf("Receivables: %v", err)
	}
	if r.TotalKopecks != 180_000_000 || len(r.Items) != 6 {
		t.Fatalf("чужая дебиторка попала в отчёт демо-клиента: всего %d, строк %d", r.TotalKopecks, len(r.Items))
	}
	for _, it := range r.Items {
		if it.Counterparty == "Чужой должник" {
			t.Fatal("в отчёте демо-клиента чужой должник")
		}
	}

	got, err := svc.Receivables(context.Background(), other.ID)
	if err != nil {
		t.Fatalf("Receivables другого клиента: %v", err)
	}
	if got.TotalKopecks != 999_999 || len(got.Items) != 1 {
		t.Fatalf("отчёт другого клиента: %+v", got)
	}
}

func TestShareBps(t *testing.T) {
	cases := []struct {
		name        string
		part, total int64
		want        int
	}{
		{"опорная доля риска", 82_500_000, 180_000_000, 4583},
		{"половина", 1, 2, 5000},
		{"треть вниз", 1, 3, 3333},
		{"две трети вверх", 2, 3, 6667},
		{"половина базисного пункта округляется вверх", 1, 32, 313},
		{"всё", 7, 7, 10_000},
		{"ноль", 0, 5, 0},
		{"нулевой итог", 5, 0, 0},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := shareBps(tc.part, tc.total); got != tc.want {
				t.Fatalf("shareBps(%d, %d) = %d, ожидалось %d", tc.part, tc.total, got, tc.want)
			}
		})
	}
}
