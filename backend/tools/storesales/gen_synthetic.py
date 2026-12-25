# -*- coding: utf-8 -*-
"""Генератор синтетических отчётов «Продажи товаров» магазинной базы (выдуманные данные, настоящих значений здесь нет).

Четыре раскладки одной и той же информации (проект: `docs/design/store-sales-loader.md`, раздел 3):
  * «D» (вид отчётов «Далион», по структуре настоящих образцов): три строки шапки с объединёнными группами («Продажи»: цена, сумма
    (без ск.), скидка, сумма; «Себестоимость»: цена, сумма; «Наценка»: цена, сумма, процент, процент (ск.)), колонка «№ п/п» первой,
    дни и артикулы во второй колонке, название позиции в пятой, «Итого» и строка склада перед днями; наценка в рублях и в процентах;
  * «R» (вид отчётов «Розница»): одна строка шапки «Количество, Выручка, Без скидки, Скидка, Себестоимость, Наценка», склад, день и
    позиция в первой колонке, единица во второй, наценка только в процентах к себестоимости;
  * «A» и «B»: первые придуманные раскладки (шапка «Период, день» в первой колонке и «Склад, День, Номенклатура»), остаются как
    дополнительные формы шапки для тестов разборщика, который определяет колонки по тексту шапки, а не по положению.
Отдельно отчёт «выручка по сменам» кассы (ОФД): `synthetic_shifts` и `build_shifts_workbook`, строка = смена (раздел внизу файла).
Иерархия «склад → день → позиция»; у отчёта «только по дням» строк позиций нет. Вид наценки разборщика: «A» рубли (D, A), «B»
проценты (R, B): `KIND`.

Положения ячеек D и R взяты из структуры настоящих отчётов; значения только выдуманные. Все числа Decimal, по построению тождества
файла выполнены; `faults` ломает одно тождество для тестов разборщика.
"""
import io
import datetime
import random
from decimal import Decimal, ROUND_HALF_UP
from collections import namedtuple

import openpyxl

CENT = Decimal("0.01")
Item = namedtuple("Item", "name unit qty revenue cost discount")
Day = namedtuple("Day", "date items")

LAYOUTS = ("A", "B", "D", "R", "T")
KIND = {"A": "A", "B": "B", "D": "A", "R": "B", "T": "B"}  # раскладка разборщика по виду наценки: A в рублях, B в процентах
FAULTS = ("item_sum", "day_sum", "total", "markup", "gross")


def q(x):
    return Decimal(x).quantize(CENT, rounding=ROUND_HALF_UP)


def item(name, qty, revenue, cost, unit="шт", discount="0"):
    """Позиция дня; себестоимость None это пустая ячейка."""
    return Item(name, unit, Decimal(str(qty)), q(revenue), None if cost is None else q(cost), q(discount))


def synthetic_days(seed=1, start=datetime.date(2026, 3, 1), n_days=10, n_items=6, zero_cost_rate=0.1, loss_rate=0.05,
                   suspect_rate=0.02, return_rate=0.04, skip_every=0):
    """Детерминированный набор дней: обычные позиции, нули себестоимости, «себестоимость выше цены», «в 5 раз выше», возвраты."""
    rnd = random.Random(seed)
    out = []
    for i in range(n_days):
        d = start + datetime.timedelta(days=i)
        if skip_every and (i + 1) % skip_every == 0:
            continue
        items = []
        for k in range(1, n_items + 1):
            qty = Decimal(rnd.randint(1, 9))
            price = Decimal(rnd.randint(30, 900))
            rev = q(qty * price)
            cost = q(rev * Decimal(rnd.randint(35, 80)) / 100)
            x = rnd.random()
            if x < zero_cost_rate:
                cost = None
            elif x < zero_cost_rate + loss_rate:
                cost = q(rev * Decimal("1.4"))
            elif x < zero_cost_rate + loss_rate + suspect_rate:
                cost = q(rev * 7)
            elif x < zero_cost_rate + loss_rate + suspect_rate + return_rate:
                qty, rev = -qty, -rev
                cost = None if cost is None else -cost
            disc = q(rev * Decimal("0.05")) if rnd.random() < 0.2 and rev > 0 else Decimal("0.00")
            items.append(Item("Товар %d" % k, "шт", qty, rev, cost, disc))
        out.append(Day(d, items))
    return out


