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

`check` узнаёт по шапке и отчёт «выручка по сменам» кассы (ОФД: строка = смена, колонки «Дата/время открытия» и «закрытия», выручка наличными,
безналичными, итого): тождества «наличные + безналичные = итого» в каждой смене и в итоговой строке, сумма смен равна итоговой строке; день смены
это день открытия. `check-shifts --dir D` проверяет так все файлы .xlsx каталога. Только выручка и сверка, маржи у этого отчёта нет.

Отчёт возвратов может быть «по чекам» (строка товара, под ней строки «Чек № … от дд.мм.гггг», колонка «Чек» в шапке): `check` и `compare-returns`
узнают его сами, день чека берётся из текста; `compare-returns --days` и `check-all --days` печатают даты дней возвратов без возвратных строк в продажах.
При нарушении суммы смен ошибка получает подсказку без значений (расхождение в процентах, направление, меньше ли рубля, равно ли одной смене).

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


# ------------------------------------------------------------------ шапка и колонки ------------------------------------------------

HEADER_MAX = 30  # строка шапки не ниже: первая строка с числами должна быть не дальше этого номера (с нуля)

# Слова, которые остаются видны в диагностике и в `shape`: стандартные слова отчётов 1С. Всё остальное маскируется (буквы x, цифры 9).
STD_WORDS = frozenset(w.casefold() for w in (
    "итого", "итог", "всего", "период", "день", "дата", "склад", "номенклатура", "артикул", "код", "количество", "остаток", "остатки",
    "продажи", "закупки", "цена", "сумма", "скидка", "скидки", "себестоимость", "наценка", "процент", "выручка", "без", "ск", "отч", "ед",
    "изм", "шт", "п", "за", "по", "с", "и", "на", "от", "до", "нет", "да", "товаров", "товары", "отчет", "отчёт", "возврат", "возвраты",
    "валовая", "прибыль", "розница", "розничные", "организация", "отбор", "параметры", "показатели", "группа", "группировка", "магазин",
    "номер", "документ", "вид", "единица", "измерения", "ставка", "ндс", "дней", "год", "месяц", "неделя", "квартал", "валюта", "руб",
    "характеристика", "серия", "партия", "контрагент", "покупатель", "поставщик", "касса", "смена", "оплата", "наличные", "безналичные",
    "смены", "кассовая", "наличными", "безналичными", "чеков", "чек", "средний", "открытия", "закрытия", "время", "кол", "во"))

_WORD = re.compile(r"[^\W\d_]+|\d")


def mask_text(v):
    """Текст без значений: стандартные слова 1С остаются, прочие буквы заменены на x, цифры на 9; пробелы схлопнуты."""
    text = re.sub(r"\s+", " ", str(v)).strip()  # \s в Python 3 включает и неразрывный пробел

    def sub(m):
        t = m.group(0)
        if t.isdigit():
            return "9"
        return t if t.casefold() in STD_WORDS else "x" * len(t)
    return _WORD.sub(sub, text)


def is_number(c):
    return isinstance(c, (int, float, Decimal)) and not isinstance(c, bool)


def col_letter(j):
    out = ""
    j += 1
    while j:
        j, rem = divmod(j - 1, 26)
        out = chr(65 + rem) + out
    return out


def header_end(rows):
    """Номер (с нуля) первой строки с числом: до неё шапка. Шапки нет или она ниже HEADER_MAX это ошибка файла."""
    for i, r in enumerate(rows[:HEADER_MAX + 1]):
        if any(is_number(c) for c in (r or ())):
            if i == 0:
                raise FileError("шапка не найдена: уже первая строка содержит числа")
            return i
    raise FileError("шапка не найдена: в первых %d строках нет строки с числами (строк в файле: %d)" % (HEADER_MAX + 1, len(rows)))


_CURRENCY = re.compile(r"[\s,]*(₽|руб\.?)$")


def _head_text(c):
    """Текст ячейки шапки для сравнения: без регистра и без пометки валюты в конце («Выручка, ₽» это «выручка»)."""
    return _CURRENCY.sub("", norm(c))


def column_paths(head):
    """Путь каждой колонки: тексты шапки сверху вниз. Строки с одной ячейкой (заголовок отчёта, период, отбор) в путь не входят;
    текст объединённой группы переходит на колонки справа, у которых под этой строкой есть свой заголовок."""
    texts = [[_head_text(c) for c in r] for r in head]
    texts = [t for t in texts if sum(1 for x in t if x) >= 2]
    width = max((len(t) for t in texts), default=0)
    texts = [t + [""] * (width - len(t)) for t in texts]
    filled = [t[:] for t in texts]
    for k in range(len(texts) - 1):
        cur = ""
        for j in range(width):
            if texts[k][j]:
                cur = texts[k][j]
            elif cur and any(texts[m][j] for m in range(k + 1, len(texts))):
                filled[k][j] = cur
    paths = []
    for j in range(width):
        path = []
        for k in range(len(texts)):
            x = filled[k][j]
            if x and (not path or path[-1] != x):
                path.append(x)
        paths.append(path)
    return paths


DAY_COLS = 4  # дата дня ищется в первых колонках (шапка «№ п/п | Период, день» держит день во второй)

GROSS = ("сумма (без ск.)", "сумма без скидки", "сумма без скидок", "сумма (без скидки)", "без скидки", "без скидок", "выручка без скидки")
DISC = ("скидка", "скидки", "сумма скидки")
REV = ("сумма", "выручка")
MK_SINGLE = ("наценка", "наценка, %", "наценка %", "наценка (%)")
NOT_SALES = ("себестоимость", "наценка", "закупки", "остаток", "остатки")


def _pick(paths, pred, what):
    found = [j for j, p in enumerate(paths) if p and pred(p[-1], p[:-1])]
    if len(found) > 1:
        where = "; ".join("%s: %s" % (col_letter(j), " / ".join("«%s»" % mask_text(e) for e in paths[j])) for j in found[:6])
        raise FileError("колонка встречается дважды и более: %s (колонки %s)" % (what, where))
    return found[0] if found else None


def header_hint(paths, n_rows):
    words = []
    for p in paths:
        for e in p:
            m = mask_text(e)
            if m not in words:
                words.append(m)
    return "; строк шапки %d, колонок %d, в шапке: %s" % (n_rows, len(paths), ", ".join("«%s»" % w for w in words[:40]))


def detect(rows, need_cost=True):
    """Колонки по тексту шапки (любое число строк, объединённые группы): (карта колонок, вид наценки, строка начала данных, колонка дней,
    число строк шапки). Обязательны количество, сумма продаж и себестоимость; остальное необязательно. У отчёта возвратов
    (need_cost=False) себестоимости нет: колонка не требуется, строки остаются без себестоимости."""
    end = header_end(rows)
    paths = column_paths(rows[:end])
    c = {}
    c["qty"] = _pick(paths, lambda last, g: last == "количество", "количество")
    c["gross"] = _pick(paths, lambda last, g: last in GROSS, "сумма без скидки")
    c["disc"] = _pick(paths, lambda last, g: last in DISC, "скидка")
    c["rev"] = _pick(paths, lambda last, g: last in REV and not set(g) & set(NOT_SALES), "сумма")
    c["cost"] = _pick(paths, lambda last, g: last == "себестоимость" or (last in ("сумма", "итого") and "себестоимость" in g), "себестоимость")
    c["price"] = _pick(paths, lambda last, g: last == "цена" and "продажи" in g, "цена")
    mk_sum = _pick(paths, lambda last, g: last == "сумма" and "наценка" in g, "наценка, сумма")
    mk_pct = _pick(paths, lambda last, g: last in ("процент", "%") and "наценка" in g, "наценка, процент")
    mk_one = _pick(paths, lambda last, g: last in MK_SINGLE and "наценка" not in g, "наценка")
    if mk_sum is not None:
        c["mk"], kind = mk_sum, "amount"
    elif mk_pct is not None:
        c["mk"], kind = mk_pct, "percent"
    elif mk_one is not None:
        c["mk"], kind = mk_one, "single"
    else:
        c["mk"], kind = None, None
    missing = [w for k, w in (("qty", "количество"), ("rev", "сумма"), ("cost", "себестоимость")) if c[k] is None and (need_cost or k != "cost")]
    if missing:
        raise FileError("в шапке нет колонок: " + ", ".join(missing) + header_hint(paths, end))
    return c, kind, end, _day_col(rows[end:]), end


