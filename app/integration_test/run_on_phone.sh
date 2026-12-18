#!/bin/bash
# Просмотр приложения на настоящем iPhone: debug-сборка (или profile, флаг --profile) на телефон против локального сервера на этом Маке
# (демо-клиент).
# Запуск: bash app/integration_test/run_on_phone.sh   (только проверки без запуска: --check; другой телефон: PHONE_ID=<id>)
# Плавность и скорость смотрят в profile: bash app/integration_test/run_on_phone.sh --profile   (debug на телефоне заметно медленнее;
#  --profile сочетается с --check и --loader-preview; release скрипт не собирает)
# Предпросмотр индикатора загрузки: bash app/integration_test/run_on_phone.sh --loader-preview   (см. ниже, «Режим --loader-preview»)
#
# Что делает:
#  1. Проверки до старта (по-русски, что сделать, и остановка): Docker Desktop запущен, контейнер базы поднят, iPhone по кабелю виден во
#     `flutter devices`, порт свободен, у демо-клиента не слишком много активных токенов. Том базы не трогается: из docker только
#     чтение (`info`, `compose ps`, `volume ls`); ни down, ни prune, ни volume rm здесь нет (проверяет test_run_on_phone.py).
#  2. Сервер слушает 0.0.0.0:8080 ТОЛЬКО на время работы скрипта (по выходу, Ctrl+C и сигналам останавливается). Показывается
#     LAN-IP Мака и адрес для приложения. LLM выключен, оплата с выдуманными реквизитами (как в тестах).
#     Необязательная задержка ответов (только для просмотра индикатора загрузки): RESPONSE_DELAY_MS=<1–10000> bash run_on_phone.sh.
#     Тогда сервер слушает 127.0.0.1:8081, а на 0.0.0.0:8080 стоит прокси tools/delay_proxy.py (только стандартная библиотека), который
#     ждёт заданное число мс перед пересылкой каждого запроса и возвращает ответ как есть; адрес для приложения тот же. Прокси ничего не
#     пишет про запросы (ни путей, ни заголовков, ни тел), останавливается вместе со скриптом; 0 или не задано: всё как обычно.
#     Значение вне 1–10000 или не число: скрипт останавливается до старта чего-либо (код 2). В режиме --loader-preview не используется.
#  3. Данные: только демо-клиент. seeddemo без --reset: если данных нет, запишет; если есть, ничего не изменит. Подписка демо-клиента
#     выставляется на 30 дней вперёд (одна колонка одной строки, как в run_all.sh).
#  4. Код активации: issuecode --no-print-code --code-fd 3 (и --first-name <имя>, если в demo_client.env задано необязательное
#     DEMO_FIRST_NAME: имя проверяется до запуска сервера и нигде не печатается, приложение покажет «<Имя>, добро пожаловать»); код идёт только в память скрипта и в буфер обмена (pbcopy) попадает прямо перед `flutter run`, после подготовки. На экран,
#     в журналы, файлы и историю команд он не попадает. После выхода из буфера он стирается, если там всё ещё код (по виду).
#  5. Приложение: `flutter run --debug` (с --profile: `--profile`) на телефон, адрес сервера через --dart-define=API_BASE_URL. Исключение
#     App Transport Security (HTTP по локальной сети) есть в конфигурациях Debug и Profile (обе берут ios/Runner/Info-Debug.plist), в
#     Release его нет. С --profile скрипт до всего остального проверяет по project.pbxproj, что Profile берёт этот файл.
#     DEMO_COVER_LOG=1 (необязательно): добавляет --dart-define=COVER_LOG=true, диагностический журнал [COVER] (см. app/README.md).
#  6. Журналы в $TMPDIR (каталог 700, файлы 600), в конце прогон через secretscan --file.
#  7. После выхода: сервер остановлен, порт закрыт, процессы запуска не висят, контейнер базы и том на месте.
# Режим --pilot: то же приложение на телефон против ПИЛОТНОЙ базы (assistant_pilot, тестовые данные 1С, загрузчик backend/cmd/import1c) вместо
#  демо-клиента: bash app/integration_test/run_on_phone.sh --pilot   (сочетается с --check). Что иначе, чем в демо-режиме:
#   - всегда profile-сборка (--pilot включает --profile);
#   - сервер на 0.0.0.0:8080 с DATABASE_URL пилота; адрес Мака в локальной сети определяется сам (LAN_IP=<адрес> задаёт вручную);
#   - телефон может быть беспроводным (Wi-Fi): в демо-режиме скрипт требует кабель;
#   - база и клиент берутся из ~/ClientData/work/pilot.env (права 600, вне репозитория; переменная PILOT_ENV_FILE для тестов):
#     PILOT_DATABASE_URL (только локальная база assistant_pilot, порт 5432) и PILOT_CLIENT_ID (id пилотного клиента из вывода загрузчика;
#     клиент по имени или «первый попавшийся» не выбирается). Значения нигде не печатаются;
#   - seeddemo и выставление подписки не запускаются (данные и подписку пилота ведёт загрузчик), только код активации (одноразовый, 24 часа):
#     он идёт в буфер обмена тем же способом, что в демо-режиме, и нигде не печатается и не пишется в журналы;
#   - LLM выключен, как в демо-режиме (данные пилота в облако не уходят); RESPONSE_DELAY_MS и --loader-preview с --pilot несовместимы (код 2).
# Режим --loader-preview: показать на телефоне индикатор MoneyLoader (app/tool/loader_preview.dart, отдельная точка входа). БЕЗ бэкенда,
#  Docker, базы, сервера, кода активации и буфера обмена: из проверок остаются flutter в PATH, телефон виден по кабелю, подпись; всё про
#  сервер и код пропускается. Запуск: flutter run на выбранный телефон с точкой входа tool/loader_preview.dart, debug. Выход: q в этом окне или Ctrl+C.
#  Журналы и secretscan в конце по тем же правилам. Можно вместе с --check (только проверки).
# Подпись приложения (Apple ID, Team) скрипт не настраивает: Team и Bundle ID берутся из проекта и показываются на экране.
# Совместимо с bash 3.2 (системный bash macOS).

