#!/usr/bin/env bash
# Единый запускатель автоматических проверок приложения на iOS-симуляторе iPhone 16 Pro против настоящего бэкенда.
# Показывается и запускается по отдельному слову: пишет в рабочую dev-базу `assistant` (выдаёт коды и токены демо-клиента)
# и запускает локальный сервер на 127.0.0.1:8080. Том базы не трогает, docker down и prune не вызывает (из docker
# только `docker compose --env-file backend/.env ps`).
#
# Слои (номер или имя):
#   (в эталоне перед слоями: «Оплата истекла» по подписке и графики остатка и доходов/расходов против независимого расчёта по генератору)
#   1 e2e     сквозной: вход, «Обзор», «Также отмечено», оболочка, «Сроки» и «Графики» против эталона с API (остаток и доходы,
#             расходы, прибыль — против независимого расчёта по генератору), «Ещё», pull-to-refresh, выход
#             через «Ещё», повторный код, чат «ИИ» (чип и вопрос набором, ответы против независимого расчёта по генератору, пустой чат
#             после выхода и повторного входа); «Долги» (обе стороны, карточка и параметры запросов); прогон A (обычный шрифт,
#             масштабы 1.0 и 2.0) и прогон B (настоящий максимум шрифта симулятора)
#   2 errors  ошибки против живого бэкенда: неверный и короткий ввод, сервер остановлен (при вводе кода и при обновлении),
#             «Сессия закончилась» после отзыва токена, повторный вход, лимиты 429 (карточка и активация), чат «ИИ»: обрыв связи
#             посреди чата, 401, 403 «Оплата истекла» и 429 (60 вопросов в час, хост выбирает квоту командой exhaust_chat_quota);
#             403 при обновлении карточки контрагента, восстановление доступа
#   3 native  нативный слой: фон и возврат (simctl), «5 минут» через сдвиг часов приложения, блокировка, Face ID совпал и
#             не совпал (notifyutil), перезапуск с Face ID, «Нет связи» при запуске, чат «ИИ» пуст после блокировки (5 минут в фоне)
#   4 golden  сравнение снимков экрана кода на трёх масштабах, экранов первого входа без данных (создание и повтор кода, «Включить Face ID?»;
#             приветствие и экраны с данными в эталоны не входят) и двух экранов чата «ИИ» (пустой и ответ на «Сколько на счетах?»,
#             первый прогон на обычном шрифте) с эталонами в
#             integration_test/goldens; использует снимки слоя 1 (запускается как его зависимость). Кадры 04g_debts_* для просмотра.
#   5 a11y    доступность: области нажатия, подписи, контраст, заголовок блока, панель вкладок («выбрано», пять вкладок), чат «ИИ» (порядок
#             чтения «Вы спросили» и «Ответ», цели чипов и кнопки отправки не меньше 44 pt, крупный шрифт), «Графики» (карточки:
#             одна подпись, график вне семантики, контраст линий и столбцов расчётом), «Сроки», «Ещё» и «Долги» (средствами Flutter, не XCUITest);
#             два прохода: в светлой теме симулятора и затем в тёмной (`xcrun simctl ui <id> appearance dark`; снимки тёмного прохода
#             с суффиксом _dark); результат слоя общий (прошёл, только если прошли оба прохода); тема симулятора в конце и при
#             прерывании возвращается светлой (trap), файлов симулятора скрипт не трогает
#
# Использование:
#   bash run_all.sh                      все слои
#   bash run_all.sh --layers 1,2         только слои 1 и 2
#   bash run_all.sh --only native        только нативный слой (имя или номер)
#   bash run_all.sh --only 1,2,3         то же, что --layers: список слоёв через запятую (номера или имена)
#   bash run_all.sh --overnight          ночной прогон: сам под caffeinate -i, весь вывод и в терминал, и в /tmp/layers_overnight_<время>.log
#                                        (права 600), в конце итоговая таблица по слоям в том же файле и уборка (сервер уже остановлен
#                                        очисткой; здесь ещё останавливается ТОЛЬКО симулятор слоёв и проверяется порт 8080); код выхода
#                                        прогона сохраняется. Сочетается с --layers/--only и остальными флагами: `--overnight --only 1,2,3`
#   bash run_all.sh --update-goldens     принять снимки слоя 4 как эталоны, но только если слой 1 прошёл целиком (иначе эталоны не
#                                        меняются, слой 4 = УПАЛ); без --layers идут все слои, для одного приёма достаточно
#                                        `--layers 1,4 --update-goldens`
#   bash run_all.sh --layer-timeout 25   предел на один прогон теста, минуты (по умолчанию 30)
#   bash run_all.sh --check              только проверки перед прогоном (симулятор слоёв не симулятор владельца, место, загрузка машины, порт,
#                                        чужой flutter на симуляторе слоёв, база, git) и выход: ничего не запускает и не меняет
#   bash run_all.sh --fresh-sim          перед прогоном остановить, СТЕРЕТЬ (erase) и заново запустить симулятор и снова включить Face ID;
#                                        по умолчанию выключено, нужно при застрявших системных окнах (стирает данные симулятора, не базы)
#
# Итог: «слой — прошёл / УПАЛ / пропущен» с причиной. Упавший слой не останавливает остальные.
# Секреты: коды лежат в файлах 600 во временном каталоге 700 и передаются тесту только путём; тесту нужны лишь пути
# (--dart-define с путём, не с кодом). Команды хосту тест отправляет файловым каналом, агент выполняет только команды из
# белого списка (stop_server, start_server, restart_server, server_state, server_log_count ИМЯ, server_log_last ИМЯ, grant_faceid, revoke_app_tokens, expire_demo_subscription, restore_demo_subscription, exhaust_insight_quota, exhaust_chat_quota, issue_code ИМЯ,
# faceid_match, faceid_nomatch, background_for СЕК СДВИГ, screenshot ИМЯ). Вывод тестов печатается только после проверки
# на отсутствие кода и токена. В конце отзываются ТОЛЬКО созданные этим запуском токены и коды (по снимку).
# Снимки: ~/Desktop/app_screens (одна папка, имена по алфавиту совпадают с порядком просмотра).
# Совместимо с bash 3.2 (системный bash macOS).

set -u
set +x

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
# Отдельный симулятор слоёв (iPhone 16 Pro, iOS 18.1), создан командой
#   xcrun simctl create "Niysa layers (iPhone 16 Pro)" com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro com.apple.CoreSimulator.SimRuntime.iOS-18-1
# Слои идут только на нём: симулятор владельца (там его ручной flutter run) скрипт не выбирает, не перезагружает и не трогает, запасного выбора
# «первый iPhone 16 Pro из списка» нет. На другой машине создать свой симулятор той же командой и заменить id здесь.
SIM_PINNED="DEC3E31F-164B-430A-A2A4-4BED22DD6837"
SIM_OWNER="2C82C3AB-F85E-40FC-9694-9DBE26410D6D"
MIN_FREE_GB=10           # свободное место на томе домашнего каталога до прогона
# Идентификатор приложения берётся из проекта (цель Runner, не RunnerTests), а не дублируется строкой.
BUNDLE_ID="$(grep -E 'PRODUCT_BUNDLE_IDENTIFIER = ' "$REPO/app/ios/Runner.xcodeproj/project.pbxproj" | grep -v 'RunnerTests' | head -n 1 | sed -E 's/.*= ([^;]+);.*/\1/')"
case "$BUNDLE_ID" in ''|*[!A-Za-z0-9.-]*) echo "не удалось прочитать идентификатор приложения из app/ios/Runner.xcodeproj/project.pbxproj"; exit 1 ;; esac
ROLE_LABEL="директор"
FIRST_NAME="Алексей"                     # имя в коде активации демо-клиента (вымышленное): его ждёт сквозной тест приветствия
# id демо-клиента берётся ТОЛЬКО из этого файла (шаблон: demo_client.env.example); клиент по имени или «первый попавшийся» не выбирается
DEMO_CLIENT_FILE="${DEMO_CLIENT_FILE:-$HERE/demo_client.env}"   # переменную окружения задают только тесты скриптов
BASE="http://127.0.0.1:8080"
SCREENS_DIR="$HOME/Desktop/app_screens"
MAX_FONT="accessibility-extra-extra-extra-large"   # наибольший размер Dynamic Type на iOS (AX5)
LAYER1_EXPECTED=5        # слой 1: запросов карточки и баланса за оба прогона: три входа (прогон A: шаг 2 и шаг 7 на масштабе 2.0, прогон B: шаг 2) + два pull-to-refresh (шаг 4 в обоих); пересчитано по тексту app_flow_test.dart в 8Г (было 4 до шага 7), прогоном не проверено
LAYER1_CHAT=5            # слой 1: вопросов к чату «ИИ» за оба прогона: прогон A: заход при 1.0 (чип и вопрос набором) + заход при 2.0 (вопрос набором), прогон B: чип и вопрос набором; пересчитано по тексту app_flow_test.dart, прогоном не проверено
LAYER1_DEADLINES=2       # слой 1: запросов «Сроков» за оба прогона: по одному на вход (вкладка грузится при первом открытии; возврат на вкладку не грузит заново)
# Слой 1, «Графики» (/v1/charts/series, считается по метрикам: в журнале сервера путь с параметром `?metric=…`). Вкладка грузится при
# первом открытии на вход: по одному запросу на каждую из пяти метрик; возврат на вкладку и переходы между вкладками не грузят заново.
# В первом проходе по вкладке на вход переключается период: «12 мес» и обратно «6 мес» (LAYER1_CHART_SWITCHES переключений), каждое
# переключение даёт по одному запросу остатка (balance) и потока (cashflow), то есть два запроса на переключение.
LAYER1_LOGINS=2                                   # входов за слой: прогон A и прогон B
LAYER1_CHART_SWITCHES=2                           # переключений периода на один вход
LAYER1_CHARTS_PERIODIC=$((LAYER1_LOGINS * (1 + LAYER1_CHART_SWITCHES)))   # balance и cashflow: открытие + переключения, на каждую метрику
LAYER1_CHARTS_STATIC=$((LAYER1_LOGINS))           # receivables_aging, payments_30d: только открытие вкладки
# С 2026-11-14 «Обзор» нажимаемый и открывает подробности (`/home/…`) из тех же Cubit, что и «Графики», а Cubit создаются лениво. На входе
# тест сначала проходит «Обзор → деталь → назад»: так раньше вкладки «Графики» создаются и загружаются остаток (карточка «Остаток денег»)
# и метрика детали по правилу карточки «Главное сегодня» (по одному запросу). Вкладка «Графики» потом грузит только то, что ещё не
# загружено, поэтому итог на вход по каждой метрике НЕ меняется: балансов и потоков по 1 + переключения, остальных по 1, расходов
# 1 + «прошлый месяц». Меняется только распределение по этапам, его сверяет сам тест (app_flow_test.dart: `walkOverviewOpen` и счёт на
# открытии вкладки), а скрипт сверяет итоги за оба прогона, поэтому константы ниже прежние. `/charts/profit` и `/home/…` новых запросов
# не дают (экран «Прибыль» читает ряд `cashflow`).
# Детали «Графиков» берут данные из тех же Cubit: открытие детали запросов не даёт. Единственный новый запрос на вход: «прошлый месяц» в
# детали «Расходы по статьям» (period=last_month, одна загрузка на вход, повторные выборы месяца её не повторяют); в журнале он идёт той же
# метрикой expenses_by_category (путь с параметрами), поэтому у неё открытие вкладки плюс этот запрос.
LAYER1_CHART_DETAIL_REQUESTS=1                    # запросов за обход деталей на вход (первый обход; повторные обходы на других масштабах — 0)
LAYER1_CHARTS_EXPENSES=$((LAYER1_LOGINS * (1 + LAYER1_CHART_DETAIL_REQUESTS)))   # expenses_by_category: открытие вкладки + прошлый месяц детали
# Смена набора магазинов (плашка на «Обзоре», «Магазинах») перезагружает «Графики» и при закрытой вкладке (`_reloadForStore`): «Деньги по
# месяцам» (cashflow) один запрос, расходы (expenses_by_category) два (этот и прошлый месяц). Смен набора за слой: `walkStorePlate` меняет набор
# дважды и идёт на каждом масштабе (прогон A: два масштаба, прогон B: один), шаги `StoresTaxDriver` (по четыре смены) только на обычном масштабе
# прогона A. Охрана чисел: tools/test_run_all_subscription.py (сверка с app_flow_test.dart, ui_pack_checks.dart, stores_tax_checks.dart).
LAYER1_PLATE_WALKS=3                              # обходов плашки на «Обзоре» за слой: масштабы 1.0 и 2.0 прогона A и прогон B
LAYER1_PLATE_CHANGES=2                            # смен набора на один обход: снять магазин, вернуть «Все магазины»
LAYER1_STORES_TAX_WALKS=1                         # обходов «Магазинов» и «Налогов» за слой: только масштаб 1.0 прогона A
LAYER1_STORES_TAX_CHANGES=4                       # смен набора на такой обход: фильтр на «Магазинах» (2) и «Налоги» с выбором набора (2)
LAYER1_FILTER_CHANGES=$((LAYER1_PLATE_WALKS * LAYER1_PLATE_CHANGES + LAYER1_STORES_TAX_WALKS * LAYER1_STORES_TAX_CHANGES))
LAYER1_CHARTS_CASHFLOW=$((LAYER1_CHARTS_PERIODIC + LAYER1_FILTER_CHANGES))
LAYER1_CHARTS_EXPENSES_FILTERED=$((LAYER1_CHARTS_EXPENSES + 2 * LAYER1_FILTER_CHANGES))
# Бюджет вопросов к чату «ИИ». Лимит сервера: 60 вопросов в час на клиента, отдельная корзина `/v1/assistant/chat`, чипы и отклонённые
# запросы считаются, счёт в памяти процесса и сбрасывается его перезапуском. Демо-клиент у всех слоёв один, поэтому вопросы всех слоёв
# складываются, как если бы сервер не перезапускался: эта сумма не должна превышать CHAT_BUDGET_MAX (запас до лимита). На деле
# сервер перезапускается перед каждым сценарием слоёв 2 и 3 и перед каждым проходом слоя 5, а новый запуск скрипта поднимает
# новый сервер, поэтому повторный запуск слоя счёт не копит; на одном экземпляре за запуск живёт только слой 1 (и слой 4, он ничего не
# спрашивает). Значения пересчитаны по текстам слоёв, прогоном не проверены; охрана: tools/test_run_all_chat_budget.py.
CHAT_BUDGET_LIMIT=60     # лимит сервера (chatRateLimitMax в backend/internal/router)
CHAT_BUDGET_MAX=40       # потолок суммы вопросов всех слоёв за запуск
CHAT_Q_L1=$LAYER1_CHAT   # слой 1: чип и вопрос набором (при 1.0), вопрос набором (при 2.0), чип и вопрос набором (максимум)
CHAT_Q_L2=7              # слой 2: E13 три (ответ, обрыв, повтор), E14 один (401), E15 один (403), E16 два (429 и после сброса)
CHAT_Q_L3=1              # слой 3: N7 один вопрос перед блокировкой на 5 минут
CHAT_Q_L5=4              # слой 5: по одному вопросу на масштабах 1.0 и 2.0 в каждом из двух проходов (светлая и тёмная тема)
CHAT_HOST_EXHAUST=61     # слой 2, E16: хост нарочно выбирает квоту (exhaust_chat_quota, до 61 запроса) на экземпляре сервера, который сам перезапущен перед сценарием
ACTIVE_BEFORE_MAX=5      # больше активных токенов у демо-клиента до запуска: не начинаем (лимит сервера 10)

LAYERS="1,2,3,4,5"
OVERNIGHT=0
RUN_STARTED="$(date +%s)"
# аргументы без --overnight: их получит дочерний запуск под caffeinate
PASS_ARGS=()
for a in "$@"; do [ "$a" = "--overnight" ] || PASS_ARGS[${#PASS_ARGS[@]}]="$a"; done
UPDATE_GOLDENS=0
FRESH_SIM=0
CHECK_ONLY=0
LAYER_TIMEOUT_MIN=30   # слой 2 с 8В длиннее (пять сценариев, две паузы по 30 с), с этапа 6 ещё четыре сценария чата (у каждого перезапуск сервера, приложения и вход); предел включает сборку; данных о длительности зелёного прогона нет, запас взят с запасом

usage() { sed -n '2,46p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --layers) LAYERS="${2:-}"; shift 2 ;;
    --only) LAYERS="${2:-}"; shift 2 ;;
    --update-goldens) UPDATE_GOLDENS=1; shift ;;
    --fresh-sim) FRESH_SIM=1; shift ;;
    --check) CHECK_ONLY=1; shift ;;
    --overnight) OVERNIGHT=1; shift ;;
    --layer-timeout) LAYER_TIMEOUT_MIN="${2:-30}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "неизвестный аргумент: $1 (см. --help)"; exit 2 ;;
  esac
