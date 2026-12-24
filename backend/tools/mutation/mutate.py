#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Единый раннер мутаций для Go, Dart, bash и Python.

Читает описание группы (JSON, каталог specs/), делает КОПИЮ репозитория во временном каталоге, по очереди применяет правки мутантов к
файлам копии, запускает заданную команду тестов, возвращает файл и записывает результат: убит, выжил, эквивалент (с причиной),
не компилируется. Рабочее дерево репозитория не меняется вообще (в конце проверяется по хэшам), поэтому Ctrl-C или падение раннера
не могут оставить в нём мутанта, а исходники можно править во время долгого прогона.

    python3 backend/tools/mutation/mutate.py backend/tools/mutation/specs/listen.json
    python3 backend/tools/mutation/mutate.py SPEC --dry          # только проверить шаблоны и id, ничего не запускать
    python3 backend/tools/mutation/mutate.py SPEC --only L1,L5   # выбранные мутанты
    python3 backend/tools/mutation/mutate.py SPEC --record       # дописать итог в equivalents.md

Коды выхода: 0 — все мутанты убиты или объявлены эквивалентами; 1 — есть выжившие без объяснения, таймауты, устаревший эквивалент
или красный базовый прогон; 2 — ошибка описания (шаблон не найден, неизвестный id, пустая команда): до любых изменений и прогонов.
Формат описания и правила: README.md в этом каталоге, раздел «Единый раннер».
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time

import gocache

KILLED, SURVIVED, EQUIVALENT, INVALID, TIMEOUT = "убит", "выжил", "эквивалент", "не компилируется", "таймаут"

# Что отличает языки: как узнать, что мутант не собирается, и как отличить «тесты поймали» от «упало что-то ещё».
#  kill=go    — как в прежних раннерах групп: код выхода не ноль И в выводе есть строка, начинающаяся с «--- FAIL» или «panic»;
#  kill=exit  — достаточно ненулевого кода выхода.
# {file} в build — путь изменённого файла относительно cwd описания. extra — что копируется из рабочего дерева сверх файлов git
# (то, что git не хранит, а тестам нужно); link — что подключается ссылкой (секреты не копируются).
PRESETS = {
    "go": {"build": "go vet ./...", "kill": "go", "extra": [], "link": ["backend/.env"]},
    "dart": {
        "build": "dart analyze --no-fatal-warnings {file}",
        "kill": "exit",
        "extra": [
            "app/.dart_tool/package_config.json",
            "app/.dart_tool/package_graph.json",
            "app/.dart_tool/version",
            "app/.flutter-plugins-dependencies",
        ],
        "link": [],
    },
    "bash": {"build": "bash -n {file}", "kill": "exit", "extra": [], "link": ["backend/.env"]},
    "python": {
        "build": "python3 -I -c 'import ast,sys; ast.parse(open(sys.argv[1], encoding=\"utf-8\").read())' {file}",
        "kill": "exit",
        "extra": [],
        "link": [],
    },
    "generic": {"build": None, "kill": "exit", "extra": [], "link": []},
}

# Начала строк, которыми тестовые раннеры сообщают о падении: для вывода причины мутанта (на решение «убит» не влияют).
FAIL_MARKS = ("❌", "[E]", "FAIL:", "FAIL ", "--- FAIL", "ERROR:", "AssertionError", "Traceback", "Unhandled exception")

DEFAULT_TIMEOUT = 1800
EQUIVALENTS_REL = "backend/tools/mutation/equivalents.md"


def say(message=""):
    print(message, flush=True)


class SpecError(Exception):
    """Описание группы неверно: выход с кодом 2 до изменений и прогонов."""


# ---------------------------------------------------------------- описание

def load_spec(path):
    try:
        with open(path, encoding="utf-8") as fh:
            raw = json.load(fh)
    except (OSError, ValueError) as exc:
        raise SpecError("описание не прочитано: %s" % exc)
    return normalize_spec(raw)


