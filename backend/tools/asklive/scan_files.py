#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Скан выходных файлов живой проверки на секреты.

    python3 scan_files.py [--env ПУТЬ_К_.env] ФАЙЛ...

Ищет в файлах значения секретных ключей из backend/.env (имя содержит KEY, PEPPER, PASSWORD, TOKEN, SECRET, PROJECT, SALT;
правила те же, что у backend/tools/secretscan/scan.py), пароль в DSN, префикс `gpt://` (идентификатор каталога Yandex Cloud),
заголовки Authorization/Bearer и токеноподобные значения (43 знака base64url). Печатаются только имя ключа или вид находки,
файл и число совпадений, значения никогда. Код выхода: 0 находок нет, 1 есть, 2 ошибка запуска.
"""
import io
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'secretscan'))
import scan  # noqa: E402  (pairs: секретные пары из .env)

TOKENLIKE = re.compile(r'[A-Za-z0-9_-]{43}')
AUTH = re.compile(r'(?i)authorization:|bearer\s+[A-Za-z0-9]')


def check(env_path, files):
    """-> список строк отчёта (без значений); пустой — находок нет."""
    secrets = scan.pairs(env_path)
    report = []
    for path in files:
        try:
            text = io.open(path, encoding='utf-8', errors='replace').read()
        except OSError as e:
            raise RuntimeError('не прочитан %s: %s' % (os.path.basename(path), e.strerror))
        name = os.path.basename(path)
        for key, value in sorted(secrets.items()):
            n = text.count(value)
            if n:
                report.append('%s: значение ключа %s, совпадений %d' % (name, key, n))
        for label, count in (
            ('gpt:// (идентификатор каталога)', text.count('gpt://')),
            ('заголовок Authorization/Bearer', len(AUTH.findall(text))),
            ('токеноподобное значение (43 знака)', len(TOKENLIKE.findall(text))),
        ):
            if count:
                report.append('%s: %s, совпадений %d' % (name, label, count))
    return report


def main(argv):
    env = os.path.join(HERE, '..', '..', '.env')
    args = list(argv)
    if args[:1] == ['--env'] and len(args) >= 2:
        env, args = args[1], args[2:]
    if not args:
        print('использование: scan_files.py [--env .env] ФАЙЛ...', file=sys.stderr)
        return 2
    try:
        report = check(env, args)
    except RuntimeError as e:
        print(str(e), file=sys.stderr)
        return 2
    n_secrets = len(scan.pairs(env))
    print('секретов из .env для сверки: %d; файлов проверено: %d' % (n_secrets, len(args)))
    for line in report:
        print('НАЙДЕНО: ' + line)
    if report:
        print('ИТОГ: есть находки (значения не печатаются)')
        return 1
    print('ИТОГ: находок нет')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
