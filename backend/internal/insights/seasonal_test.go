package insights

import (
	"context"
	"reflect"
	"testing"
	"time"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

func srDate(y int, m time.Month, d int) reports.Date {
	return reports.Date(time.Date(y, m, d, 0, 0, 0, 0, time.UTC))
}

// srCur — отчёт текущего периода: правилу нужен только as_of.
func srCur(asOf reports.Date) reports.ProfitReport { return reports.ProfitReport{AsOf: &asOf} }

// srMonth — завершённый месяц с выручкой в копейках.
func srMonth(key string, income int64) reports.ProfitMonth {
	return reports.ProfitMonth{Key: key, IncomeKopecks: &income}
}

// srPrior — отчёт за целевой месяц прошлого года: ряд, оканчивающийся им,
// с выручкой предыдущего и целевого месяца.
func srPrior(prevKey string, prev int64, key string, income int64) reports.ProfitReport {
	a := testAsOf
	return reports.ProfitReport{AsOf: &a, Months: []reports.ProfitMonth{srMonth(prevKey, prev), srMonth(key, income)}}
}

// srDrop — спад выручки в прошлом году, как в январе демо: 2 600 000 → 1 580 000.
func srDrop(prevKey, key string) reports.ProfitReport {
	return srPrior(prevKey, rub(2_600_000), key, rub(1_580_000))
}

func wantSeasonal(t *testing.T, name string, res Result, month time.Month, years ...SeasonalYear) SeasonalOutlookFacts {
	t.Helper()
	if !res.Evaluated || len(res.Flags) != 1 {
		t.Fatalf("%s: ожидался один флаг, есть %+v", name, res)
	}
	f := res.Flags[0]
	facts := f.Facts.(SeasonalOutlookFacts)
	if f.Rule != RuleSeasonalOutlook || f.Tier != TierNone || f.Subject != "" || !f.IsForecast() ||
		facts.TargetMonth != month || !reflect.DeepEqual(facts.Years, years) {
		t.Errorf("%s: флаг %+v, ожидался месяц %s и годы %+v", name, f, month, years)
	}
	return facts
}

func wantSeasonalNoFlag(t *testing.T, name string, res Result) {
	t.Helper()
	if !res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("%s: ожидалось «оценено, флага нет», есть %+v", name, res)
	}
}

// Окно — последние 10 дней месяца, в том числе в феврале (28 и 29 дней).
func TestSeasonalOutlookWindow(t *testing.T) {
	cases := []struct {
		name      string
		year      int
		month     time.Month
		firstDay  int // первый день окна
		lastDay   int
		priorPrev string // ключи отчёта прошлого года: месяц перед целевым и целевой
		priorKey  string
	}{
		{"30 дней (сентябрь)", 2026, time.September, 21, 30, "2025-09", "2025-10"},
		{"31 день (декабрь)", 2026, time.December, 22, 31, "2025-12", "2026-01"},
		{"31 день (июль)", 2026, time.July, 22, 31, "2025-07", "2025-08"},
		{"28 дней (февраль 2026)", 2026, time.February, 19, 28, "2025-02", "2025-03"},
		{"29 дней (февраль 2028)", 2028, time.February, 20, 29, "2027-02", "2027-03"},
	}
	for _, c := range cases {
		prior := []reports.ProfitReport{srDrop(c.priorPrev, c.priorKey)}
		for day := c.firstDay - 3; day <= c.lastDay; day++ {
			res := SeasonalOutlook(srCur(srDate(c.year, c.month, day)), prior)
			if day < c.firstDay {
				wantSeasonalNoFlag(t, c.name+": до окна", res)
				continue
			}
			if !res.Evaluated || len(res.Flags) != 1 {
				t.Errorf("%s: %d-е число в окне, ожидался флаг, есть %+v", c.name, day, res)
			}
		}
	}
}

// Факты: целевой месяц, суммы и спад в б.п. (Dec 2024 → Jan 2025, как в демо).
func TestSeasonalOutlookFacts(t *testing.T) {
	res := SeasonalOutlook(srCur(srDate(2025, time.December, 25)), []reports.ProfitReport{srDrop("2024-12", "2025-01")})
	want := SeasonalYear{Year: 2025, PreviousIncomeKopecks: rub(2_600_000), IncomeKopecks: rub(1_580_000), ChangeBps: -3923}
	wantSeasonal(t, "демо-январь", res, time.January, want)
	if res.Flags[0].Weight != 3923 {
		t.Errorf("вес %d, ожидался средний спад 3923", res.Flags[0].Weight)
	}
}

