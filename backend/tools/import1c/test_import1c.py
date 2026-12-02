# -*- coding: utf-8 -*-
"""Тесты Python-части импорта 1С на СИНТЕТИЧЕСКИХ xlsx (выдуманные поставщики, статьи и суммы; реальных данных нет).

Запуск (нужен openpyxl):
    python3 -m unittest discover -s backend/tools/import1c -p 'test_*.py'

Отчёты 1С (ОСВ, карточка 51, выписки, анализы, ОСВ по контрагентам) строятся здесь отдельным кодом из тех же проводок, не вызовом кода
инструмента: сверка, которая сравнивает код сам с собой, ничего не доказывает.
"""
import collections
import datetime
import io
import json
import os
import re
import sys
import tempfile
import unittest

from openpyxl import Workbook
from openpyxl.styles import Alignment

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import import1c as T  # noqa: E402

SUP_A, SUP_B, CUST = "Альфа", "Бета", "Гамма"      # выдуманные контрагенты
JOURNAL_HEADER = ["N", "Дата", "Документ", "Счет Дт", "Количество Дт", "Подразделение Дт", "Субконто1 Дт", "Субконто2 Дт", "Субконто3 Дт",
                  "Счет Кт", "Количество Кт", "Подразделение Кт", "Субконто1 Кт", "Субконто2 Кт", "Субконто3 Кт", "Сумма", "Содержание"]


def E(date, dt, kt, amount, doc="Операция", sdt=(None, None, None), skt=(None, None, None), subdt=None, subkt=None, qdt=None, qkt=None, note=None):
    return dict(date=date, dt=dt, kt=kt, amount=amount, doc=doc, sdt=list(sdt), skt=list(skt), subdt=subdt, subkt=subkt, qdt=qdt, qkt=qkt, note=note)


def q(name, style):
    return {"a": 'ООО "%s"' % name, "b": "ООО «%s»" % name, "c": "  ООО  «%s»  " % name}[style]


def world():
    """Проводки 2022-2023: остатки, продажи наличные и картой, эквайринг, поставщики, статьи 44, зарплата, сторно, возврат, забалансовые."""
    return [
        E("2017-01-05", "10.01", "000", None, qdt="5"),                                         # только количество
        E("2022-12-20", "41.01", "60.01", 1000.50, doc="Поступление (акт, накладная)", skt=(q(SUP_A, "a"), "Основной договор", "Поступление 1")),
        E("2022-12-31", "51", "000", 5000.00),
        E("2022-12-31", "50.01", "000", 200.00),
        E("2023-01-10", "50.01", "90.01.1", 300.00, skt=("Розничная торговля", "Без НДС", None)),
        E("2023-01-15", "62.Р", "90.01.1", 150.00, sdt=("Розничный покупатель", None, None), skt=("Розничная торговля", "Без НДС", None)),
        E("2023-01-16", "57.03", "62.Р", 150.00, skt=("Розничный покупатель", None, None)),
        E("2023-01-20", "51", "57.03", 147.00),
        E("2023-01-20", "91.02", "57.03", 3.00, sdt=("Расходы на услуги банков", None, None)),
        E("2023-02-03", "60.01", "51", 1000.50, doc="Списание с расчетного счета", sdt=(q(SUP_A, "a"), "Основной договор", "Списание 1")),
        E("2023-02-10", "44.01", "60.01", 400.00, doc="Поступление (услуги)", subdt="Основное", sdt=("Аренда", None, None), skt=(q(SUP_B, "a"), "Основной договор", "Поступление 2")),
        E("2023-02-11", "60.01", "51", 400.00, doc="Списание с расчетного счета", sdt=(q(SUP_B, "a"), "Основной договор", "Списание 2")),
        E("2023-02-12", "90.02.1", "41.01", 800.00, skt=("Товары для продажи", None, None)),
        E("2023-02-20", "70", "51", 250.00, doc="Списание с расчетного счета", sdt=("Сотрудник 1", None, None)),
        E("2023-02-20", "44.01", "70", 250.00, subdt="Обособленное", sdt=("Оплата труда", None, None), skt=("Сотрудник 1", None, None)),
        E("2023-03-05", "60.01", "41.01", 100.00, doc="Возврат товаров поставщику", sdt=(q(SUP_A, "a"), "Основной договор", "Возврат 1")),
        E("2023-03-06", "44.01", "60.01", -50.00, doc="Корректировка поступления", sdt=("Аренда", None, None), skt=(q(SUP_B, "a"), "Основной договор", "Поступление 2")),
        E("2023-03-10", "МЦ.04", None, 10.00, qdt="2"),
        E("2023-03-12", "62.01", "90.01.2", 500.00, doc="Реализация", sdt=(CUST, "Договор", "Реализация 1"), skt=("Аренда", "Без НДС", None)),
        E("2023-03-20", "51", "62.01", 300.00, doc="Поступление на расчетный счет", skt=(CUST, "Договор", "Реализация 1")),
        E("2023-03-31", "90.01.1", "90.09", 450.00), E("2023-03-31", "90.09", "90.02.1", 800.00),
        E("2023-03-31", "90.07.1", "44.01", 600.00, skt=("Аренда", None, None)),
        E("2023-03-31", "90.09", "90.07.1", 600.00),
        E("2023-04-01", "41.01", "60.01", 20.00, skt=(q(SUP_A, "a"), "Основной договор", "Поступление 3")),   # два одинаковых
        E("2023-04-01", "41.01", "60.01", 20.00, skt=(q(SUP_A, "a"), "Основной договор", "Поступление 3")),
    ]


