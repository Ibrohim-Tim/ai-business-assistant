# -*- coding: utf-8 -*-
"""Проверки preflight_env.py: база только локальная (Docker-база проекта), id демо-клиента задан явно, пароль нигде не печатается.

Все пароли, пользователи и хосты ниже выдуманные. Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import io
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import preflight_env as pe  # noqa: E402

PW = "SYNTH-pw-93ab"
USER = "synth_user"


def kv(host="127.0.0.1", port="5432", db="assistant", extra=""):
    parts = []
    if host is not None:
        parts.append("host=%s" % host)
    parts.append("user=%s password=%s" % (USER, PW))
    if db is not None:
        parts.append("dbname=%s" % db)
    if port is not None:
        parts.append("port=%s" % port)
    parts.append("sslmode=disable")
    if extra:
        parts.append(extra)
    return " ".join(parts)


class LocalDatabaseAccepted(unittest.TestCase):
    def ok(self, value):
        code, msg = pe.evaluate(value)
        self.assertEqual(code, pe.EXIT_OK, "%r -> %s" % (value, msg))
        self.assertNotIn(PW, msg)
        self.assertNotIn(USER, msg)

    def test_keyword_value_form_of_the_project(self):
        self.ok(kv())  # как в .env.example
        self.ok(kv(host="localhost"))
        self.ok(kv(host="::1"))
        self.ok(kv(host="0:0:0:0:0:0:0:1"))

    def test_host_case_is_ignored(self):
        self.ok(kv(host="LOCALHOST"))
        self.ok(kv(host="LocalHost"))

    def test_any_order_quotes_and_spaces_around_equals(self):
        self.ok("dbname=assistant port=5432 host=localhost user=%s password=%s" % (USER, PW))
        self.ok("host='localhost' port='5432' dbname='assistant' user=%s password='%s with space'" % (USER, PW))
        self.ok("host = localhost port = 5432 dbname = assistant password = %s" % PW)
        self.ok("   host=localhost\tport=5432\n dbname=assistant  ")

    def test_password_with_at_sign_and_other_signs(self):
        self.ok("host=localhost port=5432 dbname=assistant user=%s password=SYNTH@pw=93:ab/c" % USER)
        self.ok("host=localhost port=5432 dbname=assistant user=u password='SYNTH pw @ \\' 93'")

    def test_url_form(self):
        self.ok("postgres://%s:%s@127.0.0.1:5432/assistant?sslmode=disable" % (USER, PW))
        self.ok("postgresql://%s:%s@localhost:5432/assistant" % (USER, PW))
        self.ok("postgres://%s:%s@[::1]:5432/assistant" % (USER, PW))
        self.ok("postgres://%s:%s@LocalHost:5432/assistant" % (USER, PW))

    def test_url_with_at_sign_in_password(self):
        self.ok("postgres://%s:SYNTH%%40pw@localhost:5432/assistant" % USER)   # закодированный @
        self.ok("postgres://%s:SYNTH@pw@localhost:5432/assistant" % USER)      # незакодированный: пользователь — до последнего @

    def test_query_parameters_that_keep_the_target_are_fine(self):
        self.ok("postgres://%s:%s@localhost:5432/assistant?sslmode=disable&connect_timeout=5" % (USER, PW))
        # параметр host в запросе перекрывает адрес (как в libpq): здесь он ведёт на локальный хост
        self.ok("postgres://%s:%s@remote.example.test:5432/assistant?host=localhost" % (USER, PW))


class WrongDatabaseRefused(unittest.TestCase):
    def refused(self, value, expect_in_message=()):
        code, msg = pe.evaluate(value)
        self.assertEqual(code, pe.EXIT_WRONG_DB, "%r -> %s" % (value, msg))
        for secret in (PW, USER, "SYNTH@pw", "pa@ss"):
            self.assertNotIn(secret, msg)
        for part in expect_in_message:
            self.assertIn(part, msg)
        return msg

    def test_remote_hosts(self):
        for host in ("db.example.test", "10.0.0.5", "192.168.1.20", "8.8.8.8", "0.0.0.0", "127.0.0.2", "127.1", "::2", "::ffff:127.0.0.1"):
            self.refused(kv(host=host), ["хост не локальный"])

    def test_decoy_domains_are_not_local(self):
        for host in ("localhost.example.com", "localhost.example.test", "127.0.0.1.nip.io", "xlocalhost", "localhost.", "mylocalhost", "local-host", "localhost.localdomain", "127.0.0.1.example.test"):
            self.refused(kv(host=host), ["хост не локальный"])

    def test_host_missing_or_empty(self):
        self.refused(kv(host=None), ["host не указан явно"])
        self.refused(kv(host="''"), ["host не указан явно"])

    def test_wrong_or_missing_port(self):
        for port in ("5433", "15432", "0", "05432", "5432x", "54321"):
            self.refused(kv(port=port), ["порт не 5432"])
        self.refused(kv(port=None), ["port не указан явно"])

    def test_wrong_or_missing_database(self):
        for db in ("assistant_test", "postgres", "Assistant", "ASSISTANT", "assistant2", "assistant "):
            self.refused(kv(db="'%s'" % db), ["база не assistant"])
        self.refused(kv(db=None), ["имя базы (dbname) не указано явно"])

    def test_database_keyword_alias_is_checked_too(self):
        self.refused("host=localhost port=5432 database=assistant_test user=u password=%s" % PW, ["база не assistant"])
        self.refused("host=localhost port=5432 dbname=assistant database=other user=u password=%s" % PW, ["по-разному"])

    def test_host_not_at_the_start_of_the_string(self):
        self.refused("user=%s password=%s host=db.example.test port=5432 dbname=assistant" % (USER, PW), ["хост не локальный"])
        # «localhost» в другом поле (пользователь, пароль, имя базы) локальным хостом не делает
        self.refused("user=localhost password=localhost dbname=assistant port=5432 host=db.example.test", ["хост не локальный"])
        self.refused("host=db.example.test port=5432 user=%s password=127.0.0.1 dbname=assistant options=localhost" % USER, ["хост не локальный"])

    def test_later_host_wins(self):
        self.refused("host=localhost port=5432 dbname=assistant host=db.example.test password=%s" % PW, ["хост не локальный"])

    def test_url_with_remote_host_and_at_sign_in_password(self):
        msg = self.refused("postgres://%s:pa@ss@db.example.test:5432/assistant" % USER, ["host=db.example.test"])
        self.assertNotIn("ss@", msg)

    def test_url_userinfo_that_looks_like_a_local_host(self):
        self.refused("postgres://localhost:5432@db.example.test:5432/assistant", ["host=db.example.test"])
        self.refused("postgres://127.0.0.1@db.example.test/assistant", ["host=db.example.test"])

    def test_url_query_cannot_redirect_the_connection(self):
        self.refused("postgres://%s:%s@localhost:5432/assistant?host=db.example.test" % (USER, PW), ["хост не локальный"])
        self.refused("postgres://%s:%s@localhost:5432/assistant?hostaddr=203.0.113.9" % (USER, PW), ["hostaddr"])
        self.refused("postgres://%s:%s@localhost:5432/assistant?port=6543" % (USER, PW), ["порт не 5432"])
        self.refused("postgres://%s:%s@localhost:5432/assistant?dbname=other" % (USER, PW), ["база не assistant"])
        self.refused("postgres://%s:%s@localhost:5432/assistant?service=remote" % (USER, PW), ["service"])

    def test_hostaddr_and_service_in_keyword_form(self):
        self.refused(kv(host="localhost", extra="hostaddr=203.0.113.9"), ["hostaddr"])
        self.refused(kv(host="localhost", extra="service=remote"), ["service"])

    def test_several_hosts_or_ports(self):
        self.refused(kv(host="localhost,db.example.test", port="5432,5432"), ["через запятую"])
        self.refused(kv(host="localhost", port="5432,5433"), ["через запятую"])
        # адрес со списком хостов не разбирается вовсе (код 4), в любом случае это отказ и пароль не показывается
        code, msg = pe.evaluate("postgres://%s:%s@localhost:5432,db.example.test:5432/assistant" % (USER, PW))
        self.assertIn(code, (pe.EXIT_WRONG_DB, pe.EXIT_BAD_VALUE))
        self.assertNotIn(PW, msg)

    def test_url_without_database_or_host(self):
        self.refused("postgres://%s:%s@localhost:5432" % (USER, PW), ["имя базы"])
        self.refused("postgres://%s:%s@:5432/assistant" % (USER, PW), ["host не указан явно"])

    def test_message_names_the_expected_target(self):
        msg = self.refused(kv(host="db.example.test"))
        self.assertIn("localhost, 127.0.0.1 или ::1", msg)
        self.assertIn("5432", msg)
        self.assertIn("assistant", msg)
        self.assertIn("host=db.example.test", msg)

    def test_unsafe_looking_fields_are_not_shown(self):
        msg = self.refused("host='db.example.test; rm -rf' port=5432 dbname=assistant")
        self.assertIn("host=(не показан)", msg)


class EmptyOrBrokenValue(unittest.TestCase):
    def bad(self, value):
        code, msg = pe.evaluate(value)
        self.assertEqual(code, pe.EXIT_BAD_VALUE, "%r -> %s" % (value, msg))
        self.assertNotIn(PW, msg)
        return msg

    def test_empty_and_blank(self):
        for v in (None, "", " ", "\t\n  "):
            self.assertIn("не задан или пуст", self.bad(v))

    def test_not_a_connection_string(self):
        for v in ("not a dsn", "host", "=value", "host=localhost port", "'unterminated", "host='localhost", "postgres://[::1", "postgres://localhost:notaport/assistant", "POSTGRES://%s:%s@localhost:5432/assistant" % (USER, PW)):
            msg = self.bad(v)
            self.assertIn("не показывается", msg)

    def test_message_never_contains_any_part_of_the_value(self):
        value = "host=localhost password=%s broken" % PW
        msg = self.bad(value)
        self.assertNotIn("localhost", msg)
        self.assertNotIn("broken", msg)


class WhereTheValueComesFrom(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="preflight_test_")
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.env_file = os.path.join(self.dir, ".env")

    def write(self, text):
        with open(self.env_file, "w", encoding="utf-8") as f:
            f.write(text)

    GOOD = "host=localhost user=%s password=%s dbname=assistant port=5432" % (USER, PW)
    BAD = "host=db.example.test user=%s password=%s dbname=assistant port=5432" % (USER, PW)

    def test_value_from_the_file(self):
        self.write("OTHER=1\nDATABASE_URL=%s\n" % self.GOOD)
        self.assertEqual(pe.check_database({}, self.env_file)[0], pe.EXIT_OK)
        self.write("DATABASE_URL=%s\n" % self.BAD)
        self.assertEqual(pe.check_database({}, self.env_file)[0], pe.EXIT_WRONG_DB)

    def test_environment_wins_over_the_file_even_when_empty(self):
        self.write("DATABASE_URL=%s\n" % self.GOOD)
        self.assertEqual(pe.check_database({"DATABASE_URL": self.BAD}, self.env_file)[0], pe.EXIT_WRONG_DB)
        self.assertEqual(pe.check_database({"DATABASE_URL": ""}, self.env_file)[0], pe.EXIT_BAD_VALUE)
        self.write("DATABASE_URL=%s\n" % self.BAD)
        self.assertEqual(pe.check_database({"DATABASE_URL": self.GOOD}, self.env_file)[0], pe.EXIT_OK)

    def test_missing_key_and_missing_file(self):
        self.write("OTHER=1\n")
        self.assertEqual(pe.check_database({}, self.env_file)[0], pe.EXIT_BAD_VALUE)
        self.assertEqual(pe.check_database({}, os.path.join(self.dir, "нет.env"))[0], pe.EXIT_BAD_VALUE)
        self.assertEqual(pe.check_database({}, None)[0], pe.EXIT_BAD_VALUE)

    def test_empty_value_in_file(self):
        self.write("DATABASE_URL=\n")
        self.assertEqual(pe.check_database({}, self.env_file)[0], pe.EXIT_BAD_VALUE)
        self.write("DATABASE_URL=''\n")
        self.assertEqual(pe.check_database({}, self.env_file)[0], pe.EXIT_BAD_VALUE)

    def test_file_syntax_quotes_export_comments_and_last_wins(self):
        self.write("# DATABASE_URL=%s\nexport DATABASE_URL='%s'\n" % (self.BAD, self.GOOD))
        self.assertEqual(pe.check_database({}, self.env_file)[0], pe.EXIT_OK)
        self.write('DATABASE_URL="%s"\n' % self.GOOD)
        self.assertEqual(pe.check_database({}, self.env_file)[0], pe.EXIT_OK)
        self.write("DATABASE_URL=%s\nDATABASE_URL=%s\n" % (self.GOOD, self.BAD))
        self.assertEqual(pe.check_database({}, self.env_file)[0], pe.EXIT_WRONG_DB)
        self.write("DATABASE_URL=%s # комментарий\n" % self.GOOD)
        self.assertEqual(pe.check_database({}, self.env_file)[0], pe.EXIT_OK)
        # похожий ключ — не тот же ключ
        self.write("TEST_DATABASE_URL=%s\nXDATABASE_URL=%s\n" % (self.GOOD, self.GOOD))
        self.assertEqual(pe.check_database({}, self.env_file)[0], pe.EXIT_BAD_VALUE)

    def test_main_prints_nothing_secret_and_returns_the_code(self):
        self.write("DATABASE_URL=%s\n" % self.BAD)
        out, err = io.StringIO(), io.StringIO()
        code = pe.main(["db", self.env_file], environ={}, out=out, err=err)
        self.assertEqual(code, pe.EXIT_WRONG_DB)
        self.assertEqual(out.getvalue(), "")
        self.assertIn("ОСТАНОВКА", err.getvalue())
        self.assertNotIn(PW, err.getvalue() + out.getvalue())
        self.write("DATABASE_URL=%s\n" % self.GOOD)
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(pe.main(["db", self.env_file], environ={}, out=out, err=err), pe.EXIT_OK)
        self.assertIn("база локальная: host=localhost, port=5432, dbname=assistant", out.getvalue())
        self.assertEqual(err.getvalue(), "")
        self.assertNotIn(PW, out.getvalue())

    def test_main_usage(self):
        for argv in ([], ["db", "a", "b"], ["demo-id"], ["nope"]):
            self.assertEqual(pe.main(argv, environ={}, out=io.StringIO(), err=io.StringIO()), pe.EXIT_USAGE, argv)


class DemoClientId(unittest.TestCase):
    ID = "3f2b8c1e-5a4d-4e7f-9b60-1d2c3e4f5a6b"

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="preflight_test_")
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.path = os.path.join(self.dir, "demo_client.env")

    def write(self, text):
        with open(self.path, "w", encoding="utf-8") as f:
            f.write(text)

    def test_valid_id_is_returned_lowercase(self):
        self.write("# комментарий\nDEMO_CLIENT_ID=%s\n" % self.ID.upper())
        self.assertEqual(pe.read_demo_id(self.path), (pe.EXIT_OK, self.ID))
        self.write("DEMO_CLIENT_ID='%s'\n" % self.ID)
        self.assertEqual(pe.read_demo_id(self.path), (pe.EXIT_OK, self.ID))

    def test_no_file_no_default_no_guess(self):
        code, msg = pe.read_demo_id(os.path.join(self.dir, "нет"))
        self.assertEqual(code, pe.EXIT_BAD_DEMO_ID)
        self.assertIn("нет файла с id демо-клиента", msg)
        self.assertIn("demo_client.env.example", msg)
        self.assertIn("не выбирается", msg)

    def test_missing_empty_and_malformed(self):
        cases = {
            "": "в файле нет DEMO_CLIENT_ID",
            "DEMO_CLIENT_ID=\n": "в файле нет DEMO_CLIENT_ID",
            "OTHER=%s\n" % self.ID: "в файле нет DEMO_CLIENT_ID",
            "DEMO_CLIENT_ID=demo\n": "должен быть UUID",
            "DEMO_CLIENT_ID=ООО «Тёплый Дом» (демо)\n": "должен быть UUID",
            "DEMO_CLIENT_ID=%s0\n" % self.ID: "должен быть UUID",
            "DEMO_CLIENT_ID=%s\n" % self.ID.replace("-", ""): "должен быть UUID",
            "DEMO_CLIENT_ID={%s}\n" % self.ID: "должен быть UUID",
            "DEMO_CLIENT_ID=%s,%s\n" % (self.ID, self.ID): "должен быть UUID",
            "DEMO_CLIENT_ID=00000000-0000-0000-0000-000000000000\n": "шаблоном из нулей",
        }
        for text, want in cases.items():
            self.write(text)
            code, msg = pe.read_demo_id(self.path)
            self.assertEqual(code, pe.EXIT_BAD_DEMO_ID, text)
            self.assertIn(want, msg, text)

    def test_the_example_file_is_a_template_that_is_refused(self):
        example = os.path.join(HERE, "..", "demo_client.env.example")
        self.assertTrue(os.path.isfile(example))
        self.assertEqual(pe.read_demo_id(example)[0], pe.EXIT_BAD_DEMO_ID)

    def test_main_prints_only_the_id(self):
        self.write("DEMO_CLIENT_ID=%s\n" % self.ID)
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(pe.main(["demo-id", self.path], out=out, err=err), pe.EXIT_OK)
        self.assertEqual(out.getvalue(), self.ID + "\n")
        self.assertEqual(err.getvalue(), "")


class ScriptsStopBeforeAnythingElse(unittest.TestCase):
    """Скрипты целиком в песочнице: поддельные docker, go, flutter и pbcopy пишут в журнал любой свой вызов. При неверной базе или
    без id демо-клиента ни один из них вызван быть не должен, а код возврата 3, 4 или 5."""

    def sandbox(self):
        root = tempfile.mkdtemp(prefix="preflight_sandbox_")
        self.addCleanup(shutil.rmtree, root, True)
        repo = os.path.join(root, "repo")
        tools = os.path.join(repo, "app", "integration_test", "tools")
        os.makedirs(tools)
        os.makedirs(os.path.join(repo, "backend"))
        os.makedirs(os.path.join(repo, "app", "ios", "Runner.xcodeproj"))
        with open(os.path.join(repo, "app", "ios", "Runner.xcodeproj", "project.pbxproj"), "w", encoding="utf-8") as f:
            f.write("PRODUCT_BUNDLE_IDENTIFIER = com.example.synthetic;\n")
        for name in ("run_all.sh", "run_on_phone.sh"):
            shutil.copy(os.path.join(HERE, "..", name), os.path.join(repo, "app", "integration_test", name))
        shutil.copy(os.path.join(HERE, "preflight_env.py"), tools)
        for extra in ("delay_proxy.py", "run_timeout.py"):
            if os.path.exists(os.path.join(HERE, extra)):
                shutil.copy(os.path.join(HERE, extra), tools)
        with open(os.path.join(repo, "app", "pubspec.yaml"), "w", encoding="utf-8") as f:
            f.write("name: synthetic\n")
        calls = os.path.join(root, "calls.log")
        bin_dir = os.path.join(root, "bin")
        os.makedirs(bin_dir)
        for name in ("docker", "go", "flutter", "pbcopy", "pbpaste", "xcrun", "lsof", "git", "curl", "security", "idevice_id"):
            path = os.path.join(bin_dir, name)
            with open(path, "w", encoding="utf-8") as f:
                f.write('#!/bin/bash\necho "%s $*" >> "%s"\nexit 0\n' % (name, calls))
            os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        os.symlink(sys.executable, os.path.join(bin_dir, "python3"))
        return repo, bin_dir, calls

    def run_script(self, name, repo, bin_dir, env_extra, args=()):
        env = {"PATH": bin_dir + ":/usr/bin:/bin", "HOME": repo, "TMPDIR": repo}
        env.update(env_extra)
        return subprocess.run(
            ["bash", os.path.join(repo, "app", "integration_test", name)] + list(args),
            capture_output=True, text=True, timeout=60, env=env, cwd=repo, stdin=subprocess.DEVNULL,
        )

    def calls(self, path):
        return open(path, encoding="utf-8").read() if os.path.exists(path) else ""

    def assert_clean_stop(self, r, calls_path, code):
        shown = r.stdout + r.stderr
        self.assertEqual(r.returncode, code, shown)
        self.assertEqual(self.calls(calls_path), "", "до остановки что-то вызвано: " + self.calls(calls_path))
        self.assertNotIn("Завершение", shown)
        self.assertNotIn(PW, shown)
        self.assertNotIn(USER, shown)
        self.assertIn("ОСТАНОВКА", shown)

    BAD = "host=db.example.test user=%s password=%s dbname=assistant port=5432" % (USER, PW)

    def test_run_all_stops_on_a_remote_database(self):
        repo, bin_dir, calls = self.sandbox()
        r = self.run_script("run_all.sh", repo, bin_dir, {"DATABASE_URL": self.BAD})
        self.assert_clean_stop(r, calls, pe.EXIT_WRONG_DB)
        self.assertIn("host=db.example.test", r.stdout + r.stderr)

    def test_run_all_stops_on_an_empty_database_url(self):
        repo, bin_dir, calls = self.sandbox()
        r = self.run_script("run_all.sh", repo, bin_dir, {"DATABASE_URL": ""})
        self.assert_clean_stop(r, calls, pe.EXIT_BAD_VALUE)

    def test_run_all_stops_without_a_demo_client_id(self):
        repo, bin_dir, calls = self.sandbox()
        good = "host=localhost user=%s password=%s dbname=assistant port=5432" % (USER, PW)
        r = self.run_script("run_all.sh", repo, bin_dir, {"DATABASE_URL": good})
        self.assert_clean_stop(r, calls, pe.EXIT_BAD_DEMO_ID)
        # шаблон из нулей — тоже отказ (скрипт ни в коем случае не должен пойти дальше с таким id)
        shutil.copy(os.path.join(HERE, "..", "demo_client.env.example"), os.path.join(repo, "app", "integration_test", "demo_client.env"))
        r = self.run_script("run_all.sh", repo, bin_dir, {"DATABASE_URL": good})
        self.assert_clean_stop(r, calls, pe.EXIT_BAD_DEMO_ID)

    def test_run_on_phone_stops_on_a_remote_database_before_docker(self):
        repo, bin_dir, calls = self.sandbox()
        with open(os.path.join(repo, "backend", ".env"), "w", encoding="utf-8") as f:
            f.write("DATABASE_URL=%s\n" % self.BAD)
        r = self.run_script("run_on_phone.sh", repo, bin_dir, {}, args=["--check"])
        shown = r.stdout + r.stderr
        self.assertEqual(r.returncode, pe.EXIT_WRONG_DB, shown)
        self.assertNotIn(PW, shown)
        self.assertNotIn(USER, shown)
        self.assertIn("ОСТАНОВКА", shown)
        # ни flutter, ни Docker, ни сборка сервера, ни буфер обмена, ни запуск на телефон до остановки не вызывались; обработчик выхода
        # (проверки Docker и портов при завершении) ещё не установлен
        self.assertEqual(self.calls(calls), "")
        self.assertFalse([n for n in os.listdir(repo) if n.startswith("run_on_phone.")], "до остановки создан каталог журналов")

    def test_loader_preview_does_not_touch_the_database_checks(self):
        repo, bin_dir, calls = self.sandbox()
        with open(os.path.join(repo, "backend", ".env"), "w", encoding="utf-8") as f:
            f.write("DATABASE_URL=%s\n" % self.BAD)
        r = self.run_script("run_on_phone.sh", repo, bin_dir, {}, args=["--loader-preview", "--check"])
        shown = r.stdout + r.stderr
        self.assertNotIn("DATABASE_URL", shown)
        self.assertNotIn(r.returncode, (pe.EXIT_WRONG_DB, pe.EXIT_BAD_VALUE, pe.EXIT_BAD_DEMO_ID), shown)

    def test_run_on_phone_stops_on_an_empty_value_and_on_a_missing_id(self):
        repo, bin_dir, calls = self.sandbox()
        with open(os.path.join(repo, "backend", ".env"), "w", encoding="utf-8") as f:
            f.write("DATABASE_URL=\n")
        r = self.run_script("run_on_phone.sh", repo, bin_dir, {}, args=["--check"])
        self.assertEqual(r.returncode, pe.EXIT_BAD_VALUE, r.stdout + r.stderr)
        with open(os.path.join(repo, "backend", ".env"), "w", encoding="utf-8") as f:
            f.write("DATABASE_URL=host=127.0.0.1 user=%s password=%s dbname=assistant port=5432\n" % (USER, PW))
        r = self.run_script("run_on_phone.sh", repo, bin_dir, {}, args=["--check"])
        self.assertEqual(r.returncode, pe.EXIT_BAD_DEMO_ID, r.stdout + r.stderr)
        self.assertNotIn(PW, r.stdout + r.stderr)
        self.assertEqual(self.calls(calls), "")


def script_code(name):
    path = os.path.join(HERE, "..", name)
    with open(path, encoding="utf-8") as f:
        return "\n".join(l for l in f.read().splitlines() if not l.strip().startswith("#"))


class ScriptSource(unittest.TestCase):
    """Текст скриптов: клиент только по явному id из одного файла, проверка базы раньше всего остального."""

    def test_issuecode_gets_the_explicit_id_and_never_a_name(self):
        for name in ("run_all.sh", "run_on_phone.sh"):
            code = script_code(name)
            calls = [l for l in code.splitlines() if '$T/issuecode"' in l and "go build" not in l]
            self.assertTrue(calls, name)
            for l in calls:
                self.assertRegex(l, r'--client "\$(DEMO|INCOME|SALES)_CLIENT_ID"', name)
                self.assertNotIn("--name", l, name)
            self.assertNotIn("CLIENT_NAME", code, name)
            self.assertNotIn("--name", code, name)

    def test_the_id_comes_from_one_file_and_is_not_written_in_the_scripts(self):
        for name in ("run_all.sh", "run_on_phone.sh"):
            code = script_code(name)
            self.assertEqual(code.count('DEMO_CLIENT_FILE="${DEMO_CLIENT_FILE:-$HERE/demo_client.env}"'), 1, name)
            self.assertEqual(code.count('preflight_env.py" demo-id'), 1, name)
            # значение id в тексте скриптов не встречается
            self.assertNotRegex(code, r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", name)

    def test_tokens_commands_are_limited_to_the_demo_client(self):
        for name in ("run_all.sh", "run_on_phone.sh"):
            for l in script_code(name).splitlines():
                if ('$T/tokens" list' in l or '$T/tokens" codes' in l):
                    self.assertRegex(l, r'--client "\$(DEMO|INCOME|SALES)_CLIENT_ID"', "%s: %s" % (name, l))

    def test_the_database_check_is_the_first_thing_that_runs(self):
        run_all = script_code("run_all.sh")
        check = run_all.index('preflight_env.py" db')
        for later in ("\npreflight_pub\n", "mktemp", "docker ", "trap cleanup", "go build", "lsof ", "xcrun ", "git log"):
            self.assertLess(check, run_all.index(later), "run_all.sh: проверка базы должна идти раньше %r" % later)
        phone = script_code("run_on_phone.sh")
        check = phone.index('preflight_env.py" db')
        # определения функций выше проверки допустимы, исполняемых команд выше нет: смотрим первое обращение после определений
        main_part = phone[phone.index("valid_delay \"$RESPONSE_DELAY_MS\""):]
        check = main_part.index('preflight_env.py" db')
        for later in ("trap cleanup", "mktemp", "preflight_pub\n", "docker info", "go build", "flutter devices", "pbcopy"):
            self.assertLess(check, main_part.index(later), "run_on_phone.sh: проверка базы должна идти раньше %r" % later)

    def test_scripts_never_print_the_connection_string(self):
        for name in ("run_all.sh", "run_on_phone.sh"):
            code = script_code(name)
            self.assertNotRegex(code, r"(echo|printf|log|tee|cat)[^\n|]*DATABASE_URL", name)

    def test_local_demo_file_is_ignored_by_git_and_the_template_is_not(self):
        repo = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
        with open(os.path.join(repo, ".gitignore"), encoding="utf-8") as f:
            ignored = [l.strip() for l in f]
        self.assertIn("app/integration_test/demo_client.env", ignored)
        self.assertNotIn("app/integration_test/demo_client.env.example", ignored)
        self.assertTrue(os.path.isfile(os.path.join(HERE, "..", "demo_client.env.example")))


if __name__ == "__main__":
    unittest.main()