def sums(items):
    """Итоги набора позиций: количество, сумма без скидки, скидка, выручка, себестоимость (пустая считается нулём)."""
    qty = sum((i.qty for i in items), Decimal(0))
    disc = sum((i.discount for i in items), Decimal(0))
    rev = sum((i.revenue for i in items), Decimal(0))
    cost = sum((i.cost or Decimal(0) for i in items), Decimal(0))
    return qty, rev + disc, disc, rev, cost


def markup_pct(rev, cost):
    """Процент наценки к себестоимости (раскладка Б); у нулевой себестоимости ячейка пустая."""
    if cost == 0:
        return None
    return float(((rev - cost) / cost * 100).quantize(CENT, rounding=ROUND_HALF_UP))


def _num(x):
    return None if x is None else float(x)


def _day_cell(date, as_excel):
    return datetime.datetime(date.year, date.month, date.day) if as_excel else date.strftime("%d.%m.%Y")


def build_workbook(days, layout="A", granularity="item", warehouse="Склад 1", date_as_excel=False, faults=(), returns=False):
    """Книга Excel с отчётом; `faults` из FAULTS ломает ровно одно тождество (для тестов разборщика). `returns` только для «T»:
    отчёт возвратов (колонка «Сумма, ₽», себестоимости нет, наценка прочерком)."""
    if returns and layout != "T":
        raise ValueError("returns только для раскладки T")
    if layout not in LAYOUTS or granularity not in ("item", "day"):
        raise ValueError("раскладка A или B, детализация item или day")
    for f in faults:
        if f not in FAULTS:
            raise ValueError("неизвестный дефект: " + f)
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "Отчёт"
    all_items = [i for d in days for i in d.items]
    t = list(sums(all_items))
    t_rev = t[3] + (Decimal("1.00") if "total" in faults else Decimal(0))  # дефект только в ячейке выручки итога
    first = days[0].date.strftime("%d.%m.%Y") if days else ""
    last = days[-1].date.strftime("%d.%m.%Y") if days else ""
    if layout == "D":
        ws.append(["Продажи товаров"])
        ws.append(["Период: %s - %s" % (first, last)])
        ws.append(["Отбор: нет"])
        ws.append(["№ п/п", "Период, день", "Итого"])
        ws.append([None, None, None, None, None, "Остаток", "Количество", "Количество (ед. отч.)", "Продажи", None, None, None,
                   "Себестоимость", None, "Наценка"])
        ws.append([None] * 8 + ["Цена", "Сумма (без ск.)", "Скидка", "Сумма", "Цена", "Сумма", "Цена", "Сумма", "Процент", "Процент (ск.)"])
        for label in ("Итого", warehouse):
            ws.append(_d_row(label, None, t, t_rev, None, False))
    elif layout == "T":
        ws.append(["Склад", None, "Количество", "Сумма, ₽" if returns else "Выручка, ₽", "Сумма без скидки", "Сумма скидки",
                   "Себестоимость, ₽", "Наценка"])
        ws.append(["День"])
        ws.append(["Номенклатура", "Ед.", None, None, None, None, None, None])
        for col in "CDEFGH":
            ws.merge_cells("%s1:%s3" % (col, col))
        ws.append(_t_row(warehouse, None, t, t_rev, returns, False))
    elif layout == "R":
        ws.append(["Продажи товаров"])
        ws.append(["Период: %s - %s" % (first, last)])
        ws.append(["Склад, день, номенклатура", "Ед. изм.", "Количество", "Выручка", "Без скидки", "Скидка", "Себестоимость", "Наценка"])
        ws.append([warehouse, None, _num(t[0]), _num(t_rev), _num(t[1]), _num(t[2]), _num(t[4]), markup_pct(t[3], t[4])])
    elif layout == "A":
        ws.append(["Продажи товаров"])
        ws.append(["Период: %s - %s" % (first, last)])
        ws.append([])
        ws.append(["Отбор: нет"])
        ws.append([])
        ws.append(["Период, день", "Количество", "Продажи", None, None, None, "Себестоимость", "Наценка"])
        ws.append([None, None, "Цена", "Сумма (без ск.)", "Скидка", "Сумма", None, None])
        ws.append(["Итого", _num(t[0]), None, _num(t[1]), _num(t[2]), _num(t_rev), _num(t[4]), _num(t[3] - t[4])])
        ws.append([warehouse, _num(t[0]), None, _num(t[1]), _num(t[2]), _num(t_rev), _num(t[4]), _num(t[3] - t[4])])
    else:
        ws.append(["Склад", None, "Количество", "Сумма без скидки", "Скидка", "Сумма", "Себестоимость", "Наценка"])
        ws.append(["День"])
        ws.append(["Номенклатура", "Ед."])
        ws.append([warehouse, None, _num(t[0]), _num(t[1]), _num(t[2]), _num(t_rev), _num(t[4]), markup_pct(t[3], t[4])])
    for di, d in enumerate(days):
        s = list(sums(d.items))
        shift = Decimal("0.01") if ("day_sum" in faults and di == 0) else Decimal(0)
        _write_row(ws, layout, _day_cell(d.date, date_as_excel), None, s, None, day_row=True, rev_shift=shift)
        if granularity == "day":
            continue
        for ii, it in enumerate(d.items):
            s = list(sums([it]))
            price = (it.revenue / it.qty) if it.qty != 0 else None
            shift = Decimal("0.50") if ("item_sum" in faults and di == 0 and ii == 0) else Decimal(0)
            if "gross" in faults and di == 0 and ii == 1:
                s[1] = s[1] + Decimal("3.00")
            _write_row(ws, layout, it.name, it.unit, s, price, day_row=False, cost_empty=it.cost is None, rev_shift=shift,
                       fault_markup=("markup" in faults and di == 0 and ii == 0), returns=returns)
    if layout == "T":
        ws.append(_t_row("Итого", None, t, t_rev, returns, False))
    return wb