# ---------------------------------------------------------------- построение xlsx --------------------------------------------

def dstr(iso):
    y, m, d = iso.split("-")
    return "%s.%s.%s" % (d, m, y)


def write_journal(path, entries, header=JOURNAL_HEADER):
    wb = Workbook()
    ws = wb.active
    ws.append(header)
    idx = {n: i for i, n in enumerate(header)}
    for n, e in enumerate(entries, 1):
        row = [None] * len(header)
        vals = {"N": n, "Дата": dstr(e["date"]), "Документ": e["doc"], "Счет Дт": e["dt"], "Счет Кт": e["kt"], "Сумма": e["amount"],
                "Количество Дт": e["qdt"], "Количество Кт": e["qkt"], "Подразделение Дт": e["subdt"], "Подразделение Кт": e["subkt"], "Содержание": e["note"]}
        for i in range(3):
            vals["Субконто%d Дт" % (i + 1)] = e["sdt"][i]
            vals["Субконто%d Кт" % (i + 1)] = e["skt"][i]
        for k, v in vals.items():
            if k in idx:
                row[idx[k]] = v
        ws.append(row)
    wb.save(path)


BAL = re.compile(r"^(\d{2})(?:\.\w+)*$")
PLAN_ = set(T.PLAN)


def f1(code):
    m = BAL.match(code or "")
    return m.group(1) if m and m.group(1) in PLAN_ else None


def yr(e):
    return int(e["date"][:4])


def cents(x):
    return int(round(x * 100))


def acc_year(entries, year):
    op, od, ok = collections.Counter(), collections.Counter(), collections.Counter()
    for e in entries:
        if e["amount"] is None:
            continue
        a = cents(e["amount"])
        for side, code in (("d", e["dt"]), ("k", e["kt"])):
            f = f1(code)
            if not f:
                continue
            if yr(e) < year:
                op[f] += a if side == "d" else -a
            elif yr(e) == year:
                (od if side == "d" else ok)[f] += a
    return op, od, ok


def write_osv(path, entries, year):
    op, od, ok = acc_year(entries, year)
    wb = Workbook()
    ws = wb.active
    ws.append(["Оборотно-сальдовая ведомость"])
    ws.append(["Организация"])
    ws.append([])
    ws.append(["Счет", "Сальдо на начало периода", None, "Обороты за период", None, "Сальдо на конец периода", None])
    ws.append([None, "Дебет", "Кредит", "Дебет", "Кредит", "Дебет", "Кредит"])
    for f in sorted(set(op) | set(od) | set(ok)):
        o = op[f]
        c = o + od[f] - ok[f]
        ws.append([f, max(o, 0) / 100, max(-o, 0) / 100, od[f] / 100, ok[f] / 100, max(c, 0) / 100, max(-c, 0) / 100])
    ws.append(["Итого", 1, 1, 1, 1, 1, 1])
    wb.save(path)


def cp_rows(entries, acc, year, style="b"):
    res = collections.defaultdict(lambda: [0, 0, 0])
    for e in entries:
        if e["amount"] is None:
            continue
        a = cents(e["amount"])
        for side, code, sub in (("d", e["dt"], e["sdt"]), ("k", e["kt"], e["skt"])):
            if f1(code) != acc or not sub[0]:
                continue
            name = sub[0].replace('ООО "', "ООО «").replace('"', "»") if sub[0].startswith("ООО") else sub[0]
            if yr(e) < year:
                res[name][0] += a if side == "d" else -a
            elif yr(e) == year:
                res[name][1 if side == "d" else 2] += a
    return res


def write_osv_cp(path, entries, acc, year, total_row=True, total_name="Сумма по группе"):
    rows = cp_rows(entries, acc, year)
    wb = Workbook()
    ws = wb.active
    ws.append(["ОСВ по счёту"])
    ws.append([])
    ws.append(["Счет / Контрагенты", "Сальдо на начало периода", None, "Обороты за период", None, "Сальдо на конец периода", None])
    ws.append([None, "Дебет", "Кредит", "Дебет", "Кредит", "Дебет", "Кредит"])
    ws.append([acc, None, None, None, None, None, None])
    tot = [0] * 6
    for name, (o, d, k) in sorted(rows.items()):
        c = o + d - k
        vec = [max(o, 0), max(-o, 0), d, k, max(c, 0), max(-c, 0)]
        tot = [x + y for x, y in zip(tot, vec)]
        ws.append([name] + [v / 100 for v in vec])
    if total_row:
        ws.append([total_name] + [v / 100 for v in tot])
    wb.save(path)


