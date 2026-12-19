#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Проверка ВСЕЙ истории перед первой отправкой в пустой удалённый адрес (вызывается из scripts/push_all --full-history).

Обычная проверка перед пушем смотрит только диапазон «база..HEAD»; в пустой адрес уходит всё, поэтому здесь проверяются
все коммиты, достижимые из указанных веток и (по флагу) тегов:

  1. файлы: любой путь, добавленный или изменённый в любом коммите, не должен попадать под deny из scripts/prepush.conf
     (тот же список и те же allow; удалённый позже файл всё равно остаётся в истории и проверяется);
  2. секреты: значения из backend/.env (те же правила отбора, что у backend/tools/secretscan) в добавленных строках
     любого коммита; без значений .env проверка отказывается работать (нечего сверять);
  3. атрибуция: строки Co-Authored-By, Claude-Session, Generated with в сообщениях;
  4. стоп-листы клиента (файлы вне репозитория): блокирующие списки дают отказ при любом попадании в добавленные строки,
     сообщения и пути; информационные только считаются. Запись короче 6 знаков ищется как целое слово, длиннее как
     подстрока без учёта регистра. Без блокирующих списков проверка отказывается работать.

Исключения (scripts/history_exceptions.conf) покрывают только известные находки и только для файлов и атрибуции:
`file <полный хэш коммита> <путь>` и `attr <полный хэш коммита>`. Хэш коммита определяется его содержимым и родителями,
поэтому исключение не может сработать для нового коммита. Секреты и стоп-листы исключений не имеют.

