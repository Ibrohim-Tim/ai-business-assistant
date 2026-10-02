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

func payable(t *testing.T, db *gorm.DB, clientID uuid.UUID, name string, amount int64, due *time.Time) {
	t.Helper()
	err := db.Create(&models.Payable{
		ClientID: clientID, CounterpartyName: name, AmountKopecks: amount, DueDate: due,
	}).Error
	if err != nil {
		t.Fatalf("кредиторка: %v", err)
	}
}

// Опорные значения демо-датасета на 2026-09-29: кредиторка 865 000 ₽,
// просрочки нет, в ближайшие 7 дней 380 000 ₽ (ЛесТорг, через 4 дня),
// в ближайшие 30 дней 805 000 ₽ (ещё Гордеев, ТрансЛайн, КраскиОпт).
func TestPayablesDemoDataset(t *testing.T) {
	db, clientID, ds := seedDemo(t)

	r, err := (&Service{DB: db}).Payables(context.Background(), clientID)
	if err != nil {
		t.Fatalf("Payables: %v", err)
	}

	if r.AsOf == nil || !r.AsOf.Time().Equal(demodata.AnchorToday) {
		t.Fatalf("as_of = %v, ожидалось %v", r.AsOf, demodata.AnchorToday)
	}

	// Независимая сверка с датасетом.
	var wantTotal, wantOverdue, want7, want30 int64
	for _, x := range ds.Payables {
		wantTotal += x.AmountKopecks
		days := DaysBetween(demodata.AnchorToday, *x.DueDate)
		if days < 0 {
			wantOverdue += x.AmountKopecks
			continue
		}
		if days <= 7 {
			want7 += x.AmountKopecks
		}
		if days <= 30 {
			want30 += x.AmountKopecks
		}
	}
	if r.TotalKopecks != wantTotal || *r.OverdueKopecks != wantOverdue ||
		*r.DueWithin7dKopecks != want7 || *r.DueWithin30dKopecks != want30 {
		t.Errorf("итоги %d / %d / %d / %d не совпали с датасетом %d / %d / %d / %d",
			r.TotalKopecks, *r.OverdueKopecks, *r.DueWithin7dKopecks, *r.DueWithin30dKopecks,
			wantTotal, wantOverdue, want7, want30)
	}

	// Опорные значения.
	if r.TotalKopecks != 86_500_000 || *r.OverdueKopecks != 0 ||
		*r.DueWithin7dKopecks != 38_000_000 || *r.DueWithin30dKopecks != 80_500_000 {
		t.Errorf("опорные значения: всего %d, просрочено %d, 7 дн. %d, 30 дн. %d",
			r.TotalKopecks, *r.OverdueKopecks, *r.DueWithin7dKopecks, *r.DueWithin30dKopecks)
	}

	wantItems := []struct {
		name   string
		days   int
		bucket string
	}{
		{"ООО «ЛесТорг»", 4, PayableBucketDue7d},
		{"ИП Гордеев Р.П.", 9, PayableBucketDue30d},
		{"ООО «ТрансЛайн»", 16, PayableBucketDue30d},
		{"ООО «КраскиОпт»", 26, PayableBucketDue30d},
		{"ООО «Реклама-Медиа»", 42, PayableBucketLater},
	}
	if len(r.Items) != len(wantItems) {
		t.Fatalf("строк %d, ожидалось %d", len(r.Items), len(wantItems))
	}
	for i, w := range wantItems {
		got := r.Items[i]
		if got.Counterparty != w.name || got.DaysUntilDue == nil || *got.DaysUntilDue != w.days || got.Bucket != w.bucket {
			t.Errorf("строка %d: %+v, ожидалось %s, %d дн., %s", i, got, w.name, w.days, w.bucket)
		}
	}
}

