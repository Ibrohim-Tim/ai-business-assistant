package import1c

import "strings"

// Категории расходов пилота: восемь категорий демо-датасета из кода (internal/demodata), «Закупка товара», «Требует проверки» (решение владельца В1) и
// «Профессиональные услуги», «Банк и эквайринг», «Коммунальные услуги» (решение владельца В2 этапа 2б; электроэнергия и вывоз ТКО больше не «Аренда»).
const (
	CatRent      = "Аренда"
	CatSalary    = "Зарплата"
	CatMaterials = "Материалы"
	CatAds       = "Реклама"
	CatTransport = "Транспорт и логистика"
	CatTaxes     = "Налоги и взносы"
	CatSoftware  = "Связь и ПО"
	CatOther     = "Прочее"
	CatGoods     = "Закупка товара"
	CatCheck     = "Требует проверки"

	CatProfessional = "Профессиональные услуги"
	CatBank         = "Банк и эквайринг"
	CatUtilities    = "Коммунальные услуги"
)

// ExpenseCategories — допустимые категории расходов (порядок для отчёта).
var ExpenseCategories = []string{CatRent, CatUtilities, CatSalary, CatMaterials, CatAds, CatTransport, CatTaxes, CatSoftware, CatProfessional, CatBank, CatOther, CatGoods, CatCheck}

// Категории доходов: виды деятельности из счёта 90 и «Прочее».
const (
	IncRetail = "Розничная торговля"
	IncRent   = "Аренда"
	IncOther  = "Прочее"
)

// Классы, которые не доходы и не расходы (решения В3 и В5): выводятся в отчёте отдельными строками.
const (
	ExLoanIn   = "займы: получено"
	ExLoanOut  = "займы: основной долг возвращён"
	ExOwnerIn  = "взносы собственника"
	ExOwnerOut = "выплаты собственнику"
	ExCapex    = "основные средства (01, 08): покупка"
	ExInvest   = "финансовые вложения (58)"
	ExOpening  = "ввод остатков (000)"
	// ExCardTransit — деньги по картам в пути: пришли на счёт 57, доходом станут при поступлении на расчётный счёт; в базу идёт отдельным видом движения.
	ExCardTransit = "карты: деньги в пути"
)

// articleRule — подстрока названия статьи (нормализованная: без пробелов, регистра, ё как е) и категория.
type articleRule struct {
	sub string
	cat string
}

// ArticleRules — сопоставление статей затрат категориям; порядок важен (первое совпадение). Подстроки общие слова, не названия клиента.
var ArticleRules = []articleRule{
	{"оплататруда", CatSalary}, {"больнич", CatSalary}, {"заработн", CatSalary}, {"отпуск", CatSalary}, {"зарплат", CatSalary},
	{"взнос", CatTaxes}, {"налог", CatTaxes}, {"страхов", CatTaxes},
	{"аренд", CatRent}, {"электро", CatUtilities}, {"вывоз", CatUtilities}, {"водоснаб", CatUtilities}, {"водоотвед", CatUtilities}, {"отоплен", CatUtilities}, {"коммунал", CatUtilities},
	{"реклам", CatAds},
	{"транспорт", CatTransport}, {"доставк", CatTransport}, {"перевозк", CatTransport},
	{"интернет", CatSoftware}, {"програм", CatSoftware}, {"1с", CatSoftware}, {"офд", CatSoftware}, {"информацион", CatSoftware}, {"связь", CatSoftware},
	{"kaspersky", CatSoftware}, {"антивирус", CatSoftware}, {"лицензи", CatSoftware},
	{"бухуч", CatProfessional}, {"бухгалтер", CatProfessional}, {"юридич", CatProfessional}, {"юрист", CatProfessional}, {"консульт", CatProfessional},
	{"аудит", CatProfessional}, {"нотариал", CatProfessional},
	{"банк", CatBank}, {"эквайр", CatBank},
	{"материал", CatMaterials}, {"хозяйств", CatMaterials}, {"инвентар", CatMaterials}, {"канцел", CatMaterials}, {"упаков", CatMaterials},
	{"охран", CatOther}, {"обучен", CatOther}, {"вакан", CatOther}, {"монтаж", CatOther}, {"специальнойоценки", CatOther}, {"командиров", CatOther},
	{"прочие", CatOther}, {"проценты", CatOther}, {"штраф", CatOther}, {"пени", CatOther},
}

// GenericArticles — общие статьи без собственной сути: категорию определяет основание платежа (решение В1). Нормализованные имена.
var GenericArticles = map[string]bool{NormName("Розничная торговля"): true}

// CategoryByText возвращает категорию по тексту (название статьи или договора) или "" если ни одно правило не совпало.
func CategoryByText(text string) string {
	n := NormName(text)
	if n == "" {
		return ""
	}
	for _, r := range ArticleRules {
		if strings.Contains(n, r.sub) {
			return r.cat
		}
	}
	return ""
}

// IncomeCategory — категория дохода по виду деятельности из субконто счёта 90.
func IncomeCategory(activity string) string {
	n := NormName(activity)
	switch {
	case strings.Contains(n, "аренд"):
		return IncRent
	case strings.Contains(n, "розн"):
		return IncRetail
	}
	return IncOther
}
