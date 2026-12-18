"""Проверки run_all.sh: флаг --overnight (caffeinate, журнал в /tmp, уборка, итоговая таблица) и выбор слоёв --only.

Слои и симулятор не запускаются: родитель ночного прогона выполняется с поддельными caffeinate, xcrun и lsof в PATH, база берётся из
выдуманного DATABASE_URL (локальный адрес, без соединения), id клиента из временного файла, а дочерний запуск останавливается на
отсутствии flutter в PATH (код 78), до сборки, сервера и симулятора.

Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import glob
import os
import re
import shutil
import stat
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.abspath(os.path.join(HERE, "..", "run_all.sh"))
SIM_PINNED = "DEC3E31F-164B-430A-A2A4-4BED22DD6837"
SIM_OWNER = "2C82C3AB-F85E-40FC-9694-9DBE26410D6D"

CAFFEINATE = """#!/bin/bash
echo "caffeinate $*" >> "$FAKE_LOG"
exec "${@:2}"
"""
XCRUN = """#!/bin/bash
echo "xcrun $*" >> "$FAKE_LOG"
if [ "$1 $2" = "simctl list" ]; then
  echo "    Niysa layers (iPhone 16 Pro) (DEC3E31F-164B-430A-A2A4-4BED22DD6837) (${FAKE_LAYERS_STATE:-Shutdown})"
  echo "    iPhone 16 Pro (2C82C3AB-F85E-40FC-9694-9DBE26410D6D) (${FAKE_OWNER_STATE:-Booted})"