// Границы корзин: вчерашний срок (−1) обязан попасть именно в
// overdue_kopecks, сегодняшний (0) — уже не просрочка; 7 — ещё первое окно,
// 8 — уже второе; 30 — ещё второе окно, 31 — «позже». Суммы разные степени
// десяти, чтобы по итогам видно, какая строка где посчитана. Ни одна сумма
// не должна потеряться между корзинами.
func TestPayablesBucketBoundaries(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)

	cases := []struct {
		name   string
		amount int64
		due    *time.Time
		days   int
		bucket string
	}{
		{"Вчера", 1, dueDate(2026, time.September, 28), -1, PayableBucketOverdue},
		{"Сегодня", 10, dueDate(2026, time.September, 29), 0, PayableBucketDue7d},
		{"Через 7 дней", 100, dueDate(2026, time.October, 6), 7, PayableBucketDue7d},
		{"Через 8 дней", 1_000, dueDate(2026, time.October, 7), 8, PayableBucketDue30d},
		{"Через 30 дней", 10_000, dueDate(2026, time.October, 29), 30, PayableBucketDue30d},
		{"Через 31 день", 100_000, dueDate(2026, time.October, 30), 31, PayableBucketLater},
	}
	for _, tc := range cases {
		payable(t, db, c.ID, tc.name, tc.amount, tc.due)
	}

	r, err := (&Service{DB: db}).Payables(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("Payables: %v", err)
	}

	byName := map[string]PayableItem{}
	for _, it := range r.Items {
		byName[it.Counterparty] = it
	}
	for _, tc := range cases {
		got := byName[tc.name]
		if got.DaysUntilDue == nil || *got.DaysUntilDue != tc.days || got.Bucket != tc.bucket {
			t.Errorf("%s: %+v, ожидалось %d дн., %s", tc.name, got, tc.days, tc.bucket)
		}
	}

	if *r.OverdueKopecks != 1 {
		t.Errorf("просрочено %d, ожидалось 1: срок вчера (−1) должен попасть в overdue_kopecks", *r.OverdueKopecks)
	}
	if *r.DueWithin7dKopecks != 110 { // сегодня + через 7 дней
		t.Errorf("окно 7 дней %d, ожидалось 110", *r.DueWithin7dKopecks)
	}
	if *r.DueWithin30dKopecks != 11_110 { // + через 8 и через 30 дней
		t.Errorf("окно 30 дней %d, ожидалось 11 110", *r.DueWithin30dKopecks)
	}

	// Разбиение полное: просрочка + окно 30 дней + «позже» == итог.
	var later int64
	for _, it := range r.Items {
		if it.Bucket == PayableBucketLater {
			later += it.AmountKopecks
		}
	}
	if sum := *r.OverdueKopecks + *r.DueWithin30dKopecks + later; sum != r.TotalKopecks {
		t.Errorf("просрочка %d + окно 30 дней %d + позже %d = %d, итог %d: сумма потерялась между корзинами",
			*r.OverdueKopecks, *r.DueWithin30dKopecks, later, sum, r.TotalKopecks)
	}
}

func TestPayablesOverdueComesFirst(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
	payable(t, db, c.ID, "Скоро", 500, dueDate(2026, time.October, 2))
	payable(t, db, c.ID, "Давно просрочен", 300, dueDate(2026, time.September, 1))
	payable(t, db, c.ID, "Позже", 200, dueDate(2026, time.December, 1))

	r, err := (&Service{DB: db}).Payables(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("Payables: %v", err)
	}

	order := []string{r.Items[0].Counterparty, r.Items[1].Counterparty, r.Items[2].Counterparty}
	if order[0] != "Давно просрочен" || order[1] != "Скоро" || order[2] != "Позже" {
		t.Fatalf("порядок строк %v, ожидалось: просроченный, затем по возрастанию срока", order)
	}
	first := r.Items[0]
	if first.DaysUntilDue == nil || *first.DaysUntilDue != -28 || first.Bucket != PayableBucketOverdue {
		t.Errorf("просроченная строка: %+v, ожидалось −28 дн., overdue", first)
	}
	if *r.OverdueKopecks != 300 || *r.DueWithin7dKopecks != 500 || *r.DueWithin30dKopecks != 500 {
		t.Errorf("итоги %d / %d / %d, ожидалось 300 / 500 / 500",
			*r.OverdueKopecks, *r.DueWithin7dKopecks, *r.DueWithin30dKopecks)
	}
}

func TestPayablesSameDueDateOrdersByAmountThenName(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
	due := dueDate(2026, time.October, 10)
	payable(t, db, c.ID, "Альфа", 100, due)
	payable(t, db, c.ID, "Вега", 200, due)
	payable(t, db, c.ID, "Бета", 200, due)

	r, err := (&Service{DB: db}).Payables(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("Payables: %v", err)
	}

	got := []string{r.Items[0].Counterparty, r.Items[1].Counterparty, r.Items[2].Counterparty}
	if got[0] != "Бета" || got[1] != "Вега" || got[2] != "Альфа" {
		t.Fatalf("порядок %v, ожидалось: Бета, Вега (сумма 200 по имени), Альфа (100)", got)
	}
}

func TestPayablesWithoutDueDate(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
	payable(t, db, c.ID, "Без срока", 700, nil)
	payable(t, db, c.ID, "Со сроком", 300, dueDate(2026, time.October, 3))

	r, err := (&Service{DB: db}).Payables(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("Payables: %v", err)
	}

	if r.TotalKopecks != 1000 || *r.OverdueKopecks != 0 || *r.DueWithin7dKopecks != 300 || *r.DueWithin30dKopecks != 300 {
		t.Errorf("долг без срока входит в итог, но не в просрочку и окна: %d / %d / %d / %d",
			r.TotalKopecks, *r.OverdueKopecks, *r.DueWithin7dKopecks, *r.DueWithin30dKopecks)
	}
	// Без срока — после всех строк со сроком, даже если сумма больше.
	if r.Items[0].Counterparty != "Со сроком" || r.Items[1].Counterparty != "Без срока" {
		t.Fatalf("порядок строк: %+v", r.Items)
	}
	u := r.Items[1]
	if u.Bucket != BucketNoDueDate || u.DaysUntilDue != nil || u.DueDate != nil {
		t.Errorf("строка без срока: %+v", u)
	}
}