set -u
set +x
umask 077

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
PORT=8080                                # как в run_all.sh; по этому порту приложение ходит на сервер (или на прокси задержки)
SERVER_PORT=$PORT                        # порт настоящего сервера; при RESPONSE_DELAY_MS > 0 это 8081, а на $PORT слушает прокси
SERVER_HOST=0.0.0.0                      # при RESPONSE_DELAY_MS > 0 сервер слушает только 127.0.0.1
REAL_SERVER_PORT_WITH_DELAY=8081
RESPONSE_DELAY_MS="${RESPONSE_DELAY_MS:-0}"
DELAY_ON=0                               # 1 — прокси задержки запущен
PROBE_TIMEOUT=3                          # секунд на проверку /health по адресу приложения (с задержкой ответа увеличивается)
ROLE_LABEL="директор"
# id демо-клиента берётся ТОЛЬКО из этого файла (шаблон: demo_client.env.example); клиент по имени или «первый попавшийся» не выбирается
DEMO_CLIENT_FILE="${DEMO_CLIENT_FILE:-$HERE/demo_client.env}"   # переменную окружения задают только тесты скриптов
DEMO_CLIENT_ID=""
DEMO_FIRST_NAME=""                       # необязательное имя демо-пользователя из demo_client.env (DEMO_FIRST_NAME); нигде не печатается
NAME_ARGS=()                             # --first-name <имя> для issuecode, если имя задано; пусто — флаг не передаётся
MAX_ACTIVE_TOKENS=8                      # лимит сервера 10 активных токенов на клиента: оставляем запас
CHECK_ONLY=0
PILOT=0                                  # 1 — режим --pilot: пилотная база вместо демо (см. шапку)
PILOT_ENV_FILE="${PILOT_ENV_FILE:-$HOME/ClientData/work/pilot.env}"   # переменную окружения задают тесты скриптов
PILOT_DSN=""                             # значение PILOT_DATABASE_URL: только в памяти скрипта и в окружении подпроцессов backend, нигде не печатается
PILOT_PASSWORD=""                        # пароль из него: только чтобы проверить, что его нет ни в одном журнале
LOADER_PREVIEW=0                         # 1 — режим --loader-preview: ни сервера, ни базы, ни кода активации
RUN_MODE=debug                           # режим сборки приложения на телефон: debug, а по флагу profile; release скрипт не собирает
for arg in "$@"; do
  case "$arg" in
    --check) CHECK_ONLY=1 ;;
    --loader-preview) LOADER_PREVIEW=1 ;;
    --profile) RUN_MODE=profile ;;
    --pilot) PILOT=1; RUN_MODE=profile ;;
  esac
done

T=""
SERVER_PID=""
PROXY_PID=""
LAN_IP="${LAN_IP:-}"
PHONE_ID="${PHONE_ID:-}"
CLEANED=0
ISSUED_CODE=""; CLIENT_ID=""
CODE_ISSUED=0                            # 1 после того, как этот запуск положил код в буфер (только тогда буфер стирается)

log() { printf '%s\n' "$*"; [ -n "$T" ] && printf '%s\n' "$*" >> "$T/run.log"; return 0; }
die() { log "    $*"; exit 1; }

# ---------------------------------------------------------------- вспомогательное (проверяется тестами)

# 0 — адрес из частной сети (10/8, 172.16/12, 192.168/16): только такие допустимы для HTTP в debug-сборке приложения.
private_ip() {
  case "$1" in
    10.*.*.*|192.168.*.*) return 0 ;;
    172.*.*.*) local second="${1#172.}"; second="${second%%.*}"
      case "$second" in ''|*[!0-9]*) return 1 ;; esac
      [ "$second" -ge 16 ] && [ "$second" -le 31 ] ;;
    *) return 1 ;;
  esac
}

# LAN-IP этого Мака: интерфейс маршрута по умолчанию, затем en0 и en1.
detect_lan_ip() {
  local ifc ip
  for ifc in $(route -n get default 2>/dev/null | awk '/interface:/ {print $2}') en0 en1; do
    ip="$(ipconfig getifaddr "$ifc" 2>/dev/null)"
    if [ -n "$ip" ]; then printf '%s' "$ip"; return 0; fi
  done
  return 1
}

# Настоящие iPhone из `flutter devices --machine` (stdin): строки «id<TAB>имя», симуляторы и другие платформы отброшены.
phones_from_json() {
  python3 -I -c '
import json, sys
try:
    devices = json.load(sys.stdin)
except Exception:
    sys.exit(2)
for d in devices:
    if d.get("targetPlatform") == "ios" and not d.get("emulator", False):
        print("%s\t%s" % (d.get("id", ""), d.get("name", "")))
'
}

# Строка `flutter devices` про этот телефон помечена как wireless.
is_wireless_line() { printf '%s\n' "$1" | grep -qi 'wireless'; }

# Код возврата 0, если в буфере обмена стоит код активации (по виду XXXX-XXXX-XXXX): тогда его стирают.
looks_like_code() { printf '%s' "$1" | grep -Eq '^[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}$'; }

# Количество строк «активен» во входе `tokens list --client <id>` (stdin). В таблице одного клиента нет столбца с его именем (8Г: фильтр
# по имени отбрасывал все строки, и предпроверка лимита ничего не считала), поэтому считаются строки, начинающиеся с UUID токена.
# LC_ALL=C обязателен: awk сравнивает строки через strcoll, в UTF-8-локали (en_US.UTF-8) у кириллицы нет весов, и «отозван» равен «активен».
active_demo_tokens() { LC_ALL=C awk '$1 ~ /^[0-9a-f]+(-[0-9a-f]+)+$/ && $NF == "активен" {c++} END {print c+0}'; }

