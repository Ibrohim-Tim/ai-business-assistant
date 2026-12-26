# Журнал эквивалентных мутантов (3b, 2026-10-15; дополнен 2026-10-19: первый день данных, data_from)

Формат: мутант — что меняет — доказательство в коде — тест, закрепляющий свойство.

## expenses (mutate_expenses.py)

**A4** «предел находок не применяется» (в askExpenses снят `findings[:maxFindings]`).
- Лишний срез: `fillFindings` режет то же самое (ask.go: `if len(findings) > maxFindings { findings = findings[:maxFindings] }`).
- Отличие только в цикле оговорки об усечении (он видит находки дальше третьей). Находок максимум четыре (итог; не больше двух статей — `len(flags) > 2`; «Прочее»), четвёртая только «Прочее». Её название прошло `normalizeForAnchors` (нижний регистр, ё→е, `strings.Fields`), значит состоит из букв «прочее / прочие расходы / разное» и пробельных промежутков; `cleanClientText` сворачивает пробельные в один пробел и обрезает края, итог ≤ 14 знаков, предел 60 недостижим, trunc = false.
- Пересмотр 2026-10-19 (после `data_from`): ответы ветки данных короче. Находок: `unknown`, `no_data_yet`, `data_from` по одной; `base_incomplete` и `base_before_data` — три (итог или «расходов нет», фраза о базе, «Прочее»); ветка `base == 0` теперь тоже три (итог, `no_base`, «Прочее»). Больше трёх по-прежнему только обычный путь, и четвёртая находка там «Прочее». Срез в этих ветках ничего не отсекает, вывод не меняется. Прогон `final1` 2026-10-19: НЕ ПОЙМАНА, как и раньше.
- Проверка по всем рунам Unicode (одноразовый тест, 2026-10-15): ни одна руна, кроме самих букв этих названий (и их регистров, «ё»), не нормализуется в эти буквы; ни один управляющий символ не склеивает «про\x..чее» с каноном; для всех `unicode.IsSpace` normalize и clean ведут себя одинаково («Прочие<пробел>расходы» → «Прочие расходы», не усечено). Символы категории Cf (U+200B, U+00AD, U+FEFF, U+200D, U+2060, U+061C, U+200E) `cleanClientText` убирает (ask.go: `if unicode.Is(unicode.Cf, r) { continue }`), но `normalizeForAnchors` их не убирает: название с ними «прочим» не признаётся вовсе.
- Тест: `TestExpensesOtherShareNeverTruncates` (пробельные варианты: 200 пробелов, 100 NBSP, переводы строк, U+2003/U+3000/U+2028, U+0085; название с Cf не признаётся «прочим»).

**O11** «усечение "прочего" не помечается» (в otherShareFinding не заполняется `trunc`).
- Тот же вывод, что у A4: `trunc` у этой находки всегда false, поле и так нулевое. Защитный код (`trunc: trunc`) оставлен намеренно.
- Тест: `TestExpensesOtherShareNeverTruncates` (`got[0].trunc == false`).

**A12** «пустой список находок не ошибка» (охрана `len(findings) == 0`).
- Все возвраты `expensesFindings` непусты: три ранних возврата — срез из одного элемента; ветка `base == 0` — `append(out, …)` к одному элементу; основная — после сборки `if len(out) == 0 { out = append(out, stable) }`. Охрана недостижима.
- Пересмотр 2026-10-19: ветка `base == 0` теперь начинается с итога (две находки и более). `expensesDataFindings` либо возвращает `ok == true` с непустым списком (пять возвратов: `unknown`, `no_data_yet`, `data_from` — одна находка, ответ о базе — итог и фраза о базе и более), либо `nil, false`, после чего считается `expensesFindings`. Охрана по-прежнему недостижима. Прогон `final1`: НЕ ПОЙМАНА.
- Тест: `TestExpensesAlwaysHasBetweenOneAndThreeFindings` (56 сочетаний итог × база × неполный месяц: 1…3 находки); строку добавления `stable` держат мутанты P17/P18.

**A15** «источник ответа: модель по умолчанию» (начальное `Source: SourceLLM`). **Убит** (2026-10-19, `final3`): больше не эквивалент.
- Прежнее доказательство («`fillFindings` для первой находки безусловно делает `answer.Source = source`») верно только для пути `AnswerOK`. Ветка `cur.AsOf == nil` (`no_data`) возвращает ответ раньше с начальным значением `Source`, и мутант давал там `source: "llm"` у ответа «данных пока нет», хотя модель не вызывалась. Поведение наблюдаемо (поле `source` в JSON), тест его не проверял.
- Закрыто проверками: `TestExpensesNoData` (`a.Source != SourceTemplate`) и `TestAsk_ExpensesWithoutDataStaysNoData` (`"source":"template"` в теле ответа). Прогон `final3`: ПОЙМАНА, первый упавший тест `TestExpensesNoData`.
- Тот же пробел был у `Narrator.Ask` для balance, receivables, payables, deadlines (`ask.go`, начальное значение в `answer := Answer{Report: report, Source: SourceTemplate, …}`); для него заведён мутант **K42** (mutate_ask.py) и проверка в `TestAskNoData`. Прогон `final3`: K42 ПОЙМАНА, `TestAskNoData`.
- Для пути `AnswerOK` прежнее свойство верно (после `data_from` первая находка может быть TemplateOnly, `n.phrase` ставит `SourceTemplate` без вызова модели): `TestExpensesAlwaysHasBetweenOneAndThreeFindings`, `TestExpensesOnlyTheFirstFindingGoesToTheModel`, `TestAskExpensesBaseCoveredPartially`.

**P12** «при равном весе порядок не задан» (в expensesFindings нет сортировки по названию).
- `CategoryChange` заканчивается `sort.Slice(res.Flags, … Subject < Subject)` (category.go), а `sort.SliceStable` по весу сохраняет порядок равных элементов; явное сравнение названия в expensesFindings повторяет это.
- Пересмотр 2026-10-19: сортировка и `CategoryChange` не менялись, прогон `final1`: НЕ ПОЙМАНА, доказательство в силе.
- Тест: `TestCategoryChangeProperties` (четыре статьи с равным весом в обратном порядке → Аренда, Бетон, Вода, Яблоки); `TestExpensesCategoriesOrderAndCap` (порядок в ответе).

