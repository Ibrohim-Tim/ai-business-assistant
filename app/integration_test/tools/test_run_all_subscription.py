"""Проверки run_all.sh по подписке демо-клиента: скрипт пишет подписку только демо-клиенту и только через команду subscription.

Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import os
import re
import unittest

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
        # id берётся только из файла, который пишет issue_code_to по выводу issuecode для CLIENT_NAME
        text = code_lines(script_text())
        self.assertRegex(text, r'id="\$\(cat "\$T/demo_client_id"')
        self.assertEqual(len(re.findall(r'--client "', text.replace('"$T/tokens"', ""))), 1)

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

    def test_all_five_metrics_are_closed_by_an_expired_subscription(self):
        text = code_lines(script_text())
        self.assertIn("for m in balance cashflow expenses_by_category receivables_aging payments_30d", text)
        self.assertIn('[ "$k4" != " 403 403 403 403 403" ]', text)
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