# Предпроверка пакетов без интернета. `flutter run` запускается с --no-pub: без него каждый запуск делает pub get и ходит на pub.dev
# (проверка advisories), а без сети падает с «Failed host lookup: pub.dev» (код 69). Здесь pub get выполняется один раз и только из
# локального кеша (--offline); если пакетов в кеше не хватает (pubspec.yaml или pubspec.lock изменились, кеш пуст), скрипт
# останавливается с понятным объяснением и кодом 78 (не 69) до проверок телефона, Docker и сборки сервера.
PUB_EXIT=78
preflight_pub() {
  local out rc
  out="$( cd "$REPO/app" && flutter pub get --offline 2>&1 )"; rc=$?
  if [ "$rc" != "0" ]; then
    log "    не удалось подготовить пакеты Flutter без интернета (flutter pub get --offline, код $rc): в локальном кеше пакетов чего-то не хватает, либо pubspec.yaml или pubspec.lock изменились после последнего pub get."
    log "    Что сделать: подключите интернет, один раз выполните  cd app && flutter pub get  и запустите скрипт снова (после этого интернет не нужен)."
    printf '%s\n' "$out" | tail -n 6 | while IFS= read -r line; do log "      $line"; done
    exit "$PUB_EXIT"
  fi
  log "    пакеты Flutter на месте (flutter pub get --offline), интернет для запуска не нужен"
}

# Команды backend (issuecode, tokens, subscription, seeddemo) читают backend/.env из ТЕКУЩЕГО каталога (godotenv.Load): без него нет
# DATABASE_URL, и они завершаются ошибкой. Поэтому все они запускаются отсюда, а не из корня репозитория.
# В режиме --pilot команды и сервер получают DATABASE_URL пилота через окружение подпроцесса (не через аргументы: в `ps` значения нет).
backend_cmd() { ( cd "$REPO/backend" && if [ "$PILOT" = "1" ]; then export DATABASE_URL="$PILOT_DSN"; fi && "$@" ); }

# Фильтр для вывода команд на экран и в журнал: маскирует всё, похожее на код активации (с дефисами и без), токен (32 и больше знаков
# base64url), «Bearer …», пароль в строке подключения и учётные данные в адресе. Читает stdin.
mask_secrets() {
  sed -E \
    -e 's/[2-9A-HJ-NP-Za-hj-np-z]{4}-[2-9A-HJ-NP-Za-hj-np-z]{4}-[2-9A-HJ-NP-Za-hj-np-z]{4}/[код скрыт]/g' \
    -e 's/[Bb]earer[[:space:]]+[^[:space:]]+/Bearer [токен скрыт]/g' \
    -e 's/[Pp]assword=[^[:space:]]+/password=[скрыт]/g' \
    -e 's#://[^/@[:space:]]+@#://[скрыт]@#g' \
    -e 's/[A-Za-z0-9_-]{32,}/[токен скрыт]/g' \
    -e 's/(^|[^A-Za-z0-9])[2-9A-HJ-NP-Z]{12}($|[^A-Za-z0-9])/\1[код скрыт]\2/g'
}

# Печатает файл на экран и в журнал через mask_secrets (отступ 6 пробелов); пустой файл ничего не печатает.
show_masked() {
  [ -s "$1" ] || return 0
  mask_secrets < "$1" | while IFS= read -r line; do log "      $line"; done
}

# Выдаёт код демо-клиенту: код приходит ТОЛЬКО через дескриптор 3 в переменную ISSUED_CODE (stdout команды уходит в файл без кода),
# client_id (не секрет) в CLIENT_ID. При сбое причина (stderr команды через mask_secrets) идёт на экран и в журнал.
issue_demo_code() {
  ISSUED_CODE=""; CLIENT_ID=""
  ISSUED_CODE="$(backend_cmd "$T/issuecode" --client "$DEMO_CLIENT_ID" --label "$ROLE_LABEL" ${NAME_ARGS[@]+"${NAME_ARGS[@]}"} --no-print-code --code-fd 3 3>&1 >"$T/issue.out" 2>"$T/issue.err")" || {
    ISSUED_CODE=""
    log "    issuecode завершился с ошибкой; его сообщение (коды и токены скрыты):"
    show_masked "$T/issue.err"
    rm -f "$T/issue.out" "$T/issue.err"
    return 1
  }
  CLIENT_ID="$(awk '/^client_id:/ {print $2}' "$T/issue.out" | grep -E '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' | head -n 1)"
  rm -f "$T/issue.out" "$T/issue.err"
  if [ -z "$CLIENT_ID" ] || [ -z "$ISSUED_CODE" ]; then
    ISSUED_CODE=""
    log "    issuecode отработал, но не вернул client_id или код"
    return 1
  fi
  if [ "$CLIENT_ID" != "$DEMO_CLIENT_ID" ]; then
    ISSUED_CODE=""
    log "    issuecode вернул client_id, не совпадающий с DEMO_CLIENT_ID из demo_client.env: код не используется"
    return 1
  fi
  return 0
}

# Файл Info.plist, который берёт конфигурация $1 цели Runner (по project.pbxproj): первая строка INFOPLIST_FILE блока этой конфигурации.
config_plist() {
  awk -v want="$1" '
    /isa = XCBuildConfiguration/ { plist = "" }
    /^\t+INFOPLIST_FILE = / { plist = $0; sub(/.*INFOPLIST_FILE = /, "", plist); sub(/;.*/, "", plist) }
    $0 ~ "^\t\t\tname = " want ";$" { if (plist != "") { print plist; exit } }
  ' "$PBX"
}
# 0, если конфигурация Profile цели Runner берёт тот же плист, что и Debug (в нём исключение App Transport Security для локальной сети);
# значения кладёт в PROFILE_PLIST и DEBUG_PLIST. Release исключения не получает никогда: его плист здесь не смотрится, это держит
# test/ios/info_plist_ats_test.dart.
profile_ats_ok() {
  PROFILE_PLIST="$(config_plist Profile)"
  DEBUG_PLIST="$(config_plist Debug)"
  [ -n "$PROFILE_PLIST" ] && [ "$PROFILE_PLIST" = "$DEBUG_PLIST" ]
}

