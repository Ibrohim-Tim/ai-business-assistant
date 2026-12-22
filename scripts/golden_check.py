#!/usr/bin/env python3
"""Охрана эталонных сценариев (backend/internal/golden/scenarios, docs/design/golden-clients.md, §3).

Ожидаемые числа эталонов нельзя молча подогнать под код. Каталог сценариев хранит MANIFEST.sha256 (sha256 каждого файла сценариев) и журнал
изменений CHANGES.md. Менять эталон можно только явной командой `update --reason "…"`: она пересчитывает манифест и дописывает в журнал запись
с датой, списком изменённых файлов (короткие отпечатки до и после), причиной и отпечатком нового манифеста.

  python3 scripts/golden_check.py check                     проверка: файлы равны манифесту, журнал заканчивается записью про этот манифест
  python3 scripts/golden_check.py check --range A..B        то же и: если в диапазоне git менялись файлы сценариев, менялся и CHANGES.md
  python3 scripts/golden_check.py update --reason "…"       принять изменения файлов сценариев (причина обязательна, не короче 15 символов)

Коды возврата: 0 всё сходится, 1 есть расхождение (находки по именам файлов, значения файлов не печатаются), 2 ошибка запуска.
"""
import argparse
import datetime
import hashlib
import os
import re
import subprocess
import sys

DEFAULT_ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "backend", "internal", "golden", "scenarios")
MANIFEST = "MANIFEST.sha256"
CHANGES = "CHANGES.md"
EXEMPT = {MANIFEST, CHANGES, ".DS_Store"}
MIN_REASON = 15
DIGEST_RE = re.compile(r"^- Манифест: sha256 ([0-9a-f]{64})\s*$", re.M)
REASON_RE = re.compile(r"^- Причина: (.+\S)\s*$", re.M)
LINE_RE = re.compile(r"^([0-9a-f]{64})  (\S.*)$")


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def sha256_file(path):
    with open(path, "rb") as f:
        return sha256_bytes(f.read())


def scan(root):
    """Файлы сценариев: относительный путь (с «/») -> sha256."""
    out = {}
    for base, dirs, files in os.walk(root):
        dirs.sort()
        for name in sorted(files):
            full = os.path.join(base, name)
            rel = os.path.relpath(full, root).replace(os.sep, "/")
            if rel in EXEMPT or name in EXEMPT:
                continue
            out[rel] = sha256_file(full)
    return out


def render(files):
    return "".join("%s  %s\n" % (files[p], p) for p in sorted(files))


def read_manifest(root):
    path = os.path.join(root, MANIFEST)
    if not os.path.isfile(path):
        return None
    out = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line:
                continue
            m = LINE_RE.match(line)
            if not m:
                raise ValueError("строка манифеста не разобрана")
            out[m.group(2)] = m.group(1)
    return out


def last_entry(root):
    path = os.path.join(root, CHANGES)
    if not os.path.isfile(path):
        return None
    with open(path, encoding="utf-8") as f:
        text = f.read()
    parts = re.split(r"^## ", text, flags=re.M)
    return ("## " + parts[-1]) if len(parts) > 1 else None


def problems(root):
    found = []
    try:
        listed = read_manifest(root)
    except ValueError as e:
        return [str(e)]
    if listed is None:
        return ["нет %s: эталоны не защищены (python3 scripts/golden_check.py update --reason …)" % MANIFEST]
    actual = scan(root)
    for p in sorted(set(listed) | set(actual)):
        if p not in actual:
            found.append("файл из манифеста удалён: %s" % p)
        elif p not in listed:
            found.append("файл не внесён в манифест: %s" % p)
        elif listed[p] != actual[p]:
            found.append("файл изменён без записи в журнал: %s" % p)
    entry = last_entry(root)
    if entry is None:
        found.append("в %s нет ни одной записи" % CHANGES)
        return found
    with open(os.path.join(root, MANIFEST), "rb") as f:
        digest = sha256_bytes(f.read())
    m = DIGEST_RE.findall(entry)
    if not m or m[-1] != digest:
        found.append("последняя запись %s не относится к текущему манифесту (манифест правили не через update)" % CHANGES)
    if not REASON_RE.search(entry):
        found.append("в последней записи %s нет причины" % CHANGES)
    return found


