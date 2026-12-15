package reports

import (
	"context"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Расходы выдуманные. as_of клиента 15 сентября 2026: сентябрь неполный, год неполный.

func pay(t *testing.T, db *gorm.DB, id uuid.UUID, d time.Time, category string, amount int64, cp, key string) {
	t.Helper()
	e := models.Expense{ClientID: id, Category: category, AmountKopecks: amount, Date: d, Counterparty: cp, DocKind: "Списание с расчетного счета", ExternalKey: key}
	if err := db.Create(&e).Error; err != nil {
		t.Fatalf("платёж: %v", err)
	}
}

func overviewClient(t *testing.T) (*gorm.DB, uuid.UUID) {
	t.Helper()
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Расходы", "")
	snapshot(t, db, c.ID, date(2025, 1, 1), 100)
	snapshot(t, db, c.ID, date(2026, 9, 15), 100)
	return db, c.ID
}

func rubK(r int64) int64 { return r * 100 }

func sumShares(o ExpensesOverview) int {
	n := 0
	for _, c := range o.Categories {
		n += c.ShareBps
	}
	if o.Other != nil {
		n += o.Other.ShareBps
	}
	return n
}

func TestOverviewMonthComparesWithSameSpanOfPreviousMonth(t *testing.T) {
	db, id := overviewClient(t)
	pay(t, db, id, date(2026, 9, 3), "Аренда", rubK(90_000), "Поставщик 001", "k1")
	pay(t, db, id, date(2026, 9, 10), "Реклама", rubK(10_000), "Поставщик 002", "k2")
	pay(t, db, id, date(2026, 8, 3), "Аренда", rubK(80_000), "Поставщик 001", "k3")
	pay(t, db, id, date(2026, 8, 25), "Аренда", rubK(70_000), "Поставщик 001", "k4") // после 15 августа: в срез не входит
	o, err := (&Service{DB: db}).ExpensesOverview(context.Background(), id, "month", "")
	if err != nil {
		t.Fatal(err)
	}
	if o.TotalKopecks == nil || *o.TotalKopecks != rubK(100_000) || !o.Period.Partial || o.Period.Key != "2026-09" || o.PeriodLabel != "Сентябрь 2026" {
		t.Fatalf("итог и период: %+v %+v", o.TotalKopecks, o.Period)
	}
	if o.Comparison == nil || o.Comparison.TotalKopecks != rubK(80_000) || o.Comparison.ChangeKopecks != rubK(20_000) || *o.Comparison.ChangeBps != 2500 {
		t.Fatalf("сравнение со срезом 1–15 августа: %+v", o.Comparison)
	}
	if want := "На 25% больше, чем за такой же срок августа"; o.Comparison.Phrase != want {
		t.Errorf("фраза %q, ожидалось %q", o.Comparison.Phrase, want)
	}
	if len(o.Categories) != 2 || o.Categories[0].Name != "Аренда" || o.Categories[0].ShareBps != 9000 || o.Categories[1].ShareBps != 1000 {
		t.Fatalf("статьи: %+v", o.Categories)
	}
	rent, ads := o.Categories[0], o.Categories[1]
	if *rent.ChangeKopecks != rubK(10_000) || rent.Direction != "up" || *rent.ChangeBps != 1250 {
		t.Errorf("аренда к срезу августа: %+v", rent)
	}
	if ads.Direction != "new" || ads.ChangeBps != nil || *ads.ChangeKopecks != rubK(10_000) {
		t.Errorf("реклама раньше не было: %+v", ads)
	}
	if rent.ColorRank != 0 || ads.ColorRank != 1 || o.Other != nil || o.Uncategorized != nil {
		t.Errorf("цвета, остальное, плашка: %+v %+v %+v", o.Categories, o.Other, o.Uncategorized)
	}
	if !strings.Contains(o.SpeechText, "Аренда: 90\u00a0000\u00a0\u20bd") || o.SummaryText == "" {
		t.Errorf("тексты: %q / %q", o.SummaryText, o.SpeechText)
	}
}

func TestOverviewFoldsSmallCategoriesAndSharesAddUpTo100(t *testing.T) {
	db, id := overviewClient(t)
	for i := 0; i < 20; i++ {
		pay(t, db, id, date(2026, 9, 2), fmt.Sprintf("Статья %02d", i), rubK(int64(1000+i*7)), "", fmt.Sprintf("m%d", i))
	}
	o, err := (&Service{DB: db}).ExpensesOverview(context.Background(), id, "month", "2026-09")
	if err != nil {
		t.Fatal(err)
	}
	if len(o.Categories) != OverviewTopCategories || o.Other == nil || o.Other.Count != 14 {
		t.Fatalf("шесть статей и «Остальное (14)»: %d статей, %+v", len(o.Categories), o.Other)
	}
	if sumShares(o) != 10_000 {
		t.Errorf("доли дают %d б. п., ожидалось 10000", sumShares(o))
	}
	amount := o.Other.AmountKopecks
	for _, c := range o.Categories {
		amount += c.AmountKopecks
	}
	if amount != *o.TotalKopecks {
		t.Errorf("статьи и «Остальное» дают %d, итог %d", amount, *o.TotalKopecks)
	}
	for i := 1; i < len(o.Categories); i++ {
		if o.Categories[i-1].AmountKopecks < o.Categories[i].AmountKopecks {
			t.Errorf("статьи не по убыванию суммы: %+v", o.Categories)
		}
	}
	if o.Other.AmountKopecks > o.Categories[len(o.Categories)-1].AmountKopecks*14 {
		t.Errorf("в «Остальное» попала не мелочь: %+v", o.Other)
	}
}

func TestApportionAlwaysSumsToTenThousand(t *testing.T) {
	for _, amounts := range [][]int64{{1, 1, 1}, {1, 2}, {333, 333, 334}, {5, 5, 5, 5, 5, 5, 5}, {1, 99_999_999}, {7}, {100, -20, 20}} {
		var total int64
		for _, a := range amounts {
			total += a
		}
		got := apportion(amounts, total)
		sum := 0
		for _, g := range got {
			sum += g
		}
		if sum != 10_000 {
			t.Errorf("%v: %v дают %d", amounts, got, sum)
		}
	}
	if got := apportion([]int64{5}, 0); got[0] != 0 {
		t.Errorf("нулевой итог: %v", got)
	}
}

func TestOverviewYearAndAll(t *testing.T) {
	db, id := overviewClient(t)
	pay(t, db, id, date(2026, 2, 5), "Аренда", rubK(60_000), "", "y1")
	pay(t, db, id, date(2026, 9, 14), "Аренда", rubK(40_000), "", "y2")
	pay(t, db, id, date(2026, 9, 20), "Аренда", rubK(999), "", "y3") // после as_of в окно года не входит
	pay(t, db, id, date(2025, 3, 5), "Аренда", rubK(50_000), "", "y4")
	pay(t, db, id, date(2025, 11, 5), "Аренда", rubK(70_000), "", "y5") // после 15 сентября 2025: в срез не входит
	svc := &Service{DB: db}
	y, err := svc.ExpensesOverview(context.Background(), id, "year", "")
	if err != nil {
		t.Fatal(err)
	}
	if *y.TotalKopecks != rubK(100_000) || y.PeriodLabel != "2026 год" || !y.Period.Partial || y.Comparison.TotalKopecks != rubK(50_000) || y.Comparison.Phrase != "На 100% больше, чем за такой же срок 2025 года" {
		t.Errorf("год: итог %d %+v", *y.TotalKopecks, y.Comparison)
	}
	prev, err := svc.ExpensesOverview(context.Background(), id, "year", "2025")
	if err != nil || *prev.TotalKopecks != rubK(120_000) || prev.Period.Partial || prev.Comparison != nil { // 2024 год лежит до начала данных: сравнения нет
		t.Errorf("2025 целиком: %+v %v", prev.TotalKopecks, err)
	}
	all, err := svc.ExpensesOverview(context.Background(), id, "all", "")
	if err != nil || *all.TotalKopecks != rubK(220_000) || all.Comparison != nil || all.Categories[0].Direction != "none" || all.Categories[0].ChangeKopecks != nil {
		t.Errorf("всё время: %+v %v", all, err)
	}
}

func TestOverviewUncategorizedPlaqueAndDecisionsApplied(t *testing.T) {
	db, id := overviewClient(t)
	pay(t, db, id, date(2026, 9, 3), "Аренда", rubK(90_000), "Поставщик 001", "a1")
	pay(t, db, id, date(2026, 9, 4), models.ExpenseNeedsReview, rubK(6_000), "Поставщик 003", "u1")
	pay(t, db, id, date(2026, 9, 5), "", rubK(4_000), "Поставщик 004", "u2")
	pay(t, db, id, date(2026, 9, 6), models.ExpenseNeedsReview, rubK(500), "", "u3")
	svc := &Service{DB: db}
	o, err := svc.ExpensesOverview(context.Background(), id, "month", "")
	if err != nil {
		t.Fatal(err)
	}
	if o.Uncategorized == nil || o.Uncategorized.TotalKopecks != rubK(10_500) || o.Uncategorized.ShareBps != 1045 {
		t.Fatalf("плашка: %+v", o.Uncategorized)
	}
	last := o.Categories[len(o.Categories)-1]
	if len(o.Categories) != 2 || !last.NeedsReview || last.Name != models.ExpenseNeedsReview || last.AmountKopecks != rubK(10_500) {
		t.Errorf("пустая категория и «Требует проверки» одна строка: %+v", o.Categories)
	}
	// исправление платежа u1 и правило для Поставщика 004 (платёж u2 без категории)
	db.Create(&models.ExpenseFix{ClientID: id, ExternalKey: "u1", Category: "Реклама"})
	db.Create(&models.ExpenseRule{ClientID: id, Counterparty: "Поставщик 004", Category: "Связь"})
	db.Create(&models.ExpenseRule{ClientID: id, Counterparty: "Поставщик 001", Category: "Связь"})  // у платежа a1 своя категория: правило её не меняет
	db.Create(&models.ExpenseRule{ClientID: id, Counterparty: "Поставщик 003", Category: "Налоги"}) // у платежа u1 есть исправление: оно важнее правила
	o, err = svc.ExpensesOverview(context.Background(), id, "month", "")
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]int64{}
	for _, c := range o.Categories {
		got[c.Name] = c.AmountKopecks
	}
	if got["Аренда"] != rubK(90_000) || got["Реклама"] != rubK(6_000) || got["Связь"] != rubK(4_000) || got[models.ExpenseNeedsReview] != rubK(500) {
		t.Errorf("после решений: %v", got)
	}
	if o.Uncategorized != nil {
		t.Errorf("0,5%% без категории плашки не даёт: %+v", o.Uncategorized)
	}
}