def _day_col(rows):
    best, count = None, 0
    for j in range(DAY_COLS):
        n = sum(1 for r in rows if j < len(r) and _looks_like_day(r[j]))
        if n > count:
            best, count = j, n
    if best is None:
        raise FileError("нет колонки с датами дней: в первых %d колонках ни одной даты" % DAY_COLS)
    return best


_DAY_TEXT = re.compile(r"\d{2}\.\d{2}\.\d{4}")


def _looks_like_day(v):
    return isinstance(v, (datetime.date, datetime.datetime)) or (isinstance(v, str) and _DAY_TEXT.fullmatch(v.strip()) is not None)


# ------------------------------------------------------------------ разбор -------------------------------------------------------

class Row:
    """Числовые значения строки; Decimal или None."""

    def __init__(self, r, cols, what):
        def cell(k):
            j = cols[k]
            return num(r[j], what + ":" + k) if j is not None and j < len(r) else None
        self.qty, self.gross, self.disc = cell("qty"), cell("gross"), cell("disc")
        self.rev, self.cost, self.mk = cell("rev"), cell("cost"), cell("mk")
        self.price = cell("price")
        self.filled = False  # выручка пустая, принята за 0 (позиция с количеством без выручки)

    def blank(self):
        """Ни одного числа в строке (в ячейках могли быть «-» и пробелы)."""
        return all(v is None for v in (self.qty, self.gross, self.disc, self.rev, self.cost, self.mk, self.price))


def _is_total(r):
    return any(norm(x) == "итого" for x in r[:DAY_COLS])


def _no_numbers(r, cols):
    return all(j is None or j >= len(r) or r[j] is None or (isinstance(r[j], str) and not r[j].strip()) for j in cols.values())


def parse_rows(rows, need_cost=True):
    cols, mk_kind, start, day_col, _head = detect(rows, need_cost)
    total = warehouse = None
    skipped = zero_rev = 0
    days, order = {}, []
    cur = None
    for n, r in enumerate(rows[start:], start + 1):
        d = parse_day(r[day_col]) if day_col < len(r) else None
        what = "строка %d" % n
        if d is not None:
            if d in days:
                raise FileError("день встречается дважды")
            cur = {"row": Row(r, cols, what), "items": []}
            days[d] = cur
            order.append(d)
        elif _is_total(r):
            total = Row(r, cols, what)
        elif _no_numbers(r, cols):
            continue  # заголовок группы или примечание без чисел
        elif cur is None:
            if warehouse is not None:
                raise FileError("в отчёте больше одного склада")
            warehouse = Row(r, cols, what)
        else:
            item = Row(r, cols, what)
            if item.blank():
                skipped += 1  # позиция без единого числа («-» или пробелы в ячейках): в разбор не входит
                continue
            if item.rev is None:
                item.rev, item.filled = Decimal(0), True  # есть число, но выручки нет: выручка 0, строка считается
                zero_rev += 1
            cur["items"].append(item)
    if total is None:
        total = warehouse
    if total is None:
        raise FileError("нет строки итога")
    if not days:
        raise FileError("в отчёте нет дней")
    with_items = sum(1 for d in order if days[d]["items"])
    if with_items not in (0, len(order)):
        raise FileError("часть дней с позициями, часть без")
    layout = _layout(mk_kind, order, days)
    info = {"columns": cols, "mk_kind": mk_kind, "day_col": day_col, "header_rows": start, "layout": layout,
            "skipped_items": skipped, "zero_revenue_items": zero_rev}
    return layout, total, order, days, with_items == len(order), info


def _layout(mk_kind, order, days):
    """«A»: наценка в рублях, «B»: в процентах к себестоимости. Одна колонка «Наценка» без пояснения: по тому, чему равна на строках."""
    if mk_kind == "percent":
        return "B"
    if mk_kind in ("amount", None):
        return "A"
    amount_only = pct_only = 0
    for d in order:
        for x in [days[d]["row"]] + days[d]["items"]:
            if x.mk is None or x.cost is None or x.rev is None:
                continue
            as_amount = abs(x.mk - (x.rev - x.cost)) <= Decimal("0.011")
            as_pct = x.cost != 0 and abs(x.mk - (x.rev - x.cost) / x.cost * 100) <= Decimal("0.011")
            if as_amount and not as_pct:
                amount_only += 1
            elif as_pct and not as_amount:
                pct_only += 1
    if amount_only and pct_only:
        raise FileError("наценка: часть строк в рублях, часть в процентах")
    if not amount_only and not pct_only:  # доказательств нет (себестоимость нулевая или пустая): тождество наценки не проверяется
        for d in order:
            for x in [days[d]["row"]] + days[d]["items"]:
                x.mk = None
    return "B" if pct_only else "A"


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
                if i.price is not None and i.qty not in (None, 0) and not i.filled:
                    if abs(i.price - i.rev / i.qty) > Decimal("0.0051"):
                        raise FileError("цена не равна сумме, делённой на количество")
        sq, sr, sc = sq + zero(r.qty), sr + zero(r.rev), sc + zero(r.cost)
    pair(sq, total.qty, "количество дней и итога")
    pair(sr, total.rev, "выручка дней и итога")
    pair(sc, total.cost, "себестоимость дней и итога")


def build(rows, need_cost=True):
    """Нормализованные строки файла: (meta, строки). Все суммы в копейках, количества в тысячных."""
    return build_info(rows, need_cost)[:2]


def build_info(rows, need_cost=True):
    """То же и описание найденных колонок для `check`: (meta, строки, info)."""
    layout, total, order, days, has_items, info = parse_rows(rows, need_cost)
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
    return meta, out, info


GAP_DAYS = 3  # серия пустых дней внутри периода от этой длины; равна loadclient.SalesGapDays


def is_return(x):
    """Возвратная строка: отрицательная выручка или отрицательное количество."""
    return x["revenue_kopecks"] < 0 or x["qty_milli"] < 0


def gap_stats(present, first, last):
    """Дни периода first…last (даты), которых нет среди present (ISO-строки): (пустых дней, самая длинная серия, серий от GAP_DAYS дней)."""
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
    return empty, longest, series


def summarize(meta, lines):
    """Счётчики для `check`: только числа, ни одного значения из файла кроме границ периода."""
    first = datetime.date.fromisoformat(meta["first_day"])
    last = datetime.date.fromisoformat(meta["last_day"])
    present = {x["day"] for x in lines}
    empty, longest, series = gap_stats(present, first, last)
    return {"with_cost": sum(1 for x in lines if x["cost_kopecks"] is not None),
            "without_cost": sum(1 for x in lines if x["cost_kopecks"] is None),
            "returns": sum(1 for x in lines if is_return(x)),
            "empty_days": empty, "longest_gap": longest, "gap_series": series}


def compare_returns(sales_lines, returns_lines):
    """Вычтены ли возвраты в отчёте продаж: по каждому дню отчёта возвратов сравниваются его количество и сумма с возвратными строками
    (отрицательными количеством или выручкой) того же дня в отчёте продаж. Только счётчики, значений нет."""
    def by_day(lines, only_returns):
        out = {}
        for x in lines:
            if only_returns and not is_return(x):
                continue
            q, r, n = out.get(x["day"], (0, 0, 0))
            out[x["day"]] = (q + x["qty_milli"], r + x["revenue_kopecks"], n + 1)
        return out
    ret = by_day(returns_lines, False)
    sales_ret = by_day(sales_lines, True)
    sales_days = {x["day"] for x in sales_lines}
    c = {"return_days": len(ret), "return_lines": sum(v[2] for v in ret.values()), "absent": 0, "no_negative": 0, "equal": 0, "differ": 0,
         "days_absent": [], "days_no_negative": [], "days_differ": []}
    first, last = (min(ret), max(ret)) if ret else ("", "")
    c["sales_return_lines"] = sum(v[2] for d, v in sales_ret.items() if first <= d <= last)
    for d, (q, r, _n) in sorted(ret.items()):
        if d not in sales_days:
            c["absent"] += 1
            c["days_absent"].append(d)
        elif d not in sales_ret:
            c["no_negative"] += 1
            c["days_no_negative"].append(d)
        elif (abs(sales_ret[d][0]), abs(sales_ret[d][1])) == (abs(q), abs(r)):  # знак не важен: в отчёте возвратов суммы могут идти без минуса
            c["equal"] += 1
        else:
            c["differ"] += 1
            c["days_differ"].append(d)
    present = c["return_days"] - c["absent"]
    if present == 0:
        c["verdict"] = "общих дней нет, сравнить нельзя"
    elif c["equal"] == present:
        c["verdict"] = "возвраты уже вычтены в отчёте продаж: возвратные строки продаж равны возвратам во все общие дни"
    elif c["no_negative"] == present:
        c["verdict"] = "возвратных строк в отчёте продаж за эти дни нет: возвраты, вероятно, не вычтены"
    else:
        c["verdict"] = "картина смешанная: по этим файлам не понять, нужен вопрос бухгалтеру"
    return c


