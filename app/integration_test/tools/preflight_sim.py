#!/usr/bin/env python3
"""Проверки перед прогоном слоёв симулятора (run_all.sh, раздел 0; отдельно: `python3 tools/preflight_sim.py --sim ID --owner ID`).

Ничего не меняет и ничего не запускает кроме чтения: `xcrun simctl list`, `lsof`, `ps`. Выход 0, если всё в порядке, иначе 1 и список причин.
Проверки: выбранный симулятор не симулятор владельца (там идёт его ручной flutter run), он есть в списке и это iPhone 16 Pro на iOS 18.1,
свободное место на томе домашнего каталога, загрузка машины (средняя за минуту не выше числа ядер), порт сервера свободен, на выбранном
симуляторе нет чужого процесса flutter (run, drive, attach).
"""
import argparse
import os
import re
import shutil
import subprocess
import sys

SIM_TYPE = "iPhone 16 Pro"
SIM_RUNTIME = "iOS 18.1"
FLUTTER_WORDS = ("flutter_tools", "flutter run", "flutter drive", "flutter attach", "flutter test", "flutter/bin/flutter")


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    return r.stdout


def find_simulator(listing, sim_id):
    """Строка списка симуляторов с этим id и заголовок среды выполнения над ней; None, если id нет."""
    runtime = None
    for line in listing.splitlines():
        m = re.match(r"^-- (.+) --$", line.strip())
        if m:
            runtime = m.group(1)
        if sim_id in line:
            return runtime, line.strip()
    return None


def foreign_flutter(ps_output, sim_id, own_pid):
    """Номера процессов flutter, в командной строке которых назван этот симулятор (кроме самого скрипта)."""
    pids = []
    for line in ps_output.splitlines():
        parts = line.strip().split(None, 1)
        if len(parts) != 2 or not parts[0].isdigit():
            continue
        pid, cmd = int(parts[0]), parts[1]
        if pid == own_pid or sim_id not in cmd:
            continue
        if any(w in cmd for w in FLUTTER_WORDS):
            pids.append(pid)
    return pids


def check(sim, owner, port, min_free_gb, load, cpus, free_gb, listing, lsof_out, ps_out, own_pid=0):
    """Список (ok, текст). Все входы переданы готовыми: функция чистая, проверяется тестом на выдуманных данных."""
    out = []

    def add(ok, text):
        out.append((ok, text))

    add(sim != owner, "симулятор слоёв не совпадает с симулятором владельца" if sim != owner else
        "симулятор слоёв совпадает с симулятором владельца: там идёт его ручной flutter run, останов")
    found = find_simulator(listing, sim)
    if found is None:
        add(False, "симулятора слоёв нет в списке (xcrun simctl list devices available)")
    else:
        runtime, line = found
        add(runtime == SIM_RUNTIME and SIM_TYPE in line, f"симулятор: {line} ({runtime})" if runtime == SIM_RUNTIME and SIM_TYPE in line
            else f"симулятор должен быть {SIM_TYPE} на {SIM_RUNTIME}, а это {line} ({runtime})")
    add(free_gb >= min_free_gb, f"свободно {free_gb:.1f} ГБ (нужно не меньше {min_free_gb})")
    add(load <= cpus, f"загрузка за минуту {load:.1f} при {cpus} ядрах" + ("" if load <= cpus else ": дождитесь, когда фоновые прогоны закончатся"))
    add(not lsof_out.strip(), f"порт {port} свободен" if not lsof_out.strip() else f"порт {port} занят, остановите то, что его слушает")
    pids = foreign_flutter(ps_out, sim, own_pid)
    add(not pids, "на симуляторе слоёв нет чужого flutter" if not pids else "на симуляторе слоёв работает чужой flutter, процессы: " + ", ".join(map(str, pids)))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sim", required=True)
    ap.add_argument("--owner", required=True)
    ap.add_argument("--port", type=int, default=8080)
    ap.add_argument("--min-free-gb", type=float, default=10)
    a = ap.parse_args()
    free = shutil.disk_usage(os.path.expanduser("~")).free / 1e9
    results = check(
        a.sim, a.owner, a.port, a.min_free_gb, os.getloadavg()[0], os.cpu_count() or 1, free,
        run(["xcrun", "simctl", "list", "devices", "available"]),
        run(["lsof", f"-iTCP:{a.port}", "-sTCP:LISTEN"]),
        run(["ps", "-axo", "pid=,command="]), os.getpid(),
    )
    bad = 0
    for ok, text in results:
        print(("    ok: " if ok else "    НЕТ: ") + text)
        bad += 0 if ok else 1
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
