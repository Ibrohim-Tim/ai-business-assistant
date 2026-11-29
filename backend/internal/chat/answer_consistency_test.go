package chat

import (
	"context"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/format"
	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

// Карточка «Как дела» и ответ про долги читают одни и те же отчёты: дебиторы и самая старая просрочка каждого в ответе про долги
// те же, что в находках правила receivable_overdue, а суммы согласованы так, как описано в тесте (уровни карточки и вся просрочка).
func TestКарточкаИОтветПроДолгиДаютОдниЧисла(t *testing.T) {
	f := spendReports()
	f.lenient = true
	asOf := rd(2026, time.September, 29)
	f.rec = reports.ReceivablesReport{
		AsOf: asOf, TotalKopecks: 30_000_000,
		OverdueKopecks: i64(26_000_000), Overdue30Kopecks: i64(19_000_000), Overdue60Kopecks: i64(8_000_000),
		Items: []reports.ReceivableItem{
			{Counterparty: "Альфа", AmountKopecks: 7_000_000, DueDate: rd(2026, time.July, 20), DaysOverdue: ip(71)},
			{Counterparty: "Альфа", AmountKopecks: 5_000_000, DueDate: rd(2026, time.September, 20), DaysOverdue: ip(9)},
			{Counterparty: "Бета", AmountKopecks: 6_000_000, DueDate: rd(2026, time.August, 15), DaysOverdue: ip(45)},
			{Counterparty: "Дельта", AmountKopecks: 3_000_000, DueDate: rd(2026, time.August, 20), DaysOverdue: ip(40)},
			{Counterparty: "Дельта", AmountKopecks: 1_000_000, DueDate: rd(2026, time.July, 26), DaysOverdue: ip(65)},
			{Counterparty: "Бета", AmountKopecks: 2_000_000, DueDate: rd(2026, time.July, 31), DaysOverdue: ip(60)},      // ровно 60: ещё уровень «от 31 до 60»
			{Counterparty: "Эпсилон", AmountKopecks: 2_000_000, DueDate: rd(2026, time.August, 30), DaysOverdue: ip(30)}, // ровно 30: уровня ещё нет
			{Counterparty: "Гамма", AmountKopecks: 4_000_000, DueDate: rd(2026, time.October, 10), DaysOverdue: ip(0)},
		},
	}

	ev, err := insights.Evaluate(context.Background(), f, testClient)
	if err != nil {
		t.Fatal(err)
	}
	card := insights.NewNarrator(nil).Card(context.Background(), ev)
	flags := append([]insights.Flag(nil), ev.Others...)
	if ev.Chosen != nil {
		flags = append([]insights.Flag{*ev.Chosen}, flags...)
	}
	var overdue []insights.Flag
	for _, fl := range flags {
		if fl.Rule == insights.RuleReceivableOverdue {
			overdue = append(overdue, fl)
		}
	}
	if len(overdue) != 4 {
		t.Fatalf("находок просрочки дебиторов %d, ждали 4 (Альфа больше 60, Бета, Дельта на двух уровнях)", len(overdue))
	}

	// Что общего у карточки и ответа про долги. Строка дебитора в ответе: «просрочено на N дней» (самая старая просрочка) и сумма
	// ВСЕЙ его просрочки; карточка называет сумму одного уровня («больше 60 дней» или «от 31 до 60»). Поэтому сумма уровня не
	// больше суммы дебитора в ответе, а у дебитора, у которого вся просрочка старше 30 дней, суммы уровней в сумме дают
	// ровно сумму в ответе.
	overdueByDebtor := map[string]int64{}
	allOld := map[string]bool{}
	for _, it := range f.rec.Items {
		if it.DaysOverdue == nil || *it.DaysOverdue <= 0 {
			continue
		}
		if _, seen := allOld[it.Counterparty]; !seen {
			allOld[it.Counterparty] = true
		}
		overdueByDebtor[it.Counterparty] += it.AmountKopecks
		if *it.DaysOverdue <= 30 {
			allOld[it.Counterparty] = false
		}
	}
	for _, q := range []string{"Кто просрочил платёж?", "Кто мне должен?"} {
		a := ask(t, f, q, todayDate)
		maxDays := map[string]int{}
		flagSum := map[string]int64{}
		for _, fl := range overdue {
			facts := fl.Facts.(insights.ReceivableOverdueFacts)
			if facts.MaxDaysOverdue > maxDays[fl.Subject] {
				maxDays[fl.Subject] = facts.MaxDaysOverdue
			}
			flagSum[fl.Subject] += facts.AmountKopecks
		}
		for subject, days := range maxDays {
			var item *Item
			for i := range a.Items {
				if a.Items[i].Name == subject {
					item = &a.Items[i]
				}
			}
			if item == nil {
				t.Errorf("«%s»: в ответе нет дебитора %s из карточки", q, subject)
				continue
			}
			if item.Detail != "просрочено на "+format.Days(days) {
				t.Errorf("«%s»: у %s самая старая просрочка %s, в ответе %q", q, subject, format.Days(days), item.Detail)
			}
			if item.Amount != format.Rubles(overdueByDebtor[subject]) {
				t.Errorf("«%s»: сумма %s в ответе %q, по данным %s", q, subject, item.Amount, format.Rubles(overdueByDebtor[subject]))
			}
			if flagSum[subject] > overdueByDebtor[subject] {
				t.Errorf("«%s»: суммы уровней %s в карточке больше всей просрочки", q, subject)
			}
			if allOld[subject] && flagSum[subject] != overdueByDebtor[subject] {
				t.Errorf("«%s»: вся просрочка %s старше 30 дней, а суммы уровней %s не равны сумме в ответе %s", q, subject, format.Rubles(flagSum[subject]), format.Rubles(overdueByDebtor[subject]))
			}
		}
	}
	// самый заметный случай расхождения зафиксирован явно: у Альфы счёт на 71 день и свежий на 9; карточка называет 70 тыс. ₽
	// (уровень «больше 60 дней»), ответ показывает всю просрочку Альфы
	if flagSum := overdueByDebtor["Альфа"]; flagSum != 12_000_000 {
		t.Fatalf("данные теста изменились: просрочка Альфы %d", flagSum)
	}

	// слова карточки: главная находка называет дебитора, сумму своего уровня и самую старую просрочку так же, как ответ
	if ev.Chosen == nil || ev.Chosen.Rule != insights.RuleReceivableOverdue {
		t.Fatalf("карточка выбрала не просрочку дебитора: %+v", ev.Chosen)
	}
	facts := ev.Chosen.Facts.(insights.ReceivableOverdueFacts)
	for _, want := range []string{ev.Chosen.Subject, format.RublesShort(facts.AmountKopecks), format.Days(facts.MaxDaysOverdue)} {
		if !strings.Contains(card.Main, want) {
			t.Errorf("в главной фразе карточки нет %q: %q", want, card.Main)
		}
	}
	// те же числа в ответе, в том виде, как их показывает ответ
	a := ask(t, f, "Кто просрочил платёж?", todayDate)
	var chosen *Item
	for i := range a.Items {
		if a.Items[i].Name == ev.Chosen.Subject {
			chosen = &a.Items[i]
		}
	}
	if chosen == nil || chosen.Detail != "просрочено на "+format.Days(facts.MaxDaysOverdue) {
		t.Errorf("ответ про долги не повторяет дебитора и самую старую просрочку главной находки карточки: %+v", chosen)
	}
	// остальные находки карточки (другие дебиторы и уровни) называют те же дебиторов и суммы своих уровней
	for _, fl := range overdue {
		if fl.Subject == ev.Chosen.Subject && fl.Tier == ev.Chosen.Tier {
			continue
		}
		fact := fl.Facts.(insights.ReceivableOverdueFacts)
		found := false
		for _, o := range card.Others {
			if strings.Contains(o, fl.Subject) && strings.Contains(o, format.RublesShort(fact.AmountKopecks)) {
				found = true
			}
		}
		if !found {
			t.Errorf("в остальных находках карточки нет %s с суммой %s: %q", fl.Subject, format.RublesShort(fact.AmountKopecks), card.Others)
		}
	}
}