# Читает необязательное имя для приветствия из файла $1 (demo_client.env, переменная DEMO_FIRST_NAME): проверяет его ДО запуска
# сервера (tools/first_name.py) и кладёт в DEMO_FIRST_NAME и NAME_ARGS (--first-name и значение отдельными словами массива, поэтому
# оболочка значение не раскрывает: кавычки, $() и пробелы остаются данными). Нет переменной — NAME_ARGS пуст, флаг не передаётся.
# Имя нигде не печатается. Возврат 0 — готово (с именем или без), иначе код проверки (6 — имя не подходит, сообщение без значения).
load_demo_first_name() {
  local name rc
  DEMO_FIRST_NAME=""; NAME_ARGS=()
  name="$(python3 "$HERE/tools/first_name.py" get "$1")"; rc=$?
  case "$rc" in
    0) DEMO_FIRST_NAME="$name"; NAME_ARGS=(--first-name "$name") ;;
    1) ;;
    *) return "$rc" ;;
  esac
  return 0
}

pid_alive() {
  local st; st="$(ps -o stat= -p "$1" 2>/dev/null)"
  [ -n "$st" ] && [ "${st#Z}" = "$st" ]
}

port_listening() { lsof -nP -iTCP:"${1:-$PORT}" -sTCP:LISTEN >/dev/null 2>&1; }
server_up() { [ "$(curl -s -m 1 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$SERVER_PORT/health")" = "200" ]; }

# Значение RESPONSE_DELAY_MS: 0 (без задержки) или целое число от 1 до 10000 без ведущих нулей и знаков; пустое значение считается 0.
valid_delay() {
  case "$1" in
    0) return 0 ;;
    [1-9]|[1-9][0-9]|[1-9][0-9][0-9]|[1-9][0-9][0-9][0-9]|10000) return 0 ;;
  esac
  return 1
}

# ---------------------------------------------------------------- остановка (EXIT, INT, TERM, HUP)
stop_server() {
  local i
  if [ -n "$SERVER_PID" ] && pid_alive "$SERVER_PID"; then
    # SIGTERM: сервер завершается аккуратно (начатые запросы дорабатывают до server.ShutdownTimeout = 10 с), ждём до 15 с;
    # tools/test_server_stop.py держит ожидание больше времени завершения сервера.
    kill "$SERVER_PID" 2>/dev/null
    for i in $(seq 1 60); do pid_alive "$SERVER_PID" || break; sleep 0.25; done
    if pid_alive "$SERVER_PID"; then
      kill -9 "$SERVER_PID" 2>/dev/null
      for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do pid_alive "$SERVER_PID" || break; sleep 0.25; done
    fi
  fi
  SERVER_PID=""
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do port_listening "$SERVER_PORT" || return 0; sleep 0.25; done
  return 1
}

# Останавливает прокси задержки (если он запущен этим скриптом) и проверяет, что порт приложения закрыт.
stop_proxy() {
  local i
  if [ -n "$PROXY_PID" ] && pid_alive "$PROXY_PID"; then
    kill "$PROXY_PID" 2>/dev/null
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do pid_alive "$PROXY_PID" || break; sleep 0.25; done
    if pid_alive "$PROXY_PID"; then
      kill -9 "$PROXY_PID" 2>/dev/null
      for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do pid_alive "$PROXY_PID" || break; sleep 0.25; done
    fi
  fi
  PROXY_PID=""
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do port_listening "$PORT" || return 0; sleep 0.25; done
  return 1
}

