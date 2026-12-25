# Записка для новой сессии (передача работы)

Состояние на 2026-12-19. Здесь только то, что нужно, чтобы продолжить без расспросов: где что лежит, как запускать скрипты, что запрещено,
что не закончено и в каком порядке пушить. Правила проекта целиком: `CLAUDE.md` (короткие правила) и `docs/dev/*.md` (подробности дословно,
карта «строка → где» в `docs/dev/README.md`). ТЗ: `docs/tz-ai-assistent-mvp.md`, читать перед любой задачей. В этом файле нет данных
клиентов, токенов, кодов и настоящих названий; их не должно быть и в ваших коммитах, журналах и ответах.

## 1. Где что лежит

| Что | Где |
|---|---|
| Бэкенд (Go, Gin, GORM, PostgreSQL 17) | `backend/` (`cmd/*` команды, `internal/*` пакеты, `tools/*` инструменты) |
| Приложение (Flutter, BLoC/Cubit, go_router) | `app/` (`lib/features/*` по фичам, `lib/app/*` общее, `test/`, `integration_test/` слои симулятора) |
| ТЗ, проекты экранов, решения | `docs/tz-ai-assistent-mvp.md`, `docs/design/*.md`, `docs/chat-llm.md`, `docs/settings.md` |
| Подробности правил из `CLAUDE.md` | `docs/dev/*.md` |
| Загрузка из нескольких источников (проект, не реализовано) | `docs/design/multi-source.md` |
| Скрипты потока разработки | `scripts/` (`prepush`, `push_all`, `history_check.py`, `ci_local`, `flutter_shards.py`, `check_claude_md.py`, тесты `scripts/test_*.py`) |
| Мутационное тестирование | `backend/tools/mutation/` (README, `mutate.py`, `specs/*.json`, `equivalents.md`) |
| Скан секретов | `backend/tools/secretscan/scan.py` |
| CI | `.github/workflows/ci.yml` (на push и pull request в `main`) |
| Данные клиентов и пилота | `~/ClientData` вне репозитория, не читать и не копировать сюда |
| Резервные копии | `~/Backups/ai-assistant` (каталог 700, файлы 600), вне репозитория |

## 2. Как запускать

Все команды из корня репозитория. «Только по слову владельца» значит: не запускать без прямой просьбы в текущем сообщении.