def _t_row(label, unit, s, rev, returns, cost_empty, fault_markup=False):
    """Строка раскладки «T» (по структуре отчётов третьей базы): подпись и единица, количество, выручка, без скидки, скидка,
    себестоимость, наценка в процентах; у отчёта возвратов себестоимости нет, а наценка прочерком."""
    qty, gross, disc, _rev, cost = s
    if returns:
        return [label, unit, _num(qty), _num(rev), _num(gross), _num(disc), None, "-"]
    pct = None if cost_empty else markup_pct(_rev, cost)
    if fault_markup and pct is not None:
        pct = pct + 7.0
    return [label, unit, _num(qty), _num(rev), _num(gross), _num(disc), None if cost_empty else _num(cost), pct]


def _d_row(label, name, s, rev, price, cost_empty, fault_markup=False):
    """Строка раскладки «D»: итог, склад, день или позиция; `name` только у позиции (название в пятой колонке)."""
    qty, gross, disc, _rev, cost = s
    r = [None] * 18
    r[1], r[4] = label, name
    r[6], r[7] = _num(qty), _num(qty)
    r[8] = None if price is None else _num(q(price))
    r[9], r[10], r[11] = _num(gross), _num(disc), _num(rev)
    if not cost_empty:
        r[13] = _num(cost)
        r[15] = _num(_rev - cost + (Decimal("5.00") if fault_markup else 0))
        r[16] = markup_pct(_rev, cost)
    return r