# ------------------------------------------------------------------ возвраты по чекам (товар, под ним строки чеков) --------------------

_CHECK_TEXT = re.compile(r"чек\b.*?\bот\s+(\d{2}\.\d{2}\.\d{4})", re.S)
CHECK_WORDS = (("check", "чек"), ("qty", "количество"), ("rev", "сумма"), ("open", "дата открытия"), ("close", "дата закрытия"))


def detect_checks(rows):
    """Колонки отчёта «возвраты по чекам» (строка товара, под ней строки чеков «Чек № … от дд.мм.гггг»): (карта колонок, строк шапки) или
    None, если это не он (в шапке нет колонки «Чек»). Колонки находятся по точному слову шапки; обязательны «Количество» и «Сумма»,
    даты открытия и закрытия чека необязательны."""
    end = header_end(rows)
    c = {}
    for r in rows[:end]:
        for j, v in enumerate(r or ()):
            w = norm(v)
            for k, word in CHECK_WORDS:
                if w == word and k not in c:
                    c[k] = j
    if "check" not in c:
        return None
    missing = [w for k, w in (("qty", "количество"), ("rev", "сумма")) if k not in c]
    if missing:
        raise FileError("отчёт по чекам: в шапке нет колонок: " + ", ".join(missing))
    return c, end


class CheckRow:
    """Строка чека: день по тексту «от дд.мм.гггг», количество и сумма, дни открытия и закрытия (None, если даты нет)."""

    def __init__(self, row, day, qty, rev, opened, closed):
        self.row, self.day, self.qty, self.rev, self.opened, self.closed = row, day, qty, rev, opened, closed


def _check_moment(v, n):
    try:
        return parse_moment(v)
    except FileError:
        raise FileError("строка %d: неразобранная дата открытия или закрытия чека" % n)


def parse_checks(rows):
    """Товарные строки с чеками и строка итога: (товары, итог, колонки, строк шапки) или None, если это не отчёт по чекам. Строка чека это
    строка, где в колонке «Чек» стоит «Чек № … от дд.мм.гггг»; строка с «Итого» в первых колонках это итог; строка с числом количества или суммы
    открывает новый товар; остальные без чисел пропускаются."""
    det = detect_checks(rows)
    if det is None:
        return None
    cols, start = det
    products, total = [], None
    for n, r in enumerate(rows[start:], start + 1):
        def cell(k):
            j = cols.get(k)
            return r[j] if j is not None and j < len(r) else None
        text = cell("check")
        m = _CHECK_TEXT.search(norm(text))
        qty, rev = num(cell("qty"), "строка %d: количество" % n), num(cell("rev"), "строка %d: сумма" % n)
        if m:
            if not products:
                raise FileError("строка %d: чек раньше товарной строки" % n)
            try:
                day = parse_day(m.group(1))
            except FileError as e:
                raise FileError("строка %d: %s" % (n, e))
            products[-1]["checks"].append(CheckRow(n, day, zero(qty), zero(rev), _check_moment(cell("open"), n), _check_moment(cell("close"), n)))
        elif _is_total(r):
            if total is not None:
                raise FileError("в отчёте больше одной строки итога")
            total = {"qty": zero(qty), "rev": zero(rev)}
        elif qty is not None or rev is not None:
            products.append({"row": n, "qty": zero(qty), "rev": zero(rev), "checks": []})
    if total is None:
        raise FileError("нет строки итога")
    if not any(p["checks"] for p in products):
        raise FileError("в отчёте нет строк чеков")
    return products, total, cols, start


def check_checks(products, total):
    """Тождества отчёта по чекам: чеки товара дают его количество и сумму (если у товара есть чеки), товарные строки дают итог."""
    sq = sr = Decimal(0)
    for p in products:
        if p["checks"] and (sum(c.qty for c in p["checks"]) != p["qty"] or sum(c.rev for c in p["checks"]) != p["rev"]):
            raise FileError("тождество нарушено: чеки не дают количество и сумму товарной строки %d" % p["row"])
        sq, sr = sq + p["qty"], sr + p["rev"]
    if (sq, sr) != (total["qty"], total["rev"]):
        raise FileError("тождество нарушено: товарные строки не дают итоговую строку")


def build_checks(rows):
    """Нормализованные строки отчёта по чекам, как у `build_info`: (meta, строки, info); None, если это не отчёт по чекам. Одна строка на чек,
    день по тексту чека; себестоимости нет."""
    parsed = parse_checks(rows)
    if parsed is None:
        return None
    products, total, cols, start = parsed
    check_checks(products, total)
    checks = [c for p in products for c in p["checks"]]
    lines = [{"type": "line", "day": c.day.isoformat(), "qty_milli": qty_milli(c.qty, "количество"),
              "revenue_kopecks": money(c.rev, "сумма"), "cost_kopecks": None} for c in sorted(checks, key=lambda c: c.day)]
    days = {c.day for c in checks}
    meta = {"type": "meta", "version": VERSION, "layout": "checks", "granularity": "check", "first_day": min(days).isoformat(),
            "last_day": max(days).isoformat(), "days": len(days), "lines": len(lines), "qty_milli": sum(x["qty_milli"] for x in lines),
            "revenue_kopecks": sum(x["revenue_kopecks"] for x in lines), "cost_kopecks": 0}
    info = {"kind": "checks", "columns": cols, "header_rows": start, "products": len(products), "checks": len(checks),
            "without_checks": sum(1 for p in products if not p["checks"]),
            "no_open": sum(1 for c in checks if c.opened is None),
            "open_other_day": sum(1 for c in checks if c.opened is not None and c.opened.date() != c.day),
            "close_other_day": sum(1 for c in checks if c.closed is not None and c.closed.date() != c.day)}
    return meta, lines, info


def build_returns_info(rows):
    """Отчёт возвратов: по чекам, если в шапке есть колонка «Чек», иначе обычный разбор без себестоимости: (meta, строки, info)."""
    return build_checks(rows) or build_info(rows, False)


def describe_checks(info):
    """Колонки отчёта по чекам: слова 1С и буквы колонок, значений нет."""
    parts = ["%s=%s" % (w, col_letter(info["columns"][k])) for k, w in CHECK_WORDS if k in info["columns"]]
    return "колонки: %s; день чека по тексту «от дд.мм.гггг», строк шапки %d" % (", ".join(parts), info["header_rows"])


# ------------------------------------------------------------------ выручка по сменам кассы (ОФД) ---------------------------------------

_MOMENT = re.compile(r"(\d{2})\.(\d{2})\.(\d{4})(?: (\d{2}):(\d{2})(?::(\d{2}))?)?")


def parse_moment(v):
    """Момент из ячейки: дата-время Excel или текст дд.мм.гггг [чч:мм[:сс]]; иначе None (в ячейке не момент)."""
    if isinstance(v, datetime.datetime):
        m = v
    elif isinstance(v, datetime.date):
        m = datetime.datetime(v.year, v.month, v.day)
    elif isinstance(v, str) and _MOMENT.fullmatch(v.strip()):
        g = _MOMENT.fullmatch(v.strip()).groups()
        try:
            m = datetime.datetime(int(g[2]), int(g[1]), int(g[0]), int(g[3] or 0), int(g[4] or 0), int(g[5] or 0))
        except ValueError:
            raise FileError("неразобранная дата смены")
    else:
        return None
    if not MIN_YEAR <= m.year <= MAX_YEAR:
        raise FileError("дата смены вне допустимого окна")
    return m


