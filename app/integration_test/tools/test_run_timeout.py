# Проверки run_timeout.py на выдуманных командах (python -c), без flutter и симулятора.
#   python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
import os
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "run_timeout.py")


class RunTimeout(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.out = os.path.join(self.dir, "out.log")
        self.progress = os.path.join(self.dir, "progress.log")
        self.reason = os.path.join(self.dir, "reason")
        self.timing = os.path.join(self.dir, "timing")

    def run_tool(self, script, seconds=20, guard=None, extra=()):
        args = [sys.executable, TOOL, str(seconds), self.out]
        if guard is not None:
            args += ["--launch-guard", str(guard), "--progress", self.progress, "--reason-file", self.reason]
        args += list(extra) + ["--", sys.executable, "-u", "-c", script]
        began = time.monotonic()
        rc = subprocess.run(args, capture_output=True).returncode
        return rc, time.monotonic() - began

    def reason_text(self):
        try:
            with open(self.reason, encoding="utf-8") as f:
                return f.read().strip()
        except OSError:
            return ""

    def test_exit_code_passes_through(self):
        rc, _ = self.run_tool("import sys; print('x'); sys.exit(3)")
        self.assertEqual(rc, 3)
        with open(self.out) as f:
            self.assertIn("x", f.read())

    def test_total_timeout_is_124(self):
        rc, took = self.run_tool("import time; time.sleep(60)", seconds=2)
        self.assertEqual(rc, 124)
        self.assertLess(took, 15)

    def test_output_file_is_private(self):
        self.run_tool("print('x')")
        self.assertEqual(os.stat(self.out).st_mode & 0o777, 0o600)

    def test_failed_to_start_marker_is_126_and_kills(self):
        rc, took = self.run_tool(
            "import time; print('Application failed to start on attempt: 1'); time.sleep(60)", guard=100
        )
        self.assertEqual(rc, 126)
        self.assertLess(took, 15)
        self.assertIn("Application failed to start", self.reason_text())

    def test_log_reader_marker_is_126(self):
        rc, _ = self.run_tool(
            "import time; print('Error waiting: The log reader failed unexpectedly'); time.sleep(60)", guard=100
        )
        self.assertEqual(rc, 126)
        self.assertIn("log reader failed", self.reason_text())

    def test_no_build_line_falls_back_to_time_from_start(self):
        # строки про сборку нет: отсчёт от начала команды, но не меньше запаса (здесь 3 с вместо 600)
        rc, took = self.run_tool(
            "import time; print('building'); time.sleep(60)", guard=1, extra=["--build-fallback", "3"]
        )
        self.assertEqual(rc, 126)
        self.assertGreaterEqual(took, 3)
        self.assertLess(took, 15)
        self.assertIn("Xcode build done", self.reason_text())

    def test_no_build_line_guard_alone_is_not_enough(self):
        # охрана 1 с меньше запаса 100 с: без строки про сборку команда за 4 с не считается зависшей
        rc, _ = self.run_tool(
            "import time; print('building'); time.sleep(4)", guard=1, extra=["--build-fallback", "100"]
        )
        self.assertEqual(rc, 0)
        self.assertEqual(self.reason_text(), "")

    def test_default_fallback_is_600(self):
        # без --build-fallback запас 600 с: за 4 с при охране 1 с сбоя нет
        rc, _ = self.run_tool("import time; print('building'); time.sleep(4)", guard=1)
        self.assertEqual(rc, 0)

    def test_long_build_is_not_a_launch_failure(self):
        # сборка идёт дольше охраны (4 с при охране 2 с), потом подключение: это не сбой запуска
        script = (
            "import time; print('Running Xcode build...'); time.sleep(4); "
            "print('Xcode build done.      4,0s'); time.sleep(1); "
            "print('VMServiceFlutterDriver: Connected to Flutter application.'); time.sleep(3)"
        )
        rc, took = self.run_tool(script, guard=2, extra=["--build-fallback", "100"])
        self.assertEqual(rc, 0)
        self.assertGreaterEqual(took, 8)
        self.assertEqual(self.reason_text(), "")

    def test_no_connection_after_build_is_126(self):
        script = (
            "import time; time.sleep(2); print('Xcode build done.   2,0s'); time.sleep(60)"
        )
        rc, took = self.run_tool(script, guard=3, extra=["--build-fallback", "100"])
        self.assertEqual(rc, 126)
        self.assertGreaterEqual(took, 5)  # 2 с сборки + 3 с охраны, а не 3 с от начала
        self.assertLess(took, 15)
        self.assertIn("после «Xcode build done»", self.reason_text())

    def test_connected_after_build_in_time_is_not_a_launch_failure(self):
        script = (
            "import time; print('Xcode build done.'); time.sleep(1); "
            "print('Connected to Flutter application.'); time.sleep(5)"
        )
        rc, _ = self.run_tool(script, guard=3, extra=["--build-fallback", "100"])
        self.assertEqual(rc, 0)

    def test_connected_without_build_line_is_not_a_launch_failure(self):
        # сборка не печаталась (готовая), подключились до запаса
        script = "import time; print('Connected to Flutter application.'); time.sleep(5)"
        rc, _ = self.run_tool(script, guard=1, extra=["--build-fallback", "3"])
        self.assertEqual(rc, 0)

    def test_build_marker_split_across_reads_is_found(self):
        script = (
            "import time,sys; sys.stdout.write('Xcode build '); sys.stdout.flush(); time.sleep(2.5); "
            "print('done.'); time.sleep(60)"
        )
        rc, took = self.run_tool(script, guard=2, extra=["--build-fallback", "100"])
        self.assertEqual(rc, 126)  # без разрезанного маркера сработал бы запас 100 с и вышел бы код 124 по общему лимиту
        self.assertLess(took, 15)

    def test_failure_marker_during_build_is_still_126(self):
        rc, _ = self.run_tool(
            "import time; print('Running Xcode build...'); print('Application failed to start'); time.sleep(60)",
            guard=100,
        )
        self.assertEqual(rc, 126)

    def test_connected_in_time_is_not_a_launch_failure(self):
        rc, _ = self.run_tool(
            "import time; print('VMServiceFlutterDriver: Connected to Flutter application.'); time.sleep(6)",
            guard=3,
            extra=["--build-fallback", "3"],
        )
        self.assertEqual(rc, 0)
        self.assertEqual(self.reason_text(), "")

    def test_marker_after_test_started_is_not_retried(self):
        # тест уже писал в progress: сбой запуска больше не выносится, команда доработает сама
        with open(self.progress, "w", encoding="utf-8") as f:
            f.write("INFO старт\n")
        rc, _ = self.run_tool(
            "import time; print('Application failed to start'); time.sleep(4); import sys; sys.exit(1)", guard=2
        )
        self.assertEqual(rc, 1)
        self.assertEqual(self.reason_text(), "")

    def test_test_started_during_wait_stops_the_guard(self):
        script = (
            "import time; time.sleep(1); open(%r, 'w').write('INFO\\n'); time.sleep(5); print('Application failed to start')"
            % self.progress
        )
        rc, _ = self.run_tool(script, guard=2)
        self.assertEqual(rc, 0)

    def test_without_guard_markers_are_ignored(self):
        rc, _ = self.run_tool("print('Application failed to start')")
        self.assertEqual(rc, 0)

    def test_marker_split_across_reads_is_found(self):
        script = (
            "import time,sys; sys.stdout.write('Application fail'); sys.stdout.flush(); time.sleep(2.5); "
            "print('ed to start'); time.sleep(60)"
        )
        rc, _ = self.run_tool(script, guard=100)
        self.assertEqual(rc, 126)

    def timing_text(self):
        with open(self.timing, encoding="utf-8") as f:
            return f.read().strip()

    def test_timing_file_records_build_and_connected(self):
        script = (
            "import time; time.sleep(2); print('Xcode build done.   2,0s'); time.sleep(2); "
            "print('Connected to Flutter application.'); time.sleep(2)"
        )
        rc, _ = self.run_tool(script, guard=20, extra=["--build-fallback", "100", "--timing-file", self.timing])
        self.assertEqual(rc, 0)
        fields = dict(p.split("=") for p in self.timing_text().split())
        self.assertIn(int(fields["build"]), (2, 3))
        self.assertIn(int(fields["connected"]), (4, 5))
        self.assertIn(int(fields["total"]), (6, 7, 8))

    def test_timing_file_marks_missing_lines_with_dash(self):
        rc, _ = self.run_tool("print('x')", guard=20, extra=["--timing-file", self.timing])
        self.assertEqual(rc, 0)
        self.assertTrue(self.timing_text().startswith("build=- connected=- total="))

    def test_timing_file_after_launch_failure(self):
        script = "import time; time.sleep(1); print('Xcode build done.'); time.sleep(60)"
        rc, _ = self.run_tool(script, guard=2, extra=["--build-fallback", "100", "--timing-file", self.timing])
        self.assertEqual(rc, 126)
        self.assertIn("connected=- ", self.timing_text())
        self.assertNotIn("build=-", self.timing_text())

    def test_connected_is_timed_even_after_test_started(self):
        # тест успел записать в progress до строки «Connected»: время подключения всё равно измеряется
        with open(self.progress, "w", encoding="utf-8") as f:
            f.write("INFO старт\n")
        script = "import time; time.sleep(2); print('Connected to Flutter application.'); time.sleep(2)"
        rc, _ = self.run_tool(script, guard=20, extra=["--timing-file", self.timing])
        self.assertEqual(rc, 0)
        self.assertNotIn("connected=-", self.timing_text())

    def test_timing_catches_lines_printed_right_before_exit(self):
        script = "print('Xcode build done.'); print('Connected to Flutter application.')"
        rc, _ = self.run_tool(script, guard=20, extra=["--timing-file", self.timing])
        self.assertEqual(rc, 0)
        self.assertNotIn("-", self.timing_text().split("total")[0].replace("build=", "").replace("connected=", ""))

    def test_bad_arguments_are_125(self):
        rc = subprocess.run([sys.executable, TOOL, "5", self.out, "--launch-guard", "3", "--", "true"], capture_output=True).returncode
        self.assertEqual(rc, 125)
        rc = subprocess.run([sys.executable, TOOL, "5", self.out, "--bogus", "1", "--", "true"], capture_output=True).returncode
        self.assertEqual(rc, 125)
        rc = subprocess.run([sys.executable, TOOL, "5", self.out, "--build-fallback", "--", "true"], capture_output=True).returncode
        self.assertEqual(rc, 125)


if __name__ == "__main__":
    unittest.main()
