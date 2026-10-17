# Журнал эквивалентных мутантов (3b, 2026-10-15)

Формат: мутант — что меняет — доказательство в коде — тест, закрепляющий свойство.

## expenses (mutate_expenses.py)

**A4** «предел находок не применяется» (в askExpenses снят `findings[:maxFindings]`).
- Лишний срез: `fillFindings` режет то же самое (ask.go: `if len(findings) > maxFindings { findings = findings[:maxFindings] }`).
- Отличие только в цикле оговорки об усечении (он видит находки дальше третьей). Находок максимум четыре (итог; не больше двух статей — `len(flags) > 2`; «Прочее»), четвёртая только «Прочее». Её название прошло `normalizeForAnchors` (нижний регистр, ё→е, `strings.Fields`), значит состоит из букв «прочее / прочие расходы / разное» и пробельных промежутков; `cleanClientText` сворачивает пробельные в один пробел и обрезает края, итог ≤ 14 знаков, предел 60 недостижим, trunc = false.
- Проверка по всем рунам Unicode (одноразовый тест, 2026-10-15): ни одна руна, кроме самих букв этих названий (и их регистров, «ё»), не нормализуется в эти буквы; ни один управляющий символ не склеивает «про\x..чее» с каноном; для всех `unicode.IsSpace` normalize и clean ведут себя одинаково («Прочие<пробел>расходы» → «Прочие расходы», не усечено). Символы категории Cf (U+200B, U+00AD, U+FEFF, U+200D, U+2060, U+061C, U+200E) `cleanClientText` убирает (ask.go: `if unicode.Is(unicode.Cf, r) { continue }`), но `normalizeForAnchors` их не убирает: название с ними «прочим» не признаётся вовсе.
- Тест: `TestExpensesOtherShareNeverTruncates` (пробельные варианты: 200 пробелов, 100 NBSP, переводы строк, U+2003/U+3000/U+2028, U+0085; название с Cf не признаётся «прочим»).

**O11** «усечение "прочего" не помечается» (в otherShareFinding не заполняется `trunc`).
- Тот же вывод, что у A4: `trunc` у этой находки всегда false, поле и так нулевое. Защитный код (`trunc: trunc`) оставлен намеренно.
- Тест: `TestExpensesOtherShareNeverTruncates` (`got[0].trunc == false`).

**A12** «пустой список находок не ошибка» (охрана `len(findings) == 0`).
- Все возвраты `expensesFindings` непусты: три ранних возврата — срез из одного элемента; ветка `base == 0` — `append(out, …)` к одному элементу; основная — после сборки `if len(out) == 0 { out = append(out, stable) }`. Охрана недостижима.
- Тест: `TestExpensesAlwaysHasBetweenOneAndThreeFindings` (56 сочетаний итог × база × неполный месяц: 1…3 находки); строку добавления `stable` держат мутанты P17/P18.

**A15** «источник ответа: модель по умолчанию» (начальное `Source: SourceLLM`).
- `fillFindings` для первой находки безусловно делает `answer.Source = source` (`n.phrase`), список после охраны (A12) непуст и после среза до `maxFindings = 3` содержит минимум одну находку; начальное значение всегда перезаписывается.
- Тесты: `TestExpensesAlwaysHasBetweenOneAndThreeFindings` (nil-модель → template), `TestExpensesOnlyTheFirstFindingGoesToTheModel` (модель → llm).

**P12** «при равном весе порядок не задан» (в expensesFindings нет сортировки по названию).
- `CategoryChange` заканчивается `sort.Slice(res.Flags, … Subject < Subject)` (category.go), а `sort.SliceStable` по весу сохраняет порядок равных элементов; явное сравнение названия в expensesFindings повторяет это.
- Тест: `TestCategoryChangeProperties` (четыре статьи с равным весом в обратном порядке → Аренда, Бетон, Вода, Яблоки); `TestExpensesCategoriesOrderAndCap` (порядок в ответе).

