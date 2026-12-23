package reports_test

import (
	"context"
	"strings"
	"testing"

	"github.com/google/uuid"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/tax"
	"assistant-backend/internal/testutil"
)

// Признак новой категории клиента (файл правил клиента) решает, уменьшает ли категория налог: yes — да, no и ask — нет, а ask ещё даёт вопрос бухгалтеру.
func TestTaxCategoryFlagsDecideWhetherTheCategoryIsDeductible(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	addFuel := func(id uuid.UUID, cat string) {
		if err := db.Create(&models.Expense{ClientID: id, Date: dayOf(2026, 1, 25), Category: cat, AmountKopecks: kop(100_000)}).Error; err != nil {
			t.Fatal(err)
		}
	}
	setFlag := func(id uuid.UUID, cat, flag string) {
		if err := db.Create(&models.ExpenseCategorySetting{ClientID: id, Category: cat, Deductible: flag}).Error; err != nil {
			t.Fatal(err)
		}
	}
	// в Q1 принято 1 300 000 (аренда, закупка, зарплата); налог по базе
	base := func(id uuid.UUID) reports.TaxUsnReport {
		u, err := svc.TaxUsn(ctx, id, "q1", 0)
		if err != nil {
			t.Fatal(err)
		}
		return u
	}
	has := func(id uuid.UUID, qid string) (string, bool) {
		qs, err := svc.TaxQuestions(ctx, id, "q1", 0)
		if err != nil {
			t.Fatal(err)
		}
		for _, q := range qs {
			if q.ID == qid {
				return q.Text, true
			}
		}
		return "", false
	}

	none := taxClient(t, db, "Без признаков")
	addFuel(none.ID, "Топливо")
	noneBase := base(none.ID)
	if noneBase.AcceptedKopecks != kop(300_000+400_000) {
		t.Fatalf("без признаков новая категория не принимается: %+v", noneBase)
	}

	yes := taxClient(t, db, "Признак да")
	addFuel(yes.ID, "Топливо")
	setFlag(yes.ID, "Топливо", models.DeductibleYes)
	if got := base(yes.ID).AcceptedKopecks; got != noneBase.AcceptedKopecks+kop(100_000) {
		t.Errorf("yes: принято %d, ожидалось на 100 000 ₽ больше, чем без признака (%d)", got, noneBase.AcceptedKopecks)
	}
	if _, ok := has(yes.ID, tax.QUndecided); ok {
		t.Error("yes: вопроса про нерешённые категории быть не должно")
	}

	no := taxClient(t, db, "Признак нет")
	addFuel(no.ID, "Топливо")
	setFlag(no.ID, "Топливо", models.DeductibleNo)
	if got := base(no.ID).AcceptedKopecks; got != noneBase.AcceptedKopecks {
		t.Errorf("no: категория не принимается, принято %d", got)
	}
	if _, ok := has(no.ID, tax.QUndecided); ok {
		t.Error("no: решение принято, вопроса нет")
	}

	ask := taxClient(t, db, "Признак спросить")
	addFuel(ask.ID, "Топливо")
	setFlag(ask.ID, "Топливо", models.DeductibleAsk)
	if got := base(ask.ID).AcceptedKopecks; got != noneBase.AcceptedKopecks {
		t.Errorf("ask: категория не принимается, принято %d", got)
	}
	text, ok := has(ask.ID, tax.QUndecided)
	if !ok || text == "" {
		t.Fatal("ask: должен быть вопрос бухгалтеру")
	}
	if want := "на " + format.Rubles(kop(100_000)); !strings.Contains(text, want) {
		t.Errorf("в вопросе должна быть сумма платежей категории (%s): %q", want, text)
	}
}

// Признаки одного клиента не действуют на другого, а у платежей других категорий признак ничего не меняет.
func TestTaxCategoryFlagsOfOneClientDoNotLeakToAnother(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	a := taxClient(t, db, "Клиент с признаком")
	b := taxClient(t, db, "Клиент без признака")
	for _, id := range []uuid.UUID{a.ID, b.ID} {
		if err := db.Create(&models.Expense{ClientID: id, Date: dayOf(2026, 1, 25), Category: "Топливо", AmountKopecks: kop(100_000)}).Error; err != nil {
			t.Fatal(err)
		}
	}
	if err := db.Create(&models.ExpenseCategorySetting{ClientID: a.ID, Category: "Топливо", Deductible: models.DeductibleYes}).Error; err != nil {
		t.Fatal(err)
	}
	ua, err := svc.TaxUsn(ctx, a.ID, "q1", 0)
	if err != nil {
		t.Fatal(err)
	}
	ub, err := svc.TaxUsn(ctx, b.ID, "q1", 0)
	if err != nil {
		t.Fatal(err)
	}
	if ua.AcceptedKopecks != ub.AcceptedKopecks+kop(100_000) {
		t.Errorf("признак должен действовать только на своего клиента: %d и %d", ua.AcceptedKopecks, ub.AcceptedKopecks)
	}
	// признак на стандартную категорию (запись в базе есть, хотя файл правил такое отвергает) стандартную таблицу не ломает: «Аренда» принимается как раньше
	if err := db.Create(&models.ExpenseCategorySetting{ClientID: b.ID, Category: "Подарки", Deductible: models.DeductibleNo}).Error; err != nil {
		t.Fatal(err)
	}
	ub2, err := svc.TaxUsn(ctx, b.ID, "q1", 0)
	if err != nil || ub2.AcceptedKopecks != ub.AcceptedKopecks {
		t.Errorf("другая категория с признаком no ничего не меняет: %d %d %v", ub2.AcceptedKopecks, ub.AcceptedKopecks, err)
	}
}
