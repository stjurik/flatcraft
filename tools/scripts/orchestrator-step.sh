#!/bin/bash -p
# orchestrator-step.sh — ОДИН крок оркестратора на A8 (S3c; ADR-044 п.4): перевірити, чи
# можна крокувати, зібрати дані, запустити свіжу сесію agy, виконати її план, записати
# серцебиття, померти. Кличе його orchestrator-step.timer (вимкнений змінною ролі) від
# користувача orchestrator.
#
#   orchestrator-step.sh             — крок
#   orchestrator-step.sh --dry-run   — усе локальне без моделі й без запису в GitHub
#
# МОДЕЛЬ НЕ ВИКОНУЄ КОМАНД (рішення yurii 2026-12-22: agy, квота Google). Вона читає теку
# ~/input, яку наповнює цей скрипт, і пише в ~/outbox тексти та файл `actions` — план, один
# виклик дверей на рядок. Скрипт перевіряє рядок і кличе двері масивом аргументів, без shell.
# agy ізольовано (orch-agy-jail.sh): ключів App, a8-ctl і Claude Code в ньому не існує.
#
# ПОРЯДОК — контракт, кожен пункт під orchestrator-step.test.sh:
#   1. flock — один крок одночасно; далі все під ним.
#   2. ~/STOP, пауза квоти, мітка STOP у hart-inbox → кроку немає.
#   3. Один оркестратор: серцебиття T470 молодше години → пропуск.
#   4. Клон → свіжий origin/main (промпт кроку — звідти).
#   5. Дані кроку. Нічого не змінилось від останнього вдалого — модель не кличемо.
#   6. До трьох кіл: agy → план → двері. Нове коло — лише коли план просив щось прочитати.
#   7. Серцебиття. ok_at рухається лише після ok: крок, що щоразу падає, лишає його
#      старим, і сторож це бачить.
#
# Коди: 0 — крок пройшов або свідомо пропущений; 1 — крок не вдався; 126 — не той виклик.
# Шви ORCH_* для тестів діють лише в копії з /tmp/ (fail closed), як у дверях.
set -uo pipefail
umask 077
PATH=/usr/local/bin:/usr/bin:/bin