func TestOverviewRejectsBadParametersAndHandlesNoData(t *testing.T) {
	db, id := overviewClient(t)
	svc := &Service{DB: db}
	for _, c := range []struct{ rng, period string }{
		{"decade", ""}, {"month", "2026-13"}, {"month", "2099-01"}, {"year", "26"}, {"year", "2099"}, {"year", "abcd"}, {"all", "2026"},
	} {
		if _, err := svc.ExpensesOverview(context.Background(), id, c.rng, c.period); err == nil {
			t.Errorf("%+v принят", c)
		}
	}
	fresh := testutil.CreateClient(t, db, "Пустой", "")
	o, err := svc.ExpensesOverview(context.Background(), fresh.ID, "month", "")
	if err != nil || o.AsOf != nil || o.TotalKopecks != nil || o.Period != nil || o.SummaryText != chartNoDataText || len(o.Categories) != 0 {
		t.Errorf("без снимков: %+v %v", o, err)
	}
	if _, err := svc.ExpensesOverview(context.Background(), fresh.ID, "year", "26"); err == nil {
		t.Error("неверный год у клиента без снимков принят: это ошибка клиента, а не «нет данных»")
	}
	empty, err := svc.ExpensesOverview(context.Background(), id, "month", "")
	if err != nil || *empty.TotalKopecks != 0 || len(empty.Categories) != 0 || empty.SummaryText != "Расходов за период нет." {
		t.Errorf("снимки есть, расходов нет: %+v %v", empty, err)
	}
}

