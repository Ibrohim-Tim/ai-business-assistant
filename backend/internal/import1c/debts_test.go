package import1c

import (
	"testing"
	"time"

	"assistant-backend/internal/debts"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Динамика долга по месяцам (движок), сроки долгов при записи в базу и то, что ручной срок и настройка клиента переживают загрузку.

func debtWorld() []Entry {
	return book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(50000)},
		ent{date: "2023-01-10", dt: "41.01", kt: "60.01", kop: rub(100), sk: [3]string{supA, "Д", "П1"}},
		ent{date: "2023-01-20", dt: "41.01", kt: "60.01", kop: rub(50), sk: [3]string{supA, "Д", "П2"}},
		// в марте оплата гасит самый старый счёт (FIFO): остаётся 50 из января и 50 из второго
		ent{date: "2023-03-05", dt: "60.01", kt: "51", kop: rub(100), sd: [3]string{supA, "Д", "С1"}},
		ent{date: "2023-05-10", dt: "41.01", kt: "60.01", kop: rub(30), sk: [3]string{supA, "Д", "П3"}},
		ent{date: "2023-02-10", dt: "62.01", kt: "90.01.1", kop: rub(70), sd: [3]string{cust, "Д", "Р1"}, sk: [3]string{"Розничная торговля"}},
	)
}

func debtRun(t *testing.T) *Result {
	t.Helper()
	o := testOpts
	o.Cutoff = Day(2023, 5, 31)
	return mustRun(t, debtWorld(), o)
}

func TestDebtHistoryByMonth(t *testing.T) {
	r := debtRun(t)
	got := map[string]int64{}
	for _, h := range r.DebtHistory {
		if h.Income {
			continue // дебиторка проверяется в TestBuildRowsMarksTermAssumedAndHistory
		}
		got[h.Month.Format("2006-01")] = h.Amount
	}
	want := map[string]int64{
		"2023-01": rub(150), "2023-02": rub(150), // месяц без проводок: остаток переносится
		"2023-03": rub(50), "2023-04": rub(50), // оплата погасила 100 из первого счёта
		"2023-05": rub(80),
	}
	for m, w := range want {
		if got[m] != w {
			t.Errorf("месяц %s: %d, ожидалось %d", m, got[m], w)
		}
	}
	if len(got) != len(want) {
		t.Errorf("лишние месяцы: %v", got)
	}
	// последний месяц равен долгу на отсечку
	var open int64
	for _, p := range r.Payables {
		open += p.Amount
	}
	if got["2023-05"] != open {
		t.Errorf("последний месяц %d, открытые счета %d", got["2023-05"], open)
	}
}

func TestDebtHistoryKeepsOnlyLastYear(t *testing.T) {
	es := []ent{{date: "2022-12-31", dt: "51", kt: "000", kop: rub(50000)}}
	for m := 1; m <= 12; m++ {
		for _, y := range []int{2023, 2024} {
			es = append(es, ent{date: time.Date(y, time.Month(m), 10, 0, 0, 0, 0, time.UTC).Format("2006-01-02"), dt: "41.01", kt: "60.01", kop: rub(1), sk: [3]string{supA, "Д", "П"}})
		}
	}
	o := testOpts
	o.Cutoff = Day(2024, 12, 31)
	r := mustRun(t, book(es...), o)
	months := map[string]bool{}
	for _, h := range r.DebtHistory {
		months[h.Month.Format("2006-01")] = true
	}
	if len(months) != DebtHistoryMonths || !months["2024-12"] || !months["2024-01"] || months["2023-12"] {
		t.Errorf("месяцы истории: %v", months)
	}
}

func TestBuildRowsMarksTermAssumedAndHistory(t *testing.T) {
	r := debtRun(t)
	al := NewAliases()
	al.Assign(r)
	rows := BuildRows(r, al)
	for _, p := range rows.Payables {
		if !p.TermAssumed || p.DocumentDate == nil || p.CounterpartyName != "Поставщик 001" {
			t.Errorf("кредиторка: %+v", p)
		}
	}
	if len(rows.Receivables) != 1 {
		t.Fatalf("строк дебиторки %d", len(rows.Receivables))
	}
	if p := rows.Receivables[0]; !p.TermAssumed || p.DocumentDate == nil || p.CounterpartyName != "Покупатель 001" || p.DocumentDate.Format("2006-01-02") != "2025-02-10" || p.DueDate.Format("2006-01-02") != "2025-02-24" {
		t.Errorf("дебиторка: %+v", p)
	}
	if len(rows.DebtHistory) == 0 {
		t.Fatal("истории нет")
	}
	sides := map[string]string{}
	for _, h := range rows.DebtHistory {
		sides[h.Side] = h.Counterparty
	}
	if sides[models.DebtSideSupplier] != "Поставщик 001" || sides[models.DebtSideCustomer] != "Покупатель 001" || len(sides) != 2 {
		t.Errorf("история по сторонам: %v", sides)
	}
}