def _write_row(ws, layout, label, unit, s, price, day_row, cost_empty=False, fault_markup=False, rev_shift=Decimal(0), returns=False):
    qty, gross, disc, rev, cost = s
    if layout == "T":
        ws.append(_t_row(label, unit, s, rev + rev_shift, returns, cost_empty, fault_markup))
        ws.row_dimensions[ws.max_row].outlineLevel = 1 if day_row else 2  # дни и позиции в одной колонке, различаются уровнем группировки
        return
    if layout == "D":
        if day_row:
            ws.append(_d_row(label, None, s, rev + rev_shift, None, cost_empty, fault_markup))
        else:
            ws.append(_d_row(unit_code(label), label, s, rev + rev_shift, price, cost_empty, fault_markup))
        return
    if layout in ("B", "R"):
        pct = None if cost_empty else markup_pct(rev, cost)
        if fault_markup and pct is not None:
            pct += 7.0
        ws.append([label, None if day_row else unit, _num(qty), _num(rev + rev_shift), _num(gross), _num(disc),
                   None if cost_empty else _num(cost), pct] if layout == "R" else
                  [label, None if day_row else unit, _num(qty), _num(gross), _num(disc), _num(rev + rev_shift),
                   None if cost_empty else _num(cost), pct])
        return
    if layout == "A":
        mk = None if cost_empty else _num(rev - cost + (Decimal("5.00") if fault_markup else 0))
        ws.append([label, _num(qty), None if (day_row or price is None) else _num(q(price)), _num(gross), _num(disc), _num(rev + rev_shift),
                   None if cost_empty else _num(cost), mk])


def unit_code(name):
    """Артикул позиции раскладки «D» (во второй колонке у строки позиции): выдуманный, из названия."""
    return "Арт-" + "".join(ch for ch in name if ch.isdigit()).zfill(3)


def save(path, days, **kw):
    build_workbook(days, **kw).save(path)


def fixture_days():
    """Фиксированный набор для образцов нормализованного файла в Go-тестах (`backend/internal/storesales/testdata`)."""
    return synthetic_days(seed=11, start=datetime.date(2026, 3, 1), n_days=6, n_items=5, zero_cost_rate=0.2, loss_rate=0.15,
                          suspect_rate=0.1, return_rate=0.1, skip_every=4)


# ------------------------------------------------------------------ выручка по сменам кассы (ОФД) ---------------------------------------

SHIFT_FAULTS = ("row", "close_before_open", "cash_card_swap", "total_identity", "no_total_row", "two_total_rows", "no_open")
Shift = namedtuple("Shift", "register opened closed cash card")


def synthetic_shifts(seed=1, start=datetime.date(2026, 7, 1), n_days=10, register="Касса 1", double_every=0, skip_every=0, night_every=0,
                     unclosed_day=0):
    """Смены одной кассы: по одной в день (с 09:00 до 21:00); каждая `double_every`-я смена день делится на две; каждый `skip_every`-й день
    без смен; каждая `night_every`-я смена закрывается в 01:00 следующего дня; смена номера `unclosed_day` (с единицы) без закрытия."""
    rnd = random.Random(seed)
    out = []
    for i in range(n_days):
        d = start + datetime.timedelta(days=i)
        if skip_every and (i + 1) % skip_every == 0:
            continue
        at = lambda h, m=0, day=d: datetime.datetime(day.year, day.month, day.day, h, m)
        if double_every and (i + 1) % double_every == 0:
            spans = [(at(9), at(14)), (at(14, 30), at(21))]
        elif night_every and (i + 1) % night_every == 0:
            nxt = d + datetime.timedelta(days=1)
            spans = [(at(9), datetime.datetime(nxt.year, nxt.month, nxt.day, 1))]
        else:
            spans = [(at(9), at(21))]
        for opened, closed in spans:
            cash = q(Decimal(rnd.randint(200000, 900000)) / 100)
            card = q(Decimal(rnd.randint(100000, 700000)) / 100)
            out.append(Shift(register, opened, closed, cash, card))
    if unclosed_day:
        x = out[unclosed_day - 1]
        out[unclosed_day - 1] = x._replace(closed=None)
    return out


