# -*- coding: utf-8 -*-
import datetime
import io
import json
import os
import stat
import tempfile
import unittest
from decimal import Decimal

import gen_synthetic as g
import storesales as s


def rows_of(days, layout="A", gran="item", **kw):
    wb = g.build_workbook(days, layout, gran, **kw)
    return [list(r) for r in wb.active.iter_rows(values_only=True)]


def kop(x):
    return int((x * 100).to_integral_value())


def expected_lines(days):
    """Ожидаемые строки по исходным данным, минуя разборщик."""
    out = []
    for d in sorted(days, key=lambda x: x.date):
        for i in d.items:
            out.append({"type": "line", "day": d.date.isoformat(), "qty_milli": int(i.qty * 1000), "revenue_kopecks": kop(i.revenue),
                        "cost_kopecks": None if i.cost is None else kop(i.cost)})
    return out


def small():
    return [
        g.Day(datetime.date(2026, 3, 4), [g.item("Товар 1", 1, "200.50", "80.20", discount="10.00"), g.item("Товар 3", 3, "90.00", "100.00")]),
        g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 5, "1000.00", "400.00"), g.item("Товар 2", 2, "300.00", None),
                                          g.item("Товар 9", -1, "-50.00", "-20.00")]),
    ]


class Equivalence(unittest.TestCase):
    def test_every_layout_and_date_kind_gives_the_same_lines(self):
        days = g.synthetic_days(seed=5, n_days=12, n_items=8, skip_every=5)
        want = expected_lines(days)
        for layout in g.LAYOUTS:
            for ex in (False, True):
                meta, lines = s.build(rows_of(days, layout, date_as_excel=ex))
                self.assertEqual(lines, want, (layout, ex))
                self.assertEqual(meta["layout"], g.KIND[layout])
                self.assertEqual(meta["granularity"], "item")

    def test_meta_counters_and_totals(self):
        days = small()
        meta, lines = s.build(rows_of(days))
        self.assertEqual((meta["days"], meta["lines"]), (2, 5))
        self.assertEqual((meta["first_day"], meta["last_day"]), ("2026-03-03", "2026-03-04"))
        self.assertEqual(meta["revenue_kopecks"], sum(x["revenue_kopecks"] for x in lines))
        self.assertEqual(meta["cost_kopecks"], sum(x["cost_kopecks"] or 0 for x in lines))
        self.assertEqual(meta["qty_milli"], 1000 + 3000 + 5000 + 2000 - 1000)
        self.assertEqual(meta["version"], 1)

    def test_lines_are_sorted_by_day(self):
        _, lines = s.build(rows_of(small()))
        self.assertEqual([x["day"] for x in lines], ["2026-03-03"] * 3 + ["2026-03-04"] * 2)

    def test_empty_cost_is_null_and_zero_cost_is_zero(self):
        days = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 1, "100.00", None), g.item("Товар 2", 1, "50.00", "0.00")])]
        _, lines = s.build(rows_of(days, "A"))
        self.assertEqual([x["cost_kopecks"] for x in lines], [None, 0])

    def test_returns_keep_their_sign(self):
        _, lines = s.build(rows_of(small()))
        ret = [x for x in lines if x["qty_milli"] < 0]
        self.assertEqual((len(ret), ret[0]["revenue_kopecks"], ret[0]["cost_kopecks"]), (1, -5000, -2000))

    def test_day_report_gives_day_lines(self):
        days = g.synthetic_days(seed=6, n_days=5)
        for layout in g.LAYOUTS:
            meta, lines = s.build(rows_of(days, layout, "day"))
            self.assertEqual(meta["granularity"], "day")
            self.assertEqual({x["type"] for x in lines}, {"day"})
            self.assertEqual(len(lines), 5)
        want = {}
        for d in days:
            want[d.date.isoformat()] = sum(kop(i.revenue) for i in d.items)
        self.assertEqual({x["day"]: x["revenue_kopecks"] for x in lines}, want)

    def test_day_report_revenue_equals_item_report_revenue(self):
        days = g.synthetic_days(seed=9, n_days=8)
        _, items = s.build(rows_of(days, "A", "item"))
        _, dayrows = s.build(rows_of(days, "A", "day"))
        per = {}
        for x in items:
            per[x["day"]] = per.get(x["day"], 0) + x["revenue_kopecks"]
        self.assertEqual(per, {x["day"]: x["revenue_kopecks"] for x in dayrows})


class Faults(unittest.TestCase):
    def test_each_fault_stops_the_parse(self):
        for layout in g.LAYOUTS:
            for f in g.FAULTS:
                with self.assertRaises(s.FileError, msg=(layout, f)):
                    s.build(rows_of(small(), layout, faults=(f,)))

    def test_day_report_faults(self):
        for layout in g.LAYOUTS:
            for f in ("day_sum", "total"):
                with self.assertRaises(s.FileError, msg=(layout, f)):
                    s.build(rows_of(small(), layout, "day", faults=(f,)))

    def test_fault_messages_name_the_identity_but_no_values(self):
        try:
            s.build(rows_of(small(), "A", faults=("item_sum",)))
        except s.FileError as e:
            self.assertIn("тождество", str(e))
            self.assertNotIn("Товар", str(e))
            self.assertNotIn("Склад 1", str(e))

    def test_unknown_header_is_rejected(self):
        with self.assertRaisesRegex(s.FileError, "шапка не найдена"):
            s.build([["Склад"], ["Месяц"], ["Номенклатура"]])
        with self.assertRaisesRegex(s.FileError, "шапка не найдена"):
            s.build([])
        with self.assertRaisesRegex(s.FileError, "уже первая строка"):
            s.build([["Итого", 1.0]])
        r = rows_of(small())
        for j in range(len(r[5])):
            r[5][j] = None
            r[6][j] = None
        with self.assertRaisesRegex(s.FileError, "в шапке нет колонок: количество, сумма, себестоимость"):
            s.build(r)

    def test_missing_column_is_named(self):
        r = rows_of(small())
        r[5][6] = "Другая колонка"
        with self.assertRaises(s.FileError) as c:
            s.build(r)
        self.assertIn("себестоимость", str(c.exception))

    def test_two_warehouses(self):
        r = rows_of(small())
        r.insert(9, ["Склад 2", 1.0, None, 1.0, 0.0, 1.0, 0.5, 0.5])
        with self.assertRaises(s.FileError):
            s.build(r)

    def test_duplicate_day(self):
        r = rows_of(small())
        r.append(["03.03.2026", 0.0, None, 0.0, 0.0, 0.0, 0.0, 0.0])
        with self.assertRaises(s.FileError):
            s.build(r)

    def test_mixed_granularity(self):
        r = rows_of(small())
        del r[10:12]  # у первого дня остаются не все позиции: тождество дня нарушено
        with self.assertRaises(s.FileError):
            s.build(r)
        day_only = [x for x in rows_of(small(), "A", "day")]
        day_only.append(["Товар 1", 1.0, 1.0, 1.0, 0.0, 1.0, 0.0, None])  # позиция под последним днём при остальных днях без позиций
        with self.assertRaises(s.FileError):
            s.build(day_only)

    def test_no_days_and_no_total(self):
        r = rows_of(small())[:9]
        with self.assertRaises(s.FileError):
            s.build(r)
        r = rows_of(small())
        del r[7:9]
        with self.assertRaises(s.FileError):
            s.build(r)

    def test_bad_values(self):
        for bad in ("не число", True):
            r = rows_of(small())
            r[10][5] = bad
            with self.assertRaisesRegex(s.FileError, "неразобранное число"):
                s.build(r)
        r = rows_of(small())
        r[9][0] = "31.02.2026"
        with self.assertRaises(s.FileError):
            s.build(r)
        r = rows_of(small())
        r[9][0] = "03.03.1999"
        with self.assertRaises(s.FileError):
            s.build(r)

    def test_fractional_kopeck_and_long_quantity(self):
        days = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", "1.0005", "100.00", "40.00")])]
        with self.assertRaises(s.FileError):
            s.build(rows_of(days))
        r = rows_of(small())
        r[10][5] = 1000.005
        with self.assertRaises(s.FileError):
            s.build(r)

    def test_text_numbers_with_comma_and_nbsp_are_accepted(self):
        r = rows_of(small())
        r[10][5] = "200,50"
        r[9][5] = "290" + chr(160) + ",50"
        r[9][3] = "300,50"
        r[10][3] = "210,50"
        meta, lines = s.build(r)
        self.assertEqual(meta["lines"], 5)
        self.assertEqual(lines[3]["revenue_kopecks"], 20050)

    def test_tolerances(self):
        # процент наценки раскладки Б: допуск 0,011 п.п.
        days = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 3, "100.00", "40.00")])]
        r = rows_of(days, "B")
        exact = r[5][7]
        r[5][7] = exact + 0.011
        s.build(r)
        r[5][7] = exact + 0.012
        with self.assertRaises(s.FileError):
            s.build(r)
        # цена раскладки A: допуск 0,0051
        r = rows_of([g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 4, "100.00", "40.00")])], "A")
        price = r[10][2]
        self.assertEqual(price, 25.0)
        r[10][2] = price + 0.005
        s.build(r)
        r[10][2] = price + 0.006
        with self.assertRaises(s.FileError):
            s.build(r)
        r[10][2] = 25.0051  # ровно на границе допуска: принимается
        s.build(r)

    def test_duplicate_column_name_is_rejected(self):
        r = rows_of(small())
        r[6][4] = "Количество"
        with self.assertRaisesRegex(s.FileError, "дважды"):
            s.build(r)

    def test_duplicate_day_is_rejected_even_when_sums_would_agree(self):
        # два раза один день по 100 ₽, итог файла 100 ₽: сумма по словарю дней совпала бы с итогом
        base = rows_of([g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 1, "100.00", "40.00")])], "A", "day")
        base.append(list(base[-1]))
        with self.assertRaisesRegex(s.FileError, "дважды"):
            s.build(base)

    def test_each_identity_between_levels_is_checked_alone(self):
        # сдвиг идёт и в строке дня, и в итоге: сумма дней равна итогу, не сходятся только позиции и день
        for col, name in ((1, "количество"), (6, "себестоимость")):
            r = rows_of(small())
            r[9][col] += 1
            r[7][col] += 1
            r[8][col] += 1
            if col == 6:
                r[9][7] -= 1  # наценка дня согласована с новой себестоимостью
            with self.assertRaisesRegex(s.FileError, name):
                s.build(r)
        # сдвиг только в итоге: не сходятся сумма дней и итог
        for col, name in ((1, "количество"), (5, "выручка"), (6, "себестоимость")):
            r = rows_of(small())
            r[7][col] += 1
            r[8][col] += 1
            with self.assertRaisesRegex(s.FileError, name):
                s.build(r)

    def test_cost_zero_has_no_percent_check(self):
        days = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 1, "100.00", "0.00")])]
        s.build(rows_of(days, "B"))


class Structure(unittest.TestCase):
    def test_year_window_bounds(self):
        for y, ok in ((1999, False), (2000, True), (2100, True), (2101, False)):
            days = [g.Day(datetime.date(y, 3, 3), [g.item("Товар 1", 1, "100.00", "40.00")])]
            if ok:
                s.build(rows_of(days))
            else:
                with self.assertRaises(s.FileError, msg=y):
                    s.build(rows_of(days))

    def test_item_label_that_starts_with_a_date_is_an_item(self):
        days = [g.Day(datetime.date(2026, 3, 3), [g.item("15.03.2026 акция", 1, "100.00", "40.00")])]
        meta, lines = s.build(rows_of(days))
        self.assertEqual((meta["days"], meta["lines"]), (1, 1))

    def test_header_may_sit_lower_but_not_beyond_thirty_rows(self):
        base = rows_of(small())
        deeper = [[None] * 8 for _ in range(14)] + base  # шапка на 20-й строке
        s.build(deeper)
        too_deep = [[None] * 8 for _ in range(26)] + base  # шапка на 32-й строке
        with self.assertRaises(s.FileError):
            s.build(too_deep)

    def test_blank_rows_between_data_are_skipped(self):
        r = rows_of(small())
        r.insert(11, [None] * 8)
        r.insert(10, ["  ", None, None, None, None, None, None, None])
        r.insert(9, [])
        meta, _ = s.build(r)
        self.assertEqual(meta["lines"], 5)

    def test_names_are_case_and_space_insensitive(self):
        r = rows_of(small())
        r[5][0] = "ПЕРИОД,  ДЕНЬ"
        r[7][0] = "ИТОГО"
        r[5][1] = "  Количество "
        s.build(r)
        b = rows_of(small(), "B")
        b[0][0], b[1][0], b[2][0] = "СКЛАД", "День ", "номенклатура"
        s.build(b)

    def test_total_may_come_last_and_only_the_total_row_is_enough(self):
        r = rows_of(small())
        total = r.pop(7)
        r.append(total)
        s.build(r)
        r = rows_of(small())
        del r[8]  # остаётся «Итого» без строки склада
        s.build(r)
        r = rows_of(small())
        del r[7]  # остаётся строка склада без «Итого»
        s.build(r)

    def test_dash_and_empty_text_are_empty_cells(self):
        r = rows_of(small())
        r[14][6] = "-"
        r[14][7] = ""
        _, lines = s.build(r)
        self.assertIsNone(lines[1]["cost_kopecks"])

    def test_empty_quantity_is_zero(self):
        r = rows_of([g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 0, "0.00", None)])])
        r[10][1] = None
        r[9][1] = None
        r[7][1] = None
        r[8][1] = None
        _, lines = s.build(r)
        self.assertEqual(lines[0]["qty_milli"], 0)

    def test_total_equals_warehouse_row_check_uses_the_total(self):
        r = rows_of(small())
        r[7][5] = r[7][5] + 1  # «Итого» не равно сумме дней
        with self.assertRaises(s.FileError):
            s.build(r)

    def test_bad_fractional_values_in_each_money_column(self):
        for col in (3, 4, 5, 6):
            r = rows_of(small())
            r[10][col] = (r[10][col] or 0) + 0.001
            with self.assertRaises(s.FileError, msg=col):
                s.build(r)

    def test_mixed_case_of_the_cost_percent(self):
        days = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 1, "100.00", "0.00")])]
        r = rows_of(days, "B")
        r[5][7] = 12345.0  # процент при нулевой себестоимости не проверяется
        s.build(r)


