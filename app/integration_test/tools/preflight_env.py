#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Проверки перед прогонами run_all.sh и run_on_phone.sh: база только локальная, id демо-клиента задан явно.

Запуск (его делают скрипты, до сборки, сервера и любого теста):
    preflight_env.py db [ENV_FILE]       DATABASE_URL указывает на локальную Docker-базу проекта
    preflight_env.py demo-id FILE        id демо-клиента из файла demo_client.env (печатает только id)
    preflight_env.py income-id FILE      необязательный id второго демо-клиента (УСН «доходы», DEMO_INCOME_CLIENT_ID): нет строки — пустой вывод
    preflight_env.py sales-id FILE       необязательный id третьего демо-клиента (продажи баз магазинов, DEMO_SALES_CLIENT_ID): нет строки — пустой вывод
                                         и код 0; строка есть, но не UUID или шаблон из нулей — код 5
    preflight_env.py pilot FILE          режим --pilot у run_on_phone.sh: файл настроек пилота (pilot.env, права не шире 600): PILOT_DATABASE_URL
                                         указывает на локальную базу assistant_pilot (host localhost, 127.0.0.1 или ::1, port 5432), PILOT_CLIENT_ID
                                         задан (UUID); печатает только «база локальная…» без пароля и id
    preflight_env.py pilot-client-id FILE | pilot-dsn FILE | pilot-password FILE
                                         после той же проверки печатают id пилотного клиента, строку подключения или только пароль из неё
                                         (для скрипта: значения идут в переменные оболочки и в окружение подпроцессов, на экран и в журналы
                                         не попадают; пароль нужен лишь для проверки журналов)

Коды возврата: 0 — всё в порядке; 2 — неверное использование; 3 — база не та (не локальная, не тот порт или имя); 4 — DATABASE_URL
пуст или не разобран; 5 — id демо-клиента не задан или неверный.

БЕЗОПАСНОСТЬ. Пароль из строки подключения никогда не печатается: выводятся только хост, порт и имя базы, и только если они состоят
из безопасных знаков; при любой ошибке разбора не показывается ничего из значения. Источник значения такой же, как у команд backend:
переменная окружения DATABASE_URL, если она задана (godotenv не перезаписывает окружение), иначе backend/.env.