cleanup() {
  local rc=$?
  [ "$CLEANED" = "1" ] && return 0
  CLEANED=1
  trap '' INT TERM HUP
  set +e
  local problems=0
  log ""
  log "Завершение: остановка и проверка"
  if [ "$LOADER_PREVIEW" = "1" ]; then
    # предпросмотр индикатора: сервера, порта, базы и кода не было; остаётся только свой flutter run
    if [ -n "$PHONE_ID" ]; then
      pkill -TERM -f -- "-d $PHONE_ID --$RUN_MODE -t tool/loader_preview.dart" 2>/dev/null
      sleep 1
      if pgrep -f -- "-d $PHONE_ID --$RUN_MODE -t tool/loader_preview.dart" >/dev/null 2>&1; then
        pkill -KILL -f -- "-d $PHONE_ID --$RUN_MODE -t tool/loader_preview.dart" 2>/dev/null
        sleep 1
      fi
      if pgrep -f -- "-d $PHONE_ID --$RUN_MODE -t tool/loader_preview.dart" >/dev/null 2>&1; then log "    ВНИМАНИЕ: процесс flutter run предпросмотра всё ещё жив"; problems=1
      else log "    процессов запуска предпросмотра не осталось"; fi
    fi
  else
  # хвосты запуска приложения: свой flutter run (в командной строке адрес этого запуска) и вспомогательные процессы
  if [ -n "$LAN_IP" ]; then
    pkill -TERM -f "API_BASE_URL=http://$LAN_IP:$PORT" 2>/dev/null
    sleep 1
    if pgrep -f "API_BASE_URL=http://$LAN_IP:$PORT" >/dev/null 2>&1; then
      pkill -KILL -f "API_BASE_URL=http://$LAN_IP:$PORT" 2>/dev/null
      sleep 1
    fi
    if pgrep -f "API_BASE_URL=http://$LAN_IP:$PORT" >/dev/null 2>&1; then log "    ВНИМАНИЕ: процесс запуска приложения всё ещё жив (pgrep -fl API_BASE_URL)"; problems=1
    else log "    процессов запуска приложения не осталось"; fi
  fi
  if [ "$DELAY_ON" = "1" ]; then
    if stop_proxy; then log "    прокси задержки остановлен, порт $PORT закрыт"
    else log "    ВНИМАНИЕ: порт $PORT всё ещё слушают (lsof -nP -iTCP:$PORT -sTCP:LISTEN)"; problems=1; fi
  fi
  if stop_server; then log "    сервер остановлен, порт $SERVER_PORT закрыт"
  else log "    ВНИМАНИЕ: порт $SERVER_PORT всё ещё слушают (lsof -nP -iTCP:$SERVER_PORT -sTCP:LISTEN)"; problems=1; fi
  # код активации в буфере: стираем, только если там всё ещё код (по виду); чужое содержимое не трогаем
  if [ "$CODE_ISSUED" = "1" ] && command -v pbpaste >/dev/null 2>&1 && looks_like_code "$(pbpaste 2>/dev/null)"; then
    printf '' | pbcopy
    log "    код активации стёрт из буфера обмена"
  fi
  # база: только чтение, ничего не запускается и не удаляется
  if docker info >/dev/null 2>&1; then
    if (cd "$REPO" && docker compose --env-file backend/.env ps --services --status running 2>/dev/null | grep -qx db); then log "    контейнер базы работает (не тронут)"
    else log "    ВНИМАНИЕ: контейнер базы не работает (скрипт его не останавливал; проверьте docker compose --env-file backend/.env ps)"; problems=1; fi
    if docker volume ls --format '{{.Name}}' 2>/dev/null | grep -Eq '(^|_)pgdata$'; then log "    том базы pgdata на месте"
    else log "    ВНИМАНИЕ: том pgdata не найден в docker volume ls"; problems=1; fi
  else
    log "    Docker не отвечает: состояние контейнера и тома не проверено"; problems=1
  fi
  fi
  # журналы: коды, токены, значения из backend/.env не должны попасть ни в один
  if [ -n "$T" ]; then
    local f
    for f in "$T/run.log" "$T/server.log" "$T/proxy.log" "$T/flutter.log"; do
      [ -s "$f" ] || continue
      if python3 "$REPO/backend/tools/secretscan/scan.py" --file "$f" > "$T/scan.out" 2>&1; then
        log "    журнал $(basename "$f"): secretscan, находок нет"
      else
        log "    ВНИМАНИЕ: журнал $(basename "$f"): secretscan нашёл совпадения или не отработал (отчёт со счётчиками без значений: $T/scan.out); журнал не публикуйте"; problems=1
      fi
    done
    # имя демо-пользователя не должно оказаться ни в одном журнале (сам скрипт его не печатает); значение не показывается
    if [ -n "$DEMO_FIRST_NAME" ]; then
      for f in "$T/run.log" "$T/server.log" "$T/proxy.log" "$T/flutter.log"; do
        if [ -s "$f" ] && grep -qF -- "$DEMO_FIRST_NAME" "$f"; then
          log "    ВНИМАНИЕ: в журнале $(basename "$f") найдено имя из demo_client.env (значение не показывается); журнал не публикуйте"; problems=1
        fi
      done
    fi
    # пароль и строка подключения пилота не должны оказаться ни в одном журнале (сам скрипт их не печатает); значения не показываются
    if [ "$PILOT" = "1" ]; then
      for f in "$T/run.log" "$T/server.log" "$T/proxy.log" "$T/flutter.log"; do
        [ -s "$f" ] || continue
        if { [ -n "$PILOT_PASSWORD" ] && grep -qF -- "$PILOT_PASSWORD" "$f"; } || { [ -n "$PILOT_DSN" ] && grep -qF -- "$PILOT_DSN" "$f"; }; then
          log "    ВНИМАНИЕ: в журнале $(basename "$f") найдены значения из pilot.env (значения не показываются); журнал не публикуйте"; problems=1
        fi
      done
    fi
    log "    журналы: $T (run.log, server.log, proxy.log, flutter.log)"
  fi
  [ "$problems" = "0" ] && log "Готово: всё остановлено, база на месте." || log "Остановка с замечаниями, см. выше."
  [ "$rc" = "0" ] && [ "$problems" != "0" ] && rc=1
  exit "$rc"
}
# Файл подключён командой `source` (тесты): определения выше, обработчиков и выполнения ниже не будет.
if [ "${BASH_SOURCE[0]}" != "$0" ]; then return 0; fi

# Задержка ответов: значение проверяется ДО старта чего-либо (ни каталога, ни обработчиков, ни проверок). Режим --loader-preview
# сервера не поднимает, задержка в нём не используется (значение всё равно проверяется).
if ! valid_delay "$RESPONSE_DELAY_MS"; then
  echo "RESPONSE_DELAY_MS задан неверно: допустимо целое число миллисекунд от 1 до 10000 (задержка ответов для просмотра индикатора) или 0 / не задано (без задержки). Скрипт ничего не запускал."
  exit 2
fi
if [ "$PILOT" = "1" ] && { [ "$LOADER_PREVIEW" = "1" ] || [ "$RESPONSE_DELAY_MS" != "0" ]; }; then
  echo "--pilot несовместим с --loader-preview и с RESPONSE_DELAY_MS: это разные режимы. Скрипт ничего не запускал."
  exit 2
fi
if [ "$RESPONSE_DELAY_MS" != "0" ] && [ "$LOADER_PREVIEW" != "1" ]; then
  DELAY_ON=1
  SERVER_PORT=$REAL_SERVER_PORT_WITH_DELAY
  SERVER_HOST=127.0.0.1
  PROBE_TIMEOUT=$((4 + RESPONSE_DELAY_MS / 1000))
fi

# База только локальная и id демо-клиента задан явно: САМЫМ первым делом (до каталога, обработчиков выхода, flutter, Docker, сборки и
# любого запуска). Пароль из DATABASE_URL нигде не печатается. Подробности и коды возврата 3, 4, 5: tools/preflight_env.py.
# Режим --loader-preview базы не касается.
if [ "$LOADER_PREVIEW" != "1" ]; then
  command -v python3 >/dev/null 2>&1 || { echo "    ОСТАНОВКА: не найден python3 в PATH: он нужен для проверки базы"; exit 1; }
  if [ "$PILOT" = "1" ]; then
    # пилот: база только assistant_pilot и локальная, id клиента из pilot.env; пароль, строка подключения и id нигде не печатаются
    python3 "$HERE/tools/preflight_env.py" pilot "$PILOT_ENV_FILE" || exit $?
    DEMO_CLIENT_ID="$(python3 "$HERE/tools/preflight_env.py" pilot-client-id "$PILOT_ENV_FILE")" || exit $?
    PILOT_DSN="$(python3 "$HERE/tools/preflight_env.py" pilot-dsn "$PILOT_ENV_FILE")" || exit $?
    PILOT_PASSWORD="$(python3 "$HERE/tools/preflight_env.py" pilot-password "$PILOT_ENV_FILE")" || PILOT_PASSWORD=""
  else
    python3 "$HERE/tools/preflight_env.py" db "$REPO/backend/.env" || exit $?
    DEMO_CLIENT_ID="$(python3 "$HERE/tools/preflight_env.py" demo-id "$DEMO_CLIENT_FILE")" || exit $?
    # необязательное имя для приветствия (DEMO_FIRST_NAME в demo_client.env): проверка до сервера, значение не печатается
    load_demo_first_name "$DEMO_CLIENT_FILE" || exit $?
  fi