func TestOverviewIsolatesClients(t *testing.T) {
	db, id := overviewClient(t)
	other := testutil.CreateClient(t, db, "Чужой", "")
	snapshot(t, db, other.ID, date(2026, 9, 15), 1)
	pay(t, db, other.ID, date(2026, 9, 3), "Аренда", rubK(777), "Поставщик 001", "same")
	pay(t, db, id, date(2026, 9, 3), models.ExpenseNeedsReview, rubK(10), "Поставщик 001", "same")
	db.Create(&models.ExpenseFix{ClientID: other.ID, ExternalKey: "same", Category: "Чужая"})
	db.Create(&models.ExpenseRule{ClientID: other.ID, Counterparty: "Поставщик 001", Category: "Чужая"})
	o, err := (&Service{DB: db}).ExpensesOverview(context.Background(), id, "month", "")
	if err != nil || *o.TotalKopecks != rubK(10) || o.Categories[0].Name != models.ExpenseNeedsReview {
		t.Errorf("чужие платежи или решения попали в отчёт: %+v %v", o.Categories, err)
	}
}

func TestCategoryScreen(t *testing.T) {
	db, id := overviewClient(t)
	pay(t, db, id, date(2026, 9, 3), "Аренда", rubK(60_000), "Поставщик 001", "c1")
	pay(t, db, id, date(2026, 9, 12), "Аренда", rubK(30_000), "Поставщик 002", "c2")
	pay(t, db, id, date(2026, 9, 12), "Аренда", rubK(10_000), "", "c3")
	pay(t, db, id, date(2026, 8, 5), "Аренда", rubK(80_000), "Поставщик 001", "c4")
	pay(t, db, id, date(2026, 9, 3), "Реклама", rubK(5_000), "Поставщик 001", "c5")
	svc := &Service{DB: db}
	c, err := svc.ExpensesCategory(context.Background(), id, "Аренда", "month", "", "")
	if err != nil {
		t.Fatal(err)
	}
	if c.TotalKopecks != rubK(100_000) || c.By != BySuppliers || c.Note == "" || len(c.Months) != 12 || c.PaymentCount != 3 {
		t.Fatalf("итог %d, разбивка %s, месяцев %d, платежей %d", c.TotalKopecks, c.By, len(c.Months), c.PaymentCount)
	}
	last, aug := c.Months[11], c.Months[10]
	if last.Key != "2026-09" || !last.Selected || !last.Partial || last.AmountKopecks != rubK(100_000) || aug.Key != "2026-08" || aug.Selected || aug.AmountKopecks != rubK(80_000) {
		t.Errorf("месяцы: %+v %+v", last, aug)
	}
	if len(c.Suppliers) != 3 || c.Suppliers[0].Counterparty != "Поставщик 001" || c.Suppliers[0].ShareBps != 6000 || c.Suppliers[2].Counterparty != NoSupplierName {
		t.Errorf("поставщики: %+v", c.Suppliers)
	}
	sh := 0
	for _, s := range c.Suppliers {
		sh += s.ShareBps
	}
	if sh != 10_000 || c.Comparison == nil || c.Comparison.TotalKopecks != rubK(80_000) {
		t.Errorf("доли %d, сравнение %+v", sh, c.Comparison)
	}
	p, err := svc.ExpensesCategory(context.Background(), id, "Аренда", "month", "", "payments")
	if err != nil || len(p.Payments) != 3 || p.Payments[0].Date.Time().Day() != 12 || p.Payments[2].Counterparty != "Поставщик 001" || len(p.Suppliers) != 0 {
		t.Errorf("по платежам (новые сверху): %+v %v", p.Payments, err)
	}
	if p.Payments[0].Key == "" || p.Payments[0].DocKind == "" {
		t.Errorf("ключ и вид документа: %+v", p.Payments[0])
	}
	none, err := svc.ExpensesCategory(context.Background(), id, "Нет такой", "month", "", "")
	if err != nil || none.TotalKopecks != 0 || len(none.Suppliers) != 0 {
		t.Errorf("неизвестная статья: %+v %v", none, err)
	}
	for _, bad := range [][3]string{{"", "month", "suppliers"}, {"Аренда", "week", "suppliers"}, {"Аренда", "month", "weird"}, {strings.Repeat("я", 121), "month", ""}} {
		if _, err := svc.ExpensesCategory(context.Background(), id, bad[0], bad[1], "", bad[2]); err == nil {
			t.Errorf("%v принят", bad)
		}
	}
}