def detect_shifts(rows):
    """Колонки отчёта «выручка по сменам»: (карта колонок, строк шапки) или None, если это не он (нет колонки открытия или закрытия смены).
    Колонки находятся по основам слов шапки, а не по точным названиям: открыт, закрыт, налич, безнал, итого."""
    end = header_end(rows)
    paths = column_paths(rows[:end])
    c = {
        "open": _pick(paths, lambda last, g: "открыт" in last, "открытие смены"),
        "close": _pick(paths, lambda last, g: "закрыт" in last, "закрытие смены"),
        "cash": _pick(paths, lambda last, g: "выручка" in last and "налич" in last and "безнал" not in last, "выручка наличными"),
        "card": _pick(paths, lambda last, g: "выручка" in last and "безнал" in last, "выручка безналичными"),
        "total": _pick(paths, lambda last, g: "выручка" in last and "итого" in last, "выручка итого"),
    }
    if c["open"] is None or c["close"] is None:
        return None
    missing = [w for k, w in (("cash", "выручка наличными"), ("card", "выручка безналичными"), ("total", "выручка итого")) if c[k] is None]
    if missing:
        raise FileError("отчёт по сменам: в шапке нет колонок: " + ", ".join(missing) + header_hint(paths, end))
    return c, end


class Shift:
    """Смена кассы: строка файла, касса (только для подсчёта числа касс), открытие и закрытие, суммы в копейках."""

    def __init__(self, row, register, opened, closed, cash, card, total, receipts=0):
        self.row, self.register, self.opened, self.closed = row, register, opened, closed
        self.cash, self.card, self.total = cash, card, total
        self.receipts = receipts  # чеков за смену, 0, если колонки «чеков всего» в отчёте нет


def receipts_column(rows):
    """Колонка «число чеков всего» отчёта по сменам: единственная колонка, в последнем слове шапки которой есть «чек» и «всего»; иначе None
    (колонки нет или она неоднозначна: число чеков необязательно и только хранится, ошибки это не даёт)."""
    paths = column_paths(rows[:header_end(rows)])
    found = [j for j, p in enumerate(paths) if p and "чек" in p[-1] and "всего" in p[-1]]
    return found[0] if len(found) == 1 else None


def parse_shifts(rows):
    """Смены и строка итога отчёта по сменам: (смены, итог) или None, если это не отчёт по сменам. Смена это строка с датой открытия;
    строка без обеих дат, но с числами это итог (одна на файл); строка без дат и чисел (заголовок, примечание) пропускается."""
    det = detect_shifts(rows)
    if det is None:
        return None
    cols, start = det
    rcol = receipts_column(rows)
    shifts, total = [], None
    for n, r in enumerate(rows[start:], start + 1):
        def cell(k):
            j = cols[k]
            return r[j] if j < len(r) else None
        opened, closed = parse_moment(cell("open")), parse_moment(cell("close"))
        vals = {k: money(num(cell(k), "строка %d: %s" % (n, k)), "строка %d" % n) for k in ("cash", "card", "total")}
        has_numbers = any(v is not None for v in vals.values())
        if opened is None and closed is None:
            if not has_numbers:
                continue
            if total is not None:
                raise FileError("в отчёте больше одной строки итога")
            total = dict(vals, row=n, cols=cols)
            continue
        if opened is None:
            raise FileError("строка %d: у смены нет даты открытия" % n)
        if vals["total"] is None:
            raise FileError("строка %d: у смены нет выручки итого" % n)
        reg = norm(r[0]) if r else ""
        rc = 0
        if rcol is not None and rcol < len(r):
            v = num(r[rcol], "строка %d: чеков" % n)
            if v is not None:
                if v < 0 or v != v.to_integral_value():
                    raise FileError("строка %d: число чеков не целое неотрицательное" % n)
                rc = int(v)
        shifts.append(Shift(n, reg, opened, closed, zero(vals["cash"]), zero(vals["card"]), vals["total"], rc))
    if total is None:
        raise FileError("нет строки итога")
    if not shifts:
        raise FileError("в отчёте нет смен")
    return shifts, total


SHIFT_SUMS = (("cash", "наличные"), ("card", "безналичные"), ("total", "итого"))
HINT_ROWS = 3  # сколько номеров строк смен печатает подсказка


def sum_hint(shifts, total):
    """Подсказка к ошибке «сумма смен не равна итоговой строке», без значений: по каждой из трёх колонок сходится ли сумма, на сколько процентов
    итоговой строки она расходится, больше ли итоговая строка суммы смен, меньше ли расхождение рубля и равно ли оно значению одной смены
    (номера строк, не больше HINT_ROWS)."""
    parts = []
    for k, w in SHIFT_SUMS:
        want = zero(total[k])
        diff = want - sum(getattr(s, k) for s in shifts)
        if diff == 0:
            parts.append(w + " сходятся")
            continue
        if want == 0:
            pct = "итоговая строка нулевая"
        else:
            p = (Decimal(abs(diff)) * 100 / abs(Decimal(want))).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
            pct = "расхождение %s%% итоговой строки" % (str(p).replace(".", ",") if p else "меньше 0,01")
        same = [s.row for s in shifts if abs(getattr(s, k)) == abs(diff)]
        one = ("строка " + ", ".join(str(r) for r in same[:HINT_ROWS]) + (" и другие" if len(same) > HINT_ROWS else "")) if same else "нет"
        parts.append("%s расходятся: %s, итоговая строка %s суммы смен, меньше рубля: %s, равно значению одной смены: %s" % (
            w, pct, "больше" if diff > 0 else "меньше", "да" if abs(diff) < 100 else "нет", one))
    return " (подсказка: " + "; ".join(parts) + ")"


def unverified_totals(shifts, total, formulas):
    """Колонки итоговой строки, которые сверить нельзя: в ячейке формула (в 1С это SUBTOTAL) с сохранённым нулём или пустым значением, а
    сумма смен не нулевая. Такой итог ничего не говорит о файле (Excel не пересчитал формулу при сохранении), поэтому по этим колонкам
    сумма смен с итогом не сверяется, а в отчёт идёт строка «не сверено». Нулевой итог, который НЕ формула, остаётся ошибкой.
    `formulas` это функция без аргументов, возвращающая множество (строка файла, номер колонки с нуля) ячеек с формулами; её вызывают
    только когда есть что проверять."""
    if formulas is None:
        return []
    names, cells = [], None
    for k, w in SHIFT_SUMS:
        if zero(total[k]) != 0 or sum(getattr(s, k) for s in shifts) == 0:
            continue
        if cells is None:
            cells = formulas()
        if (total["row"], total["cols"][k]) in cells:
            names.append(k)
    return names


def check_shifts(shifts, total, formulas=None):
    """Тождества отчёта по сменам (без значений в сообщениях): в каждой смене наличные плюс безналичные равны итогу, закрытие не раньше
    открытия; в итоговой строке то же, и сумма смен равна итоговой строке по каждой из трёх колонок. Колонки итога с формулой и
    сохранённым нулём не сверяются (`unverified_totals`); возвращается список их ключей."""
    for s in shifts:
        if s.cash + s.card != s.total:
            raise FileError("тождество нарушено: наличные и безналичные не равны итогу смены, строка %d" % s.row)
        if s.closed is not None and s.closed < s.opened:
            raise FileError("смена закрыта раньше открытия, строка %d" % s.row)
    skip = unverified_totals(shifts, total, formulas)
    if not skip and zero(total["cash"]) + zero(total["card"]) != zero(total["total"]):
        raise FileError("тождество нарушено: наличные и безналичные не равны итогу в итоговой строке")
    for k, w in SHIFT_SUMS:
        if k in skip:
            continue
        if sum(getattr(s, k) for s in shifts) != zero(total[k]):
            raise FileError("тождество нарушено: сумма смен не равна итоговой строке: " + w + sum_hint(shifts, total))
    return skip