// Порог: спад строго больше 15%; рост и небольшой спад флага не дают.
func TestSeasonalOutlookThreshold(t *testing.T) {
	cases := []struct {
		name   string
		income int64 // выручка целевого месяца при предыдущем 1000 ₽
		flag   bool
	}{
		{"ровно −15%", rub(850), false},
		{"−15% и копейка", rub(850) - 1, true},
		{"−14,99%", rub(850) + 1, false},
		{"без изменений", rub(1000), false},
		{"рост на 2%", rub(1020), false},
		{"рост на 20% (не спад, как бы велико ни было изменение)", rub(1200), false},
		{"спад вдвое", rub(500), true},
	}
	for _, c := range cases {
		res := SeasonalOutlook(srCur(srDate(2026, time.September, 29)),
			[]reports.ProfitReport{srPrior("2025-09", rub(1000), "2025-10", c.income)})
		if c.flag {
			if len(res.Flags) != 1 {
				t.Errorf("%s: ожидался флаг, есть %+v", c.name, res)
			}
			continue
		}
		wantSeasonalNoFlag(t, c.name, res)
	}
}

// Несколько лет: спад должен быть во всех пригодных; непригодные не мешают;
// ни одного пригодного — не оценено.
func TestSeasonalOutlookSeveralYears(t *testing.T) {
	cur := srCur(srDate(2026, time.December, 28)) // цель: январь 2027
	jan26 := srPrior("2025-12", rub(2_600_000), "2026-01", rub(1_600_000))
	jan25 := srDrop("2024-12", "2025-01")
	rise := srPrior("2024-12", rub(2_000_000), "2025-01", rub(2_100_000))

	wantSeasonal(t, "два года, спад в обоих", SeasonalOutlook(cur, []reports.ProfitReport{jan25, jan26}), time.January,
		SeasonalYear{Year: 2026, PreviousIncomeKopecks: rub(2_600_000), IncomeKopecks: rub(1_600_000), ChangeBps: -3846},
		SeasonalYear{Year: 2025, PreviousIncomeKopecks: rub(2_600_000), IncomeKopecks: rub(1_580_000), ChangeBps: -3923})

	wantSeasonalNoFlag(t, "в одном году спада не было", SeasonalOutlook(cur, []reports.ProfitReport{rise, jan26}))

	// Год до первого снимка остатка (суммы неизвестны) не мешает, но и не считается.
	unknown := reports.ProfitReport{AsOf: jan25.AsOf, Months: []reports.ProfitMonth{{Key: "2024-12"}, {Key: "2025-01"}}}
	wantSeasonal(t, "один год пригоден, другой нет", SeasonalOutlook(cur, []reports.ProfitReport{unknown, jan26}), time.January,
		SeasonalYear{Year: 2026, PreviousIncomeKopecks: rub(2_600_000), IncomeKopecks: rub(1_600_000), ChangeBps: -3846})

	// Ни одного пригодного года: вердикта нет.
	partial := srDrop("2025-12", "2026-01")
	partial.Months[1].Partial = true
	zeroPrev := srPrior("2025-12", 0, "2026-01", rub(1))
	gap := srPrior("2025-11", rub(2_600_000), "2026-01", rub(1_000_000))
	for name, priors := range map[string][]reports.ProfitReport{
		"нет отчётов":              nil,
		"суммы неизвестны":         {unknown},
		"целевой месяц неполный":   {partial},
		"выручка предыдущего ноль": {zeroPrev},
		"месяцы не соседние":       {gap},
		"отчёт без месяцев":        {{}},
		"в отчёте один месяц":      {{Months: []reports.ProfitMonth{srMonth("2026-01", rub(1_580_000))}}},
	} {
		if res := SeasonalOutlook(cur, priors); res.Evaluated || len(res.Flags) != 0 || len(res.Caveats) != 0 {
			t.Errorf("%s: ожидался пустой Result, есть %+v", name, res)
		}
	}
}

// Вне окна оценено и флага нет, даже без отчётов за прошлые годы; as_of
// неизвестен — не оценено.
func TestSeasonalOutlookOutsideWindowAndWithoutAsOf(t *testing.T) {
	wantSeasonalNoFlag(t, "вне окна, отчёта нет", SeasonalOutlook(srCur(srDate(2026, time.September, 10)), nil))
	if res := SeasonalOutlook(reports.ProfitReport{}, []reports.ProfitReport{srDrop("2024-12", "2025-01")}); res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("as_of неизвестен: ожидался пустой Result, есть %+v", res)
	}
	// В окне, но отчётов за прошлые годы нет: вердикта нет.
	if res := SeasonalOutlook(srCur(srDate(2026, time.September, 29)), nil); res.Evaluated {
		t.Errorf("в окне без отчётов: ожидалось «не оценено», есть %+v", res)
	}
}