def normalize_spec(raw):
    if not isinstance(raw, dict):
        raise SpecError("описание должно быть объектом JSON")
    lang = raw.get("lang", "generic")
    if lang not in PRESETS:
        raise SpecError("неизвестный язык %r (есть: %s)" % (lang, ", ".join(sorted(PRESETS))))
    preset = PRESETS[lang]
    name = raw.get("name")
    if not isinstance(name, str) or not name.strip():
        raise SpecError("нет имени группы (name)")
    test = raw.get("test")
    if not isinstance(test, str) or not test.strip():
        raise SpecError("нет команды тестов (test)")
    cwd = raw.get("cwd", ".")
    if not isinstance(cwd, str) or os.path.isabs(cwd) or ".." in cwd.split("/"):
        raise SpecError("cwd должен быть относительным путём внутри репозитория")
    kill = raw.get("kill", preset["kill"])
    if kill not in ("go", "exit"):
        raise SpecError("kill: go или exit")
    spec = {
        "name": name.strip(),
        "title": raw.get("title", name),
        "lang": lang,
        "cwd": cwd,
        "test": test,
        "build": raw.get("build", preset["build"]),
        "kill": kill,
        "timeout": int(raw.get("timeout", DEFAULT_TIMEOUT)),
        "extra": list(raw.get("extra", preset["extra"])),
        "link": list(raw.get("link", preset["link"])),
        "git_init": bool(raw.get("git_init", False)),
        "isolated_db": bool(raw.get("isolated_db", False)),
        "mutants": [],
    }
    mutants = raw.get("mutants")
    if not isinstance(mutants, list) or not mutants:
        raise SpecError("нет мутантов (mutants)")
    seen = set()
    for i, m in enumerate(mutants):
        if not isinstance(m, dict):
            raise SpecError("мутант №%d: не объект" % (i + 1))
        mid = m.get("id")
        if not isinstance(mid, str) or not mid.strip() or any(c.isspace() for c in mid):
            raise SpecError("мутант №%d: id должен быть непустой строкой без пробелов" % (i + 1))
        if mid in seen:
            raise SpecError("id %s встречается дважды" % mid)
        seen.add(mid)
        file = m.get("file")
        if not isinstance(file, str) or not file or os.path.isabs(file) or ".." in file.split("/"):
            raise SpecError("%s: file должен быть относительным путём внутри репозитория" % mid)
        edits = m.get("edits")
        if not isinstance(edits, list) or not edits:
            raise SpecError("%s: нет правок (edits)" % mid)
        norm_edits = []
        for e in edits:
            if not isinstance(e, dict) or not isinstance(e.get("old"), str) or not isinstance(e.get("new"), str) or not e["old"]:
                raise SpecError("%s: правка должна содержать old (непустая строка) и new" % mid)
            if e["old"] == e["new"]:
                raise SpecError("%s: правка ничего не меняет (old равно new)" % mid)
            count = e.get("count", 1)
            if not isinstance(count, int) or count < 1:
                raise SpecError("%s: count должен быть целым не меньше 1" % mid)
            norm_edits.append({"old": e["old"], "new": e["new"], "count": count})
        eq = m.get("equivalent")
        if eq is not None and (not isinstance(eq, str) or not eq.strip()):
            raise SpecError("%s: equivalent должен быть непустой причиной" % mid)
        spec["mutants"].append({
            "id": mid,
            "title": str(m.get("title", "")),
            "file": file,
            "edits": norm_edits,
            "test": m.get("test"),
            "equivalent": eq.strip() if isinstance(eq, str) else None,
        })
    return spec


def apply_edits(text, edits, mid="?"):
    """Применяет правки по очереди; число вхождений каждого «было» проверяется на тексте после прошлых правок."""
    for e in edits:
        found = text.count(e["old"])
        if found != e["count"]:
            raise SpecError("%s: шаблон найден %d раз, ожидалось %d: %r" % (mid, found, e["count"], e["old"][:70]))
        text = text.replace(e["old"], e["new"])
    return text


def check_templates(spec, root, only=None):
    """Проверка без запуска и без изменений: файлы есть, шаблоны находятся ровно столько раз, сколько заявлено."""
    cache = {}
    for m in spec["mutants"]:
        if only is not None and m["id"] not in only:
            continue
        path = os.path.join(root, m["file"])
        if m["file"] not in cache:
            try:
                with open(path, encoding="utf-8") as fh:
                    cache[m["file"]] = fh.read()
            except OSError:
                raise SpecError("%s: файл %s не найден" % (m["id"], m["file"]))
        apply_edits(cache[m["file"]], m["edits"], m["id"])


# ---------------------------------------------------------------- копия

