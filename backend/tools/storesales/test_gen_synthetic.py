# -*- coding: utf-8 -*-
import datetime
import os
import tempfile
import unittest
from decimal import Decimal

import openpyxl

import gen_synthetic as g


def dec(x):
    return Decimal(str(x))


def small():
    return [
        g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 5, "1000.00", "400.00"), g.item("Товар 2", 2, "300.00", None)]),
        g.Day(datetime.date(2026, 3, 4), [g.item("Товар 1", 1, "200.50", "80.20", discount="10.00"), g.item("Товар 3", 3, "90.00", "100.00")]),
    ]


def rows(wb):
    return [list(r) for r in wb.active.iter_rows(values_only=True)]


class Shape(unittest.TestCase):
    def test_layout_a_header_and_totals(self):
        r = rows(g.build_workbook(small(), "A"))
        self.assertEqual(r[5][:3], ["Период, день", "Количество", "Продажи"])
        self.assertEqual(r[6][2:6], ["Цена", "Сумма (без ск.)", "Скидка", "Сумма"])
        self.assertEqual(r[7][0], "Итого")
        self.assertEqual(r[8][0], "Склад 1")
        self.assertEqual(r[9][0], "03.03.2026")
        self.assertIsNone(r[9][2])  # у строки дня цены нет
        self.assertEqual(r[10][0], "Товар 1")
        self.assertEqual(r[10][2], 200.0)  # цена позиции = сумма / количество

    def test_layout_b_header_and_unit_column(self):
        r = rows(g.build_workbook(small(), "B"))
        self.assertEqual(r[0][0], "Склад")
        self.assertEqual(r[1][0], "День")
        self.assertEqual(r[2][:2], ["Номенклатура", "Ед."])
        self.assertEqual(r[3][0], "Склад 1")
        self.assertEqual(r[4][0], "03.03.2026")
        self.assertIsNone(r[4][1])
        self.assertEqual(r[5][:2], ["Товар 1", "шт"])

    def test_layout_d_has_the_structure_of_the_real_reports(self):
        r = rows(g.build_workbook(small(), "D"))
        self.assertEqual(r[3][:3], ["№ п/п", "Период, день", "Итого"])
        self.assertEqual([r[4][i] for i in (5, 6, 7, 8, 12, 14)], ["Остаток", "Количество", "Количество (ед. отч.)", "Продажи", "Себестоимость", "Наценка"])
        self.assertEqual(r[5][8:], ["Цена", "Сумма (без ск.)", "Скидка", "Сумма", "Цена", "Сумма", "Цена", "Сумма", "Процент", "Процент (ск.)"])
        self.assertEqual((r[6][1], r[7][1], r[8][1]), ("Итого", "Склад 1", "03.03.2026"))
        self.assertEqual((r[9][1], r[9][4]), ("Арт-001", "Товар 1"))  # во второй колонке артикул, в пятой название
        self.assertIsNone(r[8][4])
        self.assertIsNone(r[8][8])  # у строки дня цены нет
        self.assertEqual(r[9][8], 200.0)
        self.assertEqual(len(r[9]), 18)

    def test_layout_r_has_one_header_row_and_percent_markup(self):
        r = rows(g.build_workbook(small(), "R"))
        self.assertEqual(r[2], ["Склад, день, номенклатура", "Ед. изм.", "Количество", "Выручка", "Без скидки", "Скидка", "Себестоимость", "Наценка"])
        self.assertEqual((r[3][0], r[4][0], r[5][:2]), ("Склад 1", "03.03.2026", ["Товар 1", "шт"]))
        self.assertIsNone(r[4][1])
        self.assertEqual(r[5][7], 150.0)  # (1000 - 400) / 400 * 100 = 150: процент к себестоимости

    def test_day_granularity_has_no_item_rows(self):
        for layout in g.LAYOUTS:
            cells = [c for x in rows(g.build_workbook(small(), layout, "day")) for c in x]
            self.assertNotIn("Товар 1", cells)
            self.assertIn("03.03.2026", cells)

    def test_excel_dates_and_text_dates(self):
        r = rows(g.build_workbook(small(), "A", date_as_excel=True))
        self.assertEqual(r[9][0], datetime.datetime(2026, 3, 3))
        r = rows(g.build_workbook(small(), "A"))
        self.assertEqual(r[9][0], "03.03.2026")

    def test_empty_cost_is_an_empty_cell(self):
        a = rows(g.build_workbook(small(), "A"))
        self.assertIsNone(a[11][6])
        self.assertIsNone(a[11][7])
        b = rows(g.build_workbook(small(), "B"))
        self.assertIsNone(b[6][6])
        self.assertIsNone(b[6][7])

    def test_unknown_layout_or_fault_is_rejected(self):
        with self.assertRaises(ValueError):
            g.build_workbook(small(), "V")
        with self.assertRaises(ValueError):
            g.build_workbook(small(), "A", faults=("nope",))