**P9** «статьи берутся с сезонным подавлением» (`CategoryChange(cur, prev, nil)` → `CategoryChange(cur, prev, &reports.ExpensesReport{})`, `expenses.go:215`). **Эквивалент с 2026-10-20** (после А2); раньше пойман.
- Раньше пустой отчёт как `yearAgo` вызывал панику (`yearAgo.Period == nil` → `panic`), её перехватывал `runRule`, правило становилось «не оценено» и ответ менялся: мутант убивала паника, а не сезонное подавление. После А2 `yearAgo` без периода считается отсутствующим (`category.go:210–212`).
- Параметр `yearAgo` функции `CategoryChange` используется ровно в одном месте. Вывод `grep -n "yearAgo" internal/insights/category.go`:
      92:// yearAgo — отчёт за тот же месяц годом раньше (необязательный). Изменение не
      117:// prevMonth или yearAgo периоду cur — ошибка программирования: паника.
      118:func CategoryChange(cur reports.ExpensesReport, prevMonth, yearAgo *reports.ExpensesReport) Result {
      168:	seasonal := yearAgoChanges(cur, yearAgo)
      203:// yearAgoChanges возвращает направление изменения (+1 или −1) каждой категории,
      206:func yearAgoChanges(cur reports.ExpensesReport, yearAgo *reports.ExpensesReport) map[string]int {
      207:	if yearAgo == nil {
      210:	if yearAgo.Period == nil {
      214:	if yearAgo.Period.Key != want || yearAgo.Period.Partial {
      215:		panic(fmt.Sprintf("insights: yearAgo %q не завершённый месяц %q (тот же месяц годом раньше периода %q)",
      216:			yearAgo.Period.Key, want, cur.Period.Key))
      218:	if yearAgo.AsOf == nil || yearAgo.Comparison == nil || yearAgo.Comparison.TotalKopecks == 0 {
      221:	if !sameDataFrom(yearAgo.DataFrom, cur.DataFrom) {
      226:	if monthCoverage(yearAgo.Period.Key, cur.DataFrom) != coverageFull ||
      227:		monthCoverage(yearAgo.Comparison.Period.Key, cur.DataFrom) != coverageFull {
      230:	for _, c := range yearAgo.Categories {
      236:	for _, c := range yearAgo.Categories {
  Строки 92, 117, 203 — комментарии; 118 — сигнатура; 168 — единственное чтение параметра (передача в `yearAgoChanges`); 206–236 — тело `yearAgoChanges`. Больше нигде в `CategoryChange` параметр не читается.
- В `yearAgoChanges` для `nil` строка 207 возвращает `nil`; для `&reports.ExpensesReport{}` (не `nil`) строка 210 (`yearAgo.Period == nil`) возвращает `nil` тоже. Единственный потребитель результата, `seasonal[c.Category]` (`category.go:180`), читает из `nil`-карты в обоих случаях одинаково (см. Q24 / E2), значит `&ExpensesReport{}` и `nil` неразличимы.
- Исходный смысл мутации («/ask применяет сезонное подавление») отдельным мутантом не выразить: `/ask` не запрашивает отчёт за прошлый год (`fetchExpenses` берёт `cur` и `prev`), подставить настоящий `yearAgo` нечем; оговорка «Сезонные колебания не учитываются.» закреплена `TestExpensesNotes`.
- Тест, закрепляющий свойство «yearAgo без периода = отсутствует»: `TestCategoryChangeYearAgoWithoutPeriodDoesNotPanic`.

**T6** «неполный месяц: вердикт и о нуле» (`delta < 0` вместо `delta <= 0`).
- Отличие только при delta == 0; тогда `fired = abs64(0)*10_000 > askNoChangeBps*base` = `0 > 1500*base` — ложь при любом base ≥ 0, `!fired` истинно, результат тот же `(finding{}, false)`.
- Тесты: `TestExpensesTotalPartialMonth` (кейс «равно базе»), `TestExpensesTotalCompleteMonth` («без изменений»).

**O6** «нулевое "прочее" участвует» (`>= 0` вместо `> 0` для кандидата в `otherShareFinding`). Эквивалент; доказательство переписано 2026-10-19: неотрицательность сумм расходов НЕ гарантирована (у колонки `expenses.amount_kopecks` только `not null`, `CHECK` нет; положительность проверяет лишь тест демо-генератора), вывод держится на защите `total <= 0`, а не на знаке сумм.
- Нулевой кандидат может стать `other` только при `other == nil`: следующая статья с положительной суммой его заменяет (`>`), положительную нулевая не вытесняет. Отрицательные статьи не кандидаты ни в коде, ни в мутанте (условие `>= 0` их тоже исключает). Значит, мутант отличается от кода только когда среди статей «Прочее» нет положительных, но есть нулевая: тогда у кода `other == nil`, у мутанта `other` — нулевая запись.
- Дальше условие `total <= 0 || other == nil || positive < 2 || other.AmountKopecks*10_000 < expensesOtherShareBps*total`. У мутанта при `total <= 0` срабатывает защита (`nil`), при `total > 0` срабатывает последнее слагаемое `0 < expensesOtherShareBps*total`; у кода `other == nil`. В обоих случаях `nil`. `positive` считает только суммы больше нуля и от мутанта не зависит.
- Прогон `final3` на коде с защитой: НЕ ПОЙМАНА, как и ожидалось.
- Тесты, закрепляющие свойство: `TestExpensesOtherShareIgnoresZeroAmounts` (два порядка), `TestExpensesOtherShare` («с нулевой суммой»), `TestExpensesOtherShareIsNeverBuiltWithoutPositiveTotal` и `TestExpensesNegativeAmountGrid` (итог 0 и отрицательный, суммы от −3 до 2 млн коп.).

**S9** «якорь "весь/полн" и у новой статьи» (в условии снято `!facts.New`). Снят с учёта 2026-10-20, из списка эквивалентов убран.
- В группах такого мутанта нет: `grep -n "facts.New" groups/*.py` находит только `mutate_remeasure.py` (R12, R17); в `mutate_expenses.py` номера `S` идут `S1, S2, S3, S5, S6, S16, S17`.
- В логах `final1`, `pair1`, `final3`, `full1c` группы expenses строки S9 нет (проверено `grep`); логов `final2` по этой группе не было.
- По коду: в `switch` в `text.go` (`case facts.New:` и `case f.Tier == TierSpike && facts.Partial:`) условия `!facts.New` нет.
- Свойство закреплено `TestAskNewAndGoneCategoriesNeedNoWholeMonthAnchor` (мутант R12 пойман, `full1g`).

## period (mutate_period.py)

**S5** «скачок от модуля изменения» (`abs64(delta)` в ветке скачка `classify`).
- В ветку попадают только cur > 0 и base > 0 (остальное разобрано выше), при снижении |delta| < base, а скачок требует |delta|·10⁴ ≥ 10⁴·base, то есть |delta| ≥ base: недостижимо. Комментарий в `classify` объясняет это.
- Тест: `TestCategoryChangeBoundariesCompleteMonth` («снижение вдвое» остаётся change, не spike).

## ask / deadlines / over30 (эквиваленты; K43 добавлен вторым коммитом после А3)

- **ask K43** («default в Ask убран», второй коммит после А3): ветка `default` в `switch report` у `Narrator.Ask` (`ask.go`) возвращает `ErrBadAskArguments` для вида, который проходит `Valid()`, но не имеет находок. Доказательство недостижимости по коду: `Valid()` перечисляет шесть видов (`balance`, `receivables`, `payables`, `deadlines`, `expenses`, `profit`); `expenses` и `profit` уходят в `askExpenses` и `askProfit` раньше `switch`, остальные четыре имеют свой `case`; неизвестный вид отсекается строкой с `Valid()` до `switch`. В `default` мог бы попасть только седьмой вид в `Valid()` без `case`, которого нет, поэтому без `default` поведение то же (как предел находок в `profit_ask.go`). Ветка нужна как fail-closed на этот случай: без неё ответ был бы «всё стабильно», то есть вердикт без проверки. Порядок проверок (`Valid()` до обращения к данным) держит `TestAskUnknownReportIsRejectedBeforeTouchingTheData`: он убивает E1 (мутант, снимающий проверку `Valid()`; пока теста не было, `default` его маскировал, см. запись E1). Теста, который перебирает все допустимые виды через `Ask` и падал бы при седьмом виде без `case`, нет, и он не добавлялся: сама ветка закреплена комментарием у `default`. Результат: НЕ ПОЙМАНА в прогонах a3e и a3e2 (2026-10-28).
- **err E1** («неизвестный отчёт не даёт ошибки вызова», НЕ эквивалент): мутант снимает проверку `Valid()` в голове `Ask`. После добавления `default` в `switch report` он в первой цепочке (a3e, 2026-10-28) не был пойман. Это был пробел теста, а не эквивалент: без проверки неизвестный вид шёл в `evaluate` (обращение к отчётам; при неизвестном `as_of` ответ `no_data` без ошибки) и при известном `as_of` приходил в `default` с той же `ErrBadAskArguments`, а прежние тесты брали источник с `as_of` и видели только тип ошибки. До второго коммита E1 убивал `TestAskReportsErrorsAndMisuse` (лог А3: ПОЙМАНА): при снятой `Valid()` неизвестный вид доходил до `!report.Implemented()` и получал `ErrReportNotImplemented`, а тест требует `ErrBadAskArguments`. После удаления `Implemented()` и `ErrReportNotImplemented` этот второй фильтр пропал, а `default` возвращает ту же `ErrBadAskArguments`, поэтому тип ошибки больше ничего не различает. Закрыт тестом `TestAskUnknownReportIsRejectedBeforeTouchingTheData` (виды «nope», «», «Balance», « balance»; источник без `as_of`; ожидаются `ErrBadAskArguments`, пустой `Answer` и ноль обращений к `src`). Перепрогон a3e2: ПОЙМАНА, первый упавший тест — он же.
- **ask H9, H10** (`notes`/`findings` могут быть null): `Narrator.Ask` всегда отдаёт непустые списки (`TestAnswerListsAreNeverNil`), `nonNil`/`make` в handler защищают контракт JSON.
- **deadlines D3** («сегодня» — вчера или раньше тоже): `days == 0` против `days <= 0` в `deadlinesFindings`; защита выше по коду гарантирует `days >= 0` (комментарий у `case days == 0:`, ask.go), поэтому ветки совпадают.
- **over30 O6** («флаг на другом правиле»): мутант дописывает `|| f.Rule == RuleCashGap` в `TemplateOnly` внутри `receivablePhrase` (text.go), а эта функция строит только фразы флагов `RuleReceivableOverdue`: `f.Rule == RuleCashGap` там всегда ложно, поведение не меняется. Фраза разрыва кассы (`cashGapPhrase`) — другая функция, мутант её не затрагивает.

## Удалённые мутанты

- **Одиннадцать мутантов `Implemented()` и ветки 501** (второй коммит после А3, `Implemented()`, `ErrReportNotImplemented` и `case !report.Implemented()` в handler удалены): ask **K39** («Implemented включает profit»), **H5** («нереализованный отчёт доходит до Ask»), **H12** («статус 501 → 400»); deadlines **D31**, **D32**; pay **P36**, **P37**, **H20** («payables доходит до 501»); period **H4** («формат проверяется после «не реализован»»), **H9** («неверный period даёт 501»); profit **PR286** («Implemented: прибыль не включена», номер пропущен, остальные прежние). Вместо `Implemented()` в `switch report` у `Ask` стоит защитная ветка `default` (`ErrBadAskArguments`); её мутант **K43** разобран как эквивалент (запись «ask K43» в разделе «ask / deadlines / over30»). Номера в разных группах совпадают: pair P36 («порог тысяч строгий»), ask H4 («period у отчёта без периода разрешён») и H9 («notes может быть null»), period H5 к `Implemented()` отношения не имеют и остались.
- **A1** (mutate_period): «period у отчёта без периода не отвергается» — убирал проверку `if period != "" && !report.HasPeriod() { panic(...) }` в `Ask`. После перехода на `ErrBadAskArguments` (коммит 612b2db) эта строка стала возвратом ошибки, шаблон A1 перестал находиться. Покрывают: **E2** («period у отчёта без периода не даёт ошибки вызова») и **E4/E5** в mutate_err, **A2/A3** в mutate_period; тесты — `TestAskPeriodArgument` и `TestAskReportsErrorsAndMisuse` (`ErrBadAskArguments`).
- **K37** (mutate_ask): «паника на неизвестном отчёте убрана» — подменял `panic(...)` на `ErrReportNotImplemented` (символ удалён вторым коммитом после А3 вместе с `Implemented()`). Паники в `Ask` больше нет (с 612b2db неизвестный `report` — `ErrBadAskArguments`), шаблон не находится. Покрывают: **E1** («неизвестный отчёт не даёт ошибки вызова») и **E3** в mutate_err; E1 убивает `TestAskUnknownReportIsRejectedBeforeTouchingTheData` (порядок проверок: вид отчёта до обращения к данным, при добавленном `default` в `Ask` иначе E1 выживал бы, см. запись E1), E3 убивает `TestAskReportsErrorsAndMisuse` (`ErrBadAskArguments` в ошибке неизвестного отчёта).
- **runwayforbid F1–F11** (группа `mutate_runwayforbid.py`, 11 мутантов, файл удалён 2026-10-30): `runwayForbidden` (запреты «немедленн», «действий» у фраз запаса хода) заменён общим списком `adviceStems` в `ValidateOutput`; переменной и полей `Forbidden: runwayForbidden` в коде больше нет, шаблоны мутантов не находятся. Замену покрывает группа `advice` (A1–A19). В `remeasure` R20 и R21 переопределены под новый код (шаблон без `Forbidden: runwayForbidden`). Номера F1–F11 принадлежали этой группе; в `pay` остались свои F1–F13.
- **pay F7** («запреты проверяются после якорей», переопределён 2026-10-30): прежний шаблон был циклом запретов, сразу за которым шёл цикл якорей. Блок совета встал между ними, и шаблон перестал находиться. Теперь две пары правок: цикл запретов удаляется, затем вставляется после цикла якорей.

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

## askdatafrom (mutate_askdatafrom.py, 2026-10-19)

**DF12** «проверки None и Full в `periodCoverage` переставлены» (coverage.go).
- Условия `To < data_from` («данных не было») и `From >= data_from` («покрыт полностью») выполняются одновременно только при `data_from <= From <= To < data_from`, то есть при `From > To`. У периодов отчётов `From <= To` всегда: `monthPeriod` берёт `To = min(конец месяца, as_of)`, `ParsePeriod` отвергает месяцы позже `as_of`, `Previous()` берёт `To` не раньше первого числа, `MonthsEndingAt` строится из `monthPeriod`. Условия не пересекаются, порядок проверок не меняет результат.
- Тест, закрепляющий свойство: `TestPeriodFromIsNeverAfterTo` (reports; as_of 1-е, 31-е, 29 февраля, граница года, все виды ключей; проверен на искажённой копии: падает при `From > To`). Прогон `final1`: НЕ ПОЙМАНА.

**DF21** «проверка второго отчёта не смотрит на `prev == nil`» (askExpenses, `errExpensesPreviousIncomplete`).
- `fetchExpenses` возвращает `prev == nil` без ошибки только при `cur.AsOf == nil || cur.Period == nil || cur.Comparison == nil || !cur.Period.Partial`. Проверка вычисляется в `askExpenses` при `cur.Period.Partial`, после отсечения `cur.AsOf == nil` (`no_data`) и `cur.Period == nil || cur.Comparison == nil || cur.TotalKopecks == nil` (ошибка). Условие раннего возврата ложно, `fetchExpenses` запросила второй отчёт и вернула `&p` или ошибку: при `err == nil` `prev != nil`. Фейки `Reports` обойти это не могут, ветвление внутри `fetchExpenses`.
- Цикл повтора `fetchExpenses` (`expenses.go`, строки 42–57 на 2026-10-19) пересчитывает условие раннего возврата (строка 46) для каждого нового `cur`, то есть при каждой попытке: `prev == nil` без ошибки возможен только через строку 47, а на неполном `cur` с `AsOf`, `Period` и `Comparison` оно ложно; остальные возвраты — `&p` (54) или ошибка (44, 51, 57). Недостижимо по построению при текущей `fetchExpenses`; при её изменении нужен тест на `nil, nil`.
- Без `prev == nil` код разыменовал бы nil только в недостижимом состоянии; условие в коде оставлено как защита от будущих правок. Теста нет и быть не может без рефакторинга (проверка встроена в `askExpenses`). Прогон `final1`: НЕ ПОЙМАНА.

**DF36** «порядок `case coverageNone` и `case coveragePartial` в `switch` переставлен» (`expensesDataFindings`).
- Значение `periodCoverage` равно ровно одной из констант, `case` выбираются по равенству и взаимно исключаются; порядок перечисления ничего не меняет (семантика `switch` в Go). Теста нет: свойство языка. Прогон `final1`: НЕ ПОЙМАНА.

**DF96** «`DataFrom` не обрезает дату до дня» (`return earliest.Time` вместо `day(earliest.Time)`, reports/service.go).
- Условие: колонка `balance_snapshots.date` имеет тип `date` (модель `gorm:"type:date"`; живая схема тестовой БД 2026-10-19: `information_schema.columns` → `date`). `SELECT MIN(date)` возвращает значение `00:00:00` в UTC: снимок, записанный с временем 15:30 MSK, вернулся как `2026-03-20T00:00:00Z`, `location=UTC`, `hour=0`. Поэтому `day()` тождественна. При смене типа колонки на `timestamp` мутант перестанет быть эквивалентным, запись пересмотреть.
- Тесты: `TestDataFromIsTheFirstSnapshotDate`, `TestReportsCarryDataFrom` фиксируют результат. Прогон `final1`: НЕ ПОЙМАНА.

## a2 (mutate_a2.py, 2026-10-19): data_from, возвраты, /ask по расходам

Группа a2: 94 мутанта. Полный прогон: 87 ПОЙМАНА, 7 НЕ ПОЙМАНА; Q53 убит после добавления теста
`TestProfitDeclineIgnoresMonthWhollyBeforeDataFromEvenWithProfit` (у месяца целиком до `data_from` прибыль в отчёте `nil`, поэтому
прежние строки разрывали серию через `nil`, а не через проверку покрытия). Итог: 88 ПОЙМАНА + 6 эквивалентов (Q6, Q9, Q56, Q24, Q29, Q50).

**Q6, Q9, Q56** (E1) «итог <= 0 → == 0» (`category.go:138` для `*prevMonth.TotalKopecks`, `category.go:146` для
`cur.Comparison.TotalKopecks` (Q9) и `*cur.TotalKopecks` (Q56)).
- Итог отчёта — сумма сумм его статей: `reports/expenses.go:114–120` (`total += r.CurrentKopecks`,
  `previousTotal += r.PreviousKopecks` в одном цикле) и `reports/expenses.go:152` (`TotalKopecks: previousTotal`). Сумма
  неотрицательных чисел не отрицательна, поэтому итог < 0 ⇒ найдётся статья < 0.
- Базы берутся из тех же статей: `base[c.Category] = c.AmountKopecks` (prevMonth) и `c.PreviousAmountKopecks` (целый месяц).
  Отрицательная база ⇒ `for _, v := range base { if v < 0 { return Result{} } }`; отрицательная сумма периода ⇒
  `for _, c := range cur.Categories { if c.AmountKopecks < 0 { return Result{} } }`.
- Между проверкой итога и этими циклами нет побочных эффектов и паник (ключ prevMonth проверяется выше), поэтому у мутанта итог < 0 даёт тот же `Result{}`; итоги == 0 и > 0 мутант не отличает от кода.
- Предпосылка «итог = сумма статей»: `TestExpensesTotalsEqualSumOfCategories` (reports; итог и итог сравнения равны суммам
  статей, в том числе при возвратах). Наблюдаемое поведение при отрицательных суммах: `TestCategoryChangeSignGrid`.

**Q24** (E2) «yearAgo без периода: пустая карта вместо nil» (`category.go:211`).
- Результат `yearAgoChanges` используется ровно в одном месте. Вывод
  `grep -rn "yearAgoChanges(" internal/insights --include="*.go"`:
      internal/insights/category.go:168:	seasonal := yearAgoChanges(cur, yearAgo)
      internal/insights/category.go:206:func yearAgoChanges(cur reports.ExpensesReport, yearAgo *reports.ExpensesReport) map[string]int {
  Вывод `grep -n "seasonal" internal/insights/category.go`:
      168:	seasonal := yearAgoChanges(cur, yearAgo)
      180:		if y, found := seasonal[c.Category]; found && y == ch.dir {
  Единственное чтение — строка 180, с проверкой «найдено». Чтение из nil-карты и из пустой одинаково: `found == false`.
- Тест, фиксирующий наблюдаемое: `TestCategoryChangeYearAgoWithoutPeriodDoesNotPanic` (правило оценено, флаг остаётся).

**Q29** (E3) «yearAgo: покрытие самого месяца не проверяется» (`category.go:226`).
- До проверки покрытия `category.go:213–217` паникует, если `yearAgo.Period.Key != want` (тот же месяц, год назад). Условие
  покрытия состоит из двух частей: месяц `yearAgo.Period.Key` и месяц `yearAgo.Comparison.Period.Key`.
- `Comparison.Period` отчёта — месяц, непосредственно предшествующий `Period` (`reports/expenses.go:151`, `previous.View()`).
  Месяц считается покрытым, если его первое число не раньше `data_from`. Месяц M−1 покрыт ⇒ первое число M−1 не раньше
  `data_from` ⇒ первое число M позже, значит M тоже покрыт. Вторая часть истинна ⇒ первая тоже; условие равно одной второй части.
- Предпосылка (б): `TestPreviousIsImmediatelyPrecedingMonth` и проверка «`Comparison.Period.Key` — месяц перед `Period.Key`» в
  `TestExpensesTotalsEqualSumOfCategories`. Наблюдаемое поведение: `TestCategoryChangeYearAgoCountsOnlyWhenFullyCovered`
  (вторая часть убирается мутантом Q30, он пойман).

**Q50** (E4) «ProfitDecline: охрана DataFrom == nil снята» (`profit.go:47`).
- `r.DataFrom` в `ProfitDecline` используется ровно в двух местах (`grep -n "DataFrom\|monthCoverage" profit.go`):
  `profit.go:47` (охрана) и `profit.go:59` (`monthCoverage(m.Key, r.DataFrom)`).
- Без охраны при `DataFrom == nil`: `monthCoverage` → `periodCoverage` возвращает `coverageUnknown` при `dataFrom == nil`
  (`coverage.go:28–30`) ≠ `coverageFull`, значит на первом же завершённом месяце `break`; неполные месяцы пропускаются
  `continue`; ряд пуст ⇒ `len(run) < profitDeclineN+1` ⇒ `Result{}`, то же, что возвращает охрана. Защитный код оставлен намеренно.
- Закрепляют: `TestMonthCoverageValues` (строка «data_from неизвестна» → `coverageUnknown`) и строка «data_from неизвестна»
  в `TestProfitDeclineMonthCoverageBoundaries` (правило не оценено).

## profit (mutate_profit.py, 2026-10-27): /ask по прибыли (А3)

Группа profit: 310 мутантов (PR1…PR311 с пропуском PR286) против `insights/profit_ask.go` и новых мест `insights/ask.go`. Номер PR286 («Implemented: прибыль не включена») снят вместе с `Implemented()` вторым коммитом и не переиспользуется: `GAP` в `mutate_profit.py` сохраняет номера PR287–PR311. Прогон порциями p1–p4 и p6, перепрогон выживших p7 (логи `a3p1…a3p7_profit.log`) шёл ещё с PR286, то есть над 311 мутантами: 308 ПОЙМАНА, 3 эквивалента (PR115, PR116, PR117). В p2 выжили ещё PR93 и PR94: это были пробелы теста, а не эквиваленты (см. ниже).

**PR115, PR116, PR117** «предел находок» (`profit_ask.go:75–77`, `if len(findings) > maxFindings { findings = findings[:maxFindings] }`).
- Что меняют: PR115 порог `> maxFindings` → `> maxFindings+1`; PR116 срез `findings[:maxFindings]` → `findings[:maxFindings-1]`; PR117 убирает блок целиком.
- Срез внутри блока выполняется только при `len(findings) > maxFindings`, то есть при четырёх и более находках. Список строится из вердикта и причин (`profitCompleteFindings`: максимум 2), серии (максимум 1: `ProfitDecline` отдаёт один флаг) и случаев с пробелами в данных (`profitDataFindings`: максимум 2, серия в них не добавляется), итого максимум 3. При трёх и меньше PR115 сдвигает порог на 4 (условие ложно и в исходном коде, и в мутанте), PR116 меняет строку, которая не исполняется, PR117 убирает блок, который ничего не делал.
- Оговорка: эквивалентность держится на текущем построении списка. Ветка защитная и остаётся (защитный код не удаляют). Если появится четвёртая находка, мутанты перестанут быть эквивалентными, и тогда нужен тест на четыре находки.
- Тесты, проверяющие число находок: `TestProfitSeriesFindingOrderAndCap` (`ask_profit_test.go:468`: ровно три находки, вердикт, причины, серия, `len == maxFindings`); `TestProfitKindsAreFromTheClosedList` (`ask_profit_phrases_test.go:91`: во всех сценариях `pfScenarios()` находок не больше `maxFindings`; тот же тест проверяет и виды); `TestAsk_ProfitDemoClientShape` (`router/ask_profit_test.go:180`: от 1 до 3 по четырём периодам демо-клиента). Это проверка на сценариях тестов, а не доказательство для всех входов: доказательство выше, по построению списка. Если бы список выдавал четыре находки при снятом пределе (PR117), эти тесты упали бы. Прогон p2: НЕ ПОЙМАНА.

**PR93, PR94** (не эквиваленты: пробел теста, закрыт) «охрана полноты отчёта: доходы / расходы не проверяются» (`profit_ask.go:51`, убраны `rep.IncomeKopecks == nil` и `rep.ExpenseKopecks == nil`).
- В p2 оба выжили: `TestProfitErrors` подавал отчёты без периода, сравнения и прибыли, но не без доходов или расходов. Без охраны код доходил бы до `*rep.IncomeKopecks` и `*rep.ExpenseKopecks` в `profitCompleteFindings` и падал паникой.
- Закрыто кейсами «без доходов» и «без расходов» в `TestProfitErrors`; во всех пяти кейсах цикла теперь требуется `errors.Is(err, errProfitIncomplete)`, а не просто ошибка. Перепрогон p7 (каталог `a3c`, после нового снимка): PR93 и PR94 ПОЙМАНЫ, первый упавший тест `TestProfitErrors`.

**PR1, PR2 и PR306–PR311** (порог `profitNoChangeBps`).
- PR1 (1501) и PR2 (1499) убиваются паникой `format.PercentExact`: порог должен быть положительным и кратным 100 (`thresholdBps%100 != 0` → `panic`, `format/number.go`). Первый упавший тест `TestProfitSeriesBrokenByDataFrom` (там срабатывает вердикт «снизилась» с процентом), то есть не граничный тест порога.
- Порог по-настоящему проверяют PR306–PR311: константа 1600 и 1400 (кратны 100, паники нет) и шаг в 1 б.п. в двух выражениях сравнения (`profit_ask.go:168` для роста и снижения, `:183` для убытка). Убиты `TestProfitChangeThreshold` (PR306–PR309) и `TestProfitLossChangeThreshold` (PR310, PR311). Пояснение есть и в шапке блока «порог» в `groups/mutate_profit.py` (строки 354–357).

## Прогон 2026-10-19 (final1 + final2): набор и числа

Набор определён по `git diff` продакшена (изменённые функции), `git diff` тестов (изменённые и добавленные тесты) и логам прошлых прогонов (по первому упавшему тесту мутанта); это **нижняя граница**: мутант, убиваемый среди прочих изменённым тестом, но не первым, мог не попасть в набор. Полный прогон всех мутантов (на 2026-10-19 их 820) запланирован перед релизом.

| Группа | Перепрогнано | Поймано | Выжило | Не скомпилировалось |
|---|---|---|---|---|
| expenses (42 по списку + 33 «волна exReport») | 75 | 71 | 4 (A4, A12, A15, P12) | 0 |
| 3a (N1–N22 + K1–K5) | 27 (+1 повтор N12) | 26 + N12 в final2 | 0 | 1 (N12, дефект мутанта; исправлен) |
| ask | 2 | 2 | 0 | 0 |
| period | 5 | 5 | 0 | 0 |
| deadlines, err, pair, pay, remeasure | по 1 | 5 | 0 | 0 |
| askdatafrom | 106 (+4 повтора) | 98 + 4 в final2 | 4 (DF12, DF21, DF36, DF96) | 4 (DF37, DF97, DF98, DF99; дефекты мутантов; исправлены) |

Итого мутантов: 220 в `final1` и 5 повторов в `final2`; после повторов все 220 мутантов набора либо пойманы, либо в журнале выживших. Эквивалентов в журнале на 2026-10-19: expenses A4, A12, P12, T6, O6, O11, S9; deadlines D3; period S5; over30 O6; pair P35, P36; askdatafrom DF12, DF21, DF36, DF96. **A15 перенесён из эквивалентов в пробелы теста** (см. выше).

### Дополнение 2026-10-19: защита от нулевого и отрицательного итога, `final3`

Суммы расходов в БД могут быть отрицательными (возвраты, ограничения на колонке нет). При итоге периода ровно 0 и двух положительных статьях ветки данных (`expensesDataFindings`) делили на ноль в `otherShareFinding` (паника), при отрицательном итоге давали нелепую долю. Теперь `otherShareFinding` возвращает `nil` при `total <= 0`; тесты `TestExpensesOtherShareIsNeverBuiltWithoutPositiveTotal`, `TestExpensesNegativeAmountGrid`. Мутанты **DF108** (`total < 0`), **DF109** (`total == 0`), **DF110** (защита убрана): все ПОЙМАНЫ, первый упавший тест `TestExpensesOtherShareIsNeverBuiltWithoutPositiveTotal`.

`final3` (18 мутантов на финальном коде): expenses O1–O12, A15, C3 — 12 пойманы, 2 выжили (O6, O11: эквиваленты); ask K42 — поймана; askdatafrom DF108–DF110 — пойманы. Не скомпилировавшихся и «шаблон не найден» нет. После `final3`: пойманы все мутанты набора, кроме принятых эквивалентов.

Итоговое число перепрогонов этой работы: 220 (`final1`) + 5 (`final2`, повтор не компилировавшихся) + 18 (`final3`). В наборе теперь 820 мутантов (ask 63, askdatafrom 109).

## Прогон 2026-10-27 (А3, /ask по прибыли): набор и числа

Набор: новая группа profit целиком и существующие группы, на которые повлияла правка `ask.go` (код и тесты): ask без K39, H5, H12, askdatafrom, err. После А3, 2026-10-28, дополнительно перепрогнаны period H2, H7, H10 и H4 (отдельная копия, `assistant_test`): H2 и H7 убиты `TestAskProfitPeriodSyntaxIsCheckedBeforeTheReport`, H10 убит `TestAskRejectsBadRequests`; H4 выжил как эквивалент недостижимой ветки `501` и удалён вместе с ней вторым коммитом. Остальные группы не перепрогонялись: их мутации по-прежнему применяются к изменённому коду (`dryrun.py`), а изменённые тесты не были первым убийцей ни одного их мутанта по логам прежних прогонов (в логах виден только первый упавший тест). Полный прогон всех мутантов по-прежнему запланирован перед релизом. Мутанты, связанные с `Implemented()` и веткой 501, одиннадцать (десять в других группах и PR286 в profit), удалены вторым коммитом вместе с `Implemented()` (список в разделе «Удалённые мутанты»). Из них в прогон А3 входила только группа ask (без K39, H5, H12); deadlines, pay и PR286 не прогонялись, period перепрогнана только для H2, H7, H10 и H4, H9 не перепрогонялся. Номера в разных группах совпадают: pair P36 («порог тысяч строгий», эквивалент, см. выше), ask H4 («period у отчёта без периода разрешён») и ask H9 («notes может быть null»), period H5 («пробелы вокруг period обрезаются») это другие мутанты и к `Implemented()` отношения не имеют.

| Группа | Перепрогнано | Поймано | Выжило | Не скомпилировалось |
|---|---|---|---|---|
| profit (PR1–PR311: p1 77, p2 77, p3 77, p4 74, p6 6; на момент прогона, до снятия PR286) | 311 (+2 повтора PR93, PR94 в p7) | 308 | 3 (PR115, PR116, PR117: эквиваленты) | 0 |
| ask (p5) | 60 из 63 | 60 | 0 | 0 |
| askdatafrom (p5) | 109 | 105 | 4 (DF12, DF21, DF36, DF96: прежние эквиваленты) | 0 |
| err (p5) | 10 | 10 | 0 | 0 |
| period (H2, H7, H10, H4; 2026-10-28) | 4 | 3 | 1 | 0 |
| цепочка a3e, второй коммит (ask 9, err 5, deadlines 1, pay 1, period 10, profit 3; 2026-10-28) | 29 | 27 | 2 (K43: эквивалент; E1: пробел теста, закрыт) | 0 |
| цепочка a3e2 (K43, E1; после теста `TestAskUnknownReportIsRejectedBeforeTouchingTheData`; 2026-10-28) | 2 | 1 (E1) | 1 (K43: эквивалент) | 0 |

Строки a3e и a3e2 относятся ко второму коммиту (удаление `Implemented()` и ветки 501, `default` в `Ask`) и в итог ниже не входят: это 31 запуск и 29 уникальных мутантов (K43 и E1 прогнаны дважды).

Всего запусков мутантов 496 (311 profit + 179 в p5 + 2 повтора + 4 period), уникальных мутантов 494. «Шаблон не найден» и «не компилируется» в прогоне нет; дефектов мутантов в прогоне нет (у PR136 расхождение в счёте вхождений, ожидалось 5, в коде 4, исправлено по `--check` до прогона). В p2 было два пробела теста (PR93, PR94), закрытые кейсами «без доходов» и «без расходов» в `TestProfitErrors` и проверенные перепрогоном p7 (см. раздел profit выше). Проверки после каждой порции (`check.sh`): `diff == снимок`, `untracked == снимок`, `*.orig` нет. Полный прогон всех мутантов по-прежнему запланирован перед релизом.

## nomore (mutate_nomore.py, 2026-10-30): правило «больше не / больше нет»

**N3** («направление не читается»: `if !p.AllowNoMore {` вместо `if !p.AllowNoMore || p.Meaning.Direction != DirectionDown {` в `dropAllowedNoMore`, `llm.go`). Эквивалент (2026-10-30).
- Результат функции используется только в цикле направления `ValidateOutput`: слова сравниваются со списком противоположного направления (`opposite`): для `DirectionUp` это `downStems`, для `DirectionDown` — `upStems`, для пустого направления — `nil`. Мутант меняет входные слова только у фразы с `AllowNoMore` и направлением, отличным от «вниз». Слова, которые он убирает, — это «больше» перед «не» или «нет».
- Для `DirectionUp`: в `downStems` нет основы, с которой начинается «больше». Проверено скриптом по всем 15 основам: `"больше".startswith(основа)` везде ложно. «не» и «нет» тоже не начинаются ни с одной основы `downStems` и `upStems`. Убранное слово не могло дать отказ.
- Для пустого направления: список противоположных слов пуст, сравнивать не с чем, убранное слово ни на что не влияет.
- Закрепляет свойство `TestNoMoreDoesNotChangeDirectionUp`: у фразы «вверх» с включённым признаком «больше нет сомнений» проходит, слово убывания («больше не снижаются») бракуется `RejectDirection`. Тест проверяет итог, а не сам мутант, и с N3 тоже зелёный: так и должно быть у эквивалента. Пустое направление тестом не закреплено.
- N3 перестанет быть эквивалентом только если в `downStems` появится основа, с которой начинается слово «больше».

**N9, N10** («не» / «нет» ищется по началу слова вместо точного совпадения): НЕ эквиваленты, пробел теста. В первом прогоне (adv1) выжили, потому что ни один тест не ставил после «больше» слово, которое только начинается с «не» или «нет» («небольших», «нетто»). Закрыты `TestNoMoreWordsStartingWithNeAreNotNegation` (пять текстов, у каждого контрольная пара с «сейчас» вместо «больше»). Перепрогнаны в adv2 (метка `nomore-adv2`): оба пойманы этим тестом.

## Прогон 2026-10-29 (adv1) и 2026-10-30 (adv2): правила «советов нет» и «больше не»

Набор adv1: мутанты, которых касаются изменения `llm.go` и `text.go` (код и тесты): две новые группы целиком (`advice`, `nomore`) и выборка из существующих, собранная по касанию этих файлов (скрипты `touch_check_llm.py`, `build_subset_llm.py` и список `subset_llm.txt` лежат вне git). Прогон в отдельной копии (`~/mutation-work/adv1`), базовый прогон четырёх пакетов с `-race` зелёный до цепочки. Остальные группы не перепрогонялись: их мутанты в набор не вошли по проверке касания.

| Группа | Перепрогнано | Поймано | Выжило | Не скомпилировалось |
|---|---|---|---|---|
| advice (A1–A19, новая) | 19 из 19 | 19 | 0 | 0 |
| nomore (S1–S14, N1–N21, новая) | 35 из 35 | 32 | 3 (N3: эквивалент; N9, N10: пробел теста, закрыт) | 0 |
| remeasure (R1–R23, R26–R29; R20 и R21 переопределены, R26–R29 новые; R24, R25 не вошли) | 27 из 29 | 27 | 0 | 0 |
| stutter | 44 из 44 | 44 | 0 | 0 |
| pay (F1–F13; F7 переопределён) | 13 из 82 | 13 | 0 | 0 |
| pair (C3–C6) | 4 из 42 | 4 | 0 | 0 |
| over30 | 6 из 6 | 5 | 1 (O6: прежний эквивалент) | 0 |
| tplonly | 5 из 5 | 5 | 0 | 0 |
| ask (I1–I3) | 3 из 61 | 3 | 0 | 0 |
| **Итого adv1** | **156** | **152** | **4** | **0** |
| adv2 (после теста `TestNoMoreWordsStartingWithNeAreNotNegation`): nomore N9, N10 | 2 | 2 | 0 | 0 |

«Шаблон не найден» в обоих прогонах нет. Выжившие разобраны: N3 — новый эквивалент (запись выше); O6 в `over30` — прежний эквивалент, запись в разделе «ask / deadlines / over30»; N9 и N10 — пробел теста, закрыт и подтверждён перепрогоном. Проверки после каждой группы (`check.sh`): `diff == снимок`, `untracked == снимок`, `*.orig` нет; коды выхода групп в `driver.log` нулевые. Полный прогон всех мутантов по-прежнему запланирован перед релизом.

Эквиваленты на 2026-10-27: expenses A4, A12, P9, P12, T6, O6, O11; deadlines D3; period S5; over30 O6; pair P35, P36; askdatafrom DF12, DF21, DF36, DF96; a2 Q6, Q9, Q56, Q24, Q29, Q50; profit PR115, PR116, PR117. A15 убит. Со вторым коммитом (2026-10-28): добавлен K43 (ask); E1 не эквивалент, закрыт тестом.

Эквиваленты на 2026-10-30: expenses A4, A12, P9, P12, T6, O6, O11; deadlines D3; period S5; over30 O6; pair P35, P36; askdatafrom DF12, DF21, DF36, DF96; a2 Q6, Q9, Q56, Q24, Q29, Q50; profit PR115, PR116, PR117; nomore N3. A15 убит. Со вторым коммитом (2026-10-28): добавлен K43 (ask); E1 не эквивалент, закрыт тестом.

## Прогон tpl1, после TemplateOnly у роста статьи в неполном месяце (2026-10-31)

Правка `categoryPhrase` (`text.go`): признак `TemplateOnly` теперь держит переменная `templateOnly`, начальное значение `facts.Gone`, в ветке «рост в неполном месяце» она ставится `true`. Основание: по прочтению принятого ответа сквозного прогона 2026-10-31 («по полной статье «Аренда»…»), частота не измерена. Перепрогон шёл в отдельной копии `~/mutation-work/tpl1` (коммит `46d3b5d` плюс 5 незакоммиченных файлов), цепочка `chains/run_subset.sh`, 20:21:58–20:53:20 (31 мин 22 с). Копия без `backend/.env`: `TEST_DATABASE_URL` передавался только через окружение процесса; базовый `go test ./...` в копии зелёный (11 пакетов ok). Проверки `check.sh` после каждой группы: `diff == снимок`, `untracked == снимок`, `*.orig` нет. Значения секретов `backend/.env` в 325 файлах копии (`work`, `repo`) не найдены.

| Группа | Перепрогнано | Поймано | Выжило |
|---|---|---|---|
| remeasure (R1–R34; R15–R19 переопределены, R30–R34 новые) | 34 | 34 | 0 |
| tplonly (T1–T5) | 5 | 5 | 0 |
| over30 (O1–O6) | 6 | 5 | 1 (O6: прежний эквивалент, запись в разделе «ask / deadlines / over30» без изменений) |
| pay (F11, его убивает переписанный сценарий в `TestExpensesRequestsHaveNoClientData`) | 1 | 1 | 0 |
| **Итого** | **46** | **45** | **1 (O6)** |

Что изменено в группе `remeasure`:
- R15–R19 были построены на строке `TemplateOnly: facts.Gone,`, которой в коде больше нет; шаблон теперь `templateOnly := facts.Gone`. R15 `:= false`, R16 `:= true`, R17 `|| facts.New`, R18 `|| f.Tier == TierSpike`, R19 `|| facts.Partial`. R19 переименован («любой неполный месяц только по шаблону») и больше не почти совпадает с кодом: он отличается тремя случаями (скачок, снижение, новая статья в неполном месяце). Его убивает `TestExpensesRequestsHaveNoClientData` (сценарий «статья» со скачком в неполном месяце: модель должна вызываться); проверки «скачок в неполном», «снижение в неполном», «новая в неполном» в `TestGoneCategoryAndLessThanDayAreTemplateOnlyForAnyInput` его тоже должны ловить, но раннер показывает только первый упавший тест.
- R30–R34 новые: R30 флаг у роста в неполном месяце снят (`TestExpensesPartialCategoryGrowthNeverCallsTheModel`); R31 флаг и у роста в целом месяце, R33 флаг и у снижения (`TestAskGoneCategoryIsTemplateOnlyForAnyInput`); R32 флаг и у скачка в неполном (`TestExpensesRequestsHaveNoClientData`); R34 флаг только у аренды (`TestPartialCategoryGrowthIsTemplateOnlyForAnyInput`, пять видов статей). Все пойманы с первого раза; пробелов тестов и новых эквивалентов нет.
- Всего в журнале теперь 1267 мутантов в 19 группах (`remeasure` 34), эквиваленты те же, что на 2026-10-30.

## Прогон tpl2, после TemplateOnly у трёх фраз /ask (2026-11-01)

Правка `ask.go`: `TemplateOnly: true` у `noOverduePhrase` («долгов с просрочкой больше месяца нет»: замер 2026-11-01 мимо `Narrator`, принято 1 из 5, 4 отказа `missing_anchor`), `deadlineAmountPhrase` (принято 0 из 5, все отказы `advice`) и `deadlineAmountPartialPhrase` (по прочтению принятого ответа: «сумма платежей составляет …» читается как полная). Перепрогон шёл в отдельной копии `~/mutation-work/tpl2` (коммит `57c3841` плюс 5 незакоммиченных файлов и один новый тест), цепочка `chains/run_subset.sh`, 15:12:31–15:34:36 (22 мин 5 с). Копия без `backend/.env`: `TEST_DATABASE_URL` передавался только через окружение процесса; базовый `go test ./...` в копии зелёный (11 пакетов ok). Проверки `check.sh` после каждой группы: `diff == снимок`, `untracked == снимок`, `*.orig` нет. Значения секретов `backend/.env` в 324 файлах копии (`work`, `repo`) не найдены.

| Группа | Перепрогнано | Поймано | Выжило |
|---|---|---|---|
| deadlines (T1–T8, D34, G11–G16, M1–M11, N1–N5) | 31 | 31 | 0 |
| ask (K29, K44) | 2 | 2 | 0 |
| **Итого** | **33** | **33** | **0** |

- Новые мутанты: T7 («сумма» уходит в модель), T8 («сумма частично» уходит в модель), обе в группе `deadlines`; K44 («просрочки нет» уходит в модель), группа `ask`.
- T7 и T8 пойманы тестами уровня фразы (`TestDeadlinesOnlyTheFirstFindingGoesToTheModel`, карта `want`; `TestNoOverdueAndDeadlineAmountsNeverCallTheModel`), а не сквозным: суммы срока в бою для модели недостижимы (находка суммы в `/ask` всегда вторая, `fillFindings` отдаёт модели только находку с индексом 0), признак защитный.
- K29 («нет якоря: нет просрочки») пойман `TestAskPhrasesAreValidDigitFreeAndAnchored` только после возврата проверки для `no_overdue`: без правки фраза стала `TemplateOnly`, и тест её пропускал. Так же возвращена проверка собственного шаблона для `amount` и `partial` в `ask_deadlines_test.go` (мутанта, который убивает только она, в логе нет).
- Эквиваленты те же, что на 2026-10-30, новых нет. Всего в журнале 1270 мутантов в 19 группах (`ask` 62, `deadlines` 123).

## Группа listen: привязка сервера к 127.0.0.1 (2026-11-02)

Новая группа `listen` (`mutate_listen.py`, 16 мутантов L1–L16): `internal/config/config.go` (`DefaultListenHost`, `host`, `Addr`, `ListensBeyondLoopback`, `parseListenHost`, `Load`) и `main.go` (`r.Run`). Тесты: `internal/config/listen_test.go`. Пойманы все 16, эквивалентов нет.

- L14 в первой версии не компилировался (`listenHost` объявлен и не используется): заменён на `DefaultListenHost + listenHost[:0]`, пойман `TestListenHostAndPort`.
- L9 убивает первым не тест привязки, а `TestLLMDefaultsToTemplatesOnly` (общая загрузка конфигурации падает на пустом `LISTEN_HOST`); привязочные тесты его тоже ловят, раннер показывает только первый упавший.
- L16 пойман исходным тестом `TestMainRunsOnConfiguredAddress` (читает `main.go`), а не запуском сервера. Строки лога в `main.go` (предупреждение «слушает не только loopback») не мутировались: тест их не наблюдает.
- Эквиваленты те же, что на 2026-10-30, новых нет. Всего в журнале 1286 мутантов в 20 группах (`listen` 16).

## Группа auth: вход по коду активации (2026-11-03)

Группа `auth` (`mutate_auth.py`, 162 мутанта AU1…AU162; номера строк на коммит `58175ef`). Первый проход с `-run` убил 138, три мутанта (AU51, AU115, AU135) не компилировались и были переписаны. Перепрогон 21 выжившего на полных пакетах убил AU112 (`TestFormatTimeIsUTC`, в `-run` был указан не тот тест); переписанный AU51 выжил. Итого выжило 21: восемь из них были дырами в тестах и закрыты новыми тестами (AU10, AU31, AU38, AU48, AU52, AU96, AU104, AU158), остальные 13 документированы ниже.

Эквиваленты с доказательством:
- **AU20** `activation/exchange.go:75`, `len(locked) == 0` → `< 0`. Код в базе есть ⇒ есть клиент (внешний ключ `ON DELETE CASCADE`). Если клиента удалили между шагами 1 и 2 транзакции, следующий `UPDATE` кода не найдёт строку и вернёт тот же `ErrInvalidCode`. Достижимого различия нет.
- **AU21** `exchange.go:92`, в `UPDATE` кода `client_id = ?` → `(client_id = ? OR true)`. `code_hash` уникален (уникальный индекс), строка одна, её `client_id` и есть тот, что найден на шаге 1.
- **AU51** `middleware/auth.go:143`, убрано `!found`. Заголовок «Bearer» без пробела даёт `scheme == "Bearer"` и пустой токен, его отвергает проверка `token == ""` на строке :147; результат тот же 401.
- **AU56** `handlers/activate.go:46`, убран ранний выход по `ContentLength > 1024`. Тот же `413` с тем же телом даёт `http.MaxBytesReader` (читает не больше лимита); число запросов к БД ноль в обоих случаях. Различие только в объёме прочитанного.
- **AU77** `activate.go:147`, убрано `len(raw.Code) == 0 ||`. `json.Unmarshal` пустого `RawMessage` возвращает ошибку, поэтому `json.Unmarshal(raw.Code, &code) != nil` и так даёт тот же `400`.
- **AU78** `activate.go:153`, `models.NormalizeLabel(label, true)` → `false`. Пустое название при `allowEmpty=false` — ошибка, при `true` — пустая строка; в обоих случаях `deviceLabel` остаётся `""`. Непустые названия от флага не зависят.
- **AU82** `handlers/auth.go:41`, в `Logout` `revoked_at IS NULL` → `(revoked_at IS NULL OR true)`. `RequireAuth` пропускает только неотозванные токены, поэтому к `Logout` отозванный токен не доходит; различие только в гонке двух одновременных `logout` (второй перезапишет время отзыва).
- **AU108** `accounts/codes.go:88–91`, порядок `case d.Used` и `case d.Revoked`. Состояния «использован» и «отозван» одновременно недостижимы: `RevokeCode` отзывает только действующий (неиспользованный) код, `Exchange` гасит только неотозванный.

Значение параметра не наблюдается:
- **AU30** `middleware/auth.go:29`, `extendTimeout` 2 с → 20 с. Тесты задают `extendTimeout` сами (`TestRequireAuthDoesNotWaitLongerThanExtendTimeout`), значение по умолчанию ни на что не влияет в наблюдаемом поведении, кроме длительности ожидания блокировки в бою.
- **AU62** `handlers/activate.go:29`, `defaultActivateTimeout` 5 с → 30 с. Тесты задают `ActivateTimeout` явно; значение по умолчанию наблюдается только как длительность ожидания.
- **AU122** `cmd/tokens/main.go:181`, `logger.Silent` → `logger.Info`. Журнал GORM пишет в стандартный вывод процесса, а не в `out`, который проверяют тесты; запросы `tokens` не содержат секретов (хэши не выбираются, значения запросов — id и имена).
- **AU130** `cmd/tokens/main.go:48`, `operationTimeout` 30 с → 300 с. Значение ограничивает ожидание и в тестах не достигается.

Поведение не требуется:
- **AU44** `middleware/auth.go:99`, `context.WithTimeout(parent, …)` → `context.WithTimeout(context.Background(), …)`. Продлевать ли срок токена, если клиент уже отключился, ни ТЗ, ни безопасность не определяют; тест закрепил бы случайный выбор. В любом случае продление ограничено таймаутом `extendTimeout`.

## Группа others: оговорки в строках others (2026-11-07)

Группа `others` (`mutate_others.py`, 16 мутантов OT1…OT16, пакет `./internal/insights`): `FlagNotes` и `OtherText` в `text.go` и их использование в `Card` (`llm.go`). Первый проход: 14 пойманы, OT15 не компилировался (переписан на `_ = f`), OT3 выжил.

- **OT3** `text.go`, `FlagNotes`: оговорки в обратном порядке (прогноз перед «что не учтено»). Эквивалент: у одного флага не бывает обеих оговорок (`ScopeNote` у разрыва и запаса хода, `ForecastNote` только у сезонного спада), порядок из двух оговорок не наблюдается. Свойство закреплено тестом `TestNoFlagHasBothAScopeNoteAndAForecastNote`: правило с обеими оговорками сделает его красным.

Перепрогон под этот коммит (2026-11-07, цепочка `bl1`, группы по очереди, после каждой `check.sh`): 11 групп, использующих `llm.go` и `text.go` (`advice` 19, `over30` 6, `tplonly` 5, `nomore` 35, `remeasure` 34, `stutter` 44, `pair` 42, `ask` 62, `pay` 82, `3a` 82, `askdatafrom` 109), всего 520. Пойманы 511, выжили 9, все прежние эквиваленты из этого журнала: N3, K43, DF12, DF21, DF36, DF96, O6 (`over30`), P35, P36. Новых выживших нет. Остальные группы не перепрогонялись: они не мутируют `llm.go` и `text.go`, а изменённые тесты (`TestCardAssembly`, `TestCardOnDemoDataset`) только уточнили ожидания (хвост оговорки у строки запаса хода), ни одна проверка не ослаблена. Группа может убиваться этими тестами и не будучи перепрогнана, но убивает она не слабее прежнего.

Группа `sub` (`mutate_sub.py`, 84 мутанта SB1…SB84, подписка клиента; первый прогон и разбор 2026-11-11). Первый проход: 70 пойманы, 4 не компилировались (SB21, SB22, SB49, SB74: переписаны, после чего пойманы), 10 выжили. Семь из десяти убиты новыми тестами: SB33 (нет `Pragma: no-cache`: проверка заголовка в `TestSubscription_EveryProtectedRouteByStatus`), SB61 (нет `FOR NO KEY UPDATE`: `TestSetLocksTheClientRow` читает текст запроса через GORM-callback), SB67 и SB68 (`--client` и `--until` не обязательны: код возврата 2 совпадал, а причина разная; `TestUsageErrorReasons`), SB75 (строка «Было» у `show`: `TestWasLineOnlyForChanges`), SB77 и SB78 (текст ошибки базы в выводе: `TestDatabaseErrorTextIsNeverPrinted` вставляет ошибку в цепочки Row и Raw), и SB49 (`/me` по часам хоста: подтест с часами 2020 года в `TestMe_SubscriptionAndPaymentFields`). Три эквивалента:

- **SB59** `subscription/admin.go`, `Set`: убрана проверка `RowsAffected != 1`. Эквивалент: строка клиента прочитана в той же транзакции под `FOR NO KEY UPDATE` (блокировка снимает гонки), `id` — первичный ключ, поэтому `UPDATE … WHERE id = ?` затрагивает ровно одну строку, а проверка срабатывает только при нарушении этих двух условий. Защитный код оставлен.
- **SB60** `subscription/admin.go`, `Get`: `len(rows) != 1` заменено на `len(rows) == 0`. Эквивалент: выборка по первичному ключу не возвращает больше одной строки, поэтому ветки «больше одной» нет.
- **SB82** `cmd/subscription/main.go`, `clear`: вместо `nil` передаётся `cmd.until`. Эквивалент: `parseArgs` заполняет `until` только для команды `set` (для `clear` флага `--until` нет, тест `TestUsageErrors` проверяет, что `clear --until` — ошибка использования), поэтому у `clear` `cmd.until` всегда `nil`.

Группы `cashgap` и `charts` (графики, 2026-11-12). `mutate_cashgap.py` (54 мутанта CG1…CG54) мутирует `insights/cashgap.go`, который до этого не мутировал никто (группы `ask`, `pay`, `others`, `over30` мутируют `ask.go` и `text.go`, где упомянут `RuleCashGap`); `mutate_charts.py` (207 мутантов) мутирует `reports/charts.go` (CH1…CH111), `known_payments.go` (KP1…KP15), `charts_text.go` (CT1…CT54), `handlers/charts.go` (HD1…HD27) и `overdueBucket` в `receivables.go` (CH82…CH85; на этих границах стоит график). Раннер `charts` сужен до тестов графиков (`-run`). Тест-копия прежней версии `CashGap` (`cashgap_refactor_test.go`) при заведении группы `cashgap` исключался `-skip`: он сравнивал правило с дословной копией и убил бы почти всех мутантов сам, а группа должна мерить обычные тесты. После доказательства неизменности поведения тест удалён, `-skip` убран, результаты группы не изменились.

**cashgap, первый проход:** 47 пойманы, 2 не компилировались (CG1 `cashGapWindowDays-1` ломал размер массива, CG44 оставлял `in` неиспользованной: переписаны), 5 выжили. Закрыто тестами из `cashgap_extra_test.go`: CG6 (минимум не от первого дня: `runCashGap` возвращает самый низкий остаток и когда он положителен, это контракт функции, хотя `CashGap` читает `min` только при разрыве), CG28 (несколько долгов без срока складываются), CG29 (поступление в день 30 покрывает платёж того же дня; за окном не учитывается), CG48 (остаток во фактах флага, факты проверяются целиком). Эквивалент один:

- **CG22** `cashgap.go`: `asOf := bal.AsOf.Time()` заменено на `pay.AsOf.Time()`. Эквивалент: строкой выше цикл отвергает (возвращает `Result{}`) любой отчёт, чей `as_of` не равен `bal.AsOf`, а `pay.AsOf` как раз в этом цикле, поэтому в точке подстановки `pay.AsOf == bal.AsOf`. Защитный код оставлен.

**charts, первый проход:** 171 пойман из 200 компилируемых (85,5%, ниже порога 90%), 7 не компилировались (CH32, CH33, CH101, CH102, KP3, HD19, HD20: неиспользованные переменные или константный индекс; переписаны), 29 выжили. Закрыто тестами из `charts_more_test.go`, `charts_test.go`, `known_payments_test.go`, `router/charts_test.go`:
- CH19 (единственный снимок месяца на первом дне окна), CH43 (подписи осей у потока), CH52, CH54, CH57, CH58, CH59, CH62 (статьи: счётчик, процент от прошлой суммы, порядок при равных суммах, свёртка при ровно `top` статьях, изменение свёртки), CH101, CH102 (счётчики просроченных и без срока различаются у S1: 2 и 5);
- KP8 (несколько платежей без срока), KP3 (переписан);
- CT25 (отрицательный итог расходов: «расходов не было» не пишется), CT30, CT31 (склонение «статья» для 2 и 5), CT32 (статья без прошлого периода), CT37 (долг с нулевой суммой остаётся в корзине), CT42…CT45 и CT51…CT54 (склонения «платёж» и «срок» для 2, 5 и 3, 7);
- HD2 (число 2^64+1 не «заворачивается» в `months=1`), HD23, HD24 (период доходит до потока и расходов).
Три мутанта пережили и первые тесты: CH105 (тест на разные `as_of` был, но имя `TestPaymentsChart…` не входило в `-run` группы: фильтр расширен), CH68 (`Items: nil` виден только на пути «нет данных»: тест на JSON `[]` у всех списков), CH23 (`date = ?` против `date <= ?` без `ORDER BY` различаются только порядком строк, а его выбирает планировщик Postgres: доказать эквивалентность нельзя, тестом порядок не зафиксировать; запрос стал явным: последний снимок клиента `ORDER BY date DESC LIMIT 1`, `as_of` по определению его дата, и мутанты CH22, CH23 убиваются детерминированно). **CT15** (дата снимка у неполного месяца берётся из точки, а не из периода) оказался эквивалентом: у неполного месяца последний снимок и есть `as_of`, то есть `To` периода; избыточный код удалён (не защитный), мутант заменён на «подпись началом месяца» (CT15) и убит. Итог финального полного прогона: **207 из 207 пойманы**; `cashgap` 53 из 54 (эквивалент CG22).

**Перепрогон затронутых существующих мутантов** (вынос сбора платежей в `reports.CollectKnownPayments`, поведение `CashGap` не менялось: тест-копия прежней версии на 4000 случайных входов это доказал, после чего удалён): `pay` P7, P8, P15, P16 и `ask` K9, K17, K38, все семь пойманы.

Всего в журнале 1809 мутантов в 25 группах (`others` 16, `sub` 84, `cashgap` 54, `charts` 207).

**charts, список должников (2026-11-14), CH112…CH159, CT58…CT73, HD28…HD35, правка CH11 (73 мутанта):** 68 пойманы с первого раза, 5 выжили. CH116 (`NoCounterpartyName = ""`) убит после замены в тестах чистки имён константы на литерал «Без названия» (тест сверял константу сама с собой). Четыре эквивалента:
- **CH125** `charts_debtors.go`: срок берётся первым встреченным, а не самым ранним. Эквивалент: строки приходят из `Receivables`, а он сортирует их по просрочке по убыванию (`sortReceivables`), поэтому первая строка контрагента в корзине и есть самая просроченная, то есть с самым ранним сроком. Защитное сравнение оставлено: оно не зависит от порядка входа.
- **CH127** там же: просрочка — первая встреченная, а не наибольшая. Эквивалент по той же причине (первая строка в порядке `sortReceivables` имеет наибольшую просрочку).
- **CH133** `days()` в сортировке: для строки без просрочки возвращается 0, а не −1. Эквивалент: в одной корзине просрочка либо у всех строк `nil` (`no_due_date`, `unknown` с неизвестным `as_of`), либо ни у одной (остальные корзины), смешанных корзин не бывает, и сравнение между `nil` и числом недостижимо.
- **CH155** `utf8.RuneCountInString(s) <= max` → `< max`: при ровно 80 знаках `truncateRunes` берёт `r[:80]`, то есть то же имя; различие только в удалении конечного пробела, а очищенное имя пробелом не кончается.

**«Долги» и срок оплаты (2026-12-04), группа debts (35 мутантов, копия вне репозитория):** 34 пойманы, 1 эквивалент. Часть мутантов (границы «мелкого» долга и «старше 30 дней», отбор по корзине, дата документа дебиторки) выжила с первого раза и убита добавленными тестами.
- **D12** `debts/service.go`: `asOf.After(*r.Due)` → `!asOf.Before(*r.Due)`. Эквивалент: в день срока оба условия дают просрочку 0 дней (`DaysBetween`), а признак «просрочен» требует `overdue > 0`, поэтому результат не меняется; граница «в день срока не просрочен» закреплена тестом `TestOverdueBoundaryAndSumsMatchOldReports` через сумму просрочки.

**«Деньги» и прогноз (2026-12-13/14), копия вне репозитория:** прогноз, отчёты, обработчик, роутер 36 + 4 мутанта, «Кто должен» по возрасту 7, правило «кассовый разрыв» по вердикту прогноза и ответы чата 17, строки выплат собственнику в демо 5 (одна выжила). Выжившие разобраны:
- **D03** `demodata/generate.go`: условие «выплата не позже даты данных» `m.AddDate(0, 0, ownerDrawDay-1).After(AnchorToday)` → `m.AddDate(0, 0, ownerDrawDay).After(AnchorToday)`. Эквивалент на фактических константах: даты данных 29 сентября 2026, день выплаты 25-е; различие было бы только в месяце, где дата данных приходится ровно на 25-е. Тест `TestDemoOwnerDrawsAreOtherMovements` закрепляет число выплат (22) и месяцы первой и последней; при смене даты данных граница проверяется им же.

**«Налоги» (2026-12-14), копия вне репозитория:** пакет `internal/tax`, отчёты `reports/tax.go`, обработчик, загрузка профиля и `/v1/me` (64 мутанта: 63 убиты, 1 эквивалент). Первым прогоном выжили 8 и ещё 4 не были мутантами: три не компилировались, у одного не нашлась строка (переписаны). Из восьми шесть убиты усилением тестов (граница 30 июня, расход до начала года, порядок статей с равной суммой, тип строки «Аванс по УСН», расход с решением пользователя через `EffectiveExpensesSQL`, период по умолчанию `year`), один показал лишнюю ветку: в `Year` статус `future` обнулял прирост, хотя у периода до начала года доходов нет и прирост и так ноль; ветка удалена, а не оставлена ради мутанта; один эквивалент.
- **R03** `reports/tax.go`: ветка `default:` в выборе метки суммы календаря заменена на `case true:`. Эквивалент: все предыдущие `case` выбираются раньше, `case true` достигается ровно тогда, когда достигался бы `default`, то есть при отсутствии суммы без метки оценки.

**«Магазины, отделы, сотрудники» (2026-12-14), копия вне репозитория:** `internal/dimensions`, `internal/stores`, обработчики, `store_id` у «Расходов» (75 мутантов: 74 убиты, 1 эквивалент). Первым прогоном выжили 20 и ещё 3 не были мутантами (не компилировались или не нашлась строка, переписаны). Из двадцати 18 убиты усилением тестов (правила закупки по выручке, коммунальных 80/10/10, налогов 70/30 по оплате труда отделов, веса должностей, число людей по оплате труда месяца и увольнение, диапазоны площади и весов, нулевые доли, день закрытия включается, проверка доли закрытому магазину, откат при сломанной разбивке, окно выручки, число сотрудников магазина, столбцы месяца, строгий формат id, фильтр «Расходов» по HTTP), два эквивалента: ветка увольнения закрытого магазина давала ту же дату, что общая (удалена как лишняя), и S18.
- **S18** `stores/service.go`: из запроса ФОТ убрано условие `a.employee_id IS NOT NULL`. Эквивалент: строки без сотрудника попадают в группу с пустым идентификатором, которая читается как нулевой uuid и в ФОТ людей не входит; условие оставлено, чтобы не гнать лишнюю группу из тысяч строк.


**«Деньги на счёте» и фильтр магазина на «Обзоре» и «Графиках» (2026-12-14), копия вне репозитория:** Go: плашка вердикта и `format.RublesCompact` (12 мутантов), чтение по долям, плитки и обработчики `store_id` (12); Dart: формат сумм, экран и график «Денег» (41), обвязка фильтра (16). Всего 81; эквивалентов нет, выжившие (шесть у плашки, три у плиток, восемь у графика и экрана, три у обвязки фильтра) убиты добавленными тестами, перечень в сообщениях коммитов. Один мутант Go и один Dart были негодными по спецификации (ошибка компиляции или нулевое число вхождений) и переписаны, в счёт убитых не входят.

**Реестр сообщений и вычисляемые тексты (2026-12-14), копия вне репозитория:** Go 49 мутантов (`tax/questions.go` 14, `format.Rate` 3, ядро реестра 11, записи реестра 7, обработчик `/v1/messages` 5, `reports.TaxQuestions` 3, условные строки прогноза 6), Dart 21 (разбор ответа, API, Cubit, карточка, подсказка «Расходов», пояснение прибыли, карточки прогноза, маршрут). Всего 70, эквивалентов нет. Выжили в первом прогоне 3 из Go (основные средства как причина строки, проверка `all=2` у экрана с профилем, период по умолчанию) и 5 из Dart (период и «все» в запросе, пустые карточки прогноза); убиты добавленными тестами. Один мутант Dart был негодным по спецификации (формат кода после `dart format`) и переписан.

**Напоминания и чат из реестра, демо с налоговым профилем, мелкие правки (2026-12-14), копия вне репозитория:** Go 23 мутанта (сообщения-сроки 10, инструмент `get_messages` 5, источник сообщений чата 4, обработчик 3, допустимые экраны 1) и Dart 7 (разбор названия и даты, `ReminderSync`, подключение в `app.dart`); для мелких правок ещё Go 4 («уже сейчас» в тексте вердикта и плашке) и Dart 6 (строка списка чата, две строки названия, дубль «Данные на …»). Всего 40. Выжили в первом прогоне: порядок сроков (мутант с `Order: 0` эквивалентен из-за устойчивой сортировки, заменён на `-i` и убит тестом порядка), осторожный сценарий в источнике чата (убит тестом `cashGapOf`), разбор названия и даты в Dart (убиты тестом модели), экран `deadlines` среди допустимых (убит тестом маршрута). Две ошибки самого прогона: тест `windows_guard_test.go` читает файлы приложения, которых нет в копии `backend`, и «убивал» каждого мутанта пакета `messages`; в двух случаях (порог баннера «без категории» 100 → 101 и допустимость экрана `deadlines`) он был единственным убийцей, их перепрогнали после исправления (тест пропускается без каталога `app`, порог закреплён числом).
Эквиваленты (3): **K19** `handlers/messages_chat.go`: без `messages.ChatFacts(...)` в источник чата попали бы все сообщения экранов «Деньги» и «Расходы», а у них у обоих признак `Chat` включён; различие появится только при записи без `Chat` на этих экранах, свойство держит `TestChatFactsOfOtherCompanies` на уровне реестра. **P4** `forecast.go`: слова «уже сейчас» в тексте осторожного сценария недостижимы: день данных одинаков у всех сценариев (поступления начинаются со следующего дня), поэтому разрыв только в осторожном сценарии всегда начинается позже. **N6** `overview_screen.dart`: `highlights?.asOf` без проверки плиток: у ответа без плиток `asOf` пуст по определению модели `Highlights`.


**Набор магазинов `store_ids` (2026-12-15), копия вне репозитория:** Go 25 мутантов (разбор параметров 7, проверка принадлежности и полный набор в обработчике 4, `reports.WithStores` и SQL долей 8, `stores.Overview` 6) и Dart 70 (выбор в плашке, сверка со справочником, запрос и хранение, плашка, календарь, напоминания, склонение, «вверх», панель «назад»; сводка в сообщениях коммитов). Эквивалент (1): `reports.WithStores` без раннего возврата при пустом наборе: в контекст ляжет пустой список, но `storesFrom` читает его как «набора нет» (`ok && len(ids) > 0`), поэтому `HasStore`, запросы и ответы те же; свойство держит эта проверка длины в `storesFrom`. Выжившие в первом прогоне и убитые новыми тестами: Go `expenseTable`/`effectiveSQL` по первому магазину (`TestExpenseReportsOfAStoreSetAddUp`) и полный набор в «Магазинах» (`TestOverviewStoreSet`); Dart порог кнопки «вверх» в один экран (проверка на 1,5 высоты окна) и применение выбора при каждом нажатии строки плашки (мутант не нашёл строку из-за формата, переписан и убит).

**Правки по замечаниям владельца после просмотра (2026-12-15), копия вне репозитория:** Dart 47 мутантов, 50 прогонов (кнопка «вверх» 4, панель «назад» 3 и 4 на условие симметричных сторон, кромка плашки 6, дорожки водопада 5 и 2 повторных, «назад» к экрану-источнику 7, низ экранов 4, панель названия вкладок 14 и 3 повторных, меню напоминания 1). Первым прогоном выжили 3 и 2 были написаны с неверной строкой: дорожка водопада (цвет заливки и контура, тест проверял только ширины: добавлена проверка цветов), высота панели названия (тест сверял с самой константой: теперь 44 буквально), две строки перенесены по форматированию и перепрогнаны (убиты). Эквивалент (1): **U10** `store_plate.dart`: `reduceMotion ? 0 : rimIntensityAt(parent.value)` → `reduceMotion ? 0 : (parent.value > 0 ? rimIntensityAt(parent.value) : 0.0)`. Эквивалент: `rimIntensityAt` уже возвращает 0 при `progress <= 0`, условие повторяет его; свойство держит тест `rimIntensityAt` (ноль на краях).

**Этап Б: панель «назад», переходы, графики, строка периода «Расходов» (2026-12-15), копия вне репозитория:** Б1 11 мутантов Dart, Б2 23 (Dart), Б3 33 (Dart), Б4 14 Go и 6 Dart. Всего 87, из них убиты 83 без оговорок и 4 эквивалента. Выжившие в первых прогонах убиты усилением тестов (Б2: 8, Б3: 3, Б4: 2), перечень в сообщениях коммитов.
Эквиваленты (4): **Б1** `detail_top_bar.dart`: подпись кнопки без `maxLines: 1`: подпись не длиннее четверти панели, а кнопка вмещает 40%, так что перенос недостижим. **Б3-05** `expenses_widgets.dart` (`DonutPainter`): `break` вместо `continue` после первого закрытого сегмента: каждый следующий сегмент имеет `reveal - drawn` не больше нуля, он тоже пропускается. **Б3-21** `chart_motion.dart`: без ветки нулевой длительности `AnimationController` с нулевой длительностью сам встаёт в конец при `forward`. **Б3-26** `chart_painters.dart` (`grownBar`): без раннего возврата при ходе 1 прямоугольник тот же с точностью до числа с плавающей точкой.

**Режим «Месяц» и панель вкладок (2026-12-16), копия вне репозитория:** Go 12 мутантов (условие «прошлый срок целиком в данных» у месяца и года) и Dart 20 (`ShellFrame`: уход и возврат панели, кривая, длительности, «Уменьшить движение», флаг тестов). Всего 32. Выжили в первом прогоне: кривая (тест проверял середину, где `easeInOutCubic` и линейная совпадают) и перезапуск движения при перестройке с тем же значением; убиты тестами на четверть хода и на перестройку посреди движения. Эквивалент (1): **T16** `shell.dart`: без ветки нулевой длительности `AnimationController.animateTo` с нулевой длительностью сам ставит значение сразу.

**Переходы, ожидание данных, постепенная сборка списков (2026-12-17), копия вне репозитория:** Dart 26 мутантов на итоговом коде (переходы 4, ожидание в `SectionView` 6, `ChunkedColumn` 8, число строк в экранах 5, `RepaintBoundary` 3), все убиты. Эквиваленты: **K9** `chunked_column.dart`: `children: _built.sublist(0, visible)` вместо `_built`: построенных строк не больше показываемых (список очищается при любом обновлении снаружи), код упрощён. **S5, S6, S8, S10, V1, V2, V4** `section_view.dart`: ветки на промежуточном коде (повторное решение при смене зависимостей, проверка `offstage` в слушателе, слушатель по смене анимации, запасная проверка после кадра) недостижимы: `didChangeDependencies` вызывается один раз (проверено печатью), а нулевая длительность маршрута снимает ожидание обычным слушателем статуса; код удалён вместе с мутантами. Значение `statusScreenFade` намеренно не закреплено тестом (настройка вида).

**Плашка магазинов и календарь налогов (2026-12-17), копия вне репозитория:** Dart 66 мутантов (появление плашки на первой загрузке 17, свет плашки 18, листание и карточка календаря 24 и 7 повторных). Убиты все, кроме трёх эквивалентов света: **G5** `store_plate.dart` (`StorePlateGlow`): без `reduceMotion` яркость не обнуляется, но при «Уменьшить движение» часы света не запускаются вовсе (ветка `_run` без пружины), поэтому флаг защитный. **G11** порядок слоёв заливки света обратный: альфа накапливается коммутативно, итог по пикселю тот же. **G18** `shouldRepaint` у рисовальщика фона всегда `false`: перерисовку даёт сам слушатель `repaint`. Выжившие в первых прогонах и что с ними сделано: появление плашки при готовых справочниках и защёлка при пустом ответе (добавлены тесты «новый экран при готовых справочниках» и «закрытый доступ»), подмена яркости света нулём в фоновом рисовальщике (тест на пиксели), размер подачи на границе, накопление смещения жеста и обрезка уходящей сетки календаря (тесты на предел подачи, медленный жест из нескольких шагов и `Clip.hardEdge` во время сдвига).

**Соседний месяц календаря и свет плашки от функции карточки (2026-12-17), копия вне репозитория:** Dart 59 мутантов, все убиты, эквивалентов нет: обрезка и состояние листания 32 (`ClipRect` убран, обрезка не по краю, обрезка движется с подачей, вторая сетка в покое в дереве и под `Offstage`, смещение подачи не сбрасывается, подача не запускается повторно, уходящая сетка исчезает сразу; плюс прежние на жест, направление, длительности и границы), охрана горизонтального сдвига в чужом файле 2 (один из них в обоих прогонах), свет плашки через общую функцию 27 (ход света и его длительность, `gain`, радиус и масштаб интенсивности в вызове, константы и цвет ореола и кромки на стороне карточки, стекло шапки и «Готово», нажатие по отступу, собственный фильтр в файле плашки). Выжил один в основном прогоне календаря: вторая сетка в покое под `Offstage`, искатель сеток не видел не отрисованных виджетов (исправлен `skipOffstage: false`, мутант убит). Не мутант: `_nudge.isAnimating` вместо безусловной формулы даёт смещение 1,7e-15 pt в покое (синус от π), до исправления оно было, поэтому заменено явным нулём.

**Выбор даты при листании календаря и сила света плашки (2026-12-17), копия вне репозитория:** Dart 32 мутанта (17 по `selectedForMonth`, переносу выбора в листании, обновлению данных и выбору по нажатию; 15 по силе света плашки: свои числа вместо `collapseEdgeStrength`, умножение убрано, удвоено или заменено сложением, срез на 1, интенсивность от положения пружины, ход света и его длительность). Убиты все, кроме одного эквивалента: **S12** `tax_calendar_screen.dart` (`_shift`): без проверки `_months.contains(next)` месяц вышел бы за окно, но вызвать `_shift` вне окна нечем: стрелка отключена на краю, а свайп спрашивает `canBack`/`canForward`, считаемые по той же `_months`; проверка защитная (та же была и в прежнем коде).

**Плашка магазинов: откат стекла и сила света по размеру карточки (2026-12-17), копия вне репозитория:** Dart 20 мутантов (возврат к 1,8 и свои числа 1,8, 0,63 и 1,5 вместо констант, составы `collapseEdgeBase` и `collapseEdgeStrength` в `storeGlowPeakIntensity`, интенсивность от положения пружины и без формы хода, свечения без `specs` и игнор `specs` в общей функции, цифры списка свечений, отступ шапки, ход света, его длительность и форма кривой), все убиты, эквивалентов нет; один (подстановка `edgeIntensityAt` без импорта) не компилировался и убит компилятором, то есть чистых 19.

**Плашка магазинов: свет позади формы, масштаб ореола по высоте (2026-12-17), копия вне репозитория:** Dart 19 мутантов (кромка возвращена или игнорируется, масштаб убран, от ширины, обратное отношение, свой литерал вместо `collapseCardHeight`, граница масштаба и отсутствие верхней, размытие, распространение и alpha в общей функции, значения по умолчанию, ореол внутрь, свечения и интенсивность плашки), все убиты, эквивалентов нет. В первом прогоне выжили два (масштаб распространения и масштаб alpha): плашка и карточка в тесте шли через одну и ту же мутированную функцию; добавлена независимая запись кадра плашки в тесте, оба убиты.

**Скрипты потока разработки (2026-12-18), копия вне репозитория:** `scripts/prepush` 18 мутантов (все убиты; два выживших усилены: отказ при отсутствующей базе и пуш в ветке «можно»; один оказался эквивалентом: «пуш в пустом диапазоне» заменял его на пуш в ветке «можно»), `scripts/ci_local` 32 мутанта (все убиты), `run_all.sh --overnight` 21 мутант (убиты все, кроме одного эквивалента), `run_on_phone.sh --pilot` и `preflight_env.py pilot` 32 мутанта (все убиты). В первых прогонах выжили 5 мутантов `--pilot`: утечка строки подключения без пароля в журнале и id клиента на экране не были покрыты (добавлены тесты), три мутанта промахнулись по тексту в раннере (замена попадала в первое совпадение: проверку demo-id и secretscan-блок, и код печатался уже после сброса `ISSUED_CODE`), мутанты переписаны на уникальный текст, перепрогон убил все. Эквивалент: **O4** `run_all.sh` (`--overnight`): без `chmod 600 "$OV_LOG"` журнал всё равно создаётся с правами 600, потому что файл заводится под `umask 077`; лишний `chmod` нужен только если файл с таким именем (метка времени до секунды) уже существует с более широкими правами, это защитная мера, она оставлена.

<!-- mutate:flutter_shards 2026-12-19 -->
**scripts/flutter_shards.py (разбиение тестов Flutter) (2026-12-19), единый раннер `mutate.py`, копия вне репозитория:** Python 19 (убито 18, эквивалентов 1).
Эквиваленты (1): **F18** `scripts/flutter_shards.py`: объединение частей строится из shard_files, где файл с двумя владельцами не попадает ни в одну часть, а потерянного файла быть не может: assign даёт каждому файлу хотя бы одного владельца (часть «*»); оба случая уже называются раньше (дубль: «назван сразу в частях», пустая часть); проверка оставлена как защитная на случай правки assign или shard_files.

<!-- mutate:ci_flutter 2026-12-19 -->
**ci.yml: части Flutter и итоговое задание (2026-12-19), единый раннер `mutate.py`, копия вне репозитория:** прочие 15 (убито 15).

<!-- mutate:prepush 2026-12-19 -->
**scripts/prepush (2026-12-19), единый раннер `mutate.py`, копия вне репозитория:** bash 18 (убито 18).

<!-- mutate:pin_rules 2026-12-19 -->
**Dart: правила своего кода входа (pin_rules.dart) (2026-12-19), единый раннер `mutate.py`, копия вне репозитория:** Dart 9 (убито 8, не компилируются 1).

<!-- mutate:mutate_self 2026-12-19 -->
**Единый раннер мутаций (mutate.py) (2026-12-19), единый раннер `mutate.py`, копия вне репозитория:** Python 32 (убито 32).

<!-- mutate:listen 2026-12-19 -->
**Группа listen: привязка сервера к 127.0.0.1 (2026-12-19), единый раннер `mutate.py`, копия вне репозитория:** Go 16 (убито 16).

<!-- mutate:demoenrich 2026-12-19 -->
**Демо-клиент: налоговый профиль и магазины (demoenrich, сброс демо, отчёт seeddemo) (2026-12-19), единый раннер `mutate.py`, копия вне репозитория:** Go 24 (убито 22, эквивалентов 2).
Эквиваленты (2): **E7** `backend/internal/demoenrich/enrich.go`: у демо-клиента всегда есть и доходы, и расходы; расходы без доходов в проверке «есть ли что делить» недостижимы, а пустой клиент отвергается тем же условием. **S6** `backend/internal/demodata/seed.go`: доли уходят каскадом при удалении строк доходов и расходов (внешние ключи income_id и expense_id с ON DELETE CASCADE); явное удаление ничего не добавляет к результату.

<!-- mutate:tplonly 2026-12-19 -->
**Группа tplonly: TemplateOnly у фраз (2026-12-19), единый раннер `mutate.py`, копия вне репозитория:** Go 5 (убито 5).

<!-- mutate:check_claude_md 2026-12-19 -->
**scripts/check_claude_md.py (охрана сокращённого CLAUDE.md) (2026-12-19), единый раннер `mutate.py`, копия вне репозитория:** Python 9 (убито 9).

**scripts/ci_local на едином раннере (2026-12-19), копия вне репозитория:** описание `specs/ci_local.json` на 32 мутанта перенесено со старого скрипта (там 2026-12-18 были убиты все 32). Новым раннером перепрогнаны C1–C8: 7 убито, **C3** (`git diff --name-only --cached` заменён на `true`) выжил и записан эквивалентом: `git diff <ref>` сравнивает рабочее дерево с ref и сам включает проиндексированные файлы, а тест `test_staged_file_counts` закрепляет, что проиндексированный файл учитывается. Прежний прогон считал C3 убитым; чем, не выяснено (повторная проверка на копии: тест проходит и на мутанте). Остальные 24 новым раннером не перепрогонялись (один мутант идёт около 3 минут), поэтому `--record` для этой группы не вызывался.

<!-- mutate:history_check 2026-12-20 -->
**scripts/history_check.py (2026-12-20), единый раннер `mutate.py`, копия вне репозитория:** Python 31 (убито 31).

<!-- mutate:push_all 2026-12-20 -->
**scripts/push_all (2026-12-20), единый раннер `mutate.py`, копия вне репозитория:** bash 30 (убито 30).

<!-- mutate:demo_facts 2026-12-20 -->
**app/integration_test/tools/demo_facts.py (2026-12-20), единый раннер `mutate.py`, копия вне репозитория:** Python 31 (убито 31).

<!-- mutate:hook_gotest 2026-12-20 -->
**.claude/hooks/require-go-checks.sh: шаг go test (2026-12-20), единый раннер `mutate.py`, копия вне репозитория:** bash 5 (убито 5).

<!-- mutate:hook_faillog 2026-12-20 -->
**.claude/hooks/require-go-checks.sh: журнал упавшего шага (2026-12-20), единый раннер `mutate.py`, копия вне репозитория:** bash 18 (убито 18).

<!-- mutate:client_profile 2026-12-21 -->
**Профиль клиента: режим налогов, магазины по виду бизнеса, /me, команда, посев (2026-12-21), единый раннер `mutate.py`, копия вне репозитория:** Go 46 (убито 46). Девять мутантов (TX1, ST1–ST4, DE2, IM2, CP2, CP3) в исходной форме не компилировались (неиспользованные импорт или переменная) и перезапущены в компилируемой форме с условием `&& false` или `|| true` либо заменой вызова. После блока 3а (`Supports` переехал в `internal/tax`, чтение профиля идёт через `TaxTimeline`) перепрогнаны все 46 и 8 мутантов группы `client_profile_nf`, двенадцать мутантов (CP1–CP3, CP7, CP16–CP18, CP20, TX1, ME1, CM1, CM2) перенацелены на новые места кода.

<!-- mutate:client_profile_nf 2026-12-21 -->
**Профиль клиента: чтение без «record not found» (2026-12-21), единый раннер `mutate.py`, копия вне репозитория:** Go 8 (убито 8).

<!-- mutate:balance_breakdown 2026-12-21 -->
**Состав остатка: счёт, деньги в пути, касса (2026-12-21), единый раннер `mutate.py`, копия вне репозитория:** Go 19 (убито 19).

<!-- mutate:tax_periods 2026-12-21 -->
**Налоговый профиль с историей «с даты»: отрезки, УСН «доходы», гейт режима, команда периодов (2026-12-21), единый раннер `mutate.py`, копия вне репозитория:** Go 45 (убито 44, эквивалентов 1).
Эквиваленты (1): **TP5** `backend/internal/tax/periods.go`: для окна без дней (to раньше from) цикл по периодам всё равно отбрасывает каждый отрезок проверкой start.After(end): start не раньше from, end не позже to, значит start позже end; свойство держит TP8 вместе с тестом TestSegmentsCutTheWindow, а ранний выход оставлен как явное условие.

<!-- mutate:tax_income_ui 2026-12-21 -->
**Dart: экраны «Налоги» при режиме «доходы» (2026-12-21), единый раннер `mutate.py`, копия вне репозитория:** Dart 12 (убито 12).

<!-- mutate:balance_breakdown_ui 2026-12-21 -->
**Dart: карточка «Состав денег» на экране «Деньги на счёте» (2026-12-21), единый раннер `mutate.py`, копия вне репозитория:** Dart 10 (убито 10).

<!-- mutate:import1c_core 2026-12-21 -->
**Загрузчик 1С (internal/import1c): даты, вид документа, шлюз сверки, цель записи, Replace, категории, сверка, ядро расчёта (2026-12-21), единый раннер `mutate.py`, копия вне репозитория:** Go 83 (убито 81, эквивалентов 2).
Эквиваленты (2): **L18** `backend/internal/import1c/load.go`: пересчёт срока это SQL-запрос: его ошибка отменяет транзакцию PostgreSQL, и следующий же запрос Replace (чтение записанного) падает с «транзакция прервана», так что загрузка в любом случае не завершается успехом и откатывается; проверка ошибки оставлена как явная защита, свойство держит TestReplaceFailsWhenTheTermRecomputeFails. **E12** `backend/internal/import1c/engine.go`: все вызывающие отсекают ноль выше (cash и fifoOnly возвращаются при a == 0, emitPaid при amt == 0, возврат при rem <= 0, авансы при ad.amt > 0), поэтому защита в flow избыточна; свойство «нулевых потоков нет» закреплено тестом TestEngineNeverEmitsZeroAmounts.

<!-- mutate:real_client_identity 2026-12-21 -->
**Блок 2, шаг 1: вид клиента, роль базы, журнал загрузок и защита от записи в настоящего клиента (2026-12-21), единый раннер `mutate.py`, копия вне репозитория:** Go 46 (убито 44, эквивалентов 2).
Эквиваленты (2): **I3** `backend/internal/dbidentity/dbidentity.go`: Limit(2) только ограничивает число читаемых строк: при двух и более строках результат тот же (len(rows) >= 2 даёт ту же ошибку), при нуле и одной строке разницы нет; схема допускает не больше одной строки (PK и CHECK id = 1), так что «больше двух» недостижимо; свойство «две строки отвергаются» держит TestReadRefusesMoreThanOneRow. **S3** `backend/internal/demodata/seed.go`: явный вид demo при создании клиента дублирует значение по умолчанию колонки (default:demo); результат тот же, свойство «по умолчанию demo» закреплено TestClientKindDefaultsToDemoAndIsLimited и мутантом K1.

<!-- mutate:loadclient 2026-12-21 -->
**Блок 2, шаги 2–3: loadclient, защиты записи настоящего клиента (2026-12-21), единый раннер `mutate.py`, копия вне репозитория:** Go 80 (убито 56, не компилируются 6, выжило без объяснения 18).
Не разобраны (18): **F5** Дифф: появление суммы при нуле не замечается, **F8** Дифф: процент не округляется вверх, **F9** Дифф: месяцы только из прежних данных, **F10** Дифф: порядок месяцев не определён, **B7** Копия: каталоги годятся, **U5** Запись: откат сравнивается с последней, а не с самой поздней, **U17** Запись: отпечаток любой длины, **U18** Запись: блокировка клиента не берётся, **S2** Статус: журнал без ограничения клиента, **K9** Команда: отказ защиты даёт код 2, **K10** Команда: ставка не обязательна, **K12** Команда: путь конфига в репозитории разрешён, **L2** load: отключение копии для любой роли, **L3** load: пробный прогон требует копию, **L7** load: шлюз сверки не проверяется, **L9** load: контроль не откатывает запись, **L10** load: отчёт загрузки с правами 644, **L11** load: окно с первого января первой проводки заменено на второй год.

<!-- mutate:loadclient 2026-12-22 -->
**Блок 2, шаги 2–3: loadclient, защиты записи настоящего клиента (2026-12-22), единый раннер `mutate.py`, копия вне репозитория:** Go 84 (убито 80, эквивалентов 4).
Эквиваленты (4): **F5** `backend/internal/loadclient/loadclient.go`: при base == 0 делитель не используется, а условие delta*100 > 0 истинно всегда: was != now, значит delta > 0; ветка base == 0 дублирует его как защита (pct считается отдельно с проверкой base != 0); свойство «новая сумма при нуле это изменение с процентом 100» закреплено TestDiffClosedMonths; один раз в общем прогоне мутант был убит случайно: тест подтверждения брал верхний регистр кода как «неверный», а у UUID из одних цифр он совпадает с верным (тест исправлен, три одиночных прогона мутанта выжили). **B7** `backend/internal/loadclient/loadclient.go`: каталог с именем *.sql отсекает и проверка info.Mode().IsRegular() ниже: IsDir в первом условии дублирует её; свойство «каталог не копия» закреплено TestBackupFresh (каталог sub.sql). **L8** `backend/cmd/loadclient/load.go`: loadclient.Run проверяет клиента ещё раз внутри транзакции (CheckClient под блокировкой) и отказывает теми же ошибками с тем же кодом 1; проверка в команде нужна только чтобы отказать до чтения книги и сверки; свойство «чужой и несуществующий клиент отвергаются» закреплено TestLoadRefusesInvalidClientsAndPaths. **L10** `backend/cmd/loadclient/load.go`: после записи writePrivate вызывает os.Chmod(tmp, 0o600) до переименования: итоговые права 600 при любом режиме WriteFile и umask; свойство закреплено TestReportIsPrivateAndHasNoNames.

<!-- mutate:import1c_core 2026-12-22 -->
**Загрузчик 1С (internal/import1c): даты, вид документа, шлюз сверки, цель записи, Replace, категории, сверка, ядро расчёта (2026-12-22), единый раннер `mutate.py`, копия вне репозитория:** Go 83 (убито 81, эквивалентов 2).
Эквиваленты (2): **L18** `backend/internal/import1c/load.go`: пересчёт срока это SQL-запрос: его ошибка отменяет транзакцию PostgreSQL, и следующий же запрос Replace (чтение записанного) падает с «транзакция прервана», так что загрузка в любом случае не завершается успехом и откатывается; проверка ошибки оставлена как явная защита, свойство держит TestReplaceFailsWhenTheTermRecomputeFails. **E12** `backend/internal/import1c/engine.go`: все вызывающие отсекают ноль выше (cash и fifoOnly возвращаются при a == 0, emitPaid при amt == 0, возврат при rem <= 0, авансы при ad.amt > 0), поэтому защита в flow избыточна; свойство «нулевых потоков нет» закреплено тестом TestEngineNeverEmitsZeroAmounts.

<!-- mutate:golden_check 2026-12-22 -->
**scripts/golden_check.py: охрана эталонных сценариев (2026-12-22), единый раннер `mutate.py`, копия вне репозитория:** Python 48 (убито 43, эквивалентов 5).
Эквиваленты (5): **A9** `scripts/golden_check.py`: rel в EXEMPT возможен только у файла в корне, а у него rel совпадает с name: условие name in EXEMPT истинно на тех же файлах плюс вложенные с тем же именем; вложенных MANIFEST.sha256 и CHANGES.md у сценариев нет, а вложенный .DS_Store попадает под оба условия. **A28** `scripts/golden_check.py`: rel_root это путь каталога сценариев (backend/internal/golden/scenarios); файлов с тем же префиксом без слэша (scenarios2/…) в репозитории нет, граница по слэшу защитная. **A36** `scripts/golden_check.py`: при пустом журнале problems() непуст («нет ни одной записи»), поэтому условие last_entry(...) is not None избыточно. **A44** `scripts/golden_check.py`: scan() обходит каталоги и файлы по алфавиту, поэтому словарь уже отсортирован; sorted в render защитный на случай другого источника словаря. **A46** `scripts/golden_check.py`: порядок обхода влияет только на порядок вставки в словарь, а render сортирует, и сверка идёт по множеству имён.

<!-- mutate:golden 2026-12-22 -->
**Эталонные сценарии: раннер, база и команда (2026-12-22), единый раннер `mutate.py`, копия вне репозитория:** Go 78 (убито 72, эквивалентов 6).
Эквиваленты (6): **L2** `backend/internal/golden/golden.go`: пустой id отвергается и без своего условия: имя каталога не бывает пустым, поэтому sc.ID != filepath.Base(dir) истинно для пустого id; свойство закреплено TestLoadValidatesScenarioFiles. **M3** `backend/internal/golden/golden.go`: без разделителя strings.Cut возвращает путь пустым, и следующее условие path == "" отвергает строку так же; свойство закреплено TestManifestParsing. **R11** `backend/internal/golden/golden.go`: порядок нужен только для ключа кэша отчётов: без сортировки один набор параметров в случайном порядке карты даёт разные ключи, то есть лишний вызов отчёта вместо кэша; числа те же. **C7** `backend/internal/golden/golden.go`: нулевая дата, оставшаяся после неразобранной строки, отвергается clientprofile.SetPeriod (дата начала раньше допустимой) тем же отказом и откатом транзакции; своё сообщение раннера только точнее. **B9** `backend/internal/golden/golden.go`: первая загрузка нового клиента не имеет прежней отсечки, и защита от отката (AllowOlder) в ней не срабатывает ни с флагом, ни без; повторных загрузок в формате сценария пока нет (раздел 8 docs/design/golden-clients.md). **P5** `backend/internal/golden/golden.go`: без проверки ok отсутствующий ключ даёт nil, и следующий шаг пути или последний switch по типу возвращает ошибку «не число» или «выходит за пределы»: отказ тот же, меняется только текст.

<!-- mutate:tax_year_rule 2026-12-22 -->
**Налоговый период год: ставка на конец периода, зачёт авансов, переплата, один объект в году (2026-12-22), единый раннер `mutate.py`, копия вне репозитория:** Go 23 (убито 23).

<!-- mutate:tax_overpaid_ui 2026-12-22 -->
**Dart: излишек ранее исчисленных авансов на экранах «Налоги» (2026-12-22), единый раннер `mutate.py`, копия вне репозитория:** Dart 14 (убито 14).

<!-- mutate:tax_periods 2026-12-22 -->
**Налоговый профиль с историей «с даты»: отрезки, УСН «доходы», гейт режима, команда периодов (2026-12-22), единый раннер `mutate.py`, копия вне репозитория:** Go 40 (убито 39, эквивалентов 1).
Эквиваленты (1): **TP5** `backend/internal/tax/periods.go`: для окна без дней (to раньше from) цикл по периодам всё равно отбрасывает каждый отрезок проверкой start.After(end): start не раньше from, end не позже to, значит start позже end; свойство держит TP8 вместе с тестом TestSegmentsCutTheWindow, а ранний выход оставлен как явное условие.

<!-- mutate:import1c_vat_cards 2026-12-22 -->
**Загрузчик: НДС дохода по документам и доход по картам на дату поступления (2026-12-22), единый раннер `mutate.py`, копия вне репозитория:** Go 46 (убито 45, эквивалентов 1).
Эквиваленты (1): **VC2** `backend/internal/import1c/engine.go`: при t равном amt формула даёт vat·amt/amt с прибавкой половины amt и делением нацело: (vat·amt + amt/2) / amt = vat, потому что amt/2 меньше amt; ранний возврат только ускоряет частый случай и оставлен явным условием; свойство держит TestTheSameVATTotalComesOutWhateverTheOrderOfPayments.

<!-- mutate:tax_vat_income 2026-12-22 -->
**Налог УСН: доход без НДС плательщика, статус НДС на дату поступления (2026-12-22), единый раннер `mutate.py`, копия вне репозитория:** Go 13 (убито 13).

<!-- mutate:tax_vat_income_ui 2026-12-22 -->
**Приложение: доход УСН до и после НДС (2026-12-22), единый раннер `mutate.py`, копия вне репозитория:** Dart 12 (убито 12).

<!-- mutate:loadclient_closed_schema 2026-12-23 -->
**Блок 2: loadclient, закрытый месяц С8, непроверенные месяцы, проверка и обновление схемы (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Go 33 (убито 33). С первого прогона (27 убиты) выжили CT1 (пустое значение флага отвергалось вторым путём: тест теперь проверяет текст отказа «закрытый бухгалтером»), CT9 (отчёт загрузки не проверялся на названия месяцев) и CT19 (перечень недостающего в схеме не доходил до границы восьми: тест теперь роняет двенадцать таблиц); CT16, CT17 и CT33 не компилировались и переписаны. Весь набор перепрогнан целиком после правок, убиты все 33.

<!-- mutate:margin_core 2026-12-23 -->
**Валовая прибыль: расчётное ядро internal/margin (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Go 28 (убито 28).

<!-- mutate:margin_stores 2026-12-23 -->
**Валовая прибыль: отчёты магазинов и демо-посев (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Go 28 (убито 28). С первого прогона выжил MS7 (последний день окна в месяцах карточки не проверялся): добавлен тест `TestStoreCardMarginMonthsIncludeTheLastDayOfTheWindow`; MD11 не компилировался (`days` не использовался), переписан. Оба перепрогнаны выборочно и убиты, остальные 26 убиты с первого прогона.

<!-- mutate:margin_ui 2026-12-23 -->
**Валовая прибыль (приложение): модели, форматы, карточки «Магазины» и «Магазин» (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Dart 24 (убито 24). MU11 не компилировался (снятая проверка `null` внутри карточки ломает приведение типа), заменён на «строка магазина без данных не пропускается» и убит новым тестом на магазин без себестоимости в списке; остальные 23 убиты с первого прогона.

<!-- mutate:money_card_transit 2026-12-23 -->
**Движение денег: оплаты картами, ещё не на счёте, отдельным полем (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Go 7 (убито 7). С первого прогона выжил MT6 (суммирование оплат картами по месяцам не проверялось): добавлен тест `TestMoneyFlowSumsCardsInTransitAcrossMonths`; MT7 не компилировался (повторный `case`), переписан на «выплаты кассы включают деньги в пути». Оба перепрогнаны выборочно и убиты, остальные 5 убиты с первого прогона.

<!-- mutate:money_card_transit_ui 2026-12-23 -->
**Движение денег (приложение): строка оплат картами, ещё не на счёте (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Dart 7 (убито 7).

<!-- mutate:client_rules 2026-12-23 -->
**Блок 2, шаги 4–5: файл правил категорий клиента, признак учёта категории, доли, rules-suggest (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Go 70 (убито 70). С первого прогона SH7 не компилировался (после замены остался неиспользуемый импорт `strings`): мутант переписан на условие с несуществующим префиксом, перепрогнан, убит. SH8 (порядок подсказок при равных суммах) выжил: тестов на равные суммы не было, добавлен `TestSuggestionsWithEqualAmountsAreOrderedByKey`, перепрогнан, убит. Мутантов, не покрытых тестом, и эквивалентов нет; часть мутантов (`classOfDebitWith(nil, …)`, `incomeCategory` на путях 62, 91 и «общая статья») убивают отдельные сценарии `clientrules_engine_test.go`.

<!-- mutate:prepush_gotest 2026-12-23 -->
**scripts/prepush: шаг 7 (весь go test перед пушем) (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** bash 22 (убито 22).

<!-- mutate:hook_budget 2026-12-23 -->
**хук коммита: сумма лимитов шагов меньше таймаута хука (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** прочие 10 (убито 10).

<!-- mutate:client_rules_91 2026-12-23 -->
**Блок 2: правила клиента на пути счёта 91 и подсказки «Прочее» (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Go 18 (убито 18). С первого прогона выжили O8 (пробелы по краям статьи), O14 (нулевая сумма) и O18 (вертикальная черта в названии), а O15 не компилировался (лишний импорт `strings`); закрыты тестами `TestOtherArticlesMergeKeysThatDifferOnlyByEdgeSpaces`, `TestOtherSuggestionsSkipArticlesWithoutPositiveAmount`, `TestRulesSuggestEscapesTheTableSeparatorInAnOtherArticle` и переписанным O15; перепрогон O8, O14, O15, O18: убиты.

<!-- mutate:income_runner 2026-12-23 -->
**Слой 1: запускатель шага «Налоги» на УСН «доходы» и разбор DEMO_INCOME_CLIENT_ID (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** прочие 19 (убито 19).
С первого прогона выжили IR9 (код ответа эталона) и IR11 (отзыв токенов после шага); закрыты проверкой точных строк в `test_run_all_income.py`.

<!-- mutate:income_demo 2026-12-23 -->
**Второй выдуманный демо-клиент на УСН «доходы» (seeddemo --income-client) (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Go 13 (убито 11, эквивалентов 2).
С первого прогона выжили IC6, IC9 и IC10; IC6 убит новым тестом (профиль удалён, повтор добавляет «доходы»), IC9 и IC10 записаны эквивалентами.
Эквиваленты (2): **IC9** настоящий клиент с этим именем отвергается раньше: demodata.SeedAs вызывает findOrCreateClient, который возвращает ErrNotDemoClient для kind real, и SeedIncomeClient выходит с этой ошибкой до транзакции; повторная проверка внутри транзакции защитная (гонка с переименованием), свойство держит TestSeedIncomeClientRefusesARealClientWithThatName; **IC10** после SeedAs клиент с этим именем существует (создан или найден), пустой результат возможен только при удалении клиента между двумя действиями одной команды; условие защитное, закрепить его без гонки нельзя

<!-- mutate:tax_income_step 2026-12-23 -->
**Слой 1: шаг «Налоги» на УСН «доходы» (walkTaxOf), охрана от прохода мимо (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Dart 11 (убито 7, эквивалентов 4).
С первого прогона выжили семь: IW5, IW6, IW7 убиты тестами с одинаково искажённым эталоном и приложением (формула, округление половины вверх, «к уплате» равно налогу; для этого у `TaxFixture` появился необязательный `spoilOverview`), IW2, IW9, IW10, IW11 записаны эквивалентами.
Эквиваленты (4): **IW2** проверка отсутствия подписи «доходов минус расходы» защитная: приложение показывает ровно одну подпись блока, а положительная проверка подписи «доходов» (IW1) уже падает на экране с другой; экран с обеими подписями фикстурами не получить; **IW9** точный текст шага «2. Налог X от доходов» сверяется с экраном расчёта, который строит фикстура из того же режима; расхождения между шагом и экраном без правки самого экрана не воспроизвести, в живом слое 1 проверка сверяет с настоящим приложением; **IW10** отсутствие «Минимальный налог» на экране расчёта «доходов» защитное: экран расчёта строится из одного режима, и показ шага «2. Налог … от доходов» исключает показ экрана «доходы минус расходы»; в живом слое 1 проверка сверяет с настоящим приложением; **IW11** отсутствие шага «2. Расходы по учёту» на экране расчёта «доходов» защитное по тем же причинам, что IW10

<!-- mutate:client_rules_advances 2026-12-23 -->
**Блок 2: категория непогашенных авансов поставщикам в файле правил клиента (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Go 12 (убито 12).

<!-- mutate:e2e_leave_session 2026-12-23 -->
**Слой 1–5: упавший слой выходит из сессии, токен не остаётся (e2eLayer, leaveSession) (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Dart 7 (убито 7).

<!-- mutate:mutate_self 2026-12-23 -->
**Единый раннер мутаций (mutate.py) (2026-12-23), единый раннер `mutate.py`, копия вне репозитория:** Python 40 (убито 40).

<!-- mutate:storesales_gen 2026-12-24 -->
**Генератор синтетических отчётов продаж магазинной базы (gen_synthetic.py) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Python 20 (убито 18, эквивалентов 2).
Эквиваленты (2): **G10** `backend/tools/storesales/gen_synthetic.py`: цена в строке дня: строки дня пишутся с price=None (`_write_row(..., None, s, None, day_row=True)`), поэтому `None if (day_row or price is None)` и `None if price is None` дают одно значение; свойство «у строки дня цены нет» закреплено тестом test_layout_a_header_and_totals. **G11** `backend/tools/storesales/gen_synthetic.py`: единица в строке дня: вызов для строк дня всегда передаёт unit=None (`_write_row(..., None, s, None, day_row=True)`), поэтому `unit` и `None if day_row else unit` дают одно значение; ветка оставлена как защита от вызова с единицей, свойство «у строки дня раскладки Б единицы нет» закреплено тестом test_layout_b_header_and_unit_column.

<!-- mutate:storesales_parse 2026-12-24 -->
**Разборщик отчёта продаж магазинной базы (storesales.py) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Python 56 (убито 54, эквивалентов 2).
Эквиваленты (2): **P48** `backend/tools/storesales/storesales.py`: права файла при создании временного файла: окончательные права задаёт `os.chmod(path, 0o600)` после замены, поэтому итоговый режим тот же (0o600); оба вызова это пояснённый запас (временный файл не должен быть читаем другим даже мгновение), итоговый режим закреплён тестом test_parse_writes_private_file_without_names, а при удалении обоих вызовов мутант убивается. **P49** `backend/tools/storesales/storesales.py`: после замены файла права не выставляются повторно: файл уже создан с 0o600 в os.open, и os.replace сохраняет режим; итоговый режим закреплён тестом test_parse_writes_private_file_without_names (при удалении обоих вызовов режим зависит от umask и тест падает).

<!-- mutate:storesales_go 2026-12-24 -->
**Чтение файла продаж магазинной базы и свёртка по дням (internal/storesales) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Go 31 (убито 28, эквивалентов 3).
Эквиваленты (3): **S14** `backend/internal/storesales/storesales.go`: лишняя строка сверх шапки: при `>` вместо `>=` одна лишняя строка успевает добавиться, но затем итоговая проверка `len(f.Lines) != m.Lines` отвергает файл с тем же результатом; проверка в цикле защитная (не даёт срезу расти без предела при файле длиннее шапки) и по результату не отличима, свойство «строк больше шапки это ошибка» закреплено тестом TestReadRejects. **S21** `backend/internal/storesales/storesales.go`: неточная дата: time.Parse с макетом 2006-01-02 принимает только каноническую запись (две цифры месяца и дня, существующий день), поэтому сравнение с обратным форматированием лишь защитное; свойство закреплено случаями «дата шапки» и «неверная дата строки» в TestReadRejects. **S32** `backend/internal/storesales/storesales.go`: предел длины строки: он только ограничивает память при мусорном файле; слишком длинная строка и без предела не проходит строгий разбор (неизвестное поле, ErrFormat), поэтому по результату оба случая неотличимы (ErrFormat), а меньший предел не действует вовсе: Scanner берёт большее из предела и начальной ёмкости буфера (64 КБ); проверка защитная и закреплена тестом TestTooLongLine.

<!-- mutate:sales_source_models 2026-12-24 -->
**Блок 6, шаг 2: таблицы источников и дней продаж магазинной базы (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Go 29 (убито 28, эквивалентов 1).
Эквиваленты (1): **D29** `backend/internal/models/sales_source.go`: каскад по клиенту у источника: при удалении клиента сначала каскадом уходят его магазины, а источник и дни продаж уходят каскадом по магазину (D16 и D17 это держат), поэтому к моменту проверки внешнего ключа источника на клиента строк уже нет; наблюдаемое поведение то же. Свойство «удаление клиента убирает его источники и дни» закреплено TestSourceCascades.

<!-- mutate:sales_mode_stores_ui 2026-12-24 -->
**Dart: экраны «Магазины» и «Магазин» при выручке из продаж баз (method = sales) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Dart 24 (убито 24).

<!-- mutate:sales_mode_stores 2026-12-24 -->
**Блок 6, шаг 3: выручка магазинов источника из продаж баз (stores.Service) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Go 29 (убито 26, эквивалентов 3).
Эквиваленты (3): **W10** `backend/internal/stores/service.go`: отбор по клиенту в запросе продаж: результат запроса группируется по store_id и дальше используется только через магазины этого клиента (loadStores отбирает их по client_id), поэтому строки чужих магазинов в ответ не попадают и итоги не меняются; отбор защитный (глубина защиты, индекс по клиенту и дню), изоляцию клиентов закрепляет TestSalesModeFilterAndIsolation. **W12** `backend/internal/stores/service.go`: отбор по клиенту в запросе продаж: результат запроса группируется по store_id и дальше используется только через магазины этого клиента (loadStores отбирает их по client_id), поэтому строки чужих магазинов в ответ не попадают и итоги не меняются; отбор защитный (глубина защиты, индекс по клиенту и дню), изоляцию клиентов закрепляет TestSalesModeFilterAndIsolation. **W23** `backend/internal/stores/service.go`: отбор по клиенту в запросе продаж: результат запроса группируется по store_id и дальше используется только через магазины этого клиента (loadStores отбирает их по client_id), поэтому строки чужих магазинов в ответ не попадают и итоги не меняются; отбор защитный (глубина защиты, индекс по клиенту и дню), изоляцию клиентов закрепляет TestSalesModeFilterAndIsolation.

<!-- mutate:sales_loader_core 2026-12-24 -->
**Блок 6, шаг 4: загрузка продаж магазинных баз (internal/loadclient/sales.go) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Go 70 (убито 66, эквивалентов 4).
Эквиваленты (4): **L10** `backend/internal/loadclient/sales.go`: нулевое время это 1 год, его отвергает y < 2000; отдельная проверка нулевого значения только поясняет намерение. **L35** `backend/internal/loadclient/sales.go`: прежние дни нужны только для поиска по дням файла (have[t.Day]); лишние дни после конца файла в карте не читаются, верхняя граница лишь сокращает чтение. **L41** `backend/internal/loadclient/sales.go`: у нуля newest последняя дата файла не раньше него, условие Before ложно и без проверки IsZero. **L71** `backend/internal/loadclient/sales.go`: при равенстве дат разница равна нулю дней, поле EndsEarly остаётся 0 и без условия.

<!-- mutate:sales_loader_cmd 2026-12-24 -->
**Блок 6, шаг 4: команды stores add, sales-load, sales-status, sales-unload (cmd/loadclient) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Go 30 (убито 29, эквивалентов 1).
Эквиваленты (1): **C5** `backend/cmd/loadclient/sales.go`: пустой файл всё равно отвергает разбор шапки (код 2); отдельная проверка лишь даёт понятное сообщение.

<!-- mutate:sales_exclusions_rules 2026-12-24 -->
**Блок 6, шаг 5: sales_exclusions в файле правил клиента (import1c/clientrules.go) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Go 15 (убито 14, эквивалентов 1).
Эквиваленты (1): **X5** `backend/internal/import1c/clientrules.go`: time.Parse по шаблону 2006-01-02 принимает только двузначные месяц и день, обратная сверка форматом ничего не отсекает дополнительно.

<!-- mutate:sales_exclusions_models 2026-12-24 -->
**Блок 6, шаг 5: таблица sales_exclusions (models/sales_source.go) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Go 9 (убито 9).

<!-- mutate:sales_exclusions_loader 2026-12-24 -->
**Блок 6, шаг 5: синхронизация исключений при sales-load и подсказки (internal/loadclient) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Go 34 (убито 34).

<!-- mutate:sales_exclusions_cmd 2026-12-24 -->
**Блок 6, шаг 5: исключения в sales-load и команда sales-suggest (cmd/loadclient) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Go 17 (убито 17).

<!-- mutate:sales_control 2026-12-24 -->
**Блок 6, шаг 6: находки sales_recon и sales_source_gap и проверки качества (internal/control) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Go 38 (убито 36, эквивалентов 2).
Эквиваленты (2): **K2** `backend/internal/control/salesfindings.go`: строки sales_daily читаются по store_id магазинов клиента (map по StoreID): чужие строки не сопоставляются ни с одним магазином и отбрасываются; свойство закреплено тестом TestStoresOfOtherOriginsAndIncomesOfOtherClientsDoNotTakePartInTheReconciliation (другой клиент с теми же днями). **K22** `backend/internal/control/salesfindings.go`: salesrecon.Lag возвращает 0, когда день учёта нулевой (нулевое время не позже последнего дня продаж), а находка требует отставания от 14 дней: без проверки BooksLast.IsZero находка всё равно не создаётся; свойство закреплено TestSalesSourceGapIsNotCountedWithoutAnyRevenueInTheBooks и тестом Lag пакета salesrecon.

<!-- mutate:salesrecon 2026-12-24 -->
**Блок 6, шаг 6: сверка продаж магазинов с выручкой учёта (internal/salesrecon) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Go 47 (убито 44, эквивалентов 3).
Эквиваленты (3): **R21** `backend/internal/salesrecon/salesrecon.go`: для пустого ClosedThrough любой непустой месяц «ГГГГ-ММ» больше пустой строки, первое условие избыточно. **R23** `backend/internal/salesrecon/salesrecon.go`: при отсутствии записи books равен нулю и условие books <= 0 срабатывает так же, hasBooks избыточен. **R34** `backend/internal/salesrecon/salesrecon.go`: причина ищется только при разнице больше допуска, а v = 0 даёт |diff-0| > допуска: условие v > 0 избыточно.

<!-- mutate:storesales_check 2026-12-24 -->
**Блок 6, шаг 6: команда check разборщика отчёта продаж (storesales.py) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Python 19 (убито 18, эквивалентов 1).
Эквиваленты (1): **C7** `backend/tools/storesales/storesales.py`: последний день периода это день с продажами по определению meta (last_day = max(days)): он всегда есть в наборе и лишь сбрасывает серию в конце, а серия, закончившаяся им, уже посчитана; счётчики не меняются.

<!-- mutate:sales_demo 2026-12-24 -->
**Слой 1: третий демо-клиент с продажами баз (demoenrich.SeedSalesClient, seeddemo --sales-client) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Go 20 (убито 18, эквивалентов 2).
Эквиваленты (2): **G6** `backend/internal/demoenrich/sales.go`: demodata.SeedAs отвергает настоящего клиента с этим именем раньше (ErrNotDemoClient, kind_test.go), проверка в транзакции вторая линия защиты на случай гонки между вызовами; свойство «настоящий клиент отвергается» закреплено TestSeedSalesClientRefusesARealClientOfTheSameName. **G10** `backend/internal/demoenrich/sales.go`: выдуманные доходы записываются в целых рублях, выручка месяца кратна 100 копейкам и делится на 60 и 40 процентов без остатка: оба выражения (остаток до копейки у Б и 40% от месяца) дают одно число; выражение с остатком оставлено как защита для иных данных.

<!-- mutate:sales_runner 2026-12-24 -->
**Слой 1: запускатель шага продаж баз магазинов (run_all.sh sales_layer) и разбор DEMO_SALES_CLIENT_ID (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** прочие 22 (убито 22).

<!-- mutate:sales_step 2026-12-24 -->
**Слой 1: шаги «Магазины», карточка магазина, «Контроль» и «Качество данных» в режиме продаж баз (SalesStoresDriver) (2026-12-24), единый раннер `mutate.py`, копия вне репозитория:** Dart 29 (убито 20, эквивалентов 9).
Эквиваленты (9): **W5** `app/integration_test/support/sales_stores_checks.dart`: название магазина проверяется ещё и в строке валовой прибыли того же магазина (expectMarginOverviewOf, «название ${код}»), поэтому подмена названия роняет шаг и без этой проверки. **W6** `app/integration_test/support/sales_stores_checks.dart`: защитная проверка отсутствия, дублирующая подпись способа расчёта и проверки строк: приложение при method = sales расходы, прибыль, сотрудников, склад и офис не рисует (lib), поэтому ни одним ответом сервера её не нарушить, а приложение без режима продаж ловит соседняя проверка; шаги без этой проверки отличаются только сообщением. **W8** `app/integration_test/support/sales_stores_checks.dart`: дублирует проверки отсутствия расходов и прибыли в строках: приложение не в режиме продаж ловится ими (тест «приложение не в режиме продаж не проходит»), подпись способа расчёта показывается только в режиме продаж. **W9** `app/integration_test/support/sales_stores_checks.dart`: защитная проверка отсутствия, дублирующая подпись способа расчёта и проверки строк: приложение при method = sales расходы, прибыль, сотрудников, склад и офис не рисует (lib), поэтому ни одним ответом сервера её не нарушить, а приложение без режима продаж ловит соседняя проверка; шаги без этой проверки отличаются только сообщением. **W10** `app/integration_test/support/sales_stores_checks.dart`: защитная проверка отсутствия, дублирующая подпись способа расчёта и проверки строк: приложение при method = sales расходы, прибыль, сотрудников, склад и офис не рисует (lib), поэтому ни одним ответом сервера её не нарушить, а приложение без режима продаж ловит соседняя проверка; шаги без этой проверки отличаются только сообщением. **W16** `app/integration_test/support/sales_stores_checks.dart`: защитная проверка отсутствия, дублирующая подпись способа расчёта и проверки строк: приложение при method = sales расходы, прибыль, сотрудников, склад и офис не рисует (lib), поэтому ни одним ответом сервера её не нарушить, а приложение без режима продаж ловит соседняя проверка; шаги без этой проверки отличаются только сообщением. **W17** `app/integration_test/support/sales_stores_checks.dart`: защитная проверка отсутствия, дублирующая подпись способа расчёта и проверки строк: приложение при method = sales расходы, прибыль, сотрудников, склад и офис не рисует (lib), поэтому ни одним ответом сервера её не нарушить, а приложение без режима продаж ловит соседняя проверка; шаги без этой проверки отличаются только сообщением. **W19** `app/integration_test/support/sales_stores_checks.dart`: при пустом списке находок `sales.first` ниже бросает StateError, проверка нужна для понятного сообщения; тест «эталон без находок сверок продаж не проходит» падает и без неё. **W27** `app/integration_test/support/sales_stores_checks.dart`: находка целиком, не совпавшая с первой в списке, ловится сверкой подписей и значений фактов с экраном (тот же тест подменяет порядок находок).

<!-- mutate:mutate_self 2026-12-25 -->
**Единый раннер мутаций (mutate.py) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** Python 46 (убито 46).

<!-- mutate:gocache 2026-12-25 -->
**Постоянный кэш сборки Go для мутаций (gocache.py) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** Python 35 (убито 34, эквивалентов 1).
Эквиваленты (1): **G24** `backend/tools/mutation/gocache.py`: при размере ровно в лимит trim_unlocked сам возвращает тот же результат (было равно стало, ничего не удалено): ранний возврат в Guard.trim только избавляет от смены замка и повторного обхода каталога, когда подрезать нечего; наблюдаемый результат тот же.

<!-- mutate:storesales_shape 2026-12-25 -->
**Команда shape разборщика продаж: маски значений, уровни группировки, виды строк (storesales.py) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** Python 38 (убито 38).

<!-- mutate:storesales_parse 2026-12-25 -->
**Разборщик отчёта продаж магазинной базы (storesales.py) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** Python 80 (убито 78, эквивалентов 2).
Эквиваленты (2): **P48** `backend/tools/storesales/storesales.py`: права файла при создании временного файла: окончательные права задаёт `os.chmod(path, 0o600)` после замены, поэтому итоговый режим тот же (0o600); оба вызова это пояснённый запас (временный файл не должен быть читаем другим даже мгновение), итоговый режим закреплён тестом test_parse_writes_private_file_without_names, а при удалении обоих вызовов мутант убивается. **P49** `backend/tools/storesales/storesales.py`: после замены файла права не выставляются повторно: файл уже создан с 0o600 в os.open, и os.replace сохраняет режим; итоговый режим закреплён тестом test_parse_writes_private_file_without_names (при удалении обоих вызовов режим зависит от umask и тест падает).

<!-- mutate:storesales_gen 2026-12-25 -->
**Генератор синтетических отчётов продаж магазинной базы (gen_synthetic.py) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** Python 30 (убито 26, эквивалентов 4).
Эквиваленты (4): **G10** `backend/tools/storesales/gen_synthetic.py`: цена в строке дня: строки дня пишутся с price=None (`_write_row(..., None, s, None, day_row=True)`), поэтому `None if (day_row or price is None)` и `None if price is None` дают одно значение; свойство «у строки дня цены нет» закреплено тестом test_layout_a_header_and_totals. **G11** `backend/tools/storesales/gen_synthetic.py`: единица в строке дня раскладки «Розница»: строки дня всегда пишутся с unit=None и price=None (`_write_row(..., None, s, None, day_row=True)`), поэтому подстановка параметра вместо литерала даёт то же значение; ветка оставлена как защита от вызова с единицей или ценой, свойство «у строки дня единицы и цены нет» закреплено тестами test_layout_b_header_and_unit_column и test_layout_d_has_the_structure_of_the_real_reports. **G21** `backend/tools/storesales/gen_synthetic.py`: единица в строке дня раскладки Б: строки дня всегда пишутся с unit=None и price=None (`_write_row(..., None, s, None, day_row=True)`), поэтому подстановка параметра вместо литерала даёт то же значение; ветка оставлена как защита от вызова с единицей или ценой, свойство «у строки дня единицы и цены нет» закреплено тестами test_layout_b_header_and_unit_column и test_layout_d_has_the_structure_of_the_real_reports. **G24** `backend/tools/storesales/gen_synthetic.py`: у строки дня раскладки «Далион» есть цена: строки дня всегда пишутся с unit=None и price=None (`_write_row(..., None, s, None, day_row=True)`), поэтому подстановка параметра вместо литерала даёт то же значение; ветка оставлена как защита от вызова с единицей или ценой, свойство «у строки дня единицы и цены нет» закреплено тестами test_layout_b_header_and_unit_column и test_layout_d_has_the_structure_of_the_real_reports.

<!-- mutate:storesales_check 2026-12-25 -->
**Блок 6, шаг 6: команда check разборщика отчёта продаж (storesales.py) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** Python 22 (убито 21, эквивалентов 1).
Эквиваленты (1): **C7** `backend/tools/storesales/storesales.py`: последний день периода это день с продажами по определению meta (last_day = max(days)): он всегда есть в наборе и лишь сбрасывает серию в конце, а серия, закончившаяся им, уже посчитана; счётчики не меняются.

<!-- mutate:testutil_migrate 2026-12-25 -->
**testutil.NewDB: миграция один раз на процесс и сверка отпечатка схемы (internal/testutil/db.go) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** Go 21 (убито 20, эквивалентов 1).
Эквиваленты (1): **U17** `backend/internal/testutil/db.go`: ensureMigrated это обёртка из трёх строк (`if err := migrateIfChanged(...); err != nil { t.Fatal(err) }`): ветку с ошибкой нельзя проверить, не уронив сам тест; все ошибки функции под обёрткой (миграция, отпечаток, закрытое соединение) закреплены тестом TestMigrateIfChangedReportsErrors.

<!-- mutate:prepush_lint 2026-12-25 -->
**scripts/prepush: шаг 8 (golangci-lint перед пушем) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** bash 20 (убито 20).

<!-- mutate:storesales_third 2026-12-25 -->
**Третья база и возвраты: пометка валюты в шапке, сообщение о повторной колонке, compare-returns, раскладка T (storesales.py, gen_synthetic.py) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** Python 39 (убито 38, эквивалентов 1).
Эквиваленты (1): **C3** `backend/tools/storesales/storesales.py`: знак количества меняется у обеих сторон сравнения (строки возвратов и возвратные строки продаж проходят через одну by_day), равенство пар (количество, сумма) от общего знака не зависит; наблюдаемого отличия нет.

<!-- mutate:prepush_gotest 2026-12-25 -->
**scripts/prepush: шаг 7 (весь go test перед пушем) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** bash 24 (убито 24).

<!-- mutate:prepush 2026-12-25 -->
**scripts/prepush (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** bash 18 (убито 18).

<!-- mutate:storesales_blank 2026-12-25 -->
**Позиции без чисел и без выручки, отчёты возвратов без себестоимости, compare-returns по модулю, check-all, пары по имени (storesales.py) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** Python 46 (убито 45, эквивалентов 1).
Эквиваленты (1): **B44** `backend/tools/storesales/storesales.py`: сбой check у отчёта продаж или возвратов означает, что тот же отчёт не разберёт и compare-returns (тот же build с тем же need_cost), либо у файла нет пары и он даёт 3 как «без пары»: итоговый код 3 (или 2 при нехватке openpyxl) получается и без этой строки; строка оставлена как защита.

<!-- mutate:ci_local_xlsx 2026-12-25 -->
**scripts/ci_local: python с openpyxl для шага pyxlsx (venv profile1c) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** bash 10 (убито 9, эквивалентов 1).
Эквиваленты (1): **X9** `scripts/ci_local`: пустая строка как команда не запускается (код 127), проверка импорта не проходит и кандидат отбрасывается так же, как при continue.

<!-- mutate:sales_loader_samefile 2026-12-25 -->
**Загрузка продаж: тот же файл под другим кодом магазина клиента (internal/loadclient/sales.go) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** Go 13 (убито 12, эквивалентов 1).
Эквиваленты (1): **F13** `backend/internal/loadclient/sales.go`: Условие только len(elsewhere) > 0: нужна хотя бы одна строка, а число строк в выборке при нескольких совпадениях не используется, поэтому Limit(1) влияет лишь на объём чтения, не на результат.

<!-- mutate:storesales_shifts 2026-12-25 -->
**Выручка по сменам кассы (ОФД): разбор, тождества, покрытие, check-shifts, слова маски, генератор (storesales.py, gen_synthetic.py) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** Python 125 (убито 122, эквивалентов 3).
Эквиваленты (3): **I16** `backend/tools/storesales/storesales.py`: Последний день периода это день открытия какой-то смены (last = max(by_day)), он всегда есть в наборе дней: в подсчёте пустых дней он сбрасывает серию (run = 0) после которой дней нет, поэтому исключение его из диапазона не меняет ни число пустых дней, ни самую длинную серию, ни число серий (то же свойство, что у C7 группы storesales_check). **I17** `backend/tools/storesales/storesales.py`: Первый день периода это день открытия какой-то смены (first = min(by_day)), он всегда есть в наборе дней: на нём серия пустых дней ещё не началась (run = 0 с начала), поэтому исключение его из диапазона даёт тот же результат. **B3** `backend/tools/storesales/storesales.py`: Счётчики не зависят от порядка смен в списке: по дням, суммам и спискам они собираются множествами и словарём, а пересечения считаются после собственной сортировки по открытию и закрытию.

<!-- mutate:storesales_checks 2026-12-25 -->
**Возвраты по чекам и подсказка к сумме смен, ключ --days (storesales.py, gen_synthetic.py) (2026-12-25), единый раннер `mutate.py`, копия вне репозитория:** Python 73 (убито 73).

<!-- mutate:storesales_shifts 2026-12-26 -->
**Выручка по сменам кассы (ОФД): разбор, тождества, покрытие, check-shifts, слова маски, генератор (storesales.py, gen_synthetic.py) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Python 146 (убито 143, эквивалентов 3).
Эквиваленты (3): **I16** `backend/tools/storesales/storesales.py`: Последний день периода это день открытия какой-то смены (last = max(by_day)), он всегда есть в наборе дней: в подсчёте пустых дней он сбрасывает серию (run = 0) после которой дней нет, поэтому исключение его из диапазона не меняет ни число пустых дней, ни самую длинную серию, ни число серий (то же свойство, что у C7 группы storesales_check). **I17** `backend/tools/storesales/storesales.py`: Первый день периода это день открытия какой-то смены (first = min(by_day)), он всегда есть в наборе дней: на нём серия пустых дней ещё не началась (run = 0 с начала), поэтому исключение его из диапазона даёт тот же результат. **B3** `backend/tools/storesales/storesales.py`: Счётчики не зависят от порядка смен в списке: по дням, суммам и спискам они собираются множествами и словарём, а пересечения считаются после собственной сортировки по открытию и закрытию.

<!-- mutate:storesales_ofd 2026-12-26 -->
**Сравнение возвратов с ОФД: compare-ofd, сопоставление кассы, толкования, допуски (storesales.py) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Python 30 (убито 30).

<!-- mutate:import1c_opening 2026-12-26 -->
**Остатки по дням (расчётный счёт 51, деньги в пути 57, касса 50), начальные остатки из ОСВ, «уже загружено» с отсечкой и закрытым месяцем (import1c, loadclient, cmd/loadclient) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 46 (убито 46). Четыре мутанта первого прогона (P28, P29, P41, P42) не компилировались («объявлено и не использовано»), переписаны с дополнительной правкой и прогнаны отдельно, все убиты.

<!-- mutate:storesales_shiftfile 2026-12-26 -->
**Выручка по сменам, S2: parse-shifts, нормализованный файл смен (storesales.py) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Python 28 (убито 28).

<!-- mutate:shifts_models 2026-12-26 -->
**Выручка по сменам, S1: таблицы register_bindings, shift_sources, shift_daily (models/shifts.go) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 28 (убито 28).

<!-- mutate:storesales_shifts_go 2026-12-26 -->
**Выручка по сменам, S2: чтение файла смен и свёртка по дням (internal/storesales/shifts.go) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 44 (убито 44).

<!-- mutate:register_vs_sales 2026-12-26 -->
**Выручка по смене ОФД, S6: сверка «касса против продаж» по дням, находка и строка «Качества данных» (salesrecon/register.go, control/registerfindings.go) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 61 (убито 61).

<!-- mutate:stores_register 2026-12-26 -->
**Выручка по смене ОФД, S4: чтение выручки по кассе в «Магазинах» и «Магазине» (stores/register.go, service.go) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 52 (убито 52).

<!-- mutate:stores_register_ui 2026-12-26 -->
**Выручка по смене ОФД, S5: экраны «Магазины» и «Магазин» (register_cards.dart, stores_screens.dart, stores_models.dart) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Dart 40 (убито 40).

<!-- mutate:loadclient_shifts 2026-12-26 -->
**Выручка по сменам, S3: загрузка, статус, снятие и подсказка кассы (internal/loadclient/shifts.go) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 103 (убито 96, эквивалентов 7).
Эквиваленты (7): **L19** `backend/internal/loadclient/shifts.go`: наличные отдельно не сверяются: итого каждой смены равно наличные плюс безналичные (CHECK chk_shift_daily_total в базе и проверка читателя файла), поэтому при равных безналичных и итого наличные равны; если различаются наличные, различается и один из двух других итогов, который контроль сверяет (TestVerifyShiftsCatchesEveryKindOfMismatch). **L20** `backend/internal/loadclient/shifts.go`: безналичные отдельно не сверяются по той же причине: итого равно наличные плюс безналичные (chk_shift_daily_total), при равных наличных и итого безналичные равны. **L21** `backend/internal/loadclient/shifts.go`: итого отдельно не сверяется по той же причине: оно равно наличные плюс безналичные (chk_shift_daily_total), при равных наличных и безналичных итого равно. **L49** `backend/internal/loadclient/shifts.go`: размер куска только делит удаление дней на несколько запросов: набор удалённых строк от него не зависит; свойство «замена больше пятисот дней не теряет и не оставляет дней» закреплено TestShiftReplacementOfMoreThanFiveHundredDaysKeepsEveryDay. **L51** `backend/internal/loadclient/shifts.go`: в строке ниже `out.SourceID = src.ID` уже присвоен, а значение out.SourceID из того же src.ID; запись дня получает тот же идентификатор источника (TestShiftSourceNotFullyCoveredByTheNewFileStaysLoadedWithItsDays проверяет источник у каждого дня). **L77** `backend/internal/loadclient/shifts.go`: ORDER BY оставлен как защита: порядок результата DISTINCT без него стандартом не гарантирован, но Postgres на столбце day, по которому есть уникальный индекс (store_id, key_hash, day), отдаёт различающиеся дни упорядоченно при любом числе строк, которое можно прогнать в тесте (проверено на 1500 днях, TestShiftsStatusOrdersManyDaysBeforeCountingCoverage); убить мутант тестом нельзя, пока планировщик не выберет хеш-агрегацию. **L100** `backend/internal/loadclient/shifts.go`: фильтр периода только ограничивает выборку строк продаж: день продаж вне периода файла всё равно отсекается следующей проверкой наличия дня в файле, а период файла равен периоду его смен (ReadShifts отвергает файл, у которого период шапки не совпадает с днями смен: TestReadShiftsRefusals, «период шапки»).

<!-- mutate:loadclient_shifts_cmd 2026-12-26 -->
**Выручка по сменам, S3: команды shifts-load, shifts-status, shifts-unload, shifts-suggest (cmd/loadclient/shifts.go, main.go) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 48 (убито 47, эквивалентов 1).
Эквиваленты (1): **C14** `backend/cmd/loadclient/shifts.go`: роль передаётся в проверку резервной копии только ради сообщения: пока `open()` пропускает запись только роль rehearsal, проверка свежести не зависит от роли (TestRoleGuards и тест «боевая роль» закрепляют, что запись под другой ролью отвергается раньше).

<!-- mutate:staff_section 2026-12-26 -->
**Раздел «Сотрудники» по штату: три признака, отметка профиля, заглушка (stores/staff.go, service.go, clientprofile.go, cmd/clientprofile) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 36 (убито 36).

<!-- mutate:staff_section_ui 2026-12-26 -->
**Раздел «Сотрудники» по штату: строка в «Ещё», заглушка, блок сотрудников в карточке магазина (more_screen.dart, stores_screens.dart, stores_models.dart) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Dart 17 (убито 17).

<!-- mutate:make_opening 2026-12-26 -->
**Начальные остатки из ОСВ в opening.json (backend/tools/import1c/make_opening.py) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Python 27 (убито 26, эквивалентов 1).
Эквиваленты (1): **O10** `backend/tools/import1c/make_opening.py`: трёхзначные счета (501, 571 и т. п.) попадают в словарь ведомости под своим трёхзначным ключом, а balances_from_osv читает только ключи «50», «51» и «57»: на результат это не влияет (TestBalances.test_start_not_end_and_other_accounts_ignored закрепляет, что строки 60 и 571 в остатки не попадают).

<!-- mutate:forecast_purchases 2026-12-26 -->
**Прогноз остатка: закупки у поставщиков товара (internal/forecast) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 23 (убито 23).

<!-- mutate:forecast_purchases_data 2026-12-26 -->
**Прогноз остатка: сбор оплат поставщикам товара из базы (reports/forecast.go) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 13 (убито 13).

<!-- mutate:forecast_unreliable 2026-12-26 -->
**Прогноз остатка: вердикт «ненадёжен» по проверке задним числом (internal/forecast) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 22 (убито 22).

<!-- mutate:forecast_backtest 2026-12-26 -->
**Прогноз остатка: проверка задним числом (reports/forecast_history.go) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 27 (убито 27).

<!-- mutate:forecast_check_cmd 2026-12-26 -->
**Команда loadclient forecast-check: проверка прогноза задним числом (cmd/loadclient/forecastcheck.go) (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 18 (убито 18).

<!-- mutate:forecast_reliability 2026-12-26 -->
**Прогноз остатка: вердикт экрана и чат читают проверку задним числом (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Go 8 (убито 8).

<!-- mutate:forecast_unreliable_ui 2026-12-26 -->
**Dart: плашка «Прогноз ненадёжен» на экране «Деньги» (2026-12-26), единый раннер `mutate.py`, копия вне репозитория:** Dart 10 (убито 10).

<!-- mutate:forecast_receipts_3m 2026-12-27 -->
**Прогноз остатка: поступления по трём полным месяцам (2026-12-27), единый раннер `mutate.py`, копия вне репозитория:** Go 15 (убито 15).

<!-- mutate:forecast_all_payments 2026-12-27 -->
**Прогноз остатка: платежи по всем списаниям со счетов за три месяца (2026-12-27), единый раннер `mutate.py`, копия вне репозитория:** Go 26 (убито 26).
