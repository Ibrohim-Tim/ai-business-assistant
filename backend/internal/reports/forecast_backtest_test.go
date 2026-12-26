package reports_test

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/forecast"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"

	"gorm.io/gorm"
)

// Выдуманный торговый клиент на десять месяцев: остаток на 1 января 5 000 000, поступления 10 000 в день, с 3 июня 12 000; закупки у поставщика
// товара 11 000 в день, с 1 апреля 15 000; реклама (не регулярная категория и не закупки) 7 000 в день. Остаток на конец дня равен остатку
// предыдущего дня плюс поступления минус платежи. Ожидаемые отклонения на конец июня посчитаны отдельно по этому описанию (python, не кодом отчёта).
func seedBacktest(t *testing.T, start int64) (*reports.Service, models.Client) {
	t.Helper()
	db := testutil.NewDB(t)
	c := models.Client{Name: "Синтетика проверки задним числом"}
	if err := db.Create(&c).Error; err != nil {
		t.Fatal(err)
	}
	first := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	last := time.Date(2026, 10, 31, 0, 0, 0, 0, time.UTC)
	balance := start
	var snaps []models.BalanceSnapshot
	var expenses []models.Expense
	for d := first; !d.After(last); d = d.AddDate(0, 0, 1) {
		receipts, goods := int64(10_000), int64(11_000)
		if !d.Before(time.Date(2026, 6, 3, 0, 0, 0, 0, time.UTC)) {
			receipts = 12_000
		}
		if !d.Before(time.Date(2026, 4, 1, 0, 0, 0, 0, time.UTC)) {
			goods = 15_000
		}
		payments := goods + 7_000
		r, p, b := receipts, payments, balance
		snaps = append(snaps, models.BalanceSnapshot{ClientID: c.ID, Date: d, BalanceKopecks: b, AccountReceiptsKopecks: &r, AccountPaymentsKopecks: &p})
		expenses = append(expenses,
			models.Expense{ClientID: c.ID, Category: reports.GoodsCategory, AmountKopecks: goods, Date: d, Counterparty: "Поставщик товара 1"},
			models.Expense{ClientID: c.ID, Category: "Реклама", AmountKopecks: 7_000, Date: d, Counterparty: "Агентство"})
		balance += receipts - payments
	}
	if err := db.CreateInBatches(&snaps, 200).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.CreateInBatches(&expenses, 200).Error; err != nil {
		t.Fatal(err)
	}
	return &reports.Service{DB: db}, c
}

func TestBacktestMatchesTheIndependentCalculation(t *testing.T) {
	svc, c := seedBacktest(t, 5_000_000)
	rows, err := svc.Backtest(context.Background(), c.ID, 12)
	if err != nil {
		t.Fatal(err)
	}
	// последний день данных 31 октября: месяцы, у которых 30 дней после конца лежат в данных, это январь–сентябрь
	if len(rows) != 9 || rows[0].Month != "2026-01" || rows[8].Month != "2026-09" {
		t.Fatalf("месяцы: %d, %+v", len(rows), rows)
	}
	var june reports.BacktestRow
	for _, r := range rows {
		if r.Month == "2026-06" {
			june = r
		}
	}
	want := map[string]*int64{"Receipts28": june.Receipts28Bps, "Receipts3m": june.Receipts3mBps, "Goods3m": june.Goods3mBps, "Goods6m": june.Goods6mBps,
		"Balance": june.BalanceBps, "Balance3m": june.Balance3mBps, "Balance6m": june.Balance6mBps, "BalanceNoGoods": june.BalanceNoGoodsBps}
	expect := map[string]int64{"Receipts28": 0, "Receipts3m": -1153, "Goods3m": 0, "Goods6m": -1325,
		"Balance": -140, "Balance3m": 570, "Balance6m": 772, "BalanceNoGoods": 2093}
	for name, got := range want {
		if got == nil || *got != expect[name] {
			t.Errorf("%s: получено %v, ожидалось %d (июнь)", name, got, expect[name])
		}
	}
	// без закупок прогноз хуже: проверка видит, что учёт закупок улучшил остаток
	if *june.BalanceNoGoodsBps <= *june.Balance3mBps {
		t.Errorf("без закупок промах должен быть больше: %d и %d", *june.BalanceNoGoodsBps, *june.Balance3mBps)
	}
	// в январе и феврале истории для регулярных платежей ещё нет: остаток не проверяется, а не считается нулём
	if rows[0].BalanceBps != nil || rows[1].BalanceBps != nil {
		t.Errorf("январь и февраль не проверяются: %+v %+v", rows[0], rows[1])
	}
}

