# -*- coding: utf-8 -*-
"""Проверки run_on_phone.sh --pilot: пилотная база вместо демо, profile-сборка, сервер на 0.0.0.0, беспроводной телефон, код активации
только в буфер и нигде не печатается.

Скрипт идёт на подставных утилитах (flutter, go, docker, curl, pbcopy, …): настоящих сервера, базы, телефона и буфера обмена нет.
Подставные go, server, issuecode, tokens записывают, ВИДЯТ ЛИ они строку подключения пилота (сравнение, не значение), а подставной
issuecode отдаёт выдуманный код. Файл pilot.env, пароль, id клиента и код выдуманные.

Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import os
import re
import shutil
import subprocess
import tempfile
import unittest

import test_run_on_phone as base      # модулем, а не классами: иначе unittest подхватит и запустит чужие тесты ещё раз

SCRIPT = base.SCRIPT
SYNTHETIC_CLIENT_ID = base.SYNTHETIC_CLIENT_ID
code_lines = base.code_lines
text = base.text

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))

PILOT_CLIENT = "7a1c2d3e-4b5f-4a6b-8c7d-9e0f1a2b3c4d"
PILOT_PASSWORD = "pilot-pw-QRS-4417"
PILOT_DSN = "host=127.0.0.1 port=5432 user=pilot_user password=%s dbname=assistant_pilot sslmode=disable" % PILOT_PASSWORD
FAKE_CODE = "2345-6789-ABCD"
FAKE_CODE_RAW = "23456789ABCD"


def need_env(test):
    if not os.path.exists(os.path.join(REPO, "backend", ".env")):
        test.skipTest("нет backend/.env: secretscan журналов в cleanup не отработает")


class Pilot(unittest.TestCase):
    def setUp(self):
        need_env(self)
        self.tmp = tempfile.mkdtemp(prefix="pilot_phone_test.")
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.helper = base.ResponseDelay("test_validation_table")
        self.env, self.calls_path = self.helper._env(self.tmp, True)
        self.bin = os.path.join(self.tmp, "bin")
        self.pilot_file = self.write_pilot()
        self.env["PILOT_ENV_FILE"] = self.pilot_file
        self.env["EXPECTED_DSN"] = PILOT_DSN
        self.env.pop("RESPONSE_DELAY_MS", None)
        self.env["LLM_API_KEY"] = "invented-llm-key"          # выдуманные значения: сервер пилота обязан их не получить
        self.env["LLM_PROJECT"] = "invented-llm-project"
        self.stubs()

    # ------------------------------------------------------------ окружение
    def write_pilot(self, dsn=PILOT_DSN, client=PILOT_CLIENT, mode=0o600, name="pilot.env"):
        path = os.path.join(self.tmp, name)
        with open(path, "w", encoding="utf-8") as f:
            f.write("PILOT_DATABASE_URL='%s'\n" % dsn)
            if client:
                f.write("PILOT_CLIENT_ID=%s\n" % client)
        os.chmod(path, mode)
        return path

    def w(self, name, body):
        path = os.path.join(self.bin, name)
        with open(path, "w", encoding="utf-8") as f:
            f.write("#!/bin/bash\n" + body)
        os.chmod(path, 0o755)

    def stubs(self):
        calls = self.calls_path
        seen = 'echo "$1_SEES_DSN=$([ "${DATABASE_URL:-}" = "$EXPECTED_DSN" ] && echo yes || echo no)" >> "%s"' % calls
        # go build -o <путь> ...: создаёт подставные исполняемые файлы; server держится живым и пишет строку про LLM
        self.w("go",
               'echo "GO $*" >> "%s"\n'
               'while [ $# -gt 0 ]; do\n'
               '  if [ "$1" = "-o" ]; then\n'
               '    out="$2"; name="$(basename "$out")"\n'
               '    cp "%s/stub_$name" "$out" 2>/dev/null || cp "%s/stub_default" "$out"\n'
               '    chmod +x "$out"\n'
               '  fi\n  shift\ndone\nexit 0\n' % (calls, self.bin, self.bin))
        self.w("stub_default", 'echo "STUB $(basename "$0")" >> "%s"\nexit 0\n' % calls)
        self.w("stub_server",
               'echo "SERVER ARGS=[$*] LISTEN_HOST=$LISTEN_HOST PORT=$PORT" >> "%s"\n%s\n'
               'echo "SERVER_LLM=[$LLM_API_KEY][$LLM_PROJECT]" >> "%s"\n'
               'echo "LLM: режим «только шаблоны»"\nexec sleep 300\n' % (calls, seen.replace("$1_SEES", "SERVER_SEES"), calls))
        self.w("stub_issuecode",
               'echo "ISSUECODE ARGS=[$*]" >> "%s"\n%s\n'
               'cid=""; while [ $# -gt 0 ]; do [ "$1" = "--client" ] && cid="$2"; shift; done\n'
               'echo "%s" >&3\necho "client_id: $cid"\nexit 0\n' % (calls, seen.replace("$1_SEES", "ISSUECODE_SEES"), FAKE_CODE))
        self.w("stub_tokens", 'echo "TOKENS ARGS=[$*]" >> "%s"\n%s\nexit 0\n' % (calls, seen.replace("$1_SEES", "TOKENS_SEES")))
        self.w("stub_seeddemo", 'echo "SEEDDEMO" >> "%s"\nexit 0\n' % calls)
        self.w("stub_subscription", 'echo "SUBSCRIPTION $*" >> "%s"\nexit 0\n' % calls)
        self.w("curl", 'echo -n 200\n')
        self.w("pbpaste", 'exit 0\n')
        self.w("pbcopy", 'n="$(wc -c | tr -d " ")"; echo "PBCOPY bytes=$n" >> "%s"\n' % calls)

    def set_flutter(self, wireless=False):
        calls = self.calls_path
        line = "Тестовый iPhone (wireless) (mobile) • FAKE-PHONE-1 • ios • iOS 26" if wireless else "Тестовый iPhone (mobile) • FAKE-PHONE-1 • ios • iOS 26"
        self.w("flutter",
               'echo "FLUTTER $*" >> "%s"\n'
               'case "$*" in\n'
               '  "pub get --offline") exit 0 ;;\n'
               '  "devices --machine") echo \'[{"id":"FAKE-PHONE-1","name":"Тестовый iPhone","targetPlatform":"ios","emulator":false}]\' ;;\n'
               '  "devices") echo "%s" ;;\n'
               '  run*) echo "RUN $*" >> "%s" ;;\n'
               'esac\n' % (calls, line, calls))

    def run_script(self, *args, extra_env=None):
        env = dict(self.env)
        env.update(extra_env or {})
        r = subprocess.run(["bash", SCRIPT] + list(args), capture_output=True, text=True, timeout=150, env=env, stdin=subprocess.DEVNULL)
        calls = ""
        if os.path.exists(self.calls_path):
            with open(self.calls_path, encoding="utf-8") as f:
                calls = f.read()
        return r, calls

    def all_files_text(self):
        parts = []
        for root, _, files in os.walk(self.tmp):
            for name in files:
                # только журналы и вывод скрипта: подставные исполняемые файлы (и их копии рядом с журналами) сами содержат выдуманный код
                if not name.endswith((".log", ".out", ".txt")) or root.startswith(self.bin):
                    continue
                try:
                    with open(os.path.join(root, name), encoding="utf-8", errors="replace") as f:
                        parts.append(f.read())
                except OSError:
                    pass
        return "\n".join(parts)


class CheckMode(Pilot):
    def test_check_passes_and_starts_nothing(self):
        r, calls = self.run_script("--pilot", "--check")
        out = r.stdout + r.stderr
        self.assertEqual(r.returncode, 0, out)
        self.assertIn("проверки пройдены, ничего не запускалось", out)
        self.assertIn("пилот: база assistant_pilot", out)
        self.assertNotIn(PILOT_CLIENT, out)       # id клиента пилота на экран не выводится
        self.assertNotIn(PILOT_PASSWORD, out)
        self.assertIn("база локальная (assistant_pilot), клиент пилота задан в pilot.env", out)
        for forbidden in ("GO ", "PBCOPY", "RUN ", "SERVER", "ISSUECODE"):
            self.assertNotIn(forbidden, calls, forbidden)

    def test_pilot_means_profile(self):
        r, _ = self.run_script("--pilot", "--check")
        self.assertIn("profile-сборка", r.stdout)
        self.assertIn("profile: конфигурация Profile берёт Runner/Info-Debug.plist", r.stdout)

    def test_demo_mode_is_unchanged_and_never_reads_the_pilot_file(self):
        r, _ = self.run_script("--check", extra_env={"PILOT_ENV_FILE": os.path.join(self.tmp, "нет-такого.env")})
        out = r.stdout + r.stderr
        self.assertEqual(r.returncode, 0, out)
        self.assertIn("демо-клиент: " + SYNTHETIC_CLIENT_ID, out)
        self.assertIn("debug-сборка", out)
        self.assertNotIn("пилот", out)

    def test_the_wireless_phone_is_accepted_only_in_the_pilot_mode(self):
        self.set_flutter(wireless=True)
        r, _ = self.run_script("--pilot", "--check")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("по Wi-Fi, wireless: в режиме --pilot допустимо", r.stdout)
        r2, _ = self.run_script("--check")
        self.assertNotEqual(r2.returncode, 0)
        self.assertIn("телефон найден по Wi-Fi (wireless): подключите его кабелем", r2.stdout)

    def test_the_cable_phone_is_reported_as_before(self):
        self.set_flutter(wireless=False)
        r, _ = self.run_script("--pilot", "--check")
        self.assertIn("iPhone: Тестовый iPhone (по кабелю)", r.stdout)

    def test_lan_address_is_detected_automatically(self):
        r, _ = self.run_script("--pilot", "--check")
        self.assertIn("адрес сервера для приложения: http://192.168.1.50:8080", r.stdout)

    def test_a_public_address_is_refused(self):
        self.w("ipconfig", "echo 8.8.8.8\n")
        r, _ = self.run_script("--pilot", "--check")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("не из частной сети", r.stdout)


class Refusals(Pilot):
    def refuse(self, code, needle, args=("--pilot", "--check")):
        r, calls = self.run_script(*args)
        out = r.stdout + r.stderr
        self.assertEqual(r.returncode, code, out)
        self.assertIn(needle, out)
        self.assertEqual(calls, "", "ничего не запускалось: %s" % calls)
        self.assertNotIn(PILOT_PASSWORD, out)
        self.assertNotIn(PILOT_CLIENT, out)
        self.assertEqual([n for n in os.listdir(self.tmp) if n.startswith("run_on_phone.")], [], "ни каталога журналов, ни обработчиков")
        return out

    def test_no_pilot_file(self):
        self.env["PILOT_ENV_FILE"] = os.path.join(self.tmp, "нет.env")
        self.refuse(4, "нет файла настроек пилота")

    def test_wide_permissions(self):
        self.env["PILOT_ENV_FILE"] = self.write_pilot(mode=0o644, name="wide.env")
        self.refuse(4, "права файла настроек пилота шире 600")

    def test_demo_database_is_not_a_pilot_database(self):
        self.env["PILOT_ENV_FILE"] = self.write_pilot(dsn=PILOT_DSN.replace("assistant_pilot", "assistant"), name="demo.env")
        self.refuse(3, "PILOT_DATABASE_URL")

    def test_remote_database(self):
        self.env["PILOT_ENV_FILE"] = self.write_pilot(dsn=PILOT_DSN.replace("127.0.0.1", "db.example.com"), name="remote.env")
        self.refuse(3, "хост не локальный")

    def test_missing_client_id(self):
        self.env["PILOT_ENV_FILE"] = self.write_pilot(client="", name="noid.env")
        self.refuse(5, "нет PILOT_CLIENT_ID")

    def test_pilot_with_loader_preview(self):
        out = self.refuse(2, "--pilot несовместим", args=("--pilot", "--loader-preview"))
        self.assertNotIn("Предпросмотр", out)

    def test_pilot_with_response_delay(self):
        self.env["RESPONSE_DELAY_MS"] = "1500"
        self.refuse(2, "--pilot несовместим")

    def test_the_demo_client_file_is_not_used_by_the_pilot(self):
        self.env["DEMO_CLIENT_FILE"] = os.path.join(self.tmp, "нет-демо.env")
        r, _ = self.run_script("--pilot", "--check")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)


class FullRun(Pilot):
    def run_full(self, **kw):
        self.set_flutter(wireless=kw.get("wireless", True))
        return self.run_script("--pilot")

    def test_whole_flow_on_the_pilot_database(self):
        r, calls = self.run_full()
        out = r.stdout + r.stderr
        self.assertEqual(r.returncode, 0, out + calls)
        lines = calls.splitlines()
        # сервер, команды выдачи кода и список токенов получили строку подключения пилота через окружение
        for who in ("SERVER", "ISSUECODE", "TOKENS"):
            self.assertIn("%s_SEES_DSN=yes" % who, lines, who)
        self.assertNotIn("SEEDDEMO", lines)
        self.assertEqual([l for l in lines if l.startswith("SUBSCRIPTION")], [])
        # облачная модель выключена: данные пилота в облако не уходят
        self.assertIn("SERVER_LLM=[][]", lines)
        self.assertNotIn("invented-llm", r.stdout + r.stderr + calls.replace("SERVER_LLM=[][]", ""))
        # сервер слушает 0.0.0.0:8080
        self.assertTrue(any(l.startswith("SERVER ARGS=[] LISTEN_HOST=0.0.0.0 PORT=8080") for l in lines), lines)
        # приложение: profile, адрес Мака, --no-pub
        runs = [l for l in lines if l.startswith("RUN ")]
        self.assertEqual(runs, ["RUN run -d FAKE-PHONE-1 --profile --dart-define=API_BASE_URL=http://192.168.1.50:8080 --no-pub"])
        # код выдан клиенту пилота
        issue = [l for l in lines if l.startswith("ISSUECODE ARGS=")]
        self.assertEqual(len(issue), 1)
        self.assertIn("--client " + PILOT_CLIENT, issue[0])
        self.assertIn("--no-print-code --code-fd 3", issue[0])
        # и список токенов по тому же клиенту
        self.assertTrue(any("TOKENS ARGS=[list --client %s]" % PILOT_CLIENT in l for l in lines), lines)
        # код ушёл в буфер ровно один раз
        self.assertEqual([l for l in lines if l.startswith("PBCOPY")][:1], ["PBCOPY bytes=%d" % len(FAKE_CODE)])
        self.assertIn("код в буфере, вставь на телефоне", out)
        self.assertIn("пилот: код одноразовый", out)
        self.assertIn("подписку пилота скрипт не меняет", out)
        self.assertIn("Данные пилота", out)
        self.assertIn("seeddemo не запускается", out)
        self.assertIn("Готово: всё остановлено, база на месте.", out)
        self.assertNotIn(PILOT_CLIENT, out)       # id клиента пилота на экран не выводится (только в аргументах подставных команд)

    def test_a_leaked_dsn_without_a_password_is_reported(self):
        # строка подключения без пароля: проверка по паролю её не видит, нужна проверка по самой строке
        dsn = "host=127.0.0.1 port=5432 user=pilot_user dbname=assistant_pilot sslmode=disable"
        self.env["PILOT_ENV_FILE"] = self.write_pilot(dsn=dsn, name="nopw.env")
        self.env["EXPECTED_DSN"] = dsn
        self.w("stub_server", 'echo "утечка %s"\necho "LLM: режим «только шаблоны»"\nexec sleep 300\n' % dsn)
        r, _ = self.run_full()
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("найдены значения из pilot.env (значения не показываются)", r.stdout)

    def test_the_server_is_stopped_at_the_end(self):
        r, _ = self.run_full()
        self.assertIn("сервер остановлен, порт 8080 закрыт", r.stdout)

    def test_the_code_the_password_and_the_dsn_never_appear_anywhere(self):
        r, calls = self.run_full()
        files = self.all_files_text()
        self.assertIn("LLM: режим", files)       # положительный контроль: журнал сервера читается, молчание что-то значит
        everything = r.stdout + r.stderr + calls + files
        for secret in (FAKE_CODE, FAKE_CODE_RAW, PILOT_PASSWORD, PILOT_DSN):
            self.assertNotIn(secret, everything, "значение попало в вывод или файл: %s" % secret[:4])

    def test_the_dsn_is_not_in_any_argument_list(self):
        r, calls = self.run_full()
        self.assertNotIn("password=", calls)
        self.assertNotIn("assistant_pilot", calls)

    def test_demo_mode_still_seeds_and_sets_the_subscription(self):
        self.set_flutter(wireless=False)
        self.env["PILOT_ENV_FILE"] = os.path.join(self.tmp, "нет.env")
        # в демо-режиме подставные команды видят DATABASE_URL демо, а не пилота
        r, calls = self.run_script()
        lines = calls.splitlines()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr + calls)
        self.assertIn("SEEDDEMO", lines)
        self.assertTrue(any(l.startswith("SUBSCRIPTION set --client") for l in lines), lines)
        for who in ("SERVER", "ISSUECODE", "TOKENS"):
            self.assertIn("%s_SEES_DSN=no" % who, lines, who)
        self.assertEqual([l for l in lines if l.startswith("RUN ")],
                         ["RUN run -d FAKE-PHONE-1 --debug --dart-define=API_BASE_URL=http://192.168.1.50:8080 --no-pub"])
        self.assertNotIn("пилот", r.stdout)

    def test_a_leaked_password_in_a_log_is_reported(self):
        # проверка в cleanup: если пароль или строка подключения всё же окажутся в журнале, скрипт скажет об этом и вернёт 1
        self.w("stub_server",
               'echo "утечка %s" \necho "LLM: режим «только шаблоны»"\nexec sleep 300\n' % PILOT_PASSWORD)
        r, _ = self.run_full()
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("найдены значения из pilot.env (значения не показываются)", r.stdout)
        self.assertNotIn(PILOT_PASSWORD, r.stdout + r.stderr)


class Source(unittest.TestCase):
    def test_syntax(self):
        self.assertEqual(subprocess.run(["bash", "-n", SCRIPT]).returncode, 0)

    def test_the_pilot_flag_forces_profile_and_is_parsed_with_the_others(self):
        self.assertRegex(text(), r"--pilot\) PILOT=1; RUN_MODE=profile ;;")

    def test_the_connection_string_never_goes_to_logs_or_arguments(self):
        code = "\n".join(code_lines(text()))
        for line in code.splitlines():
            if "PILOT_DSN" in line:
                self.assertNotRegex(line, r"\b(echo|printf|log|tee|cat|show_masked)\b[^|]*PILOT_DSN", line)
                self.assertNotRegex(line, r'env [A-Z_]*="?\$PILOT_DSN', line)
        self.assertNotRegex(code, r"(echo|printf|log)[^\n]*PILOT_PASSWORD(?!\")")

    def test_pilot_database_goes_through_the_environment_of_subprocesses(self):
        src = text()
        self.assertIn('export DATABASE_URL="$PILOT_DSN"', src)
        self.assertEqual(src.count('export DATABASE_URL="$PILOT_DSN"'), 2, "backend_cmd и запуск сервера")

    def test_the_default_pilot_file_lies_outside_the_repository(self):
        self.assertIn('PILOT_ENV_FILE="${PILOT_ENV_FILE:-$HOME/ClientData/work/pilot.env}"', text())

    def test_pilot_check_stands_where_the_demo_check_stood(self):
        src = text()
        pilot = src.index('preflight_env.py" pilot "$PILOT_ENV_FILE"')
        demo = src.index('preflight_env.py" db "$REPO/backend/.env"')
        for later in ("trap cleanup EXIT", "mktemp -d", "command -v flutter", "docker info"):
            self.assertLess(pilot, src.index(later, pilot), later)
            self.assertLess(demo, src.index(later, demo), later)

    def test_pilot_never_runs_seeddemo_or_subscription_set(self):
        src = text()
        seed = src[src.index('if [ "$PILOT" = "1" ]; then\n  log "2. Данные пилота"'):src.index("# ================================================================ 3.")]
        self.assertIn('else\nlog "2. Демо-клиент', seed)
        self.assertTrue(seed.index("Данные пилота") < seed.index("seeddemo\" )"))
        sub = src[src.index('if [ "$PILOT" = "1" ]; then\n  log "    подписку пилота'):src.index("# ================================================================ 5.")]
        self.assertLess(sub.index("подписку пилота"), sub.index('"$T/subscription" set'))
        self.assertIn("else", sub[:sub.index('"$T/subscription" set')])


if __name__ == "__main__":
    unittest.main()
