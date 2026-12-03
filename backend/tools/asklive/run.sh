#!/bin/bash
# Живая проверка ответов модели по /ask и ежедневной находке на демо-данных. Запускается человеком, одной командой:
#
#   bash backend/tools/asklive/run.sh                 план и оценка стоимости, подтверждение [y/N], прогон
#   bash backend/tools/asklive/run.sh --ping          один платный вызов: ключ и адрес рабочие?
#   bash backend/tools/asklive/run.sh --rounds 2 --max-calls 80 --probe-scale 0.5 --yes     (параметры см. cmd/asklive)
#   bash backend/tools/asklive/run.sh --chat-probe    этап 0 чата: вопросы планировщику через response_format json_schema и
#                                                     заголовок x-data-logging-enabled на aliceai-llm и aliceai-llm-flash; ровно 52
#                                                     платных вызова (потолок не больше 60), данных клиента нет, результат
#                                                     ~/Desktop/chat_probe_<дата>.txt (занятое имя не перезаписывается: _2, _3 …)
#
# Режим --chat-eval (живая оценка чата 75 вопросами на пилотной базе) здесь не запускается: ему нужны переменные pilot.env, команда в
# docs/pilot-howto.md, раздел «Живая оценка чата с моделью» (go run ./cmd/asklive --chat-eval). Результат с текстами только в ~/ClientData.
#
# Платные вызовы: перед стартом печатается их ТОЧНЫЙ ПРЕДЕЛ и грубая оценка стоимости, без «y» вызовов нет; жёсткий потолок
# по умолчанию 120 (--max-calls). Ключ берётся только из backend/.env (читает сама программа), его нет ни на экране, ни в файле
# результата; после прогона файлы результата и вывода проверяются на значения секретов из .env (tools/asklive/scan_files.py).
# Результат: ~/Desktop/ask_live_<дата>.txt (права 600) и такая же сводка на экране.
#
# Что НЕ делает: не запускает сервер, не выдаёт и не отзывает токены и коды (идёт напрямую в insights, как хендлеры), не пишет в
# базу (только чтение демо-клиента «Тёплый Дом»), не трогает Docker и том базы. После прогона удаляет только свой временный
# каталог. Нужны: запущенная dev-база (docker compose из корня репозитория) и демо-данные (seeddemo).
# Совместимо с bash 3.2 (системный bash macOS).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
BACKEND="$(cd "$HERE/../.." && pwd)"

umask 077
T="$(mktemp -d)" || exit 1
cleanup() { rm -rf "$T"; }
trap cleanup EXIT
trap 'exit 130' INT TERM

[ -f "$BACKEND/.env" ] || { echo "нет backend/.env: ключ и адрес базы берутся оттуда"; exit 2; }
cd "$BACKEND" || exit 2
echo "сборка проверки..."
go build -o "$T/asklive" ./cmd/asklive || { echo "сборка не удалась"; exit 1; }

# stdout (там же вопрос y/N) идёт на экран и в файл для проверки; stderr тоже
"$T/asklive" "$@" 2> >(tee "$T/stderr.txt" >&2) | tee "$T/screen.txt"
RC=${PIPESTATUS[0]}

FILES="$T/screen.txt $T/stderr.txt"
RESULT="$(sed -n 's/^результат: //p' "$T/screen.txt" | tail -n 1)"
[ -n "${RESULT}" ] && [ -f "${RESULT}" ] && FILES="$FILES ${RESULT}"

echo
echo "=== Проверка выходных файлов на секреты"
# shellcheck disable=SC2086
python3 "$HERE/scan_files.py" $FILES
SCAN=$?
if [ "$SCAN" != "0" ]; then
  echo "ВНИМАНИЕ: в выходных файлах найдены секреты (см. выше). Файл результата: ${RESULT:-нет}. Удалите его и сообщите."
  [ "$RC" = "0" ] && RC=3
fi
echo "временные файлы удалены; процессов, токенов и кодов эта проверка не создавала"
exit "$RC"
