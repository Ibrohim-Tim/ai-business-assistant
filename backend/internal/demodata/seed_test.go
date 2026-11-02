package demodata

import (
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func TestCheckTarget(t *testing.T) {
	cases := []struct {
		name        string
		dsn         string
		allowRemote bool
		wantErr     bool
	}{
		{"локальный IP", "host=127.0.0.1 user=u password=secret dbname=assistant port=5432 sslmode=disable", false, false},
		{"localhost в URL", "postgres://u:secret@localhost:5432/assistant?sslmode=disable", false, false},
		{"unix-сокет", "host=/var/run/postgresql user=u dbname=assistant", false, false},
		{"чужой хост без флага", "host=db.example.ru user=u password=secret dbname=assistant", false, true},
		{"чужой хост с флагом", "host=db.example.ru user=u password=secret dbname=assistant", true, false},
		{"тестовая база", "host=127.0.0.1 user=u password=secret dbname=assistant_test", false, true},
		{"тестовая база даже с флагом", "host=db.example.ru user=u password=secret dbname=assistant_test", true, true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			host, dbname, err := CheckTarget(tc.dsn, tc.allowRemote)
			if (err != nil) != tc.wantErr {
				t.Fatalf("ошибка = %v, ожидалась ошибка: %v", err, tc.wantErr)
			}
			if err != nil && strings.Contains(err.Error(), "secret") {
				t.Fatalf("сообщение об ошибке содержит пароль: %v", err)
			}
			if host == "" || dbname == "" {
				t.Fatalf("host/dbname должны возвращаться для печати, получено %q / %q", host, dbname)
			}
		})
	}
}

func TestCheckTargetInvalidDSNDoesNotLeakIt(t *testing.T) {
	_, _, err := CheckTarget("host=a password=secret dbname", false)
	if err == nil {
		t.Fatal("ожидалась ошибка для некорректного DSN")
	}
	if strings.Contains(err.Error(), "secret") {
		t.Fatalf("сообщение об ошибке содержит пароль: %v", err)
	}
}

// demoClientID ищет демо-клиента; ID возвращается типом uuid.UUID — как и
// везде, где он уходит в SQL-параметры.
func demoClientID(t *testing.T, db *gorm.DB) (uuid.UUID, bool) {
	t.Helper()
	var clients []models.Client
	if err := db.Where("name = ?", ClientName).Find(&clients).Error; err != nil {
		t.Fatalf("поиск демо-клиента: %v", err)
	}
	if len(clients) == 0 {
		return uuid.Nil, false
	}
	return clients[0].ID, true
}

func rowCounts(t *testing.T, db *gorm.DB) Counts {
	t.Helper()
	id, found := demoClientID(t, db)
	if !found {
		return Counts{}
	}
	var c Counts
	for _, tbl := range dataTables(&c) {
		var n int64
		if err := db.Model(tbl.model).Where("client_id = ?", id).Count(&n).Error; err != nil {
			t.Fatalf("подсчёт строк: %v", err)
		}
		*tbl.n = int(n)
	}
	return c
}

func TestSeedEmptyDatabase(t *testing.T) {
	db := testutil.NewDB(t)
	ds := Generate()

	got, err := Seed(db, ds, false)
	if err != nil {
		t.Fatalf("Seed: %v", err)
	}
	if want := CountsOf(ds); got != want {
		t.Fatalf("записано %s, ожидалось %s", got, want)
	}
	if inDB := rowCounts(t, db); inDB != got {
		t.Fatalf("в базе %s, Seed вернул %s", inDB, got)
	}

	var client models.Client
	if err := db.Where("name = ?", ClientName).First(&client).Error; err != nil {
		t.Fatalf("демо-клиент не создан: %v", err)
	}
	if client.Industry != ClientIndustry {
		t.Errorf("сфера деятельности %q, ожидалась %q", client.Industry, ClientIndustry)
	}

	// Суммы в базе совпадают с датасетом, а не только количество строк.
	var income int64
	if err := db.Model(&models.Income{}).Where("client_id = ?", client.ID).
		Select("COALESCE(SUM(amount_kopecks), 0)").Scan(&income).Error; err != nil {
		t.Fatalf("сумма доходов: %v", err)
	}
	var wantIncome int64
	for _, r := range ds.Incomes {
		wantIncome += r.AmountKopecks
	}
	if income != wantIncome {
		t.Errorf("сумма доходов в базе %d, в датасете %d", income, wantIncome)
	}

	// Seed не должен менять переданный датасет.
	if ds.Incomes[0].ClientID != uuid.Nil {
		t.Error("Seed проставил ClientID в исходном датасете")
	}
}