done

# итоговая таблица по слоям (только в дочернем запуске ночного прогона; печатается из «Итога по слоям»)
overnight_table() {
  local n name st rs short
  echo
  echo "=== Таблица итогов (ночной прогон, всего $(( ( $(date +%s) - RUN_STARTED ) / 60 )) мин)"
  echo "| слой | что проверяет | результат | причина |"
  echo "|---|---|---|---|"
  for n in 1 2 3 4 5; do
    case "$n" in 1) name="сквозной" ;; 2) name="ошибки" ;; 3) name="нативный" ;; 4) name="эталоны" ;; 5) name="доступность" ;; esac
    eval "st=\$ST$n; rs=\$RS$n"
    short="$(printf '%s' "$rs" | tr '|\n' '//' | cut -c1-160)"
    echo "| $n | $name | $st | ${short:--} |"
  done
}

# имена слоёв → номера
LAYERS="$(printf '%s' "$LAYERS" | sed -e 's/e2e/1/g' -e 's/errors/2/g' -e 's/native/3/g' -e 's/golden/4/g' -e 's/a11y/5/g')"
WANT1=0; WANT2=0; WANT3=0; WANT4=0; WANT5=0
for n in $(printf '%s' "$LAYERS" | tr ',' ' '); do
  case "$n" in
    1) WANT1=1 ;; 2) WANT2=1 ;; 3) WANT3=1 ;; 4) WANT4=1 ;; 5) WANT5=1 ;;
    *) echo "неизвестный слой: $n (допустимо 1-5 или e2e, errors, native, golden, a11y)"; exit 2 ;;
  esac
done
[ "$UPDATE_GOLDENS" = "1" ] && WANT4=1
RUN1=0; { [ "$WANT1" = "1" ] || [ "$WANT4" = "1" ]; } && RUN1=1
if [ "$WANT1$WANT2$WANT3$WANT4$WANT5" = "00000" ]; then echo "не выбран ни один слой"; exit 2; fi
# Предпроверка пакетов без интернета (до временного каталога, сервера, базы и симулятора). Сам `flutter drive` запускается с --no-pub:
# без него каждый запуск делает pub get и ходит на pub.dev (проверка advisories), а без сети падает с «Failed host lookup: pub.dev»
# (код 69), и тест не стартует. Здесь pub get выполняется один раз и только из локального кеша (--offline); если пакетов в кеше не
# хватает (pubspec.yaml или pubspec.lock изменились, кеш пуст), прогон останавливается с понятным объяснением и кодом 78, а не 69.
PUB_EXIT=78
preflight_pub() {
  local out rc
  if ! command -v flutter >/dev/null 2>&1; then
    echo "не найден flutter в PATH: установите Flutter или добавьте его в PATH"
    exit "$PUB_EXIT"
  fi
  out="$( cd "$REPO/app" && flutter pub get --offline 2>&1 )"; rc=$?
  if [ "$rc" != "0" ]; then
    echo "не удалось подготовить пакеты Flutter без интернета (flutter pub get --offline, код $rc): в локальном кеше пакетов чего-то не хватает, либо pubspec.yaml или pubspec.lock изменились после последнего pub get."
    echo "Что сделать: подключите интернет, один раз выполните  cd app && flutter pub get  и запустите прогон снова (после этого интернет не нужен)."
    printf '%s\n' "$out" | tail -n 6 | sed 's/^/    /'
    exit "$PUB_EXIT"
  fi
  echo "пакеты Flutter на месте (flutter pub get --offline), интернет для прогона не нужен"
}
# Проверки САМЫМИ первыми (ни flutter, ни временных файлов, ни сборки, ни сервера, ни Docker): база локальная и id демо-клиента задан явно.
# Пароль из DATABASE_URL нигде не печатается. Подробности и коды возврата 3, 4, 5: tools/preflight_env.py.
command -v python3 >/dev/null 2>&1 || { echo "    ОСТАНОВКА: не найден python3 в PATH: он нужен для проверки базы"; exit 1; }
python3 "$HERE/tools/preflight_env.py" db "$REPO/backend/.env" || exit $?
DEMO_CLIENT_ID="$(python3 "$HERE/tools/preflight_env.py" demo-id "$DEMO_CLIENT_FILE")" || exit $?
# Необязательный второй выдуманный демо-клиент на УСН «доходы» (seeddemo --income-client): строка DEMO_INCOME_CLIENT_ID в том же файле. Нет
# строки: его шаг слоя 1 пропускается и это видно в итоге слоя. Он обязан отличаться от первого: токены и коды считаются по клиентам отдельно.
INCOME_CLIENT_ID="$(python3 "$HERE/tools/preflight_env.py" income-id "$DEMO_CLIENT_FILE")" || exit $?
if [ -n "$INCOME_CLIENT_ID" ] && [ "$INCOME_CLIENT_ID" = "$DEMO_CLIENT_ID" ]; then
  echo "    ОСТАНОВКА: DEMO_INCOME_CLIENT_ID совпадает с DEMO_CLIENT_ID: второй демо-клиент должен быть другим"; exit 5
fi
# Необязательный третий выдуманный демо-клиент с продажами баз магазинов (seeddemo --sales-client): строка DEMO_SALES_CLIENT_ID. Нет строки: его
# шаг слоя 1 («Магазины», карточка магазина, «Контроль» и «Качество данных» в режиме продаж) пропускается и это видно в итоге слоя.
SALES_CLIENT_ID="$(python3 "$HERE/tools/preflight_env.py" sales-id "$DEMO_CLIENT_FILE")" || exit $?
if [ -n "$SALES_CLIENT_ID" ] && { [ "$SALES_CLIENT_ID" = "$DEMO_CLIENT_ID" ] || [ "$SALES_CLIENT_ID" = "$INCOME_CLIENT_ID" ]; }; then
  echo "    ОСТАНОВКА: DEMO_SALES_CLIENT_ID совпадает с id другого демо-клиента: третий демо-клиент должен быть отдельным"; exit 5
fi

# ================================================================ Ночной прогон (--overnight)
# Стоит ПОСЛЕ проверки базы и id клиента (родитель тоже ничего не делает до них, а ошибка в аргументах или в базе видна сразу, до ухода на ночь).
# Родитель запускает этот же скрипт (без --overnight) под caffeinate -i, пишет вывод в журнал и в терминал, после конца убирает за ним
# и возвращает его код выхода. Дочерний запуск узнаёт себя по RUN_ALL_OVERNIGHT_CHILD и в конце печатает итоговую таблицу.
# Журнал создаётся с правами 600; в него идёт только то, что скрипт и так печатает (вывод тестов проходит проверку на коды и токены).
overnight_tidy() {
  echo
  echo "=== Уборка после ночного прогона"
  # сервер прогона остановлен очисткой дочернего запуска; здесь только проверка: чужой процесс (например, сервер владельца) не трогается
  if command -v lsof >/dev/null 2>&1 && lsof -nP -iTCP:8080 -sTCP:LISTEN >/dev/null 2>&1; then
    echo "    ВНИМАНИЕ: порт 8080 занят (прогон его уже освободил; это другой процесс, он не тронут)"
  else
    echo "    порт 8080 свободен"
  fi
  # симулятор слоёв выключается; симулятор владельца никогда
  if [ "$SIM_PINNED" = "$SIM_OWNER" ]; then
    echo "    симулятор слоёв совпадает с симулятором владельца: ничего не выключаю"
  elif xcrun simctl list devices 2>/dev/null | grep "$SIM_PINNED" | grep -q "Booted"; then
    xcrun simctl shutdown "$SIM_PINNED" >/dev/null 2>&1 && echo "    симулятор слоёв выключен" || echo "    ВНИМАНИЕ: симулятор слоёв не выключился"
  else
    echo "    симулятор слоёв уже выключен"
  fi
  echo "    симулятор владельца не тронут"
}
if [ "$OVERNIGHT" = "1" ] && [ "${RUN_ALL_OVERNIGHT_CHILD:-0}" != "1" ]; then
  command -v caffeinate >/dev/null 2>&1 || { echo "ночной прогон: не найден caffeinate (нужен macOS)"; exit 1; }
  OV_LOG="${RUN_ALL_OVERNIGHT_DIR:-/tmp}/layers_overnight_$(date +%Y%m%d_%H%M%S).log"
  ( umask 077; : > "$OV_LOG" ) || { echo "ночной прогон: не удалось создать журнал $OV_LOG"; exit 1; }
  chmod 600 "$OV_LOG"
  {
    echo "ночной прогон: начат $(date '+%Y-%m-%d %H:%M:%S'), журнал $OV_LOG"
    echo "аргументы: ${PASS_ARGS[*]-(нет)}"
  } | tee -a "$OV_LOG"
  RUN_ALL_OVERNIGHT_CHILD=1 caffeinate -i bash "$HERE/$(basename "$0")" ${PASS_ARGS[@]+"${PASS_ARGS[@]}"} 2>&1 | tee -a "$OV_LOG"
  OV_RC="${PIPESTATUS[0]}"
  overnight_tidy 2>&1 | tee -a "$OV_LOG"
  echo "ночной прогон: закончен $(date '+%Y-%m-%d %H:%M:%S'), код выхода $OV_RC, журнал $OV_LOG" | tee -a "$OV_LOG"
  exit "$OV_RC"
fi


preflight_pub

TIMEOUT_SEC=$((LAYER_TIMEOUT_MIN * 60))
# Сбой запуска приложения (flutter drive не подключился): тест ещё не стартовал, запуск можно повторить, но не больше стольки раз.
# LAUNCH_GUARD_SEC отсчитывается от строки «Xcode build done» (сборка в него не входит, её ограничивает общий лимит слоя);
# если такой строки в выводе нет, ждут LAUNCH_NOBUILD_SEC от начала запуска.
LAUNCH_GUARD_SEC=120
LAUNCH_NOBUILD_SEC=600
MAX_LAUNCH_RETRIES=2
LAUNCH_TOTAL=0; LAUNCH_LAYER=0
LAUNCH_KEEP_DIR="$HOME/Desktop/app_launch_failures"

umask 077
T="$(mktemp -d)" || exit 1
chmod 700 "$T"
CTRL="$T/ctrl"; mkdir -p "$CTRL"; chmod 700 "$CTRL"
SERVER_LOG="$T/server.log"
: > "$SERVER_LOG"; chmod 600 "$SERVER_LOG"
: > "$T/codes.all"; : > "$T/tokens.all"; : > "$T/server.pid"
chmod 600 "$T/codes.all" "$T/tokens.all" "$T/server.pid"
echo 0 > "$CTRL/clock_offset"

SIM_ID=""
AGENT_PID=""
BEFORE_TOKENS=""
BEFORE_CODES=""
BEFORE_TAKEN=0
ORIG_CONTENT_SIZE=""
GOLDEN_COUNT=11  # эталонов: 3 экрана кода + 3 экрана первого входа (10_, 11_, 12_) × 2 прогона слоя 1 + 2 экрана чата (16_chat_empty_a1.0, 17_chat_answer_a1.0); то же число в test_driver/golden_compare.dart (goldenCount)
GOLDEN_MODE_ARG="compare"
GOLDEN_RUN_DIR="$HERE/goldens"
# Принятие эталонов: прогоны пишут снимки во временный каталог, в integration_test/goldens они попадают только после успешного
# слоя 1 (оба прогона зелёные, проверки после них в порядке). Упавший или не запускавшийся слой 1 эталонов не меняет.
if [ "$UPDATE_GOLDENS" = "1" ]; then GOLDEN_MODE_ARG="update"; GOLDEN_RUN_DIR="$T/goldens_stage"; mkdir -p "$GOLDEN_RUN_DIR"; fi

say() { printf '\n=== %s\n' "$*"; LAUNCH_LAYER=0; }

# Результат слоя N: status (прошёл, УПАЛ, пропущен) и причина.
# Итог слоя; у слоёв с прогоном drive дописывается число повторов запуска приложения (слой 4 ничего не запускает).
set_result() {
  local extra=""
  [ "$1" = "4" ] || extra="; повторов запуска: ${LAUNCH_LAYER:-0}"
  printf -v "ST$1" '%s' "$2"; printf -v "RS$1" '%s' "$3$extra"
}
ST1="не выбран"; RS1=""; ST2="не выбран"; RS2=""; ST3="не выбран"; RS3=""; ST4="не выбран"; RS4=""; ST5="не выбран"; RS5=""

# Строки таблиц `tokens list --client` и `tokens codes --client`: у списка одного клиента нет столбца с именем клиента (его печатает
# только список всех клиентов), поэтому фильтр по имени отбрасывал бы ВСЕ строки (так было до 8Г: снимок токенов пуст, отзыв своих
# токенов и ожидание «лимит 10» не работали). Берутся строки, которые начинаются с UUID (шапка, «Работаю на:» и «… нет.» не в счёт);
# клиент выбран самой командой по явному id.
demo_filter() { awk '$1 ~ /^[0-9a-f]+(-[0-9a-f]+)+$/ {print}'; }
# LC_ALL=C обязателен: awk сравнивает строки через strcoll, а в UTF-8-локали раннера (en_US.UTF-8) у кириллицы нет весов сортировки,
# и любые два русских слова «равны» (в CI «отозван» и «истёк» считались «активен»); в C-локали сравнение побайтовое.
ids_active()  { LC_ALL=C awk '$NF == "активен" {print $1}'; }
ids_all()     { awk '{print $1}'; }
active_demo_token_ids() { "$T/tokens" list --client "$DEMO_CLIENT_ID" 2>/dev/null | demo_filter | ids_active; }
unused_demo_code_ids()  { "$T/tokens" codes --client "$DEMO_CLIENT_ID" 2>/dev/null | demo_filter | ids_all; }

take_snapshot() {
  local tl cl
  tl="$("$T/tokens" list --client "$DEMO_CLIENT_ID" 2>/dev/null)" || return 1
  cl="$("$T/tokens" codes --client "$DEMO_CLIENT_ID" 2>/dev/null)" || return 1
  BEFORE_TOKENS="$(printf '%s\n' "$tl" | demo_filter | ids_active | tr '\n' ' ')"
  BEFORE_CODES="$(printf '%s\n' "$cl" | demo_filter | ids_all | tr '\n' ' ')"
  BEFORE_TAKEN=1
}

in_list() { case " $1 " in *" $2 "*) return 0 ;; esac; return 1; }
new_token_ids() { local id; for id in $(active_demo_token_ids); do in_list "$BEFORE_TOKENS" "$id" || echo "$id"; done; }
new_code_ids()  { local id; for id in $(unused_demo_code_ids);  do in_list "$BEFORE_CODES"  "$id" || echo "$id"; done; }

# Токены и коды второго демо-клиента (слой 1, УСН «доходы»): тот же приём, что выше, но по его id; снимок берётся перед шагом, отзыв после него
# и в cleanup. Первого клиента эти функции не трогают.
INCOME_TAKEN=0; INCOME_BEFORE_TOKENS=""; INCOME_BEFORE_CODES=""
income_active_token_ids() { "$T/tokens" list --client "$INCOME_CLIENT_ID" 2>/dev/null | demo_filter | ids_active; }
income_unused_code_ids()  { "$T/tokens" codes --client "$INCOME_CLIENT_ID" 2>/dev/null | demo_filter | ids_all; }
income_take_snapshot() {
  local tl cl
  tl="$("$T/tokens" list --client "$INCOME_CLIENT_ID" 2>/dev/null)" || return 1
  cl="$("$T/tokens" codes --client "$INCOME_CLIENT_ID" 2>/dev/null)" || return 1
  INCOME_BEFORE_TOKENS="$(printf '%s\n' "$tl" | demo_filter | ids_active | tr '\n' ' ')"
  INCOME_BEFORE_CODES="$(printf '%s\n' "$cl" | demo_filter | ids_all | tr '\n' ' ')"
  INCOME_TAKEN=1
}
income_new_token_ids() { local id; for id in $(income_active_token_ids); do in_list "$INCOME_BEFORE_TOKENS" "$id" || echo "$id"; done; }
income_new_code_ids()  { local id; for id in $(income_unused_code_ids);  do in_list "$INCOME_BEFORE_CODES"  "$id" || echo "$id"; done; }
# Отзывает токены второго клиента, появившиеся после снимка, и его неиспользованные коды; печатает число отозванных токенов.
income_revoke_new() {
  local id n=0
  [ "$INCOME_TAKEN" = "1" ] || { echo 0; return 0; }
  for id in $(income_new_token_ids); do "$T/tokens" revoke "$id" >/dev/null 2>&1 && n=$((n + 1)); done
  for id in $(income_new_code_ids); do "$T/tokens" revoke-code "$id" >/dev/null 2>&1; done
  echo "$n"
}

