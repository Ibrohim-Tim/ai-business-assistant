#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Охрана полноты сокращённого CLAUDE.md: ни одно правило не потеряно.

    python3 scripts/check_claude_md.py [--base РЕВИЗИЯ]

Каждая непустая строка CLAUDE.md в ревизии --base (до сокращения) должна дословно лежать в текущем CLAUDE.md или в одном из docs/dev/*.md
(перенесённые абзацы). Кроме того, каждый файл docs/dev/*.md (кроме README.md) упомянут в CLAUDE.md. Код выхода: 0 всё на месте, 1 есть
потерянные строки или неупомянутые файлы, 2 ошибка запуска (нет ревизии, нет файла).
"""
import argparse
import glob
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
DEFAULT_BASE = "dde4ee3"  # последняя ревизия до сокращения (CLAUDE.md в ней 103 строки)
# Строки прежнего файла (номера в DEFAULT_BASE), которые обязаны остаться в самом CLAUDE.md дословно: приватность, данные клиентов, секреты,
# роли и пароль БД, активация, адрес сервера, правила коммитов и push, деплой и мутационные правила.
MUST_STAY = tuple(range(10, 21)) + (22, 23, 25, 26, 27, 28, 68, 93) + tuple(range(98, 104))


def read(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def base_text(root, rev):
    out = subprocess.run(["git", "show", "%s:CLAUDE.md" % rev], cwd=root, capture_output=True, text=True)
    if out.returncode != 0:
        raise SystemExit_("нет CLAUDE.md в ревизии %s" % rev)
    return out.stdout


class SystemExit_(Exception):
    pass


def check(old_text, new_text, docs, must_stay=MUST_STAY):
    """docs: {имя файла: текст}. Возвращает (потерянные [(номер, начало)], неупомянутые файлы, ушедшие из CLAUDE.md [(номер, начало)])."""
    own = set(new_text.split("\n"))
    haystack = set(own)
    for text in docs.values():
        haystack |= set(text.split("\n"))
    old_lines = old_text.split("\n")
    lost = [(i + 1, s[:80]) for i, s in enumerate(old_lines) if s.strip() and s not in haystack]
    moved = [(n, old_lines[n - 1][:80]) for n in must_stay if n <= len(old_lines) and old_lines[n - 1].strip() and old_lines[n - 1] not in own]
    unmentioned = sorted(name for name in docs if name != "README.md" and "docs/dev/%s" % name not in new_text)
    return lost, unmentioned, moved


def main(argv=None, root=ROOT):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--base", default=DEFAULT_BASE)
    args = ap.parse_args(argv)
    try:
        old = base_text(root, args.base)
        new = read(os.path.join(root, "CLAUDE.md"))
        docs = {os.path.basename(p): read(p) for p in sorted(glob.glob(os.path.join(root, "docs", "dev", "*.md")))}
    except (SystemExit_, OSError) as exc:
        print("ОШИБКА: %s" % exc, file=sys.stderr)
        return 2
    lost, unmentioned, moved = check(old, new, docs, MUST_STAY if args.base == DEFAULT_BASE else ())
    for n, start in moved:
        print("строка %d прежнего файла обязана остаться в CLAUDE.md дословно: %s…" % (n, start), file=sys.stderr)
    for n, start in lost:
        print("ПОТЕРЯНА строка %d прежнего файла: %s…" % (n, start), file=sys.stderr)
    for name in unmentioned:
        print("docs/dev/%s не упомянут в CLAUDE.md" % name, file=sys.stderr)
    if lost or unmentioned or moved:
        return 1
    print("всё на месте: %d строк прежнего CLAUDE.md, файлов docs/dev: %d" % (len([s for s in old.split("\n") if s.strip()]), len(docs)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