fi

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# ================================================================ 0. Проверки до старта
T="$(mktemp -d "${TMPDIR:-/tmp}/run_on_phone.XXXXXX")" || { echo "не удалось создать каталог в TMPDIR"; exit 1; }
chmod 700 "$T"
: > "$T/run.log"; : > "$T/server.log"; : > "$T/proxy.log"; : > "$T/flutter.log"
chmod 600 "$T/run.log" "$T/server.log" "$T/proxy.log" "$T/flutter.log"
cd "$REPO" || exit 1

if [ "$LOADER_PREVIEW" = "1" ]; then
  log "Предпросмотр индикатора загрузки на iPhone ($RUN_MODE-сборка, без сервера, базы и кода активации)"
elif [ "$PILOT" = "1" ]; then
  log "Просмотр приложения на iPhone (пилот: база assistant_pilot, тестовые данные 1С, $RUN_MODE-сборка)"
else
  log "Просмотр приложения на iPhone (демо-клиент, $RUN_MODE-сборка)"
fi
log ""
log "0. Проверки до старта"
if [ "$DELAY_ON" = "1" ]; then
  log "    задержка ответов $RESPONSE_DELAY_MS мс включена (только для просмотра, в боевой код не попадает)"
elif [ "$RESPONSE_DELAY_MS" != "0" ]; then
  log "    RESPONSE_DELAY_MS=$RESPONSE_DELAY_MS в режиме --loader-preview не используется: сервера нет"
fi

command -v flutter >/dev/null 2>&1 || die "не найден flutter в PATH: установите Flutter или добавьте его в PATH"
preflight_pub
if [ "$LOADER_PREVIEW" != "1" ]; then
command -v go >/dev/null 2>&1 || die "не найден go в PATH: он нужен, чтобы собрать сервер"
command -v pbcopy >/dev/null 2>&1 || die "не найден pbcopy (скрипт только для macOS): код активации некуда положить"
[ -f "$REPO/backend/.env" ] || die "нет backend/.env: скопируйте backend/.env.example и заполните (подробности в CLAUDE.md)"
if [ "$PILOT" = "1" ]; then log "    база локальная (assistant_pilot), клиент пилота задан в pilot.env (id не показывается)"
else log "    база локальная, демо-клиент: $DEMO_CLIENT_ID (id из demo_client.env)"; fi


if ! docker info >/dev/null 2>&1; then
  die "Docker Desktop не запущен: откройте приложение Docker Desktop, подождите, пока оно запустится, и запустите скрипт снова"
fi
if ! docker compose --env-file backend/.env ps --services --status running 2>/dev/null | grep -qx db; then
  die "контейнер базы не запущен: выполните docker compose --env-file backend/.env up -d db (данные в томе сохранятся) и запустите скрипт снова"
fi
log "    Docker Desktop запущен, контейнер базы работает"

if port_listening "$PORT"; then
  die "порт $PORT занят (lsof -nP -iTCP:$PORT -sTCP:LISTEN): остановите то, что его слушает, например сервер из другого терминала"
fi
if [ "$DELAY_ON" = "1" ]; then
  port_listening "$SERVER_PORT" && die "порт $SERVER_PORT занят (lsof -nP -iTCP:$SERVER_PORT -sTCP:LISTEN): при включённой задержке на нём слушает настоящий сервер, остановите то, что его занимает"
  [ -f "$HERE/tools/delay_proxy.py" ] || die "нет $HERE/tools/delay_proxy.py: прокси задержки не найден"
  command -v python3 >/dev/null 2>&1 || die "не найден python3 в PATH: он нужен для прокси задержки ответов"
fi
fi

devices_json="$(flutter devices --machine 2>/dev/null)"
phones="$(printf '%s' "$devices_json" | phones_from_json)"
[ -n "$phones" ] || die "iPhone не виден во flutter devices: подключите телефон кабелем, разблокируйте его, нажмите «Доверять этому компьютеру», проверьте flutter devices и запустите скрипт снова"
phone_count="$(printf '%s\n' "$phones" | grep -c .)"
if [ -z "$PHONE_ID" ]; then
  if [ "$phone_count" -gt 1 ]; then
    log "    найдено несколько телефонов:"
    printf '%s\n' "$phones" | while IFS="$(printf '\t')" read -r pid pname; do log "      $pname ($pid)"; done
    die "укажите нужный: PHONE_ID=<id> bash app/integration_test/run_on_phone.sh"
  fi
  PHONE_ID="$(printf '%s\n' "$phones" | head -n 1 | cut -f1)"
fi
printf '%s\n' "$phones" | cut -f1 | grep -qxF "$PHONE_ID" || die "телефон $PHONE_ID не найден среди подключённых iPhone"
PHONE_NAME="$(printf '%s\n' "$phones" | awk -F'\t' -v id="$PHONE_ID" '$1 == id {print $2; exit}')"
if is_wireless_line "$(flutter devices 2>/dev/null | grep -F "$PHONE_ID" | head -n 1)"; then
  if [ "$PILOT" = "1" ]; then
    log "    iPhone: $PHONE_NAME (по Wi-Fi, wireless: в режиме --pilot допустимо; Мак и телефон должны быть в одной сети)"
  else
    die "телефон найден по Wi-Fi (wireless): подключите его кабелем, чтобы установка и отладка шли по USB, и запустите скрипт снова"
  fi
else
  log "    iPhone: $PHONE_NAME (по кабелю)"
fi

