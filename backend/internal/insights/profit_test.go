package insights

import (
	"context"
	"reflect"
	"testing"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// pm — завершённый месяц с известной прибылью (в рублях для читаемости).
func pm(key string, rubles int64) reports.ProfitMonth {
	k := rubles * 100
	return reports.ProfitMonth{Key: key, ProfitKopecks: &k}
}

// pmPartial — неполный месяц.
func pmPartial(key string, rubles int64) reports.ProfitMonth {
	m := pm(key, rubles)
	m.Partial = true
	return m
}

// pmNull — месяц до первого снимка остатка: суммы неизвестны.
func pmNull(key string) reports.ProfitMonth { return reports.ProfitMonth{Key: key} }

func profitReport(months ...reports.ProfitMonth) reports.ProfitReport {
	asOf := testAsOf
	dataFrom := exDataFrom // первый день данных намного раньше любого месяца ряда: покрытие полное
	return reports.ProfitReport{AsOf: &asOf, DataFrom: &dataFrom, Months: months}
}

// series — шесть завершённых месяцев 2026-03…2026-08 с заданной прибылью.
func series(rubles ...int64) reports.ProfitReport {
	keys := []string{"2026-03", "2026-04", "2026-05", "2026-06", "2026-07", "2026-08"}
	months := make([]reports.ProfitMonth, len(rubles))
	for i, v := range rubles {
		months[i] = pm(keys[len(keys)-len(rubles)+i], v)
	}
	return profitReport(months...)
}

// Граница N = 3: два снижения не флаг, три — флаг; серия считается с конца.
// Ожидаемое число снижений в каждой строке пересчитано по месяцам с конца
// ряда (Aug<Jul, Jul<Jun, …) до первого неснижения.
func TestProfitDeclineThreshold(t *testing.T) {
	cases := []struct {
		name     string
		report   reports.ProfitReport
		declines int // 0 — флага нет
	}{
		{"растёт", series(10, 20, 30, 40, 50, 60), 0},
		{"одно снижение", series(10, 20, 30, 40, 50, 45), 0},
		{"два снижения", series(10, 20, 30, 40, 35, 30), 0},
		{"три снижения", series(10, 20, 30, 25, 20, 15), 3},
		{"четыре снижения", series(10, 30, 25, 20, 15, 10), 4},
		{"пять снижений", series(30, 25, 20, 15, 10, 5), 5},
		{"последний месяц вырос", series(50, 40, 30, 20, 10, 15), 0},
		{"равенство рвёт серию", series(40, 30, 30, 20, 10, 5), 3},
		{"равенство в конце", series(50, 40, 30, 20, 10, 10), 0},
		{"убыток углубляется", series(10, 0, -10, -20, -30, -40), 5},
	}
	for _, c := range cases {
		res := ProfitDecline(c.report)
		if !res.Evaluated {
			t.Errorf("%s: правило не оценилось при шести известных месяцах", c.name)
			continue
		}
		if c.declines == 0 {
			if len(res.Flags) != 0 {
				t.Errorf("%s: флаг не ожидался, есть %+v", c.name, res.Flags)
			}
			continue
		}
		if len(res.Flags) != 1 {
			t.Errorf("%s: ожидался один флаг, есть %+v", c.name, res.Flags)
			continue
		}
		f := res.Flags[0]
		facts := f.Facts.(ProfitDeclineFacts)
		if f.Rule != RuleProfitDecline || f.Tier != TierNone || f.Subject != "" || facts.Declines != c.declines {
			t.Errorf("%s: флаг %+v, ожидалась серия из %d снижений", c.name, f, c.declines)
		}
		if f.Weight <= 0 || f.Weight != facts.FromKopecks-facts.ToKopecks {
			t.Errorf("%s: Weight %d, ожидалось падение %d", c.name, f.Weight, facts.FromKopecks-facts.ToKopecks)
		}
	}
}

// Факты флага: откуда и докуда падала прибыль.
func TestProfitDeclineFacts(t *testing.T) {
	res := ProfitDecline(series(10, 20, 30, 25, 20, 15))
	want := ProfitDeclineFacts{Declines: 3, FromMonth: "2026-05", ToMonth: "2026-08", FromKopecks: 30_00, ToKopecks: 15_00}
	if len(res.Flags) != 1 || !reflect.DeepEqual(res.Flags[0].Facts, want) || res.Flags[0].Weight != 15_00 {
		t.Errorf("факты: %+v, ожидалось %+v с Weight 1500", res.Flags, want)
	}
}

// Ноль — известная прибыль, а не отсутствие данных: он может стоять внутри и
// в конце серии. Ряд 50, 40, 30, 20, 10, 0 (март–август) убывает весь, то есть
// пять снижений, и последний месяц с нулевой прибылью — её конец.
func TestProfitDeclineZeroProfitIsKnownData(t *testing.T) {
	res := ProfitDecline(series(50, 40, 30, 20, 10, 0))
	want := ProfitDeclineFacts{Declines: 5, FromMonth: "2026-03", ToMonth: "2026-08", FromKopecks: 50_00, ToKopecks: 0}
	if !res.Evaluated || len(res.Flags) != 1 || !reflect.DeepEqual(res.Flags[0].Facts, want) || res.Flags[0].Weight != 50_00 {
		t.Errorf("нулевая прибыль в конце серии: %+v, ожидалось %+v с Weight 5000", res, want)
	}
}

// Неполный месяц не звено и не разрыв: ни высокий, ни низкий не меняют итог.
func TestProfitDeclineIgnoresPartialMonth(t *testing.T) {
	complete := []reports.ProfitMonth{pm("2026-04", 50), pm("2026-05", 40), pm("2026-06", 30), pm("2026-07", 20), pm("2026-08", 10)}
	for _, partial := range []int64{999, 5, -500} {
		res := ProfitDecline(profitReport(append(append([]reports.ProfitMonth{}, complete...), pmPartial("2026-09", partial))...))
		if len(res.Flags) != 1 || res.Flags[0].Facts.(ProfitDeclineFacts).Declines != 4 {
			t.Errorf("неполный месяц %d: ожидалась серия из 4 снижений, есть %+v", partial, res.Flags)
		}
	}
	// Три завершённых месяца и неполный: серии из трёх снижений нет, вердикта нет.
	res := ProfitDecline(profitReport(pm("2026-06", 30), pm("2026-07", 20), pm("2026-08", 10), pmPartial("2026-09", 1)))
	if res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("три завершённых месяца: ожидалось «не оценено», есть %+v", res)
	}
}