| Команда | Что делает | Когда |
|---|---|---|
| `bash scripts/prepush` | `git fetch`, `origin/main` предок `HEAD`, secretscan по `origin/main..HEAD`, запрещённые файлы (список в `scripts/prepush.conf`), нет строк атрибуции в сообщениях, эталонные сценарии и (шаг 7) весь `go test ./... -count=1 -timeout 20m` (как в CI, без `-p 1`), если менялся `backend/` (успех запоминается для этого HEAD в `.git/prepush-gotest-ok`, `push_all` не гоняет тесты второй раз; лимит 1800 с, это минуты) и (шаг 8) `golangci-lint run ./...` в `backend/` (лимит 600 с; нет линтера в PATH это отказ; хук коммита линтер не запускает, поэтому замечание иначе проходит незаметно). Хук коммита мог пропустить красный тест: по документации хук, убитый по таймауту (`.claude/settings.json`), коммит не блокирует; сумма лимитов шагов хука держится тестом `HookTimeBudgetTest` Ничего не пушит, печатает «можно пушить» или причины (код 0 или 1) | перед каждым push |
| `bash scripts/push_all` | отправка `main` в оба адреса после проверок: для каждого адреса отдельно (`origin/main..HEAD` и `gitlab/main..HEAD` через `prepush`), сначала `origin`, потом `gitlab`; `--check` только проверки, `--only <адрес>`, `--no-fetch`. `gitlab` недоступен или не настроен: предупреждение (GitHub основной), сказано в выводе дважды; сбой `origin` или находка это ошибка, ничего не уходит. `--full-history --only <адрес>` первая отправка в ПУСТОЙ адрес: `scripts/history_check.py` проверяет все коммиты (значения `backend/.env`, стоп-листы клиента вне репозитория, запрещённые файлы, атрибуция); известные находки только по `scripts/history_exceptions.conf` с полными хэшами коммитов, новые коммиты исключениями не покрываются; теги уходят только в этом режиме | вместо ручного `git push` по слову владельца |
| `bash scripts/ci_local` | те же проверки, что в CI, без GitHub: gofmt, vet, build, golangci-lint, go test (PostgreSQL), flutter analyze и test, охрана частей тестов, secretscan, Python-тесты, `bash -n`, `swiftc -parse`; итоговая таблица. `--fast` только затронутое, `--list` показать шаги | перед push, по ходу работы |
| `python3 scripts/flutter_shards.py check` | охрана: каждый тест `app/test` ровно в одной из частей CI (`scripts/flutter_shards.json`); `files <часть>`, `names` | идёт в CI и в `ci_local` |
| `python3 scripts/check_claude_md.py` | охрана полноты сокращённого `CLAUDE.md` (ни одна строка прежнего файла не потеряна) | после правок `CLAUDE.md` и `docs/dev` |
| `python3 -m unittest discover -s scripts -p 'test_*.py'` | тесты скриптов потока | после правок в `scripts/` |
| `python3 backend/tools/secretscan/scan.py` | скан индекса на значения из `backend/.env` (`… origin/main..HEAD` для диапазона) | автоматически перед коммитом (хук) |
| `ls -t ~/.cache/ai-assistant/hook-failures/` | полный журнал упавшего шага хука коммита (вне репозитория, каталог 700, файлы 600, последние 5; каталог меняет `HOOK_FAIL_LOG_DIR`); путь к свежему журналу есть в сообщении об отказе | после отказа хука |
| `cd backend && go test ./... -count=1 -p 1` | Go-тесты (нужен `TEST_DATABASE_URL`, база `*_test`; штатно `-p 1`: так же запускает хук коммита) | перед коммитом `.go` |
| `cd app && flutter test --no-pub`, `flutter analyze` | тесты и анализ приложения | перед коммитом `app/` |
| `python3 backend/tools/mutation/mutate.py backend/tools/mutation/specs/<группа>.json` | единый раннер мутаций на копии вне репозитория (Go, Dart, bash, Python); `--only ID,ID`, `--dry`, `--list`, `--record` (итог в `equivalents.md`) | при правках логики, см. `backend/tools/mutation/README.md` |
| `bash app/integration_test/run_all.sh --check` | проверки перед слоями симулятора (ничего не запускает) | перед слоями |
| `bash app/integration_test/run_all.sh [--layers 1,2 \| --only 1,2,3] [--overnight]` | слои 1–5 на симуляторе «Niysa layers (iPhone 16 Pro)»; пишут в dev-базу | **только по слову владельца** |
| `bash app/integration_test/run_on_phone.sh [--profile] [--pilot] [--check]` | сборка на настоящий iPhone против локального сервера (демо; `--pilot` пилотная база, profile) | **только по слову владельца** |
| `cd backend && go run ./cmd/seeddemo [--reset \| --enrich \| --income-client \| --sales-client]` | запись демо-клиента; `--enrich` добавляет магазины, налоговый профиль и профиль клиента к уже записанному демо без `--reset`; `--income-client` создаёт второго выдуманного демо-клиента на УСН «доходы» (id в `demo_client.env` как `DEMO_INCOME_CLIENT_ID`, шаг «Налоги» слоя 1); `--sales-client` создаёт третьего выдуманного демо-клиента с продажами баз магазинов (id как `DEMO_SALES_CLIENT_ID`, шаг «Магазины», «Контроль», «Качество данных» слоя 1) | `--reset`, `--enrich` и `--sales-client` на рабочей базе только по слову владельца |
| `cd backend && go run ./cmd/clientprofile show\|set --client <uuid> [--kind K --tax-regime R --vat payer\|not_payer\|unknown --accounting cash\|accrual]` | профиль клиента на нашей стороне (вид бизнеса, режим, НДС, метод учёта); от него зависят «Налоги» и экраны магазинов (`docs/dev/features.md`, «Профиль клиента»); пишет в базу из `DATABASE_URL` | только по слову владельца для dev-базы |
| `cd backend && go run ./cmd/clientprofile period-set --client <uuid> --from ГГГГ-ММ-ДД --tax-regime R --rate-bps N [--min-tax-bps N --vat payer\|not_payer\|unknown]`, `period-remove --client <uuid> --from ГГГГ-ММ-ДД` | история налоговых условий «с даты» (режим, ставка, НДС); нужен налоговый профиль; ставки задаются явно, в коде их нет (`docs/dev/features.md`, «История налоговых условий») | только по слову владельца для dev-базы |
| `cd backend && go run ./cmd/dbidentity show` и `… init --role dev\|pilot\|rehearsal\|prod --confirm-db ИМЯ_БАЗЫ` | роль базы, записанная в самой базе (таблица `db_identity`, одна строка); пишется один раз, `--confirm-db` обязан совпасть с реальным именем базы, другую роль поверх записанной команда не ставит (`docs/design/real-client-loader.md`, шаг 1) | `show` свободно; `init` только по слову владельца |
| `cd backend && go run ./cmd/loadclient init --expect-role rehearsal --name … --business-kind K --tax-regime R --rate-bps N --accounting M [--vat …]`, `load --expect-role rehearsal --client <uuid> --closed-through ГГГГ-ММ [--dir D] [--dry-run] [--confirm КОД] [--accept-diff] [--allow-older] [--no-backup-check]`, `status --expect-role rehearsal --client <uuid>`, `migrate --expect-role rehearsal` (обновить схему базы репетиции; для prod отказ), `load … [--rules файл]` (файл правил категорий клиента, по умолчанию `<dir>/categories.json`), `rules-suggest --client <uuid> [--min-count N]` (кандидаты в правила в личный файл, базы не касается) | загрузка настоящего клиента из книги проводок в базу с ролью `rehearsal` (репетиция, база `assistant_rehearsal`); строка подключения `LOADER_DATABASE_URL` из окружения или `~/ClientData/work/loader.env` (права 600), `DATABASE_URL` не читается; клиент только по UUID; файлы клиента в `~/ClientData/clients/<8 символов UUID>/` (`ledger.jsonl`, `recon_report.md`, `aliases.json`); без сдвига дат и тестовой разбивки; боевая роль не включена (`docs/design/real-client-loader.md`, §12) | `status` и `--dry-run` свободно; `init` и запись только по слову владельца |
| `cd backend && go run ./cmd/golden [--scenario id] [--list]`; `python3 scripts/golden_check.py check [--range A..B]` и `update --reason "…"` | эталонные сценарии с вымышленными клиентами и числами, посчитанными независимо от кода (`docs/design/golden-clients.md`): раннер во временной схеме тестовой базы (`TEST_DATABASE_URL`), таблица «ожидалось / получено» до копейки; охрана `golden_check.py` держит манифест sha256 файлов сценариев и журнал `CHANGES.md`, менять эталоны можно только через `update --reason`; `check` идёт в CI, `ci_local` и `prepush` (шаг 6) | `go run ./cmd/golden` и `check` свободно; `update` только осознанно, с причиной, и числа независимо не посчитаны, пока `independent` в `expected.json` равен `false` |

