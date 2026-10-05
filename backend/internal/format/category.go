package format

import (
	"sort"
	"strings"
	"unicode"
)

// Kind — тип категории расходов из ЗАКРЫТОГО списка. Это единственное, что о
// категории уходит в запрос к LLM (CLAUDE.md: названия категорий наружу не
// идут): имя категории — свободный текст клиента, он может раскрыть данные
// клиента и быть вставкой инструкций. Значение всегда одна из констант ниже
// (ASCII, строчные), сырое имя из CategoryKind не возвращается ни при каком
// входе.
//
// Kind нигде не хранится: он вычисляется из названия при каждом запросе, поэтому
// новый тип добавляется правкой кода без миграции данных.
type Kind string

const (
	KindRent        Kind = "rent"
	KindPayroll     Kind = "payroll"
	KindMaterials   Kind = "materials"
	KindMarketing   Kind = "marketing"
	KindTransport   Kind = "transport"
	KindTaxes       Kind = "taxes"
	KindTelecom     Kind = "telecom"
	KindContractors Kind = "contractors"
	KindTravel      Kind = "travel"
	KindOther       Kind = "other"
)

// AllKinds — закрытый список допустимых значений, включая безопасное KindOther
// (неизвестное и неоднозначное).
var AllKinds = []Kind{
	KindRent, KindPayroll, KindMaterials, KindMarketing, KindTransport,
	KindTaxes, KindTelecom, KindContractors, KindTravel, KindOther,
}

// maxNameRunes — сколько первых символов названия учитывается: имена
// категорий короткие, а на длинном вводе разбор не должен тратить время.
const maxNameRunes = 200

// rule — правило отнесения слова названия к типу. Слово подходит, если оно
// начинается с одной из основ (prefixes) или целиком совпадает с одной из
// аббревиатур (exact); короткие токены подстрокой не ищутся, иначе «по» нашлось
// бы в «поставки». not — слова с такими началами исключаются: у основ бывают
// ложные срабатывания («рекламация» — не реклама).
//
// Основы и аббревиатуры записаны в нормализованном виде: строчные буквы, «е»
// вместо «ё» (тест это проверяет, иначе правило никогда бы не сработало).
type rule struct {
	kind     Kind
	prefixes []string
	exact    []string
	not      []string
}

// rules — в порядке приоритета: если в названии есть слова разных типов, тип
// определяет ПЕРВОЕ подходящее правило, а не порядок слов в названии. Поэтому
// «Налоги на зарплату» — налоги, «Транспортные услуги подрядчиков» —
// подрядчики, «Командировка: авиабилеты и такси» — командировки.
//
// Слово «услуги» основой не является: оно ловило бы «услуги связи», «банковские
// услуги», «юридические услуги». Всё, что не опознано, — KindOther.
var rules = []rule{
	{
		kind:     KindRent,
		prefixes: []string{"аренд", "субаренд"},
	},
	{
		kind:     KindTaxes,
		prefixes: []string{"налог", "взнос", "госпошлин", "пошлин"},
		exact:    []string{"ндс", "ндфл", "усн", "енп", "псн", "нпд", "пфр", "фсс"},
	},
	{
		kind:     KindPayroll,
		prefixes: []string{"зарплат", "заработн", "отпускн", "персонал", "сотрудник"},
		exact:    []string{"фот"},
		not:      []string{"персональ"},
	},
	{
		kind:     KindContractors,
		prefixes: []string{"подрядч", "субподряд", "аутсорс", "фрилан"},
	},
	{
		kind:     KindTravel,
		prefixes: []string{"командиров", "командировоч", "суточн"},
	},
	{
		kind:     KindMaterials,
		prefixes: []string{"материал", "сырь", "закуп", "комплектующ", "товар"},
	},
	{
		kind:     KindMarketing,
		prefixes: []string{"реклам", "маркетинг", "продвижен", "таргет"},
		exact:    []string{"smm", "seo", "смм", "сео"},
		not:      []string{"рекламац"},
	},
	{
		kind: KindTransport,
		prefixes: []string{
			"транспорт", "логистик", "доставк", "перевозк", "топлив", "бензин",
			"такси", "автомоб", "парковк",
		},
		exact: []string{"гсм"},
	},
	{
		kind:     KindTelecom,
		prefixes: []string{"телефон", "интернет", "мобильн", "программн", "софт", "хостинг", "облачн"},
		exact:    []string{"связь", "связи"},
	},
}