def write_card51(path, entries, year):
    wb = Workbook()
    ws = wb.active
    ws.append(["Карточка счета 51"])
    ws.append(["Организация"])
    ws.append([])
    ws.append(["Период", "Документ", "Аналитика Дт", "Аналитика Кт", "Дебет", None, None, "Кредит", None, None, "Текущее сальдо"])
    ws.append([None, None, None, None, "Счет", "Сумма", None, "Счет", "Сумма", None, None])
    for e in entries:
        if e["amount"] is None or yr(e) != year:
            continue
        a = e["amount"]
        if f1(e["dt"]) == "51":
            ws.append([dstr(e["date"]), e["doc"], None, None, e["dt"], a, None, e["kt"], None, None, "Д"])
        if f1(e["kt"]) == "51":
            ws.append([dstr(e["date"]), e["doc"], None, None, e["dt"], None, None, e["kt"], a, None, "Д"])
    wb.save(path)


def write_statements(path, entries, year, drop_month=None):
    """Выписка: одна строка на проводку по 51 (в тесте этого достаточно); drop_month убирает месяц целиком."""
    wb = Workbook()
    ws = wb.active
    ws.append(["Дата", "Поступление", "Списание", "Назначение платежа", "Контрагент", "Вид операции", "Вх.номер", "Вх.дата", "Банковский счет"])
    for e in entries:
        if e["amount"] is None or yr(e) != year or (drop_month and e["date"][:7] == drop_month):
            continue
        if f1(e["dt"]) == "51":
            ws.append([dstr(e["date"]), e["amount"], None, "Оплата", "Кто-то", "Поступление", 1, dstr(e["date"]), "р/с"])
        if f1(e["kt"]) == "51":
            ws.append([dstr(e["date"]), None, e["amount"], "Оплата", "Кто-то", "Оплата поставщику", 1, dstr(e["date"]), "р/с"])
    wb.save(path)


def analysis_rows(entries, acc, year):
    """[(секция, [(корр. счёт, дебет, кредит)])] по статьям (acc 44) или по одной секции (acc 90)."""
    sec = collections.OrderedDict()
    for e in entries:
        if e["amount"] is None or yr(e) != year:
            continue
        a = cents(e["amount"])
        if f1(e["dt"]) == acc:
            name = (e["sdt"][0] or "(без статьи)") if acc == "44" else "Раздел"
            sec.setdefault(name, collections.defaultdict(lambda: [0, 0]))[f1(e["kt"]) or e["kt"]][0] += a
        if f1(e["kt"]) == acc:
            name = (e["skt"][0] or "(без статьи)") if acc == "44" else "Раздел"
            sec.setdefault(name, collections.defaultdict(lambda: [0, 0]))[f1(e["dt"]) or e["dt"]][1] += a
    return sec


def write_analysis(path, entries, acc, year):
    sec = analysis_rows(entries, acc, year)
    wb = Workbook()
    ws = wb.active
    ws.append(["Анализ счета " + acc])
    ws.append([])
    ws.append(["Счет / Подразделение", "Кор. Счет", "Дебет", "Кредит"])
    r = 4
    if acc == "44":
        ws.append([acc, "Начальное сальдо", None, None])
        ws.append(["Основное", "Начальное сальдо", None, None])
        ws["A5"].alignment = Alignment(indent=2)
        r = 6
    for name, corr in sec.items():
        ws.append([name, "Начальное сальдо", None, None])
        ws["A%d" % ws.max_row].alignment = Alignment(indent=4 if acc == "44" else 2)
        for c, (d, k) in sorted(corr.items()):
            ws.append([None, c, d / 100 if d else None, k / 100 if k else None])
        ws.append([None, "Оборот", sum(v[0] for v in corr.values()) / 100, sum(v[1] for v in corr.values()) / 100])
        ws.append([None, "Конечное сальдо", None, None])
    wb.save(path)


def build_dir(root, entries, years=(2023,), **kw):
    os.makedirs(root, exist_ok=True)
    write_journal(os.path.join(root, "Журнал проводок с 2017г .xlsx"), kw.get("journal_entries", entries))
    for y in years:
        yy = "%02d" % (y % 100)
        write_osv(os.path.join(root, "осв %s.xlsx" % yy), kw.get("osv_entries", entries), y)
        write_osv_cp(os.path.join(root, "60 %s.xlsx" % yy), kw.get("cp_entries", entries), "60", y)
        write_osv_cp(os.path.join(root, "62 %s.xlsx" % yy), kw.get("cp_entries", entries), "62", y, total_row=False)
        write_card51(os.path.join(root, "51 %s .xlsx" % yy), kw.get("card_entries", entries), y)
        write_statements(os.path.join(root, "Выписки %s.xlsx" % yy), kw.get("stm_entries", entries), y, kw.get("drop_month"))
        write_analysis(os.path.join(root, "анализ  44 %s.xlsx" % yy), kw.get("a44_entries", entries), "44", y)
        write_analysis(os.path.join(root, "90 %s.xlsx" % yy), kw.get("a90_entries", entries), "90", y)
    return root


