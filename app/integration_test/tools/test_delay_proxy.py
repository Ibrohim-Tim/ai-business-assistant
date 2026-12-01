# -*- coding: utf-8 -*-
"""Проверки delay_proxy.py на локальной паре «заглушка-сервер плюс прокси»: сеть наружу не нужна, секретов нет.

Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import contextlib
import http.client
import io
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import delay_proxy  # noqa: E402

PROXY = os.path.join(HERE, "delay_proxy.py")
SECRET_PATH = "/v1/auth/activate?code=ZZZZ-9999-QQQQ"
SECRET_TOKEN = "tok_SECRET_0123456789abcdef"
SECRET_BODY = '{"code":"ZZZZ-9999-QQQQ","device_label":"телефон-секрет"}'


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


class Stub(BaseHTTPRequestHandler):
    """Настоящий сервер: отвечает JSON с тем, что получил, и своими заголовками и статусом."""
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def _answer(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n) if n else b""
        if self.path.startswith("/status/"):
            code = int(self.path.split("/")[2].split("?")[0])
            self.send_response(code)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        payload = json.dumps(
            {"method": self.command, "path": self.path, "body": body.decode("utf-8"),
             "authorization": self.headers.get("Authorization"), "x_test": self.headers.get("X-Test"),
             "host": self.headers.get("Host")},
            ensure_ascii=False,
        ).encode("utf-8")
        self.send_response(201, "Stub Created")
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("X-Stub", "stub-value")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(payload)

    do_GET = do_POST = do_PUT = do_DELETE = do_HEAD = _answer


class Pair:
    """Заглушка-сервер и прокси в процессе теста (для проверок, где вывод не важен)."""

    def __init__(self, delay_ms):
        self.stub_port = free_port()
        self.stub = ThreadingHTTPServer(("127.0.0.1", self.stub_port), Stub)
        self.stub.daemon_threads = True
        threading.Thread(target=self.stub.serve_forever, daemon=True).start()
        self.proxy_port = free_port()
        self.proxy = delay_proxy.make_server("127.0.0.1", self.proxy_port, "127.0.0.1", self.stub_port, delay_ms)
        threading.Thread(target=self.proxy.serve_forever, daemon=True).start()

    def request(self, method, path, body=None, headers=None, timeout=20):
        conn = http.client.HTTPConnection("127.0.0.1", self.proxy_port, timeout=timeout)
        conn.request(method, path, body=body, headers=headers or {})
        resp = conn.getresponse()
        data = resp.read()
        conn.close()
        return resp, data

    def stop(self):
        self.proxy.shutdown()
        self.proxy.server_close()
        self.stub.shutdown()
        self.stub.server_close()


class DelayAndForwarding(unittest.TestCase):
    def pair(self, delay_ms):
        p = Pair(delay_ms)
        self.addCleanup(p.stop)
        return p

    def test_the_answer_comes_not_earlier_than_the_delay(self):
        p = self.pair(400)
        t0 = time.monotonic()
        resp, _ = p.request("GET", "/x")
        elapsed = time.monotonic() - t0
        self.assertEqual(resp.status, 201)
        self.assertGreaterEqual(elapsed, 0.39, elapsed)
        self.assertLess(elapsed, 3.0, elapsed)      # и не отвечает «заодно» с большим запасом

    def test_zero_delay_adds_almost_nothing(self):
        p = self.pair(0)
        t0 = time.monotonic()
        p.request("GET", "/x")
        self.assertLess(time.monotonic() - t0, 0.3)

    def test_method_path_query_headers_and_body_are_forwarded_unchanged(self):
        p = self.pair(0)
        for method in ("GET", "POST", "PUT", "DELETE"):
            body = SECRET_BODY if method in ("POST", "PUT") else None
            resp, data = p.request(
                method, SECRET_PATH, body=body.encode("utf-8") if body else None,
                headers={"Authorization": "Bearer " + SECRET_TOKEN, "X-Test": "value-123",
                         "Content-Type": "application/json"},
            )
            got = json.loads(data.decode("utf-8"))
            self.assertEqual(got["method"], method)
            self.assertEqual(got["path"], SECRET_PATH)
            self.assertEqual(got["authorization"], "Bearer " + SECRET_TOKEN)
            self.assertEqual(got["x_test"], "value-123")
            self.assertEqual(got["body"], body or "")

    def test_status_reason_headers_and_body_come_back_unchanged(self):
        p = self.pair(0)
        resp, data = p.request("GET", "/anything")
        self.assertEqual(resp.status, 201)
        self.assertEqual(resp.reason, "Stub Created")
        self.assertEqual(resp.getheader("X-Stub"), "stub-value")
        self.assertEqual(resp.getheader("Content-Type"), "application/json; charset=utf-8")
        self.assertEqual(resp.getheader("Cache-Control"), "no-store")
        self.assertEqual(int(resp.getheader("Content-Length")), len(data))
        self.assertEqual(json.loads(data.decode("utf-8"))["path"], "/anything")

    def test_other_status_codes_and_empty_bodies_pass_through(self):
        p = self.pair(0)
        for code in (200, 204, 400, 401, 403, 404, 429, 500, 503):
            resp, data = p.request("GET", "/status/%d" % code)
            self.assertEqual(resp.status, code, code)
            self.assertEqual(data, b"", code)

    def test_head_keeps_the_length_and_has_no_body(self):
        p = self.pair(0)
        resp, data = p.request("HEAD", "/h")
        self.assertEqual(resp.status, 201)
        self.assertEqual(data, b"")
        self.assertGreater(int(resp.getheader("Content-Length")), 0)

    def test_a_large_body_is_forwarded_whole(self):
        p = self.pair(0)
        body = ("б" * 200000).encode("utf-8")
        resp, data = p.request("POST", "/big", body=body)
        self.assertEqual(json.loads(data.decode("utf-8"))["body"], "б" * 200000)


class Concurrency(unittest.TestCase):
    def test_parallel_requests_do_not_wait_for_each_other(self):
        p = Pair(500)
        self.addCleanup(p.stop)
        n = 6
        results = []

        def go():
            t0 = time.monotonic()
            resp, _ = p.request("GET", "/p")
            results.append((resp.status, time.monotonic() - t0))

        threads = [threading.Thread(target=go) for _ in range(n)]
        t0 = time.monotonic()
        for t in threads:
            t.start()
        for t in threads:
            t.join(timeout=30)
        total = time.monotonic() - t0
        self.assertEqual([s for s, _ in results], [201] * n)
        # по очереди было бы n × 0,5 = 3 с; параллельно около 0,5 с
        self.assertLess(total, 1.6, total)
        self.assertGreaterEqual(min(d for _, d in results), 0.49)


class UpstreamDown(unittest.TestCase):
    def test_502_without_content_when_the_server_is_down(self):
        proxy_port = free_port()
        dead_port = free_port()          # на нём никто не слушает
        server = delay_proxy.make_server("127.0.0.1", proxy_port, "127.0.0.1", dead_port, 0)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(lambda: (server.shutdown(), server.server_close()))
        conn = http.client.HTTPConnection("127.0.0.1", proxy_port, timeout=10)
        conn.request("POST", SECRET_PATH, body=SECRET_BODY.encode("utf-8"), headers={"Authorization": "Bearer " + SECRET_TOKEN})
        resp = conn.getresponse()
        data = resp.read()
        self.assertEqual(resp.status, 502)
        self.assertEqual(data, b"")
        self.assertEqual(resp.getheader("Content-Length"), "0")
        blob = " ".join("%s=%s" % h for h in resp.getheaders()) + resp.reason
        for secret in (SECRET_TOKEN, "ZZZZ-9999", "телефон-секрет", "activate", "refused", "Errno"):
            self.assertNotIn(secret, blob)

    def test_502_when_the_server_closes_the_connection_without_an_answer(self):
        listener = socket.socket()
        listener.bind(("127.0.0.1", 0))
        listener.listen(5)
        port = listener.getsockname()[1]

        def accept_and_drop():
            while True:
                try:
                    c, _ = listener.accept()
                except OSError:
                    return
                c.close()

        threading.Thread(target=accept_and_drop, daemon=True).start()
        self.addCleanup(listener.close)
        proxy_port = free_port()
        server = delay_proxy.make_server("127.0.0.1", proxy_port, "127.0.0.1", port, 0)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(lambda: (server.shutdown(), server.server_close()))
        conn = http.client.HTTPConnection("127.0.0.1", proxy_port, timeout=10)
        conn.request("GET", "/x")
        resp = conn.getresponse()
        self.assertEqual(resp.status, 502)
        self.assertEqual(resp.read(), b"")


class RawResponse(unittest.TestCase):
    """502 сырыми байтами: после заголовков не должно быть ни одного байта содержимого (клиент с Content-Length: 0 его не прочёл бы)."""

    def raw(self, request_bytes, port):
        s = socket.create_connection(("127.0.0.1", port), timeout=10)
        s.sendall(request_bytes)
        chunks = []
        while True:
            chunk = s.recv(4096)
            if not chunk:
                break
            chunks.append(chunk)
        s.close()
        return b"".join(chunks)

    def test_502_has_no_bytes_after_the_headers(self):
        proxy_port = free_port()
        server = delay_proxy.make_server("127.0.0.1", proxy_port, "127.0.0.1", free_port(), 0)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(lambda: (server.shutdown(), server.server_close()))
        data = self.raw(("GET %s HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer %s\r\n\r\n" % (SECRET_PATH, SECRET_TOKEN)).encode(), proxy_port)
        head, _, rest = data.partition(b"\r\n\r\n")
        self.assertTrue(head.startswith(b"HTTP/1.1 502 "), head)
        self.assertEqual(rest, b"")
        self.assertNotIn(SECRET_TOKEN.encode(), data)
        self.assertNotIn(b"activate", data)

    def test_the_command_line_defaults_listen_on_all_interfaces_for_the_lan(self):
        args = delay_proxy.build_parser().parse_args(["--listen-port", "1", "--upstream-port", "2", "--delay-ms", "3"])
        self.assertEqual(args.listen_host, "0.0.0.0")
        self.assertEqual(args.upstream_host, "127.0.0.1")


class ProxyProcess:
    """Запуск прокси отдельным процессом и подключение к нему: ожидание готовности с общим сроком и повтор подключения."""

    START_LINE = "прокси задержки: слушает "
    READY_TIMEOUT = 30.0          # общий предел ожидания строки запуска; на медленном раннере процесс стартует дольше пяти секунд
    CONNECT_TIMEOUT = 30.0        # общий предел подключения клиента к прокси (повторы только подключения, запрос не повторяется)

    # Прокси запускается через короткую обёртку: по SIGUSR1 она печатает в stderr стеки всех потоков (faulthandler). Сам прокси ничего
    # не меняет; сигнал шлётся только если строки запуска нет в срок, и следующий красный прогон покажет, где процесс завис.
    LAUNCHER = (
        "import faulthandler, runpy, signal, sys\n"
        "faulthandler.register(signal.SIGUSR1, all_threads=True)\n"
        "sys.argv = sys.argv[1:]\n"
        "runpy.run_path(sys.argv[0], run_name='__main__')\n"
    )

    def start_proxy(self, upstream_port, out, script=PROXY, env=None):
        """Запускает прокси на свободном порту и ждёт его строку запуска: она печатается после bind и listen (с flush), то есть порт
        уже принимает подключения. Пробного подключения нет. Если процесс завершился до строки запуска (порт, выданный `free_port`,
        успели занять), берётся другой порт, не больше трёх раз. Если строки нет в общий срок, процессу шлётся SIGUSR1 (стеки потоков
        в вывод), потом он убивается, а в сообщение падения идут код возврата и весь его вывод (stdout и stderr)."""
        last = ""
        for attempt in range(3):
            proxy_port = free_port()
            out.seek(0)
            out.truncate()
            proc = subprocess.Popen(
                [sys.executable, "-c", self.LAUNCHER, script, "--listen-host", "127.0.0.1", "--listen-port", str(proxy_port),
                 "--upstream-port", str(upstream_port), "--delay-ms", "20"],
                stdout=out, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, env=env,
            )
            deadline = time.monotonic() + self.READY_TIMEOUT
            while time.monotonic() < deadline:
                with open(out.name, encoding="utf-8") as f:
                    last = f.read()
                if self.START_LINE in last:
                    return proc, proxy_port
                if proc.poll() is not None:
                    break
                time.sleep(0.05)
            if proc.poll() is None:
                proc.send_signal(signal.SIGUSR1)
                time.sleep(0.5)
                with open(out.name, encoding="utf-8") as f:
                    last = f.read()
                proc.kill()
            proc.wait(timeout=10)
            if time.monotonic() >= deadline:
                break    # не вышел на связь за общий срок: повтор на другом порту не поможет
        self.fail("прокси не запустился: нет строки запуска; код возврата %r; вывод процесса (stdout и stderr): %.2000r"
                  % (proc.returncode, last))

    def run_proxy_process(self, upstream_port, requests_fn):
        out = tempfile.NamedTemporaryFile(prefix="delay_proxy_out.", delete=False)
        self.addCleanup(os.unlink, out.name)
        try:
            proc, proxy_port = self.start_proxy(upstream_port, out)
            try:
                requests_fn(proxy_port)
            finally:
                proc.send_signal(signal.SIGTERM)
                proc.wait(timeout=10)
        finally:
            out.close()
        with open(out.name, encoding="utf-8") as f:
            return f.read(), proc.returncode

    def connect(self, port):
        """Подключается к прокси с ограниченными повторами (общий срок CONNECT_TIMEOUT): единичный сбой подключения на медленном или
        загруженном раннере (на macOS в CI был `[Errno 60] Operation timed out` на самом `connect`) не должен ронять проверку вывода.
        Повторяется только подключение: неудавшееся подключение до обработчика прокси не доходит и в счёт запросов не попадает."""
        deadline = time.monotonic() + self.CONNECT_TIMEOUT
        while True:
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
            try:
                conn.connect()
                return conn
            except OSError as e:
                conn.close()
                if time.monotonic() >= deadline:
                    self.fail("не удалось подключиться к прокси за %.0f с: %s" % (self.CONNECT_TIMEOUT, type(e).__name__))
                time.sleep(0.2)


class NothingIsWritten(ProxyProcess, unittest.TestCase):
    """Ни пути, ни заголовков, ни тел, ни адресов в выводе: только строка запуска и число запросов."""

    def hit(self, port, method="POST", path=SECRET_PATH):
        conn = self.connect(port)
        conn.request(method, path, body=SECRET_BODY.encode("utf-8"),
                     headers={"Authorization": "Bearer " + SECRET_TOKEN, "X-Test": "header-SECRET"})
        conn.getresponse().read()
        conn.close()

    def check_output(self, text):
        for secret in (SECRET_TOKEN, "ZZZZ-9999", "телефон-секрет", "header-SECRET", "activate", "Bearer", "POST", "GET",
                       "('127.0.0.1',", "request from", "Traceback", "Error", "Errno"):
            self.assertNotIn(secret, text, secret)
        lines = [l for l in text.splitlines() if l.strip()]
        self.assertEqual(len(lines), 2, text)                       # строка запуска и итог
        self.assertTrue(lines[0].startswith("прокси задержки: слушает 127.0.0.1:"), lines[0])
        self.assertRegex(lines[1], r"^запросов: \d+$")

    def test_successful_requests_leave_only_the_start_line_and_the_count(self):
        stub_port = free_port()
        stub = ThreadingHTTPServer(("127.0.0.1", stub_port), Stub)
        stub.daemon_threads = True
        threading.Thread(target=stub.serve_forever, daemon=True).start()
        self.addCleanup(lambda: (stub.shutdown(), stub.server_close()))

        def fn(port):
            for _ in range(3):
                self.hit(port)
            self.hit(port, method="GET", path="/v1/me?token=" + SECRET_TOKEN)

        text, rc = self.run_proxy_process(stub_port, fn)
        self.assertEqual(rc, 0)
        self.check_output(text)
        self.assertIn("запросов: 4", text)

    def test_requests_to_a_dead_server_leave_nothing_either(self):
        dead = free_port()
        text, rc = self.run_proxy_process(dead, lambda port: (self.hit(port), self.hit(port)))
        self.assertEqual(rc, 0)
        self.check_output(text)
        self.assertIn("запросов: 2", text)

    def test_in_process_nothing_goes_to_stdout_or_stderr(self):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            p = Pair(0)
            for _ in range(3):
                p.request("POST", SECRET_PATH, body=SECRET_BODY.encode("utf-8"), headers={"Authorization": "Bearer " + SECRET_TOKEN})
            dead = delay_proxy.make_server("127.0.0.1", free_port(), "127.0.0.1", free_port(), 0)
            threading.Thread(target=dead.serve_forever, daemon=True).start()
            conn = http.client.HTTPConnection("127.0.0.1", dead.server_address[1], timeout=10)
            conn.request("GET", SECRET_PATH)
            conn.getresponse().read()
            conn.close()
            dead.shutdown()
            dead.server_close()
            p.stop()
        self.assertEqual(out.getvalue(), "")
        self.assertEqual(err.getvalue(), "")

    def test_the_standard_loggers_and_error_printing_are_switched_off(self):
        h = delay_proxy.Handler
        for name in ("log_message", "log_request", "log_error"):
            self.assertIs(getattr(h, name), h.__dict__[name], name)   # свои, не унаследованные
            self.assertIsNone(getattr(h, name)(None, "формат %s", "путь"))
        self.assertIs(delay_proxy.DelayServer.handle_error, delay_proxy.DelayServer.__dict__["handle_error"])
        self.assertIsNone(delay_proxy.DelayServer.handle_error(None, None, None))

    def test_the_source_has_no_print_of_requests_or_exceptions(self):
        with open(PROXY, encoding="utf-8") as f:
            code = "\n".join(l for l in f.read().splitlines() if not l.strip().startswith("#"))
        self.assertEqual(code.count("print("), 3, "строка запуска, итог и ошибка аргумента")
        for bad in ("traceback", "print_exc", "logging", "sys.stderr.write", "self.path)", "self.headers)"):
            self.assertNotIn(bad, code, bad)


class Startup(ProxyProcess, unittest.TestCase):
    """Ожидание готовности прокси и подключение к нему: ограниченный опрос, понятное падение, повтор только подключения."""

    def out_file(self):
        out = tempfile.NamedTemporaryFile(prefix="delay_proxy_out.", delete=False)
        self.addCleanup(os.unlink, out.name)
        self.addCleanup(out.close)
        return out

    def script(self, text):
        f = tempfile.NamedTemporaryFile("w", suffix=".py", prefix="fake_proxy.", delete=False, encoding="utf-8")
        f.write(text)
        f.close()
        self.addCleanup(os.unlink, f.name)
        return f.name

    def test_the_real_proxy_is_ready_when_start_returns(self):
        out = self.out_file()
        proc, port = self.start_proxy(free_port(), out)
        try:
            with open(out.name, encoding="utf-8") as f:
                self.assertIn("слушает 127.0.0.1:%d" % port, f.read())
            socket.create_connection(("127.0.0.1", port), timeout=5).close()      # порт уже принимает подключения
        finally:
            proc.send_signal(signal.SIGTERM)
            proc.wait(timeout=10)

    def test_a_process_that_exits_early_is_retried_on_other_ports_then_fails_clearly(self):
        marks = self.script("import sys\nprint('boom-marker', flush=True)\nsys.exit(3)\n")
        out = self.out_file()
        started = []
        real = subprocess.Popen

        def counting_popen(*a, **k):
            started.append(1)
            return real(*a, **k)

        subprocess.Popen = counting_popen
        try:
            with self.assertRaises(AssertionError) as ctx:
                self.start_proxy(free_port(), out, script=marks)
        finally:
            subprocess.Popen = real
        self.assertEqual(len(started), 3, "три попытки на разных портах")
        self.assertIn("прокси не запустился", str(ctx.exception))
        self.assertIn("код возврата 3", str(ctx.exception))

    def test_a_process_that_never_prints_the_start_line_fails_after_the_total_timeout(self):
        silent = self.script("import time\ntime.sleep(60)\n")
        out = self.out_file()
        self.READY_TIMEOUT = 1.0
        t0 = time.monotonic()
        with self.assertRaises(AssertionError) as ctx:
            self.start_proxy(free_port(), out, script=silent)
        self.assertLess(time.monotonic() - t0, 15)
        self.assertIn("прокси не запустился", str(ctx.exception))

    def test_the_start_does_not_depend_on_reverse_name_lookup(self):
        """Прежде `HTTPServer.server_bind` между bind и listen звал `socket.getfqdn`; при медленном обратном поиске имени (как на раннере
        macOS) порт был занят, но не слушал: подключения молча терялись, строка запуска не печаталась (код возврата -9, вывод пуст)."""
        slow = tempfile.mkdtemp(prefix="slow_dns.")
        self.addCleanup(lambda: shutil.rmtree(slow, ignore_errors=True))
        with open(os.path.join(slow, "sitecustomize.py"), "w", encoding="utf-8") as f:
            f.write("import socket, time\n"
                    "_real = socket.gethostbyaddr\n"
                    "def slow(addr):\n"
                    "    time.sleep(60)\n"
                    "    return _real(addr)\n"
                    "socket.gethostbyaddr = slow\n")
        out = self.out_file()
        self.READY_TIMEOUT = 15.0
        proc, port = self.start_proxy(free_port(), out, env=dict(os.environ, PYTHONPATH=slow))
        try:
            socket.create_connection(("127.0.0.1", port), timeout=5).close()
        finally:
            proc.send_signal(signal.SIGTERM)
            proc.wait(timeout=10)

    def test_the_slow_name_lookup_model_really_blocks_the_standard_server(self):
        """Контроль модели: со стандартным сервером (с `getfqdn` между bind и listen) та же подмена даёт зависание, а не успех."""
        slow = tempfile.mkdtemp(prefix="slow_dns.")
        self.addCleanup(lambda: shutil.rmtree(slow, ignore_errors=True))
        with open(os.path.join(slow, "sitecustomize.py"), "w", encoding="utf-8") as f:
            f.write("import socket, time\nsocket.gethostbyaddr = lambda a: time.sleep(60)\n")
        code = ("import sys\nfrom http.server import ThreadingHTTPServer, BaseHTTPRequestHandler\n"
                "ThreadingHTTPServer(('127.0.0.1', int(sys.argv[1])), BaseHTTPRequestHandler)\nprint('ready', flush=True)\n")
        port = free_port()
        proc = subprocess.Popen([sys.executable, "-c", code, str(port)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                env=dict(os.environ, PYTHONPATH=slow))
        self.addCleanup(lambda: (proc.kill(), proc.wait(timeout=10), proc.stdout.close()))
        time.sleep(3)
        self.assertIsNone(proc.poll(), "процесс завис в getfqdn, а не завершился")
        with self.assertRaises(OSError):
            socket.create_connection(("127.0.0.1", port), timeout=1).close()     # порт занят, но не слушает: подключение теряется

    def test_a_hung_start_reports_the_output_and_the_thread_stacks(self):
        silent = self.script("import time\ntime.sleep(60)\n")
        out = self.out_file()
        self.READY_TIMEOUT = 2.0
        with self.assertRaises(AssertionError) as ctx:
            self.start_proxy(free_port(), out, script=silent)
        message = str(ctx.exception)
        self.assertIn("код возврата -9", message)
        self.assertIn("Current thread", message)      # стек из faulthandler по SIGUSR1: где процесс завис

    def test_connect_retries_until_the_port_starts_listening(self):
        port = free_port()
        listener = socket.socket()
        listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.addCleanup(listener.close)

        def listen_later():
            time.sleep(1.0)
            listener.bind(("127.0.0.1", port))
            listener.listen(5)

        threading.Thread(target=listen_later, daemon=True).start()
        conn = self.connect(port)               # первые подключения отказаны, потом проходит
        conn.close()

    def test_connect_fails_with_a_clear_message_after_the_total_timeout(self):
        self.CONNECT_TIMEOUT = 1.0
        with self.assertRaises(AssertionError) as ctx:
            self.connect(free_port())
        self.assertIn("не удалось подключиться к прокси", str(ctx.exception))


class NoNameLookup(unittest.TestCase):
    def test_bind_and_listen_make_no_name_lookups(self):
        real = (socket.getfqdn, socket.gethostbyaddr, socket.gethostbyname)
        calls = []
        socket.getfqdn = lambda *a: calls.append("getfqdn") or "x"
        socket.gethostbyaddr = lambda *a: calls.append("gethostbyaddr") or ("x", [], [])
        socket.gethostbyname = lambda *a: calls.append("gethostbyname") or "127.0.0.1"
        try:
            server = delay_proxy.make_server("127.0.0.1", free_port(), "127.0.0.1", free_port(), 0)
            server.server_close()
        finally:
            socket.getfqdn, socket.gethostbyaddr, socket.gethostbyname = real
        self.assertEqual(calls, [])
        self.assertEqual(server.server_name, "127.0.0.1")
        self.assertEqual(server.server_port, server.server_address[1])


class Validation(unittest.TestCase):
    def test_delay_range(self):
        for bad in (-1, 10001, 1.5, "100", None):
            with self.assertRaises(ValueError, msg=repr(bad)):
                delay_proxy.make_server("127.0.0.1", free_port(), "127.0.0.1", free_port(), bad)
        for good in (0, 1, 10000):
            s = delay_proxy.make_server("127.0.0.1", free_port(), "127.0.0.1", free_port(), good)
            s.server_close()

    def test_cli_rejects_a_delay_out_of_range(self):
        r = subprocess.run([sys.executable, PROXY, "--listen-port", str(free_port()), "--upstream-port", "1", "--delay-ms", "10001"],
                           capture_output=True, text=True, timeout=20)
        self.assertEqual(r.returncode, 2)
        self.assertIn("от 0 до 10000", r.stderr)

    def test_only_the_standard_library_is_imported(self):
        with open(PROXY, encoding="utf-8") as f:
            imports = [l.split()[1].split(".")[0] for l in f.read().splitlines() if l.startswith(("import ", "from "))]
        std = set(sys.stdlib_module_names) if hasattr(sys, "stdlib_module_names") else {
            "argparse", "http", "signal", "socketserver", "sys", "threading", "time"}
        for name in imports:
            self.assertIn(name, std, name)


if __name__ == "__main__":
    unittest.main()
