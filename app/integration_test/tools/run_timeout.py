#!/usr/bin/env python3
# Запускает команду с ограничением по времени (на macOS нет команды timeout).
#   python3 run_timeout.py СЕКУНДЫ ФАЙЛ_ВЫВОДА [--launch-guard СЕК --progress ФАЙЛ --reason-file ФАЙЛ [--build-fallback СЕК] [--timing-file ФАЙЛ]]
#       -- команда аргументы...
# Вывод (stdout и stderr) пишется в файл (режим 600). Вся группа процессов убивается по истечении времени (SIGTERM, через
# 5 секунд SIGKILL). Код возврата: код команды, 124 при превышении времени, 125 при ошибке запуска, 126 при сбое запуска
# приложения.
#
# Сбой запуска (только с --launch-guard): пока тест не стартовал (файл --progress пуст или его нет), команда считается
# зависшей на запуске, если в её выводе появилось «Application failed to start» или «log reader failed», либо если
# «Connected to Flutter application» не появилось за СЕК секунд после строки «Xcode build done» (сама сборка может быть
# долгой и ограничена только общим лимитом СЕКУНДЫ). Если строки про окончание сборки в выводе так и нет, СЕК секунд
# отсчитываются от начала команды, но не меньше запаса --build-fallback (по умолчанию 600 с). Тогда группа убивается,
# причина (одна строка) пишется в --reason-file, код возврата 126. Как только в --progress появилась хоть одна строка,
# тест считается стартовавшим, и сбой запуска больше не выносится: упавший тест никогда не повторяют.
# --timing-file: в конце в файл пишется одна строка `build=С connected=С total=С` (секунды от начала команды, `-` если строка
# не появилась): по ней видно, сколько на самом деле проходит от «Xcode build done» до «Connected to Flutter application».
import os
import signal
import subprocess
import sys
import time

FAIL_MARKERS = (
    (b"Application failed to start", "в выводе «Application failed to start»"),
    (b"log reader failed", "в выводе «log reader failed»"),
)
CONNECTED = b"Connected to Flutter application"
BUILD_DONE = b"Xcode build done"
DEFAULT_BUILD_FALLBACK = 600


def kill_group(proc):
    for sig, wait in ((signal.SIGTERM, 5), (signal.SIGKILL, 5)):
        try:
            os.killpg(proc.pid, sig)
        except ProcessLookupError:
            break
        try:
            proc.wait(timeout=wait)
            break
        except subprocess.TimeoutExpired:
            continue


def parse(argv):
    """-> (секунды, файл вывода, параметры охраны, команда) или None."""
    if len(argv) < 5:
        return None
    seconds, out_path = int(argv[1]), argv[2]
    opts = {"guard": None, "progress": None, "reason": None, "fallback": DEFAULT_BUILD_FALLBACK, "timing": None}
    i = 3
    names = {
        "--launch-guard": "guard",
        "--progress": "progress",
        "--reason-file": "reason",
        "--build-fallback": "fallback",
        "--timing-file": "timing",
    }
    while i < len(argv) and argv[i] != "--":
        if argv[i] not in names or i + 1 >= len(argv):
            return None
        opts[names[argv[i]]] = argv[i + 1]
        i += 2
    if i >= len(argv) - 1 or argv[i] != "--":
        return None
    opts["fallback"] = int(opts["fallback"])
    if opts["guard"] is not None:
        opts["guard"] = int(opts["guard"])
        if not opts["progress"] or not opts["reason"]:
            return None
    return seconds, out_path, opts, argv[i + 1:]


def test_started(progress):
    try:
        return os.path.getsize(progress) > 0
    except OSError:
        return False


def main():
    parsed = parse(sys.argv)
    if parsed is None:
        print(
            "использование: run_timeout.py СЕКУНДЫ ФАЙЛ [--launch-guard СЕК --progress ФАЙЛ --reason-file ФАЙЛ [--build-fallback СЕК]] -- команда...",
            file=sys.stderr,
        )
        return 125
    seconds, out_path, opts, cmd = parsed
    fd = os.open(out_path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    try:
        proc = subprocess.Popen(cmd, stdout=fd, stderr=subprocess.STDOUT, start_new_session=True)
    except OSError:
        return 125
    finally:
        os.close(fd)

    begin = time.monotonic()
    marks = {"build": None, "connected": None}
    try:
        return watch(proc, begin, seconds, out_path, opts, marks)
    finally:
        if opts["timing"]:
            def fmt(v):
                return "-" if v is None else str(int(v))
            try:
                with open(opts["timing"], "w", encoding="utf-8") as f:
                    f.write("build=%s connected=%s total=%d\n" % (fmt(marks["build"]), fmt(marks["connected"]), time.monotonic() - begin))
            except OSError:
                pass


def final_scan(out_path, elapsed, opts, marks):
    """Команда завершилась: строки, напечатанные в последнюю секунду, ещё не прочитаны. Только для времени в --timing-file."""
    if opts["guard"] is None:
        return
    try:
        with open(out_path, "rb") as f:
            data = f.read()
    except OSError:
        return
    if marks["connected"] is None and CONNECTED in data:
        marks["connected"] = elapsed
    if marks["build"] is None and BUILD_DONE in data:
        marks["build"] = elapsed


def watch(proc, begin, seconds, out_path, opts, marks):
    offset = 0
    while True:
        try:
            rc = proc.wait(timeout=1)
        except subprocess.TimeoutExpired:
            pass
        else:
            final_scan(out_path, time.monotonic() - begin, opts, marks)
            return rc
        elapsed = time.monotonic() - begin
        if elapsed >= seconds:
            kill_group(proc)
            return 124
        if opts["guard"] is None:
            continue
        started = test_started(opts["progress"])
        if started and marks["connected"] is not None:
            continue
        try:
            with open(out_path, "rb") as f:
                f.seek(offset)
                chunk = f.read()
        except OSError:
            continue
        # граница между чтениями: маркер мог оказаться разрезанным, поэтому последние байты читаются ещё раз
        keep = max(len(CONNECTED), 40)
        offset += max(len(chunk) - keep, 0)
        if marks["connected"] is None and CONNECTED in chunk:
            marks["connected"] = elapsed
        if marks["build"] is None and BUILD_DONE in chunk:
            marks["build"] = elapsed
        if started:
            continue  # тест уже стартовал: только измеряем время, сбой запуска больше не выносится
        reason = None
        for marker, text in FAIL_MARKERS:
            if marker in chunk:
                reason = text
        if reason is None and marks["connected"] is None:
            if marks["build"] is not None:
                if elapsed - marks["build"] >= opts["guard"]:
                    reason = "через %d с после «Xcode build done» не появилось «Connected to Flutter application»" % opts["guard"]
            elif elapsed >= max(opts["guard"], opts["fallback"]):
                reason = (
                    "за %d с не появилось ни «Xcode build done», ни «Connected to Flutter application»"
                    % max(opts["guard"], opts["fallback"])
                )
        if reason is not None:
            kill_group(proc)
            with open(opts["reason"], "w", encoding="utf-8") as f:
                f.write(reason + "\n")
            return 126


if __name__ == "__main__":
    sys.exit(main())