// Сводка для вердикта считает только проверенные месяцы; прогноз прошлого дня равен прогнозу, который экран показал бы в тот день.
func TestBacktestSummaryCountsCheckedMonthsOnly(t *testing.T) {
	svc, c := seedBacktest(t, 5_000_000)
	sum, err := svc.BacktestSummary(context.Background(), c.ID, 12)
	if err != nil {
		t.Fatal(err)
	}
	// март–сентябрь: у января и февраля нет трёх месяцев истории (в марте окно январь–март начинается с первого дня данных)
	if sum.Months != 7 {
		t.Fatalf("проверено месяцев: %+v", sum)
	}
	few, err := svc.BacktestSummary(context.Background(), c.ID, 2)
	if err != nil || few.Months != 2 {
		t.Fatalf("за два месяца: %v %+v", err, few)
	}
}

func TestForecastAtEqualsTheForecastOfThatDay(t *testing.T) {
	svc, c := seedBacktest(t, 5_000_000)
	ctx := context.Background()
	at, ok, err := svc.ForecastAt(ctx, c.ID, time.Date(2026, 6, 30, 0, 0, 0, 0, time.UTC), 30, reports.ForecastOptions{})
	if err != nil || !ok {
		t.Fatalf("%v %v", err, ok)
	}
	// те же данные, обрезанные на 30 июня: экранный прогноз без известных долгов и налогов обязан совпасть
	if err := svc.DB.Where("client_id = ? AND date > ?", c.ID, "2026-06-30").Delete(&models.BalanceSnapshot{}).Error; err != nil {
		t.Fatal(err)
	}
	if err := svc.DB.Where("client_id = ? AND date > ?", c.ID, "2026-06-30").Delete(&models.Expense{}).Error; err != nil {
		t.Fatal(err)
	}
	screen, err := svc.Forecast(ctx, c.ID, 30)
	if err != nil {
		t.Fatal(err)
	}
	for i := range at.Scenarios {
		a, b := at.Scenarios[i], screen.Scenarios[i]
		if a.MinBalance != b.MinBalance || a.OutflowTotal != b.OutflowTotal || a.PurchasesTotal != b.PurchasesTotal || a.Series[30].Balance != b.Series[30].Balance {
			t.Errorf("сценарий %d: на тот день %+v, на экране %+v", i, a, b)
		}
	}
	if at.OtherPayments == nil || screen.OtherPayments == nil || *at.OtherPayments != *screen.OtherPayments || at.Scenarios[0].OtherTotal != screen.Scenarios[0].OtherTotal {
		t.Errorf("прочие платежи: %+v и %+v", at.OtherPayments, screen.OtherPayments)
	}
	if _, found, err := svc.ForecastAt(ctx, c.ID, time.Date(2025, 6, 30, 0, 0, 0, 0, time.UTC), 30, reports.ForecastOptions{}); err != nil || found {
		t.Errorf("день без данных: %v %v", err, found)
	}
}

// Остаток ниже месячных платежей: основа отклонения это месячные платежи, а не остаток (иначе проценты раздуются). Ожидаемые числа посчитаны отдельно:
// остаток на 30 июля минус 1 746 000, платежи за 28 дней 616 000, то есть за месяц 660 000.
func TestBacktestBaseIsMonthlyPaymentsWhenTheBalanceIsLower(t *testing.T) {
	svc, c := seedBacktest(t, 300_000)
	rows, err := svc.Backtest(context.Background(), c.ID, 12)
	if err != nil {
		t.Fatal(err)
	}
	for _, r := range rows {
		if r.Month != "2026-06" {
			continue
		}
		if r.BalanceBps == nil || *r.BalanceBps != -629 || *r.Balance3mBps != 2552 || *r.Balance6mBps != 3456 || *r.BalanceNoGoodsBps != 9370 {
			t.Fatalf("июнь: %v %v %v", r.BalanceBps, r.Balance6mBps, r.BalanceNoGoodsBps)
		}
		return
	}
	t.Fatal("нет июня")
}