func TestCategoryScreenForMissingCategoryAndTruncation(t *testing.T) {
	db, id := overviewClient(t)
	for i := 0; i < categoryItemsLimit+5; i++ {
		d := date(2026, 9, 1+i%14)
		pay(t, db, id, d, models.ExpenseNeedsReview, int64(100+i), "Поставщик 009", fmt.Sprintf("t%d", i))
	}
	pay(t, db, id, date(2026, 9, 2), "", 50, "", "blank")
	svc := &Service{DB: db}
	for _, name := range []string{models.ExpenseNeedsReview, NoCategoryName} {
		c, err := svc.ExpensesCategory(context.Background(), id, name, "month", "", "payments")
		if err != nil || !c.Truncated || len(c.Payments) != categoryItemsLimit || c.PaymentCount != categoryItemsLimit+6 {
			t.Errorf("%s: усечено %v, строк %d, всего %d, %v", name, c.Truncated, len(c.Payments), c.PaymentCount, err)
		}
	}
}

func TestReviewListAndChoices(t *testing.T) {
	db, id := overviewClient(t)
	pay(t, db, id, date(2026, 9, 1), "Аренда", 1000, "Поставщик 001", "r0")
	pay(t, db, id, date(2026, 9, 2), models.ExpenseNeedsReview, 300, "Поставщик 002", "r1")
	pay(t, db, id, date(2026, 9, 3), "", 200, "", "r2")
	pay(t, db, id, date(2026, 8, 3), models.ExpenseNeedsReview, 100, "Поставщик 002", "r3")
	db.Create(&models.ExpenseFix{ClientID: id, ExternalKey: "r3", Category: "Связь"})
	svc := &Service{DB: db}
	r, err := svc.ExpensesReview(context.Background(), id, 0, 1)
	if err != nil {
		t.Fatal(err)
	}
	if r.TotalCount != 2 || r.TotalKopecks != 500 || len(r.Items) != 1 || r.Items[0].Key != "r2" || r.Items[0].Counterparty != NoSupplierName {
		t.Fatalf("первая страница: %+v", r)
	}
	r2, err := svc.ExpensesReview(context.Background(), id, 1, 1)
	if err != nil || len(r2.Items) != 1 || r2.Items[0].Key != "r1" {
		t.Errorf("вторая страница: %+v %v", r2.Items, err)
	}
	if want := []string{"Аренда", "Связь"}; fmt.Sprint(r.Categories) != fmt.Sprint(want) {
		t.Errorf("статьи для выбора %v, ожидалось %v (без «Требует проверки», с категорией исправления)", r.Categories, want)
	}
	for _, bad := range [][2]int{{-1, 10}, {0, -1}, {0, 101}} {
		if _, err := svc.ExpensesReview(context.Background(), id, bad[0], bad[1]); err != ErrInvalidPage {
			t.Errorf("%v: %v", bad, err)
		}
	}
	other := testutil.CreateClient(t, db, "Чужой", "")
	empty, err := svc.ExpensesReview(context.Background(), other.ID, 0, 0)
	if err != nil || empty.TotalCount != 0 || len(empty.Items) != 0 || len(empty.Categories) != 0 {
		t.Errorf("чужой клиент: %+v %v", empty, err)
	}
}

