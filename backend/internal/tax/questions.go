package tax

import (
	"strings"
	"time"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
)

// Importance of a question (the same words as in the message registry).
const (
	ImportanceAttention = "attention"
	ImportanceInfo      = "info"
)

// Question IDs of the list «К проверке у бухгалтера».
const (
	QRateBasis       = "rate_basis"
	QReviewPayments  = "review_payments"
	QUndecided       = "undecided_categories"
	QGoodsPurchase   = "goods_purchase"
	QTaxesAndDues    = "taxes_and_dues"
	QOtherMovements  = "other_movements"
	QPreviousLosses  = "previous_losses"
	QAdvances        = "advances"
	QNothingToVerify = "none"
	// Lines of the regime «доходы» and of the changing profile.
	QRateBasisIncome = "rate_basis_income"
	QContributions   = "contributions"
	QVATIncluded     = "vat_included"
	QVATExcluded     = "vat_excluded"
	QProfileChanged  = "profile_changed"
)

// Categories whose presence in the period's expenses switches a question on (the loader's own names).
const (
	CategoryGoods = "Закупка товара"
	CategoryDues  = "Налоги и взносы"
	// CategoryFixedAssets is the loader's name of a payment for fixed assets; it is not an expense of the regime.
	CategoryFixedAssets = "Основные средства"
)

// Movement is a monthly sum of money that is not an expense: other movements (loans, owner contributions, fixed assets, in the
// accounting data as one sum) and payouts to the owner. It never enters the deductible expenses.
type Movement struct {
	Month  time.Time
	Kind   string
	Amount int64
}

// Movement kinds (the loader's kinds of the withdrawals table).
const (
	MovementOther       = models.WithdrawalOtherMovement
	MovementOwnerPayout = models.WithdrawalOwnerPayout
)

// Question is one line of the list «К проверке у бухгалтера»: what the estimate assumes about this client's data. Amount is the
// money the line is about (zero for a line without a sum); Order is the reading order inside equal importance and sum.
type Question struct {
	ID         string
	Text       string
	Importance string
	Amount     int64
	Order      int
}

// QuestionFacts is everything the list reads: the client's profile and what the period's data contains.
type QuestionFacts struct {
	// Regime is the regime of the end of the period; empty means УСН «доходы минус расходы» (the first regime of the package).
	Regime             string
	RateBps, MinTaxBps int64
	// VATPayer: the client is a VAT payer at the end of the period (the status is known and positive).
	VATPayer bool
	// VATExcludedKopecks is the VAT taken out of the income of the period by the postings of the output VAT.
	VATExcludedKopecks int64
	// ProfileChanged: the terms of the profile changed inside the period; the tax is calculated by the terms of its end (the tax period is the year).
	ProfileChanged bool
	// ReviewKopecks is the sum of payments without a category («Требует проверки»), GoodsKopecks and DuesKopecks the sums of the
	// categories CategoryGoods and CategoryDues in the period.
	ReviewKopecks, GoodsKopecks, DuesKopecks int64
	// UndecidedKopecks is the sum of the payments of the client's categories flagged «ask» (not deductible until confirmed).
	UndecidedKopecks int64
	// OtherMovements, OwnerPayouts: the period has money movements that are not expenses.
	OtherMovements, OwnerPayouts bool
}