// Месяц проверяется, если 30 дней после его конца целиком лежат в данных: ровно тридцатый день включён, на день раньше нельзя.
func TestBacktestMonthNeedsAllThirtyDaysAfterIt(t *testing.T) {
	svc, c := seedBacktest(t, 5_000_000)
	last := func() string {
		rows, err := svc.Backtest(context.Background(), c.ID, 12)
		if err != nil || len(rows) == 0 {
			t.Fatalf("%v %d", err, len(rows))
		}
		return rows[len(rows)-1].Month
	}
	if got := last(); got != "2026-09" {
		t.Fatalf("данные по 31 октября: последний месяц %s", got)
	}
	del := func(from string) {
		if err := svc.DB.Where("client_id = ? AND date >= ?", c.ID, from).Delete(&models.BalanceSnapshot{}).Error; err != nil {
			t.Fatal(err)
		}
	}
	del("2026-10-31") // данные по 30 октября: 30 сентября + 30 дней = 30 октября, сентябрь ещё проверяется
	if got := last(); got != "2026-09" {
		t.Fatalf("данные по 30 октября: последний месяц %s", got)
	}
	del("2026-10-30") // по 29 октября: сентябрь уже нельзя
	if got := last(); got != "2026-08" {
		t.Fatalf("данные по 29 октября: последний месяц %s", got)
	}
}

// Окно закупок в шесть месяцев берётся из данных за шесть месяцев (расчёт отдельно: оплаты с 1 января по 30 июня за 181 день, на 30 дней 390 331).
func TestForecastAtSixMonthGoodsWindow(t *testing.T) {
	svc, c := seedBacktest(t, 5_000_000)
	res, ok, err := svc.ForecastAt(context.Background(), c.ID, time.Date(2026, 6, 30, 0, 0, 0, 0, time.UTC), 30, reports.ForecastOptions{GoodsMonths: 6, GoodsOnly: true})
	if err != nil || !ok || res.Purchases == nil || res.Purchases.Expected != 390_331 {
		t.Fatalf("%v %v %+v", err, ok, res.Purchases)
	}
	three, _, _ := svc.ForecastAt(context.Background(), c.ID, time.Date(2026, 6, 30, 0, 0, 0, 0, time.UTC), 30, reports.ForecastOptions{GoodsOnly: true})
	if three.Purchases == nil || three.Purchases.Expected != 450_000 {
		t.Fatalf("три месяца: %+v", three.Purchases)
	}
	none, _, _ := svc.ForecastAt(context.Background(), c.ID, time.Date(2026, 6, 30, 0, 0, 0, 0, time.UTC), 30, reports.ForecastOptions{NoGoods: true, GoodsOnly: true})
	if none.Purchases != nil {
		t.Fatalf("без закупок: %+v", none.Purchases)
	}
	// в марте шести месяцев истории ещё нет: окно шесть месяцев недоступно, закупок нет, а не считаются по меньшему окну
	march, ok, err := svc.ForecastAt(context.Background(), c.ID, time.Date(2026, 3, 31, 0, 0, 0, 0, time.UTC), 30, reports.ForecastOptions{GoodsMonths: 6, GoodsOnly: true})
	if err != nil || !ok || march.Purchases != nil {
		t.Fatalf("март, шесть месяцев: %v %v %+v", err, ok, march.Purchases)
	}
}

// Вердикт экрана читает проверку задним числом: на ровной истории из десяти месяцев он остаётся «денег хватает», на истории короче трёх проверенных
// месяцев становится «ненадёжен», а настоящий разрыв ненадёжностью не закрывается.
func TestForecastVerdictFollowsTheBacktest(t *testing.T) {
	ctx := context.Background()
	svc, c := seedBacktest(t, 5_000_000)
	long, err := svc.Forecast(ctx, c.ID, 30)
	if err != nil || long.Verdict == nil || long.Verdict.Kind != forecast.VerdictEnough {
		t.Fatalf("длинная ровная история: %v %+v", err, long.Verdict)
	}
	// остаются только данные с 1 июля: проверенных месяцев меньше трёх
	if err := svc.DB.Where("client_id = ? AND date < ?", c.ID, "2026-07-01").Delete(&models.BalanceSnapshot{}).Error; err != nil {
		t.Fatal(err)
	}
	short, err := svc.Forecast(ctx, c.ID, 30)
	if err != nil || short.Verdict == nil || short.Verdict.Kind != forecast.VerdictUnreliable ||
		!strings.HasPrefix(short.Verdict.Text, "Прогноз ненадёжен: истории мало") || short.Verdict.Headline != "Прогноз ненадёжен" {
		t.Fatalf("короткая история: %v %+v", err, short.Verdict)
	}
	// ненадёжность не прячет цифры прогноза: сценарии и остаток те же
	if len(short.Scenarios) != 3 || short.BalanceKopecks == nil {
		t.Fatalf("сценарии пропали: %+v", short.Scenarios)
	}
}

