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

// Клиент налогового теста (5% и 1%, данные на 14 декабря 2026) с повышением ставки до 10% с 1 июля: налоговый период год, поэтому 9 месяцев и
// год считаются по 10% со всей накопленной базы, а 1 квартал и полугодие остаются по 5%; авансы прошлых кварталов засчитываются. Цифры
// посчитаны руками: накопленная база 300 000, 1 700 000, 3 100 000, 3 400 000 (доходы 1, 3, 4,5 и 5 млн минус принятые расходы 0,7, 1,3, 1,4 и 1,6 млн).
func TestTaxByTheRateOfTheEndOfThePeriodWhenTheProfileChangesInsideTheYear(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "Ставка меняется")
	addPeriod(t, db, c.ID, dayOf(2026, 7, 1), models.TaxRegimeUSNIncomeExpense, 1000, 100, nil)

	o, err := svc.TaxOverview(ctx, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	wantPay := []int64{kop(15_000), kop(85_000), kop(310_000), kop(340_000)}
	wantInc := []int64{kop(15_000), kop(70_000), kop(225_000), kop(30_000)}
	for i, q := range o.Quarters {
		if q.ToPayKopecks != wantPay[i] || q.IncrementKopecks != wantInc[i] || q.OverpaidKopecks != 0 {
			t.Errorf("строка %d: к уплате %d, прирост %d, переплата %d", i, q.ToPayKopecks, q.IncrementKopecks, q.OverpaidKopecks)
		}
	}
	if o.Profile.Regime != models.TaxRegimeUSNIncomeExpense || o.Profile.RateBps != 1000 || o.Profile.MinTaxBps != 100 {
		t.Errorf("профиль на дату данных: %+v", o.Profile)
	}
	if o.YearEstimateKopecks != kop(340_000) || o.YearExtraKopecks != kop(30_000) || o.YearOverpaidKopecks != 0 {
		t.Errorf("год: %+v", o)
	}

	h1, err := svc.TaxUsn(ctx, c.ID, "h1", 0)
	if err != nil {
		t.Fatal(err)
	}
	if h1.RateBps != 500 || h1.MinTaxBps != 100 || h1.ToPayKopecks != kop(85_000) {
		t.Errorf("полугодие считается по условиям на его конец: %+v", h1)
	}
	m9, err := svc.TaxUsn(ctx, c.ID, "m9", 0)
	if err != nil {
		t.Fatal(err)
	}
	if m9.RateBps != 1000 || m9.TaxKopecks != kop(310_000) || m9.ToPayKopecks != kop(310_000) || m9.IncrementKopecks != kop(225_000) ||
		m9.MinTaxKopecks != kop(45_000) /* 1% от 4 500 000 */ {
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
	if !contains(ids, tax.QRateBasis) || !contains(ids, tax.QProfileChanged) || !contains(ids, tax.QPreviousLosses) || contains(ids, tax.QRateBasisIncome) {
		t.Errorf("вопросы: %v", ids)
	}
}

// Ставка упала с 1 июля: аванс за 9 месяцев ноль, излишек ранее исчисленных авансов показан как переплата, а не как отрицательная сумма.
func TestOverpaidAdvancesAreShownNotNegative(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "Переплата авансов")
	// 5% до 30 июня и 0,5% с 1 июля: налог полугодия 85 000, девяти месяцев 0,5% × 3 100 000 = 15 500, года 0,5% × 3 400 000 = 17 000
	addPeriod(t, db, c.ID, dayOf(2026, 7, 1), models.TaxRegimeUSNIncomeExpense, 50, 100, nil)
	o, err := svc.TaxOverview(ctx, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	// минимальный налог 1% от доходов: 9 месяцев 45 000 (больше налога 15 500), год 50 000; он и является суммой «к уплате»
	wantPay := []int64{kop(15_000), kop(85_000), kop(45_000), kop(50_000)}
	wantInc := []int64{kop(15_000), kop(70_000), 0, 0}
	wantOver := []int64{0, 0, kop(40_000), kop(35_000)}
	for i, q := range o.Quarters {
		if q.ToPayKopecks != wantPay[i] || q.IncrementKopecks != wantInc[i] || q.OverpaidKopecks != wantOver[i] {
			t.Errorf("строка %d: к уплате %d, аванс %d, переплата %d", i, q.ToPayKopecks, q.IncrementKopecks, q.OverpaidKopecks)
		}
	}
	if o.YearExtraKopecks != 0 || o.YearOverpaidKopecks != kop(35_000) {
		t.Errorf("год: доплата %d, переплата %d", o.YearExtraKopecks, o.YearOverpaidKopecks)
	}
	m9, err := svc.TaxUsn(ctx, c.ID, "m9", 0)
	if err != nil {
		t.Fatal(err)
	}
	if m9.IncrementKopecks != 0 || m9.OverpaidKopecks != kop(40_000) {
		t.Errorf("9 месяцев: аванс %d, переплата %d", m9.IncrementKopecks, m9.OverpaidKopecks)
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

// Период, начинающийся в день даты данных, уже действует; начинающийся на следующий день, нет. Объект один, меняется только ставка.
func TestPeriodBoundaryAtTheDataDate(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "Граница периода")
	addPeriod(t, db, c.ID, dayOf(2026, 12, 15), models.TaxRegimeUSNIncomeExpense, 600, 100, nil)
	o, err := svc.TaxOverview(ctx, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	if o.Profile.RateBps != 500 || o.YearEstimateKopecks != kop(170_000) {
		t.Errorf("период со следующего дня уже действует: %+v", o.Profile)
	}
	if err := db.Model(&models.TaxProfilePeriod{}).Where("client_id = ?", c.ID).Update("valid_from", dayOf(2026, 12, 14)).Error; err != nil {
		t.Fatal(err)
	}
	o, err = svc.TaxOverview(ctx, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	if o.Profile.RateBps != 600 || o.YearEstimateKopecks != kop(204_000) { // 6% от базы 3 400 000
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

// НДС в доходе: у плательщика НДС налоговая база берётся без НДС строки дохода, отчёты показывают доход «до и после НДС»; у неплательщика
// и там, где статус неизвестен, доход как в учёте. Доходы клиента: 1 000 000, 2 000 000, 1 500 000 и 500 000 рублей, НДС 50 000 в январе и
// 30 000 в июле (цифры посчитаны руками).
func TestTaxIncomeWithoutVATOfAVATPayer(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "НДС в доходе")
	if err := db.Model(&models.TaxProfile{}).Where("client_id = ?", c.ID).Updates(map[string]any{"regime": models.TaxRegimeUSNIncome, "rate_bps": 600, "min_tax_bps": 0}).Error; err != nil {
		t.Fatal(err)
	}
	for date, vat := range map[time.Time]int64{dayOf(2026, 1, 10): kop(50_000), dayOf(2026, 7, 7): kop(30_000)} {
		if err := db.Model(&models.Income{}).Where("client_id = ? AND date = ?", c.ID, date).Update("vat_kopecks", vat).Error; err != nil {
			t.Fatal(err)
		}
	}
	check := func(label string, vatExcluded, income int64) {
		t.Helper()
		r, err := svc.TaxUsn(ctx, c.ID, "year", 0)
		if err != nil {
			t.Fatal(err)
		}
		if r.VATInIncomeKopecks != vatExcluded || r.IncomeKopecks != income || r.IncomeWithVATKopecks != kop(5_000_000) || r.TaxKopecks != income*6/100 {
			t.Errorf("%s: НДС в доходе %d, доход %d, с НДС %d, налог %d", label, r.VATInIncomeKopecks, r.IncomeKopecks, r.IncomeWithVATKopecks, r.TaxKopecks)
		}
	}
	check("статус неизвестен", 0, kop(5_000_000))
	if err := db.Create(&models.ClientProfile{ClientID: c.ID, VATPayer: boolPtr(false)}).Error; err != nil {
		t.Fatal(err)
	}
	check("не плательщик", 0, kop(5_000_000))
	if err := db.Model(&models.ClientProfile{}).Where("client_id = ?", c.ID).Update("vat_payer", true).Error; err != nil {
		t.Fatal(err)
	}
	check("плательщик", kop(80_000), kop(4_920_000))

	o, err := svc.TaxOverview(ctx, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	want := []struct{ vat, income, with int64 }{{kop(50_000), kop(950_000), kop(1_000_000)}, {kop(50_000), kop(2_950_000), kop(3_000_000)},
		{kop(80_000), kop(4_420_000), kop(4_500_000)}, {kop(80_000), kop(4_920_000), kop(5_000_000)}}
	for i, q := range o.Quarters {
		if q.VATInIncomeKopecks != want[i].vat || q.IncomeKopecks != want[i].income || q.IncomeWithVATKopecks != want[i].with {
			t.Errorf("строка %d: НДС %d, доход %d, с НДС %d", i, q.VATInIncomeKopecks, q.IncomeKopecks, q.IncomeWithVATKopecks)
		}
	}
	if o.Quarters[0].TaxKopecks != kop(950_000)*6/100 {
		t.Errorf("налог первого квартала от дохода без НДС: %d", o.Quarters[0].TaxKopecks)
	}
}