def changed_in_range(rng, root):
    top = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True, cwd=root)
    if top.returncode != 0:
        raise RuntimeError("не git-репозиторий")
    top_dir = os.path.realpath(top.stdout.strip())
    rel_root = os.path.relpath(os.path.realpath(root), top_dir).replace(os.sep, "/")
    out = subprocess.run(["git", "diff", "--name-only", rng], capture_output=True, text=True, cwd=top_dir)
    if out.returncode != 0:
        raise RuntimeError("git diff %s не удался" % rng)
    return [p for p in out.stdout.split("\n") if p.startswith(rel_root + "/")], rel_root


def check(root, rng):
    found = problems(root)
    if rng:
        try:
            paths, rel_root = changed_in_range(rng, root)
        except RuntimeError as e:
            print("ошибка: %s" % e, file=sys.stderr)
            return 2
        names = {p[len(rel_root) + 1:] for p in paths}
        touched = sorted(n for n in names if n not in EXEMPT)
        if touched and CHANGES not in names:
            found.append("в диапазоне %s менялись файлы эталонов (%s), а %s нет" % (rng, ", ".join(touched[:5]), CHANGES))
        if touched and MANIFEST not in names:
            found.append("в диапазоне %s менялись файлы эталонов, а %s нет" % (rng, MANIFEST))
    if found:
        print("ЭТАЛОНЫ: расхождения (%d):" % len(found))
        for f in found:
            print("  - " + f)
        return 1
    print("эталоны: файлов %d, манифест и журнал сходятся" % len(scan(root)))
    return 0


def update(root, reason, today):
    reason = " ".join((reason or "").split())
    if len(reason) < MIN_REASON:
        print("отказ: причина обязательна, не короче %d символов (--reason \"…\")" % MIN_REASON, file=sys.stderr)
        return 2
    try:
        old = read_manifest(root) or {}
    except ValueError as e:
        print("ошибка: %s" % e, file=sys.stderr)
        return 2
    new = scan(root)
    if not new:
        print("отказ: в %s нет файлов сценариев" % root, file=sys.stderr)
        return 2
    if old == new and last_entry(root) is not None and not problems(root):
        print("ничего не изменилось: манифест и журнал не тронуты")
        return 0
    lines = []
    for p in sorted(set(old) | set(new)):
        if p not in old:
            lines.append("добавлен %s (%s)" % (p, new[p][:8]))
        elif p not in new:
            lines.append("удалён %s (%s)" % (p, old[p][:8]))
        elif old[p] != new[p]:
            lines.append("изменён %s (%s → %s)" % (p, old[p][:8], new[p][:8]))
    text = render(new)
    with open(os.path.join(root, MANIFEST), "w", encoding="utf-8") as f:
        f.write(text)
    entry = "## %s\n- Изменения: %s\n- Причина: %s\n- Манифест: sha256 %s\n\n" % (
        today, "; ".join(lines) if lines else "только журнал (файлы без изменений)", reason, sha256_bytes(text.encode("utf-8")))
    path = os.path.join(root, CHANGES)
    prefix = ""
    if not os.path.isfile(path):
        prefix = "# Журнал изменений эталонных сценариев\n\nЗапись добавляет только `python3 scripts/golden_check.py update --reason \"…\"`; вручную не править.\n\n"
    with open(path, "a", encoding="utf-8") as f:
        f.write(prefix + entry)
    print("манифест обновлён, запись в %s добавлена (файлов %d, изменений %d)" % (CHANGES, len(new), len(lines)))
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("command", choices=["check", "update"])
    ap.add_argument("--root", default=DEFAULT_ROOT)
    ap.add_argument("--range", default="")
    ap.add_argument("--reason", default="")
    ap.add_argument("--date", default="")
    a = ap.parse_args(argv)
    root = os.path.abspath(a.root)
    if not os.path.isdir(root):
        print("ошибка: нет каталога сценариев", file=sys.stderr)
        return 2
    if a.command == "check":
        return check(root, a.range)
    return update(root, a.reason, a.date or datetime.date.today().isoformat())


if __name__ == "__main__":
    sys.exit(main())
