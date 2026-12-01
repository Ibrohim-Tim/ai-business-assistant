# -*- coding: utf-8 -*-
"""Тесты профайлера выгрузок 1С на СИНТЕТИЧЕСКИХ xlsx (выдуманные организации, ФИО, ИНН и суммы; реальных данных нет).

Запуск (нужен openpyxl, см. requirements.txt):
    python3 -m unittest discover -s backend/tools/profile1c -p 'test_*.py'
"""
import contextlib
import datetime
import hashlib
import io
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
import zipfile
from unittest import mock

from openpyxl import Workbook
from openpyxl.styles import Alignment, Font

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import profile1c as P  # noqa: E402

TOOL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "profile1c.py")

# Всё, что не должно попасть в профиль (подстроки без учёта регистра).
LITERALS = [
    "ромашка", "лютик", "иванов", "петрова", "сидоров", "иван иванович", "сергеевна",
    "7707083893", "770708389312", "1234567", "987654", "123-45-67", "ivanov@", "клиенттест", "секретный", "заметки",
]
CLIENT_DIR = "КлиентТест"


def find_leaks(text, literals=LITERALS):
    low = text.lower()
    return [x for x in literals if x in low]


# ---------------------------------------------------------------- синтетические отчёты --------------------------------------

def _save(wb, path):
    wb.save(path)
    return path


def make_osv(path):
    wb = Workbook()
    ws = wb.active
    ws.title = "TDSheet"
    ws.append(["Оборотно-сальдовая ведомость по счету 41 за период с 01.01.2023 по 31.12.2023"])
    ws.append(["Организация: ООО «Ромашка», ИНН 7707083893"])
    ws.append(["Отбор: Подразделение = Отдел продаж"])
    ws.append([])
    ws.append(["Счет", "Наименование счета", "Сальдо на начало периода", None, "Обороты за период", None, "Сальдо на конец периода", None])
    ws.append([None, None, "Дебет", "Кредит", "Дебет", "Кредит", "Дебет", "Кредит"])
    ws.append(["41", "Товары", 1234567.89, None, 987654.32, 500.0, 1234567.89, None])
    ws.append(["41.01", "Товары на оптовых", 1000.5, None, 10.0, 5.0, 1005.5, None])
    ws.append(["41.02", "Товары в рознице", 234.5, None, 20.0, 5.0, 249.5, None])
    ws.append(["Склад №1", None, 100.0, None, 1.0, 1.0, 100.0, None])
    ws.append(["Склад №2", None, 100.0, None, 1.0, 1.0, 100.0, None])
    ws.append(["Склад Основной", None, 34.5, None, 1.0, 1.0, 49.5, None])
    ws.append(["Итого", None, 1234567.89, None, 987654.32, 500.0, 1234567.89, None])
    for rng in ("A1:H1", "C5:D5", "E5:F5", "G5:H5", "A5:A6", "B5:B6"):
        ws.merge_cells(rng)
    ws["A7"].font = Font(bold=True)
    ws["A13"].font = Font(bold=True)
    for r, lvl in ((8, 1), (9, 1), (10, 2), (11, 2), (12, 2)):
        ws["A%d" % r].alignment = Alignment(indent=lvl)
        ws.row_dimensions[r].outlineLevel = lvl
    return _save(wb, path)


def make_card62(path):
    wb = Workbook()
    ws = wb.active
    ws.append(["Карточка счета 62.01"])
    ws.append(["Организация: ООО «Ромашка», ИНН 7707083893"])
    ws.append([])
    ws.append(["Период", "Документ", "Аналитика Дт", "Аналитика Кт", "Дебет", None, "Кредит", None, "Подразделение"])
    ws.append([None, None, None, None, "Счет", "Сумма", "Счет", "Сумма", None])
    ws.append([datetime.datetime(2023, 2, 5), "Реализация 0000-000012 от 05.02.2023", "ООО «Лютик»", "Иванов Иван Иванович",
               "62.01", 1234567.89, "90.01.1", None, "Отдел продаж"])
    ws.append([datetime.datetime(2023, 6, 15), "Поступление на расчётный счёт", "Петрова Анна Сергеевна", "Сидоров С.С.",
               "51", None, "62.01", 987654.32, "Склад Основной"])
    ws.append([datetime.datetime(2023, 12, 30), "Корректировка", "ИП Сидоров", "тел. 8 (495) 123-45-67 ivanov@example.ru",
               "62.01", 100.0, "90.01.1", 100.0, "Отдел продаж"])
    return _save(wb, path)


