#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Прокси задержки ответов: только для просмотра индикатора загрузки на телефоне, в боевой код не попадает.

Слушает адрес и порт, из которых приложение ходит на сервер, перед пересылкой каждого запроса ждёт заданное число миллисекунд,
пересылает метод, путь, заголовки (в том числе Authorization) и тело на настоящий сервер и возвращает ответ как есть (статус,
заголовки, тело). Многопоточный: параллельные запросы ждут каждый свою задержку, а не друг друга. Только стандартная библиотека.

БЕЗОПАСНОСТЬ. Через прокси идут токены и код активации, поэтому он НИЧЕГО не пишет про запросы и ответы: ни путей, ни заголовков,
ни тел, ни адресов клиентов, ни текстов ошибок (стандартные журналы http.server и вывод исключений отключены). В вывод попадают
только строка запуска (порты и задержка) и в конце число запросов. Падение настоящего сервера даёт ответ 502 без содержимого.

Запуск (его делает run_on_phone.sh при RESPONSE_DELAY_MS > 0):
    python3 delay_proxy.py --listen-port 8080 --upstream-port 8081 --delay-ms 1500
Останавливается по SIGTERM и SIGINT.
"""
import argparse
import http.client
import signal
import socketserver
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MAX_DELAY_MS = 10000
MAX_BODY = 16 * 1024 * 1024          # запрос больше этого не пересылается (413 без содержимого)
UPSTREAM_TIMEOUT = 60                # секунд ожидания ответа настоящего сервера
# заголовки, которые относятся к одному соединению и не пересылаются; длину и кодирование тела прокси выставляет сам
HOP_BY_HOP = frozenset(
    ["connection", "keep-alive", "proxy-authenticate", "proxy-authorization", "proxy-connection", "te", "trailer",
     "trailers", "transfer-encoding", "upgrade", "content-length"]
)


class DelayServer(ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 128

    def __init__(self, listen, upstream, delay_ms):
        super().__init__(listen, Handler)
        self.upstream = upstream
        self.delay_s = delay_ms / 1000.0
        self.requests = 0
        self._lock = threading.Lock()

    def server_bind(self):
        # Стандартный `HTTPServer.server_bind` после bind и до listen вызывает `socket.getfqdn(host)`: обратный поиск имени по адресу,
        # который при медленном поиске (по симптомам красных прогонов CI на macOS) задерживает запуск надолго. Порт при этом уже занят (bind), но ещё не слушает (listen): клиентское подключение к
        # такому порту молча теряется (на macOS это таймаут, `Errno 60`, а не отказ), а строка запуска не печатается. Имя сервера
        # прокси не нужно, поэтому bind и listen идут подряд без сетевых вызовов.
        socketserver.TCPServer.server_bind(self)
        host, port = self.server_address[:2]
        self.server_name = host
        self.server_port = port

    def count(self):
        with self._lock:
            self.requests += 1

    def handle_error(self, request, client_address):
        # стандартная реализация печатает адрес клиента и трассу в stderr: ничего не печатаем
        pass


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    # журналы http.server содержат строку запроса (путь и параметры): отключены совсем
    def log_message(self, *args):
        pass

    def log_request(self, *args):
        pass

    def log_error(self, *args):
        pass

    def _read_body(self):
        """Тело запроса: bytes (возможно пустое) или None, если оно некорректно или слишком велико (ответ уже отправлен)."""
        te = (self.headers.get("Transfer-Encoding") or "").lower()
        if "chunked" in te:
            chunks = []
            total = 0
            while True:
                line = self.rfile.readline(1024)
                size = int(line.split(b";")[0].strip() or b"0", 16)
                if size == 0:
                    while self.rfile.readline(1024) not in (b"\r\n", b"\n", b""):
                        pass
                    break
                total += size
                if total > MAX_BODY:
                    return self._reject(413)
                chunks.append(self.rfile.read(size))
                self.rfile.readline(8)
            return b"".join(chunks)
        length = self.headers.get("Content-Length")
        if length is None:
            return b""
        n = int(length)
        if n < 0:
            return self._reject(400)
        if n > MAX_BODY:
            return self._reject(413)
        return self.rfile.read(n) if n else b""

    def _reject(self, status):
        self.send_response_only(status)
        self.send_header("Content-Length", "0")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True
        return None

    def _bad_gateway(self):
        self.send_response_only(502, "Bad Gateway")
        self.send_header("Content-Length", "0")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True

    def _proxy(self):
        self.server.count()
        try:
            body = self._read_body()
            if body is None:
                return
            time.sleep(self.server.delay_s)
            host, port = self.server.upstream
            conn = http.client.HTTPConnection(host, port, timeout=UPSTREAM_TIMEOUT)
            try:
                conn.putrequest(self.command, self.path, skip_host=True, skip_accept_encoding=True)
                has_host = False
                for name, value in self.headers.items():
                    low = name.lower()
                    if low in HOP_BY_HOP:
                        continue
                    if low == "host":
                        has_host = True
                    conn.putheader(name, value)
                if not has_host:
                    conn.putheader("Host", "%s:%d" % (host, port))
                if body or self.command in ("POST", "PUT", "PATCH"):
                    conn.putheader("Content-Length", str(len(body)))
                conn.putheader("Connection", "close")
                conn.endheaders(body if body else None)
                resp = conn.getresponse()
                data = resp.read()
                status, reason, headers = resp.status, resp.reason, resp.getheaders()
            finally:
                conn.close()
            no_body = self.command == "HEAD" or status in (204, 304) or 100 <= status < 200
            self.send_response_only(status, reason)
            for name, value in headers:
                low = name.lower()
                if low in HOP_BY_HOP and not (low == "content-length" and self.command == "HEAD"):
                    continue
                self.send_header(name, value)
            if not no_body:
                self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            if not no_body:
                self.wfile.write(data)
        except Exception:
            # любой сбой (сервер не отвечает, обрыв, мусор в запросе): 502 без содержимого, текст ошибки не сохраняется
            try:
                self._bad_gateway()
            except Exception:
                self.close_connection = True

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_HEAD = do_OPTIONS = _proxy


def make_server(listen_host, listen_port, upstream_host, upstream_port, delay_ms):
    if not isinstance(delay_ms, int) or not 0 <= delay_ms <= MAX_DELAY_MS:
        raise ValueError("delay_ms")
    return DelayServer((listen_host, listen_port), (upstream_host, upstream_port), delay_ms)


def build_parser():
    ap = argparse.ArgumentParser(description="Прокси задержки ответов (только для просмотра приложения)")
    ap.add_argument("--listen-host", default="0.0.0.0")
    ap.add_argument("--listen-port", type=int, required=True)
    ap.add_argument("--upstream-host", default="127.0.0.1")
    ap.add_argument("--upstream-port", type=int, required=True)
    ap.add_argument("--delay-ms", type=int, required=True)
    return ap


def main(argv=None):
    args = build_parser().parse_args(argv)
    if not 0 <= args.delay_ms <= MAX_DELAY_MS:
        print("задержка должна быть от 0 до %d мс" % MAX_DELAY_MS, file=sys.stderr)
        return 2
    server = make_server(args.listen_host, args.listen_port, args.upstream_host, args.upstream_port, args.delay_ms)

    def stop(signum, frame):
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    print("прокси задержки: слушает %s:%d, пересылает на %s:%d, задержка %d мс (только для просмотра)"
          % (args.listen_host, args.listen_port, args.upstream_host, args.upstream_port, args.delay_ms), flush=True)
    try:
        server.serve_forever(poll_interval=0.2)
    finally:
        server.server_close()
    print("запросов: %d" % server.requests, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