**T6** «неполный месяц: вердикт и о нуле» (`delta < 0` вместо `delta <= 0`).
- Отличие только при delta == 0; тогда `fired = abs64(0)*10_000 > askNoChangeBps*base` = `0 > 1500*base` — ложь при любом base ≥ 0, `!fired` истинно, результат тот же `(finding{}, false)`.
- Тесты: `TestExpensesTotalPartialMonth` (кейс «равно базе»), `TestExpensesTotalCompleteMonth` («без изменений»).

**O6** «нулевое "прочее" участвует» (`>= 0` вместо `> 0` для кандидата).
- Нулевой кандидат может стать `other` только при `other == nil`; любая положительная запись его заменяет (`>`), положительную нулевая не вытесняет. Если остались одни нули: `0*10_000 < 2000*total` при total > 0 (ветка total == 0 возвращается раньше) — находки нет. `positive` считает только > 0.
- Тесты: `TestExpensesOtherShareIgnoresZeroAmounts` (два порядка), `TestExpensesOtherShare` («с нулевой суммой»).

**S9** «якорь "весь/полн" и у новой статьи» (в условии снято `!facts.New`).
- Новая и исчезнувшая статьи в `classify` всегда `TierSpike` (ветки `base == 0` и `cur == 0`), а условие уже требует `f.Tier != TierSpike`.
- Тесты: `TestCategoryChangeProperties` (classify на 1, 5 млн, 9·10¹² коп.), `TestAskNewAndGoneCategoriesNeedNoWholeMonthAnchor`.

## period (mutate_period.py)

**S5** «скачок от модуля изменения» (`abs64(delta)` в ветке скачка `classify`).
- В ветку попадают только cur > 0 и base > 0 (остальное разобрано выше), при снижении |delta| < base, а скачок требует |delta|·10⁴ ≥ 10⁴·base, то есть |delta| ≥ base: недостижимо. Комментарий в `classify` объясняет это.
- Тест: `TestCategoryChangeBoundariesCompleteMonth` («снижение вдвое» остаётся change, не spike).

## ask / deadlines / over30 (прежние эквиваленты, без изменений)

- **ask H9, H10** (`notes`/`findings` могут быть null): `Narrator.Ask` всегда отдаёт непустые списки (`TestAnswerListsAreNeverNil`), `nonNil`/`make` в handler защищают контракт JSON.
- **deadlines D3** («сегодня» — вчера или раньше тоже): `days == 0` против `days <= 0` в `deadlinesFindings`; защита выше по коду гарантирует `days >= 0` (комментарий у `case days == 0:`, ask.go), поэтому ветки совпадают.
- **over30 O6** («флаг на другом правиле»): мутант дописывает `|| f.Rule == RuleCashGap` в `TemplateOnly` внутри `receivablePhrase` (text.go), а эта функция строит только фразы флагов `RuleReceivableOverdue`: `f.Rule == RuleCashGap` там всегда ложно, поведение не меняется. Фраза разрыва кассы (`cashGapPhrase`) — другая функция, мутант её не затрагивает.

## Удалённые мутанты

- **A1** (mutate_period): «period у отчёта без периода не отвергается» — убирал проверку `if period != "" && !report.HasPeriod() { panic(...) }` в `Ask`. После перехода на `ErrBadAskArguments` (коммит 612b2db) эта строка стала возвратом ошибки, шаблон A1 перестал находиться. Покрывают: **E2** («period у отчёта без периода не даёт ошибки вызова») и **E4/E5** в mutate_err, **A2/A3** в mutate_period; тесты — `TestAskPeriodArgument` и `TestAskReportsErrorsAndMisuse` (`ErrBadAskArguments`).
- **K37** (mutate_ask): «паника на неизвестном отчёте убрана» — подменял `panic(...)` на `ErrReportNotImplemented`. Паники в `Ask` больше нет (с 612b2db неизвестный `report` — `ErrBadAskArguments`), шаблон не находится. Покрывают: **E1** («неизвестный отчёт не даёт ошибки вызова») и **E3** в mutate_err; тест — `TestAskReportsErrorsAndMisuse`.