func TestOverviewChangePhraseBoundaryIsExactFifteenPercent(t *testing.T) {
	// прямая проверка фразы: граница задана точными копейками
	for _, c := range []struct {
		change, prev int64
		want         string
	}{
		{15_000_00, 100_000_00, "Расходы существенно не изменились, в августе"},
		{15_000_01, 100_000_00, "На 15% больше, чем в августе"},
		{-15_000_00, 100_000_00, "Расходы существенно не изменились, в августе"},
		{-15_000_01, 100_000_00, "На 15% меньше, чем в августе"},
		{0, 100_000_00, "Расходы не изменились по сравнению с периодом в августе"},
		{100, 0, "Раньше за такой срок расходов не было"},
		{0, 0, ""},
	} {
		if got := changePhrase(c.change, c.prev, "в августе"); got != c.want {
			t.Errorf("изменение %d к %d: %q, ожидалось %q", c.change, c.prev, got, c.want)
		}
	}
}

func TestOverviewUncategorizedPlaqueBoundaryIsOnePercent(t *testing.T) {
	db, _ := overviewClient(t)
	for i, c := range []struct {
		review int64
		shown  bool
	}{{1_000_00, true}, {999_99, false}} { // из 100 000 ₽ ровно 1% и на копейку меньше
		cl := testutil.CreateClient(t, db, fmt.Sprintf("Плашка %d", i), "")
		snapshot(t, db, cl.ID, date(2026, 9, 15), 1)
		pay(t, db, cl.ID, date(2026, 9, 3), "Аренда", 100_000_00-c.review, "", "a")
		pay(t, db, cl.ID, date(2026, 9, 4), models.ExpenseNeedsReview, c.review, "", "u")
		o, err := (&Service{DB: db}).ExpensesOverview(context.Background(), cl.ID, "month", "")
		if err != nil {
			t.Fatal(err)
		}
		if (o.Uncategorized != nil) != c.shown {
			t.Errorf("%d коп. без категории: плашка %v, ожидалось %v", c.review, o.Uncategorized, c.shown)
		}
	}
}