def shifts_info(shifts):
    """Счётчики отчёта по сменам: день смены это день её открытия (смена через полночь остаётся за днём открытия, их число печатается)."""
    by_day = {}
    for s in shifts:
        by_day.setdefault(s.opened.date(), []).append(s)
    first, last = min(by_day), max(by_day)
    empty, longest, series = gap_stats({d.isoformat() for d in by_day}, first, last)
    ordered = sorted(shifts, key=lambda s: (s.opened, s.closed or s.opened))
    return {"shifts": len(shifts), "days": len(by_day), "first_day": first.isoformat(), "last_day": last.isoformat(),
            "registers": len({s.register for s in shifts}),
            "multi_days": sum(1 for v in by_day.values() if len(v) > 1), "max_per_day": max(len(v) for v in by_day.values()),
            "midnight": sum(1 for s in shifts if s.closed is not None and s.closed.date() != s.opened.date()),
            "unclosed": sum(1 for s in shifts if s.closed is None),
            "overlaps": sum(1 for a, b in zip(ordered, ordered[1:]) if a.closed is not None and b.opened < a.closed),
            "zero_shifts": sum(1 for s in shifts if s.total == 0), "negative_shifts": sum(1 for s in shifts if s.total < 0),
            "empty_days": empty, "longest_gap": longest, "gap_series": series}


OFD_TOL = 100  # копеек: суммы дня совпадают с ОФД, если разница не больше рубля
OFD_MIN_DAYS = 10  # общих дней, с которых вообще сопоставляется касса
OFD_MIN_SHARE = 0.7  # доля общих дней с совпавшей суммой, с которой касса считается принадлежащей магазину


def day_sums(lines):
    """Сумма выручки по дням: {день: копейки}."""
    out = {}
    for x in lines:
        out[x["day"]] = out.get(x["day"], 0) + x["revenue_kopecks"]
    return out


def shift_day_sums(shifts):
    """Выручка смен по дню открытия: {день: копейки} (день смены равен дню её открытия)."""
    out = {}
    for sh in shifts:
        d = sh.opened.date().isoformat()
        out[d] = out.get(d, 0) + sh.total
    return out


def ofd_fit(sales, returns, ofd):
    """Как продажи дня сходятся с выручкой ОФД: (общие дни, сошлось дней хоть как-то, счётчики по дням возвратов). Возврат дня R это модуль суммы
    отчёта возвратов. Три толкования: «то же» S = O (продажи и ОФД на одной основе: оба чистые или оба до возвратов), «продажи до возвратов»
    S − R = O (продажи без вычета возвратов, ОФД чистая), «ОФД до возвратов» S + R = O (продажи чистые, ОФД без вычета). День возврата,
    у которого возврат не больше удвоенного допуска, не различает толкований и считается отдельно."""
    ret = {d: abs(v) for d, v in returns.items()}
    common = sorted(d for d in sales if d in ofd)
    fit = 0
    c = {"return_days": 0, "same": 0, "gross": 0, "net": 0, "none": 0, "tiny": 0}
    for d in common:
        sv, ov, rv = sales[d], ofd[d], ret.get(d, 0)
        errs = {"same": abs(sv - ov), "gross": abs(sv - rv - ov), "net": abs(sv + rv - ov)}
        if min(errs.values()) <= OFD_TOL:
            fit += 1
        if rv == 0:
            continue
        c["return_days"] += 1
        if rv <= 2 * OFD_TOL:
            c["tiny"] += 1
            continue
        best = min(errs.values())
        if best > OFD_TOL:
            c["none"] += 1
        else:
            c[sorted((e, k) for k, e in errs.items())[0][1]] += 1
    return len(common), fit, c


def ofd_verdict(c):
    """Вывод по дням возвратов с различимыми толкованиями (словами, без значений)."""
    n = c["same"] + c["gross"] + c["net"] + c["none"]
    if n == 0:
        return "дней возвратов в пересечении с ОФД, по которым можно судить, нет"
    top = max(("same", "gross", "net"), key=lambda k: c[k])
    if c[top] * 10 < n * 7:
        return "картина смешанная: ни одно толкование не объясняет 70% дней возвратов, нужен вопрос бухгалтеру"
    return {"same": "суммы дней возвратов продаж и ОФД на одной основе: если «Выручка итого» смен это приход минус возврат, возвраты в продажах уже вычтены "
                    "(проверить, как считает эту колонку ОФД)",
            "gross": "продажи на сумму возвратов больше ОФД: возвраты в отчёте продаж, вероятно, НЕ вычтены (ОФД чистая)",
            "net": "ОФД на сумму возвратов больше продаж: возвраты в отчёте продаж вычтены, а выручка смен считается до возвратов"}[top]


def build_shifts(rows, formulas=None):
    """Разбор, тождества и счётчики отчёта по сменам; None, если это не отчёт по сменам. `formulas`: см. `unverified_totals`."""
    parsed = parse_shifts(rows)
    if parsed is None:
        return None
    skip = check_shifts(*parsed, formulas=formulas)
    info = shifts_info(parsed[0])
    info["unverified"] = [w for k, w in SHIFT_SUMS if k in skip]
    return info


SHIFT_FILE_VERSION = 1


def build_shift_file(rows, formulas=None):
    """Нормализованный файл смен одной кассы (docs/design/shift-revenue.md, раздел 3): (шапка, строки смен) или None, если это не отчёт по сменам.
    Те же тождества, что у check; несколько касс в файле это ошибка (касса определяет магазин, на файл одна касса). Названия кассы в файле нет:
    только sha256 её нормализованного названия. День смены это день открытия."""
    parsed = parse_shifts(rows)
    if parsed is None:
        return None
    shifts, total = parsed
    skip = check_shifts(shifts, total, formulas=formulas)
    names = {sh.register for sh in shifts}
    if len(names) != 1:
        raise FileError("в отчёте по сменам %d касс: загрузка принимает одну кассу на файл" % len(names))
    name = next(iter(names))
    if not name:
        raise FileError("у смен нет названия кассы")
    import hashlib
    ordered = sorted(shifts, key=lambda sh: (sh.opened, sh.closed or sh.opened))
    days = sorted({sh.opened.date() for sh in ordered})
    lines = [{"type": "shift", "opened": sh.opened.strftime("%Y-%m-%dT%H:%M:%S"),
              "closed": sh.closed.strftime("%Y-%m-%dT%H:%M:%S") if sh.closed else None, "receipts": sh.receipts,
              "cash_kopecks": sh.cash, "card_kopecks": sh.card, "total_kopecks": sh.total} for sh in ordered]
    meta = {"type": "meta", "version": SHIFT_FILE_VERSION, "kind": "shifts", "register_key": hashlib.sha256(name.encode("utf-8")).hexdigest(),
            "first_day": days[0].isoformat(), "last_day": days[-1].isoformat(), "days": len(days), "shifts": len(lines),
            "receipts": sum(x["receipts"] for x in lines), "cash_kopecks": sum(x["cash_kopecks"] for x in lines),
            "card_kopecks": sum(x["card_kopecks"] for x in lines), "total_kopecks": sum(x["total_kopecks"] for x in lines),
            "totals_verified": not skip}
    return meta, lines


def write_shifts(info, out):
    out.write("отчёт по сменам: смен=%d, дней со сменами=%d, период=%s…%s, касс в файле=%d\n" % (
        info["shifts"], info["days"], info["first_day"], info["last_day"], info["registers"]))
    out.write("дней с несколькими сменами=%d (больше всего смен в дне=%d), смен через полночь=%d (день смены равен дню открытия), смен без закрытия=%d, "
              "пересекающихся смен=%d, смен с нулевой выручкой=%d, с отрицательной=%d\n" % (
                  info["multi_days"], info["max_per_day"], info["midnight"], info["unclosed"], info["overlaps"],
                  info["zero_shifts"], info["negative_shifts"]))
    out.write("пустых дней внутри периода=%d, самая длинная серия=%d, серий от %d дней=%d\n" % (
        info["empty_days"], info["longest_gap"], GAP_DAYS, info["gap_series"]))
    if info.get("unverified"):
        out.write("СУММЫ НЕ СВЕРЕНЫ: в итоговой строке файла формулы с сохранённым нулём (Excel не пересчитал итог), сумма смен с итогом не "
                  "сверена по колонкам: %s; тождества внутри каждой смены выполнены, файлов не записано\n" % ", ".join(info["unverified"]))
        return
    out.write("тождества файла выполнены (наличные + безналичные = итого в каждой смене и в итоговой строке, сумма смен = итоговой строке), "
              "файлов не записано\n")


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


# ------------------------------------------------------------------ shape: форма файла без значений ------------------------------------

