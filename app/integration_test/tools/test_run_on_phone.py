# -*- coding: utf-8 -*-
"""Проверки run_on_phone.sh без запуска сервера, Docker, симулятора и телефона: только чтение текста скрипта и вызов его чистых
функций через `source`.

Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import os
import re
import shutil
import subprocess
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "run_on_phone.sh")
RUN_ALL = os.path.join(HERE, "..", "run_all.sh")


SYNTHETIC_CLIENT_ID = "3f2b8c1e-5a4d-4e7f-9b60-1d2c3e4f5a6b"
SYNTHETIC_DSN = "host=127.0.0.1 user=synthetic password=synthetic dbname=assistant port=5432 sslmode=disable"


def with_preflight(env, tmp):
    """Проверки базы и id демо-клиента (preflight_env.py) проходят на выдуманных значениях: прогон скрипта на подставных утилитах
    не должен зависеть ни от настоящего backend/.env, ни от настоящего demo_client.env."""
    path = os.path.join(tmp, "demo_client.env")
    with open(path, "w", encoding="utf-8") as f:
        f.write("DEMO_CLIENT_ID=%s\n" % SYNTHETIC_CLIENT_ID)
    env["DATABASE_URL"] = SYNTHETIC_DSN
    env["DEMO_CLIENT_FILE"] = path
    return env


def text():
    with open(SCRIPT, encoding="utf-8") as f:
        return f.read()


def code_lines(src):
    """Строки без комментариев (целиком закомментированных)."""
    return [l for l in src.splitlines() if not l.strip().startswith("#")]


# Локали, в которых проверяется разбор таблицы токенов: C, UTF-8 без и с русским языком. В en_US.UTF-8 awk (strcoll) считает любые два
# русских слова равными: в CI «отозван» и «истёк» засчитывались как «активен» (прогон 46182999206), на машине владельца (ru_RU) нет.
# Отсутствующая в системе локаль не ошибка: setlocale откатывается к C, проверка остаётся верной, но слабее.
LOCALES = ("C", "en_US.UTF-8", "ru_RU.UTF-8")


def bash(snippet, locale=None):
    """Подключает скрипт и выполняет snippet; -> (код, stdout). locale: значение LC_ALL (None — окружение как есть)."""
    env = dict(os.environ)
    if locale is not None:
        env["LC_ALL"] = locale
    r = subprocess.run(
        ["bash", "-c", 'source "%s" || exit 99; %s' % (SCRIPT, snippet)],
        capture_output=True, text=True, timeout=30, env=env,
    )
    return r.returncode, r.stdout


class Syntax(unittest.TestCase):
    def test_bash_n(self):
        r = subprocess.run(["bash", "-n", SCRIPT], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_shellcheck_when_installed(self):
        if not shutil.which("shellcheck"):
            self.skipTest("shellcheck не установлен")
        r = subprocess.run(["shellcheck", "-s", "bash", "-S", "error", SCRIPT], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout)

    def test_no_xtrace(self):
        src = text()
        self.assertIn("set +x", src)
        self.assertNotRegex(src, r"set\s+-[a-z]*x|xtrace")

    def test_runs_on_the_system_bash_32(self):
        # без возможностей bash 4: ассоциативные массивы, ${var,,}, mapfile, &>>
        src = "\n".join(code_lines(text()))
        self.assertNotRegex(src, r"declare\s+-A|mapfile|readarray|\$\{[A-Za-z_]+(,,|\^\^)\}|&>>")

    def test_the_script_is_executable_source_not_run_on_source(self):
        # подключение через source не создаёт каталога, не ставит обработчиков и не запускает ничего
        code, out = bash('trap -p EXIT INT TERM HUP; echo "T=[${T}]"')
        self.assertEqual(code, 0)
        self.assertEqual(out.strip(), "T=[]")


class Docker(unittest.TestCase):
    def test_docker_only_reads(self):
        src = "\n".join(l for l in code_lines(text()) if not re.search(r'\b(die|log)\s+"', l))
        calls = re.findall(r"\bdocker\b([^|;)\n&]*)", src)
        self.assertGreaterEqual(len(calls), 3)
        for args in calls:
            words = args.split()
            sub = words[0] if words else ""
            if sub == "compose":
                rest = [w for w in words[1:] if not w.startswith("-") and w != "backend/.env"]
                self.assertEqual(rest[:1], ["ps"], "docker compose только ps: %s" % args)
            elif sub == "volume":
                self.assertEqual(words[1:2], ["ls"], "docker volume только ls: %s" % args)
            else:
                self.assertEqual(sub, "info", "недопустимая команда docker: %s" % args)

    def test_no_destructive_docker_words_anywhere_as_commands(self):
        src = "\n".join(l for l in code_lines(text()) if not re.search(r'\b(die|log)\s+"', l))
        for bad in ("down", "prune", "volume rm", "volume prune", "rm -v", "docker rm", "docker stop", "docker kill",
                    "compose stop", "compose rm", "compose kill", "--volumes", "system prune"):
            self.assertNotIn(bad, src, bad)

    def test_hint_for_a_stopped_database_does_not_wipe_the_volume(self):
        # в подсказке пользователю только up -d db (данные в томе сохраняются), без down -v
        src = text()
        self.assertIn("up -d db", src)
        self.assertNotRegex(src, r"down\s+-v|down\s+--volumes")


class ActivationCode(unittest.TestCase):
    def test_code_comes_only_through_fd3_and_goes_only_to_the_clipboard(self):
        src = text()
        self.assertIn('--no-print-code --code-fd 3 3>&1 >"$T/issue.out" 2>"$T/issue.err"', src)
        self.assertIn('"$T/issuecode" --client "$DEMO_CLIENT_ID" --label "$ROLE_LABEL"', src)
        self.assertNotIn("--name", src)
        # единственные места, где встречается значение кода
        allowed = {
            'ISSUED_CODE=""; CLIENT_ID=""',
            'ISSUED_CODE=""; CLIENT_ID=""',
            'ISSUED_CODE="$(backend_cmd "$T/issuecode" --client "$DEMO_CLIENT_ID" --label "$ROLE_LABEL" ${NAME_ARGS[@]+"${NAME_ARGS[@]}"} --no-print-code --code-fd 3 3>&1 >"$T/issue.out" 2>"$T/issue.err")" || {',
            'ISSUED_CODE=""',
            'if [ -z "$CLIENT_ID" ] || [ -z "$ISSUED_CODE" ]; then',
            "printf '%s' \"$ISSUED_CODE\" | pbcopy",
        }
        for line in code_lines(src):
            if re.search(r"ISSUED_CODE|\$code\b|\$\{code\}|\bcode=", line):
                self.assertIn(line.strip(), allowed, "неожиданное обращение к коду: %s" % line)

    def test_code_is_never_printed_logged_or_written(self):
        # единственный разрешённый вывод значения: в канал pbcopy (буфер обмена)
        src = "\n".join(l for l in code_lines(text()) if l.strip() != "printf '%s' \"$ISSUED_CODE\" | pbcopy")
        self.assertNotRegex(src, r'(echo|printf|log|tee)[^\n|]*\$\{?ISSUED_CODE')
        self.assertNotRegex(src, r'\$\{?ISSUED_CODE\}?\s*>>?\s*')   # код не перенаправляется в файл
        self.assertNotRegex(src, r'--code(\s|=)')             # и не передаётся аргументом процесса

    def test_issuecode_output_goes_to_a_file_without_the_code_and_is_deleted(self):
        src = text()
        self.assertIn('rm -f "$T/issue.out"', src)
        self.assertIn("pbcopy", src)

    def test_clipboard_is_cleared_only_when_it_still_holds_a_code_and_this_run_issued_one(self):
        src = text()
        self.assertIn('[ "$CODE_ISSUED" = "1" ]', src)
        self.assertIn('looks_like_code "$(pbpaste', src)
        self.assertEqual(src.count("CODE_ISSUED=1"), 1)

    def test_prompt_text_is_as_agreed(self):
        self.assertIn("код в буфере, вставь на телефоне", text())

    def test_clipboard_is_filled_right_before_flutter_run(self):
        # код кладётся в буфер прямо перед `flutter run` (его долгая сборка идёт уже после), а не на шаге до сборки
        lines = [l.strip() for l in code_lines(text()) if l.strip()]
        pb = [i for i, l in enumerate(lines) if l == "printf '%s' \"$ISSUED_CODE\" | pbcopy"]
        self.assertEqual(len(pb), 1)
        run = [i for i, l in enumerate(lines) if "flutter run -d \"$PHONE_ID\" \"--$RUN_MODE\" \"--dart-define=API_BASE_URL" in l]
        self.assertEqual(len(run), 1)
        self.assertLess(pb[0], run[0])
        # между копированием и запуском только вывод строк и сброс переменной: никаких команд, которые могут занять время
        for l in lines[pb[0] + 1:run[0]]:
            self.assertTrue(
                l.startswith("log ") or l in ("CODE_ISSUED=1", 'ISSUED_CODE=""'),
                "между pbcopy и flutter run не должно быть: %s" % l,
            )
        # копирование стоит после шага 5 (после всех подготовительных шагов, включая подписку)
        step5 = [i for i, l in enumerate(lines) if l.startswith('log "5. Сборка и запуск')]
        sub = [i for i, l in enumerate(lines) if '"$T/subscription" set' in l]
        self.assertEqual(len(step5), 1)
        self.assertGreater(pb[0], step5[0])
        self.assertGreater(pb[0], sub[0])


class Server(unittest.TestCase):
    def test_listens_on_all_interfaces_on_the_port_of_run_all_only_for_the_run(self):
        src = text()
        # по умолчанию (без задержки) сервер слушает 0.0.0.0 на порту приложения; в запуск он получает их через SERVER_HOST и SERVER_PORT
        self.assertRegex(src, r"(?m)^SERVER_HOST=0\.0\.0\.0 ")
        self.assertRegex(src, r"(?m)^SERVER_PORT=\$PORT ")
        self.assertIn('LISTEN_HOST="$SERVER_HOST" PORT="$SERVER_PORT"', src)
        port = re.search(r"^PORT=(\d+)", src, re.M).group(1)
        with open(RUN_ALL, encoding="utf-8") as f:
            self.assertIn('BASE="http://127.0.0.1:%s"' % port, f.read())
        # с задержкой настоящий сервер уходит на 127.0.0.1:8081, а 0.0.0.0 остаётся только у прокси на порту приложения
        self.assertIn("REAL_SERVER_PORT_WITH_DELAY=8081", src)
        self.assertRegex(src, r"DELAY_ON=1\n  SERVER_PORT=\$REAL_SERVER_PORT_WITH_DELAY\n  SERVER_HOST=127\.0\.0\.1")

    def test_fake_payment_details_as_in_tests(self):
        src = text()
        self.assertIn('PAYMENT_SBP_PHONE="+7 900 000-00-00"', src)
        self.assertIn("PAYMENT_AMOUNT_RUB=15000", src)
        self.assertIn('PAYMENT_SUPPORT_CONTACT="@support_example"', src)

    def test_llm_is_off(self):
        self.assertIn("LLM_API_KEY= LLM_PROJECT=", text())
        self.assertIn("LLM: режим «только шаблоны»", text())

    def test_traps_cover_exit_and_signals_and_stop_the_server(self):
        src = text()
        for t in ("trap cleanup EXIT", "trap 'exit 130' INT", "trap 'exit 143' TERM", "trap 'exit 129' HUP"):
            self.assertIn(t, src)
        body = src[src.index("cleanup() {"):src.index("trap cleanup EXIT")]
        self.assertIn("stop_server", body)
        self.assertIn("pkill", body)

    def test_kill_patterns_are_limited_to_this_run(self):
        body = text()
        for m in re.finditer(r"pkill[^\n]*", body):
            # свой запуск: адрес сервера этого запуска или (предпросмотр индикатора) id телефона плюс точка входа предпросмотра
            self.assertTrue(
                'API_BASE_URL=http://$LAN_IP:$PORT' in m.group(0)
                or '-d $PHONE_ID --$RUN_MODE -t tool/loader_preview.dart' in m.group(0),
                m.group(0),
            )
        self.assertNotRegex(body, r"killall|pkill\s+-f\s+(flutter|dart|server)\b")

    def test_check_mode_exits_before_anything_is_started(self):
        src = text()
        i = src.index('if [ "$CHECK_ONLY" = "1" ]; then')
        for later in ("go build", "seeddemo", "issuecode", "flutter run", "&\nSERVER_PID"):
            self.assertGreater(src.index(later, i) if later in src[i:] else 10**9, i)
        self.assertLess(i, src.index('log "1. Сборка сервера и команд'))
        self.assertLess(i, src.index("flutter run -d"))

    def test_only_demo_client_data_and_no_reset(self):
        src = "\n".join(code_lines(text()))
        calls = re.findall(r'(?<!-o )"\$T/seeddemo"[^\n]*', src)
        self.assertEqual(len(calls), 1)
        self.assertNotIn("--reset", calls[0])
        self.assertNotIn("--allow-remote", src)
        self.assertEqual(len(re.findall(r'"\$T/subscription"\s+set', src)), 1)
        self.assertIn('--client "$CLIENT_ID"', src)


class App(unittest.TestCase):
    def test_debug_run_with_the_backend_address_through_dart_define(self):
        src = text()
        self.assertIn('flutter run -d "$PHONE_ID" "--$RUN_MODE" "--dart-define=API_BASE_URL=$APP_URL"', src)
        self.assertIn("RUN_MODE=debug", src)      # по умолчанию debug, как раньше
        code = "\n".join(code_lines(src))
        self.assertNotRegex(code, r"--release|build ipa|build ios")
        # --profile встречается только в разборе аргументов
        self.assertEqual([l.strip() for l in code.splitlines() if "--profile" in l], ["--profile) RUN_MODE=profile ;;"])

    def test_lan_address_must_be_private(self):
        self.assertIn('private_ip "$LAN_IP" ||', text())

    def test_log_is_in_tmpdir_and_scanned_at_the_end(self):
        src = text()
        self.assertIn('mktemp -d "${TMPDIR:-/tmp}/run_on_phone.XXXXXX"', src)
        self.assertIn("chmod 700", src)
        self.assertIn("secretscan/scan.py\" --file", src)
        for name in ("run.log", "server.log", "flutter.log"):
            self.assertIn(name, src)

    def test_signing_is_not_invented(self):
        src = text()
        self.assertIn("DEVELOPMENT_TEAM", src)           # Team и Bundle ID читаются из проекта
        self.assertNotRegex(src, r"DEVELOPMENT_TEAM=|CODE_SIGN|-allowProvisioningUpdates")


class BackendCommands(unittest.TestCase):
    """Команды backend читают backend/.env из текущего каталога: их надо запускать из backend/ (из корня они падали без DATABASE_URL)."""

    SECRET_CODE = "ABCD-2345-WXYZ"
    TOKEN = "a" * 43

    def sandbox(self, issuecode_body):
        import tempfile
        root = tempfile.mkdtemp(prefix="rop_test_")
        self.addCleanup(shutil.rmtree, root, True)
        os.makedirs(os.path.join(root, "repo", "backend"))
        tmp = os.path.join(root, "t")
        os.makedirs(tmp)
        fake = os.path.join(tmp, "issuecode")
        with open(fake, "w", encoding="utf-8") as f:
            f.write("#!/bin/bash\n" + issuecode_body)
        os.chmod(fake, 0o700)
        return root, tmp

    def run_snippet(self, root, tmp, snippet):
        r = subprocess.run(
            ["bash", "-c", 'source "%s" || exit 99; T="%s"; REPO="%s/repo"; DEMO_CLIENT_ID="%s"; ROLE_LABEL="директор"; %s' % (SCRIPT, tmp, root, SYNTHETIC_CLIENT_ID, snippet)],
            capture_output=True, text=True, timeout=30,
        )
        with open(os.path.join(tmp, "run.log"), encoding="utf-8") if os.path.exists(os.path.join(tmp, "run.log")) else open(os.devnull) as f:
            return r, f.read()

    def test_backend_cmd_runs_in_the_backend_directory(self):
        root, tmp = self.sandbox("")
        r, _ = self.run_snippet(root, tmp, "backend_cmd pwd")
        self.assertEqual(os.path.realpath(r.stdout.strip()), os.path.realpath(os.path.join(root, "repo", "backend")))

    def test_every_backend_binary_is_started_through_backend_cmd(self):
        src = "\n".join(code_lines(text()))
        for name in ("issuecode", "tokens", "subscription"):
            for line in re.findall(r'[^\n]*"\$T/%s"[^\n]*' % name, src):
                if "go build" in line:
                    continue
                self.assertIn("backend_cmd", line, "%s запускается не из backend/: %s" % (name, line))

    def test_success_path_gets_the_code_only_into_memory_and_client_id_from_stdout(self):
        # поддельная команда падает, если запущена не из backend/ (как настоящая без .env); код пишет в fd 3, client_id в stdout
        body = ('[ "$(basename "$PWD")" = backend ] || { echo "DATABASE_URL не задан" >&2; exit 1; }\n'
                'echo "client_id:  %s"\n' % SYNTHETIC_CLIENT_ID +
                'printf %s "' + self.SECRET_CODE + '" >&3\n')
        root, tmp = self.sandbox(body)
        r, log = self.run_snippet(root, tmp, 'issue_demo_code; echo "rc=$? id=$CLIENT_ID len=${#ISSUED_CODE}"')
        self.assertIn("rc=0 id=%s len=%d" % (SYNTHETIC_CLIENT_ID, len(self.SECRET_CODE)), r.stdout)
        self.assertNotIn(self.SECRET_CODE, r.stdout + r.stderr + log)
        self.assertFalse(os.path.exists(os.path.join(tmp, "issue.out")))

    def test_issuecode_gets_the_explicit_client_id_and_never_a_name(self):
        body = ('echo "$@" > "$(dirname "$0")/args.txt"\n'
                'echo "client_id:  %s"\n' % SYNTHETIC_CLIENT_ID +
                'printf %s "' + self.SECRET_CODE + '" >&3\n')
        root, tmp = self.sandbox(body)
        r, _ = self.run_snippet(root, tmp, 'issue_demo_code; echo rc=$?')
        self.assertIn("rc=0", r.stdout)
        with open(os.path.join(tmp, "args.txt"), encoding="utf-8") as f:
            args = f.read().split()
        self.assertEqual(args[:2], ["--client", SYNTHETIC_CLIENT_ID])
        self.assertNotIn("--name", args)
        self.assertEqual(args.count("--client"), 1)
        # код выводится только в дескриптор
        self.assertEqual(args[args.index("--code-fd") + 1], "3")

    def test_an_answer_for_another_client_discards_the_code(self):
        body = ('echo "client_id:  99999999-2222-3333-4444-555555555555"\n'
                'printf %s "' + self.SECRET_CODE + '" >&3\n')
        root, tmp = self.sandbox(body)
        r, log = self.run_snippet(root, tmp, 'issue_demo_code; echo "rc=$? len=${#ISSUED_CODE}"')
        self.assertIn("rc=1 len=0", r.stdout)
        self.assertIn("не совпадающий с DEMO_CLIENT_ID", r.stdout + log)
        self.assertNotIn(self.SECRET_CODE, r.stdout + r.stderr + log)

    def test_failure_shows_the_reason_with_codes_and_tokens_masked(self):
        err = ("ошибка: код %s и без дефисов %s, токен %s, password=hunter2abc, dsn postgres://user:secretpw@host/db, "
               "Authorization: Bearer %s, причина: DATABASE_URL не задан") % (self.SECRET_CODE, self.SECRET_CODE.replace("-", ""), self.TOKEN, self.TOKEN)
        root, tmp = self.sandbox('echo "%s" >&2\nexit 1\n' % err)
        r, log = self.run_snippet(root, tmp, "issue_demo_code; echo rc=$?")
        shown = r.stdout + r.stderr + log
        self.assertIn("rc=1", r.stdout)
        self.assertIn("DATABASE_URL не задан", shown, "причина должна быть видна")
        self.assertIn("issuecode завершился с ошибкой", shown)
        for secret in (self.SECRET_CODE, self.SECRET_CODE.replace("-", ""), self.TOKEN, "hunter2abc", "secretpw"):
            self.assertNotIn(secret, shown, "не замаскировано: %s" % secret)
        self.assertIn("[код скрыт]", shown)
        self.assertIn("[токен скрыт]", shown)
        self.assertFalse(os.path.exists(os.path.join(tmp, "issue.err")), "файл с сообщением удаляется")

    def test_failure_without_a_message_says_so(self):
        root, tmp = self.sandbox("exit 3\n")
        r, log = self.run_snippet(root, tmp, "issue_demo_code; echo rc=$?")
        self.assertIn("rc=1", r.stdout)
        self.assertIn("issuecode завершился с ошибкой", r.stdout + log)

    def test_show_masked_goes_through_the_filter_in_every_failure_path(self):
        src = text()
        for f in ("issue.err", "tokens.err", "subscription.out", "seed.out"):
            self.assertIn('show_masked "$T/%s"' % f, src)
        # прямого вывода сырых файлов с сообщениями команд нет
        for raw in ('cat "$T/issue.err"', 'cat "$T/tokens.err"', 'cat "$T/subscription.out"', 'cat "$T/seed.out"', 'sed "s/^/'):
            self.assertNotIn(raw, src)

    def test_mask_secrets_table(self):
        cases = [
            ("ABCD-2345-WXYZ", "[код скрыт]"),
            ("abcd-2345-wxyz", "[код скрыт]"),
            ("код ABCD2345WXYZ введён", "код [код скрыт] введён"),
            ("t=" + "A" * 43, "t=[токен скрыт]"),
            ("Authorization: Bearer abc.def", "Authorization: Bearer [токен скрыт]"),
            ("host=h user=u password=hunter2 dbname=d", "host=h user=u password=[скрыт] dbname=d"),
            ("postgres://user:pw@host:5432/db", "postgres://[скрыт]@host:5432/db"),
            ("обычный текст: DATABASE_URL не задан", "обычный текст: DATABASE_URL не задан"),
            ("порт 8080, 192.168.1.207", "порт 8080, 192.168.1.207"),
        ]
        for line, want in cases:
            code, out = bash("printf '%%s\n' '%s' | mask_secrets" % line)
            self.assertEqual(code, 0)
            self.assertEqual(out.strip(), want, line)


class Functions(unittest.TestCase):
    def test_private_ip(self):
        cases = {
            "10.0.0.5": 0, "10.255.255.255": 0, "192.168.1.20": 0, "192.168.0.1": 0,
            "172.16.0.1": 0, "172.31.255.1": 0, "172.15.0.1": 1, "172.32.0.1": 1, "172.1.2.3": 1, "172.x.0.1": 1,
            "192.169.1.1": 1, "8.8.8.8": 1, "127.0.0.1": 1, "169.254.1.1": 1, "": 1, "localhost": 1, "100.64.0.1": 1,
        }
        for ip, want in cases.items():
            code, _ = bash('private_ip "%s"' % ip)
            self.assertEqual(code, want, "private_ip %r" % ip)

    def test_phones_from_json_keeps_only_real_iphones(self):
        j = ('[{"name":"iPhone Ibrahim","id":"00008130-AAAA","targetPlatform":"ios","emulator":false},'
             '{"name":"iPhone 16 Pro","id":"SIM-1","targetPlatform":"ios","emulator":true},'
             '{"name":"macOS","id":"macos","targetPlatform":"darwin","emulator":false},'
             '{"name":"Chrome","id":"chrome","targetPlatform":"web-javascript","emulator":false}]')
        code, out = bash("printf '%%s' '%s' | phones_from_json" % j)
        self.assertEqual(code, 0)
        self.assertEqual(out, "00008130-AAAA\tiPhone Ibrahim\n")

    def test_phones_from_json_empty_and_garbage(self):
        self.assertEqual(bash("printf '[]' | phones_from_json")[1], "")
        code, out = bash("printf 'не json' | phones_from_json")
        self.assertEqual(out, "")
        self.assertNotEqual(code, 0)

    def test_wireless_line(self):
        for line, want in (("iPhone (wireless) (mobile) • 0000 • ios • iOS 26", 0), ("iPhone (mobile) • 0000 • ios • iOS 26", 1), ("", 1)):
            code, _ = bash("is_wireless_line '%s'" % line)
            self.assertEqual(code, want, line)

    def test_looks_like_code(self):
        for value, want in (("ABCD-2345-WXYZ", 0), ("0OIL-0OIL-0OIL", 1), ("ABCD-2345-WXYZ-9999", 1), ("abcd-2345-wxyz", 1),
                            ("просто текст", 1), ("", 1), ("ABCD2345WXYZ", 1)):
            code, _ = bash("looks_like_code '%s'" % value)
            self.assertEqual(code, want, value)

    def test_active_demo_tokens_counts_only_active_rows_in_the_real_table_format(self):
        # Формат `tokens list --client <id>` (8Г): шапка без столбца КЛИЕНТ, строки начинаются с UUID токена, статус последний; перед
        # таблицей строка «Работаю на: …». Имени клиента в строках нет: фильтр по имени (старый) давал бы 0 на любых данных.
        sample = ("Работаю на: localhost:5432/assistant (роль assistant)\n"
                  "ID                                    РОЛЬ       УСТРОЙСТВО  СОЗДАН (UTC)      ПОСЛЕДНЕЕ ИСПОЛЬЗОВАНИЕ (UTC, точность до суток)  СРОК ДО (UTC)     СТАТУС\n"
                  "6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e11  директор   iPhone      2026-11-28 17:21  2026-11-28                                       2027-02-26 17:21  активен\n"
                  "6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e12  директор   e2e-host    2026-11-28 17:20  2026-11-28                                       2027-02-26 17:20  отозван\n"
                  "6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e13  бухгалтер  -           2026-11-27 09:00  -                                                2027-02-25 09:00  активен\n"
                  "6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e14  директор   -           2026-08-01 09:00  -                                                2026-11-01 09:00  истёк\n")
        # в любой локали: результат не зависит от LC_ALL (в en_US.UTF-8 без LC_ALL=C в функции было бы 4)
        for loc in LOCALES + (None,):
            with self.subTest(locale=loc):
                code, out = bash("printf '%%s' '%s' | active_demo_tokens" % sample, loc)
                self.assertEqual(out.strip(), "2")
                self.assertEqual(bash("printf '' | active_demo_tokens", loc)[1].strip(), "0")
                self.assertEqual(bash("printf 'Токенов нет.\\n' | active_demo_tokens", loc)[1].strip(), "0")

    def test_awk_comparisons_with_cyrillic_words_are_locale_independent(self):
        # Любая строка скрипта, где awk сравнивает с русским словом (== «…», != «…»), обязана идти под LC_ALL=C.
        for name in ("run_on_phone.sh", "run_all.sh"):
            with open(os.path.join(os.path.dirname(SCRIPT), name), encoding="utf-8") as f:
                for n, line in enumerate(f, 1):
                    code = line.split("#", 1)[0] if line.lstrip().startswith("#") else line
                    if re.search(r"awk .*(==|!=|<|>)\s*\"[^\"]*[А-Яа-яЁё]", code):
                        self.assertIn("LC_ALL=C awk", code, "%s:%d" % (name, n))

    def test_pid_alive_and_stop_server_without_a_server(self):
        code, _ = bash("pid_alive 999999")
        self.assertNotEqual(code, 0)
        code, _ = bash("pid_alive $$")
        self.assertEqual(code, 0)
        # свободный порт, сервер не запускали: остановка ничего не делает и возвращает успех
        code, out = bash("PORT=59871; SERVER_PID=''; stop_server; echo rc=$?")
        self.assertIn("rc=0", out)


class LoaderPreviewMode(unittest.TestCase):
    """Режим --loader-preview: предпросмотр индикатора на телефоне без сервера, базы, Docker и кода активации."""

    PREVIEW_ARGS = "run -d FAKE-PHONE-1 --debug -t tool/loader_preview.dart --no-pub"
    FORBIDDEN = ("go", "docker", "pbcopy", "pbpaste", "curl", "lsof", "ipconfig", "route")

    def preview_block(self):
        src = text()
        start = src.index('if [ "$LOADER_PREVIEW" = "1" ]; then\n  # предпросмотр индикатора')
        end = src.index('if [ -z "$LAN_IP" ]; then LAN_IP="$(detect_lan_ip)"; fi')
        return src[start:end]

    def test_flag_is_parsed_and_defaults_to_off(self):
        src = text()
        self.assertIn("LOADER_PREVIEW=0", src)
        self.assertRegex(src, r"--loader-preview\) LOADER_PREVIEW=1 ;;")
        self.assertRegex(src, r"--check\) CHECK_ONLY=1 ;;")

    def test_preview_exits_before_anything_of_the_server_is_built_or_started(self):
        src = text()
        block = self.preview_block()
        self.assertIn('exit "$frc"', block)
        end = src.index(block) + len(block)
        # всё про сервер, базу и код стоит после выхода из режима предпросмотра
        for later in ("go build", "issuecode", "seeddemo", '"$T/server"', "pbcopy", "subscription"):
            self.assertGreater(src.index(later, end - 1) if later in src[end - 1:] else 10**9, end - 1, later)
        # и внутри самого блока предпросмотра их нет
        body = "\n".join(l for l in block.splitlines() if not l.strip().startswith("#") and not re.search(r'\blog\s+"', l))
        for word in ("docker", "pbcopy", "issuecode", "seeddemo", "$T/server", "API_BASE_URL", "go build", "curl", "tokens"):
            self.assertNotIn(word, body, word)
        self.assertIn("-t tool/loader_preview.dart", body)
        self.assertIn('-d "$PHONE_ID" "--$RUN_MODE"', body)

    def test_server_side_checks_are_skipped_in_preview(self):
        src = text()
        guard = src.index('if [ "$LOADER_PREVIEW" != "1" ]; then\ncommand -v go')
        tail = src[guard:src.index("devices_json=")]
        for word in ("command -v go", "command -v pbcopy", "backend/.env", "docker info", "port_listening"):
            self.assertIn(word, tail, word)
        # проверки телефона и подписи остаются общими
        rest = src[src.index("devices_json="):]
        for word in ("flutter devices --machine", "is_wireless_line", "find-identity", "PRODUCT_BUNDLE_IDENTIFIER"):
            self.assertIn(word, rest, word)

    def test_cleanup_in_preview_skips_server_port_and_database(self):
        src = text()
        body = src[src.index("cleanup() {"):src.index("trap cleanup EXIT")]
        i = body.index('if [ "$LOADER_PREVIEW" = "1" ]; then')
        j = body.index("  else\n", i)
        self.assertNotIn("stop_server", body[i:j])
        self.assertNotIn("docker", body[i:j])
        # журналы и secretscan общие для обоих режимов
        self.assertGreater(body.index("secretscan", j), j)

    def _run(self, *args):
        import tempfile
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        if not os.path.exists(os.path.join(repo, "backend", ".env")):
            self.skipTest("нет backend/.env: secretscan журналов в cleanup не отработает")
        tmp = tempfile.mkdtemp(prefix="loader_preview_test.")
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        bin_dir = os.path.join(tmp, "bin")
        os.makedirs(bin_dir)
        calls = os.path.join(tmp, "calls.log")
        fake_flutter = (
            "#!/bin/bash\n"
            'echo "CALL $*" >> "%s"\n'
            'case "$*" in\n'
            '  "pub get --offline") exit 0 ;;\n'
            '  "devices --machine") echo \'[{"id":"FAKE-PHONE-1","name":"Тестовый iPhone","targetPlatform":"ios","emulator":false}]\' ;;\n'
            '  "devices") echo "Тестовый iPhone (mobile) • FAKE-PHONE-1 • ios • iOS 26" ;;\n'
            '  run*) echo "RUN $*" >> "%s"; echo "fake flutter run" ;;\n'
            "esac\n" % (calls, calls)
        )
        with open(os.path.join(bin_dir, "flutter"), "w", encoding="utf-8") as f:
            f.write(fake_flutter)
        os.chmod(os.path.join(bin_dir, "flutter"), 0o755)
        for name in self.FORBIDDEN:
            path = os.path.join(bin_dir, name)
            with open(path, "w", encoding="utf-8") as f:
                f.write('#!/bin/bash\necho "FORBIDDEN %s $*" >> "%s"\nexit 1\n' % (name, calls))
            os.chmod(path, 0o755)
        env = with_preflight(dict(os.environ, PATH=bin_dir + ":/usr/bin:/bin:/usr/sbin:/sbin", TMPDIR=tmp), tmp)
        env.pop("PHONE_ID", None)
        env.pop("LAN_IP", None)
        r = subprocess.run(["bash", SCRIPT] + list(args), capture_output=True, text=True, timeout=120, env=env, stdin=subprocess.DEVNULL)
        recorded = ""
        if os.path.exists(calls):
            with open(calls, encoding="utf-8") as f:
                recorded = f.read()
        return r, recorded

    def test_preview_runs_flutter_only_and_calls_nothing_of_the_server_side(self):
        r, calls = self._run("--loader-preview")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertNotIn("FORBIDDEN", calls, calls)
        runs = [l for l in calls.splitlines() if l.startswith("RUN ")]
        self.assertEqual(runs, ["RUN " + self.PREVIEW_ARGS])
        self.assertNotIn("API_BASE_URL", calls)
        self.assertIn("Предпросмотр индикатора загрузки", r.stdout)
        self.assertIn("Тестовый iPhone", r.stdout)           # телефон найден и показан
        self.assertIn("secretscan, находок нет", r.stdout)    # журналы проверены в конце
        self.assertNotIn("код в буфере", r.stdout)
        self.assertNotIn("сервер", r.stdout.split("Завершение")[0].replace("без сервера", ""))
        self.assertIn("процессов запуска предпросмотра не осталось", r.stdout)

    def test_preview_in_profile_mode_runs_flutter_with_profile(self):
        r, calls = self._run("--loader-preview", "--profile")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        runs = [l for l in calls.splitlines() if l.startswith("RUN ")]
        self.assertEqual(runs, ["RUN " + self.PREVIEW_ARGS.replace("--debug", "--profile")])
        self.assertNotIn("FORBIDDEN", calls)
        self.assertIn("profile-сборка", r.stdout)

    def test_preview_with_check_only_does_not_start_flutter_run(self):
        r, calls = self._run("--loader-preview", "--check")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertNotIn("RUN ", calls)
        self.assertNotIn("FORBIDDEN", calls)
        self.assertIn("проверки пройдены, ничего не запускалось", r.stdout)

    def test_preview_stops_with_an_explanation_when_no_phone_is_visible(self):
        import tempfile
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        if not os.path.exists(os.path.join(repo, "backend", ".env")):
            self.skipTest("нет backend/.env")
        tmp = tempfile.mkdtemp(prefix="loader_preview_test.")
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        bin_dir = os.path.join(tmp, "bin")
        os.makedirs(bin_dir)
        with open(os.path.join(bin_dir, "flutter"), "w", encoding="utf-8") as f:
            f.write('#!/bin/bash\n[ "$1 $2" = "devices --machine" ] && echo "[]"\nexit 0\n')
        os.chmod(os.path.join(bin_dir, "flutter"), 0o755)
        env = dict(os.environ, PATH=bin_dir + ":/usr/bin:/bin:/usr/sbin:/sbin", TMPDIR=tmp)
        env.pop("PHONE_ID", None)
        r = subprocess.run(["bash", SCRIPT, "--loader-preview"], capture_output=True, text=True, timeout=120, env=env, stdin=subprocess.DEVNULL)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("iPhone не виден во flutter devices", r.stdout)


class OfflinePubPreflight(unittest.TestCase):
    """Прогоны не зависят от интернета: `--no-pub` у каждого flutter drive и flutter run, а pub get один раз и только из кеша."""

    SCRIPTS = (("run_all.sh", RUN_ALL), ("run_on_phone.sh", SCRIPT))
    FORBIDDEN = ("go", "docker", "xcrun", "lsof", "curl", "git", "pbcopy", "pbpaste", "ipconfig", "route", "security")
    # run_on_phone.sh в cleanup всегда прогоняет secretscan журнала (git rev-parse, python3): это не «следующий этап», их не подставляем
    FORBIDDEN_PHONE = tuple(w for w in FORBIDDEN if w != "git")

    def src(self, path):
        with open(path, encoding="utf-8") as f:
            return f.read()

    def calls_of(self, path, word):
        """Строки кода (без комментариев и без текста внутри log/echo), в которых вызывается `flutter <word>`."""
        out = []
        for line in self.src(path).splitlines():
            t = line.strip()
            if t.startswith("#") or re.search(r'\b(echo|log|die)\s+"', t):
                continue
            if re.search(r"(^|[\s(])flutter " + word + r"\b", t):
                out.append(t)
        return out

    def test_every_flutter_drive_and_run_has_no_pub(self):
        drive = self.calls_of(RUN_ALL, "drive")
        run = self.calls_of(SCRIPT, "run")
        self.assertEqual(len(drive), 1, drive)   # единственный вызов drive: им пользуются все слои
        self.assertEqual(len(run), 2, run)       # предпросмотр индикатора и запуск с сервером
        for line in drive + run:
            self.assertIn(" --no-pub", line, line)

    def test_no_other_flutter_command_that_resolves_packages_without_no_pub(self):
        # build, test, analyze и pub get в скриптах не вызываются (pub get только в предпроверке с --offline)
        for name, path in self.SCRIPTS:
            for word in ("build", "test", "analyze", "attach", "pub upgrade"):
                self.assertEqual(self.calls_of(path, word), [], (name, word))
            for line in self.calls_of(path, "pub"):
                self.assertIn("pub get --offline", line, (name, line))

    def test_preflight_runs_offline_from_the_cache_in_the_app_directory(self):
        for name, path in self.SCRIPTS:
            src = self.src(path)
            self.assertIn('cd "$REPO/app" && flutter pub get --offline', src, name)
            self.assertIn("PUB_EXIT=78", src, name)
            self.assertNotIn("PUB_EXIT=69", src, name)
            # не подменяется проверкой давности файлов: pub get --offline выполняется всегда, поэтому нехватка пакетов в кеше при
            # новом pubspec.yaml или pubspec.lock не скрывается
            code = "\n".join(l for l in src.splitlines() if not l.strip().startswith("#"))
            self.assertNotRegex(code, r"-nt\b|-ot\b|package_config\.json", name)

    def test_preflight_is_called_unconditionally_and_before_everything_else(self):
        src = self.src(RUN_ALL)
        call = src.index("\npreflight_pub\n")
        for later in ("mktemp -d", "trap cleanup EXIT", "go build", "docker compose", "xcrun simctl", "lsof -i", "start_server ||", "git log"):
            self.assertGreater(src.index(later, call), call, later)
        self.assertEqual(src.count("\npreflight_pub\n"), 1)
        src = self.src(SCRIPT)
        call = src.index("\npreflight_pub\n")
        for later in ("command -v go", "docker info", "flutter devices --machine", "security find-identity", "go build", "issuecode", "pbcopy"):
            self.assertGreater(src.index(later, call), call, later)
        self.assertEqual(src.count("\npreflight_pub\n"), 1)
        # сразу после проверки, что flutter вообще есть
        self.assertLess(src.index('command -v flutter >/dev/null 2>&1 || die'), call)

    def _fake_bin(self, tmp, pub_exit, pub_text, forbidden):
        bin_dir = os.path.join(tmp, "bin")
        os.makedirs(bin_dir)
        calls = os.path.join(tmp, "calls.log")
        fake = (
            "#!/bin/bash\n"
            'echo "FLUTTER $*" >> "%s"\n'
            'if [ "$1 $2 $3" = "pub get --offline" ]; then echo "%s"; exit %d; fi\n'
            'exit 0\n' % (calls, pub_text, pub_exit)
        )
        with open(os.path.join(bin_dir, "flutter"), "w", encoding="utf-8") as f:
            f.write(fake)
        os.chmod(os.path.join(bin_dir, "flutter"), 0o755)
        for name in forbidden:
            path = os.path.join(bin_dir, name)
            with open(path, "w", encoding="utf-8") as f:
                f.write('#!/bin/bash\necho "FORBIDDEN %s $*" >> "%s"\nexit 1\n' % (name, calls))
            os.chmod(path, 0o755)
        return bin_dir, calls

    def _run(self, script, args, pub_exit, pub_text="Failed host lookup: 'pub.dev'"):
        import tempfile
        tmp = tempfile.mkdtemp(prefix="offline_pub_test.")
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        bin_dir, calls = self._fake_bin(tmp, pub_exit, pub_text, self.FORBIDDEN if script == RUN_ALL else self.FORBIDDEN_PHONE)
        env = with_preflight(dict(os.environ, PATH=bin_dir + ":/usr/bin:/bin:/usr/sbin:/sbin", TMPDIR=tmp), tmp)
        env.pop("PHONE_ID", None)
        env.pop("LAN_IP", None)
        r = subprocess.run(["bash", script] + list(args), capture_output=True, text=True, timeout=120, env=env, stdin=subprocess.DEVNULL)
        recorded = open(calls, encoding="utf-8").read() if os.path.exists(calls) else ""
        return r, recorded

    def test_run_all_stops_with_its_own_code_and_a_russian_explanation_before_anything_starts(self):
        r, calls = self._run(RUN_ALL, ["--layers", "1"], 1)
        out = r.stdout + r.stderr
        self.assertEqual(r.returncode, 78, out)
        self.assertNotEqual(r.returncode, 69)
        self.assertIn("не удалось подготовить пакеты Flutter без интернета", out)
        self.assertIn("flutter pub get --offline", out)
        self.assertIn("подключите интернет", out)
        self.assertIn("cd app && flutter pub get", out)
        self.assertIn("Failed host lookup", out)              # причина из вывода pub показана
        # ничего дальше не запускалось: единственный вызов, это pub get --offline
        self.assertEqual(calls.strip().splitlines(), ["FLUTTER pub get --offline"], calls)
        self.assertNotIn("FORBIDDEN", calls)
        self.assertNotIn("Проверки перед началом", out)
        self.assertNotIn("Очистка", out)                       # до временного каталога и обработчика выхода

    def test_run_on_phone_stops_with_its_own_code_and_a_russian_explanation_before_the_phone_checks(self):
        for args in (["--loader-preview"], []):
            r, calls = self._run(SCRIPT, args, 1)
            out = r.stdout + r.stderr
            self.assertEqual(r.returncode, 78, out)
            self.assertIn("не удалось подготовить пакеты Flutter без интернета", out)
            self.assertIn("подключите интернет", out)
            self.assertIn("cd app && flutter pub get", out)
            self.assertIn("Failed host lookup", out)
            self.assertEqual([l for l in calls.splitlines() if l.startswith("FLUTTER")], ["FLUTTER pub get --offline"], calls)
            if args:
                # в режиме предпросмотра ни одна из серверных утилит не вызывается; в полном режиме их зовёт только cleanup
                # (порт и база), а не проверки до старта: flutter devices, телефон, сборка сервера не начинались
                self.assertNotIn("FORBIDDEN", calls)
            self.assertNotIn("FLUTTER devices", calls)
            self.assertNotIn("FORBIDDEN go ", calls)
            self.assertNotIn("RUN ", calls)

    def test_the_exit_code_follows_the_failure_not_the_pub_code(self):
        # любой ненулевой код pub get (в том числе 69) даёт 78, а при успехе предпроверка пропускает дальше
        for pub_code in (1, 69, 255):
            r, _ = self._run(RUN_ALL, ["--layers", "1"], pub_code)
            self.assertEqual(r.returncode, 78, pub_code)

    def test_success_passes_through_and_the_next_stage_starts(self):
        import tempfile
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        if not os.path.exists(os.path.join(repo, "backend", ".env")):
            self.skipTest("нет backend/.env: secretscan журналов в cleanup не отработает")
        r, calls = self._run(SCRIPT, ["--loader-preview", "--check"], 0, "Got dependencies!")
        out = r.stdout + r.stderr
        self.assertNotEqual(r.returncode, 78, out)
        self.assertIn("пакеты Flutter на месте", out)
        lines = [l for l in calls.splitlines() if l.startswith("FLUTTER")]
        self.assertEqual(lines[0], "FLUTTER pub get --offline", lines)
        self.assertIn("FLUTTER devices --machine", lines)       # дальше пошли проверки телефона

    def test_no_pub_is_the_last_argument_of_flutter_run(self):
        # на настоящем вызове из режима предпросмотра это проверяет LoaderPreviewMode.test_preview_runs_flutter_only...; здесь по тексту
        for line in self.calls_of(SCRIPT, "run"):
            self.assertRegex(line, r"--no-pub \)", line)    # флаг стоит в самом вызове, до закрывающей скобки подоболочки


class ResponseDelay(unittest.TestCase):
    """RESPONSE_DELAY_MS: необязательная задержка ответов через прокси (только для просмотра индикатора на телефоне)."""

    LOW = ("0", "1", "9", "10", "99", "100", "999", "1000", "9999", "10000")
    BAD = ("", "-1", "10001", "99999", "007", "01", "1.5", "abc", "1000ms", " 100", "100 ", "0x10", "+5", "1e3", "١٢٣", "-0", "00")

    def valid(self, value):
        code, _ = bash("valid_delay '%s'; exit $?" % value)
        return code == 0

    def test_validation_table(self):
        for v in self.LOW:
            self.assertTrue(self.valid(v), v)
        for v in self.BAD:
            self.assertFalse(self.valid(v), repr(v))

    def test_default_is_off_and_the_ports_are_as_before(self):
        src = text()
        self.assertIn('RESPONSE_DELAY_MS="${RESPONSE_DELAY_MS:-0}"', src)
        self.assertIn("DELAY_ON=0", src)
        code, out = bash('echo "$DELAY_ON $SERVER_PORT $SERVER_HOST $PORT"')
        self.assertEqual(out.strip(), "0 8080 0.0.0.0 8080")

    def test_validation_happens_before_the_temp_dir_and_the_handlers(self):
        src = text()
        i = src.index('if ! valid_delay "$RESPONSE_DELAY_MS"; then')
        for later in ("trap cleanup EXIT", "mktemp -d", "preflight_pub\n", "command -v flutter"):
            self.assertGreater(src.index(later, i), i, later)
        # после защиты от source: подключение скрипта в тестах ничего не проверяет и не выходит
        self.assertLess(src.index('if [ "${BASH_SOURCE[0]}" != "$0" ]; then return 0; fi'), i)
        block = src[i:src.index("trap cleanup EXIT")]
        self.assertIn("exit 2", block)

    def test_delay_ports_and_proxy_command(self):
        src = text()
        # адрес для приложения не меняется: ни в одном режиме
        self.assertEqual(src.count('APP_URL="http://$LAN_IP:$PORT"'), 1)
        self.assertEqual(len(re.findall(r"(?m)^APP_URL=", src)), 1)
        cmd = [l for l in src.splitlines() if "delay_proxy.py" in l and "python3" in l]
        self.assertEqual(len(cmd), 1, cmd)
        self.assertIn('--listen-host 0.0.0.0 --listen-port "$PORT" --upstream-port "$SERVER_PORT" --delay-ms "$RESPONSE_DELAY_MS"', cmd[0])
        self.assertIn('>> "$T/proxy.log" 2>&1 &', cmd[0])
        self.assertIn("PROXY_PID=$!", src)
        # настоящий сервер стартует раньше прокси и слушает $SERVER_HOST:$SERVER_PORT
        self.assertLess(src.index('"$T/server" >> "$T/server.log"'), src.index('python3 "$HERE/tools/delay_proxy.py"'))

    def test_the_message_about_the_delay_is_as_agreed(self):
        src = text()
        self.assertIn("задержка ответов $RESPONSE_DELAY_MS мс включена (только для просмотра, в боевой код не попадает)", src)

    def test_checks_know_about_the_second_port(self):
        src = text()
        self.assertIn('port_listening "$PORT"', src)
        self.assertIn('port_listening "$SERVER_PORT" && die', src)
        self.assertIn("порт $SERVER_PORT занят", src)
        # проверка здоровья по адресу приложения ждёт дольше, чем задержка ответа
        self.assertIn("PROBE_TIMEOUT=$((4 + RESPONSE_DELAY_MS / 1000))", src)
        self.assertIn('-m "$PROBE_TIMEOUT"', src)

    def test_cleanup_stops_the_proxy_before_the_server_and_checks_both_ports(self):
        src = text()
        body = src[src.index("cleanup() {"):src.index("trap cleanup EXIT")]
        self.assertLess(body.index("stop_proxy"), body.index("stop_server"))
        self.assertIn("прокси задержки остановлен, порт $PORT закрыт", body)
        self.assertIn("сервер остановлен, порт $SERVER_PORT закрыт", body)
        self.assertIn('"$T/proxy.log"', body)                  # журнал прокси проходит secretscan, как остальные
        self.assertIn("proxy.log, flutter.log", body)
        # журнал прокси создаётся с правами 600 рядом с остальными
        self.assertIn('chmod 600 "$T/run.log" "$T/server.log" "$T/proxy.log" "$T/flutter.log"', src)

    def test_stop_proxy_kills_the_proxy_and_checks_the_port(self):
        import time
        t0 = time.monotonic()
        code, out = bash(
            'PORT=$(python3 -c "import socket; s=socket.socket(); s.bind((\'127.0.0.1\',0)); print(s.getsockname()[1])"); '
            'sleep 60 & PROXY_PID=$!; pid=$PROXY_PID; stop_proxy; rc=$?; '
            'if kill -0 $pid 2>/dev/null; then echo alive; else echo dead; fi; echo "rc=$rc pid=[$PROXY_PID]"'
        )
        self.assertEqual(out.split(), ["dead", "rc=0", "pid=[]"])
        # процесс завершается по обычному kill сразу, а не по kill -9 после ожидания (до 5 с)
        self.assertLess(time.monotonic() - t0, 3.0)

    def test_stop_proxy_without_a_proxy_is_harmless(self):
        code, out = bash(
            'PORT=$(python3 -c "import socket; s=socket.socket(); s.bind((\'127.0.0.1\',0)); print(s.getsockname()[1])"); '
            'PROXY_PID=""; stop_proxy; echo "rc=$?"'
        )
        self.assertEqual(out.strip(), "rc=0")

    def test_the_proxy_file_is_next_to_the_script_and_uses_only_the_standard_library(self):
        path = os.path.join(HERE, "delay_proxy.py")
        self.assertTrue(os.path.exists(path))
        self.assertIn('"$HERE/tools/delay_proxy.py"', text())

    # ---- запуск скрипта на подставных утилитах (без сервера, Docker, симулятора и телефона)
    def _env(self, tmp, extra_tools=False):
        bin_dir = os.path.join(tmp, "bin")
        os.makedirs(bin_dir, exist_ok=True)
        calls = os.path.join(tmp, "calls.log")

        def w(name, body):
            with open(os.path.join(bin_dir, name), "w", encoding="utf-8") as f:
                f.write("#!/bin/bash\n" + body)
            os.chmod(os.path.join(bin_dir, name), 0o755)

        w("flutter",
          'echo "FLUTTER $*" >> "%s"\n'
          'case "$*" in\n'
          '  "pub get --offline") exit 0 ;;\n'
          '  "devices --machine") echo \'[{"id":"FAKE-PHONE-1","name":"Тестовый iPhone","targetPlatform":"ios","emulator":false}]\' ;;\n'
          '  "devices") echo "Тестовый iPhone (mobile) • FAKE-PHONE-1 • ios • iOS 26" ;;\n'
          '  run*) echo "RUN $*" >> "%s" ;;\n'
          "esac\n" % (calls, calls))
        if extra_tools:
            w("go", 'echo "GO $*" >> "%s"\nexit 0\n' % calls)
            w("pbcopy", 'echo "PBCOPY" >> "%s"\ncat > /dev/null\n' % calls)
            w("docker", 'echo "DOCKER $*" >> "%s"\n'
                        'case "$*" in\n  "info") exit 0 ;;\n  compose*) echo db ;;\n  volume*) echo ai_pgdata ;;\nesac\n' % calls)
            w("lsof", 'echo "LSOF $*" >> "%s"\nexit 1\n' % calls)        # ни один порт не слушают
            w("curl", 'echo "CURL $*" >> "%s"\nexit 1\n' % calls)
            w("ipconfig", 'echo 192.168.1.50\n')
            w("route", 'echo "   interface: en0"\n')
            w("security", 'echo "  1) ABC \\"Apple Development: Тест (X)\\""\n')
        env = with_preflight(dict(os.environ, PATH=bin_dir + ":/usr/bin:/bin:/usr/sbin:/sbin", TMPDIR=tmp), tmp)
        env.pop("PHONE_ID", None)
        env.pop("LAN_IP", None)
        return env, calls

    def _run(self, args, delay=None, extra_tools=False):
        import tempfile
        tmp = tempfile.mkdtemp(prefix="response_delay_test.")
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        env, calls = self._env(tmp, extra_tools)
        if delay is not None:
            env["RESPONSE_DELAY_MS"] = delay
        else:
            env.pop("RESPONSE_DELAY_MS", None)
        r = subprocess.run(["bash", SCRIPT] + list(args), capture_output=True, text=True, timeout=120, env=env, stdin=subprocess.DEVNULL)
        recorded = ""
        if os.path.exists(calls):
            with open(calls, encoding="utf-8") as f:
                recorded = f.read()
        leftovers = [n for n in os.listdir(tmp) if n.startswith("run_on_phone.")]
        return r, recorded, leftovers

    def test_an_invalid_value_stops_the_script_before_anything_starts(self):
        for value in ("abc", "-5", "10001", "1.5", "007", "100ms"):
            for args in (["--loader-preview"], ["--check"], []):
                r, calls, leftovers = self._run(args, delay=value)
                out = r.stdout + r.stderr
                self.assertEqual(r.returncode, 2, (value, args, out))
                self.assertIn("RESPONSE_DELAY_MS задан неверно", out)
                self.assertIn("от 1 до 10000", out)
                self.assertEqual(calls, "", (value, args, calls))        # ни flutter, ни docker, ни одной утилиты
                self.assertEqual(leftovers, [], (value, args))           # ни временного каталога, ни журналов

    def test_valid_values_pass_the_validation(self):
        import tempfile
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        if not os.path.exists(os.path.join(repo, "backend", ".env")):
            self.skipTest("нет backend/.env: secretscan журналов в cleanup не отработает")
        for value in ("1", "10000", "0", "1500"):
            r, calls, _ = self._run(["--loader-preview", "--check"], delay=value)
            self.assertEqual(r.returncode, 0, (value, r.stdout + r.stderr))
            self.assertNotIn("RESPONSE_DELAY_MS задан неверно", r.stdout)

    def test_preview_mode_ignores_the_delay_and_says_so(self):
        import tempfile
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        if not os.path.exists(os.path.join(repo, "backend", ".env")):
            self.skipTest("нет backend/.env")
        r, calls, _ = self._run(["--loader-preview"], delay="1500")
        out = r.stdout
        self.assertEqual(r.returncode, 0, out + r.stderr)
        self.assertIn("в режиме --loader-preview не используется", out)
        self.assertNotIn("включена (только для просмотра", out)
        self.assertNotIn("delay_proxy", out + calls)
        self.assertEqual([l for l in calls.splitlines() if l.startswith("RUN ")],
                         ["RUN run -d FAKE-PHONE-1 --debug -t tool/loader_preview.dart --no-pub"])

    def _run_busy(self, busy_port, delay):
        import tempfile
        tmp = tempfile.mkdtemp(prefix="response_delay_test.")
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        env, calls = self._env(tmp, True)
        with open(os.path.join(tmp, "bin", "lsof"), "w", encoding="utf-8") as f:
            f.write('#!/bin/bash\necho "LSOF $*" >> "%s"\ncase "$*" in *"iTCP:%s "*) exit 0 ;; esac\nexit 1\n' % (calls, busy_port))
        if delay is not None:
            env["RESPONSE_DELAY_MS"] = delay
        r = subprocess.run(["bash", SCRIPT, "--check"], capture_output=True, text=True, timeout=120, env=env, stdin=subprocess.DEVNULL)
        return r

    def test_a_busy_port_8080_stops_the_script_with_or_without_the_delay(self):
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        if not os.path.exists(os.path.join(repo, "backend", ".env")):
            self.skipTest("нет backend/.env")
        for delay in (None, "1500"):
            r = self._run_busy("8080", delay)
            out = r.stdout + r.stderr
            self.assertNotEqual(r.returncode, 0, out)
            self.assertIn("порт 8080 занят", out)
            self.assertNotIn("проверки пройдены", out)

    def test_a_busy_port_8081_stops_the_script_only_with_the_delay(self):
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        if not os.path.exists(os.path.join(repo, "backend", ".env")):
            self.skipTest("нет backend/.env")
        r = self._run_busy("8081", "1500")
        out = r.stdout + r.stderr
        self.assertNotEqual(r.returncode, 0, out)
        self.assertIn("порт 8081 занят", out)
        self.assertNotIn("проверки пройдены", out)
        # без задержки порт 8081 скрипту безразличен
        r = self._run_busy("8081", None)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_check_mode_without_the_delay_looks_only_at_port_8080(self):
        import tempfile
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        if not os.path.exists(os.path.join(repo, "backend", ".env")):
            self.skipTest("нет backend/.env")
        r, calls, _ = self._run(["--check"], delay=None, extra_tools=True)
        out = r.stdout + r.stderr
        self.assertEqual(r.returncode, 0, out)
        self.assertNotIn("задержка ответов", out)
        ports = sorted({m for l in calls.splitlines() if l.startswith("LSOF ") for m in re.findall(r"iTCP:(\d+)", l)})
        self.assertEqual(ports, ["8080"], calls)
        self.assertIn("адрес сервера для приложения: http://192.168.1.50:8080", out)
        self.assertNotIn("PROXY", out)
        self.assertNotIn("прокси", out)

    def test_check_mode_with_the_delay_says_so_checks_both_ports_and_keeps_the_app_address(self):
        import tempfile
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        if not os.path.exists(os.path.join(repo, "backend", ".env")):
            self.skipTest("нет backend/.env")
        r, calls, _ = self._run(["--check"], delay="1500", extra_tools=True)
        out = r.stdout + r.stderr
        self.assertEqual(r.returncode, 0, out)
        self.assertIn("задержка ответов 1500 мс включена (только для просмотра, в боевой код не попадает)", out)
        ports = sorted({m for l in calls.splitlines() if l.startswith("LSOF ") for m in re.findall(r"iTCP:(\d+)", l)})
        self.assertEqual(ports, ["8080", "8081"], calls)
        self.assertIn("адрес сервера для приложения: http://192.168.1.50:8080", out)    # тот же адрес, что без задержки
        self.assertNotIn("8081", out.split("адрес сервера для приложения")[1].splitlines()[0])
        self.assertNotIn("GO ", calls)                             # --check ничего не собирает и не запускает
        self.assertNotIn("PBCOPY", calls)


class ProfileMode(unittest.TestCase):
    """Флаг --profile: тот же скрипт, но `flutter run --profile` вместо debug (плавность смотрят в profile). HTTP по локальной сети
    в profile требует исключения App Transport Security: Profile должен брать тот же плист, что и Debug (project.pbxproj)."""

    PBX = os.path.abspath(os.path.join(HERE, "..", "..", "ios", "Runner.xcodeproj", "project.pbxproj"))

    def test_flag_is_parsed_and_the_default_is_debug(self):
        src = text()
        self.assertRegex(src, r"--profile\) RUN_MODE=profile ;;")
        self.assertIn("RUN_MODE=debug", src)

    def test_both_flutter_runs_take_the_mode_from_the_variable(self):
        runs = [l for l in code_lines(text()) if "flutter run -d" in l]
        self.assertEqual(len(runs), 2, runs)
        for l in runs:
            self.assertIn('"--$RUN_MODE"', l)
            self.assertNotRegex(l, r"--debug|--profile|--release")

    def test_release_is_never_built_and_nothing_destructive_was_added(self):
        code = "\n".join(code_lines(text()))
        for bad in ("--release", "build ipa", "build ios", "flutter build"):
            self.assertNotIn(bad, code, bad)
        src = "\n".join(l for l in code_lines(text()) if not re.search(r'\b(die|log)\s+"', l))
        for bad in ("down", "prune", "volume rm", "volume prune", "--volumes", "system prune"):
            self.assertNotIn(bad, src, bad)

    def test_config_plist_reads_the_plist_of_each_runner_configuration(self):
        for name, want in (("Debug", "Runner/Info-Debug.plist"), ("Profile", "Runner/Info-Debug.plist"),
                           ("Release", "Runner/Info.plist")):
            code, out = bash('PBX="%s"; config_plist %s' % (self.PBX, name))
            self.assertEqual((code, out.strip()), (0, want), name)

    def _with_pbx(self, replace_profile_with=None):
        """Копия project.pbxproj; у Profile при желании другой плист."""
        import tempfile
        with open(self.PBX, encoding="utf-8") as f:
            pbx = f.read()
        if replace_profile_with:
            start = pbx.index("249021D4217E4FDB00AE95B9 /* Profile */ = {")
            end = pbx.index("name = Profile;", start)
            block = pbx[start:end].replace("INFOPLIST_FILE = Runner/Info-Debug.plist;", "INFOPLIST_FILE = %s;" % replace_profile_with)
            pbx = pbx[:start] + block + pbx[end:]
        tmp = tempfile.mkdtemp(prefix="pbx_test.")
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        path = os.path.join(tmp, "project.pbxproj")
        with open(path, "w", encoding="utf-8") as f:
            f.write(pbx)
        return path

    def test_profile_check_passes_with_the_real_project(self):
        code, out = bash('PBX="%s"; profile_ats_ok; echo "rc=$?"' % self.PBX)
        self.assertIn("rc=0", out)

    def test_profile_check_fails_when_profile_loses_the_exception(self):
        path = self._with_pbx("Runner/Info.plist")
        code, out = bash('PBX="%s"; profile_ats_ok; echo "rc=$? P=$PROFILE_PLIST D=$DEBUG_PLIST"' % path)
        self.assertIn("rc=1", out)
        self.assertIn("P=Runner/Info.plist D=Runner/Info-Debug.plist", out)

    def test_profile_mode_stops_with_an_explanation_when_the_check_fails(self):
        src = text()
        i = src.index('if [ "$RUN_MODE" = "profile" ]; then')
        block = src[i:src.index("fi\n", i)]
        self.assertIn("profile_ats_ok", block)
        self.assertIn("|| die", block)

    def test_check_mode_works_with_profile(self):
        import tempfile
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        if not os.path.exists(os.path.join(repo, "backend", ".env")):
            self.skipTest("нет backend/.env")
        helper = ResponseDelay("runTest")
        helper.addCleanup = self.addCleanup
        helper.skipTest = self.skipTest
        r, calls, _ = helper._run(["--check", "--profile"], extra_tools=True)
        out = r.stdout + r.stderr
        self.assertEqual(r.returncode, 0, out)
        self.assertIn("profile: конфигурация Profile берёт Runner/Info-Debug.plist", out)
        self.assertIn("проверки пройдены, ничего не запускалось", out)
        self.assertNotIn("RUN ", calls)
        self.assertNotIn("GO ", calls)
        self.assertNotIn("PBCOPY", calls)
        # без --profile строки про profile нет
        r2, _, _ = helper._run(["--check"], extra_tools=True)
        self.assertNotIn("profile: конфигурация", r2.stdout + r2.stderr)


class DemoFirstName(unittest.TestCase):
    """Необязательное имя для приветствия: DEMO_FIRST_NAME в demo_client.env → issuecode --first-name <имя>. Значение проверяется до
    сервера, передаётся одним аргументом без раскрытия оболочкой и нигде не печатается. Имена выдуманные."""

    NAME = "Алексей"

    def sandbox(self, env_lines):
        import tempfile
        root = tempfile.mkdtemp(prefix="first_name_test_")
        self.addCleanup(shutil.rmtree, root, True)
        os.makedirs(os.path.join(root, "repo", "backend"))
        tmp = os.path.join(root, "t")
        os.makedirs(tmp)
        fake = os.path.join(tmp, "issuecode")
        with open(fake, "w", encoding="utf-8") as f:
            f.write('#!/bin/bash\nprintf \'%s\\n\' "$@" > "$(dirname "$0")/args.txt"\n'
                    + 'echo "client_id:  %s"\nprintf %%s "ABCD-2345-WXYZ" >&3\n' % SYNTHETIC_CLIENT_ID)
        os.chmod(fake, 0o700)
        envfile = os.path.join(root, "demo_client.env")
        with open(envfile, "w", encoding="utf-8") as f:
            f.write("DEMO_CLIENT_ID=%s\n" % SYNTHETIC_CLIENT_ID)
            for line in env_lines:
                f.write(line + "\n")
        return root, tmp, envfile

    def run_snippet(self, root, tmp, envfile):
        snippet = 'load_demo_first_name "%s"; rc=$?; echo "load=$rc"; [ "$rc" = 0 ] || exit 0; issue_demo_code; echo "issue=$?"' % envfile
        return subprocess.run(
            ["bash", "-c", 'source "%s" || exit 99; T="%s"; REPO="%s/repo"; DEMO_CLIENT_ID="%s"; ROLE_LABEL="директор"; cd "%s"; %s'
             % (SCRIPT, tmp, root, SYNTHETIC_CLIENT_ID, root, snippet)],
            capture_output=True, text=True, timeout=30,
        )

    def args(self, tmp):
        with open(os.path.join(tmp, "args.txt"), encoding="utf-8") as f:
            return f.read().splitlines()

    def test_the_flag_is_passed_when_the_variable_is_set(self):
        root, tmp, envfile = self.sandbox(["DEMO_FIRST_NAME=" + self.NAME])
        r = self.run_snippet(root, tmp, envfile)
        self.assertIn("load=0", r.stdout)
        self.assertIn("issue=0", r.stdout)
        args = self.args(tmp)
        self.assertEqual(args[args.index("--first-name") + 1], self.NAME)
        self.assertEqual(args.count("--first-name"), 1)

    def test_the_flag_is_not_passed_without_the_variable(self):
        for lines in ([], ["# DEMO_FIRST_NAME=Имя"], ["DEMO_FIRST_NAME="], ["DEMO_FIRST_NAME=   "]):
            root, tmp, envfile = self.sandbox(lines)
            r = self.run_snippet(root, tmp, envfile)
            self.assertIn("load=0", r.stdout, lines)
            self.assertIn("issue=0", r.stdout, lines)
            self.assertNotIn("--first-name", self.args(tmp), lines)

    def test_the_name_is_one_argument_even_with_spaces_and_quotes(self):
        for raw, want in (("Анна   Мария", "Анна Мария"), ("\"О'Нил\"", "О'Нил"), ("'иван'", "Иван"), ("  алексей ", "Алексей")):
            root, tmp, envfile = self.sandbox(["DEMO_FIRST_NAME=" + raw])
            r = self.run_snippet(root, tmp, envfile)
            self.assertIn("issue=0", r.stdout, raw)
            args = self.args(tmp)
            self.assertEqual(args[args.index("--first-name") + 1], want, raw)
            self.assertEqual(len([a for a in args if a == "--first-name"]), 1)

    def test_the_value_never_appears_in_the_output_of_the_script_functions(self):
        root, tmp, envfile = self.sandbox(["DEMO_FIRST_NAME=" + self.NAME])
        r = self.run_snippet(root, tmp, envfile)
        self.assertNotIn(self.NAME, r.stdout + r.stderr)
        run_log = os.path.join(tmp, "run.log")
        if os.path.exists(run_log):
            with open(run_log, encoding="utf-8") as f:
                self.assertNotIn(self.NAME, f.read())

    def test_a_bad_name_stops_with_a_message_without_the_value(self):
        for bad in ("Иван1", "<Секретное>", "Иван; touch PWNED", "Иван$(touch PWNED)", "Иван`touch PWNED`", "Ив\u200bан", "я" * 41,
                    "Иван\"; touch PWNED; echo \"", "../../etc/passwd"):
            root, tmp, envfile = self.sandbox(["DEMO_FIRST_NAME=" + bad])
            r = self.run_snippet(root, tmp, envfile)
            self.assertIn("load=6", r.stdout, bad)
            self.assertNotIn("issue=0", r.stdout, bad)
            self.assertIn("DEMO_FIRST_NAME", r.stderr)
            self.assertNotIn(bad, r.stdout + r.stderr)
            self.assertNotIn("Секретное", r.stdout + r.stderr)
            self.assertFalse(os.path.exists(os.path.join(root, "PWNED")), "оболочка раскрыла значение: " + bad)
            self.assertFalse(os.path.exists(os.path.join(tmp, "args.txt")), "issuecode запускался с плохим именем")

    def test_the_check_runs_before_anything_is_started(self):
        src = text()
        main = src[src.index('if [ "${BASH_SOURCE[0]}" != "$0" ]; then return 0; fi'):]
        check = main.index("load_demo_first_name")
        # до каталога журналов, обработчиков выхода, сборки и сервера
        for later in ("mktemp -d", "trap cleanup EXIT", "go build", '"$T/server"', "docker info"):
            self.assertLess(check, main.index(later), later)
        self.assertIn("|| exit $?", main[check:check + 120])

    def test_check_mode_stops_with_code_6_on_a_bad_name_before_any_tool(self):
        import tempfile
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        if not os.path.exists(os.path.join(repo, "backend", ".env")):
            self.skipTest("нет backend/.env")
        helper = ResponseDelay("runTest")
        tmp = tempfile.mkdtemp(prefix="first_name_check_")
        self.addCleanup(shutil.rmtree, tmp, True)
        env, calls = helper._env(tmp, True)
        with open(env["DEMO_CLIENT_FILE"], "a", encoding="utf-8") as f:
            f.write("DEMO_FIRST_NAME=Секретное1\n")
        r = subprocess.run(["bash", SCRIPT, "--check"], capture_output=True, text=True, timeout=60, env=env, stdin=subprocess.DEVNULL)
        self.assertEqual(r.returncode, 6, r.stdout + r.stderr)
        self.assertNotIn("Секретное", r.stdout + r.stderr)
        recorded = open(calls, encoding="utf-8").read() if os.path.exists(calls) else ""
        for tool in ("GO ", "DOCKER", "FLUTTER", "RUN ", "PBCOPY", "LSOF"):
            self.assertNotIn(tool, recorded, tool)

    def test_check_mode_with_a_good_name_passes_and_prints_no_name(self):
        import tempfile
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        if not os.path.exists(os.path.join(repo, "backend", ".env")):
            self.skipTest("нет backend/.env")
        helper = ResponseDelay("runTest")
        tmp = tempfile.mkdtemp(prefix="first_name_check_")
        self.addCleanup(shutil.rmtree, tmp, True)
        env, calls = helper._env(tmp, True)
        with open(env["DEMO_CLIENT_FILE"], "a", encoding="utf-8") as f:
            f.write("DEMO_FIRST_NAME=" + self.NAME + "\n")
        r = subprocess.run(["bash", SCRIPT, "--check"], capture_output=True, text=True, timeout=60, env=env, stdin=subprocess.DEVNULL)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertNotIn(self.NAME, r.stdout + r.stderr)

    def test_logs_are_scanned_for_the_name_without_showing_it(self):
        src = text()
        self.assertIn('grep -qF -- "$DEMO_FIRST_NAME" "$f"', src)
        i = src.index('grep -qF -- "$DEMO_FIRST_NAME"')
        near = src[i:i + 300]
        self.assertIn("значение не показывается", near)
        self.assertNotRegex(near, r"log [^\n]*\$DEMO_FIRST_NAME")

    def test_the_name_is_never_logged_printed_or_expanded_in_the_script_text(self):
        # переменная DEMO_FIRST_NAME и массив NAME_ARGS встречаются только там, где это задумано
        code = "\n".join(code_lines(text()))
        for m in re.finditer(r"[^\n]*\$\{?DEMO_FIRST_NAME[^\n]*", code):
            line = m.group(0)
            self.assertNotRegex(line, r"\b(echo|printf|log|tee)\b[^|]*\$\{?DEMO_FIRST_NAME", line)
        self.assertNotRegex(code, r"set -[a-z]*x")


if __name__ == "__main__":
    unittest.main()