## handlers: askResponseOf (2026-10-16)

**cap в make([]AskFindingReply, 0, len(answer.Findings))** (мутанта в mutate_askresp нет).
- Меняет только capacity среза: длина, содержимое и JSON-представление не зависят от неё (append растёт при необходимости). Наблюдаемо лишь через cap(), которого в коде и тестах нет. Эквивалент по построению, поэтому мутант не заводился.
- H9 и H10 после выноса `askResponseOf` не эквиваленты: цепочка mut35 (2026-10-16) показала, что оба убиты одним тестом, `TestAskResponseListsAreNeverNull` (Answer{}, пустой notes при непустых находках, пустые находки при непустых notes). `TestAskResponseCopiesTheAnswer` их не ловит, он убивает AR1, AR2, AR3, AR7, AR8; остальные мутанты на askResponseOf (AR4, AR5, AR6, AR9) убивает `TestAskResponseListsAreNeverNull`. Эквивалентов остаётся 10: expenses A4, A12, A15, P12, T6, O6, O11; deadlines D3; period S5; over30 O6.

## format.RublesPair (2026-10-17)

**P36** «порог тысяч строгий» (`case m >= kopecksPerThousand` → `case m > kopecksPerThousand`, pair.go).
- Различается только при `m == 100 000` коп. (ровно 1 000 ₽). Вторая сумма `x` тогда должна совпадать с ней в `RublesShort`: ниже 1 000 ₽ `RublesShort` показывает рубли точно, поэтому «1 тыс. ₽» у `x` возможно лишь при `divRound(x, 100) == 1000`, то есть `x` лежит в 999,50–999,99 ₽ (`99 950…99 999` коп.). Знак у обеих одинаков (иначе строки различались бы).
- Для такой пары все уровни тысяч совпадают: при одном знаке `divRound(m, 10 000) = divRound(x, 10 000) = 10`, при двух `divRound(m, 1 000) = divRound(x, 1 000) = 100`; на уровне рублей `Rubles(m) = Rubles(x) = «1 000 ₽»`. Значит и ветка «тысячи», и её отсутствие приходят к копейкам с тем же результатом: «999,50 ₽» и «1 000,00 ₽».
- Тест, закрепляющий свойство: `TestRublesPairTable`, случай «ровно 1 000 ₽ и 999,50 ₽» ({99 950, 100 000} → «999,50 ₽», «1 000,00 ₽»); пара {99 950, 100 040} («малые суммы у границы тысячи») проверяет соседний случай с `m` выше порога.

**P35** «минус при нулевом значении» (в `scaledRubles` убрано `&& q != 0`, pair.go).
- Отличается от исходного только при `kopecks < 0` и `q == 0`, то есть при `|v| < шага/2` на уровне млн или тыс. (половины шагов: 5 000 ₽ и 500 ₽ у миллионов, 50 ₽ и 5 ₽ у тысяч).
- `scaledRubles` вызывается только из `RublesPair` при `a != b` и равных `RublesShort`, и только если большая по модулю сумма `m` не меньше 1 000 ₽ (ветка тысяч) или 1 000 000 ₽ (ветка миллионов). Меньшая сумма `v` с `q == 0` имела бы `RublesShort` без слова «млн»: «N ₽» при `|v| < 1 000 ₽` или «N тыс. ₽» при 1 000 ≤ `|v|` < 5 000 ₽ (в ветке миллионов), а у большей суммы `RublesShort` содержит «млн» или «тыс.». Строки различались бы, а в `scaledRubles` попадают только равные. Состояние недостижимо, поэтому исходный код и мутант дают одинаковый результат.
- Закреплено свойством в `TestRublesPairProperties`: ни одна уточнённая строка в млн или тыс. не начинается с «−0,0»; поломка свойства станет видна.