def run_tool(args):
    out, err = io.StringIO(), io.StringIO()
    code = T.main(args, out=out, err=err)
    return code, out.getvalue(), err.getvalue()


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.inp = os.path.join(self.tmp.name, "in")
        self.work = os.path.join(self.tmp.name, "work")
        self.ledger = os.path.join(self.work, "ledger.jsonl")
        self.report = os.path.join(self.work, "report.md")
        self.exc = os.path.join(self.work, "exceptions.json")

    def parse(self):
        return run_tool(["parse", "--input", self.inp, "--ledger", self.ledger])

    def recon(self, extra=(), years="2023", exc=None):
        return run_tool(["reconcile", "--input", self.inp, "--ledger", self.ledger, "--exceptions", exc or self.exc, "--report", self.report,
                         "--years", years] + list(extra))

    def build(self, entries=None, **kw):
        self.entries = entries or world()
        build_dir(self.inp, self.entries, **kw)
        code, _o, e = self.parse()
        self.assertEqual(code, 0, e)

    def report_text(self):
        return open(self.report, encoding="utf-8").read()


# ---------------------------------------------------------------- разбор -------------------------------------------------

class ParseValueTests(unittest.TestCase):
    def test_account_classes(self):
        for v, kind in (("41", T.K_BALANCE), ("41.01", T.K_BALANCE), ("90.01.1", T.K_BALANCE), ("62.Р", T.K_BALANCE), ("62.р", T.K_BALANCE),
                        ("МЦ.04", T.K_OFF), ("МЦ.02", T.K_OFF), ("000", T.K_OPENING), (None, T.K_EMPTY), ("  ", T.K_EMPTY),
                        ("78.01", T.K_UNPARSED), ("41.001", T.K_UNPARSED), ("abc", T.K_UNPARSED), ("4", T.K_UNPARSED), ("99.99.99.9", T.K_UNPARSED)):
            self.assertEqual(T.classify_account(v)[0], kind, v)

    def test_amount_to_kopecks(self):
        self.assertEqual(T.to_kopecks(10.1), ("ok", 1010))
        self.assertEqual(T.to_kopecks(1234567.89), ("ok", 123456789))
        self.assertEqual(T.to_kopecks(5), ("ok", 500))
        self.assertEqual(T.to_kopecks(-0.07), ("ok", -7))
        self.assertEqual(T.to_kopecks("12,34"), ("ok", 1234))
        self.assertEqual(T.to_kopecks(None), ("none", None))
        self.assertEqual(T.to_kopecks(10.001), ("bad", None))
        self.assertEqual(T.to_kopecks("abc"), ("bad", None))
        self.assertEqual(T.to_kopecks(True), ("bad", None))

    def test_dates(self):
        self.assertEqual(T.parse_date("09.01.2017"), datetime.date(2017, 1, 9))
        self.assertEqual(T.parse_date("31.12.2024 0:00:00"), datetime.date(2024, 12, 31))
        self.assertEqual(T.parse_date(datetime.datetime(2023, 5, 6, 10, 0)), datetime.date(2023, 5, 6))
        for bad in ("31.02.2023", "2023-01-01", "", None, 5):
            self.assertIsNone(T.parse_date(bad), bad)

    def test_name_key_ignores_quotes_spaces_case_yo(self):
        self.assertEqual(T.norm_name('  ООО  «Ёлка» '), T.norm_name('ооо "елка"'))
        self.assertNotEqual(T.norm_name("Альфа"), T.norm_name("Бета"))
        self.assertTrue(T.pseudo("Альфа").startswith("cp:") and "Альфа" not in T.pseudo("Альфа"))