def git_files(root):
    out = subprocess.run(["git", "ls-files", "-co", "--exclude-standard", "-z"], cwd=root, capture_output=True)
    if out.returncode != 0:
        raise SpecError("не удалось получить список файлов git: %s" % out.stderr.decode("utf-8", "replace").strip()[:120])
    return [p for p in out.stdout.decode("utf-8").split("\0") if p]


def make_copy(root, spec, dest):
    for rel in git_files(root):
        src = os.path.join(root, rel)
        dst = os.path.join(dest, rel)
        if os.path.islink(src):
            if not os.path.exists(src):
                continue
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(src, dst)  # ссылка из git копируется содержимым: рабочая копия самодостаточна
        elif os.path.isfile(src):
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(src, dst)
    for rel in spec["extra"]:
        src = os.path.join(root, rel)
        if os.path.isdir(src):
            shutil.copytree(src, os.path.join(dest, rel), symlinks=True, dirs_exist_ok=True)
        elif os.path.isfile(src):
            os.makedirs(os.path.dirname(os.path.join(dest, rel)), exist_ok=True)
            shutil.copy2(src, os.path.join(dest, rel))
    for rel in spec["link"]:
        src = os.path.join(root, rel)
        if os.path.exists(src):
            dst = os.path.join(dest, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            if not os.path.lexists(dst):
                os.symlink(os.path.abspath(src), dst)
    if spec["git_init"]:
        subprocess.run(["git", "init", "-q"], cwd=dest, capture_output=True)


def digest(path):
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        h.update(fh.read())
    return h.hexdigest()


# ---------------------------------------------------------------- временная база для мутантов, меняющих схему

# Мутанты моделей (теги gorm, CHECK-ограничения) перестраивают схему базы, в которую ходят тесты, и оставляют её в состоянии последнего мутанта.
# Группа с "isolated_db": true гоняет все свои тесты в отдельной временной базе (имя на _test, её требует testutil), которая создаётся перед
# запуском тестов и удаляется после, при любом исходе. Свежая база нужна на КАЖДЫЙ запуск (базовый и каждого мутанта): AutoMigrate не снимает
# ограничение, которого в модели больше нет, и мутант «без CHECK» выжил бы на базе, уже мигрированной чистым кодом. Общая тестовая база не
# затрагивается. Если временную базу создать нельзя, запуск тестов не выполняется и прогон не начинается: падать обратно на общую базу нельзя.

DB_CONTAINER = "assistant-db"
DB_ADMIN_USER = "assistant"
SCRATCH_PREFIX = "mut_"


def read_env_value(path, key):
    """Значение key из файла .env (без кавычек); None, если файла или ключа нет. Значение наружу не печатается."""
    try:
        with open(path, encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if line.startswith(key + "="):
                    v = line[len(key) + 1:].strip()
                    if len(v) >= 2 and v[0] == v[-1] and v[0] in "'\"":
                        v = v[1:-1]
                    return v
    except OSError:
        return None
    return None


def base_test_dsn(root):
    return os.environ.get("TEST_DATABASE_URL") or read_env_value(os.path.join(root, "backend", ".env"), "TEST_DATABASE_URL")


def scratch_dsn(base, name):
    """Строка подключения к базе name вместо базы base (формат ключ=значение или URL). SpecError, если имени базы в строке нет."""
    if re.search(r"(^|\s)dbname=\S+", base):
        return re.sub(r"(^|\s)dbname=\S+", lambda m: m.group(1) + "dbname=" + name, base, count=1)
    m = re.match(r"^(\w+://[^/]*/)([^?]+)(\?.*)?$", base)
    if m:
        return m.group(1) + name + (m.group(3) or "")
    raise SpecError("в TEST_DATABASE_URL не найдено имя базы")


def scratch_name():
    return "%s%s_test" % (SCRATCH_PREFIX, os.urandom(4).hex())


def db_admin(sql, container=None, user=None):
    """Выполняет SQL от администратора базы внутри контейнера; (код, вывод). Пароль не нужен: вход по сокету контейнера."""
    cmd = ["docker", "exec", container or os.environ.get("MUTATE_DB_CONTAINER", DB_CONTAINER), "psql",
           "-U", user or os.environ.get("MUTATE_DB_ADMIN_USER", DB_ADMIN_USER), "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-Atc", sql]
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return 1, str(exc)
    return proc.returncode, (proc.stdout + proc.stderr).strip()


def create_scratch_db(root, log=say, admin=None):
    """Создаёт временную базу; возвращает (имя, TEST_DATABASE_URL для тестов). SpecError с причиной, если не вышло."""
    admin = admin or db_admin
    base = base_test_dsn(root)
    if not base:
        raise SpecError("isolated_db: нет TEST_DATABASE_URL (окружение или backend/.env)")
    owner = None
    m = re.search(r"(^|\s)user=(\S+)", base)
    if m:
        owner = m.group(2)
    if not owner or not re.fullmatch(r"[A-Za-z0-9_]+", owner):
        raise SpecError("isolated_db: в TEST_DATABASE_URL не найден безопасный user для владельца базы")
    name = scratch_name()
    code, out = admin('CREATE DATABASE %s OWNER %s' % (name, owner))
    if code != 0:
        raise SpecError("isolated_db: временная база не создана (%s)" % (out.splitlines()[-1] if out else "нет ответа"))
    log("временная база для тестов: %s" % name)
    return name, scratch_dsn(base, name)


def drop_scratch_db(name, log=say, admin=None):
    """Удаляет временную базу; только имена с нашим префиксом и суффиксом _test. Ошибка не роняет прогон, но печатается."""
    admin = admin or db_admin
    if not re.fullmatch(re.escape(SCRATCH_PREFIX) + r"[0-9a-f]{8}_test", name):
        log("ОШИБКА: отказ удалять базу с чужим именем")
        return False
    code, out = admin("DROP DATABASE IF EXISTS %s WITH (FORCE)" % name)
    if code != 0:
        log("ПРЕДУПРЕЖДЕНИЕ: временная база %s не удалена: %s" % (name, out.splitlines()[-1] if out else "нет ответа"))
        return False
    return True


# ---------------------------------------------------------------- запуск

class Runner:
    def __init__(self, spec, root, workdir, log=say, env=None):
        self.spec = spec
        self.extra_env = dict(env or {})
        self.root = root
        self.work = workdir
        self.log = log
        self.cwd = os.path.join(workdir, spec["cwd"])
        self.current = None  # Popen текущей команды: нужен обработчику сигналов

    def sh(self, cmd, timeout):
        """Команда через bash -c в рабочей копии; возвращает (код, вывод, таймаут?). Дети в своей группе процессов."""
        # Без байт-кода Python: мутант той же длины, записанный в ту же секунду, иначе подхватил бы прежний .pyc (проверка по mtime и размеру).
        env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1", **self.extra_env)
        proc = subprocess.Popen(["bash", "-c", cmd], cwd=self.cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                text=True, errors="replace", start_new_session=True, env=env)
        self.current = proc
        try:
            out, _ = proc.communicate(timeout=timeout)
            return proc.returncode, out or "", False
        except subprocess.TimeoutExpired:
            self.kill_group(proc)
            out, _ = proc.communicate()
            return 124, out or "", True
        finally:
            self.current = None

    @staticmethod
    def kill_group(proc):
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass

    def caught(self, code, out):
        """Поймали ли тесты мутанта; вторым значением первая строка с причиной."""
        lines = out.splitlines()
        if self.spec["kill"] == "go":
            first = next((l for l in lines if l.startswith("--- FAIL") or l.startswith("panic")), "")
            return (code != 0 and bool(first)), first
        # Причина: первая строка о падении (flutter test, unittest, go), иначе последняя непустая.
        first = next((l.strip() for l in lines if l.strip().startswith(FAIL_MARKS)), "")
        return code != 0, first or next((l.strip() for l in reversed(lines) if l.strip()), "")

    def build_failed(self, mutant):
        build = self.spec["build"]
        if not build:
            return None
        rel = os.path.relpath(os.path.join(self.work, mutant["file"]), self.cwd)
        code, out, _ = self.sh(build.replace("{file}", shlex.quote(rel)), self.spec["timeout"])
        if code == 0:
            return None
        why = next((l.strip() for l in out.splitlines() if l.strip() and (".go:" in l or "error" in l.lower() or "rror:" in l)), "")
        return why or next((l.strip() for l in out.splitlines() if l.strip()), "сборка не прошла")

    def run_tests(self, cmd):
        """Запуск тестов; у группы с isolated_db в свежей временной базе, которая удаляется сразу после запуска."""
        if not self.spec["isolated_db"]:
            return self.sh(cmd, self.spec["timeout"])
        name, dsn = create_scratch_db(self.root, lambda m: None)  # SpecError прерывает прогон: код возврата «нет базы» нельзя принять за «убит»
        self.extra_env["TEST_DATABASE_URL"] = dsn
        try:
            return self.sh(cmd, self.spec["timeout"])
        finally:
            self.extra_env.pop("TEST_DATABASE_URL", None)
            drop_scratch_db(name, self.log)

    def baseline(self):
        code, out, timed_out = self.run_tests(self.spec["test"])
        return code == 0 and not timed_out, out

    def run_mutant(self, mutant, original):
        started = time.time()
        path = os.path.join(self.work, mutant["file"])
        mutated = apply_edits(original, mutant["edits"], mutant["id"])
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(mutated)
        try:
            why = self.build_failed(mutant)
            if why is not None:
                return result(mutant, INVALID, why, started)
            cmd = mutant["test"] or self.spec["test"]
            code, out, timed_out = self.run_tests(cmd)
            if timed_out:
                return result(mutant, TIMEOUT, "тесты не уложились в %d с" % self.spec["timeout"], started)
            caught, first = self.caught(code, out)
            if caught:
                return result(mutant, KILLED, first, started)
            return result(mutant, SURVIVED, first or ("тесты прошли, код %d" % code), started)
        finally:
            with open(path, "w", encoding="utf-8") as fh:
                fh.write(original)


def result(mutant, status, detail, started):
    return {"id": mutant["id"], "title": mutant["title"], "file": mutant["file"], "status": status,
            "detail": detail[:200], "seconds": round(time.time() - started, 1), "equivalent": mutant["equivalent"]}


def classify(res):
    """Итоговый статус с учётом заявленного эквивалента: выживший с причиной — эквивалент; убитый с причиной — устаревшая запись."""
    if res["status"] == SURVIVED and res["equivalent"]:
        return EQUIVALENT
    return res["status"]


TRIM_EVERY = 10  # мутантов между проверками размера кэша сборки


def run_group(spec, root, only=None, log=say, keep=False, tmp_base=None):
    """Весь прогон. Возвращает (код выхода, список результатов). Рабочее дерево root не меняется.

    Прогон идёт с постоянным отдельным кэшем сборки Go (gocache.py): каждый мутант пересобирает пакеты, и общий кэш
    (`go env GOCACHE`) от мутаций разрастался до десятков ГиБ. Каталог свой у мутаций, вне репозитория; размер ограничен
    (MUTATION_GOCACHE_MAX_GB), лишнее самое старое удаляется в начале, каждые TRIM_EVERY мутантов и в конце при любом исходе.
    GOCACHE вызывающего на время прогона заменяется и потом возвращается. Не используется с MUTATION_KEEP_GOCACHE (кэш
    вызывающего остаётся как есть). Нельзя подготовить каталог или неверен лимит: прогон не начинается (код 2), на общий кэш
    раннер не откатывается."""
    if os.environ.get("MUTATION_KEEP_GOCACHE"):
        return _run_group(spec, root, only, log, keep, tmp_base, None)
    try:
        guard = gocache.Guard()
    except gocache.CacheError as exc:
        log("ОШИБКА: кэш сборки Go мутаций не подготовлен: %s; прогон не начат, общий кэш не используется" % exc)
        return 2, []
    previous = os.environ.get("GOCACHE")
    os.environ["GOCACHE"] = guard.path
    try:
        guard_trim(guard, log)
        return _run_group(spec, root, only, log, keep, tmp_base, guard)
    finally:
        if previous is None:
            os.environ.pop("GOCACHE", None)
        else:
            os.environ["GOCACHE"] = previous
        guard_trim(guard, log)
        guard.close()


def guard_trim(guard, log):
    """Подрезка кэша с записью в журнал только тогда, когда что-то удалено или подрезка пропущена."""
    try:
        result = guard.trim()
    except OSError as exc:
        log("кэш сборки Go: подрезка не удалась (%s)" % (exc.strerror or exc))
        return
    if result is None:
        log("кэш сборки Go: подрезка пропущена, его сейчас использует другой прогон")
    elif result[0] != result[1]:
        log("кэш сборки Go: %d МиБ → %d МиБ (лимит %d МиБ)" % (result[0] // gocache.MIB, result[1] // gocache.MIB, guard.limit // gocache.MIB))


def _run_group(spec, root, only, log, keep, tmp_base, guard):
    mutants = [m for m in spec["mutants"] if only is None or m["id"] in only]
    watched = sorted({m["file"] for m in mutants})
    before = {f: digest(os.path.join(root, f)) for f in watched}
    if spec["isolated_db"]:
        try:
            probe_name, _ = create_scratch_db(root, lambda m: None)  # проверка заранее: нет базы или прав, тогда прогон не начинается
        except SpecError as exc:
            log("ОШИБКА ОПИСАНИЯ: %s" % exc)
            return 2, []
        drop_scratch_db(probe_name, log)
    work = tempfile.mkdtemp(prefix="mutate-", dir=tmp_base)
    runner = Runner(spec, root, work, log)
    old_handlers = {}

    def on_signal(signum, _frame):
        if runner.current is not None:
            runner.kill_group(runner.current)
        raise KeyboardInterrupt

    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            old_handlers[sig] = signal.signal(sig, on_signal)
        except ValueError:  # не главный поток
            pass
    results = []
    try:
        make_copy(root, spec, work)
        log("копия рабочего дерева: %s" % work)
        ok, out = runner.baseline()
        if not ok:
            log("базовые тесты красные: мутации не запускались")
            tail = [l for l in out.splitlines() if l.strip()][-8:]
            for l in tail:
                log("    " + l)
            return 1, results
        originals = {}
        for m in mutants:
            if m["file"] not in originals:
                with open(os.path.join(work, m["file"]), encoding="utf-8") as fh:
                    originals[m["file"]] = fh.read()
            res = runner.run_mutant(m, originals[m["file"]])
            res["final"] = classify(res)
            if res["final"] == KILLED and m["equivalent"]:
                res["stale"] = True
            results.append(res)
            log(format_line(res))
            if guard is not None and len(results) % TRIM_EVERY == 0:
                guard_trim(guard, log)
    except KeyboardInterrupt:
        log("прервано: рабочее дерево не менялось, копия удалена")
        return 130, results
    except SpecError as exc:
        log("ОШИБКА ОПИСАНИЯ: %s" % exc)
        return 2, results
    finally:
        for sig, handler in old_handlers.items():
            signal.signal(sig, handler)
        if not keep:
            shutil.rmtree(work, ignore_errors=True)
    after = {f: digest(os.path.join(root, f)) for f in watched}
    if before != after:
        log("ОШИБКА: файлы рабочего дерева изменились во время прогона")
        return 1, results
    return exit_code(results), results


def exit_code(results):
    for r in results:
        if r["final"] in (SURVIVED, TIMEOUT) or r.get("stale"):
            return 1
    return 0


# ---------------------------------------------------------------- вывод и журнал

LABEL = {KILLED: "УБИТ", SURVIVED: "ВЫЖИЛ — РАЗОБРАТЬ", EQUIVALENT: "ЭКВИВАЛЕНТ", INVALID: "НЕ КОМПИЛИРУЕТСЯ", TIMEOUT: "ТАЙМАУТ — РАЗОБРАТЬ"}


def format_line(res):
    label = LABEL[res["final"]]
    if res.get("stale"):
        label = "УБИТ, НО ЗАЯВЛЕН ЭКВИВАЛЕНТОМ — ПЕРЕСМОТРЕТЬ"
    text = "%-26s %s %s" % (label, res["id"], res["title"])
    if res["final"] == EQUIVALENT:
        text += ": " + res["equivalent"]
    elif res["detail"]:
        text += ": " + res["detail"]
    return text


def summary(spec, results):
    counts = {}
    for r in results:
        counts[r["final"]] = counts.get(r["final"], 0) + 1
    return counts


def print_summary(spec, results, log=say):
    counts = summary(spec, results)
    log("")
    log("%s (%s): всего %d" % (spec["name"], spec["lang"], len(results)))
    for status in (KILLED, EQUIVALENT, INVALID, SURVIVED, TIMEOUT):
        if counts.get(status):
            log("  %-18s %d" % (status, counts[status]))
    stale = [r["id"] for r in results if r.get("stale")]
    if stale:
        log("  заявлены эквивалентами, но убиты: %s" % ", ".join(stale))
    bad = [r["id"] for r in results if r["final"] in (SURVIVED, TIMEOUT)]
    if bad:
        log("  разобрать: %s" % ", ".join(bad))


def record_block(spec, results, today):
    counts = summary(spec, results)
    parts = ["%s %d" % (lang_word(spec["lang"]), len(results))]
    detail = []
    if counts.get(KILLED):
        detail.append("убито %d" % counts[KILLED])
    if counts.get(INVALID):
        detail.append("не компилируются %d" % counts[INVALID])
    if counts.get(EQUIVALENT):
        detail.append("эквивалентов %d" % counts[EQUIVALENT])
    if counts.get(SURVIVED):
        detail.append("выжило без объяснения %d" % counts[SURVIVED])
    if counts.get(TIMEOUT):
        detail.append("таймаутов %d" % counts[TIMEOUT])
    line = "**%s (%s), единый раннер `mutate.py`, копия вне репозитория:** %s (%s)." % (
        spec["title"], today, parts[0], ", ".join(detail))
    eq = [r for r in results if r["final"] == EQUIVALENT]
    if eq:
        line += "\nЭквиваленты (%d): " % len(eq) + " ".join("**%s** `%s`: %s." % (r["id"], r["file"], r["equivalent"].rstrip(".")) for r in eq)
    bad = [r for r in results if r["final"] in (SURVIVED, TIMEOUT)]
    if bad:
        line += "\nНе разобраны (%d): " % len(bad) + ", ".join("**%s** %s" % (r["id"], r["title"]) for r in bad) + "."
    return line


def lang_word(lang):
    return {"go": "Go", "dart": "Dart", "bash": "bash", "python": "Python", "generic": "прочие"}[lang]


def record(spec, results, root, today=None):
    """Дописывает итог в equivalents.md; повторный прогон той же группы в тот же день заменяет прежний блок."""
    today = today or datetime.date.today().isoformat()
    path = os.path.join(root, EQUIVALENTS_REL)
    marker = "<!-- mutate:%s %s -->" % (spec["name"], today)
    block = marker + "\n" + record_block(spec, results, today)
    try:
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
    except OSError:
        raise SpecError("журнал %s не найден" % EQUIVALENTS_REL)
    if marker in text:
        start = text.index(marker)
        end = text.find("\n\n", start)
        text = text[:start] + block + (text[end:] if end != -1 else "\n")
    else:
        text = text.rstrip("\n") + "\n\n" + block + "\n"
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(text)
    return path


# ---------------------------------------------------------------- командная строка

def find_root(start):
    out = subprocess.run(["git", "rev-parse", "--show-toplevel"], cwd=start, capture_output=True, text=True)
    if out.returncode != 0:
        raise SpecError("каталог не внутри репозитория git")
    return out.stdout.strip()


def main(argv=None):
    ap = argparse.ArgumentParser(description="Единый раннер мутаций (Go, Dart, bash, Python)")
    ap.add_argument("spec", help="файл описания группы (JSON)")
    ap.add_argument("--root", help="корень репозитория (по умолчанию тот, где лежит описание)")
    ap.add_argument("--only", help="id мутантов через запятую")
    ap.add_argument("--dry", action="store_true", help="проверить шаблоны и id, ничего не запускать")
    ap.add_argument("--list", action="store_true", help="напечатать id мутантов")
    ap.add_argument("--record", action="store_true", help="дописать итог в equivalents.md")
    ap.add_argument("--keep", action="store_true", help="не удалять рабочую копию")
    args = ap.parse_args(argv)
    try:
        spec = load_spec(args.spec)
        root = os.path.abspath(args.root) if args.root else find_root(os.path.dirname(os.path.abspath(args.spec)))
        only = None
        if args.only:
            only = [x.strip() for x in args.only.split(",") if x.strip()]
            known = {m["id"] for m in spec["mutants"]}
            unknown = [x for x in only if x not in known]
            if unknown:
                raise SpecError("неизвестные id: %s" % ", ".join(unknown))
            only = set(only)
        if args.list:
            for m in spec["mutants"]:
                print("%s %s" % (m["id"], m["title"]))
            return 0
        check_templates(spec, root, only)
        if args.dry:
            n = len(spec["mutants"]) if only is None else len(only)
            print("шаблоны найдены: %d мутантов, файлы не менялись" % n)
            return 0
        code, results = run_group(spec, root, only, keep=args.keep)
        if results:
            print_summary(spec, results)
        if args.record and results and code in (0, 1) and only is None:
            print("журнал: %s" % record(spec, results, root))
        elif args.record and only is not None:
            print("журнал не дописан: прогон выборочный (--only)")
        return code
    except SpecError as exc:
        print("ОШИБКА ОПИСАНИЯ: %s" % exc, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
