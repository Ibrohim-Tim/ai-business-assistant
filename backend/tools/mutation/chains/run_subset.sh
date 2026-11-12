#!/bin/sh
# Цепочка выбранных мутантов в фоне:  CHAIN=метка nohup caffeinate -i sh chains/run_subset.sh work/subset.txt > work/driver.log 2>&1 &
# Файл со списком: по строке на группу, «группа номер номер ...» (номер это первое слово имени мутанта, точное
# совпадение; пустые строки и строки с # пропускаются). Группа не должна повторяться: лог называется по группе.
# Проверка места на диске, логи, check.sh, временный GOCACHE и маркер готовности как у chains/run.sh. Неизвестный номер останавливает
# группу до прогона (код 2 в логе), цепочка при этом продолжается со следующей строки.
HERE=$(cd "$(dirname "$0")/.." && pwd)
. "$HERE/gocache.sh"  # временный GOCACHE на цепочку, удаляется в конце (MUTATION_KEEP_GOCACHE=1 — общий кэш)
ROOT=$(git -C "$HERE" rev-parse --show-toplevel)
WORK=${MUTATION_WORK:-$HERE/work}
CHAIN=${CHAIN:-$(date +%Y%m%d_%H%M)}
if [ -z "$1" ] || [ ! -f "$1" ]; then echo "нужен файл со списком мутантов" >&2; exit 2; fi
SPEC=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")  # абсолютный путь: дальше идёт cd в корень репозитория
mkdir -p "$WORK/logs"
cd "$ROOT" || exit 1
grep -v '^[[:space:]]*\(#\|$\)' "$SPEC" | while read -r group ids; do
  avail=$(df -k "$ROOT" | awk 'NR==2{print $4}')
  if [ "$avail" -lt 6291456 ]; then
    echo "$(date +%H:%M:%S) перед группой $group свободно $((avail/1048576)) ГиБ < 6: go clean -cache" >> "$WORK/driver.log"
    (cd backend && go clean -cache) >> "$WORK/driver.log" 2>&1
  fi
  # shellcheck disable=SC2086
  python3 "$HERE/lib/only_names.py" "$group" $ids > "$WORK/logs/${CHAIN}_$group.log" 2>&1 < /dev/null
  rc=$?
  echo "$(date +%H:%M:%S) $group: код выхода $rc" >> "$WORK/driver.log"
  sh "$HERE/check.sh" "$group-$CHAIN" < /dev/null
done
echo ГОТОВО > "$WORK/logs/${CHAIN}_done.log"
