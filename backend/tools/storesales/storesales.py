#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""storesales: разбор отчёта «Продажи товаров» магазинной базы в нормализованный файл строк.

Проект: docs/design/store-sales-loader.md (раздел 3). Читает xlsx только на чтение (openpyxl), без сети. Раскладка («A» или «Б»)
определяется по структуре шапки, а не по имени файла; уровень строки (склад, день, позиция) по структуре: дата в первой колонке это день,
остальной текст до первого дня это склад или «Итого», после дня это позиция. Тождества файла проверяются на каждой строке; любое нарушение,
неопознанная шапка и неразобранное значение останавливают разбор с кодом 3, выходной файл не пишется.

Выход (`sales.jsonl`, права 600, вне репозитория): первая строка `meta`, затем по строке на позицию дня (`line`) или на день (`day`, у отчёта
«только по дням»). Названий позиций, складов и контрагентов в выходе нет; в stdout и stderr только счётчики.

`check --input отчёт.xlsx` делает тот же разбор и те же проверки, но ничего не пишет: в stdout только счётчики (раскладка, детализация, дни,
строки, период, строки с себестоимостью и без неё, возвраты, пустые дни внутри периода), в stderr только причина без значений из файла.

Коды выхода: 0 разбор выполнен, 2 неверные аргументы или пути, 3 файл не разобран или нарушено тождество.
"""
import argparse
import datetime
import io
import json
import os
import re
import subprocess
import sys
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP

CENT = Decimal("0.01")
MILLI = Decimal("0.001")
VERSION = 1
MIN_YEAR, MAX_YEAR = 2000, 2100


class FileError(Exception):
    """Файл не разобран или нарушено тождество (код 3); сообщение без значений из файла."""


# ------------------------------------------------------------------ значения -----------------------------------------------------

def norm(v):
    return re.sub(r"\s+", " ", str(v).replace("\u00a0", " ")).strip().casefold() if v is not None else ""


def parse_day(v):
    """Дата дня из ячейки: дата Excel или текст дд.мм.гггг; иначе None (это не строка дня)."""
    if isinstance(v, datetime.datetime):
        d = v.date()
    elif isinstance(v, datetime.date):
        d = v
    elif isinstance(v, str) and re.fullmatch(r"\d{2}\.\d{2}\.\d{4}", v.strip()):
        try:
            d = datetime.datetime.strptime(v.strip(), "%d.%m.%Y").date()
        except ValueError:
            raise FileError("неразобранная дата дня")
    else:
        return None
    if not MIN_YEAR <= d.year <= MAX_YEAR:
        raise FileError("дата дня вне допустимого окна")
    return d


def num(v, what):
    """Число из ячейки: None для пустой, иначе Decimal; текст с запятой допустим, нечисло останавливает разбор."""
    if v is None or (isinstance(v, str) and v.strip() in ("", "-")):
        return None
    if isinstance(v, bool):
        raise FileError("неразобранное число: " + what)
    if isinstance(v, (int, float)):
        return Decimal(repr(v)) if isinstance(v, float) else Decimal(v)
    try:
        return Decimal(re.sub(r"[\s\u00a0]", "", str(v)).replace(",", "."))
    except InvalidOperation:
        raise FileError("неразобранное число: " + what)


def money(d, what):
    """Рубли в копейки; больше двух знаков значащих это ошибка файла, а не округление."""
    if d is None:
        return None
    k = d * 100
    if k != k.to_integral_value():
        raise FileError("сумма с долями копейки: " + what)
    return int(k)


def qty_milli(d, what):
    if d is None:
        return 0
    k = d * 1000
    if k != k.to_integral_value():
        raise FileError("количество с более чем тремя знаками: " + what)
    return int(k)


# ------------------------------------------------------------------ раскладки ----------------------------------------------------

HEAD_A = {"qty": "количество", "gross": "сумма (без ск.)", "disc": "скидка", "rev": "сумма", "cost": "себестоимость", "mk": "наценка"}
HEAD_B = {"qty": "количество", "gross": "сумма без скидки", "disc": "скидка", "rev": "сумма", "cost": "себестоимость", "mk": "наценка"}


def detect(rows):
    """Раскладка и положение колонок по шапке: (имя, карта колонок, индекс первой строки данных, есть ли цена)."""
    for i, r in enumerate(rows[:30]):
        if r and norm(r[0]) == "период, день" and i + 1 < len(rows):
            return ("A", _columns(rows[i:i + 2], HEAD_A), i + 2, _price_col(rows[i + 1]))
    if len(rows) >= 3 and norm(rows[0][0] if rows[0] else None) == "склад" and norm(rows[1][0] if rows[1] else None) == "день" \
            and norm(rows[2][0] if rows[2] else None) == "номенклатура":
        return ("B", _columns(rows[:1], HEAD_B), 3, None)
    raise FileError("шапка не опознана")


def _columns(head_rows, names):
    cols = {}
    for r in head_rows:
        for j, c in enumerate(r):
            n = norm(c)
            for key, want in names.items():
                if n == want:
                    if key in cols:
                        raise FileError("колонка встречается дважды: " + want)
                    cols[key] = j
    if set(cols) != set(names):
        raise FileError("в шапке нет колонок: " + ", ".join(sorted(names[k] for k in set(names) - set(cols))))
    return cols


def _price_col(r):
    for j, c in enumerate(r):
        if norm(c) == "цена":
            return j
    return None


# ------------------------------------------------------------------ разбор -------------------------------------------------------

class Row:
    """Числовые значения строки; Decimal или None."""

    def __init__(self, r, cols, price_col, what):
        def cell(k):
            j = cols[k]
            return num(r[j], what + ":" + k) if j < len(r) else None
        self.qty, self.gross, self.disc = cell("qty"), cell("gross"), cell("disc")
        self.rev, self.cost, self.mk = cell("rev"), cell("cost"), cell("mk")
        self.price = num(r[price_col], what + ":price") if price_col is not None and price_col < len(r) else None


def parse_rows(rows):
    layout, cols, start, price_col = detect(rows)
    total = warehouse = None
    days, order = {}, []
    cur = None
    for n, r in enumerate(rows[start:], start + 1):
        if not r or all(c is None or (isinstance(c, str) and not c.strip()) for c in r):
            continue
        lab = r[0]
        d = parse_day(lab)
        what = "строка %d" % n
        if d is not None:
            if d in days:
                raise FileError("день встречается дважды")
            cur = {"row": Row(r, cols, price_col, what), "items": []}
            days[d] = cur
            order.append(d)
        elif norm(lab) == "итого":
            total = Row(r, cols, price_col, what)
        elif cur is None:
            if warehouse is not None:
                raise FileError("в отчёте больше одного склада")
            warehouse = Row(r, cols, price_col, what)
        else:
            cur["items"].append(Row(r, cols, price_col, what))
    if total is None:
        total = warehouse
    if total is None:
        raise FileError("нет строки итога")
    if not days:
        raise FileError("в отчёте нет дней")
    with_items = sum(1 for d in order if days[d]["items"])
    if with_items not in (0, len(order)):
        raise FileError("часть дней с позициями, часть без")
    return layout, total, order, days, with_items == len(order)


def zero(x):
    return Decimal(0) if x is None else x


def check(layout, total, order, days, has_items):
    """Тождества файла (без значений в сообщениях)."""
    def pair(a, b, what):
        if zero(a) != zero(b):
            raise FileError("тождество нарушено: " + what)

    def markup(x, where):
        if x.rev is None:
            raise FileError("пустая выручка: " + where)
        if x.gross is not None and x.disc is not None and money(x.gross, where) != money(x.rev, where) + money(x.disc, where):
            raise FileError("сумма без скидки не равна сумме и скидке: " + where)
        c = zero(x.cost)
        if layout == "A":
            if x.mk is not None and x.cost is not None:
                if money(x.mk, where) != money(x.rev - c, where):
                    raise FileError("наценка не равна выручке минус себестоимость: " + where)
        else:
            if x.mk is not None and c != 0:
                if abs(x.mk - (x.rev - c) / c * 100) > Decimal("0.011"):
                    raise FileError("процент наценки не согласован с выручкой и себестоимостью: " + where)

    sq, sr, sc = Decimal(0), Decimal(0), Decimal(0)
    for d in order:
        day = days[d]
        r = day["row"]
        markup(r, "день")
        if has_items:
            iq = sum((zero(i.qty) for i in day["items"]), Decimal(0))
            ir = sum((zero(i.rev) for i in day["items"]), Decimal(0))
            ic = sum((zero(i.cost) for i in day["items"]), Decimal(0))
            pair(iq, r.qty, "количество позиций и дня")
            pair(ir, r.rev, "выручка позиций и дня")
            pair(ic, r.cost, "себестоимость позиций и дня")
            for i in day["items"]:
                markup(i, "позиция")
                if layout == "A" and i.price is not None and i.qty not in (None, 0):
                    if abs(i.price - i.rev / i.qty) > Decimal("0.0051"):
                        raise FileError("цена не равна сумме, делённой на количество")
        sq, sr, sc = sq + zero(r.qty), sr + zero(r.rev), sc + zero(r.cost)
    pair(sq, total.qty, "количество дней и итога")
    pair(sr, total.rev, "выручка дней и итога")
    pair(sc, total.cost, "себестоимость дней и итога")


def build(rows):
    """Нормализованные строки файла: (meta, строки). Все суммы в копейках, количества в тысячных."""
    layout, total, order, days, has_items = parse_rows(rows)
    check(layout, total, order, days, has_items)
    out, kind = [], "line" if has_items else "day"
    for d in sorted(order):
        src = days[d]["items"] if has_items else [days[d]["row"]]
        for x in src:
            cost = money(x.cost, "себестоимость") if x.cost is not None else None
            out.append({"type": kind, "day": d.isoformat(), "qty_milli": qty_milli(x.qty, "количество"),
                        "revenue_kopecks": money(x.rev, "выручка"), "cost_kopecks": cost})
    meta = {"type": "meta", "version": VERSION, "layout": layout, "granularity": "item" if has_items else "day",
            "first_day": min(order).isoformat(), "last_day": max(order).isoformat(), "days": len(order), "lines": len(out),
            "qty_milli": sum(o["qty_milli"] for o in out), "revenue_kopecks": sum(o["revenue_kopecks"] for o in out),
            "cost_kopecks": sum(o["cost_kopecks"] or 0 for o in out)}
    return meta, out


GAP_DAYS = 3  # серия пустых дней внутри периода от этой длины; равна loadclient.SalesGapDays


def summarize(meta, lines):
    """Счётчики для `check`: только числа, ни одного значения из файла кроме границ периода."""
    first = datetime.date.fromisoformat(meta["first_day"])
    last = datetime.date.fromisoformat(meta["last_day"])
    present = {x["day"] for x in lines}
    span = (last - first).days + 1
    empty = longest = run = series = 0
    for i in range(span):
        if (first + datetime.timedelta(days=i)).isoformat() in present:
            run = 0
            continue
        empty += 1
        run += 1
        longest = max(longest, run)
        if run == GAP_DAYS:
            series += 1
    return {"with_cost": sum(1 for x in lines if x["cost_kopecks"] is not None),
            "without_cost": sum(1 for x in lines if x["cost_kopecks"] is None),
            "returns": sum(1 for x in lines if x["revenue_kopecks"] < 0 or x["qty_milli"] < 0),
            "empty_days": empty, "longest_gap": longest, "gap_series": series}


# ------------------------------------------------------------------ файлы и пути -------------------------------------------------

def repo_root():
    here = os.path.dirname(os.path.abspath(__file__))
    try:
        r = subprocess.run(["git", "-C", here, "rev-parse", "--show-toplevel"], capture_output=True, text=True)
        if r.returncode == 0 and r.stdout.strip():
            return os.path.realpath(r.stdout.strip())
    except OSError:
        pass
    # без git (копия дерева, архив): корень это каталог, в котором лежит backend/go.mod
    d = here
    while True:
        if os.path.isfile(os.path.join(d, "backend", "go.mod")):
            return os.path.realpath(d)
        up = os.path.dirname(d)
        if up == d:
            return None
        d = up


def inside(path, root):
    p, r = os.path.realpath(path), os.path.realpath(root)
    return p == r or p.startswith(r + os.sep)


def check_paths(paths, err):
    root = repo_root()
    for p in paths:
        if root and inside(p, root):
            err.write("путь внутри репозитория запрещён: данные клиента не должны попадать в репозиторий\n")
            return False
    return True


def write_private(path, text):
    d = os.path.dirname(path)
    if d:
        os.makedirs(d, mode=0o700, exist_ok=True)
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with io.open(fd, "w", encoding="utf-8") as fh:
        fh.write(text)
    os.replace(tmp, path)
    os.chmod(path, 0o600)


def read_rows(path):
    import openpyxl
    wb = openpyxl.load_workbook(path, read_only=True, data_only=True)
    try:
        ws = wb.worksheets[0]
        return [list(r) for r in ws.iter_rows(values_only=True)]
    finally:
        wb.close()


def main(argv=None, out=None, err=None):
    out, err = out or sys.stdout, err or sys.stderr
    ap = argparse.ArgumentParser(prog="storesales", description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("parse", help="разобрать отчёт продаж в sales.jsonl")
    p.add_argument("--input", required=True)
    p.add_argument("--out", required=True)
    c = sub.add_parser("check", help="разобрать отчёт и проверить тождества без записи файлов: на экран только счётчики")
    c.add_argument("--input", required=True)
    try:
        a = ap.parse_args(argv)
    except SystemExit as e:
        return 2 if e.code else 0
    if not os.path.isfile(a.input):
        err.write("входной файл не найден\n")
        return 2
    if not a.input.lower().endswith(".xlsx"):
        err.write("нужен файл .xlsx\n")
        return 2
    if not check_paths([a.input] + ([a.out] if a.cmd == "parse" else []), err):
        return 2
    try:
        meta, lines = build(read_rows(a.input))
    except FileError as e:
        err.write("файл не разобран: %s\n" % e)
        return 3
    except ImportError:
        err.write("нужен openpyxl (окружение profile1c)\n")
        return 2
    if a.cmd == "check":
        c = summarize(meta, lines)
        out.write("раскладка=%s детализация=%s дней=%d строк=%d период=%s…%s\n" % (
            meta["layout"], meta["granularity"], meta["days"], meta["lines"], meta["first_day"], meta["last_day"]))
        out.write("строк с себестоимостью=%d без себестоимости=%d возвратных=%d пустых дней внутри периода=%d, самая длинная серия=%d, серий от %d дней=%d\n" % (
            c["with_cost"], c["without_cost"], c["returns"], c["empty_days"], c["longest_gap"], GAP_DAYS, c["gap_series"]))
        out.write("тождества файла выполнены, файлов не записано\n")
        return 0
    text = "".join(json.dumps(x, ensure_ascii=False, sort_keys=True) + "\n" for x in [meta] + lines)
    write_private(a.out, text)
    out.write("раскладка=%s детализация=%s дней=%d строк=%d период=%s…%s\n" % (
        meta["layout"], meta["granularity"], meta["days"], meta["lines"], meta["first_day"], meta["last_day"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
