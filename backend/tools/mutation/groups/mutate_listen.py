# -*- coding: utf-8 -*-
import os, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
C = B + '/internal/config/config.go'
MAIN = B + '/main.go'

# Мутанты на привязку сервера к адресу (config.go: DefaultListenHost, host, Addr, ListensBeyondLoopback,
# parseListenHost, Load; main.go: net.Listen). Тесты: internal/config/listen_test.go. Строки лога в main.go
# (какое сообщение печатается) не мутировались: тест их не наблюдает.
LOAD_ERR = 'listenHost, err := parseListenHost(os.Getenv("LISTEN_HOST"))\n\tif err != nil {\n\t\treturn Config{}, err\n\t}'
M = [
 (C, "L1 адрес по умолчанию — все интерфейсы", [('const DefaultListenHost = "127.0.0.1"', 'const DefaultListenHost = "0.0.0.0"')]),
 (C, "L2 пустой ListenHost не заменяется на loopback", [('if c.ListenHost == "" {', 'if false {')]),
 (C, "L3 адрес склеен без квадратных скобок IPv6", [('return net.JoinHostPort(c.host(), c.Port)', 'return c.host() + ":" + c.Port')]),
 (C, "L4 Addr игнорирует ListenHost", [('return net.JoinHostPort(c.host(), c.Port)', 'return net.JoinHostPort(DefaultListenHost, c.Port)')]),
 (C, "L5 признак «шире loopback» перевёрнут", [('return ip == nil || !ip.IsLoopback()', 'return ip == nil || ip.IsLoopback()')]),
 (C, "L6 нераспознанный адрес не считается широким", [('return ip == nil || !ip.IsLoopback()', 'return ip != nil && !ip.IsLoopback()')]),
 (C, "L7 «шире loopback» только для неуказанного адреса", [('return ip == nil || !ip.IsLoopback()', 'return ip == nil || !ip.IsUnspecified()')]),
 (C, "L8 пробелы вокруг LISTEN_HOST не убираются", [('raw = strings.TrimSpace(raw)', '_ = strings.TrimSpace(raw)')]),
 (C, "L9 пустой LISTEN_HOST — ошибка, а не умолчание", [('if raw == "" {', 'if false {')]),
 (C, "L10 не-IP значение не отвергается", [('if ip == nil {\n\t\treturn "", fmt.Errorf("LISTEN_HOST', 'if false {\n\t\treturn "", fmt.Errorf("LISTEN_HOST')]),
 (C, "L11 адрес возвращается как введён, не в каноничной записи", [('return ip.String(), nil', 'return raw, nil')]),
 (C, "L12 читается другая переменная окружения", [('os.Getenv("LISTEN_HOST")', 'os.Getenv("LISTEN_ADDR")')]),
 (C, "L13 ошибка разбора LISTEN_HOST проглатывается", [(LOAD_ERR, 'listenHost, err := parseListenHost(os.Getenv("LISTEN_HOST"))\n\t_ = err')]),
 (C, "L14 ListenHost в конфигурации всегда по умолчанию", [('\t\tListenHost:          listenHost,\n', '\t\tListenHost:          DefaultListenHost + listenHost[:0],\n')]),
 (C, "L15 порт по умолчанию другой", [('port = "8080"', 'port = "8081"')]),
 (MAIN, "L16 сервер снова слушает все интерфейсы", [('net.Listen("tcp", cfg.Addr())', 'net.Listen("tcp", ":" + cfg.Port)')]),
]


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def main():
    base = run(['go', 'test', './internal/config', '-race', '-count=1', '-timeout', '240s'])
    if base.returncode != 0:
        print('базовые тесты красные: мутации не запускались', flush=True)
        print('\n'.join(l for l in (base.stdout + base.stderr).splitlines() if l.startswith(('--- FAIL', 'FAIL', 'panic'))), flush=True)
        sys.exit(1)
    files = sorted({m[0] for m in M})
    orig = {f: open(f, encoding='utf-8').read() for f in files}
    for f in files:
        shutil.copy(f, f + '.orig')
    try:
        for fname, name, pairs in M:
            if len(sys.argv) > 1 and not name.startswith(tuple(sys.argv[1:])):
                continue
            text, bad = orig[fname], None
            for old, new in pairs:
                if text.count(old) != 1:
                    bad = 'шаблон найден %d раз' % text.count(old)
                    break
                text = text.replace(old, new, 1)
            if bad:
                print('ШАБЛОН НЕ НАЙДЕН   %s (%s)' % (name, bad), flush=True)
                continue
            open(fname, 'w', encoding='utf-8').write(text)
            try:
                if run(['go', 'vet', './...']).returncode != 0:
                    print('НЕ КОМПИЛИРУЕТСЯ   %s' % name, flush=True)
                    continue
                out = run(['go', 'test', './internal/config', '-race', '-count=1', '-timeout', '240s'])
                body = out.stdout + out.stderr
                first = next((l for l in body.splitlines() if l.startswith('--- FAIL') or l.startswith('panic')), '')
                print(('ПОЙМАНА            ' if out.returncode != 0 and first else 'НЕ ПОЙМАНА         ') + name + ': ' + first, flush=True)
            finally:
                open(fname, 'w', encoding='utf-8').write(orig[fname])
    finally:
        for f in files:
            shutil.copy(f + '.orig', f)
            os.remove(f + '.orig')
    ok = all(open(f, encoding='utf-8').read() == t for f, t in orig.items())
    print('файлы восстановлены' if ok else 'ОШИБКА: файлы отличаются', flush=True)


main()