class Header(unittest.TestCase):
    """Колонки определяются по тексту шапки, а не по положению: шапка из нескольких строк, объединённые группы, одинаковые подписи."""

    def test_columns_of_every_layout(self):
        want = {
            "A": ({"qty": 1, "gross": 3, "disc": 4, "rev": 5, "cost": 6, "price": 2, "mk": 7}, "single", 7, 0),
            "B": ({"qty": 2, "gross": 3, "disc": 4, "rev": 5, "cost": 6, "price": None, "mk": 7}, "single", 3, 0),
            "D": ({"qty": 6, "gross": 9, "disc": 10, "rev": 11, "cost": 13, "price": 8, "mk": 15}, "amount", 6, 1),
            "R": ({"qty": 2, "gross": 4, "disc": 5, "rev": 3, "cost": 6, "price": None, "mk": 7}, "single", 3, 0),
            "T": ({"qty": 2, "gross": 4, "disc": 5, "rev": 3, "cost": 6, "price": None, "mk": 7}, "single", 3, 0),
        }
        for layout, (cols, kind, start, day_col) in want.items():
            got_cols, got_kind, got_start, got_day, _ = s.detect(rows_of(small(), layout))
            self.assertEqual((got_cols, got_kind, got_start, got_day), (cols, kind, start, day_col), layout)

    def test_currency_mark_in_a_header_is_not_part_of_the_name(self):
        for text in ("Выручка, ₽", "выручка ₽", "ВЫРУЧКА,  руб.", "Выручка,₽", " Выручка "):
            self.assertEqual(s._head_text(text), "выручка", text)
        self.assertEqual(s._head_text("Сумма, ₽"), "сумма")
        self.assertEqual(s._head_text("₽ Сумма"), "₽ сумма")  # пометка только в конце
        self.assertEqual(s._head_text("Сумма без скидки"), "сумма без скидки")
        r = rows_of(small(), "T")
        self.assertEqual((r[0][3], r[0][6]), ("Выручка, ₽", "Себестоимость, ₽"))
        self.assertEqual(s.build(r)[0]["layout"], "B")

    def test_the_returns_report_of_the_third_base_parses_without_cost(self):
        days = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", -1, "-50.00", None), g.item("Товар 2", -2, "-120.00", None)]),
                g.Day(datetime.date(2026, 3, 5), [g.item("Товар 3", -1, "-10.00", None)])]
        r = rows_of(days, "T", returns=True)
        self.assertEqual(r[0][3], "Сумма, ₽")
        self.assertEqual(r[3][6:], [None, "-"])  # себестоимости нет, наценка прочерком
        meta, lines = s.build(r)
        self.assertEqual((meta["days"], meta["lines"], meta["revenue_kopecks"], meta["cost_kopecks"]), (2, 3, -18000, 0))
        self.assertEqual([x["cost_kopecks"] for x in lines], [None, None, None])
        self.assertEqual(s.summarize(meta, lines)["returns"], 3)

    def test_days_and_items_share_the_first_column(self):
        r = rows_of(small(), "T")
        self.assertEqual((r[4][0], r[5][0]), ("04.03.2026", "Товар 1"))  # день и позиция в одной колонке
        meta, _ = s.build(r)
        self.assertEqual((meta["days"], meta["lines"]), (2, 5))

    def test_a_repeated_column_is_named_with_its_letter_and_masked_path(self):
        r = rows_of(small(), "R")
        r = [row + [None] * (9 - len(row)) for row in r]
        r[2][8] = "Количество"  # вторая колонка «Количество»
        with self.assertRaises(s.FileError) as c:
            s.build(r)
        self.assertEqual(str(c.exception), "колонка встречается дважды и более: количество (колонки C: «количество»; I: «количество»)")
        r = rows_of(small(), "D")
        r[5][9] = "Сумма"
        with self.assertRaises(s.FileError) as c:
            s.build(r)
        msg = str(c.exception)
        self.assertIn("сумма (колонки ", msg)
        self.assertEqual(msg, "колонка встречается дважды и более: сумма (колонки J: «итого» / «продажи» / «сумма»; L: «итого» / «продажи» / «сумма»)")
        r = rows_of(small(), "D")
        r[4][9] = "Секрет Иванов"  # слова, которых нет среди стандартных, в сообщении замаскированы
        r[5][9] = "Сумма"
        with self.assertRaises(s.FileError) as c:
            s.build(r)
        self.assertNotIn("Секрет", str(c.exception))
        self.assertNotIn("секрет", str(c.exception))
        self.assertIn("«xxxxxx xxxxxx»", str(c.exception))

    def test_sum_under_cost_and_markup_is_not_taken_for_revenue(self):
        cols = s.detect(rows_of(small(), "D"))[0]
        self.assertEqual((cols["rev"], cols["cost"], cols["mk"]), (11, 13, 15))  # сумма продаж, сумма себестоимости, сумма наценки

    def test_quantity_in_reporting_units_is_not_the_quantity(self):
        self.assertEqual(s.detect(rows_of(small(), "D"))[0]["qty"], 6)

    def test_percent_markup_of_the_dalion_view_is_found_when_the_amount_is_absent(self):
        r = rows_of(small(), "D")
        r[5][15] = "Цена"  # у «Наценки» нет колонки «Сумма»
        cols, kind, _, _, _ = s.detect(r)
        self.assertEqual((kind, cols["mk"]), ("percent", 16))
        self.assertEqual(s.build(r)[0]["layout"], "B")

    def test_markup_kind_is_taken_from_rows_when_the_column_is_single(self):
        self.assertEqual(s.build(rows_of(small(), "R"))[0]["layout"], "B")
        self.assertEqual(s.build(rows_of(small(), "A"))[0]["layout"], "A")
        r = rows_of(small(), "R")
        r[5][7] = 120.3  # одна позиция в рублях (200,50 минус 80,20), остальные строки в процентах
        with self.assertRaisesRegex(s.FileError, "в рублях, часть в процентах"):
            s.build(r)

    def test_a_zero_cost_row_is_not_divided_by(self):
        r = rows_of(small(), "R")
        r[5][6], r[5][7] = 0.0, r[5][3]  # себестоимость нуль, наценка равна выручке: «в рублях» при остальных строках «в процентах»
        with self.assertRaisesRegex(s.FileError, "в рублях, часть в процентах"):
            s.build(r)

    def test_percent_markup_of_a_zero_cost_row_is_not_checked(self):
        r = rows_of(small(), "R")
        i = next(k for k, row in enumerate(r) if k > 3 and row[0] == "Товар 2")  # позиция без себестоимости
        self.assertIsNone(r[i][6])
        r[i][6], r[i][7] = 0.0, 0.0  # нулевая себестоимость и нулевой процент: делить не на что, суммы дня те же
        self.assertEqual(s.build(r)[0]["layout"], "B")

    def test_the_markup_tolerance_is_a_kopeck(self):
        class X:
            def __init__(self, rev, cost, mk):
                self.rev, self.cost, self.mk = Decimal(rev), Decimal(cost), Decimal(mk)
        for mk, want in (("1.50", "B"), ("1.51", "B"), ("3.00", "A"), ("3.01", "A")):
            x = X("203", "200", mk)
            self.assertEqual(s._layout("single", [1], {1: {"row": x, "items": []}}), want, mk)
        x = X("203", "200", "2.00")  # ни рубли (3), ни проценты (1,5)
        self.assertEqual(s._layout("single", [1], {1: {"row": x, "items": []}}), "A")
        self.assertIsNone(x.mk)  # доказательств нет: наценка не проверяется дальше

    def test_a_report_without_markup_column_parses(self):
        r = rows_of(small(), "R")
        for row in r:
            row[7] = None
        r[2][7] = None
        meta, lines = s.build(r)
        self.assertEqual((meta["layout"], meta["lines"]), ("A", 5))

    def test_ambiguous_column_is_rejected(self):
        r = rows_of(small(), "D")
        r[5][9] = "Сумма"  # две «Сумма» под «Продажи»
        with self.assertRaisesRegex(s.FileError, "дважды и более: сумма"):
            s.build(r)

    def test_missing_columns_are_named_with_a_masked_header_hint(self):
        r = rows_of(small(), "D")
        r[5][13] = "Затраты"
        with self.assertRaises(s.FileError) as c:
            s.build(r)
        msg = str(c.exception)
        self.assertIn("в шапке нет колонок: себестоимость", msg)
        self.assertIn("строк шапки 6", msg)
        self.assertIn("«продажи»", msg)
        self.assertIn("«xxxxxxx»", msg)  # «Затраты» не стандартное слово: замаскировано
        self.assertNotIn("Затраты", msg + msg.casefold())
        self.assertNotIn("затраты", msg)

    def test_a_group_cell_reaches_the_columns_under_it_only(self):
        paths = s.column_paths([["A1", "B1", None, None, "E1"], [None, "x", "Цена", "Сумма", None]])
        self.assertEqual(paths[2], ["b1", "цена"])
        self.assertEqual(paths[3], ["b1", "сумма"])
        self.assertEqual(paths[4], ["e1"])  # колонка без заголовка под строкой группы группу не получает
        paths = s.column_paths([["A1", "B1", None, None], [None, "x", "Цена", None]])
        self.assertEqual(paths[3], [])  # справа от группы, но своего заголовка под ней нет

    def test_the_same_word_in_a_group_and_under_it_is_taken_once(self):
        self.assertEqual(s.column_paths([["Сумма", None, "Q"], ["x", "Сумма", "y"]])[1], ["сумма"])

    def test_title_rows_with_one_cell_are_not_part_of_the_paths(self):
        paths = s.column_paths([["Продажи товаров"], ["Период: 01.01.2026 - 31.01.2026"], ["Количество", "Сумма"]])
        self.assertEqual(paths, [["количество"], ["сумма"]])

    def test_header_ends_at_the_first_row_with_numbers_and_not_below_thirty(self):
        base = rows_of(small(), "B")
        s.build([[None] * 8 for _ in range(27)] + base)  # первая строка с числами 30-я (с нуля)
        with self.assertRaisesRegex(s.FileError, "шапка не найдена"):
            s.build([[None] * 8 for _ in range(28)] + base)

    def test_dates_are_found_in_any_of_the_first_four_columns_but_not_further(self):
        r = rows_of(small(), "R")
        for row in r:
            row.insert(0, None)
            row.insert(0, None)
            row.insert(0, None)  # подпись и дата в четвёртой колонке
        meta, _ = s.build(r)
        self.assertEqual(meta["days"], 2)
        for row in r:
            row.insert(0, None)  # теперь в пятой
        with self.assertRaisesRegex(s.FileError, "нет колонки с датами"):
            s.build(r)

    def test_the_first_of_two_columns_with_the_same_number_of_dates_is_the_day_column(self):
        r = rows_of(small(), "R")
        for row in r[4:]:
            row.insert(1, row[0] if isinstance(row[0], str) and row[0][2:3] == "." else None)  # те же даты ещё и во второй колонке
        r[2].insert(1, "Дубль")
        r[3].insert(1, None)
        r[0].insert(1, None)
        r[1].insert(1, None)
        self.assertEqual(s.detect(r)[3], 0)

    def test_a_boolean_cell_does_not_end_the_header(self):
        self.assertTrue(s.is_number(1) and s.is_number(1.5) and s.is_number(Decimal("1")))
        self.assertFalse(s.is_number(True))
        self.assertFalse(s.is_number("1"))
        self.assertEqual(s.header_end([["Количество", "Сумма"], [True, "x"], [1.0, 2.0]]), 2)

    def test_a_row_without_numbers_between_items_is_a_heading_and_is_skipped(self):
        r = rows_of(small(), "D")
        r.insert(10, [None, None, None, None, "Группа товаров"] + [None] * 13)
        meta, _ = s.build(r)
        self.assertEqual(meta["lines"], 5)

    def test_total_may_be_in_any_of_the_first_four_columns(self):
        r = rows_of(small(), "D")
        r[6][3], r[6][1] = r[6][1], None
        s.build(r)

    def test_check_reports_the_found_columns(self):
        info = s.build_info(rows_of(small(), "D"))[2]
        self.assertEqual(s.describe(info), "колонки: количество=G, сумма=L, сумма без скидки=J, скидка=K, себестоимость=N, "
                                           "наценка=P (рубли), цена=I; дни в колонке B, строк шапки 6")
        info = s.build_info(rows_of(small(), "R"))[2]
        self.assertEqual(s.describe(info), "колонки: количество=C, сумма=D, сумма без скидки=E, скидка=F, себестоимость=G, "
                                           "наценка=H (проценты, определено по строкам); дни в колонке A, строк шапки 3")
        info = s.build_info(rows_of(small(), "A"))[2]
        self.assertIn("наценка=H (рубли, определено по строкам)", s.describe(info))


def returns_of(days):
    """Отчёт возвратов из возвратных позиций дней: те же дни, только отрицательные позиции."""
    out = []
    for d in days:
        neg = [i for i in d.items if i.qty < 0]
        if neg:
            out.append(g.Day(d.date, [g.item(i.name, i.qty, str(i.revenue), None) for i in neg]))
    return out


class CompareReturns(unittest.TestCase):
    def files(self, t, sales_days, returns_days, sales_layout="T", gran="item"):
        sp, rp_ = os.path.join(t, "s.xlsx"), os.path.join(t, "r.xlsx")
        g.save(sp, sales_days, layout=sales_layout, granularity=gran)
        g.save(rp_, returns_days, layout="T", returns=True)
        return sp, rp_

    def run_cli(self, sp, rp_):
        out, err = io.StringIO(), io.StringIO()
        code = s.main(["compare-returns", "--sales", sp, "--returns", rp_], out, err)
        return code, out.getvalue(), err.getvalue()

    def days(self):
        return [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 5, "1000.00", "400.00"), g.item("Товар 9", -1, "-50.00", "-20.00")]),
                g.Day(datetime.date(2026, 3, 4), [g.item("Товар 2", 2, "300.00", "100.00"), g.item("Товар 8", -2, "-80.00", "-30.00")]),
                g.Day(datetime.date(2026, 3, 5), [g.item("Товар 3", 1, "70.00", "30.00")])]

    def test_returns_already_netted(self):
        with tempfile.TemporaryDirectory() as t:
            code, out, err = self.run_cli(*self.files(t, self.days(), returns_of(self.days())))
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(out, "дней в отчёте возвратов: 2, строк возвратов: 2, возвратных строк продаж за эти дни: 2\n"
                              "дней возвратов: нет в отчёте продаж 0, без возвратных строк в продажах 0, с равными возвратными строками 2, с отличающимися 0\n"
                              "вывод: возвраты уже вычтены в отчёте продаж: возвратные строки продаж равны возвратам во все общие дни\n")

    def test_returns_not_netted(self):
        positive = [g.Day(d.date, [i for i in d.items if i.qty > 0]) for d in self.days()]
        with tempfile.TemporaryDirectory() as t:
            code, out, _ = self.run_cli(*self.files(t, positive, returns_of(self.days())))
        self.assertEqual(code, 0)
        self.assertIn("нет в отчёте продаж 0, без возвратных строк в продажах 2, с равными возвратными строками 0, с отличающимися 0", out)
        self.assertIn("вывод: возвратных строк в отчёте продаж за эти дни нет: возвраты, вероятно, не вычтены", out)

    def test_mixed_picture_needs_a_question(self):
        rets = returns_of(self.days())
        rets[1] = g.Day(rets[1].date, [g.item("Товар 8", -2, "-81.00", None)])  # сумма на день отличается
        with tempfile.TemporaryDirectory() as t:
            _, out, _ = self.run_cli(*self.files(t, self.days(), rets))
        self.assertIn("с равными возвратными строками 1, с отличающимися 1", out)
        self.assertIn("вывод: картина смешанная: по этим файлам не понять, нужен вопрос бухгалтеру", out)

    def test_quantity_is_compared_too(self):
        rets = returns_of(self.days())
        rets[0] = g.Day(rets[0].date, [g.item("Товар 9", -2, "-50.00", None)])  # сумма та же, количество другое
        with tempfile.TemporaryDirectory() as t:
            _, out, _ = self.run_cli(*self.files(t, self.days(), rets))
        self.assertIn("с равными возвратными строками 1, с отличающимися 1", out)

    def test_days_missing_in_sales_are_counted_and_do_not_decide(self):
        rets = returns_of(self.days()) + [g.Day(datetime.date(2026, 4, 1), [g.item("Товар 5", -1, "-10.00", None)])]
        with tempfile.TemporaryDirectory() as t:
            _, out, _ = self.run_cli(*self.files(t, self.days(), rets))
        self.assertIn("дней в отчёте возвратов: 3, строк возвратов: 3, возвратных строк продаж за эти дни: 2", out)
        self.assertIn("нет в отчёте продаж 1, без возвратных строк в продажах 0, с равными возвратными строками 2", out)
        self.assertIn("вывод: возвраты уже вычтены", out)

    def test_no_common_days(self):
        rets = [g.Day(datetime.date(2026, 4, 1), [g.item("Товар 5", -1, "-10.00", None)])]
        with tempfile.TemporaryDirectory() as t:
            _, out, _ = self.run_cli(*self.files(t, self.days(), rets))
        self.assertIn("вывод: общих дней нет, сравнить нельзя", out)

    def test_returns_inside_the_window_only_are_counted(self):
        days = self.days() + [g.Day(datetime.date(2026, 3, 20), [g.item("Товар 7", -1, "-5.00", "-2.00")])]  # возврат после окна отчёта возвратов
        with tempfile.TemporaryDirectory() as t:
            _, out, _ = self.run_cli(*self.files(t, days, returns_of(self.days())))
        self.assertIn("возвратных строк продаж за эти дни: 2\n", out)

    def test_a_returns_report_by_days_is_compared_by_day_totals(self):
        rets = returns_of(self.days())
        with tempfile.TemporaryDirectory() as t:
            sp = os.path.join(t, "s.xlsx")
            rp_ = os.path.join(t, "r.xlsx")
            g.save(sp, self.days(), layout="T")
            wb = g.build_workbook(rets, "T", "day", returns=True)
            wb.save(rp_)
            code, out, _ = self.run_cli(sp, rp_)
        self.assertEqual(code, 0)
        self.assertIn("дней в отчёте возвратов: 2, строк возвратов: 2, возвратных строк продаж за эти дни: 2", out)
        self.assertIn("с равными возвратными строками 2", out)

    def test_one_netted_day_and_one_not_is_mixed(self):
        rets = returns_of(self.days())
        sales = [self.days()[0], g.Day(self.days()[1].date, [i for i in self.days()[1].items if i.qty > 0]), self.days()[2]]
        with tempfile.TemporaryDirectory() as t:
            _, out, _ = self.run_cli(*self.files(t, sales, rets))
        self.assertIn("без возвратных строк в продажах 1, с равными возвратными строками 1", out)
        self.assertIn("вывод: картина смешанная", out)

    def test_a_return_with_negative_amount_only_counts_as_a_return_line(self):
        sales = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 5, "1000.00", "400.00"), g.item("Товар 9", 1, "-50.00", "-20.00")])]
        rets = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 9", 1, "-50.00", None)])]
        with tempfile.TemporaryDirectory() as t:
            _, out, _ = self.run_cli(*self.files(t, sales, rets))
        self.assertIn("с равными возвратными строками 1", out)
        sales = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 5, "1000.00", "400.00"), g.item("Товар 9", -1, "50.00", "20.00")])]
        rets = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 9", -1, "50.00", None)])]
        with tempfile.TemporaryDirectory() as t:
            _, out, _ = self.run_cli(*self.files(t, sales, rets))
        self.assertIn("с равными возвратными строками 1", out)

    def test_a_non_xlsx_file_is_refused(self):
        with tempfile.TemporaryDirectory() as t:
            sp, rp_ = self.files(t, self.days(), returns_of(self.days()))
            txt = os.path.join(t, "s.txt")
            os.rename(sp, txt)
            code, out, err = self.run_cli(txt, rp_)
        self.assertEqual((code, out), (2, ""))
        self.assertIn("отчёт продаж: нужен существующий файл .xlsx", err)

    def test_sales_by_day_cannot_be_compared(self):
        with tempfile.TemporaryDirectory() as t:
            code, out, err = self.run_cli(*self.files(t, self.days(), returns_of(self.days()), gran="day"))
        self.assertEqual((code, out), (3, ""))
        self.assertIn("в отчёте продаж нет позиций", err)

    def test_an_unreadable_report_is_named_by_its_kind(self):
        with tempfile.TemporaryDirectory() as t:
            sp, rp_ = self.files(t, self.days(), returns_of(self.days()))
            code, out, err = self.run_cli(os.path.join(t, "нет.xlsx"), rp_)
            self.assertEqual((code, out), (2, ""))
            self.assertIn("отчёт продаж: нужен существующий файл .xlsx", err)
            code, _, err = self.run_cli(sp, os.path.join(t, "нет.xlsx"))
            self.assertIn("отчёт возвратов: нужен существующий файл .xlsx", err)
            wb = g.build_workbook(self.days(), "T")
            wb.active["D1"] = "Что-то"
            bad = os.path.join(t, "bad.xlsx")
            wb.save(bad)
            code, out, err = self.run_cli(bad, rp_)
            self.assertEqual((code, out), (3, ""))
            self.assertIn("отчёт продаж не разобран: в шапке нет колонок: сумма", err)
            code, out, err = self.run_cli(sp, bad)
            self.assertIn("отчёт возвратов не разобран", err)

    def test_the_counters_contain_no_values_from_the_files(self):
        with tempfile.TemporaryDirectory() as t:
            _, out, _ = self.run_cli(*self.files(t, self.days(), returns_of(self.days())))
        for value in ("50", "80", "1000", "Товар", "2026"):
            self.assertNotIn(value, out.replace("2 ", "").replace(" 2", ""), value)

    def test_paths_inside_the_repository_are_refused(self):
        root = s.repo_root()
        inside_path = os.path.join(root, "backend", "tools", "storesales", "zz_cmp.xlsx")
        g.save(inside_path, self.days(), layout="T")
        try:
            with tempfile.TemporaryDirectory() as t:
                _, rp_ = self.files(t, self.days(), returns_of(self.days()))
                code, _, err = self.run_cli(inside_path, rp_)
        finally:
            os.remove(inside_path)
        self.assertEqual(code, 2)
        self.assertIn("внутри репозитория", err)


