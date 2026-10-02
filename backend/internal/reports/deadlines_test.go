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

func deadline(t *testing.T, db *gorm.DB, clientID uuid.UUID, title string, due time.Time, amount *int64) {
	t.Helper()
	err := db.Create(&models.Deadline{
		ClientID: clientID, Title: title, DueDate: due, AmountKopecks: amount,
	}).Error
	if err != nil {
		t.Fatalf("срок: %v", err)
	}
}

func kop(v int64) *int64 { return &v }

func titles(items []DeadlineItem) []string {
	out := make([]string, len(items))
	for i, it := range items {
		out[i] = it.Title
	}
	return out
}

// Опорные значения демо-датасета на 2026-09-29: пять будущих сроков, ближайший
// — 26.10 (через 27 дней, сумма неизвестна). В один день 28.10 ЕНП (200 000 ₽)
// идёт раньше аванса УСН (≈144 000 ₽): при равной дате сумма по убыванию.
func TestDeadlinesDemoDataset(t *testing.T) {
	db, clientID, ds := seedDemo(t)

	r, err := (&Service{DB: db}).Deadlines(context.Background(), clientID)
	if err != nil {
		t.Fatalf("Deadlines: %v", err)
	}

	if r.AsOf == nil || !r.AsOf.Time().Equal(demodata.AnchorToday) {
		t.Fatalf("as_of = %v, ожидалось %v", r.AsOf, demodata.AnchorToday)
	}

	// Датасет: [0] РСВ 26.10, [1] УСН 28.10, [2] ЕНП сентябрь 28.10,
	// [3] ЕНП октябрь 30.11, [4] ЕНП ноябрь 28.12.
	want := []struct {
		src  models.Deadline
		days int
	}{
		{ds.Deadlines[0], 27},
		{ds.Deadlines[2], 29},
		{ds.Deadlines[1], 29},
		{ds.Deadlines[3], 62},
		{ds.Deadlines[4], 90},
	}
	if len(r.Items) != len(want) {
		t.Fatalf("строк %d, ожидалось %d: %v", len(r.Items), len(want), titles(r.Items))
	}
	for i, w := range want {
		got := r.Items[i]
		if got.Title != w.src.Title || !got.DueDate.Time().Equal(w.src.DueDate) {
			t.Errorf("строка %d: %q (%v), ожидалось %q (%v)", i, got.Title, got.DueDate.Time(), w.src.Title, w.src.DueDate)
		}
		if (got.AmountKopecks == nil) != (w.src.AmountKopecks == nil) ||
			(got.AmountKopecks != nil && *got.AmountKopecks != *w.src.AmountKopecks) {
			t.Errorf("строка %d: сумма %v, в датасете %v", i, got.AmountKopecks, w.src.AmountKopecks)
		}
		if got.DaysUntilDue == nil || *got.DaysUntilDue != w.days {
			t.Errorf("строка %d: дней до срока %v, ожидалось %d", i, got.DaysUntilDue, w.days)
		}
		if wantNearest := i == 0; got.IsNearest != wantNearest {
			t.Errorf("строка %d: is_nearest=%v, ожидалось %v", i, got.IsNearest, wantNearest)
		}
	}
	if r.Items[0].AmountKopecks != nil {
		t.Error("у РСВ и 6-НДФЛ сумма должна быть неизвестна")
	}
	if *r.Items[1].AmountKopecks != 20_000_000 {
		t.Errorf("ЕНП за сентябрь %d коп., ожидалось 200 000 ₽", *r.Items[1].AmountKopecks)
	}
}