def make_journal(path):
    wb = Workbook()
    ws = wb.active
    ws.append(["Журнал проводок"])
    ws.append(["Параметры: Организация = ООО «Ромашка»"])
    ws.append(["Период", "Документ", "Дебет Счет", "Кредит Счет", "Сумма", "Содержание"])
    ws.append([datetime.datetime(2017, 1, 9), "Реализация 1", "62.01", "90.01.1", 100.0, "Продажа ООО «Лютик»"])
    ws.append(["05.02.2023 0:00:00", "Реализация 2", "62.01", "90.01.1", -50.25, "Возврат Иванову Ивану Ивановичу"])
    ws.append(["31.12.2024", "Реализация 3", "51", "62.01", 1234567.89, "Оплата"])
    return _save(wb, path)


def make_bank(path):
    wb = Workbook()
    ws = wb.active
    ws.append(["Дата", "Номер документа", "Плательщик", "ИНН плательщика", "Получатель", "Назначение платежа", "Приход", "Расход"])
    ws.append([datetime.datetime(2024, 3, 1), "15", "ООО «Лютик»", "770708389312", "ООО «Ромашка»", "Оплата по счёту 12 от 01.03.2024", 1234567.89, None])
    ws.append([datetime.datetime(2024, 3, 7), "16", "ООО «Ромашка»", "7707083893", "Сидоров Сергей Сергеевич", "Аванс", None, 987654.32])
    return _save(wb, path)


def make_bank_side(path):
    wb = Workbook()
    ws = wb.active
    ws.append(["Дата", "Контрагент", "Сумма", "Д/К"])
    ws.append([datetime.datetime(2025, 1, 10), "ООО «Лютик»", 1234567.89, "Дебет"])
    ws.append([datetime.datetime(2025, 1, 11), "ООО «Лютик»", 987654.32, "Кредит"])
    ws.append([datetime.datetime(2025, 1, 12), "Петрова Анна Сергеевна", 5.0, "Кредит"])
    return _save(wb, path)


def make_payroll70(path):
    wb = Workbook()
    ws = wb.active
    ws.append(["Карточка счета 70"])
    ws.append(["Период", "Документ", "Аналитика Дт", "Дебет Счет", "Кредит Счет", "Сумма"])
    ws.append([datetime.datetime(2023, 3, 31), "Начисление зарплаты", "Сидоров Сергей Сергеевич", "26", "70", 987654.32])
    ws.append([datetime.datetime(2023, 3, 31), "Начисление зарплаты", "Петрова Анна Сергеевна", "26", "70", 1234567.89])
    return _save(wb, path)


def make_pivot_headers(path):
    """Названия колонок сами содержат ФИО, организацию и ИНН: защищает только маска названий."""
    wb = Workbook()
    ws = wb.active
    ws.append(["Период", "Документ", "Иванов Иван Иванович", "ООО «Лютик»", "ИНН 7707083893", "Сумма 1 234 567,89", "Сидоров С.С."])
    ws.append([datetime.datetime(2023, 1, 1), "Начисление", 1.0, 2.0, 3.0, 4.0, 5.0])
    return _save(wb, path)


def make_plain_accounts(path):
    """Колонки «Дебет» и «Кредит» с кодами счетов: колонка счетов определяется по содержимому, а не по слову «счёт» в заголовке."""
    wb = Workbook()
    ws = wb.active
    ws.append(["Дата", "Документ", "Дебет", "Кредит", "Сумма"])
    for i, (d, k) in enumerate((("62.01", "90.01.1"), ("51", "62.01"), ("60.01", "51"), ("41.01", "60.01"))):
        ws.append([datetime.datetime(2024, 1, 1 + i), "Документ", d, k, 10.0 + i])
    return _save(wb, path)


def make_bank_columns_only(path):
    """Выписка неизвестного формата: названия колонок не про дебет и кредит, но две колонки сумм заполняются поочерёдно."""
    wb = Workbook()
    ws = wb.active
    ws.append(["Дата", "Назначение платежа", "Контрагент", "Банковский счет", "Сумма вх", "Сумма исх"])
    for i in range(40):
        ws.append(["%02d.03.2024" % (i % 28 + 1), "Оплата", "Кто-то", "р/с", 100.0 + i if i % 3 else None, None if i % 3 else 50.0 + i])
    return _save(wb, path)


