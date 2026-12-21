package reports_test

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/tax"
	"assistant-backend/internal/testutil"
)

func kop(rub int64) int64 { return rub * 100 }

func dayOf(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 0, 0, 0, 0, time.UTC) }

// taxClient — клиент с налоговым профилем 5% / 1%, снимком остатка на 14 декабря 2026 и данными, посчитанными руками (как в тесте пакета tax).
func taxClient(t *testing.T, db *gorm.DB, name string) models.Client {
	t.Helper()
	c := testutil.CreateClient(t, db, name, "")
	if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: dayOf(2026, 12, 14), BalanceKopecks: kop(100)}).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&models.TaxProfile{ClientID: c.ID, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 500, MinTaxBps: 100}).Error; err != nil {
		t.Fatal(err)
	}
	for _, in := range []struct {
		date   time.Time
		amount int64
	}{
		{dayOf(2026, 1, 10), kop(1_000_000)}, {dayOf(2026, 4, 5), kop(2_000_000)}, {dayOf(2026, 7, 7), kop(1_500_000)}, {dayOf(2026, 10, 9), kop(500_000)},
		{dayOf(2025, 12, 30), kop(9_999_999)},
	} {
		if err := db.Create(&models.Income{ClientID: c.ID, Date: in.date, AmountKopecks: in.amount}).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, e := range []struct {
		date     time.Time
		category string
		amount   int64
	}{
		{dayOf(2026, 1, 12), "Аренда", kop(300_000)}, {dayOf(2026, 1, 15), "Закупка товара", kop(400_000)},
		{dayOf(2026, 1, 20), models.ExpenseNeedsReview, kop(50_000)}, {dayOf(2026, 1, 21), "Основные средства", kop(70_000)},
		{dayOf(2026, 4, 10), "Зарплата", kop(600_000)}, {dayOf(2026, 7, 12), "Реклама", kop(100_000)}, {dayOf(2026, 10, 12), "Аренда", kop(200_000)},
	} {
		if err := db.Create(&models.Expense{ClientID: c.ID, Date: e.date, Category: e.category, AmountKopecks: e.amount}).Error; err != nil {
			t.Fatal(err)
		}
	}
	return c
}

func TestTaxOverviewAndUsnAgainstHandCalculation(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "Налоги")
	// чужой клиент с огромными доходами в цифры не попадает
	other := taxClient(t, db, "Чужие налоги")
	if err := db.Create(&models.Income{ClientID: other.ID, Date: dayOf(2026, 2, 2), AmountKopecks: kop(777_000_000)}).Error; err != nil {
		t.Fatal(err)
	}

	o, err := svc.TaxOverview(ctx, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	if o.AsOf == nil || o.Year != 2026 || len(o.Quarters) != 4 || o.Profile.RateBps != 500 || o.Disclaimer != tax.Disclaimer || o.PaidNote == "" {
		t.Fatalf("обзор: %+v", o)
	}
	wantPay := []int64{kop(15_000), kop(85_000), kop(155_000), kop(170_000)}
	wantInc := []int64{kop(15_000), kop(70_000), kop(70_000), kop(15_000)}
	for i, q := range o.Quarters {
		if q.ToPayKopecks != wantPay[i] || q.IncrementKopecks != wantInc[i] || q.MinApplies {
			t.Errorf("строка %d: %+v", i, q)
		}
	}
	if o.Quarters[3].Status != tax.StatusPartial || o.Quarters[0].Status != tax.StatusClosed {
		t.Errorf("статусы: %s %s", o.Quarters[0].Status, o.Quarters[3].Status)
	}
	if o.YearEstimateKopecks != kop(170_000) || o.YearExtraKopecks != kop(15_000) || o.YearDueDate.Time().Format(time.DateOnly) != "2027-03-25" {
		t.Errorf("год: %+v", o)
	}

	u, err := svc.TaxUsn(ctx, c.ID, "h1", 0)
	if err != nil {
		t.Fatal(err)
	}
	if u.Period != "h1" || u.Label != "Полугодие" || u.IncomeKopecks != kop(3_000_000) || u.ExpensesKopecks != kop(1_420_000) || u.AcceptedKopecks != kop(1_300_000) ||
		u.BaseKopecks != kop(1_700_000) || u.TaxKopecks != kop(85_000) || u.MinTaxKopecks != kop(30_000) || u.ToPayKopecks != kop(85_000) ||
		u.IncrementKopecks != kop(70_000) || u.Partial || u.From.Time().Format(time.DateOnly) != "2026-01-01" || u.To.Time().Format(time.DateOnly) != "2026-06-30" {
		t.Fatalf("расчёт: %+v", u)
	}
	// что вошло и что нет
	if len(u.Included) != 3 || u.Included[0].Category != "Зарплата" || u.Included[0].AmountKopecks != kop(600_000) {
		t.Errorf("принято: %+v", u.Included)
	}
	if len(u.Excluded) != 2 || u.Excluded[0].Category != "Основные средства" || u.Excluded[1].Category != models.ExpenseNeedsReview || u.Excluded[1].AmountKopecks != kop(50_000) {
		t.Errorf("не принято: %+v", u.Excluded)
	}
	// прошлый год: данные прошлого года, окно года «текущий и прошлый»
	prev, err := svc.TaxUsn(ctx, c.ID, "year", 2025)
	if err != nil || prev.IncomeKopecks != kop(9_999_999) || prev.Year != 2025 {
		t.Fatalf("2025: %+v %v", prev, err)
	}
	if _, err := svc.TaxUsn(ctx, c.ID, "year", 2024); !errors.Is(err, reports.ErrInvalidTaxYear) {
		t.Errorf("2024: %v", err)
	}
	if _, err := svc.TaxUsn(ctx, c.ID, "q2", 0); !errors.Is(err, reports.ErrInvalidPeriod) {
		t.Errorf("q2: %v", err)
	}
}