// CategoryKind определяет тип категории по названию: детерминированно, без
// обращения к БД и сети. Название приводится к нижнему регистру («ё» → «е»),
// режется на слова по любым не-буквам и не-цифрам; тип определяет первое
// подходящее правило из rules, иначе KindOther. Результат всегда один из
// AllKinds; сырое название не возвращается и не попадает в результат.
//
// Названия, написанные символами-двойниками (латинская «a» вместо
// кириллической) или с комбинируемыми знаками, не опознаются и уходят в
// KindOther: это безопасная сторона ошибки.
func CategoryKind(name string) Kind {
	ws := nameWords(name)
	for _, r := range rules {
		for _, w := range ws {
			if r.matches(w) {
				return r.kind
			}
		}
	}
	return KindOther
}

func (r rule) matches(word string) bool {
	for _, e := range r.exact {
		if word == e {
			return true
		}
	}
	for _, p := range r.prefixes {
		if !strings.HasPrefix(word, p) {
			continue
		}
		excluded := false
		for _, n := range r.not {
			if strings.HasPrefix(word, n) {
				excluded = true
				break
			}
		}
		if !excluded {
			return true
		}
	}
	return false
}

// nameWords нормализует название и делит на слова. Невалидный UTF-8 и любые
// не-буквы и не-цифры (знаки, управляющие символы, NUL) становятся
// разделителями.
func nameWords(name string) []string {
	rs := []rune(name)
	if len(rs) > maxNameRunes {
		rs = rs[:maxNameRunes]
	}
	normalized := strings.Map(func(r rune) rune {
		switch {
		case r == 'ё' || r == 'Ё':
			return 'е'
		case unicode.IsLetter(r) || unicode.IsDigit(r):
			return unicode.ToLower(r)
		default:
			return ' '
		}
	}, string(rs))
	return strings.Fields(normalized)
}

// ---- триггер пересмотра словаря типов -------------------------------------

// CategoryAmount — категория расходов с суммой за период (копейки).
type CategoryAmount struct {
	Name    string
	Kopecks int64
}

// OtherReviewThresholdBps — порог пересмотра словаря типов: если в KindOther
// попадает БОЛЬШЕ такой доли расходов по сумме (10%), список типов пора
// расширять под самые крупные из нераспознанных категорий.
const OtherReviewThresholdBps = 1000

// OtherShare — доля расходов, не попавших ни в один конкретный тип (KindOther),
// в базисных пунктах. Учитываются только положительные суммы; при нулевом
// итоге — 0.
func OtherShare(items []CategoryAmount) int {
	var total, other int64
	for _, it := range items {
		if it.Kopecks <= 0 {
			continue
		}
		total += it.Kopecks
		if CategoryKind(it.Name) == KindOther {
			other += it.Kopecks
		}
	}
	if total == 0 {
		return 0
	}
	return int(divRound(other*10_000, total))
}

// NeedsReview — true, если доля KindOther строго больше порога
// OtherReviewThresholdBps. Применяется на первом реальном клиенте и далее.
func NeedsReview(items []CategoryAmount) bool {
	return OtherShare(items) > OtherReviewThresholdBps
}

// TopOther — самые крупные категории, попавшие в KindOther (по убыванию суммы,
// затем по имени), не больше n (n < 0 — без ограничения): кандидаты на новые
// типы. Содержит СЫРЫЕ имена
// и предназначена только для разработчика и диагностики; в запросы к LLM её
// результат не отправлять.
func TopOther(items []CategoryAmount, n int) []CategoryAmount {
	var out []CategoryAmount
	for _, it := range items {
		if it.Kopecks > 0 && CategoryKind(it.Name) == KindOther {
			out = append(out, it)
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].Kopecks != out[j].Kopecks {
			return out[i].Kopecks > out[j].Kopecks
		}
		return out[i].Name < out[j].Name
	})
	if n >= 0 && len(out) > n {
		out = out[:n]
	}
	return out
}