def make_journal_columns_only(path):
    wb = Workbook()
    ws = wb.active
    ws.append(["N", "Дата", "Документ", "Счет Дт", "Количество Дт", "Счет Кт", "Количество Кт", "Субконто1 Дт", "Сумма"])
    ws.append([1, "09.01.2017", "Документ", "62.01", 5.0, "90.01.1", 5.0, "Контрагент", 10.0])
    ws.append([2, "10.01.2017", "Документ", "51", None, "62.01", None, "Контрагент", 20.0])
    return _save(wb, path)


FIXTURES = {
    "осв 23.xlsx": make_osv, "карточка 62.xlsx": make_card62, "Журнал проводок.xlsx": make_journal,
    "Выписки 23.xlsx": make_bank, "Выписки 25.xlsx": make_bank_side, "70 23.xlsx": make_payroll70, "свод.xlsx": make_pivot_headers,
    "проводки.xlsx": make_plain_accounts, "выписка_к.xlsx": make_bank_columns_only, "журнал_к.xlsx": make_journal_columns_only,
}


def build_input(root, client=CLIENT_DIR, names=None):
    d = os.path.join(root, client)
    os.makedirs(d)
    for name, fn in FIXTURES.items():
        if names is None or name in names:
            fn(os.path.join(d, name))
    with zipfile.ZipFile(os.path.join(root, "Секретный архив.zip"), "w") as z:
        z.writestr("a.txt", "x")
    open(os.path.join(root, ".DS_Store"), "wb").write(b"\x00")
    open(os.path.join(d, "заметки.txt"), "w").write("не xlsx")
    open(os.path.join(d, "~$осв 23.xlsx"), "wb").write(b"lock")
    return root


def sha_tree(root):
    out = {}
    for dp, _dn, fn in os.walk(root):
        for f in fn:
            p = os.path.join(dp, f)
            out[p] = (hashlib.sha256(open(p, "rb").read()).hexdigest(), os.stat(p).st_mtime_ns, os.stat(p).st_size)
    return out


def run_capture(inp, outp):
    o, e = io.StringIO(), io.StringIO()
    code = P.run(inp, outp, out=o, err=e)
    texts = [o.getvalue(), e.getvalue()]
    for name in ("profile.json", "profile.md"):
        p = os.path.join(outp, name)
        if os.path.exists(p):
            texts.append(open(p, encoding="utf-8").read())
    return code, texts


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.inp = build_input(os.path.join(self.tmp.name, "in"))
        self.outp = os.path.join(self.tmp.name, "out")

    def profile(self):
        prof, _seen = P.build_profile(self.inp)
        return prof

    def sheet(self, prof, fname):
        for f in prof["files"]:
            if f["file"].endswith(fname):
                self.assertIsNone(f["error"], fname)
                return f["sheets"][0]
        self.fail("нет файла " + fname)


class MaskTests(unittest.TestCase):
    def test_sensitive_values_are_masked(self):
        cases = {
            "ООО «Ромашка»": "Ромашка", "ИП Петров Пётр": "Петров", "Иванов Иван Иванович": "Иванов", "Иванов И.И.": "Иванов",
            "И.И. Иванов": "Иванов", "ИНН 7707083893": "7707083893", "ИНН 770708389312": "770708389312",
            "Сумма 1 234 567,89": "234", "Контрагент \"Лютик\"": "Лютик", "тел. 8 (495) 123-45-67": "123-45-67",
            "a.b@example.ru": "example", "ПЕТРОВ ПЕТР ПЕТРОВИЧ": "ПЕТРОВ", "Петрова Анна Сергеевна": "Петрова", "987654,32": "987654",
        }
        for src, secret in cases.items():
            out = P.mask_text(src)
            self.assertNotIn(secret.lower(), out.lower(), "%r -> %r" % (src, out))

    def test_headers_dates_years_and_accounts_survive(self):
        for t in ("Сальдо на начало периода / Дебет", "Номер Документа", "Дебет Счет", "Счет 41.01", "Период 2023", "01.01.2023",
                  "Аналитика Дт", "Расходов", "Контрагент", "Подразделение", "Сальдо на конец периода"):
            self.assertEqual(P.mask_text(t), t)

    def test_long_names_are_truncated(self):
        self.assertLessEqual(len(P.mask_text("слово " * 100)), P.NAME_LIMIT + 1)

    def test_account_codes_strictness(self):
        for ok in ("41", "41.01", "90.01.1", "60.02", "01"):
            self.assertTrue(P.is_account_code(ok), ok)
        for bad in ("12.5", "41.001", "4", "123", "99.99.99.9", "01.02.23", "78.01", "41,01", "abc"):
            self.assertFalse(P.is_account_code(bad), bad)


