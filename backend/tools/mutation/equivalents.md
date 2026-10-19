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

**T6** «неполный месяц: вердикт и о нуле» (`delta < 0` вместо `delta <= 0`).
- Отличие только при delta == 0; тогда `fired = abs64(0)*10_000 > askNoChangeBps*base` = `0 > 1500*base` — ложь при любом base ≥ 0, `!fired` истинно, результат тот же `(finding{}, false)`.
- Тесты: `TestExpensesTotalPartialMonth` (кейс «равно базе»), `TestExpensesTotalCompleteMonth` («без изменений»).

**O6** «нулевое "прочее" участвует» (`>= 0` вместо `> 0` для кандидата в `otherShareFinding`). Эквивалент; доказательство переписано 2026-10-19: неотрицательность сумм расходов НЕ гарантирована (у колонки `expenses.amount_kopecks` только `not null`, `CHECK` нет; положительность проверяет лишь тест демо-генератора), вывод держится на защите `total <= 0`, а не на знаке сумм.
- Нулевой кандидат может стать `other` только при `other == nil`: следующая статья с положительной суммой его заменяет (`>`), положительную нулевая не вытесняет. Отрицательные статьи не кандидаты ни в коде, ни в мутанте (условие `>= 0` их тоже исключает). Значит, мутант отличается от кода только когда среди статей «Прочее» нет положительных, но есть нулевая: тогда у кода `other == nil`, у мутанта `other` — нулевая запись.
- Дальше условие `total <= 0 || other == nil || positive < 2 || other.AmountKopecks*10_000 < expensesOtherShareBps*total`. У мутанта при `total <= 0` срабатывает защита (`nil`), при `total > 0` срабатывает последнее слагаемое `0 < expensesOtherShareBps*total`; у кода `other == nil`. В обоих случаях `nil`. `positive` считает только суммы больше нуля и от мутанта не зависит.
- Прогон `final3` на коде с защитой: НЕ ПОЙМАНА, как и ожидалось.
- Тесты, закрепляющие свойство: `TestExpensesOtherShareIgnoresZeroAmounts` (два порядка), `TestExpensesOtherShare` («с нулевой суммой»), `TestExpensesOtherShareIsNeverBuiltWithoutPositiveTotal` и `TestExpensesNegativeAmountGrid` (итог 0 и отрицательный, суммы от −3 до 2 млн коп.).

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

Эквиваленты на 2026-10-19: expenses A4, A12, P12, T6, O6, O11, S9; deadlines D3; period S5; over30 O6; pair P35, P36; askdatafrom DF12, DF21, DF36, DF96. A15 убит.
