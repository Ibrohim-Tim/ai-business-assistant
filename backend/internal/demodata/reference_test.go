package demodata

import (
	"fmt"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/models"
)

// Эталон графиков сам привязан к известным числам демо-датасета (они же в TestBalanceDemoDataset и в макете «Графики»), а
// не только к согласию с SQL-запросами пакета reports.
func TestChartReferenceAnchors(t *testing.T) {
	ref := ChartReferenceFor(Generate(), 6)
	if ref.AsOf != "2026-09-29" || ref.DataFrom != "2024-12-01" {
		t.Fatalf("as_of %s, data_from %s", ref.AsOf, ref.DataFrom)
	}
	if len(ref.Balance) != 6 || len(ref.Cashflow) != 6 {
		t.Fatalf("точек: остаток %d, поток %d", len(ref.Balance), len(ref.Cashflow))
	}
	last := ref.Balance[5]
	if last.Key != "2026-09" || last.Date != "2026-09-29" || last.ValueKopecks != 152_948_200 || !last.Partial {
		t.Errorf("остаток на сегодня: %+v", last)
	}
	if ref.Balance[4].Key != "2026-08" || ref.Balance[4].Date != "2026-08-31" || ref.Balance[4].ValueKopecks != 162_106_800 || ref.Balance[4].Partial {
		t.Errorf("остаток на конец августа: %+v", ref.Balance[4])
	}
	aug := ref.Cashflow[4]
	if aug.Key != "2026-08" || aug.IncomeKopecks != 250_200_000 || aug.ExpenseKopecks != 215_895_200 || aug.ProfitKopecks != 34_304_800 || aug.Partial {
		t.Errorf("август: %+v", aug)
	}
	for _, c := range ref.Cashflow {
		if c.ProfitKopecks != c.IncomeKopecks-c.ExpenseKopecks {
			t.Errorf("%s: прибыль %d ≠ доходы − расходы", c.Key, c.ProfitKopecks)
		}
	}
	// 24 месяца: месяцы до первого снимка остаются без остатка (в эталоне их нет), поток считается по операциям
	long := ChartReferenceFor(Generate(), 24)
	if len(long.Balance) != 22 || len(long.Cashflow) != 24 || long.Balance[0].Key != "2024-12" {
		t.Errorf("24 месяца: остаток %d точек с %s, поток %d", len(long.Balance), long.Balance[0].Key, len(long.Cashflow))
	}
}

// Должники по корзинам привязаны к известным строкам генератора (демо-дебиторка 1 800 000 ₽: СтройАльянс 62 дня, Крылов 35,
// Домовой 7, трое не просрочены), а не к SQL пакета reports.
func TestChartReferenceDebtorsAnchors(t *testing.T) {
	ref := ChartReferenceFor(Generate(), 6)
	if len(ref.Receivables) != 6 {
		t.Fatalf("корзин %d, ожидалось 6", len(ref.Receivables))
	}
	var keys []string
	var total int64
	for _, b := range ref.Receivables {
		keys = append(keys, b.Key)
		total += b.TotalKopecks
		var sum int64
		for _, it := range b.Items {
			sum += it.AmountKopecks
		}
		if sum+b.MoreKopecks != b.TotalKopecks || len(b.Items)+b.MoreCount != b.DebtorsCount {
			t.Errorf("%s: строки и остаток не сходятся с итогом корзины: %+v", b.Key, b)
		}
	}
	if got := strings.Join(keys, ","); got != "current,overdue_1_30,overdue_31_60,overdue_60_plus,no_due_date,unknown" {
		t.Errorf("порядок корзин: %s", got)
	}
	if total != 180_000_000 {
		t.Errorf("сумма корзин %d, ожидалось 180000000", total)
	}
	cur := ref.Receivables[0]
	if cur.DebtorsCount != 3 || cur.TotalKopecks != 88_000_000 || cur.Items[0].Name != "ООО «Меридиан»" || cur.Items[0].AmountKopecks != 42_000_000 ||
		cur.Items[1].Name != "АО «Ремстрой-Юг»" || cur.Items[2].Name != "ИП Соколова Н.Г." {
		t.Errorf("не просрочено: %+v", cur)
	}
	if d := cur.Items[0]; d.DueDate == nil || *d.DueDate != "2026-10-10" || d.DaysOverdue == nil || *d.DaysOverdue != 0 {
		t.Errorf("срок и просрочка у Меридиана: %+v", d)
	}
	for i, want := range []struct {
		name string
		days int
	}{{"ООО «Домовой»", 7}, {"ИП Крылов А.В.", 35}, {"ООО «СтройАльянс»", 62}} {
		b := ref.Receivables[i+1]
		if len(b.Items) != 1 || b.Items[0].Name != want.name || b.Items[0].DaysOverdue == nil || *b.Items[0].DaysOverdue != want.days {
			t.Errorf("%s: %+v, ожидался %s и %d дней", b.Key, b.Items, want.name, want.days)
		}
	}
	for _, b := range ref.Receivables[4:] {
		if b.DebtsCount != 0 || len(b.Items) != 0 {
			t.Errorf("%s: в демо пусто, а здесь %+v", b.Key, b)
		}
	}
}

// Свёртка и группировка эталона на выдуманных строках: 23 должника (часть повторяется), первые двадцать и остаток.
func TestChartReferenceDebtorsTopAndGrouping(t *testing.T) {
	ds := Generate()
	ds.Receivables = nil
	asOf := time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC)
	due := asOf.AddDate(0, 0, -10)
	for i := 0; i < 25; i++ {
		ds.Receivables = append(ds.Receivables, models.Receivable{CounterpartyName: fmt.Sprintf("Д%02d", i%23), AmountKopecks: int64(1000 + i), DueDate: &due})
	}
	b := referenceDebtors(ds, asOf)[1]
	if b.DebtsCount != 25 || b.DebtorsCount != 23 || len(b.Items) != refDebtorsTop || b.MoreCount != 3 {
		t.Fatalf("%+v", b)
	}
	// Д00 и Д01 повторяются (индексы 0 и 23, 1 и 24): их суммы складываются
	if b.Items[0].Name != "Д01" || b.Items[0].AmountKopecks != 1001+1024 || b.Items[1].Name != "Д00" || b.Items[1].AmountKopecks != 1000+1023 {
		t.Errorf("первые строки: %+v", b.Items[:2])
	}
	var sum int64
	for _, it := range b.Items {
		sum += it.AmountKopecks
	}
	if sum+b.MoreKopecks != b.TotalKopecks {
		t.Errorf("строки и остаток %d, итог %d", sum+b.MoreKopecks, b.TotalKopecks)
	}
}