PBX="$REPO/app/ios/Runner.xcodeproj/project.pbxproj"
BUNDLE_ID="$(grep -E 'PRODUCT_BUNDLE_IDENTIFIER = ' "$PBX" | grep -v 'RunnerTests' | head -n 1 | sed -E 's/.*= ([^;]+);.*/\1/')"
TEAM_ID="$(grep -E 'DEVELOPMENT_TEAM = ' "$PBX" | head -n 1 | sed -E 's/.*= ([^;]+);.*/\1/')"
log "    проект iOS: Bundle ID $BUNDLE_ID, Team $TEAM_ID (из app/ios/Runner.xcodeproj; подпись и Apple ID настраиваются в Xcode)"
if [ "$RUN_MODE" = "profile" ]; then
  # HTTP по локальной сети в profile работает, только если Profile берёт тот же плист с исключением, что и Debug; иначе iOS режет http
  # и сервер не ответит.
  profile_ats_ok \
    || die "в project.pbxproj конфигурация Profile берёт '$PROFILE_PLIST', а Debug '$DEBUG_PLIST': для просмотра в profile по http нужен один и тот же плист с исключением App Transport Security (Runner/Info-Debug.plist); см. app/README.md"
  log "    profile: конфигурация Profile берёт $PROFILE_PLIST (с исключением App Transport Security для локальной сети, как Debug)"
fi
if ! security find-identity -v -p codesigning 2>/dev/null | grep -q 'Apple Development'; then
  log "    ВНИМАНИЕ: в связке ключей нет сертификата Apple Development: откройте app/ios/Runner.xcworkspace в Xcode → Runner → Signing & Capabilities, выберите свой Team (войдите в Apple ID в Xcode → Settings → Accounts); без этого сборка на телефон не пройдёт"
fi

if [ "$LOADER_PREVIEW" = "1" ]; then
  # предпросмотр индикатора: адрес сервера не нужен (сервера нет), локальную сеть не проверяем
  if [ "$CHECK_ONLY" = "1" ]; then
    log ""
    log "Режим --check: проверки пройдены, ничего не запускалось."
    exit 0
  fi
  log ""
  log "1. Предпросмотр индикатора на $PHONE_NAME ($RUN_MODE; первая сборка занимает несколько минут)"
  log "    на телефоне: Настройки → Основные → VPN и управление устройством → «Доверять разработчику» (при первой установке)."
  log "    экран: крупный индикатор, три размера из приложения (20, 32, 36 pt), статичный ₽ («Уменьшить движение»), пять кнопок (₽, диаграмма, AI, календарь, щит) замораживают знак, «Снова» запускает цикл."
  log "    остановить: q в этом окне или Ctrl+C."
  log ""
  ( cd "$REPO/app" && flutter run -d "$PHONE_ID" "--$RUN_MODE" -t tool/loader_preview.dart --no-pub ) 2>&1 | tee -a "$T/flutter.log"
  frc=${PIPESTATUS[0]}
  log ""
  log "flutter run завершён (код $frc)"
  exit "$frc"
fi

if [ -z "$LAN_IP" ]; then LAN_IP="$(detect_lan_ip)"; fi
[ -n "$LAN_IP" ] || die "не удалось определить адрес Мака в локальной сети: подключите Мак к Wi-Fi или кабелю, либо задайте LAN_IP=<адрес> вручную"
private_ip "$LAN_IP" || die "адрес Мака $LAN_IP не из частной сети (10.x, 172.16–31.x, 192.168.x): приложение в debug- и profile-сборке не пошлёт HTTP на такой адрес; подключитесь к домашней или рабочей сети"
APP_URL="http://$LAN_IP:$PORT"
log "    адрес Мака в локальной сети: $LAN_IP, адрес сервера для приложения: $APP_URL"
log "    телефон должен быть в той же сети Wi-Fi, что и Мак"

if [ "$CHECK_ONLY" = "1" ]; then
  log ""
  log "Режим --check: проверки пройдены, ничего не запускалось."
  exit 0
fi

# ================================================================ 1. Сборка сервера и команд
log ""
log "1. Сборка сервера и команд (в $T)"
( cd "$REPO/backend" && go build -o "$T/server" . && go build -o "$T/issuecode" ./cmd/issuecode && go build -o "$T/seeddemo" ./cmd/seeddemo && go build -o "$T/subscription" ./cmd/subscription && go build -o "$T/tokens" ./cmd/tokens ) >> "$T/run.log" 2>&1 \
  || die "сборка не удалась (go build, подробности в $T/run.log)"
log "    собрано"

tokens_out="$(backend_cmd "$T/tokens" list --client "$DEMO_CLIENT_ID" 2>"$T/tokens.err")" || {
  log "    tokens list завершился с ошибкой; его сообщение (коды и токены скрыты):"; show_masked "$T/tokens.err"; die "не удалось получить список токенов демо-клиента"
}
active_now="$(printf '%s\n' "$tokens_out" | active_demo_tokens)"
if [ "$active_now" -gt "$MAX_ACTIVE_TOKENS" ]; then
  die "у демо-клиента $active_now активных токенов (лимит сервера 10): отзовите лишние (cd backend && go run ./cmd/tokens list, затем tokens revoke) и запустите скрипт снова"
fi

# ================================================================ 2. Демо-данные
log ""
if [ "$PILOT" = "1" ]; then
  log "2. Данные пилота"
  log "    загружены загрузчиком (backend/cmd/import1c): скрипт их не трогает, seeddemo не запускается"
else
log "2. Демо-клиент (seeddemo без --reset)"
if ( cd "$REPO/backend" && "$T/seeddemo" ) > "$T/seed.out" 2>&1; then
  log "    демо-данные записаны (их не было)"
elif grep -q 'уже есть данные' "$T/seed.out"; then
  log "    демо-данные уже есть, ничего не изменено"
else
  log "    seeddemo завершился с ошибкой; его сообщение (коды и токены скрыты):"; show_masked "$T/seed.out"
  die "seeddemo не отработал: причина выше (вручную: cd backend && go run ./cmd/seeddemo)"
fi
fi

# ================================================================ 3. Сервер в локальной сети
log ""
if [ "$DELAY_ON" = "1" ]; then
  log "3. Сервер на 127.0.0.1:$SERVER_PORT и прокси задержки на 0.0.0.0:$PORT (только на время работы скрипта)"
else
  log "3. Сервер на 0.0.0.0:$PORT (только на время работы скрипта)"
