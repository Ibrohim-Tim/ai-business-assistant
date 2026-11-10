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


if __name__ == "__main__":
    unittest.main()
