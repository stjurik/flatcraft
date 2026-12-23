#!/usr/bin/env bash
# a8-state.sh — стан A8 одним рядком JSON для пульта розробки (П-6, ADR-042 §4).
#
# ЧОМУ ОКРЕМО ВІД `a8-queue status`. Той друкує текст для людини, зокрема хвости журналу
# з довільними словами задач. Пульту потрібні поля з відомими назвами й без жодного
# вільного тексту. Рішення yurii 20.12 (Р3, варіант «а»): одна фіксована команда, дозволена
# в `a8-ro-shell`, яка сама нічого не приймає.
#
# ЛИШЕ ЧИТАЄ. Не бере жодного lock: чи йде тік, каже systemd. Спроба взяти tick.lock на
# мить могла б змусити справжній тік відступити.
#
# ЧЕСНІСТЬ. Не виміряно — `null`, а не нуль і не «добре». Код 0 означає лише «JSON
# надруковано», а не «A8 здорова».
#
# БЕЗ ВІЛЬНОГО ТЕКСТУ. Причина STOP, `detail`, `note` і текст задач сюди не потрапляють:
# там бувають слова з приватних записів і вивід команд. Кожен рядок звіряється з виразом;
# не збігся — `null`.
#
# Поля:
#   schema        1
#   at            час знімка, UTC
#   stop          чи є kill switch
#   guard         ok | kill_switch | daily_limit | paused | guard_error
#   planned_paused  чи стоїть плановий потік
#   quota_until   до якого часу пауза після 429; null — паузи немає
#   quota_invalid true — файл паузи не читається як час
#   tick          {timer, last_start, running}: стан таймера systemd, останній старт, чи йде зараз
#   today         {used, limit}: задач узято за добу UTC
#   queue         {urgent[], planned[], running[], failed, done, rejected}: перші три — задачі
#                 {id, executor, since} у порядку тіку (не більше 50), решта — кількість;
#                 since — коли задача потрапила в теку
#   last_run      {task, result, exit_class, executor, at, duration_s} — останній прогін
#   disk          {used_pct, avail_gb} — диск із робочими деревами
#
# Змінні (точки підміни для тесту): A8_CONFIG, A8_GUARD, A8_TICK_LOGIC, A8_SYSTEMCTL, A8_DF.
# Виходи: 0 — JSON надруковано; 2 — немає конфігу чи є аргументи.
set -uo pipefail
cd / || exit 2

CONFIG="${A8_CONFIG:-/etc/a8/a8.env}"
GUARD="${A8_GUARD:-/usr/local/bin/a8-guard}"
LOGIC="${A8_TICK_LOGIC:-/usr/local/lib/a8/a8-tick-logic.sh}"
SYSTEMCTL="${A8_SYSTEMCTL:-systemctl}"
DF="${A8_DF:-df}"
MAX_LIST=50
STEP_S=1 # межа на один зовнішній виклик: пульт чекає на весь збирач 10 с

die() {
  echo "a8-state: $1" >&2
  exit 2
}
(($# == 0)) || die "аргументів не приймаю"
[[ -r "$CONFIG" ]] || die "немає $CONFIG — скрипт працює на A8"
# shellcheck disable=SC1090
source "$CONFIG" || die "не вдалося прочитати $CONFIG"
for v in A8_KILL_SWITCH A8_DAILY_TASK_LIMIT A8_LOGS_DIR A8_QUEUE_DIR A8_WORKTREES_DIR; do
  [[ -n "${!v:-}" ]] || die "у $CONFIG немає $v"
done

iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null; }
now="$(date -u +%s)"

# Спільні вирази: id задачі — як у a8-tick-logic.sh validate, решта — слово.
DEFS='
  def word: if type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$") then . else null end;
  def time: if type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$") then . else null end;
'

# ─── Черга ──────────────────────────────────────────────────────────────────
tasks() { # tasks <тека> → масив {id, executor, since} або null, якщо теки не прочитати
  local f since
  [[ -r "$1" && -x "$1" ]] || {
    echo null
    return
  }
  find "$1" -maxdepth 1 -type f -name '*.json' -printf '%f\n' | LC_ALL=C sort | head -n "$MAX_LIST" |
    while IFS= read -r f; do
      # ctime: перенесення між теками його міняє, а mtime лишає старим.
      since="$(stat -c %Z -- "$1/$f" 2>/dev/null)" || continue # тік щойно забрав задачу
      jq -c --arg since "$(iso "$since")" "$DEFS"'
        {id: (.id | word), executor: ((.executor // "claude") | word), since: ($since | time)}' \
        "$1/$f" 2>/dev/null || jq -nc '{id: null, executor: null, since: null}'
    done | jq -sc .
}
count() { # count <тека> → число або null
  if [[ -r "$1" && -x "$1" ]]; then
    find "$1" -maxdepth 1 -type f -name '*.json' -printf '.' | wc -c
  else
    echo null
  fi
}

# ─── Запобіжники ────────────────────────────────────────────────────────────
grc=0
timeout "$STEP_S" "$GUARD" check >/dev/null 2>&1 || grc=$?
guard="$(bash "$LOGIC" guard-state "$grc" 2>/dev/null)"

quota_until="" quota_invalid=false
case "$(bash "$LOGIC" quota-wait "$A8_LOGS_DIR/quota-until" "$now" 2>/dev/null)" in
  "wait "*) quota_until="$(iso "$(tr -d '[:space:]' <"$A8_LOGS_DIR/quota-until")")" ;;
  go | "go expired") ;;
  *) quota_invalid=true ;;
esac

used=0
counter="$A8_LOGS_DIR/counter-$(date -u -d "@$now" +%Y-%m-%d)"
[[ ! -e "$counter" ]] || used="$(tr -d '[:space:]' <"$counter" 2>/dev/null)"
[[ "$used" =~ ^[0-9]{1,6}$ ]] || used=null
limit="$A8_DAILY_TASK_LIMIT"
[[ "$limit" =~ ^[0-9]{1,6}$ ]] || limit=null

# ─── Тік ────────────────────────────────────────────────────────────────────
prop() { # prop <юніт> <властивість>
  timeout "$STEP_S" "$SYSTEMCTL" show "$1" --property="$2" --value --timestamp=unix 2>/dev/null
}
timer="$(prop a8-tick.timer ActiveState)"
last="$(prop a8-tick.timer LastTriggerUSec)"
[[ "$last" =~ ^@([0-9]{1,12})$ ]] && last="$(iso "${BASH_REMATCH[1]}")" || last=""
# oneshot: поки тік працює, служба в стані activating.
case "$(prop a8-tick.service ActiveState)" in
  activating | active | reloading | deactivating) running=true ;;
  inactive | failed) running=false ;;
  *) running=null ;;