SHAPE_ROWS_DEFAULT, SHAPE_ROWS_MAX = 40, 200
XML_MAX = 800 * 1024 * 1024  # несжатый размер листа, больше которого уровни группировки не читаются


def cell_token(v):
    """Ячейка без значения: слова 1С видны, остальное замаскировано; число показано маской цифр, дата словом."""
    if v is None:
        return None
    if isinstance(v, bool):
        return "bool"
    if isinstance(v, (datetime.datetime, datetime.date)):
        return "дата"
    if is_number(v):
        return "#" + mask_text(repr(v) if isinstance(v, float) else str(v))
    text = mask_text(v)
    return None if text == "" else "«%s»" % (text[:40] + ("…" if len(text) > 40 else ""))


def row_kind(r):
    """Что в первой непустой ячейке из первых колонок: день, итого, текст или число."""
    for j, c in enumerate(r[:DAY_COLS]):
        if c is None or (isinstance(c, str) and not c.strip()):
            continue
        if _looks_like_day(c):
            return "день", j
        if isinstance(c, str) and norm(c) == "итого":
            return "итого", j
        return ("число" if is_number(c) else "текст"), j
    return "пусто", 0


def col_ranges(js):
    out, js = [], sorted(js)
    i = 0
    while i < len(js):
        k = i
        while k + 1 < len(js) and js[k + 1] == js[k] + 1:
            k += 1
        out.append(col_letter(js[i]) if k == i else "%s-%s" % (col_letter(js[i]), col_letter(js[k])))
        i = k + 1
    return ",".join(out)


def sheet_outline(path):
    """Уровни группировки строк и объединённые диапазоны первого листа прямо из XML: только атрибуты, значений ячеек не читает.
    None, если лист не прочитан."""
    import xml.etree.ElementTree as ET
    import zipfile
    try:
        with zipfile.ZipFile(path) as z:
            rid = None
            for _ev, el in ET.iterparse(z.open("xl/workbook.xml"), events=("start",)):
                if el.tag.rsplit("}", 1)[-1] == "sheet":
                    rid = next((v for k, v in el.attrib.items() if k.rsplit("}", 1)[-1] == "id"), None)
                    break
            target = None
            for _ev, el in ET.iterparse(z.open("xl/_rels/workbook.xml.rels"), events=("start",)):
                if el.get("Id") == rid:
                    target = el.get("Target")
                    break
            if not rid or not target:
                return None
            part = target.lstrip("/") if target.startswith("/") else "xl/" + target
            if z.getinfo(part).file_size > XML_MAX:
                return None
            with z.open(part) as head:
                if b"<!ENTITY" in head.read(4096):
                    return None
            levels, merges, seq = {}, [], 0
            for _ev, el in ET.iterparse(z.open(part), events=("end",)):
                tag = el.tag.rsplit("}", 1)[-1]
                if tag == "row":
                    seq += 1
                    n = int(el.get("r") or seq)
                    seq = n
                    lvl = int(el.get("outlineLevel") or 0)
                    if lvl:
                        levels[n] = lvl
                    el.clear()
                elif tag == "mergeCell":
                    merges.append(el.get("ref") or "")
            return levels, merges
    except (KeyError, ValueError, OSError, zipfile.BadZipFile, ET.ParseError):
        return None


def shape(rows, outline, limit, out):
    """Форма отчёта без значений: первые строки в маске, уровни группировки и сводка видов строк по всему файлу."""
    levels, merges = outline if outline else ({}, [])
    out.write("строк в листе: %d, колонок до %d, уровни группировки: %s\n" % (
        len(rows), max((len(r) for r in rows), default=0), "прочитаны" if outline else "не прочитаны"))
    head = sorted((m for m in merges if _merge_top(m) <= limit), key=lambda m: (_merge_top(m), m))
    if head:
        out.write("объединённые ячейки в первых %d строках: %s\n" % (limit, " ".join(head[:40])))
    out.write("первые строки (L уровень группировки; ячейки: колонка, слова 1С видны, прочее замаскировано x и 9):\n")
    for n, r in enumerate(rows[:limit], 1):
        cells = ["%s:%s" % (col_letter(j), t) for j, t in ((j, cell_token(c)) for j, c in enumerate(r[:30])) if t]
        out.write("%4d L%d %s\n" % (n, levels.get(n, 0), " | ".join(cells) if cells else "(пусто)"))
    sig = {}
    for n, r in enumerate(rows, 1):
        if not r or all(c is None or (isinstance(c, str) and not c.strip()) for c in r):
            continue
        kind, at = row_kind(r)
        nums = [j for j, c in enumerate(r) if is_number(c)]
        key = (levels.get(n, 0), kind, col_letter(at), col_ranges(nums), sum(1 for c in r if c is not None) > len(nums) + 1)
        if key in sig:
            sig[key][0] += 1
        else:
            sig[key] = [1, n]
    out.write("виды строк по всему файлу (число, первая строка, уровень, первая ячейка, колонки с числами, есть ещё текст):\n")
    for (lvl, kind, at, nums, more), (cnt, first) in sorted(sig.items(), key=lambda kv: (-kv[1][0], kv[1][1]))[:25]:
        out.write("%7d  с строки %d  L%d  %s@%s  числа: %s%s\n" % (cnt, first, lvl, kind, at, nums or "нет", "  текст: да" if more else ""))


def _merge_top(ref):
    m = re.search(r"\d+", ref or "")
    return int(m.group(0)) if m else 10 ** 9


COLUMN_WORDS = (("qty", "количество"), ("rev", "сумма"), ("gross", "сумма без скидки"), ("disc", "скидка"), ("cost", "себестоимость"),
                ("mk", "наценка"), ("price", "цена"))


def describe(info):
    """Найденные колонки: слова 1С и буквы колонок, значений нет."""
    kind = {"amount": " (рубли)", "percent": " (проценты)", None: "",
            "single": " (%s, определено по строкам)" % ("рубли" if info["layout"] == "A" else "проценты")}[info["mk_kind"]]
    parts = ["%s=%s%s" % (w, col_letter(info["columns"][k]), kind if k == "mk" else "")
             for k, w in COLUMN_WORDS if info["columns"][k] is not None]
    return "колонки: %s; дни в колонке %s, строк шапки %d" % (", ".join(parts), col_letter(info["day_col"]), info["header_rows"])


def read_rows(path):
    import openpyxl
    wb = openpyxl.load_workbook(path, read_only=True, data_only=True)
    try:
        ws = wb.worksheets[0]
        return [list(r) for r in ws.iter_rows(values_only=True)]
    finally:
        wb.close()


def read_formula_cells(path):
    """Ячейки первого листа с формулами: множество (номер строки с единицы, номер колонки с нуля). Значения не читаются: нужен только факт
    формулы (в read_rows они заменены сохранёнными значениями)."""
    import openpyxl
    wb = openpyxl.load_workbook(path, read_only=True, data_only=False)
    try:
        found = set()
        for i, row in enumerate(wb.worksheets[0].iter_rows(values_only=True), 1):
            for j, v in enumerate(row):
                text = getattr(v, "text", v)  # формула массива приходит объектом с полем text
                if isinstance(text, str) and text.startswith("="):
                    found.add((i, j))
        return found
    finally:
        wb.close()


def _compare_returns_cmd(a, out, err):
    results = []
    for what, path, need_cost in (("продаж", a.sales, True), ("возвратов", a.returns, False)):
        if not os.path.isfile(path) or not path.lower().endswith(".xlsx"):
            err.write("отчёт %s: нужен существующий файл .xlsx\n" % what)
            return 2
        if not check_paths([path], err):
            return 2
        try:
            rows = read_rows(path)
            meta, lines = build_returns_info(rows)[:2] if not need_cost else build(rows, need_cost)
        except FileError as e:
            err.write("отчёт %s не разобран: %s\n" % (what, e))
            return 3
        except ImportError:
            err.write("нужен openpyxl (окружение profile1c)\n")
            return 2
        results.append((meta, lines))
    (sm, sl), (rm, rl) = results
    if sm["granularity"] != "item":
        err.write("в отчёте продаж нет позиций (только дни): возвратные строки не видны, сравнить нельзя\n")
        return 3
    c = compare_returns(sl, rl)
    out.write("дней в отчёте возвратов: %d, строк возвратов: %d, возвратных строк продаж за эти дни: %d\n" % (
        c["return_days"], c["return_lines"], c["sales_return_lines"]))
    out.write("дней возвратов: нет в отчёте продаж %d, без возвратных строк в продажах %d, с равными возвратными строками %d, с отличающимися %d\n" % (
        c["absent"], c["no_negative"], c["equal"], c["differ"]))
    out.write("вывод: %s\n" % c["verdict"])
    if getattr(a, "days", False):
        for key, word in (("days_absent", "дни возвратов, которых нет в отчёте продаж"),
                          ("days_no_negative", "дни возвратов без возвратных строк в продажах"),
                          ("days_differ", "дни возвратов с отличающимися возвратными строками")):
            if c[key]:
                out.write("%s: %s\n" % (word, ", ".join(c[key])))
    return 0


