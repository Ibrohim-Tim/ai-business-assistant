#!/bin/sh
# Снимок рабочего дерева перед цепочкой мутаций: git diff, список и хэши неотслеживаемых файлов.
# Файлы пишутся в $MUTATION_WORK/snap (по умолчанию tools/mutation/work/snap, в git не попадает).
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(git -C "$HERE" rev-parse --show-toplevel)
WORK=${MUTATION_WORK:-$HERE/work}
mkdir -p "$WORK/snap"
cd "$ROOT" || exit 1
git diff > "$WORK/snap/tracked.patch"
git ls-files --others --exclude-standard > "$WORK/snap/untracked.txt"
for f in $(cat "$WORK/snap/untracked.txt"); do shasum "$f"; done > "$WORK/snap/untracked.sha"
echo "снимок: tracked.patch $(wc -l < "$WORK/snap/tracked.patch") строк, неотслеживаемых файлов $(wc -l < "$WORK/snap/untracked.txt")"
