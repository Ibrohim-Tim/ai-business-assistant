package import1c

import (
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Тесты с базой идут в пустой временной схеме тестовой базы (testutil.NewSchemaDB): рабочая база и таблицы public не затрагиваются.

func schemaDB(t *testing.T) *gorm.DB {
	t.Helper()
	db, _ := testutil.NewSchemaDB(t)
	if err := appdb.Migrate(db); err != nil {
		t.Fatal(err)
	}
	return db
}

var paid = Day(2027, 12, 2)

func TestReplaceWritesAndControlsEndToEnd(t *testing.T) {
	db := schemaDB(t)
	o, r, al, rows := newWorld(t)
	var findings int
	id, counts, err := Replace(db, rows, paid, func(tx *gorm.DB, _ uuid.UUID, stored Rows) error {
		findings = len(Control(world(), o, r, al, stored).Findings)
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if want := CountsOf(rows); counts != want {
		t.Errorf("записано %s, ожидалось %s", counts, want)
	}
	if findings != 0 {
		t.Errorf("контроль по прочитанным из базы строкам нашёл %d расхождений", findings)
	}
	var c models.Client
	if err := db.First(&c, "id = ?", id).Error; err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(c.Name, "(тест)") || c.Name != ClientName || c.PaidUntil == nil || !c.PaidUntil.Equal(paid) {
		t.Errorf("клиент пилота: %+v", c)
	}
}

func TestReplaceIsIdempotentAndDoesNotTouchOtherClients(t *testing.T) {
	db := schemaDB(t)
	_, _, _, rows := newWorld(t)
	other := testutil.CreateClient(t, db, "Другой клиент", "")
	db.Create(&models.Income{ClientID: other.ID, Category: "X", AmountKopecks: 777, Date: Day(2025, 1, 1)})
	db.Create(&models.Payable{ClientID: other.ID, CounterpartyName: "Чужой", AmountKopecks: 5})

	id1, c1, err := Replace(db, rows, paid, nil)
	if err != nil {
		t.Fatal(err)
	}
	first, _ := ReadRows(db, id1)
	id2, c2, err := Replace(db, rows, paid, nil)
	if err != nil {
		t.Fatal(err)
	}
	second, _ := ReadRows(db, id2)
	if id1 != id2 || c1 != c2 {
		t.Errorf("повторный запуск: клиент %v/%v, строки %s и %s", id1, id2, c1, c2)
	}
	if len(first.Incomes) != len(second.Incomes) || len(first.Balances) != len(second.Balances) {
		t.Errorf("после повторной загрузки строки удвоились или пропали")
	}
	for i := range first.Expenses {
		if first.Expenses[i].AmountKopecks != second.Expenses[i].AmountKopecks || first.Expenses[i].Category != second.Expenses[i].Category || !first.Expenses[i].Date.Equal(second.Expenses[i].Date) {
			t.Fatalf("расход %d изменился между загрузками", i)
		}
	}
	// изъятия записаны, не удвоились при повторной загрузке и чужому клиенту строк не добавили
	if len(second.Withdrawals) != len(rows.Withdrawals) || len(rows.Withdrawals) == 0 || len(first.Withdrawals) != len(second.Withdrawals) {
		t.Errorf("изъятия: в базе %d и %d, в наборе %d", len(first.Withdrawals), len(second.Withdrawals), len(rows.Withdrawals))
	}
	var foreign int64
	db.Model(&models.CashWithdrawal{}).Where("client_id = ?", other.ID).Count(&foreign)
	if foreign != 0 {
		t.Errorf("у чужого клиента появились строки изъятий: %d", foreign)
	}
	var n int64
	db.Model(&models.Income{}).Where("client_id = ?", other.ID).Count(&n)
	var m int64
	db.Model(&models.Payable{}).Where("client_id = ?", other.ID).Count(&m)
	if n != 1 || m != 1 {
		t.Errorf("строки чужого клиента затронуты: доходы %d, кредиторка %d", n, m)
	}
	var clients int64
	db.Model(&models.Client{}).Where("name = ?", ClientName).Count(&clients)
	if clients != 1 {
		t.Errorf("клиентов пилота %d, ожидался один", clients)
	}
}

func TestReplaceRollsBackWhenTheControlFails(t *testing.T) {
	db := schemaDB(t)
	_, _, _, rows := newWorld(t)
	id, before, err := Replace(db, rows, paid, nil)
	if err != nil {
		t.Fatal(err)
	}
	changed := rows
	changed.Incomes = append([]models.Income(nil), rows.Incomes...)
	changed.Incomes[0].AmountKopecks += 12345
	_, _, err = Replace(db, changed, paid, func(*gorm.DB, uuid.UUID, Rows) error { return ErrControlFailed })
	if !errors.Is(err, ErrControlFailed) {
		t.Fatalf("ошибка %v", err)
	}
	stored, _ := ReadRows(db, id)
	if CountsOf(stored) != before || stored.Incomes[0].AmountKopecks != rows.Incomes[0].AmountKopecks {
		t.Errorf("откат не вернул прежние данные: %s, доход %d", CountsOf(stored), stored.Incomes[0].AmountKopecks)
	}
}

func TestReplaceDetectsALostRow(t *testing.T) {
	db := schemaDB(t)
	_, _, _, rows := newWorld(t)
	rows.Deadlines = append(rows.Deadlines, models.Deadline{Title: strings.Repeat("я", 300), DueDate: time.Now()}) // длиннее varchar(255): запись должна упасть, а не потеряться
	if _, _, err := Replace(db, rows, paid, nil); err == nil {
		t.Error("слишком длинное название срока должно остановить загрузку")
	}
	var n int64
	db.Model(&models.Client{}).Where("name = ?", ClientName).Count(&n)
	if n != 0 {
		t.Errorf("после неудачной загрузки клиент остался: %d", n)
	}
}

func TestEnsureDatabaseRefusesOtherNames(t *testing.T) {
	for _, dsn := range []string{"host=127.0.0.1 user=u password=SYNTHETIC-pw dbname=assistant port=5432", "host=127.0.0.1 user=u password=SYNTHETIC-pw dbname=assistant_test port=5432"} {
		_, err := EnsureDatabase(t.Context(), dsn)
		if err == nil || strings.Contains(err.Error(), "SYNTHETIC-pw") {
			t.Errorf("создание чужой базы должно быть отвергнуто без пароля в тексте: %v", err)
		}
	}
}