fi
exit 0
"""
LSOF = """#!/bin/bash
echo "lsof $*" >> "$FAKE_LOG"
[ "${FAKE_PORT_BUSY:-0}" = "1" ] && { echo "node 1 u IPv4 TCP 127.0.0.1:8080 (LISTEN)"; exit 0; }
exit 1
"""


KILLER = """#!/bin/bash
echo "kill-attempt $*" >> "$FAKE_LOG"
exit 0
"""


def script_text():
    with open(SCRIPT, encoding="utf-8") as f:
        return f.read()


def function_body(text, name):
    m = re.search(r"^%s\(\) \{\n(.*?)^\}" % re.escape(name), text, re.S | re.M)
    assert m, "функция %s не найдена" % name
    return m.group(1)


class Overnight(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="overnight-test-")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.bin = os.path.join(self.tmp, "bin")
        self.sys = os.path.join(self.tmp, "sys")
        self.out = os.path.join(self.tmp, "out")
        self.fake_log = os.path.join(self.tmp, "calls.log")
        for d in (self.bin, self.sys, self.out):
            os.makedirs(d)
        open(self.fake_log, "w").close()
        self.demo = os.path.join(self.tmp, "demo_client.env")
        with open(self.demo, "w") as f:
            f.write("DEMO_CLIENT_ID=00000000-0000-0000-0000-000000000001\n")
        for name, body in (("caffeinate", CAFFEINATE), ("xcrun", XCRUN), ("lsof", LSOF), ("pkill", KILLER), ("killall", KILLER)):
            self.shim(name, body)
        for tool in ["bash", "sh", "sed", "grep", "head", "tail", "tr", "cut", "date", "tee", "basename", "dirname", "cat", "mktemp",
                     "rm", "wc", "env", "printf", "uname", "python3"]:
            for d in ("/usr/bin", "/bin"):
                src = os.path.join(d, tool)
                if os.path.exists(src):
                    os.symlink(src, os.path.join(self.sys, tool))
                    break

    def shim(self, name, body):
        p = os.path.join(self.bin, name)
        with open(p, "w") as f:
            f.write(body)
        os.chmod(p, os.stat(p).st_mode | stat.S_IXUSR)

    def run_all(self, *args, env=None, path=None):
        e = {
            "PATH": path or (self.bin + ":" + self.sys),
            "HOME": self.tmp,
            "FAKE_LOG": self.fake_log,
            "RUN_ALL_OVERNIGHT_DIR": self.out,
            "LANG": "en_US.UTF-8",
            "DATABASE_URL": "postgres://assistant:invented@localhost:5432/assistant",
            "DEMO_CLIENT_FILE": self.demo,
        }
        e.update(env or {})
        return subprocess.run(["bash", SCRIPT] + list(args), env=e, capture_output=True, text=True, timeout=60)

    def calls(self):
        with open(self.fake_log, encoding="utf-8") as f:
            return f.read().splitlines()

    def logs(self):
        return sorted(glob.glob(os.path.join(self.out, "layers_overnight_*.log")))


class Wrapper(Overnight):
    def test_syntax_is_valid(self):
        self.assertEqual(subprocess.run(["bash", "-n", SCRIPT], capture_output=True).returncode, 0)

    def test_child_runs_under_caffeinate_without_the_flag(self):
        r = self.run_all("--overnight", "--only", "2")
        calls = self.calls()
        caf = [c for c in calls if c.startswith("caffeinate")]
        self.assertEqual(len(caf), 1, calls)
        self.assertRegex(caf[0], r"^caffeinate -i bash \S*run_all\.sh --only 2$")
        self.assertNotIn("--overnight", caf[0])
        self.assertEqual(r.returncode, 78)

    def test_exit_code_of_the_run_is_kept(self):
        self.assertEqual(self.run_all("--overnight", "--only", "2").returncode, 78)

    def test_log_has_everything_and_is_private(self):
        r = self.run_all("--overnight", "--only", "1,2")
        logs = self.logs()
        self.assertEqual(len(logs), 1)
        self.assertEqual(stat.S_IMODE(os.stat(logs[0]).st_mode), 0o600)
        with open(logs[0], encoding="utf-8") as f:
            text = f.read()
        for needle in ["ночной прогон: начат", "аргументы: --only 1,2", "не найден flutter в PATH", "=== Уборка после ночного прогона",
                       "код выхода 78"]:
            self.assertIn(needle, text, needle)
        self.assertIn("не найден flutter в PATH", r.stdout, "тот же вывод идёт и в терминал")

    def test_log_name_has_timestamp_in_tmp_style(self):
        self.run_all("--overnight", "--only", "2")
        self.assertRegex(os.path.basename(self.logs()[0]), r"^layers_overnight_\d{8}_\d{6}\.log$")

    def test_default_log_directory_is_tmp(self):
        text = script_text()
        self.assertIn('${RUN_ALL_OVERNIGHT_DIR:-/tmp}/layers_overnight_', text)

    def test_layers_simulator_is_shut_down_when_booted(self):
        self.run_all("--overnight", "--only", "2", env={"FAKE_LAYERS_STATE": "Booted"})
        shutdowns = [c for c in self.calls() if c.startswith("xcrun simctl shutdown")]
        self.assertEqual(shutdowns, ["xcrun simctl shutdown " + SIM_PINNED])

    def test_owner_simulator_is_never_touched(self):
        self.run_all("--overnight", "--only", "2", env={"FAKE_LAYERS_STATE": "Booted", "FAKE_OWNER_STATE": "Booted"})
        for c in self.calls():
            if c.startswith("xcrun simctl") and not c.startswith("xcrun simctl list"):
                self.assertNotIn(SIM_OWNER, c)

    def test_shutdown_simulator_is_left_alone(self):
        self.run_all("--overnight", "--only", "2", env={"FAKE_LAYERS_STATE": "Shutdown"})
        self.assertEqual([c for c in self.calls() if "shutdown" in c], [])

    def test_busy_port_is_reported_not_killed(self):
        r = self.run_all("--overnight", "--only", "2", env={"FAKE_PORT_BUSY": "1"})
        self.assertIn("порт 8080 занят", r.stdout)
        self.assertEqual([c for c in self.calls() if c.startswith("kill-attempt")], [])

    def test_free_port_is_reported(self):
        self.assertIn("порт 8080 свободен", self.run_all("--overnight", "--only", "2").stdout)

    def test_no_caffeinate_is_a_clear_refusal(self):
        os.remove(os.path.join(self.bin, "caffeinate"))
        r = self.run_all("--overnight", "--only", "2")
        self.assertEqual(r.returncode, 1)
        self.assertIn("не найден caffeinate", r.stdout)
        self.assertEqual(self.logs(), [])

    def test_child_does_not_wrap_again(self):
        self.run_all("--overnight", "--only", "2", env={"RUN_ALL_OVERNIGHT_CHILD": "1"})
        self.assertEqual([c for c in self.calls() if c.startswith("caffeinate")], [])
        self.assertEqual(self.logs(), [])

    def test_without_the_flag_nothing_changes(self):
        r = self.run_all("--only", "2")
        self.assertEqual(r.returncode, 78, "без флага запуск идёт напрямую и останавливается на flutter")
        self.assertEqual(self.calls(), [], "ни caffeinate, ни xcrun")
        self.assertEqual(self.logs(), [])
        self.assertNotIn("Уборка после ночного прогона", r.stdout)

    def test_bad_arguments_stop_the_parent_before_any_log(self):
        r = self.run_all("--overnight", "--only", "9")
        self.assertEqual(r.returncode, 2)
        self.assertIn("неизвестный слой: 9", r.stdout)
        self.assertEqual(self.calls(), [])
        self.assertEqual(self.logs(), [])

    def test_wrong_database_stops_the_parent_before_caffeinate_and_log(self):
        r = self.run_all("--overnight", "--only", "2", env={"DATABASE_URL": "postgres://u:p@db.example.com:5432/assistant"})
        self.assertEqual(r.returncode, 3)
        self.assertEqual(self.calls(), [])
        self.assertEqual(self.logs(), [])

    def test_missing_demo_client_stops_the_parent(self):
        r = self.run_all("--overnight", "--only", "2", env={"DEMO_CLIENT_FILE": os.path.join(self.tmp, "нет.env")})
        self.assertEqual(r.returncode, 5)
        self.assertEqual(self.calls(), [])

    def test_wrapper_stands_after_the_database_check(self):
        text = script_text()
        self.assertLess(text.index('preflight_env.py" db'), text.index("caffeinate -i bash"))
        self.assertLess(text.index('preflight_env.py" demo-id'), text.index("caffeinate -i bash"))

    def test_flag_order_does_not_matter(self):
        self.run_all("--only", "2", "--overnight")
        caf = [c for c in self.calls() if c.startswith("caffeinate")]
        self.assertEqual(len(caf), 1)
        self.assertTrue(caf[0].endswith("--only 2"), caf)

    def test_every_other_flag_is_passed_to_the_child(self):
        self.run_all("--overnight", "--layer-timeout", "25", "--only", "2", "--fresh-sim")
        caf = [c for c in self.calls() if c.startswith("caffeinate")][0]
        self.assertTrue(caf.endswith("--layer-timeout 25 --only 2 --fresh-sim"), caf)

    def test_help_does_not_start_a_run(self):
        r = self.run_all("--overnight", "--help")
        self.assertEqual(r.returncode, 0)
        self.assertIn("--overnight", r.stdout)
        self.assertEqual(self.calls(), [])


class OnlyFlag(Overnight):
    def test_list_of_layers_is_checked_item_by_item(self):
        r = self.run_all("--only", "1,2,9")
        self.assertEqual(r.returncode, 2)
        self.assertIn("неизвестный слой: 9", r.stdout)

    def test_names_and_numbers_are_both_known(self):
        text = script_text()
        for name in ("e2e", "errors", "native", "golden", "a11y"):
            self.assertIn("-e 's/%s/" % name, text, name)
        self.assertRegex(text, r"--only\) LAYERS=")

    def test_unknown_name_is_refused(self):
        r = self.run_all("--only", "e2e,nonsense")
        self.assertEqual(r.returncode, 2)
        self.assertIn("неизвестный слой", r.stdout)

    def test_help_mentions_the_list_form(self):
        r = self.run_all("--help")
        self.assertIn("--only 1,2,3", r.stdout)


class Table(unittest.TestCase):
    def table(self, **states):
        body = function_body(script_text(), "overnight_table")
        env = {"RUN_STARTED": "0"}
        pre = ""
        for n in range(1, 6):
            st, rs = states.get("s%d" % n, ("не выбран", ""))
            pre += "ST%d=%r; RS%d=%r\n" % (n, st, n, rs)
        prog = "date() { echo 7200; }\n" + pre.replace("'", '"') + "overnight_table() {\n" + body + "}\novernight_table\n"
        r = subprocess.run(["bash", "-c", prog], capture_output=True, text=True, env=env)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout

    def test_five_rows_with_results(self):
        out = self.table(s1=("прошёл", "обычный шрифт"), s4=("УПАЛ", "расхождений: 1"))
        rows = [l for l in out.splitlines() if re.match(r"^\| [1-5] \|", l)]
        self.assertEqual(len(rows), 5, out)
        self.assertIn("| 1 | сквозной | прошёл | обычный шрифт |", out)
        self.assertIn("| 4 | эталоны | УПАЛ | расхождений: 1 |", out)
        self.assertIn("| 2 | ошибки | не выбран | - |", out)
        self.assertIn("| слой | что проверяет | результат | причина |", out)
        self.assertIn("всего 120 мин", out)

    def test_pipes_and_long_reasons_do_not_break_the_table(self):
        out = self.table(s3=("УПАЛ", "первая | вторая " + "я" * 400))
        row = [l for l in out.splitlines() if l.startswith("| 3 |")][0]
        self.assertEqual(row.count("|"), 5, row)
        self.assertLessEqual(len(row), 200)

    def test_table_is_printed_only_by_the_child_and_before_cleanup_notice(self):
        text = script_text()
        call = text.index('[ "${RUN_ALL_OVERNIGHT_CHILD:-0}" = "1" ] && overnight_table')
        self.assertLess(text.index('say "Итог по слоям"'), call)
        self.assertLess(call, text.index("Дальше сработает очистка"))

    def test_tidy_kills_nothing(self):
        body = function_body(script_text(), "overnight_tidy")
        for word in ("kill", "pkill", "killall", "rm -", "docker"):
            self.assertNotIn(word, body, word)

    def test_tidy_shuts_down_only_the_layers_simulator(self):
        body = function_body(script_text(), "overnight_tidy")
        self.assertIn('xcrun simctl shutdown "$SIM_PINNED"', body)
        self.assertNotIn("SIM_OWNER\" >", body)
        shut = [l for l in body.splitlines() if "shutdown" in l and "simctl" in l]
        for l in shut:
            self.assertNotIn("SIM_OWNER", l)


if __name__ == "__main__":
    unittest.main()