esac

# ─── Останній прогін ────────────────────────────────────────────────────────
# Ротований файл теж: одразу після опівночі живий порожній. Кожен читається окремо, від
# найновішого, доки не знайдеться запис прогону; зіпсований рядок пропускається.
last_run_of() {
  jq -Rnc "$DEFS"'
    [inputs | fromjson? | select(type == "object" and .event == "run")] | last // empty |
    {task: (.task | word), result: (.result | word), exit_class: (.exit_class | word),
     executor: (.executor | word), at: (.ts | time),
     duration_s: (.duration_s | if type == "number" then . else null end)}' 2>/dev/null
}
last_run=""
for f in runs.log runs.log.1 runs.log.1.gz; do
  [[ -r "$A8_LOGS_DIR/$f" ]] || continue
  if [[ "$f" == *.gz ]]; then
    last_run="$(zcat -- "$A8_LOGS_DIR/$f" 2>/dev/null | last_run_of)"
  else
    last_run="$(last_run_of <"$A8_LOGS_DIR/$f")"
  fi
  [[ -z "$last_run" ]] || break
done

# ─── Диск ───────────────────────────────────────────────────────────────────
disk=null
read -r pct avail < <(timeout "$STEP_S" "$DF" -B1 --output=pcent,avail -- "$A8_WORKTREES_DIR" 2>/dev/null | tail -n 1)
if [[ "${pct:-}" =~ ^([0-9]{1,3})%$ ]]; then
  pct="${BASH_REMATCH[1]}"
  [[ "${avail:-}" =~ ^[0-9]{1,15}$ ]] && disk="{\"used_pct\":$pct,\"avail_gb\":$((avail / 1000000000))}"
fi

stop=false
[[ ! -e "$A8_KILL_SWITCH" && ! -L "$A8_KILL_SWITCH" ]] || stop=true
paused=false
[[ ! -e "$A8_LOGS_DIR/planned-paused" ]] || paused=true

jq -nc "$DEFS"'
  def opt: if . == "" then null else . end;
  {schema: 1, at: $at, stop: $stop, guard: ($guard | word), planned_paused: $paused,
   quota_until: ($quota_until | opt), quota_invalid: $quota_invalid,
   tick: {timer: ($timer | word), last_start: ($last | opt), running: $running},
   today: {used: $used, limit: $limit},
   queue: {urgent: $urgent, planned: $planned, running: $q_running,
           failed: $failed, done: $done, rejected: $rejected},
   last_run: $last_run, disk: $disk}' \
  --arg at "$(iso "$now")" --argjson stop "$stop" --arg guard "$guard" --argjson paused "$paused" \
  --arg quota_until "$quota_until" --argjson quota_invalid "$quota_invalid" \
  --arg timer "$timer" --arg last "$last" --argjson running "$running" \
  --argjson used "$used" --argjson limit "$limit" \
  --argjson urgent "$(tasks "$A8_QUEUE_DIR/urgent")" --argjson planned "$(tasks "$A8_QUEUE_DIR")" \
  --argjson q_running "$(tasks "$A8_QUEUE_DIR/running")" --argjson failed "$(count "$A8_QUEUE_DIR/failed")" \
  --argjson done "$(count "$A8_QUEUE_DIR/done")" --argjson rejected "$(count "$A8_QUEUE_DIR/rejected")" \
  --argjson last_run "${last_run:-null}" --argjson disk "$disk"
