package reports_test

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/tax"
	"assistant-backend/internal/testutil"
)

func addPeriod(t *testing.T, db *gorm.DB, id uuid.UUID, from time.Time, regime string, rate, minTax int, vat *bool) {
	t.Helper()
	if err := db.Create(&models.TaxProfilePeriod{ClientID: id, ValidFrom: from, Regime: regime, RateBps: rate, MinTaxBps: minTax, VATPayer: vat}).Error; err != nil {
		t.Fatal(err)
	}
}

func boolPtr(v bool) *bool { return &v }

// Клиент налогового теста (5% и 1%, данные на 14 декабря 2026) с переходом на «доходы» по ставке 1% с 1 июля: полугодие и первый квартал
// считаются как прежде, остальное по частям; цифры посчитаны руками.
func TestTaxByPartsWhenTheProfileChangesInsideTheYear(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "Налоги по частям")
	addPeriod(t, db, c.ID, dayOf(2026, 7, 1), models.TaxRegimeUSNIncome, 100, 0, nil)

	o, err := svc.TaxOverview(ctx, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	// 1 кв. 15 000 и полугодие 85 000 как раньше; 9 месяцев: 85 000 + 1% от 1 500 000 = 100 000; год: 85 000 + 1% от 2 000 000 = 105 000
	wantPay := []int64{kop(15_000), kop(85_000), kop(100_000), kop(105_000)}
	wantInc := []int64{kop(15_000), kop(70_000), kop(15_000), kop(5_000)}
	for i, q := range o.Quarters {
		if q.ToPayKopecks != wantPay[i] || q.IncrementKopecks != wantInc[i] {
			t.Errorf("строка %d: к уплате %d, прирост %d", i, q.ToPayKopecks, q.IncrementKopecks)
		}
	}
	if o.Profile.Regime != models.TaxRegimeUSNIncome || o.Profile.RateBps != 100 || o.Profile.MinTaxBps != 0 {
		t.Errorf("профиль на дату данных: %+v", o.Profile)
	}
	if o.YearEstimateKopecks != kop(105_000) || o.YearExtraKopecks != kop(5_000) {
		t.Errorf("год: %+v", o)
	}

	h1, err := svc.TaxUsn(ctx, c.ID, "h1", 0)
	if err != nil {
		t.Fatal(err)
	}
	if h1.Regime != models.TaxRegimeUSNIncomeExpense || h1.RateBps != 500 || h1.MinTaxBps != 100 || h1.ToPayKopecks != kop(85_000) {
		t.Errorf("полугодие считается по условиям до смены: %+v", h1)
	}
	m9, err := svc.TaxUsn(ctx, c.ID, "m9", 0)
	if err != nil {
		t.Fatal(err)
	}
	if m9.Regime != models.TaxRegimeUSNIncome || m9.RateBps != 100 || m9.MinTaxBps != 0 || m9.TaxKopecks != kop(100_000) || m9.ToPayKopecks != kop(100_000) ||
		m9.MinTaxKopecks != kop(30_000) /* минимальный налог первой части: 1% от 3 000 000 */ {
		t.Errorf("9 месяцев: %+v", m9)
	}

	qs, err := svc.TaxQuestions(ctx, c.ID, "year", 0)
	if err != nil {
		t.Fatal(err)
	}
	var ids []string
	for _, q := range qs {
		ids = append(ids, q.ID)
	}
	if !contains(ids, tax.QRateBasisIncome) || !contains(ids, tax.QProfileChanged) || contains(ids, tax.QVATIncluded) || contains(ids, tax.QPreviousLosses) {
		t.Errorf("вопросы: %v", ids)
	}
}

func contains(list []string, v string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}