func TestReplaceAppliesClientTermAndKeepsCounterpartyTerm(t *testing.T) {
	db := schemaDB(t)
	r := debtRun(t)
	al := NewAliases()
	al.Assign(r)
	id, _, err := Replace(db, BuildRows(r, al), paid, nil)
	if err != nil {
		t.Fatal(err)
	}
	due := func() map[string]string {
		var rows []models.Payable
		db.Where("client_id = ?", id).Order("document_date, amount_kopecks").Find(&rows)
		out := map[string]string{}
		for _, p := range rows {
			out[p.DocumentDate.Format("2006-01-02")] = p.DueDate.Format("2006-01-02")
		}
		return out
	}
	// сдвиг на 2 года: счёт от 20 января 2023 имеет дату документа 2025-01-20 и срок +14 (срок клиента по умолчанию)
	if got := due()["2025-01-20"]; got != "2025-02-03" {
		t.Fatalf("срок по умолчанию: %s", got)
	}
	// настройка клиента и срок контрагента, затем перезагрузка того же набора
	if err := db.Model(&models.Client{}).Where("id = ?", id).Update("payment_term_suppliers_days", 30).Error; err != nil {
		t.Fatal(err)
	}
	if err := debts.SetTerm(db, id, models.DebtSideSupplier, "Поставщик 001", 45); err != nil {
		t.Fatal(err)
	}
	if _, _, err := Replace(db, BuildRows(r, al), paid, nil); err != nil {
		t.Fatal(err)
	}
	if got := due()["2025-01-20"]; got != "2025-03-06" {
		t.Errorf("срок контрагента (45 дней) пережил загрузку: %s, ожидалось 2025-03-06", got)
	}
	var n int64
	db.Model(&models.DebtTerm{}).Where("client_id = ?", id).Count(&n)
	if n != 1 {
		t.Errorf("срок контрагента потерян при загрузке: строк %d", n)
	}
	// без срока контрагента действует настройка клиента
	if err := debts.ClearTerm(db, id, models.DebtSideSupplier, "Поставщик 001"); err != nil {
		t.Fatal(err)
	}
	if got := due()["2025-01-20"]; got != "2025-02-19" {
		t.Errorf("срок клиента (30 дней): %s, ожидалось 2025-02-19", got)
	}
	if _, _, err := Replace(db, BuildRows(r, al), paid, nil); err != nil {
		t.Fatal(err)
	}
	if got := due()["2025-01-20"]; got != "2025-02-19" {
		t.Errorf("настройка клиента пережила загрузку: %s", got)
	}
	// история заменяется, а не копится
	var h int64
	db.Model(&models.DebtHistory{}).Where("client_id = ?", id).Count(&h)
	if h != int64(len(BuildRows(r, al).DebtHistory)) {
		t.Errorf("история после повторной загрузки: %d строк, ожидалось %d", h, len(BuildRows(r, al).DebtHistory))
	}
}

func TestReplaceDoesNotTouchOtherClientsTerms(t *testing.T) {
	db := schemaDB(t)
	other := testutil.CreateClient(t, db, "Чужой для долгов", "")
	if err := db.Create(&models.DebtTerm{ClientID: other.ID, Side: models.DebtSideSupplier, Counterparty: "Поставщик 001", Days: 9}).Error; err != nil {
		t.Fatal(err)
	}
	r := debtRun(t)
	al := NewAliases()
	al.Assign(r)
	if _, _, err := Replace(db, BuildRows(r, al), paid, nil); err != nil {
		t.Fatal(err)
	}
	var n int64
	db.Model(&models.DebtTerm{}).Where("client_id = ?", other.ID).Count(&n)
	if n != 1 {
		t.Errorf("срок чужого клиента затронут: %d", n)
	}
}
