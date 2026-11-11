package subscription_test

import (
	"strings"
	"sync"
	"testing"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/subscription"
	"assistant-backend/internal/testutil"
)

func d(s string) subscription.Date {
	v, err := subscription.ParseDate(s)
	if err != nil {
		panic(err)
	}
	return v
}

func ptr(s string) *subscription.Date { v := d(s); return &v }

// Правило статуса: спецификация записана здесь отдельно от кода (таблица пар «оплачено до» и «сегодня»).
func TestStatusOf(t *testing.T) {
	cases := []struct {
		name  string
		paid  *subscription.Date
		today string
		want  subscription.Status
	}{
		{"не оформлялась", nil, "2026-11-10", subscription.None},
		{"не оформлялась, любая дата", nil, "2099-01-01", subscription.None},
		{"в день paid_until ещё активна", ptr("2026-11-10"), "2026-11-10", subscription.Active},
		{"на следующий день истекла", ptr("2026-11-10"), "2026-11-11", subscription.Expired},
		{"за день до окончания", ptr("2026-11-10"), "2026-11-09", subscription.Active},
		{"давно истекла", ptr("2020-01-01"), "2026-11-10", subscription.Expired},
		{"далеко вперёд", ptr("2030-12-31"), "2026-11-10", subscription.Active},
		{"граница месяца: 30 ноября активна", ptr("2026-11-30"), "2026-11-30", subscription.Active},
		{"граница месяца: 1 декабря истекла", ptr("2026-11-30"), "2026-12-01", subscription.Expired},
		{"граница года: 31 декабря активна", ptr("2026-12-31"), "2026-12-31", subscription.Active},
		{"граница года: 1 января истекла", ptr("2026-12-31"), "2027-01-01", subscription.Expired},
		// високосный год: 29 февраля 2028 существует; 29 февраля 2027 нет
		{"високосный: 29 февраля активна", ptr("2028-02-29"), "2028-02-29", subscription.Active},
		{"високосный: 1 марта после 29 февраля истекла", ptr("2028-02-29"), "2028-03-01", subscription.Expired},
		{"високосный: 28 февраля, сегодня 29 февраля — истекла", ptr("2028-02-28"), "2028-02-29", subscription.Expired},
		{"високосный: 29 февраля, сегодня 28 февраля — активна", ptr("2028-02-29"), "2028-02-28", subscription.Active},
		{"обычный: 28 февраля, сегодня 1 марта — истекла", ptr("2027-02-28"), "2027-03-01", subscription.Expired},
		{"1900 не високосный: 28 февраля активна в тот день", ptr("1900-02-28"), "1900-02-28", subscription.Active},
		{"1900 не високосный: 1 марта истекла", ptr("1900-02-28"), "1900-03-01", subscription.Expired},
		{"2000 високосный: 29 февраля существует", ptr("2000-02-29"), "2000-02-29", subscription.Active},
	}
	for _, c := range cases {
		if got := subscription.StatusOf(c.paid, d(c.today)); got != c.want {
			t.Errorf("%s: StatusOf = %q, ожидалось %q", c.name, got, c.want)
		}
	}
}

func TestStatusValues(t *testing.T) {
	// строки статусов — часть API (/v1/me), менять их нельзя
	if subscription.Active != "active" || subscription.Expired != "expired" || subscription.None != "none" {
		t.Errorf("значения статусов изменились: %q %q %q", subscription.Active, subscription.Expired, subscription.None)
	}
}