def _check_file(path, out, err, need_cost=True):
    """Разбор одного отчёта без записи: на экран только счётчики; код 0, 2 или 3."""
    try:
        rows = read_rows(path)
        checks = build_checks(rows)
        shifts = None if checks is not None else build_shifts(rows, lambda: read_formula_cells(path))
        if checks is not None:
            meta, lines, info = checks
        elif shifts is None:
            meta, lines, info = build_info(rows, need_cost)
    except FileError as e:
        err.write("файл не разобран: %s\n" % e)
        return 3
    except ImportError:
        err.write("нужен openpyxl (окружение profile1c)\n")
        return 2
    if shifts is not None:
        write_shifts(shifts, out)
        return 0
    c = summarize(meta, lines)
    out.write("раскладка=%s детализация=%s дней=%d строк=%d период=%s…%s\n" % (
        meta["layout"], meta["granularity"], meta["days"], meta["lines"], meta["first_day"], meta["last_day"]))
    if info.get("kind") == "checks":
        out.write(describe_checks(info) + "\n")
        out.write("товарных строк=%d, строк чеков=%d, товарных строк без чеков=%d, возвратных строк=%d\n" % (
            info["products"], info["checks"], info["without_checks"], c["returns"]))
        out.write("чеков без даты открытия=%d, с днём открытия не равным дню в тексте=%d, с днём закрытия не равным дню в тексте=%d\n" % (
            info["no_open"], info["open_other_day"], info["close_other_day"]))
        out.write("тождества файла выполнены (чеки равны товарной строке, товарные строки равны итогу), файлов не записано\n")
        return 0
    out.write(describe(info) + "\n")
    out.write("строк с себестоимостью=%d без себестоимости=%d возвратных=%d пустых дней внутри периода=%d, самая длинная серия=%d, серий от %d дней=%d\n" % (
        c["with_cost"], c["without_cost"], c["returns"], c["empty_days"], c["longest_gap"], GAP_DAYS, c["gap_series"]))
    out.write("позиций без единого числа пропущено=%d, позиций без выручки (выручка принята 0)=%d\n" % (
        info["skipped_items"], info["zero_revenue_items"]))
    out.write("тождества файла выполнены, файлов не записано\n")
    return 0


_NOT_NAME = frozenset(("продажи", "возвраты", "закупки", "остатки"))


def _name_words(path):
    """Слова имени файла от четырёх букв (названия магазинов и баз), без слов вида отчёта: по ним отчёты продаж и возвратов находят пару."""
    stem = os.path.splitext(os.path.basename(path))[0]
    return {w.casefold() for w in re.findall(r"[^\W\d_]{4,}", stem)} - _NOT_NAME


def _kind_files(d, prefix):
    """Файлы каталога, имя которых начинается со слова вида отчёта; временные файлы Excel («~$…») под него не подходят."""
    return sorted(os.path.join(d, f) for f in os.listdir(d)
                  if f.casefold().startswith(prefix) and f.lower().endswith(".xlsx"))


def _masked(path):
    return mask_text(os.path.splitext(os.path.basename(path))[0])


def pair_reports(sales, returns):
    """Пары (продажи, возвраты) по общему слову имени; пара берётся, только если выбор взаимно однозначный. Остальное в списках без пары."""
    cand_s = {s: [r for r in returns if _name_words(s) & _name_words(r)] for s in sales}
    cand_r = {r: [s for s in sales if _name_words(s) & _name_words(r)] for r in returns}
    pairs = [(s, c[0]) for s, c in cand_s.items() if len(c) == 1 and len(cand_r[c[0]]) == 1]
    return pairs, [s for s in sales if s not in {p[0] for p in pairs}], [r for r in returns if r not in {p[1] for p in pairs}]


def _check_all(a, out, err):
    """Все отчёты продаж и возвратов каталога: check по каждому и compare-returns по каждой паре; имена файлов в выводе замаскированы."""
    if not os.path.isdir(a.dir):
        err.write("нужен существующий каталог\n")
        return 2
    if not check_paths([a.dir], err):
        return 2
    sales, returns = _kind_files(a.dir, "продажи"), _kind_files(a.dir, "возвраты")
    code = 0
    out.write("===== CHECK: отчёты продаж (файлов %d)\n" % len(sales))
    for i, f in enumerate(sales, 1):
        out.write("== продажи %d: %s\n" % (i, _masked(f)))
        code = max(code, _check_file(f, out, out))
    out.write("===== CHECK: отчёты возвратов, себестоимость не требуется (файлов %d)\n" % len(returns))
    for i, f in enumerate(returns, 1):
        out.write("== возвраты %d: %s\n" % (i, _masked(f)))
        code = max(code, _check_file(f, out, out, need_cost=False))
    pairs, lone_s, lone_r = pair_reports(sales, returns)
    out.write("===== COMPARE-RETURNS: пар %d\n" % len(pairs))
    for i, (s, r) in enumerate(pairs, 1):
        out.write("== пара %d: %s + %s\n" % (i, _masked(s), _masked(r)))
        code = max(code, _compare_returns_cmd(argparse.Namespace(sales=s, returns=r, days=getattr(a, "days", False)), out, out))
    for f in lone_s + lone_r:
        out.write("без пары: %s\n" % _masked(f))
        code = max(code, 3)
    return code


def _check_shifts_dir(a, out, err):
    """Все файлы .xlsx каталога (с вложенными) как отчёты по сменам: check по каждому, имена файлов замаскированы; файл другого вида даёт код 3."""
    if not os.path.isdir(a.dir):
        err.write("нужен существующий каталог\n")
        return 2
    if not check_paths([a.dir], err):
        return 2
    files = sorted(os.path.join(d, f) for d, _sub, names in os.walk(a.dir) for f in names
                   if f.lower().endswith(".xlsx") and not f.startswith("~$"))
    if not files:
        err.write("в каталоге нет файлов .xlsx\n")
        return 2
    code = 0
    out.write("===== CHECK: отчёты по сменам (файлов %d)\n" % len(files))
    for i, f in enumerate(files, 1):
        out.write("== смены %d: %s\n" % (i, _masked(f)))
        try:
            info = build_shifts(read_rows(f), lambda f=f: read_formula_cells(f))
        except FileError as e:
            out.write("файл не разобран: %s\n" % e)
            code = max(code, 3)
            continue
        except ImportError:
            err.write("нужен openpyxl (окружение profile1c)\n")
            return 2
        if info is None:
            out.write("файл не разобран: это не отчёт по сменам (нет колонок даты открытия и закрытия смены)\n")
            code = max(code, 3)
            continue
        write_shifts(info, out)
    return code


def _parse_shifts_cmd(a, out, err):
    """parse-shifts: файл смен одной кассы; на экран только счётчики, названия кассы нет нигде."""
    try:
        built = build_shift_file(read_rows(a.input), lambda: read_formula_cells(a.input))
    except FileError as e:
        err.write("файл не разобран: %s\n" % e)
        return 3
    except ImportError:
        err.write("нужен openpyxl (окружение profile1c)\n")
        return 2
    if built is None:
        err.write("файл не разобран: это не отчёт по сменам (нет колонок даты открытия и закрытия смены)\n")
        return 3
    meta, lines = built
    write_private(a.out, "".join(json.dumps(x, ensure_ascii=False, sort_keys=True) + "\n" for x in [meta] + lines))
    out.write("смен=%d, дней=%d, период=%s…%s, чеков в файле=%d, суммы итоговой строки %s\n" % (
        meta["shifts"], meta["days"], meta["first_day"], meta["last_day"], meta["receipts"], "сверены" if meta["totals_verified"] else "НЕ СВЕРЕНЫ (формулы с сохранённым нулём)"))
    return 0