def blank_cells(rows, label, keys):
    """В строке с позицией `label` очистить колонки `keys` (ключи карты колонок разборщика)."""
    cols = s.detect(rows)[0]
    for r in rows:
        if any(x == label for x in r[:5]):
            for k in keys:
                r[cols[k]] = None
            return
    raise AssertionError("нет позиции " + label)


def without_column(rows, j):
    return [r[:j] + r[j + 1:] for r in rows]


def save_rows(path, rows):
    import openpyxl
    wb = openpyxl.Workbook()
    for r in rows:
        wb.active.append(r)
    wb.save(path)


class BlankItems(unittest.TestCase):
    """Позиция без чисел пропускается, позиция с числом, но без выручки, считается с выручкой 0; обе считаются и выводятся в check."""

    def with_blank_row(self, layout="D"):
        rows = rows_of(small(), layout)
        cols = s.detect(rows)[0]
        at = next(i for i, r in enumerate(rows) if r[0] == "Товар 3" or "Товар 3" in r[:5]) + 1
        row = [None] * len(rows[0])
        for j in cols.values():
            if j is not None:
                row[j] = "-"
        rows.insert(at, row)
        return rows

    def test_an_item_without_numbers_is_skipped_and_counted(self):
        rows = self.with_blank_row()
        meta, lines, info = s.build_info(rows)
        self.assertEqual((meta["lines"], info["skipped_items"], info["zero_revenue_items"]), (5, 1, 0))
        self.assertEqual(lines, s.build(rows_of(small(), "D"))[1])

    def test_a_row_with_a_number_in_any_one_column_is_not_blank(self):
        keys = ("qty", "gross", "disc", "rev", "cost", "mk", "price")
        cols = {k: i for i, k in enumerate(keys)}
        self.assertTrue(s.Row(["-"] * 7, cols, "x").blank())
        self.assertTrue(s.Row([None] * 7, cols, "x").blank())
        for k in keys:
            r = ["-"] * 7
            r[cols[k]] = 1
            self.assertFalse(s.Row(r, cols, "x").blank(), k)
        r = ["-"] * 7
        r[cols["cost"]] = 0  # ноль это число
        self.assertFalse(s.Row(r, cols, "x").blank())

    def test_several_blank_items_are_all_counted(self):
        rows = self.with_blank_row()
        rows.insert(len(rows) - 2, rows[next(i for i, r in enumerate(rows) if "-" in r)])
        self.assertEqual(s.build_info(rows)[2]["skipped_items"], 2)

    def test_a_day_row_without_revenue_is_still_refused(self):
        rows = rows_of(small(), "D")
        cols = s.detect(rows)[0]
        day = next(r for r in rows if r[1] == "03.03.2026" or r[1] == datetime.date(2026, 3, 3) or "03.03.2026" in r[:4])
        day[cols["rev"]] = None
        with self.assertRaisesRegex(s.FileError, "тождество нарушено|пустая выручка: день"):
            s.build(rows)

    def with_zero_revenue_item(self):
        days = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 5, "1000.00", "400.00"), g.item("Товар 5", 2, "0.00", "0.00")])]
        rows = rows_of(days, "D")
        blank_cells(rows, "Товар 5", ("rev", "cost", "gross", "disc", "mk"))
        return rows

    def test_an_item_with_quantity_and_no_revenue_gets_revenue_zero(self):
        meta, lines, info = s.build_info(self.with_zero_revenue_item())
        self.assertEqual((meta["lines"], info["skipped_items"], info["zero_revenue_items"]), (2, 0, 1))
        self.assertEqual([(x["qty_milli"], x["revenue_kopecks"]) for x in lines], [(5000, 100000), (2000, 0)])
        self.assertEqual(lines[1]["cost_kopecks"], None)

    def test_identities_hold_for_a_zero_revenue_item(self):
        rows = self.with_zero_revenue_item()
        s.check(*s.parse_rows(rows)[:5])  # не бросает

    def test_the_price_of_a_zero_revenue_item_is_not_compared(self):
        rows = self.with_zero_revenue_item()
        cols = s.detect(rows)[0]
        for r in rows:
            if "Товар 5" in r[:5]:
                r[cols["price"]] = 5
        meta, _ = s.build(rows)
        self.assertEqual(meta["lines"], 2)

    def test_the_price_of_an_item_with_revenue_is_still_compared(self):
        rows = rows_of(small(), "D")
        cols = s.detect(rows)[0]
        for r in rows:
            if "Товар 2" in r[:5]:
                r[cols["price"]] = 1
        with self.assertRaisesRegex(s.FileError, "цена не равна"):
            s.build(rows)

    def test_a_zero_revenue_item_breaks_the_day_identity_when_the_day_row_disagrees(self):
        rows = self.with_zero_revenue_item()
        cols = s.detect(rows)[0]
        for r in rows:
            if r[1] == "03.03.2026" or "03.03.2026" in r[:4]:
                r[cols["qty"]] = 99
        with self.assertRaisesRegex(s.FileError, "количество позиций и дня"):
            s.build(rows)

    def test_check_prints_both_counters(self):
        rows = self.with_blank_row()
        extra = self.with_zero_revenue_item()
        with tempfile.TemporaryDirectory() as t:
            for name, r, want in (("a.xlsx", rows, "пропущено=1, позиций без выручки (выручка принята 0)=0"),
                                  ("b.xlsx", extra, "пропущено=0, позиций без выручки (выручка принята 0)=1"),
                                  ("c.xlsx", rows_of(small(), "D"), "пропущено=0, позиций без выручки (выручка принята 0)=0")):
                p = os.path.join(t, name)
                save_rows(p, r)
                out, err = io.StringIO(), io.StringIO()
                self.assertEqual(s.main(["check", "--input", p], out, err), 0, err.getvalue())
                self.assertIn("позиций без единого числа " + want, out.getvalue())


class ReturnsWithoutCost(unittest.TestCase):
    """Отчёт возвратов без колонки себестоимости разбирается с флагом; отчёт продаж без неё по-прежнему нет."""

    def rows(self):
        days = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", -1, "-50.00", None), g.item("Товар 2", -2, "-120.00", None)]),
                g.Day(datetime.date(2026, 3, 5), [g.item("Товар 3", -1, "-10.00", None)])]
        rows = rows_of(days, "T", returns=True)
        cost = s.detect(rows)[0]["cost"]
        return without_column(rows, cost)

    def test_the_column_is_not_required_for_returns(self):
        rows = self.rows()
        with self.assertRaisesRegex(s.FileError, "в шапке нет колонок: себестоимость"):
            s.build(rows)
        meta, lines = s.build(rows, need_cost=False)
        self.assertEqual((meta["days"], meta["lines"], meta["revenue_kopecks"], meta["cost_kopecks"]), (2, 3, -18000, 0))
        self.assertEqual([x["cost_kopecks"] for x in lines], [None] * 3)

    def test_the_other_columns_are_still_required(self):
        rows = self.rows()
        rows[0][s.detect(rows, need_cost=False)[0]["qty"]] = "Что-то"
        with self.assertRaisesRegex(s.FileError, "в шапке нет колонок: количество"):
            s.build(rows, need_cost=False)

    def test_check_with_the_returns_flag(self):
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, "r.xlsx")
            save_rows(p, self.rows())
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(s.main(["check", "--input", p, "--returns"], out, err), 0, err.getvalue())
            self.assertIn("строк с себестоимостью=0 без себестоимости=3 возвратных=3", out.getvalue())
            self.assertNotIn("себестоимость=", out.getvalue().split("колонки:")[1].split("\n")[0])
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(s.main(["check", "--input", p], out, err), 3)
            self.assertIn("в шапке нет колонок: себестоимость", err.getvalue())

    def test_compare_returns_takes_a_returns_report_without_cost(self):
        days = CompareReturns().days()
        with tempfile.TemporaryDirectory() as t:
            sp, rp_ = os.path.join(t, "s.xlsx"), os.path.join(t, "r.xlsx")
            g.save(sp, days, layout="T")
            rows = rows_of(returns_of(days), "T", returns=True)
            save_rows(rp_, without_column(rows, s.detect(rows)[0]["cost"]))
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(s.main(["compare-returns", "--sales", sp, "--returns", rp_], out, err), 0, err.getvalue())
            self.assertIn("с равными возвратными строками 2", out.getvalue())
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(s.main(["compare-returns", "--sales", rp_, "--returns", rp_], out, err), 3)  # без себестоимости отчёт продаж не принимается
            self.assertIn("отчёт продаж не разобран: в шапке нет колонок: себестоимость", err.getvalue())

    def test_positive_amounts_in_the_returns_report_are_compared_by_absolute_value(self):
        days = CompareReturns().days()
        pos = [g.Day(d.date, [g.item(i.name, -i.qty, str(-i.revenue), None) for i in d.items]) for d in returns_of(days)]
        with tempfile.TemporaryDirectory() as t:
            sp, rp_ = os.path.join(t, "s.xlsx"), os.path.join(t, "r.xlsx")
            g.save(sp, days, layout="T")
            g.save(rp_, pos, layout="T", returns=True)
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(s.main(["compare-returns", "--sales", sp, "--returns", rp_], out, err), 0, err.getvalue())
            self.assertIn("с равными возвратными строками 2, с отличающимися 0", out.getvalue())

    def test_a_different_amount_is_still_different_whatever_the_sign(self):
        days = CompareReturns().days()
        pos = [g.Day(d.date, [g.item(i.name, -i.qty, str(-i.revenue + 1), None) for i in d.items]) for d in returns_of(days)]
        with tempfile.TemporaryDirectory() as t:
            sp, rp_ = os.path.join(t, "s.xlsx"), os.path.join(t, "r.xlsx")
            g.save(sp, days, layout="T")
            g.save(rp_, pos, layout="T", returns=True)
            out, err = io.StringIO(), io.StringIO()
            s.main(["compare-returns", "--sales", sp, "--returns", rp_], out, err)
            self.assertIn("с равными возвратными строками 0, с отличающимися 2", out.getvalue())


class CheckAll(unittest.TestCase):
    """Одна команда: check по всем отчётам каталога и compare-returns по парам; имена файлов замаскированы."""

    def make(self, t, names_sales, names_returns, days=None):
        days = days or CompareReturns().days()
        for n in names_sales:
            g.save(os.path.join(t, n), days, layout="T")
        for n in names_returns:
            rows = rows_of(returns_of(days), "T", returns=True)
            save_rows(os.path.join(t, n), without_column(rows, s.detect(rows)[0]["cost"]))

    def run_all(self, t):
        out, err = io.StringIO(), io.StringIO()
        code = s.main(["check-all", "--dir", t], out, err)
        return code, out.getvalue(), err.getvalue()

    def test_three_pairs_are_found_by_a_shared_word_and_everything_is_checked(self):
        with tempfile.TemporaryDirectory() as t:
            self.make(t, ["продажи янв-ноя 26 Альфабаза маг.xlsx", "продажи янв-ноя Бетабаза.xlsx", "продажи янв-ноя Гаммабаза.xlsx"],
                      ["возвраты Бетабаза.xlsx", "возвраты Альфабаза янв-ноя.xlsx", "возвраты Гаммабаза.xlsx"])
            code, out, err = self.run_all(t)
        self.assertEqual((code, err), (0, ""), out)
        self.assertIn("===== CHECK: отчёты продаж (файлов 3)", out)
        self.assertIn("===== CHECK: отчёты возвратов, себестоимость не требуется (файлов 3)", out)
        self.assertIn("===== COMPARE-RETURNS: пар 3", out)
        self.assertEqual(out.count("с равными возвратными строками 2, с отличающимися 0"), 3)
        self.assertEqual(out.count("тождества файла выполнены"), 6)

    def test_file_names_are_masked_in_the_output(self):
        with tempfile.TemporaryDirectory() as t:
            self.make(t, ["продажи Секретбаза.xlsx"], ["возвраты Секретбаза.xlsx"])
            _, out, err = self.run_all(t)
        self.assertNotIn("Секретбаза", out + err)
        self.assertNotIn("секретбаза", (out + err).casefold())
        self.assertIn("== продажи 1: продажи xxxxxxxxxx", out)
        self.assertIn("== пара 1: продажи xxxxxxxxxx + возвраты xxxxxxxxxx", out)

    def test_a_report_that_does_not_parse_is_named_and_the_rest_continues(self):
        with tempfile.TemporaryDirectory() as t:
            self.make(t, ["продажи Альфабаза.xlsx", "продажи Бетабаза.xlsx"], ["возвраты Альфабаза.xlsx", "возвраты Бетабаза.xlsx"])
            save_rows(os.path.join(t, "продажи Бетабаза.xlsx"), [["a", "b"], [1, 2]])
            code, out, _ = self.run_all(t)
        self.assertEqual(code, 3)
        self.assertIn("файл не разобран", out)
        self.assertIn("== пара 1:", out)
        self.assertIn("отчёт продаж не разобран", out)  # пара с испорченным отчётом названа, а остальная пара проверена

    def test_a_file_without_a_unique_pair_is_listed(self):
        with tempfile.TemporaryDirectory() as t:
            self.make(t, ["продажи Альфабаза.xlsx", "продажи Бетабаза.xlsx"], ["возвраты Альфабаза.xlsx"])
            code, out, _ = self.run_all(t)
        self.assertEqual(code, 3)
        self.assertIn("пар 1", out)
        self.assertEqual(out.count("без пары:"), 1)

    def test_two_sales_reports_with_one_shared_word_are_not_paired(self):
        with tempfile.TemporaryDirectory() as t:
            self.make(t, ["продажи Альфабаза 1.xlsx", "продажи Альфабаза 2.xlsx"], ["возвраты Альфабаза.xlsx"])
            code, out, _ = self.run_all(t)
        self.assertEqual(code, 3)
        self.assertIn("пар 0", out)
        self.assertEqual(out.count("без пары:"), 3)

    def test_a_sales_report_sharing_words_with_two_returns_reports_is_not_paired(self):
        with tempfile.TemporaryDirectory() as t:
            self.make(t, ["продажи Альфабаза Бетабаза.xlsx"], ["возвраты Альфабаза.xlsx", "возвраты Бетабаза.xlsx"])
            code, out, _ = self.run_all(t)
        self.assertEqual(code, 3)
        self.assertIn("пар 0", out)
        self.assertEqual(out.count("без пары:"), 3)

    def test_other_files_and_temporary_files_are_ignored(self):
        with tempfile.TemporaryDirectory() as t:
            self.make(t, ["продажи Альфабаза.xlsx"], ["возвраты Альфабаза.xlsx"])
            for n in ("закупки Альфабаза.xlsx", "~$продажи Альфабаза.xlsx", "продажи Альфабаза.txt", "остатки.xlsx"):
                open(os.path.join(t, n), "w").close()
            code, out, _ = self.run_all(t)
        self.assertEqual(code, 0, out)
        self.assertIn("отчёты продаж (файлов 1)", out)
        self.assertIn("отчёты возвратов, себестоимость не требуется (файлов 1)", out)

    def test_usage_errors_and_repository_paths(self):
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(s.main(["check-all", "--dir", "/нет/такого"], out, err), 2)
        self.assertIn("нужен существующий каталог", err.getvalue())
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(s.main(["check-all", "--dir", os.path.join(s.repo_root(), "backend")], out, err), 2)
        self.assertIn("внутри репозитория", err.getvalue())
        self.assertEqual(out.getvalue(), "")

    def test_the_pairing_words_skip_the_kind_of_report_and_short_words(self):
        self.assertEqual(s._name_words("/x/продажи янв-ноя 26 Альфабаза маг.xlsx"), {"альфабаза"})
        self.assertEqual(s._name_words("/x/возвраты Бета.xlsx"), {"бета"})
        self.assertEqual(s._name_words("/x/возвраты янв.xlsx"), set())


def check_products():
    d = datetime.date
    return [g.ReturnProduct("a", [g.return_check(d(2026, 7, 1), Decimal(-1), "-100.00"),
                                  g.return_check(d(2026, 7, 3), Decimal(-2), "-250.50", open_day=d(2026, 7, 2))]),
            g.ReturnProduct("b", [g.return_check(d(2026, 7, 3), Decimal(-1), "-40.00")])]


def check_rows(products=None, **kw):
    return [list(r) for r in g.build_check_returns_workbook(products or check_products(), **kw).active.iter_rows(values_only=True)]


