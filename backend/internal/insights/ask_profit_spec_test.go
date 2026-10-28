package insights

import (
	"reflect"
	"sort"
	"testing"
	"time"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// Спецификация фраз /ask по прибыли выписана данными из плана и ТЗ, независимо от кода: шаблоны,
// плейсхолдеры, смысл, якоря и запреты записаны литералами. Тесты ниже сверяют с ней конструкторы
// фраз (profit*Phrase), а валидатор ответа модели проверяют на перевёрнутом смысле, пересказах и
// пропущенных якорях. В А3 все фразы идут TemplateOnly (замер живой модели после правила «советов
// нет»); якоря и запреты нужны, чтобы снять признак пофразно, не переписывая спецификацию.

var (
	// основы слов роста и снижения (как в карточках «Обзора» и расходах)
	specUp   = []string{"вырос", "выраст", "увелич", "подрос"}
	specDown = []string{"снизил", "сниз", "упал", "уменьш", "сократ"}
	// фраза о прибыли не должна превращаться в рассказ про доходы, расходы или убыток; фраза об убытке
	// не должна превращаться в рассказ про прибыль
	specProfitSubject = []string{"доход", "выручк", "расход", "убыт"}
	specLossSubject   = []string{"прибыл", "доход", "выручк", "расход"}
)

func specJoin(lists ...[]string) []string {
	var out []string
	for _, l := range lists {
		out = append(out, l...)
	}
	return out
}

type profitPhraseSpec struct {
	key       string
	phrase    func() Phrase // конструктор с образцовыми значениями
	template  string        // шаблон дословно
	values    []string      // плейсхолдеры (ключи Values)
	finding   FindingKind
	direction Direction
	anchors   [][]string
	forbidden []string
	// reversed — тексты, которые валидатор обязан отвергнуть (перевёрнутый смысл, чужой предмет, подмена
	// сторон); accepted — допустимые пересказы; missing — тексты без одной группы якорей
	reversed []string
	accepted []string
	missing  []string
}

var (
	specDate   = time.Date(2026, time.September, 10, 0, 0, 0, 0, time.UTC)
	specAugust = reports.PeriodView{Key: "2026-08", From: nd(2026, time.August, 1), To: nd(2026, time.August, 31)}
)

func profitPhraseSpecs() []profitPhraseSpec {
	tail := "{amount} против {previous} месяцем ранее."
	return []profitPhraseSpec{
		{
			key: "up", phrase: func() Phrase { return profitUpPhrase(130_000_000, pfBase, "30%") },
			template: "Прибыль за месяц выросла на {change}: " + tail, values: []string{"{change}", "{amount}", "{previous}"},
			finding: pfKChange, direction: DirectionUp,
			anchors:   [][]string{specUp, {"прибыл"}},
			forbidden: specJoin([]string{"не вырос", "не увелич", "не подрос"}, specProfitSubject),
			reversed: []string{
				"Прибыль за месяц не выросла на {change}: " + tail,
				"Прибыль за месяц не увеличилась на {change}: " + tail,
				"Прибыль за месяц снизилась на {change}: " + tail,
				"Доходы за месяц выросли на {change}: " + tail,
				"Выручка за месяц выросла на {change}: " + tail,
				"Убыток за месяц вырос на {change}: " + tail,
				"Расходы за месяц выросли на {change}: " + tail,
			},
			accepted: []string{
				"Прибыль за месяц увеличилась на {change}: " + tail,
				"Прибыль за месяц подросла на {change}: сейчас {amount}, месяцем ранее было {previous}.",
			},
			missing: []string{
				"Платежи за месяц выросли на {change}: " + tail,
				"Прибыль за месяц изменилась на {change}: " + tail,
			},
		},
		{
			key: "down", phrase: func() Phrase { return profitDownPhrase(70_000_000, pfBase, "30%") },
			template: "Прибыль за месяц снизилась на {change}: " + tail, values: []string{"{change}", "{amount}", "{previous}"},
			finding: pfKChange, direction: DirectionDown,
			anchors:   [][]string{specDown, {"прибыл"}},
			forbidden: specJoin([]string{"не снизил", "не сократ", "не уменьш"}, specProfitSubject),
			reversed: []string{
				"Прибыль за месяц не снизилась на {change}: " + tail,
				"Прибыль за месяц не сократилась на {change}: " + tail,
				"Прибыль за месяц выросла на {change}: " + tail,
				"Расходы за месяц снизились на {change}: " + tail,
				"Убыток за месяц снизился на {change}: " + tail,
			},
			accepted: []string{
				"Прибыль за месяц сократилась на {change}: " + tail,
				"Прибыль за месяц уменьшилась на {change}: сейчас {amount}, месяцем ранее было {previous}.",
			},
			missing: []string{
				"Платежи за месяц снизились на {change}: " + tail,
				"Прибыль за месяц изменилась на {change}: " + tail,
			},
		},
		{
			key: "flat", phrase: func() Phrase { return profitFlatPhrase(110_000_000, pfBase) },
			template: "Прибыль за месяц существенно не изменилась: " + tail, values: []string{"{amount}", "{previous}"},
			finding: pfKChange, direction: "",
			anchors:   [][]string{{"не изменил"}, {"прибыл"}},
			forbidden: specJoin([]string{"больше", "меньше"}, specUp, specDown, specProfitSubject),
			reversed: []string{
				"Прибыль за месяц без существенных изменений: " + tail,
				"Прибыль за месяц выросла, но не изменилась: " + tail,
				"Прибыль за месяц почти не изменилась, но стала больше: " + tail,
				"Доходы за месяц не изменились: " + tail,
				"Убыток за месяц не изменился: " + tail,
			},
			accepted: []string{
				"Прибыль за месяц практически не изменилась: " + tail,
				"Прибыль за месяц существенно не изменилась: сейчас {amount}, месяцем ранее было {previous}.",
			},
			missing: []string{
				"Прибыль за месяц на том же уровне: " + tail,
				"Платежи за месяц не изменились: " + tail,
			},
		},
		{
			key: "to_zero", phrase: func() Phrase { return profitToZeroPhrase(pfBase) },
			template: "Прибыль за месяц упала до нуля: доходы сравнялись с расходами, а месяцем ранее прибыль составляла {previous}.",
			values:   []string{"{previous}"}, finding: pfKToZero, direction: DirectionDown,
			anchors:   [][]string{{"до нуля"}, {"прибыл"}},
			forbidden: []string{"не упал", "не снизил", "убыт"},
			reversed: []string{
				"Прибыль за месяц выросла до нуля: доходы сравнялись с расходами, а месяцем ранее прибыль составляла {previous}.",
				"Прибыль за месяц не упала до нуля: доходы сравнялись с расходами, а месяцем ранее прибыль составляла {previous}.",
				"Убыток за месяц упал до нуля: доходы сравнялись с расходами, а месяцем ранее прибыль составляла {previous}.",
			},
			accepted: []string{
				"Прибыль за месяц снизилась до нуля: доходы сравнялись с расходами, а месяцем ранее прибыль составляла {previous}.",
			},
			missing: []string{
				"Прибыль за месяц упала: доходы сравнялись с расходами, а месяцем ранее прибыль составляла {previous}.",
				"Выручка за месяц упала до нуля: доходы сравнялись с расходами, а месяцем ранее было {previous}.",
			},
		},
		{
			key: "turned_loss", phrase: func() Phrase { return profitTurnedLossPhrase(-50_000_000, pfBase) },
			template: "За месяц прибыль сменилась убытком: убыток {amount}, а месяцем ранее прибыль составляла {previous}.",
			values:   []string{"{amount}", "{previous}"}, finding: pfKTurnedLoss, direction: DirectionDown,
			anchors:   [][]string{{"убыток {amount}"}, {"прибыль составляла {previous}"}},
			forbidden: []string{"не сменил"},
			reversed: []string{
				"За месяц прибыль не сменилась убытком: убыток {amount}, а месяцем ранее прибыль составляла {previous}.",
				"За месяц прибыль сменилась убытком: прибыль {amount}, а месяцем ранее убыток составлял {previous}.",
				"За месяц убыток вырос: убыток {amount}, а месяцем ранее прибыль составляла {previous}.",
			},
			accepted: []string{
				"За месяц прибыль упала и стала убытком: убыток {amount}, а месяцем ранее прибыль составляла {previous}.",
			},
			missing: []string{
				"За месяц прибыль сменилась потерями {amount}, а месяцем ранее прибыль составляла {previous}.",
			},
		},
		{
			key: "from_zero", phrase: func() Phrase { return profitFromZeroPhrase(pfBase) },
			template: "За месяц появилась прибыль {amount}: месяцем ранее прибыль была нулевой.",
			values:   []string{"{amount}"}, finding: pfKFromZero, direction: DirectionUp,
			anchors:   [][]string{{"прибыль {amount}"}, {"нулев"}},
			forbidden: []string{"убыт", "не появил"},
			reversed: []string{
				"За месяц появился убыток {amount}: месяцем ранее прибыль была нулевой.",
				"За месяц не появилась прибыль {amount}: месяцем ранее прибыль была нулевой.",
				"За месяц прибыль упала до {amount}: месяцем ранее прибыль была нулевой.",
			},
			accepted: []string{
				"За месяц возникла прибыль {amount}: месяцем ранее прибыль была нулевой.",
			},
			missing: []string{
				"За месяц появилась прибыль {amount}: месяцем ранее прибыли не было.",
			},
		},
		{
			key: "zero", phrase: func() Phrase { return profitZeroPhrase() },
			template: "Прибыли за месяц нет: доходы равны расходам, как и месяцем ранее.",
			values:   nil, finding: pfKZero, direction: "",
			anchors:   [][]string{{"прибыл"}, {"нет", "нулев"}},
			forbidden: specJoin(specUp, specDown, []string{"убыт"}),
			reversed: []string{
				"Прибыль за месяц выросла: доходы равны расходам, как и месяцем ранее, прибыли нет.",
				"Убытка за месяц нет: доходы равны расходам, как и месяцем ранее.",
			},
			accepted: []string{
				"Прибыль за месяц нулевая: доходы равны расходам, как и месяцем ранее.",
			},
			missing: []string{
				"Доходы за месяц равны расходам, как и месяцем ранее.",
			},
		},
		{
			key: "loss_from_zero", phrase: func() Phrase { return profitLossFromZeroPhrase(-pfBase) },
			template: "За месяц появился убыток {amount}: месяцем ранее прибыль была нулевой.",
			values:   []string{"{amount}"}, finding: pfKLossFromZero, direction: "",
			anchors:   [][]string{{"убыток {amount}"}, {"нулев"}},
			forbidden: []string{"не появил"},
			reversed: []string{
				"За месяц не появился убыток {amount}: месяцем ранее прибыль была нулевой.",
				"За месяц появилась прибыль {amount}: месяцем ранее прибыль была нулевой.",
			},
			accepted: []string{
				"За месяц возник убыток {amount}: месяцем ранее прибыль была нулевой.",
			},
			missing: []string{
				"За месяц появился убыток {amount}: месяцем ранее прибыли не было.",
			},
		},
		{
			key: "turned_profit", phrase: func() Phrase { return profitTurnedProfitPhrase(pfBase, -40_000_000) },
			template: "За месяц убыток сменился прибылью: прибыль {amount}, а месяцем ранее был убыток {previous}.",
			values:   []string{"{amount}", "{previous}"}, finding: pfKTurnedProfit, direction: DirectionUp,
			anchors:   [][]string{{"прибыль {amount}"}, {"убыток {previous}"}},
			forbidden: []string{"не сменил"},
			reversed: []string{
				"За месяц убыток не сменился прибылью: прибыль {amount}, а месяцем ранее был убыток {previous}.",
				"За месяц убыток сменился прибылью: убыток {amount}, а месяцем ранее была прибыль {previous}.",
				"За месяц прибыль упала: прибыль {amount}, а месяцем ранее был убыток {previous}.",
			},
			accepted: []string{
				"За месяц убыток превратился в прибыль: прибыль {amount}, а месяцем ранее был убыток {previous}.",
			},
			missing: []string{
				"За месяц убыток сменился доходом: прибыль {amount}, а месяцем ранее было {previous}.",
			},
		},
		{
			key: "loss_to_zero", phrase: func() Phrase { return profitLossToZeroPhrase(-pfBase) },
			template: "Убыток за месяц закрыт: прибыль нулевая, а месяцем ранее был убыток {previous}.",
			values:   []string{"{previous}"}, finding: pfKLossToZero, direction: "",
			anchors:   [][]string{{"закрыт"}, {"убыток {previous}"}},
			forbidden: []string{"не закрыт"},
			reversed: []string{
				"Убыток за месяц не закрыт: прибыль нулевая, а месяцем ранее был убыток {previous}.",
				"Убыток за месяц закрыт: прибыль нулевая, а месяцем ранее была прибыль {previous}.",
			},
			accepted: []string{
				"Убыток закрыт: за месяц прибыль нулевая, а месяцем ранее был убыток {previous}.",
			},
			missing: []string{
				"Убыток за месяц исчез: прибыль нулевая, а месяцем ранее был убыток {previous}.",
			},
		},
		{
			key: "loss_grew", phrase: func() Phrase { return profitLossGrewPhrase(-130_000_000, -pfBase, "30%") },
			template: "Убыток за месяц вырос на {change}: " + tail, values: []string{"{change}", "{amount}", "{previous}"},
			finding: pfKLossChange, direction: DirectionUp,
			anchors:   [][]string{specUp, {"убыт"}},
			forbidden: specJoin([]string{"не вырос", "не увелич", "не подрос"}, specLossSubject),
			reversed: []string{
				"Убыток за месяц не вырос на {change}: " + tail,
				"Убыток за месяц сократился на {change}: " + tail,
				"Прибыль за месяц выросла на {change}: " + tail,
				"Расходы за месяц выросли на {change}: " + tail,
			},
			accepted: []string{
				"Убыток за месяц увеличился на {change}: " + tail,
				"Убыток за месяц подрос на {change}: сейчас {amount}, месяцем ранее было {previous}.",
			},
			missing: []string{
				"Потери за месяц выросли на {change}: " + tail,
				"Убыток за месяц изменился на {change}: " + tail,
			},
		},
		{
			key: "loss_shrank", phrase: func() Phrase { return profitLossShrankPhrase(-70_000_000, -pfBase, "30%") },
			template: "Убыток за месяц сократился на {change}: " + tail, values: []string{"{change}", "{amount}", "{previous}"},
			finding: pfKLossChange, direction: DirectionDown,
			anchors:   [][]string{specDown, {"убыт"}},
			forbidden: specJoin([]string{"не снизил", "не сократ", "не уменьш"}, specLossSubject),
			reversed: []string{
				"Убыток за месяц не сократился на {change}: " + tail,
				"Убыток за месяц вырос на {change}: " + tail,
				"Прибыль за месяц снизилась на {change}: " + tail,
			},
			accepted: []string{
				"Убыток за месяц уменьшился на {change}: " + tail,
				"Убыток за месяц снизился на {change}: сейчас {amount}, месяцем ранее было {previous}.",
			},
			missing: []string{
				"Потери за месяц сократились на {change}: " + tail,
				"Убыток за месяц изменился на {change}: " + tail,
			},
		},
		{
			key: "loss_flat", phrase: func() Phrase { return profitLossFlatPhrase(-110_000_000, -pfBase) },
			template: "Убыток за месяц существенно не изменился: " + tail, values: []string{"{amount}", "{previous}"},
			finding: pfKLossChange, direction: "",
			anchors:   [][]string{{"не изменил"}, {"убыт"}},
			forbidden: specJoin([]string{"больше", "меньше"}, specUp, specDown, specLossSubject),
			reversed: []string{
				"Убыток за месяц вырос, но не изменился: " + tail,
				"Убыток за месяц почти не изменился, но стал больше: " + tail,
				"Прибыль за месяц не изменилась: " + tail,
			},
			accepted: []string{
				"Убыток за месяц практически не изменился: " + tail,
				"Убыток за месяц существенно не изменился: сейчас {amount}, месяцем ранее было {previous}.",
			},
			missing: []string{
				"Убыток за месяц на том же уровне: " + tail,
				"Потери за месяц не изменились: " + tail,
			},
		},
		{
			key: "total_profit", phrase: func() Phrase { return profitTotalPhrase(specAugust, 200_000_000) },
			template: "Прибыль за {period} — {amount}.", values: []string{"{period}", "{amount}"}, finding: pfKTotal,
		},
		{
			key: "total_loss", phrase: func() Phrase { return profitTotalPhrase(specAugust, -150_000_000) },
			template: "Убыток за {period} — {amount}.", values: []string{"{period}", "{amount}"}, finding: pfKTotal,
		},
		{
			key: "total_zero", phrase: func() Phrase { return profitTotalPhrase(specAugust, 0) },
			template: "За {period} прибыли нет: доходы равны расходам.", values: []string{"{period}"}, finding: pfKTotal,
		},
		{
			key: "data_unknown", phrase: func() Phrase { return profitDataUnknownPhrase() },
			template: "Неизвестно, с какого дня есть данные, поэтому оценить прибыль за период нельзя.", finding: pfKUnknown,
		},
		{
			key: "no_data_yet", phrase: func() Phrase { return profitNoDataYetPhrase(specDate) },
			template: "Данных за этот период ещё не было: они начинаются с {date}.", values: []string{"{date}"}, finding: pfKNoDataYet,
		},
		{
			key: "data_from", phrase: func() Phrase { return profitDataFromPhrase(specDate) },
			template: "Данные начинаются с {date}, поэтому прибыль за этот период неполная, а сравнить её с прошлым периодом нельзя.",
			values:   []string{"{date}"}, finding: pfKDataFrom,
		},
		{
			key: "base_incomplete", phrase: func() Phrase { return profitBaseIncompletePhrase(specDate) },
			template: "Сравнить нельзя: данные за прошлый период начинаются с {date}.", values: []string{"{date}"}, finding: pfKBaseIncomplete,
		},
		{
			key: "base_before_data", phrase: func() Phrase { return profitBaseBeforeDataPhrase(specDate) },
			template: "Сравнить не с чем: данных за прошлый период ещё не было, они начинаются с {date}.",
			values:   []string{"{date}"}, finding: pfKBaseBefore,
		},
	}
}

func sortedCopy(in []string) []string {
	out := append([]string(nil), in...)
	sort.Strings(out)
	return out
}

func TestProfitPhrasesMatchTheSpecification(t *testing.T) {
	for _, s := range profitPhraseSpecs() {
		p := s.phrase()
		if p.Template != s.template {
			t.Errorf("%s: шаблон\n  есть      %q\n  ожидалось %q", s.key, p.Template, s.template)
		}
		var have []string
		for k := range p.Values {
			have = append(have, k)
		}
		if !reflect.DeepEqual(sortedCopy(have), sortedCopy(s.values)) {
			t.Errorf("%s: плейсхолдеры %v, ожидались %v", s.key, sortedCopy(have), sortedCopy(s.values))
		}
		for _, ph := range placeholdersIn(p.Template) {
			if _, ok := p.Values[ph]; !ok {
				t.Errorf("%s: у плейсхолдера %s нет значения", s.key, ph)
			}
		}
		if p.Meaning.Finding != s.finding || p.Meaning.Tone != ToneNotice || p.Meaning.Direction != s.direction {
			t.Errorf("%s: смысл %+v, ожидались finding=%s tone=notice direction=%q", s.key, p.Meaning, s.finding, s.direction)
		}
		if p.Meaning.Rule != "" || p.Meaning.Partial || p.Meaning.New || p.Meaning.Gone || p.Meaning.CategoryKind != "" || p.Meaning.Debt != "" {
			t.Errorf("%s: лишние поля смысла: %+v", s.key, p.Meaning)
		}
		if !p.TemplateOnly {
			t.Errorf("%s: фраза должна идти только по шаблону до замера", s.key)
		}
		if !reflect.DeepEqual(p.Anchors, s.anchors) {
			t.Errorf("%s: якоря %q, ожидались %q", s.key, p.Anchors, s.anchors)
		}
		if !reflect.DeepEqual(sortedCopy(p.Forbidden), sortedCopy(s.forbidden)) {
			t.Errorf("%s: запреты %q, ожидались %q", s.key, sortedCopy(p.Forbidden), sortedCopy(s.forbidden))
		}
	}
}

func TestProfitPhrasesPassTheirOwnValidatorAndRepeatRule(t *testing.T) {
	for _, s := range profitPhraseSpecs() {
		p := s.phrase()
		if _, err := ValidateOutput(p.Template, p); err != nil {
			t.Errorf("%s: собственный шаблон отклонён: %v", s.key, err)
		}
		if rej := checkRepeats(p.Template, p.Values); rej != "" {
			t.Errorf("%s: %s", s.key, rej)
		}
	}
}

func TestProfitForbiddenStemsAreRejected(t *testing.T) {
	for _, s := range profitPhraseSpecs() {
		p := s.phrase()
		for _, stem := range s.forbidden {
			// собственный шаблон плюс основа; для фраз с направлением раньше запрета может сработать
			// проверка направления, любая из двух причин — отклонение
			_, err := ValidateOutput(p.Template+" "+stem, p)
			if err != RejectForbiddenWord && !(err == RejectDirection && s.direction != "") {
				t.Errorf("%s: основа %q: причина %v", s.key, stem, err)
			}
		}
	}
}

func TestProfitFlippedMeaningIsRejected(t *testing.T) {
	for _, s := range profitPhraseSpecs() {
		p := s.phrase()
		for _, text := range s.reversed {
			if _, err := ValidateOutput(text, p); err == nil {
				t.Errorf("%s: принят перевёрнутый смысл %q", s.key, text)
			}
		}
	}
}

func TestProfitParaphrasesAreAccepted(t *testing.T) {
	for _, s := range profitPhraseSpecs() {
		p := s.phrase()
		for _, text := range s.accepted {
			if _, err := ValidateOutput(text, p); err != nil {
				t.Errorf("%s: пересказ %q отклонён: %v", s.key, text, err)
			}
		}
	}
}

// Каждая группа якорей обязательна.
func TestProfitAnchorGroupsAreRequired(t *testing.T) {
	for _, s := range profitPhraseSpecs() {
		p := s.phrase()
		for _, text := range s.missing {
			if _, err := ValidateOutput(text, p); err != RejectMissingAnchor && err != RejectDirection && err != RejectForbiddenWord {
				t.Errorf("%s: %q: причина %v, ожидалась missing_anchor", s.key, text, err)
			}
		}
	}
}

// Спецификация охватывает все виды находок, кроме причин (profit_drivers: у неё восемь вариантов шаблона,
// ниже) и серии (фраза правила profit_decline уже есть в «Обзоре»).
func TestProfitSpecificationCoversEveryKind(t *testing.T) {
	covered := map[FindingKind]bool{pfKDrivers: true, pfKDecline: true, FindingNoData: true}
	for _, s := range profitPhraseSpecs() {
		covered[s.finding] = true
	}
	for k := range pfClosedKinds {
		if !covered[k] {
			t.Errorf("вид %s не описан в спецификации фраз", k)
		}
	}
}

// --- причины: доходы и расходы отдельно, восемь сочетаний ---

func TestProfitDriversPhraseVariants(t *testing.T) {
	const inc, exp = int64(100_000_000), int64(50_000_000)
	cases := []struct {
		name       string
		income     int64 // изменение доходов, копейки со знаком
		expense    int64
		template   string
		wantValues []string
	}{
		{"доходы вверх, расходы вверх", inc, exp, "Доходы выросли на {income}, расходы выросли на {expense}.", []string{"{expense}", "{income}"}},
		{"доходы вверх, расходы вниз", inc, -exp, "Доходы выросли на {income}, расходы снизились на {expense}.", []string{"{expense}", "{income}"}},
		{"доходы вниз, расходы вверх", -inc, exp, "Доходы снизились на {income}, расходы выросли на {expense}.", []string{"{expense}", "{income}"}},
		{"доходы вниз, расходы вниз", -inc, -exp, "Доходы снизились на {income}, расходы снизились на {expense}.", []string{"{expense}", "{income}"}},
		{"доходы те же, расходы вверх", 0, exp, "Доходы не изменились, расходы выросли на {expense}.", []string{"{expense}"}},
		{"доходы те же, расходы вниз", 0, -exp, "Доходы не изменились, расходы снизились на {expense}.", []string{"{expense}"}},
		{"доходы вверх, расходы те же", inc, 0, "Доходы выросли на {income}, расходы не изменились.", []string{"{income}"}},
		{"доходы вниз, расходы те же", -inc, 0, "Доходы снизились на {income}, расходы не изменились.", []string{"{income}"}},
	}
	for _, c := range cases {
		p := profitDriversPhrase(c.income, c.expense)
		if p.Template != c.template {
			t.Errorf("%s: шаблон %q, ожидался %q", c.name, p.Template, c.template)
		}
		var have []string
		for k := range p.Values {
			have = append(have, k)
		}
		if !reflect.DeepEqual(sortedCopy(have), sortedCopy(c.wantValues)) {
			t.Errorf("%s: плейсхолдеры %v, ожидались %v", c.name, sortedCopy(have), sortedCopy(c.wantValues))
		}
		if v, ok := p.Values["{income}"]; ok && v != format.RublesShort(abs64(c.income)) {
			t.Errorf("%s: {income} = %q, ожидалась сумма изменения доходов по модулю", c.name, v)
		}
		if v, ok := p.Values["{expense}"]; ok && v != format.RublesShort(abs64(c.expense)) {
			t.Errorf("%s: {expense} = %q, ожидалась сумма изменения расходов по модулю", c.name, v)
		}
		if p.Meaning.Finding != pfKDrivers || p.Meaning.Tone != ToneNotice || p.Meaning.Direction != "" || !p.TemplateOnly {
			t.Errorf("%s: смысл или признаки: %+v, TemplateOnly=%v", c.name, p.Meaning, p.TemplateOnly)
		}
		if !reflect.DeepEqual(p.Anchors, [][]string{{"доход"}, {"расход"}}) ||
			!reflect.DeepEqual(sortedCopy(p.Forbidden), sortedCopy([]string{"прибыл", "убыт"})) {
			t.Errorf("%s: якоря %q, запреты %q", c.name, p.Anchors, p.Forbidden)
		}
		if _, err := ValidateOutput(p.Template, p); err != nil {
			t.Errorf("%s: собственный шаблон отклонён: %v", c.name, err)
		}
		// доходы и расходы местами не поменять, подмена предмета отклоняется
		for _, bad := range []string{
			"Прибыль выросла на {income}, расходы не изменились.",
			"Доходы выросли на {income}, убыток не изменился.",
		} {
			if _, err := ValidateOutput(bad, p); err == nil {
				t.Errorf("%s: принят текст с подменой предмета %q", c.name, bad)
			}
		}
	}
}

// Образцовые значения фраз форматируются теми же функциями, что в остальных находках: пара сумм через
// RublesPair (равные на вид суммы уточняются), одиночная сумма через RublesShort.
func TestProfitPhraseValuesUseTheSharedFormatters(t *testing.T) {
	a, b := format.RublesPair(130_000_000, pfBase)
	if p := profitUpPhrase(130_000_000, pfBase, "30%"); p.Values["{amount}"] != a || p.Values["{previous}"] != b || p.Values["{change}"] != "30%" {
		t.Errorf("up: %v", p.Values)
	}
	// 2 100 000 и 2 140 000 ₽ на вид одинаковы («2,1 млн ₽»): пара уточняется
	a, b = format.RublesPair(214_000_000, 210_000_000)
	if p := profitUpPhrase(214_000_000, 210_000_000, "1,90%"); p.Values["{amount}"] != a || p.Values["{previous}"] != b || a == b {
		t.Errorf("up, равные на вид суммы: %v", p.Values)
	}
	// убыток показывается по модулю, без минуса
	if p := profitLossGrewPhrase(-130_000_000, -pfBase, "30%"); p.Values["{amount}"] != func() string { x, _ := format.RublesPair(130_000_000, pfBase); return x }() {
		t.Errorf("loss_grew: %v", p.Values)
	}
	if p := profitTurnedLossPhrase(-50_000_000, pfBase); p.Values["{amount}"] != format.RublesShort(50_000_000) || p.Values["{previous}"] != format.RublesShort(pfBase) {
		t.Errorf("turned_loss: %v", p.Values)
	}
	if p := profitTurnedProfitPhrase(pfBase, -40_000_000); p.Values["{amount}"] != format.RublesShort(pfBase) || p.Values["{previous}"] != format.RublesShort(40_000_000) {
		t.Errorf("turned_profit: %v", p.Values)
	}
	if p := profitTotalPhrase(specAugust, -150_000_000); p.Values["{amount}"] != format.RublesShort(150_000_000) || p.Values["{period}"] != "август" {
		t.Errorf("total_loss: %v", p.Values)
	}
}