HOME="$(getent passwd "$(id -u)" | cut -d: -f6)"
LIBEXEC=/usr/local/libexec/a8-orch
LOGIC=/usr/local/lib/a8/a8-tick-logic.sh
CONF=/etc/a8/orchestrator-step.conf
if [[ "$(readlink -f -- "${BASH_SOURCE[0]}")" == /tmp/* ]]; then
  HOME="${ORCH_HOME:-$HOME}"
  LIBEXEC="${ORCH_LIBEXEC:-$LIBEXEC}"
  LOGIC="${ORCH_LOGIC:-$LOGIC}"
  CONF="${ORCH_CONF:-$CONF}"
fi
CLONE="$HOME/hart"
INPUT="$HOME/input"
OUTBOX="$HOME/outbox"
STATE="$HOME/state"
STOP_FILE="$HOME/STOP"
PROMPT_PATH=docs/promts/orchestrator-step.md
MAX_ROUNDS=3
MAX_ACTIONS=15
QUIET_MAX_S=21600 # без змін модель усе одно кличемо раз на 6 год: доводить, що логін живий

say() { echo "orch-step: $*"; }
die() {
  say "ПОМИЛКА — $*"
  exit 1
}
clean() { env -i PATH="$PATH" LANG=C.UTF-8 HOME="$HOME" USER="$(id -un)" "$@" 9>&-; }
door() { # door <скрипт з libexec> <аргументи…>
  local d="$1"
  shift
  clean "$LIBEXEC/$d" "$@"
}

MODE=step
if (($# == 1)) && [[ "$1" == --dry-run ]]; then
  MODE=dry-run
elif (($# > 0)); then
  echo "використання: orchestrator-step.sh [--dry-run]" >&2
  exit 126
fi

# ─── 1. Один крок одночасно ─────────────────────────────────────────────────
mkdir -p "$STATE" "$INPUT" "$OUTBOX" || die "тек кроку немає"
exec 9>"$STATE/step.lock" || die "lock не відкрито"
flock -n 9 || { say "зайнято: попередній крок ще йде"; exit 0; }

# Налаштування — дані, не код: рядки «ключ=значення», файл під root.
conf() { # conf <ключ> <regex> — значення або порожньо
  local v
  v="$(sed -n "s/^$1=//p" "$CONF" 2>/dev/null)"
  [[ "$v" =~ ^($2)$ ]] && echo "$v"
}
MODEL="$(conf model '[a-z0-9][a-z0-9.-]{2,60}')"
TIMEOUT_S="$(conf timeout_s '[1-9][0-9]{0,4}')"
COOLDOWN_S="$(conf quota_cooldown_s '[1-9][0-9]{0,5}')"
[[ -n "$MODEL" && -n "$TIMEOUT_S" && -n "$COOLDOWN_S" ]] || die "$CONF: бракує model, timeout_s чи quota_cooldown_s"

# ─── 2–3. Чи можна крокувати ────────────────────────────────────────────────
# -L — бо STOP-симлінк у нікуди теж STOP.
[[ -e "$STOP_FILE" || -L "$STOP_FILE" ]] && { say "STOP: є $STOP_FILE, кроку немає"; exit 0; }
if quota="$(clean "$LOGIC" quota-wait "$STATE/quota-until" "$(date +%s)")"; then
  say "пауза квоти до $(date -u -d "@${quota#wait }" +%FT%TZ), кроку немає"
  exit 0
fi

state="$(door orch-step-gh.sh state)"
rc=$?
if [[ "$rc" == 3 && "$MODE" == dry-run ]]; then
  say "пропущено: немає ключа App"
elif [[ "$rc" != 0 ]] || ! jq -e 'type == "object" and (.stop | type) == "boolean"' <<<"$state" >/dev/null 2>&1; then
  die "стан hart-inbox не прочитано (rc=$rc), сесії немає"
else
  [[ "$(jq -r .stop <<<"$state")" == false ]] || { say "STOP: мітка STOP у hart-inbox, кроку немає"; exit 0; }
  sprint="$(jq -r '.sprint // empty' <<<"$state")"
  [[ "$sprint" =~ ^[0-9]+$ ]] || { say "пропуск: немає єдиного запису з міткою «спринт»"; exit 0; }
  # Читаємо лише чужий хост: своє серцебиття кроку не заважає.
  if [[ "$(jq -r '.heartbeat.host // empty' <<<"$state")" == T470 ]]; then
    at="$(date -d "$(jq -r .heartbeat.at <<<"$state")" +%s 2>/dev/null)" || die "час серцебиття T470 не розібрано"
    (($(date +%s) - at >= 3600)) || { say "пропуск: оркестратор T470 живий (серцебиття молодше години)"; exit 0; }
  fi
fi

# ─── 4. Клон ────────────────────────────────────────────────────────────────
# Ті самі ключі, що в задачах ролі для цього клону: хуки, fsmonitor і помічники вимкнено.
g() {
  clean GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 git -C "$CLONE" -c core.hooksPath=/dev/null -c core.fsmonitor=false \
    -c core.sshCommand=false -c credential.helper= -c protocol.ext.allow=never -c gc.auto=0 -c maintenance.auto=false "$@"
}
g fetch --quiet --upload-pack=git-upload-pack origin +refs/heads/main:refs/remotes/origin/main &&
  g checkout --quiet --force --detach 'refs/remotes/origin/main^{commit}' || die "клон не оновлено до origin/main, сесії немає"
[[ -s "$CLONE/$PROMPT_PATH" && ! -L "$CLONE/$PROMPT_PATH" ]] || die "у main немає $PROMPT_PATH"
prompt="Прочитай через read_file файл $CLONE/$PROMPT_PATH і виконай описаний там крок. \
Дані кроку — у теці $INPUT, почни з $INPUT/index.txt. Пиши лише в $OUTBOX. Команд не запускай: їх немає."

if [[ "$MODE" == dry-run ]]; then
  [[ -s "$HOME/.gemini/oauth_creds.json" ]] || say "пропущено: немає логіну agy"
  say "модель $MODEL, тайм-аут кола $TIMEOUT_S с"
  say "dry-run: OK, клон на $(g rev-parse --short HEAD)"
  exit 0
fi

# ─── 5. Дані кроку ──────────────────────────────────────────────────────────
find "$INPUT" "$OUTBOX" -mindepth 1 -delete || die "теки input і outbox не очищено"
since="$(date -u -d '-48 hours' +%FT%TZ)"
get() { # get <файл> <двері> <аргументи…> — GitHub не відповів: кроку немає, а не крок наосліп
  local f="$INPUT/$1"
  shift
  door "$@" >"$f" 2>"$STATE/door.err" || die "$*: $(head -n 1 "$STATE/door.err")"
}
get inbox.json orch-gh.sh inbox-list
get sprint.json orch-gh.sh issue hart-inbox "$sprint" --since "$since"
get prs.json orch-gh.sh pr-list
for n in $(jq -r '.[] | select(.labels | index("чекає-yurii")) | .number' "$INPUT/inbox.json" | head -n 20); do
  get "inbox-$n.json" orch-gh.sh issue hart-inbox "$n"
done
for n in $(jq -r '.[].number' "$INPUT/prs.json" | head -n 30); do
  get "pr-$n.json" orch-gh.sh pr "$n"
done
# Черга — на самій A8: якщо двері впали, модель має це побачити, а не втратити весь крок.
door orch-queue.sh status >"$INPUT/queue.txt" 2>&1 || echo "ПОМИЛКА: черга не відповіла" >>"$INPUT/queue.txt"
cp -- "$STATE/last-results.txt" "$INPUT/previous-results.txt" 2>/dev/null
index() {
  { echo "Час: $(date -u +%FT%TZ). Запис спринту: hart-inbox $sprint. Коло $1 з $MAX_ROUNDS."
    echo "Файли:"
    find "$INPUT" -type f ! -name index.txt -printf '%f %s Б\n' | sort; } >"$INPUT/index.txt"
}

# Відбиток даних: без власного серцебиття (його коментар рухає й час запису спринту) і без
# часу в першому рядку стану черги, інакше кожен крок виглядав би новим.
fingerprint() {
  {
    g rev-parse HEAD
    jq -cS --argjson s "$sprint" 'map(if .number == $s then del(.updated_at) else . end)' "$INPUT/inbox.json"
    jq -cS '.body, (.comments | map(select(.body // "" | startswith("## Серцебиття") | not)) | last)' "$INPUT/sprint.json"
    find "$INPUT" -name '*-*.json' -print0 | sort -z | xargs -0r cat
    jq -cS 'map(del(.updated_at))' "$INPUT/prs.json"
    sed 1d "$INPUT/queue.txt"
  } | sha256sum | cut -d' ' -f1
}
print="$(fingerprint)"
now_s="$(date +%s)"
seen="" seen_at=0
[[ -f "$STATE/seen" ]] && read -r seen seen_at <"$STATE/seen"
[[ "$seen_at" =~ ^[0-9]{1,12}$ ]] || seen_at=0

# ─── 6. Кола: agy → план → двері ────────────────────────────────────────────
WRITES=' comment ready draft update-branch label inbox-new inbox-close review-status enqueue requeue '
READS=' inbox-list pr-list issue pr status '
enqueued=0 created=0 acted=0
refused() { echo "ВІДХИЛЕНО кроком: $1 — $2" >>"$STATE/last-results.txt"; }

run_plan() { # run_plan <коло> — 0, якщо план просив читання
  local round="$1" line verb out rc wants=1 i=0
  local -a w
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" || "$line" == "#"* || "$line" == нічого ]] && continue
    if ((++i > MAX_ACTIONS)); then
      refused "решта плану" "понад $MAX_ACTIONS дій"
      break
    fi
    # Рядок — слова через один пробіл. Shell його не бачить: read ділить, масив іде дверям.
    if [[ ! "$line" =~ ^orch-(gh|queue)\.sh(\ [^[:space:][:cntrl:]]+){1,9}$ ]]; then
      refused "рядок $i" "не «двері дієслово аргументи»"
      continue
    fi
    read -ra w <<<"$line"
    verb="${w[1]}"
    if [[ "$READS" == *" $verb "* ]]; then
      out="$INPUT/r$round-$i.txt"
      wants=0
    elif [[ "$WRITES" == *" $verb "* ]]; then
      out="$STATE/door.out"
      # Стелі кроку: помилка моделі в одному кроці не заллє ні чергу, ні вхідні yurii.
      if [[ "$verb" == enqueue ]] && ((++enqueued > 1)); then
        refused "$line" "за крок — одна нова задача"
        continue
      fi
      if [[ "$verb" == inbox-new ]] && ((++created > 3)); then
        refused "$line" "за крок — до трьох нових записів"
        continue
      fi
      acted=1
    else
      refused "рядок $i" "такого дієслова немає"
      continue
    fi
    rc=0
    door "${w[@]}" >"$out" 2>"$STATE/door.err" || rc=$?
    say "двері: $line → $rc"
    { echo "$line → код $rc"
      [[ "$out" == "$INPUT/"* ]] && echo "відповідь: ${out##*/}"
      head -c 400 "$STATE/door.err"
      [[ "$out" == "$STATE/door.out" ]] && head -c 400 "$out"
      echo; } >>"$STATE/last-results.txt"
  done
  return "$wants"
}

