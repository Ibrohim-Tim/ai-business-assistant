#!/bin/sh
# Любая команда мутационного прогона с постоянным отдельным кэшем сборки Go (подрезается до лимита в конце):
#   sh with_gocache.sh python3 groups/mutate_sub.py
#   sh with_gocache.sh python3 lib/only_names.py auth AU10 AU30
# Цепочки chains/run.sh и chains/run_subset.sh подключают тот же кэш сами (gocache.sh).
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/gocache.sh"
"$@"