// Разрыв остаётся разрывом, даже если проверка задним числом плохая: «ненадёжен» заменяет только «денег хватает».
func TestUnreliabilityNeverHidesAGap(t *testing.T) {
	svc, c := seedBacktest(t, 300_000)
	gap, err := svc.Forecast(context.Background(), c.ID, 30)
	if err != nil || gap.Verdict == nil || (gap.Verdict.Kind != forecast.VerdictGap && gap.Verdict.Kind != forecast.VerdictGapCautious) {
		t.Fatalf("разрыв: %v %+v", err, gap.Verdict)
	}
}

// Сбой чтения при проверке задним числом не превращается в «Денег хватает»: прогноз возвращает ошибку. Сбой подставляется в чтение рядов остатков
// с условием «date >=» (так читает только история проверки), другие чтения за вызов целы.
func TestBacktestReadFailureFailsTheForecast(t *testing.T) {
	svc, c := seedBacktest(t, 5_000_000)
	var fail bool
	var hits int
	const name = "test:fail_history_read"
	if err := svc.DB.Callback().Query().After("gorm:query").Register(name, func(tx *gorm.DB) {
		if tx.Statement.Table == "balance_snapshots" && strings.Contains(tx.Statement.SQL.String(), "date >=") {
			hits++
			if fail {
				_ = tx.AddError(errors.New("сбой чтения"))
			}
		}
	}); err != nil {
		t.Fatal(err)
	}
	defer func() { _ = svc.DB.Callback().Query().Remove(name) }()
	if _, err := svc.Forecast(context.Background(), c.ID, 30); err != nil || hits != 1 {
		t.Fatalf("первый прогон: %v, чтений истории %d", err, hits)
	}
	fail = true
	if got, err := svc.Forecast(context.Background(), c.ID, 30); err == nil || got.Verdict != nil {
		t.Fatalf("сбой чтения истории не дошёл до вызывающего: %v %+v", err, got.Verdict)
	}
}

// Окно надёжности зафиксировано решением: последние шесть месяцев.
func TestReliabilityWindowIsSixMonths(t *testing.T) {
	if reports.ReliabilityMonths != 6 {
		t.Fatalf("окно надёжности %d месяцев, решение владельца — 6", reports.ReliabilityMonths)
	}
}

// Поступления прогноза берутся по трём полным месяцам, как регулярные платежи: в августе поступления вдвое меньше, чем в сентябре–октябре. Окно
// 1 августа – 31 октября: 31 день по 6 000 и 61 день по 12 000, всего 918 000 на 92 дня, на 28 дней 279 391 (918 000 × 28 / 92, отсечение к нулю);
// последние 28 дней дали бы 336 000.
func TestForecastTakesReceiptsFromThreeMonths(t *testing.T) {
	svc, c := seedBacktest(t, 5_000_000)
	if err := svc.DB.Model(&models.BalanceSnapshot{}).Where("client_id = ? AND date BETWEEN ? AND ?", c.ID, "2026-08-01", "2026-08-31").
		Update("account_receipts_kopecks", 6_000).Error; err != nil {
		t.Fatal(err)
	}
	got, err := svc.Forecast(context.Background(), c.ID, 30)
	if err != nil || got.ReceiptsWindow == nil || *got.ReceiptsWindow != 279_391 {
		t.Fatalf("%v %v", err, got.ReceiptsWindow)
	}
	if !contains(got.Included, "Поступления на расчётные счета по среднему за три полных месяца (в пересчёте на 28 дней)") {
		t.Fatalf("в «как посчитано» нет трёх месяцев: %q", got.Included)
	}
}

// Если в трёх месяцах есть день без цифры по счетам, поступления идут по последним 28 дням, как раньше.
func TestReceiptsFallBackToTwentyEightDays(t *testing.T) {
	svc, c := seedBacktest(t, 5_000_000)
	if err := svc.DB.Model(&models.BalanceSnapshot{}).Where("client_id = ? AND date = ?", c.ID, "2026-08-15").
		Update("account_receipts_kopecks", nil).Error; err != nil {
		t.Fatal(err)
	}
	got, err := svc.Forecast(context.Background(), c.ID, 30)
	if err != nil || got.ReceiptsWindow == nil || *got.ReceiptsWindow != 336_000 {
		t.Fatalf("%v %v", err, got.ReceiptsWindow)
	}
	if !contains(got.Included, "Поступления на расчётные счета по среднему за последние 28 дней") {
		t.Fatalf("в «как посчитано» нет 28 дней: %q", got.Included)
	}
}