class ParseJournalTests(Base):
    def test_normal_path_keeps_all_fields(self):
        self.build()
        entries = T.load_ledger(self.ledger)
        self.assertEqual(len(entries), len(self.entries))
        e = [x for x in entries if x["doc"] == "Поступление (услуги)"][0]
        self.assertEqual((e["dt"], e["kt"], e["amount"], e["date"]), ("44.01", "60.01", 40000, "2023-02-10"))
        self.assertEqual((e["sub_dt"], e["s_dt"][0], e["s_kt"][0], e["s_kt"][1], e["s_kt"][2]), ("Основное", "Аренда", 'ООО "Бета"', "Основной договор", "Поступление 2"))
        self.assertEqual((e["dt_kind"], e["kt_kind"]), (T.K_BALANCE, T.K_BALANCE))
        self.assertEqual(set(e), {"seq", "n", "date", "doc", "dt", "kt", "dt_kind", "kt_kind", "amount", "sub_dt", "sub_kt", "s_dt", "s_kt", "qty_dt", "qty_kt", "note"})

    def test_order_key_is_file_position(self):
        self.build()
        entries = T.load_ledger(self.ledger)
        self.assertEqual([e["seq"] for e in entries], list(range(1, len(entries) + 1)))
        self.assertEqual([e["doc"] for e in entries][:2], ["Операция", "Поступление (акт, накладная)"])

    def test_duplicates_are_not_merged(self):
        self.build()
        dup = [e for e in T.load_ledger(self.ledger) if e["date"] == "2023-04-01"]
        self.assertEqual(len(dup), 2)
        self.assertEqual(dup[0]["seq"] + 1, dup[1]["seq"])

    def test_special_classes_are_counted_not_dropped(self):
        self.build()
        e = {x["doc"] + x["date"] + str(x["dt"]): x for x in T.load_ledger(self.ledger)}
        by = lambda **k: [x for x in T.load_ledger(self.ledger) if all(x[a] == b for a, b in k.items())]
        self.assertEqual(by(dt="62.Р")[0]["dt_kind"], T.K_BALANCE)              # буквенный субсчёт 62 это счёт 62
        self.assertEqual(by(dt="МЦ.04")[0]["dt_kind"], T.K_OFF)
        self.assertEqual((by(dt="МЦ.04")[0]["kt"], by(dt="МЦ.04")[0]["kt_kind"]), (None, T.K_EMPTY))
        self.assertEqual(by(dt="51", kt="000")[0]["kt_kind"], T.K_OPENING)
        self.assertIsNone(by(dt="10.01")[0]["amount"])                           # строка без суммы остаётся в книге
        self.assertEqual(by(dt="10.01")[0]["qty_dt"], "5")
        self.assertEqual(by(doc="Корректировка поступления")[0]["amount"], -5000)  # сторно: знак сохранён

    def test_parse_report_counts(self):
        self.build()
        code, out, _ = self.parse()
        self.assertEqual(code, 0)
        for s in ("сторно (отрицательная сумма): 1 строк, сумма -50.00", "без суммы (только количество): 1", "односторонние (нет Дт или Кт): 1 строк, сумма 10.00",
                  "забалансовые (МЦ.* и подобные): 1", "ввод остатков (000): 3", "буквенные субсчета 62: 2", "повторяющиеся строки (не склеиваются): 1 групп, 2 строк"):
            self.assertIn(s, out)

    def test_bad_date_stops_with_code_3_and_writes_no_ledger(self):
        os.makedirs(self.inp)
        wb = Workbook(); ws = wb.active; ws.append(JOURNAL_HEADER)
        row = [None] * len(JOURNAL_HEADER); row[1] = "31.02.2023"; row[3] = "41"; row[9] = "60"; row[15] = 1.0
        ws.append(row); wb.save(os.path.join(self.inp, "Журнал проводок.xlsx"))
        code, out, err = self.parse()
        self.assertEqual(code, 3)
        self.assertFalse(os.path.exists(self.ledger))
        self.assertIn("неразобранные даты: 1", out)

    def test_three_decimals_and_unknown_codes_stop_the_load(self):
        for kind, mutate in (("сумма", lambda r: r.__setitem__(15, 10.005)), ("код", lambda r: r.__setitem__(3, "41.001"))):
            tmp = os.path.join(self.tmp.name, "x" + kind)
            os.makedirs(tmp)
            wb = Workbook(); ws = wb.active; ws.append(JOURNAL_HEADER)
            row = [None] * len(JOURNAL_HEADER); row[1] = "01.02.2023"; row[3] = "41"; row[9] = "60"; row[15] = 1.0
            mutate(row); ws.append(row); wb.save(os.path.join(tmp, "Журнал проводок.xlsx"))
            code, out, err = run_tool(["parse", "--input", tmp, "--ledger", os.path.join(tmp, "..", "work", "l.jsonl")])
            self.assertEqual(code, 3, kind)

    def test_missing_header_or_journal_is_a_usage_error(self):
        os.makedirs(self.inp)
        self.assertEqual(self.parse()[0], 2)
        wb = Workbook(); wb.active.append(["что-то", "другое"]); wb.save(os.path.join(self.inp, "Журнал проводок.xlsx"))
        self.assertEqual(self.parse()[0], 2)

    def test_ledger_is_private_and_outputs_have_no_names(self):
        self.build()
        self.assertEqual(os.stat(self.ledger).st_mode & 0o777, 0o600)
        code, out, err = self.recon()
        self.assertEqual(code, 0, out + err)
        for text in (out, err, self.report_text()):
            for name in (SUP_A, SUP_B, CUST):
                self.assertNotIn(name, text)