// «Сегодня» считается по Москве (UTC+3, без перехода на летнее время), а не по UTC и не по зоне хоста.
func TestTodayIsMoscow(t *testing.T) {
	cases := []struct {
		name string
		now  time.Time
		want string
	}{
		{"за секунду до московской полуночи", time.Date(2026, 11, 10, 20, 59, 59, 0, time.UTC), "2026-11-10"},
		{"московская полночь", time.Date(2026, 11, 10, 21, 0, 0, 0, time.UTC), "2026-11-11"},
		{"UTC уже новый день, Москва тоже", time.Date(2026, 11, 11, 0, 0, 1, 0, time.UTC), "2026-11-11"},
		{"полдень по Москве", time.Date(2026, 11, 10, 9, 0, 0, 0, time.UTC), "2026-11-10"},
		{"лето: зоны без перехода, граница та же", time.Date(2026, 7, 15, 20, 59, 59, 0, time.UTC), "2026-07-15"},
		{"лето: полночь по Москве", time.Date(2026, 7, 15, 21, 0, 0, 0, time.UTC), "2026-07-16"},
		{"момент в чужой зоне пересчитывается", time.Date(2026, 11, 10, 23, 30, 0, 0, time.FixedZone("UTC-5", -5*3600)), "2026-11-11"},
		{"конец года", time.Date(2026, 12, 31, 21, 0, 0, 0, time.UTC), "2027-01-01"},
		{"високосный февраль", time.Date(2028, 2, 28, 21, 0, 0, 0, time.UTC), "2028-02-29"},
		{"високосный: после 29 февраля", time.Date(2028, 2, 29, 21, 0, 0, 0, time.UTC), "2028-03-01"},
	}
	for _, c := range cases {
		if got := subscription.Today(c.now).String(); got != c.want {
			t.Errorf("%s: Today = %s, ожидалось %s", c.name, got, c.want)
		}
	}
}

// Переход через полночь по Москве меняет статус: оплачено по 10 ноября активно до 23:59:59 МСК, с 00:00 МСК нет.
func TestMidnightCrossing(t *testing.T) {
	paid := ptr("2026-11-10")
	before := subscription.Today(time.Date(2026, 11, 10, 20, 59, 59, 0, time.UTC))
	after := subscription.Today(time.Date(2026, 11, 10, 21, 0, 0, 0, time.UTC))
	if got := subscription.StatusOf(paid, before); got != subscription.Active {
		t.Errorf("23:59:59 МСК: %s, ожидалось active", got)
	}
	if got := subscription.StatusOf(paid, after); got != subscription.Expired {
		t.Errorf("00:00:00 МСК следующего дня: %s, ожидалось expired", got)
	}
}

func TestParseDate(t *testing.T) {
	for _, ok := range []string{"2026-11-10", "2028-02-29", "0999-01-01"} {
		v, err := subscription.ParseDate(ok)
		if err != nil || v.String() != ok {
			t.Errorf("ParseDate(%q) = %v, %v", ok, v, err)
		}
	}
	for _, bad := range []string{"", "2026-13-01", "2026-02-30", "2027-02-29", "2026-1-5", "10.11.2026", "2026-11-10T00:00:00Z", " 2026-11-10", "2026/11/10", "20261110"} {
		if _, err := subscription.ParseDate(bad); err == nil {
			t.Errorf("ParseDate(%q): ожидалась ошибка", bad)
		}
	}
}

func TestDateArithmetic(t *testing.T) {
	cases := []struct {
		from string
		n    int
		want string
	}{
		{"2026-11-10", 30, "2026-12-10"},
		{"2026-12-31", 1, "2027-01-01"},
		{"2028-02-28", 1, "2028-02-29"},
		{"2028-02-29", 1, "2028-03-01"},
		{"2027-02-28", 1, "2027-03-01"},
		{"2026-11-10", -10, "2026-10-31"},
		{"2026-11-10", 0, "2026-11-10"},
	}
	for _, c := range cases {
		if got := d(c.from).AddDays(c.n).String(); got != c.want {
			t.Errorf("%s + %d = %s, ожидалось %s", c.from, c.n, got, c.want)
		}
	}
	if !d("2026-11-09").Before(d("2026-11-10")) || d("2026-11-10").Before(d("2026-11-10")) || d("2026-11-11").Before(d("2026-11-10")) {
		t.Error("Before: день")
	}
	if !d("2026-10-31").Before(d("2026-11-01")) || d("2026-11-01").Before(d("2026-10-31")) {
		t.Error("Before: месяц")
	}
	if !d("2025-12-31").Before(d("2026-01-01")) || d("2026-01-01").Before(d("2025-12-31")) {
		t.Error("Before: год")
	}
}