# Токены и коды третьего демо-клиента (слой 1, продажи баз магазинов): тот же приём, что выше, но по его id; снимок берётся перед шагом, отзыв после него
# и в cleanup. Первого клиента эти функции не трогают.
SALES_TAKEN=0; SALES_BEFORE_TOKENS=""; SALES_BEFORE_CODES=""
sales_active_token_ids() { "$T/tokens" list --client "$SALES_CLIENT_ID" 2>/dev/null | demo_filter | ids_active; }
sales_unused_code_ids()  { "$T/tokens" codes --client "$SALES_CLIENT_ID" 2>/dev/null | demo_filter | ids_all; }
sales_take_snapshot() {
  local tl cl
  tl="$("$T/tokens" list --client "$SALES_CLIENT_ID" 2>/dev/null)" || return 1
  cl="$("$T/tokens" codes --client "$SALES_CLIENT_ID" 2>/dev/null)" || return 1
  SALES_BEFORE_TOKENS="$(printf '%s\n' "$tl" | demo_filter | ids_active | tr '\n' ' ')"
  SALES_BEFORE_CODES="$(printf '%s\n' "$cl" | demo_filter | ids_all | tr '\n' ' ')"
  SALES_TAKEN=1
}
sales_new_token_ids() { local id; for id in $(sales_active_token_ids); do in_list "$SALES_BEFORE_TOKENS" "$id" || echo "$id"; done; }
sales_new_code_ids()  { local id; for id in $(sales_unused_code_ids);  do in_list "$SALES_BEFORE_CODES"  "$id" || echo "$id"; done; }
# Отзывает токены второго клиента, появившиеся после снимка, и его неиспользованные коды; печатает число отозванных токенов.
sales_revoke_new() {
  local id n=0
  [ "$SALES_TAKEN" = "1" ] || { echo 0; return 0; }
  for id in $(sales_new_token_ids); do "$T/tokens" revoke "$id" >/dev/null 2>&1 && n=$((n + 1)); done
  for id in $(sales_new_code_ids); do "$T/tokens" revoke-code "$id" >/dev/null 2>&1; done
  echo "$n"
}

# ---------------------------------------------------------------- сервер (pid в файле: управляется и агентом)
start_server() {
  ( cd "$REPO/backend" && exec env LLM_API_KEY= LLM_PROJECT= "$T/server" >> "$SERVER_LOG" 2>&1 ) &
  echo $! > "$T/server.pid"
  local _
  for _ in $(seq 1 30); do
    [ "$(curl -s -m 1 -o /dev/null -w '%{http_code}' "$BASE/health")" = "200" ] && return 0
    sleep 1
  done
  return 1
}

server_up() { [ "$(curl -s -m 1 -o /dev/null -w '%{http_code}' "$BASE/health")" = "200" ]; }

# Процесс жив, если он есть и не зомби (зомби отвечает на kill -0, пока родитель его не примет).
pid_alive() {
  local st; st="$(ps -o stat= -p "$1" 2>/dev/null)"
  [ -n "$st" ] && [ "${st#Z}" = "$st" ]
}

# Останавливает сервер и проверяет, что порт закрыт: сначала kill (SIGTERM; сервер завершается аккуратно, начатые запросы
# дорабатывают до server.ShutdownTimeout = 10 с, поэтому ждём до 15 с), при необходимости kill -9 (до 5 с), затем health
# не должен отвечать (до 5 с). Выход 1, если сервер всё ещё отвечает. Тест tools/test_server_stop.py держит ожидание
# больше времени завершения сервера.
stop_server() {
  local pid i; pid="$(cat "$T/server.pid" 2>/dev/null)"
  if [ -n "$pid" ] && pid_alive "$pid"; then
    kill "$pid" 2>/dev/null
    for i in $(seq 1 60); do pid_alive "$pid" || break; sleep 0.25; done
    if pid_alive "$pid"; then
      kill -9 "$pid" 2>/dev/null
      for i in $(seq 1 20); do pid_alive "$pid" || break; sleep 0.25; done
    fi
  fi
  : > "$T/server.pid"
  for i in $(seq 1 20); do server_up || return 0; sleep 0.25; done
  return 1
}

count_requests() { grep -cF "\"$1\"" "$SERVER_LOG" | tr -d ' '; }
# Запросы к чату с ответом 200 (код ответа — второе поле строки gin между «|»; остального содержимого журнала скрипт не берёт).
count_chat_ok() { grep -F '"/v1/assistant/chat"' "$SERVER_LOG" | awk -F'|' '{gsub(/ /,"",$2); if ($2=="200") n++} END {print n+0}'; }
# Графики: gin пишет путь вместе с запросом (`"/v1/charts/series?metric=balance&months=6"`), поэтому по метрике и по префиксу.
count_chart_metric() { grep -cF "\"/v1/charts/series?metric=$1" "$SERVER_LOG" | tr -d ' '; }
count_charts_all() { grep -cF '"/v1/charts/series?' "$SERVER_LOG" | tr -d ' '; }

# ---------------------------------------------------------------- коды и токены (в файлах, не в аргументах)
# Выдаёт код в файл $1 (600). Код не печатается.
issue_code_to() {
  local code printed
  # клиент выбирается только явным id (DEMO_CLIENT_ID), код приходит ТОЛЬКО через дескриптор 3, stdout команды уходит в файл без кода
  code="$("$T/issuecode" --client "$DEMO_CLIENT_ID" --label "$ROLE_LABEL" --first-name "$FIRST_NAME" --no-print-code --code-fd 3 3>&1 >"$T/issue.out" 2>/dev/null)" || { rm -f "$T/issue.out"; return 1; }
  # client_id (не секрет): команда обязана подтвердить тот же id, по нему выставляется подписка, см. set_demo_subscription
  printed="$(awk '/^client_id:/ {print $2}' "$T/issue.out" | grep -E '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' | head -n 1)"
  rm -f "$T/issue.out"
  [ "$printed" = "$DEMO_CLIENT_ID" ] || { code=""; return 1; }
  printf '%s\n' "$printed" > "$T/demo_client_id"
  [ -n "$code" ] || return 1
  printf '%s\n%s\n' "$code" "$(printf '%s' "$code" | tr -d '-')" >> "$T/codes.all"
  printf '%s' "$code" > "$1"; chmod 600 "$1"
  code=""
}

# Код второму демо-клиенту в файл $1 (600), по явному id DEMO_INCOME_CLIENT_ID: команда обязана подтвердить тот же id. Код не печатается.
issue_income_code_to() {
  local code printed
  code="$("$T/issuecode" --client "$INCOME_CLIENT_ID" --label "$ROLE_LABEL" --first-name "$FIRST_NAME" --no-print-code --code-fd 3 3>&1 >"$T/issue.out" 2>/dev/null)" || { rm -f "$T/issue.out"; return 1; }
  printed="$(awk '/^client_id:/ {print $2}' "$T/issue.out" | grep -E '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' | head -n 1)"
  rm -f "$T/issue.out"
  [ "$printed" = "$INCOME_CLIENT_ID" ] || { code=""; return 1; }
  printf '%s\n' "$printed" > "$T/income_client_id"
  [ -n "$code" ] || return 1
  printf '%s\n%s\n' "$code" "$(printf '%s' "$code" | tr -d '-')" >> "$T/codes.all"
  printf '%s' "$code" > "$1"; chmod 600 "$1"
  code=""
}

# Код третьему демо-клиенту в файл $1 (600), по явному id DEMO_SALES_CLIENT_ID: команда обязана подтвердить тот же id. Код не печатается.
issue_sales_code_to() {
  local code printed
  code="$("$T/issuecode" --client "$SALES_CLIENT_ID" --label "$ROLE_LABEL" --first-name "$FIRST_NAME" --no-print-code --code-fd 3 3>&1 >"$T/issue.out" 2>/dev/null)" || { rm -f "$T/issue.out"; return 1; }
  printed="$(awk '/^client_id:/ {print $2}' "$T/issue.out" | grep -E '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' | head -n 1)"
  rm -f "$T/issue.out"
  [ "$printed" = "$SALES_CLIENT_ID" ] || { code=""; return 1; }
  printf '%s\n' "$printed" > "$T/sales_client_id"
  [ -n "$code" ] || return 1
  printf '%s\n%s\n' "$code" "$(printf '%s' "$code" | tr -d '-')" >> "$T/codes.all"
  printf '%s' "$code" > "$1"; chmod 600 "$1"
  code=""
}

# Обмен кода из файла $1 на токен; токен пишется в файл заголовков $2 (600). Выход 0, если обмен удался.
exchange_to_header() {
  local code tok
  code="$(cat "$1")"
  tok="$(printf '{"code":"%s","device_label":"e2e-host"}' "$code" \
    | curl -s -m 10 -X POST -H 'Content-Type: application/json' --data-binary @- "$BASE/v1/auth/activate" \
    | python3 -c 'import sys,json; print(json.load(sys.stdin)["token"])' 2>/dev/null)"
  code=""
  [ -n "$tok" ] || return 1
  printf '%s\n' "$tok" >> "$T/tokens.all"
  printf 'Authorization: Bearer %s\n' "$tok" > "$2"; chmod 600 "$2"
  tok=""
}

# Подписка демо-клиента. Отчёты и ассистент закрыты, пока подписка не оплачена (403 subscription_inactive), поэтому перед
# эталоном и слоями демо-клиенту выставляется «оплачено до» = сегодня + 30 дней по Москве. Пишется ТОЛЬКО клиент, id которого
# подтвердил issuecode для DEMO_CLIENT_ID (демо-клиент из demo_client.env), одним вызовом `subscription set --client <id> --until <дата>`: других
# клиентов скрипт не трогает (команда меняет одну колонку одной строки). Вывод команды не содержит секретов.
msk_date() { TZ=Europe/Moscow date -v"$1" +%Y-%m-%d; }   # BSD date (macOS): msk_date +30d, msk_date -1d
set_demo_subscription() {
  # $2 — файл с id клиента, который подтвердил issuecode (по умолчанию первый демо-клиент; второй — $T/income_client_id)
  local f="${2:-$T/demo_client_id}" id; id="$(cat "$f" 2>/dev/null)"
  [ -n "$id" ] || { echo "    нет client_id демо-клиента (issuecode его не напечатал)"; return 1; }
  "$T/subscription" set --client "$id" --until "$1" > "$T/subscription.out" 2>&1 \
    || { echo "    не удалось выставить подписку демо-клиента (subscription set, код $?)"; sed 's/^/      /' "$T/subscription.out"; return 1; }
  echo "    подписка демо-клиента: оплачено до $1"
}

# Эталон: карточка, баланс, сроки и профиль прямо с API (свой токен, сразу отзывается через logout) в файл $1.
fetch_reference_to() {
  issue_code_to "$T/code_ref" || { echo "    не выдан код для эталона"; return 1; }
  exchange_to_header "$T/code_ref" "$T/hdr" || { echo "    обмен эталонного кода на токен не удался"; return 1; }
  rm -f "$T/code_ref"
  local PAID_UNTIL; PAID_UNTIL="$(msk_date +30d)"
  set_demo_subscription "$PAID_UNTIL" || return 1
  local c1 c2 c3 c4 c5 k3
  c1="$(curl -s -m 15 -o "$T/insight.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/assistant/daily-insight")"
  c2="$(curl -s -m 15 -o "$T/balance.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/reports/balance")"
  c3="$(curl -s -m 15 -o "$T/me.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/me")"
  c5="$(curl -s -m 15 -o "$T/deadlines.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/reports/deadlines")"
  # Графики (бэкенд «Графики»): остаток и доходы/расходы за 6 месяцев, ниже сверка с независимым эталоном (chartref)
  local c6 c7
  c6="$(curl -s -m 15 -o "$T/chart_balance.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/charts/series?metric=balance&months=6")"
  c7="$(curl -s -m 15 -o "$T/chart_cashflow.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/charts/series?metric=cashflow&months=6")"
  # остальные три метрики (статьи расходов, кто должен, платежи на 30 дней): независимого расчёта по ним нет, эталон берётся из ответа API
  # для проверок вида «карточка с данными, подпись сервера показана как есть»
  local c8 c9 c10
  c8="$(curl -s -m 15 -o "$T/chart_expenses.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/charts/series?metric=expenses_by_category")"
  c9="$(curl -s -m 15 -o "$T/chart_aging.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/charts/series?metric=receivables_aging")"
  c10="$(curl -s -m 15 -o "$T/chart_payments.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/charts/series?metric=payments_30d")"
  # списки должников по шести корзинам (сверяются с независимым эталоном ниже, до копейки)
  local c11="" b
  for b in current overdue_1_30 overdue_31_60 overdue_60_plus no_due_date unknown; do
    c11="$c11 $(curl -s -m 15 -o "$T/chart_debtors_$b.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/charts/series?metric=receivables_debtors&bucket=$b")"
  done
  # Магазины, сотрудники и налоги демо (после seeddemo --enrich): сырые ответы API для шагов слоя 1 (команда хоста facts); связи между
  # ними сверяет tools/demo_facts.py до копейки. Без разбивки по магазинам слой 1 не пройдёт (плашка обязательна): здесь это видно сразу.
  local fk1 fk2 fk3 fk4 fk5 fk6 fsid ffirst fpart
  fk1="$(curl -s -m 15 -o "$T/facts_dimensions.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/dimensions")"
  fsid="$(python3 -I - "$T/facts_dimensions.json" <<'PY'
import json, sys
try:
    ids = [s["id"] for s in json.load(open(sys.argv[1], encoding="utf-8"))["stores"]]
    print(ids[0], ",".join(ids[:-1]))
except Exception:
    print("")
PY
)"
  if [ -z "$fsid" ] || [ "$fk1" != "200" ]; then rm -f "$T/hdr"; echo "    у демо-клиента нет справочника магазинов (код $fk1): слой 1 ждёт разбивку по магазинам, выполните cd backend && go run ./cmd/seeddemo --enrich"; return 1; fi
  ffirst="${fsid%% *}"; fpart="${fsid#* }"
  fk2="$(curl -s -m 15 -o "$T/facts_stores_overview.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/stores/overview?range=year")"
  fk3="$(curl -s -m 15 -o "$T/facts_stores_part.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/stores/overview?range=year&store_ids=$fpart")"
  fk4="$(curl -s -m 15 -o "$T/facts_store_first.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/stores/store?id=$ffirst&range=year")"
  fk5="$(curl -s -m 15 -o "$T/facts_employees.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/stores/employees?sort=name")"
  fk6="$(curl -s -m 15 -o "$T/facts_tax_overview.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/tax/overview")"
  echo "    магазины и налоги демо: коды ответов API: справочник $fk1, обзор $fk2, набор магазинов $fk3, карточка $fk4, сотрудники $fk5, налоги $fk6"
  if [ "$fk2$fk3$fk4$fk5$fk6" != "200200200200200" ]; then rm -f "$T/hdr"; echo "    ответы «Магазинов», «Сотрудников» или «Налогов» не 200"; return 1; fi
  python3 -I "$HERE/tools/demo_facts.py" "$T" || { rm -f "$T/hdr"; return 1; }
  # Закрытие по подписке на живом сервере: при «оплачено до» вчера отчёт отвечает 403 subscription_inactive, а /v1/me 200 со
  # статусом expired (клиент видит экран оплаты). Меняется только демо-клиент; подписка сразу возвращается и проверяется.
  local PAST; PAST="$(msk_date -1d)"
  set_demo_subscription "$PAST" || return 1
  local k1 k2 k4 k5 m
  k1="$(curl -s -m 15 -o "$T/blocked.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/reports/balance")"
  k2="$(curl -s -m 15 -o "$T/me_expired.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/me")"
  # графики закрыты тем же замком: все шесть метрик отвечают 403 subscription_inactive (так же, как отчёт); у списка должников
  # в запросе есть корзина, как у приложения
  k4=""
  for m in balance cashflow expenses_by_category receivables_aging payments_30d receivables_debtors; do
    local q="metric=$m"
    [ "$m" = "receivables_debtors" ] && q="$q&bucket=overdue_1_30"
    k4="$k4 $(curl -s -m 15 -o "$T/blocked_chart_$m.json" -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/charts/series?$q")"
  done
  set_demo_subscription "$PAID_UNTIL" || return 1
  k3="$(curl -s -m 15 -o /dev/null -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/reports/balance")"
  k5="$(curl -s -m 15 -o /dev/null -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/charts/series?metric=balance")"
  echo "    закрытие по подписке: при «оплачено до» вчера отчёт $k1 (ожидалось 403), профиль $k2 (200), графики (6 метрик)$k4 (403 ×6); после возврата подписки отчёт $k3 (200), график $k5 (200)"
  if [ "$k1" != "403" ] || [ "$k2" != "200" ] || [ "$k3" != "200" ] || [ "$k4" != " 403 403 403 403 403 403" ] || [ "$k5" != "200" ]; then rm -f "$T/hdr"; echo "    закрытие по подписке работает не так, как ожидалось"; return 1; fi
  python3 -I - "$T/blocked.json" "$T/me_expired.json" "$PAST" "$T" <<'PY' || { rm -f "$T/hdr"; return 1; }
