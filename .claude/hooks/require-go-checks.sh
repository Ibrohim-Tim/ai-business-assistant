#!/bin/bash
# PreToolUse-хук для инструмента Bash (см. .claude/settings.json: matcher "Bash",
# без поля "if"). Блокирует git commit, пока из backend/ не проходят
#   gofmt -l .   (вывод должен быть пустым), go build ./..., go vet ./...,
#   go test ./... -count=1 -p 1 (пакеты по одному: все пакеты с базой делят одну тестовую базу и очередь на advisory-локе, при
#   параллельном запуске время ожидания лока входит в таймер каждого пакета: 178 с у пакета, которому нужно 5 с, и падение по
#   таймауту при нагрузке).
# Перед ними блокирует коммит, если в staged diff найдены секреты из backend/.env
# (backend/tools/secretscan/scan.py: в отказе только имена ключей и счётчики, значения никогда).
# Любые другие команды (git status/diff/log/add/push и т. д.) пропускает молча.
# При отказе полный журнал упавшего шага сохраняется вне репозитория (save_failure_log): каталог 700, файл 600, последние 5.
#
# Время: таймаут хука в .claude/settings.json (1800 с) ОБЯЗАН быть больше суммы лимитов шагов ниже (30+30+90+90+1200 с) с запасом:
# хук, убитый по таймауту, коммит не блокирует, и красный go test молча проходил (2026-12-23, коммиты шли ровно 480 с).
# Соотношение держит тест HookTimeBudgetTest в backend/tools/secretscan/test_hook.py. Вторая линия обороны: шаг 7 scripts/prepush.
#
# Решения, важные для безопасности:
#  * поля "if" в settings.json нет намеренно: сквозная проверка показала, что
#    "Bash(git commit *)" не сопоставляется с "git -C . commit", и такой коммит
#    обходил бы хук. Хук запускается на каждую Bash-команду (около 60 мс), а
#    «это git commit?» скрипт определяет сам; на вызовах не-Bash инструментов
#    (если бы хук сработал и на них) tool_input.command пуст, скрипт молча
#    выходит;
#  * по документации хук, превысивший время, НЕ блокирует команду, а любой код
#    выхода кроме 0 и 2 — тоже. Поэтому у каждого шага свой лимит (меньше
#    таймаута хука), а любое непредвиденное завершение скрипта (ошибка bash,
#    unbound variable и т. п.) превращается EXIT-ловушкой в код 2 —
#    безусловную блокировку, а не молчаливый пропуск коммита;
#  * при успехе скрипт ничего не печатает и не выдаёт "allow": обычный запрос
#    подтверждения команды остаётся в силе;
#  * переменные в строках с не-ASCII текстом пишутся в фигурных скобках:
#    bash в некоторых локалях считает байты символов вроде «»» частью имени;
#  * результат распознавания коммита обязан быть ровно "yes" или "no":
#    любое другое значение (баг в разборе, мусор) блокирует коммит, а не
#    трактуется как «не коммит».
#
# Ограничения (это защита от случайного коммита сломанного кода, а не граница
# безопасности; хук именно про команду «git commit»):
#  * не перехватываются команды, создающие коммит без подкоманды commit:
#    git rebase --continue, git cherry-pick, git revert, git merge, git am,
#    git pull (слияние) — это сознательно вне скоупа;
#  * не перехватываются обходы через оболочку и скрипты: bash -c "git commit",
#    eval, скрипты и алиасы, вызывающие git commit;
#  * не перехватываются коммиты вне Claude Code (в вашем терминале, в IDE);
#    для них нужен git-хук pre-commit;
#  * проверяется рабочее дерево, а не индекс, и каждый коммит (в том числе
#    только документации) требует ~20 с проверок и работающей тестовой БД.
set -u

# Предусмотренные пути выхода ставят finished=yes; всё остальное — ошибка скрипта.
finished=no
log=""
trap 'rm -f "${log}" "${log}.tmp" 2>/dev/null
      if [ "${finished}" != yes ]; then
        echo "require-go-checks: непредвиденная ошибка скрипта; коммит заблокирован" >&2
        exit 2
      fi' EXIT

export PATH="${PATH}:/usr/local/go/bin:/opt/homebrew/bin"

fail_closed() { echo "require-go-checks: ${1}" >&2; finished=yes; exit 2; }