class=ok
if [[ "$print" == "$seen" ]] && ((now_s - seen_at < QUIET_MAX_S)); then
  say "без змін від останнього вдалого кроку: модель не кличу"
else
  : >"$STATE/last-results.txt"
  say "крок: модель $MODEL, main $(g rev-parse --short HEAD), спринт $sprint"
  for ((round = 1; round <= MAX_ROUNDS; round++)); do
    index "$round"
    rm -f -- "$OUTBOX/actions"
    rc=0
    clean "$LIBEXEC/orch-agy-jail.sh" "$MODEL" "$TIMEOUT_S" "$prompt" "$STATE" || rc=$?
    # План читає той самий читач, що й двері: не симлінк, мій, до 64 КіБ. Немає плану —
    # коло не вдалось, хоч би з яким кодом: agy, який спіткнувся об заборону, виходить з 0.
    if plan="$(door orch-outbox-read.py actions 2>/dev/null)" && [[ "$rc" == 0 && -n "$plan" ]]; then
      run_plan "$round" <<<"$plan" || break
      cp -- "$STATE/last-results.txt" "$INPUT/results.txt"
      continue
    fi
    if [[ "$rc" == 124 ]]; then
      class=timeout
    elif grep -q 'RESOURCE_EXHAUSTED' "$STATE/agy.out" "$STATE/agy.log" 2>/dev/null; then
      class=quota
      echo "$(($(date +%s) + COOLDOWN_S))" >"$STATE/quota-until"
    elif [[ "$rc" == 0 ]]; then
      class=no_plan
    else
      class=failed
    fi
    say "коло $round: $class (agy → $rc)"
    break
  done
  # Після власних дій дані вже інші, тож наступний крок перевірить їх наслідки сам.
  [[ "$class" == ok ]] && echo "$print $now_s" >"$STATE/seen"
  say "результат: $class, кіл $((round > MAX_ROUNDS ? MAX_ROUNDS : round)), дії назовні: $acted"
fi

# ─── 7. Серцебиття ──────────────────────────────────────────────────────────
now="$(date -u +%FT%TZ)"
[[ "$class" == ok ]] && echo "$now" >"$STATE/ok-at"
ok_at="$(cat "$STATE/ok-at" 2>/dev/null)"
printf 'host: A8\nat: %s\nresult: %s\nok_at: %s\n' "$now" "$class" "${ok_at:-—}" >"$STATE/heartbeat"
door orch-step-gh.sh heartbeat "$STATE/heartbeat" || die "серцебиття не записано (результат кроку: $class)"
[[ "$class" == ok || "$class" == quota ]]