// Граница «сегодня/вчера»: срок сегодня (as_of) входит в отчёт, вчерашний —
// нет. Проверяется в сессиях Postgres с разными часовыми поясами, включая
// UTC+13 и UTC−8: если бы параметр даты зависел от пояса сессии, граница
// съехала бы на сутки. SET LOCAL действует на транзакцию, в которой выполнен
// отчёт, и тест сверяет, что пояс действительно применился.
func TestDeadlinesTodayIsIncludedAndYesterdayIsNot(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
	deadline(t, db, c.ID, "Вчера", date(2026, time.September, 28), nil)
	deadline(t, db, c.ID, "Сегодня", date(2026, time.September, 29), nil)
	deadline(t, db, c.ID, "Завтра", date(2026, time.September, 30), nil)

	for _, tz := range []string{"UTC", "Pacific/Auckland", "America/Los_Angeles"} {
		t.Run(tz, func(t *testing.T) {
			var r DeadlinesReport
			err := db.Transaction(func(tx *gorm.DB) error {
				if err := tx.Exec("SET LOCAL TIME ZONE '" + tz + "'").Error; err != nil {
					return err
				}
				var applied string
				if err := tx.Raw("SHOW TIME ZONE").Scan(&applied).Error; err != nil {
					return err
				}
				if applied != tz {
					t.Fatalf("пояс сессии %q, ожидался %q: проверка была бы бессмысленной", applied, tz)
				}
				var err error
				r, err = (&Service{DB: tx}).Deadlines(context.Background(), c.ID)
				return err
			})
			if err != nil {
				t.Fatalf("Deadlines: %v", err)
			}

			got := titles(r.Items)
			if len(got) != 2 || got[0] != "Сегодня" || got[1] != "Завтра" {
				t.Fatalf("сроки %v, ожидалось [Сегодня Завтра]: срок сегодня входит, вчерашний нет", got)
			}
			today := r.Items[0]
			if today.DaysUntilDue == nil || *today.DaysUntilDue != 0 || !today.IsNearest {
				t.Errorf("срок сегодня: %+v, ожидалось 0 дней и is_nearest", today)
			}
			if r.Items[1].IsNearest {
				t.Errorf("завтрашний срок не должен быть ближайшим: %+v", r.Items[1])
			}
		})
	}
}

func TestDeadlinesNearestMarksEveryDeadlineOnTheEarliestDate(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
	deadline(t, db, c.ID, "Первый", date(2026, time.October, 3), kop(100))
	deadline(t, db, c.ID, "Второй в тот же день", date(2026, time.October, 3), nil)
	deadline(t, db, c.ID, "Позже", date(2026, time.October, 10), kop(500))

	r, err := (&Service{DB: db}).Deadlines(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("Deadlines: %v", err)
	}

	byTitle := map[string]DeadlineItem{}
	for _, it := range r.Items {
		byTitle[it.Title] = it
	}
	if !byTitle["Первый"].IsNearest || !byTitle["Второй в тот же день"].IsNearest {
		t.Errorf("оба срока самой ранней даты должны быть ближайшими: %+v", r.Items)
	}
	if byTitle["Позже"].IsNearest {
		t.Errorf("более поздний срок не должен быть ближайшим: %+v", byTitle["Позже"])
	}
}

func TestDeadlinesSameDayOrdering(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
	due := date(2026, time.October, 10)
	deadline(t, db, c.ID, "Я без суммы", due, nil)
	deadline(t, db, c.ID, "Б", due, kop(100))
	deadline(t, db, c.ID, "В", due, kop(100))
	deadline(t, db, c.ID, "А", due, kop(200))
	deadline(t, db, c.ID, "Раньше", date(2026, time.October, 1), kop(1))

	r, err := (&Service{DB: db}).Deadlines(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("Deadlines: %v", err)
	}

	got := titles(r.Items)
	want := []string{"Раньше", "А", "Б", "В", "Я без суммы"}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("порядок %v, ожидалось %v (дата, затем сумма по убыванию, затем заголовок, без суммы в конце)", got, want)
		}
	}
}

func TestDeadlinesJSONShape(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
	deadline(t, db, c.ID, "Без суммы", date(2026, time.October, 26), nil)

	r, err := (&Service{DB: db}).Deadlines(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("Deadlines: %v", err)
	}
	raw, err := json.Marshal(r)
	if err != nil {
		t.Fatalf("Marshal: %v", err)
	}
	for _, want := range []string{
		`"as_of":"2026-09-29"`, `"due_date":"2026-10-26"`, `"amount_kopecks":null`,
		`"days_until_due":27`, `"is_nearest":true`,
	} {
		if !strings.Contains(string(raw), want) {
			t.Errorf("в JSON нет %s: %s", want, raw)
		}
	}
}

