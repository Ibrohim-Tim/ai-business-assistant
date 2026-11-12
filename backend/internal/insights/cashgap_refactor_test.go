package insights

import (
	"math/rand"
	"reflect"
	"testing"
	"time"

	"assistant-backend/internal/reports"
)

// Вынос сбора платежей в reports.CollectKnownPayments не должен менять поведение правила: новая CashGap сравнивается с
// дословной копией прежней (legacyCashGap, как она была до выноса) на случайных входах: пустые, с просрочкой, с платежами
// на границах окна (день 0, 30, 31), со сроками без суммы, с долгами без срока, с разными as_of.

// ---- прежняя версия (git show HEAD, до выноса), только с префиксом legacy ----

// runCashGap прокручивает остаток по дням окна: на конец дня d остаток равен
// balance + приходы − платежи по день d включительно. Порядок важен: большое
// поступление в конце окна не прикрывает ранний платёж.
func legacyRunCashGap(balance int64, outflows, inflows *[cashGapWindowDays + 1]int64) cashGapScenario {
	s := cashGapScenario{firstGap: -1}
	running := balance
	for d := 0; d <= cashGapWindowDays; d++ {
		running += inflows[d] - outflows[d]
		if d == 0 || running < s.min {
			s.min = running
		}
		if running < 0 && s.firstGap < 0 {
			s.firstGap = d
		}
	}
	return s
}

// CashGap — правило «кассовый разрыв в ближайшие 30 дней по известным платежам».
//
// Правило видит только то, что есть в кредиторке и в календаре сроков:
// зарплата, аренда, закупки, реклама и прочие регулярные расходы, а также
// поступления от продаж в них не входят. Поэтому «разрыва нет» не значит
// «денег хватит»: правило ловит только гарантированный разрыв по уже
// известным обязательствам. Текст карточки обязан называть, что не учтено.
//
// Платежи: кредиторка с известным сроком (просроченная считается в день 0) и
// сроки отчётности и налогов с известной суммой. Два сценария по дням окна:
//
//   - with_receivables (оптимистичный): плюс дебиторка. Просроченная оплачена в
//     день 0 (самое щедрое допущение: сценарий должен быть самым трудным для
//     срабатывания), непросроченная в свой срок; без срока и позже окна не
//     учитывается;
//   - without_receivables: только платежи, дебиторы не платят.
//
// Разрыв — остаток на конец любого дня окна строго меньше нуля. Выдаётся один
// флаг, самый тяжёлый: если разрыв есть даже при оплате дебиторами, из него
// следует и разрыв без неё, и второй флаг не нужен. Вес — размер нехватки.
//
// Пробелы в данных (срок без суммы, долг без срока оплаты) возвращаются в
// Caveats всегда, когда они есть, — сработал флаг или нет: «флагов нет» не
// должно читаться как «денег хватит», когда правило не смогло что-то
// посчитать.
//
// Не оценивается, если as_of любого из отчётов неизвестен или отчёты считались
// на разные даты (синхронизация могла записать новый день между запросами).
func legacyCashGap(bal reports.BalanceReport, pay reports.PayablesReport, dl reports.DeadlinesReport, rec reports.ReceivablesReport) Result {
	if bal.AsOf == nil || pay.AsOf == nil || dl.AsOf == nil || rec.AsOf == nil {
		return Result{}
	}
	asOf := bal.AsOf.Time()
	for _, d := range []*reports.Date{pay.AsOf, dl.AsOf, rec.AsOf} {
		if !d.Time().Equal(asOf) {
			return Result{}
		}
	}

	var outflows, inflows [cashGapWindowDays + 1]int64
	var gaps IncompleteCashGapFacts

	// offset — день окна для срока due: просроченное — день 0, дальше окна — false.
	offset := func(due reports.Date) (int, bool) {
		days := reports.DaysBetween(asOf, due.Time())
		if days > cashGapWindowDays {
			return 0, false
		}
		return max(days, 0), true
	}

	for _, p := range pay.Items {
		if p.DueDate == nil {
			gaps.UndatedPayablesCount++
			gaps.UndatedPayablesKopecks += p.AmountKopecks
			continue
		}
		if d, ok := offset(*p.DueDate); ok {
			outflows[d] += p.AmountKopecks
		}
	}
	for _, it := range dl.Items {
		d, ok := offset(it.DueDate)
		if !ok {
			continue
		}
		if it.AmountKopecks == nil {
			gaps.UnknownAmountDeadlines++
			continue
		}
		outflows[d] += *it.AmountKopecks
	}
	for _, r := range rec.Items {
		if r.DueDate == nil {
			gaps.UndatedReceivablesCount++
			gaps.UndatedReceivablesKopecks += r.AmountKopecks
			continue
		}
		if d, ok := offset(*r.DueDate); ok {
			inflows[d] += r.AmountKopecks
		}
	}

	var noInflows [cashGapWindowDays + 1]int64
	withRec := legacyRunCashGap(bal.BalanceKopecks, &outflows, &inflows)
	withoutRec := legacyRunCashGap(bal.BalanceKopecks, &outflows, &noInflows)

	res := Result{Evaluated: true}
	if gaps.any() {
		res.Caveats = []Caveat{{Rule: RuleCashGap, Kind: CaveatIncompleteCashGapInputs, Facts: gaps}}
	}

	tier, scenario, in := Tier(""), cashGapScenario{}, &noInflows
	switch {
	case withRec.firstGap >= 0:
		tier, scenario, in = TierWithReceivables, withRec, &inflows
	case withoutRec.firstGap >= 0:
		tier, scenario = TierWithoutReceivables, withoutRec
	default:
		return res
	}

	facts := CashGapFacts{
		WindowDays:        cashGapWindowDays,
		BalanceKopecks:    bal.BalanceKopecks,
		OutflowsKopecks:   legacySum(&outflows),
		InflowsKopecks:    legacySum(in),
		MinBalanceKopecks: scenario.min,
		FirstGapDate:      reports.Date(asOf.AddDate(0, 0, scenario.firstGap)),
		Incomplete:        gaps,
	}
	res.Flags = []Flag{NewFlag(RuleCashGap, tier, "", -scenario.min, facts)}
	return res
}

