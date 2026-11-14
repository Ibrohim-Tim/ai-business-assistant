#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Скан диффа на секреты: значения из backend/.env не должны попасть в коммит.

Использование (из любого каталога внутри репозитория):
    python3 backend/tools/secretscan/scan.py                     staged diff (git diff --cached)
    python3 backend/tools/secretscan/scan.py origin/main..HEAD   диапазон коммитов
    python3 backend/tools/secretscan/scan.py --file PATH         файл (например, журнал запуска): значения из backend/.env,
                                                                 коды активации (XXXX-XXXX-XXXX), токеноподобные строки в 43
                                                                 знака и «Authorization: Bearer»; только счётчики

Что ищется в добавленных строках диффа: значения ключей из backend/.env, в имени которых есть
KEY, PEPPER, PASSWORD, TOKEN, SECRET, PROJECT или SALT (без учёта регистра; значение не короче 6 знаков), и пароль
внутри строки подключения (password=...). Значения backend/.env.example не ищутся: плейсхолдеры в его диффе ожидаемы;
значение примера, совпадающее с реальным из .env, считается находкой, если .env.example есть в диффе. Файл .env в
диффе всегда находка.

Печатаются только имена ключей и счётчики, значения никогда (самопроверка в конце: если значение всё же
оказалось в выводе, код выхода 2 и вывод не печатается).
Код выхода: 0 находок нет (или нет backend/.env: сравнивать не с чем), 1 есть находки, 2 ошибка запуска.

Ограничения: проверяется индекс (или диапазон), а не рабочее дерево. Если `git add` и `git commit` выполнены одной
командой, индекс на момент проверки ещё не обновлён; `git commit -a` добавляет файлы уже после проверки.
"""
import io
import os
import re
import subprocess
import sys

NAME = re.compile(r'KEY|PEPPER|PASSWORD|TOKEN|SECRET|PROJECT|SALT', re.I)
MIN_LEN = 6


def git(root, *args):
    r = subprocess.run(['git', '-C', root] + list(args), capture_output=True, text=True, errors='replace')
    if r.returncode != 0:
        raise RuntimeError('git %s: код %d' % (args[0], r.returncode))
    return r.stdout


def pairs(path):
    """Секретные пары имя -> значение из .env-файла (без вывода)."""
    out = {}
    try:
        lines = io.open(path, encoding='utf-8', errors='replace').read().splitlines()
    except OSError:
        return out
    for line in lines:
        if not line.strip() or line.lstrip().startswith('#') or '=' not in line:
            continue
        name, value = line.split('=', 1)
        name, value = name.strip(), value.strip().strip('"\'')
        if NAME.search(name) and len(value) >= MIN_LEN:
            out[name] = value
        m = re.search(r'password=(\S+)', value)
        if m and len(m.group(1)) >= MIN_LEN:
            out[name + '[пароль в DSN]'] = m.group(1)
    return out


def scan(root, diff_range=None):
    """-> (находки: список имён, строки отчёта, значения для самопроверки)."""
    env_path = os.path.join(root, 'backend', '.env')
    if not os.path.exists(env_path):
        return [], ['backend/.env не найден: сравнивать не с чем, проверка пропущена'], []
    env = pairs(env_path)
    ex = pairs(os.path.join(root, 'backend', '.env.example'))
    base = ['diff', diff_range] if diff_range else ['diff', '--cached']
    diff = git(root, *base, '--no-ext-diff', '-U0')
    changed = git(root, *base, '--name-only').split('\n')
    added = '\n'.join(l[1:] for l in diff.splitlines() if l.startswith('+') and not l.startswith('+++'))
    report, bad = [], []
    for name, value in sorted(env.items()):
        n = added.count(value)
        report.append('%-48s попаданий в добавленных строках: %d' % ('.env:' + name, n))
        if n:
            bad.append('.env:' + name)
    env_values = set(env.values())
    example_in_diff = any(p.endswith('.env.example') for p in changed)
    real_in_example = sorted(n for n, v in ex.items() if v in env_values)
    report.append('ключей .env проверено: %d, ключей .env.example проверено: %d' % (len(env), len(ex)))
    report.append('значения .env.example, совпадающие с реальными из .env (имена): %s' % (real_in_example or 'нет'))
    if example_in_diff:
        bad += ['.env.example:%s (реальное значение в примере)' % n for n in real_in_example]
    env_files = [p for p in changed if p == '.env' or p.endswith('/.env')]
    bad += ['файл ' + p for p in env_files]
    report.append('файлы .env в диффе: %s; .env.example в диффе: %s' % (env_files or 'нет', 'да' if example_in_diff else 'нет'))
    report.append('ИТОГ СКАНА: ' + (('ЕСТЬ НАХОДКИ: ' + '; '.join(bad)) if bad else 'находок нет'))
    return bad, report, list(env.values()) + list(ex.values())


CODE_RE = re.compile(r'(?<![A-Z0-9-])[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}(?![A-Z0-9-])')
TOKEN_RE = re.compile(r'(?<![A-Za-z0-9_-])[A-Za-z0-9_-]{43}(?![A-Za-z0-9_-])')
BEARER_RE = re.compile(r'authorization\s*:\s*bearer|bearer\s+[A-Za-z0-9_-]{20,}', re.I)


def scan_file(root, path):
    """Скан файла (журнала): -> (находки, строки отчёта, значения для самопроверки). Печатаются только счётчики."""
    text = io.open(path, encoding='utf-8', errors='replace').read()
    env = pairs(os.path.join(root, 'backend', '.env'))
    report, bad = [], []
    for name, value in sorted(env.items()):
        n = text.count(value)
        report.append('%-48s попаданий в файле: %d' % ('.env:' + name, n))
        if n:
            bad.append('.env:' + name)
    for label, rx in (('коды активации (XXXX-XXXX-XXXX)', CODE_RE), ('токеноподобные строки (43 знака)', TOKEN_RE), ('Authorization: Bearer', BEARER_RE)):
        n = len(rx.findall(text))
        report.append('%-48s попаданий в файле: %d' % (label, n))
        if n:
            bad.append(label)
    report.append('ключей .env проверено: %d%s' % (len(env), '' if env else ' (backend/.env не найден: значения не сверялись, шаблоны проверены)'))
    report.append('ИТОГ СКАНА ФАЙЛА: ' + (('ЕСТЬ НАХОДКИ: ' + '; '.join(bad)) if bad else 'находок нет'))
    return bad, report, list(env.values())


def main(argv):
    try:
        root = subprocess.run(['git', 'rev-parse', '--show-toplevel'], capture_output=True, text=True, errors='replace')
        if root.returncode != 0:
            print('secretscan: не git-репозиторий', file=sys.stderr)
            return 2
        if len(argv) > 1 and argv[1] == '--file':
            if len(argv) != 3:
                print('secretscan: --file ожидает один путь', file=sys.stderr)
                return 2
            bad, report, values = scan_file(root.stdout.strip(), argv[2])
        else:
            bad, report, values = scan(root.stdout.strip(), argv[1] if len(argv) > 1 else None)
    except Exception as e:  # любая ошибка запуска: не молчать и не печатать лишнего
        print('secretscan: ошибка запуска: %s' % type(e).__name__, file=sys.stderr)
        return 2
    text = '\n'.join(report)
    if any(v and v in text for v in values):
        print('secretscan: внутренняя ошибка (значение в отчёте), вывод подавлен', file=sys.stderr)
        return 2
    print(text)
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
