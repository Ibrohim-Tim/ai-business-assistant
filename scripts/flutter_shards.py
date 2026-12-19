#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Разбиение тестов Flutter по параллельным частям CI (scripts/flutter_shards.json).

    python3 scripts/flutter_shards.py files SHARD    # пути тестов части (относительно app/), по одному в строке
    python3 scripts/flutter_shards.py names          # имена частей через пробел
    python3 scripts/flutter_shards.py check          # охрана: каждый тест ровно в одной части, в списках нет устаревших путей

Что считается тестом: тот же набор, что берёт `flutter test` без аргументов, то есть все файлы `*_test.dart` под app/test. Часть со значением
"*" берёт всё, что не назвала ни одна другая, поэтому новый каталог или файл тестов не теряется.
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_ROOT = os.path.abspath(os.path.join(HERE, ".."))
TEST_DIR = "test"
SUFFIX = "_test.dart"
REST = "*"


class ShardError(Exception):
    pass


def load_config(path=None):
    path = path or os.path.join(HERE, "flutter_shards.json")
    try:
        with open(path, encoding="utf-8") as fh:
            raw = json.load(fh)
    except (OSError, ValueError) as exc:
        raise ShardError("конфигурация не прочитана: %s" % exc)
    shards = raw.get("shards")
    if not isinstance(shards, dict) or not shards:
        raise ShardError("нет разбиения (shards)")
    for name, entries in shards.items():
        if not isinstance(name, str) or not name or not all(c.isalnum() or c in "-_" for c in name):
            raise ShardError("имя части %r: только буквы, цифры, - и _" % (name,))
        if not isinstance(entries, list) or not entries or not all(isinstance(e, str) and e for e in entries):
            raise ShardError("часть %s: список путей должен быть непустым списком строк" % name)
    rest = [n for n, e in shards.items() if REST in e]
    if len(rest) != 1:
        raise ShardError("ровно одна часть должна содержать \"*\" (сейчас: %s)" % (", ".join(rest) or "нет"))
    if shards[rest[0]] != [REST]:
        raise ShardError("часть %s: \"*\" не смешивается с путями" % rest[0])
    return shards


def test_files(root=DEFAULT_ROOT):
    """Все тесты, которые запускает `flutter test` без аргументов, относительно app/ (с прямыми слэшами)."""
    base = os.path.join(root, "app")
    out = []
    for dirpath, dirnames, filenames in os.walk(os.path.join(base, TEST_DIR)):
        dirnames.sort()
        for name in sorted(filenames):
            if name.endswith(SUFFIX):
                out.append(os.path.relpath(os.path.join(dirpath, name), base).replace(os.sep, "/"))
    return sorted(out)


def owns(entry, path):
    entry = entry.rstrip("/")
    return path == entry or path.startswith(entry + "/")


def assign(shards, files):
    """Часть каждого файла: {файл: [части, которые его назвали]}; файл без явной части достаётся части с «*»."""
    rest = next(n for n, e in shards.items() if e == [REST])
    result = {}
    for f in files:
        named = [n for n, entries in shards.items() if entries != [REST] and any(owns(e, f) for e in entries)]
        result[f] = named or [rest]
    return result


def shard_files(shards, files, name):
    if name not in shards:
        raise ShardError("нет части %r (есть: %s)" % (name, ", ".join(sorted(shards))))
    return [f for f, owners in assign(shards, files).items() if owners == [name]]


def check(shards, files, root=DEFAULT_ROOT):
    problems = []
    if not files:
        problems.append("в app/test нет ни одного теста: путь или шаблон поиска неверны")
    owners = assign(shards, files)
    for f, names in owners.items():
        if len(names) > 1:
            problems.append("тест %s назван сразу в частях %s" % (f, ", ".join(names)))
    for name, entries in shards.items():
        if entries == [REST]:
            continue
        for e in entries:
            path = os.path.join(root, "app", e)
            if not os.path.exists(path):
                problems.append("часть %s: пути %s больше нет (устаревшая запись)" % (name, e))
            elif not any(owns(e, f) for f in files):
                problems.append("часть %s: в %s нет ни одного теста" % (name, e))
    union = []
    for name in shards:
        union += shard_files(shards, files, name)
    if sorted(union) != sorted(files) or len(set(union)) != len(union):
        problems.append("объединение частей не равно набору тестов: потеряно %s, повторено %s" % (
            sorted(set(files) - set(union)), sorted({f for f in union if union.count(f) > 1})))
    empty = [n for n in shards if not shard_files(shards, files, n)]
    for n in empty:
        problems.append("часть %s пуста" % n)
    return problems


def main(argv=None, root=DEFAULT_ROOT, config=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    try:
        shards = load_config(config)
        files = test_files(root)
        if argv[:1] == ["names"] and len(argv) == 1:
            print(" ".join(shards))
            return 0
        if argv[:1] == ["files"] and len(argv) == 2:
            names = shard_files(shards, files, argv[1])
            if not names:
                raise ShardError("часть %s пуста" % argv[1])
            print("\n".join(names))
            return 0
        if argv == ["check"]:
            problems = check(shards, files, root)
            if problems:
                for p in problems:
                    print("ОШИБКА: " + p, file=sys.stderr)
                return 1
            counts = {n: len(shard_files(shards, files, n)) for n in shards}
            print("тестов %d, части: %s" % (len(files), ", ".join("%s %d" % kv for kv in counts.items())))
            return 0
        print(__doc__, file=sys.stderr)
        return 2
    except ShardError as exc:
        print("ОШИБКА: %s" % exc, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