Рабочая (dev) база `assistant` принадлежит владельцу: команды, которые в неё пишут (`seeddemo`, `issuecode`, `cmd/subscription`, `cmd/clientprofile`, слои), без его
слова не запускать; проверять на тестовой базе или на временной базе, которую вы создали и удалили сами.

## 3. Что запрещено

- **Push** без явного слова владельца в текущем сообщении; `--force` никогда. Одобрение одного push не переходит на следующий.
- **Данные клиентов** (названия клиента, магазинов, адреса, ИНН, ФИО, названия контрагентов и товаров, суммы, коды активации, токены, пароли) в репозиторий, коммиты, журналы, документы, чат и отчёты. Секреты только через `.env`.
- **Строки атрибуции** (`Co-Authored-By`, `Claude-Session`, `Generated with …`) в коммитах и описаниях PR; `git commit --amend` без просьбы.
- `git add -A` и `git add .`: файлы добавлять по явным путям отдельной командой; перед коммитом `git diff --cached --stat` и secretscan.
- Чужие файлы в рабочей папке (`.agents/`, `.codex/`, `AGENTS.md`, `docs/ideas-validator-from-habr.md`): не добавлять, не менять, не удалять.
- `docker compose` без `--env-file backend/.env`; `docker compose down -v`; `docker compose config` без `--quiet` (печатает пароли); пересоздание контейнера базы без отдельного ОК.
- Слои симулятора и запуск на телефоне без слова владельца; симулятор владельца (`2C82C3AB-…`) и его сервер на 8080 не трогать; останавливать только свои процессы по id.
- Ослаблять проверки, чтобы тест позеленел; чинить молча дефект приложения, найденный слоем (описывать в отчёте).
- Мутации на рабочем дереве: только раннером `mutate.py` или на копии вне репозитория.

## 4. Порядок push

1. Всё нужное закоммичено отдельными коммитами (сообщения по делу, без пересказа тестов и без атрибуции; в сообщении: сколько мутантов, что показали выжившие).
2. `bash scripts/ci_local` зелёный (в крайнем случае `--fast` плюс полный прогон затронутых частей).
3. `bash scripts/prepush`: «можно пушить». Он же проверяет, что в диффе нет `.agents/`, `.codex/`, `AGENTS.md`, `docs/ideas-validator-from-habr.md`, PNG, `.env`, журналов, xlsx, zip.
4. Слово владельца на push. Затем `bash scripts/push_all` (проверяет и отправляет в `origin`, затем в резервный `gitlab`; ветки не создаются, без принудительной отправки). Только GitHub: `bash scripts/push_all --only origin`.
5. Дождаться CI по каждому заданию: `gh run list --branch main --limit 1`, `gh run view <id> --json status,conclusion,jobs`; итог сообщить по заданиям (Flutter analyze, Flutter test по трём частям, Go, secretscan, Python-инструменты, «Скрипты» может быть пропущено, «CI итог»).
6. Резервный адрес `gitlab` (GitLab, приватный; ключ `~/.ssh/id_ed25519_gitlab` назначен для `gitlab.com` в `~/.ssh/config` с `IdentitiesOnly`; приватный ключ не читать и не печатать). CI на GitLab не настроен. Если `gitlab` недоступен, `push_all` сообщает, что резервная копия отстаёт, а GitHub всё равно обновляется; позже повторить `bash scripts/push_all --only gitlab`.
7. Резервная копия репозитория по просьбе: `git bundle create ~/Backups/ai-assistant/<имя>.bundle --all`, затем `git bundle verify`.