// Платежи прогноза идут по всем списаниям со счетов за три полных месяца: с 1 апреля по 30 июня 91 день по 22 000 (закупки 15 000 и реклама 7 000),
// на 30 дней ровно 660 000; платежей на своих датах нет, всё это остаётся «прочими платежами». Закупки отдельно не добавляются.
func TestAllAccountPaymentsAreTheBasisOfThePayments(t *testing.T) {
	svc, c := seedBacktest(t, 5_000_000)
	at, ok, err := svc.ForecastAt(context.Background(), c.ID, time.Date(2026, 6, 30, 0, 0, 0, 0, time.UTC), 30, reports.ForecastOptions{})
	if err != nil || !ok || at.OtherPayments == nil || *at.OtherPayments != (forecast.OtherPayments{Expected: 660_000, Scheduled: 0, Added: 660_000}) {
		t.Fatalf("%v %v %+v", err, ok, at.OtherPayments)
	}
	if at.Purchases != nil || at.Scenarios[1].PurchasesTotal != 0 || at.Scenarios[1].OtherTotal != 660_000 {
		t.Fatalf("закупки отдельно не считаются: %+v, итог прочих %d", at.Purchases, at.Scenarios[1].OtherTotal)
	}
	if !hasWord(at.Included, "Прочие платежи со счетов") {
		t.Fatalf("в «как посчитано» нет прочих платежей: %q", at.Included)
	}
	// прежний расчёт (только регулярные категории и закупки) остаётся по параметру
	old, _, _ := svc.ForecastAt(context.Background(), c.ID, time.Date(2026, 6, 30, 0, 0, 0, 0, time.UTC), 30, reports.ForecastOptions{GoodsOnly: true})
	if old.OtherPayments != nil || old.Purchases == nil || old.Scenarios[1].OtherTotal != 0 {
		t.Fatalf("прежний расчёт: %+v %+v", old.OtherPayments, old.Purchases)
	}
}

// Если по какому-то дню трёх месяцев нет цифры платежей по счетам, остаётся прежний расчёт (регулярные категории и закупки), прочих платежей нет.
func TestPaymentsFallBackToGoodsWhenAnAccountDayIsMissing(t *testing.T) {
	svc, c := seedBacktest(t, 5_000_000)
	if err := svc.DB.Model(&models.BalanceSnapshot{}).Where("client_id = ? AND date = ?", c.ID, "2026-08-15").Update("account_payments_kopecks", nil).Error; err != nil {
		t.Fatal(err)
	}
	got, err := svc.Forecast(context.Background(), c.ID, 30)
	if err != nil || got.OtherPayments != nil || got.Purchases == nil {
		t.Fatalf("%v %+v %+v", err, got.OtherPayments, got.Purchases)
	}
}

func hasWord(list []string, prefix string) bool {
	for _, s := range list {
		if strings.HasPrefix(s, prefix) {
			return true
		}
	}
	return false
}

// Окно платежей экрана — три полных месяца с первого по последний день включительно (1 августа – 31 октября, 92 дня): первый и последний день входят.
// По 22 000 в день, в первый день 72 000, в последний 122 000: 2 174 000 за 92 дня, на 30 дней 708 913 (отсечение к нулю).
func TestScreenPaymentsWindowIncludesTheFirstAndLastDay(t *testing.T) {
	svc, c := seedBacktest(t, 5_000_000)
	for date, amount := range map[string]int64{"2026-08-01": 72_000, "2026-10-31": 122_000} {
		if err := svc.DB.Model(&models.BalanceSnapshot{}).Where("client_id = ? AND date = ?", c.ID, date).Update("account_payments_kopecks", amount).Error; err != nil {
			t.Fatal(err)
		}
	}
	got, err := svc.Forecast(context.Background(), c.ID, 30)
	if err != nil || got.OtherPayments == nil || got.OtherPayments.Expected != 708_913 {
		t.Fatalf("%v %+v", err, got.OtherPayments)
	}
}
