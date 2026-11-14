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


def text():
    with open(SCRIPT, encoding="utf-8") as f:
        return f.read()


def code_lines(src):
    """Строки без комментариев (целиком закомментированных)."""
    return [l for l in src.splitlines() if not l.strip().startswith("#")]


def bash(snippet):
    """Подключает скрипт и выполняет snippet; -> (код, stdout)."""
    r = subprocess.run(
        ["bash", "-c", 'source "%s" || exit 99; %s' % (SCRIPT, snippet)],
        capture_output=True, text=True, timeout=30,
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
        # единственные места, где встречается значение кода
        allowed = {
            'ISSUED_CODE=""; CLIENT_ID=""',
            'ISSUED_CODE=""; CLIENT_ID=""',
            'ISSUED_CODE="$(backend_cmd "$T/issuecode" --name "$CLIENT_NAME" --label "$ROLE_LABEL" --no-print-code --code-fd 3 3>&1 >"$T/issue.out" 2>"$T/issue.err")" || {',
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


class Server(unittest.TestCase):
    def test_listens_on_all_interfaces_on_the_port_of_run_all_only_for_the_run(self):
        src = text()
        self.assertIn("LISTEN_HOST=0.0.0.0", src)
        port = re.search(r"^PORT=(\d+)", src, re.M).group(1)
        with open(RUN_ALL, encoding="utf-8") as f:
            self.assertIn('BASE="http://127.0.0.1:%s"' % port, f.read())
        self.assertIn('PORT="$PORT"', src)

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
            self.assertIn('API_BASE_URL=http://$LAN_IP:$PORT', m.group(0))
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
        self.assertIn('flutter run -d "$PHONE_ID" --debug "--dart-define=API_BASE_URL=$APP_URL"', src)
        self.assertNotRegex("\n".join(code_lines(src)), r"--release|--profile|build ipa|build ios")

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
            ["bash", "-c", 'source "%s" || exit 99; T="%s"; REPO="%s/repo"; CLIENT_NAME="Демо"; ROLE_LABEL="директор"; %s' % (SCRIPT, tmp, root, snippet)],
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
                'echo "client_id:  11111111-2222-3333-4444-555555555555"\n'
                'printf %s "' + self.SECRET_CODE + '" >&3\n')
        root, tmp = self.sandbox(body)
        r, log = self.run_snippet(root, tmp, 'issue_demo_code; echo "rc=$? id=$CLIENT_ID len=${#ISSUED_CODE}"')
        self.assertIn("rc=0 id=11111111-2222-3333-4444-555555555555 len=%d" % len(self.SECRET_CODE), r.stdout)
        self.assertNotIn(self.SECRET_CODE, r.stdout + r.stderr + log)
        self.assertFalse(os.path.exists(os.path.join(tmp, "issue.out")))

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

    def test_active_demo_tokens_counts_only_active_rows_of_the_demo_client(self):
        sample = ("1 ООО «Тёплый Дом» (демо) директор 2026-11-01 активен\n"
                  "2 ООО «Тёплый Дом» (демо) директор 2026-11-01 отозван\n"
                  "3 ООО «Тёплый Дом» (демо) бухгалтер 2026-11-02 активен\n"
                  "4 Другой клиент директор 2026-11-02 активен\n")
        code, out = bash("printf '%%s' '%s' | active_demo_tokens" % sample)
        self.assertEqual(out.strip(), "2")
        self.assertEqual(bash("printf '' | active_demo_tokens")[1].strip(), "0")

    def test_pid_alive_and_stop_server_without_a_server(self):
        code, _ = bash("pid_alive 999999")
        self.assertNotEqual(code, 0)
        code, _ = bash("pid_alive $$")
        self.assertEqual(code, 0)
        # свободный порт, сервер не запускали: остановка ничего не делает и возвращает успех
        code, out = bash("PORT=59871; SERVER_PID=''; stop_server; echo rc=$?")
        self.assertIn("rc=0", out)


if __name__ == "__main__":
    unittest.main()