class StructureTests(Base):
    def test_osv_hierarchy_and_header(self):
        s = self.sheet(self.profile(), "осв 23.xlsx")
        self.assertEqual(s["report_type"], P.R_OSV)
        self.assertEqual((s["header_row"], s["header_rows"]), (5, 2))
        names = [c["name"] for c in s["columns_info"]]
        self.assertEqual(names[:4], ["Счет", "Наименование счета", "Сальдо на начало периода / Дебет", "Сальдо на начало периода / Кредит"])
        self.assertIn("Обороты за период / Кредит", names)
        self.assertEqual(s["columns"], 8)
        self.assertEqual(s["rows_total"], 13)
        self.assertEqual(s["accounts"], ["41", "41.01", "41.02"])
        h = s["hierarchy"]
        self.assertTrue(h["has_hierarchy"])
        self.assertEqual(h["total_rows"], 1)
        self.assertEqual(h["bold_rows"], 2)
        self.assertEqual(h["indent_levels"], {"0": 2, "1": 2, "2": 3})
        self.assertEqual(h["outline_levels"], {"1": 2, "2": 3})
        self.assertEqual(h["account_depth"], {"1": 1, "2": 2})
        self.assertEqual(s["units"]["warehouse_like_distinct"], 3)
        self.assertIsNone(s["period"])
        self.assertEqual(s["title_period"], {"min": "2023-01-01", "max": "2023-12-31", "years": [2023]})

    def test_title_with_only_a_year(self):
        d = os.path.join(self.inp, CLIENT_DIR)
        wb = Workbook()
        ws = wb.active
        ws.append(["Оборотно-сальдовая ведомость за 2022 г."])
        ws.append(["Счет", "Сальдо на начало периода", "Дебет", "Кредит"])
        ws.append(["41", 1.0, 2.0, 3.0])
        wb.save(os.path.join(d, "год.xlsx"))
        s = self.sheet(self.profile(), "год.xlsx")
        self.assertEqual(s["title_period"], {"min": None, "max": None, "years": [2022]})
        self.assertIn("год 2022 (шапка)", [r[2] for r in P.table_rows(self.profile()) if r[0].endswith("год.xlsx")])

    def test_osv_merged_cells_come_from_xml_pass(self):
        m = self.sheet(self.profile(), "осв 23.xlsx")["merged"]
        self.assertEqual(m["count"], 6)
        self.assertEqual((m["in_title"], m["in_header"], m["in_data"]), (1, 5, 0))
        self.assertEqual((m["max_columns_spanned"], m["max_rows_spanned"]), (8, 2))

    def test_osv_title_rows_are_labels_only(self):
        s = self.sheet(self.profile(), "осв 23.xlsx")
        kinds = [t["kind"] for t in s["title_rows"]]
        self.assertEqual(kinds, [P.K_TITLE, P.K_INN, P.K_PARAMS])
        self.assertTrue(all(set(t) == {"row", "cells", "kind"} for t in s["title_rows"]))

    def test_card_two_level_header_period_accounts_units(self):
        s = self.sheet(self.profile(), "карточка 62.xlsx")
        self.assertEqual(s["report_type"], P.R_CARD)
        self.assertEqual((s["header_row"], s["header_rows"]), (4, 2))
        names = [c["name"] for c in s["columns_info"]]
        self.assertEqual(names[4:8], ["Дебет / Счет", "Дебет / Сумма", "Кредит / Счет", "Кредит / Сумма"])
        self.assertEqual(s["period"], {"min": "2023-02-05", "max": "2023-12-30", "dates": 3})
        self.assertEqual(s["accounts"], ["51", "62.01", "90.01.1"])
        self.assertEqual(s["units"]["columns"], [{"kind": "подразделение", "column": "Подразделение", "distinct": 2}])
        self.assertEqual(s["units"]["warehouse_like_distinct"], 0)  # значения колонки «Подразделение» считаются в ней
        dc = s["debit_credit"]
        self.assertEqual(dc["scheme"], P.S_SEPARATE)
        self.assertEqual((dc["debit_amount_columns"], dc["credit_amount_columns"]), ([6], [8]))
        self.assertEqual((dc["debit_account_columns"], dc["credit_account_columns"]), ([5], [7]))
        types = {c["name"]: c["types"] for c in s["columns_info"]}
        self.assertEqual(types["Период"], {P.T_DATE: 3})
        self.assertEqual(types["Дебет / Счет"], {P.T_ACC: 3})
        self.assertEqual(types["Дебет / Сумма"], {P.T_NUM: 2})

    def test_journal_string_dates_and_signed_amounts(self):
        s = self.sheet(self.profile(), "Журнал проводок.xlsx")
        self.assertEqual(s["report_type"], P.R_JOURNAL)
        self.assertEqual(s["header_row"], 3)
        self.assertEqual(s["period"], {"min": "2017-01-09", "max": "2024-12-31", "dates": 3})
        types = {c["name"]: c for c in s["columns_info"]}
        self.assertEqual(types["Период"]["types"], {P.T_DATE: 1, P.T_DATE_S: 2})
        self.assertTrue(types["Сумма"]["has_negative"])
        self.assertEqual(s["debit_credit"]["scheme"], P.S_SIGNED)
        self.assertEqual(s["accounts"], ["51", "62.01", "90.01.1"])

    def test_bank_statement_by_columns_without_title(self):
        s = self.sheet(self.profile(), "Выписки 23.xlsx")
        self.assertEqual(s["report_type"], P.R_BANK_COLS)
        self.assertEqual(s["type_signals"], ["плательщик", "получатель", "назначение платежа", "бик"][:3])
        self.assertEqual(s["header_row"], 1)
        dc = s["debit_credit"]
        self.assertEqual(dc["scheme"], P.S_SEPARATE)
        self.assertEqual((dc["debit_amount_columns"], dc["credit_amount_columns"]), ([7], [8]))

    def test_bank_statement_with_side_column(self):
        s = self.sheet(self.profile(), "Выписки 25.xlsx")
        side = [c for c in s["columns_info"] if "side_values" in c]
        self.assertEqual(len(side), 1)
        self.assertEqual(side[0]["side_values"], ["дебет", "кредит"])
        self.assertEqual(s["debit_credit"]["scheme"], P.S_SIDE)
        self.assertEqual(s["period"]["min"], "2025-01-10")

    def test_bank_without_debit_credit_names_gets_structural_pair(self):
        s = self.sheet(self.profile(), "выписка_к.xlsx")
        self.assertEqual(s["report_type"], P.R_BANK_COLS)
        self.assertEqual(s["debit_credit"]["scheme"], P.S_EXCLUSIVE)
        self.assertEqual(s["debit_credit"]["exclusive_amount_pairs"], [[5, 6]])

    def test_two_always_filled_amount_columns_are_not_a_debit_credit_pair(self):
        d = os.path.join(self.inp, CLIENT_DIR)
        wb = Workbook()
        ws = wb.active
        ws.append(["Дата", "Назначение платежа", "Контрагент", "Банковский счет", "Сумма вх", "Сумма исх"])
        for i in range(40):
            ws.append(["%02d.03.2024" % (i % 28 + 1), "Оплата", "Кто-то", "р/с", 100.0 + i, 50.0 + i])
        wb.save(os.path.join(d, "обе_суммы.xlsx"))
        s = self.sheet(self.profile(), "обе_суммы.xlsx")
        self.assertEqual(s["debit_credit"]["exclusive_amount_pairs"], [])
        self.assertEqual(s["debit_credit"]["scheme"], P.S_UNKNOWN)

    def test_journal_by_columns_and_quantity_is_not_an_amount(self):
        s = self.sheet(self.profile(), "журнал_к.xlsx")
        self.assertEqual(s["report_type"], P.R_JOURNAL_COLS)
        dc = s["debit_credit"]
        self.assertEqual((dc["debit_amount_columns"], dc["credit_amount_columns"]), ([], []))
        self.assertEqual((dc["debit_account_columns"], dc["credit_account_columns"]), ([4], [6]))
        self.assertNotEqual(dc["scheme"], P.S_SEPARATE)

    def test_account_columns_are_found_by_content(self):
        s = self.sheet(self.profile(), "проводки.xlsx")
        self.assertEqual(s["accounts"], ["41.01", "51", "60.01", "62.01", "90.01.1"])
        self.assertEqual((s["debit_credit"]["debit_account_columns"], s["debit_credit"]["credit_account_columns"]), ([3], [4]))
        self.assertTrue(all(c.get("account_column") for c in s["columns_info"][2:4]))
        self.assertEqual(s["columns_info"][4]["types"], {P.T_NUM: 4})

    def test_no_numbers_or_cell_text_in_columns_info(self):
        text = json.dumps(self.profile(), ensure_ascii=False)
        self.assertEqual(find_leaks(text), [])

    def test_table_has_requested_columns(self):
        prof = self.profile()
        rows = P.table_rows(prof)
        self.assertEqual(len(rows), len(FIXTURES))  # по одному листу в каждом файле
        by = {r[0].split("/")[-1]: r for r in rows}
        self.assertEqual(by["осв 23.xlsx"][1:], (P.R_OSV, "2023-01-01 … 2023-12-31 (шапка)", "13", "8"))
        self.assertEqual(by["карточка 62.xlsx"][2], "2023-02-05 … 2023-12-30")