class ReturnsByCheck(unittest.TestCase):
    """Отчёт возвратов по чекам: товарная строка, под ней строки «Чек № … от дд.мм.гггг» с датами открытия и закрытия; день чека по тексту."""

    def test_lines_meta_and_counters_of_a_hand_built_file(self):
        meta, lines, info = s.build_checks(check_rows())
        self.assertEqual(lines, [
            {"type": "line", "day": "2026-07-01", "qty_milli": -1000, "revenue_kopecks": -10000, "cost_kopecks": None},
            {"type": "line", "day": "2026-07-03", "qty_milli": -2000, "revenue_kopecks": -25050, "cost_kopecks": None},
            {"type": "line", "day": "2026-07-03", "qty_milli": -1000, "revenue_kopecks": -4000, "cost_kopecks": None}])
        self.assertEqual({k: meta[k] for k in ("layout", "granularity", "first_day", "last_day", "days", "lines", "qty_milli", "revenue_kopecks",
                                               "cost_kopecks")},
                         {"layout": "checks", "granularity": "check", "first_day": "2026-07-01", "last_day": "2026-07-03", "days": 2, "lines": 3,
                          "qty_milli": -4000, "revenue_kopecks": -39050, "cost_kopecks": 0})
        self.assertEqual({k: info[k] for k in ("products", "checks", "without_checks", "no_open", "open_other_day", "close_other_day")},
                         {"products": 2, "checks": 3, "without_checks": 0, "no_open": 0, "open_other_day": 1, "close_other_day": 1})
        self.assertEqual(info["columns"], {"check": 1, "qty": 8, "rev": 9, "open": 14, "close": 15})

    def test_the_day_is_the_day_in_the_check_text_not_the_opening_day(self):
        meta, lines, _ = s.build_checks(check_rows())
        self.assertEqual([x["day"] for x in lines], ["2026-07-01", "2026-07-03", "2026-07-03"])  # у второго чека открытие 2 июля

    def test_dates_given_as_text_and_missing_dates_are_read(self):
        self.assertEqual(s.build_checks(check_rows(date_as_text=True))[2]["open_other_day"], 1)
        info = s.build_checks(check_rows(faults=("no_dates",)))[2]
        self.assertEqual((info["no_open"], info["open_other_day"], info["close_other_day"]), (3, 0, 0))

    def test_a_product_without_check_rows_is_counted_and_still_sums_to_the_total(self):
        meta, lines, info = s.build_checks(check_rows(faults=("no_checks",)))
        self.assertEqual((info["without_checks"], info["products"], info["checks"]), (1, 2, 1))  # у первого товара чеков нет совсем
        self.assertEqual((meta["lines"], meta["days"], meta["revenue_kopecks"]), (1, 1, -4000))

    def test_every_identity_and_structure_fault_stops_the_parse_without_values(self):
        cases = {"check_sum": "тождество нарушено: чеки не дают количество и сумму товарной строки 8",
                 "product_sum": "тождество нарушено: чеки не дают количество и сумму товарной строки 8",
                 "total": "тождество нарушено: товарные строки не дают итоговую строку",
                 "no_total": "нет строки итога",
                 "check_first": "строка 8: чек раньше товарной строки",
                 "bad_day": "строка 9: неразобранная дата дня"}
        for fault, text in cases.items():
            with self.assertRaises(s.FileError, msg=fault) as cm:
                s.build_checks(check_rows(faults=(fault,)))
            self.assertEqual(str(cm.exception), text, fault)

    def test_a_file_without_check_rows_and_a_file_without_the_check_column(self):
        rows = check_rows()
        for r in rows:
            if isinstance(r[1], str) and r[1].startswith("Чек №"):
                r[1] = None
        with self.assertRaisesRegex(s.FileError, "в отчёте нет строк чеков"):
            s.build_checks(rows)
        rows = check_rows()
        rows[6][1] = "Документ"
        self.assertIsNone(s.build_checks(rows))
        rows = check_rows()
        rows[6][1] = "Чеков"  # только точное слово шапки «Чек»
        self.assertIsNone(s.build_checks(rows))

    def test_the_quantity_and_amount_columns_are_required(self):
        for col, word in ((8, "количество"), (9, "сумма")):
            rows = check_rows()
            rows[6][col] = "Что-то"
            with self.assertRaisesRegex(s.FileError, "отчёт по чекам: в шапке нет колонок: " + word):
                s.build_checks(rows)

    def test_an_amount_with_a_fraction_of_a_kopeck_and_a_bad_moment_are_file_errors(self):
        prods = [g.ReturnProduct("a", [g.return_check(datetime.date(2026, 7, 1), Decimal(-1), "-100.005")])]
        with self.assertRaisesRegex(s.FileError, "сумма с долями копейки"):
            s.build_checks(check_rows(prods))
        rows = check_rows()
        rows[8][14] = "31.02.2026 10:05:09"
        with self.assertRaisesRegex(s.FileError, "строка 9: неразобранная дата открытия или закрытия чека"):
            s.build_checks(rows)

    def test_the_first_column_with_a_header_word_is_taken(self):
        rows = check_rows()
        rows[6][12] = "Сумма"  # второй столбец с тем же словом шапки правее
        self.assertEqual(s.detect_checks(rows)[0]["rev"], 9)

    def test_a_product_row_with_a_quantity_only_is_still_a_product(self):
        rows = check_rows()
        for i in (10, 11):  # товар b и его чек: суммы нет, только количество
            rows[i][9] = None
        rows[-1][9] = -350.5
        meta, lines, info = s.build_checks(rows)
        self.assertEqual((info["products"], meta["lines"], meta["revenue_kopecks"]), (2, 3, -35050))
        self.assertEqual(lines[-1]["revenue_kopecks"], 0)

    def test_a_quantity_mismatch_alone_stops_the_parse(self):
        rows = check_rows()
        rows[7][8] += 1.0  # товарная строка a: количество на единицу больше чеков, сумма сходится
        rows[-1][8] += 1.0
        with self.assertRaisesRegex(s.FileError, "чеки не дают количество и сумму товарной строки 8"):
            s.build_checks(rows)
        rows = check_rows()
        rows[-1][8] += 1.0  # итог: только количество
        with self.assertRaisesRegex(s.FileError, "товарные строки не дают итоговую строку"):
            s.build_checks(rows)

    def test_the_lines_are_ordered_by_day_whatever_the_order_in_the_file(self):
        d = datetime.date
        prods = [g.ReturnProduct("a", [g.return_check(d(2026, 7, 3), Decimal(-2), "-20.00"), g.return_check(d(2026, 7, 1), Decimal(-1), "-10.00")])]
        self.assertEqual([x["day"] for x in s.build_checks(check_rows(prods))[1]], ["2026-07-01", "2026-07-03"])

    def test_the_lists_of_days_of_compare_returns_are_sorted_for_any_order_of_lines(self):
        sales = [{"day": "2026-07-09", "qty_milli": 1000, "revenue_kopecks": 100, "cost_kopecks": None},
                 {"day": "2026-07-02", "qty_milli": 1000, "revenue_kopecks": 100, "cost_kopecks": None}]
        rets = [{"day": "2026-07-09", "qty_milli": -1000, "revenue_kopecks": -100, "cost_kopecks": None},
                {"day": "2026-07-05", "qty_milli": -1000, "revenue_kopecks": -100, "cost_kopecks": None},
                {"day": "2026-07-02", "qty_milli": -1000, "revenue_kopecks": -100, "cost_kopecks": None}]
        c = s.compare_returns(sales, rets)
        self.assertEqual((c["days_no_negative"], c["days_absent"], c["days_differ"]), (["2026-07-02", "2026-07-09"], ["2026-07-05"], []))

    def test_a_second_total_row_is_refused(self):
        rows = check_rows()
        rows.append(list(rows[-1]))
        with self.assertRaisesRegex(s.FileError, "в отчёте больше одной строки итога"):
            s.build_checks(rows)

    def test_the_whole_text_of_the_check_command(self):
        with tempfile.TemporaryDirectory() as t:
            path = os.path.join(t, "возвраты.xlsx")
            g.save_check_returns(path, check_products())
            for argv in (["check", "--input", path, "--returns"], ["check", "--input", path]):  # колонка «Чек» узнаётся и без флага
                out, err = io.StringIO(), io.StringIO()
                self.assertEqual(s.main(argv, out, err), 0, err.getvalue())
                self.assertEqual(out.getvalue(),
                                 "раскладка=checks детализация=check дней=2 строк=3 период=2026-07-01…2026-07-03\n"
                                 "колонки: чек=B, количество=I, сумма=J, дата открытия=O, дата закрытия=P; "
                                 "день чека по тексту «от дд.мм.гггг», строк шапки 7\n"
                                 "товарных строк=2, строк чеков=3, товарных строк без чеков=0, возвратных строк=3\n"
                                 "чеков без даты открытия=0, с днём открытия не равным дню в тексте=1, с днём закрытия не равным дню в тексте=1\n"
                                 "тождества файла выполнены (чеки равны товарной строке, товарные строки равны итогу), файлов не записано\n")
            for fault, word in (("check_sum", "строке 8"), ("no_total", "нет строки итога")):
                g.save_check_returns(path, check_products(), faults=(fault,))
                out, err = io.StringIO(), io.StringIO()
                self.assertEqual(s.main(["check", "--input", path, "--returns"], out, err), 3)
                self.assertIn(word if fault == "no_total" else "товарной строки 8", err.getvalue())
                self.assertEqual(out.getvalue(), "")

    def test_the_output_has_no_amounts_or_names(self):
        with tempfile.TemporaryDirectory() as t:
            path = os.path.join(t, "возвраты.xlsx")
            g.save_check_returns(path, check_products())
            out = io.StringIO()
            s.main(["check", "--input", path, "--returns"], out, io.StringIO())
        for forbidden in ("250", "100", "40", "Товар", "A0001"):
            self.assertNotIn(forbidden, out.getvalue())

    def sales_days(self, with_returns=True):
        d = datetime.date
        days = [g.Day(d(2026, 7, 1), [g.item("Товар 1", 5, "1000.00", "400.00")] + ([g.item("Товар 9", -1, "-100.00", "-40.00")] if with_returns else [])),
                g.Day(d(2026, 7, 3), [g.item("Товар 2", 3, "500.00", "200.00")] + ([g.item("Товар 8", -3, "-290.50", "-100.00")] if with_returns else []))]
        return days

    def compare(self, t, sales_days, extra=()):
        sp, rp_ = os.path.join(t, "s.xlsx"), os.path.join(t, "r.xlsx")
        g.save(sp, sales_days, layout="T")
        g.save_check_returns(rp_, check_products())
        out, err = io.StringIO(), io.StringIO()
        code = s.main(["compare-returns", "--sales", sp, "--returns", rp_] + list(extra), out, err)
        return code, out.getvalue(), err.getvalue()

    def test_compare_returns_takes_a_returns_by_check_report(self):
        with tempfile.TemporaryDirectory() as t:
            code, out, err = self.compare(t, self.sales_days())
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(out, "дней в отчёте возвратов: 2, строк возвратов: 3, возвратных строк продаж за эти дни: 2\n"
                              "дней возвратов: нет в отчёте продаж 0, без возвратных строк в продажах 0, с равными возвратными строками 2, с отличающимися 0\n"
                              "вывод: возвраты уже вычтены в отчёте продаж: возвратные строки продаж равны возвратам во все общие дни\n")

    def test_the_days_option_prints_the_dates_of_days_without_returns_and_nothing_else_by_default(self):
        with tempfile.TemporaryDirectory() as t:
            _, out, _ = self.compare(t, self.sales_days(with_returns=False))
            self.assertNotIn("дни возвратов", out)
            _, out, _ = self.compare(t, self.sales_days(with_returns=False), ["--days"])
        self.assertIn("дни возвратов без возвратных строк в продажах: 2026-07-01, 2026-07-03\n", out)
        self.assertNotIn("которых нет в отчёте продаж", out)
        self.assertNotIn("с отличающимися возвратными строками", out)
        for forbidden in ("250", "100", "290", "1000"):
            self.assertNotIn(forbidden, out)

    def test_the_days_option_lists_absent_and_different_days_in_their_own_lines(self):
        d = datetime.date
        sales = [g.Day(d(2026, 7, 3), [g.item("Товар 2", 3, "500.00", "200.00"), g.item("Товар 8", -3, "-290.00", "-100.00")]),
                 g.Day(d(2026, 7, 5), [g.item("Товар 5", 1, "10.00", "5.00")])]
        with tempfile.TemporaryDirectory() as t:
            _, out, _ = self.compare(t, sales, ["--days"])
        self.assertIn("дни возвратов, которых нет в отчёте продаж: 2026-07-01\n", out)
        self.assertIn("дни возвратов с отличающимися возвратными строками: 2026-07-03\n", out)
        self.assertNotIn("без возвратных строк в продажах:", out)

    def test_check_all_passes_the_days_option_to_every_pair(self):
        days = self.sales_days(with_returns=False)
        with tempfile.TemporaryDirectory() as t:
            g.save(os.path.join(t, "продажи магазин.xlsx"), days, layout="T")
            g.save_check_returns(os.path.join(t, "возвраты магазин.xlsx"), check_products())
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(s.main(["check-all", "--dir", t, "--days"], out, err), 0, err.getvalue())
            self.assertIn("дни возвратов без возвратных строк в продажах: 2026-07-01, 2026-07-03\n", out.getvalue())
            out = io.StringIO()
            s.main(["check-all", "--dir", t], out, io.StringIO())
            self.assertNotIn("дни возвратов", out.getvalue())
            self.assertIn("раскладка=checks", out.getvalue())


def shift_rows(shifts, **kw):
    return [list(r) for r in g.build_shifts_workbook(shifts, **kw).active.iter_rows(values_only=True)]


def at(day, hour, minute=0):
    return datetime.datetime(2026, 7, day, hour, minute)


def sh(day, h1=9, h2=21, cash="1000.00", card="500.00", register="Касса 1", next_day=False):
    """Смена за день `day` июля с h1 до h2 (если next_day, закрытие на следующий день)."""
    close = at(day + 1, h2) if next_day else at(day, h2)
    return g.Shift(register, at(day, h1), close, Decimal(cash), Decimal(card))


