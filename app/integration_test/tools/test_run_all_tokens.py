"""Проверки run_all.sh по токенам и кодам демо-клиента (8Г): снимок «до запуска», отзыв своих токенов между слоями, сценарий E5 и
очистка идут от таблиц `tokens list --client <id>` и `tokens codes --client <id>`. У списка одного клиента нет столбца с именем
клиента; фильтр по имени отбрасывал все строки, и слои падали (E5: «нет токена приложения для отзыва», слой 5: код не принят из-за
лимита 10 активных токенов), а проверка перед запуском считала нуль.

Скрипт не запускается: функции берутся из его текста и выполняются в bash на таблице в настоящем формате.

Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import os
import re
import subprocess
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "run_all.sh")
TOKENS_MAIN = os.path.join(HERE, "..", "..", "..", "backend", "cmd", "tokens", "main.go")
TOKENS_FORMAT = os.path.join(HERE, "..", "..", "..", "backend", "internal", "accounts", "format.go")

# Таблица `tokens list --client <id>` как её печатает backend/internal/accounts/format.go (без столбца КЛИЕНТ).
TOKENS_TABLE = (
    "Работаю на: localhost:5432/assistant (роль assistant)\n"
    "ID                                    РОЛЬ       УСТРОЙСТВО  СОЗДАН (UTC)      ПОСЛЕДНЕЕ ИСПОЛЬЗОВАНИЕ (UTC, точность до суток)  СРОК ДО (UTC)     СТАТУС\n"
    "6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e11  директор   iPhone      2026-11-28 17:21  2026-11-28                                       2027-02-26 17:21  активен\n"
    "6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e12  директор   e2e-host    2026-11-28 17:20  2026-11-28                                       2027-02-26 17:20  отозван\n"
    "6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e13  бухгалтер  -           2026-11-27 09:00  -                                                2027-02-25 09:00  активен\n"
    "6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e14  директор   -           2026-08-01 09:00  -                                                2026-11-01 09:00  истёк\n"
)
CODES_TABLE = (
    "Работаю на: localhost:5432/assistant (роль assistant)\n"
    "ID                                    РОЛЬ      СОЗДАН (UTC)      ДЕЙСТВУЕТ ДО (UTC)\n"
    "9a1f0a52-7c1e-4c58-9a57-0d3a5b1c2e21  директор  2026-11-28 17:21  2026-11-29 17:21\n"
)


def script_text():
    with open(SCRIPT, encoding="utf-8") as f:
        return f.read()


def one_line_function(name):
    m = re.search(r"^%s\(\)\s*\{.*\}$" % re.escape(name), script_text(), re.M)
    assert m, "однострочная функция %s не найдена" % name
    return m.group(0)


# Локали для разбора таблицы токенов (см. test_run_on_phone.LOCALES): в en_US.UTF-8 awk (strcoll) считает любые два русских слова
# равными, и в CI (прогон 46182999206) отозванные и истёкшие токены попали в «активные».
LOCALES = ("C", "en_US.UTF-8", "ru_RU.UTF-8", None)


def run(snippet, stdin="", locale=None):
    defs = "\n".join(one_line_function(n) for n in ("demo_filter", "ids_active", "ids_all", "in_list"))
    env = dict(os.environ)
    if locale is not None:
        env["LC_ALL"] = locale
    r = subprocess.run(["bash", "-c", defs + "\n" + snippet], input=stdin, capture_output=True, text=True, timeout=30, env=env)
    assert r.returncode == 0, r.stderr
    return r.stdout.split()


class TokenTables(unittest.TestCase):
    def test_active_ids_come_from_the_real_table_without_a_client_column(self):
        for loc in LOCALES:
            with self.subTest(locale=loc):
                self.assertEqual(
                    run("demo_filter | ids_active", TOKENS_TABLE, loc),
                    ["6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e11", "6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e13"],
                )

    def test_code_ids_skip_header_and_service_lines(self):
        self.assertEqual(run("demo_filter | ids_all", CODES_TABLE), ["9a1f0a52-7c1e-4c58-9a57-0d3a5b1c2e21"])

    def test_empty_and_error_outputs_give_no_ids(self):
        for text in ("", "Токенов нет.\n", "Ошибка: не удалось подключиться к базе\n"):
            self.assertEqual(run("demo_filter | ids_active", text), [], text)

    def test_snapshot_then_new_tokens(self):
        # снимок до запуска (первый токен был), потом появился второй: «новым» считается только он
        before = TOKENS_TABLE.replace("6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e13", "6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e19")
        snippet = (
            'BEFORE_TOKENS="6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e11 "\n'
            'for id in $(demo_filter | ids_active); do in_list "$BEFORE_TOKENS" "$id" || echo "$id"; done'
        )
        for loc in LOCALES:
            with self.subTest(locale=loc):
                self.assertEqual(run(snippet, before, loc), ["6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e19"])

    def test_the_script_does_not_filter_rows_by_client_name(self):
        text = "\n".join(l for l in script_text().splitlines() if not l.strip().startswith("#"))
        self.assertNotIn("Тёплый Дом", text)

    def test_lists_are_always_asked_for_one_client(self):
        text = script_text()
        for cmd in ("list", "codes"):
            for line in re.findall(r'"\$T/tokens" %s[^\n]*' % cmd, text):
                # явный id: первого демо-клиента, второго (income_*-функции, «Налоги» на УСН «доходы») или третьего (sales_*-функции, продажи баз магазинов), по имени клиент не выбирается
                self.assertRegex(line, r'--client "\$(DEMO|INCOME|SALES)_CLIENT_ID"', line)


class TokenBudget(unittest.TestCase):
    """Запас токенов демо-клиента: перед запуском их не больше ACTIVE_BEFORE_MAX, оставленные слоем отзываются до следующего."""

    def test_preflight_stops_when_too_many_active_tokens(self):
        text = script_text()
        m = re.search(r"^ACTIVE_BEFORE_MAX=(\d+)", text, re.M)
        self.assertIsNotNone(m)
        # лимит сервера 10 активных токенов на клиента; слои берут ещё несколько
        self.assertLessEqual(int(m.group(1)), 6)
        line = re.search(r'^if \[ "\$active_now" -gt "\$ACTIVE_BEFORE_MAX" \]; then .*exit 1; fi$', text, re.M)
        self.assertIsNotNone(line, "предпроверка перед запуском не останавливает прогон")
        self.assertIn("go run ./cmd/tokens list", line.group(0))

    def test_tokens_left_by_a_layer_are_revoked_before_the_next_one(self):
        text = script_text()
        body = re.search(r"^run_simple_layer\(\) \{\n(.*?)^\}", text, re.S | re.M).group(1)
        self.assertIn("revoke_new_tokens", body)
        self.assertLess(body.index("revoke_new_tokens"), body.index("start_server"))


class BackendFormat(unittest.TestCase):
    """Скрипт полагается на формат backend: если он изменится, этот тест напомнит поправить фильтр."""

    def test_list_of_one_client_has_no_client_column(self):
        with open(TOKENS_MAIN, encoding="utf-8") as f:
            main = f.read()
        self.assertIn("accounts.PrintTokens(out, rows, cmd.client == nil)", main)
        self.assertIn("accounts.PrintCodes(out, rows, cmd.client == nil)", main)

    def test_status_is_the_last_column_and_id_the_first(self):
        with open(TOKENS_FORMAT, encoding="utf-8") as f:
            fmt = f.read()
        self.assertIn('header := []string{"ID"}', fmt)
        self.assertRegex(fmt, r'"СРОК ДО \(UTC\)", "СТАТУС"\)')
        self.assertIn("r.Status())", fmt)


if __name__ == "__main__":
    unittest.main()
