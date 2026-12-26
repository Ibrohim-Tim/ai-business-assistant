// Package control считает находки экрана «Контроль учёта» (docs/design/control.md): по таблицам клиента, без модели. У каждого правила
// факты (числа и даты готовыми строками), важность и фиксированный «Вопрос бухгалтеру»: вопрос, не совет. Статусы «проверено» и «скрыто»
// хранит пакет decisions, находка опознаётся по ключу «правило|предмет|период».
package control

// Важность находки.
const (
	Important = "important"
	Attention = "attention"
	Info      = "info"
)

// Статусы находки у клиента.
const (
	StatusOpen    = "open"
	StatusChecked = "checked"
	StatusHidden  = "hidden"
)

// Правила находок (id попадает в ключ находки и в контракт).
const (
	RuleCashAccumulates  = "cash_accumulates"
	RuleOverduePayables  = "overdue_payables"
	RuleUncategorized    = "uncategorized_expenses"
	RuleSupplierAdvances = "supplier_advances"
	RuleOldReceivable    = "old_receivable"
	RuleNegativeBalance  = "negative_balance"
	RuleDuplicateEntries = "duplicate_entries"
	RuleReconGaps        = "recon_gaps"
	RuleSalesRecon       = "sales_recon"
	RuleSalesSourceGap   = "sales_source_gap"
	RuleRegisterVsSales  = "register_vs_sales"
)

// Пороги правил. Меняются здесь и в docs/design/control.md одновременно; настройка на клиента не предусмотрена.
const (
	// WindowMonths — сколько последних завершённых месяцев смотрят правила «касса копится» и «расходы без категории».
	WindowMonths = 3

	// CashShareAttentionPct и CashShareImportantPct — доля прироста кассы в доходах окна, с которой находка появляется и становится важной.
	CashShareAttentionPct = 10
	CashShareImportantPct = 30

	// UncategorizedAttentionPct и UncategorizedImportantPct — то же для доли расходов без категории.
	UncategorizedAttentionPct = 10
	UncategorizedImportantPct = 30

	// OverduePayablesImportantDays и OverduePayablesImportantPct — просрочка кредиторки становится важной, если самая старая просрочка
	// больше этого числа дней или просрочено не меньше этой доли кредиторки.
	OverduePayablesImportantDays = 30
	OverduePayablesImportantPct  = 20

	// OldReceivableDays — долг покупателя старше этого числа дней (по сроку оплаты) попадает в находки; OldReceivableImportantPct — важным
	// он становится от этой доли всей дебиторки.
	OldReceivableDays         = 180
	OldReceivableImportantPct = 20

	// NegativeBalanceMonths — за сколько последних месяцев ищут отрицательный остаток.
	NegativeBalanceMonths = 12
)

// Фиксированные вопросы бухгалтеру: вопрос, а не совет что делать.
var questions = map[string]string{
	RuleCashAccumulates:  "Почему выручка поступает в кассу, а в банк не вносится? Как эти суммы оформлены в учёте?",
	RuleOverduePayables:  "Какие из просроченных платежей поставщикам действительно не оплачены, а какие оплачены, но не отражены в учёте?",
	RuleUncategorized:    "К какой статье затрат относятся эти платежи и по какому документу они проведены?",
	RuleSupplierAdvances: "По каким поставщикам аванс выдан, а поставка или закрывающие документы не оформлены?",
	RuleOldReceivable:    "Подтверждён ли этот долг покупателя актом сверки? Есть ли по нему договорённость об оплате или списание?",
	RuleNegativeBalance:  "Чем объясняется отрицательный остаток на эту дату: ошибкой в учёте, неразнесённой выпиской или кассовым разрывом?",
	RuleDuplicateEntries: "Являются ли эти проводки дублями или это разные операции?",
	RuleReconGaps:        "Чем объясняются расхождения со сверкой оборотной ведомости?",
	RuleSalesRecon:       "Чем объясняется разница между продажами по кассовым базам магазинов и выручкой в учёте за этот месяц: сроками проведения документов, возвратами, отгрузками юрлицам или неполными данными?",
	RuleSalesSourceGap:   "Почему продажи по базе этого магазина кончаются раньше, чем выручка в учёте: база выгружена не полностью или магазин не торговал?",
	RuleRegisterVsSales:  "Чем объясняется разница между выручкой по кассе ОФД и продажами по базе этого магазина в эти дни: возвратами, отгрузками юрлицам, сроками проведения документов или неполной выгрузкой?",
}

// Question — вопрос бухгалтеру для правила.
func Question(rule string) string { return questions[rule] }

// Rules — все правила в порядке показа в документах и тестах.
var Rules = []string{
	RuleCashAccumulates, RuleOverduePayables, RuleUncategorized, RuleSupplierAdvances,
	RuleOldReceivable, RuleNegativeBalance, RuleDuplicateEntries, RuleReconGaps, RuleSalesRecon, RuleSalesSourceGap, RuleRegisterVsSales,
}

func importanceRank(i string) int {
	switch i {
	case Important:
		return 0
	case Attention:
		return 1
	}
	return 2
}
