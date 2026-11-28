#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Имя демо-пользователя для приветствия: проверка DEMO_FIRST_NAME из demo_client.env ДО запуска сервера (run_on_phone.sh).

Запуск (его делает скрипт):
    first_name.py get FILE    печатает нормализованное имя из DEMO_FIRST_NAME файла FILE

Коды возврата: 0 — имя задано и подходит (напечатано в stdout, его читает только команда подстановки скрипта); 1 — переменной нет или
значение пустое (ничего не печатается, флаг --first-name не передаётся); 2 — неверное использование; 6 — имя не подходит (в stderr
причина БЕЗ значения).

Правила те же, что у backend/internal/models/first_name.go (NormalizeFirstName): пробелы по краям обрезаются, подряд идущие обычные
пробелы схлопываются; 1–40 символов; только буквы (категория L), сочетаемые знаки (M), обычный пробел, дефис, апостроф ' и ’; имя
начинается с буквы; первая буква заглавная; невидимые «буквы» отклоняются. Решающая проверка при выдаче кода всё равно у команды
issuecode (код возврата 2 при несовпадении), эта нужна, чтобы остановиться до запуска сервера. Значение имени НИГДЕ не печатается,
кроме stdout при успехе.
"""
import os
import sys
import unicodedata

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from preflight_env import parse_env_file  # noqa: E402

KEY = "DEMO_FIRST_NAME"
MAX_LEN = 40
EXIT_OK = 0
EXIT_NOT_SET = 1
EXIT_USAGE = 2
EXIT_BAD_NAME = 6

# Невидимые знаки категорий L и M (как invisibleLetters в Go).
_INVISIBLE = {0x034F, 0x115F, 0x1160, 0x17B4, 0x17B5, 0x3164, 0xFFA0}
_INVISIBLE_RANGES = ((0x180B, 0x180D), (0xFE00, 0xFE0F), (0xE0100, 0xE01EF))


def _invisible(ch):
    o = ord(ch)
    return o in _INVISIBLE or any(lo <= o <= hi for lo, hi in _INVISIBLE_RANGES)


def normalize_first_name(raw):
    """Нормализованное имя или None, если не подходит (пустое тоже не подходит)."""
    name = raw.strip()  # str.strip убирает и нестандартные пробелы по краям, как strings.TrimSpace
    if not name:
        return None
    out = []
    prev_space = False
    for ch in name:
        if ch == " ":
            if prev_space:
                continue
            prev_space = True
        else:
            prev_space = False
        out.append(ch)
    name = "".join(out)
    if len(name) > MAX_LEN:  # str считает символы (кодовые точки), как руны в Go
        return None
    first = name[0]
    if not unicodedata.category(first).startswith("L") or _invisible(first):
        return None
    for ch in name:
        if ch in (" ", "-", "'", "’"):
            continue
        if _invisible(ch):
            return None
        cat = unicodedata.category(ch)
        if cat.startswith("L") or cat.startswith("M"):
            continue
        return None
    return first.upper() + name[1:] if len(first.upper()) == 1 else first + name[1:]


def main(argv):
    if len(argv) != 3 or argv[1] != "get":
        sys.stderr.write("использование: first_name.py get FILE\n")
        return EXIT_USAGE
    try:
        values = parse_env_file(argv[2])
    except OSError:
        return EXIT_NOT_SET
    raw = values.get(KEY)
    if raw is None or raw.strip() == "":
        return EXIT_NOT_SET
    name = normalize_first_name(raw)
    if name is None:
        sys.stderr.write(
            "    ОСТАНОВКА: DEMO_FIRST_NAME в demo_client.env не подходит (значение не показывается): нужно имя без фамилии, "
            "1–40 символов, только буквы, пробел, дефис, апостроф; исправьте или удалите строку\n"
        )
        return EXIT_BAD_NAME
    sys.stdout.write(name)
    return EXIT_OK


if __name__ == "__main__":
    sys.exit(main(sys.argv))