// Отчёт не за целевой месяц прошлого года — ошибка вызывающего кода.
func TestSeasonalOutlookWrongPriorReportPanics(t *testing.T) {
	cur := srCur(srDate(2026, time.September, 29)) // цель: октябрь 2026
	cases := map[string][]reports.ProfitReport{
		"другой месяц":        {srPrior("2025-08", rub(1000), "2025-09", rub(500))},
		"этот же год":         {srPrior("2026-09", rub(1000), "2026-10", rub(500))},
		"будущий год":         {srPrior("2027-09", rub(1000), "2027-10", rub(500))},
		"повтор года":         {srPrior("2025-09", rub(1000), "2025-10", rub(500)), srPrior("2025-09", rub(1000), "2025-10", rub(900))},
		"нечитаемый ключ":     {srPrior("мусор", rub(1000), "мусор", rub(500))},
		"месяц на год раньше": {srPrior("2024-09", rub(1000), "2024-10", rub(500)), srPrior("2025-08", rub(1000), "2025-09", rub(500))},
	}
	for name, priors := range cases {
		func() {
			defer func() {
				if recover() == nil {
					t.Errorf("%s: паники не было", name)
				}
			}()
			SeasonalOutlook(cur, priors)
		}()
	}
}

// Входные отчёты правило не меняет; флаг не ссылается на них.
func TestSeasonalOutlookInputUntouched(t *testing.T) {
	prior := srDrop("2024-12", "2025-01")
	snapshot := append([]reports.ProfitMonth(nil), prior.Months...)
	res := SeasonalOutlook(srCur(srDate(2025, time.December, 25)), []reports.ProfitReport{prior})
	res.Flags[0].Facts.(SeasonalOutlookFacts).Years[0].IncomeKopecks = 1
	if !reflect.DeepEqual(prior.Months, snapshot) {
		t.Error("правило изменило входной отчёт")
	}
}

// Флаг правила проходит через Select: он прогнозный, идёт последним и не
// выбирается, пока есть другие, а один — выбирается.
func TestSeasonalOutlookThroughSelect(t *testing.T) {
	res := SeasonalOutlook(srCur(srDate(2025, time.December, 25)), []reports.ProfitReport{srDrop("2024-12", "2025-01")})
	seasonal := onlyFlag(t, res)

	alone, others := Select(res.Flags)
	if alone == nil || alone.Rule != RuleSeasonalOutlook || len(others) != 0 || !alone.IsForecast() {
		t.Errorf("один прогнозный флаг: выбран %+v, остальные %+v", alone, others)
	}

	decline := NewFlag(RuleProfitDecline, TierNone, "", 8_924_200, ProfitDeclineFacts{})
	runway := NewFlag(RuleRunway, TierWarning, "", -21, RunwayFacts{})
	chosen, rest := Select([]Flag{seasonal, runway, decline})
	if chosen.Rule != RuleProfitDecline || len(rest) != 2 || rest[0].Rule != RuleRunway || rest[1].Rule != RuleSeasonalOutlook {
		t.Errorf("с другими флагами: выбран %+v, остальные %+v", chosen, rest)
	}
}

// Сквозной сценарий на настоящем демо-датасете.
func TestSeasonalOutlookOnDemoDataset(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatalf("запись демо-датасета: %v", err)
	}
	var client models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&client).Error; err != nil {
		t.Fatalf("демо-клиент не найден: %v", err)
	}
	svc, ctx := &reports.Service{DB: db}, context.Background()
	profit := func(period string) reports.ProfitReport {
		t.Helper()
		r, err := svc.Profit(ctx, client.ID, period)
		if err != nil {
			t.Fatalf("прибыль %q: %v", period, err)
		}
		return r
	}

	// 29.09.2026, цель октябрь: годом раньше выручка +2%, спада нет (прибыль в
	// октябре 2025 упала на 26% из-за разового расхода, но основа — выручка).
	// Отчёт за октябрь 2024 — до первого снимка остатка, год непригоден.
	res := SeasonalOutlook(profit(""), []reports.ProfitReport{profit("2025-10"), profit("2024-10")})
	wantSeasonalNoFlag(t, "демо 29.09", res)

	// Историю обрываем на 25.12.2025: as_of становится 25.12.2025, окно декабря.
	cut := "2025-12-25"
	for _, table := range []string{"balance_snapshots", "incomes", "expenses"} {
		if err := db.Exec("DELETE FROM "+table+" WHERE client_id = ? AND date > ?", client.ID, cut).Error; err != nil {
			t.Fatalf("обрезка %s: %v", table, err)
		}
	}
	cur := profit("")
	if cur.AsOf == nil || !cur.AsOf.Time().Equal(time.Date(2025, time.December, 25, 0, 0, 0, 0, time.UTC)) {
		t.Fatalf("as_of после обрезки: %+v", cur.AsOf)
	}
	// Цель январь 2026: годом раньше (декабрь 2024 → январь 2025) выручка упала на 39,23%.
	res = SeasonalOutlook(cur, []reports.ProfitReport{profit("2025-01")})
	wantSeasonal(t, "демо 25.12.2025", res, time.January,
		SeasonalYear{Year: 2025, PreviousIncomeKopecks: rub(2_600_000), IncomeKopecks: rub(1_580_000), ChangeBps: -3923})
}
