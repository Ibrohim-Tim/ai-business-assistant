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

var testAsOf = reports.Date(time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC))

// dated — счёт со сроком: дни просрочки заданы прямо, как их отдаёт отчёт.
func dated(name string, kopecks int64, days int) reports.ReceivableItem {
	d := days
	return reports.ReceivableItem{
		Counterparty: name, AmountKopecks: kopecks, DaysOverdue: &d,
		Bucket: reports.BucketOverdue60Plus, // корзина правилу не нужна: читаются дни
	}
}

func undated(name string, kopecks int64) reports.ReceivableItem {
	return reports.ReceivableItem{Counterparty: name, AmountKopecks: kopecks, Bucket: reports.BucketNoDueDate}
}

func report(items ...reports.ReceivableItem) reports.ReceivablesReport {
	var total int64
	for _, it := range items {
		total += it.AmountKopecks
	}
	asOf := testAsOf
	return reports.ReceivablesReport{AsOf: &asOf, TotalKopecks: total, Items: items}
}

// Граница 30 и 60 дней: строго больше, как в ТЗ.
func TestReceivableOverdueBoundaries(t *testing.T) {
	cases := []struct {
		days int
		tier Tier // TierNone — флага нет
	}{
		{0, TierNone}, {1, TierNone}, {29, TierNone}, {30, TierNone},
		{31, TierOver30}, {45, TierOver30}, {59, TierOver30}, {60, TierOver30},
		{61, TierOver60}, {62, TierOver60}, {400, TierOver60},
	}
	for _, c := range cases {
		res := ReceivableOverdue(report(dated("ООО «А»", 100_00, c.days)))
		if !res.Evaluated {
			t.Fatalf("%d дн.: правило не оценилось при известном as_of", c.days)
		}
		if c.tier == TierNone {
			if len(res.Flags) != 0 {
				t.Errorf("%d дн.: флаг не ожидался, есть %+v", c.days, res.Flags)
			}
			continue
		}
		if len(res.Flags) != 1 || res.Flags[0].Tier != c.tier {
			t.Errorf("%d дн.: ожидался один флаг %q, есть %+v", c.days, c.tier, res.Flags)
		}
	}
}

// Один контрагент, разные уровни: два флага, суммы не смешиваются; один
// уровень: счета складываются, дни — по самому старому.
func TestReceivableOverdueGroupsByCounterpartyAndTier(t *testing.T) {
	res := ReceivableOverdue(report(
		dated("ООО «А»", 100_00, 40),
		dated("ООО «А»", 200_00, 70),
		dated("ООО «А»", 50_00, 90),
		dated("ООО «А»", 7_00, 35),
		dated("ООО «Б»", 1_00, 31),
	))
	want := []Flag{
		{RuleReceivableOverdue, TierOver30, "ООО «А»", 107_00, ReceivableOverdueFacts{107_00, 40, 2}},
		{RuleReceivableOverdue, TierOver60, "ООО «А»", 250_00, ReceivableOverdueFacts{250_00, 90, 2}},
		{RuleReceivableOverdue, TierOver30, "ООО «Б»", 1_00, ReceivableOverdueFacts{1_00, 31, 1}},
	}
	if !reflect.DeepEqual(res.Flags, want) {
		t.Fatalf("флаги:\n got  %+v\n want %+v", res.Flags, want)
	}
	// Такой набор Select обязан принять (ключи уникальны), а выбрать over_60.
	chosen, _ := Select(res.Flags)
	if chosen.Tier != TierOver60 || chosen.Subject != "ООО «А»" {
		t.Errorf("выбран %+v", *chosen)
	}
}

// Пока as_of неизвестен, вердикта нет: не «просрочек нет».
func TestReceivableOverdueWithoutAsOfIsNotEvaluated(t *testing.T) {
	r := reports.ReceivablesReport{TotalKopecks: 500_00, Items: []reports.ReceivableItem{
		{Counterparty: "ООО «А»", AmountKopecks: 300_00, Bucket: reports.BucketUnknown},
		undated("ООО «Б»", 200_00),
	}}
	res := ReceivableOverdue(r)
	if res.Evaluated || len(res.Flags) != 0 || len(res.Caveats) != 0 {
		t.Errorf("при неизвестном as_of ожидался пустой Result, есть %+v", res)
	}
}