Что считается Docker-базой проекта (docker-compose.yml): хост localhost, 127.0.0.1 или ::1, порт 5432, база assistant. Всё должно быть
записано явно (нет значения по умолчанию, нет подстановки из PGHOST и подобных переменных); hostaddr и service отвергаются, списки
через запятую тоже. Хост без учёта регистра, имя базы с учётом (в Postgres оно чувствительно к регистру); «localhost.example.com»,
«localhost.» и «127.0.0.1.nip.io» не локальные.
"""
import ipaddress
import os
import re
import sys
from urllib.parse import parse_qsl, unquote, urlsplit

EXIT_OK = 0
EXIT_USAGE = 2
EXIT_WRONG_DB = 3
EXIT_BAD_VALUE = 4
EXIT_BAD_DEMO_ID = 5
PILOT_DB = "assistant_pilot"
PILOT_KEY = "PILOT_DATABASE_URL"
PILOT_CLIENT_KEY = "PILOT_CLIENT_ID"

KEY = "DATABASE_URL"
LOCAL_NAMES = ("localhost",)
LOCAL_IPS = (ipaddress.ip_address("127.0.0.1"), ipaddress.ip_address("::1"))
PROJECT_PORT = "5432"
PROJECT_DB = "assistant"

SAFE_SHOWN = re.compile(r"^[A-Za-z0-9._:\-]{1,255}$")
UUID_RE = re.compile(r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
NIL_UUID = "00000000-0000-0000-0000-000000000000"


class DsnError(Exception):
    """Значение не разобрано. Текст исключения НЕ содержит ничего из значения."""


# ---------------------------------------------------------------- чтение значения


def parse_env_file(path):
    """Значения из файла вида godotenv: KEY=VALUE, `export KEY=…`, комментарии `#`, значение в одинарных или двойных кавычках."""
    values = {}
    with open(path, encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            if line.startswith("export "):
                line = line[len("export "):].lstrip()
            if "=" not in line:
                continue
            key, _, value = line.partition("=")
            key = key.strip()
            value = value.strip()
            if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
                value = value[1:-1]
            else:
                # комментарий в конце строки: « #…» (с пробелом перед #)
                m = re.search(r"\s#", value)
                if m:
                    value = value[: m.start()].rstrip()
            values[key] = value  # позднее значение перекрывает раннее
    return values


def effective_value(environ, env_file):
    """(значение, источник) или (None, None). Заданная в окружении переменная (даже пустая) главнее файла, как у godotenv."""
    if KEY in environ:
        return environ[KEY], "окружение"
    if env_file and os.path.isfile(env_file):
        values = parse_env_file(env_file)
        if KEY in values:
            return values[KEY], env_file
    return None, None


# ---------------------------------------------------------------- разбор строки подключения


def _parse_keyword_value(value):
    """Строка вида `host=… port=… dbname=…` (libpq): значения в одинарных кавычках, обратная косая — экранирование."""
    result = {}
    i, n = 0, len(value)
    while i < n:
        while i < n and value[i].isspace():
            i += 1
        if i >= n:
            break
        j = i
        while j < n and not value[j].isspace() and value[j] != "=":
            j += 1
        key = value[i:j]
        while j < n and value[j].isspace():
            j += 1
        if not key or j >= n or value[j] != "=":
            raise DsnError("разбор")
        j += 1
        while j < n and value[j].isspace():
            j += 1
        buf = []
        if j < n and value[j] == "'":
            j += 1
            while True:
                if j >= n:
                    raise DsnError("разбор")
                c = value[j]
                if c == "\\" and j + 1 < n:
                    buf.append(value[j + 1])
                    j += 2
                    continue
                if c == "'":
                    j += 1
                    break
                buf.append(c)
                j += 1
        else:
            while j < n and not value[j].isspace():
                if value[j] == "\\" and j + 1 < n:
                    buf.append(value[j + 1])
                    j += 2
                    continue
                buf.append(value[j])
                j += 1
        result[key] = "".join(buf)
        i = j
    if not result:
        raise DsnError("разбор")
    return result


def _parse_url(value):
    try:
        parts = urlsplit(value)
        netloc = parts.netloc
        hostport = netloc.rpartition("@")[2]
        if "," in hostport or "," in parts.path:
            raise DsnError("несколько хостов")
        host = parts.hostname or ""
        port = parts.port
        query = parse_qsl(parts.query, keep_blank_values=True, strict_parsing=False)
    except ValueError:
        raise DsnError("разбор")
    result = {}
    if host:
        result["host"] = host
    if port is not None:
        result["port"] = str(port)
    db = unquote(parts.path[1:]) if parts.path.startswith("/") else ""
    if db:
        result["dbname"] = db
    for k, v in query:
        result[k] = v  # параметры строки запроса перекрывают адрес (так делает libpq)
    return result


def parse_dsn(value):
    """Словарь ключей подключения (host, port, dbname, …). DsnError — не разобрано; её текст значения не содержит."""
    if value.startswith(("postgres://", "postgresql://")):
        return _parse_url(value)
    return _parse_keyword_value(value)


# ---------------------------------------------------------------- проверка цели


def _is_local_host(host):
    if host != host.strip() or not host:
        return False
    name = host.lower()
    if name in LOCAL_NAMES:
        return True
    try:
        return ipaddress.ip_address(name) in LOCAL_IPS
    except ValueError:
        return False


def _shown(text):
    return text if SAFE_SHOWN.match(text or "") else "(не показан)"


def evaluate(value, expected_db=PROJECT_DB, name=KEY, empty_hint="ни в окружении, ни в backend/.env"):
    """(код возврата, сообщение). Сообщение никогда не содержит пароль и пользователя."""
    if value is None or value.strip() == "":
        return EXIT_BAD_VALUE, "%s не задан или пуст (%s)." % (name, empty_hint)
    try:
        d = parse_dsn(value.strip())
    except DsnError:
        return EXIT_BAD_VALUE, "не удалось разобрать %s (значение не показывается, чтобы не вывести пароль)." % name

    db_names = {d[k] for k in ("dbname", "database") if k in d}
    host = d.get("host", "")
    port = d.get("port", "")
    dbname = next(iter(db_names)) if len(db_names) == 1 else ""

    problems = []
    for forbidden in ("hostaddr", "service"):
        if forbidden in d:
            problems.append("параметр %s не допускается (он меняет адрес подключения)" % forbidden)
    if "," in host or "," in port:
        problems.append("несколько хостов или портов через запятую не допускаются")
    if not host:
        problems.append("host не указан явно")
    elif not _is_local_host(host):
        problems.append("хост не локальный")
    if not port:
        problems.append("port не указан явно")
    elif port != PROJECT_PORT:
        problems.append("порт не %s" % PROJECT_PORT)
    if len(db_names) > 1:
        problems.append("имя базы указано дважды по-разному")
    elif not dbname:
        problems.append("имя базы (dbname) не указано явно")
    elif dbname != expected_db:
        problems.append("база не %s" % expected_db)

    if not problems:
        return EXIT_OK, "база локальная: host=%s, port=%s, dbname=%s" % (_shown(host), _shown(port), _shown(dbname))
    msg = (
        "%s указывает не на локальную базу проекта: %s. Найдено: host=%s, port=%s, dbname=%s (пароль и пользователь не показываются). "
        "Нужно: host localhost, 127.0.0.1 или ::1, port %s, dbname %s (Docker-база из docker-compose.yml)."
        % (name, "; ".join(problems), _shown(host), _shown(port), _shown(dbname), PROJECT_PORT, expected_db)
    )
    return EXIT_WRONG_DB, msg


def check_database(environ, env_file):
    value, source = effective_value(environ, env_file)
    code, msg = evaluate(value)
    if code == EXIT_OK:
        return code, "%s (значение взято из: %s)" % (msg, "окружения" if source == "окружение" else "backend/.env")
    return code, msg


# ---------------------------------------------------------------- id демо-клиента


def read_demo_id(path):
    """(код, сообщение или id). Файл: строка DEMO_CLIENT_ID=<uuid>; шаблон из нулей не принимается."""
    hint = (
        "Создайте app/integration_test/demo_client.env по образцу demo_client.env.example и впишите id демо-клиента "
        "(как его узнать, см. app/README.md, «Выдача кода активации»). Клиент по имени или «первый попавшийся» не выбирается."
    )
    if not os.path.isfile(path):
        return EXIT_BAD_DEMO_ID, "нет файла с id демо-клиента. " + hint
    try:
        values = parse_env_file(path)
    except (OSError, UnicodeDecodeError):
        return EXIT_BAD_DEMO_ID, "файл с id демо-клиента не читается. " + hint
    raw = values.get("DEMO_CLIENT_ID", "").strip()
    if not raw:
        return EXIT_BAD_DEMO_ID, "в файле нет DEMO_CLIENT_ID. " + hint
    if not UUID_RE.match(raw):
        return EXIT_BAD_DEMO_ID, "DEMO_CLIENT_ID должен быть UUID вида xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx. " + hint
    if raw == NIL_UUID:
        return EXIT_BAD_DEMO_ID, "DEMO_CLIENT_ID остался шаблоном из нулей. " + hint
    return EXIT_OK, raw.lower()


def read_income_id(path):
    """(код, сообщение или id). Необязательная строка DEMO_INCOME_CLIENT_ID=<uuid> второго демо-клиента (слой 1, «Налоги» на УСН «доходы»):
    нет файла или строки — (0, ""), слой этого клиента пропускается; есть, но не UUID или шаблон из нулей — код 5."""
    if not os.path.isfile(path):
        return EXIT_OK, ""
    try:
        values = parse_env_file(path)
    except (OSError, UnicodeDecodeError):
        return EXIT_BAD_DEMO_ID, "файл с id демо-клиента не читается"
    raw = values.get("DEMO_INCOME_CLIENT_ID", "").strip()
    if not raw:
        return EXIT_OK, ""
    if not UUID_RE.match(raw):
        return EXIT_BAD_DEMO_ID, "DEMO_INCOME_CLIENT_ID должен быть UUID вида xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx (или убрать строку: слой «доходы» пропускается)"
    if raw == NIL_UUID:
        return EXIT_BAD_DEMO_ID, "DEMO_INCOME_CLIENT_ID остался шаблоном из нулей (впишите настоящий id или уберите строку)"
    return EXIT_OK, raw.lower()


def read_sales_id(path):
    """(код, сообщение или id). Необязательная строка DEMO_SALES_CLIENT_ID=<uuid> третьего демо-клиента (слой 1, «Магазины», карточка магазина и
    «Контроль» в режиме продаж баз магазинов): нет файла или строки — (0, ""), шаг пропускается; есть, но не UUID или шаблон из нулей — код 5."""
    if not os.path.isfile(path):
        return EXIT_OK, ""
    try:
        values = parse_env_file(path)
    except (OSError, UnicodeDecodeError):
        return EXIT_BAD_DEMO_ID, "файл с id демо-клиента не читается"
    raw = values.get("DEMO_SALES_CLIENT_ID", "").strip()
    if not raw:
        return EXIT_OK, ""
    if not UUID_RE.match(raw):
        return EXIT_BAD_DEMO_ID, "DEMO_SALES_CLIENT_ID должен быть UUID вида xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx (или убрать строку: шаг продаж баз пропускается)"
    if raw == NIL_UUID:
        return EXIT_BAD_DEMO_ID, "DEMO_SALES_CLIENT_ID остался шаблоном из нулей (впишите настоящий id или уберите строку)"
    return EXIT_OK, raw.lower()


# ---------------------------------------------------------------- пилот (run_on_phone.sh --pilot)


def read_pilot(path):
    """(код, сообщение, значения). Значения (dsn, client_id) только при коде 0. Сообщение не содержит ничего из значений."""
    hint = (
        "Файл настроек пилота (по умолчанию ~/ClientData/work/pilot.env, вне репозитория, права 600): PILOT_DATABASE_URL (локальная база "
        "assistant_pilot) и PILOT_CLIENT_ID (id пилотного клиента из вывода загрузчика backend/cmd/import1c). Порядок: backend/cmd/import1c/README.md."
    )
    if not os.path.isfile(path):
        return EXIT_BAD_VALUE, "нет файла настроек пилота. " + hint, None
    try:
        mode = os.stat(path).st_mode
    except OSError:
        return EXIT_BAD_VALUE, "файл настроек пилота не читается. " + hint, None
    if mode & 0o077:
        return EXIT_BAD_VALUE, "права файла настроек пилота шире 600 (в нём пароль базы): chmod 600 на этот файл.", None
    try:
        values = parse_env_file(path)
    except (OSError, UnicodeDecodeError):
        return EXIT_BAD_VALUE, "файл настроек пилота не читается. " + hint, None
    code, msg = evaluate(
        values.get(PILOT_KEY), expected_db=PILOT_DB, name=PILOT_KEY, empty_hint="в файле настроек пилота его нет"
    )
    if code != EXIT_OK:
        return code, msg + " " + hint, None
    raw = values.get(PILOT_CLIENT_KEY, "").strip()
    if not raw:
        return EXIT_BAD_DEMO_ID, "в файле настроек пилота нет PILOT_CLIENT_ID. " + hint, None
    if not UUID_RE.match(raw) or raw == NIL_UUID:
        return EXIT_BAD_DEMO_ID, "PILOT_CLIENT_ID должен быть UUID клиента пилота (не шаблон из нулей). " + hint, None
    return EXIT_OK, "база пилота локальная (%s), клиент пилота задан" % PILOT_DB, {
        "dsn": values[PILOT_KEY].strip(),
        "client_id": raw.lower(),
    }


def dsn_password(dsn):
    """Пароль из строки подключения (пустая строка, если его нет или строка не разобрана)."""
    try:
        if dsn.startswith(("postgres://", "postgresql://")):
            return urlsplit(dsn).password or ""
        return parse_dsn(dsn).get("password", "")
    except (DsnError, ValueError):
        return ""


# ---------------------------------------------------------------- командная строка


def main(argv=None, environ=None, out=None, err=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    environ = os.environ if environ is None else environ
    out = sys.stdout if out is None else out
    err = sys.stderr if err is None else err
    if not argv:
        err.write(__doc__.split("\n\n")[0] + "\n")
        return EXIT_USAGE
    cmd, rest = argv[0], argv[1:]
    if cmd == "db" and len(rest) <= 1:
        code, msg = check_database(environ, rest[0] if rest else None)
        (out if code == EXIT_OK else err).write(("    " if code == EXIT_OK else "    ОСТАНОВКА: ") + msg + "\n")
        return code
    if cmd == "demo-id" and len(rest) == 1:
        code, msg = read_demo_id(rest[0])
        if code == EXIT_OK:
            out.write(msg + "\n")
        else:
            err.write("    ОСТАНОВКА: " + msg + "\n")
        return code
    if cmd == "income-id" and len(rest) == 1:
        code, msg = read_income_id(rest[0])
        if code == EXIT_OK:
            out.write(msg + "\n")
        else:
            err.write("    ОСТАНОВКА: " + msg + "\n")
        return code
    if cmd == "sales-id" and len(rest) == 1:
        code, msg = read_sales_id(rest[0])
        if code == EXIT_OK:
            out.write(msg + "\n")
        else:
            err.write("    ОСТАНОВКА: " + msg + "\n")
        return code
    if cmd in ("pilot", "pilot-client-id", "pilot-dsn", "pilot-password") and len(rest) == 1:
        code, msg, vals = read_pilot(rest[0])
        if code != EXIT_OK:
            err.write("    ОСТАНОВКА: " + msg + "\n")
            return code
        if cmd == "pilot":
            out.write("    " + msg + "\n")
        elif cmd == "pilot-client-id":
            out.write(vals["client_id"] + "\n")
        elif cmd == "pilot-dsn":
            out.write(vals["dsn"] + "\n")
        else:
            pw = dsn_password(vals["dsn"])
            if not pw:
                return 1
            out.write(pw + "\n")
        return EXIT_OK
    err.write("неверное использование: preflight_env.py db [ENV_FILE] | demo-id FILE | income-id FILE | sales-id FILE | pilot FILE | pilot-client-id FILE | pilot-dsn FILE | pilot-password FILE\n")
    return EXIT_USAGE


if __name__ == "__main__":
    sys.exit(main())
