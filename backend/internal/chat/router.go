package chat

import (
	"strings"
	"time"
	"unicode/utf8"
)

// Status — исход разбора вопроса.
type Status string

const (
	StatusRouted  Status = "routed"  // понял: интент с данными
	StatusRefusal Status = "refusal" // служебный отказ (Advice, Loans, WhatIf, Forecast): фиксированный текст
	StatusUnclear Status = "unclear" // не понял: фиксированный текст и варианты
)

// Reason — причина «не понял» из закрытого списка (пишется в журнал вместо текста вопроса).
type Reason string

const (
	ReasonNone      Reason = ""
	ReasonNoMatch   Reason = "no_match"
	ReasonAmbiguous Reason = "ambiguous"          // тема понятна, направление нет («долги», «просрочка»)
	ReasonPeriod    Reason = "period_unsupported" // период назван, но отчёты его не умеют (год, квартал, неделя)
	ReasonEmpty     Reason = "empty"
	ReasonTooLong   Reason = "too_long"
)

// Result — разбор вопроса. Только закрытые значения: текста вопроса здесь нет.
type Result struct {
	Status Status
	// Intent — интент (для StatusRouted), отказ (Advice, Loans, WhatIf, Forecast) или Unclear.
	Intent Intent
	// Period — ключ периода у интентов с периодом: this_month по умолчанию, last_month или YYYY-MM; у остальных пусто.
	Period string
	// PeriodIgnored — в вопросе назван месяц или период, который у этого интента не применяется (кто должен «в августе»):
	// ответ идёт на сегодняшнюю дату, и ответ должен это сказать.
	PeriodIgnored bool
	Horizon       int
	Scenario      string
	// Reason — причина StatusUnclear.
	Reason Reason
	// Suggestions — варианты чипов для отказа и «не понял» (из десяти чипов экрана).
	Suggestions []Chip
}

// Route разбирает вопрос. now — сегодняшняя дата (по Москве): от неё зависит год месяца без года. Роутер ничего не пишет в
// журнал и не возвращает текст вопроса.
func Route(question string, now time.Time) Result {
	if strings.TrimSpace(question) == "" {
		return unclear(ReasonEmpty, nil)
	}
	if utf8.RuneCountInString(question) > MaxQuestionRunes {
		return unclear(ReasonTooLong, nil)
	}
	tokens := normalize(question)
	if len(tokens) == 0 {
		return unclear(ReasonNoMatch, nil)
	}
	f := newFeats(tokens)
	ey, em, hasExplicit := explicitMonth(question)
	per := parsePeriod(f, tokens, ey, em, hasExplicit, now)

	if intent, ok := refusalOf(f, per); ok {
		if intent == Forecast && !f.any(lGod, lKvartal) && (f.has(lMoney) || len(tokens) == 1 && f.has(lPrognoz)) {
			days := 30
			for i, token := range tokens {
				if i+1 >= len(tokens) || !newFeats(tokens[i+1:i+2]).has(lDen) {
					continue
				}
				switch token {
				case "30":
					days = 30
				case "60":
					days = 60
				case "90":
					days = 90
				default:
					continue
				}
				break
			}
			return Result{Status: StatusRouted, Intent: BalanceForecast, Horizon: days}
		}
		return Result{Status: StatusRefusal, Intent: intent, Suggestions: refusalChips(intent)}
	}
	d := detect(f)
	if d.intent == "" {
		return unclear(d.reason, d.chips)
	}
	// «по сравнению с прошлым месяцем»: названный месяц — база сравнения, а не период вопроса
	if (d.intent == ExpensesChange || d.intent == ProfitChange || d.intent == BalanceChange) && f.has(lCompare) && (per.kind == pLast || per.kind == pMonth) {
		per = periodInfo{}
	}
	in := infoOf(d.intent)
	r := Result{Status: StatusRouted, Intent: d.intent}
	if in.HasPeriod {
		// недели и дни отчёты расходов и прибыли не умеют, как и «сегодня»
		if per.kind == pNone && f.any(lNedelya, lSegodnya) || per.kind == pThis && f.has(lNedelya) || per.kind == pUnsupported {
			return unclear(ReasonPeriod, chipsOf(in.Group))
		}
		r.Period = PeriodThisMonth
		if per.key != "" {
			r.Period = per.key
		}
		return r
	}
	r.PeriodIgnored = per.kind == pLast || per.kind == pMonth || per.kind == pUnsupported
	return r
}