# ---------------------------------------------------------------- сверка -------------------------------------------------

class ReconcileTests(Base):
    def test_clean_set_passes_all_checks(self):
        self.build()
        code, out, err = self.recon()
        self.assertEqual(code, 0, out + err + self.report_text())
        r = self.report_text()
        self.assertIn(T.SET_NOTE, r)
        self.assertIn("3.0.212.9", r)
        self.assertIn("ИТОГ: сошлось", r)
        for chk in ("С1", "С2а", "С2б", "С3", "С4", "С5"):
            self.assertRegex(r, r"- %s .*расхождений 0" % chk)
        self.assertGreater(int(re.search(r"сравнено (\d+) значений", out).group(1)), 100)

    def test_report_names_the_ledger_it_was_made_for(self):
        import hashlib
        self.build()
        self.assertEqual(self.recon()[0], 0)
        sha = hashlib.sha256(open(self.ledger, "rb").read()).hexdigest()
        self.assertIn("Книга проводок: sha256 %s, строк %d" % (sha, len(self.entries)), self.report_text())

    def test_two_years_pass(self):
        e = world() + [E("2024-02-10", "51", "62.01", 77.77, skt=(CUST, "Договор", "Реализация 1")), E("2024-03-01", "60.01", "51", 10.00, sdt=(q(SUP_A, "a"), "Основной договор", "Списание 3"))]
        self.build(e, years=(2023, 2024))
        self.assertEqual(self.recon(years="2023,2024")[0], 0)

    def test_counterparty_total_row_is_not_a_counterparty(self):
        self.build()
        self.assertEqual(self.recon()[0], 0)
        rows = T.read_osv_counterparties(os.path.join(self.inp, "60 23.xlsx"))
        self.assertEqual(set(rows), {T.norm_name("ООО «Альфа»"), T.norm_name("ООО «Бета»")})

    def test_total_row_named_like_a_total_is_also_excluded(self):
        self.build()
        write_osv_cp(os.path.join(self.inp, "60 23.xlsx"), self.entries, "60", 2023, total_name="Итого по счету")
        self.assertEqual(self.recon()[0], 0)

    def _edit(self, fname, finder, col, delta):
        """Меняет ровно одну ячейку отчёта 1С: строка, где в колонке A стоит finder, колонка col (A=1)."""
        from openpyxl import load_workbook
        p = os.path.join(self.inp, fname)
        wb = load_workbook(p)
        ws = wb.active
        row = [r for r in ws.iter_rows() if r[0].value is not None and finder(str(r[0].value))][0]
        row[col - 1].value = (row[col - 1].value or 0) + delta
        for r in ws.iter_rows():                      # итоговая строка остаётся равной сумме строк контрагентов
            if r[0].value == "Сумма по группе":
                r[col - 1].value = (r[col - 1].value or 0) + delta
        wb.save(p)

    def _diffs(self):
        r = self.report_text()
        return sorted(re.findall(r"\[РАСХОЖДЕНИЕ\] (\S+) \| .*? \| \d{4}(?:-\d{2})? \| ([^|]+?) \|", r))

    def test_each_single_cell_of_osv_is_compared(self):
        for col, field in ((2, "начало"), (3, "начало"), (4, "оборот Дт"), (5, "оборот Кт"), (6, "конец"), (7, "конец")):
            self.setUp()
            self.build()
            self._edit("осв 23.xlsx", lambda a: a == "41", col, 1.00)
            self.assertEqual(self.recon()[0], 1, field)
            self.assertEqual(self._diffs(), [("С1", field)], (col, self._diffs()))
            self.tmp.cleanup()

    def test_each_single_cell_of_counterparty_osv_is_compared(self):
        for fname, acc, who, col, field in (("60 23.xlsx", "60", SUP_A, 2, "начало"), ("60 23.xlsx", "60", SUP_B, 4, "оборот Дт"), ("60 23.xlsx", "60", SUP_B, 5, "оборот Кт"),
                                           ("60 23.xlsx", "60", SUP_A, 6, "конец"), ("62 23.xlsx", "62", CUST, 4, "оборот Дт"), ("62 23.xlsx", "62", CUST, 5, "оборот Кт"),
                                           ("62 23.xlsx", "62", CUST, 7, "конец")):
            self.setUp()
            self.build()
            self._edit(fname, lambda a: a == "ООО «%s»" % who or a == who, col, 1.00)
            self.assertEqual(self.recon()[0], 1, (fname, field))
            self.assertEqual(self._diffs(), [("С5", field)], (fname, col, self._diffs()))
            self.tmp.cleanup()

    def test_receivables_counterparty_mismatch_is_caught(self):
        base = world()
        r = self._expect(("С5",), entries=base, cp_entries=[dict(e, amount=e["amount"] + 1) if e["doc"] == "Поступление на расчетный счет" else e for e in base])
        self.assertRegex(r, r"С5 \| 62 cp:")

    def test_ambiguous_report_file_is_an_error(self):
        self.build()
        import shutil
        shutil.copy(os.path.join(self.inp, "осв 23.xlsx"), os.path.join(self.inp, "осв  23 .xlsx"))
        code, out, err = self.recon()
        self.assertEqual(code, 2)

    def test_pseudonyms_not_names_in_report_when_counterparty_differs(self):
        self.build(cp_entries=[e if not (e["doc"] == "Поступление (услуги)") else dict(e, amount=401.00) for e in world()])
        code, out, err = self.recon()
        self.assertEqual(code, 1)
        r = self.report_text()
        self.assertRegex(r, r"\[РАСХОЖДЕНИЕ\] С5 \| 60 cp:[0-9a-f]{8} \| 2023")
        for name in (SUP_A, SUP_B, CUST):
            self.assertNotIn(name, r)

    # --- мутации сверки: подмена суммы, лишняя проводка, пропущенный месяц, изменённый отчёт ---
    def _expect(self, check_names, **kw):
        self.build(**kw)
        code, out, err = self.recon()
        self.assertEqual(code, 1, out + err)
        r = self.report_text()
        self.assertIn("НЕ СОШЛОСЬ", r)
        for c in check_names:
            self.assertRegex(r, r"\[РАСХОЖДЕНИЕ\] %s " % c)
        return r

    def test_mutation_changed_amount_in_journal_is_caught(self):
        base = world()
        mutated = [dict(e) for e in base]
        i = [k for k, e in enumerate(mutated) if e["doc"] == "Списание с расчетного счета" and e["amount"] == 250.00][0]
        mutated[i]["amount"] = 250.01
        r = self._expect(("С1", "С2а", "С2б"), entries=base, journal_entries=mutated)
        self.assertIn("1 коп.", r)

    def test_mutation_extra_posting_in_journal_is_caught(self):
        base = world()
        self._expect(("С1",), entries=base, journal_entries=base + [E("2023-05-05", "41.01", "60.01", 33.00, skt=(q(SUP_A, "a"), "Основной договор", "П"))])

    def test_mutation_missing_month_in_statements_is_caught(self):
        r = self._expect(("С2б",), drop_month="2023-02")
        self.assertRegex(r, r"С2б \| выписка \| 2023-02 \| списания")
        self.assertNotRegex(r, r"\[РАСХОЖДЕНИЕ\] С2а")

    def test_mutation_lost_posting_in_card_is_caught(self):
        base = world()
        r = self._expect(("С2а",), entries=base, card_entries=[e for e in base if e["amount"] != 147.00])
        self.assertNotRegex(r, r"\[РАСХОЖДЕНИЕ\] С1")

    def test_mutation_osv_account_changed_is_caught(self):
        base = world()
        r = self._expect(("С1",), entries=base, osv_entries=[dict(e, amount=e["amount"] + 1) if e["doc"] == "Реализация" else e for e in base])

    def test_mutation_analysis_changed_is_caught(self):
        base = world()
        self._expect(("С4",), entries=base, a44_entries=[dict(e, amount=e["amount"] + 5) if e["dt"] == "44.01" and e["amount"] == 250.00 else e for e in base])
        self._expect(("С3",), entries=base, a90_entries=[dict(e, amount=e["amount"] + 5) if e["dt"] == "90.02.1" and e["amount"] == 800.00 and e["date"] == "2023-02-12" else e for e in base])

    def test_article_level_catches_what_corr_accounts_hide(self):
        """Сумма по корр. счёту та же, статья другая: проверку по корр. счетам это не ловит, по статьям ловит."""
        base = world()
        swapped = [dict(e, sdt=["Оплата труда", None, None]) if e["dt"] == "44.01" and e["sdt"][0] == "Аренда" and e["amount"] == 400.00 else e for e in base]
        r = self._expect(("С4",), entries=base, a44_entries=swapped)
        self.assertRegex(r, r"С4 \| статья ")
        self.assertNotRegex(r, r"С4 \| корр\.сч\.")

    def test_no_tolerance_one_kopeck_is_a_difference(self):
        base = world()
        mutated = [dict(e, amount=e["amount"] + 0.01) if e["dt"] == "44.01" and e["amount"] == 400.00 else e for e in base]
        self._expect(("С4",), entries=base, journal_entries=mutated)

    def test_disabled_checks_would_not_notice_the_same_mutant(self):
        """Контроль чувствительности: без С2б мутация «пропущенный месяц» проходит, значит именно С2б её ловит."""
        self.build(drop_month="2023-02")
        orig = T.c2
        T.c2 = lambda led, years, card, stm, stats: [d for d in orig(led, years, card, stm, stats) if d.check != "С2б"]
        try:
            self.assertEqual(self.recon()[0], 0)
        finally:
            T.c2 = orig
        self.assertEqual(self.recon()[0], 1)