import json, sys
try:
    blocked = json.load(open(sys.argv[1], encoding="utf-8"))
    me = json.load(open(sys.argv[2], encoding="utf-8"))
    assert blocked == {"error": "subscription_inactive"}
    for m in ("balance", "cashflow", "expenses_by_category", "receivables_aging", "payments_30d", "receivables_debtors"):
        assert json.load(open("%s/blocked_chart_%s.json" % (sys.argv[4], m), encoding="utf-8")) == {"error": "subscription_inactive"}
    assert me["subscription"] == {"status": "expired", "paid_until": sys.argv[3]}
except Exception:
    print("    ответы при истёкшей подписке не те (ожидалось {\"error\":\"subscription_inactive\"} и status=expired в /v1/me)")
    sys.exit(1)
PY
  c4="$(curl -s -m 15 -X POST -o /dev/null -w '%{http_code}' -H @"$T/hdr" "$BASE/v1/auth/logout")"
  rm -f "$T/hdr"
  echo "    эталон: коды ответов API: карточка $c1, баланс $c2, профиль $c3, сроки $c5, график остатка $c6, график доходов и расходов $c7, графики статей, долгов и платежей $c8 $c9 $c10, списки должников по корзинам$c11, выход $c4"
  [ "$c1" = "200" ] && [ "$c2" = "200" ] && [ "$c3" = "200" ] && [ "$c5" = "200" ] && [ "$c6" = "200" ] && [ "$c7" = "200" ] && [ "$c8" = "200" ] && [ "$c9" = "200" ] && [ "$c10" = "200" ] && [ "$c11" = " 200 200 200 200 200 200" ] || { echo "    эталон не получен (ожидалось 200 на карточку, баланс, профиль, сроки, все пять графиков и шесть списков должников)"; return 1; }
  # Графики против независимого расчёта по строкам генератора демо-датасета (cmd/chartref: без БД и сервера): остаток на конец
  # месяца и доходы, расходы, прибыль по месяцам должны совпасть до копейки. Значения в вывод не попадают, только что не совпало.
  "$T/chartref" --months 6 > "$T/chart_ref.json" || { echo "    chartref не отработал"; return 1; }
  python3 -I - "$T/chart_balance.json" "$T/chart_cashflow.json" "$T/chart_ref.json" <<'PY' || return 1
import json, sys
bad = None
try:
    bal, flow, ref = (json.load(open(p, encoding="utf-8")) for p in sys.argv[1:4])
    bad = "метрики и as_of"
    assert bal["metric"] == "balance" and flow["metric"] == "cashflow"
    assert bal["as_of"] == ref["as_of"] == flow["as_of"] and bal["data_from"] == ref["data_from"]
    bad = "число точек"
    assert len(bal["points"]) == 6 == len(flow["points"]) == len(ref["balance"]) == len(ref["cashflow"])
    bad = "остаток по месяцам"
    for p, r in zip(bal["points"], ref["balance"]):
        assert p["key"] == r["key"] and p["value_kopecks"] == r["value_kopecks"] and p["date"] == r["date"] and p["partial"] == r["partial"]
    assert bal["balance_kopecks"] == bal["points"][-1]["value_kopecks"]
    bad = "доходы, расходы, прибыль по месяцам"
    for p, r in zip(flow["points"], ref["cashflow"]):
        assert p["key"] == r["key"] and p["partial"] == r["partial"]
        assert p["income_kopecks"] == r["income_kopecks"] and p["expense_kopecks"] == r["expense_kopecks"] and p["profit_kopecks"] == r["profit_kopecks"]
        assert p["profit_kopecks"] == p["income_kopecks"] - p["expense_kopecks"]
    bad = "тексты"
    assert bal["summary_text"] and bal["speech_text"] and flow["summary_text"] and flow["speech_text"]
except Exception:
    print("    графики не совпали с независимым эталоном демо-датасета (%s); возможно, данные демо-клиента в базе не из нынешнего генератора (seeddemo --reset)" % bad)
    sys.exit(1)
print("    графики (остаток и доходы/расходы за 6 месяцев) совпали с независимым эталоном демо-датасета до копейки")
PY
  # Списки должников по корзинам против независимого расчёта по строкам генератора (chartref): итог, число долгов и должников, имя,
  # сумма, срок и просрочка каждой строки, остаток, порядок; сумма корзины равна корзине в ряду «Кто должен». В вывод попадает только
  # название корзины и вид расхождения, имён и сумм там нет.
  python3 -I - "$T" "$T/chart_ref.json" "$T/chart_aging.json" <<'PY' || return 1
import json, sys
T = sys.argv[1]
bad = None
try:
    ref = json.load(open(sys.argv[2], encoding="utf-8"))
    aging = json.load(open(sys.argv[3], encoding="utf-8"))
    keys = ["current", "overdue_1_30", "overdue_31_60", "overdue_60_plus", "no_due_date", "unknown"]
    bad = "корзины эталона"
    assert [b["key"] for b in ref["receivables"]] == keys
    # карточка «Кто должен»: те же корзины возраста счетов и те же суммы, что экран «Долги» покупателей (эталон debts), пустые тоже
    bad = "корзины карточки «Кто должен»"
    age = {b["key"]: b for b in ref["debts"]["customers"]["buckets"]}
    assert [b["key"] for b in aging["buckets"]] == ["0_30", "31_60", "61_90", "91_180", "181_365", "365_plus", "no_date"]
    for ab in aging["buckets"]:
        want_age = age.get(ab["key"], {"amount": 0, "count": 0})
        assert ab["amount_kopecks"] == want_age["amount"] and ab["count"] == want_age["count"], ab["key"]
    assert aging["total_kopecks"] == ref["debts"]["customers"]["total"]
    for want in ref["receivables"]:
        key = want["key"]
        bad = "%s: ответ" % key
        got = json.load(open("%s/chart_debtors_%s.json" % (T, key), encoding="utf-8"))
        assert got["metric"] == "receivables_debtors" and got["bucket"] == key and got["as_of"] == ref["as_of"]
        bad = "%s: итог и числа" % key
        assert got["total_kopecks"] == want["total_kopecks"]
        assert got["debts_count"] == want["debts_count"] and got["debtors_count"] == want["debtors_count"]
        bad = "%s: строки" % key
        assert len(got["items"]) == len(want["items"])
        for g, w in zip(got["items"], want["items"]):
            assert g["name"] == w["name"] and g["amount_kopecks"] == w["amount_kopecks"]
            assert g["due_date"] == w["due_date"] and g["days_overdue"] == w["days_overdue"]
        bad = "%s: остаток" % key
        more = got["more"]
        if want["more_count"] == 0:
            assert more is None
        else:
            assert more["count"] == want["more_count"] and more["amount_kopecks"] == want["more_kopecks"]
        bad = "%s: сумма строк и остатка" % key
        assert sum(i["amount_kopecks"] for i in got["items"]) + (0 if more is None else more["amount_kopecks"]) == got["total_kopecks"]
        bad = "%s: тексты" % key
        assert got["summary_text"] and got["speech_text"]
except Exception:
    print("    списки должников не совпали с независимым эталоном демо-датасета (%s)" % bad)
    sys.exit(1)
print("    списки должников по шести корзинам совпали с независимым эталоном демо-датасета до копейки")
PY
  case "$c4" in 2??) ;; *) echo "    токен эталона не отозван (logout вернул $c4)"; return 1 ;; esac
  python3 -I - "$T/insight.json" "$T/balance.json" "$T/me.json" "$T/deadlines.json" "$1" "$PAID_UNTIL" "$T/chart_balance.json" "$T/chart_cashflow.json" "$T/chart_ref.json" "$T/chart_expenses.json" "$T/chart_aging.json" "$T/chart_payments.json" <<'PY' || return 1
import json, sys
try:
    insight, balance, me, deadlines = (json.load(open(p, encoding="utf-8")) for p in sys.argv[1:5])
    assert insight["status"] and isinstance(insight["others"], list) and isinstance(insight["notes"], list)
    assert isinstance(balance["balance_kopecks"], int)
    assert me["name"]
    assert me["subscription"] == {"status": "active", "paid_until": sys.argv[6]} and isinstance(me["payment"], dict)
    me = {k: v for k, v in me.items() if k != "payment"}   # реквизиты оплаты в эталон не переносим
    assert isinstance(deadlines["items"], list) and deadlines["as_of"]
    for it in deadlines["items"]:
        assert it["title"] and it["due_date"] and "amount_kopecks" in it and isinstance(it["days_until_due"], int)
    # Графики для приложения: числа остатка и доходов/расходов — из независимого расчёта (chartref, он уже сверен с ответом API выше),
    # тексты под графиками — из ответов API (приложение показывает их как есть), признаки «есть что рисовать» — по ответам
    cbal, cflow, cref, cexp, cage, cpay = (json.load(open(p, encoding="utf-8")) for p in sys.argv[7:13])
    for m, d in (("balance", cbal), ("cashflow", cflow), ("expenses_by_category", cexp), ("receivables_aging", cage), ("payments_30d", cpay)):
        assert d["metric"] == m and d["summary_text"] and d["speech_text"] and d["as_of"] == cref["as_of"]
    charts = {
        "as_of": cref["as_of"],
        "balance": cref["balance"],
        "cashflow": cref["cashflow"],
        "texts": {"balance": cbal["summary_text"], "cashflow": cflow["summary_text"], "expenses": cexp["summary_text"], "receivables": cage["summary_text"], "payments": cpay["summary_text"]},
        # числа для деталей: по ответам API (независимого расчёта по этим трём метрикам нет), с проверкой, что суммы сходятся с итогом
        "expenses": {
            "total": cexp["total_kopecks"],
            "previous": None if cexp["previous"] is None else {"from": cexp["previous"]["period"]["from"], "to": cexp["previous"]["period"]["to"], "total": cexp["previous"]["total_kopecks"], "change": cexp["previous"]["change_kopecks"], "change_bps": cexp["previous"]["change_bps"]},
            "items": [{"category": i["category"], "other": i["other"], "count": i["count"], "amount": i["amount_kopecks"], "share_bps": i["share_bps"], "previous": i["previous_amount_kopecks"], "change": i["change_kopecks"], "change_bps": i["change_bps"]} for i in cexp["items"]],
        },
        "receivables": {
            "total": cage["total_kopecks"], "overdue": cage["overdue_kopecks"],
            "buckets": [{"key": b["key"], "amount": b["amount_kopecks"], "count": b["count"]} for b in cage["buckets"]],
            # списки должников: из независимого расчёта (chartref, уже сверен с ответами API выше), по ключу корзины
            "debtors": {b["key"]: {"total": b["total_kopecks"], "debts": b["debts_count"], "debtors": b["debtors_count"], "more_count": b["more_count"], "more": b["more_kopecks"],
                                   "items": [{"name": i["name"], "amount": i["amount_kopecks"], "due": i["due_date"], "days": i["days_overdue"]} for i in b["items"]]} for b in cref["receivables"]},
        },
        "payments": {
            "from": cpay["window_from"], "to": cpay["window_to"], "total": cpay["total_kopecks"],
            "overdue": cpay["overdue_kopecks"], "overdue_count": cpay["overdue_count"], "undated": cpay["undated_kopecks"], "undated_count": cpay["undated_count"], "unknown_count": cpay["unknown_amount_count"],
            "weeks": [{"from": w["from"], "to": w["to"], "amount": w["amount_kopecks"], "unknown": w["unknown_amount_count"]} for w in cpay["weeks"]],
        },
        "has_values": {
            "expenses": any(i["amount_kopecks"] > 0 for i in cexp["items"]),
            "receivables": any(b["amount_kopecks"] > 0 for b in cage["buckets"]),
            "payments": any(w["amount_kopecks"] > 0 or w["unknown_amount_count"] > 0 for w in cpay["weeks"]),
        },
    }
    assert sum(i["amount"] for i in charts["expenses"]["items"]) == charts["expenses"]["total"]
    assert sum(b["amount"] for b in charts["receivables"]["buckets"]) == charts["receivables"]["total"]
    # корзины карточки «Кто должен» (возраст счетов) и списки должников (просрочка) делятся по-разному: между ними сходится только итог
    assert sum(d["total"] for d in charts["receivables"]["debtors"].values()) == charts["receivables"]["total"]
    for d in charts["receivables"]["debtors"].values():
        assert sum(i["amount"] for i in d["items"]) + d["more"] == d["total"]
    assert sum(w["amount"] for w in charts["payments"]["weeks"]) == charts["payments"]["total"]
    json.dump({"insight": insight, "balance": balance, "me": me, "deadlines": deadlines, "charts": charts, "debts": cref["debts"]}, open(sys.argv[5], "w", encoding="utf-8"), ensure_ascii=False)
except Exception as e:
    print("    в ответах API нет ожидаемых полей (status, others, notes, balance_kopecks, name, subscription active с датой, deadlines.items, пять графиков с текстами)")
    # где именно: вид ошибки, ключ (у KeyError) и строка этого скрипта; значений из ответов здесь нет
    import traceback
    line = traceback.extract_tb(e.__traceback__)[-1].lineno
    print("    причина: %s%s, строка %d проверки" % (type(e).__name__, " " + repr(e.args[0]) if isinstance(e, KeyError) else "", line))
    sys.exit(1)
PY
  chmod 600 "$1"
  python3 -I - "$1" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
i = d["insight"]
print("    эталон: status=%s source=%s as_of=%s, остальных флагов %d, оговорок %d; сроков %d; клиент «%s»" % (i["status"], i["source"], i["as_of"], len(i["others"]), len(i["notes"]), len(d["deadlines"]["items"]), d["me"]["name"]))
PY
}

# ---------------------------------------------------------------- разрешение Face ID: правка TCC.db этого симулятора
# Тест вызывает команду хоста grant_faceid БЕЗ аргументов; путей и SQL из теста нет, всё здесь. Меняется только файл
# data/Library/TCC/TCC.db симулятора $SIM_ID этого запуска (встроенный sqlite3), с резервной копией в каталоге запуска.
# Строка добавляется, только если её не было; в cleanup удаляется, только если её не было до нас. tccd трогается лишь внутри
# симулятора (xcrun simctl spawn), процессы хоста не убиваются.
TCC_COLUMNS="service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified,pid,pid_version,boot_uuid,last_reminded"
TCC_SERVICE="kTCCServiceFaceID"

tcc_db() { echo "$HOME/Library/Developer/CoreSimulator/Devices/$SIM_ID/data/Library/TCC/TCC.db"; }
tcc_restart() { xcrun simctl spawn "$SIM_ID" launchctl stop com.apple.tccd >/dev/null 2>&1; echo $?; }