class DiscoveryTests(Base):
    def test_labels_and_ignored(self):
        files, ignored = P.discover(self.inp)
        labels = [l for _p, l in files]
        self.assertEqual(len(files), len(FIXTURES))
        self.assertTrue(all(l.startswith("client_a/") for l in labels), labels)
        self.assertEqual(ignored, {"служебные": 2, "архивы": 1, "прочие": 1})

    def test_second_client_and_nested_dirs_get_labels(self):
        os.makedirs(os.path.join(self.inp, "Другой Клиент", "Вложенная"))
        make_osv(os.path.join(self.inp, "Другой Клиент", "Вложенная", "осв.xlsx"))
        labels = [l for _p, l in P.discover(self.inp)[0]]
        self.assertIn("client_a/dir_1/осв.xlsx", labels)  # подпапки нумеруются по алфавиту реальных имён
        self.assertTrue(any(l.startswith("client_b/") for l in labels))
        self.assertFalse(any("Другой" in l or "Вложенная" in l for l in labels))

    def test_real_dir_name_inside_file_name_is_replaced(self):
        make_osv(os.path.join(self.inp, CLIENT_DIR, CLIENT_DIR + " осв.xlsx"))
        labels = [l for _p, l in P.discover(self.inp)[0]]
        self.assertFalse(any("клиенттест" in l.lower() for l in labels), labels)