func TestCategoryScreenSelectedMonthsFollowTheWindowAndSuppliersAddUpToExactly100(t *testing.T) {
	db, id := overviewClient(t)
	pay(t, db, id, date(2026, 2, 5), "Аренда", 1, "Поставщик 001", "s1")
	pay(t, db, id, date(2026, 9, 5), "Аренда", 2, "Поставщик 002", "s2")
	pay(t, db, id, date(2025, 12, 5), "Аренда", 7, "Поставщик 001", "s3")
	svc := &Service{DB: db}
	y, err := svc.ExpensesCategory(context.Background(), id, "Аренда", "year", "", "")
	if err != nil {
		t.Fatal(err)
	}
	var selected []string
	for _, m := range y.Months {
		if m.Selected {
			selected = append(selected, m.Key)
		}
	}
	if want := "[2025-10 2025-11 2025-12 2026-01 2026-02 2026-03 2026-04 2026-05 2026-06 2026-07 2026-08 2026-09]"; fmt.Sprint(selected) != "[2026-01 2026-02 2026-03 2026-04 2026-05 2026-06 2026-07 2026-08 2026-09]" {
		t.Errorf("выбраны %v (окно 2026 до 15 сентября, двенадцать месяцев справа налево от сентября; не %s)", selected, want)
	}
	if y.TotalKopecks != 3 || len(y.Suppliers) != 2 || y.Suppliers[0].ShareBps+y.Suppliers[1].ShareBps != 10_000 || y.Suppliers[0].ShareBps != 6667 || y.Suppliers[1].ShareBps != 3333 {
		t.Errorf("итог %d, поставщики %+v: доли 1 и 2 копейки из 3 должны быть 6667 и 3333", y.TotalKopecks, y.Suppliers)
	}
}