// questionTemplates holds the texts; digits appear only as placeholders {…} (guard test).
var questionTemplates = map[string]string{
	QRateBasis:       "Ставка {rate} и минимальный налог {min_rate} взяты из профиля клиента, региональная ставка не проверялась.",
	QReviewPayments:  "Платежи без категории на {amount} не приняты в расходы.",
	QUndecided:       "Платежи категорий, принятие которых в расходы не решено, на {amount} в расходы не приняты: подтвердите у бухгалтера.",
	QGoodsPurchase:   "Закупка товара принята в расходы целиком; по правилам УСН товары принимаются, когда проданы, поэтому при товаре на остатке расходы могут быть завышены.",
	QTaxesAndDues:    "«Налоги и взносы» в учёте идут единым платежом: доля страховых взносов, НДФЛ и самого налога УСН не разделена, расходы могут быть завышены.",
	QOtherMovements:  "{what} в расходы не приняты.",
	QPreviousLosses:  "Убытки прошлых лет и перенос убытка не учтены.",
	QAdvances:        "Авансы по УСН в учёте не выделены: аванс за квартал считается как разница налога нарастающим итогом, при условии что прежние авансы уплачены.",
	QNothingToVerify: "Допущений для проверки не выявлено.",
	QRateBasisIncome: "Ставка {rate} взята из профиля клиента: региональная ставка и срок её действия не проверялись.",
	QContributions:   "Уменьшение налога на уплаченные страховые взносы не учтено: в учёте взносы не отделены от других налогов.",
	QVATIncluded:     "Суммы взяты из учёта вместе с НДС, а налоговая база УСН у плательщика НДС считается без него: оценка может быть завышена.",
	QVATExcluded:     "НДС исключён из дохода на {amount} по проводкам исходящего НДС; входящий НДС остаётся внутри стоимости закупок и расходов и к вычету здесь не принимается.",
	QProfileChanged:  "В периоде менялись условия профиля (ставка, минимальный налог или НДС): налоговый период это год, налог считается по условиям на конец периода со всей накопленной базы, авансы прошлых кварталов по новой ставке не пересчитываются, а засчитываются; статус НДС меняется с даты.",
}

// QuestionTemplates returns a copy of the templates (for the registry guard test and the documents).
func QuestionTemplates() map[string]string {
	out := make(map[string]string, len(questionTemplates))
	for k, v := range questionTemplates {
		out[k] = v
	}
	return out
}

func fill(id string, pairs ...string) string {
	t := questionTemplates[id]
	for i := 0; i+1 < len(pairs); i += 2 {
		t = strings.ReplaceAll(t, "{"+pairs[i]+"}", pairs[i+1])
	}
	return t
}

// Questions builds the list from the facts: a line appears only when the data of the period gives a reason for it. The lines about
// earlier losses and advances hold for every client of this regime and are always there, so the empty-list line is for the helper
// only (it is never reached by the product path, the test checks the helper directly).
func Questions(f QuestionFacts) []Question {
	var out []Question
	add := func(id, text, importance string, amount int64) {
		out = append(out, Question{ID: id, Text: text, Importance: importance, Amount: amount, Order: len(out)})
	}
	if f.Regime == models.TaxRegimeUSNIncome {
		// «Доходы»: расходы налог не уменьшают, поэтому строк про расходы, платежи без категории и убытки нет.
		add(QRateBasisIncome, fill(QRateBasisIncome, "rate", format.Rate(int(f.RateBps))), ImportanceInfo, 0)
		add(QContributions, fill(QContributions), ImportanceInfo, 0)
		vatQuestion(add, f)
		if f.ProfileChanged {
			add(QProfileChanged, fill(QProfileChanged), ImportanceInfo, 0)
		}
		add(QAdvances, fill(QAdvances), ImportanceInfo, 0)
		return out
	}
	add(QRateBasis, fill(QRateBasis, "rate", format.Rate(int(f.RateBps)), "min_rate", format.Rate(int(f.MinTaxBps))), ImportanceInfo, 0)
	if f.ReviewKopecks > 0 {
		add(QReviewPayments, fill(QReviewPayments, "amount", format.Rubles(f.ReviewKopecks)), ImportanceAttention, f.ReviewKopecks)
	}
	if f.UndecidedKopecks > 0 {
		add(QUndecided, fill(QUndecided, "amount", format.Rubles(f.UndecidedKopecks)), ImportanceAttention, f.UndecidedKopecks)
	}
	if f.GoodsKopecks > 0 {
		add(QGoodsPurchase, fill(QGoodsPurchase), ImportanceInfo, f.GoodsKopecks)
	}
	if f.DuesKopecks > 0 {
		add(QTaxesAndDues, fill(QTaxesAndDues), ImportanceInfo, f.DuesKopecks)
	}
	switch {
	case f.OtherMovements && f.OwnerPayouts:
		add(QOtherMovements, fill(QOtherMovements, "what", otherMovementsWhat+" и выплаты собственнику"), ImportanceInfo, 0)
	case f.OtherMovements:
		add(QOtherMovements, fill(QOtherMovements, "what", otherMovementsWhat), ImportanceInfo, 0)
	case f.OwnerPayouts:
		add(QOtherMovements, fill(QOtherMovements, "what", "Выплаты собственнику"), ImportanceInfo, 0)
	}
	vatQuestion(add, f)
	if f.ProfileChanged {
		add(QProfileChanged, fill(QProfileChanged), ImportanceInfo, 0)
	}
	add(QPreviousLosses, fill(QPreviousLosses), ImportanceInfo, 0)
	add(QAdvances, fill(QAdvances), ImportanceInfo, 0)
	return out
}

