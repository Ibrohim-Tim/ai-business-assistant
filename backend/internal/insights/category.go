package insights

import (
	"fmt"
	"sort"
	"time"

	"assistant-backend/internal/format"
	"assistant-backend/internal/reports"
)

// categoryChangeBps — порог изменения расхода по категории: строго больше 15%
// (ТЗ, раздел 9). Сравнение идёт по точным суммам, а не по округлённым
// базисным пунктам: ровно 15% не флаг.
const categoryChangeBps = 1500

// categorySpikeBps — скачок: рост на 100% и больше (удвоение). Сравнение точное, по
// суммам в копейках, как и порог изменения.
const categorySpikeBps = 10_000

// CategoryChangeFacts — факты флага category_change. Название категории в них
// не входит (оно в Flag.Subject и в запросы к LLM не уходит): наружу идёт
// только вид категории.
type CategoryChangeFacts struct {
	Kind            format.Kind
	CurrentKopecks  int64
	PreviousKopecks int64 // база сравнения: для неполного месяца весь прошлый месяц
	// ChangeBps — изменение к базе в базисных пунктах; nil у новой категории.
	ChangeBps *int
	New       bool // в базе расхода по категории не было
	Gone      bool // категория исчезла: сейчас расходов нет, в базе были
	// Partial — текущий месяц не закончен: CurrentKopecks — сумма за уже
	// прошедшие дни, а сравнение идёт с ПОЛНЫМ прошлым месяцем.
	Partial bool
}

func (CategoryChangeFacts) isFacts() {}

// categoryChange — классификация изменения одной категории.
type categoryChange struct {
	tier Tier
	dir  int // +1 рост, −1 снижение
	new  bool
	gone bool
}

// classify относит изменение расхода с base на cur к уровню правила. false —
// изменение не дотягивает до порога или расходов нет ни там, ни там.
//
//   - новая категория (base == 0) и исчезнувшая (cur == 0) — spike;
//   - рост на 100% и больше (удвоение) — spike;
//   - иначе |изменение| строго больше 15% — change.
func classify(cur, base int64) (categoryChange, bool) {
	switch {
	case cur == 0 && base == 0:
		return categoryChange{}, false
	case base == 0:
		return categoryChange{tier: TierSpike, dir: 1, new: true}, true
	case cur == 0:
		return categoryChange{tier: TierSpike, dir: -1, gone: true}, true
	}
	delta := cur - base
	// Сюда доходят только cur > 0 и base > 0 (остальное разобрано выше), поэтому при снижении
	// |delta| < base, и «abs64(delta)» дал бы тот же результат: модуль здесь не нужен, а мутант с
	// ним (S5 в группе периода и порогов) эквивалентен.
	if delta*10_000 >= categorySpikeBps*base {
		return categoryChange{tier: TierSpike, dir: 1}, true
	}
	if abs64(delta)*10_000 > categoryChangeBps*base {
		dir := 1
		if delta < 0 {
			dir = -1
		}
		return categoryChange{tier: TierChange, dir: dir}, true
	}
	return categoryChange{}, false
}

