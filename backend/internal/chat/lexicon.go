package chat

// Лексемы роутера. Слова нормализованы: нижний регистр, «ё» как «е». Корень (roots) совпадает с началом слова и от пяти знаков
// прощает одну опечатку; точное слово (words) только целиком. Для коротких или похожих на чужие слов (долг, срок, форма
// «увеличить» против «увеличились») выбран точный список или короткий корень без опечаток: ложное срабатывание хуже промаха,
// потому что промах даёт «не понял» с вариантами, а ложное — чужой ответ.
const (
	// служебные слова
	lKto    lexName = "kto"
	lKomu   lexName = "komu"
	lMne    lexName = "mne" // мне, нам: нам должны
	lMy     lexName = "my"  // я, мы, наш, у нас: должны мы
	lSkolko lexName = "skolko"
	lChto   lexName = "chto"
	lKak    lexName = "kak"
	lKakoj  lexName = "kakoj"
	lA      lexName = "a"
	lEsli   lexName = "esli"
	lBy     lexName = "by"
	lLi     lexName = "li"
	lNe     lexName = "ne"
	lNa     lexName = "na"
	lKuda   lexName = "kuda"
	lCherez lexName = "cherez"
	lPod    lexName = "pod"
	lBudet  lexName = "budet"
	lVsego  lexName = "vsego"
	lBolshe lexName = "bolshe"

	// время
	lNedelya   lexName = "nedelya"
	lMesyac    lexName = "mesyac"
	lGod       lexName = "god"
	lKvartal   lexName = "kvartal"
	lDen       lexName = "den"
	lEtot      lexName = "etot"
	lProshl    lexName = "proshl"
	lSledu     lexName = "sledu"
	lBudushch  lexName = "budushch"
	lCompare   lexName = "compare"
	lKonec     lexName = "konec"
	lVchera    lexName = "vchera"
	lSegodnya  lexName = "segodnya"
	lPoslednie lexName = "poslednie"

	// деньги и долги
	lMoney     lexName = "money"
	lSchet     lexName = "schet"
	lRunway    lexName = "runway"
	lChange    lexName = "change"
	lExpense   lexName = "expense"
	lIncome    lexName = "income"
	lProfit    lexName = "profit"
	lFinans    lexName = "finans"
	lResult    lexName = "result"
	lDebt      lexName = "debt"
	lDolzhnik  lexName = "dolzhnik"
	lDebitor   lexName = "debitor"
	lKreditor  lexName = "kreditor"
	lClient    lexName = "client"
	lSupplier  lexName = "supplier"
	lOverdue   lexName = "overdue"
	lPay       lexName = "pay"
	lPlatezh   lexName = "platezh"
	lDeadline  lexName = "deadline"
	lUhod      lexName = "uhod"
	lStatya    lexName = "statya"
	lStruktura lexName = "struktura"
	lBig       lexName = "big"

	// обзор
	lDela     lexName = "dela"
	lOverWord lexName = "overword"
	lGlavnoe  lexName = "glavnoe"
	lProshel  lexName = "proshel" // «как прошёл (период)», «как отработали», «как сложился»
	lItogi    lexName = "itogi"
	lAnalysis lexName = "analysis" // график, анализ, сравнение, изъятия из кассы: вопросы, на которые лучше отвечает модель, чем словарь (изъятия: «в кассе» словарь прочёл бы как остаток)
	lNovoe    lexName = "novoe"
	lObratit  lexName = "obratit"
	lVnimanie lexName = "vnimanie"

	// отказы
	lAdvice  lexName = "advice"
	lDelat   lexName = "delat"
	lBytj    lexName = "bytj"
	lStoit   lexName = "stoit"
	lNado    lexName = "nado"
	lImprove lexName = "improve"
	lLuchshe lexName = "luchshe"
	lPredpr  lexName = "predpr"
	lLoan    lexName = "loan"
	lProcent lexName = "procent"
	lHypo    lexName = "hypo"
	lPrognoz lexName = "prognoz"
)

