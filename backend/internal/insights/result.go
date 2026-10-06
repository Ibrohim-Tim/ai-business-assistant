package insights

// Result — итог одного правила. Все правила возвращают именно его, чтобы
// Evaluate собирал их одинаково и чтобы оговорки не терялись, когда флагов нет.
type Result struct {
	// Evaluated — правило смогло оценить данные. false значит «вердикта нет»
	// (нет as_of, не хватает истории), а не «всё в порядке»: неизвестное не
	// должно выглядеть как нулевое.
	Evaluated bool

	Flags []Flag

	// Caveats — то, что нельзя превратить в флаг, но о чём клиенту стоит
	// знать рядом с карточкой (например, долги без срока оплаты). Оговорки
	// возвращаются и тогда, когда флагов нет, и в выбор карточки не участвуют.
	Caveats []Caveat
}

// CaveatKind — вид оговорки.
type CaveatKind string

const (
	// CaveatUndatedReceivables: у части дебиторки не указан срок оплаты,
	// просрочку по ней посчитать нельзя.
	CaveatUndatedReceivables CaveatKind = "undated_receivables"

	// CaveatIncompleteCashGapInputs: правило кассового разрыва не смогло
	// учесть часть данных (срок без суммы, долг без срока оплаты) и считало по
	// остальным; «разрыва нет» при этом не значит «денег хватит».
	CaveatIncompleteCashGapInputs CaveatKind = "incomplete_cash_gap_inputs"
)

// Caveat — оговорка правила. Как и у флага, числа типизированы, готового
// текста нет.
type Caveat struct {
	Rule  Rule
	Kind  CaveatKind
	Facts Facts
}
