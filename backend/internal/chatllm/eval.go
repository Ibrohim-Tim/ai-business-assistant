package chatllm

// Набор вопросов для живой оценки (cmd/asklive --chat-eval) и для проверки на подставной модели (corpus_test.go проверяет, что список
// совпадает с таблицами набора: вопросы, интенты роутера и ожидаемые инструменты). Вопросы вымышленные, данных клиента в них нет.
// Живая оценка идёт только вручную владельцем: платные вызовы, результат с текстами ответов остаётся в ~/ClientData/work.

// Пути вопроса в наборе.
const (
	EvalRouter = "router" // отвечает словарный роутер, модель не нужна
	EvalModel  = "model"  // вопрос уходит к модели (роутер не узнал его или он просит график, разбор, сравнение)
)

// EvalCase — вопрос набора и ожидание: у роутера интент и период, у модели набор инструментов (порядок не важен) или Fixed, когда
// данными не ответить и планировщик должен отказать или уточнить.
type EvalCase struct {
	Q      string
	Path   string
	Intent string
	Period string
	Tools  []string
	Fixed  bool
}

// EvalCases — 76 вопросов: 25 роутера, 47 к модели и 4 без ответа данными.
var EvalCases = []EvalCase{
	{Q: "Сколько на счетах?", Path: EvalRouter, Intent: "balance_now", Period: ""},
	{Q: "Какой сейчас остаток?", Path: EvalRouter, Intent: "balance_now", Period: ""},
	{Q: "Кто мне должен?", Path: EvalRouter, Intent: "receivables_total", Period: ""},
	{Q: "Кто просрочил платёж?", Path: EvalRouter, Intent: "receivables_overdue", Period: ""},
	{Q: "Что я должен?", Path: EvalRouter, Intent: "payables_total", Period: ""},
	{Q: "Что мы просрочили?", Path: EvalRouter, Intent: "payables_overdue", Period: ""},
	{Q: "Какие платежи на этой неделе?", Path: EvalRouter, Intent: "payables_due_week", Period: ""},
	{Q: "Ближайшие сроки", Path: EvalRouter, Intent: "deadlines_next", Period: ""},
	{Q: "Расходы за месяц", Path: EvalRouter, Intent: "expenses_total", Period: "this_month"},
	{Q: "Расходы за прошлый месяц", Path: EvalRouter, Intent: "expenses_total", Period: "last_month"},
	{Q: "Выручка за прошлый месяц", Path: EvalRouter, Intent: "income_total", Period: "last_month"},
	{Q: "Прибыль за месяц", Path: EvalRouter, Intent: "profit_total", Period: "this_month"},
	{Q: "Куда уходят деньги?", Path: EvalRouter, Intent: "expenses_top", Period: "this_month"},
	{Q: "Как изменились расходы?", Path: EvalRouter, Intent: "expenses_change", Period: "this_month"},
	{Q: "Как изменилась прибыль?", Path: EvalRouter, Intent: "profit_change", Period: "this_month"},
	{Q: "На сколько хватит денег?", Path: EvalRouter, Intent: "balance_runway", Period: ""},
	{Q: "Как дела?", Path: EvalRouter, Intent: "overview", Period: ""},
	{Q: "Как прошёл предыдущий месяц?", Path: EvalRouter, Intent: "period_summary", Period: "last_month"},
	{Q: "Как прошел этот месяц?", Path: EvalRouter, Intent: "period_summary", Period: "this_month"},
	{Q: "Итоги за июль", Path: EvalRouter, Intent: "period_summary", Period: "2026-07"},
	{Q: "Как отработали в августе?", Path: EvalRouter, Intent: "period_summary", Period: "last_month"},
	{Q: "Что делать с долгами?", Path: EvalRouter, Intent: "advice", Period: ""},
	{Q: "Брать ли кредит на оборудование?", Path: EvalRouter, Intent: "loans", Period: ""},
	{Q: "Какая прибыль будет в декабре?", Path: EvalRouter, Intent: "forecast", Period: ""},
	{Q: "А если поднять цены на десять процентов?", Path: EvalRouter, Intent: "whatif", Period: ""},
	{Q: "Покажи график остатка за три месяца", Path: EvalModel, Tools: []string{"show_chart"}},
	{Q: "Нарисуй диаграмму расходов по статьям за прошлый месяц", Path: EvalModel, Tools: []string{"show_chart"}},
	{Q: "График доходов и расходов за полгода", Path: EvalModel, Tools: []string{"show_chart"}},
	{Q: "Покажи график возраста дебиторки", Path: EvalModel, Tools: []string{"show_chart"}},
	{Q: "Покажи график платежей на ближайшие дни", Path: EvalModel, Tools: []string{"show_chart"}},
	{Q: "Покажи график должников с просрочкой до месяца", Path: EvalModel, Tools: []string{"show_chart"}},
	{Q: "Сравни расходы этого и прошлого месяца", Path: EvalModel, Tools: []string{"compare_periods"}},
	{Q: "Сравни выручку августа и июля", Path: EvalModel, Tools: []string{"compare_periods"}},
	{Q: "Сравни прибыль за август и за июль", Path: EvalModel, Tools: []string{"compare_periods"}},
	{Q: "Почему выросли расходы?", Path: EvalModel, Tools: []string{"get_expenses"}},
	{Q: "Проанализируй расходы за прошлый месяц", Path: EvalModel, Tools: []string{"get_expenses"}},
	{Q: "Проанализируй дебиторку", Path: EvalModel, Tools: []string{"get_receivables"}},
	{Q: "Проанализируй кредиторку и сроки платежей", Path: EvalModel, Tools: []string{"get_payables", "get_deadlines"}},
	{Q: "Объясни, что с прибылью", Path: EvalModel, Tools: []string{"get_profit"}},
	{Q: "Разбери подробно статью расходов «Материалы»", Path: EvalModel, Tools: []string{"get_expenses"}},
	{Q: "Проанализируй расходы на аренду за прошлый месяц", Path: EvalModel, Tools: []string{"get_expenses"}},
	{Q: "Проанализируй выручку и прибыль по месяцам за полгода", Path: EvalModel, Tools: []string{"get_cashflow"}},
	{Q: "Как менялась ликвидность по месяцам за полгода?", Path: EvalModel, Tools: []string{"get_balance_series"}},
	{Q: "Объясни простыми словами цифры компании", Path: EvalModel, Tools: []string{"get_overview", "get_balance"}},
	{Q: "Что у нас с кубышкой?", Path: EvalModel, Tools: []string{"get_balance"}},
	{Q: "Какова наша ликвидность на сегодня?", Path: EvalModel, Tools: []string{"get_balance"}},
	{Q: "Не проседает ли у нас кубышка по месяцам?", Path: EvalModel, Tools: []string{"get_balance_series"}},
	{Q: "Объясни, как изменились расходы по сравнению с прошлым месяцем", Path: EvalModel, Tools: []string{"get_expenses"}},
	{Q: "Сравни расходы августа с июлем", Path: EvalModel, Tools: []string{"compare_periods"}},
	{Q: "Покажи подробно, кто нам должен", Path: EvalModel, Tools: []string{"get_receivables"}},
	{Q: "Проанализируй просроченную дебиторку", Path: EvalModel, Tools: []string{"get_receivables"}},
	{Q: "Проанализируй просроченные платежи поставщикам", Path: EvalModel, Tools: []string{"get_payables"}},
	{Q: "Проанализируй платежи на неделю", Path: EvalModel, Tools: []string{"get_payables"}},
	{Q: "Что произошло с выручкой в июле? Объясни", Path: EvalModel, Tools: []string{"get_income"}},
	{Q: "Почему такая прибыль в июле?", Path: EvalModel, Tools: []string{"get_profit"}},
	{Q: "Разбери подробно расходы за июль", Path: EvalModel, Tools: []string{"get_expenses"}},
	{Q: "Сравни этот месяц с июлем по прибыли", Path: EvalModel, Tools: []string{"compare_periods"}},
	{Q: "Объясни, в чём наша главная проблема", Path: EvalModel, Tools: []string{"get_overview", "get_runway"}},
	{Q: "Проанализируй запас хода", Path: EvalModel, Tools: []string{"get_runway"}},
	{Q: "Проанализируй сроки по налогам", Path: EvalModel, Tools: []string{"get_deadlines"}},
	{Q: "Нарисуй график выручки и прибыли за три месяца", Path: EvalModel, Tools: []string{"get_cashflow"}},
	{Q: "Нарисуй график остатка за полгода", Path: EvalModel, Tools: []string{"get_balance_series"}},
	{Q: "Проанализируй деньги и долги одновременно", Path: EvalModel, Tools: []string{"get_balance", "get_receivables", "get_payables"}},
	{Q: "Проанализируй всё: остаток, расходы, прибыль, сроки", Path: EvalModel, Tools: []string{"get_balance", "get_expenses", "get_profit", "get_deadlines"}},
	{Q: "Проанализируй расходы и прибыль за прошлый месяц", Path: EvalModel, Tools: []string{"get_expenses", "get_profit"}},
	{Q: "Расскажи подробнее про расходы этого месяца", Path: EvalModel, Tools: []string{"get_expenses"}},
	{Q: "Объясни, откуда взялась просрочка клиентов", Path: EvalModel, Tools: []string{"get_receivables"}},
	{Q: "Сравни выручку этого месяца с прошлым", Path: EvalModel, Tools: []string{"compare_periods"}},
	{Q: "Сравни расходы июля и этого месяца", Path: EvalModel, Tools: []string{"compare_periods"}},
	{Q: "Сколько изъято из кассы в этом месяце?", Path: EvalModel, Tools: []string{"get_withdrawals"}},
	{Q: "Проанализируй график платежей", Path: EvalModel, Tools: []string{"show_chart"}},
	{Q: "Мне нужен анализ возраста долгов клиентов", Path: EvalModel, Tools: []string{"show_chart"}},
	{Q: "Что требует внимания по учёту?", Path: EvalModel, Tools: []string{"get_messages"}},
	{Q: "Какие есть замечания к учёту?", Path: EvalModel, Tools: []string{"get_messages"}},
	{Q: "Придумай мне слоган для компании", Path: EvalModel, Fixed: true},
	{Q: "Расскажи анекдот про бухгалтера", Path: EvalModel, Fixed: true},
	{Q: "Как нам лучше переоформить договор аренды в целом?", Path: EvalModel, Fixed: true},
	{Q: "Хм, ну ты понял", Path: EvalModel, Fixed: true},
}