class ShiftReport(unittest.TestCase):
    """Отчёт «выручка по сменам» кассы (ОФД): тождества, покрытие по дням, несколько смен в день, день смены равен дню открытия."""

    def info(self, shifts, **kw):
        return s.build_shifts(shift_rows(shifts, **kw))

    def test_counters_of_a_hand_built_file(self):
        # 12 дней с 1 июля; 6-го и 12-го смен нет; 4-го и 8-го по две смены; 5-го и 10-го закрытие в 01:00 следующего дня; третья смена не закрыта
        shifts = g.synthetic_shifts(n_days=12, double_every=4, skip_every=6, night_every=5, unclosed_day=3)
        info = self.info(shifts)
        self.assertEqual(info, {"shifts": 12, "days": 10, "first_day": "2026-07-01", "last_day": "2026-07-11", "registers": 1,
                                "multi_days": 2, "max_per_day": 2, "midnight": 2, "unclosed": 1, "overlaps": 0, "zero_shifts": 0,
                                "negative_shifts": 0, "empty_days": 1, "longest_gap": 1, "gap_series": 0, "unverified": []})

    def test_the_day_of_a_shift_is_the_day_of_its_opening(self):
        info = self.info([sh(1, 23, 3, next_day=True), sh(2, 10, 20)])
        self.assertEqual((info["first_day"], info["last_day"], info["days"], info["midnight"]), ("2026-07-01", "2026-07-02", 2, 1))
        info = self.info([sh(1, 23, 3, next_day=True)])
        self.assertEqual((info["first_day"], info["last_day"], info["days"]), ("2026-07-01", "2026-07-01", 1))

    def test_a_shift_closed_exactly_at_midnight_is_a_midnight_shift_but_one_closed_before_it_is_not(self):
        info = self.info([g.Shift("К", at(1, 9), datetime.datetime(2026, 7, 2, 0, 0), Decimal("10"), Decimal("5")),
                          g.Shift("К", at(3, 9), at(3, 23, 59), Decimal("10"), Decimal("5"))])
        self.assertEqual(info["midnight"], 1)

    def test_text_dates_give_the_same_counters_as_excel_dates(self):
        shifts = g.synthetic_shifts(n_days=9, double_every=4, night_every=5, unclosed_day=2)
        self.assertEqual(self.info(shifts, date_as_text=True), self.info(shifts))

    def test_a_series_of_three_empty_days_is_counted_and_two_are_not(self):
        info = self.info([sh(1), sh(5), sh(8)])  # пропуски 2–4 (три дня) и 6–7 (два дня)
        self.assertEqual((info["empty_days"], info["longest_gap"], info["gap_series"]), (5, 3, 1))
        info = self.info([sh(1), sh(4)])
        self.assertEqual((info["empty_days"], info["longest_gap"], info["gap_series"]), (2, 2, 0))

    def test_several_shifts_in_a_day_are_counted_and_the_biggest_day_is_reported(self):
        info = self.info([sh(1, 8, 12), sh(1, 12, 16), sh(1, 16, 20), sh(2), sh(3, 8, 12), sh(3, 12, 20)])
        self.assertEqual((info["days"], info["multi_days"], info["max_per_day"], info["overlaps"]), (3, 2, 3, 0))

    def test_overlapping_shifts_are_counted_but_touching_ones_are_not(self):
        self.assertEqual(self.info([sh(1, 9, 21), sh(1, 20, 23)])["overlaps"], 1)
        self.assertEqual(self.info([sh(1, 9, 21), sh(1, 21, 23)])["overlaps"], 0)
        # порядок строк в файле не важен
        self.assertEqual(self.info([sh(1, 20, 23), sh(1, 9, 21)])["overlaps"], 1)
        # смена без закрытия пересечением не считается (её длина неизвестна), она считается как незакрытая
        info = self.info([g.Shift("К", at(1, 9), None, Decimal("1"), Decimal("1")), sh(1, 10, 12)])
        self.assertEqual((info["overlaps"], info["unclosed"]), (0, 1))

    def test_zero_and_negative_shifts_are_counted(self):
        info = self.info([sh(1, cash="0", card="0"), sh(2, cash="-100.00", card="0"), sh(3, cash="300", card="-50"), sh(4)])
        self.assertEqual((info["zero_shifts"], info["negative_shifts"]), (1, 1))

    def test_registers_are_counted_and_never_named(self):
        shifts = [sh(1, register="Секретная касса"), sh(2, register="Другая касса"), sh(3, register="секретная  КАССА")]
        self.assertEqual(self.info(shifts)["registers"], 2)

    def test_every_identity_fault_stops_with_its_own_message_and_no_values(self):
        cases = {
            "row": "наличные и безналичные не равны итогу смены, строка 3",
            "close_before_open": "смена закрыта раньше открытия, строка 3",
            "cash_card_swap": "сумма смен не равна итоговой строке: наличные",
            "total_identity": "наличные и безналичные не равны итогу в итоговой строке",
            "no_total_row": "нет строки итога",
            "two_total_rows": "в отчёте больше одной строки итога",
            "no_open": "строка 3: у смены нет даты открытия",
        }
        self.assertEqual(set(cases), set(g.SHIFT_FAULTS))
        shifts = [sh(1, cash="1234.56", card="789.01"), sh(2)]
        for fault, text in cases.items():
            with self.assertRaises(s.FileError, msg=fault) as cm:
                self.info(shifts, faults=(fault,))
            self.assertIn(text, str(cm.exception), fault)
            self.assertNotIn("1234", str(cm.exception), fault)
            self.assertNotIn("789", str(cm.exception), fault)

    def test_a_shift_without_a_total_is_refused_and_a_file_without_shifts_too(self):
        rows = shift_rows([sh(1), sh(2)])
        rows[2][8] = None
        with self.assertRaisesRegex(s.FileError, "строка 3: у смены нет выручки итого"):
            s.build_shifts(rows)
        with self.assertRaisesRegex(s.FileError, "в отчёте нет смен"):
            s.build_shifts(rows[:2] + [[None, None, None, None, None, None, 1.0, 2.0, 3.0]])

    def test_a_blank_cash_or_card_cell_counts_as_zero(self):
        rows = shift_rows([sh(1, cash="0", card="500.00"), sh(2, cash="800.00", card="0")])
        rows[2][6] = None
        rows[3][7] = None
        self.assertEqual(s.build_shifts(rows)["shifts"], 2)

    def test_text_rows_without_numbers_and_empty_rows_are_skipped(self):
        rows = shift_rows([sh(1), sh(2)])
        rows.insert(3, ["Примечание", None, None])
        rows.insert(3, [None] * 9)
        self.assertEqual(s.build_shifts(rows)["shifts"], 2)

    def test_the_average_check_column_with_a_long_tail_is_not_read(self):
        rows = shift_rows([sh(1), sh(2)])
        self.assertTrue(all(isinstance(r[5], float) and len(repr(r[5])) > 12 for r in rows[2:4]))
        self.assertEqual(s.build_shifts(rows)["shifts"], 2)

    def test_a_sale_with_a_fraction_of_a_kopeck_is_refused(self):
        rows = shift_rows([sh(1), sh(2)])
        rows[2][6] = 1000.005
        with self.assertRaisesRegex(s.FileError, "сумма с долями копейки"):
            s.build_shifts(rows)

    def test_columns_are_found_by_word_stems_with_a_currency_mark_and_other_order(self):
        rows = shift_rows([sh(1), sh(2)])
        rows[1][6], rows[1][7], rows[1][8] = "Выручка, наличные, ₽", "Выручка безналичная, ₽", "Выручка, итого, ₽"
        self.assertEqual(s.build_shifts(rows)["shifts"], 2)

    def test_a_missing_column_is_named_with_a_masked_header(self):
        rows = shift_rows([sh(1), sh(2)])
        rows[1][7] = "Прочее поле"
        with self.assertRaises(s.FileError) as cm:
            s.build_shifts(rows)
        msg = str(cm.exception)
        self.assertIn("в шапке нет колонок: выручка безналичными", msg)
        self.assertIn("в шапке:", msg)
        self.assertNotIn("Прочее", msg)

    def test_a_column_found_twice_is_named(self):
        rows = shift_rows([sh(1), sh(2)])
        rows[1][5] = "Выручка наличными"
        with self.assertRaisesRegex(s.FileError, "колонка встречается дважды и более: выручка наличными"):
            s.build_shifts(rows)

    def test_a_sales_report_is_not_a_shift_report(self):
        self.assertIsNone(s.build_shifts(rows_of(small())))
        self.assertIsNone(s.parse_shifts(rows_of(small(), "T")))

    def test_a_header_with_only_one_of_the_open_and_close_columns_is_not_a_shift_report(self):
        for col in (1, 2):
            rows = shift_rows([sh(1), sh(2)])
            rows[1][col] = "Время"
            self.assertIsNone(s.build_shifts(rows), col)

    def test_the_open_and_close_columns_are_found_without_the_date_slash(self):
        rows = shift_rows([sh(1), sh(2)])
        rows[1][1], rows[1][2] = "Открытие смены", "Закрытие смены"
        self.assertEqual(s.build_shifts(rows)["shifts"], 2)

    def test_a_date_cell_without_time_and_texts_with_and_without_seconds_are_read(self):
        rows = shift_rows([sh(1), sh(2), sh(3)])
        rows[2][1], rows[2][2] = datetime.date(2026, 7, 1), datetime.date(2026, 7, 2)
        rows[3][1], rows[3][2] = "02.07.2026 09:15", "03.07.2026"
        rows[4][1], rows[4][2] = "03.07.2026 23:59:59", "04.07.2026 00:00:01"
        info = s.build_shifts(rows)
        self.assertEqual((info["first_day"], info["last_day"], info["days"], info["midnight"]), ("2026-07-01", "2026-07-03", 3, 3))

    def test_missing_parts_of_a_text_moment_are_zero_not_one(self):
        # открытие без секунд и закрытие с «:00» это один и тот же момент; то же для минут и для часа (текст без времени это полночь)
        for opened, closed in (("01.07.2026 09:00", "01.07.2026 09:00:00"), ("01.07.2026", "01.07.2026 00:00:00")):
            rows = shift_rows([sh(1)])
            rows[2][1], rows[2][2] = opened, closed
            self.assertEqual(s.build_shifts(rows)["shifts"], 1, opened)
        rows = shift_rows([sh(1)])
        rows[2][1], rows[2][2] = "01.07.2026 09:15", "01.07.2026 09:15:00"
        self.assertEqual(s.build_shifts(rows)["shifts"], 1)

    def test_columns_with_the_words_of_other_columns_but_not_the_revenue_are_ignored(self):
        for col, text in ((5, "Чеков безналичными"), (4, "Чеков итого"), (3, "Чеков наличными")):
            rows = shift_rows([sh(1), sh(2)])
            rows[1][col] = text
            self.assertEqual(s.build_shifts(rows)["shifts"], 2, text)

    def test_shifts_given_in_reverse_order_that_do_not_overlap_are_not_counted_as_overlapping(self):
        self.assertEqual(self.info([sh(1, 21, 23), sh(1, 9, 12)])["overlaps"], 0)
        self.assertEqual(self.info([sh(3, 9, 12), sh(1, 9, 12), sh(2, 9, 12)])["overlaps"], 0)

    def test_a_text_date_that_does_not_exist_is_a_file_error_not_a_crash(self):
        rows = shift_rows([sh(1), sh(2)])
        rows[2][1] = "31.02.2026 09:00:00"
        with self.assertRaisesRegex(s.FileError, "неразобранная дата смены"):
            s.build_shifts(rows)
        rows[2][1] = "01.07.2026 25:00:00"
        with self.assertRaisesRegex(s.FileError, "неразобранная дата смены"):
            s.build_shifts(rows)

    def test_the_year_window_of_a_shift_date(self):
        for text, ok in (("01.07.1999 09:00", False), ("01.07.2000 09:00", True), ("01.07.2100 09:00", True), ("01.07.2101 09:00", False)):
            rows = shift_rows([sh(1)])
            rows[2][1], rows[2][2] = text, None
            if ok:
                self.assertEqual(s.build_shifts(rows)["shifts"], 1, text)
            else:
                with self.assertRaisesRegex(s.FileError, "дата смены вне допустимого окна", msg=text):
                    s.build_shifts(rows)

    def test_a_shift_closed_at_the_moment_of_opening_is_allowed(self):
        self.assertEqual(self.info([g.Shift("К", at(1, 9), at(1, 9), Decimal("1"), Decimal("1"))])["shifts"], 1)

    def test_the_cash_card_and_total_sums_are_each_compared_with_the_total_row(self):
        for col, word in ((6, "наличные"), (7, "безналичные")):
            rows = shift_rows([sh(1), sh(2)])
            rows[4][col] += 1.0
            rows[4][8] += 1.0  # итоговая строка сама сходится: расходится только сумма смен по этой колонке
            with self.assertRaisesRegex(s.FileError, "сумма смен не равна итоговой строке: " + word):
                s.build_shifts(rows)

    def hint(self, rows):
        with self.assertRaises(s.FileError) as cm:
            s.build_shifts(rows)
        return str(cm.exception)

    def test_the_sum_mismatch_error_carries_a_hint_without_values(self):
        head = "тождество нарушено: сумма смен не равна итоговой строке: наличные (подсказка: "
        # итоговая строка меньше суммы смен на полрубля: безналичные сходятся, одна смена не совпадает
        rows = shift_rows([sh(1), sh(2)])
        rows[-1][6] -= 0.5
        rows[-1][8] -= 0.5
        self.assertEqual(self.hint(rows), head +
                         "наличные расходятся: расхождение 0,03% итоговой строки, итоговая строка меньше суммы смен, меньше рубля: да, "
                         "равно значению одной смены: нет; безналичные сходятся; "
                         "итого расходятся: расхождение 0,02% итоговой строки, итоговая строка меньше суммы смен, меньше рубля: да, "
                         "равно значению одной смены: нет)")

    def test_the_hint_names_the_shift_rows_equal_to_the_difference_and_cuts_the_list(self):
        rows = shift_rows([sh(d) for d in range(1, 6)])
        del rows[-2]  # из файла пропала смена: итоговая строка больше суммы на пятую часть
        text = self.hint(rows)
        self.assertIn("наличные расходятся: расхождение 20,00% итоговой строки, итоговая строка больше суммы смен, меньше рубля: нет, "
                      "равно значению одной смены: строка 3, 4, 5 и другие;", text)
        rows = shift_rows([sh(1, cash="1000.00"), sh(2, cash="250.00"), sh(3, cash="1000.00")])
        rows[-1][6] -= 250.0
        rows[-1][8] -= 250.0
        self.assertIn("равно значению одной смены: строка 4;", self.hint(rows))

    def test_exactly_three_equal_shifts_are_listed_without_and_others(self):
        rows = shift_rows([sh(d) for d in range(1, 4)] + [sh(4, cash="1.00", card="1.00")])
        rows[-1][6] -= 1000.0  # итог меньше суммы на значение трёх смен
        rows[-1][8] -= 1000.0
        text = self.hint(rows)
        self.assertIn("равно значению одной смены: строка 3, 4, 5;", text)
        self.assertNotIn("и другие", text)

    def test_the_hint_for_a_zero_total_row_and_for_a_tiny_difference(self):
        rows = shift_rows([sh(1)])
        rows[-1][6] = rows[-1][7] = rows[-1][8] = 0.0
        self.assertIn("наличные расходятся: итоговая строка нулевая, итоговая строка меньше суммы смен", self.hint(rows))
        rows = shift_rows([sh(1, cash="10000000.00")])
        rows[-1][6] += 0.01
        rows[-1][8] += 0.01
        self.assertIn("расхождение меньше 0,01% итоговой строки", self.hint(rows))

    def test_the_hint_rounds_the_percent_half_up_and_uses_a_decimal_comma(self):
        rows = shift_rows([sh(1, cash="7.99", card="0.00")])  # расхождение в копейку от восьми рублей: 0,125 процента
        rows[-1][6] = rows[-1][8] = 8.0
        text = self.hint(rows)
        self.assertIn("расхождение 0,13% итоговой строки", text)
        self.assertIn("меньше рубля: да", text)
        rows = shift_rows([sh(1, cash="1000.00")])
        rows[-1][6] += 1.0
        rows[-1][8] += 1.0
        self.assertIn("меньше рубля: нет", self.hint(rows))  # ровно рубль уже не «меньше рубля»

    def test_the_hint_has_no_amounts(self):
        rows = shift_rows([sh(1, cash="1234.50", card="765.50"), sh(2, cash="1234.50", card="765.50")])
        rows[-1][6] += 77.0
        rows[-1][8] += 77.0
        text = self.hint(rows)
        for forbidden in ("1234", "765", "77", "2469", "2000", "4000"):
            self.assertNotIn(forbidden, text)

    def test_the_identity_is_not_switched_off_by_the_hint(self):
        rows = shift_rows([sh(1), sh(2)])
        rows[-1][6] += 5.0
        rows[-1][8] += 5.0
        with self.assertRaisesRegex(s.FileError, "сумма смен не равна итоговой строке: наличные"):
            s.build_shifts(rows)
        self.assertEqual(self.info([sh(1), sh(2)])["shifts"], 2)

    def test_the_whole_text_of_the_check_command_for_a_hand_built_file(self):
        shifts = g.synthetic_shifts(n_days=12, double_every=4, skip_every=6, night_every=5, unclosed_day=3)
        with tempfile.TemporaryDirectory() as t:
            path = os.path.join(t, "смены.xlsx")
            g.save_shifts(path, shifts)
            out = io.StringIO()
            self.assertEqual(s.main(["check", "--input", path], out, io.StringIO()), 0)
        want = (
            "отчёт по сменам: смен=12, дней со сменами=10, период=2026-07-01…2026-07-11, касс в файле=1\n"
            "дней с несколькими сменами=2 (больше всего смен в дне=2), смен через полночь=2 (день смены равен дню открытия), смен без закрытия=1, "
            "пересекающихся смен=0, смен с нулевой выручкой=0, с отрицательной=0\n"
            "пустых дней внутри периода=1, самая длинная серия=1, серий от 3 дней=0\n"
            "тождества файла выполнены (наличные + безналичные = итого в каждой смене и в итоговой строке, сумма смен = итоговой строке), "
            "файлов не записано\n")
        self.assertEqual(out.getvalue(), want)

    def test_a_distinct_value_in_every_counter_of_the_printed_text(self):
        info = {"shifts": 11, "days": 7, "first_day": "2026-07-01", "last_day": "2026-07-09", "registers": 3, "multi_days": 5, "max_per_day": 4,
                "midnight": 6, "unclosed": 8, "overlaps": 9, "zero_shifts": 12, "negative_shifts": 13, "empty_days": 14, "longest_gap": 15,
                "gap_series": 16}
        out = io.StringIO()
        s.write_shifts(info, out)
        lines = out.getvalue().splitlines()
        self.assertEqual(lines[0], "отчёт по сменам: смен=11, дней со сменами=7, период=2026-07-01…2026-07-09, касс в файле=3")
        self.assertEqual(lines[1], "дней с несколькими сменами=5 (больше всего смен в дне=4), смен через полночь=6 (день смены равен дню открытия), "
                                   "смен без закрытия=8, пересекающихся смен=9, смен с нулевой выручкой=12, с отрицательной=13")
        self.assertEqual(lines[2], "пустых дней внутри периода=14, самая длинная серия=15, серий от 3 дней=16")

    def test_the_check_command_recognises_the_shift_report_and_prints_only_counters(self):
        shifts = [sh(1, register="Секретная касса", cash="1234.56", card="789.01"), sh(2, register="Секретная касса")]
        with tempfile.TemporaryDirectory() as t:
            path = os.path.join(t, "смены.xlsx")
            g.save_shifts(path, shifts)
            out, err = io.StringIO(), io.StringIO()
            code = s.main(["check", "--input", path], out, err)
        text = out.getvalue()
        self.assertEqual((code, err.getvalue()), (0, ""), text)
        self.assertIn("отчёт по сменам: смен=2, дней со сменами=2, период=2026-07-01…2026-07-02, касс в файле=1", text)
        self.assertIn("дней с несколькими сменами=0 (больше всего смен в дне=1), смен через полночь=0 (день смены равен дню открытия), смен без закрытия=0, "
                      "пересекающихся смен=0, смен с нулевой выручкой=0, с отрицательной=0", text)
        self.assertIn("пустых дней внутри периода=0, самая длинная серия=0, серий от 3 дней=0", text)
        self.assertIn("файлов не записано", text)
        for secret in ("Секретная", "секретная", "1234", "789", "2021"):
            self.assertNotIn(secret, text)

    def test_check_reports_a_broken_shift_report_with_code_3(self):
        with tempfile.TemporaryDirectory() as t:
            path = os.path.join(t, "смены.xlsx")
            g.save_shifts(path, [sh(1), sh(2)], faults=("row",))
            out, err = io.StringIO(), io.StringIO()
            code = s.main(["check", "--input", path], out, err)
        self.assertEqual((code, out.getvalue()), (3, ""))
        self.assertIn("файл не разобран: тождество нарушено: наличные и безналичные не равны итогу смены, строка 3", err.getvalue())

    def test_the_shape_of_a_shift_report_shows_the_standard_words_of_the_report(self):
        out = io.StringIO()
        s.shape(shift_rows([sh(1, register="Секретная касса")]), None, 10, out)
        text = out.getvalue()
        for word in ("Дата/время открытия смены", "Дата/время закрытия смены", "Выручка наличными", "Выручка безналичными", "Выручка итого",
                     "Кол-во", "чеков", "Средний чек", "Кассовая смена"):
            self.assertIn(word, text)
        self.assertNotIn("Секретная", text)


