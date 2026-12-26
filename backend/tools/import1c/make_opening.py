#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Начальные остатки кассы 50, расчётного счёта 51 и денег в пути 57 из оборотно-сальдовой ведомости (сальдо на начало) в файл opening.json загрузчика.

Запуск (нужен openpyxl):
    python3 backend/tools/import1c/make_opening.py --osv ВЕДОМОСТЬ.xlsx --out ~/ClientData/clients/<8 знаков>/opening.json [--date 2025-01-01]

Ведомость берётся за период, который начинается в первый день окна загрузки; суммы в ней в рублях, в файл они пишутся в КОПЕЙКАХ, перевод ровно один раз
(загрузчик читает файл как есть: `internal/import1c/opening.go`; ошибка двойного перевода давала остаток в 100 раз больше настоящего). Дебетовое сальдо
плюс; кредитовое по этим счетам останавливает скрипт; строки счёта нет — ноль. Файл пишется с правами 600 и только вне репозитория: данные клиента
в него не попадают. В вывод попадают счета, дата и признаки проверок, значений нет.
"""
import argparse
import datetime
import decimal
import io
import json
import os
import re
import sys

ACCOUNTS = ("50", "51", "57")
ACC_RE = re.compile(r"^(\d{2,3})(?:\s*,|$)")
REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))


def to_kopecks(v):
    """Рубли из ячейки в копейки: ровно один перевод, округление до копейки как в 1С."""
    return int((decimal.Decimal(str(v)) * 100).to_integral_value(rounding=decimal.ROUND_HALF_UP))


def _num(v):
    return to_kopecks(v) if isinstance(v, (int, float, decimal.Decimal)) and not isinstance(v, bool) else None


def read_osv(path):
    """{счёт первого уровня: (сальдо на начало, сальдо на конец)} в копейках, дебет плюс: строки «NN, название» и «NN»; колонки: 1 Дт и 2 Кт на начало, 5 и 6 на конец."""
    from openpyxl import load_workbook
    wb = load_workbook(path, read_only=True, data_only=True)
    try:
        rows = [list(r) + [None] * (12 - len(r)) for r in wb.worksheets[0].iter_rows(values_only=True)]
    finally:
        wb.close()
    out = {}
    for r in rows:
        m = ACC_RE.match(str(r[0]).strip()) if r[0] is not None else None
        if not m or len(m.group(1)) != 2:
            continue
        out[m.group(1)] = ((_num(r[1]) or 0) - (_num(r[2]) or 0), (_num(r[5]) or 0) - (_num(r[6]) or 0))
    return out


def balances_from_osv(osv):
    """{счёт: сальдо на начало в копейках} для 50, 51 и 57; кредитовое сальдо ValueError, строки счёта нет — 0. Значения read_osv уже в копейках."""
    bal = {}
    for acc in ACCOUNTS:
        start = osv.get(acc, (0, 0))[0]
        if start < 0:
            raise ValueError("сальдо счёта %s на начало кредитовое" % acc)
        bal[acc] = int(start)
    return bal


def inside_repo(path):
    p = os.path.abspath(os.path.expanduser(path))
    return p == REPO or p.startswith(REPO + os.sep)


def write_opening(path, date, balances):
    """Записывает opening.json (версия 1) с правами 600 через временный файл и проверяет прочитанное; ошибка проверки удаляет файл."""
    body = json.dumps({"version": 1, "date": date, "balances": balances}, ensure_ascii=False, sort_keys=True)
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    fd = os.open(path + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with io.open(fd, "w", encoding="utf-8") as fh:
        fh.write(body + "\n")
    os.replace(path + ".tmp", path)
    os.chmod(path, 0o600)
    with io.open(path, encoding="utf-8") as fh:
        back = json.load(fh)
    if back["balances"] != balances or back["date"] != date or back["version"] != 1:
        os.remove(path)
        raise ValueError("записанный файл не равен исходным данным")


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--osv", required=True, help="ведомость .xlsx (вне репозитория)")
    ap.add_argument("--out", required=True, help="куда писать opening.json (вне репозитория)")
    ap.add_argument("--date", default="2025-01-01", help="первый день окна загрузки ГГГГ-ММ-ДД")
    a = ap.parse_args(argv)
    try:
        datetime.date.fromisoformat(a.date)
    except ValueError:
        print("--date: нужна дата ГГГГ-ММ-ДД")
        return 2
    if inside_repo(a.out) or inside_repo(a.osv):
        print("путь внутри репозитория запрещён: данные клиента не должны попадать в репозиторий")
        return 2
    if not os.path.isfile(os.path.expanduser(a.osv)):
        print("ведомость не найдена")
        return 2
    try:
        osv = read_osv(os.path.expanduser(a.osv))
        bal = balances_from_osv(osv)
        out = os.path.abspath(os.path.expanduser(a.out))
        write_opening(out, a.date, bal)
    except ValueError as e:
        print("%s: остановка" % e)
        return 2
    print("opening.json записан: дата %s, счета %s, права 600" % (a.date, ",".join(sorted(bal))))
    print("счёт 57 в ведомости: %s" % ("есть строка" if "57" in osv else "строки нет, остаток 0"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