// Сроки есть, снимков остатка нет: прошлое от будущего не отделить, поэтому
// отдаются все сроки по хронологии — без дней до срока и без «ближайшего».
func TestDeadlinesWithoutAsOf(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "Сфера")
	deadline(t, db, c.ID, "Позже", date(2026, time.December, 28), kop(200))
	deadline(t, db, c.ID, "Давний", date(2025, time.January, 15), nil)
	deadline(t, db, c.ID, "Середина", date(2026, time.October, 26), kop(100))

	r, err := (&Service{DB: db}).Deadlines(context.Background(), c.ID)
	if err != nil {
		t.Fatalf("Deadlines: %v", err)
	}

	if r.AsOf != nil {
		t.Errorf("as_of должен быть nil, получено %v", r.AsOf)
	}
	got := titles(r.Items)
	if len(got) != 3 || got[0] != "Давний" || got[1] != "Середина" || got[2] != "Позже" {
		t.Fatalf("сроки %v, ожидались все три по хронологии", got)
	}
	for _, it := range r.Items {
		if it.DaysUntilDue != nil || it.IsNearest {
			t.Errorf("%s: days_until_due=%v, is_nearest=%v — оба должны быть пустыми при неизвестном as_of",
				it.Title, it.DaysUntilDue, it.IsNearest)
		}
	}
	raw, _ := json.Marshal(r)
	for _, want := range []string{`"as_of":null`, `"days_until_due":null`} {
		if !strings.Contains(string(raw), want) {
			t.Errorf("в JSON нет %s: %s", want, raw)
		}
	}
}

func TestDeadlinesEmptyStates(t *testing.T) {
	t.Run("ни снимков, ни сроков", func(t *testing.T) {
		db := testutil.NewDB(t)
		c := testutil.CreateClient(t, db, "Клиент", "Сфера")

		r, err := (&Service{DB: db}).Deadlines(context.Background(), c.ID)
		if err != nil {
			t.Fatalf("Deadlines: %v", err)
		}
		if r.AsOf != nil || r.Items == nil || len(r.Items) != 0 {
			t.Fatalf("пустое состояние: %+v", r)
		}
		raw, _ := json.Marshal(r)
		if !strings.Contains(string(raw), `"items":[]`) {
			t.Errorf("items должен быть пустым массивом: %s", raw)
		}
	})

	t.Run("есть снимки, будущих сроков нет", func(t *testing.T) {
		db := testutil.NewDB(t)
		c := testutil.CreateClient(t, db, "Клиент", "Сфера")
		snapshot(t, db, c.ID, date(2026, time.September, 29), 1_000)
		deadline(t, db, c.ID, "Прошедший", date(2026, time.September, 1), nil)

		r, err := (&Service{DB: db}).Deadlines(context.Background(), c.ID)
		if err != nil {
			t.Fatalf("Deadlines: %v", err)
		}
		if r.AsOf == nil || len(r.Items) != 0 {
			t.Fatalf("прошедший срок не должен показываться: %+v", r)
		}
	})
}

func TestDeadlinesIgnoreOtherClients(t *testing.T) {
	db, demoID, _ := seedDemo(t)
	svc := &Service{DB: db}

	other := testutil.CreateClient(t, db, "Другой клиент", "Другая сфера")
	snapshot(t, db, other.ID, date(2026, time.September, 29), 1_000)
	deadline(t, db, other.ID, "Чужой срок", date(2026, time.October, 1), kop(999))

	r, err := svc.Deadlines(context.Background(), demoID)
	if err != nil {
		t.Fatalf("Deadlines: %v", err)
	}
	if len(r.Items) != 5 {
		t.Fatalf("строк %d, ожидалось 5: чужой срок попал в отчёт демо-клиента", len(r.Items))
	}
	for _, it := range r.Items {
		if it.Title == "Чужой срок" {
			t.Fatal("в отчёте демо-клиента чужой срок")
		}
	}

	got, err := svc.Deadlines(context.Background(), other.ID)
	if err != nil {
		t.Fatalf("Deadlines другого клиента: %v", err)
	}
	if len(got.Items) != 1 || got.Items[0].Title != "Чужой срок" || !got.Items[0].IsNearest {
		t.Fatalf("отчёт другого клиента: %+v", got)
	}
}