def _shift_row(register, opened, closed, cash, card, as_text):
    total = cash + card
    receipts = max(1, int(total / 450))
    cash_receipts = max(1, int(cash / 450))
    avg = float(total / receipts) + 1e-11  # настоящий отчёт хранит средний чек с длинным хвостом знаков; разборщик эту колонку не читает

    def moment(x):
        if x is None:
            return None
        return x.strftime("%d.%m.%Y %H:%M:%S") if as_text else x
    return [register, moment(opened), moment(closed), float(cash_receipts), float(receipts), avg, _num(cash), _num(card), _num(total)]


def build_shifts_workbook(shifts, faults=(), date_as_text=False, formula_totals=False):
    """Книга Excel с отчётом по сменам (шапка из двух строк с объединёнными ячейками, затем смены, затем итог); `faults` из SHIFT_FAULTS
    ломает ровно одно тождество или структуру (для тестов разборщика)."""
    for f in faults:
        if f not in SHIFT_FAULTS:
            raise ValueError("неизвестный дефект: " + f)
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "Отчёт"
    ws.append(["Организация", None, None, "Показатели: ККМ, Выручка"])
    ws.append(["Кассовая смена", "Дата/время открытия смены", "Дата/время закрытия смены", "Кол-во наличных чеков", "Кол-во чеков всего",
               "Средний чек", "Выручка наличными", "Выручка безналичными", "Выручка итого"])
    ws.merge_cells("A1:C1")
    ws.merge_cells("D1:I1")
    for i, s in enumerate(shifts):
        row = _shift_row(s.register, s.opened, s.closed, s.cash, s.card, date_as_text)
        if i == 0 and "row" in faults:
            row[8] += 1.0
        if i == 0 and "close_before_open" in faults:
            row[2] = row[1] - datetime.timedelta(hours=1) if not date_as_text else s.opened.replace(hour=0).strftime("%d.%m.%Y %H:%M:%S")
        if i == 0 and "no_open" in faults:
            row[1] = None
        ws.append(row)
    cash = sum((s.cash for s in shifts), Decimal(0))
    card = sum((s.card for s in shifts), Decimal(0))
    total = ["Итого", None, None, None, None, None, _num(cash), _num(card), _num(cash + card)]
    if formula_totals:  # как в настоящих файлах: итог это формулы SUBTOTAL (значения в них задаёт save_shifts)
        last = len(shifts) + 2
        total[6:9] = ["=SUBTOTAL(9,%s3:%s%d)" % (c, c, last) for c in "GHI"]
    if "cash_card_swap" in faults:
        total[6], total[7] = _num(cash - 1), _num(card + 1)
    if "total_identity" in faults:
        total[8] = _num(cash + card + 1)
    if "no_total_row" not in faults:
        ws.append(total)
    if "two_total_rows" in faults:
        ws.append(total)
    return wb


def set_cached_formula_values(path, value):
    """Подставляет `value` как сохранённое значение всех формул листа файла `path` (openpyxl кэш формул не пишет, пустое значение читается
    как None; Excel, не пересчитавший итог, оставляет в формуле сохранённый ноль)."""
    import re
    import zipfile
    with zipfile.ZipFile(path) as src:
        items = [(i, src.read(i.filename)) for i in src.infolist()]
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as dst:
        for item, data in items:
            if item.filename == "xl/worksheets/sheet1.xml":
                text, n = re.subn(r"<v\s*/>|<v></v>", "<v>%s</v>" % value, data.decode("utf-8"))
                assert n, "openpyxl записал формулы иначе, чем ожидалось"
                data = text.encode("utf-8")
            dst.writestr(item, data)


def save_shifts(path, shifts, cached_totals=None, **kw):
    """Сохраняет книгу смен. С `formula_totals=True` итог это формулы SUBTOTAL; `cached_totals` задаёт сохранённое в них значение (число)."""
    build_shifts_workbook(shifts, **kw).save(path)
    if cached_totals is not None:
        set_cached_formula_values(path, cached_totals)


# ------------------------------------------------------------------ возвраты по чекам (товар, под ним строки чеков) ----------------------------