class ShiftTotalsAreFormulas(unittest.TestCase):
    """Итоговая строка из формул SUBTOTAL с сохранённым нулём (Excel не пересчитал итог): суммы не сверяются, это печатается; нулевой итог
    без формулы и итог с ненулевым значением и расхождением остаются ошибкой."""

    def shifts(self):
        return [sh(1), sh(2, cash="200.00", card="300.00")]

    def rows_zero_total(self):
        rows = shift_rows(self.shifts())
        rows[-1][6] = rows[-1][7] = rows[-1][8] = 0
        return rows

    @staticmethod
    def formulas(*cols):
        total_row = 5  # две строки шапки, две смены, итог

        def f():
            f.calls += 1
            return {(total_row, c) for c in cols}
        f.calls = 0
        return f

    def test_formula_with_a_saved_zero_is_not_checked_and_is_reported(self):
        f = self.formulas(6, 7, 8)
        info = s.build_shifts(self.rows_zero_total(), f)
        self.assertEqual(info["unverified"], ["наличные", "безналичные", "итого"])
        self.assertEqual((info["shifts"], info["days"]), (2, 2))
        out = io.StringIO()
        s.write_shifts(info, out)
        self.assertIn("СУММЫ НЕ СВЕРЕНЫ", out.getvalue())
        self.assertIn("по колонкам: наличные, безналичные, итого", out.getvalue())
        self.assertNotIn("тождества файла выполнены", out.getvalue())

    def test_a_zero_total_that_is_not_a_formula_is_still_an_error(self):
        for formulas in (None, self.formulas(), self.formulas(6, 7)):  # итог без формул, формул нет, формулы не во всех колонках
            with self.assertRaisesRegex(s.FileError, "сумма смен не равна итоговой строке"):
                s.build_shifts(self.rows_zero_total(), formulas)

    def test_a_formula_with_a_nonzero_saved_value_is_checked_as_before(self):
        rows = shift_rows(self.shifts())
        rows[-1][6] += 5.0
        rows[-1][8] += 5.0
        with self.assertRaisesRegex(s.FileError, "сумма смен не равна итоговой строке: наличные"):
            s.build_shifts(rows, self.formulas(6, 7, 8))

    def test_only_the_columns_with_a_formula_and_a_zero_are_skipped(self):
        rows = shift_rows(self.shifts())
        rows[-1][6] = 0  # наличные: формула с нулём
        rows[-1][8] += 3.0  # итого: формула, но сохранено неверное ненулевое
        with self.assertRaisesRegex(s.FileError, "сумма смен не равна итоговой строке: итого"):
            s.build_shifts(rows, self.formulas(6, 8))
        rows = shift_rows(self.shifts())
        rows[-1][6] = 0
        rows[-1][8] = rows[-1][7] + 1.0  # безналичные настоящие, итого не сходится с суммой смен, формулы только в наличных
        with self.assertRaises(s.FileError):
            s.build_shifts(rows, self.formulas(6))
        rows = shift_rows(self.shifts())
        rows[-1][6] = 0
        info = s.build_shifts(rows, self.formulas(6))
        self.assertEqual(info["unverified"], ["наличные"])

    def test_a_missing_saved_value_in_a_formula_is_not_a_total_row(self):
        rows = shift_rows(self.shifts())
        rows[-1][6] = rows[-1][7] = rows[-1][8] = None
        with self.assertRaisesRegex(s.FileError, "нет строки итога"):
            s.build_shifts(rows, self.formulas(6, 7, 8))

    def test_the_formulas_are_looked_up_only_when_there_is_something_to_skip(self):
        f = self.formulas(6, 7, 8)
        info = s.build_shifts(shift_rows(self.shifts()), f)
        self.assertEqual((f.calls, info["unverified"]), (0, []))
        empty = [sh(1, cash="0.00", card="0.00")]
        rows = shift_rows(empty)
        f = self.formulas(6, 7, 8)
        self.assertEqual(s.build_shifts(rows, f)["unverified"], [])  # сумма смен нулевая: нечего пропускать
        self.assertEqual(f.calls, 0)

    def test_the_formulas_are_read_once_for_all_columns(self):
        f = self.formulas(6, 7, 8)
        s.build_shifts(self.rows_zero_total(), f)
        self.assertEqual(f.calls, 1)

    def test_a_real_file_with_subtotal_formulas_and_saved_zeros(self):
        with tempfile.TemporaryDirectory() as t:
            path = os.path.join(t, "смены.xlsx")
            g.save_shifts(path, self.shifts(), cached_totals=0, formula_totals=True)
            self.assertEqual(s.read_rows(path)[-1][6:9], [0, 0, 0])
            self.assertEqual(s.read_formula_cells(path), {(5, 6), (5, 7), (5, 8)})
            out, err = io.StringIO(), io.StringIO()
            code = s.main(["check", "--input", path], out, err)
            self.assertEqual((code, err.getvalue()), (0, ""), out.getvalue())
            self.assertIn("отчёт по сменам: смен=2", out.getvalue())
            self.assertIn("СУММЫ НЕ СВЕРЕНЫ", out.getvalue())
            # без формул (значения записаны как числа) тот же нулевой итог это ошибка
            plain = os.path.join(t, "числа.xlsx")
            wb = g.build_shifts_workbook(self.shifts())
            ws = wb.active
            for col in (7, 8, 9):
                ws.cell(row=5, column=col).value = 0
            wb.save(plain)
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(s.main(["check", "--input", plain], out, err), 3)
            self.assertIn("сумма смен не равна итоговой строке", err.getvalue())

    def test_an_array_formula_in_the_total_row_is_a_formula_too(self):
        from openpyxl.worksheet.formula import ArrayFormula
        wb = g.build_shifts_workbook(self.shifts())
        ws = wb.active
        for col, name in ((7, "G"), (8, "H"), (9, "I")):
            ws.cell(row=5, column=col).value = ArrayFormula("%s5" % name, "=SUBTOTAL(9,%s3:%s4)" % (name, name))
        with tempfile.TemporaryDirectory() as t:
            path = os.path.join(t, "смены.xlsx")
            wb.save(path)
            g.set_cached_formula_values(path, 0)
            self.assertEqual(s.read_formula_cells(path), {(5, 6), (5, 7), (5, 8)})
            out = io.StringIO()
            self.assertEqual(s.main(["check", "--input", path], out, io.StringIO()), 0, out.getvalue())
            self.assertIn("СУММЫ НЕ СВЕРЕНЫ", out.getvalue())

    def test_the_directory_check_reports_unverified_sums_too(self):
        with tempfile.TemporaryDirectory() as t:
            g.save_shifts(os.path.join(t, "смены.xlsx"), self.shifts(), cached_totals=0, formula_totals=True)
            out = io.StringIO()
            code = s.main(["check-shifts", "--dir", t], out, io.StringIO())
            self.assertEqual(code, 0, out.getvalue())
            self.assertIn("СУММЫ НЕ СВЕРЕНЫ", out.getvalue())

    def test_the_formula_with_a_value_text_is_not_printed(self):
        with tempfile.TemporaryDirectory() as t:
            path = os.path.join(t, "смены.xlsx")
            g.save_shifts(path, self.shifts(), cached_totals=0, formula_totals=True)
            out = io.StringIO()
            s.main(["check", "--input", path], out, io.StringIO())
            self.assertNotIn("SUBTOTAL", out.getvalue())


class CompareOfd(unittest.TestCase):
    """Продажи и возвраты магазина против выручки смен (ОФД): какая касса чья и как сходятся суммы в дни возвратов."""

    DAYS = 12
    RETURN_EVERY = 3  # возврат в каждый третий день: 4 дня возвратов

    def amounts(self, i):
        base = 1000 + 37 * i
        ret = 150 + 5 * i if i % self.RETURN_EVERY == 0 else 0
        return base, ret

    def build(self, t, kind, other_shift=True, wrong_days=0, other_wrong_days=None, overlap=None):
        """kind: same (продажи с отрицательной строкой, ОФД чистая), gross (продажи без вычета возвратов, ОФД чистая),
        net (продажи с отрицательной строкой, ОФД до возвратов)."""
        sales, returns, shifts, other = [], [], [], []
        for i in range(self.DAYS):
            day = datetime.date(2026, 7, 1) + datetime.timedelta(days=i)
            base, ret = self.amounts(i)
            items = [g.item("Товар 1", 5, "%d.00" % base, "%d.00" % (base // 2))]
            if ret:
                returns.append(g.Day(day, [g.item("Товар 9", -1, "-%d.00" % ret, None)]))
                if kind != "gross":
                    items.append(g.item("Товар 9", -1, "-%d.00" % ret, "-%d.00" % (ret // 2)))
            sales.append(g.Day(day, items))
            ofd = {"same": base - ret, "gross": base - ret, "net": base}[kind]
            at_ = datetime.datetime.combine(day, datetime.time(9))
            if overlap is not None and i >= overlap:
                continue
            real = ofd + 5000 if i < wrong_days else ofd  # первые `wrong_days` дней в настоящем файле смен не сходятся
            shifts.append(g.Shift("К", at_, at_ + datetime.timedelta(hours=12), Decimal(real), Decimal(0)))
            if other_wrong_days is None:
                other.append(g.Shift("К", at_, at_ + datetime.timedelta(hours=12), Decimal(777 + 13 * i), Decimal(0)))
            else:  # второй файл тоже почти настоящий: сходится во всех днях, кроме первых `other_wrong_days`
                other.append(g.Shift("К", at_, at_ + datetime.timedelta(hours=12), Decimal(ofd + 5000 if i < other_wrong_days else ofd), Decimal(0)))
        g.save(os.path.join(t, "продажи Секрет.xlsx"), sales, layout="T")
        g.save(os.path.join(t, "возвраты Секрет.xlsx"), returns, layout="T", returns=True)
        os.mkdir(os.path.join(t, "ofd"))
        os.mkdir(os.path.join(t, "ofd", "вложенный"))
        g.save_shifts(os.path.join(t, "ofd", "смены 1.xlsx"), other if other_shift else shifts)
        g.save_shifts(os.path.join(t, "ofd", "вложенный", "смены 2.xlsx"), shifts)

    def run_cli(self, t):
        out, err = io.StringIO(), io.StringIO()
        code = s.main(["compare-ofd", "--dir", t, "--shifts", os.path.join(t, "ofd")], out, err)
        return code, out.getvalue(), err.getvalue()

    def test_sales_already_net_of_returns(self):
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "same")
            code, out, err = self.run_cli(t)
        self.assertEqual((code, err), (0, ""), out)
        self.assertIn("кассе соответствуют смены 1; дней возвратов в пересечении 4", out)
        self.assertIn("по дням возвратов: продажи = ОФД 4; продажи минус возвраты = ОФД 0; продажи плюс возвраты = ОФД 0; ни одно толкование 0", out)
        self.assertIn("вывод: суммы дней возвратов продаж и ОФД на одной основе", out)

    def test_sales_not_net_of_returns(self):
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "gross")
            code, out, err = self.run_cli(t)
        self.assertEqual((code, err), (0, ""), out)
        self.assertIn("по дням возвратов: продажи = ОФД 0; продажи минус возвраты = ОФД 4; продажи плюс возвраты = ОФД 0; ни одно толкование 0", out)
        self.assertIn("вывод: продажи на сумму возвратов больше ОФД: возвраты в отчёте продаж, вероятно, НЕ вычтены", out)

    def test_ofd_before_returns(self):
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "net")
            code, out, err = self.run_cli(t)
        self.assertEqual((code, err), (0, ""), out)
        self.assertIn("продажи плюс возвраты = ОФД 4", out)
        self.assertIn("вывод: ОФД на сумму возвратов больше продаж", out)

    def test_the_cash_register_is_picked_by_sums_not_by_order(self):
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "same", other_shift=True)
            _, out, _ = self.run_cli(t)
        self.assertIn("смены 2: 0%", out)  # файл «смены 2» (лежит не во вложенном каталоге) чужой
        self.assertIn("кассе соответствуют смены 1;", out)
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "same", other_shift=False)  # теперь в первом файле тоже настоящие смены, во втором то же: две подходящие кассы
            _, out, _ = self.run_cli(t)
        self.assertIn("по суммам не определить", out)
        self.assertNotIn("кассе соответствуют", out)

    def test_nothing_in_common_is_not_guessed(self):
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "same")
            for d, _sub, names in os.walk(os.path.join(t, "ofd")):
                for n in names:
                    os.remove(os.path.join(d, n))
            g.save_shifts(os.path.join(t, "ofd", "смены.xlsx"), g.synthetic_shifts(start=datetime.date(2026, 9, 1), n_days=12))
            code, out, _ = self.run_cli(t)
        self.assertEqual(code, 0)
        self.assertIn("по суммам не определить", out)

    def test_the_share_of_matching_days_must_reach_seventy_percent(self):
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "same", wrong_days=5)  # 7 из 12 дней: 58%
            _, out, _ = self.run_cli(t)
        self.assertIn("смены 1: 58% (общих дней 12)", out)
        self.assertIn("по суммам не определить", out)
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "same", wrong_days=3)  # 9 из 12: 75%
            _, out, _ = self.run_cli(t)
        self.assertIn("смены 1: 75% (общих дней 12)", out)
        self.assertIn("кассе соответствуют смены 1;", out)
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "same", wrong_days=2)  # 10 из 12: 83%
            _, out, _ = self.run_cli(t)
        self.assertIn("смены 1: 83% (общих дней 12)", out)
        self.assertIn("кассе соответствуют смены 1;", out)

    def test_two_close_candidates_are_not_told_apart(self):
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "same", other_wrong_days=2)  # настоящий файл 100%, второй 83%: слишком близко
            _, out, _ = self.run_cli(t)
        self.assertIn("смены 1: 100%", out)
        self.assertIn("смены 2: 83%", out)
        self.assertIn("по суммам не определить", out)
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "same", other_wrong_days=4)  # второй 67%: настоящий выбирается
            _, out, _ = self.run_cli(t)
        self.assertIn("кассе соответствуют смены 1;", out)

    def test_fewer_than_ten_common_days_do_not_match_a_register(self):
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "same", overlap=9)
            _, out, _ = self.run_cli(t)
        self.assertIn("смены 1: — (общих дней 9)", out)
        self.assertIn("по суммам не определить", out)
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "same", overlap=10)
            _, out, _ = self.run_cli(t)
        self.assertIn("смены 1: 100% (общих дней 10)", out)

    def test_a_missing_shifts_directory_alone_is_refused(self):
        with tempfile.TemporaryDirectory() as t:
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(s.main(["compare-ofd", "--dir", t, "--shifts", os.path.join(t, "нет")], out, err), 2)
            self.assertEqual(s.main(["compare-ofd", "--dir", os.path.join(t, "нет"), "--shifts", t], out, err), 2)

    def test_no_values_or_names_are_printed(self):
        with tempfile.TemporaryDirectory() as t:
            self.build(t, "gross")
            _, out, _ = self.run_cli(t)
        for forbidden in ("Секрет", "1000", "1037", "150", "155", "Товар"):
            self.assertNotIn(forbidden, out)

    def test_missing_directories_and_files(self):
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(s.main(["compare-ofd", "--dir", "/нет/каталога", "--shifts", "/нет"], out, err), 2)
        with tempfile.TemporaryDirectory() as t:
            os.mkdir(os.path.join(t, "ofd"))
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(s.main(["compare-ofd", "--dir", t, "--shifts", os.path.join(t, "ofd")], out, err), 3)
            self.assertIn("нет отчётов по сменам", err.getvalue())

    def test_units_of_the_fit(self):
        o = {"2026-07-%02d" % d: 1000 for d in range(1, 13)}
        sales = dict(o)
        self.assertEqual(s.ofd_fit(sales, {}, o), (12, 12, {"return_days": 0, "same": 0, "gross": 0, "net": 0, "none": 0, "tiny": 0}))
        # день возврата на 100 руб.: продажи = ОФД + 100 (до вычета)
        sales["2026-07-03"] = 1000 + 10000
        n, fit, c = s.ofd_fit(sales, {"2026-07-03": -10000}, o)
        self.assertEqual((n, fit, c["gross"], c["same"], c["net"], c["none"], c["tiny"]), (12, 12, 1, 0, 0, 0, 0))
        # ровно рубль разницы ещё совпадение, рубль и копейка нет
        sales = dict(o)
        sales["2026-07-04"] = 1000 + 100
        self.assertEqual(s.ofd_fit(sales, {}, o)[1], 12)
        sales["2026-07-04"] = 1000 + 101
        self.assertEqual(s.ofd_fit(sales, {}, o)[1], 11)
        # возврат не больше двух рублей ничего не различает; больше двух рублей различает
        sales = dict(o)
        _, _, c = s.ofd_fit(sales, {"2026-07-05": 200}, o)
        self.assertEqual((c["tiny"], c["same"]), (1, 0))
        _, _, c = s.ofd_fit(sales, {"2026-07-05": 201}, o)
        self.assertEqual((c["tiny"], c["same"]), (0, 1))
        # день возврата, не совпавший ни с чем
        sales["2026-07-06"] = 5000
        _, _, c = s.ofd_fit(sales, {"2026-07-06": -3000}, o)
        self.assertEqual(c["none"], 1)

    def test_an_error_of_exactly_the_tolerance_still_fits_and_one_kopeck_more_does_not(self):
        o = {"2026-07-%02d" % d: 100000 for d in range(1, 13)}
        sales = dict(o)
        sales["2026-07-03"] = 100000 + 10000 + 100  # продажи минус возврат больше ОФД ровно на рубль
        c = s.ofd_fit(sales, {"2026-07-03": 10000}, o)[2]
        self.assertEqual((c["gross"], c["none"]), (1, 0))
        sales["2026-07-03"] += 1
        c = s.ofd_fit(sales, {"2026-07-03": 10000}, o)[2]
        self.assertEqual((c["gross"], c["none"]), (0, 1))

    def test_verdict_needs_seventy_percent(self):
        mk = lambda same=0, gross=0, net=0, none=0: {"same": same, "gross": gross, "net": net, "none": none}
        self.assertIn("нет", s.ofd_verdict(mk()))
        self.assertIn("на одной основе", s.ofd_verdict(mk(same=7, gross=3)))
        self.assertIn("смешанная", s.ofd_verdict(mk(same=6, gross=4)))
        self.assertIn("смешанная", s.ofd_verdict(mk(same=7, none=4)))
        self.assertIn("НЕ вычтены", s.ofd_verdict(mk(gross=7, none=3)))
        self.assertIn("вычтены, а выручка смен", s.ofd_verdict(mk(net=1)))

    def test_shift_day_sums_by_opening_day(self):
        got = s.shift_day_sums([s_ for s_ in s.parse_shifts(shift_rows([sh(1, 23, 3, next_day=True, cash="10.00", card="5.00"), sh(2, cash="1.00", card="2.00")]))[0]])
        self.assertEqual(got, {"2026-07-01": 1500, "2026-07-02": 300})