class ExceptionTests(Base):
    def _diffs(self):
        base = world()
        mutated = [dict(e, amount=e["amount"] + 0.01) if e["dt"] == "44.01" and e["amount"] == 400.00 else e for e in base]
        self.build(entries=base, journal_entries=mutated)
        code, out, err = self.recon(extra=["--emit-exceptions", self.exc])
        self.assertEqual(code, 1)
        return json.load(open(self.exc, encoding="utf-8"))

    def _write(self, data):
        json.dump(data, open(self.exc, "w", encoding="utf-8"), ensure_ascii=False)

    def test_emitted_skeleton_has_todo_and_is_not_accepted(self):
        data = self._diffs()
        self.assertTrue(data["exceptions"] and all(x["reason"] == "TODO" for x in data["exceptions"]))
        self.assertEqual(os.stat(self.exc).st_mode & 0o777, 0o600)
        self.assertEqual(self.recon()[0], 2)          # причина TODO: файл исключений отвергается

    def test_exact_exceptions_with_reasons_are_accepted(self):
        data = self._diffs()
        for x in data["exceptions"]:
            x["reason"] = "известное расхождение"
        self._write(data)
        code, out, err = self.recon()
        self.assertEqual(code, 0, out + err)
        r = self.report_text()
        self.assertIn("[ИСКЛЮЧЕНИЕ]", r)
        self.assertIn("известное расхождение", r)
        self.assertIn("расхождения только из файла исключений", r)

    def test_off_by_one_kopeck_exception_is_not_accepted(self):
        data = self._diffs()
        for x in data["exceptions"]:
            x["reason"] = "причина"
        data["exceptions"][0]["diff_kopecks"] += 1
        self._write(data)
        code, out, err = self.recon()
        self.assertEqual(code, 1)
        r = self.report_text()
        self.assertIn("[РАСХОЖДЕНИЕ]", r)
        self.assertIn("[НЕ СРАБОТАЛО]", r)

    def test_stale_exception_fails(self):
        self.build()
        self._write({"version": 1, "exceptions": [{"check": "С1", "key": "41", "period": "2023", "field": "начало", "diff_kopecks": 5, "reason": "было"}]})
        code, out, err = self.recon()
        self.assertEqual(code, 1)
        self.assertIn("[НЕ СРАБОТАЛО]", self.report_text())

    def test_exception_does_not_hide_a_second_equal_difference(self):
        """Одно исключение гасит одно расхождение: второе такое же остаётся."""
        data = self._diffs()
        one = [dict(x, reason="причина") for x in data["exceptions"][:1]]
        self._write({"version": 1, "exceptions": one})
        self.assertEqual(self.recon()[0], 1)

    def test_malformed_exception_files(self):
        self.build()
        for bad in ({"exceptions": [{"check": "С1"}]}, {"exceptions": [{"check": "С1", "key": "41", "period": "2023", "field": "начало", "diff_kopecks": 1.5, "reason": "x"}]},
                    {"exceptions": [{"check": "С1", "key": "41", "period": "2023", "field": "начало", "diff_kopecks": 1, "reason": "  "}]}):
            self._write(bad)
            self.assertEqual(self.recon()[0], 2, bad)