// Период, начинающийся в день даты данных, уже действует; начинающийся на следующий день, нет.
func TestPeriodBoundaryAtTheDataDate(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "Граница периода")
	addPeriod(t, db, c.ID, dayOf(2026, 12, 15), models.TaxRegimeUSNIncome, 100, 0, nil)
	o, err := svc.TaxOverview(ctx, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	if o.Profile.Regime != models.TaxRegimeUSNIncomeExpense {
		t.Errorf("период со следующего дня уже действует: %+v", o.Profile)
	}
	if err := db.Model(&models.TaxProfilePeriod{}).Where("client_id = ?", c.ID).Update("valid_from", dayOf(2026, 12, 14)).Error; err != nil {
		t.Fatal(err)
	}
	o, err = svc.TaxOverview(ctx, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	if o.Profile.Regime != models.TaxRegimeUSNIncome || o.Profile.RateBps != 100 {
		t.Errorf("период со дня данных не действует: %+v", o.Profile)
	}
}

// Текущий режим без расчёта закрывает все отчёты «Налоги»; прошлый режим без расчёта закрывает только периоды, которые его захватывают.
func TestUnsupportedRegimeInHistory(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "Режим в истории")
	addPeriod(t, db, c.ID, dayOf(2026, 10, 1), models.TaxRegimeOSNO, 0, 0, nil)

	// на дату данных действует ОСНО: ничего не считается, в том числе прошлый год
	for name, call := range map[string]func() error{
		"обзор":     func() error { _, err := svc.TaxOverview(ctx, c.ID); return err },
		"расчёт":    func() error { _, err := svc.TaxUsn(ctx, c.ID, "h1", 0); return err },
		"прошлый":   func() error { _, err := svc.TaxUsn(ctx, c.ID, "year", 2025); return err },
		"календарь": func() error { _, err := svc.TaxCalendar(ctx, c.ID, "all"); return err },
		"вопросы":   func() error { _, err := svc.TaxQuestions(ctx, c.ID, "year", 0); return err },
	} {
		if err := call(); !errors.Is(err, reports.ErrTaxRegimeUnsupported) {
			t.Errorf("%s при текущем режиме без расчёта: %v", name, err)
		}
	}

	// ОСНО в первом полугодии, УСН «доходы» с 1 июля: режим на дату данных поддерживается, но периоды, захватывающие ОСНО, закрыты
	if err := db.Model(&models.TaxProfile{}).Where("client_id = ?", c.ID).Update("regime", models.TaxRegimeOSNO).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Model(&models.TaxProfilePeriod{}).Where("client_id = ?", c.ID).Updates(map[string]any{
		"valid_from": dayOf(2026, 7, 1), "regime": models.TaxRegimeUSNIncome, "rate_bps": 100, "min_tax_bps": 0}).Error; err != nil {
		t.Fatal(err)
	}
	for name, call := range map[string]func() error{
		"обзор (в году ОСНО)": func() error { _, err := svc.TaxOverview(ctx, c.ID); return err },
		"полугодие":           func() error { _, err := svc.TaxUsn(ctx, c.ID, "h1", 0); return err },
		"год":                 func() error { _, err := svc.TaxUsn(ctx, c.ID, "year", 0); return err },
		"вопросы":             func() error { _, err := svc.TaxQuestions(ctx, c.ID, "year", 0); return err },
	} {
		if err := call(); !errors.Is(err, reports.ErrTaxRegimeUnsupported) {
			t.Errorf("%s: %v", name, err)
		}
	}
	if _, err := svc.TaxCalendar(ctx, c.ID, "all"); err != nil {
		t.Errorf("календарь при поддерживаемом режиме на дату данных: %v", err)
	}
}

// Оценка суммы строки календаря даётся только по периоду без неподдерживаемых частей.
func TestCalendarEstimateNeedsASupportedPeriod(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "Календарь и режим")
	if err := db.Create(&models.Deadline{ClientID: c.ID, Title: tax.TitleYear, DueDate: dayOf(2027, 3, 25)}).Error; err != nil {
		t.Fatal(err)
	}
	tagOf := func() (string, *int64) {
		cal, err := svc.TaxCalendar(ctx, c.ID, "all")
		if err != nil {
			t.Fatal(err)
		}
		for _, it := range cal.Items {
			if it.Title == tax.TitleYear {
				return it.AmountTag, it.AmountKopecks
			}
		}
		t.Fatal("строки года нет в календаре")
		return "", nil
	}
	if tag, amount := tagOf(); tag != tax.TagEstimate || amount == nil || *amount != kop(15_000) {
		t.Fatalf("контроль: оценка года без истории: %s %v", tag, amount)
	}
	if err := db.Model(&models.TaxProfile{}).Where("client_id = ?", c.ID).Update("regime", models.TaxRegimeOSNO).Error; err != nil {
		t.Fatal(err)
	}
	addPeriod(t, db, c.ID, dayOf(2026, 7, 1), models.TaxRegimeUSNIncome, 100, 0, nil)
	if tag, amount := tagOf(); tag != tax.TagUnknown || amount != nil {
		t.Errorf("оценка года с частью ОСНО: %s %v", tag, amount)
	}
}

// Статус НДС: в начальном периоде из профиля клиента, дальше из строки периода; строка «Суммы с НДС» появляется у плательщика.
func TestVATQuestionFollowsTheStatusInForce(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "НДС по периодам")
	vatIDs := func() bool {
		qs, err := svc.TaxQuestions(ctx, c.ID, "year", 0)
		if err != nil {
			t.Fatal(err)
		}
		for _, q := range qs {
			if q.ID == tax.QVATIncluded {
				return true
			}
		}
		return false
	}
	if vatIDs() {
		t.Error("профиль клиента без строки: статус неизвестен, строки про НДС быть не должно")
	}
	if err := db.Create(&models.ClientProfile{ClientID: c.ID, VATPayer: boolPtr(true)}).Error; err != nil {
		t.Fatal(err)
	}
	if !vatIDs() {
		t.Error("плательщик с начала учёта: строка про НДС должна быть")
	}
	addPeriod(t, db, c.ID, dayOf(2026, 3, 1), models.TaxRegimeUSNIncomeExpense, 500, 100, boolPtr(false))
	if vatIDs() {
		t.Error("с марта не плательщик: на конец года строки нет")
	}
	if err := db.Model(&models.TaxProfilePeriod{}).Where("client_id = ?", c.ID).Update("vat_payer", nil).Error; err != nil {
		t.Fatal(err)
	}
	if vatIDs() {
		t.Error("неизвестный статус не равен «плательщик»")
	}
}

// Периоды чужого клиента в расчёт не попадают.
func TestPeriodsOfAnotherClientDoNotLeak(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "Свой")
	other := taxClient(t, db, "Чужой")
	addPeriod(t, db, other.ID, dayOf(2026, 2, 1), models.TaxRegimeUSNIncome, 900, 0, nil)
	o, err := svc.TaxOverview(ctx, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	if o.Profile.Regime != models.TaxRegimeUSNIncomeExpense || o.YearEstimateKopecks != kop(170_000) {
		t.Errorf("чужой период повлиял на расчёт: %+v", o)
	}
}