func TestOverviewAllTimeWithoutAnyExpenses(t *testing.T) {
	db, id := overviewClient(t)
	o, err := (&Service{DB: db}).ExpensesOverview(context.Background(), id, "all", "")
	if err != nil || o.TotalKopecks == nil || *o.TotalKopecks != 0 || o.Comparison != nil || len(o.Categories) != 0 {
		t.Errorf("«Всё» без расходов: %+v %v", o, err)
	}
}

func TestOverviewPeriodLine(t *testing.T) {
	db, id := overviewClient(t)
	pay(t, db, id, date(2025, 3, 5), "Аренда", rubK(50_000), "", "p1")
	pay(t, db, id, date(2026, 9, 3), "Аренда", rubK(40_000), "", "p2")
	svc := &Service{DB: db}
	line := func(rng, period string) string {
		o, err := svc.ExpensesOverview(context.Background(), id, rng, period)
		if err != nil {
			t.Fatal(err)
		}
		return strings.ReplaceAll(o.PeriodLine, " ", " ")
	}
	if got := line("month", ""); got != "С 1 по 15 сентября 2026" {
		t.Errorf("месяц до as_of: %q", got)
	}
	if got := line("month", "2026-08"); got != "С 1 по 31 августа 2026" {
		t.Errorf("месяц целиком: %q", got)
	}
	if got := line("year", ""); got != "С 1 января по 15 сентября 2026" {
		t.Errorf("год до as_of: %q", got)
	}
	if got := line("year", "2025"); got != "С 1 января по 31 декабря 2025" {
		t.Errorf("год целиком: %q", got)
	}
	if got := line("all", ""); got != "Данные с 5 марта 2025" {
		t.Errorf("всё время: %q", got)
	}
}

func TestOverviewPeriodLineIsEmptyWithoutSnapshots(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Пусто", "")
	for _, rng := range []string{"month", "year", "all"} {
		o, err := (&Service{DB: db}).ExpensesOverview(context.Background(), c.ID, rng, "")
		if err != nil || o.PeriodLine != "" {
			t.Errorf("%s: %q %v", rng, o.PeriodLine, err)
		}
	}
}

// Год сравнивается с прошлым, только если прошлый срок целиком лежит в данных (первый снимок остатка не позже его начала).
func TestOverviewYearComparisonNeedsThePreviousPeriodInData(t *testing.T) {
	setup := func(t *testing.T, firstSnapshot time.Time) ExpensesOverview {
		db := testutil.NewDB(t)
		c := testutil.CreateClient(t, db, "Год", "")
		snapshot(t, db, c.ID, firstSnapshot, 100)
		snapshot(t, db, c.ID, date(2026, 9, 15), 100)
		pay(t, db, c.ID, date(2026, 2, 5), "Аренда", rubK(60_000), "", "c1")
		pay(t, db, c.ID, date(2025, 3, 5), "Аренда", rubK(50_000), "", "c2")
		o, err := (&Service{DB: db}).ExpensesOverview(context.Background(), c.ID, "year", "")
		if err != nil {
			t.Fatal(err)
		}
		return o
	}
	t.Run("данные с 1 января прошлого года: сравнение есть", func(t *testing.T) {
		full := setup(t, date(2025, 1, 1))
		if full.Comparison == nil || full.Categories[0].Direction != "up" || full.Categories[0].ChangeKopecks == nil {
			t.Errorf("сравнение должно быть: %+v %+v", full.Comparison, full.Categories)
		}
	})
	t.Run("данные со 2 января: прошлый срок начинается раньше данных, сравнения нет", func(t *testing.T) {
		cut := setup(t, date(2025, 1, 2))
		if cut.Comparison != nil || cut.Categories[0].Direction != "none" || cut.Categories[0].ChangeKopecks != nil {
			t.Errorf("сравнения быть не должно: %+v %+v", cut.Comparison, cut.Categories)
		}
		if cut.PeriodLine == "" || *cut.TotalKopecks != rubK(60_000) {
			t.Errorf("строка периода и итог остаются: %q %v", cut.PeriodLine, cut.TotalKopecks)
		}
	})
}