class PrivacyTests(Base):
    def test_profile_has_no_sensitive_values(self):
        code, texts = run_capture(self.inp, self.outp)
        self.assertEqual(code, 0, texts[1])
        self.assertEqual(find_leaks("\n".join(texts)), [])
        self.assertIn("client_a/", texts[0])

    def test_header_cells_with_names_are_masked(self):
        code, _ = run_capture(self.inp, self.outp)
        self.assertEqual(code, 0)
        prof = json.load(open(os.path.join(self.outp, "profile.json"), encoding="utf-8"))
        f = [x for x in prof["files"] if x["file"].endswith("свод.xlsx")][0]
        names = [c["name"] for c in f["sheets"][0]["columns_info"]]
        joined = " ".join(names)
        for tag in (P.PH_FIO, P.PH_ORG, P.PH_INN, P.PH_SUM):
            self.assertIn(tag, joined)

    def test_cli_in_subprocess_prints_only_labels(self):
        r = subprocess.run([sys.executable, TOOL, "--input", self.inp, "--output", self.outp], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(find_leaks(r.stdout + r.stderr), [])
        self.assertIn("client_a/", r.stdout)

    def test_files_are_private(self):
        run_capture(self.inp, self.outp)
        self.assertEqual(os.stat(self.outp).st_mode & 0o777, 0o700)
        for name in ("profile.json", "profile.md"):
            self.assertEqual(os.stat(os.path.join(self.outp, name)).st_mode & 0o777, 0o600)

    def test_word_from_title_rows_is_kept_out_of_column_names(self):
        """Название организации в шапке без кавычек и формы собственности ловит только сверка со словами шапки."""
        d = os.path.join(self.inp, CLIENT_DIR)
        wb = Workbook()
        ws = wb.active
        ws.append(["Организация Магнолия"])
        ws.append(["Период", "Документ", "Магнолия", "Сумма"])
        ws.append([datetime.datetime(2023, 1, 1), "Документ", 1.0, 2.0])
        wb.save(os.path.join(d, "шапка.xlsx"))
        code, texts = run_capture(self.inp, self.outp)
        self.assertEqual(code, 0)
        self.assertEqual(find_leaks("\n".join(texts), ["магнолия"]), [])

    def test_file_name_that_appears_in_data_is_replaced(self):
        d = os.path.join(self.inp, CLIENT_DIR)
        wb = Workbook()
        wb.active.append(["Период", "Документ", "Сумма"])
        wb.active.append([datetime.datetime(2023, 1, 1), "Заказчик Магнолия", 1.0])
        wb.save(os.path.join(d, "Магнолия.xlsx"))
        code, texts = run_capture(self.inp, self.outp)
        self.assertEqual(code, 0)
        self.assertEqual(find_leaks("\n".join(texts), ["магнолия"]), [])
        self.assertRegex(texts[0], r"client_a/file_\d+\.xlsx")
        self.assertIn("обработано файлов: ", texts[1])

    def test_broken_file_reports_only_exception_class(self):
        open(os.path.join(self.inp, CLIENT_DIR, "битый.xlsx"), "wb").write(b"not a zip")
        broken = [f for f in self.profile()["files"] if f["file"].endswith("/" + P.mask_text("битый.xlsx"))]
        self.assertEqual([f["error"] for f in broken], ["BadZipFile"])
        code, texts = run_capture(self.inp, self.outp)
        self.assertEqual(code, 0)
        joined = "\n".join(texts)
        self.assertIn("BadZipFile", joined)
        self.assertNotIn(CLIENT_DIR.lower(), joined.lower())
        self.assertNotIn(self.tmp.name, joined)


class MaskOffIsDetectedTests(Base):
    """Если маска отключена, проверка на утечки обязана падать (то есть тест маскировки чувствителен)."""

    def test_leak_check_fails_when_everything_is_off(self):
        with mock.patch.object(P, "mask_text", lambda s, limit=P.NAME_LIMIT: str(s)), \
                mock.patch.object(P, "hide_leaks", lambda p, s: 0), mock.patch.object(P, "barrier", lambda p, s: {}), \
                mock.patch.object(P, "_regex_findings", lambda t: {}):
            code, texts = run_capture(self.inp, self.outp)
        self.assertEqual(code, 0)
        leaks = find_leaks("\n".join(texts))
        self.assertTrue(leaks, "проверка утечек не заметила отключённую маску")
        self.assertTrue({"ромашка", "7707083893", "иванов"} & set(leaks), leaks)

    def test_barrier_stops_the_run_when_mask_is_off(self):
        with mock.patch.object(P, "mask_text", lambda s, limit=P.NAME_LIMIT: str(s)):
            code, texts = run_capture(self.inp, self.outp)
        self.assertEqual(code, 3)
        self.assertFalse(os.path.exists(os.path.join(self.outp, "profile.json")))
        self.assertFalse(os.path.exists(os.path.join(self.outp, "profile.md")))
        self.assertEqual(find_leaks("\n".join(texts)), [])  # в сообщении барьера только счётчики

    def test_mask_alone_keeps_output_clean_when_barrier_is_off(self):
        with mock.patch.object(P, "barrier", lambda p, s: {}), mock.patch.object(P, "hide_leaks", lambda p, s: 0), \
                mock.patch.object(P, "_regex_findings", lambda t: {}):
            code, texts = run_capture(self.inp, self.outp)
        self.assertEqual(code, 0)
        self.assertEqual(find_leaks("\n".join(texts)), [])

    def test_each_mask_rule_matters(self):
        """Для каждого правила маски: с ним секрета в выводе нет, без него есть (иначе правило лишнее или тест слепой)."""
        import re
        samples = [
            ("_QUOTED", "Контрагент «Лютик»", "лютик"), ("_QUOTE_TAIL", "Название «Лютик", "лютик"),
            ("_ORG", "ИП Кравец", "кравец"), ("_MAIL", "a.b@example.ru", "example"),
            ("_FIO_INITIALS_AFTER", "Кравец К.К.", "кравец"), ("_FIO_INITIALS_BEFORE", "К.К. Кравец", "кравец"),
            ("_FIO_PATRONYMIC", "Иванович", "иванович"), ("_FIO_RUN", "Кравец Игорь", "кравец"),
            ("_FIO_SURNAME", "Кузнецов", "кузнецов"), ("_PHONE", "+7 (999) 123-45-67", "123-45-67"),
            ("_NUM", "ИНН 7707083893 и 1 234 567,89", "7707083893"),
        ]
        dead = re.compile(r"(?!x)x")
        for name, text, secret in samples:
            self.assertNotIn(secret, P.mask_text(text).lower(), "%s: маска не скрыла" % name)
            with mock.patch.object(P, name, dead):
                self.assertIn(secret, P.mask_text(text).lower(), "правило %s не нужно: утечки без него нет" % name)


class BarrierTests(Base):
    def test_barrier_catches_a_planted_data_word(self):
        prof = self.profile()
        seen = P.DataSeen()
        seen.add("Контрагент Кузнецов Кузнецовский")
        prof["files"][0]["sheets"][0]["columns_info"][0]["name"] = "Кузнецовский"
        self.assertGreater(sum(P.barrier(prof, seen).values()), 0)

    def test_hide_leaks_replaces_column_name_that_appears_in_data(self):
        prof = self.profile()
        seen = P.DataSeen()
        seen.add("Кузнецовский рынок")
        prof["files"][0]["sheets"][0]["columns_info"][0]["name"] = "Кузнецовский"
        self.assertGreaterEqual(P.hide_leaks(prof, seen), 1)
        self.assertEqual(prof["files"][0]["sheets"][0]["columns_info"][0]["name"], P.HIDDEN)
        self.assertEqual(P.barrier(prof, seen), {})

    def test_barrier_regexes(self):
        for bad in ("тут 7707083893 есть", "«кавычки»", "Иванов И.И.", "Сумма 12,50", "Иванович", "Кравец Игорь"):
            prof = {"files": [{"x": bad}]}
            self.assertGreater(sum(P.barrier(prof, P.DataSeen()).values()), 0, bad)
        for good in ("Дебет / Счет", "41.01", "2023-01-01", "лист 1", P.R_OSV):
            self.assertEqual(P.barrier({"files": [{"x": good}]}, P.DataSeen()), {}, good)


class ReadOnlySafetyTests(Base):
    def test_source_files_are_not_changed(self):
        before = sha_tree(self.inp)
        code, _ = run_capture(self.inp, self.outp)
        self.assertEqual(code, 0)
        self.assertEqual(sha_tree(self.inp), before)

    def test_sources_are_not_even_touched_by_mtime_or_mode(self):
        d = os.path.join(self.inp, CLIENT_DIR)
        os.chmod(os.path.join(d, "осв 23.xlsx"), 0o444)
        before = {p: os.stat(p).st_mode for p in sha_tree(self.inp)}
        run_capture(self.inp, self.outp)
        self.assertEqual({p: os.stat(p).st_mode for p in before}, before)

    def test_workbooks_are_opened_read_only(self):
        calls = []
        real = P.openpyxl.load_workbook

        def spy(*a, **k):
            calls.append(k)
            return real(*a, **k)
        with mock.patch.object(P.openpyxl, "load_workbook", spy):
            run_capture(self.inp, self.outp)
        self.assertEqual(len(calls), len(FIXTURES))
        self.assertTrue(all(k.get("read_only") is True and k.get("data_only") is True for k in calls), calls)

    def test_repo_paths_are_refused(self):
        repo = P.repo_root()
        self.assertTrue(repo)
        e = io.StringIO()
        self.assertEqual(P.run(os.path.join(repo, "backend"), self.outp, out=io.StringIO(), err=e), 2)
        self.assertIn("внутри репозитория", e.getvalue())
        e = io.StringIO()
        self.assertEqual(P.run(self.inp, os.path.join(repo, "profile_out"), out=io.StringIO(), err=e), 2)
        self.assertFalse(os.path.exists(os.path.join(repo, "profile_out")))

    def test_output_inside_input_is_refused(self):
        e = io.StringIO()
        self.assertEqual(P.run(self.inp, os.path.join(self.inp, "profile"), out=io.StringIO(), err=e), 2)
        self.assertFalse(os.path.exists(os.path.join(self.inp, "profile")))

    def test_missing_input_dir(self):
        e = io.StringIO()
        self.assertEqual(P.run(os.path.join(self.tmp.name, "нет"), self.outp, out=io.StringIO(), err=e), 2)
        self.assertEqual(find_leaks(e.getvalue()), [])


class StreamingTests(Base):
    def test_large_journal_is_read_by_streaming(self):
        path = os.path.join(self.tmp.name, "big")
        os.makedirs(path)
        wb = Workbook(write_only=True)
        ws = wb.create_sheet()
        ws.append(["Журнал проводок"])
        ws.append(["Период", "Документ", "Дебет Счет", "Кредит Счет", "Сумма", "Содержание"])
        n = 30000
        for i in range(n):
            ws.append([datetime.datetime(2023, 1, 1) + datetime.timedelta(days=i % 365), "Документ %d" % (i % 50), "62.01", "90.01.1", float(i), "ООО «Лютик»"])
        wb.save(os.path.join(path, "журнал.xlsx"))
        t0 = time.time()
        prof, _ = P.build_profile(path)
        self.assertLess(time.time() - t0, 90)
        s = prof["files"][0]["sheets"][0]
        self.assertEqual(s["rows_total"], n + 2)
        self.assertEqual(s["data_rows"], n)
        self.assertEqual(s["period"]["min"], "2023-01-01")
        self.assertEqual(s["report_type"], P.R_JOURNAL)


if __name__ == "__main__":
    unittest.main()