// vatQuestion adds the VAT line: the exclusion that was made when the postings gave VAT, the warning when the client is a payer and
// the data has no VAT to take out.
func vatQuestion(add func(id, text, importance string, amount int64), f QuestionFacts) {
	switch {
	case f.VATExcludedKopecks > 0:
		add(QVATExcluded, fill(QVATExcluded, "amount", format.Rubles(f.VATExcludedKopecks)), ImportanceInfo, f.VATExcludedKopecks)
	case f.VATPayer:
		add(QVATIncluded, fill(QVATIncluded), ImportanceInfo, 0)
	}
}

// NoQuestions is the line for an empty list (see Questions).
func NoQuestions() []Question {
	return []Question{{ID: QNothingToVerify, Text: fill(QNothingToVerify), Importance: ImportanceInfo}}
}

// otherMovementsWhat names the movements by the loader's description: they are in the data as one sum, not split into loans,
// contributions and fixed assets.
const otherMovementsWhat = "Прочие движения денег (займы, взносы собственника, основные средства)"

// QuestionsOrNone is the list for the screen: the helper line when the list is empty.
func QuestionsOrNone(f QuestionFacts) []Question {
	if q := Questions(f); len(q) > 0 {
		return q
	}
	return NoQuestions()
}

// QuestionFacts reads the facts of the calculation c (one period of the year) from the book: the sums of the categories of the
// period and the movements that are not expenses between 1 January and the end of the period (not later than the data date).
func (b Book) QuestionFacts(c Calc) QuestionFacts {
	f := QuestionFacts{Regime: c.Regime, RateBps: c.RateBps, MinTaxBps: c.MinTaxBps, VATPayer: c.VATPayer, VATExcludedKopecks: c.VATExcluded, ProfileChanged: c.Segments > 1}
	if c.Segments == 0 {
		f.RateBps, f.MinTaxBps = b.Profile.RateBps, b.Profile.MinTaxBps
	}
	undecided := map[string]bool{}
	for _, u := range b.Undecided {
		undecided[u] = true
	}
	for _, l := range append(append([]Line{}, c.Included...), c.Excluded...) {
		if undecided[l.Category] {
			f.UndecidedKopecks += l.Amount
		}
		switch l.Category {
		case ReviewCategory:
			f.ReviewKopecks += l.Amount
		case CategoryGoods:
			f.GoodsKopecks += l.Amount
		case CategoryDues:
			f.DuesKopecks += l.Amount
		case CategoryFixedAssets:
			f.OtherMovements = true
		}
	}
	last := c.To
	if b.AsOf.Before(last) {
		last = b.AsOf
	}
	for _, m := range b.Movements {
		if m.Amount == 0 || m.Month.Before(c.From) || m.Month.After(last) {
			continue
		}
		switch m.Kind {
		case MovementOther:
			f.OtherMovements = true
		case MovementOwnerPayout:
			f.OwnerPayouts = true
		}
	}
	return f
}
