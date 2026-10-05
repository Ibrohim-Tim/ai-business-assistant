package insights

import (
	"sort"

	"assistant-backend/internal/reports"
)

// Пороги просрочки в днях: строго больше (ТЗ, раздел 9). Ровно 30 дней ещё не
// флаг, 31 — уже over_30; ровно 60 — ещё over_30, 61 — уже over_60.
const (
	overdueDays30 = 30
	overdueDays60 = 60
)

// Оговорка о долгах без срока поднимается, когда они составляют строго больше
// 10% дебиторки (доля сравнивается без округления: undated*10 > total).
const undatedShareDivisor = 10

// ReceivableOverdueFacts — факты флага receivable_overdue.
type ReceivableOverdueFacts struct {
	AmountKopecks  int64 // сумма счетов контрагента на этом уровне просрочки
	MaxDaysOverdue int   // самый старый из них
	InvoicesCount  int
}

func (ReceivableOverdueFacts) isFacts() {}

// UndatedReceivablesFacts — факты оговорки о дебиторке без срока оплаты.
type UndatedReceivablesFacts struct {
	AmountKopecks int64
	TotalKopecks  int64 // вся дебиторка, чтобы доля считалась из тех же чисел
}

func (UndatedReceivablesFacts) isFacts() {}

// ReceivableOverdue — правило «дебитор не платит больше 30 или 60 дней».
//
// Просрочка считается только от срока оплаты из данных клиента (days_overdue
// отчёта). Даты выставления счёта в данных нет, и подменять срок ею нельзя:
// это флагало бы тех, кто платит по своим длинным условиям. Долги без срока
// не флагуются; если их больше 10% дебиторки, правило возвращает оговорку.
//
// Флаг строится на пару «контрагент + уровень»: сумма и самый старый срок по
// счетам контрагента на этом уровне. Контрагент со счетами на 40 и 70 дней
// даёт два флага, суммы уровней не смешиваются.
//
// Пока as_of неизвестен, правило не оценивается (Evaluated == false).
func ReceivableOverdue(r reports.ReceivablesReport) Result {
	if r.AsOf == nil {
		return Result{}
	}

	type key struct {
		subject string
		tier    Tier
	}
	groups := map[key]*ReceivableOverdueFacts{}
	var undated int64
	for _, it := range r.Items {
		if it.Bucket == reports.BucketNoDueDate {
			undated += it.AmountKopecks
			continue
		}
		if it.DaysOverdue == nil || *it.DaysOverdue <= overdueDays30 {
			continue
		}
		tier := TierOver30
		if *it.DaysOverdue > overdueDays60 {
			tier = TierOver60
		}
		k := key{it.Counterparty, tier}
		g := groups[k]
		if g == nil {
			g = &ReceivableOverdueFacts{}
			groups[k] = g
		}
		g.AmountKopecks += it.AmountKopecks
		g.InvoicesCount++
		if *it.DaysOverdue > g.MaxDaysOverdue {
			g.MaxDaysOverdue = *it.DaysOverdue
		}
	}

	res := Result{Evaluated: true}
	for k, g := range groups {
		res.Flags = append(res.Flags, NewFlag(RuleReceivableOverdue, k.tier, k.subject, g.AmountKopecks, *g))
	}
	sort.Slice(res.Flags, func(i, j int) bool {
		a, b := res.Flags[i], res.Flags[j]
		if a.Subject != b.Subject {
			return a.Subject < b.Subject
		}
		return a.Tier < b.Tier
	})

	if undated > 0 && undated*undatedShareDivisor > r.TotalKopecks {
		res.Caveats = append(res.Caveats, Caveat{
			Rule:  RuleReceivableOverdue,
			Kind:  CaveatUndatedReceivables,
			Facts: UndatedReceivablesFacts{AmountKopecks: undated, TotalKopecks: r.TotalKopecks},
		})
	}
	return res
}
