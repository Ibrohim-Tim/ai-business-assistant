#!/bin/sh
# Проверка после группы мутаций: нет *.orig, git diff и список неотслеживаемых файлов равны снимку.
# Использование: sh check.sh <метка>   (результат дописывается в $MUTATION_WORK/checks.log)
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(git -C "$HERE" rev-parse --show-toplevel)
WORK=${MUTATION_WORK:-$HERE/work}
mkdir -p "$WORK"
cd "$ROOT" || exit 1
LOG=$WORK/checks.log
echo "--- проверка после $1: $(date +%H:%M:%S)" >> "$LOG"
find backend -name '*.orig' >> "$LOG"
if [ "$(git diff | shasum | cut -c1-40)" = "$(shasum "$WORK/snap/tracked.patch" | cut -c1-40)" ]; then
  echo "diff == снимок" >> "$LOG"
else
  echo "DIFF ОТЛИЧАЕТСЯ" >> "$LOG"
fi
if for f in $(cat "$WORK/snap/untracked.txt"); do shasum "$f"; done | diff -q - "$WORK/snap/untracked.sha" >/dev/null; then
  echo "untracked == снимок" >> "$LOG"
else
  echo "UNTRACKED ОТЛИЧАЮТСЯ" >> "$LOG"
fi
