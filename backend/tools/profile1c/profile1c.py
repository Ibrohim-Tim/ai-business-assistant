#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Профайлер выгрузок 1С (.xlsx): структура файлов без данных.

Запуск (из любого каталога):
    python3 backend/tools/profile1c/profile1c.py [--input ~/ClientData/1c_export] [--output ~/ClientData/profile]

Читает .xlsx только на чтение (openpyxl read_only, исходные файлы не изменяются), пишет profile.json и profile.md в каталог
вывода. Каталоги ввода и вывода обязаны лежать ВНЕ репозитория: иначе остановка с кодом 2.

В профиль попадает только то, что собрано по белому списку: счётчики, номера строк и колонок, типы значений, адреса объединённых
ячеек, уровни группировки, минимум и максимум дат, метка типа отчёта, названия колонок (после маски) и коды счетов (по строгой
регулярке из колонок со счетами). Организации, контрагентов, ИНН, ФИО и суммы в профиле нет: заголовок отчёта в профиль не идёт,
вместо него метки («организация», «содержит ИНН»). Имена подпапок заменяются метками client_a, client_b…; архивы и .DS_Store
игнорируются, их имён нигде нет.

Последний барьер перед записью: все строковые значения ячеек, кроме заголовков колонок и кодов счетов, собираются в памяти, и ни
одно из слов или значений не должно встретиться в профиле; профиль проверяется регулярками (10 и 12 цифр, кавычки, ФИО, суммы).
Нашлось что-то — файлы не пишутся, код выхода 3, печатаются только счётчики.

