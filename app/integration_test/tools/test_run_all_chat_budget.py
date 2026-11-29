"""Бюджет вопросов к чату «ИИ» в run_all.sh (этап 6).

Лимит сервера: 60 вопросов в час на клиента (`chatRateLimitMax`), корзина общая для всех слоёв прогона на одного демо-клиента.
Сумма вопросов слоёв не должна превышать потолок CHAT_BUDGET_MAX, а хостовая команда выбора квоты не должна ничего, кроме чипа
демо-клиента, отправлять.

Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import os
import re
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "run_all.sh")
ROUTER = os.path.join(HERE, "..", "..", "..", "backend", "internal", "router", "router.go")


def script_text():
    with open(SCRIPT, encoding="utf-8") as f:
        return f.read()


def code_lines(text):
    return "\n".join(l for l in text.splitlines() if not l.strip().startswith("#"))


def const(name):
    m = re.search(r"^%s=(\S+)" % re.escape(name), script_text(), re.M)
    assert m, name
    return m.group(1)


def number(name):
    value = const(name)
    ref = re.fullmatch(r"\$([A-Z0-9_]+)", value)
    return number(ref.group(1)) if ref else int(value)


class Budget(unittest.TestCase):
    def test_the_limit_is_the_servers(self):
        with open(ROUTER, encoding="utf-8") as f:
            m = re.search(r"chatRateLimitMax\s*=\s*(\d+)", f.read())
        self.assertIsNotNone(m, "в router.go нет chatRateLimitMax")
        self.assertEqual(number("CHAT_BUDGET_LIMIT"), int(m.group(1)))

    def test_the_sum_of_all_layers_fits_with_a_reserve(self):
        total = sum(number(n) for n in ("CHAT_Q_L1", "CHAT_Q_L2", "CHAT_Q_L3", "CHAT_Q_L5"))
        self.assertLessEqual(total, number("CHAT_BUDGET_MAX"), "вопросов слоёв больше потолка")
        self.assertLess(number("CHAT_BUDGET_MAX"), number("CHAT_BUDGET_LIMIT"), "потолок без запаса до лимита")

    def test_layer_one_budget_is_the_counted_constant(self):
        # слой 1 сверяет число запросов журнала с LAYER1_CHAT: бюджет не может расходиться с проверкой
        self.assertEqual(number("CHAT_Q_L1"), number("LAYER1_CHAT"))

    def test_every_layer_fits_on_its_own_instance(self):
        for name in ("CHAT_Q_L1", "CHAT_Q_L2", "CHAT_Q_L3", "CHAT_Q_L5"):
            self.assertLessEqual(number(name), number("CHAT_BUDGET_MAX"), name)

    def test_the_host_exhaust_goes_one_past_the_limit_only_on_a_restarted_instance(self):
        # хост нарочно выбирает квоту: 61 запрос (60 и один отказ); это не бюджет слоёв, а отдельный экземпляр сервера
        self.assertEqual(number("CHAT_HOST_EXHAUST"), number("CHAT_BUDGET_LIMIT") + 1)


class ExhaustCommand(unittest.TestCase):
    def body(self):
        text = code_lines(script_text())
        i = text.index("exhaust_chat_quota)")
        return text[i : text.index("issue_code)", i)]

    def test_command_is_in_the_whitelist_comment(self):
        self.assertIn("exhaust_insight_quota, exhaust_chat_quota", script_text())

    def test_command_takes_no_arguments_and_sends_only_the_balance_chip(self):
        body = self.body()
        self.assertIn('[ -z "$a1" ]', body)
        self.assertIn("balance_now", body)
        self.assertNotIn("--client", body)  # свой токен демо-клиента из обмена кода, других клиентов команда не трогает
        self.assertEqual(len(re.findall(r"curl ", body)), 2)  # запрос чипа в цикле и выход (отзыв токена)

    def test_command_revokes_its_token_and_removes_the_header_file(self):
        body = self.body()
        self.assertIn("/v1/auth/logout", body)
        self.assertIn('rm -f "$T/hdr_q"', body)

    def test_loop_bound_is_the_documented_number_of_requests(self):
        # не больше CHAT_HOST_EXHAUST запросов: 60 принятых и один отказ (в README и в бюджете то же число)
        self.assertIn('for i in $(seq 1 "$CHAT_HOST_EXHAUST"); do', self.body())

    def test_command_stops_at_the_first_429(self):
        self.assertIn('[ "$last" = "429" ] && break', self.body())


class Counters(unittest.TestCase):
    def test_chat_route_is_countable_and_has_a_last_status(self):
        text = code_lines(script_text())
        self.assertIn("chat)     pat='/v1/assistant/chat'", text)
        self.assertIn("chat)     lpat='/v1/assistant/chat'", text)

    def test_only_status_200_lines_are_counted_as_answered(self):
        text = code_lines(script_text())
        m = re.search(r"count_chat_ok\(\) \{[^\n]*\}", text)
        self.assertIsNotNone(m)
        self.assertIn('"/v1/assistant/chat"', m.group(0))
        self.assertIn('$2=="200"', m.group(0))

    def test_layer_one_compares_the_chat_count_with_the_constant(self):
        text = code_lines(script_text())
        self.assertIn('[ "$d_chat" != "$LAYER1_CHAT" ] || [ "$d_chat_ok" != "$LAYER1_CHAT" ]', text)

    def test_golden_count_includes_the_two_chat_screens(self):
        self.assertEqual(number("GOLDEN_COUNT"), 11)


if __name__ == "__main__":
    unittest.main()