command -v python3 >/dev/null 2>&1 || fail_closed "нужен python3 (разбор входа хука); коммит заблокирован"
command -v perl >/dev/null 2>&1 || fail_closed "нужен perl (ограничение времени шагов); коммит заблокирован"

input=$(cat)

# with_timeout <секунд> <команда...>: запускает команду в ОТДЕЛЬНОЙ группе процессов и
# по истечении лимита убивает всю группу (TERM, затем KILL). Код выхода: 142 — лимит
# истёк, иначе код команды (128+сигнал, если её убил сигнал). Простой alarm здесь не
# годится: программы на Go (go build/vet/test) сигнал SIGALRM игнорируют и продолжали
# бы работать, а хук, превысивший свой таймаут, по документации коммит не блокирует.
WATCHDOG_PL=$(cat <<'PL'
my ($secs, @cmd) = @ARGV;
my $pid = fork();
defined $pid or exit 126;
if ($pid == 0) { setpgrp(0, 0); exec @cmd or exit 127; }
$SIG{ALRM} = sub {
  kill 'TERM', -$pid; sleep 2; kill 'KILL', -$pid;
  waitpid($pid, 0);
  exit 142;
};
alarm $secs;
waitpid($pid, 0);
my $st = $?;
exit(($st & 127) ? 128 + ($st & 127) : ($st >> 8));
PL
)
with_timeout() { perl -e "${WATCHDOG_PL}" "$@"; }

# ---- 1. Это действительно git commit? ---------------------------------------
DETECT_PY=$(cat <<'PY'
import json, os, re, shlex, sys

data = json.load(sys.stdin)
cmd = (data.get("tool_input") or {}).get("command") or ""

# Текст в heredoc и в кавычках не считается командой.
cmd = re.sub(r"<<-?\s*(['\"]?)(\w+)\1[^\n]*\n.*?\n\s*\2\b", "", cmd, flags=re.S)
cmd = re.sub(r"'[^']*'|\"[^\"]*\"", "''", cmd)

OPTS_WITH_ARG = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path"}

def is_git_commit(segment):
    try:
        words = shlex.split(segment)
    except ValueError:
        # Не удалось разобрать: лучше проверить лишний раз, чем пропустить коммит.
        return bool(re.search(r"\bgit\b.*\bcommit\b", segment))
    i = 0
    while i < len(words) and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[i]):
        i += 1                                   # ведущие VAR=value
    if i >= len(words) or os.path.basename(words[i]) != "git":
        return False
    i += 1
    while i < len(words):                        # глобальные опции git
        w = words[i]
        if w in OPTS_WITH_ARG:
            i += 2
        elif w.startswith("-"):
            i += 1
        else:
            break
    return i < len(words) and words[i] == "commit"

segments = re.split(r"&&|\|\||[;|&\n()]", cmd)
print("yes" if any(is_git_commit(s) for s in segments) else "no")
PY
)
is_commit=$(printf '%s' "${input}" | python3 -c "${DETECT_PY}" 2>/dev/null) || fail_closed "не удалось разобрать вход хука; коммит заблокирован"
case "${is_commit}" in
  yes) : ;;
  no)  finished=yes; exit 0 ;;
  *)   fail_closed "неожиданный результат распознавания коммита: «${is_commit}»; коммит заблокирован" ;;
esac

# ---- 2. Где backend/ -------------------------------------------------------------
proj="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
backend="${proj}/backend"
[ -d "${backend}" ] || fail_closed "каталог backend/ не найден в ${proj}; коммит заблокирован"
cd "${backend}" || fail_closed "не удалось перейти в ${backend}"

log=$(mktemp "${TMPDIR:-/tmp}/go-checks.XXXXXX") || fail_closed "не удалось создать временный файл"