// «Недостаточно данных — не всё в порядке»: меньше N+1 месяцев подряд
// с известной прибылью — вердикта нет.
func TestProfitDeclineNotEvaluatedWithoutHistory(t *testing.T) {
	cases := []struct {
		name   string
		report reports.ProfitReport
	}{
		{"два месяца с данными (снимки с июля)", profitReport(pmNull("2026-03"), pmNull("2026-04"), pmNull("2026-05"), pmNull("2026-06"), pm("2026-07", 20), pm("2026-08", 10))},
		{"три месяца с данными", profitReport(pmNull("2026-03"), pmNull("2026-04"), pmNull("2026-05"), pm("2026-06", 30), pm("2026-07", 20), pm("2026-08", 10))},
		{"месяц без данных в середине", profitReport(pm("2026-03", 100), pm("2026-04", 90), pmNull("2026-05"), pm("2026-06", 80), pm("2026-07", 70), pm("2026-08", 60))},
		{"последний завершённый месяц без данных", profitReport(pm("2026-03", 100), pm("2026-04", 90), pm("2026-05", 80), pm("2026-06", 70), pm("2026-07", 60), pmNull("2026-08"))},
		{"пропущен календарный месяц", profitReport(pm("2026-03", 90), pm("2026-04", 80), pm("2026-06", 70), pm("2026-07", 60), pm("2026-08", 50))},
		{"нечитаемый ключ месяца", profitReport(pm("2026-03", 90), pm("2026-04", 80), pm("мусор", 70), pm("2026-07", 60), pm("2026-08", 50))},
		{"пустой ряд", profitReport()},
	}
	for _, c := range cases {
		if res := ProfitDecline(c.report); res.Evaluated || len(res.Flags) != 0 || len(res.Caveats) != 0 {
			t.Errorf("%s: ожидался пустой Result, есть %+v", c.name, res)
		}
	}
}

// Пока as_of неизвестен, вердикта нет.
func TestProfitDeclineWithoutAsOf(t *testing.T) {
	r := series(30, 25, 20, 15, 10, 5)
	r.AsOf = nil
	if res := ProfitDecline(r); res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("as_of неизвестен: ожидался пустой Result, есть %+v", res)
	}
}