// CategoryChange — правило «расход по категории изменился больше чем на 15%,
// скачок или исчезновение статьи».
//
// cur — отчёт о расходах за проверяемый период. Для завершённого месяца
// сравнение идёт с предыдущим месяцем из самого cur (Comparison). Для
// НЕЗАВЕРШЁННОГО месяца нужен prevMonth — отчёт за полный прошлый месяц
// (его ключ равен Comparison.Period.Key): срез месяца нельзя честно сравнивать
// со срезом прошлого, платежи по срокам (аренда 1-го, налоги 28-го, разовые
// закупки) попадают в один срез и не попадают в другой. Расходы месяца только
// накапливаются, поэтому в неполном месяце оценивается только рост: срез,
// уже превысивший полный прошлый месяц больше чем на 15%, остаётся таким до
// конца месяца, а недобор ничего не доказывает.
//
// yearAgo — отчёт за тот же месяц годом раньше (необязательный). Изменение не
// флагуется, если в тот же месяц годом раньше та же категория изменилась в ту
// же сторону на уровне флага: это сезонность, а не событие. Нет отчёта, или в
// нём нет данных за предыдущий месяц, или месяц год назад либо месяц перед ним
// не покрыты данными целиком (periodCoverage != full), или data_from отчёта не равен
// data_from cur (nil тоже отличие), или сумма любой его статьи (в месяце или в базе
// его изменения) отрицательна, или категории в нём нет — подавления нет и флаг
// остаётся (изменение фактическое; отсутствие истории не повод молчать).
//
// Не оценивается (Evaluated == false), когда:
//   - as_of или data_from неизвестны;
//   - база сравнения (предыдущий месяц) не лежит целиком не раньше data_from
//     (periodCoverage != full): раньше первого снимка остатка нельзя отличить
//     «ничего не тратили» от «данных ещё не было», а неполный месяц в роли
//     базы выдал бы ложный рост и «новые» статьи;
//   - data_from у prevMonth не равен data_from у cur (отчёты собраны на разных срезах);
//   - сумма базы не положительна, у завершённого месяца сумма периода не
//     положительна, или для неполного месяца нет prevMonth;
//   - сумма любой статьи в базе или в периоде отрицательна (возврат): сравнить
//     процент и сказать «скачок» нельзя, и правило не оценивается целиком, а не
//     пропускает статью (иначе «всё стабильно» говорило бы и о нерассмотренной
//     статье). Возвраты пересмотрим на этапе синхронизации.
//
// Порога существенности нет (как у profit_decline): приоритет внутри карточки
// расставляет Weight — модуль изменения в копейках. Несоответствие ключей
// prevMonth или yearAgo периоду cur — ошибка программирования: паника.
func CategoryChange(cur reports.ExpensesReport, prevMonth, yearAgo *reports.ExpensesReport) Result {
	if cur.AsOf == nil || cur.Period == nil || cur.Comparison == nil || cur.DataFrom == nil {
		return Result{}
	}
	partial := cur.Period.Partial

	// base — суммы базы сравнения по категориям.
	base := make(map[string]int64, len(cur.Categories))
	var baseKey string // месяц базы сравнения: предыдущий календарный месяц, целый
	if partial {
		if prevMonth == nil || prevMonth.AsOf == nil || prevMonth.Period == nil {
			return Result{}
		}
		if prevMonth.Period.Key != cur.Comparison.Period.Key || prevMonth.Period.Partial {
			panic(fmt.Sprintf("insights: prevMonth %q (partial=%v) не полный месяц %q, предшествующий периоду %q",
				prevMonth.Period.Key, prevMonth.Period.Partial, cur.Comparison.Period.Key, cur.Period.Key))
		}
		if !sameDataFrom(prevMonth.DataFrom, cur.DataFrom) {
			return Result{} // отчёты собраны на разных срезах: база не согласована с периодом
		}
		if prevMonth.TotalKopecks == nil || *prevMonth.TotalKopecks <= 0 {
			return Result{}
		}
		baseKey = prevMonth.Period.Key
		for _, c := range prevMonth.Categories {
			base[c.Category] = c.AmountKopecks
		}
	} else {
		if cur.Comparison.TotalKopecks <= 0 || cur.TotalKopecks == nil || *cur.TotalKopecks <= 0 {
			return Result{}
		}
		baseKey = cur.Comparison.Period.Key
		for _, c := range cur.Categories {
			base[c.Category] = c.PreviousAmountKopecks
		}
	}
	if monthCoverage(baseKey, cur.DataFrom) != coverageFull {
		return Result{}
	}
	for _, v := range base {
		if v < 0 {
			return Result{}
		}
	}
	for _, c := range cur.Categories {
		if c.AmountKopecks < 0 {
			return Result{}
		}
	}

	seasonal := yearAgoChanges(cur, yearAgo)

	res := Result{Evaluated: true}
	for _, c := range cur.Categories {
		b := base[c.Category]
		if partial && c.AmountKopecks <= b {
			continue // в неполном месяце недобор ничего не доказывает
		}
		ch, ok := classify(c.AmountKopecks, b)
		if !ok {
			continue
		}
		if y, found := seasonal[c.Category]; found && y == ch.dir {
			continue // то же было в тот же месяц годом раньше
		}

		facts := CategoryChangeFacts{
			Kind:            format.CategoryKind(c.Category),
			CurrentKopecks:  c.AmountKopecks,
			PreviousKopecks: b,
			New:             ch.new,
			Gone:            ch.gone,
			Partial:         partial,
		}
		if b != 0 {
			bps := ratioBps(c.AmountKopecks-b, b)
			facts.ChangeBps = &bps
		}
		res.Flags = append(res.Flags,
			NewFlag(RuleCategoryChange, ch.tier, c.Category, abs64(c.AmountKopecks-b), facts))
	}
	sort.Slice(res.Flags, func(i, j int) bool { return res.Flags[i].Subject < res.Flags[j].Subject })
	return res
}