// Месяцы: январь — lMonth[0].
const (
	lM01 lexName = "m01"
	lM02 lexName = "m02"
	lM03 lexName = "m03"
	lM04 lexName = "m04"
	lM05 lexName = "m05"
	lM06 lexName = "m06"
	lM07 lexName = "m07"
	lM08 lexName = "m08"
	lM09 lexName = "m09"
	lM10 lexName = "m10"
	lM11 lexName = "m11"
	lM12 lexName = "m12"
)

var lMonth = [12]lexName{lM01, lM02, lM03, lM04, lM05, lM06, lM07, lM08, lM09, lM10, lM11, lM12}

var lexicon = map[lexName]lexeme{
	lKto:    words("кто", "кого"),
	lKomu:   words("кому"),
	lMne:    words("мне", "нам", "мной", "нами"),
	lMy:     words("я", "мы", "мои", "мой", "моя", "мое", "моих", "нас", "наш", "наши", "наша", "нашей", "нашего", "нашим", "нашу", "наших"),
	lSkolko: roots("сколько").and("скока", "скок", "скольк"),
	lChto:   words("что", "чо", "шо", "че"),
	lKak:    words("как"),
	lKakoj:  words("какой", "какая", "какие", "какое", "каких", "каков", "какова", "каковы"),
	lA:      words("а"),
	lEsli:   words("если", "ежели", "коли"),
	lBy:     words("бы", "б"),
	lLi:     words("ли", "ль"),
	lNe:     words("не"),
	lNa:     words("на"),
	lKuda:   words("куда"),
	lCherez: words("через", "чрез"),
	lPod:    words("под"),
	lBudet:  words("будет", "будут", "станет", "станут"),
	lVsego:  words("всего", "всех"),
	lBolshe: words("больше", "более"),

	lNedelya:   roots("недел"),
	lMesyac:    roots("месяц").and("мес"),
	lGod:       words("год", "года", "году", "годе", "годы"),
	lKvartal:   roots("квартал", "полугод").and("полгода"),
	lDen:       words("день", "дня", "дней", "дни", "дню"),
	lEtot:      words("этом", "этот", "этого", "этим", "эту", "этой", "этих").rts("текущ", "нынешн"),
	lProshl:    roots("прошл", "минувш", "предыдущ"),
	lSledu:     roots("следующ"),
	lBudushch:  words("будущем", "будущее", "будущего", "будущий", "будущую", "будущие", "будущим"),
	lKonec:     words("конца", "концу", "конец", "концом"),
	lVchera:    words("вчера", "позавчера"),
	lSegodnya:  words("сегодня").rts("сегодняшн"),
	lPoslednie: roots("последн"),
	lCompare:   roots("сравнен").and("против", "относительно"),

	lMoney: roots("остат", "баланс", "деньг", "денег", "касс", "средств", "наличн", "расчетн", "рубл", "бабк", "бабл", "кэш").and("нал", "налик", "налички"),
	lSchet: roots("счет"),
	lRunway: roots("хватит", "хватает", "хватило", "запас", "продержим", "протян", "дотян", "прожив", "закончат", "кончат", "разрыв").
		and("runway", "кончатся", "кончаться"),
	lChange: roots("изменил", "изменен", "вырос", "подрос", "упал", "упад", "снизил", "снижен", "сократил", "сокращен", "увеличил",
		"увеличен", "динамик", "падени", "падает", "сравнен", "просел", "просед", "прирост", "уменьшил", "уменьшен",
		"подорожал", "подешевел", "поменял", "меняет", "раздул", "растут", "растет", "выраст").
		and("рост", "роста", "росте", "стало", "стали", "стал", "меньше", "больше"),
	lExpense: roots("расход", "потрат", "затрат", "издерж", "трат"),
	lIncome:  roots("доход", "выруч", "поступ", "продаж", "продал", "оборот", "приход"),
	lProfit:  roots("прибыл", "заработ", "убыт", "рентабельн", "финрез", "марж").and("плюс", "плюсе", "минус", "минусе"),
	lFinans:  roots("финансов"),
	lResult:  roots("результат"),
	lDebt: words("долг", "долга", "долги", "долгу", "долгом", "долгов", "долгах", "долгам", "долгами").
		rts("задолж", "должн").except("должник"),
	lDolzhnik: roots("должник"),
	lDebitor:  roots("дебитор"),
	lKreditor: roots("кредитор"),
	lClient:   roots("клиент", "покупател", "заказчик", "контрагент"),
	lSupplier: roots("поставщик", "подрядчик", "арендодат", "исполнител"),
	lOverdue:  roots("просроч", "задерж", "затягив", "затяну", "опозд", "запаздыв"),
	lPay:      roots("платит", "платят", "платил", "оплат", "заплат", "расплат", "вернул", "перечисл", "рассчита", "погасил"),
	lPlatezh:  roots("платеж", "платежк"),
	lDeadline: roots("срок", "налог", "отчетн", "декларац", "дедлайн", "ндфл", "взнос", "календар").
		and("ндс", "усн", "сдать", "сдавать", "сдача", "сдачи", "сдачу", "енвд"),
	lUhod:      roots("уход", "девают", "деваетс", "деваютс", "утека", "улета", "пропада").and("ушли", "ушло", "ушла", "делись", "делась", "делся"),
	lStatya:    words("статья", "статьи", "статей", "статью", "статьям", "статьях"),
	lStruktura: roots("структур"),
	lBig:       roots("крупн", "основн").and("самые", "самый", "самая", "большие", "большой", "главные", "главная", "главный"),

	lDela:     words("дела", "делишки", "делах"),
	lOverWord: roots("обстановк", "ситуац", "сводк", "обзор", "картин", "состоян"),
	lGlavnoe:  words("главное", "главного"),
	// «прошел» (мужской род: месяц и названия месяцев мужского рода). Корень «прошл» (прошлый) прощает опечатку, а «прошел» от него в
	// одной букве; слово, которое узнала эта лексема, опечаткой чужого корня не считается («прошла», «прошло», «прошли» начинаются
	// с «прошл» и остаются «прошлым», поэтому в эту лексему не входят)
	lProshel: roots("прошел", "отработа", "сложил"),
	lItogi:   words("итоги", "итог", "итогам", "итогов", "итогами"),
	// слова вопросов, на которые словарный роутер отвечает слишком грубо (график, разбор причин, сравнение двух месяцев): при
	// включённой модели такой вопрос идёт к ней, а без модели остаётся ответ роутера
	lAnalysis: roots("график", "диаграмм", "нарисуй", "визуализ", "проанализ", "анализ", "почему", "причин", "объясни", "сравни", "разбер", "подробн", "изъят"),
	lNovoe:    words("нового", "новое", "важного", "важное", "интересного", "происходит").rts("происход"),
	lObratit:  roots("обратит"),
	lVnimanie: roots("внимани"),

	lAdvice:  roots("совет", "посоветуй", "порекоменд", "рекоменд"),
	lDelat:   roots("делать"),
	lBytj:    words("быть"),
	lStoit:   words("стоит"),
	lNado:    words("надо", "нужно", "следует", "нужен", "нужна", "нужны"),
	lImprove: words("увеличить", "повысить", "снизить", "уменьшить", "сократить", "сэкономить", "улучшить", "нарастить", "поднять", "оптимизировать", "вырастить", "увеличим", "повысим", "снизим", "сократим", "уменьшим", "заработать"),
	lLuchshe: words("лучше"),
	lPredpr:  roots("предприн"),
	lLoan: roots("кредит", "ипотек", "лизинг", "овердрафт", "микрозайм", "ссуд", "рассрочк", "займ").
		and("заем", "заема", "заему", "заемом").except("кредитор"),
	lProcent: roots("процент"),
	lHypo:    roots("допустим", "предположим", "представим", "положим"),
	lPrognoz: roots("прогноз", "спрогноз", "предсказ", "ожида", "прогнозир"),

	lM01: roots("январ").and("янв"),
	lM02: roots("феврал").and("фев"),
	lM03: roots("март").and("мар"),
	lM04: roots("апрел").and("апр"),
	lM05: words("мая", "мае", "май", "маю", "маем"),
	lM06: roots("июн"),
	lM07: roots("июл"),
	lM08: roots("август").and("авг"),
	lM09: roots("сентябр").and("сен", "сент"),
	lM10: roots("октябр").and("окт"),
	lM11: roots("ноябр").and("ноя"),
	lM12: roots("декабр").and("дек"),
}