fi
(
  # пилот: база через окружение подпроцесса (не через аргументы), строка подключения нигде не печатается
  if [ "$PILOT" = "1" ]; then export DATABASE_URL="$PILOT_DSN"; fi
  cd "$REPO/backend" && exec env LISTEN_HOST="$SERVER_HOST" PORT="$SERVER_PORT" LLM_API_KEY= LLM_PROJECT= \
    PAYMENT_SBP_PHONE="+7 900 000-00-00" PAYMENT_AMOUNT_RUB=15000 PAYMENT_SUPPORT_CONTACT="@support_example" \
    "$T/server" >> "$T/server.log" 2>&1
) &
SERVER_PID=$!
ok=0
for _ in $(seq 1 30); do
  if server_up; then ok=1; break; fi
  sleep 1
done
[ "$ok" = "1" ] || die "сервер не поднялся за 30 с (журнал: $T/server.log)"
grep -qF 'LLM: режим «только шаблоны»' "$T/server.log" || die "LLM не выключен, остановка"
if [ "$DELAY_ON" = "1" ]; then
  log "    задержка ответов $RESPONSE_DELAY_MS мс включена (только для просмотра, в боевой код не попадает)"
  python3 "$HERE/tools/delay_proxy.py" --listen-host 0.0.0.0 --listen-port "$PORT" --upstream-port "$SERVER_PORT" --delay-ms "$RESPONSE_DELAY_MS" >> "$T/proxy.log" 2>&1 &
  PROXY_PID=$!
  ok=0
  for _ in $(seq 1 30); do
    if [ "$(curl -s -m "$PROBE_TIMEOUT" -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health")" = "200" ]; then ok=1; break; fi
    pid_alive "$PROXY_PID" || break
    sleep 1
  done
  [ "$ok" = "1" ] || die "прокси задержки не поднялся (журнал без содержимого запросов: $T/proxy.log)"
fi
[ "$(curl -s -m "$PROBE_TIMEOUT" -o /dev/null -w '%{http_code}' "$APP_URL/health")" = "200" ] \
  || die "сервер не отвечает по адресу $APP_URL: проверьте, что Мак в этой сети; если macOS спросила про входящие соединения для server, разрешите их"
log "    сервер отвечает по $APP_URL (доступен из локальной сети; macOS может спросить про входящие соединения: разрешите)"

# ================================================================ 4. Подписка демо-клиента и код активации
log ""
log "4. Подписка демо-клиента и код активации"
# Код приходит только через дескриптор 3 в переменную shell (issue_demo_code), оттуда в pbcopy; на экран, в журналы, файлы и аргументы
# процессов он не попадает. В буфер он кладётся не здесь, а на шаге 5 прямо перед `flutter run` (после него идёт только долгая сборка
# самого flutter run): так код не лежит в буфере всё время подготовки и меньше риск, что его затрёт что-то другое.
issue_demo_code || die "не удалось выдать код активации (issuecode): причина выше"
if [ "$PILOT" = "1" ]; then
  log "    подписку пилота скрипт не меняет (её выставил загрузчик); если приложение покажет «Оплата истекла», срок смотрит владелец командой subscription show"
else
PAID_UNTIL="$(TZ=Europe/Moscow date -v+30d +%Y-%m-%d)"
if backend_cmd "$T/subscription" set --client "$CLIENT_ID" --until "$PAID_UNTIL" > "$T/subscription.out" 2>&1; then
  log "    подписка демо-клиента: оплачено до $PAID_UNTIL"
else
  ISSUED_CODE=""
  log "    subscription set завершился с ошибкой; его сообщение (коды и токены скрыты):"; show_masked "$T/subscription.out"
  die "не удалось выставить подписку демо-клиента (subscription set)"
fi
fi

# ================================================================ 5. Приложение на телефон
log ""
log "5. Сборка и запуск на $PHONE_NAME ($RUN_MODE; первая сборка занимает несколько минут)"
log "    на телефоне: Настройки → Основные → VPN и управление устройством → «Доверять разработчику» (при первой установке);"
log "    при первом запросе «Найти устройства в локальной сети» нажмите «Разрешить»; затем вставьте код."
log "    остановить: q в этом окне или Ctrl+C (сервер остановится сам)."
log ""
# Необязательная диагностика заставки на телефоне: DEMO_COVER_LOG=1 передаёт приложению --dart-define=COVER_LOG=true (журнал [COVER]:
# смены состояния сессии, публикации «чувствительный экран», события сцены и нативной заставки, только типы и время, без имён и
# кодов). Без переменной флага нет и журнала нет. flutter.log, как и раньше, в конце проходит secretscan.
COVER_LOG_ARGS=()
if [ "${DEMO_COVER_LOG:-0}" = "1" ]; then
  COVER_LOG_ARGS=("--dart-define=COVER_LOG=true")
  log "    DEMO_COVER_LOG=1: журнал [COVER] включён"
fi
if [ "$PILOT" = "1" ]; then
  log "    пилот: код одноразовый и выдан клиенту пилота; на телефоне после ввода кода придумайте свой код входа (5 цифр); вход открывает тестовые данные пилота"
fi
# Буфер обмена: ПРЯМО перед flutter run, между этими строками и запуском нет ни одного долгого шага (только вывод строк).
printf '%s' "$ISSUED_CODE" | pbcopy
CODE_ISSUED=1
ISSUED_CODE=""
log "    код в буфере, вставь на телефоне (Universal Clipboard: оба устройства в одном Apple ID, Wi-Fi и Bluetooth включены) или введи сам"
log "    код нигде не показан; если буфер перезаписан, остановите скрипт и запустите снова: выдастся новый код (старый действует 24 часа)"
log ""
( cd "$REPO/app" && flutter run -d "$PHONE_ID" "--$RUN_MODE" "--dart-define=API_BASE_URL=$APP_URL" ${COVER_LOG_ARGS[@]+"${COVER_LOG_ARGS[@]}"} --no-pub ) 2>&1 | tee -a "$T/flutter.log"
frc=${PIPESTATUS[0]}
log ""
log "flutter run завершён (код $frc)"
exit "$frc"
