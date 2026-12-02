#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Импорт тестовых данных 1С, Python-часть: разбор журнала проводок в нормализованную книгу и сверка С1-С5 (docs/import-1c.md).

Набор неполный: прибыль и расходы не отражают реальный бизнес; набор нужен для проверки механики приложения.

Запуск:
    python3 backend/tools/import1c/import1c.py parse     --input ~/ClientData/1c_export/client_a --ledger ~/ClientData/work/ledger.jsonl
    python3 backend/tools/import1c/import1c.py reconcile --input ~/ClientData/1c_export/client_a --ledger ~/ClientData/work/ledger.jsonl \
        --exceptions ~/ClientData/work/exceptions.json --report ~/ClientData/work/recon_report.md --years 2023,2024
    python3 backend/tools/import1c/import1c.py run ...   (parse и reconcile подряд)

Только чтение исходных файлов. Книга проводок, файл исключений и отчёт лежат вне репозитория (запись в репозиторий запрещена кодом) с правами
600. В отчёт попадают только счета, периоды, суммы, количества, названия статей затрат и короткие псевдонимы контрагентов (cp:<хэш>); названий
контрагентов, ФИО и ИНН там нет, в stdout и stderr тоже.

Сверка ничего не подгоняет: любое расхождение (журнал минус отчёт 1С, в копейках) выводится. Допускается только известное исключение из файла
(проверка, ключ, период, поле, точная сумма в копейках, причина); исключение без причины, не сработавшее исключение и непринятое расхождение дают
код возврата 1. Дубли проводок не склеиваются.