// Месяц сравнивается с прошлым по тому же правилу, что год: прошлый срок целиком в данных (первый снимок остатка не позже его начала).
func TestOverviewMonthComparisonNeedsThePreviousPeriodInData(t *testing.T) {
	setup := func(t *testing.T, rng, period string, firstSnapshot time.Time) ExpensesOverview {
		db := testutil.NewDB(t)
		c := testutil.CreateClient(t, db, "Месяц", "")
		snapshot(t, db, c.ID, firstSnapshot, 100)
		snapshot(t, db, c.ID, date(2026, 9, 15), 100)
		pay(t, db, c.ID, date(2026, 9, 3), "Аренда", rubK(40_000), "", "m1")
		pay(t, db, c.ID, date(2026, 8, 3), "Аренда", rubK(30_000), "", "m2")
		o, err := (&Service{DB: db}).ExpensesOverview(context.Background(), c.ID, rng, period)
		if err != nil {
			t.Fatal(err)
		}
		return o
	}
	for _, tc := range []struct{ name, period string }{{"неполный месяц", ""}, {"целый месяц", "2026-08"}} {
		prevStart := date(2026, 8, 1)
		if tc.period == "2026-08" {
			prevStart = date(2026, 7, 1)
		}
		t.Run(tc.name+": данные с первого дня прошлого месяца, сравнение есть", func(t *testing.T) {
			o := setup(t, "month", tc.period, prevStart)
			if o.Comparison == nil || o.Categories[0].ChangeKopecks == nil {
				t.Errorf("сравнение должно быть: %+v %+v", o.Comparison, o.Categories)
			}
		})
		t.Run(tc.name+": данные со второго дня, сравнения нет", func(t *testing.T) {
			o := setup(t, "month", tc.period, prevStart.AddDate(0, 0, 1))
			if o.Comparison != nil || o.Categories[0].Direction != "none" || o.Categories[0].ChangeKopecks != nil {
				t.Errorf("сравнения быть не должно: %+v %+v", o.Comparison, o.Categories)
			}
			if o.PeriodLine == "" || o.TotalKopecks == nil {
				t.Errorf("строка периода и итог остаются: %q %v", o.PeriodLine, o.TotalKopecks)
			}
		})
	}
}

// Первый месяц данных: «раньше за такой срок расходов не было» не пишется, потому что сравнения нет.
func TestOverviewFirstMonthOfDataHasNoNeverBeforePhrase(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Первый", "")
	snapshot(t, db, c.ID, date(2026, 9, 1), 100)
	snapshot(t, db, c.ID, date(2026, 9, 15), 100)
	pay(t, db, c.ID, date(2026, 9, 3), "Аренда", rubK(40_000), "", "f1")
	o, err := (&Service{DB: db}).ExpensesOverview(context.Background(), c.ID, "month", "")
	if err != nil {
		t.Fatal(err)
	}
	if o.Comparison != nil || o.Categories[0].Direction != "none" {
		t.Fatalf("%+v %+v", o.Comparison, o.Categories)
	}
	for _, txt := range []string{o.SummaryText, o.SpeechText} {
		if strings.Contains(txt, "Раньше за такой срок") || strings.Contains(txt, "расходов не было") {
			t.Errorf("утверждение о прошлом без данных: %q", txt)
		}
	}
}
