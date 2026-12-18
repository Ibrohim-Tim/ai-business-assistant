# -*- coding: utf-8 -*-
"""Проверки preflight_env.py pilot|pilot-client-id|pilot-dsn|pilot-password (режим --pilot у run_on_phone.sh).

Файл настроек пилота и значения в тестах выдуманные. Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import io
import os
import shutil
import subprocess
import tempfile
import unittest

import preflight_env as pe

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "preflight_env.py")

CLIENT = "3f2b8c1e-5a4d-4e7f-9b60-1d2c3e4f5a6b"
PASSWORD = "pilot-pw-XYZ-9981"
GOOD_URL = "postgres://u:%s@localhost:5432/assistant_pilot?sslmode=disable" % PASSWORD
GOOD_KV = "host=127.0.0.1 port=5432 user=u password=%s dbname=assistant_pilot sslmode=disable" % PASSWORD


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="pilot-test-")
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def env_file(self, text, mode=0o600):
        path = os.path.join(self.tmp, "pilot.env")
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
        os.chmod(path, mode)
        return path

    def good(self, url=GOOD_URL, client=CLIENT):
        return self.env_file("PILOT_DATABASE_URL='%s'\nPILOT_CLIENT_ID=%s\n" % (url, client))

    def cli(self, *args, env=None):
        e = dict(os.environ)
        e.pop("DATABASE_URL", None)
        e.update(env or {})
        return subprocess.run(["python3", SCRIPT] + list(args), capture_output=True, text=True, env=e)


class Accepts(Base):
    def test_url_form(self):
        r = self.cli("pilot", self.good())
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("база пилота локальная (assistant_pilot)", r.stdout)

    def test_keyword_form(self):
        self.assertEqual(self.cli("pilot", self.good(GOOD_KV)).returncode, 0)

    def test_local_hosts(self):
        for host in ("localhost", "127.0.0.1", "[::1]", "LOCALHOST"):
            url = "postgres://u:%s@%s:5432/assistant_pilot" % (PASSWORD, host)
            self.assertEqual(self.cli("pilot", self.good(url)).returncode, 0, host)

    def test_export_prefix_and_double_quotes(self):
        path = self.env_file('export PILOT_DATABASE_URL="%s"\nexport PILOT_CLIENT_ID="%s"\n' % (GOOD_URL, CLIENT))
        self.assertEqual(self.cli("pilot", path).returncode, 0)

    def test_client_id_is_lowercased(self):
        r = self.cli("pilot-client-id", self.good(client=CLIENT.upper()))
        self.assertEqual(r.stdout.strip(), CLIENT)

    def test_the_demo_database_variable_of_the_environment_is_ignored(self):
        r = self.cli("pilot", self.good(), env={"DATABASE_URL": "postgres://x:y@db.example.com:5432/other"})
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_other_keys_and_comments_are_fine(self):
        path = self.env_file("# комментарий\nPILOT_SHIFT_YEARS=2\nPILOT_DATABASE_URL='%s'\nPILOT_CLIENT_ID=%s # id\n" % (GOOD_URL, CLIENT))
        self.assertEqual(self.cli("pilot", path).returncode, 0)


class Refuses(Base):
    def refused(self, path, code, needle):
        r = self.cli("pilot", path)
        self.assertEqual(r.returncode, code, r.stdout + r.stderr)
        self.assertIn(needle, r.stderr)
        self.assertEqual(r.stdout, "")
        self.assertNotIn(PASSWORD, r.stdout + r.stderr)
        self.assertNotIn(CLIENT, r.stdout + r.stderr)
        return r

    def test_missing_file(self):
        self.refused(os.path.join(self.tmp, "нет.env"), pe.EXIT_BAD_VALUE, "нет файла настроек пилота")

    def test_wide_permissions(self):
        for mode in (0o644, 0o640, 0o604, 0o660, 0o666, 0o607):
            path = self.env_file("PILOT_DATABASE_URL='%s'\nPILOT_CLIENT_ID=%s\n" % (GOOD_URL, CLIENT), mode)
            self.refused(path, pe.EXIT_BAD_VALUE, "права файла настроек пилота шире 600")

    def test_mode_400_is_fine(self):
        path = self.env_file("PILOT_DATABASE_URL='%s'\nPILOT_CLIENT_ID=%s\n" % (GOOD_URL, CLIENT), 0o400)
        self.assertEqual(self.cli("pilot", path).returncode, 0)

    def test_no_database_key(self):
        self.refused(self.env_file("PILOT_CLIENT_ID=%s\n" % CLIENT), pe.EXIT_BAD_VALUE, "PILOT_DATABASE_URL не задан")

    def test_empty_database_value(self):
        self.refused(self.env_file("PILOT_DATABASE_URL=\nPILOT_CLIENT_ID=%s\n" % CLIENT), pe.EXIT_BAD_VALUE, "не задан или пуст")

    def test_wrong_databases(self):
        for db in ("assistant", "assistant_test", "assistant_pilot_x", "Assistant_Pilot", "postgres", ""):
            url = "postgres://u:%s@localhost:5432/%s" % (PASSWORD, db)
            self.refused(self.good(url), pe.EXIT_WRONG_DB, "assistant_pilot")

    def test_not_local_hosts(self):
        for host in ("db.example.com", "10.0.0.5", "localhost.example.com", "127.0.0.1.nip.io", "192.168.1.9"):
            url = "postgres://u:%s@%s:5432/assistant_pilot" % (PASSWORD, host)
            self.refused(self.good(url), pe.EXIT_WRONG_DB, "хост не локальный")

    def test_wrong_ports(self):
        for port in ("5433", "5431", "6543"):
            url = "postgres://u:%s@localhost:%s/assistant_pilot" % (PASSWORD, port)
            self.refused(self.good(url), pe.EXIT_WRONG_DB, "порт не 5432")

    def test_missing_port_or_host_is_not_defaulted(self):
        self.refused(self.good("postgres://u:%s@localhost/assistant_pilot" % PASSWORD), pe.EXIT_WRONG_DB, "port не указан явно")
        self.refused(self.good("dbname=assistant_pilot port=5432 password=%s" % PASSWORD), pe.EXIT_WRONG_DB, "host не указан явно")

    def test_hostaddr_and_service_are_refused(self):
        self.refused(self.good(GOOD_KV + " hostaddr=10.0.0.9"), pe.EXIT_WRONG_DB, "hostaddr")
        self.refused(self.good(GOOD_KV + " service=prod"), pe.EXIT_WRONG_DB, "service")

    def test_unparseable_value(self):
        self.refused(self.good("совсем не строка подключения %s" % PASSWORD), pe.EXIT_BAD_VALUE, "не удалось разобрать")

    def test_the_message_names_the_pilot_key_not_the_demo_one(self):
        r = self.refused(self.good("postgres://u:%s@localhost:5432/assistant" % PASSWORD), pe.EXIT_WRONG_DB, "PILOT_DATABASE_URL")
        self.assertNotIn("backend/.env", r.stderr)

    def test_client_id_missing(self):
        self.refused(self.env_file("PILOT_DATABASE_URL='%s'\n" % GOOD_URL), pe.EXIT_BAD_DEMO_ID, "нет PILOT_CLIENT_ID")

    def test_client_id_bad(self):
        for bad in ("не-uuid", "3f2b8c1e-5a4d-4e7f-9b60-1d2c3e4f5a6", pe.NIL_UUID, "3f2b8c1e5a4d4e7f9b601d2c3e4f5a6b"):
            self.refused(self.good(client=bad), pe.EXIT_BAD_DEMO_ID, "PILOT_CLIENT_ID должен быть UUID")

    def test_a_wrong_database_is_reported_before_a_missing_client(self):
        path = self.env_file("PILOT_DATABASE_URL='postgres://u:%s@localhost:5432/assistant'\n" % PASSWORD)
        self.refused(path, pe.EXIT_WRONG_DB, "PILOT_DATABASE_URL")


class Values(Base):
    def test_dsn_is_printed_only_by_its_own_command(self):
        path = self.good()
        self.assertEqual(self.cli("pilot-dsn", path).stdout.strip(), GOOD_URL)
        for cmd in ("pilot", "pilot-client-id"):
            self.assertNotIn(PASSWORD, self.cli(cmd, path).stdout, cmd)

    def test_value_commands_validate_first(self):
        path = self.good("postgres://u:%s@db.example.com:5432/assistant_pilot" % PASSWORD)
        for cmd in ("pilot-dsn", "pilot-password", "pilot-client-id"):
            r = self.cli(cmd, path)
            self.assertEqual(r.returncode, pe.EXIT_WRONG_DB, cmd)
            self.assertEqual(r.stdout, "", cmd)

    def test_password_forms(self):
        self.assertEqual(self.cli("pilot-password", self.good(GOOD_URL)).stdout.strip(), PASSWORD)
        self.assertEqual(self.cli("pilot-password", self.good(GOOD_KV)).stdout.strip(), PASSWORD)

    def test_no_password_gives_code_1_and_no_output(self):
        r = self.cli("pilot-password", self.good("postgres://u@localhost:5432/assistant_pilot"))
        self.assertEqual((r.returncode, r.stdout), (1, ""))

    def test_dsn_password_helper(self):
        self.assertEqual(pe.dsn_password(GOOD_URL), PASSWORD)
        self.assertEqual(pe.dsn_password(GOOD_KV), PASSWORD)
        self.assertEqual(pe.dsn_password("мусор"), "")

    def test_unknown_arguments_are_usage_errors(self):
        for args in (["pilot"], ["pilot", "a", "b"], ["pilot-dsn"], ["nope", "x"]):
            self.assertEqual(self.cli(*args).returncode, pe.EXIT_USAGE, args)


class DemoCheckUnchanged(unittest.TestCase):
    """Режим db (демо) работает как прежде: сообщения про DATABASE_URL и базу assistant."""

    def test_default_arguments_keep_the_demo_messages(self):
        code, msg = pe.evaluate("postgres://u:p@localhost:5432/other")
        self.assertEqual(code, pe.EXIT_WRONG_DB)
        self.assertIn("DATABASE_URL указывает не на локальную базу проекта", msg)
        self.assertIn("база не assistant", msg)
        self.assertIn("dbname assistant ", msg)

    def test_pilot_database_is_refused_by_the_demo_check(self):
        code, msg = pe.evaluate("postgres://u:p@localhost:5432/assistant_pilot")
        self.assertEqual(code, pe.EXIT_WRONG_DB)
        self.assertIn("база не assistant", msg)

    def test_main_passes_streams(self):
        out, err = io.StringIO(), io.StringIO()
        code = pe.main(["pilot", "/нет/такого"], environ={}, out=out, err=err)
        self.assertEqual(code, pe.EXIT_BAD_VALUE)
        self.assertIn("ОСТАНОВКА", err.getvalue())


if __name__ == "__main__":
    unittest.main()