## 5. Незавершённое и ждёт слова владельца

- **Push** локальных коммитов поверх `origin/main` (смотреть `git log origin/main..HEAD`) только по слову владельца. Разбиение Flutter-CI замерено (весь прогон 8 мин 16 с против 19,5 мин), а что «CI итог» краснеет при падении одной части матрицы, проверено на настоящем прогоне.
- **Слои симулятора** после последних правок приложения не запускались (слой 4 прошёл 2026-12-18, 11 эталонов). Шаги слоя 1 для «Магазинов», «Магазина», «Сотрудников», «Налогов», «Валовой прибыли» и «Состава денег» написаны под обогащённое демо (`walkStorePlate(expectPresent: true)`), для «Налогов» на УСН «доходы» есть отдельный шаг на втором демо-клиенте (`seeddemo --income-client`, `DEMO_INCOME_CLIENT_ID`; без строки пропускается). Для «Магазинов» и «Контроля» в режиме продаж баз есть шаг на третьем демо-клиенте (`seeddemo --sales-client`, `DEMO_SALES_CLIENT_ID`; без строки пропускается). На симуляторе всё это не запускалось.
- **Демо-клиент рабочей базы** владельца разбивку по магазинам получит только после `seeddemo --enrich` по его слову; новые демо и `--reset` строят её сами.
- **Выгрузки второго клиента** (три магазина, кассовые базы и бухгалтерия): проект `docs/design/multi-source.md` готов, реализации нет; ждём выгрузки за единый период от бухгалтера. Решения владельца записаны в разделе «Решения владельца» того документа.
- **На iPhone не проверено глазами:** мягкий свет плашки магазинов позади формы (закрытая, открытая, середина хода, обе темы), перенос выбора даты при листании календаря налогов, вид тёмного вида экранов, отказ записи токена в Keychain.
- `CLAUDE.md` сокращён 2026-12-19: подробности в `docs/dev/*.md`; при добавлении нового правила писать короткую строку в `CLAUDE.md`, а длинный абзац в подходящий файл `docs/dev` и прогнать `check_claude_md.py`.

## 6. Известные пробелы

- Список известных пробелов доступности для релиза: `docs/release-list.md`.
- **Слой 5 (доступность):** `a11y_test.dart` ждёт отдельный узел семантики `card-term` с подписью «по договору» у карточки срока долга; в приложении этот текст слит с пояснением в один узел `DetailCard`. Решение владельца 2026-12-18: оставить как есть, доступность отложена; проверки слоя не ослаблять. Новая работа по VoiceOver и крупному шрифту не ведётся.
- Android не собран и не проверен (нет SDK).
- Рабочая роль Postgres `assistant` суперпользователь (допустимо только для разработки); перед выкладкой пройти раздел ТЗ «Перед первым деплоем (обязательно)».
- Сервер рассчитан на один экземпляр (лимиты и кэш модели в памяти процесса).
- Живая оценка настоящей модели (`cmd/asklive`) и данные клиента в облаке только по слову владельца; режим `LLM_DATA_MODE=full` только для пилота на тестовых данных.
- Шаг `profile1c`/`import1c`/`storesales` в `ci_local` берёт python с `openpyxl` по порядку: `CI_LOCAL_PYTHON_XLSX`, venv `~/.venvs/profile1c` (создаётся `pip install -r backend/tools/profile1c/requirements.txt` в отдельном окружении), `CI_LOCAL_PYTHON`; пока CI на GitHub не работает, этот шаг и есть замена задания `pytools`. Без такого python шаг «пропущен», и `ci_local` завершается с кодом 1.

## 7. Как работать по умолчанию

- Сначала читать правила (`CLAUDE.md`) и ТЗ, потом код. Решения владельца в ТЗ и `docs/design/*.md` не пересматривать без его слова.
- Тесты вместе с кодом; для нетривиальной логики и найденных ошибок мутации через `mutate.py` (или копия вне репозитория), результат в сообщение коммита и в `equivalents.md` (`--record`).
- Один логический кусок один коммит; документация отдельно от кода; перед коммитом `.go`: `gofmt -l .` пусто, `go build ./...`, `go vet ./...`, `go test ./...` из `backend/`.
- Отчёт владельцу: что сделано, что проверено, что только руками, что не проверено глазами и на устройстве; числа брать из вывода, а не из памяти.
