package chat

import "time"

// Период из текста вопроса. Отчёты принимают this_month, last_month и YYYY-MM (расходы и прибыль). Год месяца без года
// выбирает код (решение 2026-11-09): ближайший ПРОШЕДШИЙ месяц с таким названием (текущий месяц — «этот»). Месяц явно в
// будущем («декабрь 2026», когда сейчас сентябрь 2026) — вопрос о будущем, прогноза в версии 1 нет. Годы, кварталы, недели и
// «за последние N месяцев» отчёты не умеют: период не поддержан.

type periodKind int

const (
	pNone        periodKind = iota // периода в вопросе нет
	pThis                          // этот месяц
	pLast                          // прошлый месяц
	pMonth                         // другой завершённый месяц (key — YYYY-MM)
	pFuture                        // месяц в будущем
	pUnsupported                   // период назван, но отчёты его не умеют
)

type periodInfo struct {
	kind periodKind
	key  string
}

// periodOfMonth сопоставляет месяц с «сегодня» (месяц и год текущего дня).
func periodOfMonth(year, month int, now time.Time) periodInfo {
	cur := now.Year()*12 + int(now.Month())
	v := year*12 + month
	switch {
	case v > cur:
		return periodInfo{kind: pFuture}
	case v == cur:
		return periodInfo{kind: pThis, key: PeriodThisMonth}
	case v == cur-1:
		return periodInfo{kind: pLast, key: PeriodLastMonth}
	}
	return periodInfo{kind: pMonth, key: monthKey(year, month)}
}

// yearTokens — слова-годы (2000–2099).
func yearTokens(tokens []string) []int {
	var ys []int
	for _, t := range tokens {
		if len(t) == 4 && t[0] == '2' && t[1] == '0' && isDigits(t) {
			ys = append(ys, atoi(t))
		}
	}
	return ys
}

func isDigits(s string) bool {
	if s == "" {
		return false
	}
	for _, r := range s {
		if r < '0' || r > '9' {
			return false
		}
	}
	return true
}

func parsePeriod(f *feats, tokens []string, explicitYear, explicitMonthNum int, hasExplicit bool, now time.Time) periodInfo {
	if hasExplicit {
		return periodOfMonth(explicitYear, explicitMonthNum, now)
	}
	var months []int
	for i, ln := range lMonth {
		if f.has(ln) {
			months = append(months, i+1)
		}
	}
	years := yearTokens(tokens)
	switch len(months) {
	case 0:
		switch {
		case len(years) > 0, f.any(lKvartal, lVchera, lPoslednie):
			return periodInfo{kind: pUnsupported}
		case f.has(lProshl) && f.has(lMesyac):
			return periodInfo{kind: pLast, key: PeriodLastMonth}
		case numberBefore(f, tokens, lMesyac):
			return periodInfo{kind: pUnsupported} // «за 3 месяца»
		case f.has(lMesyac):
			return periodInfo{kind: pThis, key: PeriodThisMonth} // «в этом месяце», «за месяц»
		case f.has(lGod):
			return periodInfo{kind: pUnsupported}
		}
		return periodInfo{}
	case 1:
		month := months[0]
		year := now.Year()
		switch {
		case len(years) == 1:
			year = years[0]
		case len(years) > 1:
			return periodInfo{kind: pUnsupported}
		case f.has(lProshl) && f.has(lGod):
			year--
		case f.has(lEtot) && f.has(lGod):
		case month > int(now.Month()):
			year--
		}
		return periodOfMonth(year, month, now)
	}
	return periodInfo{kind: pUnsupported}
}

// numberBefore — перед словом лексемы стоит число («3 месяца»).
func numberBefore(f *feats, tokens []string, n lexName) bool {
	for _, p := range f.pos[n] {
		if p > 0 && isDigits(tokens[p-1]) {
			return true
		}
	}
	return false
}