class SafetyTests(Base):
    def test_repo_paths_are_refused(self):
        repo = T.repo_root()
        self.assertTrue(repo)
        os.makedirs(self.inp)
        for args in (["parse", "--input", self.inp, "--ledger", os.path.join(repo, "ledger.jsonl")],
                     ["parse", "--input", os.path.join(repo, "backend"), "--ledger", self.ledger],
                     ["reconcile", "--input", self.inp, "--ledger", self.ledger, "--report", os.path.join(repo, "r.md")]):
            code, out, err = run_tool(args)
            self.assertEqual(code, 2, args)
            self.assertIn("внутри репозитория", err)
        self.assertFalse(os.path.exists(os.path.join(repo, "ledger.jsonl")))

    def test_source_files_are_not_changed(self):
        import hashlib
        self.build()
        snap = lambda: {f: (hashlib.sha256(open(os.path.join(self.inp, f), "rb").read()).hexdigest(), os.stat(os.path.join(self.inp, f)).st_mtime_ns) for f in os.listdir(self.inp)}
        before = snap()
        self.parse()
        self.recon()
        self.assertEqual(snap(), before)

    def test_missing_report_file_is_a_clear_error(self):
        self.build()
        os.remove(os.path.join(self.inp, "осв 23.xlsx"))
        code, out, err = self.recon()
        self.assertEqual(code, 2)
        self.assertIn("нет файла", err)

    def test_report_is_private(self):
        self.build()
        self.recon()
        self.assertEqual(os.stat(self.report).st_mode & 0o777, 0o600)


if __name__ == "__main__":
    unittest.main()
