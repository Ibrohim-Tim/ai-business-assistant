"""Проверки run_all.sh по подписке демо-клиента: скрипт пишет подписку только демо-клиенту и только через команду subscription.

Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import os
import pathlib
import re
import unittest
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "run_all.sh")


def script_text():
    with open(SCRIPT, encoding="utf-8") as f:
        return f.read()


def code_lines(text):
    """Строки без комментариев (целиком закомментированных и после ' #')."""
    out = []
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("#"):
            continue
        out.append(line)
    return "\n".join(out)


class SubscriptionInRunAll(unittest.TestCase):
    def test_the_script_is_found(self):
        self.assertIn("set_demo_subscription", script_text())

    def test_subscription_is_written_by_one_call_for_the_demo_client_only(self):
        calls = re.findall(r'"\$T/subscription"\s+[a-z][^\n]*', code_lines(script_text()))
        self.assertEqual(len(calls), 1, calls)
        call = calls[0]
        self.assertIn(' set --client "$id" --until "$1"', call)
        # id берётся только из файла, который пишет issue_code_to, когда issuecode подтвердил заданный DEMO_CLIENT_ID
        text = code_lines(script_text())
        self.assertRegex(text, r'id="\$\(cat "\$f"')
        self.assertIn('local f="${2:-$T/demo_client_id}"', text)  # по умолчанию первый демо-клиент; второй передаёт файл, который пишет issue_income_code_to
        self.assertIn('[ "$printed" = "$INCOME_CLIENT_ID" ]', text)
        self.assertIn('[ "$printed" = "$SALES_CLIENT_ID" ]', text)
        self.assertIn('[ "$printed" = "$DEMO_CLIENT_ID" ]', text)
        # каждый --client в скрипте несёт явный id: подписка берёт $id, остальные команды DEMO_CLIENT_ID
        values = re.findall(r'--client\s+("[^"]+")', text)
        self.assertTrue(values)
        for v in values:
            self.assertIn(v, ('"$id"', '"$DEMO_CLIENT_ID"', '"$INCOME_CLIENT_ID"', '"$SALES_CLIENT_ID"'))

    def test_no_clear_and_no_other_clients(self):
        text = code_lines(script_text())
        self.assertNotRegex(text, r'"\$T/subscription"\s+clear')
        self.assertNotRegex(text, r'"\$T/subscription"\s+show')
        # --client со значением-идентификатором, заданным руками, в скрипте не встречается
        for m in re.finditer(r'subscription"[^\n]*--client\s+(\S+)', text):
            self.assertEqual(m.group(1), '"$id"')

    def test_demo_client_id_is_validated_as_uuid_and_comes_from_issuecode(self):
        text = code_lines(script_text())
        self.assertRegex(text, r"awk '/\^client_id:/ \{print \$2\}'")
        self.assertIn("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", text)

    def test_subscription_binary_is_built_from_the_repository(self):
        self.assertIn('go build -o "$T/subscription" ./cmd/subscription', script_text())


def block(text, start, end):
    i = text.index(start)
    return text[i : text.index(end, i)]


class HostCommandsForTheExpiredScreen(unittest.TestCase):
    """Слой 2 и слой 5 просрочивают подписку ДЕМО-клиента командами хоста и возвращают её; других записей нет."""

    def test_commands_are_in_the_whitelist_comment(self):
        text = script_text()
        self.assertIn("expire_demo_subscription, restore_demo_subscription", text)

    def test_expire_sets_yesterday_and_marks_the_flag(self):
        body = block(code_lines(script_text()), "expire_demo_subscription)", "restore_demo_subscription)")
        self.assertIn('set_demo_subscription "$(msk_date -1d)"', body)
        self.assertIn('touch "$T/sub_expired"', body)
        self.assertNotIn("--client", body)  # id берётся только внутри set_demo_subscription

    def test_restore_sets_plus_thirty_and_clears_the_flag(self):
        body = block(code_lines(script_text()), "restore_demo_subscription)", "exhaust_insight_quota)")
        self.assertIn('set_demo_subscription "$(msk_date +30d)"', body)
        self.assertIn('rm -f "$T/sub_expired"', body)
        self.assertNotIn("--client", body)

    def test_cleanup_restores_the_subscription_when_the_flag_is_left(self):
        body = block(code_lines(script_text()), "cleanup() {", "trap cleanup EXIT")
        self.assertIn('[ -f "$T/sub_expired" ]', body)
        self.assertIn('set_demo_subscription "$(msk_date +30d)"', body)
        # возврат идёт до остановки сервера и удаления временного каталога
        self.assertLess(body.index("sub_expired"), body.index('rm -rf "$T"'))

    def test_only_one_subscription_write_exists_still(self):
        calls = re.findall(r'"\$T/subscription"\s+[a-z][^\n]*', code_lines(script_text()))
        self.assertEqual(len(calls), 1, calls)


if __name__ == "__main__":
    unittest.main()


class ChartsInRunAll(unittest.TestCase):
    """Живые проверки графиков в эталоне run_all.sh: эталонная команда, 403 по подписке, сверка до копейки, без значений в выводе."""

    def test_chartref_is_built_from_the_repository_and_run_without_database(self):
        text = code_lines(script_text())
        self.assertIn('go build -o "$T/chartref" ./cmd/chartref', text)
        self.assertEqual(len(re.findall(r'"\$T/chartref"\s+--months', text)), 1)

    def test_balance_and_cashflow_are_fetched_with_the_token_header(self):
        text = code_lines(script_text())
        for metric in ("balance&months=6", "cashflow&months=6"):
            self.assertRegex(text, r'-H @"\$T/hdr" "\$BASE/v1/charts/series\?metric=' + re.escape(metric) + '"')

    def test_all_six_metrics_are_closed_by_an_expired_subscription(self):
        text = code_lines(script_text())
        self.assertIn("for m in balance cashflow expenses_by_category receivables_aging payments_30d receivables_debtors; do", text)
        self.assertIn('[ "$k4" != " 403 403 403 403 403 403" ]', text)
        # у списка должников в запросе есть корзина (как у приложения), порядок параметров: metric первым
        self.assertIn('[ "$m" = "receivables_debtors" ] && q="$q&bucket=overdue_1_30"', text)
        self.assertIn('"$BASE/v1/charts/series?$q"', text)
        self.assertIn('"payments_30d", "receivables_debtors"):', text)
        # и после возврата подписки график снова открыт
        self.assertIn('[ "$k5" != "200" ]', text)

    def test_comparison_prints_what_differs_but_not_values(self):
        text = script_text()
        i = text.index("графики не совпали с независимым эталоном")
        message = text[i - 200:i + 400]
        self.assertIn("(%s)", message)
        # в сообщении о расхождении нет значений ответа (форматирование только названия проверки)
        self.assertNotIn("%d", message)
        self.assertNotIn("kopecks", message[message.index("print("):])

    def test_no_writing_commands_added_for_charts(self):
        # график только читается: никаких записей в базу и новых вызовов subscription/tokens ради графиков
        text = code_lines(script_text())
        self.assertEqual(len(re.findall(r'"\$T/subscription"\s+[a-z][^\n]*', text)), 1)
        self.assertNotRegex(text, r'chartref[^\n]*(psql|DATABASE_URL)')

    def test_limit_remark_is_not_misleading(self):
        text = script_text()
        self.assertIn("лимит сервера 30 в час на клиента действует только на карточку и /ask", text)
        self.assertIn("отчёты и графики без лимита", text)


class ChartsTabInLayer1(unittest.TestCase):
    """Слой 1 для «Графиков»: эталон для приложения, точные числа запросов по метрикам, согласованность с app_flow_test.dart."""

    FLOW = os.path.join(HERE, "..", "app_flow_test.dart")

    def flow_text(self):
        with open(self.FLOW, encoding="utf-8") as f:
            return f.read()

    def test_all_five_metrics_are_fetched_for_the_reference_with_the_token_header(self):
        text = code_lines(script_text())
        for metric in ("expenses_by_category", "receivables_aging", "payments_30d"):
            self.assertRegex(text, r'-H @"\$T/hdr" "\$BASE/v1/charts/series\?metric=' + metric + '"')
        self.assertIn('[ "$c8" = "200" ] && [ "$c9" = "200" ] && [ "$c10" = "200" ]', text)

    def test_reference_file_gets_charts_from_chartref_and_api_texts(self):
        text = script_text()
        self.assertIn('"charts": charts', text)
        self.assertIn('"balance": cref["balance"]', text)   # числа остатка и потока из независимого расчёта, не из ответа API
        self.assertIn('"cashflow": cref["cashflow"]', text)
        self.assertIn('"texts":', text)
        self.assertIn('"has_values":', text)
        # файл эталона получает пути в этом порядке (чтение sys.argv[7:13])
        self.assertIn("sys.argv[7:13]", text)
        for name in ("chart_balance", "chart_cashflow", "chart_ref", "chart_expenses", "chart_aging", "chart_payments"):
            self.assertIn('"$T/%s.json"' % name, text)

    def test_charts_are_counted_per_metric_by_prefix_because_gin_logs_the_query(self):
        text = code_lines(script_text())
        self.assertIn('grep -cF "\\"/v1/charts/series?metric=$1"', text)
        self.assertIn("grep -cF '\"/v1/charts/series?'", text)
        self.assertIn('for m in $CH_METRICS', text)
        self.assertIn("CH_METRICS=\"balance cashflow expenses_by_category receivables_aging payments_30d receivables_debtors\"", text)

    def test_host_command_counts_charts_per_metric_with_only_numbers(self):
        text = code_lines(script_text())
        body = block(text, "server_log_count)", "server_log_last)")
        for name, metric in (("charts_balance", "balance"), ("charts_cashflow", "cashflow"), ("charts_expenses", "expenses_by_category"),
                             ("charts_receivables", "receivables_aging"), ("charts_payments", "payments_30d")):
            self.assertIn('%s) ' % name, body)
            self.assertIn('echo "ok $(count_chart_metric %s)"' % metric, body)
        self.assertNotIn("cat ", body)

    def test_debtors_lists_are_fetched_per_bucket_and_compared_with_the_reference_to_the_kopeck(self):
        text = code_lines(script_text())
        self.assertIn("for b in current overdue_1_30 overdue_31_60 overdue_60_plus no_due_date unknown; do", text)
        self.assertRegex(text, r'-H @"\$T/hdr" "\$BASE/v1/charts/series\?metric=receivables_debtors&bucket=\$b"')
        self.assertIn('[ "$c11" = " 200 200 200 200 200 200" ]', text)
        # сверка: итог, числа, строки, остаток, сумма с рядом «Кто должен»; в сообщении только корзина и вид расхождения
        self.assertIn('assert got["total_kopecks"] == want["total_kopecks"]', text)
        # карточка «Кто должен»: корзины возраста счетов и суммы те же, что экран «Долги» покупателей (эталон debts), пустые корзины тоже
        self.assertIn('age = {b["key"]: b for b in ref["debts"]["customers"]["buckets"]}', text)
        self.assertIn('assert [b["key"] for b in aging["buckets"]] == ["0_30", "31_60", "61_90", "91_180", "181_365", "365_plus", "no_date"]', text)
        self.assertIn('assert ab["amount_kopecks"] == want_age["amount"] and ab["count"] == want_age["count"], ab["key"]', text)
        self.assertIn('assert aging["total_kopecks"] == ref["debts"]["customers"]["total"]', text)
        self.assertIn('assert g["name"] == w["name"] and g["amount_kopecks"] == w["amount_kopecks"]', text)
        self.assertIn('assert g["due_date"] == w["due_date"] and g["days_overdue"] == w["days_overdue"]', text)
        self.assertIn('assert more["count"] == want["more_count"] and more["amount_kopecks"] == want["more_kopecks"]', text)
        whole = script_text()
        i = whole.index("списки должников не совпали с независимым эталоном")
        message = whole[i - 100:i + 220]
        self.assertIn("(%s)", message)
        self.assertNotIn("name", message[message.index("print("):])
        self.assertNotIn("kopecks", message[message.index("print("):])
        # эталон для приложения: списки из независимого расчёта, с проверкой сумм
        self.assertIn('"debtors": {b["key"]: {"total": b["total_kopecks"]', text)
        self.assertIn('assert sum(i["amount"] for i in d["items"]) + d["more"] == d["total"]', text)
        # chartref запускается один раз, argv прежних блоков не сдвинут
        self.assertEqual(len(re.findall(r'"\$T/chartref"\s+--months', text)), 1)
        self.assertIn("sys.argv[7:13]", text)

    def test_host_command_counts_debtors_requests(self):
        text = code_lines(script_text())
        body = block(text, "server_log_count)", "server_log_last)")
        self.assertIn('charts_debtors)     echo "ok $(count_chart_metric receivables_debtors)"; return 0', body)
        self.assertNotIn("cat ", body)

    def test_legacy_chart_debtors_have_no_ui_requests(self):
        self.assertIn("receivables_debtors) want=0", script_text())
        self.assertNotIn("LAYER1_DEBTORS_WALKS", script_text())
        flow = self.flow_text()
        self.assertNotIn("walkReceivableBuckets", flow)
        self.assertIn("await walkChartDebts(label)", flow)
        self.assertIn("after.skip(before.length)", flow)
        self.assertIn("'list/customers/amount/overdue'", flow)
        self.assertIn("'card/customers'", flow)

    def test_debts_reference_and_status_use_demo_run_files(self):
        text = script_text()
        self.assertIn('"debts": cref["debts"]', text)
        self.assertIn('"$HERE/tools/debt_requests.py" "$SERVER_LOG" "$T/ref.json"', text)
        self.assertIn("debt_card) lpat='/v1/debts/counterparty?'", text)
        errors = Path(HERE, "..", "errors_test.dart").read_text(encoding="utf-8")
        e17 = errors[errors.index("'E17 долги"):]
        self.assertIn("await e.host.call('expire_demo_subscription')", e17)
        self.assertIn("await e.lastStatus('debt_card'), '403'", e17)
        self.assertIn("finally {\n                  await e.host.call('restore_demo_subscription')", e17)

    def test_host_command_for_charts_returns_only_a_number(self):
        text = code_lines(script_text())
        body = block(text, "server_log_count)", "server_log_last)")
        self.assertIn('charts)   echo "ok $(count_charts_all)"; return 0', body)
        self.assertNotIn("cat ", body)

    def test_expected_numbers_follow_logins_switches_and_the_flow_test(self):
        text = code_lines(script_text())
        logins = int(re.search(r"^LAYER1_LOGINS=(\d+)", text, re.M).group(1))
        switches = int(re.search(r"^LAYER1_CHART_SWITCHES=(\d+)", text, re.M).group(1))
        self.assertEqual(logins, 2)       # прогон A и прогон B
        self.assertEqual(switches, 2)     # 12 мес и обратно 6 мес
        self.assertIn("LAYER1_CHARTS_PERIODIC=$((LAYER1_LOGINS * (1 + LAYER1_CHART_SWITCHES)))", text)
        self.assertIn("LAYER1_CHARTS_STATIC=$((LAYER1_LOGINS))", text)
        self.assertEqual(logins * (1 + switches), 6)   # balance и cashflow
        # app_flow_test.dart считает то же самое на одном входе: пять запросов на открытие и по два на переключение
        flow = self.flow_text()
        self.assertIn("const chartSwitchesPerLogin = %d;" % switches, flow)
        # на одном входе: balance и cashflow — первая загрузка и по одному на переключение периода, остальные три — первая загрузка.
        # С 2026-11-14 первую загрузку остатка (и метрики детали по правилу карточки) даёт «Обзор», а не вкладка «Графики»:
        # на открытии вкладки ждут «1, если не загружено раньше, плюс переключения»; итог на вход тот же.
        flat = re.sub(r"[\s,]+", " ", flow)      # dart format переносит выражение по строкам: сравниваем без пробелов и запятых
        self.assertIn("(preloadedByOverview.contains(m) ? 0 : 1)", flat)
        self.assertIn("(m == 'balance' || m == 'cashflow' ? chartSwitchesPerLogin : 0)", flat)
        self.assertIn("for (final m in [ 'balance' 'cashflow' 'expenses' 'receivables' 'payments' ])", flat)
        # balance и cashflow ждут «периодические» числа, остальные — «постоянные»
        self.assertIn("balance) want=$LAYER1_CHARTS_PERIODIC", text)
        self.assertIn("cashflow) want=$LAYER1_CHARTS_CASHFLOW", text)
        self.assertIn("*) want=$LAYER1_CHARTS_STATIC", text)

    def test_store_filter_changes_add_cashflow_and_expenses_requests_and_follow_the_steps(self):
        text = code_lines(script_text())
        num = lambda name: int(re.search(r"^%s=(\d+)" % name, text, re.M).group(1))
        plate_walks, plate_changes = num("LAYER1_PLATE_WALKS"), num("LAYER1_PLATE_CHANGES")
        tax_walks, tax_changes = num("LAYER1_STORES_TAX_WALKS"), num("LAYER1_STORES_TAX_CHANGES")
        self.assertIn("LAYER1_FILTER_CHANGES=$((LAYER1_PLATE_WALKS * LAYER1_PLATE_CHANGES + LAYER1_STORES_TAX_WALKS * LAYER1_STORES_TAX_CHANGES))", text)
        self.assertIn("LAYER1_CHARTS_CASHFLOW=$((LAYER1_CHARTS_PERIODIC + LAYER1_FILTER_CHANGES))", text)
        self.assertIn("LAYER1_CHARTS_EXPENSES_FILTERED=$((LAYER1_CHARTS_EXPENSES + 2 * LAYER1_FILTER_CHANGES))", text)
        self.assertEqual(plate_walks * plate_changes + tax_walks * tax_changes, 10)
        # числа сверяются с самими шагами: смены набора на обход
        flow = self.flow_text()
        plate = pathlib.Path(HERE, "..", "support", "ui_pack_checks.dart").read_text(encoding="utf-8")
        tax = pathlib.Path(HERE, "..", "support", "stores_tax_checks.dart").read_text(encoding="utf-8")
        self.assertIn("static const storePlateFilterChanges = %d;" % plate_changes, plate)
        self.assertIn("static const filterChanges = %d;" % tax_changes, tax)
        # обход плашки в walkTabs один и идёт на каждом масштабе: масштабов прогона A два, прогона B один
        self.assertEqual(flow.count("uiPack.walkStorePlate(expectPresent: true)"), 1)
        self.assertEqual(flow.count("storesTax.walkStoresFilter(demoFacts)"), tax_walks)
        self.assertEqual(flow.count("storesTax.walkTaxIgnoresStoreSelection(demoFacts)"), tax_walks)
        self.assertRegex(flow, r"normalScale\s*\?\s*StoresTaxDriver\.filterChanges")
        flat = re.sub(r"[\s,]+", " ", flow)
        self.assertIn("[(1.0 'a1.0') (2.0 'b2.0')]", flat)   # прогон A: два масштаба
        self.assertIn("[(null 'cmax')]", flat)                # прогон B: один
        self.assertEqual(plate_walks, 2 + 1)

    def test_chart_details_add_exactly_one_request_per_login_and_the_numbers_agree_with_the_flow_test(self):
        text = code_lines(script_text())
        logins = int(re.search(r"^LAYER1_LOGINS=(\d+)", text, re.M).group(1))
        detail = int(re.search(r"^LAYER1_CHART_DETAIL_REQUESTS=(\d+)", text, re.M).group(1))
        self.assertEqual(detail, 1)    # «прошлый месяц» в детали «Расходы по статьям», остальные детали запросов не дают
        self.assertIn("LAYER1_CHARTS_EXPENSES=$((LAYER1_LOGINS * (1 + LAYER1_CHART_DETAIL_REQUESTS)))", text)
        self.assertEqual(logins * (1 + detail), 4)    # expenses_by_category: открытие вкладки + прошлый месяц на каждый из двух входов
        self.assertIn("expenses_by_category) want=$LAYER1_CHARTS_EXPENSES_FILTERED", text)
        # метрики receivables_aging и payments_30d остаются «постоянными» (только открытие вкладки)
        self.assertIn("*) want=$LAYER1_CHARTS_STATIC", text)
        flow = self.flow_text()
        self.assertIn("const chartDetailRequestsFirstTour = %d;" % detail, flow)
        # обход деталей: первый на вход даёт один запрос, повторные (другие масштабы) ни одного
        # «прошлый месяц» — только на первом обходе, если его не выбрали раньше на «Обзоре»
        self.assertRegex(flow, r"if \(!\(detailsToured \|\| lastMonthLoadedBeforeTour\)\)\s*'expenses': chartDetailRequestsFirstTour,")
        self.assertIn("receivables_debtors) want=0", text)
        self.assertEqual(flow.count("await walkChartDetails(label);"), 1)

    def test_overview_opening_moves_requests_between_stages_but_keeps_the_totals_per_login(self):
        flow = self.flow_text()
        text = code_lines(script_text())
        # «Обзор» создаёт лениво только остаток (карточка остатка) и метрику детали по правилу карточки, по одному запросу
        self.assertIn("'balance': 1,", flow)
        self.assertRegex(flow, r"detailMetric\[insightDetail\]!\s*:\s*1")
        self.assertIn("expected['expenses'] = 2;", flow)      # деталь расходов с «Обзора»: этот месяц и «прошлый месяц»
        self.assertIn("final preloadedByOverview = <String>{", flow)
        # правило → деталь записано в самом тесте (независимо от кода приложения) и совпадает со списком бэкенда
        for rule, detail in (("receivable_overdue", "receivables"), ("cash_gap_30d", "payments"), ("runway", "balance"),
                             ("profit_decline", "profit"), ("category_change", "expenses")):
            self.assertIn("'%s': '%s'," % (rule, detail), flow)
        self.assertEqual(flow.count("await walkOverviewOpen(label);"), 1)
        # «прошлый месяц» грузится один раз на вход, где бы его ни выбрали первым: на «Обзоре» или в обходе деталей
        self.assertIn("var expensesLastMonthLoaded = false;", flow)
        self.assertIn("detailsToured || lastMonthLoadedBeforeTour", flow)
        # итоги скрипта прежние: открытие + переключения (balance, cashflow), открытие (остальные), открытие + «прошлый месяц» (расходы)
        logins = int(re.search(r"^LAYER1_LOGINS=(\d+)", text, re.M).group(1))
        self.assertEqual(logins * (1 + 2), 6)
        self.assertEqual(logins * (1 + 1), 4)
        self.assertEqual(logins, 2)

    def test_reference_file_carries_detail_numbers_with_sum_checks(self):
        text = script_text()
        for key in ('"expenses": {', '"receivables": {', '"payments": {'):
            self.assertIn(key, text)
        # суммы сходятся с итогом (обещание контракта), иначе запускатель останавливается на эталоне
        self.assertIn('sum(i["amount"] for i in charts["expenses"]["items"]) == charts["expenses"]["total"]', text)
        self.assertIn('sum(b["amount"] for b in charts["receivables"]["buckets"]) == charts["receivables"]["total"]', text)
        self.assertIn('sum(w["amount"] for w in charts["payments"]["weeks"]) == charts["payments"]["total"]', text)
        # у «Кто должен» корзины возраста счетов, у списков должников корзины просрочки: сравниваются итоги, а не одноимённые корзины
        self.assertIn('sum(d["total"] for d in charts["receivables"]["debtors"].values()) == charts["receivables"]["total"]', text)
        self.assertNotIn('charts["receivables"]["debtors"][b["key"]]', text)
        flow = self.flow_text()
        for key in ("charts['expenses']", "charts['payments']"):
            self.assertIn(key, flow)
        # превью «Кто должен» сверяется с корзинами возраста счетов экрана «Долги» (эталон debts), а не с корзинами просрочки
        self.assertIn("referenceItems(customers, field: 'buckets')", flow)
        self.assertNotIn("charts['receivables']", flow)

    def test_the_flow_switches_period_once_per_login_and_goes_back_to_the_default(self):
        flow = self.flow_text()
        self.assertEqual(flow.count("switchChartsPeriod(12)"), 1)
        self.assertEqual(flow.count("switchChartsPeriod(6)"), 1)
        self.assertIn("if (!chartsVisited)", flow)

    def test_count_lines_print_numbers_and_metric_names_only(self):
        text = script_text()
        i = text.index("запросов графиков за оба прогона (получено/ожидалось):$CH_GOT; не сошлось")
        line = text[i - 20:i + 160]
        self.assertNotIn("kopecks", line)
        self.assertNotIn("summary", line)

    def test_no_new_database_or_subscription_writes_for_the_charts_tab(self):
        text = code_lines(script_text())
        self.assertEqual(len(re.findall(r'"\$T/subscription"\s+[a-z][^\n]*', text)), 1)