func TestTaxNoProfileAndNoData(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	plain := testutil.CreateClient(t, db, "Без профиля", "")
	if _, err := svc.TaxOverview(ctx, plain.ID); !errors.Is(err, reports.ErrNoTaxProfile) {
		t.Errorf("обзор без профиля: %v", err)
	}
	if _, err := svc.TaxUsn(ctx, plain.ID, "year", 0); !errors.Is(err, reports.ErrNoTaxProfile) {
		t.Errorf("расчёт без профиля: %v", err)
	}
	if _, err := svc.TaxCalendar(ctx, plain.ID, "all"); !errors.Is(err, reports.ErrNoTaxProfile) {
		t.Errorf("календарь без профиля: %v", err)
	}
	if _, err := svc.TaxOverview(ctx, uuid.New()); !errors.Is(err, reports.ErrNoTaxProfile) {
		t.Errorf("неизвестный клиент: %v", err)
	}
	// профиль есть, снимков остатка нет: «данных пока нет», а не нули
	empty := testutil.CreateClient(t, db, "Профиль без данных", "")
	if err := db.Create(&models.TaxProfile{ClientID: empty.ID, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 500, MinTaxBps: 100}).Error; err != nil {
		t.Fatal(err)
	}
	o, err := svc.TaxOverview(ctx, empty.ID)
	if err != nil || o.AsOf != nil || o.Message == "" || len(o.Quarters) != 0 {
		t.Fatalf("без данных: %+v %v", o, err)
	}
}