Код возврата: 0 всё сошлось (или расхождения только из файла исключений); 1 есть расхождения; 2 ошибка запуска (нет openpyxl, нет файла, путь внутри
репозитория); 3 разбор журнала нашёл строки, которые нельзя разобрать (даты, суммы, коды счетов).
"""
import argparse
import collections
import datetime
import decimal
import hashlib
import io
import json
import os
import re
import subprocess
import sys

try:
    import openpyxl
except ImportError:  # pragma: no cover
    openpyxl = None

DEFAULT_WORK = "~/ClientData/work"
SET_NOTE = "Набор неполный: прибыль и расходы не отражают реальный бизнес; набор нужен для проверки механики приложения."

# первый уровень плана счетов 1С Бухгалтерии 3.0 (счёт вне плана это неразобранный код, а не молчаливый «прочее»)
PLAN = frozenset("""
01 02 03 04 05 07 08 09 10 11 14 15 16 19 20 21 23 25 26 28 29 40 41 42 43 44 45 46 50 51 52 55 57 58 59 60 62 63 66 67 68 69
70 71 73 75 76 77 79 80 81 82 83 84 86 90 91 94 96 97 98 99
""".split())
BALANCE_RE = re.compile(r"^(\d{2})((?:\.[0-9А-Яа-яЁё]{1,2}){0,2})$")
OFFBALANCE_RE = re.compile(r"^[А-Яа-яЁёA-Za-z]{1,4}\.\d{1,2}$")

K_BALANCE, K_OFF, K_OPENING, K_EMPTY, K_UNPARSED = "balance", "offbalance", "opening", "empty", "unparsed"


# ---------------------------------------------------------------- разбор значений ------------------------------------------

def classify_account(v):
    """(класс, код). Код возвращается как строка без пробелов по краям; у пустого None."""
    if v is None:
        return K_EMPTY, None
    s = str(v).strip()
    if not s:
        return K_EMPTY, None
    if s == "000":
        return K_OPENING, s
    m = BALANCE_RE.match(s)
    if m and m.group(1) in PLAN:
        return K_BALANCE, s
    if OFFBALANCE_RE.match(s):
        return K_OFF, s
    return K_UNPARSED, s


def first_level(code):
    m = re.match(r"^(\d{2})(?:\.|$)", code or "")
    return m.group(1) if m else None


_DATE_RE = re.compile(r"^\s*(\d{2})\.(\d{2})\.(\d{4})(?:\s+\d{1,2}:\d{2}(?::\d{2})?)?\s*$")


def parse_date(v):
    if isinstance(v, datetime.datetime):
        return v.date()
    if isinstance(v, datetime.date):
        return v
    if isinstance(v, str):
        m = _DATE_RE.match(v)
        if m:
            try:
                return datetime.date(int(m.group(3)), int(m.group(2)), int(m.group(1)))
            except ValueError:
                return None
    return None


def to_kopecks(v):
    """(статус, копейки): ok | none | bad. Больше двух знаков после запятой это bad (молча не округляется)."""
    if v is None or (isinstance(v, str) and not v.strip()):
        return "none", None
    if isinstance(v, bool):
        return "bad", None
    try:
        if isinstance(v, int):
            d = decimal.Decimal(v)
        elif isinstance(v, float):
            d = decimal.Decimal(repr(v))
        elif isinstance(v, decimal.Decimal):
            d = v
        else:
            d = decimal.Decimal(str(v).strip().replace("\u00a0", "").replace(" ", "").replace(",", "."))
    except (decimal.InvalidOperation, ValueError):
        return "bad", None
    k = d * 100
    if k != k.to_integral_value():
        return "bad", None
    return "ok", int(k)


def norm_name(s):
    """Ключ сопоставления имён (контрагент, статья): без кавычек, пробелов, регистра, ё как е."""
    return re.sub(r"[«»“”\"'\s\u00a0]+", "", str(s or "")).lower().replace("ё", "е")


def pseudo(name):
    return "cp:" + hashlib.sha256(norm_name(name).encode("utf-8")).hexdigest()[:8]


# ---------------------------------------------------------------- пути -----------------------------------------------------

def repo_root():
    here = os.path.dirname(os.path.abspath(__file__))
    try:
        r = subprocess.run(["git", "-C", here, "rev-parse", "--show-toplevel"], capture_output=True, text=True)
    except OSError:
        return None
    return os.path.realpath(r.stdout.strip()) if r.returncode == 0 and r.stdout.strip() else None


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


def find_file(directory, pattern):
    """Файл по регулярке к имени (пробелы схлопнуты, регистр не важен); None, если нет; ValueError, если несколько."""
    rx = re.compile(pattern, re.I)
    found = []
    for f in sorted(os.listdir(directory)):
        if f.lower().endswith(".xlsx") and not f.startswith("~$") and rx.match(re.sub(r"\s+", " ", f).strip()):
            found.append(os.path.join(directory, f))
    if len(found) > 1:
        raise ValueError("несколько файлов подходят под шаблон")
    return found[0] if found else None


def sheet_rows(path, cells=False):
    wb = openpyxl.load_workbook(path, read_only=True, data_only=True)
    try:
        ws = wb.worksheets[0]
        try:
            ws.reset_dimensions()
        except Exception:
            pass
        for row in ws.iter_rows():
            yield list(row) if cells else [c.value for c in row]
    finally:
        wb.close()


# ---------------------------------------------------------------- журнал проводок -----------------------------------------

JOURNAL_COLUMNS = {
    "n": "n", "дата": "date", "документ": "doc", "счет дт": "dt", "счет кт": "kt", "подразделение дт": "sub_dt",
    "подразделение кт": "sub_kt", "количество дт": "qty_dt", "количество кт": "qty_kt", "сумма": "amount", "содержание": "note",
    "субконто1 дт": "s_dt0", "субконто2 дт": "s_dt1", "субконто3 дт": "s_dt2",
    "субконто1 кт": "s_kt0", "субконто2 кт": "s_kt1", "субконто3 кт": "s_kt2",
}
REQUIRED = ("date", "doc", "dt", "kt", "amount")


def _text(v):
    if v is None:
        return None
    s = str(v).strip()
    return s or None


def read_journal(path):
    """(записи книги, счётчики). Дубли не склеиваются, порядок строк это порядок в файле (seq)."""
    entries = []
    c = collections.Counter()
    sums = collections.Counter()
    unparsed = collections.Counter()
    cols = None
    seq = 0
    for row in sheet_rows(path):
        if cols is None:
            names = [str(x).strip().lower().replace("ё", "е") if x is not None else "" for x in row]
            m = {JOURNAL_COLUMNS[n]: i for i, n in enumerate(names) if n in JOURNAL_COLUMNS}
            if all(k in m for k in REQUIRED):
                cols = m
            continue
        if not any(x is not None and str(x).strip() for x in row):
            continue
        seq += 1
        get = lambda k: row[cols[k]] if k in cols and cols[k] < len(row) else None
        d = parse_date(get("date"))
        if d is None:
            c["bad_date"] += 1
            continue
        st, amount = to_kopecks(get("amount"))
        if st == "bad":
            c["bad_amount"] += 1
            continue
        dk, dcode = classify_account(get("dt"))
        kk, kcode = classify_account(get("kt"))
        for kind, code in ((dk, dcode), (kk, kcode)):
            if kind == K_UNPARSED:
                unparsed[re.sub(r"[А-Яа-яЁёA-Za-z]", "я", re.sub(r"\d", "9", code))] += 1
        e = {
            "seq": seq, "n": _text(get("n")), "date": d.isoformat(), "doc": _text(get("doc")), "dt": dcode, "kt": kcode,
            "dt_kind": dk, "kt_kind": kk, "amount": amount, "sub_dt": _text(get("sub_dt")), "sub_kt": _text(get("sub_kt")),
            "s_dt": [_text(get("s_dt%d" % i)) for i in range(3)], "s_kt": [_text(get("s_kt%d" % i)) for i in range(3)],
            "qty_dt": _text(get("qty_dt")), "qty_kt": _text(get("qty_kt")), "note": _text(get("note")),
        }
        entries.append(e)
        c["rows"] += 1
        if amount is None:
            c["no_amount"] += 1
        elif amount < 0:
            c["storno"] += 1
            sums["storno"] += amount
        if dk == K_EMPTY or kk == K_EMPTY:
            c["one_sided"] += 1
            if amount is not None:
                sums["one_sided"] += amount
        if dk == K_OFF or kk == K_OFF:
            c["offbalance"] += 1
        if dk == K_OPENING or kk == K_OPENING:
            c["opening_000"] += 1
        if dk == K_UNPARSED or kk == K_UNPARSED:
            c["unparsed_rows"] += 1
        if any(code and re.match(r"^62\.[А-Яа-яЁё]", code) for code in (dcode, kcode)):
            c["subaccount_letter_62"] += 1
    if cols is None:
        raise ValueError("в журнале не найдена строка заголовка колонок (Дата, Документ, Счет Дт, Счет Кт, Сумма)")
    ident = collections.Counter(json.dumps({k: v for k, v in e.items() if k not in ("seq", "n")}, sort_keys=True, ensure_ascii=False) for e in entries)
    c["duplicate_groups"] = sum(1 for v in ident.values() if v > 1)
    c["duplicate_rows"] = sum(v for v in ident.values() if v > 1)
    return entries, {"counts": dict(c), "sums": dict(sums), "unparsed_shapes": dict(unparsed)}


def write_ledger(entries, path):
    write_private(path, "".join(json.dumps(e, ensure_ascii=False, sort_keys=True) + "\n" for e in entries))


def load_ledger(path):
    with io.open(path, encoding="utf-8") as fh:
        return [json.loads(line) for line in fh if line.strip()]


def parse_report_text(stats, entries):
    c, s = stats["counts"], stats["sums"]
    dates = [e["date"] for e in entries]
    L = ["Разбор журнала проводок", "",
         "- строк в книге: %d, период %s … %s" % (c.get("rows", 0), min(dates) if dates else "—", max(dates) if dates else "—"),
         "- сторно (отрицательная сумма): %d строк, сумма %s ₽" % (c.get("storno", 0), rub(s.get("storno", 0))),
         "- без суммы (только количество): %d" % c.get("no_amount", 0),
         "- односторонние (нет Дт или Кт): %d строк, сумма %s ₽" % (c.get("one_sided", 0), rub(s.get("one_sided", 0))),
         "- забалансовые (МЦ.* и подобные): %d строк" % c.get("offbalance", 0),
         "- ввод остатков (000): %d строк" % c.get("opening_000", 0),
         "- буквенные субсчета 62: %d строк" % c.get("subaccount_letter_62", 0),
         "- повторяющиеся строки (не склеиваются): %d групп, %d строк" % (c.get("duplicate_groups", 0), c.get("duplicate_rows", 0)),
         "- неразобранные даты: %d; неразобранные суммы: %d; неразобранные коды счетов: %d строк %s" % (
             c.get("bad_date", 0), c.get("bad_amount", 0), c.get("unparsed_rows", 0), stats["unparsed_shapes"] or "")]
    return "\n".join(L) + "\n"


def parse_failed(stats):
    c = stats["counts"]
    return bool(c.get("bad_date") or c.get("bad_amount") or c.get("unparsed_rows"))


def rub(k):
    sign = "-" if k < 0 else ""
    k = abs(k)
    return "%s%d.%02d" % (sign, k // 100, k % 100)


# ---------------------------------------------------------------- итоги журнала --------------------------------------------

class Ledger:
    """Суммы по журналу для сверки. Забалансовые, 000 и пустые стороны в балансовые итоги не входят."""

    def __init__(self, entries):
        self.entries = entries
        self.items = []
        for e in entries:
            a = e["amount"]
            if a is None:
                continue
            y, m = int(e["date"][:4]), int(e["date"][5:7])
            self.items.append((e, y, m, a))

    def accounts_year(self, year):
        """{счёт первого уровня: [начало (Дт−Кт), оборот Дт, оборот Кт, конец]}"""
        op, od, ok = collections.Counter(), collections.Counter(), collections.Counter()
        for e, y, _m, a in self.items:
            for side, kind, code in (("d", e["dt_kind"], e["dt"]), ("k", e["kt_kind"], e["kt"])):
                if kind != K_BALANCE:
                    continue
                f = first_level(code)
                if y < year:
                    op[f] += a if side == "d" else -a
                elif y == year:
                    (od if side == "d" else ok)[f] += a
        res = {}
        for f in set(op) | set(od) | set(ok):
            res[f] = [op[f], od[f], ok[f], op[f] + od[f] - ok[f]]
        return res

    def month51(self, year):
        d, k = collections.Counter(), collections.Counter()
        for e, y, m, a in self.items:
            if y != year:
                continue
            if e["dt_kind"] == K_BALANCE and first_level(e["dt"]) == "51":
                d["%04d-%02d" % (y, m)] += a
            if e["kt_kind"] == K_BALANCE and first_level(e["kt"]) == "51":
                k["%04d-%02d" % (y, m)] += a
        return d, k

    def corr(self, acc, year):
        """{корр. счёт: [Дт acc / Кт корр., Кт acc / Дт корр.]}"""
        res = collections.defaultdict(lambda: [0, 0])
        for e, y, _m, a in self.items:
            if y != year:
                continue
            if e["dt_kind"] == K_BALANCE and first_level(e["dt"]) == acc and e["kt"]:
                res[first_level(e["kt"]) or e["kt"]][0] += a
            if e["kt_kind"] == K_BALANCE and first_level(e["kt"]) == acc and e["dt"]:
                res[first_level(e["dt"]) or e["dt"]][1] += a
        return res

    def articles(self, acc, year):
        res = collections.defaultdict(lambda: [0, 0])
        names = {}
        for e, y, _m, a in self.items:
            if y != year:
                continue
            if e["dt_kind"] == K_BALANCE and first_level(e["dt"]) == acc:
                n = e["s_dt"][0] or "(без статьи)"
                res[norm_name(n)][0] += a
                names.setdefault(norm_name(n), n)
            if e["kt_kind"] == K_BALANCE and first_level(e["kt"]) == acc:
                n = e["s_kt"][0] or "(без статьи)"
                res[norm_name(n)][1] += a
                names.setdefault(norm_name(n), n)
        return res, names

    def counterparties(self, acc, year):
        """{ключ имени: [начало (Дт−Кт), оборот Дт, оборот Кт, конец]}"""
        res = collections.defaultdict(lambda: [0, 0, 0, 0])
        for e, y, _m, a in self.items:
            for side, kind, code, sub in (("d", e["dt_kind"], e["dt"], e["s_dt"]), ("k", e["kt_kind"], e["kt"], e["s_kt"])):
                if kind != K_BALANCE or first_level(code) != acc:
                    continue
                key = norm_name(sub[0] or "")
                if y < year:
                    res[key][0] += a if side == "d" else -a
                elif y == year:
                    res[key][1 if side == "d" else 2] += a
        for v in res.values():
            v[3] = v[0] + v[1] - v[2]
        return res


# ---------------------------------------------------------------- отчёты 1С -----------------------------------------------

def _pad(row, n=10):
    return list(row) + [None] * max(0, n - len(row))


def _num(v):
    st, k = to_kopecks(v) if isinstance(v, (int, float, decimal.Decimal)) and not isinstance(v, bool) else ("none", None)
    return k if st == "ok" else 0


def read_osv_accounts(path):
    """{счёт первого уровня: [сальдо Дт нач, Кт нач, оборот Дт, оборот Кт, сальдо Дт кон, Кт кон]}"""
    out = {}
    for row in sheet_rows(path):
        r = _pad(row)
        if isinstance(r[0], str) and re.match(r"^\d{2}$", r[0].strip()):
            out[r[0].strip()] = [_num(x) for x in r[1:7]]
    return out


def read_osv_counterparties(path):
    """{ключ имени: те же 6 колонок}. Итоговая строка (равная сумме остальных) и строки счетов исключаются."""
    rows = {}
    for row in sheet_rows(path):
        r = _pad(row)
        a = r[0]
        if not isinstance(a, str) or not a.strip():
            continue
        s = a.strip()
        if re.match(r"^\d{2}(\.\w+)*$", s) or s.lower().startswith(("итого", "всего")):
            continue
        if not any(isinstance(x, (int, float)) and not isinstance(x, bool) for x in r[1:7]):
            continue
        key = norm_name(s)
        vec = [_num(x) for x in r[1:7]]
        old = rows.get(key)
        rows[key] = [x + y for x, y in zip(old, vec)] if old else vec
    if len(rows) > 1:
        total = [sum(v[i] for v in rows.values()) for i in range(6)]
        for key, v in list(rows.items()):
            rest = [total[i] - v[i] for i in range(6)]
            if any(v) and v == rest:
                del rows[key]
    return rows


def _header_cols(rows, words):
    """Индексы колонок по точным названиям (нижний регистр) в первых 30 строках: {слово: индекс}."""
    for row in rows[:30]:
        names = [str(x).strip().lower().replace("ё", "е") if isinstance(x, str) else "" for x in row]
        if all(w in names for w in words):
            return {w: names.index(w) for w in words}
    return None


def read_card51(path):
    """{месяц: [Дт, Кт]} из карточки счёта 51 (суммы стоят в колонке справа от колонок «Дебет» и «Кредит» первой строки заголовка)."""
    rows = [_pad(r, 12) for r in sheet_rows(path)]
    h = _header_cols(rows, ("дебет", "кредит"))
    if not h:
        raise ValueError("в карточке 51 нет колонок «Дебет» и «Кредит»")
    res = collections.defaultdict(lambda: [0, 0])
    for r in rows:
        d = parse_date(r[0])
        if d is None:
            continue
        res["%04d-%02d" % (d.year, d.month)][0] += _num(r[h["дебет"] + 1])
        res["%04d-%02d" % (d.year, d.month)][1] += _num(r[h["кредит"] + 1])
    return res


def read_statements(paths):
    """{месяц: [поступления, списания]} по всем файлам выписок."""
    res = collections.defaultdict(lambda: [0, 0])
    for p in paths:
        rows = [_pad(r, 10) for r in sheet_rows(p)]
        if not rows:
            continue
        names = [str(x).strip().lower().replace("ё", "е") if isinstance(x, str) else "" for x in rows[0]]
        try:
            ci = names.index("дата")
            pi = next(i for i, n in enumerate(names) if n in ("поступление", "приход"))
            si = next(i for i, n in enumerate(names) if n in ("списание", "расход"))
        except (ValueError, StopIteration):
            raise ValueError("в выписке нет колонок «Дата», «Поступление», «Списание»")
        for r in rows[1:]:
            d = parse_date(r[ci])
            if d is None:
                continue
            res["%04d-%02d" % (d.year, d.month)][0] += _num(r[pi])
            res["%04d-%02d" % (d.year, d.month)][1] += _num(r[si])
    return res


def read_analysis(path, articles=False):
    """(по корр. счетам {счёт: [Дебет, Кредит]}, по статьям {ключ: [Дебет, Кредит]}, имена статей)."""
    rows = list(sheet_rows(path, cells=True))
    vals = [_pad([c.value for c in r], 6) for r in rows]
    h = _header_cols(vals, ("дебет", "кредит"))
    if not h:
        raise ValueError("в анализе счёта нет колонок «Дебет» и «Кредит»")
    d_i, k_i = h["дебет"], h["кредит"]
    c_i = d_i - 1
    by_corr = collections.defaultdict(lambda: [0, 0])
    sections = []   # (индекс строки, отступ, имя)
    for i, (r, v) in enumerate(zip(rows, vals)):
        corr = v[c_i]
        if isinstance(corr, str) and re.match(r"^\d{2}(\.\w+)*$", corr.strip()):
            k = first_level(corr.strip())
            by_corr[k][0] += _num(v[d_i])
            by_corr[k][1] += _num(v[k_i])
        elif isinstance(corr, str) and corr.strip().lower() == "начальное сальдо" and isinstance(v[0], str) and v[0].strip():
            al = getattr(r[0], "alignment", None)
            sections.append((i, int(getattr(al, "indent", 0) or 0), v[0].strip()))
    by_art, names = collections.defaultdict(lambda: [0, 0]), {}
    if articles and sections:
        deepest = max(s[1] for s in sections)
        bounds = [s[0] for s in sections] + [len(rows)]
        for j, (start, indent, name) in enumerate(sections):
            if indent != deepest:
                continue
            key = norm_name(name)
            names.setdefault(key, name)
            for i in range(start + 1, bounds[j + 1]):
                corr = vals[i][c_i]
                if isinstance(corr, str) and re.match(r"^\d{2}(\.\w+)*$", corr.strip()):
                    by_art[key][0] += _num(vals[i][d_i])
                    by_art[key][1] += _num(vals[i][k_i])
    return by_corr, by_art, names


# ---------------------------------------------------------------- сверка ---------------------------------------------------

class Diff:
    def __init__(self, check, key, period, field, diff, label=None):
        self.check, self.key, self.period, self.field, self.diff, self.label = check, key, period, field, diff, label

    def ident(self):
        return (self.check, self.key, self.period, self.field, self.diff)


def _cmp(out, stats, check, key, period, field, journal, report, label=None):
    stats[check] += 1
    if journal != report:
        out.append(Diff(check, key, period, field, journal - report, label))


def c1(led, osv_by_year, stats):
    out = []
    for year, osv in sorted(osv_by_year.items()):
        j = led.accounts_year(year)
        for acc in sorted(set(osv) | {a for a in j if a in PLAN}):
            v = osv.get(acc, [0] * 6)
            jv = j.get(acc, [0, 0, 0, 0])
            for field, jx, rx in (("начало", jv[0], v[0] - v[1]), ("оборот Дт", jv[1], v[2]), ("оборот Кт", jv[2], v[3]), ("конец", jv[3], v[4] - v[5])):
                _cmp(out, stats, "С1", acc, str(year), field, jx, rx)
    return out


def c2(led, years, card_by_year, stm, stats):
    out = []
    for year in years:
        jd, jk = led.month51(year)
        card = card_by_year[year]
        for m in sorted({"%04d-%02d" % (year, i) for i in range(1, 13)}):
            for field, jx, ci, si in (("поступления", jd[m], 0, 0), ("списания", jk[m], 1, 1)):
                _cmp(out, stats, "С2а", "карточка 51", m, field, jx, card[m][ci] if m in card else 0)
                _cmp(out, stats, "С2б", "выписка", m, field, jx, stm[m][si] if m in stm else 0)
    return out


def c34(led, check, acc, year, by_corr, by_art, names_art, stats):
    out = []
    j = led.corr(acc, year)
    for corr in sorted(set(j) | set(by_corr)):
        jv = j.get(corr, [0, 0]); rv = by_corr.get(corr, [0, 0])
        _cmp(out, stats, check, "корр.сч. " + corr, str(year), "Дебет", jv[0], rv[0])
        _cmp(out, stats, check, "корр.сч. " + corr, str(year), "Кредит", jv[1], rv[1])
    if by_art is not None:
        ja, jn = led.articles(acc, year)
        for key in sorted(set(ja) | set(by_art)):
            jv = ja.get(key, [0, 0]); rv = by_art.get(key, [0, 0])
            label = jn.get(key) or names_art.get(key) or key
            _cmp(out, stats, check, "статья " + label, str(year), "Дебет", jv[0], rv[0], label)
            _cmp(out, stats, check, "статья " + label, str(year), "Кредит", jv[1], rv[1], label)
    return out


def c5(led, acc, year, osv_cp, stats):
    out = []
    j = led.counterparties(acc, year)
    for key in sorted(set(j) | set(osv_cp)):
        jv = j.get(key, [0, 0, 0, 0]); v = osv_cp.get(key, [0] * 6)
        label = "%s %s" % (acc, "cp:" + hashlib.sha256(key.encode("utf-8")).hexdigest()[:8])
        for field, jx, rx in (("начало", jv[0], v[0] - v[1]), ("оборот Дт", jv[1], v[2]), ("оборот Кт", jv[2], v[3]), ("конец", jv[3], v[4] - v[5])):
            _cmp(out, stats, "С5", label, str(year), field, jx, rx)
    return out


def load_exceptions(path, err):
    """Список исключений; пустой список, если файла нет. Исключение без причины это ошибка файла (ValueError)."""
    if not path or not os.path.exists(path):
        return []
    with io.open(path, encoding="utf-8") as fh:
        data = json.load(fh)
    res = []
    for i, x in enumerate(data.get("exceptions", []), 1):
        for k in ("check", "key", "period", "field", "diff_kopecks", "reason"):
            if k not in x:
                raise ValueError("в исключении %d нет поля %s" % (i, k))
        if not isinstance(x["diff_kopecks"], int) or isinstance(x["diff_kopecks"], bool):
            raise ValueError("в исключении %d сумма должна быть целым числом копеек" % i)
        if not str(x["reason"]).strip() or str(x["reason"]).strip().upper() == "TODO":
            raise ValueError("в исключении %d нет причины" % i)
        res.append(x)
    return res


def apply_exceptions(diffs, exceptions):
    """(непринятые расхождения, принятые [(Diff, причина)], не сработавшие исключения). Совпадение только точное, до копейки."""
    used = set()
    accepted, rejected = [], []
    index = {}
    for i, x in enumerate(exceptions):
        index.setdefault((x["check"], x["key"], x["period"], x["field"], x["diff_kopecks"]), []).append(i)
    for d in diffs:
        slot = [i for i in index.get(d.ident(), []) if i not in used]
        if slot:
            used.add(slot[0])
            accepted.append((d, exceptions[slot[0]]["reason"]))
        else:
            rejected.append(d)
    unused = [x for i, x in enumerate(exceptions) if i not in used]
    return rejected, accepted, unused


def exceptions_skeleton(diffs):
    return json.dumps({"version": 1, "exceptions": [
        {"check": d.check, "key": d.key, "period": d.period, "field": d.field, "diff_kopecks": d.diff, "reason": "TODO"} for d in diffs]},
        ensure_ascii=False, indent=1) + "\n"


def collect_inputs(directory, years):
    """Пути файлов сверки по годам; ValueError с понятным текстом, если файла нет."""
    def pick(pat, what):
        p = find_file(directory, pat)
        if not p:
            raise ValueError("нет файла: " + what)
        return p
    j = {}
    for y in years:
        yy = "%02d" % (y % 100)
        j[y] = {
            "osv": pick(r"^осв %s ?\.xlsx$" % yy, "ОСВ по всем счетам %d" % y),
            "osv60": pick(r"^60 %s ?\.xlsx$" % yy, "ОСВ 60 %d" % y), "osv62": pick(r"^62 %s ?\.xlsx$" % yy, "ОСВ 62 %d" % y),
            "card51": pick(r"^51 %s ?\.xlsx$" % yy, "карточка 51 %d" % y), "stm": pick(r"^выписки %s ?\.xlsx$" % yy, "выписки %d" % y),
            "a44": pick(r"^анализ 44 %s ?\.xlsx$" % yy, "анализ 44 %d" % y), "a90": pick(r"^90 %s ?\.xlsx$" % yy, "анализ 90 %d" % y),
        }
    return j


def reconcile(entries, directory, years, exceptions):
    files = collect_inputs(directory, years)
    led = Ledger(entries)
    stats = collections.Counter()
    diffs = []
    osv = {y: read_osv_accounts(files[y]["osv"]) for y in years}
    diffs += c1(led, osv, stats)
    card = {y: read_card51(files[y]["card51"]) for y in years}
    stm = read_statements([files[y]["stm"] for y in years])
    diffs += c2(led, years, card, stm, stats)
    for y in years:
        bc, _, _ = read_analysis(files[y]["a90"])
        diffs += c34(led, "С3", "90", y, bc, None, {}, stats)
        bc, ba, names = read_analysis(files[y]["a44"], articles=True)
        diffs += c34(led, "С4", "44", y, bc, ba, names, stats)
        diffs += c5(led, "60", y, read_osv_counterparties(files[y]["osv60"]), stats)
        diffs += c5(led, "62", y, read_osv_counterparties(files[y]["osv62"]), stats)
    rejected, accepted, unused = apply_exceptions(diffs, exceptions)
    return diffs, rejected, accepted, unused, stats


def reconcile_report(parse_text, years, diffs, rejected, accepted, unused, stats, ledger_sha=None, ledger_rows=0):
    L = ["# Сверка журнала проводок с отчётами 1С", "", SET_NOTE, "",
         "Источник: 1С:Бухгалтерия предприятия ред. 3.0 (3.0.212.9), платформа 8.5.1.1602. Годы: %s. Журнал минус отчёт 1С, в рублях; допуска нет." % ", ".join(map(str, years)), ""]
    if ledger_sha:
        L += ["Книга проводок: sha256 %s, строк %d" % (ledger_sha, ledger_rows), ""]
    if parse_text:
        L += [parse_text, ""]
    names = {"С1": "остатки и обороты по счетам (журнал и ОСВ)", "С2а": "счёт 51 по месяцам (журнал и карточка 51)", "С2б": "счёт 51 по месяцам (журнал и выписки)",
            "С3": "счёт 90 по корр. счетам (журнал и анализ 90)", "С4": "счёт 44 по корр. счетам и статьям (журнал и анализ 44)",
            "С5": "счета 60 и 62 по контрагентам (журнал и ОСВ 60, 62; контрагенты псевдонимами)"}
    bad = collections.Counter(d.check for d in diffs)
    for k in ("С1", "С2а", "С2б", "С3", "С4", "С5"):
        L.append("- %s %s: сравнено значений %d, расхождений %d" % (k, names[k], stats[k], bad[k]))
    L += ["", "## Принятые исключения (%d)" % len(accepted)]
    for d, why in accepted:
        L.append("- [ИСКЛЮЧЕНИЕ] %s | %s | %s | %s | %s ₽ (%d коп.) | причина: %s" % (d.check, d.key, d.period, d.field, rub(d.diff), d.diff, why))
    L += ["", "## Расхождения без исключения (%d)" % len(rejected)]
    for d in rejected:
        L.append("- [РАСХОЖДЕНИЕ] %s | %s | %s | %s | %s ₽ (%d коп.)" % (d.check, d.key, d.period, d.field, rub(d.diff), d.diff))
    L += ["", "## Исключения, которые не сработали (%d)" % len(unused)]
    for x in unused:
        L.append("- [НЕ СРАБОТАЛО] %s | %s | %s | %s | %d коп. | %s" % (x["check"], x["key"], x["period"], x["field"], x["diff_kopecks"], x["reason"]))
    L += ["", "ИТОГ: " + ("сошлось (расхождения только из файла исключений)" if not rejected and not unused else "НЕ СОШЛОСЬ, загрузку останавливать"), ""]
    return "\n".join(L)


# ---------------------------------------------------------------- CLI ------------------------------------------------------

def _years(s):
    return [int(x) for x in s.split(",") if x.strip()]


def cmd_parse(a, out, err):
    d = os.path.expanduser(a.input)
    jp = find_file(d, r"^журнал")
    if not jp:
        err.write("в каталоге ввода нет файла журнала проводок\n")
        return 2
    try:
        entries, stats = read_journal(jp)
    except ValueError as e:
        err.write("%s\n" % e)
        return 2
    txt = parse_report_text(stats, entries)
    out.write(txt)
    if parse_failed(stats):
        err.write("разбор журнала нашёл строки, которые нельзя разобрать; книга не записана\n")
        return 3
    write_ledger(entries, os.path.expanduser(a.ledger))
    return 0


def cmd_reconcile(a, out, err, parse_text=""):
    ledger = os.path.expanduser(a.ledger)
    if not os.path.exists(ledger):
        err.write("нет книги проводок: сначала parse\n")
        return 2
    years = _years(a.years)
    try:
        exc = load_exceptions(os.path.expanduser(a.exceptions) if a.exceptions else None, err)
        diffs, rejected, accepted, unused, stats = reconcile(load_ledger(ledger), os.path.expanduser(a.input), years, exc)
    except (ValueError, KeyError, json.JSONDecodeError) as e:
        err.write("ошибка сверки: %s\n" % e)
        return 2
    with io.open(ledger, "rb") as fh:
        sha = hashlib.sha256(fh.read()).hexdigest()
    text = reconcile_report(parse_text, years, diffs, rejected, accepted, unused, stats, sha, len(load_ledger(ledger)))
    write_private(os.path.expanduser(a.report), text)
    if a.emit_exceptions:
        write_private(os.path.expanduser(a.emit_exceptions), exceptions_skeleton(rejected))
    out.write("сверка: сравнено %d значений, расхождений %d, принято исключений %d, непринятых %d, не сработавших исключений %d\n" % (
        sum(stats.values()), len(diffs), len(accepted), len(rejected), len(unused)))
    return 1 if rejected or unused else 0


def main(argv=None, out=None, err=None):
    out, err = out or sys.stdout, err or sys.stderr
    ap = argparse.ArgumentParser(description="Импорт тестовых данных 1С: разбор журнала и сверка")
    ap.add_argument("command", choices=("parse", "reconcile", "run"))
    ap.add_argument("--input", default="~/ClientData/1c_export/client_a")
    ap.add_argument("--ledger", default=DEFAULT_WORK + "/ledger.jsonl")
    ap.add_argument("--exceptions", default=DEFAULT_WORK + "/exceptions.json")
    ap.add_argument("--report", default=DEFAULT_WORK + "/recon_report.md")
    ap.add_argument("--emit-exceptions", default=None, help="записать непринятые расхождения заготовкой файла исключений (причина TODO)")
    ap.add_argument("--years", default="2023,2024")
    a = ap.parse_args(argv)
    if openpyxl is None:
        err.write("нужен openpyxl: pip install -r backend/tools/profile1c/requirements.txt\n")
        return 2
    paths = [os.path.expanduser(p) for p in (a.input, a.ledger, a.report) + ((a.exceptions,) if a.exceptions else ()) + ((a.emit_exceptions,) if a.emit_exceptions else ())]
    if not os.path.isdir(os.path.expanduser(a.input)):
        err.write("каталог ввода не найден\n")
        return 2
    if not check_paths(paths, err):
        return 2
    if a.command == "parse":
        return cmd_parse(a, out, err)
    if a.command == "reconcile":
        return cmd_reconcile(a, out, err)
    buf = io.StringIO()
    code = cmd_parse(a, buf, err)
    out.write(buf.getvalue())
    return code if code else cmd_reconcile(a, out, err, parse_text=buf.getvalue())


if __name__ == "__main__":
    sys.exit(main())