Код выхода: 0 готово, 2 ошибка запуска (нет openpyxl, путь внутри репозитория, нет каталога), 3 барьер не пропустил профиль.
"""
import argparse
import collections
import datetime
import io
import itertools
import json
import os
import re
import subprocess
import sys
import zipfile
import xml.etree.ElementTree as ET

try:
    import openpyxl
except ImportError:  # pragma: no cover - сообщение для владельца
    openpyxl = None

DEFAULT_INPUT = "~/ClientData/1c_export"
DEFAULT_OUTPUT = "~/ClientData/profile"
BUFFER_ROWS = 80          # сколько первых строк листа читается, чтобы найти строку заголовка колонок
MAX_HEADER_ROWS = 3       # строк в многоуровневом заголовке колонок
NAME_LIMIT = 80           # длиннее названия колонки обрезаются
DISTINCT_CAP = 50         # различных значений текстовой колонки считаем до этого числа
ACCOUNT_CAP = 300
SIDE_CAP = 5

# ---------------------------------------------------------------- метки (то, что инструмент пишет сам) -------------------------

PH_NAME, PH_ORG, PH_FIO = "<название>", "<орг>", "<фио>"
PH_INN, PH_SUM, PH_NUM = "<инн>", "<сумма>", "<число>"
PH_TEL, PH_MAIL = "<телефон>", "<почта>"
HIDDEN = "<скрыто>"

T_NUM, T_DATE, T_TEXT, T_BOOL = "число", "дата", "текст", "логическое"
T_DATE_S, T_NUM_S, T_ACC, T_TIME = "дата (строкой)", "число (строкой)", "код счёта (строкой)", "время"

R_JOURNAL, R_OSV, R_CARD, R_ANALYSIS = "журнал проводок", "ОСВ", "карточка счёта", "анализ счёта"
R_BANK, R_BANK_COLS, R_UNKNOWN = "банковская выписка", "банковская выписка (по колонкам)", "не определён"
R_JOURNAL_COLS = "журнал проводок (по колонкам)"
REPORT_TYPES = (R_JOURNAL, R_JOURNAL_COLS, R_OSV, R_CARD, R_ANALYSIS, R_BANK, R_BANK_COLS, R_UNKNOWN)

K_TITLE, K_ORG, K_INN, K_PARAMS, K_PERIOD, K_OTHER, K_EMPTY = (
    "заголовок отчёта", "организация", "содержит ИНН", "параметры отбора", "период", "прочее", "пусто")
TITLE_KINDS = (K_TITLE, K_ORG, K_INN, K_PARAMS, K_PERIOD, K_OTHER, K_EMPTY)

S_SEPARATE, S_SIDE, S_SIGNED, S_UNKNOWN, S_EXCLUSIVE = (
    "раздельные колонки дебета и кредита", "сумма и колонка стороны", "знак суммы", "не определено",
    "две колонки сумм, заполняемые поочерёдно")
SCHEMES = (S_SEPARATE, S_SIDE, S_SIGNED, S_UNKNOWN, S_EXCLUSIVE)

NO_NAME = "<без названия>"
STATES = ("visible", "hidden", "veryHidden")

# слова заголовков колонок и отчётов 1С (нижний регистр, ё как е): их маска не трогает, барьер от них не срабатывает
VOCAB = frozenset("""
дебет кредит дт кт счет сч сальдо начало конец периода период оборот обороты оборотов документ дата сумма суммы содержание
субконто подразделение подразделения склад склады организация организации контрагент контрагенты договор договоры номенклатура
количество кол валюта валютная показатель бу ну пр вр остаток остатки итого всего аналитика корреспондирующий корр вид операции
операция назначение платежа платеж плательщик получатель поступило списано приход расход банк бик инн кпп номер текущее
текущий конечное начальное статья статьи расходов доходов затрат затраты доходы расходы прочие основной основное средства
средство товары товаров услуг услуги материалов материалы прибыль убыток выручка выручки себестоимость продажи продаж
журнал проводок карточка анализ ведомость оборотно сальдовая выписка выписки банковская банковский по за на от до и в с из для
не или все всем счетам счету счета счету год месяц квартал валюте руб рублях рубли ндс налог налоги зарплата
оплата оплаты расчеты расчет расчетов расчетный расчетные кассы касса кассовый приходный расходный ордер
вал нал безнал вид движения движение статья тип дн кт дт ед изм единица измерения цена цены
основание комментарий примечание наименование код ставка ответственный отдел партия серия характеристика статус курс
группа категория способ размер объем уровень итог оборот остаток проводка проводки аналитический
поступление поступления списание списания зачисление зачисления снятие показатель показатели
""".split())
_VOCAB_STEMS = tuple(sorted(w for w in VOCAB if len(w) >= 5))


def in_vocab(word):
    w = word.lower().replace("ё", "е")
    return w in VOCAB or any(w.startswith(v) for v in _VOCAB_STEMS)

_REPORT_WORDS = (
    ("журнал проводок", R_JOURNAL), ("журнал операций", R_JOURNAL),
    ("оборотно-сальдовая", R_OSV), ("оборотно сальдовая", R_OSV),
    ("карточка счета", R_CARD), ("карточка счёта", R_CARD),
    ("анализ счета", R_ANALYSIS), ("анализ счёта", R_ANALYSIS),
    ("банковская выписка", R_BANK), ("выписка банка", R_BANK), ("банковские выписки", R_BANK),
)
_HEADER_STEMS = (
    "дебет", "кредит", "сальдо", "оборот", "документ", "период", "дата", "счет", "счёт", "сумма", "субконто", "содержание",
    "аналитик", "показатель", "количество", "поступило", "списано", "плательщик", "получатель", "назначение", "приход",
    "расход", "подраздел", "склад", "контрагент", "организац", "номенклатур", "договор", "валюта", "номер", "остаток", "банк", "бик",
)
_SIDE_ALLOWED = frozenset(["дебет", "кредит", "дт", "кт", "д", "к", "приход", "расход", "поступление", "списание", "debit", "credit", "+", "-"])

PLAN_FIRST_LEVEL = frozenset("""
01 02 03 04 05 07 08 09 10 11 14 15 16 19 20 21 23 25 26 28 29 40 41 42 43 44 45 46 50 51 52 55 57 58 59 60 62 63 66 67 68 69
70 71 73 75 76 77 79 80 81 82 83 84 86 90 91 94 96 97 98 99
""".split())
ACCOUNT_RE = re.compile(r"^(\d{2})(\.\d{1,2}){0,2}$")
TITLE_ACCOUNT_RE = re.compile(r"сч[её]т[а-я]*\s+(\d{2}(?:\.\d{1,2}){0,2})(?!\d)", re.I)


def is_account_code(s):
    m = ACCOUNT_RE.match(s)
    return bool(m) and (m.group(1) in PLAN_FIRST_LEVEL) and not _looks_like_date(s)


def _looks_like_date(s):
    m = re.match(r"^(\d{2})\.(\d{2})\.(\d{2})$", s)
    return bool(m) and 1 <= int(m.group(1)) <= 31 and 1 <= int(m.group(2)) <= 12


# ---------------------------------------------------------------- маска текста ----------------------------------------------

_CAP = r"[А-ЯЁ][а-яё]{1,}(?:-[А-ЯЁ][а-яё]+)?"
_CAPS = r"[А-ЯЁ]{3,}(?:-[А-ЯЁ]{2,})?"
_QUOTED = re.compile(r"«[^»]*»|“[^”]*”|„[^“”]*[“”]|\"[^\"]*\"")
_QUOTE_TAIL = re.compile(r"[«“„\"][^»”\"]*$")
_ORG = re.compile(
    r"(?<![А-Яа-яЁёA-Za-z])(?:ООО|ОАО|ЗАО|ПАО|АО|НКО|ГУП|МУП|ФГУП|КФХ|ТОО|АНО|ИП|ОП)(?![А-Яа-яЁёA-Za-z])"
    r"(?:\s+(?:<название>|[А-ЯЁA-Z][\wЁё-]*)){0,3}"
    r"|(?i:общество\s+с\s+ограниченной\s+ответственностью|индивидуальн\w+\s+предпринимател\w+)(?:\s+(?:<название>|[А-ЯЁ][а-яё]+)){0,3}")
_MAIL = re.compile(r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+")
_FIO_INITIALS_AFTER = re.compile(r"(?<![А-Яа-яЁё])" + _CAP + r"\s+[А-ЯЁ]\.\s?(?:[А-ЯЁ]\.)?")
_FIO_INITIALS_BEFORE = re.compile(r"(?<![А-Яа-яЁё])[А-ЯЁ]\.\s?(?:[А-ЯЁ]\.)?\s*" + _CAP + r"(?![а-яё])")
_FIO_RUN = re.compile(r"(?<![А-Яа-яЁё-])(?:" + _CAP + "|" + _CAPS + r")(?:\s+(?:" + _CAP + "|" + _CAPS + r")){1,2}(?![А-Яа-яЁё])")
_FIO_PATRONYMIC = re.compile(r"(?<![А-Яа-яЁё])[А-ЯЁ][а-яё]+(?:ович|евич|ьич|овна|евна|ична|инична|оглы|кызы)(?![а-яё])")
_FIO_SURNAME = re.compile(r"(?<![А-Яа-яЁё])[А-ЯЁ][а-яё]{3,}(?:ов|ова|ев|ева|ёв|ёва|ин|ина|ский|ская|цкий|цкая|енко|юк|ук|ян|дзе)(?![А-Яа-яЁё])")
_PHONE = re.compile(r"(?<![\d.,])(?:\+\d[\d\-\s()]{8,}\d|8[\s-]?\(?\d{3}\)?[\s-]?\d{3}[\s-]?\d{2}[\s-]?\d{2}|\(\d{3,5}\)[\d\-\s]{5,}\d)")
_NUM = re.compile(
    r"(?<![\d.,])(?:(?P<date>\d{1,2}\.\d{1,2}\.\d{2,4})"
    r"|(?P<grp>\d{1,3}(?:[ \u00a0\u202f]\d{3})+(?:[.,]\d+)?)"
    r"|(?P<dec>\d+[.,]\d+)"
    r"|(?P<int>\d+))(?!\d)")


def norm_word(w):
    return w.lower().replace("ё", "е")


def _only_vocab(run):
    return all(in_vocab(w) for w in re.split(r"[\s-]+", run) if w)


def _mask_numbers(s):
    def repl(m):
        tok = m.group(0)
        if m.group("date"):
            return tok
        if m.group("grp"):
            return PH_SUM
        if m.group("dec"):
            return tok if is_account_code(tok) else PH_SUM
        digits = tok
        if len(digits) in (10, 12):
            return PH_INN
        if len(digits) >= 5:
            return PH_NUM
        if len(digits) == 4 and not (1900 <= int(digits) <= 2099):
            return PH_NUM
        return tok
    return _NUM.sub(repl, s)


def mask_text(s, limit=NAME_LIMIT):
    """Маска любой строки, которая может попасть в профиль: названия, имена листов и файлов."""
    s = str(s)
    s = _QUOTED.sub(PH_NAME, s)
    s = _QUOTE_TAIL.sub(PH_NAME, s)
    s = _ORG.sub(PH_ORG, s)
    s = _MAIL.sub(PH_MAIL, s)
    s = _FIO_INITIALS_AFTER.sub(PH_FIO, s)
    s = _FIO_INITIALS_BEFORE.sub(PH_FIO, s)
    s = _FIO_PATRONYMIC.sub(PH_FIO, s)
    s = _FIO_RUN.sub(lambda m: m.group(0) if _only_vocab(m.group(0)) else PH_FIO, s)
    s = _FIO_SURNAME.sub(lambda m: m.group(0) if in_vocab(m.group(0)) else PH_FIO, s)
    s = _PHONE.sub(PH_TEL, s)
    s = _mask_numbers(s)
    s = " ".join(s.split())
    if len(s) > limit:
        s = s[:limit].rstrip() + "…"
    return s


# ---------------------------------------------------------------- значения ячеек -------------------------------------------

_DATE_STR = re.compile(r"^(\d{2})\.(\d{2})\.(\d{4})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?)?$")
_NUM_STR = re.compile(r"^-?\d{1,3}(?:[ \u00a0\u202f]\d{3})*(?:,\d+)?$|^-?\d+(?:[.,]\d+)?$")


def parse_date_str(s):
    m = _DATE_STR.match(s.strip())
    if not m:
        return None
    try:
        return datetime.date(int(m.group(3)), int(m.group(2)), int(m.group(1)))
    except ValueError:
        return None


def classify(v):
    """(тип, дата|None). Само значение дальше не передаётся."""
    if v is None:
        return None, None
    if isinstance(v, bool):
        return T_BOOL, None
    if isinstance(v, (int, float)):
        return T_NUM, None
    if isinstance(v, datetime.datetime):
        return T_DATE, v.date()
    if isinstance(v, datetime.date):
        return T_DATE, v
    if isinstance(v, datetime.time):
        return T_TIME, None
    if isinstance(v, str):
        s = v.strip()
        if not s:
            return None, None
        d = parse_date_str(s)
        if d is not None:
            return T_DATE_S, d
        if ACCOUNT_RE.match(s) and is_account_code(s):
            return T_ACC, None
        if _NUM_STR.match(s):
            return T_NUM_S, None
        return T_TEXT, None
    try:
        from decimal import Decimal
        if isinstance(v, Decimal):
            return T_NUM, None
    except Exception:  # pragma: no cover
        pass
    return T_TEXT, None


def is_empty(v):
    return v is None or (isinstance(v, str) and not v.strip())


def has_stem(text, stems):
    t = text.lower().replace("ё", "е")
    return sum(1 for s in stems if s.replace("ё", "е") in t)


# ---------------------------------------------------------------- пути и метки ---------------------------------------------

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


def discover(input_dir):
    """Список (путь, метка) для .xlsx и счётчики пропущенного. Реальные имена каталогов в метках не используются."""
    ignored = collections.Counter()
    top_dirs = {}
    sub_dirs = {}
    found = []
    for dp, dn, fn in os.walk(input_dir):
        dn.sort()
        rel = os.path.relpath(dp, input_dir)
        parts = [] if rel == "." else rel.split(os.sep)
        labels = []
        for i, part in enumerate(parts):
            table = top_dirs if i == 0 else sub_dirs
            if part not in table:
                table[part] = ("client_%s" % chr(97 + len(table))) if i == 0 else ("dir_%d" % (len(table) + 1))
            labels.append(table[part])
        for f in sorted(fn):
            low = f.lower()
            if f.startswith("~$") or f == ".DS_Store":
                ignored["служебные"] += 1
            elif low.endswith(".xlsx"):
                found.append((os.path.join(dp, f), labels, f))
            elif low.endswith(".zip"):
                ignored["архивы"] += 1
            else:
                ignored["прочие"] += 1
    real_names = list(top_dirs) + list(sub_dirs)
    out = []
    for path, labels, fname in found:
        name = fname
        for real in real_names:
            if real and real.lower() in name.lower():
                name = re.sub(re.escape(real), "client_x", name, flags=re.I)
        out.append((path, "/".join(labels + [mask_text(name, 120)])))
    out.sort(key=lambda t: t[1])
    return out, dict(ignored)


# ---------------------------------------------------------------- XML-проход: объединения и группировка --------------------

def _ln(tag):
    return tag.rsplit("}", 1)[-1]


def _col_to_num(letters):
    n = 0
    for ch in letters:
        n = n * 26 + (ord(ch) - 64)
    return n


_REF = re.compile(r"^([A-Z]+)(\d+)(?::([A-Z]+)(\d+))?$")


def sheet_parts(zf):
    """{имя листа: путь части в архиве}"""
    wb = ET.fromstring(zf.read("xl/workbook.xml"))
    rels = ET.fromstring(zf.read("xl/_rels/workbook.xml.rels"))
    targets = {r.get("Id"): r.get("Target") for r in rels if _ln(r.tag) == "Relationship"}
    out = {}
    for el in wb.iter():
        if _ln(el.tag) == "sheet":
            rid = None
            for k, v in el.attrib.items():
                if k.endswith("}id") or k == "id":
                    rid = v
            t = targets.get(rid)
            if t:
                t = t.lstrip("/")
                out[el.get("name")] = t if t.startswith("xl/") else "xl/" + t
    return out


def read_structure(zf, part):
    """Объединённые ячейки, уровни группировки и скрытые строки одного листа (потоково, без значений ячеек)."""
    merges, outline, hidden, collapsed = [], collections.Counter(), 0, 0
    with zf.open(part) as fh:
        for _ev, el in ET.iterparse(fh, events=("end",)):
            tag = _ln(el.tag)
            if tag == "row":
                lvl = int(el.get("outlineLevel") or 0)
                if lvl:
                    outline[lvl] += 1
                if el.get("hidden") in ("1", "true"):
                    hidden += 1
                if el.get("collapsed") in ("1", "true"):
                    collapsed += 1
                el.clear()
            elif tag == "mergeCell":
                m = _REF.match(el.get("ref") or "")
                if m and m.group(3):
                    merges.append((int(m.group(2)), _col_to_num(m.group(1)), int(m.group(4)), _col_to_num(m.group(3))))
                el.clear()
    return {"merges": merges, "outline": outline, "hidden_rows": hidden, "collapsed": collapsed}


# ---------------------------------------------------------------- сбор значений для барьера --------------------------------

class DataSeen:
    """Все строковые значения ячеек (кроме заголовков колонок и кодов счетов): только в памяти, в профиль не идут."""

    def __init__(self):
        self.words = set()
        self.values = set()

    def add(self, v):
        if not isinstance(v, str):
            return
        s = v.strip()
        if len(s) < 4 or is_account_code(s):
            return
        low = norm_word(s)
        self.values.add(low)
        for w in re.findall(r"[а-яеa-z]{4,}", low):
            self.words.add(w)


def title_kind(text):
    low = text.lower().replace("ё", "е")
    if not low.strip():
        return K_EMPTY
    if re.search(r"(?<!\d)(\d{10}|\d{12})(?!\d)", text) or "инн" in low:
        return K_INN
    for key, _t in _REPORT_WORDS:
        if key.replace("ё", "е") in low:
            return K_TITLE
    if re.search(r"отбор|параметры|выводимые данные|группировк", low):
        return K_PARAMS
    if re.search(r"организац|ооо|ип |ао |«|\"", low):
        return K_ORG
    if re.search(r"\bза\s+\d{4}|период|\bс\s+\d{2}\.\d{2}", low):
        return K_PERIOD
    return K_OTHER


def detect_report_type(title_text, sheet_hint, columns_text):
    low = (title_text + " " + sheet_hint).lower().replace("ё", "е")
    for key, t in _REPORT_WORDS:
        if key.replace("ё", "е") in low:
            return t, [key.replace("ё", "е")]
    if re.search(r"\bосв\b", low):
        return R_OSV, ["осв"]
    if "выписк" in low:
        return R_BANK, ["выписк"]
    cols = columns_text.lower().replace("ё", "е")
    if "счет дт" in cols and "счет кт" in cols:
        return R_JOURNAL_COLS, ["счет дт", "счет кт"]
    sig = [k for k in ("плательщик", "получатель", "назначение платежа", "поступило", "списано", "поступление", "списание",
                       "бик", "банковский счет") if k in cols]
    if len(sig) >= 2:
        return R_BANK_COLS, sig
    return R_UNKNOWN, []


# ---------------------------------------------------------------- профиль одного листа ------------------------------------

def _row_number(cells, fallback):
    for c in cells:
        r = getattr(c, "row", None)
        if r:
            return r
    return fallback


def _find_header(buffer):
    """(индекс первой строки заголовка, число строк) или None. buffer: список (номер строки, значения, ячейки)."""
    def stats(vals):
        ne = [v for v in vals if not is_empty(v)]
        strs = [v for v in ne if isinstance(v, str)]
        kw = sum(1 for v in strs if has_stem(v, _HEADER_STEMS))
        return len(ne), len(strs), kw

    start = None
    for i, (_rn, vals, _c) in enumerate(buffer):
        n, s, kw = stats(vals)
        if n >= 3 and s == n and kw >= 2:
            start = i
            break
    if start is None:
        for i, (_rn, vals, _c) in enumerate(buffer[:-1]):
            n, s, kw = stats(vals)
            nxt = buffer[i + 1][1]
            if n >= 3 and s == n and kw >= 1 and any(not is_empty(v) and not isinstance(v, str) for v in nxt):
                start = i
                break
    if start is None:
        return None
    length = 1
    while length < MAX_HEADER_ROWS and start + length < len(buffer):
        n, s, kw = stats(buffer[start + length][1])
        if n >= 1 and s == n and kw >= 1:
            length += 1
        else:
            break
    return start, length


def _column_names(rows):
    """Названия колонок из 1–3 строк заголовка; верхние уровни протягиваются вправо только над непустыми нижними ячейками."""
    width = max((len(r) for r in rows), default=0)
    names = []
    for j in range(width):
        parts = []
        for k, r in enumerate(rows):
            v = r[j] if j < len(r) else None
            if is_empty(v) and k < len(rows) - 1:
                lower_has = any(j < len(rr) and not is_empty(rr[j]) for rr in rows[k + 1:])
                if lower_has:
                    for jj in range(j - 1, -1, -1):
                        left = r[jj] if jj < len(r) else None
                        if not is_empty(left):
                            v = left
                            break
            if not is_empty(v):
                t = str(v).strip()
                if not parts or parts[-1] != t:
                    parts.append(t)
        names.append(" / ".join(parts))
    while names and not names[-1]:
        names.pop()
    return names


def _letter(i):
    s = ""
    i += 1
    while i:
        i, r = divmod(i - 1, 26)
        s = chr(65 + r) + s
    return s


class ColumnStats:
    def __init__(self):
        self.types = collections.Counter()
        self.negative = False
        self.dmin = None
        self.dmax = None
        self.distinct = set()
        self.distinct_over = False
        self.acc = collections.Counter()
        self.max_len = 0

    def add(self, v):
        t, d = classify(v)
        if t is None:
            return t
        self.types[t] += 1
        if t == T_NUM and v < 0:
            self.negative = True
        if t == T_NUM_S and str(v).strip().startswith("-"):
            self.negative = True
        if d is not None:
            if self.dmin is None or d < self.dmin:
                self.dmin = d
            if self.dmax is None or d > self.dmax:
                self.dmax = d
        if t == T_ACC:
            self.acc[str(v).strip()] += 1
        if t in (T_TEXT, T_ACC):
            s = str(v).strip()
            self.max_len = max(self.max_len, len(s))
            if not self.distinct_over:
                self.distinct.add(s.lower())
                if len(self.distinct) > DISTINCT_CAP:
                    self.distinct_over = True
        return t


def profile_sheet(ws, struct, seen, sheet_index, state):
    try:
        ws.reset_dimensions()
    except Exception:
        pass
    it = iter(ws.iter_rows())
    buffer = []
    counter = 0
    for cells in itertools.islice(it, BUFFER_ROWS):
        counter = _row_number(cells, counter + 1)
        buffer.append((counter, [c.value for c in cells], cells))

    found = _find_header(buffer)
    if found:
        h_start, h_len = found
        header_rows = [buffer[h_start + k][1] for k in range(h_len)]
        names_raw = _column_names(header_rows)
        header_row_no = buffer[h_start][0]
    else:
        h_start, h_len, header_rows, names_raw, header_row_no = None, 0, [], [], None

    # строки до заголовка: только метки и слова для барьера (кроме заголовка отчёта, параметров и периода)
    title_rows, title_text = [], []
    title_dates, title_years = [], set()
    pre = buffer[:h_start] if h_start is not None else buffer[:15]
    for rn, vals, _cells in pre:
        text = " ".join(str(v) for v in vals if not is_empty(v) and isinstance(v, str))
        kind = title_kind(text)
        n_cells = sum(1 for v in vals if not is_empty(v))
        if n_cells:
            title_rows.append({"row": rn, "cells": n_cells, "kind": kind})
        title_text.append(text)
        if kind in (K_TITLE, K_PARAMS, K_PERIOD):  # только даты и годы; сам текст шапки в профиль не идёт
            for m in re.finditer(r"(?<!\d)\d{2}\.\d{2}\.\d{4}(?!\d)", text):
                d = parse_date_str(m.group(0))
                if d is not None:
                    title_dates.append(d)
            for m in re.finditer(r"(?<!\d)((?:19|20)\d{2})(?!\d)", text):
                title_years.add(int(m.group(1)))
        if kind in (K_ORG, K_INN, K_OTHER):
            for v in vals:
                seen.add(v)

    ncols = len(names_raw)
    cols = collections.defaultdict(ColumnStats)
    total_rows = 0
    data_rows = 0
    empty_rows = 0
    last_row = buffer[-1][0] if buffer else 0
    max_col = 0
    hier = {"total": 0, "bold": 0, "indent": collections.Counter(), "acc_depth": collections.Counter()}
    names_for_units = [mask_text(n) if n else NO_NAME for n in names_raw]
    unit_cols = {}
    for j, nm in enumerate(names_for_units):
        low = nm.lower().replace("ё", "е")
        if "подраздел" in low:
            unit_cols[j] = "подразделение"
        elif "склад" in low:
            unit_cols[j] = "склад"
    unit_values = collections.defaultdict(set)
    warehouse_like = set()
    dates_all = [None, None, 0]  # min, max, число дат
    pair_both = collections.Counter()
    numeric_rows = [0, 0]  # строки с числами, из них «широкие» (больше 6 чисел: пары не считаются)

    def consume(rn, vals, cells):
        nonlocal data_rows, empty_rows, max_col
        ne = [(j, v) for j, v in enumerate(vals) if not is_empty(v)]
        if not ne:
            empty_rows += 1
            return
        data_rows += 1
        max_col = max(max_col, ne[-1][0] + 1)
        for j, v in ne:
            t = cols[j].add(v)
            if isinstance(v, str):
                seen.add(v)
                if j in unit_cols:
                    unit_values[j].add(v.strip().lower())
                elif re.search(r"(?<![а-я])склад", v.lower()) and len(v) <= 80:
                    warehouse_like.add(v.strip().lower())
            if t in (T_DATE, T_DATE_S):
                d = classify(v)[1]
                if d is not None:
                    if dates_all[0] is None or d < dates_all[0]:
                        dates_all[0] = d
                    if dates_all[1] is None or d > dates_all[1]:
                        dates_all[1] = d
                    dates_all[2] += 1
        nz = [j for j, v in ne if isinstance(v, (int, float)) and not isinstance(v, bool)]
        if nz:
            numeric_rows[0] += 1
            if len(nz) > 6:
                numeric_rows[1] += 1
            else:
                for a, b in itertools.combinations(nz, 2):
                    pair_both[(a, b)] += 1
        j0, v0 = ne[0]
        if isinstance(v0, str):
            low0 = v0.strip().lower()
            if re.match(r"^(итого|всего)\b", low0):
                hier["total"] += 1
            if is_account_code(v0.strip()):
                hier["acc_depth"][v0.strip().count(".") + 1] += 1
        if j0 < len(cells):
            c0 = cells[j0]
            al = getattr(c0, "alignment", None)
            ind = int(getattr(al, "indent", 0) or 0) if al is not None else 0
            hier["indent"][ind] += 1
            fnt = getattr(c0, "font", None)
            if fnt is not None and getattr(fnt, "b", False):
                hier["bold"] += 1

    skip_until = (h_start + h_len) if h_start is not None else 0
    for idx, (rn, vals, cells) in enumerate(buffer):
        if found and idx < skip_until:
            continue
        consume(rn, vals, cells)
    for cells in it:
        counter = _row_number(cells, last_row + 1)
        last_row = counter
        consume(counter, [c.value for c in cells], cells)
    total_rows = last_row

    # столбцы
    width = max(ncols, max_col)
    col_infos = []
    acc_all = collections.Counter()
    debit_amt, credit_amt, debit_acc, credit_acc, side_cols, signed = [], [], [], [], [], []
    num_filled = {j: (cols[j].types.get(T_NUM, 0) if j in cols else 0) for j in range(width)}
    for j in range(width):
        st = cols.get(j) or ColumnStats()
        raw = names_raw[j] if j < ncols and names_raw[j] else ""
        name = mask_text(raw) if raw else (NO_NAME if not found else NO_NAME)
        low = name.lower().replace("ё", "е")
        types = dict(st.types)
        text_cells = st.types.get(T_TEXT, 0) + st.types.get(T_ACC, 0)
        header_acc = bool(re.search(r"(?<![а-я])сч(ет|\b)|корр", low))
        acc_col = st.types.get(T_ACC, 0) > 0 and (header_acc or (st.types.get(T_ACC, 0) >= 3 and st.types[T_ACC] * 2 >= text_cells))
        if not acc_col and T_ACC in types:
            types[T_NUM_S] = types.get(T_NUM_S, 0) + types.pop(T_ACC)
        if acc_col:
            for code, n in st.acc.items():
                acc_all[code] += n
        info = {"index": j + 1, "letter": _letter(j), "name": name, "filled": sum(st.types.values()), "types": types}
        if st.dmin is not None:
            info["date_min"], info["date_max"] = st.dmin.isoformat(), st.dmax.isoformat()
        if any(k in types for k in (T_NUM, T_NUM_S)):
            info["has_negative"] = st.negative
        if text_cells:
            info["distinct_text"] = (">%d" % DISTINCT_CAP) if st.distinct_over else len(st.distinct)
            if not st.distinct_over and st.distinct and len(st.distinct) <= SIDE_CAP and all(norm_word(x) in _SIDE_ALLOWED for x in st.distinct):
                info["side_values"] = sorted(st.distinct)
                side_cols.append(j + 1)
        if acc_col:
            info["account_column"] = True
        col_infos.append(info)
        numeric = (types.get(T_NUM, 0) + types.get(T_NUM_S, 0)) * 2 >= max(1, sum(types.values())) and not acc_col
        is_qty = bool(re.search(r"колич|(?<![а-я])кол\b", low))
        is_debit = bool(re.search(r"(?<![а-я])(дебет|дт|приход|поступлен)|поступило|зачислен", low)) and not is_qty
        is_credit = bool(re.search(r"(?<![а-я])(кредит|кт|расход|списан)", low)) and not is_qty
        if is_debit and not is_credit:
            (debit_acc if acc_col else debit_amt if numeric else []).append(j + 1)
        if is_credit and not is_debit:
            (credit_acc if acc_col else credit_amt if numeric else []).append(j + 1)
        if numeric and st.negative and "сумм" in low:
            signed.append(j + 1)
    exclusive = []
    if numeric_rows[0] and numeric_rows[1] * 100 <= numeric_rows[0]:
        mins = max(5, data_rows // 20)
        numeric_cols = [j for j in range(width) if num_filled.get(j, 0) >= mins]
        for a, b in itertools.combinations(numeric_cols, 2):
            fa, fb = num_filled[a], num_filled[b]
            if pair_both.get((a, b), 0) * 100 <= min(fa, fb) and (fa + fb) * 10 >= numeric_rows[0] * 9:
                exclusive.append([a + 1, b + 1])
    if debit_amt and credit_amt:
        scheme = S_SEPARATE
    elif exclusive:
        scheme = S_EXCLUSIVE
    elif side_cols and any(T_NUM in c["types"] for c in col_infos):
        scheme = S_SIDE
    elif signed:
        scheme = S_SIGNED
    else:
        scheme = S_UNKNOWN

    # счета: из колонок со счетами и из заголовка отчёта
    codes = set(acc_all)
    for t in title_text:
        for m in TITLE_ACCOUNT_RE.finditer(t):
            if is_account_code(m.group(1)):
                codes.add(m.group(1))

    # тип отчёта по заголовку (метка), имени листа и названиям колонок
    columns_text = " ".join(c["name"] for c in col_infos)
    rtype, signals = detect_report_type(" ".join(title_text), "", columns_text)

    # структура XML
    merged = None
    outline = {}
    hidden_rows = collapsed = 0
    if struct is not None:
        h_end = (header_row_no + h_len - 1) if header_row_no else 0
        mm = struct["merges"]
        merged = {
            "count": len(mm),
            "in_title": sum(1 for r in mm if header_row_no and r[2] < header_row_no) if header_row_no else len(mm),
            "in_header": sum(1 for r in mm if header_row_no and r[0] >= header_row_no and r[2] <= h_end),
            "in_data": sum(1 for r in mm if header_row_no and r[0] > h_end),
            "max_columns_spanned": max((r[3] - r[1] + 1 for r in mm), default=0),
            "max_rows_spanned": max((r[2] - r[0] + 1 for r in mm), default=0),
        }
        outline = {str(k): v for k, v in sorted(struct["outline"].items())}
        hidden_rows, collapsed = struct["hidden_rows"], struct["collapsed"]

    indent = {str(k): v for k, v in sorted(hier["indent"].items())}
    depth = {str(k): v for k, v in sorted(hier["acc_depth"].items())}
    has_h = (len([k for k in hier["indent"] if k > 0]) > 0 or len(outline) > 0 or len(depth) > 1 or hier["total"] > 0)

    return {
        "sheet": "лист %d" % sheet_index,
        "state": state,
        "report_type": rtype,
        "type_signals": signals,
        "rows_total": total_rows,
        "data_rows": data_rows,
        "empty_rows": empty_rows,
        "columns": width,
        "header_row": header_row_no,
        "header_rows": h_len,
        "title_rows": title_rows,
        "period": ({"min": dates_all[0].isoformat(), "max": dates_all[1].isoformat(), "dates": dates_all[2]}
                   if dates_all[0] is not None else None),
        "title_period": ({"min": min(title_dates).isoformat(), "max": max(title_dates).isoformat(), "years": sorted(title_years)}
                         if title_dates else ({"min": None, "max": None, "years": sorted(title_years)} if title_years else None)),
        "accounts": sorted(codes)[:ACCOUNT_CAP],
        "accounts_count": len(codes),
        "hierarchy": {"has_hierarchy": has_h, "total_rows": hier["total"], "bold_rows": hier["bold"],
                      "indent_levels": indent, "outline_levels": outline, "account_depth": depth,
                      "hidden_rows": hidden_rows, "collapsed_rows": collapsed},
        "merged": merged,
        "units": {
            "columns": [{"kind": unit_cols[j], "column": names_for_units[j], "distinct": len(unit_values[j])} for j in sorted(unit_cols)],
            "warehouse_like_distinct": len(warehouse_like),
        },
        "debit_credit": {"scheme": scheme, "debit_amount_columns": debit_amt, "credit_amount_columns": credit_amt,
                         "debit_account_columns": debit_acc, "credit_account_columns": credit_acc,
                         "side_columns": side_cols, "signed_amount_columns": signed, "exclusive_amount_pairs": exclusive[:5]},
        "columns_info": col_infos,
    }


def profile_file(path, label, seen, sheet_names_out=None):
    entry = {"file": label, "size_kb": os.path.getsize(path) // 1024, "sheets": [], "error": None}
    try:
        with zipfile.ZipFile(path) as zf:
            try:
                parts = sheet_parts(zf)
            except Exception:
                parts = {}
            wb = openpyxl.load_workbook(path, read_only=True, data_only=True)
            try:
                for i, ws in enumerate(wb.worksheets, 1):
                    struct = None
                    part = parts.get(ws.title)
                    if part:
                        try:
                            struct = read_structure(zf, part)
                        except Exception:
                            struct = None
                    if not hasattr(ws, "iter_rows"):
                        continue
                    state = getattr(ws, "sheet_state", "visible")
                    entry["sheets"].append(profile_sheet(ws, struct, seen, i, state if state in STATES else "visible"))
            finally:
                wb.close()
    except Exception as e:
        entry["error"] = type(e).__name__
    return entry


# ---------------------------------------------------------------- барьер ---------------------------------------------------

_TOOL_STRINGS = frozenset(
    list(REPORT_TYPES) + list(TITLE_KINDS) + list(SCHEMES) + list(STATES) + [T_NUM, T_DATE, T_TEXT, T_BOOL, T_DATE_S, T_NUM_S,
    T_ACC, T_TIME, NO_NAME, HIDDEN, "подразделение", "склад", "profile1c"])

_B_INN = re.compile(r"(?<!\d)(?:\d{10}|\d{12})(?!\d)")
_B_QUOTE = re.compile(r"[«»“”„\"]")
_B_AMOUNT = re.compile(r"\d[\d \u00a0\u202f]*[.,]\d{2}(?!\d)")
_B_FIO = [_FIO_INITIALS_AFTER, _FIO_INITIALS_BEFORE, _FIO_PATRONYMIC]
_B_ISO = re.compile(r"^\d{4}-\d{2}-\d{2}$")
_B_SHEET = re.compile(r"^лист \d+$")


def _walk_strings(obj, out, key=None):
    if isinstance(obj, dict):
        for k, v in obj.items():
            _walk_strings(v, out, k)
    elif isinstance(obj, (list, tuple)):
        for v in obj:
            _walk_strings(v, out, key)
    elif isinstance(obj, str):
        out.append(obj)


def barrier(profile, seen):
    """Счётчики находок (ничего из найденного не возвращается)."""
    strings = []
    _walk_strings(profile, strings)
    c = collections.Counter()
    for s in strings:
        if s in _TOOL_STRINGS or _B_ISO.match(s) or _B_SHEET.match(s) or is_account_code(s):
            continue
        low = norm_word(s)
        if _B_INN.search(s):
            c["10 или 12 цифр подряд"] += 1
        if _B_QUOTE.search(s):
            c["кавычки"] += 1
        if _B_AMOUNT.search(s):
            c["сумма"] += 1
        if any(rx.search(s) for rx in _B_FIO):
            c["ФИО"] += 1
        for m in _FIO_RUN.finditer(s):
            if not _only_vocab(m.group(0)):
                c["ФИО"] += 1
        if low in seen.values and not in_vocab(low):
            c["значение ячейки"] += 1
        for w in re.findall(r"[а-яеa-z]{4,}", low):
            if w in seen.words and not in_vocab(w):
                c["слово из данных"] += 1
    return dict(c)


def hide_leaks(profile, seen):
    """Названия колонок, файлов и листов, чьи слова встречаются в данных, заменяются меткой (до барьера)."""
    n = 0

    def leaky(s):
        low = norm_word(s)
        if low in seen.values and not in_vocab(low):
            return True
        return any(w in seen.words and not in_vocab(w) for w in re.findall(r"[а-яеa-z]{4,}", low))

    for k, f in enumerate(profile["files"], 1):
        head, _sep, fname = f["file"].rpartition("/")
        if leaky(os.path.splitext(fname)[0]):
            f["file"] = (head + "/" if head else "") + "file_%d.xlsx" % k
            n += 1
        for sh in f["sheets"]:
            for ci in sh["columns_info"]:
                if ci["name"] not in _TOOL_STRINGS and leaky(ci["name"]):
                    ci["name"] = HIDDEN
                    n += 1
            for u in sh["units"]["columns"]:
                if u["column"] not in _TOOL_STRINGS and leaky(u["column"]):
                    u["column"] = HIDDEN
    return n


# ---------------------------------------------------------------- вывод ----------------------------------------------------

def table_rows(profile):
    rows = []
    for f in profile["files"]:
        if f["error"]:
            rows.append((f["file"], "ошибка чтения (%s)" % f["error"], "", "", ""))
            continue
        for sh in f["sheets"]:
            per, tp = sh["period"], sh["title_period"]
            if per:
                period = "%s … %s" % (per["min"], per["max"])
            elif tp and tp["min"]:
                period = "%s … %s (шапка)" % (tp["min"], tp["max"])
            elif tp:
                period = "год %s (шапка)" % ", ".join(str(y) for y in tp["years"])
            else:
                period = "нет дат"
            rows.append((f["file"] + ("" if len(f["sheets"]) == 1 else " [%s]" % sh["sheet"]), sh["report_type"],
                         period, str(sh["rows_total"]), str(sh["columns"])))
    return rows


def render_table(profile):
    head = ("файл", "тип отчёта", "период (мин … макс)", "строк", "колонок")
    lines = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    for r in table_rows(profile):
        lines.append("| " + " | ".join(x.replace("|", "/") for x in r) + " |")
    return "\n".join(lines)


def render_md(profile):
    L = ["# Профиль выгрузок 1С", "",
         "Структура без данных: названий организаций и контрагентов, ИНН, ФИО и сумм здесь нет. Файлов: %d. Пропущено: %s." % (
             len(profile["files"]), ", ".join("%s %d" % kv for kv in sorted(profile["ignored"].items())) or "ничего"), ""]
    for f in profile["files"]:
        L.append("## %s (%d КБ)" % (f["file"], f["size_kb"]))
        if f["error"]:
            L += ["Ошибка чтения: %s." % f["error"], ""]
            continue
        for sh in f["sheets"]:
            per = sh["period"]
            L.append("### %s: %s" % (sh["sheet"], sh["report_type"]))
            L.append("- строк %d (данных %d, пустых %d), колонок %d; строка заголовка колонок: %s (строк заголовка %d)" % (
                sh["rows_total"], sh["data_rows"], sh["empty_rows"], sh["columns"], sh["header_row"], sh["header_rows"]))
            L.append("- шапка: " + ("; ".join("строка %d: %s (%d яч.)" % (t["row"], t["kind"], t["cells"]) for t in sh["title_rows"]) or "нет"))
            L.append("- период по ячейкам: " + (("%s … %s (дат %d)" % (per["min"], per["max"], per["dates"])) if per else "дат нет"))
            tp = sh["title_period"]
            L.append("- период в шапке: " + ((("%s … %s" % (tp["min"], tp["max"])) if tp["min"] else "дат нет") + (", годы %s" % tp["years"] if tp["years"] else "")
                                           if tp else "нет"))
            L.append("- счета (%d): %s" % (sh["accounts_count"], ", ".join(sh["accounts"]) or "нет"))
            h = sh["hierarchy"]
            L.append("- иерархия: %s; итоговых строк %d, жирных %d, отступы %s, группировка %s, глубина счетов %s" % (
                "есть" if h["has_hierarchy"] else "нет", h["total_rows"], h["bold_rows"], h["indent_levels"], h["outline_levels"], h["account_depth"]))
            if sh["merged"]:
                m = sh["merged"]
                L.append("- объединённых ячеек %d (в шапке %d, в заголовке колонок %d, в данных %d)" % (
                    m["count"], m["in_title"], m["in_header"], m["in_data"]))
            u = sh["units"]
            L.append("- подразделения и склады: %s; ячеек со словом склад (разных): %d" % (
                ", ".join("%s [%s]: %d" % (x["kind"], x["column"], x["distinct"]) for x in u["columns"]) or "колонок нет", u["warehouse_like_distinct"]))
            dc = sh["debit_credit"]
            L.append("- дебет и кредит: %s (суммы дебета %s, суммы кредита %s, колонки стороны %s, знак суммы %s, взаимоисключающие пары %s)" % (
                dc["scheme"], dc["debit_amount_columns"], dc["credit_amount_columns"], dc["side_columns"], dc["signed_amount_columns"],
                dc["exclusive_amount_pairs"]))
            L.append("")
            L.append("| # | колонка | название | заполнено | типы | особенности |")
            L.append("|---|---|---|---|---|---|")
            for c in sh["columns_info"]:
                extra = []
                if "date_min" in c:
                    extra.append("даты %s … %s" % (c["date_min"], c["date_max"]))
                if "has_negative" in c:
                    extra.append("есть отрицательные" if c["has_negative"] else "без отрицательных")
                if "distinct_text" in c:
                    extra.append("разных текстов: %s" % c["distinct_text"])
                if "side_values" in c:
                    extra.append("значения: " + ", ".join(c["side_values"]))
                if c.get("account_column"):
                    extra.append("колонка счетов")
                L.append("| %d | %s | %s | %d | %s | %s |" % (c["index"], c["letter"], c["name"].replace("|", "/"), c["filled"],
                                                              ", ".join("%s %d" % kv for kv in sorted(c["types"].items())), "; ".join(extra)))
            L.append("")
    L += ["## Сводная таблица", "", render_table(profile), ""]
    return "\n".join(L)


def build_profile(input_dir, log=None):
    files, ignored = discover(input_dir)
    seen = DataSeen()
    out = {"tool": "profile1c", "version": 1, "ignored": ignored, "files": []}
    for k, (path, label) in enumerate(files, 1):
        entry = profile_file(path, label, seen)
        out["files"].append(entry)
        if log:  # только счётчик: имена файлов печатаются после барьера, в итоговой таблице
            log("обработано файлов: %d из %d%s" % (k, len(files), (", ошибка чтения: " + entry["error"]) if entry["error"] else ""))
    return out, seen


def write_private(path, text):
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with io.open(fd, "w", encoding="utf-8") as fh:
        fh.write(text)
    os.replace(tmp, path)
    os.chmod(path, 0o600)


def run(input_dir, output_dir, out=sys.stdout, err=sys.stderr):
    """Возвращает код выхода. Пишет в out только метки и таблицу, в err только метки."""
    if openpyxl is None:
        err.write("нужен openpyxl: pip install -r backend/tools/profile1c/requirements.txt\n")
        return 2
    input_dir, output_dir = os.path.expanduser(input_dir), os.path.expanduser(output_dir)
    if not os.path.isdir(input_dir):
        err.write("каталог ввода не найден\n")
        return 2
    root = repo_root()
    for what, p in (("ввода", input_dir), ("вывода", output_dir)):
        if root and inside(p, root):
            err.write("каталог %s внутри репозитория: данные клиента не должны лежать в репозитории\n" % what)
            return 2
    if inside(output_dir, input_dir):
        err.write("каталог вывода внутри каталога ввода\n")
        return 2
    profile, seen = build_profile(input_dir, log=lambda m: err.write(m + "\n"))
    hidden = hide_leaks(profile, seen)
    findings = barrier(profile, seen)
    md = render_md(profile)
    for k, v in _regex_findings(md).items():
        findings[k] = findings.get(k, 0) + v
    if findings:
        err.write("барьер не пропустил профиль, файлы не записаны: %s\n" % json.dumps(findings, ensure_ascii=False, sort_keys=True))
        return 3
    profile["barrier"] = {"column_names_hidden": hidden, "findings": 0}
    os.makedirs(output_dir, mode=0o700, exist_ok=True)
    os.chmod(output_dir, 0o700)
    write_private(os.path.join(output_dir, "profile.json"), json.dumps(profile, ensure_ascii=False, indent=1, sort_keys=False) + "\n")
    write_private(os.path.join(output_dir, "profile.md"), md)
    out.write(render_table(profile) + "\n")
    out.write("файлов: %d, скрыто названий колонок: %d, профиль записан в каталог вывода\n" % (len(profile["files"]), hidden))
    return 0


def _regex_findings(text):
    c = collections.Counter()
    text = re.sub(r"\d+(?:\.\d+)+", lambda m: "" if is_account_code(m.group(0)) else m.group(0), text)
    for line in text.split("\n"):
        if _B_INN.search(line):
            c["10 или 12 цифр подряд"] += 1
        if _B_QUOTE.search(line):
            c["кавычки"] += 1
        if _B_AMOUNT.search(line):
            c["сумма"] += 1
    return dict(c)


def main(argv=None):
    ap = argparse.ArgumentParser(description="Профиль структуры выгрузок 1С (.xlsx) без данных")
    ap.add_argument("--input", default=DEFAULT_INPUT)
    ap.add_argument("--output", default=DEFAULT_OUTPUT)
    a = ap.parse_args(argv)
    return run(a.input, a.output)


if __name__ == "__main__":
    sys.exit(main())
