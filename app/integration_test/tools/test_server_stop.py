# -*- coding: utf-8 -*-
"""Остановка сервера скриптами прогонов и время завершения сервера (backend/internal/server).

Сервер по SIGTERM завершается аккуратно: начатые запросы дорабатывают до ShutdownTimeout, потом соединения закрываются
принудительно. Скрипты после SIGTERM обязаны ждать дольше этого времени, иначе они убьют (kill -9) сервер, который ещё
честно завершается. Ничего не запускается, кроме подставного процесса в одном тесте.

Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import os
import re
import signal
import subprocess
import sys
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
RUN_ALL = os.path.join(HERE, "..", "run_all.sh")
RUN_PHONE = os.path.join(HERE, "..", "run_on_phone.sh")
SERVER_GO = os.path.join(HERE, "..", "..", "..", "backend", "internal", "server", "server.go")

# Запас сверх времени завершения: закрытие базы, выход процесса, шаг опроса.
MARGIN_SECONDS = 3.0


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def shutdown_timeout_seconds():
    m = re.search(r"\bShutdownTimeout\s*=\s*(\d+)\s*\*\s*time\.Second", read(SERVER_GO))
    assert m, "в server.go не найдена константа ShutdownTimeout (число секунд)"
    return int(m.group(1))


# Первый цикл ожидания после SIGTERM: «kill "<pid>" … for i in $(seq 1 N); do pid_alive … sleep 0.25».
SIGTERM_WAIT = re.compile(
    r'kill "\$(?:pid|SERVER_PID)" 2>/dev/null\n\s*for i in \$\(seq 1 (\d+)\); do pid_alive "\$(?:pid|SERVER_PID)" \|\| break; sleep 0\.25; done'
)


def sigterm_wait_seconds(path):
    m = SIGTERM_WAIT.search(read(path))
    assert m, "в %s не найден цикл ожидания после kill (SIGTERM)" % os.path.basename(path)
    return int(m.group(1)) * 0.25


class WaitIsLongerThanShutdown(unittest.TestCase):
    def test_shutdown_timeout_is_readable_and_sane(self):
        self.assertGreaterEqual(shutdown_timeout_seconds(), 10)
        self.assertLessEqual(shutdown_timeout_seconds(), 15)

    def test_run_all_waits_longer_than_the_server_may_take(self):
        self.assertGreater(sigterm_wait_seconds(RUN_ALL), shutdown_timeout_seconds() + MARGIN_SECONDS)

    def test_run_on_phone_waits_longer_than_the_server_may_take(self):
        self.assertGreater(sigterm_wait_seconds(RUN_PHONE), shutdown_timeout_seconds() + MARGIN_SECONDS)

    def test_scripts_still_fall_back_to_kill_9(self):
        for path in (RUN_ALL, RUN_PHONE):
            self.assertRegex(read(path), r"kill -9 \"\$(pid|SERVER_PID)\"", os.path.basename(path))


class PhoneStopServerWaitsForGracefulExit(unittest.TestCase):
    """Подставной «сервер» завершается по SIGTERM не сразу (6 с): stop_server run_on_phone.sh должен дождаться его, а не
    послать kill -9. Раньше ожидание было 5 с, и такой сервер убивался насильно."""

    def test_slow_graceful_exit_is_not_killed(self):
        code = (
            "import signal, sys, time\n"
            "def bye(*a):\n"
            "    time.sleep(6)\n"
            "    sys.exit(0)\n"
            "signal.signal(signal.SIGTERM, bye)\n"
            "print('ready', flush=True)\n"
            "time.sleep(60)\n"
        )
        proc = subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.PIPE, text=True)
        try:
            self.assertEqual(proc.stdout.readline().strip(), "ready")
            started = time.time()
            r = subprocess.run(
                ["bash", "-c", 'source "%s" || exit 99; SERVER_PORT=59872; SERVER_PID=%d; stop_server; echo rc=$?' % (RUN_PHONE, proc.pid)],
                capture_output=True, text=True, timeout=40,
            )
            took = time.time() - started
            self.assertIn("rc=0", r.stdout)
            self.assertGreater(took, 5.5, "подставной сервер завершается через 6 с: быстрее не бывает")
            self.assertEqual(proc.wait(timeout=5), 0, "процесс убит сигналом вместо штатного выхода: %r" % proc.returncode)
        finally:
            proc.stdout.close()
            if proc.poll() is None:
                proc.send_signal(signal.SIGKILL)
                proc.wait()


if __name__ == "__main__":
    unittest.main()