func TestDateOfIgnoresClockOfTheDay(t *testing.T) {
	// колонка date приходит как полночь UTC; время суток на дату не влияет
	for _, ts := range []time.Time{
		time.Date(2026, 11, 10, 0, 0, 0, 0, time.UTC),
		time.Date(2026, 11, 10, 23, 59, 59, 0, time.UTC),
	} {
		if got := subscription.DateOf(ts).String(); got != "2026-11-10" {
			t.Errorf("DateOf(%v) = %s", ts, got)
		}
	}
	if got := d("2026-11-10").Time(); !got.Equal(time.Date(2026, 11, 10, 0, 0, 0, 0, time.UTC)) {
		t.Errorf("Time() = %v", got)
	}
}

// Чтение из базы: колонка date возвращается датой записи, без сдвига на зону.
func TestLoadFromDatabase(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Подписка", "тест")
	now := time.Date(2026, 11, 10, 9, 0, 0, 0, time.UTC) // полдень по Москве

	for _, tc := range []struct {
		paid       *subscription.Date
		wantStatus subscription.Status
		wantDate   string
	}{
		{nil, subscription.None, ""},
		{ptr("2026-11-10"), subscription.Active, "2026-11-10"},
		{ptr("2026-11-09"), subscription.Expired, "2026-11-09"},
		{ptr("2028-02-29"), subscription.Active, "2028-02-29"},
	} {
		testutil.SetPaidUntil(t, db, c.ID, tc.paid)
		info, err := subscription.Load(db, c.ID, now)
		if err != nil {
			t.Fatal(err)
		}
		got := ""
		if info.PaidUntil != nil {
			got = info.PaidUntil.String()
		}
		if info.Status != tc.wantStatus || got != tc.wantDate {
			t.Errorf("paid=%v: статус %s, дата %q; ожидалось %s, %q", tc.paid, info.Status, got, tc.wantStatus, tc.wantDate)
		}
	}
}

func TestLoadUnknownClient(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := subscription.Load(db, [16]byte{1}, time.Now()); err != subscription.ErrClientNotFound {
		t.Errorf("ошибка %v, ожидалась ErrClientNotFound", err)
	}
}

// Запись даты читает строку клиента под блокировкой FOR NO KEY UPDATE: два одновременных вызова (команда саппорта и ещё
// одна) не перепишут друг друга вслепую, а «было» в выводе совпадёт с тем, что заменено. Результат запроса блокировку не
// показывает, поэтому проверяется текст запроса, который уходит в базу.
func TestSetLocksTheClientRow(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Блокировка", "тест")
	var mu sync.Mutex
	var sqls []string
	name := "test:capture_sql"
	capture := func(tx *gorm.DB) {
		mu.Lock()
		defer mu.Unlock()
		sqls = append(sqls, tx.Statement.SQL.String())
	}
	// чтение (Raw + Scan) идёт цепочкой Row (или Query), запись (Exec) цепочкой Raw
	if err := db.Callback().Query().Before("gorm:query").Register(name, capture); err != nil {
		t.Fatal(err)
	}
	if err := db.Callback().Row().Before("gorm:row").Register(name, capture); err != nil {
		t.Fatal(err)
	}
	if err := db.Callback().Raw().Before("gorm:raw").Register(name, capture); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = db.Callback().Query().Remove(name)
		_ = db.Callback().Row().Remove(name)
		_ = db.Callback().Raw().Remove(name)
	})

	until := d("2026-12-10")
	if _, err := subscription.Set(db, c.ID, &until); err != nil {
		t.Fatal(err)
	}
	mu.Lock()
	defer mu.Unlock()
	locked := 0
	for _, q := range sqls {
		if strings.Contains(q, "FROM clients") && strings.Contains(q, "FOR NO KEY UPDATE") {
			locked++
		}
	}
	if locked != 1 {
		t.Errorf("запросов чтения клиента под блокировкой %d, ожидался 1; запросы: %q", locked, sqls)
	}
}