def _compare_ofd_cmd(a, out, err):
    """Продажи и возвраты магазинов (каталог отчётов) против выручки смен (каталог ОФД): какая касса какому магазину по дням, как сходятся суммы в
    дни возвратов. Без значений: счётчики, доли и слова; имена файлов замаскированы."""
    for d in (a.dir, a.shifts):
        if not os.path.isdir(d):
            err.write("нужен существующий каталог\n")
            return 2
    if not check_paths([a.dir, a.shifts], err):
        return 2
    files = sorted(os.path.join(d, f) for d, _sub, names in os.walk(a.shifts) for f in names if f.lower().endswith(".xlsx") and not f.startswith("~$"))
    try:
        regs = []
        for f in files:
            parsed = parse_shifts(read_rows(f))
            if parsed is not None:
                regs.append((f, shift_day_sums(parsed[0])))
        sales_files, returns_files = _kind_files(a.dir, "продажи"), _kind_files(a.dir, "возвраты")
        pairs, lone_s, lone_r = pair_reports(sales_files, returns_files)
        parsed_pairs = []
        for sf, rf in pairs:
            parsed_pairs.append((sf, rf, day_sums(build(read_rows(sf))[1]), day_sums(build_returns_info(read_rows(rf))[1])))
    except FileError as e:
        err.write("файл не разобран: %s\n" % e)
        return 3
    except ImportError:
        err.write("нужен openpyxl (окружение profile1c)\n")
        return 2
    if not regs:
        err.write("в каталоге ОФД нет отчётов по сменам\n")
        return 3
    out.write("===== COMPARE-OFD: пар продажи+возвраты %d, файлов смен %d (допуск совпадения суммы дня %d руб.)\n" % (len(parsed_pairs), len(regs), OFD_TOL // 100))
    for f in lone_s + lone_r:
        out.write("без пары: %s\n" % _masked(f))
    for i, (sf, rf, sales, rets) in enumerate(parsed_pairs, 1):
        out.write("== пара %d: %s + %s\n" % (i, _masked(sf), _masked(rf)))
        fits = []
        for j, (_f, ofd) in enumerate(regs, 1):
            common, fit, c = ofd_fit(sales, rets, ofd)
            fits.append((fit / common if common >= OFD_MIN_DAYS else 0.0, common, j, c))
        out.write("   доля общих дней, где сумма сходится хоть в одном толковании, по файлам смен: %s\n" % "; ".join(
            "смены %d: %s (общих дней %d)" % (j, "—" if common < OFD_MIN_DAYS else "%d%%" % round(100 * share), common) for share, common, j, _c in fits))
        ranked = sorted(fits, key=lambda x: -x[0])
        best = ranked[0]
        if best[0] < OFD_MIN_SHARE or (len(ranked) > 1 and ranked[1][0] >= best[0] * 0.8 and ranked[1][0] >= OFD_MIN_SHARE):
            out.write("   какая касса этому магазину, по суммам не определить (нужна общая часть периода и суммы дня, совпадающие хотя бы у %d%% дней)\n" % round(100 * OFD_MIN_SHARE))
            continue
        c = best[3]
        out.write("   кассе соответствуют смены %d; дней возвратов в пересечении %d (возврат до %d руб. не различает: %d)\n" % (
            best[2], c["return_days"], 2 * OFD_TOL // 100, c["tiny"]))
        out.write("   по дням возвратов: продажи = ОФД %d; продажи минус возвраты = ОФД %d; продажи плюс возвраты = ОФД %d; ни одно толкование %d\n" % (
            c["same"], c["gross"], c["net"], c["none"]))
        out.write("   вывод: %s\n" % ofd_verdict(c))
    return 0


def main(argv=None, out=None, err=None):
    out, err = out or sys.stdout, err or sys.stderr
    ap = argparse.ArgumentParser(prog="storesales", description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("parse", help="разобрать отчёт продаж в sales.jsonl")
    p.add_argument("--input", required=True)
    p.add_argument("--out", required=True)
    ps = sub.add_parser("parse-shifts", help="разобрать отчёт «выручка по сменам» одной кассы в shifts.jsonl")
    ps.add_argument("--input", required=True)
    ps.add_argument("--out", required=True)
    c = sub.add_parser("check", help="разобрать отчёт и проверить тождества без записи файлов: на экран только счётчики")
    c.add_argument("--input", required=True)
    c.add_argument("--returns", action="store_true", help="отчёт возвратов: колонка себестоимости не требуется")
    k = sub.add_parser("check-all", help="check по всем отчётам продаж и возвратов каталога и compare-returns по парам; имена файлов замаскированы")
    k.add_argument("--dir", required=True)
    k.add_argument("--days", action="store_true", help="для каждой пары напечатать даты дней возвратов, которых нет в продажах или у которых нет возвратных строк")
    sh = sub.add_parser("check-shifts", help="check по всем отчётам «выручка по сменам» каталога (с вложенными); имена файлов замаскированы")
    sh.add_argument("--dir", required=True)
    o = sub.add_parser("compare-ofd", help="вычтены ли возвраты: суммы дней продаж и возвратов магазинов против выручки смен (ОФД); на экран только счётчики")
    o.add_argument("--dir", required=True, help="каталог отчётов продажи*.xlsx и возвраты*.xlsx")
    o.add_argument("--shifts", required=True, help="каталог отчётов по сменам (с вложенными)")
    h = sub.add_parser("shape", help="форма отчёта без значений: первые строки и виды строк, слова 1С видны, прочее замаскировано")
    h.add_argument("--input", required=True)
    h.add_argument("--rows", type=int, default=SHAPE_ROWS_DEFAULT)
    r = sub.add_parser("compare-returns", help="вычтены ли возвраты в отчёте продаж: сравнение двух отчётов, на экран только счётчики")
    r.add_argument("--sales", required=True)
    r.add_argument("--returns", required=True)
    r.add_argument("--days", action="store_true", help="напечатать даты дней возвратов, которых нет в продажах, без возвратных строк и с отличиями (суммы не печатаются)")
    try:
        a = ap.parse_args(argv)
    except SystemExit as e:
        return 2 if e.code else 0
    if a.cmd == "compare-returns":
        return _compare_returns_cmd(a, out, err)
    if a.cmd == "check-all":
        return _check_all(a, out, err)
    if a.cmd == "check-shifts":
        return _check_shifts_dir(a, out, err)
    if a.cmd == "compare-ofd":
        return _compare_ofd_cmd(a, out, err)
    if not os.path.isfile(a.input):
        err.write("входной файл не найден\n")
        return 2
    if not a.input.lower().endswith(".xlsx"):
        err.write("нужен файл .xlsx\n")
        return 2
    if not check_paths([a.input] + ([a.out] if a.cmd in ("parse", "parse-shifts") else []), err):
        return 2
    if a.cmd == "shape":
        if not 1 <= a.rows <= SHAPE_ROWS_MAX:
            err.write("--rows от 1 до %d\n" % SHAPE_ROWS_MAX)
            return 2
        try:
            rows = read_rows(a.input)
        except ImportError:
            err.write("нужен openpyxl (окружение profile1c)\n")
            return 2
        shape(rows, sheet_outline(a.input), a.rows, out)
        return 0
    if a.cmd == "parse-shifts":
        return _parse_shifts_cmd(a, out, err)
    if a.cmd == "check":
        return _check_file(a.input, out, err, need_cost=not a.returns)
    try:
        meta, lines, info = build_info(read_rows(a.input))
    except FileError as e:
        err.write("файл не разобран: %s\n" % e)
        return 3
    except ImportError:
        err.write("нужен openpyxl (окружение profile1c)\n")
        return 2
    text = "".join(json.dumps(x, ensure_ascii=False, sort_keys=True) + "\n" for x in [meta] + lines)
    write_private(a.out, text)
    out.write("раскладка=%s детализация=%s дней=%d строк=%d период=%s…%s\n" % (
        meta["layout"], meta["granularity"], meta["days"], meta["lines"], meta["first_day"], meta["last_day"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