func TestTaxCalendarTagsFilterAndWindow(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "Календарь")
	amount := kop(42_091)
	est := kop(9_999)
	for _, d := range []models.Deadline{
		{ClientID: c.ID, Title: "Уведомление об исчисленных налогах и взносах", DueDate: dayOf(2026, 12, 25)},
		{ClientID: c.ID, Title: "Единый налоговый платёж", DueDate: dayOf(2026, 12, 28), AmountKopecks: &amount},
		{ClientID: c.ID, Title: "Налог по УСН за год и декларация", DueDate: dayOf(2027, 3, 25)},
		{ClientID: c.ID, Title: "Аванс по УСН", DueDate: dayOf(2027, 4, 28)},
		{ClientID: c.ID, Title: "Аванс по УСН", DueDate: dayOf(2026, 10, 28)},                                                 // уже прошёл
		{ClientID: c.ID, Title: "Единый налоговый платёж", DueDate: dayOf(2027, 6, 14), AmountKopecks: &est, Estimated: true}, // последний день окна
		{ClientID: c.ID, Title: "Единый налоговый платёж", DueDate: dayOf(2027, 6, 15)},                                       // за окном
	} {
		if err := db.Create(&d).Error; err != nil {
			t.Fatal(err)
		}
	}
	all, err := svc.TaxCalendar(ctx, c.ID, "")
	if err != nil {
		t.Fatal(err)
	}
	if all.Filter != "all" || all.To.Time().Format(time.DateOnly) != "2027-06-14" || len(all.Items) != 5 || all.Disclaimer != tax.Disclaimer {
		t.Fatalf("календарь: %+v", all)
	}
	type row struct {
		title, due, kind, tag string
		amount                *int64
	}
	want := []row{
		{"Уведомление об исчисленных налогах и взносах", "2026-12-25", "report", "unknown", nil},
		{"Единый налоговый платёж", "2026-12-28", "payment", "known", &amount},
		{"Налог по УСН за год и декларация", "2027-03-25", "payment", "estimate", ptr(kop(15_000))}, // оценка: налог за год минус за 9 месяцев
		{"Аванс по УСН", "2027-04-28", "payment", "unknown", nil},                                   // квартал 2027 ещё не закрыт: суммы нет
		{"Единый налоговый платёж", "2027-06-14", "payment", "estimate", &est},                      // оценка, записанная загрузкой
	}
	for i, w := range want {
		g := all.Items[i]
		if g.Title != w.title || g.DueDate.Time().Format(time.DateOnly) != w.due || g.Kind != w.kind || g.AmountTag != w.tag ||
			(w.amount == nil) != (g.AmountKopecks == nil) || (w.amount != nil && *g.AmountKopecks != *w.amount) {
			t.Errorf("строка %d: %+v, ожидалось %+v", i, g, w)
		}
	}
	if all.Items[0].DaysUntilDue != 11 {
		t.Errorf("дней до срока: %d", all.Items[0].DaysUntilDue)
	}
	pay, _ := svc.TaxCalendar(ctx, c.ID, "payments")
	rep, _ := svc.TaxCalendar(ctx, c.ID, "reports")
	if len(pay.Items) != 4 || len(rep.Items) != 1 || rep.Items[0].Kind != "report" {
		t.Errorf("фильтры: платежей %d, отчётов %d", len(pay.Items), len(rep.Items))
	}
	if _, err := svc.TaxCalendar(ctx, c.ID, "weekly"); !errors.Is(err, reports.ErrInvalidPeriod) {
		t.Errorf("фильтр: %v", err)
	}
	// ближайший платёж обзора — первый платёж календаря с той же меткой
	o, _ := svc.TaxOverview(ctx, c.ID)
	if o.NextPayment == nil || o.NextPayment.Title != "Единый налоговый платёж" || o.NextPayment.AmountTag != "known" || *o.NextPayment.AmountKopecks != amount {
		t.Errorf("ближайший платёж: %+v", o.NextPayment)
	}
}

func ptr(v int64) *int64 { return &v }

// Решение пользователя по платежу «Требует проверки» меняет расчёт: исправленная категория принимается, остальные нет.
func TestTaxUsesEffectiveCategories(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	c := taxClient(t, db, "Исправленные")
	key := "fix-1"
	if err := db.Create(&models.Expense{ClientID: c.ID, Date: dayOf(2026, 1, 25), Category: models.ExpenseNeedsReview, AmountKopecks: kop(10_000), ExternalKey: key}).Error; err != nil {
		t.Fatal(err)
	}
	before, err := svc.TaxUsn(context.Background(), c.ID, "q1", 0)
	if err != nil || before.AcceptedKopecks != kop(700_000) {
		t.Fatalf("до исправления: %+v %v", before.AcceptedKopecks, err)
	}
	if err := db.Create(&models.ExpenseFix{ClientID: c.ID, ExternalKey: key, Category: "Аренда"}).Error; err != nil {
		t.Fatal(err)
	}
	after, err := svc.TaxUsn(context.Background(), c.ID, "q1", 0)
	if err != nil || after.AcceptedKopecks != kop(710_000) || after.ExpensesKopecks != before.ExpensesKopecks {
		t.Fatalf("после исправления: принято %d, всего %d, было %d", after.AcceptedKopecks, after.ExpensesKopecks, before.ExpensesKopecks)
	}
}

