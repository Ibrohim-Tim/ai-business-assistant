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
                self.assertEqual(meta["layout"], layout)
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
        r = rows_of(small())
        r[5][0] = "Другой отчёт"
        with self.assertRaises(s.FileError):
            s.build(r)
        with self.assertRaises(s.FileError):
            s.build([["Склад"], ["Месяц"], ["Номенклатура"]])
        with self.assertRaises(s.FileError):
            s.build([])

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
        r[5][4] = "Количество"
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

    def test_layout_b_detection_needs_all_three_header_rows(self):
        for k in range(3):
            b = rows_of(small(), "B")
            b[k][0] = "Другое"
            with self.assertRaises(s.FileError, msg=k):
                s.build(b)

    def test_mixed_case_of_the_cost_percent(self):
        days = [g.Day(datetime.date(2026, 3, 3), [g.item("Товар 1", 1, "100.00", "0.00")])]
        r = rows_of(days, "B")
        r[5][7] = 12345.0  # процент при нулевой себестоимости не проверяется
        s.build(r)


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


if __name__ == "__main__":
    unittest.main()