grant_faceid() {
  local db; db="$(tcc_db)"
  [ -f "$db" ] || { echo "fail: нет файла TCC.db симулятора"; return 0; }
  command -v sqlite3 >/dev/null 2>&1 || { echo "fail: sqlite3 не найден"; return 0; }
  # схема: не угадываем, при расхождении останавливаемся с описанием
  local cols; cols="$(sqlite3 -readonly "$db" "SELECT group_concat(name) FROM pragma_table_info('access');" 2>&1)"
  if [ "$cols" != "$TCC_COLUMNS" ]; then
    echo "fail: схема таблицы access не такая, как ожидалась; колонки сейчас: $cols"; return 0
  fi
  # резервная копия базы (одна, до первой правки в этом запуске)
  mkdir -p "$T/tcc_backup"
  if [ ! -f "$T/tcc_backup/TCC.db" ]; then
    sqlite3 -cmd ".timeout 5000" "$db" ".backup '$T/tcc_backup/TCC.db'" >/dev/null 2>&1 && [ -s "$T/tcc_backup/TCC.db" ] \
      || { echo "fail: не удалось сохранить резервную копию TCC.db"; return 0; }
  fi
  local where="service='$TCC_SERVICE' AND client='$BUNDLE_ID' AND client_type=0"
  local before; before="$(sqlite3 -readonly "$db" "SELECT auth_value FROM access WHERE $where;" 2>&1)"
  if [ -n "$before" ]; then
    [ -f "$T/tcc.state" ] || echo existed > "$T/tcc.state"
    if [ "$before" = "2" ]; then echo "ok строка Face ID уже была (auth_value=2), не менялась"; else echo "fail: строка Face ID уже есть с auth_value=$before, не 2; не угадываю, остановка"; fi
    return 0
  fi
  local err
  err="$(sqlite3 -cmd ".timeout 5000" "$db" "INSERT INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, policy_id, indirect_object_identifier_type, indirect_object_identifier, indirect_object_code_identity, flags, last_modified) VALUES ('$TCC_SERVICE', '$BUNDLE_ID', 0, 2, 2, 1, NULL, NULL, NULL, 'UNUSED', NULL, 0, CAST(strftime('%s','now') AS INTEGER));" 2>&1)" \
    || { echo "fail: вставка не удалась: $err"; return 0; }
  [ -f "$T/tcc.state" ] || echo inserted > "$T/tcc.state"
  local back; back="$(sqlite3 -readonly "$db" "SELECT auth_value FROM access WHERE $where;" 2>&1)"
  if [ "$back" != "2" ]; then echo "fail: после вставки строка читается как «${back}», ожидалось 2"; return 0; fi
  local rc; rc="$(tcc_restart)"
  echo "ok строка Face ID вставлена и прочитана обратно (auth_value=$back); tccd симулятора остановлен, код возврата $rc (launchd поднимет заново)"
}

# Возврат симулятора как был: строка удаляется, только если её не было до нас.
tcc_cleanup() {
  [ -n "$SIM_ID" ] && [ "$(cat "$T/tcc.state" 2>/dev/null)" = "inserted" ] || return 0
  local db; db="$(tcc_db)"
  [ -f "$db" ] || return 0
  sqlite3 -cmd ".timeout 5000" "$db" "DELETE FROM access WHERE service='$TCC_SERVICE' AND client='$BUNDLE_ID' AND client_type=0;" >/dev/null 2>&1 \
    && echo "    строка Face ID в TCC.db симулятора удалена (её не было до запуска); tccd симулятора остановлен, код $(tcc_restart)" \
    || echo "    ВНИМАНИЕ: не удалось удалить строку Face ID из TCC.db симулятора; резервная копия: $T/tcc_backup/TCC.db (удаляется вместе с временным каталогом, скопируйте до завершения)"
}

# ---------------------------------------------------------------- агент команд хоста (белый список)
agent_exec() {
  # $1 — строка запроса. Печатает «ok» или «fail: причина»; секретов не печатает.
  local cmd a1 a2
  set -f                      # без раскрытия * и ? в аргументах запроса
  set -- $1
  set +f
  cmd="${1:-}"; a1="${2:-}"; a2="${3:-}"
  case "$cmd" in
    stop_server)    stop_server && echo ok || echo "fail: сервер не остановился" ;;
    server_state)   if server_up; then echo "ok up"; else echo "ok down"; fi ;;
    start_server)   start_server && echo ok || echo "fail: сервер не поднялся" ;;
    restart_server) stop_server || { echo "fail: сервер не остановился"; return 0; }; start_server && echo ok || echo "fail: сервер не поднялся" ;;
    revoke_app_tokens)
      local id n=0
      for id in $(new_token_ids); do "$T/tokens" revoke "$id" >/dev/null 2>&1 && n=$((n + 1)); done
      [ "$n" -gt 0 ] && echo ok || echo "fail: нет токена приложения для отзыва" ;;
    expire_demo_subscription)
      # «оплачено до» вчера (по Москве) ТОЛЬКО у демо-клиента: приложение должно показать «Оплата истекла». Флаг нужен очистке:
      # если сценарий упал, подписка возвращается в cleanup.
      touch "$T/sub_expired"
      set_demo_subscription "$(msk_date -1d)" >/dev/null 2>&1 && echo ok || echo "fail: не удалось выставить подписку демо-клиента" ;;
    restore_demo_subscription)
      set_demo_subscription "$(msk_date +30d)" >/dev/null 2>&1 && { rm -f "$T/sub_expired"; echo ok; } || echo "fail: не удалось вернуть подписку демо-клиента" ;;
    exhaust_insight_quota)
      issue_code_to "$T/code_q" || { echo "fail: не выдан код"; return 0; }
      exchange_to_header "$T/code_q" "$T/hdr_q" || { echo "fail: обмен кода не удался"; return 0; }
      rm -f "$T/code_q"
      local i last=""
      for i in $(seq 1 32); do
        last="$(curl -s -m 10 -o /dev/null -w '%{http_code}' -H @"$T/hdr_q" "$BASE/v1/assistant/daily-insight")"
        [ "$last" = "429" ] && break
      done
      curl -s -m 10 -X POST -o /dev/null -H @"$T/hdr_q" "$BASE/v1/auth/logout"
      rm -f "$T/hdr_q"
      [ "$last" = "429" ] && echo ok || echo "fail: лимит не сработал (последний ответ $last)" ;;
    exhaust_chat_quota)
      # Выбирает квоту чата (60 в час на клиента) запросами «чип», которые сервер считает наравне с вопросами: по явному id демо-клиента
      # (свой токен, после выхода отзывается). Вопросов приложения здесь нет: хост шлёт тело `{"chip":{"intent":"balance_now"}}`.
      [ -z "$a1" ] || { echo "fail: команда без аргументов"; return 0; }
      issue_code_to "$T/code_q" || { echo "fail: не выдан код"; return 0; }
      exchange_to_header "$T/code_q" "$T/hdr_q" || { echo "fail: обмен кода не удался"; return 0; }
      rm -f "$T/code_q"
      local i last=""
      for i in $(seq 1 "$CHAT_HOST_EXHAUST"); do
        last="$(curl -s -m 10 -X POST -H 'Content-Type: application/json' -d '{"chip":{"intent":"balance_now"}}' -o /dev/null -w '%{http_code}' -H @"$T/hdr_q" "$BASE/v1/assistant/chat")"
        [ "$last" = "429" ] && break
      done
      curl -s -m 10 -X POST -o /dev/null -H @"$T/hdr_q" "$BASE/v1/auth/logout"
      rm -f "$T/hdr_q"
      [ "$last" = "429" ] && echo ok || echo "fail: лимит чата не сработал (последний ответ $last)" ;;
    issue_code)
      case "$a1" in ''|*[!a-z0-9_]*) echo "fail: недопустимое имя"; return 0 ;; esac
      issue_code_to "$CTRL/code_$a1" && echo ok || echo "fail: не выдан код" ;;
    server_log_count)
      local pat
      case "$a1" in
        activate) pat='/v1/auth/activate' ;;
        insight)  pat='/v1/assistant/daily-insight' ;;
        chat)     pat='/v1/assistant/chat' ;;
        balance)  pat='/v1/reports/balance' ;;
        me)       pat='/v1/me' ;;
        logout)   pat='/v1/auth/logout' ;;   # отзыв токена («Выйти», «Забыли код?», стирание после десяти неверных вводов)
        charts)   echo "ok $(count_charts_all)"; return 0 ;;     # все запросы /v1/charts/series (путь в журнале идёт с параметрами)
        # по метрикам (диагностика расхождения числа запросов: в сообщении названия метрик и числа, без значений)
        charts_balance)     echo "ok $(count_chart_metric balance)"; return 0 ;;
        charts_cashflow)    echo "ok $(count_chart_metric cashflow)"; return 0 ;;
        charts_expenses)    echo "ok $(count_chart_metric expenses_by_category)"; return 0 ;;
        charts_receivables) echo "ok $(count_chart_metric receivables_aging)"; return 0 ;;
        charts_payments)    echo "ok $(count_chart_metric payments_30d)"; return 0 ;;
        charts_debtors)     echo "ok $(count_chart_metric receivables_debtors)"; return 0 ;;
        *) echo "fail: недопустимое имя"; return 0 ;;
      esac
      echo "ok $(grep -cF "\"$pat\"" "$SERVER_LOG" | tr -d ' ')" ;;     # только число запросов, содержимое журнала не передаётся
    facts)
      # Готовые ответы API демо-клиента (собраны до слоя, значений в журнал запускателя они не попадают): только имена из списка
      case "$a1" in
        dimensions|stores_overview|stores_part|store_first|employees|tax_overview|tax_income) ;;
        sales_overview|sales_store|sales_findings|sales_quality|sales_finding_[1-6]) ;;
        *) echo "fail: недопустимое имя"; return 0 ;;
      esac
      [ -s "$T/facts_$a1.json" ] || { echo "fail: фактов нет"; return 0; }
      echo "ok $(tr -d '\n' < "$T/facts_$a1.json")" ;;
    debt_requests)
      # Только классификация запросов, без строк журнала, поисковых строк и названий.
      local debt_signatures
      debt_signatures="$(python3 -I "$HERE/tools/debt_requests.py" "$SERVER_LOG" "$T/ref.json")" &&
        echo "ok $debt_signatures" || echo "fail: не удалось разобрать запросы долгов" ;;
    server_log_last)
      local lpat lcode
      case "$a1" in
        activate) lpat='/v1/auth/activate' ;;
        insight)  lpat='/v1/assistant/daily-insight' ;;
        chat)     lpat='/v1/assistant/chat' ;;
        balance)  lpat='/v1/reports/balance' ;;
        me)       lpat='/v1/me' ;;
        debt_card) lpat='/v1/debts/counterparty?' ;;
        logout)   lpat='/v1/auth/logout' ;;
        *) echo "fail: недопустимое имя"; return 0 ;;
      esac
      # из последней строки журнала по маршруту берётся только код ответа (второе поле gin между «|»), и только три цифры
      [[ "$lpat" = *'?' ]] || lpat="$lpat\""
      lcode="$(grep -F "\"$lpat" "$SERVER_LOG" | tail -1 | awk -F'|' '{gsub(/ /,"",$2); print $2}')"
      case "$lcode" in
        [0-9][0-9][0-9]) echo "ok $lcode" ;;
        '') echo "ok none" ;;
        *) echo "fail: код ответа не разобран" ;;
      esac ;;
    grant_faceid)
      [ -z "$a1" ] || { echo "fail: команда без аргументов"; return 0; }
      grant_faceid ;;
    faceid_match)   xcrun simctl spawn "$SIM_ID" notifyutil -p com.apple.BiometricKit_Sim.pearl.match >/dev/null 2>&1 && echo ok || echo "fail: notifyutil" ;;
    faceid_nomatch) xcrun simctl spawn "$SIM_ID" notifyutil -p com.apple.BiometricKit_Sim.pearl.nomatch >/dev/null 2>&1 && echo ok || echo "fail: notifyutil" ;;
    background_for)
      case "$a1$a2" in ''|*[!0-9]*) echo "fail: недопустимые аргументы"; return 0 ;; esac
      [ -n "$a2" ] || a2=0
      xcrun simctl launch "$SIM_ID" com.apple.Preferences >/dev/null 2>&1 || { echo "fail: не удалось открыть другое приложение"; return 0; }
      sleep 1.5
      local cur; cur="$(cat "$CTRL/clock_offset" 2>/dev/null)"; [ -n "$cur" ] || cur=0
      echo $((cur + a2)) > "$CTRL/clock_offset"       # часы приложения сдвигаются, пока оно в фоне
      sleep "$a1"
      xcrun simctl launch "$SIM_ID" "$BUNDLE_ID" >/dev/null 2>&1 && echo ok || echo "fail: не удалось вернуть приложение" ;;
    screenshot)
      case "$a1" in ''|*[!a-z0-9_]*) echo "fail: недопустимое имя"; return 0 ;; esac
      mkdir -p "$SCREENS_DIR"
      xcrun simctl io "$SIM_ID" screenshot "$SCREENS_DIR/$a1.png" >/dev/null 2>&1 && echo ok || echo "fail: снимок не сделан" ;;
    *) echo "fail: неизвестная команда" ;;
  esac
}

agent_loop() {
  local f id line ans
  while :; do
    for f in "$CTRL"/req.*; do
      [ -e "$f" ] || continue
      id="${f##*/req.}"
      line="$(cat "$f")"; rm -f "$f"
      ans="$(agent_exec "$line" 2>/dev/null)"
      printf '%s' "$ans" > "$CTRL/res.$id.tmp"; mv "$CTRL/res.$id.tmp" "$CTRL/res.$id"
    done
    sleep 0.3
  done
}

agent_start() { agent_loop & AGENT_PID=$!; }
agent_stop()  { [ -n "$AGENT_PID" ] && kill "$AGENT_PID" 2>/dev/null; wait "$AGENT_PID" 2>/dev/null; AGENT_PID=""; }

# ---------------------------------------------------------------- прогон теста
try_enroll_faceid() {
  xcrun simctl spawn "$SIM_ID" notifyutil -s com.apple.BiometricKit.enrollmentChanged 1 >/dev/null 2>&1
  xcrun simctl spawn "$SIM_ID" notifyutil -p com.apple.BiometricKit.enrollmentChanged >/dev/null 2>&1
}

leaks_in() {
  local f="$1" n
  cat "$T/codes.all" "$T/tokens.all" 2>/dev/null | sort -u | grep -v '^$' > "$T/patterns.tmp"
  n="$(grep -cFf "$T/patterns.tmp" "$f")"
  echo "${n:-0}"
}

# Прогон одного теста. $1 имя прогона, $2 файл теста, $3 режим шрифта (a|max), $4 файл кода слоя 1 или "-", $5 размер шрифта
# Сохраняет до очистки: журнал прогресса (после проверки на код и токен) и, при таймауте слоя, снимок симулятора, если по
# признаку от теста на экране нет кода (признак обновляется сторожем теста раз в секунду; если он устарел или неизвестен, снимок
# не делается).
# Метка слоя в именах сохраняемых файлов: журналы слоёв не перезаписывают друг друга.
layer_label() {
  case "$1" in
    e2e_a) echo l1a ;; e2e_max) echo l1max ;; errors) echo l2 ;; native) echo l3 ;; a11y) echo l5 ;; a11y_dark) echo l5dark ;; *) echo "$1" ;;
  esac
}

# Последние 60 строк вывода flutter drive (если в нём нет кода и токена) в папку снимков: причина падения не теряется при очистке.
save_drive_tail() {
  local name="$1" suffix="$2" f="$T/drive_$1.log" n label
  label="$(layer_label "$name")"
  [ -s "$f" ] || return 0
  n="$(leaks_in "$f")"
  if [ "$n" = "0" ]; then
    mkdir -p "$SCREENS_DIR"
    tail -n 60 "$f" | cut -c1-400 > "$SCREENS_DIR/drive_tail_${label}${suffix}.log"
    echo "    хвост вывода drive сохранён: $SCREENS_DIR/drive_tail_${label}${suffix}.log"
    # Сбой запуска приложения: папка снимков стирается в начале следующего запуска, поэтому для разбора копия (первые 20 и
    # последние 60 строк, с временем сборки и подключения) кладётся в отдельную папку, которую запускатель не очищает.
    case "$suffix" in
      _launch*)
        local keep_file; keep_file="$LAUNCH_KEEP_DIR/$(date '+%Y%m%d_%H%M%S')_${label}${suffix}.log"
        mkdir -p "$LAUNCH_KEEP_DIR" && chmod 700 "$LAUNCH_KEEP_DIR"
        {
          echo "# $(date '+%Y-%m-%d %H:%M:%S') слой $label, запуск $suffix; $(cat "$T/launch_timing_$name" 2>/dev/null)"
          head -n 20 "$f" | cut -c1-400
          echo "# ... (середина вывода пропущена) ..."
          tail -n 60 "$f" | cut -c1-400
        } > "$keep_file"
        chmod 600 "$keep_file" 2>/dev/null
        echo "    копия для разбора сбоев запуска: $LAUNCH_KEEP_DIR (запускатель её не стирает)"
        ;;
    esac
  else
    echo "    drive_tail_${label}${suffix}.log не сохранён: в выводе найден код или токен ($n строк)"
  fi
}