func TestSeedRefusesWithoutReset(t *testing.T) {
	db := testutil.NewDB(t)
	ds := Generate()
	if _, err := Seed(db, ds, false); err != nil {
		t.Fatalf("первый Seed: %v", err)
	}
	id, _ := demoClientID(t, db)

	// Метка: правка в базе должна пережить отказ (ничего не перезаписывается).
	if err := db.Exec("UPDATE expenses SET amount_kopecks = 1 WHERE id IN "+
		"(SELECT id FROM expenses WHERE client_id = ? LIMIT 1)", id).Error; err != nil {
		t.Fatalf("метка: %v", err)
	}
	before := rowCounts(t, db)

	got, err := Seed(db, ds, false)

	if !errors.Is(err, ErrDataExists) {
		t.Fatalf("ожидался ErrDataExists, получено %v", err)
	}
	if got != before {
		t.Errorf("при отказе Seed должен вернуть текущие счётчики %s, получено %s", before, got)
	}
	if after := rowCounts(t, db); after != before {
		t.Fatalf("данные изменились при отказе: было %s, стало %s", before, after)
	}
	var marked int64
	if err := db.Model(&models.Expense{}).Where("client_id = ? AND amount_kopecks = 1", id).Count(&marked).Error; err != nil {
		t.Fatalf("проверка метки: %v", err)
	}
	if marked != 1 {
		t.Errorf("метка пропала (%d): данные были перезаписаны", marked)
	}
}

func TestSeedResetReplacesOnlyDemoClientData(t *testing.T) {
	db := testutil.NewDB(t)
	ds := Generate()
	if _, err := Seed(db, ds, false); err != nil {
		t.Fatalf("первый Seed: %v", err)
	}
	id, _ := demoClientID(t, db)

	// Чужой клиент с доходом, а у демо-клиента — код активации и токен.
	other := testutil.CreateClient(t, db, "Другой клиент", "Другая сфера")
	if err := db.Create(&models.Income{
		ClientID: other.ID, Category: "Прочее", AmountKopecks: 12300,
		Date: date(2026, time.September, 1),
	}).Error; err != nil {
		t.Fatalf("доход другого клиента: %v", err)
	}
	var demo models.Client
	if err := db.First(&demo, "id = ?", id).Error; err != nil {
		t.Fatalf("демо-клиент: %v", err)
	}
	if err := db.Create(&models.ActivationCode{
		ClientID: demo.ID, CodeHash: "demo-code-hash", Label: "директор", ExpiresAt: time.Now().Add(time.Hour),
	}).Error; err != nil {
		t.Fatalf("код активации: %v", err)
	}
	testutil.CreateToken(t, db, demo.ID, time.Now().Add(time.Hour), false)

	// Портим данные демо-клиента: удаляем один доход.
	if err := db.Exec("DELETE FROM incomes WHERE id IN "+
		"(SELECT id FROM incomes WHERE client_id = ? LIMIT 1)", id).Error; err != nil {
		t.Fatalf("порча данных: %v", err)
	}

	got, err := Seed(db, ds, true)
	if err != nil {
		t.Fatalf("Seed с reset: %v", err)
	}
	if want := CountsOf(ds); got != want {
		t.Fatalf("после reset записано %s, ожидалось %s", got, want)
	}
	if inDB := rowCounts(t, db); inDB != got {
		t.Fatalf("в базе %s, Seed вернул %s", inDB, got)
	}

	var otherIncomes int64
	if err := db.Model(&models.Income{}).Where("client_id = ?", other.ID).Count(&otherIncomes).Error; err != nil {
		t.Fatalf("доходы другого клиента: %v", err)
	}
	if otherIncomes != 1 {
		t.Errorf("у другого клиента %d доходов, ожидался 1: reset затронул чужие данные", otherIncomes)
	}

	var codes, tokens int64
	if err := db.Model(&models.ActivationCode{}).Where("client_id = ? AND used_at IS NULL AND revoked_at IS NULL", demo.ID).Count(&codes).Error; err != nil {
		t.Fatalf("коды активации: %v", err)
	}
	if err := db.Model(&models.AuthToken{}).Where("client_id = ? AND revoked_at IS NULL", demo.ID).Count(&tokens).Error; err != nil {
		t.Fatalf("токены: %v", err)
	}
	if codes != 1 || tokens != 1 {
		t.Errorf("после reset кодов %d, токенов %d, ожидалось по 1: авторизация демо-клиента не должна сбрасываться", codes, tokens)
	}
}

// Сбой на последнем шаге записи (слишком длинный заголовок срока) откатывает
// всё: и таблицы, записанные до него, и создание клиента.
func TestSeedRollsBackOnFailure(t *testing.T) {
	db := testutil.NewDB(t)
	ds := Generate()
	ds.Deadlines[len(ds.Deadlines)-1].Title = strings.Repeat("я", 300) // varchar(255)

	_, err := Seed(db, ds, false)

	if err == nil {
		t.Fatal("ожидалась ошибка записи")
	}
	if errors.Is(err, ErrDataExists) {
		t.Fatalf("ожидалась ошибка записи, а не отказ: %v", err)
	}
	if _, found := demoClientID(t, db); found {
		t.Error("демо-клиент создан, хотя транзакция должна была откатиться")
	}
	for _, m := range []any{
		&models.BalanceSnapshot{}, &models.Income{}, &models.Expense{},
		&models.Receivable{}, &models.Payable{}, &models.Deadline{},
	} {
		var n int64
		if err := db.Model(m).Count(&n).Error; err != nil {
			t.Fatalf("подсчёт: %v", err)
		}
		if n != 0 {
			t.Errorf("после отката в %T осталось %d строк", m, n)
		}
	}
}