// yearAgoChanges возвращает направление изменения (+1 или −1) каждой категории,
// изменившейся на уровне флага в тот же месяц годом раньше. Пусто, если отчёта
// нет или в нём нет базы сравнения.
func yearAgoChanges(cur reports.ExpensesReport, yearAgo *reports.ExpensesReport) map[string]int {
	if yearAgo == nil {
		return nil
	}
	if yearAgo.Period == nil {
		return nil // периода нет: отчёт считается отсутствующим
	}
	want, _ := sameMonthLastYear(cur.Period.Key)
	if yearAgo.Period.Key != want || yearAgo.Period.Partial {
		panic(fmt.Sprintf("insights: yearAgo %q не завершённый месяц %q (тот же месяц годом раньше периода %q)",
			yearAgo.Period.Key, want, cur.Period.Key))
	}
	if yearAgo.AsOf == nil || yearAgo.Comparison == nil || yearAgo.Comparison.TotalKopecks == 0 {
		return nil // до первого снимка остатка история неизвестна, а не «пустая»
	}
	if !sameDataFrom(yearAgo.DataFrom, cur.DataFrom) {
		return nil // другой срез данных: отчёт считается отсутствующим
	}
	// Прошлый год учитывается, только если и месяц год назад, и месяц перед ним (база его изменения) целиком не
	// раньше data_from; иначе отчёт считается отсутствующим и подавления нет.
	if monthCoverage(yearAgo.Period.Key, cur.DataFrom) != coverageFull ||
		monthCoverage(yearAgo.Comparison.Period.Key, cur.DataFrom) != coverageFull {
		return nil
	}
	for _, c := range yearAgo.Categories {
		if c.AmountKopecks < 0 || c.PreviousAmountKopecks < 0 {
			return nil // возврат: процент прошлого года не имеет смысла, отчёт считается отсутствующим
		}
	}
	out := map[string]int{}
	for _, c := range yearAgo.Categories {
		if ch, ok := classify(c.AmountKopecks, c.PreviousAmountKopecks); ok {
			out[c.Category] = ch.dir
		}
	}
	return out
}

func abs64(v int64) int64 {
	if v < 0 {
		return -v
	}
	return v
}

// ratioBps — изменение delta к базе base (> 0) в базисных пунктах; половины
// округляются от нуля, как в отчётах (3333 = +33,33%, −6667 = −66,67%).
//
// Предусловие: base != 0. Функция его не проверяет, при нуле деление паникует. Вызывающий обязан
// отсечь нулевую базу раньше: category.go проверяет b != 0, expensesFindings возвращается на
// base == 0 до expensesTotalFinding, otherShareFinding не доходит сюда при total <= 0. При
// отрицательной базе знак результата переворачивается и процент теряет смысл.
func ratioBps(delta, base int64) int {
	n := delta * 10_000
	if n >= 0 {
		return int((n + base/2) / base)
	}
	return -int((-n + base/2) / base)
}

// sameMonthLastYear — ключ того же месяца годом раньше («2026-09» → «2025-09»).
// Нечитаемый ключ даёт пустую строку и false.
func sameMonthLastYear(key string) (string, bool) {
	t, err := time.Parse("2006-01", key)
	if err != nil {
		return "", false
	}
	return t.AddDate(-1, 0, 0).Format("2006-01"), true
}
