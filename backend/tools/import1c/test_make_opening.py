# -*- coding: utf-8 -*-
"""Тесты make_opening.py на ВЫДУМАННОЙ ведомости (настоящих значений нет).

Запуск (нужен openpyxl): python3 -m unittest discover -s backend/tools/import1c -p 'test_*.py'

Ожидаемые числа записаны вручную, а не посчитаны кодом инструмента. Главная защита: рубли переводятся в копейки ровно один раз (остаток в 100 раз больше
настоящего ломал сверку остатков клиента, а загрузчик читает файл как есть).
"""
import contextlib
import io
import json
import os
import stat
import sys
import tempfile
import unittest

from openpyxl import Workbook

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_opening as M  # noqa: E402


def fake_osv(path, rows, bare=()):
    """Ведомость как у 1С: шапка и строки «NN, название» (у счетов из bare просто «NN») с сальдо Дт/Кт на начало (колонки 2–3) и на конец (6–7), суммы в РУБЛЯХ."""
    wb = Workbook()
    ws = wb.active
    ws.append(["Оборотно-сальдовая ведомость (выдуманная)"])
    ws.append(["Счёт", "Сальдо на начало периода", None, "Обороты за период", None, "Сальдо на конец периода"])
    for acc, (d0, k0, d1, k1) in rows.items():
        ws.append([acc if acc in bare else "%s, Выдуманный счёт %s" % (acc, acc), d0, k0, 1.0, 1.0, d1, k1])
    ws.append(["Итого", 1, 1, 1, 1, 1, 1])
    wb.save(path)


def run(argv):
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        code = M.main(argv)
    return code, buf.getvalue()


class BalancesTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.osv = os.path.join(self.dir, "osv.xlsx")

    def read(self, rows, bare=()):
        fake_osv(self.osv, rows, bare)
        return M.balances_from_osv(M.read_osv(self.osv))

    def test_roubles_become_kopecks_exactly_once(self):
        got = self.read({"50": (12345.67, None, 1.0, None), "51": (76543.21, None, 2.0, None)})
        self.assertEqual(got, {"50": 1234567, "51": 7654321, "57": 0}, "остаток должен быть в копейках один раз, не в 100 раз больше")

    def test_kopeck_rounding_and_small_sums(self):
        got = self.read({"50": (0.07, None, 0.0, None), "51": (1000000.01, None, 0.0, None), "57": (0.005, None, 0.0, None)})
        self.assertEqual((got["50"], got["51"], got["57"]), (7, 100000001, 1))

    def test_missing_account_row_is_zero(self):
        self.assertEqual(self.read({"51": (1.5, None, 0.0, None)}), {"50": 0, "51": 150, "57": 0})

    def test_debit_minus_credit_and_credit_stop(self):
        self.assertEqual(self.read({"50": (10.0, 3.0, 0.0, None)})["50"], 700)
        with self.assertRaises(ValueError):
            self.read({"50": (None, 10.0, 0.0, None)})

    def test_start_not_end_and_other_accounts_ignored(self):
        got = self.read({"50": (1.0, None, 99.0, None), "51": (2.0, None, 88.0, None), "60": (777.0, None, 5.0, None), "571": (5.0, None, 5.0, None)})
        self.assertEqual(got, {"50": 100, "51": 200, "57": 0})

    def test_half_kopeck_rounds_up_on_the_decimal_value(self):
        # 1,005 руб. это 100,5 коп. и по правилу «половина вверх» даёт 101; через float получилось бы 100,49999…
        self.assertEqual(self.read({"50": (1.005, None, 0.0, None)})["50"], 101)

    def test_row_without_a_name_is_read(self):
        self.assertEqual(self.read({"51": (3.0, None, 0.0, None)}, bare=("51",))["51"], 300)

    def test_boolean_cells_are_not_numbers(self):
        self.assertEqual(self.read({"50": (True, None, 0.0, None), "51": (None, False, 0.0, None)}), {"50": 0, "51": 0, "57": 0})

    def test_integer_cells_and_none(self):
        self.assertEqual(self.read({"50": (5, None, 0.0, None)})["50"], 500)


class FileTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.osv = os.path.join(self.dir, "osv.xlsx")
        fake_osv(self.osv, {"50": (12345.67, None, 1.0, None), "51": (76543.21, None, 2.0, None)})
        self.out = os.path.join(self.dir, "client", "opening.json")

    def test_writes_version_date_balances_and_mode_600(self):
        code, text = run(["--osv", self.osv, "--out", self.out, "--date", "2025-01-01"])
        self.assertEqual(code, 0, text)
        with open(self.out, encoding="utf-8") as fh:
            self.assertEqual(json.load(fh), {"version": 1, "date": "2025-01-01", "balances": {"50": 1234567, "51": 7654321, "57": 0}})
        self.assertEqual(stat.S_IMODE(os.stat(self.out).st_mode), 0o600)
        self.assertNotIn("1234567", text, "значения в вывод не печатаются")
        self.assertNotIn("7654321", text)
        self.assertIn("строки нет, остаток 0", text)
        self.assertFalse(os.path.exists(self.out + ".tmp"))

    def test_date_is_written_and_directory_is_private(self):
        self.assertEqual(run(["--osv", self.osv, "--out", self.out, "--date", "2026-02-03"])[0], 0)
        with open(self.out, encoding="utf-8") as fh:
            self.assertEqual(json.load(fh)["date"], "2026-02-03")
        self.assertEqual(stat.S_IMODE(os.stat(os.path.dirname(self.out)).st_mode), 0o700)

    def test_second_run_replaces_the_file(self):
        run(["--osv", self.osv, "--out", self.out])
        fake_osv(self.osv, {"50": (1.0, None, 0.0, None)})
        run(["--osv", self.osv, "--out", self.out])
        with open(self.out, encoding="utf-8") as fh:
            self.assertEqual(json.load(fh)["balances"], {"50": 100, "51": 0, "57": 0})

    def test_credit_balance_writes_nothing(self):
        fake_osv(self.osv, {"51": (None, 10.0, 0.0, None)})
        code, text = run(["--osv", self.osv, "--out", self.out])
        self.assertEqual(code, 2)
        self.assertIn("кредитовое", text)
        self.assertFalse(os.path.exists(self.out))

    def test_refuses_paths_inside_the_repository(self):
        inside = os.path.join(M.REPO, "backend", "tools", "import1c", "zz_opening_must_not_exist.json")
        self.addCleanup(lambda: os.path.exists(inside) and os.remove(inside))
        code, text = run(["--osv", self.osv, "--out", inside])
        self.assertEqual(code, 2)
        self.assertIn("внутри репозитория", text)
        self.assertFalse(os.path.exists(inside))
        # ведомость внутри репозитория: существующий файл (сам тест), чтобы отказ был именно по пути, а не «не найдена»
        code, text = run(["--osv", os.path.abspath(__file__), "--out", self.out])
        self.assertEqual(code, 2)
        self.assertIn("внутри репозитория", text)
        self.assertFalse(os.path.exists(self.out))

    def test_repository_boundary_needs_a_separator(self):
        self.assertTrue(M.inside_repo(os.path.join(M.REPO, "a", "b.json")))
        self.assertTrue(M.inside_repo(M.REPO))
        self.assertFalse(M.inside_repo(M.REPO + "_other" + os.sep + "opening.json"), "соседний каталог с тем же началом имени не репозиторий")
        self.assertFalse(M.inside_repo(os.path.join(self.dir, "opening.json")))

    def test_written_file_is_verified_and_removed_when_it_differs(self):
        # ключи-числа превращаются в строки при записи: прочитанное не равно исходному, файл должен исчезнуть
        with self.assertRaises(ValueError):
            M.write_opening(self.out, "2025-01-01", {50: 1})
        self.assertFalse(os.path.exists(self.out))

    def test_bad_date_and_missing_file(self):
        self.assertEqual(run(["--osv", self.osv, "--out", self.out, "--date", "2025-13-01"])[0], 2)
        self.assertEqual(run(["--osv", os.path.join(self.dir, "нет.xlsx"), "--out", self.out])[0], 2)
        self.assertFalse(os.path.exists(self.out))

    def test_loader_reads_the_file_it_gets(self):
        """Формат совпадает с тем, что читает загрузчик (internal/import1c/opening.go): версия 1, дата ГГГГ-ММ-ДД, только счета 50, 51, 57, суммы целые не меньше нуля."""
        run(["--osv", self.osv, "--out", self.out])
        with open(self.out, encoding="utf-8") as fh:
            d = json.load(fh)
        self.assertEqual(set(d), {"version", "date", "balances"})
        self.assertEqual(set(d["balances"]), {"50", "51", "57"})
        self.assertTrue(all(isinstance(v, int) and v >= 0 for v in d["balances"].values()))


if __name__ == "__main__":
    unittest.main()
