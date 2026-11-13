# -*- coding: utf-8 -*-
import os, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
CH = B + '/internal/reports/charts.go'
CT = B + '/internal/reports/charts_text.go'
KP = B + '/internal/reports/known_payments.go'
RC = B + '/internal/reports/receivables.go'
HC = B + '/internal/handlers/charts.go'
FD = B + '/internal/format/date.go'

# Графики (GET /v1/charts/series, бэкенд «Графики», ТЗ раздел 9): построитель рядов reports/charts.go (остаток на конец
# месяца, доходы/расходы/прибыль по месяцам, расходы по статьям со свёрткой, возраст дебиторки, платежи на 30 дней по
# неделям), тексты charts_text.go, общий сбор известных платежей known_payments.go, границы корзин дебиторки
# receivables.go (overdueBucket: на них стоит график) и обработчик handlers/charts.go (разбор и порядок проверки
# параметров, статусы).
#
# Формат: (файл, "номер имя", [(было, стало[, число_вхождений])], [пакеты_тестов]). На каждого мутанта идёт `go vet ./...`,
# затем `go test <пакеты> -run <ТЕСТЫ_ГРАФИКОВ> -count=1 -p 1 -timeout 300s` БЕЗ -race. Прогон сужен до тестов графиков
# (имена TestChart*, TestKnownPayments*, TestValidChartMetric, замок подписки): мутант графиков должен убиваться тестами
# графиков, а не случайным падением соседнего отчёта; под -race прогон дольше в разы, а на то, поймана ли правка, режим не
# влияет. Номера присваиваются по порядку, порядок менять нельзя (журнал эквивалентов ссылается на них).
P = ['./internal/reports', './internal/router']
RUN = 'TestChart|TestPaymentsChart|TestKnownPayments|TestValidChartMetric|TestSubscription_EveryProtectedRouteByStatus|TestSubscription_DatabaseErrorFailsClosed|TestLongDateBreakable|TestLongestRun|TestLongDateVariants'
SKIP = ''

M = []


def x(f, name, pairs, pkgs=P):
    M.append((f, name, pairs, pkgs))


def lines(*ls):
    return '\n'.join(ls)


