package loadclient

import (
	"slices"
	"time"

	"assistant-backend/internal/storesales"
)

// Подсказки списка исключений из сверки (docs/design/store-sales-loader.md, раздел 9): строки продаж магазина выше порога, у которых в журнале
// есть документ реализации юрлицу на ту же сумму в пределах суток. Подсказка не применяется сама: строку в файл правил добавляет человек.

// SuggestDayWindow — на сколько дней документ учёта может отличаться от дня строки продаж.
const SuggestDayWindow = 1

// DefaultWholesaleMinKopecks — порог суммы строки продаж для подсказок по умолчанию (50 000 ₽).
const DefaultWholesaleMinKopecks int64 = 5_000_000

// LedgerDoc — документ реализации не розничному покупателю: день и сумма в копейках.
type LedgerDoc struct {
	Day           time.Time
	AmountKopecks int64
}

// Candidate — кандидат в список исключений: строка продаж и документ учёта, с которым она совпала.
type Candidate struct {
	Day           time.Time
	AmountKopecks int64
	DocDay        time.Time
	SameDayLines  int // сколько строк с такой выручкой в этот день (больше одной это неоднозначное место)
}

// SuggestExclusions ищет кандидатов: строка продаж не меньше minKopecks, документ учёта на ту же сумму в пределах SuggestDayWindow дней; один документ
// сопоставляется одной строке (предпочитается документ того же дня), записи, уже стоящие в списке (known), пропускаются. Результат упорядочен по дню.
func SuggestExclusions(lines []storesales.Line, docs []LedgerDoc, minKopecks int64, known []SalesExclusionRule) []Candidate {
	if minKopecks < 1 {
		minKopecks = 1
	}
	type key struct {
		day time.Time
		kop int64
	}
	have := map[key]bool{}
	for _, k := range known {
		have[key{dayOf(k.Day), k.AmountKopecks}] = true
	}
	same := map[key]int{}
	for _, l := range lines {
		same[key{l.Day, l.RevenueKopecks}]++
	}
	used := make([]bool, len(docs))
	ordered := slices.Clone(lines)
	slices.SortStableFunc(ordered, func(a, b storesales.Line) int { return a.Day.Compare(b.Day) })
	var out []Candidate
	seen := map[key]bool{}
	for _, l := range ordered {
		k := key{l.Day, l.RevenueKopecks}
		if l.RevenueKopecks < minKopecks || have[k] || seen[k] {
			continue
		}
		best := -1
		for i, d := range docs {
			if used[i] || d.AmountKopecks != l.RevenueKopecks {
				continue
			}
			delta := int(l.Day.Sub(dayOf(d.Day)).Hours() / 24)
			if delta < 0 {
				delta = -delta
			}
			if delta > SuggestDayWindow {
				continue
			}
			if best < 0 || delta == 0 && !dayOf(docs[best].Day).Equal(l.Day) {
				best = i
			}
		}
		if best < 0 {
			continue
		}
		used[best] = true
		seen[k] = true
		out = append(out, Candidate{Day: l.Day, AmountKopecks: l.RevenueKopecks, DocDay: dayOf(docs[best].Day), SameDayLines: same[k]})
	}
	return out
}