// Список «К проверке у бухгалтера» считается по данным клиента и периода: строки только при причине, сумма платежей без категории
// своя у каждого периода, движения не из расходов читаются из таблицы изъятий, чужие данные в список не попадают.
func TestTaxQuestionsFollowTheClientsData(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "Вопросы налогов")
	other := taxClient(t, db, "Чужие вопросы")
	if err := db.Create(&models.Expense{ClientID: other.ID, Date: dayOf(2026, 2, 2), Category: models.ExpenseNeedsReview, AmountKopecks: kop(999_999)}).Error; err != nil {
		t.Fatal(err)
	}
	texts := func(period string, id uuid.UUID) map[string]string {
		qs, err := svc.TaxQuestions(ctx, id, period, 0)
		if err != nil {
			t.Fatal(err)
		}
		out := map[string]string{}
		for _, q := range qs {
			out[q.ID] = q.Text
		}
		return out
	}
	q1 := texts("q1", c.ID)
	if q1[tax.QReviewPayments] != "Платежи без категории на "+format.Rubles(kop(50_000))+" не приняты в расходы." {
		t.Errorf("сумма без категории за 1 квартал: %q", q1[tax.QReviewPayments])
	}
	if _, ok := q1[tax.QGoodsPurchase]; !ok {
		t.Error("закупка товара есть в данных, строки нет")
	}
	if _, ok := q1[tax.QOtherMovements]; !ok {
		t.Error("основные средства есть в данных, строки нет")
	}
	if _, ok := q1[tax.QTaxesAndDues]; ok {
		t.Error("«Налогов и взносов» нет в данных, строка есть")
	}
	if !strings.Contains(q1[tax.QRateBasis], "Ставка 5% и минимальный налог 1%") {
		t.Errorf("ставка: %q", q1[tax.QRateBasis])
	}
	// период не указан: год нарастающим итогом, как у «year»; платёж без категории в октябре меняет год, но не 1 квартал
	if err := db.Create(&models.Expense{ClientID: c.ID, Date: dayOf(2026, 10, 3), Category: models.ExpenseNeedsReview, AmountKopecks: kop(10_000)}).Error; err != nil {
		t.Fatal(err)
	}
	def, year := texts("", c.ID), texts("year", c.ID)
	if def[tax.QReviewPayments] != year[tax.QReviewPayments] || !strings.Contains(year[tax.QReviewPayments], format.Rubles(kop(60_000))) {
		t.Errorf("период по умолчанию: %q / год %q", def[tax.QReviewPayments], year[tax.QReviewPayments])
	}
	if got := texts("q1", c.ID)[tax.QReviewPayments]; !strings.Contains(got, format.Rubles(kop(50_000))) {
		t.Errorf("1 квартал не должен видеть октябрь: %q", got)
	}
	// профиль 6% и 2%: ставка в тексте другая
	if err := db.Model(&models.TaxProfile{}).Where("client_id = ?", c.ID).Updates(map[string]any{"rate_bps": 600, "min_tax_bps": 200}).Error; err != nil {
		t.Fatal(err)
	}
	if got := texts("year", c.ID)[tax.QRateBasis]; !strings.Contains(got, "Ставка 6% и минимальный налог 2%") {
		t.Errorf("ставка из профиля: %q", got)
	}
	// выплата собственнику: прошлый месяц до даты данных входит, после даты данных нет
	if err := db.Create(&models.CashWithdrawal{ClientID: c.ID, Month: dayOf(2026, 12, 1), Kind: models.WithdrawalOwnerPayout, AmountKopecks: kop(10)}).Error; err != nil {
		t.Fatal(err)
	}
	if got := texts("year", c.ID)[tax.QOtherMovements]; !strings.Contains(got, "выплаты собственнику") {
		t.Errorf("выплаты: %q", got)
	}
	// чужие платежи без категории в список не попали: у «чужого» своя сумма
	if got := texts("q1", other.ID)[tax.QReviewPayments]; !strings.Contains(got, format.Rubles(kop(999_999+50_000))) {
		t.Errorf("свои суммы у другого клиента: %q", got)
	}
	// плохой период и год
	if _, err := svc.TaxQuestions(ctx, c.ID, "q2", 0); !errors.Is(err, reports.ErrInvalidPeriod) {
		t.Errorf("период: %v", err)
	}
	if _, err := svc.TaxQuestions(ctx, c.ID, "year", 2019); !errors.Is(err, reports.ErrInvalidTaxYear) {
		t.Errorf("год: %v", err)
	}
	// клиент без профиля
	bare := testutil.CreateClient(t, db, "Без профиля", "")
	if _, err := svc.TaxQuestions(ctx, bare.ID, "", 0); !errors.Is(err, reports.ErrNoTaxProfile) {
		t.Errorf("без профиля: %v", err)
	}
}

