package demoenrich_test

import (
	"fmt"
	"testing"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/demoenrich"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// marginFingerprint — отпечаток свёртки без идентификаторов: по магазинам суммы выручки трёх классов, себестоимости и счётчики.
func marginFingerprint(t *testing.T, db *gorm.DB, clientID uuid.UUID) string {
	t.Helper()
	var st []models.Store
	if err := db.Where("client_id = ?", clientID).Order("code").Find(&st).Error; err != nil {
		t.Fatal(err)
	}
	out := ""
	for _, s := range st {
		var r struct {
			Days, Lines, Costed, Cost, NoCost, Suspect, Loss, SuspectLines, NoCostLines, LossLines int64
		}
		if err := db.Raw(`SELECT COUNT(*) AS days, COALESCE(SUM(lines),0) AS lines, COALESCE(SUM(revenue_costed_kopecks),0) AS costed, COALESCE(SUM(cost_kopecks),0) AS cost,
			COALESCE(SUM(revenue_no_cost_kopecks),0) AS no_cost, COALESCE(SUM(revenue_suspect_kopecks),0) AS suspect, COALESCE(SUM(loss_kopecks),0) AS loss,
			COALESCE(SUM(suspect_lines),0) AS suspect_lines, COALESCE(SUM(no_cost_lines),0) AS no_cost_lines, COALESCE(SUM(loss_lines),0) AS loss_lines
			FROM store_margin_days WHERE store_id = ?`, s.ID).Scan(&r).Error; err != nil {
			t.Fatal(err)
		}
		out += fmt.Sprintf("%s|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d;", s.Code, r.Days, r.Lines, r.Costed, r.Cost, r.NoCost, r.Suspect, r.Loss, r.SuspectLines, r.NoCostLines, r.LossLines)
	}
	return out
}

func TestEnrichBuildsTheMarginSummaryThatAddsUpToTheStoreRevenue(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	rep, err := demoenrich.Enrich(db)
	if err != nil {
		t.Fatal(err)
	}
	if rep.MarginDays == 0 || rep.MarginDays != int(count(t, db, &models.StoreMarginDay{}, c.ID)) {
		t.Fatalf("дней магазинов в отчёте %d, в базе %d", rep.MarginDays, count(t, db, &models.StoreMarginDay{}, c.ID))
	}
	// выручка трёх классов по каждому магазину и дню равна доле дохода магазина до копейки
	var bad int
	if err := db.Raw(`SELECT COUNT(*) FROM (
		SELECT m.store_id, m.date, m.revenue_costed_kopecks + m.revenue_no_cost_kopecks + m.revenue_suspect_kopecks AS got, COALESCE(a.amount, 0) AS want
		FROM store_margin_days m LEFT JOIN (SELECT al.store_id, i.date, SUM(al.amount_kopecks) AS amount FROM income_allocations al JOIN incomes i ON i.id = al.income_id
			WHERE al.client_id = ? GROUP BY al.store_id, i.date) a ON a.store_id = m.store_id AND a.date = m.date WHERE m.client_id = ?) x WHERE got <> want`, c.ID, c.ID).Scan(&bad).Error; err != nil {
		t.Fatal(err)
	}
	if bad != 0 {
		t.Errorf("дней, где выручка свёртки не равна доле дохода магазина: %d", bad)
	}
	var withSales int
	db.Raw(`SELECT COUNT(*) FROM (SELECT al.store_id, i.date FROM income_allocations al JOIN incomes i ON i.id = al.income_id WHERE al.client_id = ? GROUP BY al.store_id, i.date) x`, c.ID).Scan(&withSales)
	if withSales != rep.MarginDays {
		t.Errorf("дней с продажами %d, свёрнуто %d", withSales, rep.MarginDays)
	}
	// сумма по всем магазинам равна выручке «Все магазины»
	var all, total int64
	db.Raw(`SELECT COALESCE(SUM(revenue_costed_kopecks + revenue_no_cost_kopecks + revenue_suspect_kopecks),0) FROM store_margin_days WHERE client_id = ?`, c.ID).Scan(&all)
	db.Raw(`SELECT COALESCE(SUM(amount_kopecks),0) FROM income_allocations WHERE client_id = ?`, c.ID).Scan(&total)
	if all != total || all == 0 {
		t.Errorf("выручка свёртки %d, долей дохода %d", all, total)
	}
	var origins []string
	db.Model(&models.StoreMarginDay{}).Where("client_id = ?", c.ID).Distinct().Pluck("origin", &origins)
	if len(origins) != 1 || origins[0] != models.OriginInvented {
		t.Errorf("происхождение свёртки: %v", origins)
	}
}

func TestEnrichMarginHasEveryClassOfLineAndPlausibleMargins(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	var st []models.Store
	if err := db.Where("client_id = ?", c.ID).Order("code").Find(&st).Error; err != nil {
		t.Fatal(err)
	}
	var loss, suspect, noCost int64
	for _, s := range st {
		var r struct{ Costed, Cost, Loss, Suspect, NoCost int64 }
		db.Raw(`SELECT COALESCE(SUM(revenue_costed_kopecks),0) AS costed, COALESCE(SUM(cost_kopecks),0) AS cost, COALESCE(SUM(loss_lines),0) AS loss,
			COALESCE(SUM(suspect_lines),0) AS suspect, COALESCE(SUM(no_cost_lines),0) AS no_cost FROM store_margin_days WHERE store_id = ?`, s.ID).Scan(&r)
		if r.Costed <= 0 || r.Cost <= 0 {
			t.Fatalf("магазин %s: выручка %d, себестоимость %d", s.Code, r.Costed, r.Cost)
		}
		margin := 100 * (r.Costed - r.Cost) / r.Costed
		if margin < 35 || margin > 65 {
			t.Errorf("магазин %s: маржа %d%% вне правдоподобного диапазона 35–65%%", s.Code, margin)
		}
		loss += r.Loss
		suspect += r.Suspect
		noCost += r.NoCost
	}
	if loss == 0 || suspect == 0 || noCost == 0 {
		t.Errorf("в демо нет строк каждого класса: выше цены %d, ошибка %d, без себестоимости %d", loss, suspect, noCost)
	}
}

func TestEnrichMarginIsIdempotentAndKeepsTheRows(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	before := marginFingerprint(t, db, c.ID)
	var ids []string
	db.Model(&models.StoreMarginDay{}).Where("client_id = ?", c.ID).Order("id").Pluck("id", &ids)
	rep, err := demoenrich.Enrich(db)
	if err != nil || rep.MarginDays != 0 {
		t.Fatalf("повтор: %+v %v", rep, err)
	}
	var again []string
	db.Model(&models.StoreMarginDay{}).Where("client_id = ?", c.ID).Order("id").Pluck("id", &again)
	if len(again) != len(ids) || marginFingerprint(t, db, c.ID) != before {
		t.Errorf("повтор изменил свёртку: строк %d и %d", len(ids), len(again))
	}
	for i := range ids {
		if ids[i] != again[i] {
			t.Fatalf("строка %d получила новый идентификатор", i)
		}
	}
}

// У демо, обогащённого до появления валовой прибыли, магазины уже есть, а свёртки нет: добавляется только она, магазины и их идентификаторы те же.
func TestEnrichAddsOnlyTheMarginToAnAlreadySplitDemo(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	want := marginFingerprint(t, db, c.ID)
	ids := storeIDs(t, db, c.ID)
	fp := fingerprint(t, db, c.ID)
	if err := db.Where("client_id = ?", c.ID).Delete(&models.StoreMarginDay{}).Error; err != nil {
		t.Fatal(err)
	}
	rep, err := demoenrich.Enrich(db)
	if err != nil || rep.SplitAdded || rep.MarginDays == 0 {
		t.Fatalf("дополнение: %+v %v", rep, err)
	}
	if got := marginFingerprint(t, db, c.ID); got != want {
		t.Errorf("свёртка после дополнения другая:\n%s\n%s", want, got)
	}
	if fingerprint(t, db, c.ID) != fp {
		t.Error("разбивка изменилась")
	}
	now := storeIDs(t, db, c.ID)
	for i := range ids {
		if ids[i] != now[i] {
			t.Errorf("магазин %d получил новый идентификатор", i)
		}
	}
}

func TestMarginSummaryIsRemovedWithTheSplitAndRebuiltTheSame(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	want := marginFingerprint(t, db, c.ID)
	other := testutil.CreateClient(t, db, "Соседний клиент для свёртки", "")
	if err := db.Create(&models.Store{ClientID: other.ID, Code: "S1", Name: "Соседний магазин", Address: "ул. Тестовая, 1", AreaM2: 10, OpenedOn: c.CreatedAt, Origin: models.OriginInvented}).Error; err != nil {
		t.Fatal(err)
	}
	var otherStore models.Store
	db.Where("client_id = ?", other.ID).First(&otherStore)
	if err := db.Create(&models.StoreMarginDay{ClientID: other.ID, StoreID: otherStore.ID, Date: c.CreatedAt, Lines: 1, RevenueCostedKopecks: 10, CostKopecks: 5, Origin: models.OriginInvented}).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := demodataSeedReset(t, db); err != nil {
		t.Fatalf("сброс: %v", err)
	}
	if n := count(t, db, &models.StoreMarginDay{}, c.ID); n != 0 {
		t.Errorf("после --reset осталась свёртка: %d", n)
	}
	if count(t, db, &models.StoreMarginDay{}, other.ID) != 1 {
		t.Error("сброс демо задел свёртку чужого клиента")
	}
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	if got := marginFingerprint(t, db, c.ID); got != want {
		t.Errorf("свёртка после сброса другая:\n%s\n%s", want, got)
	}
}

func TestEnrichDoesNotBuildMarginForAClientWithoutAStore(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	var n int64
	db.Model(&models.StoreMarginDay{}).Where("client_id = ?", c.ID).Count(&n)
	if n != 0 {
		t.Errorf("до обогащения свёртки быть не должно: %d", n)
	}
}

func demodataSeedReset(t *testing.T, db *gorm.DB) (any, error) {
	t.Helper()
	return demodata.Seed(db, demodata.Generate(), true)
}

func TestMarginFingerprintIsPinned(t *testing.T) {
	db := testutil.NewDB(t)
	c := seedDemo(t, db)
	if _, err := demoenrich.Enrich(db); err != nil {
		t.Fatal(err)
	}
	const want = "S1|208|1350|1409407164|647645915|36528016|0|419183|0|30|2;" +
		"S2|208|1354|1500670188|781876771|42937961|319582|1138568|1|42|3;" +
		"S3|208|1358|1067786212|619042558|37576470|2738013|928605|3|42|3;" +
		"S4|208|1346|1166792041|574146675|38455478|188875|2168280|1|42|8;"
	if got := marginFingerprint(t, db, c.ID); got != want {
		t.Errorf("отпечаток свёртки:\n%s", got)
	}
}