Печатаются только пути, хэши, имена ключей, номера записей и счётчики; значения (.env и стоп-листов) никогда.
Код выхода: 0 находок нет, 1 есть находки, 2 ошибка запуска или настройки.
"""
import argparse
import importlib.util
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ATTRIBUTION = re.compile(r'Co-Authored-By|Claude-Session|Generated with', re.I)
HEX40 = re.compile(r'^[0-9a-f]{40}$')
SHORT_WORD = 6  # запись короче ищется целым словом: короткие подстроки живут внутри обычных слов


class Usage(Exception):
    pass


def git(repo, *args):
    r = subprocess.run(['git', '-c', 'core.quotepath=off', '-C', repo] + list(args), capture_output=True, errors='replace', text=True)
    if r.returncode != 0:
        raise Usage('git %s: код %d' % (args[0], r.returncode))
    return r.stdout


def load_secretscan():
    path = os.path.join(HERE, '..', 'backend', 'tools', 'secretscan', 'scan.py')
    spec = importlib.util.spec_from_file_location('secretscan_scan', path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def load_conf(path):
    deny, allow = [], []
    try:
        with open(path, encoding='utf-8') as f:
            lines = f.read().splitlines()
    except OSError:
        raise Usage('нет файла настроек: %s' % path)
    for line in lines:
        m = re.match(r'(deny|allow)\s+(.+)$', line)
        if m:
            (deny if m.group(1) == 'deny' else allow).append(re.compile(m.group(2)))
    if not deny:
        raise Usage('в %s нет правил deny: проверять нечего' % path)
    return deny, allow


def load_exceptions(path):
    files, attrs = set(), set()
    if not path:
        return files, attrs
    try:
        with open(path, encoding='utf-8') as f:
            lines = f.read().splitlines()
    except OSError:
        raise Usage('нет файла исключений: %s' % path)
    for n, line in enumerate(lines, 1):
        s = line.strip()
        if not s or s.startswith('#'):
            continue
        parts = s.split(None, 2)
        if parts[0] == 'file' and len(parts) == 3 and HEX40.match(parts[1]):
            files.add((parts[1], parts[2]))
        elif parts[0] == 'attr' and len(parts) == 2 and HEX40.match(parts[1]):
            attrs.add(parts[1])
        else:
            raise Usage('%s:%d: строка исключений не разобрана (нужно «file <40 hex> <путь>» или «attr <40 hex>»)' % (path, n))
    return files, attrs


def load_list(path):
    try:
        with open(path, encoding='utf-8', errors='replace') as f:
            entries = [l.strip().lower() for l in f if l.strip()]
    except OSError:
        raise Usage('нет файла стоп-листа: %s' % os.path.basename(path))
    if not entries:
        raise Usage('стоп-лист пуст: %s (пустой список ничего не проверяет)' % os.path.basename(path))
    return entries


def entry_hits(entries, text):
    """Номера записей, найденных в тексте (нижний регистр). Короткая запись без разделителей: целое слово."""
    words = None
    hit = []
    for i, e in enumerate(entries):
        if len(e) >= SHORT_WORD or re.search(r'\W', e):
            if e in text:
                hit.append(i)
        else:
            if words is None:
                words = set(re.findall(r'\w+', text))
            if e in words:
                hit.append(i)
    return hit


def self_control(entries, name):
    """Положительный контроль: найденная запись находится в тексте, где она стоит; иначе поиск слеп."""
    probe = entries[0]
    if entry_hits([probe], 'до ' + probe + ' после') != [0]:
        raise Usage('самопроверка стоп-листа %s не нашла собственную запись: поиск не работает' % name)


STREAM_MARK = '\x01'


def read_history(repo, revargs):
    """-> (порядок коммитов, пути по коммитам, добавленные строки по коммитам, сообщения по коммитам)."""
    order = [h for h in git(repo, 'rev-list', *revargs).split()]
    paths = {h: [] for h in order}
    cur = None
    for line in git(repo, 'log', '-m', '--name-only', '--diff-filter=ACMRT', '--format=%x01%H', *revargs).splitlines():
        if line.startswith(STREAM_MARK):
            cur = line[1:]
        elif line and cur in paths:
            paths[cur].append(line)
    added = {h: [] for h in order}
    cur = None
    for line in git(repo, 'log', '-m', '-p', '-U0', '--no-ext-diff', '--format=%x01%H', *revargs).splitlines():
        if line.startswith(STREAM_MARK):
            cur = line[1:]
        elif cur in added and line.startswith('+') and not line.startswith('+++'):
            added[cur].append(line[1:])
    messages = {h: '' for h in order}
    for chunk in git(repo, 'log', '--format=%x01%H%n%B%x02', *revargs).split(STREAM_MARK)[1:]:
        h, _, body = chunk.partition('\n')
        messages[h.strip()] = body.rstrip('\x02\n')
    return order, paths, added, messages


def raw_file_findings(order, paths, deny, allow):
    """(коммит, путь) под deny и не под allow, по всей истории."""
    out = []
    for h in order:
        for p in sorted(set(paths[h])):
            if any(r.search(p) for r in deny) and not any(r.search(p) for r in allow):
                out.append((h, p))
    return out


def raw_attribution(order, messages):
    return [h for h in order if ATTRIBUTION.search(messages[h])]


def check(repo, revargs, conf, exceptions, env_path, block_lists, info_lists, out):
    """-> список блокирующих находок (строки без значений); отчёт в out."""
    deny, allow = load_conf(conf)
    exc_files, exc_attr = load_exceptions(exceptions)
    if not block_lists:
        raise Usage('не задан ни один блокирующий стоп-лист клиента: без него проверка истории ничего не доказывает')
    blocks = [(os.path.basename(p), load_list(p)) for p in block_lists]
    infos = [(os.path.basename(p), load_list(p)) for p in info_lists]
    for name, entries in blocks + infos:
        self_control(entries, name)
    env = load_secretscan().pairs(env_path)
    if not env:
        raise Usage('нет значений .env (%s): сверять секреты не с чем' % os.path.basename(env_path or ''))

    order, paths, added, messages = read_history(repo, revargs)
    if not order:
        raise Usage('в указанных ссылках нет коммитов')
    bad = []
    out('история: коммитов %d' % len(order))

    # 1. файлы
    raw = raw_file_findings(order, paths, deny, allow)
    covered = [(h, p) for h, p in raw if (h, p) in exc_files]
    blocked = [(h, p) for h, p in raw if (h, p) not in exc_files]
    out('[файлы] запрещённых (коммит, путь): %d, по исключениям: %d, блокирующих: %d' % (len(raw), len(covered), len(blocked)))
    for h, p in blocked[:40]:
        out('    запрещён: %s %s' % (h[:7], p))
    if blocked:
        bad.append('запрещённые файлы: %d' % len(blocked))

    # 2. секреты
    secret_hits = []
    for h in order:
        text = '\n'.join(added[h])
        for name, value in sorted(env.items()):
            if value in text:
                secret_hits.append((name, h))
    out('[секреты] ключей .env сверено: %d, попаданий в добавленных строках истории: %d' % (len(env), len(secret_hits)))
    for name, h in secret_hits[:20]:
        out('    .env:%s в коммите %s' % (name, h[:7]))
    if secret_hits:
        bad.append('значения .env в истории: %d' % len(secret_hits))

    # 3. атрибуция
    attr = raw_attribution(order, messages)
    attr_blocked = [h for h in attr if h not in exc_attr]
    out('[атрибуция] коммитов со строками атрибуции: %d, по исключениям: %d, блокирующих: %d' % (len(attr), len(attr) - len(attr_blocked), len(attr_blocked)))
    for h in attr_blocked[:20]:
        out('    атрибуция: %s' % h[:7])
    if attr_blocked:
        bad.append('строки атрибуции: %d' % len(attr_blocked))

    # 4. стоп-листы
    per_commit = {h: ('\n'.join(added[h]) + '\n' + messages[h] + '\n' + '\n'.join(paths[h])).lower() for h in order}
    whole = '\n'.join(per_commit[h] for h in order)
    total_block = 0
    for name, entries in blocks:
        hit = entry_hits(entries, whole)
        total_block += len(hit)
        out('[стоп-лист %s] записей %d, блокирующих попаданий: %d' % (name, len(entries), len(hit)))
        for i in hit[:20]:
            where = [h[:7] for h in order if entry_hits([entries[i]], per_commit[h])][:5]
            out('    запись #%d найдена в коммитах: %s' % (i, ' '.join(where)))
    if total_block:
        bad.append('попадания в стоп-листы клиента: %d' % total_block)
    for name, entries in infos:
        hit = entry_hits(entries, whole)
        out('[стоп-лист %s, информационный] записей %d, найдено %d (не блокирует: в списке обычные слова)' % (name, len(entries), len(hit)))

    used_files = len(covered)
    out('исключения: файловых записей %d (сработало %d), атрибуция %d (сработало %d)' % (len(exc_files), used_files, len(exc_attr), len(attr) - len(attr_blocked)))
    out('ИТОГ ПРОВЕРКИ ИСТОРИИ: ' + (('ЕСТЬ НАХОДКИ: ' + '; '.join(bad)) if bad else 'находок нет'))

    return bad, list(env.values())


def main(argv):
    ap = argparse.ArgumentParser(description='Проверка всей истории перед первой отправкой (см. docstring)')
    ap.add_argument('--repo', default='.')
    ap.add_argument('--ref', action='append', default=[], help='ветка (можно несколько)')
    ap.add_argument('--tags', action='store_true', help='включить все теги')
    ap.add_argument('--conf', default=os.path.join(HERE, 'prepush.conf'))
    ap.add_argument('--exceptions', default='')
    ap.add_argument('--env', default='')
    ap.add_argument('--stoplist', action='append', default=[], help='блокирующий стоп-лист (файл вне репозитория)')
    ap.add_argument('--stoplist-info', action='append', default=[], help='информационный стоп-лист')
    args = ap.parse_args(argv)
    lines = []
    try:
        revargs = list(args.ref) + (['--tags'] if args.tags else [])
        if not revargs:
            raise Usage('не указаны ветки или теги для проверки')
        for r in args.ref:
            git(args.repo, 'rev-parse', '--verify', '--quiet', r + '^{commit}')
        repo = os.path.abspath(args.repo)
        env_path = args.env or os.path.join(repo, 'backend', '.env')
        bad, secrets = check(repo, revargs, args.conf, args.exceptions, env_path, args.stoplist, args.stoplist_info, lines.append)
    except Usage as e:
        print('history_check: %s' % e, file=sys.stderr)
        return 2
    except Exception as e:  # любая ошибка запуска: не молчать и не печатать лишнего
        print('history_check: ошибка запуска: %s' % type(e).__name__, file=sys.stderr)
        return 2
    text = '\n'.join(lines)
    if any(v and v in text for v in secrets):
        print('history_check: внутренняя ошибка (значение в отчёте), вывод подавлен', file=sys.stderr)
        return 2
    print(text)
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