// Неподдерживаемый режим: все четыре расчёта отвечают ErrTaxRegimeUnsupported (а не цифрами по правилам «доходов минус расходов»),
// «нет профиля» остаётся отдельной ошибкой.
func TestTaxUnsupportedRegimeGivesNoNumbers(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := taxClient(t, db, "Клиент 1")
	if _, err := svc.TaxOverview(ctx, c.ID); err != nil {
		t.Fatalf("поддерживаемый режим: %v", err)
	}
	for _, regime := range []string{"usn_income", "osno", "patent", "npd", "", "что-то новое"} {
		if err := db.Model(&models.TaxProfile{}).Where("client_id = ?", c.ID).Update("regime", regime).Error; err != nil {
			t.Fatal(err)
		}
		if _, err := svc.TaxOverview(ctx, c.ID); !errors.Is(err, reports.ErrTaxRegimeUnsupported) {
			t.Errorf("%q: обзор: %v", regime, err)
		}
		if _, err := svc.TaxUsn(ctx, c.ID, "year", 0); !errors.Is(err, reports.ErrTaxRegimeUnsupported) {
			t.Errorf("%q: расчёт: %v", regime, err)
		}
		if _, err := svc.TaxCalendar(ctx, c.ID, "all"); !errors.Is(err, reports.ErrTaxRegimeUnsupported) {
			t.Errorf("%q: календарь: %v", regime, err)
		}
		if _, err := svc.TaxQuestions(ctx, c.ID, "year", 0); !errors.Is(err, reports.ErrTaxRegimeUnsupported) {
			t.Errorf("%q: вопросы: %v", regime, err)
		}
	}
	if errors.Is(reports.ErrTaxRegimeUnsupported, reports.ErrNoTaxProfile) {
		t.Error("ошибки «нет профиля» и «режим не поддерживается» должны различаться")
	}
}

// Вид бизнеса без магазинов: клиент не знает ни одного магазина, даже если строки в базе остались.
func TestStoreLookupsFollowTheBusinessKind(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	ctx := context.Background()
	c := testutil.CreateClient(t, db, "Клиент 1", "")
	st := models.Store{ClientID: c.ID, Code: "S1", Name: "Магазин А", OpenedOn: dayOf(2026, 1, 1), Origin: "invented"}
	if err := db.Create(&st).Error; err != nil {
		t.Fatal(err)
	}
	ids, err := svc.ClientStoreIDs(ctx, c.ID)
	if err != nil || len(ids) != 1 {
		t.Fatalf("без профиля: %v %v", ids, err)
	}
	if ok, err := svc.StoreExists(ctx, c.ID, st.ID); err != nil || !ok {
		t.Fatalf("без профиля: StoreExists %v %v", ok, err)
	}
	if err := db.Create(&models.ClientProfile{ClientID: c.ID, BusinessKind: models.BusinessServices}).Error; err != nil {
		t.Fatal(err)
	}
	if ids, err := svc.ClientStoreIDs(ctx, c.ID); err != nil || len(ids) != 0 {
		t.Errorf("услуги: ClientStoreIDs %v %v", ids, err)
	}
	if ok, err := svc.StoreExists(ctx, c.ID, st.ID); err != nil || ok {
		t.Errorf("услуги: StoreExists %v %v", ok, err)
	}
	if err := db.Model(&models.ClientProfile{}).Where("client_id = ?", c.ID).Update("business_kind", models.BusinessRetail).Error; err != nil {
		t.Fatal(err)
	}
	if ids, _ := svc.ClientStoreIDs(ctx, c.ID); len(ids) != 1 {
		t.Errorf("розница: ClientStoreIDs %v", ids)
	}
}