# --- A. параметры и пределы (charts.go)
x(CH, 'CH1 months=0 допустим', [('if n < 1 || n > ChartMaxMonths {', 'if n < 0 || n > ChartMaxMonths {')])
x(CH, 'CH2 отрицательные months допустимы', [('if n < 1 || n > ChartMaxMonths {', 'if n > ChartMaxMonths {')])
x(CH, 'CH3 ровно 24 месяца отвергаются', [('if n < 1 || n > ChartMaxMonths {', 'if n < 1 || n >= ChartMaxMonths {')])
x(CH, 'CH4 предел месяцев 25', [('ChartMaxMonths     = 24', 'ChartMaxMonths     = 25')])
x(CH, 'CH5 предел месяцев 23', [('ChartMaxMonths     = 24', 'ChartMaxMonths     = 23')])
x(CH, 'CH6 top=0 допустим', [('if n < 1 || n > ChartMaxTop {', 'if n < 0 || n > ChartMaxTop {')])
x(CH, 'CH7 ровно 10 статей отвергаются', [('if n < 1 || n > ChartMaxTop {', 'if n < 1 || n >= ChartMaxTop {')])
x(CH, 'CH8 предел статей 11', [('ChartMaxTop        = 10', 'ChartMaxTop        = 11')])
x(CH, 'CH9 months по умолчанию 5', [('ChartDefaultMonths = 6', 'ChartDefaultMonths = 5')])
x(CH, 'CH10 top по умолчанию 7', [('ChartDefaultTop    = 6', 'ChartDefaultTop    = 7')])
x(CH, 'CH11 метрика payments_30d вне списка', [('ChartReceivablesAging, ChartPayments30d}', 'ChartReceivablesAging}')])
x(CH, 'CH12 остаток: период не проверяется до чтения данных', [(lines('func (s *Service) ChartBalanceSeries(ctx context.Context, clientID uuid.UUID, period string, months int) (BalanceChart, error) {', '\tif err := CheckPeriodSyntax(period); err != nil {', '\t\treturn BalanceChart{}, err', '\t}', ''), 'func (s *Service) ChartBalanceSeries(ctx context.Context, clientID uuid.UUID, period string, months int) (BalanceChart, error) {\n')])
x(CH, 'CH13 остаток: months не проверяется', [(lines('\tif err := checkMonths(months); err != nil {', '\t\treturn BalanceChart{}, err', '\t}', ''), '')])
x(CH, 'CH14 поток: months не проверяется', [(lines('\tif err := checkMonths(months); err != nil {', '\t\treturn CashflowChart{}, err', '\t}', ''), '')])
x(CH, 'CH15 расходы: top не проверяется', [(lines('\tif err := checkTop(top); err != nil {', '\t\treturn ExpensesChart{}, err', '\t}', ''), '')])
x(CH, 'CH16 расходы: период не проверяется до чтения данных', [(lines('\tif err := CheckPeriodSyntax(period); err != nil {', '\t\treturn ExpensesChart{}, err', '\t}', ''), '')])
x(CH, 'CH17 поток: период не проверяется до чтения данных', [(lines('\tif err := CheckPeriodSyntax(period); err != nil {', '\t\treturn CashflowChart{}, err', '\t}', ''), '')])
# --- B. остаток на конец месяца (charts.go)
x(CH, 'CH18 остаток месяца — первый снимок, а не последний', [('date DESC`,', 'date ASC`,')])
x(CH, 'CH19 снимок первого дня окна отбрасывается', [('WHERE client_id = ? AND date >= ? AND date <= ?\n\t\tORDER BY', 'WHERE client_id = ? AND date > ? AND date <= ?\n\t\tORDER BY')])
x(CH, 'CH20 снимок последнего дня окна отбрасывается', [('WHERE client_id = ? AND date >= ? AND date <= ?\n\t\tORDER BY', 'WHERE client_id = ? AND date >= ? AND date < ?\n\t\tORDER BY')])
x(CH, 'CH21 остаток: ряд без фильтра по клиенту', [('WHERE client_id = ? AND date >= ? AND date <= ?\n\t\tORDER BY', 'WHERE (client_id = ? OR TRUE) AND date >= ? AND date <= ?\n\t\tORDER BY')])
x(CH, 'CH22 остаток на as_of без фильтра по клиенту', [('WHERE client_id = ? ORDER BY date DESC LIMIT 1`', 'WHERE (client_id = ? OR TRUE) ORDER BY date DESC LIMIT 1`')])
x(CH, 'CH23 остаток на as_of — самый ранний снимок', [('WHERE client_id = ? ORDER BY date DESC LIMIT 1`', 'WHERE client_id = ? ORDER BY date ASC LIMIT 1`')])
x(CH, 'CH24 ряд остатка читает чужого клиента (nil UUID)', [('clientID, months[0].From, months[len(months)-1].To,', 'uuid.Nil, months[0].From, months[len(months)-1].To,')])
x(CH, 'CH25 остаток: неполный месяц не помечен', [('Label: chartMonthLabel(m.From), Partial: m.Partial, Kind: ChartKindFact}', 'Label: chartMonthLabel(m.From), Partial: false, Kind: ChartKindFact}')])
x(CH, 'CH26 остаток: подпись следующего месяца', [('Label: chartMonthLabel(m.From), Partial: m.Partial, Kind: ChartKindFact}', 'Label: chartMonthLabel(m.From.AddDate(0, 1, 0)), Partial: m.Partial, Kind: ChartKindFact}')])
x(CH, 'CH27 остаток: точка прогноза вместо факта', [('Label: chartMonthLabel(m.From), Partial: m.Partial, Kind: ChartKindFact}', 'Label: chartMonthLabel(m.From), Partial: m.Partial, Kind: "forecast"}')])
x(CH, 'CH28 остаток: значений нет ни у одной точки', [('if i, ok := byMonth[m.Key]; ok {', 'if i, ok := byMonth[m.Key]; ok && false {')])
x(CH, 'CH29 остаток: нет даты снимка у точки', [('\t\t\tpoint.Date = datePtr(rows[i].Date)\n', '')])
x(CH, 'CH30 остаток: ключ месяца со смещением', [('byMonth[r.Month] = i', 'byMonth[r.Month+"x"] = i')])
x(CH, 'CH31 остаток: нет остатка на as_of', [('chart.BalanceKopecks = &current', 'chart.BalanceKopecks = nil')])
x(CH, 'CH32 остаток: нет периода', [('chart.Period = &view\n\tchart.BalanceKopecks = &current', '_ = view\n\tchart.BalanceKopecks = &current')])
x(CH, 'CH33 остаток: нет data_from', [('\t\tchart.DataFrom = datePtr(dataFrom)\n\t}\n\tchart.SummaryText, chart.SpeechText = balanceChartTexts(chart, months)', '\t\tchart.DataFrom = nil\n\t\t_ = dataFrom\n\t}\n\tchart.SummaryText, chart.SpeechText = balanceChartTexts(chart, months)')])
x(CH, 'CH34 остаток: период игнорируется', [('period, err := ParsePeriod(rawPeriod, asOf)\n\tif err != nil {\n\t\treturn BalanceChart{}, err', 'period, err := ParsePeriod("", asOf)\n\tif err != nil {\n\t\treturn BalanceChart{}, err')])
x(CH, 'CH35 остаток: на один месяц больше', [('months := MonthsEndingAt(period, asOf, n)\n\n\t// Последний снимок', 'months := MonthsEndingAt(period, asOf, n+1)\n\n\t// Последний снимок')])
x(CH, 'CH36 остаток без данных не возвращается сразу', [(lines('chart := BalanceChart{Metric: ChartBalance, Points: []BalanceChartPoint{}}', '', '\tasOf, hasAsOf, err := s.AsOf(ctx, clientID)', '\tif err != nil {', '\t\treturn BalanceChart{}, err', '\t}', '\tif !hasAsOf {'), lines('chart := BalanceChart{Metric: ChartBalance, Points: []BalanceChartPoint{}}', '', '\tasOf, hasAsOf, err := s.AsOf(ctx, clientID)', '\tif err != nil {', '\t\treturn BalanceChart{}, err', '\t}', '\tif false && !hasAsOf {'))])
x(CH, 'CH37 остаток без данных: points null вместо []', [('chart := BalanceChart{Metric: ChartBalance, Points: []BalanceChartPoint{}}', 'chart := BalanceChart{Metric: ChartBalance}')])
x(CH, 'CH38 остаток: клиент в AsOf не тот', [(lines('chart := BalanceChart{Metric: ChartBalance, Points: []BalanceChartPoint{}}', '', '\tasOf, hasAsOf, err := s.AsOf(ctx, clientID)'), lines('chart := BalanceChart{Metric: ChartBalance, Points: []BalanceChartPoint{}}', '', '\tasOf, hasAsOf, err := s.AsOf(ctx, uuid.Nil)'))])
# --- C. доходы, расходы, прибыль по месяцам (charts.go)
x(CH, 'CH39 поток: месяцы до первого снимка с нулями', [('rows, err := s.profitMonths(ctx, clientID, months, dataFrom)', 'rows, err := s.profitMonths(ctx, clientID, months, time.Time{})')])
x(CH, 'CH40 поток: доходы и расходы местами', [('IncomeKopecks: r.IncomeKopecks, ExpenseKopecks: r.ExpenseKopecks, ProfitKopecks: r.ProfitKopecks,', 'IncomeKopecks: r.ExpenseKopecks, ExpenseKopecks: r.IncomeKopecks, ProfitKopecks: r.ProfitKopecks,')])
x(CH, 'CH41 поток: прибыль равна доходам', [('IncomeKopecks: r.IncomeKopecks, ExpenseKopecks: r.ExpenseKopecks, ProfitKopecks: r.ProfitKopecks,', 'IncomeKopecks: r.IncomeKopecks, ExpenseKopecks: r.ExpenseKopecks, ProfitKopecks: r.IncomeKopecks,')])
x(CH, 'CH42 поток: неполный месяц не помечен', [('Key: r.Key, Label: chartMonthLabel(months[i].From), Partial: r.Partial, Kind: ChartKindFact,', 'Key: r.Key, Label: chartMonthLabel(months[i].From), Partial: false, Kind: ChartKindFact,')])
x(CH, 'CH43 поток: подпись следующего месяца', [('Label: chartMonthLabel(months[i].From), Partial: r.Partial,', 'Label: chartMonthLabel(months[i].From.AddDate(0, 1, 0)), Partial: r.Partial,')])
x(CH, 'CH44 поток: на один месяц больше', [('months := MonthsEndingAt(period, asOf, n)\n\trows, err := s.profitMonths', 'months := MonthsEndingAt(period, asOf, n+1)\n\trows, err := s.profitMonths')])
x(CH, 'CH45 поток: период игнорируется', [('period, err := ParsePeriod(rawPeriod, asOf)\n\tif err != nil {\n\t\treturn CashflowChart{}, err', 'period, err := ParsePeriod("", asOf)\n\tif err != nil {\n\t\treturn CashflowChart{}, err')])
x(CH, 'CH46 поток: нет data_from', [('\t\tchart.DataFrom = datePtr(dataFrom)\n\t}\n\tchart.SummaryText, chart.SpeechText = cashflowChartTexts(chart, months)', '\t}\n\tchart.SummaryText, chart.SpeechText = cashflowChartTexts(chart, months)')])
x(CH, 'CH47 поток без данных не возвращается сразу', [(lines('chart := CashflowChart{Metric: ChartCashflow, Points: []CashflowChartPoint{}}', '', '\tasOf, hasAsOf, err := s.AsOf(ctx, clientID)', '\tif err != nil {', '\t\treturn CashflowChart{}, err', '\t}', '\tif !hasAsOf {'), lines('chart := CashflowChart{Metric: ChartCashflow, Points: []CashflowChartPoint{}}', '', '\tasOf, hasAsOf, err := s.AsOf(ctx, clientID)', '\tif err != nil {', '\t\treturn CashflowChart{}, err', '\t}', '\tif false && !hasAsOf {'))])
x(CH, 'CH48 поток: клиент в суммах не тот', [('rows, err := s.profitMonths(ctx, clientID, months, dataFrom)', 'rows, err := s.profitMonths(ctx, uuid.Nil, months, dataFrom)')])
# --- D. расходы по статьям (charts.go)
x(CH, 'CH49 пустая статья не переименовывается', [('if name == "" {', 'if name == "x" {')])
x(CH, 'CH50 слияние: суммы статьи не складываются', [('item.AmountKopecks += c.AmountKopecks', 'item.AmountKopecks = c.AmountKopecks')])
x(CH, 'CH51 слияние: прошлые суммы не складываются', [('item.PreviousAmountKopecks += c.PreviousAmountKopecks', 'item.PreviousAmountKopecks = c.PreviousAmountKopecks')])
x(CH, 'CH52 статья без счётчика', [('item = &ExpensesChartItem{Category: name, Count: 1}', 'item = &ExpensesChartItem{Category: name, Count: 0}')])
x(CH, 'CH53 изменение суммой вместо разности', [('it.ChangeKopecks = it.AmountKopecks - it.PreviousAmountKopecks', 'it.ChangeKopecks = it.AmountKopecks + it.PreviousAmountKopecks')])
x(CH, 'CH54 изменение в процентах от текущей суммы', [('it.ChangeBps = changeBps(it.ChangeKopecks, it.PreviousAmountKopecks)', 'it.ChangeBps = changeBps(it.ChangeKopecks, it.AmountKopecks)')])
x(CH, 'CH55 доля статьи от самой себя', [('it.ShareBps = shareBps(it.AmountKopecks, total)', 'it.ShareBps = shareBps(it.AmountKopecks, it.AmountKopecks)')])
x(CH, 'CH56 порядок по возрастанию суммы', [('return x.AmountKopecks > y.AmountKopecks', 'return x.AmountKopecks < y.AmountKopecks')])
x(CH, 'CH57 при равных суммах прошлые по возрастанию', [('return x.PreviousAmountKopecks > y.PreviousAmountKopecks', 'return x.PreviousAmountKopecks < y.PreviousAmountKopecks')])
x(CH, 'CH58 при равных суммах названия в обратном порядке', [('return x.Category < y.Category', 'return x.Category > y.Category')])
x(CH, 'CH59 свёртка при ровно top статьях', [('if len(items) > top {', 'if len(items) >= top {')])
x(CH, 'CH60 свёртка захватывает последнюю показанную статью', [('for _, it := range items[top:] {', 'for _, it := range items[top-1:] {')])
x(CH, 'CH61 счётчик свёрнутых вдвое', [('rest.Count++', 'rest.Count += 2')])
x(CH, 'CH62 изменение свёртки суммой', [('rest.ChangeKopecks = rest.AmountKopecks - rest.PreviousAmountKopecks', 'rest.ChangeKopecks = rest.AmountKopecks + rest.PreviousAmountKopecks')])
x(CH, 'CH63 доля свёртки по прошлым суммам', [('rest.ShareBps = shareBps(rest.AmountKopecks, total)', 'rest.ShareBps = shareBps(rest.PreviousAmountKopecks, total)')])
x(CH, 'CH64 свёртка не помечена', [('rest := ExpensesChartItem{Category: OtherCategoryName, Other: true}', 'rest := ExpensesChartItem{Category: OtherCategoryName, Other: false}')])
x(CH, 'CH65 свёртка без названия', [('rest := ExpensesChartItem{Category: OtherCategoryName, Other: true}', 'rest := ExpensesChartItem{Category: "", Other: true}')])
x(CH, 'CH66 итог не учитывается в долях', [('if report.TotalKopecks != nil {\n\t\ttotal = *report.TotalKopecks\n\t}', '')])
x(CH, 'CH67 расходы без данных не возвращаются сразу', [('if report.AsOf == nil {', 'if false && report.AsOf == nil {')])
x(CH, 'CH68 расходы: items null вместо []', [('Previous: report.Comparison, Items: []ExpensesChartItem{},', 'Previous: report.Comparison,')])
x(CH, 'CH69 расходы: период не передаётся', [('report, err := tx.expenses(ctx, clientID, period)', 'report, err := tx.expenses(ctx, clientID, "")')])
x(CH, 'CH70 название пустой статьи другое', [('NoCategoryName    = "Без статьи"', 'NoCategoryName    = "Без категории"')])
x(CH, 'CH71 название свёртки другое', [('OtherCategoryName = "Остальные статьи"', 'OtherCategoryName = "Прочие статьи"')])
x(CH, 'CH72 расходы: клиент не тот', [('report, err := tx.expenses(ctx, clientID, period)', 'report, err := tx.expenses(ctx, uuid.Nil, period)')])
x(CH, 'CH73 расходы читаются вне транзакции снимка', [('report, err := tx.expenses(ctx, clientID, period)', 'report, err := s.expenses(ctx, clientID, period)')])
# --- E. возраст дебиторки (charts.go, receivables.go)
x(CH, 'CH74 корзины в другом порядке', [('BucketCurrent, BucketOverdue1to30, BucketOverdue31to60,', 'BucketOverdue1to30, BucketCurrent, BucketOverdue31to60,')])
x(CH, 'CH75 корзина: суммы не складываются', [('chart.Buckets[i].AmountKopecks += it.AmountKopecks', 'chart.Buckets[i].AmountKopecks = it.AmountKopecks')])
x(CH, 'CH76 корзина: счётчик вдвое', [('chart.Buckets[i].Count++', 'chart.Buckets[i].Count += 2')])
x(CH, 'CH77 корзина не из списка считается', [('if i, ok := index[it.Bucket]; ok {', 'if i, ok := index[it.Bucket]; !ok {')])
x(CH, 'CH78 просрочка больше 30 берёт просрочку', [('Overdue30Kopecks: report.Overdue30Kopecks,', 'Overdue30Kopecks: report.OverdueKopecks,')])
x(CH, 'CH79 просрочка больше 60 берёт больше 30', [('Overdue60Kopecks: report.Overdue60Kopecks,', 'Overdue60Kopecks: report.Overdue30Kopecks,')])
x(CH, 'CH80 дебиторка: клиент не тот', [('report, err := tx.Receivables(ctx, clientID)', 'report, err := tx.Receivables(ctx, uuid.Nil)')])
x(CH, 'CH81 дебиторка читается вне транзакции снимка', [('report, err := tx.Receivables(ctx, clientID)', 'report, err := s.Receivables(ctx, clientID)')])
x(RC, 'CH82 срок сегодня уже просрочка', [('case days <= 0:\n\t\treturn BucketCurrent', 'case days < 0:\n\t\treturn BucketCurrent')])
x(RC, 'CH83 30 дней уже вторая корзина', [('case days <= 30:\n\t\treturn BucketOverdue1to30', 'case days < 30:\n\t\treturn BucketOverdue1to30')])
x(RC, 'CH84 60 дней уже третья корзина', [('case days <= 60:\n\t\treturn BucketOverdue31to60', 'case days < 60:\n\t\treturn BucketOverdue31to60')])
x(RC, 'CH85 1 день ещё не просрочка', [('case days <= 30:\n\t\treturn BucketOverdue1to30', 'case days <= 1:\n\t\treturn BucketOverdue1to30')])
# --- F. платежи на 30 дней (charts.go)
x(CH, 'CH86 неделя на день длиннее', [('to := min(from+paymentsWeekDays-1, KnownPaymentsWindowDays)', 'to := min(from+paymentsWeekDays, KnownPaymentsWindowDays)')])
x(CH, 'CH87 последняя неделя пропущена', [('for from := 0; from <= KnownPaymentsWindowDays; from += paymentsWeekDays {', 'for from := 0; from < KnownPaymentsWindowDays-2; from += paymentsWeekDays {')])
x(CH, 'CH88 неделя из шести дней', [('paymentsWeekDays = 7', 'paymentsWeekDays = 6')])
x(CH, 'CH89 неделя из восьми дней', [('paymentsWeekDays = 7', 'paymentsWeekDays = 8')])
x(CH, 'CH90 просрочка добавляется к первой неделе', [('week.AmountKopecks -= known.OverdueKopecks', 'week.AmountKopecks += known.OverdueKopecks')])
x(CH, 'CH91 просрочка не вычитается из первой недели', [('week.AmountKopecks -= known.OverdueKopecks', '_ = known.OverdueKopecks')])
x(CH, 'CH92 просрочка вычитается из второй недели', [('if from == 0 {', 'if from == paymentsWeekDays {')])
x(CH, 'CH93 просрочка вычитается из каждой недели', [('if from == 0 {', 'if from >= 0 {')])
x(CH, 'CH94 итог — последняя неделя', [('total += week.AmountKopecks', 'total = week.AmountKopecks')])
x(CH, 'CH95 сроки без суммы не складываются по неделе', [('week.UnknownAmountCount += known.UnknownAmountByDay[d]', 'week.UnknownAmountCount = known.UnknownAmountByDay[d]')])
x(CH, 'CH96 суммы недели не складываются по дням', [('week.AmountKopecks += known.Outflows[d]', 'week.AmountKopecks = known.Outflows[d]')])
x(CH, 'CH97 последний день недели пропущен', [('for d := from; d <= to; d++ {', 'for d := from; d < to; d++ {')])
x(CH, 'CH98 окно заканчивается днём раньше', [('chart.WindowTo = datePtr(asOf.AddDate(0, 0, KnownPaymentsWindowDays))', 'chart.WindowTo = datePtr(asOf.AddDate(0, 0, KnownPaymentsWindowDays-1))')])
x(CH, 'CH99 неделя начинается с последнего дня', [('From: newDate(asOf.AddDate(0, 0, from)), To:', 'From: newDate(asOf.AddDate(0, 0, to)), To:')])
x(CH, 'CH100 в неделе на день меньше', [('Days: to - from + 1,', 'Days: to - from,')])
x(CH, 'CH101 просрочка берёт число платежей без срока', [('chart.OverdueKopecks, chart.OverdueCount = &overdue, known.OverdueCount', 'chart.OverdueKopecks, chart.OverdueCount = &overdue, known.UndatedPayablesCount')])
x(CH, 'CH102 без срока берёт число просроченных', [('chart.UndatedKopecks, chart.UndatedCount = &undated, known.UndatedPayablesCount', 'chart.UndatedKopecks, chart.UndatedCount = &undated, known.OverdueCount')])
x(CH, 'CH103 счётчик просроченных не передан', [('chart.OverdueKopecks, chart.OverdueCount = &overdue, known.OverdueCount', 'chart.OverdueKopecks, chart.OverdueCount = &overdue, 0')])
x(CH, 'CH104 сроков без суммы в ответе нет', [('chart.UnknownAmountCount = known.UnknownAmountDeadlines', 'chart.UnknownAmountCount = 0')])
x(CH, 'CH105 разные as_of отчётов не отвергаются', [('|| !pay.AsOf.Time().Equal(dl.AsOf.Time()) {', '|| false {')])
x(CH, 'CH106 платежи: кредиторка не той транзакции', [('pay, err := tx.Payables(ctx, clientID)', 'pay, err := s.Payables(ctx, clientID)')])
x(CH, 'CH107 платежи: сроки не той транзакции', [('dl, err := tx.Deadlines(ctx, clientID)', 'dl, err := s.Deadlines(ctx, clientID)')])
x(CH, 'CH108 платежи: клиент кредиторки не тот', [('pay, err := tx.Payables(ctx, clientID)', 'pay, err := tx.Payables(ctx, uuid.Nil)')])
x(CH, 'CH109 платежи: клиент сроков не тот', [('dl, err := tx.Deadlines(ctx, clientID)', 'dl, err := tx.Deadlines(ctx, uuid.Nil)')])
x(CH, 'CH110 поток читается вне транзакции снимка', [('return tx.chartCashflow(ctx, clientID, period, months)', 'return s.chartCashflow(ctx, clientID, period, months)')])
x(CH, 'CH111 остаток читается вне транзакции снимка', [('return tx.chartBalance(ctx, clientID, period, months)', 'return s.chartBalance(ctx, clientID, period, months)')])
# --- G. известные платежи (known_payments.go)
x(KP, 'KP1 день 30 вне окна', [('if days > KnownPaymentsWindowDays {', 'if days >= KnownPaymentsWindowDays {')])
x(KP, 'KP2 просрочка не поднимается до дня 0', [('return max(days, 0), true', 'return days, true')])
x(KP, 'KP3 платёж дня 30 попадает на день 0', [('return max(days, 0), true', 'return max(days, 0) % 30, true')])
x(KP, 'KP4 окно 31 день', [('const KnownPaymentsWindowDays = 30', 'const KnownPaymentsWindowDays = 31')])
x(KP, 'KP5 срок сегодня считается просрочкой', [('if DaysBetween(asOf, p.DueDate.Time()) < 0 {', 'if DaysBetween(asOf, p.DueDate.Time()) <= 0 {')])
x(KP, 'KP6 просрочка не складывается', [('k.OverdueKopecks += p.AmountKopecks', 'k.OverdueKopecks = p.AmountKopecks')])
x(KP, 'KP7 просроченных платежей вдвое', [('k.OverdueCount++', 'k.OverdueCount += 2')])
x(KP, 'KP8 без срока не складывается', [('k.UndatedPayablesKopecks += p.AmountKopecks', 'k.UndatedPayablesKopecks = p.AmountKopecks')])
x(KP, 'KP9 без срока не считается по числу', [('k.UndatedPayablesCount++', 'k.UndatedPayablesCount += 0')])
x(KP, 'KP10 срок без суммы не по дням', [('\t\t\tk.UnknownAmountByDay[d]++\n', '')])
x(KP, 'KP11 срок без суммы не считается', [('\t\t\tk.UnknownAmountDeadlines++\n', '')])
x(KP, 'KP12 срок без суммы падает дальше', [('if it.AmountKopecks == nil {', 'if false && it.AmountKopecks == nil {')])
x(KP, 'KP13 сумма срока не складывается', [('k.Outflows[d] += *it.AmountKopecks', 'k.Outflows[d] = *it.AmountKopecks')])
x(KP, 'KP14 платёж кредиторки не складывается', [('k.Outflows[d] += p.AmountKopecks', 'k.Outflows[d] = p.AmountKopecks')])
x(KP, 'KP15 платёж за окном падает на день 0', [('\t\t\treturn 0, false', '\t\t\treturn 0, true')])
# --- H. тексты (charts_text.go)
x(CT, 'CT1 нет данных: другой текст', [('const chartNoDataText = "Данных ещё нет, синхронизация не прошла."', 'const chartNoDataText = "Данных нет."')])
x(CT, 'CT2 подпись мая другая', [('"Апр", "Май", "Июн"', '"Апр", "Мая", "Июн"')])
x(CT, 'CT3 подпись декабря за пределами таблицы', [('monthsShort[int(t.Month())-1]', 'monthsShort[int(t.Month())%12]')])
x(CT, 'CT4 месяц с запятой перед годом', [('"%s %d"', '"%s, %d"')])
x(CT, 'CT5 периоды неполного и целого месяца местами', [('func periodPhrase(p PeriodView) string {\n\tif p.Partial {', 'func periodPhrase(p PeriodView) string {\n\tif !p.Partial {')])
x(CT, 'CT6 «до» вместо «по» в периоде', [('"С %d по %s"', '"С %d до %s"')])
x(CT, 'CT7 целый месяц в именительном падеже', [('return "В " + format.MonthPrepositional(p.From.Time().Month())', 'return "В " + format.MonthNominative(p.From.Time().Month())')])
x(CT, 'CT8 нулевая прибыль — убыток', [('if kopecks < 0 {\n\t\treturn "убыток "', 'if kopecks <= 0 {\n\t\treturn "убыток "')])
x(CT, 'CT9 убыток с минусом', [('return "убыток " + format.Rubles(-kopecks)', 'return "убыток " + format.Rubles(kopecks)')])
x(CT, 'CT10 прибыль словом «убыток»', [('return "прибыль " + format.Rubles(kopecks)', 'return "убыток " + format.Rubles(kopecks)')])
x(CT, 'CT11 первая дата данных без года', [('format.LongDateBreakable(dataFrom.Time())', 'format.DayMonth(dataFrom.Time())')])
x(CT, 'CT12 нет первой даты: фраза всё равно', [('if dataFrom == nil {\n\t\treturn ""', 'if dataFrom != nil {\n\t\treturn ""')])
x(CT, 'CT13 остаток без года', [('"Остаток на " + format.LongDateBreakable(asOf)', '"Остаток на " + format.DayMonth(asOf)')])
x(CT, 'CT14 остаток: неполный месяц без пометки', [('\t\tif p.Partial {\n\t\t\t// У неполного месяца', '\t\tif !p.Partial {\n\t\t\t// У неполного месяца')])
x(CT, 'CT15 остаток: неполный месяц подписан началом месяца', [('label += ", на " + format.DayMonth(months[i].To)', 'label += ", на " + format.DayMonth(months[i].From)')])
x(CT, 'CT16 остаток: пропуск не в первой точке', [('if i == 0 {\n\t\t\t\tfirstMissing = true', 'if i == 1 {\n\t\t\t\tfirstMissing = true')])
x(CT, 'CT17 остаток: дата начала данных без пропуска', [('\tif firstMissing {\n\t\ttail = dataFromSentence(c.DataFrom)', '\tif !firstMissing {\n\t\ttail = dataFromSentence(c.DataFrom)')])
x(CT, 'CT18 остаток: «нет данных» другим текстом', [('parts = append(parts, label+" — нет данных")\n\t\t\tif i == 0', 'parts = append(parts, label+" — пусто")\n\t\t\tif i == 0')])
x(CT, 'CT19 остаток: речь без заголовка', [('speech = "Деньги на счёте. Остаток на конец месяца: "', 'speech = "Остаток на конец месяца: "')])
x(CT, 'CT20 поток: доходы и расходы местами в строке', [('"доходы " + format.Rubles(*p.IncomeKopecks) + ", расходы " + format.Rubles(*p.ExpenseKopecks)', '"доходы " + format.Rubles(*p.ExpenseKopecks) + ", расходы " + format.Rubles(*p.IncomeKopecks)')])
x(CT, 'CT21 поток: строка о первом месяце, а не о последнем', [('if p.IncomeKopecks != nil {\n\t\t\tlast = i', 'if p.IncomeKopecks != nil && last < 0 {\n\t\t\tlast = i')])
x(CT, 'CT22 поток: нет данных другим текстом', [('summary = "За эти месяцы данных ещё нет."', 'summary = "Нет данных."')])
x(CT, 'CT23 поток: неполный месяц без пометки в речи', [('\t\tif p.Partial {\n\t\t\tlabel += ", данные на "', '\t\tif !p.Partial {\n\t\t\tlabel += ", данные на "')])
x(CT, 'CT24 поток: период строки не того месяца', [('m := months[last]', 'm := months[0]')])
x(CT, 'CT25 расходы: ноль и меньше — «не было»', [('if total == 0 {\n\t\tsummary = phrase', 'if total <= 0 {\n\t\tsummary = phrase')])
x(CT, 'CT26 расходы: главная статья — свёртка', [('if top := c.Items[0]; !top.Other {', 'if top := c.Items[0]; top.Other {')])
x(CT, 'CT27 расходы: доля в процентах без деления', [('format.Percent(top.ShareBps)', 'format.Percent(top.ShareBps/100)')])
x(CT, 'CT28 расходы: дата начала данных в краткой строке, когда её нет', [('\tif c.DataFrom != nil && c.DataFrom.Time().After(c.Period.From.Time()) {\n\t\tsummary +=', '\tif c.DataFrom != nil && c.DataFrom.Time().Before(c.Period.From.Time()) {\n\t\tsummary +=')])
x(CT, 'CT29 расходы: дата начала данных в речи, когда её нет', [('\tif c.DataFrom != nil && c.DataFrom.Time().After(c.Period.From.Time()) {\n\t\tspeech +=', '\tif c.DataFrom != nil && c.DataFrom.Time().Before(c.Period.From.Time()) {\n\t\tspeech +=')])
x(CT, 'CT30 расходы: склонение «статья» (много)', [('"статья", "статьи", "статей"', '"статья", "статьи", "статьи"')])
x(CT, 'CT31 расходы: склонение «статья» (несколько)', [('"статья", "статьи", "статей"', '"статья", "статей", "статей"')])
x(CT, 'CT32 расходы: прошлого периода не было', [('if it.PreviousAmountKopecks > 0 {', 'if it.PreviousAmountKopecks >= 0 {')])
x(CT, 'CT33 расходы: свёртка названа статьёй', [('if it.Other {\n\t\t\tname =', 'if !it.Other {\n\t\t\tname =')])
x(CT, 'CT34 дебиторы: нулевой долг — «нет долгов» только при нуле', [('if c.TotalKopecks == 0 {\n\t\ttext := "Долгов', 'if c.TotalKopecks != 0 {\n\t\ttext := "Долгов')])
x(CT, 'CT35 дебиторы: просрочка при неизвестном as_of', [('if c.OverdueKopecks != nil {\n\t\tsummary +=', 'if c.OverdueKopecks == nil {\n\t\tsummary +=')])
x(CT, 'CT36 дебиторы: названия корзин 1–30 и 31–60 местами', [('BucketOverdue1to30:  "просрочка до 30 дней",\n\tBucketOverdue31to60: "просрочка от 31 до 60 дней",', 'BucketOverdue1to30:  "просрочка от 31 до 60 дней",\n\tBucketOverdue31to60: "просрочка до 30 дней",')])
x(CT, 'CT37 дебиторы: долг с нулевой суммой скрыт', [('if b.AmountKopecks != 0 || b.Count != 0 {', 'if b.AmountKopecks != 0 && b.Count != 0 {')])
x(CT, 'CT38 дебиторы: пустые корзины показаны', [('if b.AmountKopecks != 0 || b.Count != 0 {', 'if true {')])
x(CT, 'CT39 платежи: просрочка всегда в тексте', [('if c.OverdueCount > 0 {', 'if c.OverdueCount >= 0 {')])
x(CT, 'CT40 платежи: без срока всегда в тексте', [('if c.UndatedCount > 0 {', 'if c.UndatedCount >= 0 {')])
x(CT, 'CT41 платежи: сроки без суммы всегда в тексте', [('if c.UnknownAmountCount > 0 {\n\t\textras', 'if c.UnknownAmountCount >= 0 {\n\t\textras')])
x(CT, 'CT42 платежи: склонение «платёж» у просрочки (несколько)', [('int64(c.OverdueCount), "платёж", "платежа", "платежей"', 'int64(c.OverdueCount), "платёж", "платежей", "платежей"')])
x(CT, 'CT43 платежи: склонение «платёж» у просрочки (много)', [('int64(c.OverdueCount), "платёж", "платежа", "платежей"', 'int64(c.OverdueCount), "платёж", "платежа", "платежа"')])
x(CT, 'CT44 платежи: склонение «срок» в итоге (несколько)', [('int64(c.UnknownAmountCount), "срок", "срока", "сроков"', 'int64(c.UnknownAmountCount), "срок", "сроков", "сроков"')])
x(CT, 'CT45 платежи: склонение «срок» в итоге (много)', [('int64(c.UnknownAmountCount), "срок", "срока", "сроков"', 'int64(c.UnknownAmountCount), "срок", "срока", "срока"')])
x(CT, 'CT51 платежи: склонение «платёж» без срока (несколько)', [('int64(c.UndatedCount), "платёж", "платежа", "платежей"', 'int64(c.UndatedCount), "платёж", "платежей", "платежей"')])
x(CT, 'CT52 платежи: склонение «платёж» без срока (много)', [('int64(c.UndatedCount), "платёж", "платежа", "платежей"', 'int64(c.UndatedCount), "платёж", "платежа", "платежа"')])
x(CT, 'CT53 платежи: склонение «срок» у недели (несколько)', [('int64(w.UnknownAmountCount), "срок", "срока", "сроков"', 'int64(w.UnknownAmountCount), "срок", "сроков", "сроков"')])
x(CT, 'CT54 платежи: склонение «срок» у недели (много)', [('int64(w.UnknownAmountCount), "срок", "срока", "сроков"', 'int64(w.UnknownAmountCount), "срок", "срока", "срока"')])
x(CT, 'CT46 платежи: «нет платежей» при ненулевой сумме', [('if *c.TotalKopecks == 0 {\n\t\tsummary', 'if *c.TotalKopecks != 0 {\n\t\tsummary')])
x(CT, 'CT47 платежи: окно по началу, а не по концу', [('window := "по " + format.LongDateBreakable(c.WindowTo.Time())', 'window := "по " + format.LongDateBreakable(c.WindowFrom.Time())')])
x(CT, 'CT48 платежи: срок без суммы у недели всегда', [('if w.UnknownAmountCount > 0 {', 'if w.UnknownAmountCount >= 0 {')])
x(CT, 'CT49 платежи: речь без «включительно»', [('" включительно: "', '": "')])
x(CT, 'CT50 платежи: неделя с конца', [('part := "с " + format.DayMonth(w.From.Time())', 'part := "с " + format.DayMonth(w.To.Time())')])
# --- I. обработчик (handlers/charts.go)
x(HC, 'HD1 пустой параметр недопустим', [('if raw == "" {\n\t\treturn def, nil', 'if raw == "x" {\n\t\treturn def, nil')])
x(HC, 'HD2 длина числа не ограничена', [('if len(raw) > 3 {', 'if false {')])
x(HC, 'HD3 цифра 9 недопустима', [("r < '0' || r > '9'", "r < '0' || r > '8'")])
x(HC, 'HD4 цифра 0 недопустима', [("r < '0' || r > '9'", "r < '1' || r > '9'")])
x(HC, 'HD5 разряд числа неверен', [("n = n*10 + int(r-'0')", "n = n*10 + int(r-'0') + 1")])
x(HC, 'HD6 разряд числа без умножения', [("n = n*10 + int(r-'0')", "n = n + int(r-'0')")])
x(HC, 'HD7 нечисло отвечает 422', [('return 0, &requestError{status: http.StatusBadRequest, code: code}\n\t}\n\tn := 0', 'return 0, &requestError{status: http.StatusUnprocessableEntity, code: code}\n\t}\n\tn := 0')])
x(HC, 'HD8 слишком длинное число отвечает 422', [('if len(raw) > 3 {\n\t\treturn 0, &requestError{status: http.StatusBadRequest', 'if len(raw) > 3 {\n\t\treturn 0, &requestError{status: http.StatusUnprocessableEntity')])
x(HC, 'HD9 неизвестная метрика другим кодом', [('code: "invalid_metric"', 'code: "bad_metric"')])
x(HC, 'HD10 неизвестная метрика отвечает 200', [('return struct{}{}, &requestError{status: http.StatusBadRequest, code: "invalid_metric"}', 'return struct{}{}, nil')])
x(HC, 'HD11 неизвестная метрика отвечает 404', [('return struct{}{}, &requestError{status: http.StatusBadRequest, code: "invalid_metric"}', 'return struct{}{}, &requestError{status: http.StatusNotFound, code: "invalid_metric"}')])
x(HC, 'HD12 months вне диапазона отвечает кодом top', [('case errors.Is(err, reports.ErrInvalidMonths):\n\t\treturn &requestError{status: http.StatusBadRequest, code: "invalid_months"}', 'case errors.Is(err, reports.ErrInvalidMonths):\n\t\treturn &requestError{status: http.StatusBadRequest, code: "invalid_top"}')])
x(HC, 'HD13 top вне диапазона отвечает кодом months', [('case errors.Is(err, reports.ErrInvalidTop):\n\t\treturn &requestError{status: http.StatusBadRequest, code: "invalid_top"}', 'case errors.Is(err, reports.ErrInvalidTop):\n\t\treturn &requestError{status: http.StatusBadRequest, code: "invalid_months"}')])
x(HC, 'HD14 ошибка months вне диапазона уходит 500', [('case errors.Is(err, reports.ErrInvalidMonths):\n\t\treturn &requestError{status: http.StatusBadRequest, code: "invalid_months"}\n', 'case errors.Is(err, reports.ErrInvalidMonths) && false:\n\t\treturn &requestError{status: http.StatusBadRequest, code: "invalid_months"}\n')])
x(HC, 'HD15 синтаксис периода не проверяется для всех метрик', [('if err = reports.CheckPeriodSyntax(period); err != nil {\n\t\t\treturn 0, 0, err\n\t\t}', '')])
x(HC, 'HD16 порядок: top разбирается раньше months', [('months, err = intParam(monthsRaw, reports.ChartDefaultMonths, "invalid_months"); err != nil {\n\t\t\treturn 0, 0, err\n\t\t}\n\t\tif top, err = intParam(topRaw, reports.ChartDefaultTop, "invalid_top"); err != nil {', 'months, err = intParam(monthsRaw, reports.ChartDefaultMonths, "invalid_months"); false && err != nil {\n\t\t\treturn 0, 0, err\n\t\t}\n\t\tif top, err = intParam(topRaw, reports.ChartDefaultTop, "invalid_top"); err != nil {')])
x(HC, 'HD17 дебиторка: параметры не проверяются', [('serve(c, "charts receivables_aging", func(ctx context.Context, id uuid.UUID) (reports.AgingChart, error) {\n\t\t\tif _, _, err := params(); err != nil {\n\t\t\t\treturn reports.AgingChart{}, err\n\t\t\t}\n', 'serve(c, "charts receivables_aging", func(ctx context.Context, id uuid.UUID) (reports.AgingChart, error) {\n')])
x(HC, 'HD18 платежи: параметры не проверяются', [('serve(c, "charts payments_30d", func(ctx context.Context, id uuid.UUID) (reports.PaymentsChart, error) {\n\t\t\tif _, _, err := params(); err != nil {\n\t\t\t\treturn reports.PaymentsChart{}, err\n\t\t\t}\n', 'serve(c, "charts payments_30d", func(ctx context.Context, id uuid.UUID) (reports.PaymentsChart, error) {\n')])
x(HC, 'HD19 остаток получает top вместо months', [('h.Service.ChartBalanceSeries(ctx, id, period, months)', 'h.Service.ChartBalanceSeries(ctx, id, period, top)'), ('months, _, err := params()\n\t\t\tif err != nil {\n\t\t\t\treturn reports.BalanceChart{}, err', 'months, top, err := params()\n\t\t\t_ = months\n\t\t\tif err != nil {\n\t\t\t\treturn reports.BalanceChart{}, err')])
x(HC, 'HD20 поток получает top вместо months', [('h.Service.ChartCashflowSeries(ctx, id, period, months)', 'h.Service.ChartCashflowSeries(ctx, id, period, top)'), ('months, _, err := params()\n\t\t\tif err != nil {\n\t\t\t\treturn reports.CashflowChart{}, err', 'months, top, err := params()\n\t\t\t_ = months\n\t\t\tif err != nil {\n\t\t\t\treturn reports.CashflowChart{}, err')])
x(HC, 'HD21 расходы получают months вместо top', [('h.Service.ChartExpensesByCategorySeries(ctx, id, period, top)', 'h.Service.ChartExpensesByCategorySeries(ctx, id, period, months)'), ('_, top, err := params()', 'months, _, err := params()')])
x(HC, 'HD22 остаток без периода', [('h.Service.ChartBalanceSeries(ctx, id, period, months)', 'h.Service.ChartBalanceSeries(ctx, id, "", months)')])
x(HC, 'HD23 поток без периода', [('h.Service.ChartCashflowSeries(ctx, id, period, months)', 'h.Service.ChartCashflowSeries(ctx, id, "", months)')])
x(HC, 'HD24 расходы без периода', [('h.Service.ChartExpensesByCategorySeries(ctx, id, period, top)', 'h.Service.ChartExpensesByCategorySeries(ctx, id, "", top)')])
x(HC, 'HD25 остаток отвечает данными потока', [('h.Service.ChartBalanceSeries(ctx, id, period, months)\n\t\t\treturn out, chartError(err)', 'h.Service.ChartBalanceSeries(ctx, id, period, months)\n\t\t\treturn out, nil')])
x(HC, 'HD26 дебиторка с чужим клиентом', [('return h.Service.ChartReceivablesAgingSeries(ctx, id)', 'return h.Service.ChartReceivablesAgingSeries(ctx, uuid.Nil)')])
x(HC, 'HD27 платежи с чужим клиентом', [('return h.Service.ChartPayments30dSeries(ctx, id)', 'return h.Service.ChartPayments30dSeries(ctx, uuid.Nil)')])
# --- J. дата в текстах графиков без длинной цепочки (2026-11-14): LongDateBreakable (format/date.go) и её три места в charts_text.go
PF = ['./internal/format', './internal/reports']
x(CT, 'CT55 остаток: прежняя длинная дата', [('"Остаток на " + format.LongDateBreakable(asOf)', '"Остаток на " + format.LongDate(asOf)')])
x(CT, 'CT56 начало данных: прежняя длинная дата', [('format.LongDateBreakable(dataFrom.Time())', 'format.LongDate(dataFrom.Time())')])
x(CT, 'CT57 платежи: окно с прежней длинной датой', [('window := "по " + format.LongDateBreakable(c.WindowTo.Time())', 'window := "по " + format.LongDate(c.WindowTo.Time())')])
x(FD, 'FD1 год отделён неразрывным пробелом', [('return DayMonth(t) + " " + strconv.Itoa(t.Year()) + nbsp + "года"', 'return DayMonth(t) + nbsp + strconv.Itoa(t.Year()) + nbsp + "года"')], PF)
x(FD, 'FD2 «года» отделено обычным пробелом', [('return DayMonth(t) + " " + strconv.Itoa(t.Year()) + nbsp + "года"', 'return DayMonth(t) + " " + strconv.Itoa(t.Year()) + " года"')], PF)
x(FD, 'FD3 без слова «года»', [('return DayMonth(t) + " " + strconv.Itoa(t.Year()) + nbsp + "года"', 'return DayMonth(t) + " " + strconv.Itoa(t.Year())')], PF)
x(FD, 'FD4 вместо года день', [('return DayMonth(t) + " " + strconv.Itoa(t.Year()) + nbsp + "года"', 'return DayMonth(t) + " " + strconv.Itoa(t.Day()) + nbsp + "года"')], PF)
x(FD, 'FD5 прежняя длинная дата', [('return DayMonth(t) + " " + strconv.Itoa(t.Year()) + nbsp + "года"', 'return LongDate(t)')], PF)
x(FD, 'FD6 порог 22', [('const MaxNoBreakRun = 14', 'const MaxNoBreakRun = 22')], PF)
x(FD, 'FD7 порог 10', [('const MaxNoBreakRun = 14', 'const MaxNoBreakRun = 10')], PF)
x(FD, 'FD8 день и месяц с обычным пробелом', [('return DayMonth(t) + " " + strconv.Itoa(t.Year()) + nbsp + "года"', 'return strconv.Itoa(t.Day()) + " " + monthsGenitive[monthIndex(t.Month())] + " " + strconv.Itoa(t.Year()) + nbsp + "года"')], PF)
M = [m for m in M if m]


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def test_cmd(pkgs):
    cmd = ['go', 'test'] + pkgs + ['-run', RUN, '-count=1', '-p', '1', '-timeout', '300s']
    if SKIP:
        cmd += ['-skip', SKIP]
    return cmd