# Время запуска приложения по выводу flutter drive: от начала команды до «Xcode build done» и от него до «Connected to Flutter
# application». Строка печатается после каждого запуска (удачного и нет): по ней подбирается охрана LAUNCH_GUARD_SEC.
print_launch_timing() {
  local t b c total
  t="$(cat "$T/launch_timing_$1" 2>/dev/null)"
  [ -n "$t" ] || return 0
  b="$(printf '%s' "$t" | sed -n 's/.*build=\([0-9-]*\).*/\1/p')"
  c="$(printf '%s' "$t" | sed -n 's/.*connected=\([0-9-]*\).*/\1/p')"
  total="$(printf '%s' "$t" | sed -n 's/.*total=\([0-9]*\).*/\1/p')"
  if [ "$b" != "-" ] && [ "$c" != "-" ]; then
    echo "    INFO запуск приложения ($1, попытка $2): «Xcode build done» через ${b} с от начала, «Connected» через $((c - b)) с после сборки (охрана ${LAUNCH_GUARD_SEC} с)"
  elif [ "$b" != "-" ]; then
    echo "    INFO запуск приложения ($1, попытка $2): «Xcode build done» через ${b} с от начала, «Connected» не появилось (всего ${total} с)"
  elif [ "$c" != "-" ]; then
    echo "    INFO запуск приложения ($1, попытка $2): строки «Xcode build done» не было, «Connected» через ${c} с от начала"
  else
    echo "    INFO запуск приложения ($1, попытка $2): ни «Xcode build done», ни «Connected» в выводе не было (всего ${total} с)"
  fi
}

# Процессы ЭТОГО запуска (по уникальному каталогу CTRL_DIR в командной строке), оставшиеся после прогона drive.
drive_leftovers() { pgrep -f -- "CTRL_DIR=$CTRL" 2>/dev/null | wc -l | tr -d ' '; }
# Завершает их (TERM, затем KILL) и возвращает 0, если не осталось ни одного. Чужие процессы flutter и xcodebuild не трогаются.
cleanup_drive_processes() {
  local i
  for i in 1 2 3 4 5 6; do
    [ "$(drive_leftovers)" = "0" ] && return 0
    if [ "$i" -le 3 ]; then pkill -TERM -f -- "CTRL_DIR=$CTRL" 2>/dev/null; else pkill -KILL -f -- "CTRL_DIR=$CTRL" 2>/dev/null; fi
    sleep 1
  done
  [ "$(drive_leftovers)" = "0" ]
}

save_failure_artifacts() {
  local name="$1" rc="$2" n st label
  label="$(layer_label "$name")"
  mkdir -p "$SCREENS_DIR"
  n="$(leaks_in "$CTRL/progress.log")"
  if [ "$n" = "0" ]; then
    { echo "# прогон $name, код возврата $rc, $(date '+%H:%M:%S')"; cat "$CTRL/progress.log"; } > "$SCREENS_DIR/last_progress_${label}.log"
    echo "    журнал прогресса сохранён: $SCREENS_DIR/last_progress_${label}.log"
  else
    echo "    last_progress_${label}.log не сохранён: в журнале найден код или токен ($n строк)"
  fi
  if [ "$rc" = "124" ]; then
    st="$(cat "$CTRL/screen_state" 2>/dev/null)"
    # признак переписывается тестом раз в секунду: старше 5 с (тест завис или уже завершён) считается неизвестным
    local mt now age
    mt="$(stat -f %m "$CTRL/screen_state" 2>/dev/null)"; now="$(date +%s)"
    age=$(( now - ${mt:-0} ))
    if [ -n "$mt" ] && [ "$age" -gt 5 ]; then st="устарел (${age} с)"; fi
    if [ "$st" = "clear" ]; then
      xcrun simctl io "$SIM_ID" screenshot "$SCREENS_DIR/timeout_$name.png" >/dev/null 2>&1 \
        && echo "    снимок симулятора при таймауте: $SCREENS_DIR/timeout_$name.png"
    else
      echo "    снимок при таймауте не сделан: на экране код или состояние экрана неизвестно (${st:-нет признака})"
    fi
  fi
}

run_drive() {
  local name="$1" target="$2" mode="$3" codefile="$4" font="$5"
  local attempt=0 rc reason
  while :; do
    : > "$CTRL/progress.log"; echo 0 > "$CTRL/clock_offset"; rm -f "$CTRL"/req.* "$CTRL"/res.*
    rm -f "$CTRL/screen_state" "$T/drive_$name.log" "$T/launch_reason_$name" "$T/launch_timing_$name"
    xcrun simctl ui "$SIM_ID" content_size "$font" >/dev/null 2>&1
    # перед прогоном завершаем приложение и программы, которые мы запускали (Настройки, Safari)
    local app
    for app in "$BUNDLE_ID" com.apple.Preferences com.apple.mobilesafari; do
      xcrun simctl terminate "$SIM_ID" "$app" >/dev/null 2>&1
    done
    sleep 1
    xcrun simctl uninstall "$SIM_ID" "$BUNDLE_ID" >/dev/null 2>&1
    : > "$T/golden_$name.txt"
    agent_start
    ( cd "$REPO/app" && env SCREENS_DIR="$SCREENS_DIR" GOLDEN_MODE="$GOLDEN_MODE_ARG" GOLDEN_DIR="$GOLDEN_RUN_DIR" \
        GOLDEN_REPORT="$T/golden_$name.txt" \
        python3 "$HERE/tools/run_timeout.py" "$TIMEOUT_SEC" "$T/drive_$name.log" \
        --launch-guard "$LAUNCH_GUARD_SEC" --build-fallback "$LAUNCH_NOBUILD_SEC" --progress "$CTRL/progress.log" --reason-file "$T/launch_reason_$name" --timing-file "$T/launch_timing_$name" -- \
        flutter drive --no-pub --driver=test_driver/integration_test.dart --target="integration_test/$target" -d "$SIM_ID" \
        --dart-define=CTRL_DIR="$CTRL" --dart-define=REFERENCE_FILE="$T/ref.json" --dart-define=SCALE_MODE="$mode" \
        --dart-define=CODE_FILE="$codefile" )
    rc=$?
    agent_stop
    print_launch_timing "$name" "$((attempt + 1))"
    # Повтор только при сбое запуска (код 126) и только пока тест не стартовал: в журнале прогресса нет ни одной строки.
    # Упавший тест не повторяется никогда.
    [ "$rc" = "126" ] || break
    reason="$(head -n 1 "$T/launch_reason_$name" 2>/dev/null)"
    [ -s "$CTRL/progress.log" ] && break
    save_drive_tail "$name" "_launch$((attempt + 1))"
    if [ "$attempt" -ge "$MAX_LAUNCH_RETRIES" ]; then
      echo "    приложение не запустилось и после $MAX_LAUNCH_RETRIES повторов (причина: ${reason:-не указана})"
      break
    fi
    if ! cleanup_drive_processes; then
      echo "    после сбоя запуска остались зависшие процессы этого запуска, повтор не делается"
      break
    fi
    attempt=$((attempt + 1)); LAUNCH_TOTAL=$((LAUNCH_TOTAL + 1)); LAUNCH_LAYER=$((LAUNCH_LAYER + 1))
    echo "    WARN повторный запуск из-за сбоя запуска приложения (причина: ${reason:-не указана}), повтор $attempt из $MAX_LAUNCH_RETRIES"
    sleep 5
  done
  cleanup_drive_processes >/dev/null 2>&1
  cp "$CTRL/progress.log" "$T/progress_$name.log" 2>/dev/null
  # Пустой снимок (приложение не рисовало кадры) — отказ прогона, даже если тест сам не упал
  local blank; blank="$(grep '^BLANK' "$T/golden_$name.txt" 2>/dev/null | head -n 1)"
  if [ -n "$blank" ]; then
    printf 'FAIL %s\n' "${blank#BLANK }" >> "$T/progress_$name.log"
    [ "$rc" = "0" ] && rc=3
  fi
  if [ "$rc" != "0" ]; then save_failure_artifacts "$name" "$rc"; save_drive_tail "$name" ""; fi
  return $rc
}

# Строки прогресса прогона (без секретов) и хвост вывода при падении, если в выводе нет кода и токена.
show_progress() { [ -s "$T/progress_$1.log" ] && sed 's/^/        /' "$T/progress_$1.log" | cut -c1-2500; }
show_failure() {
  local n; n="$(leaks_in "$T/drive_$1.log")"
  if [ "$n" = "0" ]; then
    echo "        --- последние строки вывода (проверено: кода и токена в нём нет) ---"
    tail -n 40 "$T/drive_$1.log" | cut -c1-400 | sed 's/^/        /'
  else
    echo "        в выводе найден код или токен ($n строк): вывод не печатаю"
  fi
}
last_fail() { grep -E '^(FAIL)' "$T/progress_$1.log" 2>/dev/null | tail -n 1 | cut -c1-200; }
drive_reason() {
  # $1 имя прогона, $2 код возврата
  case "$2" in
    0) echo "" ;;
    124) echo "превышено время ($LAYER_TIMEOUT_MIN мин), прогон остановлен" ;;
    125) echo "не удалось запустить flutter drive" ;;
    126) echo "приложение не запустилось (flutter drive не подключился; причина и повторы выше), тест не стартовал" ;;
    *) local lf; lf="$(last_fail "$1")"; [ -n "$lf" ] && echo "$lf" || echo "тест упал (код $2), см. вывод" ;;
  esac
}

# Отзывает активные токены демо-клиента, появившиеся после снимка; печатает их число.
revoke_new_tokens() {
  local id n=0
  for id in $(new_token_ids); do
    "$T/tokens" revoke "$id" >/dev/null 2>&1 && n=$((n + 1))
  done
  echo "$n"
}

# Слой 1, дополнение: «Налоги» второго выдуманного демо-клиента на УСН «доходы» (income_tax_test.dart, масштаб 1.0). Эталон — ответ
# /v1/tax/overview этого клиента (свой код и токен, сразу отзывается через logout), приложение входит другим кодом. Возврат: 0 прошёл,
# 99 пропущен (DEMO_INCOME_CLIENT_ID не задан), иначе упал (причина в INCOME_WHY). Запросы этого шага в счётчики слоя 1 не входят: они
# сняты до него. Подписка выставляется только клиенту, id которого подтвердил issuecode для DEMO_INCOME_CLIENT_ID.
INCOME_WHY=""
income_layer() {
  INCOME_WHY=""
  if [ -z "$INCOME_CLIENT_ID" ]; then
    echo "    УСН «доходы» (второй демо-клиент): пропущено, в demo_client.env нет DEMO_INCOME_CLIENT_ID (создать клиента: cd backend && go run ./cmd/seeddemo --income-client)"
    return 99
  fi
  income_take_snapshot || { INCOME_WHY="не удалось снять снимок токенов второго демо-клиента (tokens завершился с ошибкой: клиента нет в базе?)"; echo "    $INCOME_WHY"; return 1; }
  issue_income_code_to "$T/code_income_ref" || { INCOME_WHY="не выдан код второму демо-клиенту (id не тот или клиента нет)"; echo "    $INCOME_WHY"; return 1; }
  exchange_to_header "$T/code_income_ref" "$T/hdr_income" || { rm -f "$T/code_income_ref"; INCOME_WHY="обмен кода второго демо-клиента на токен не удался"; echo "    $INCOME_WHY"; return 1; }
  rm -f "$T/code_income_ref"
  set_demo_subscription "$(msk_date +30d)" "$T/income_client_id" \
    || { rm -f "$T/hdr_income"; INCOME_WHY="не удалось выставить подписку второму демо-клиенту (subscription set)"; echo "    $INCOME_WHY"; return 1; }
  local k
  k="$(curl -s -m 15 -o "$T/facts_tax_income.json" -w '%{http_code}' -H @"$T/hdr_income" "$BASE/v1/tax/overview")"
  curl -s -m 15 -X POST -o /dev/null -H @"$T/hdr_income" "$BASE/v1/auth/logout"
  rm -f "$T/hdr_income"
  if [ "$k" != "200" ]; then INCOME_WHY="«Налоги» второго демо-клиента: код ответа $k вместо 200"; echo "    $INCOME_WHY"; return 1; fi
  python3 -I - "$T/facts_tax_income.json" <<'PY' || { INCOME_WHY="ответ «Налогов» второго демо-клиента не режим «доходы» или без периодов с суммой"; echo "    $INCOME_WHY"; return 1; }
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    assert d["profile"]["regime"] == "usn_income" and d["profile"]["min_tax_bps"] == 0
    assert any(q["status"] != "future" for q in d["quarters"])
except Exception:
    sys.exit(1)
PY
  issue_income_code_to "$T/code_income" || { INCOME_WHY="не выдан второй код второму демо-клиенту"; echo "    $INCOME_WHY"; return 1; }
  run_drive e2e_income income_tax_test.dart income "$T/code_income" large; local rc=$?
  show_progress e2e_income
  local left; left="$(income_revoke_new)"
  if [ "$rc" != "0" ]; then
    INCOME_WHY="второй демо-клиент (УСН «доходы»): $(drive_reason e2e_income "$rc")"
    echo "    прогон УСН «доходы»: УПАЛ ($(drive_reason e2e_income "$rc"))"; show_failure e2e_income
    return 1
  fi
  if [ "$left" != "0" ]; then
    INCOME_WHY="второй демо-клиент: после «Выйти» остались активные токены ($left), «Выйти» не отозвал токен приложения"
    echo "    $INCOME_WHY"; return 1
  fi
  echo "    прогон УСН «доходы» (второй демо-клиент): прошёл, после «Выйти» новых активных токенов нет"
  return 0
}

# Слой 1, дополнение: третий выдуманный демо-клиент с продажами баз магазинов (sales_stores_test.dart, масштаб 1.0): «Магазины» и карточка
# магазина в режиме продаж («Данные до …», только выручка и валовая прибыль), находки сверок продаж в «Контроле» и проверки в «Качестве данных».
# Эталон — ответы API этого клиента (свой код и токен, сразу отзывается через logout), приложение входит другим кодом. Возврат: 0 прошёл, 99
# пропущен (DEMO_SALES_CLIENT_ID не задан), иначе упал (причина в SALES_WHY). Запросы этого шага в счётчики слоя 1 не входят: они сняты до него.
# Подписка выставляется только клиенту, id которого подтвердил issuecode для DEMO_SALES_CLIENT_ID.
SALES_WHY=""
sales_layer() {
  SALES_WHY=""
  if [ -z "$SALES_CLIENT_ID" ]; then
    echo "    продажи баз магазинов (третий демо-клиент): пропущено, в demo_client.env нет DEMO_SALES_CLIENT_ID (создать клиента: cd backend && go run ./cmd/seeddemo --sales-client)"
    return 99
  fi
  sales_take_snapshot || { SALES_WHY="не удалось снять снимок токенов третьего демо-клиента (tokens завершился с ошибкой: клиента нет в базе?)"; echo "    $SALES_WHY"; return 1; }
  issue_sales_code_to "$T/code_sales_ref" || { SALES_WHY="не выдан код третьему демо-клиенту (id не тот или клиента нет)"; echo "    $SALES_WHY"; return 1; }
  exchange_to_header "$T/code_sales_ref" "$T/hdr_sales" || { rm -f "$T/code_sales_ref"; SALES_WHY="обмен кода третьего демо-клиента на токен не удался"; echo "    $SALES_WHY"; return 1; }
  rm -f "$T/code_sales_ref"
  set_demo_subscription "$(msk_date +30d)" "$T/sales_client_id" \
    || { rm -f "$T/hdr_sales"; SALES_WHY="не удалось выставить подписку третьему демо-клиенту (subscription set)"; echo "    $SALES_WHY"; return 1; }
  local k1 k2 k3 k4 sid nf i fk
  k1="$(curl -s -m 15 -o "$T/facts_sales_overview.json" -w '%{http_code}' -H @"$T/hdr_sales" "$BASE/v1/stores/overview?range=year")"
  k2="$(curl -s -m 15 -o "$T/facts_sales_findings.json" -w '%{http_code}' -H @"$T/hdr_sales" "$BASE/v1/control/findings")"
  k3="$(curl -s -m 15 -o "$T/facts_sales_quality.json" -w '%{http_code}' -H @"$T/hdr_sales" "$BASE/v1/control/quality")"
  sid="$(python3 -I - "$T/facts_sales_overview.json" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    rows = [r for r in d["stores"] if r.get("data_until")]
    print(rows[0]["id"] if d.get("method") == "sales" and rows else "")
except Exception:
    print("")
PY
)"
  k4="000"
  if [ -n "$sid" ]; then
    k4="$(curl -s -m 15 -o "$T/facts_sales_store.json" -w '%{http_code}' -H @"$T/hdr_sales" "$BASE/v1/stores/store?id=$sid&range=year")"
  fi
  # находки сверок продаж целиком: ключ берётся из списка и уходит в запрос закодированным (в ключе есть «|»)
  nf=0
  for fk in $(python3 -I - "$T/facts_sales_findings.json" <<'PY'
import json, sys, urllib.parse
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    for f in [f for f in d["findings"] if f["id"].startswith("sales_")][:6]:
        print(urllib.parse.quote(f["key"], safe=""))
except Exception:
    pass
PY
  ); do
    nf=$((nf + 1))
    [ "$(curl -s -m 15 -o "$T/facts_sales_finding_$nf.json" -w '%{http_code}' -H @"$T/hdr_sales" "$BASE/v1/control/finding?key=$fk")" = "200" ] || k4="bad"
  done
  curl -s -m 15 -X POST -o /dev/null -H @"$T/hdr_sales" "$BASE/v1/auth/logout"
  rm -f "$T/hdr_sales"
  echo "    продажи баз магазинов: коды ответов API: магазины $k1, находки $k2, качество данных $k3, карточка $k4; находок сверок продаж $nf"
  if [ "$k1$k2$k3$k4" != "200200200200" ] || [ "$nf" = "0" ]; then
    SALES_WHY="ответы третьего демо-клиента не 200, нет магазина с «Данные до …» или нет находок сверок продаж (создать клиента: seeddemo --sales-client)"; echo "    $SALES_WHY"; return 1
  fi
  issue_sales_code_to "$T/code_sales" || { SALES_WHY="не выдан второй код третьему демо-клиенту"; echo "    $SALES_WHY"; return 1; }
  run_drive e2e_sales sales_stores_test.dart sales "$T/code_sales" large; local rc=$?
  show_progress e2e_sales
  local left; left="$(sales_revoke_new)"
  if [ "$rc" != "0" ]; then
    SALES_WHY="третий демо-клиент (продажи баз магазинов): $(drive_reason e2e_sales "$rc")"
    echo "    прогон продаж баз магазинов: УПАЛ ($(drive_reason e2e_sales "$rc"))"; show_failure e2e_sales
    return 1
  fi
  if [ "$left" != "0" ]; then
    SALES_WHY="третий демо-клиент: после «Выйти» остались активные токены ($left), «Выйти» не отозвал токен приложения"
    echo "    $SALES_WHY"; return 1
  fi
  echo "    прогон продаж баз магазинов (третий демо-клиент): прошёл, после «Выйти» новых активных токенов нет"
  return 0
}