class Identities(unittest.TestCase):
    """Независимая проверка тождеств по тому, что записано в ячейках (без вызова функций генератора)."""

    # раскладка: (первая строка данных, строка итога, колонка подписи, количество, сумма без скидки, скидка, выручка, себестоимость, наценка, вид наценки)
    SPEC = {"A": (9, 7, 0, 1, 3, 4, 5, 6, 7, "amount"), "B": (4, 3, 0, 2, 3, 4, 5, 6, 7, "percent"),
            "D": (8, 6, 1, 6, 9, 10, 11, 13, 15, "amount"), "R": (4, 3, 0, 2, 4, 5, 3, 6, 7, "percent")}

    def check(self, layout):
        r = rows(g.build_workbook(g.synthetic_days(seed=3, n_days=6), layout))
        start, total_row, lab_i, qty_i, gross_i, disc_i, rev_i, cost_i, mk_i, mk_kind = self.SPEC[layout]
        total = r[total_row]
        days, cur = [], None
        for row in r[start:]:
            lab = row[lab_i]
            if isinstance(lab, str) and lab[2:3] == "." and lab[5:6] == ".":
                cur = [row, []]
                days.append(cur)
            else:
                cur[1].append(row)
        self.assertEqual(len(days), 6)
        sum_days = Decimal(0)
        for day, its in days:
            for col in (qty_i, rev_i, cost_i):
                self.assertEqual(sum((dec(x[col] or 0) for x in its), Decimal(0)).quantize(Decimal("0.001")),
                                 dec(day[col] or 0).quantize(Decimal("0.001")))
            for x in its:
                self.assertEqual(dec(x[gross_i]).quantize(Decimal("0.01")), (dec(x[rev_i]) + dec(x[disc_i])).quantize(Decimal("0.01")))
                if mk_kind == "amount" and x[cost_i] is not None:
                    self.assertEqual(round(dec(x[mk_i]), 2), round(dec(x[rev_i]) - dec(x[cost_i]), 2))
                if mk_kind == "percent" and x[cost_i] not in (None, 0):
                    c = dec(x[cost_i])
                    self.assertLessEqual(abs(dec(x[mk_i]) - (dec(x[rev_i]) - c) / c * 100), Decimal("0.006"))
            sum_days += dec(day[rev_i])
        self.assertEqual(round(sum_days, 2), round(dec(total[rev_i]), 2))
        total_cost = sum((dec(day[cost_i] or 0) for day, _ in days), Decimal(0))
        self.assertEqual(round(dec(total[cost_i]), 2), round(total_cost, 2))
        if mk_kind == "amount":
            self.assertEqual(round(dec(total[mk_i]), 2), round(sum_days - total_cost, 2))
        else:
            self.assertLessEqual(abs(dec(total[mk_i]) - (sum_days - total_cost) / total_cost * 100), Decimal("0.006"))

    def test_layout_a(self):
        self.check("A")

    def test_layout_b(self):
        self.check("B")

    def test_layout_d(self):
        self.check("D")

    def test_layout_r(self):
        self.check("R")

    def test_faults_break_exactly_what_they_say(self):
        for layout in g.LAYOUTS:
            base = rows(g.build_workbook(small(), layout))
            for f in g.FAULTS:
                broken = rows(g.build_workbook(small(), layout, faults=(f,)))
                self.assertNotEqual(base, broken, (layout, f))
                self.assertEqual(sum(1 for a, b in zip(base, broken) for x, y in zip(a, b) if x != y), 2 if (f == "total" and layout in ("A", "D", "T")) else 1, (layout, f))


class Synthetic(unittest.TestCase):
    def test_deterministic(self):
        self.assertEqual(g.synthetic_days(seed=7), g.synthetic_days(seed=7))
        self.assertNotEqual(g.synthetic_days(seed=7), g.synthetic_days(seed=8))

    def test_contains_every_kind_of_line(self):
        items = [i for d in g.synthetic_days(seed=2, n_days=60, n_items=12) for i in d.items]
        self.assertTrue(any(i.cost is None for i in items))
        self.assertTrue(any(i.cost and i.revenue > 0 and i.revenue < i.cost <= 5 * i.revenue for i in items))  # «выше цены»
        self.assertTrue(any(i.cost and i.revenue > 0 and i.cost > 5 * i.revenue for i in items))
        self.assertTrue(any(i.qty < 0 for i in items))
        self.assertTrue(any(i.discount > 0 for i in items))

    def test_skip_every_leaves_gaps(self):
        days = g.synthetic_days(n_days=10, skip_every=5)
        self.assertEqual(len(days), 8)
        self.assertEqual([d.date.day for d in days][3:5], [4, 6])

    def test_saved_file_is_a_real_workbook(self):
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, "s.xlsx")
            g.save(p, small(), layout="B")
            self.assertEqual(openpyxl.load_workbook(p).active["A4"].value, "Склад 1")


if __name__ == "__main__":
    unittest.main()