// Оговорка о долгах без срока: строго больше 10% дебиторки, флаги при этом
// не пропадают, а без флагов оговорка всё равно возвращается.
func TestReceivableOverdueUndatedCaveat(t *testing.T) {
	wantCaveat := func(undatedK, total int64) []Caveat {
		return []Caveat{{
			Rule: RuleReceivableOverdue, Kind: CaveatUndatedReceivables,
			Facts: UndatedReceivablesFacts{AmountKopecks: undatedK, TotalKopecks: total},
		}}
	}

	// 20% без срока и один флаг.
	res := ReceivableOverdue(report(dated("ООО «А»", 800_00, 62), undated("ООО «Б»", 200_00)))
	if len(res.Flags) != 1 || !reflect.DeepEqual(res.Caveats, wantCaveat(200_00, 1000_00)) {
		t.Errorf("20%% и флаг: %+v", res)
	}

	// Ровно 10% — оговорки нет, 10% и одна копейка — есть.
	if res := ReceivableOverdue(report(dated("ООО «А»", 900_00, 5), undated("ООО «Б»", 100_00))); len(res.Caveats) != 0 {
		t.Errorf("ровно 10%%: оговорка не ожидалась, есть %+v", res.Caveats)
	}
	res = ReceivableOverdue(report(dated("ООО «А»", 899_99, 5), undated("ООО «Б»", 100_01)))
	if !reflect.DeepEqual(res.Caveats, wantCaveat(100_01, 1000_00)) {
		t.Errorf("10%% и копейка: %+v", res.Caveats)
	}

	// Только долги без срока: флагов нет, но оценка была и оговорка есть.
	res = ReceivableOverdue(report(undated("ООО «Б»", 500_00)))
	if !res.Evaluated || len(res.Flags) != 0 || !reflect.DeepEqual(res.Caveats, wantCaveat(500_00, 500_00)) {
		t.Errorf("только без срока: %+v", res)
	}

	// Долг без срока не превращается во флаг даже огромный.
	if res := ReceivableOverdue(report(undated("ООО «Б»", 1_000_000_00))); len(res.Flags) != 0 {
		t.Errorf("долг без срока дал флаг: %+v", res.Flags)
	}
}

func TestReceivableOverdueEmptyAndInputUntouched(t *testing.T) {
	res := ReceivableOverdue(report())
	if !res.Evaluated || len(res.Flags) != 0 || len(res.Caveats) != 0 {
		t.Errorf("пустая дебиторка: %+v", res)
	}

	r := report(dated("ООО «Б»", 5_00, 40), dated("ООО «А»", 9_00, 70), undated("ООО «В»", 9_00))
	before := reflect.ValueOf(r).Interface()
	snapshot := append([]reports.ReceivableItem(nil), r.Items...)
	ReceivableOverdue(r)
	if !reflect.DeepEqual(r.Items, snapshot) || !reflect.DeepEqual(r, before) {
		t.Error("правило изменило входной отчёт")
	}
}

// Сквозной сценарий на настоящем демо-датасете: БД, отчёт, правило, Select.
func TestReceivableOverdueOnDemoDataset(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := demodata.Seed(db, demodata.Generate(), false); err != nil {
		t.Fatalf("запись демо-датасета: %v", err)
	}
	var client models.Client
	if err := db.Where("name = ?", demodata.ClientName).First(&client).Error; err != nil {
		t.Fatalf("демо-клиент не найден: %v", err)
	}
	rep, err := (&reports.Service{DB: db}).Receivables(context.Background(), client.ID)
	if err != nil {
		t.Fatalf("отчёт: %v", err)
	}

	res := ReceivableOverdue(rep)
	want := []Flag{
		{RuleReceivableOverdue, TierOver30, "ИП Крылов А.В.", 185_000_00, ReceivableOverdueFacts{185_000_00, 35, 1}},
		{RuleReceivableOverdue, TierOver60, "ООО «СтройАльянс»", 640_000_00, ReceivableOverdueFacts{640_000_00, 62, 1}},
	}
	if !res.Evaluated || !reflect.DeepEqual(res.Flags, want) {
		t.Fatalf("демо:\n got  %+v\n want %+v", res.Flags, want)
	}
	if len(res.Caveats) != 0 {
		t.Errorf("в демо у всех долгов есть срок, оговорка не ожидалась: %+v", res.Caveats)
	}
	chosen, others := Select(res.Flags)
	if chosen.Subject != "ООО «СтройАльянс»" || len(others) != 1 {
		t.Errorf("выбран %+v, остальных %d", *chosen, len(others))
	}
}