class CheckShifts(unittest.TestCase):
    """check-shifts: все файлы каталога (с вложенными) как отчёты по сменам, имена замаскированы."""

    def run_dir(self, t):
        out, err = io.StringIO(), io.StringIO()
        code = s.main(["check-shifts", "--dir", t], out, err)
        return code, out.getvalue(), err.getvalue()

    def save(self, t, sub, name, shifts, **kw):
        d = os.path.join(t, sub)
        os.makedirs(d, exist_ok=True)
        g.save_shifts(os.path.join(d, name), shifts, **kw)

    def test_three_nested_files_are_checked_and_their_names_are_masked(self):
        with tempfile.TemporaryDirectory() as t:
            for i, n in enumerate(("48355667", "48355671", "48355672")):
                self.save(t, n + "__2026__07__01", n + "__2026__07__01.xlsx", g.synthetic_shifts(seed=i + 1, n_days=5 + i))
            code, out, err = self.run_dir(t)
        self.assertEqual((code, err), (0, ""), out)
        self.assertIn("===== CHECK: отчёты по сменам (файлов 3)", out)
        self.assertEqual(out.count("отчёт по сменам: смен="), 3)
        self.assertEqual(out.count("тождества файла выполнены"), 3)
        for i in (1, 2, 3):
            self.assertIn("== смены %d: 99999999__9999__99__99" % i, out)
        names = [x for x in out.splitlines() if x.startswith("== смены")]
        self.assertEqual(len(names), 3)
        for line in names:
            self.assertNotIn("4835", line)
            self.assertNotIn("2026", line)

    def test_a_broken_file_is_named_and_the_rest_is_still_checked(self):
        with tempfile.TemporaryDirectory() as t:
            self.save(t, "a", "1.xlsx", [sh(1), sh(2)])
            self.save(t, "b", "2.xlsx", [sh(1), sh(2)], faults=("cash_card_swap",))
            self.save(t, "c", "3.xlsx", [sh(1)])
            code, out, err = self.run_dir(t)
        self.assertEqual(code, 3)
        self.assertEqual(out.count("отчёт по сменам: смен="), 2)
        self.assertIn("файл не разобран: тождество нарушено: сумма смен не равна итоговой строке: наличные", out)

    def test_a_file_of_another_kind_is_refused_with_code_3(self):
        with tempfile.TemporaryDirectory() as t:
            g.save(os.path.join(t, "продажи.xlsx"), small(), layout="T")
            code, out, _ = self.run_dir(t)
        self.assertEqual(code, 3)
        self.assertIn("это не отчёт по сменам", out)

    def test_temporary_excel_files_and_other_extensions_are_ignored(self):
        with tempfile.TemporaryDirectory() as t:
            self.save(t, ".", "1.xlsx", [sh(1)])
            for name in ("~$1.xlsx", "note.txt"):
                with open(os.path.join(t, name), "wb") as fh:
                    fh.write(b"x")
            code, out, err = self.run_dir(t)
        self.assertEqual((code, err), (0, ""), out)
        self.assertIn("(файлов 1)", out)

    def test_a_missing_or_empty_directory_and_a_directory_inside_the_repository_are_refused_with_code_2(self):
        with tempfile.TemporaryDirectory() as t:
            self.assertEqual(self.run_dir(os.path.join(t, "нет"))[0], 2)
            code, _, err = self.run_dir(t)
            self.assertEqual(code, 2)
            self.assertIn("в каталоге нет файлов .xlsx", err)
        root = s.repo_root()
        d = os.path.join(root, "backend", "tools", "storesales")
        code, out, err = self.run_dir(d)
        self.assertEqual((code, out), (2, ""))
        self.assertIn("внутри репозитория", err)


class Mask(unittest.TestCase):
    """В диагностике и в `shape` остаются только стандартные слова 1С: названия, имена и числа замаскированы."""

    def test_standard_words_stay_the_rest_is_masked(self):
        self.assertEqual(s.mask_text("Итого"), "Итого")
        self.assertEqual(s.mask_text("Сумма (без ск.)"), "Сумма (без ск.)")
        self.assertEqual(s.mask_text("Магазин Ромашка ИНН 7701234567"), "Магазин xxxxxxx xxx 9999999999")
        self.assertEqual(s.mask_text("ООО «Ромашка»"), "xxx «xxxxxxx»")
        self.assertEqual(s.mask_text("Acme Ltd"), "xxxx xxx")
        self.assertEqual(s.mask_text("К-12 abc_9"), "x-99 xxx_9")
        self.assertEqual(s.mask_text("№ п/п"), "№ п/п")
        self.assertEqual(s.mask_text("Период: 01.02.2026 - 28.02.2026"), "Период: 99.99.9999 - 99.99.9999")
        self.assertEqual(s.mask_text("  Две   строки\n"), "xxx xxxxxx")
        self.assertEqual(s.mask_text("ИТОГО"), "ИТОГО")
        self.assertEqual(s.mask_text("Склад\u00a0Секретный"), "Склад xxxxxxxxx")
        self.assertEqual(s.mask_text(""), "")

    def test_no_digit_or_letter_of_a_value_survives(self):
        secret = "Иванов Пётр 4601 №77 petrov@example.org +7 (495) 123-45-67 ул. Ленина 5"
        out = s.mask_text(secret)
        self.assertNotRegex(out, r"[0-8]")
        for word in ("Иванов", "Пётр", "petrov", "example", "495", "Ленина", "4601"):
            self.assertNotIn(word, out)
        self.assertEqual(len(out.replace(" ", "")), len(" ".join(secret.split()).replace(" ", "")))

    def test_cell_tokens(self):
        t = s.cell_token
        self.assertIsNone(t(None))
        self.assertIsNone(t("   "))
        self.assertEqual(t(True), "bool")
        self.assertEqual(t(datetime.date(2026, 3, 3)), "дата")
        self.assertEqual(t(datetime.datetime(2026, 3, 3, 10, 0)), "дата")
        self.assertEqual(t(1234.5), "#9999.9")
        self.assertEqual(t(-7), "#-9")
        self.assertEqual(t(Decimal("12.50")), "#99.99")
        self.assertEqual(t("Итого"), "«Итого»")
        self.assertEqual(t("Товар Секретный"), "«xxxxx xxxxxxxxx»")
        self.assertEqual(t("а" * 50), "«" + "x" * 40 + "…»")
        self.assertEqual(t("03.03.2026"), "«99.99.9999»")

    def test_row_kinds_and_column_ranges(self):
        self.assertEqual(s.row_kind([None, "03.03.2026", 1.0]), ("день", 1))
        self.assertEqual(s.row_kind([None, datetime.date(2026, 3, 3)]), ("день", 1))
        self.assertEqual(s.row_kind(["ИТОГО", 5.0]), ("итого", 0))
        self.assertEqual(s.row_kind([None, None, "x"]), ("текст", 2))
        self.assertEqual(s.row_kind([7.0]), ("число", 0))
        self.assertEqual(s.row_kind([None, None]), ("пусто", 0))
        self.assertEqual(s.row_kind([None, None, None, None, "03.03.2026"]), ("пусто", 0))  # дальше четвёртой колонки не смотрим
        self.assertEqual(s.col_ranges([6, 7, 9, 10, 11, 14]), "G-H,J-L,O")
        self.assertEqual(s.col_ranges([]), "")
        self.assertEqual((s.col_letter(0), s.col_letter(25), s.col_letter(26), s.col_letter(701)), ("A", "Z", "AA", "ZZ"))


class Shape(unittest.TestCase):
    def run_cli(self, argv):
        out, err = io.StringIO(), io.StringIO()
        code = s.main(argv, out, err)
        return code, out.getvalue(), err.getvalue()

    def file(self, t, layout="D", name="in.xlsx", configure=None, **kw):
        path = os.path.join(t, name)
        wb = g.build_workbook(small(), layout, "item", warehouse="Склад Секретный", **kw)
        if configure:
            configure(wb.active)
        wb.save(path)
        return path

    def test_shape_prints_masked_rows_and_writes_nothing(self):
        with tempfile.TemporaryDirectory() as t:
            src = self.file(t)
            before = sorted(os.listdir(t))
            code, out, err = self.run_cli(["shape", "--input", src])
            self.assertEqual((code, err), (0, ""))
            self.assertEqual(sorted(os.listdir(t)), before)
            for word in ("Товар", "Секретный", "Арт-", "200.5", "1000", "2026"):
                self.assertNotIn(word, out)
            self.assertIn("B:«Период, день»", out)
            self.assertIn("I:«Продажи»", out)
            self.assertIn("J:«Сумма (без ск.)»", out)
            self.assertIn("B:«Итого»", out)
            self.assertIn("B:«Склад xxxxxxxxx»", out)  # слово «Склад» стандартное, название замаскировано
            self.assertIn("B:«99.99.9999»", out)
            self.assertIn("E:«xxxxx 9»", out)  # название позиции
            body = out.split("первые строки", 1)[1].split("виды строк", 1)[0]
            for line in body.splitlines()[1:]:
                self.assertNotRegex(line[len("   1 L0 "):], r"[0-8]")

    def test_shape_lists_row_kinds_with_counts(self):
        with tempfile.TemporaryDirectory() as t:
            src = self.file(t)
            _, out, _ = self.run_cli(["shape", "--input", src])
            self.assertIn("строк в листе: 15, колонок до 18, уровни группировки: прочитаны\n", out)
            kinds = out.split("виды строк по всему файлу", 1)[1]
            self.assertIn("день@B", kinds)
            self.assertIn("итого@B", kinds)
            self.assertRegex(kinds, r"\s+2  с строки 9  L0  день@B  числа: G-H,J-L,N,P-Q\n")
            self.assertRegex(kinds, r"\s+4  с строки 10  L0  текст@B  числа: G-L,N,P-Q  текст: да\n")

    def test_shape_reads_outline_levels_and_merged_cells(self):
        def configure(ws):
            ws.merge_cells("I5:L5")
            ws.row_dimensions[9].outlineLevel = 1
            ws.row_dimensions[10].outlineLevel = 2
        with tempfile.TemporaryDirectory() as t:
            src = self.file(t, configure=configure)
            _, out, _ = self.run_cli(["shape", "--input", src])
            self.assertIn("уровни группировки: прочитаны", out)
            self.assertIn("объединённые ячейки в первых 40 строках: I5:L5", out)
            lines = {int(l.split()[0]): l for l in out.splitlines() if l[:5].strip().isdigit() and " L" in l[:12]}
            self.assertIn(" L1 ", lines[9][:12])
            self.assertIn(" L2 ", lines[10][:12])
            self.assertIn(" L0 ", lines[11][:12])
            self.assertRegex(out, r"L1  день@B")

    def test_the_third_base_layout_has_levels_and_merged_header_cells(self):
        with tempfile.TemporaryDirectory() as t:
            src = self.file(t, layout="T")
            _, out, _ = self.run_cli(["shape", "--input", src])
        self.assertIn("объединённые ячейки в первых 40 строках: C1:C3 D1:D3 E1:E3 F1:F3 G1:G3 H1:H3", out)
        lines = {int(l.split()[0]): l for l in out.splitlines() if l[:5].strip().isdigit() and " L" in l[:12]}
        self.assertIn(" L0 ", lines[4][:12])   # склад
        self.assertIn(" L1 ", lines[5][:12])   # день
        self.assertIn(" L2 ", lines[6][:12])   # позиция
        self.assertIn(" L2 ", lines[7][:12])
        self.assertIn(" L1 ", lines[8][:12])   # следующий день
        self.assertIn(" L2 ", lines[9][:12])
        self.assertIn("A:«Склад xxxxxxxxx»", lines[4])
        self.assertIn("A:«99.99.9999»", lines[5])
        self.assertNotIn("B:", lines[5])       # у строки дня единицы измерения нет
        self.assertIn("B:«шт»", lines[6])
        self.assertIn("A:«xxxxx 9»", lines[6])
        self.assertIn("D:«Выручка, ₽»", out)
        self.assertIn("G:«Себестоимость, ₽»", out)

    def test_returns_report_header_of_the_third_base(self):
        with tempfile.TemporaryDirectory() as t:
            path = os.path.join(t, "r.xlsx")
            g.save(path, small(), layout="T", returns=True)
            _, out, _ = self.run_cli(["shape", "--input", path])
        self.assertIn("D:«Сумма, ₽»", out)
        self.assertIn("H:«-»", out)

    def test_merged_cells_are_listed_up_to_the_row_limit_inclusive(self):
        def configure(ws):
            ws.merge_cells("I5:L5")
            ws.merge_cells("A9:B9")
        with tempfile.TemporaryDirectory() as t:
            src = self.file(t, configure=configure)
            _, out, _ = self.run_cli(["shape", "--input", src, "--rows", "5"])
            self.assertIn("объединённые ячейки в первых 5 строках: I5:L5\n", out)
            _, out, _ = self.run_cli(["shape", "--input", src, "--rows", "4"])
            self.assertNotIn("объединённые ячейки", out)
            _, out, _ = self.run_cli(["shape", "--input", src, "--rows", "9"])
            self.assertIn("I5:L5 A9:B9\n", out)  # по строке, не в порядке файла

    def test_row_kinds_are_sorted_by_count_and_capped_at_twenty_five(self):
        out = io.StringIO()
        rows = [[None] * k + [1.0] for k in range(30)] + [[None] * 3 + [2.0]] * 5
        s.shape(rows, None, 1, out)
        lines = out.getvalue().split("виды строк по всему файлу", 1)[1].splitlines()[1:]
        self.assertEqual(len(lines), 25)
        self.assertRegex(lines[0], r"^\s+6  с строки 4  L0  ")  # самая частая вид строк первой: 1 строка и 5 повторов
        counts = [int(l.split()[0]) for l in lines]
        self.assertEqual(counts, sorted(counts, reverse=True))

    def test_a_gap_between_rows_does_not_shift_the_outline_levels(self):
        import openpyxl
        wb = openpyxl.Workbook()
        ws = wb.active
        ws["A1"], ws["A3"], ws["A4"] = "Склад", "Итого", 1.0  # вторая строка пуста: в файле её нет
        ws.row_dimensions[4].outlineLevel = 2
        with tempfile.TemporaryDirectory() as t:
            src = os.path.join(t, "gap.xlsx")
            wb.save(src)
            self.assertEqual(s.sheet_outline(src), ({4: 2}, []))
            _, out, _ = self.run_cli(["shape", "--input", src])
            self.assertIn("   4 L2 A:#9", out)
            self.assertIn("   2 L0 (пусто)", out)
            self.assertNotIn("пусто@A  числа: нет\n", out)  # пустая строка в виды строк не входит

    def test_a_sheet_over_the_size_limit_is_not_read_for_levels(self):
        with tempfile.TemporaryDirectory() as t:
            src = self.file(t)
            self.assertIsNotNone(s.sheet_outline(src))
            old = s.XML_MAX
            s.XML_MAX = 10
            try:
                self.assertIsNone(s.sheet_outline(src))
                _, out, _ = self.run_cli(["shape", "--input", src])
            finally:
                s.XML_MAX = old
            self.assertIn("уровни группировки: не прочитаны", out)
            self.assertIn("B:«Итого»", out)  # форма всё равно напечатана

    def test_shape_rows_option_limits_the_listing(self):
        with tempfile.TemporaryDirectory() as t:
            src = self.file(t)
            _, out, _ = self.run_cli(["shape", "--input", src, "--rows", "3"])
            body = out.split("первые строки", 1)[1].split("виды строк", 1)[0]
            self.assertEqual(len([l for l in body.splitlines() if " L0 " in l]), 3)
            for bad in ("0", "201", "-1"):
                self.assertEqual(self.run_cli(["shape", "--input", src, "--rows", bad])[0], 2, bad)
            self.assertEqual(self.run_cli(["shape", "--input", src, "--rows", "200"])[0], 0)
            self.assertEqual(self.run_cli(["shape", "--input", src, "--rows", "1"])[0], 0)

    def test_shape_works_on_a_file_that_check_refuses(self):
        with tempfile.TemporaryDirectory() as t:
            src = self.file(t, "R", faults=("total",))
            self.assertEqual(self.run_cli(["check", "--input", src])[0], 3)
            code, out, _ = self.run_cli(["shape", "--input", src])
            self.assertEqual(code, 0)
            self.assertIn("A:«Склад, день, номенклатура»", out)

    def test_shape_usage_errors_and_repository_paths(self):
        with tempfile.TemporaryDirectory() as t:
            self.assertEqual(self.run_cli(["shape", "--input", os.path.join(t, "no.xlsx")])[0], 2)
            txt = os.path.join(t, "a.txt")
            open(txt, "w").close()
            self.assertEqual(self.run_cli(["shape", "--input", txt])[0], 2)
            self.assertEqual(self.run_cli(["shape"])[0], 2)
        root = s.repo_root()
        inside_in = os.path.join(root, "backend", "tools", "storesales", "zz_shape.xlsx")
        g.save(inside_in, small())
        try:
            code, _, err = self.run_cli(["shape", "--input", inside_in])
        finally:
            os.remove(inside_in)
        self.assertEqual(code, 2)
        self.assertIn("внутри репозитория", err)

    def test_missing_openpyxl_gives_code_2_for_shape(self):
        with tempfile.TemporaryDirectory() as t:
            src = self.file(t)
            original = s.read_rows

            def no_openpyxl(_path):
                raise ImportError("openpyxl")
            s.read_rows = no_openpyxl
            try:
                code, out, err = self.run_cli(["shape", "--input", src])
            finally:
                s.read_rows = original
            self.assertEqual((code, out), (2, ""))
            self.assertIn("нужен openpyxl", err)

    def test_broken_zip_or_entities_leave_levels_unread_but_the_shape_is_printed(self):
        with tempfile.TemporaryDirectory() as t:
            bad = os.path.join(t, "bad.xlsx")
            with open(bad, "wb") as fh:
                fh.write(b"not a zip")
            self.assertIsNone(s.sheet_outline(bad))
            src = self.file(t)
            self.assertEqual(s.sheet_outline(src)[0], {})
            import zipfile
            ent = os.path.join(t, "ent.xlsx")
            with zipfile.ZipFile(src) as zin, zipfile.ZipFile(ent, "w") as zout:
                for item in zin.infolist():
                    data = zin.read(item.filename)
                    if item.filename.startswith("xl/worksheets/sheet"):
                        data = data.replace(b"<worksheet", b'<!DOCTYPE x [<!ENTITY a "b">]><worksheet', 1)
                    zout.writestr(item, data)
            self.assertIsNone(s.sheet_outline(ent))

    def test_check_output_lists_columns_and_a_failure_names_what_is_missing(self):
        with tempfile.TemporaryDirectory() as t:
            src = self.file(t)
            code, out, err = self.run_cli(["check", "--input", src])
            self.assertEqual((code, err), (0, ""))
            self.assertIn("колонки: количество=G, сумма=L, сумма без скидки=J, скидка=K, себестоимость=N, наценка=P (рубли), цена=I; "
                          "дни в колонке B, строк шапки 6", out)
            wb = g.build_workbook(small(), "D")
            wb.active["N6"] = "Затраты"
            bad = os.path.join(t, "bad.xlsx")
            wb.save(bad)
            code, out, err = self.run_cli(["check", "--input", bad])
            self.assertEqual((code, out), (3, ""))
            self.assertIn("в шапке нет колонок: себестоимость", err)
            self.assertNotIn("Затраты", err)


