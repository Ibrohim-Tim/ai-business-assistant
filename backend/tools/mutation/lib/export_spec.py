#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Переносит группу мутантов из groups/mutate_<группа>.py в описание для единого раннера (specs/<группа>.json).

    python3 lib/export_spec.py listen --lang go --cwd backend \
        --test 'go test ./internal/config -race -count=1 -timeout 240s' > specs/listen.json

Файл группы выполняется без последнего вызова main(), из него берётся список M. Понимает два вида записи:
  (файл, "номер имя", [(было, стало[, число_вхождений])], ...)  — файл абсолютный, в конце может быть список тестов (игнорируется);
  ("номер имя", было, стало)                                     — файл один и задаётся ключом --file (относительно корня).
Первое слово имени становится id, остальное заголовком. Прежний файл группы не меняется.
"""
import argparse
import ast
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
GROUPS = os.path.join(HERE, "..", "groups")


def load_group(name):
    path = os.path.join(GROUPS, "mutate_%s.py" % name)
    with open(path, encoding="utf-8") as fh:
        tree = ast.parse(fh.read(), path)
    tree.body = [n for n in tree.body if not (isinstance(n, ast.Expr) and isinstance(n.value, ast.Call)
                                              and getattr(n.value.func, "id", "") == "main")]
    ns = {"__file__": os.path.abspath(path), "__name__": "group"}
    exec(compile(tree, path, "exec"), ns)
    return ns


def split_name(name):
    head, _, rest = name.partition(" ")
    return head, rest.strip()


def build(ns, repo_root, single_file):
    mutants = []
    for item in ns["M"]:
        if isinstance(item[0], str) and len(item) == 3 and isinstance(item[1], str) and isinstance(item[2], str) \
                and not os.path.isabs(item[0]):
            name, old, new = item
            if not single_file:
                raise SystemExit("для записи (имя, было, стало) нужен --file")
            file, edits = single_file, [(old, new, 1)]
        else:
            file, name, pairs = item[0], item[1], item[2]
            file = os.path.relpath(file, repo_root)
            edits = [(p[0], p[1], p[2] if len(p) > 2 else 1) for p in pairs]
        mid, title = split_name(name)
        mutants.append({"id": mid, "title": title, "file": file,
                        "edits": [{"old": o, "new": n, "count": c} for o, n, c in edits]})
    return mutants


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("group")
    ap.add_argument("--lang", default="go")
    ap.add_argument("--cwd", default="backend")
    ap.add_argument("--test", required=True)
    ap.add_argument("--file", help="файл для записей вида (имя, было, стало), относительно корня репозитория")
    ap.add_argument("--title")
    args = ap.parse_args(argv)
    repo_root = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
    ns = load_group(args.group)
    spec = {"name": args.group, "title": args.title or "Группа %s" % args.group, "lang": args.lang, "cwd": args.cwd,
            "test": args.test, "mutants": build(ns, repo_root, args.file)}
    json.dump(spec, sys.stdout, ensure_ascii=False, indent=1)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
