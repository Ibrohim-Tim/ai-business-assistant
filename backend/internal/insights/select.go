package insights

import (
	"fmt"
	"sort"
)

// flagKey — идентичность флага: два флага с одинаковым ключом различить по
// порядку нельзя, поэтому Select такие входы не принимает.
type flagKey struct {
	rule    Rule
	tier    Tier
	subject string
}

// Select выбирает флаг для единственной карточки «Обзора» и возвращает
// остальные в порядке приоритета: ничего не теряется, клиент может показать
// их списком. Это механический выбор без LLM и без эвристик. Порядок:
//
//  1. ранг ключа {Rule, Tier} в таблице приоритетов (priority.go);
//  2. внутри одного ранга Weight по убыванию (чем больше, тем материальнее);
//  3. затем идентификатор правила по возрастанию, затем Subject по возрастанию.
//
// Порядок полный (два разных флага никогда не равны), поэтому результат не
// зависит от порядка флагов на входе. Для пустого входа chosen == nil.
//
// chosen и others — копии: вызывающий код может менять их, не затрагивая
// входной срез, и наоборот; сам вход не изменяется.
//
// Ключ {Rule, Tier} вне таблицы и повторяющийся ключ {Rule, Tier, Subject}
// — ошибки программирования (флаги создают только правила этого пакета через
// NewFlag): Select паникует, а не выбирает «наименее плохое». Select
// вызывается только в обработчике запроса, где gin.Recovery превращает
// панику в 500 для одного запроса, не роняя процесс.
func Select(flags []Flag) (chosen *Flag, others []Flag) {
	if len(flags) == 0 {
		return nil, nil
	}

	type ranked struct {
		flag Flag
		rank int
	}
	items := make([]ranked, len(flags))
	seen := make(map[flagKey]bool, len(flags))
	for i, f := range flags {
		rank, ok := rankOf(f.Rule, f.Tier)
		if !ok {
			panic(fmt.Sprintf("insights: нет в таблице приоритетов ключа {%s, %q}", f.Rule, f.Tier))
		}
		key := flagKey{f.Rule, f.Tier, f.Subject}
		if seen[key] {
			panic(fmt.Sprintf("insights: флаг {%s, %q, %q} повторяется на входе Select", f.Rule, f.Tier, f.Subject))
		}
		seen[key] = true
		items[i] = ranked{flag: f, rank: rank}
	}

	sort.Slice(items, func(a, b int) bool {
		x, y := items[a], items[b]
		if x.rank != y.rank {
			return x.rank < y.rank
		}
		if x.flag.Weight != y.flag.Weight {
			return x.flag.Weight > y.flag.Weight
		}
		if x.flag.Rule != y.flag.Rule {
			return x.flag.Rule < y.flag.Rule
		}
		return x.flag.Subject < y.flag.Subject
	})

	first := items[0].flag
	others = make([]Flag, 0, len(items)-1)
	for _, it := range items[1:] {
		others = append(others, it.flag)
	}
	return &first, others
}