func unclear(reason Reason, chips []Chip) Result {
	if len(chips) == 0 {
		chips = Chips()
	}
	return Result{Status: StatusUnclear, Intent: Unclear, Reason: reason, Suggestions: chips}
}

func refusalChips(i Intent) []Chip {
	if i == Loans {
		return chipsFor(PayablesTotal, PayablesDueWeek, DeadlinesNext, ReceivablesTotal)
	}
	return Chips()
}

// refusalOf — приоритет отказов: совет, кредиты и займы, «что если», вопрос о будущем.
func refusalOf(f *feats, per periodInfo) (Intent, bool) {
	switch {
	case isAdvice(f):
		return Advice, true
	case isLoan(f):
		return Loans, true
	case isWhatIf(f):
		return WhatIf, true
	case isForecast(f) || per.kind == pFuture:
		return Forecast, true
	}
	return "", false
}

func isAdvice(f *feats) bool {
	return f.has(lAdvice) || f.has(lPredpr) ||
		f.seq(2, lChto, lDelat) ||
		f.seq(1, lKak, lBytj) ||
		f.seq(0, lStoit, lLi) || f.seq(0, lNado, lLi) ||
		f.seq(2, lKak, lImprove) ||
		f.seq(0, lKak, lLuchshe)
}

// isLoan: кредиты и займы; «кредиторка» кредитом не считается (исключение в лексеме, в том числе с опечаткой).
func isLoan(f *feats) bool { return f.has(lLoan) || f.seq(0, lPod, lProcent) }

func isWhatIf(f *feats) bool {
	return f.has(lHypo) || f.seq(0, lA, lEsli) || f.seq(3, lChto, lEsli) || f.seq(4, lBudet, lEsli) || f.seq(0, lEsli, lBy)
}

// isForecast: вопрос о будущем. Платежи и сроки «будут на этой неделе» к прогнозу не относятся.
func isForecast(f *feats) bool {
	switch {
	case f.has(lPrognoz), f.has(lBudushch):
		return true
	case f.has(lBudet) && f.any(lChto, lKak, lSkolko, lKakoj) && !f.any(lPlatezh, lDeadline):
		return true
	case f.has(lSledu) && f.any(lMesyac, lKvartal, lGod):
		return true
	case f.has(lKonec) && f.any(lMesyac, lGod):
		return true
	case f.has(lCherez) && f.any(lMesyac, lNedelya, lGod, lDen):
		return true
	}
	return false
}

// detection — результат разбора данных: интент либо причина «не понял» с вариантами.
type detection struct {
	intent Intent
	reason Reason
	chips  []Chip
}

func routed(i Intent) detection { return detection{intent: i} }