// Известные месяцы в хвосте после неизвестных: цепочка начинается с первого
// известного, а не с начала ряда.
func TestProfitDeclineAfterUnknownMonths(t *testing.T) {
	res := ProfitDecline(profitReport(pmNull("2026-03"), pmNull("2026-04"), pm("2026-05", 100), pm("2026-06", 90), pm("2026-07", 80), pm("2026-08", 70)))
	if !res.Evaluated || len(res.Flags) != 1 || res.Flags[0].Facts.(ProfitDeclineFacts).FromMonth != "2026-05" {
		t.Errorf("ожидался флаг с мая, есть %+v", res)
	}
}

// Цепочка через границу года остаётся цепочкой.
func TestProfitDeclineAcrossYearBoundary(t *testing.T) {
	res := ProfitDecline(profitReport(pm("2025-11", 40), pm("2025-12", 30), pm("2026-01", 20), pm("2026-02", 10)))
	if len(res.Flags) != 1 || res.Flags[0].Facts.(ProfitDeclineFacts).Declines != 3 {
		t.Errorf("ноябрь–февраль: ожидались три снижения, есть %+v", res)
	}
}

// Сезонный январь демо-датасета (ряд 2025-08…2026-01 из отчёта): одно
// снижение, флага нет, правило при этом оценено.
func TestProfitDeclineSeasonalJanuaryIsNotAFlag(t *testing.T) {
	res := ProfitDecline(profitReport(
		pm("2025-08", 470_000), pm("2025-09", 470_000), pm("2025-10", 348_000),
		pm("2025-11", 470_000), pm("2025-12", 546_000), pm("2026-01", -214_000)))
	if !res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("сезонный январь: ожидалось «оценено, флага нет», есть %+v", res)
	}
}

func TestProfitDeclineInputUntouched(t *testing.T) {
	r := series(30, 25, 20, 15, 10, 5)
	snapshot := make([]reports.ProfitMonth, len(r.Months))
	copy(snapshot, r.Months)
	ProfitDecline(r)
	if !reflect.DeepEqual(r.Months, snapshot) {
		t.Error("правило изменило входной ряд")
	}
}

// Сквозной сценарий на настоящем демо-датасете (as_of 29.09.2026).
func TestProfitDeclineOnDemoDataset(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatalf("запись демо-датасета: %v", err)
	}
	var client models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&client).Error; err != nil {
		t.Fatalf("демо-клиент не найден: %v", err)
	}
	svc := &reports.Service{DB: db}

	// Текущий месяц (сентябрь неполный и не учитывается): апрель–август.
	rep, err := svc.Profit(context.Background(), client.ID, "")
	if err != nil {
		t.Fatalf("отчёт: %v", err)
	}
	res := ProfitDecline(rep)
	if !res.Evaluated || len(res.Flags) != 1 {
		t.Fatalf("демо: ожидался один флаг, есть %+v", res)
	}
	f := res.Flags[0]
	facts := f.Facts.(ProfitDeclineFacts)
	if facts.Declines != 4 || facts.FromMonth != "2026-04" || facts.ToMonth != "2026-08" ||
		facts.FromKopecks/100 != 432_290 || facts.ToKopecks/100 != 343_048 || f.Weight != facts.FromKopecks-facts.ToKopecks {
		t.Errorf("демо: %+v", f)
	}
	if len(res.Caveats) != 0 {
		t.Errorf("оговорок у правила нет, есть %+v", res.Caveats)
	}

	// Прошлый месяц как период: в окне шесть завершённых месяцев, серия длиннее.
	rep, err = svc.Profit(context.Background(), client.ID, "2026-08")
	if err != nil {
		t.Fatalf("отчёт за август: %v", err)
	}
	res = ProfitDecline(rep)
	if len(res.Flags) != 1 || res.Flags[0].Facts.(ProfitDeclineFacts).Declines != 5 || res.Flags[0].Facts.(ProfitDeclineFacts).FromMonth != "2026-03" {
		t.Errorf("демо за август: ожидалась серия из 5 снижений с марта, есть %+v", res.Flags)
	}

	// Старый период: до первого снимка остатка суммы неизвестны, вердикта нет.
	rep, err = svc.Profit(context.Background(), client.ID, "2025-01")
	if err != nil {
		t.Fatalf("отчёт за январь 2025: %v", err)
	}
	if res := ProfitDecline(rep); res.Evaluated || len(res.Flags) != 0 {
		t.Errorf("январь 2025: ожидалось «не оценено», есть %+v", res)
	}
}