CHECK_FAULTS = ("check_sum", "product_sum", "no_total", "no_checks", "check_first", "bad_day", "no_dates", "total")
ReturnCheck = namedtuple("ReturnCheck", "day qty revenue open_day close_day")
ReturnProduct = namedtuple("ReturnProduct", "code checks")


def return_check(day, qty, revenue, open_day=None, close_day=None):
    """Строка чека возврата за `day` (дата дня в тексте «Чек № … от дд.мм.гггг»); дни открытия и закрытия по умолчанию равны ему."""
    return ReturnCheck(day, qty, Decimal(revenue), open_day or day, close_day or open_day or day)


def build_check_returns_workbook(products, faults=(), date_as_text=False):
    """Книга Excel с отчётом возвратов по чекам (раскладка настоящих отчётов «Далион»: две строки шапки, товарная строка и под ней строки
    чеков «Чек № … от дд.мм.гггг» с датами открытия и закрытия в двух последних колонках, строка «Итого»); количества и суммы отрицательные.
    `faults` ломает одно тождество или структуру (для тестов разборщика)."""
    for f in faults:
        if f not in CHECK_FAULTS:
            raise ValueError("неизвестный дефект: " + f)
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "Отчёт"
    ws.append([])
    ws.append(["Отчёт по возвратам за период"])
    ws.append([])
    ws.append(["Отбор:", None, None, "Возврат: да"])
    ws.append([])
    ws.append(["№ п/п", "Артикул", None, None, "Код", "Номенклатура", None, None, "Итого"])
    ws.append(["№ п/п", "Чек", None, None, None, None, None, None, "Количество", "Сумма", "Сумма округления", "Сумма скидки",
               "Сумма скидки без округления", "Цена", "Дата открытия", "Дата закрытия"])
    ws.merge_cells("B6:D6")
    ws.merge_cells("F6:H6")
    ws.merge_cells("I6:P6")

    def moment(day, hour):
        m = datetime.datetime(day.year, day.month, day.day, hour, 5, 9)
        return m.strftime("%d.%m.%Y %H:%M:%S") if date_as_text else m
    tq, tr = Decimal(0), Decimal(0)
    for i, pr in enumerate(products, 1):
        qty = sum((c.qty for c in pr.checks), Decimal(0))
        rev = sum((c.revenue for c in pr.checks), Decimal(0))
        if i == 1 and "product_sum" in faults:
            rev += 1
        tq, tr = tq + qty, tr + rev
        price = abs(rev / qty) if qty else Decimal(0)
        if "no_checks" in faults and i == 1:
            ws.append([i, "A%04d" % i, None, None, 1000 + i, "Товар %d" % i, None, None, _num(qty), _num(rev), None, None, None, _num(price)])
            continue
        prow = [i, "A%04d" % i, None, None, 1000 + i, "Товар %d" % i, None, None, _num(qty), _num(rev), None, None, None, _num(price)]
        crows = []
        for k, c in enumerate(pr.checks):
            text = "Чек №%d от %s" % (100 * i + k, c.day.strftime("%d.%m.%Y"))
            crow = [i, text, None, None, None, None, None, None, _num(c.qty), _num(c.revenue), None, None, None, _num(price),
                    moment(c.open_day, 10), moment(c.close_day, 10)]
            if i == 1 and k == 0 and "check_sum" in faults:
                crow[9] += 1.0
            if i == 1 and k == 0 and "bad_day" in faults:
                crow[1] = "Чек №%d от 31.02.2026" % (100 * i + k)
            if "no_dates" in faults:
                crow[14] = crow[15] = None
            crows.append(crow)
        if "check_first" in faults and i == 1:
            for r in crows:
                ws.append(r)
            ws.append(prow)
        else:
            ws.append(prow)
            for r in crows:
                ws.append(r)
    if "no_total" not in faults:
        ws.append(["Итого", None, None, None, None, None, None, None, _num(tq), _num(tr + (1 if "total" in faults else 0))])
    return wb


def save_check_returns(path, products, **kw):
    build_check_returns_workbook(products, **kw).save(path)

