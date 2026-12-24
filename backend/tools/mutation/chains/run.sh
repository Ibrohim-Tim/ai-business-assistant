#!/bin/sh
# Цепочка групп мутаций в фоне:  nohup caffeinate -i sh chains/run.sh ask pay err > "$MUTATION_WORK/driver.log" 2>&1 &
# Перед группой проверяется место на диске (меньше 6 ГиБ: go clean -cache). Логи: $MUTATION_WORK/logs/<метка>_<группа>.log,
# маркер готовности: $MUTATION_WORK/logs/<метка>_done.log. Метка: переменная CHAIN (по умолчанию дата и время).
# ONLY_FILE=<суффикс пути> оставляет в каждой группе мутантов только этого файла (lib/only_file.py).
# Кэш сборки Go цепочки постоянный отдельный (gocache.sh) и подрезается в конце до лимита: общий кэш не раздувается.
HERE=$(cd "$(dirname "$0")/.." && pwd)
. "$HERE/gocache.sh"  # постоянный кэш мутаций, подрезается в конце (MUTATION_KEEP_GOCACHE=1 — без него)
ROOT=$(git -C "$HERE" rev-parse --show-toplevel)
WORK=${MUTATION_WORK:-$HERE/work}
CHAIN=${CHAIN:-$(date +%Y%m%d_%H%M)}
mkdir -p "$WORK/logs"
cd "$ROOT" || exit 1
for g in "$@"; do
  avail=$(df -k "$ROOT" | awk 'NR==2{print $4}')
  if [ "$avail" -lt 6291456 ]; then
    echo "$(date +%H:%M:%S) перед группой $g свободно $((avail/1048576)) ГиБ < 6: go clean -cache" >> "$WORK/driver.log"
    (cd backend && go clean -cache) >> "$WORK/driver.log" 2>&1
  fi
  if [ -n "$ONLY_FILE" ]; then
    python3 "$HERE/lib/only_file.py" "$g" "$ONLY_FILE" > "$WORK/logs/${CHAIN}_$g.log" 2>&1
  else
    python3 "$HERE/groups/mutate_$g.py" > "$WORK/logs/${CHAIN}_$g.log" 2>&1
  fi
  sh "$HERE/check.sh" "$g-$CHAIN"
done
echo ГОТОВО > "$WORK/logs/${CHAIN}_done.log"