func legacySum(a *[cashGapWindowDays + 1]int64) int64 {
	var total int64
	for _, v := range a {
		total += v
	}
	return total
}

func randomDate(rng *rand.Rand, asOf time.Time) reports.Date {
	// от −40 до +45 дней: просрочка, весь диапазон окна и дальше окна; границы 0, 30 и 31 выпадают часто
	var off int
	switch rng.Intn(4) {
	case 0:
		off = []int{-1, 0, 1, 29, 30, 31}[rng.Intn(6)]
	default:
		off = rng.Intn(86) - 40
	}
	return reports.Date(asOf.AddDate(0, 0, off))
}

func randomKopecks(rng *rand.Rand) int64 {
	return int64(rng.Intn(500_000_00)) + int64(rng.Intn(3))*0 // 0..500 000 ₽
}

func TestCashGapMatchesTheVersionBeforeTheSharedCollector(t *testing.T) {
	rng := rand.New(rand.NewSource(20261111))
	asOf := time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC)
	flagged, caveated := 0, 0
	for n := 0; n < 4000; n++ {
		bal := reports.BalanceReport{BalanceKopecks: int64(rng.Intn(3_000_000_00)) - 500_000_00}
		if rng.Intn(20) != 0 {
			bal.AsOf = (*reports.Date)(&asOf)
		}
		var pay reports.PayablesReport
		var dl reports.DeadlinesReport
		var rec reports.ReceivablesReport
		date := asOf
		pay.AsOf, dl.AsOf, rec.AsOf = (*reports.Date)(&date), (*reports.Date)(&date), (*reports.Date)(&date)
		switch rng.Intn(15) {
		case 0:
			pay.AsOf = nil
		case 1:
			other := asOf.AddDate(0, 0, -1)
			dl.AsOf = (*reports.Date)(&other)
		}
		for i := rng.Intn(6); i > 0; i-- {
			it := reports.PayableItem{Counterparty: "К", AmountKopecks: randomKopecks(rng)}
			if rng.Intn(5) != 0 {
				d := randomDate(rng, asOf)
				it.DueDate = &d
			}
			pay.Items = append(pay.Items, it)
		}
		for i := rng.Intn(5); i > 0; i-- {
			it := reports.DeadlineItem{Title: "С", DueDate: randomDate(rng, asOf)}
			if rng.Intn(3) != 0 {
				a := randomKopecks(rng)
				it.AmountKopecks = &a
			}
			dl.Items = append(dl.Items, it)
		}
		for i := rng.Intn(6); i > 0; i-- {
			it := reports.ReceivableItem{Counterparty: "Д", AmountKopecks: randomKopecks(rng)}
			if rng.Intn(5) != 0 {
				d := randomDate(rng, asOf)
				it.DueDate = &d
			}
			rec.Items = append(rec.Items, it)
		}

		got := CashGap(bal, pay, dl, rec)
		want := legacyCashGap(bal, pay, dl, rec)
		if !reflect.DeepEqual(got, want) {
			t.Fatalf("итерация %d: CashGap расходится с прежней версией\nполучено: %+v\nбыло:     %+v", n, got, want)
		}
		if len(want.Flags) > 0 {
			flagged++
		}
		if len(want.Caveats) > 0 {
			caveated++
		}
	}
	// выборка не вырождена: есть и случаи с флагом, и случаи с оговорками, и без них
	if flagged < 200 || flagged > 3800 || caveated < 200 {
		t.Fatalf("вырожденная выборка: флаг %d, оговорки %d из 4000", flagged, caveated)
	}
}