cleanup() {
  say "Очистка"
  agent_stop 2>/dev/null
  cd "$REPO/backend" 2>/dev/null || true     # tokens читает .env из текущего каталога
  if [ "$BEFORE_TAKEN" != "1" ]; then
    echo "    снимок токенов и кодов до запуска не сделан: ничего не отзываю"
  elif [ -x "$T/tokens" ]; then
    local id
    for id in $(new_token_ids); do
      "$T/tokens" revoke "$id" >/dev/null 2>&1 && echo "    отозван токен $id"
    done
    for id in $(new_code_ids); do
      "$T/tokens" revoke-code "$id" >/dev/null 2>&1 && echo "    отозван неиспользованный код $id"
    done
  fi
  # второй демо-клиент (УСН «доходы»): его токены и неиспользованные коды, появившиеся после снимка, отзываются так же
  if [ "$INCOME_TAKEN" = "1" ] && [ -x "$T/tokens" ]; then
    local iid
    for iid in $(income_new_token_ids); do "$T/tokens" revoke "$iid" >/dev/null 2>&1 && echo "    отозван токен второго демо-клиента $iid"; done
    for iid in $(income_new_code_ids); do "$T/tokens" revoke-code "$iid" >/dev/null 2>&1 && echo "    отозван неиспользованный код второго демо-клиента $iid"; done
  fi
  # третий демо-клиент (продажи баз магазинов): так же
  if [ "$SALES_TAKEN" = "1" ] && [ -x "$T/tokens" ]; then
    local sid2
    for sid2 in $(sales_new_token_ids); do "$T/tokens" revoke "$sid2" >/dev/null 2>&1 && echo "    отозван токен третьего демо-клиента $sid2"; done
    for sid2 in $(sales_new_code_ids); do "$T/tokens" revoke-code "$sid2" >/dev/null 2>&1 && echo "    отозван неиспользованный код третьего демо-клиента $sid2"; done
  fi
  # Подписка демо-клиента возвращается всегда, если сценарий её просрочил и не вернул (иначе следующие слои и ручные
  # проверки упёрлись бы в «Оплата истекла»); пишется тот же демо-клиент той же командой.
  if [ -f "$T/sub_expired" ] && [ -x "$T/subscription" ]; then
    set_demo_subscription "$(msk_date +30d)" >/dev/null 2>&1 \
      && echo "    подписка демо-клиента возвращена (оплачено до +30 дней)" \
      || echo "    ВНИМАНИЕ: не удалось вернуть подписку демо-клиента: bash не смог выполнить subscription set; выставьте вручную (subscription show/set)"
  fi
  local pid; pid="$(cat "$T/server.pid" 2>/dev/null)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then stop_server; echo "    сервер остановлен"; fi
  if [ -n "$SIM_ID" ] && [ -n "$ORIG_CONTENT_SIZE" ]; then
    xcrun simctl ui "$SIM_ID" content_size "$ORIG_CONTENT_SIZE" >/dev/null 2>&1 && echo "    размер шрифта симулятора возвращён: $ORIG_CONTENT_SIZE"
  fi
  # Тема симулятора: проход слоя 5 в тёмной теме мог быть прерван, поэтому светлая возвращается всегда (xcrun simctl ui, не файлы симулятора)
  if [ -n "$SIM_ID" ] && [ "${APPEARANCE_TOUCHED:-0}" = "1" ]; then
    xcrun simctl ui "$SIM_ID" appearance light >/dev/null 2>&1 && echo "    тема симулятора возвращена: light"
  fi
  [ -n "$SIM_ID" ] && xcrun simctl terminate "$SIM_ID" "$BUNDLE_ID" >/dev/null 2>&1
  tcc_cleanup
  rm -rf "$T"
  echo "    временные файлы удалены; снимки (если делались): $SCREENS_DIR"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# ================================================================ 0. Проверки перед началом
say "0. Проверки перед началом (слои: $LAYERS$( [ "$UPDATE_GOLDENS" = "1" ] && echo ', принятие эталонов' ))"
cd "$REPO" || exit 1
git log -1 --oneline
if lsof -iTCP:8080 -sTCP:LISTEN >/dev/null 2>&1; then echo "    порт 8080 занят, остановите то, что его слушает"; exit 1; fi
if ! docker compose --env-file backend/.env ps --services --status running 2>/dev/null | grep -qx db; then
  echo "    контейнер базы не запущен (docker compose --env-file backend/.env ps)"; exit 1
fi
if ! grep -q 'func OtherText' backend/internal/insights/text.go; then
  echo "    в коде нет OtherText: эталон был бы без оговорок в others"; exit 1
fi
SIM_ID="$SIM_PINNED"
if [ "$SIM_ID" = "$SIM_OWNER" ]; then echo "    SIM_PINNED совпадает с симулятором владельца ($SIM_OWNER): там идёт его ручной flutter run, остановка"; exit 1; fi
python3 "$HERE/tools/preflight_sim.py" --sim "$SIM_ID" --owner "$SIM_OWNER" --port 8080 --min-free-gb "$MIN_FREE_GB" || { echo "    проверки перед прогоном не пройдены, остановка"; exit 1; }
echo "    симулятор: $(xcrun simctl list devices available | grep -F "$SIM_ID" | sed 's/^ *//')"
echo "    среда выполнения: $(xcrun simctl list devices available | awk -v id="$SIM_ID" '/^-- /{rt=$0} index($0,id){print rt; exit}')"
if [ "$CHECK_ONLY" = "1" ]; then echo "    проверки пройдены; прогон не запускался (--check)"; exit 0; fi

# ================================================================ 1. Сборка
say "1. Сборка сервера и команд"
cd "$REPO/backend" || exit 1
( go build -o "$T/server" . && go build -o "$T/issuecode" ./cmd/issuecode && go build -o "$T/tokens" ./cmd/tokens && go build -o "$T/subscription" ./cmd/subscription && go build -o "$T/chartref" ./cmd/chartref ) || exit 1
take_snapshot || { echo "    не удалось снять снимок токенов и кодов (tokens завершился с ошибкой), остановка"; exit 1; }
active_now="$(printf '%s\n' "$BEFORE_TOKENS" | wc -w | tr -d ' ')"
echo "    активных токенов у демо-клиента до запуска: $active_now (допустимо не больше $ACTIVE_BEFORE_MAX: лимит сервера 10)"
if [ "$active_now" -gt "$ACTIVE_BEFORE_MAX" ]; then echo "    слишком много активных токенов (до 8Г запускатель их не считал и не отзывал, за прошлые прогоны могло накопиться): cd backend && go run ./cmd/tokens list --client <id из demo_client.env>, затем tokens revoke <id токена> на лишние, и запустите заново"; exit 1; fi

# ================================================================ 2. Сервер и эталон
say "2. Сервер на 127.0.0.1:8080 без LLM и эталон"
start_server || { echo "    сервер не поднялся"; exit 1; }
grep -qF 'LLM: режим «только шаблоны»' "$SERVER_LOG" && echo "    LLM выключен (режим «только шаблоны»)" || { echo "    LLM НЕ выключен, остановка"; exit 1; }
grep -qF 'сервер слушает 127.0.0.1:8080 (только этот компьютер)' "$SERVER_LOG" && echo "    слушает только 127.0.0.1:8080" || { echo "    сервер слушает не 127.0.0.1:8080, остановка"; exit 1; }
grep -qF 'доступен не только с этого компьютера' "$SERVER_LOG" && { echo "    сервер предупреждает о доступе извне, остановка"; exit 1; }
fetch_reference_to "$T/ref.json" || { echo "    эталон не получен, остановка"; exit 1; }

# ================================================================ 3. Симулятор
say "3. Симулятор: перезагрузка"
# Перезагрузка закрывает системные окна прошлых прогонов (например, вопрос о разрешении Face ID переживает закрытие приложения).
# Это shutdown и boot, данные не стираются; erase только с --fresh-sim.
echo "    перезагрузка симулятора (shutdown, boot); данные не стираются"
xcrun simctl shutdown "$SIM_ID" 2>/dev/null
for _ in $(seq 1 40); do
  xcrun simctl list devices 2>/dev/null | grep -F "$SIM_ID" | grep -q 'Shutdown' && break
  sleep 0.5
done
if [ "$FRESH_SIM" = "1" ]; then
  echo "    --fresh-sim: стирание симулятора (erase), затем запуск с нуля"
  xcrun simctl erase "$SIM_ID" || { echo "    erase не удался, остановка"; exit 1; }
fi
xcrun simctl boot "$SIM_ID" 2>/dev/null
python3 "$HERE/tools/run_timeout.py" 180 "$T/bootstatus.log" -- xcrun simctl bootstatus "$SIM_ID" -b
if [ $? -ne 0 ]; then echo "    симулятор не загрузился за 180 с (bootstatus), остановка"; exit 1; fi
echo "    симулятор загружен"
open -a Simulator >/dev/null 2>&1 || true   # на Xcode 27 приложения «Simulator» нет, окно симулятора не нужно
sleep 3
ORIG_CONTENT_SIZE="$(xcrun simctl ui "$SIM_ID" content_size 2>/dev/null)"
# Тема симулятора: все слои идут в светлой теме, тёмная ставится только на проход слоя 5 (run_simple_layer, проход dark).
# Метка выставляется ДО первой смены, чтобы очистка вернула светлую и при прерывании.
APPEARANCE_TOUCHED=1
xcrun simctl ui "$SIM_ID" appearance light >/dev/null 2>&1 || echo "    не удалось поставить светлую тему симулятора (xcrun simctl ui appearance light)"
try_enroll_faceid
if [ "$FRESH_SIM" = "1" ]; then
  echo "    после erase Face ID включался заново; значение notifyutil -g com.apple.BiometricKit.enrollmentChanged = $(xcrun simctl spawn "$SIM_ID" notifyutil -g com.apple.BiometricKit.enrollmentChanged 2>/dev/null | awk '{print $NF}') (это установленное нами значение; принял ли симулятор включение, покажет первый вход в тесте)"
fi
echo "    Face ID: попытка включить сделана. Если тест остановится словами «не включён Face ID», включите вручную:"
echo "    Device Hub, меню Device/Controls → Face ID → Enrolled, и запустите скрипт заново."
rm -rf "$SCREENS_DIR"; mkdir -p "$SCREENS_DIR"

# ================================================================ Разрешение Face ID для приложения (нужно слою 3)
FACEID_NOTE=""
if [ "$WANT3" = "1" ]; then
  say "Шаг: Face ID разрешён"
  echo "    Разрешение Face ID выдаёт сам слой 3 командой хоста grant_faceid (правка TCC.db этого симулятора, резервная копия в каталоге запуска,"
  echo "    в конце строка удаляется, если её не было до запуска). Результат (чтение строки обратно) и поведение (окно биометрии появилось,"
  echo "    «match» его закрыл) видны в строках слоя 3 ниже."
fi

# ================================================================ Слой 1 (и зависимость слоя 4)
if [ "$RUN1" = "1" ]; then
  say "Слой 1: сквозной (прогон A: обычный шрифт, масштабы 1.0 и 2.0; прогон B: максимальный шрифт)"
  issue_code_to "$T/code_a"   || { echo "    не выдан код"; exit 1; }
  issue_code_to "$T/code_max" || { echo "    не выдан код"; exit 1; }
  INS0="$(count_requests /v1/assistant/daily-insight)"; BAL0="$(count_requests /v1/reports/balance)"; DL0="$(count_requests /v1/reports/deadlines)"
  CHAT0="$(count_requests /v1/assistant/chat)"; CHATOK0="$(count_chat_ok)"
  CH_METRICS="balance cashflow expenses_by_category receivables_aging payments_30d receivables_debtors"
  for m in $CH_METRICS; do eval "CH0_$m=\"\$(count_chart_metric $m)\""; done
  run_drive e2e_a app_flow_test.dart a "$T/code_a" large; RC_A=$?
  show_progress e2e_a
  [ "$RC_A" = "0" ] && echo "    прогон A: прошёл" || { echo "    прогон A: УПАЛ ($(drive_reason e2e_a "$RC_A"))"; show_failure e2e_a; }
  run_drive e2e_max app_flow_test.dart max "$T/code_max" "$MAX_FONT"; RC_B=$?
  show_progress e2e_max
  [ "$RC_B" = "0" ] && echo "    прогон B: прошёл" || { echo "    прогон B: УПАЛ ($(drive_reason e2e_max "$RC_B"))"; show_failure e2e_max; }
  INS1="$(count_requests /v1/assistant/daily-insight)"; BAL1="$(count_requests /v1/reports/balance)"; DL1="$(count_requests /v1/reports/deadlines)"
  d_ins=$((INS1 - INS0)); d_bal=$((BAL1 - BAL0)); d_dl=$((DL1 - DL0))
  d_chat=$(( $(count_requests /v1/assistant/chat) - CHAT0 )); d_chat_ok=$(( $(count_chat_ok) - CHATOK0 ))
  # графики: запросов по каждой метрике за оба прогона (ожидается: balance и cashflow — открытие и переключения периода, остальные — открытие)
  CH_GOT=""; CH_BAD=""
  for m in $CH_METRICS; do
    eval "c0=\$CH0_$m"
    got=$(( $(count_chart_metric "$m") - c0 ))
    case "$m" in balance) want=$LAYER1_CHARTS_PERIODIC ;; cashflow) want=$LAYER1_CHARTS_CASHFLOW ;; expenses_by_category) want=$LAYER1_CHARTS_EXPENSES_FILTERED ;; receivables_debtors) want=0 ;; *) want=$LAYER1_CHARTS_STATIC ;; esac
    CH_GOT="$CH_GOT $m=$got/$want"
    [ "$got" = "$want" ] || CH_BAD="$CH_BAD $m"
  done
  # «Выйти» должен был отозвать токены приложения: проверка сразу после слоя 1, до любого отзыва
  LEFT1="$(revoke_new_tokens)"
  if [ "$LEFT1" = "0" ]; then
    echo "    после «Выйти» новых активных токенов нет (в tokens list они не активны)"
  else
    echo "    ВНИМАНИЕ: после слоя 1 остались активные токены: $LEFT1 (отозваны запускателем)"
  fi
  # Слой 1 успешен, только если оба прогона зелёные, токены отозваны и число запросов сошлось; от этого зависит принятие эталонов.
  L1_PASS=0; L1_WHY=""
  if [ "$RC_A" != "0" ] || [ "$RC_B" != "0" ]; then
    L1_WHY="A: $(drive_reason e2e_a "$RC_A") | B: $(drive_reason e2e_max "$RC_B")"
    echo "    запросов за прогоны: карточка $d_ins, баланс $d_bal (проверка «ровно ${LAYER1_EXPECTED} и ${LAYER1_EXPECTED}» не применима: прогон упал, не все шаги выполнены)"
  elif [ "$LEFT1" != "0" ]; then
    L1_WHY="после «Выйти» остались активные токены: $LEFT1 (токен не отозван)"
    echo "    запросов за оба прогона: карточка $d_ins, баланс $d_bal (ожидается ровно $LAYER1_EXPECTED и $LAYER1_EXPECTED: три входа и два обновления)"
  elif [ "$d_ins" != "$LAYER1_EXPECTED" ] || [ "$d_bal" != "$LAYER1_EXPECTED" ]; then
    L1_WHY="число запросов: карточка $d_ins, баланс $d_bal вместо $LAYER1_EXPECTED и $LAYER1_EXPECTED (обновление не сработало или лишние запросы)"
    echo "    запросов за оба прогона: карточка $d_ins, баланс $d_bal (ожидается ровно $LAYER1_EXPECTED и $LAYER1_EXPECTED: три входа и два обновления)"
  elif [ "$d_dl" != "$LAYER1_DEADLINES" ]; then
    L1_WHY="число запросов «Сроков»: $d_dl вместо $LAYER1_DEADLINES (вкладка грузится заново при возврате или не грузится)"
    echo "    запросов «Сроков» за оба прогона: $d_dl (ожидается ровно $LAYER1_DEADLINES: по одному на вход)"
  elif [ "$d_chat" != "$LAYER1_CHAT" ] || [ "$d_chat_ok" != "$LAYER1_CHAT" ]; then
    L1_WHY="число вопросов к чату: $d_chat (с ответом 200: $d_chat_ok) вместо $LAYER1_CHAT (вопрос не ушёл, ушёл лишний или ответ не 200)"
    echo "    вопросов к чату за оба прогона: $d_chat, с ответом 200: $d_chat_ok (ожидается ровно $LAYER1_CHAT и $LAYER1_CHAT)"
  elif [ -n "$CH_BAD" ]; then
    L1_WHY="число запросов графиков (получено/ожидалось):$CH_GOT; не сошлось:$CH_BAD (вкладка грузится заново при возврате, период переключается не так или не открывалась)"
    echo "    запросов графиков за оба прогона (получено/ожидалось):$CH_GOT; не сошлось:$CH_BAD"
  else
    L1_PASS=1
    echo "    запросов за оба прогона: карточка $d_ins, баланс $d_bal (ожидается ровно $LAYER1_EXPECTED и $LAYER1_EXPECTED: три входа и два обновления); «Сроки» $d_dl (ожидается $LAYER1_DEADLINES: по одному на вход)"
    echo "    вопросов к чату за оба прогона: $d_chat, с ответом 200: $d_chat_ok (ожидается ровно $LAYER1_CHAT: чип и вопрос набором при 1.0, вопрос набором при 2.0, чип и вопрос набором при максимуме)"
    echo "    запросов графиков за оба прогона (получено/ожидалось):$CH_GOT: открытие вкладки на вход по одному на метрику (остаток и метрика детали по правилу карточки «Обзора» грузит «Обзор», вкладка их не повторяет), balance и cashflow ещё по одному на каждое из $LAYER1_CHART_SWITCHES переключений периода, expenses_by_category ещё $LAYER1_CHART_DETAIL_REQUESTS (прошлый месяц в детали расходов), cashflow ещё по одному и expenses_by_category по два на каждую из $LAYER1_FILTER_CHANGES смен набора магазинов, receivables_debtors 0 (контракт отдельно проверен при получении эталона); остальные детали запросов не дают"
  fi
  # второй демо-клиент на УСН «доходы»: свой вход и «Налоги»; идёт после проверки счётчиков выше (запросы этого шага в них не входят)
  INCOME_NOTE=""
  if [ "$L1_PASS" = "1" ]; then
    income_layer; INC_RC=$?
    case "$INC_RC" in
      0)  INCOME_NOTE="; «Налоги» на УСН «доходы» (второй демо-клиент) прошли" ;;
      99) INCOME_NOTE="; «Налоги» на УСН «доходы»: ПРОПУЩЕНО, нет DEMO_INCOME_CLIENT_ID" ;;
      *)  L1_PASS=0; L1_WHY="$INCOME_WHY" ;;
    esac
  fi
  # третий демо-клиент с продажами баз магазинов: после «доходов», по тому же правилу (идёт только если счётчики сошлись)
  SALES_NOTE=""
  if [ "$L1_PASS" = "1" ]; then
    sales_layer; SAL_RC=$?
    case "$SAL_RC" in
      0)  SALES_NOTE="; «Магазины», «Контроль» и «Качество данных» по продажам баз (третий демо-клиент) прошли" ;;
      99) SALES_NOTE="; продажи баз магазинов: ПРОПУЩЕНО, нет DEMO_SALES_CLIENT_ID" ;;
      *)  L1_PASS=0; L1_WHY="$SALES_WHY" ;;
    esac
  fi
  if [ "$WANT1" = "1" ]; then
    if [ "$L1_PASS" = "1" ]; then
      set_result 1 "прошёл" "обычный шрифт (1.0 и 2.0) и максимальный; запросов карточки и баланса по $LAYER1_EXPECTED, «Сроков» $LAYER1_DEADLINES, вопросов к чату $LAYER1_CHAT, графиков по метрикам$CH_GOT$INCOME_NOTE$SALES_NOTE"
    else
      set_result 1 "УПАЛ" "$L1_WHY"
    fi
  fi