def main():
    allpk = sorted({p for m in M for p in m[3]})
    base = run(test_cmd(allpk))
    if base.returncode != 0:
        print('базовые тесты красные: мутации не запускались', flush=True)
        print('\n'.join(l for l in (base.stdout + base.stderr).splitlines() if l.startswith(('--- FAIL', 'FAIL', 'panic'))), flush=True)
        sys.exit(1)
    files = sorted({m[0] for m in M})
    orig = {f: open(f, encoding='utf-8').read() for f in files}
    for f in files:
        shutil.copy(f, f + '.orig')
    try:
        for fname, name, pairs, pkgs in M:
            if len(sys.argv) > 1 and not name.startswith(tuple(sys.argv[1:])):
                continue
            text, bad = orig[fname], None
            for p in pairs:
                old, new = p[0], p[1]
                want = p[2] if len(p) > 2 else 1
                if text.count(old) != want:
                    bad = 'шаблон найден %d раз' % text.count(old)
                    break
                text = text.replace(old, new)
            if bad:
                print('ШАБЛОН НЕ НАЙДЕН   %s (%s)' % (name, bad), flush=True)
                continue
            open(fname, 'w', encoding='utf-8').write(text)
            try:
                if run(['go', 'vet', './...']).returncode != 0:
                    print('НЕ КОМПИЛИРУЕТСЯ   %s' % name, flush=True)
                    continue
                out = run(test_cmd(pkgs))
                body = out.stdout + out.stderr
                first = next((l for l in body.splitlines() if l.startswith('--- FAIL') or l.startswith('panic')), '')
                print(('ПОЙМАНА            ' if out.returncode != 0 and first else 'НЕ ПОЙМАНА         ') + name + ': ' + first, flush=True)
            finally:
                open(fname, 'w', encoding='utf-8').write(orig[fname])
    finally:
        for f in files:
            shutil.copy(f + '.orig', f)
            os.remove(f + '.orig')
    ok = all(open(f, encoding='utf-8').read() == t for f, t in orig.items())
    print('файлы восстановлены' if ok else 'ОШИБКА: файлы отличаются', flush=True)


main()