# ---- 3. Отказ: JSON с причиной (решение — в JSON, код выхода 0) ---------------
# save_failure_log: кладёт ПОЛНЫЙ журнал упавшего шага вне репозитория (каталог 700, файл 600, остаются последние 5) и печатает
# только путь к файлу. Каталог: HOOK_FAIL_LOG_DIR или ~/.cache/ai-assistant/hook-failures. Содержимое журнала в вывод хука не
# добавляется (там по-прежнему только хвост из deny). Любой сбой сохранения молчаливый: отказ коммита важнее журнала.
save_failure_log() {
  local dir="${HOOK_FAIL_LOG_DIR:-}" keep=5 file old
  if [ -z "${dir}" ]; then
    [ -n "${HOME:-}" ] || return 0
    dir="${HOME}/.cache/ai-assistant/hook-failures"
  fi
  ( umask 077; mkdir -p "${dir}" ) 2>/dev/null || return 0
  chmod 700 "${dir}" 2>/dev/null || return 0
  file="${dir}/$(date +%Y%m%d-%H%M%S)-$$.log"
  ( umask 077; cat "${log}" >"${file}" ) 2>/dev/null || return 0
  chmod 600 "${file}" 2>/dev/null
  ls -1t "${dir}" 2>/dev/null | grep '\.log$' | tail -n +$((keep + 1)) | while IFS= read -r old; do
    rm -f "${dir}/${old}"
  done
  printf '%s' "${file}"
}

deny() {
  local saved
  saved=$(save_failure_log)
  python3 - "${1}" "${log}" "${saved}" <<'PY' || fail_closed "не удалось сформировать причину отказа"
import json, sys

title, log, saved = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(log, encoding="utf-8", errors="replace").read().rstrip().splitlines()
tail = "\n".join(lines[-60:])
if len(tail) > 4000:
    tail = "…" + tail[-4000:]
reason = title + "\n\n" + tail
if saved:
    reason += "\n\nПолный журнал шага сохранён: " + saved
reason += "\n\nИсправьте и повторите коммит."
print(json.dumps({"hookSpecificOutput": {
    "hookEventName": "PreToolUse",
    "permissionDecision": "deny",
    "permissionDecisionReason": reason,
}}, ensure_ascii=False))
PY
  finished=yes
  exit 0
}

# run_step <название> <секунд> <команда...>: вывод в ${log}, лимит времени через alarm.
run_step() {
  local name="${1}" secs="${2}"
  shift 2
  with_timeout "${secs}" "$@" >"${log}" 2>&1
  local rc=$?
  if [ "${rc}" -eq 142 ]; then
    echo "(превышено время ожидания: ${secs} с)" >>"${log}"
    deny "Коммит заблокирован: «${name}» не уложился во время (${secs} с)."
  elif [ "${rc}" -ne 0 ]; then
    deny "Коммит заблокирован: «${name}» не прошёл (код выхода ${rc}). Проверки выполняются в backend/."
  fi
}

# ---- 4. Проверки --------------------------------------------------------------------
# Секреты в staged diff (скан смотрит индекс; если `git add` и `git commit` в одной команде, индекс на момент
# проверки ещё не обновлён, и находка будет только при следующем коммите). Код 1 — находки, любой другой ненулевой —
# ошибка скана; в обоих случаях коммит блокируется.
scan_py="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/backend/tools/secretscan/scan.py"
[ -f "${scan_py}" ] || fail_closed "не найден ${scan_py}; коммит заблокирован"
( cd "${proj}" && with_timeout 30 python3 "${scan_py}" ) >"${log}" 2>&1
rc=$?
if [ "${rc}" -eq 1 ]; then
  deny "Коммит заблокирован: в staged diff найдены секреты (в выводе только имена ключей и счётчики)."
elif [ "${rc}" -ne 0 ]; then
  deny "Коммит заблокирован: скан секретов завершился с ошибкой (код ${rc})."
fi

# gofmt: «не прошёл» — это НЕПУСТОЙ вывод (код выхода у gofmt -l нулевой).
with_timeout 30 gofmt -l . >"${log}" 2>&1
rc=$?
[ "${rc}" -eq 0 ] || deny "Коммит заблокирован: «gofmt -l .» завершился с ошибкой (код ${rc})."
if [ -s "${log}" ]; then
  { echo "Файлы не отформатированы (gofmt -l):"; cat "${log}"; } >"${log}.tmp" && mv "${log}.tmp" "${log}"
  deny "Коммит заблокирован: «gofmt -l .» вернул непустой список (нужно gofmt -w)."
fi

run_step "go build ./..." 90 go build ./...
run_step "go vet ./..." 90 go vet ./...
run_step "go test ./... -count=1 -p 1" 1200 go test ./... -count=1 -p 1

finished=yes
exit 0