func detect(f *feats) detection {
	recStrong := f.any(lKto, lMne, lDebitor, lDolzhnik)
	payDir := f.any(lKomu, lMy, lKreditor, lSupplier)
	over := f.has(lOverdue) || f.seq(1, lNe, lPay)
	profit := f.has(lProfit) || f.seq(0, lFinans, lResult)
	expense := f.has(lExpense)
	income := f.has(lIncome)
	change := f.any(lChange, lCompare) // «против прошлого месяца» — тоже вопрос об изменении

	// платежи и счета к оплате: ближайшая неделя
	if !recStrong && !over && (f.any(lPlatezh, lPay) && f.has(lNedelya) || f.has(lSchet) && f.has(lPay)) {
		return routed(PayablesDueWeek)
	}

	// просрочка: чья, определяет направление
	if over {
		switch {
		case recStrong:
			return routed(ReceivablesOverdue)
		case payDir:
			return routed(PayablesOverdue)
		case f.has(lClient):
			return routed(ReceivablesOverdue)
		}
		return detection{reason: ReasonAmbiguous, chips: chipsOf(GroupReceivables, GroupPayables)}
	}

	// долги
	if f.any(lDebt, lDebitor, lKreditor, lDolzhnik) {
		switch {
		case recStrong:
			return routed(ReceivablesTotal)
		case payDir:
			return routed(PayablesTotal)
		case f.has(lClient):
			return routed(ReceivablesTotal)
		}
		return detection{reason: ReasonAmbiguous, chips: chipsOf(GroupReceivables, GroupPayables)}
	}

	if f.has(lDeadline) {
		return routed(DeadlinesNext)
	}
	if f.has(lRunway) {
		return routed(BalanceRunway)
	}

	// на что уходят деньги
	if f.has(lKuda) && f.has(lUhod) ||
		f.seq(0, lNa, lChto) && f.any(lUhod, lExpense) ||
		f.has(lStatya) && expense ||
		f.has(lStruktura) && expense ||
		f.has(lBig) && expense && !change ||
		f.seq(0, lBolshe, lVsego) && f.any(lUhod, lExpense) && !f.has(lMoney) {
		return routed(ExpensesTop)
	}

	switch {
	case profit && change:
		return routed(ProfitChange)
	case profit, expense && income:
		return routed(ProfitTotal)
	case expense && change:
		return routed(ExpensesChange)
	case expense:
		return routed(ExpensesTotal)
	case income:
		return routed(IncomeTotal)
	}

	// итоги периода: «как прошёл октябрь», «итоги месяца», «результаты за месяц». Без названного периода «итоги» это «обзор»
	if hasPeriodWord(f) && f.any(lProshel, lItogi, lResult) {
		return routed(PeriodSummary)
	}

	if f.any(lMoney, lSchet) {
		if change {
			return routed(BalanceChange)
		}
		return routed(BalanceNow)
	}

	if f.seq(2, lKak, lDela) || f.any(lOverWord, lGlavnoe, lItogi) || f.seq(1, lChto, lNovoe) || f.seq(2, lObratit, lVnimanie) {
		return routed(Overview)
	}
	if f.has(lPlatezh) {
		return routed(PayablesDueWeek)
	}
	return detection{reason: ReasonNoMatch}
}

// hasPeriodWord: в вопросе назван месяц (слово «месяц» или название месяца).
func hasPeriodWord(f *feats) bool {
	return f.has(lMesyac) || f.any(lMonth[:]...)
}

// WantsModel сообщает, что вопрос просит график, разбор причин или сравнение: словарный роутер ответил бы на него грубо (итогом без
// графика и без причин), поэтому при включённой модели его разбирает она. Отказы (совет, кредиты, «что если», будущее) модель не
// перехватывает: их фиксированные тексты решают роутер и планировщик.
func WantsModel(question string) bool {
	return newFeats(normalize(question)).has(lAnalysis)
}

// NeedsModel — вопрос с результатом роутера r идёт к модели (если она включена): роутер его не узнал (нет совпадений или тема понятна,
// а направление нет) либо узнал, но вопрос просит график, разбор причин или сравнение, которые словарный ответ не даёт. Период, которого
// словарь не умеет («за полгода», два месяца в одном вопросе), без такой просьбы к модели не идёт. Отказы роутера (совет, кредиты,
// «что если», будущее) модель не перехватывает.
func NeedsModel(r Result, question string) bool {
	switch r.Status {
	case StatusUnclear:
		return r.Reason == ReasonNoMatch || r.Reason == ReasonAmbiguous || r.Reason == ReasonPeriod && WantsModel(question)
	case StatusRouted:
		return WantsModel(question)
	}
	return false
}