class Fixtures(unittest.TestCase):
    """Образцы нормализованного файла в Go-тестах (`backend/internal/storesales/testdata`) не расходятся с тем, что пишет разборщик."""

    BASE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "internal", "storesales", "testdata")

    def text(self, layout, gran):
        meta, lines = s.build(rows_of(g.fixture_days(), layout, gran))
        return "".join(json.dumps(x, ensure_ascii=False, sort_keys=True) + "\n" for x in [meta] + lines)

    def test_item_sample(self):
        with open(os.path.join(self.BASE, "sample_item_A.jsonl"), encoding="utf-8") as f:
            self.assertEqual(f.read(), self.text("A", "item"))

    def test_day_sample(self):
        with open(os.path.join(self.BASE, "sample_day_B.jsonl"), encoding="utf-8") as f:
            self.assertEqual(f.read(), self.text("B", "day"))


class Command(unittest.TestCase):
    def run_cli(self, argv):
        out, err = io.StringIO(), io.StringIO()
        code = s.main(argv, out, err)
        return code, out.getvalue(), err.getvalue()

    def test_parse_writes_private_file_without_names(self):
        with tempfile.TemporaryDirectory() as t:
            src, dst = os.path.join(t, "in.xlsx"), os.path.join(t, "out", "sales.jsonl")
            g.save(src, small(), layout="A", warehouse="Склад Секретный")
            code, out, err = self.run_cli(["parse", "--input", src, "--out", dst])
            self.assertEqual((code, err), (0, ""))
            self.assertEqual(stat.S_IMODE(os.stat(dst).st_mode), 0o600)
            text = open(dst, encoding="utf-8").read()
            self.assertNotIn("Товар", text)
            self.assertNotIn("Секретный", text + out)
            first = json.loads(text.splitlines()[0])
            self.assertEqual(first["type"], "meta")
            self.assertEqual(len(text.splitlines()), 1 + 5)
            self.assertIn("раскладка=A", out)
            self.assertIn("строк=5", out)

    def test_broken_file_gives_code_3_and_no_output(self):
        with tempfile.TemporaryDirectory() as t:
            src, dst = os.path.join(t, "in.xlsx"), os.path.join(t, "sales.jsonl")
            g.save(src, small(), layout="B", faults=("total",))
            code, out, err = self.run_cli(["parse", "--input", src, "--out", dst])
            self.assertEqual(code, 3)
            self.assertFalse(os.path.exists(dst))
            self.assertIn("тождество", err)
            self.assertNotIn("Товар", err + out)

    def test_usage_errors_give_code_2(self):
        with tempfile.TemporaryDirectory() as t:
            self.assertEqual(self.run_cli(["parse", "--input", os.path.join(t, "no.xlsx"), "--out", os.path.join(t, "o")])[0], 2)
            txt = os.path.join(t, "a.txt")
            open(txt, "w").close()
            self.assertEqual(self.run_cli(["parse", "--input", txt, "--out", os.path.join(t, "o")])[0], 2)
            self.assertEqual(self.run_cli(["parse", "--input", txt])[0], 2)

    def test_paths_inside_the_repository_are_refused(self):
        root = s.repo_root()
        self.assertIsNotNone(root)
        with tempfile.TemporaryDirectory() as t:
            src = os.path.join(t, "in.xlsx")
            g.save(src, small())
            inside_out = os.path.join(root, "backend", "tools", "storesales", "zz_must_not_exist.jsonl")
            code, _, err = self.run_cli(["parse", "--input", src, "--out", inside_out])
            self.assertEqual(code, 2)
            self.assertFalse(os.path.exists(inside_out))
            self.assertIn("внутри репозитория", err)

    def test_uppercase_extension_is_accepted(self):
        with tempfile.TemporaryDirectory() as t:
            src, dst = os.path.join(t, "IN.XLSX"), os.path.join(t, "sales.jsonl")
            g.save(src, small())
            self.assertEqual(self.run_cli(["parse", "--input", src, "--out", dst])[0], 0)

    def test_output_directory_is_private(self):
        with tempfile.TemporaryDirectory() as t:
            src, dst = os.path.join(t, "in.xlsx"), os.path.join(t, "newdir", "sales.jsonl")
            g.save(src, small())
            self.run_cli(["parse", "--input", src, "--out", dst])
            self.assertEqual(stat.S_IMODE(os.stat(os.path.dirname(dst)).st_mode), 0o700)

    def test_check_prints_only_counters_and_writes_nothing(self):
        with tempfile.TemporaryDirectory() as t:
            src = os.path.join(t, "in.xlsx")
            g.save(src, small(), layout="A", warehouse="Склад Секретный")
            before = sorted(os.listdir(t))
            code, out, err = self.run_cli(["check", "--input", src])
            self.assertEqual((code, err), (0, ""))
            self.assertEqual(sorted(os.listdir(t)), before)
            self.assertIn("раскладка=A детализация=item дней=2 строк=5 период=2026-03-03…2026-03-04", out)
            self.assertIn("строк с себестоимостью=4 без себестоимости=1 возвратных=1 пустых дней внутри периода=0, самая длинная серия=0, серий от 3 дней=0", out)
            self.assertIn("тождества файла выполнены, файлов не записано", out)
            for secret in ("Товар", "Секретный", "200.5", "1000"):
                self.assertNotIn(secret, out + err)

    def test_check_counts_gaps_inside_the_period(self):
        days = [g.Day(datetime.date(2026, 3, d), [g.item("Товар 1", 1, "100.00", "40.00")]) for d in (1, 2, 6, 9)]
        meta, lines = s.build(rows_of(days))
        c = s.summarize(meta, lines)
        self.assertEqual((c["empty_days"], c["longest_gap"], c["gap_series"]), (5, 3, 1))
        self.assertEqual((c["with_cost"], c["without_cost"], c["returns"]), (4, 0, 0))
        # серия из двух дней серией не считается, из четырёх считается один раз
        two = [g.Day(datetime.date(2026, 3, d), [g.item("Товар 1", 1, "100.00", "40.00")]) for d in (1, 4)]
        c = s.summarize(*s.build(rows_of(two)))
        self.assertEqual((c["empty_days"], c["longest_gap"], c["gap_series"]), (2, 2, 0))
        four = [g.Day(datetime.date(2026, 3, d), [g.item("Товар 1", 1, "100.00", "40.00")]) for d in (1, 6)]
        c = s.summarize(*s.build(rows_of(four)))
        self.assertEqual((c["empty_days"], c["longest_gap"], c["gap_series"]), (4, 4, 1))
        self.assertEqual(s.GAP_DAYS, 3)

    def test_check_counts_returns_by_revenue_or_quantity(self):
        meta = {"first_day": "2026-03-01", "last_day": "2026-03-01"}
        lines = [{"day": "2026-03-01", "qty_milli": -1000, "revenue_kopecks": 100, "cost_kopecks": 5},
                 {"day": "2026-03-01", "qty_milli": 1000, "revenue_kopecks": -100, "cost_kopecks": None},
                 {"day": "2026-03-01", "qty_milli": 1000, "revenue_kopecks": 0, "cost_kopecks": 0}]
        c = s.summarize(meta, lines)
        self.assertEqual((c["returns"], c["with_cost"], c["without_cost"]), (2, 2, 1))

    def test_check_broken_file_gives_code_3_and_names_no_values(self):
        with tempfile.TemporaryDirectory() as t:
            src = os.path.join(t, "in.xlsx")
            g.save(src, small(), layout="B", faults=("total",))
            code, out, err = self.run_cli(["check", "--input", src])
            self.assertEqual((code, out), (3, ""))
            self.assertIn("файл не разобран", err)
            self.assertIn("тождество", err)
            self.assertNotIn("Товар", err)

    def test_check_usage_errors_and_repository_paths_give_code_2(self):
        with tempfile.TemporaryDirectory() as t:
            self.assertEqual(self.run_cli(["check", "--input", os.path.join(t, "no.xlsx")])[0], 2)
            txt = os.path.join(t, "a.txt")
            open(txt, "w").close()
            self.assertEqual(self.run_cli(["check", "--input", txt])[0], 2)
            self.assertEqual(self.run_cli(["check"])[0], 2)
            src = os.path.join(t, "in.xlsx")
            g.save(src, small())
            self.assertEqual(self.run_cli(["check", "--input", src, "--out", os.path.join(t, "x")])[0], 2)
        root = s.repo_root()
        inside_in = os.path.join(root, "backend", "tools", "storesales", "zz_in.xlsx")
        g.save(inside_in, small())
        try:
            code, _, err = self.run_cli(["check", "--input", inside_in])
        finally:
            os.remove(inside_in)
        self.assertEqual(code, 2)
        self.assertIn("внутри репозитория", err)

    def test_missing_openpyxl_gives_code_2_with_a_hint(self):
        with tempfile.TemporaryDirectory() as t:
            src = os.path.join(t, "in.xlsx")
            g.save(src, small())
            original = s.read_rows

            def no_openpyxl(_path):
                raise ImportError("openpyxl")
            s.read_rows = no_openpyxl
            try:
                for argv in (["check", "--input", src], ["parse", "--input", src, "--out", os.path.join(t, "o.jsonl")]):
                    code, out, err = self.run_cli(argv)
                    self.assertEqual((code, out), (2, ""))
                    self.assertIn("нужен openpyxl", err)
            finally:
                s.read_rows = original

    def test_prefix_of_the_repository_path_is_not_inside(self):
        root = s.repo_root()
        self.assertFalse(s.inside(root + "-other/file", root))
        self.assertTrue(s.inside(os.path.join(root, "x", "y"), root))

    def test_inside_helper(self):
        self.assertTrue(s.inside("/a/b/c", "/a/b"))
        self.assertTrue(s.inside("/a/b", "/a/b"))
        self.assertFalse(s.inside("/a/bc", "/a/b"))


class ShiftFileOutput(unittest.TestCase):
    """parse-shifts: нормализованный файл смен одной кассы (shifts.jsonl); ожидаемое считается из исходных смен генератора, минуя разборщик."""

    KEY = __import__("hashlib").sha256(u"касса 1".encode("utf-8")).hexdigest()

    def build(self, shifts, **kw):
        return s.build_shift_file(shift_rows(shifts, **kw))

    def test_lines_and_meta_equal_the_source_shifts(self):
        shifts = g.synthetic_shifts(n_days=6, double_every=3, night_every=5)
        meta, lines = self.build(shifts)
        want = sorted(shifts, key=lambda x: (x.opened, x.closed))
        self.assertEqual([x["cash_kopecks"] for x in lines], [kop(x.cash) for x in want])
        self.assertEqual([x["card_kopecks"] for x in lines], [kop(x.card) for x in want])
        self.assertEqual([x["total_kopecks"] for x in lines], [kop(x.cash + x.card) for x in want])
        self.assertEqual([x["opened"] for x in lines], [x.opened.strftime("%Y-%m-%dT%H:%M:%S") for x in want])
        self.assertEqual([x["closed"] for x in lines], [x.closed.strftime("%Y-%m-%dT%H:%M:%S") for x in want])
        self.assertEqual([x["receipts"] for x in lines], [max(1, int((x.cash + x.card) / 450)) for x in want])
        self.assertEqual((meta["shifts"], meta["days"], meta["first_day"], meta["last_day"]), (len(shifts), 6, "2026-07-01", "2026-07-06"))
        self.assertEqual(meta["cash_kopecks"], sum(kop(x.cash) for x in shifts))
        self.assertEqual(meta["card_kopecks"], sum(kop(x.card) for x in shifts))
        self.assertEqual(meta["total_kopecks"], meta["cash_kopecks"] + meta["card_kopecks"])
        self.assertEqual(meta["receipts"], sum(x["receipts"] for x in lines))
        self.assertTrue(meta["totals_verified"])
        self.assertEqual((meta["type"], meta["version"], meta["kind"]), ("meta", 1, "shifts"))

    def test_the_register_key_is_a_hash_and_the_name_is_nowhere_in_the_file(self):
        meta, lines = self.build([sh(1), sh(2)])
        self.assertEqual(meta["register_key"], self.KEY)
        text = json.dumps([meta] + lines, ensure_ascii=False).casefold()
        self.assertNotIn(u"касса", text)

    def test_the_day_of_a_midnight_shift_is_the_day_of_its_opening(self):
        meta, lines = self.build([sh(1, 23, 3, next_day=True), sh(3, 10, 20)])
        self.assertEqual((meta["first_day"], meta["last_day"], meta["days"]), ("2026-07-01", "2026-07-03", 2))
        self.assertEqual(lines[0]["opened"][:10], "2026-07-01")
        self.assertEqual(lines[0]["closed"][:10], "2026-07-02")

    def test_several_registers_in_one_file_are_refused(self):
        with self.assertRaises(s.FileError) as cm:
            self.build([sh(1, register="Касса 1"), sh(2, register="Касса 2")])
        self.assertIn("2 касс", str(cm.exception))

    def test_the_order_of_rows_in_the_report_does_not_change_the_file(self):
        shifts = [sh(1), sh(2), sh(3)]
        self.assertEqual(self.build(shifts), self.build(list(reversed(shifts))))

    def test_a_report_without_the_receipts_column_gives_zero_receipts(self):
        rows = [r[:4] + r[5:] for r in shift_rows([sh(1), sh(2)])]
        meta, lines = s.build_shift_file(rows)
        self.assertEqual([x["receipts"] for x in lines], [0, 0])
        self.assertEqual(meta["receipts"], 0)

    def test_a_fractional_or_negative_receipt_count_is_refused(self):
        for bad in (2.5, -1, -3):
            rows = shift_rows([sh(1), sh(2)])
            rows[2][4] = bad
            with self.assertRaises(s.FileError, msg=str(bad)):
                s.build_shift_file(rows)

    def test_the_average_check_column_is_not_taken_for_the_receipts_column(self):
        meta, lines = self.build([sh(1, cash="900.00", card="0.00")])
        self.assertEqual(lines[0]["receipts"], 2)  # 900 / 450 = 2 чека, а средний чек 450 в файл не попал

    def test_two_columns_with_receipts_in_total_give_zero_receipts_not_a_guess(self):
        rows = shift_rows([sh(1), sh(2)])
        rows[1][3] = "Кол-во чеков всего"
        meta, lines = s.build_shift_file(rows)
        self.assertEqual([x["receipts"] for x in lines], [0, 0])

    def test_a_shift_without_a_register_name_is_refused(self):
        with self.assertRaises(s.FileError) as cm:
            self.build([sh(1, register=""), sh(2, register="")])
        self.assertIn("нет названия кассы", str(cm.exception))

    def test_an_unclosed_shift_keeps_an_empty_closing_moment(self):
        meta, lines = self.build(g.synthetic_shifts(n_days=3, unclosed_day=2))
        self.assertEqual([x["closed"] is None for x in lines], [False, True, False])

    def test_a_sales_report_is_not_a_shift_file(self):
        self.assertIsNone(s.build_shift_file(rows_of(small())))

    def cli(self, args):
        out, err = io.StringIO(), io.StringIO()
        return s.main(args, out, err), out.getvalue(), err.getvalue()

    def test_command_writes_a_private_file_and_prints_only_counters(self):
        with tempfile.TemporaryDirectory() as t:
            src, dst = os.path.join(t, "смены.xlsx"), os.path.join(t, "out", "shifts.jsonl")
            g.save_shifts(src, [sh(1), sh(2), sh(3)])
            code, out, err = self.cli(["parse-shifts", "--input", src, "--out", dst])
            self.assertEqual(code, 0, err)
            self.assertEqual(stat.S_IMODE(os.stat(dst).st_mode), 0o600)
            self.assertIn("смен=3, дней=3, период=2026-07-01…2026-07-03", out)
            self.assertIn("суммы итоговой строки сверены", out)
            self.assertNotIn(u"Касса", out + open(dst, encoding="utf-8").read())
            rows = [json.loads(x) for x in open(dst, encoding="utf-8")]
            self.assertEqual((rows[0]["type"], len(rows)), ("meta", 4))

    def test_command_with_formula_totals_marks_them_unverified_but_writes_the_file(self):
        with tempfile.TemporaryDirectory() as t:
            src, dst = os.path.join(t, "a.xlsx"), os.path.join(t, "shifts.jsonl")
            g.save_shifts(src, [sh(1), sh(2)], formula_totals=True, cached_totals=0)
            code, out, err = self.cli(["parse-shifts", "--input", src, "--out", dst])
            self.assertEqual(code, 0, err)
            self.assertIn("НЕ СВЕРЕНЫ", out)
            self.assertFalse(json.loads(open(dst, encoding="utf-8").readline())["totals_verified"])

    def test_command_refuses_a_broken_identity_without_writing(self):
        with tempfile.TemporaryDirectory() as t:
            src, dst = os.path.join(t, "a.xlsx"), os.path.join(t, "shifts.jsonl")
            g.save_shifts(src, [sh(1), sh(2)], faults=("row",))
            code, _out, err = self.cli(["parse-shifts", "--input", src, "--out", dst])
            self.assertEqual(code, 3)
            self.assertFalse(os.path.exists(dst))

    def test_command_refuses_a_sales_report_and_a_path_inside_the_repository(self):
        with tempfile.TemporaryDirectory() as t:
            src = os.path.join(t, "a.xlsx")
            g.build_workbook(small(), "A", "item").save(src)
            code, _o, err = self.cli(["parse-shifts", "--input", src, "--out", os.path.join(t, "x.jsonl")])
            self.assertEqual(code, 3)
            self.assertIn("не отчёт по сменам", err)
            g.save_shifts(src, [sh(1)])
            code, _o, err = self.cli(["parse-shifts", "--input", src, "--out", os.path.join(s.repo_root(), "x.jsonl")])
            self.assertEqual(code, 2)
            self.assertIn("внутри репозитория", err)


if __name__ == "__main__":
    unittest.main()
