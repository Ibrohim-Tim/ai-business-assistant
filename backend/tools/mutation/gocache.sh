# Временный кэш сборки Go на один прогон мутантов. Подключается точкой из сценария запуска (`. "$HERE/gocache.sh"`):
# создаёт каталог кэша, выставляет GOCACHE и удаляет каталог при выходе из сценария (обычном, по ошибке, по Ctrl-C и по
# сигналу завершения). Кэш общей сборки (`go env GOCACHE`) при этом не трогается и не растёт: каждый мутант собирается в
# свежий кэш прогона, а не копится годами (общий кэш мутационных прогонов разрастался до десятков ГиБ).
# Отключить (оставить общий кэш): MUTATION_KEEP_GOCACHE=1.
if [ -z "$MUTATION_KEEP_GOCACHE" ]; then
  GOCACHE=$(mktemp -d "${TMPDIR:-/tmp}/mutation-gocache.XXXXXX") || exit 1
  export GOCACHE
  trap 'rm -rf "$GOCACHE"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
fi