// Долги есть, снимков остатка нет: сроки до оплаты посчитать нельзя —
// «неизвестно», а не «не горит». Порядок строк по сроку при этом сохраняется.
func TestPayablesWithoutAsOf(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	payable(t, db, c.ID, "Позже", 600, dueDate(2026, time.December, 1))
	payable(t, db, c.ID, "Раньше", 400, dueDate(2026, time.October, 1))
	payable(t, db, c.ID, "Без срока", 100, nil)

	r, err := (&Service{DB: db}).Payables(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("Payables: %v", err)
	}

	if r.AsOf != nil || r.OverdueKopecks != nil || r.DueWithin7dKopecks != nil || r.DueWithin30dKopecks != nil {
		t.Fatalf("при неизвестном as_of суммы по срокам должны быть nil: %+v", r)
	}
	if r.TotalKopecks != 1100 || len(r.Items) != 3 {
		t.Fatalf("итог и строки должны сохраняться: %+v", r)
	}
	if r.Items[0].Counterparty != "Раньше" || r.Items[1].Counterparty != "Позже" || r.Items[2].Counterparty != "Без срока" {
		t.Errorf("порядок строк: %+v", r.Items)
	}
	for _, it := range r.Items {
		if it.DaysUntilDue != nil {
			t.Errorf("%s: days_until_due должен быть nil", it.Counterparty)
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
	for _, want := range []string{`"as_of":null`, `"overdue_kopecks":null`, `"due_within_7d_kopecks":null`, `"bucket":"unknown"`} {
		if !strings.Contains(string(raw), want) {
			t.Errorf("в JSON нет %s: %s", want, raw)
		}
	}
}

func TestPayablesEmptyStates(t *testing.T) {
	t.Run("ни снимков, ни долгов", func(t *testing.T) {
		db := testutil.NewDB(t)
		c := testutil.CreateClient(t, db, "Клиент", "Сфера")

		r, err := (&Service{DB: db}).Payables(context.Background(), c.ID)
		if err != nil {
			t.Fatalf("Payables: %v", err)
		}
		if r.AsOf != nil || r.TotalKopecks != 0 || r.Items == nil || len(r.Items) != 0 {
			t.Fatalf("пустое состояние: %+v", r)
		}
		raw, _ := json.Marshal(r)
		if !strings.Contains(string(raw), `"items":[]`) {
			t.Errorf("items должен быть пустым массивом: %s", raw)
		}
	})

	t.Run("есть снимки, долгов нет — суммы известны и равны нулю", func(t *testing.T) {
		db := testutil.NewDB(t)
		c := testutil.CreateClient(t, db, "Клиент", "Сфера")
		snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)

		r, err := (&Service{DB: db}).Payables(context.Background(), c.ID)
		if err != nil {
			t.Fatalf("Payables: %v", err)
		}
		if r.AsOf == nil || r.OverdueKopecks == nil || *r.OverdueKopecks != 0 ||
			r.DueWithin7dKopecks == nil || *r.DueWithin7dKopecks != 0 ||
			r.DueWithin30dKopecks == nil || *r.DueWithin30dKopecks != 0 || len(r.Items) != 0 {
			t.Fatalf("долгов нет, но as_of известен: %+v", r)
		}
	})
}

func TestPayablesIgnoreOtherClients(t *testing.T) {
	db, demoID, _ := seedDemo(t)
	svc := &Service{DB: db}

	other := testutil.CreateClient(t, db, "Другой клиент", "Другая сфера")
	snapshot(t, db, other.ID, date(2026, time.September, 29), 1_000)
	payable(t, db, other.ID, "Чужой кредитор", 999_999, dueDate(2026, time.October, 1))

	r, err := svc.Payables(context.Background(), demoID)
	if err != nil {
		t.Fatalf("Payables: %v", err)
	}
	if r.TotalKopecks != 86_500_000 || len(r.Items) != 5 {
		t.Fatalf("чужая кредиторка попала в отчёт демо-клиента: всего %d, строк %d", r.TotalKopecks, len(r.Items))
	}
	for _, it := range r.Items {
		if it.Counterparty == "Чужой кредитор" {
			t.Fatal("в отчёте демо-клиента чужой кредитор")
		}
	}

	got, err := svc.Payables(context.Background(), other.ID)
	if err != nil {
		t.Fatalf("Payables другого клиента: %v", err)
	}
	if got.TotalKopecks != 999_999 || len(got.Items) != 1 {
		t.Fatalf("отчёт другого клиента: %+v", got)
	}
}