fi

# ================================================================ Слой 4: эталоны
if [ "$WANT4" = "1" ]; then
  say "Слой 4: эталоны снимков"
  if [ "$RUN1" != "1" ]; then
    set_result 4 "пропущен" "нет снимков слоя 1"
  elif [ "$UPDATE_GOLDENS" = "1" ] && [ "${L1_PASS:-0}" != "1" ]; then
    set_result 4 "УПАЛ" "эталоны НЕ приняты: слой 1 упал или не запускался (${L1_WHY:-слой 1 не выполнен}); снимки берутся только из успешного прогона, integration_test/goldens не изменён"
  elif [ "$RC_A" != "0" ] && [ "$RC_B" != "0" ]; then
    set_result 4 "пропущен" "слой 1 упал, снимков для сравнения нет"
  else
    cat "$T/golden_e2e_a.txt" "$T/golden_e2e_max.txt" 2>/dev/null | sed 's/^/        /'
    n_ok="$(cat "$T/golden_e2e_a.txt" "$T/golden_e2e_max.txt" 2>/dev/null | grep -c '^OK ')"
    n_new="$(cat "$T/golden_e2e_a.txt" "$T/golden_e2e_max.txt" 2>/dev/null | grep -c '^NEW ')"
    n_blank="$(cat "$T/golden_e2e_a.txt" "$T/golden_e2e_max.txt" 2>/dev/null | grep -c '^BLANK ')"
    n_diff="$(cat "$T/golden_e2e_a.txt" "$T/golden_e2e_max.txt" 2>/dev/null | grep -c '^DIFF ')"
    n_upd="$(cat "$T/golden_e2e_a.txt" "$T/golden_e2e_max.txt" 2>/dev/null | grep -c '^UPDATED ')"
    if [ "$n_blank" != "0" ]; then
      set_result 4 "УПАЛ" "пустых снимков: $n_blank (белая заливка вместо экрана, приложение не рисовало кадры); эталоны не сравнивались и не записывались"
    elif [ "$UPDATE_GOLDENS" = "1" ]; then
      if [ "$n_upd" = "$GOLDEN_COUNT" ] && cp "$GOLDEN_RUN_DIR"/*.png "$HERE/goldens/" 2>/dev/null; then
        set_result 4 "прошёл" "эталоны обновлены: $n_upd (integration_test/goldens), проверьте их глазами до коммита"
      else
        set_result 4 "УПАЛ" "эталоны НЕ приняты: записано снимков $n_upd вместо $GOLDEN_COUNT (или не удалось скопировать; если нет «12_faceid_offer_*», на симуляторе не включён Face ID); integration_test/goldens не изменён"
      fi
    elif [ "$n_diff" != "0" ]; then
      set_result 4 "УПАЛ" "расхождений с эталоном: $n_diff (сравнение в $SCREENS_DIR/_golden_diff: expected, actual, diff)"
    elif [ "$n_new" != "0" ]; then
      set_result 4 "пропущен" "эталонов ещё нет ($n_new): посмотрите снимки в $SCREENS_DIR и примите командой --update-goldens"
    elif [ "$n_ok" = "0" ]; then
      set_result 4 "пропущен" "стабильные снимки не были сделаны"
    else
      set_result 4 "прошёл" "совпало с эталонами: $n_ok снимков"
    fi
  fi
fi

# ================================================================ Слои 2, 3, 5: прогон по файлу теста
run_simple_layer() {
  # $1 номер слоя, $2 название, $3 имя прогона, $4 файл теста, $5 "dark" для прохода в тёмной теме (только слой 5)
  local pass="${5:-}" prev_st="" prev_rs=""
  if [ "$pass" = "dark" ]; then prev_st="$ST5"; prev_rs="$RS5"; say "Слой $1 (проход в тёмной теме): $2"; else say "Слой $1: $2"; fi
  # Защита от каскада: токены, оставленные прошлым слоем, отзываются; сервер перезапускается (заодно сбрасываются лимиты в памяти)
  cd "$REPO/backend" || true
  local left; left="$(revoke_new_tokens)"
  [ "$left" = "0" ] || echo "    предыдущий слой оставил активных токенов: $left (отозваны перед этим слоем)"
  stop_server
  if ! start_server; then
    set_result "$1" "УПАЛ" "сервер не поднялся перед слоем (предыдущий слой мог оставить его остановленным)"
    echo "    сервер не поднялся, слой не запускается"
    return
  fi
  if [ "$pass" = "dark" ]; then
    # тема ставится командой симулятора и проверяется чтением обратно: тёмный проход в светлой теме ничего бы не доказал
    if ! xcrun simctl ui "$SIM_ID" appearance dark >/dev/null 2>&1 || [ "$(xcrun simctl ui "$SIM_ID" appearance 2>/dev/null)" != "dark" ]; then
      xcrun simctl ui "$SIM_ID" appearance light >/dev/null 2>&1
      set_result "$1" "УПАЛ" "${prev_rs:+$prev_rs | }тёмная тема: симулятор не перешёл в appearance dark"
      echo "    симулятор не перешёл в appearance dark, проход не запускается"
      return
    fi
    echo "    тема симулятора: dark (после прохода и при прерывании вернётся light)"
  fi
  run_drive "$3" "$4" a "-" large; local rc=$?
  [ "$pass" = "dark" ] && { xcrun simctl ui "$SIM_ID" appearance light >/dev/null 2>&1 && echo "    тема симулятора возвращена: light"; }
  show_progress "$3"
  if [ "$rc" = "0" ]; then
    local skips; skips="$(grep -c '^SKIP' "$T/progress_$3.log" 2>/dev/null)"
    local ok_text="все шаги прошли$( [ "${skips:-0}" != "0" ] && echo ", не автоматизировано: $skips (строки SKIP выше)" )"
    if [ "$pass" != "dark" ]; then
      set_result "$1" "прошёл" "$ok_text"
    elif [ "$prev_st" = "прошёл" ]; then
      set_result "$1" "прошёл" "светлая и тёмная темы: $ok_text"
    else
      set_result "$1" "УПАЛ" "${prev_rs:+$prev_rs | }тёмная тема: прошла"
    fi
  else
    local why; why="$(drive_reason "$3" "$rc")"
    [ "$pass" = "dark" ] && why="тёмная тема: $why"
    if [ "$1" = "3" ] && grep -q '^FAIL Face ID разрешён' "$T/progress_$3.log" 2>/dev/null; then
      FACEID_NOTE="разрешение Face ID не выдано: см. строки INFO grant_faceid выше"
      echo "    ВНИМАНИЕ: Face ID не разрешён автоматически ($FACEID_NOTE). Системный вопрос «Хотите разрешить приложению использовать Face ID?»"
      echo "    тест не нажимает; шаги слоя 3 с Face ID остановятся на нём."
      why="$why | учтите: $FACEID_NOTE"
    fi
    set_result "$1" "УПАЛ" "${prev_rs:+$prev_rs | }$why"
    show_failure "$3"
  fi
}
[ "$WANT2" = "1" ] && run_simple_layer 2 "ошибки против живого бэкенда" errors errors_test.dart
[ "$WANT3" = "1" ] && run_simple_layer 3 "нативный слой (фон, Face ID, перезапуск)" native native_test.dart
[ "$WANT5" = "1" ] && run_simple_layer 5 "доступность (области нажатия, подписи, контраст)" a11y a11y_test.dart
# Тот же слой 5 ещё раз при тёмной теме симулятора; результат слоя общий (прошёл, только если прошли оба прохода)
[ "$WANT5" = "1" ] && run_simple_layer 5 "доступность (области нажатия, подписи, контраст)" a11y_dark a11y_test.dart dark

# ================================================================ Проверки после прогонов
say "Проверки после прогонов"
cd "$REPO/backend" || true
OK=1
left="$(new_token_ids | tr '\n' ' ')"
if [ -z "${left// /}" ]; then
  echo "    после последнего слоя новых активных токенов у демо-клиента нет"
else
  echo "    ВНИМАНИЕ: остались новые активные токены: $left (после очистки будут отозваны)"; OK=0
fi
echo "    запросов карточки за весь запуск: $(count_requests /v1/assistant/daily-insight) (лимит сервера 30 в час на клиента действует только на карточку и /ask; сброс лимита перезапуском сервера — часть слоя 2), баланса: $(count_requests /v1/reports/balance) (отчёты и графики без лимита)"
echo "    запросов к чату за весь запуск: $(count_requests /v1/assistant/chat) (лимит 60 в час на клиента, счёт в памяти сервера; бюджет вопросов слоёв $((CHAT_Q_L1 + CHAT_Q_L2 + CHAT_Q_L3 + CHAT_Q_L5)) при потолке $CHAT_BUDGET_MAX, плюс до $CHAT_HOST_EXHAUST запросов хоста в E16 на отдельном экземпляре; сервер перезапускается перед каждым сценарием слоёв 2 и 3 и каждым проходом слоя 5)"
for f in "$SERVER_LOG" "$T"/drive_*.log; do
  [ -e "$f" ] || continue
  echo "    $(basename "$f"): коды и токены запуска = $(leaks_in "$f"), строк с токеноподобным значением (43 знака) = $(grep -cE '[A-Za-z0-9_-]{43}' "$f"), упоминаний Authorization/Bearer = $(grep -ci 'bearer\|authorization' "$f")   (ожидается 0, 0, 0)"
  [ "$(leaks_in "$f")" = "0" ] || OK=0
done
echo "    снимков экрана: $(ls "$SCREENS_DIR" 2>/dev/null | grep -c '\.png$') в $SCREENS_DIR"

# ================================================================ Итог
say "Итог по слоям"
FAILED=0
for n in 1 2 3 4 5; do
  eval "st=\$ST$n; rs=\$RS$n"
  printf '    слой %s — %s%s\n' "$n" "$st" "${rs:+: $rs}"
  [ "$st" = "УПАЛ" ] && FAILED=1
done
echo "    повторов запуска приложения за весь запуск: $LAUNCH_TOTAL   (повтор делается только при сбое запуска до старта теста; упавший тест не повторяется)"
echo "    повторов ввода: $(cat "$T"/progress_*.log 2>/dev/null | grep -c '^WARN ввод кода')   (больше одного повтора в E2 или E3 — возможный дефект приложения: поле не принимает ввод, пока идёт запрос)"
echo "    проверки после прогонов (токены, утечки): $([ "$OK" = "1" ] && echo в порядке || echo "ЕСТЬ ЗАМЕЧАНИЯ")"
[ "${RUN_ALL_OVERNIGHT_CHILD:-0}" = "1" ] && overnight_table
echo "    Дальше сработает очистка: отзыв своих токенов и кодов, остановка сервера, возврат шрифта, удаление временных файлов."
if [ "$FAILED" = "0" ] && [ "$OK" = "1" ]; then exit 0; else exit 1; fi
