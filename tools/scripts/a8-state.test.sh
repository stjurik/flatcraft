#!/usr/bin/env bash
# a8-state.test.sh — стан A8 для пульта: поля правдиві, невиміряне — null, вільного тексту
# немає, нічого не змінюється.
#
# Що СПРАВЖНЄ: a8-state.sh, a8-tick-logic.sh, a8-guard.sh.j2 і a8-journal.sh.j2 (з ролі),
# файлова черга, a8-ro-shell.sh. Що ПІДМІНЕНО: systemctl і df.
# НЕ ДОВОДИТЬ: що systemd на A8 відповідає саме так. Це перевіряє V16 після застосування ролі.
#
# Мутації в кінці: ламаємо скрипт по одному місцю — набір мусить почервоніти.
# Запуск: tools/scripts/a8-state.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROLE="$HERE/../../infra/ansible/roles/a8/templates"
SCRIPT="${A8_STATE_UNDER_TEST:-$HERE/a8-state.sh}"
fail=0
ok() { [[ -n "${QUIET:-}" ]] || echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
  [[ -z "${QUIET:-}" ]] || exit 1
}
[[ -r "$SCRIPT" ]] || {
  echo "✗ немає $SCRIPT"
  exit 1
}

T="$(mktemp -d)" || exit 2
trap 'rm -rf "$T"' EXIT
LOGS="$T/logs" Q="$T/queue" BIN="$T/bin"
SECRET="приватний-текст-$RANDOM"
export T

setup() {
  rm -rf "${LOGS:?}" "${Q:?}" "$T/STOP" "$T/units" "$T/df"
  mkdir -p "$LOGS" "$BIN" "$T/wt" "$Q"/{urgent,running,done,failed,rejected}
  cat >"$T/a8.env" <<ENV
A8_KILL_SWITCH=$T/STOP
A8_DAILY_TASK_LIMIT=12
A8_CONSECUTIVE_FAILURE_LIMIT=3
A8_LOGS_DIR=$LOGS
A8_QUEUE_DIR=$Q
A8_WORKTREES_DIR=$T/wt
ENV
  printf '%s\n' "a8-tick.timer ActiveState active" "a8-tick.timer LastTriggerUSec @1766400000" \
    "a8-tick.service ActiveState inactive" >"$T/units"
  printf '%s\n' "Use%        Avail" " 76% 52400000000" >"$T/df"
}
setup
for t in a8-guard a8-journal; do
  sed -e "s|{{ ansible_managed }}|test|; s|{{ a8_config_dir }}|$T|g; s|{{ a8_logs_dir }}|$LOGS|g" \
    -e "s|{{ a8_consecutive_failure_limit }}|3|g" "$ROLE/$t.sh.j2" >"$BIN/$t"
done
cat >"$BIN/systemctl" <<'SH'
#!/usr/bin/env bash
[[ ! -e "$T/systemctl-hang" ]] || exec sleep 30
[[ "$1" == show && " $* " == *" --timestamp=unix "* && " $* " == *" --value "* ]] || exit 1
while read -r unit prop value; do
  [[ "$unit" == "$2" && " $* " == *" --property=$prop "* ]] && echo "$value"
done <"$T/units"
exit 0
SH
cat >"$BIN/df" <<'SH'
#!/usr/bin/env bash
[[ "${!#}" == "$T/wt" ]] || exit 1
cat "$T/df"
SH
chmod +x "$BIN"/*

run() { # run → $out, $rc
  out="$(A8_CONFIG="$T/a8.env" A8_GUARD="$BIN/a8-guard" A8_TICK_LOGIC="$HERE/a8-tick-logic.sh" \
    A8_SYSTEMCTL="$BIN/systemctl" A8_DF="$BIN/df" bash "$SCRIPT" "$@" 2>"$T/err")"
  rc=$?
}
is() { # is <назва> <jq-вираз, що мусить бути true>
  if [[ $rc == 0 && "$(jq -s 'length' <<<"$out" 2>/dev/null)" == 1 ]] && jq -e "$2" <<<"$out" >/dev/null 2>&1; then
    ok "$1"
  else
    bad "$1 — rc=$rc, вивід: $out $(cat "$T/err")"
  fi
}
task() { # task <тека> <файл> <id> [executor]
  jq -nc --arg id "$3" --arg e "${4:-}" --arg s "$SECRET" \
    '{id: $id, prompt: $s, oracle: $s} + (if $e == "" then {} else {executor: $e} end)' >"$1/$2"
}
journal() { A8_CONFIG="$T/a8.env" bash "$BIN/a8-journal" "$@"; }

# ─── 1. Спокійний стан ──────────────────────────────────────────────────────
run
is "порожня черга: усі поля на місці" '
  (keys == ["at","disk","guard","last_run","planned_paused","queue","quota_invalid","quota_until","schema","stop","tick","today"])
  and .schema == 1 and .stop == false and .guard == "ok" and .planned_paused == false
  and .quota_until == null and .quota_invalid == false
  and .queue == {urgent: [], planned: [], running: [], failed: 0, done: 0, rejected: 0}
  and .today == {used: 0, limit: 12} and .last_run == null'
is "час знімка — UTC, щойно" '(.at | fromdate) as $t | (now - $t) < 60 and (now - $t) > -5'
is "тік: таймер живий, останній старт, зараз не йде" \
  '.tick == {timer: "active", last_start: "2025-12-22T10:40:00Z", running: false}'
is "диск" '.disk == {used_pct: 76, avail_gb: 52}'

# ─── 2. Черга ───────────────────────────────────────────────────────────────
task "$Q" 20261222T100000Z-b.json task-b gemini
task "$Q" 20261222T090000Z-z.json task-z
task "$Q/urgent" urgent-1.json hot gemini
task "$Q/running" 1.json now-1 gemini
touch -d '2020-01-01' "$Q/running/1.json" # mtime старий: час узяття — ctime
for i in 1 2 3; do task "$Q/done" "$i.json" "d$i"; done
task "$Q/failed" 1.json f1
task "$Q/failed" 2.json f2
echo '{' >"$Q/rejected/1.json"
: >"$Q/.enqueue.tmp"
run
is "плановий потік — у порядку тіку, з виконавцем" \
  '[.queue.planned[] | [.id, .executor]] == [["task-z", "claude"], ["task-b", "gemini"]]'
is "невідкладна й та, що виконується" '.queue.urgent[0].id == "hot" and .queue.running[0].id == "now-1"'
is "час узяття — коли задача потрапила в теку, а не коли її поставили" \
  '(.queue.running[0].since | fromdate) as $t | (now - $t) < 60'
is "кількості решти тек" '.queue | [.failed, .done, .rejected] == [2, 3, 1]'
if [[ "$out" != *"$SECRET"* ]]; then ok "тексту задач у виводі немає"; else bad "текст задачі у виводі"; fi

jq -nc --arg s "$SECRET x" '{id: $s, executor: $s}' >"$Q/20261222T110000Z-bad.json"
echo 'не json' >"$Q/20261222T120000Z-bad.json"
run
is "негодящий id чи не JSON — null, задача порахована" \
  '(.queue.planned | length) == 4 and .queue.planned[2].id == null and .queue.planned[2].executor == null and .queue.planned[3].id == null'
if [[ "$out" != *"$SECRET"* ]]; then ok "негодящий id не друкується"; else bad "негодящий id у виводі"; fi
rm "$Q"/2026122*bad.json
for i in {100..170}; do task "$Q" "9$i.json" "t$i"; done
run
is "список не довший за 50" '(.queue.planned | length) == 50 and .queue.planned[0].id == "task-z"'
setup
rmdir "$Q/urgent"
run
is "теки немає — null, а не порожньо" '.queue.urgent == null and .queue.planned == []'

# ─── 3. Запобіжники ─────────────────────────────────────────────────────────
setup
echo "$SECRET" >"$T/STOP"
run
is "kill switch" '.stop == true and .guard == "kill_switch"'
if [[ "$out" != *"$SECRET"* ]]; then ok "причина STOP не друкується"; else bad "причина STOP у виводі"; fi
rm "$T/STOP"
printf 'failed\nfailed\nfailed\n' >"$LOGS/last-results"
date -u >"$LOGS/planned-paused"
run
is "три падіння і пауза планового потоку" '.guard == "paused" and .planned_paused == true'
setup
echo 12 >"$LOGS/counter-$(date -u +%Y-%m-%d)"
run
is "денний ліміт" '.guard == "daily_limit" and .today == {used: 12, limit: 12}'
echo "$SECRET" >"$LOGS/counter-$(date -u +%Y-%m-%d)"
run
is "зіпсований лічильник — null, а не нуль" '.today.used == null'
setup
until=$(($(date +%s) + 3600))
echo "$until" >"$LOGS/quota-until"
run
is "пауза квоти: до якого часу" "(.quota_until | fromdate) == $until and .quota_invalid == false"
echo 1000 >"$LOGS/quota-until"
run
is "пауза квоти минула" '.quota_until == null and .quota_invalid == false'
echo "$SECRET" >"$LOGS/quota-until"
run
is "файл паузи не читається — сказано про це" '.quota_until == null and .quota_invalid == true'
setup
mv "$BIN/a8-guard" "$BIN/guard-off"
run
is "guard не запустився — guard_error, а не ok" '.guard == "guard_error"'
mv "$BIN/guard-off" "$BIN/a8-guard"

# ─── 4. Тік і диск ──────────────────────────────────────────────────────────
units() { printf '%s\n' "$@" >"$T/units"; }
units "a8-tick.timer ActiveState inactive" "a8-tick.timer LastTriggerUSec" "a8-tick.service ActiveState activating"
run
is "таймер стоїть, тік іде" '.tick == {timer: "inactive", last_start: null, running: true}'
units
run
is "systemd мовчить — усе null" '.tick == {timer: null, last_start: null, running: null}'
: >"$T/systemctl-hang"
start=$SECONDS
run
took=$((SECONDS - start))
rm "$T/systemctl-hang"
is "systemd завис — усе null" '.tick == {timer: null, last_start: null, running: null}'
if ((took < 5)); then ok "systemd завис — менше 5 с"; else bad "systemd завис — $took с"; fi
echo "df: помилка" >"$T/df"
run
is "df не відповів — null" '.disk == null'

# ─── 5. Останній прогін ─────────────────────────────────────────────────────
setup
journal append first human ok 60 m "$SECRET" exit_class=ok detail="$SECRET" oracle="$SECRET" executor=gemini
journal append second human failed 754 m "$SECRET" exit_class=deps detail="$SECRET" executor=gemini
journal event enqueue "$SECRET"
printf '{"event":"run","task":"обірв' >>"$LOGS/runs.log"
run
is "останній запис прогону; події й обірваний рядок минаються" \
  '.last_run | .task == "second" and .result == "failed" and .exit_class == "deps" and .executor == "gemini" and .duration_s == 754 and (.at | fromdate) > (now - 60)'
if [[ "$out" != *"$SECRET"* ]]; then ok "note, detail, oracle не друкуються"; else bad "вільний текст журналу у виводі"; fi
mv "$LOGS/runs.log" "$LOGS/runs.log.1"
: >"$LOGS/runs.log"
run
is "після ротації — з runs.log.1" '.last_run.task == "second"'
gzip "$LOGS/runs.log.1"
run
is "після ротації — з runs.log.1.gz" '.last_run.task == "second"'

# ─── 6. Лише читання, без аргументів ────────────────────────────────────────
before="$(cd "$T" && find logs queue wt -printf '%p %s %C@\n' | sort)"
run
after="$(cd "$T" && find logs queue wt -printf '%p %s %C@\n' | sort)"
if [[ "$before" == "$after" ]]; then ok "нічого не змінено"; else bad "змінено файли: $(diff <(echo "$before") <(echo "$after"))"; fi
run --help
if [[ $rc == 2 && -z "$out" ]]; then ok "аргумент — відмова"; else bad "аргумент: rc=$rc"; fi
out="$(A8_CONFIG="$T/немає" bash "$SCRIPT" 2>/dev/null)"
rc=$?
if [[ $rc == 2 && -z "$out" ]]; then ok "немає конфігу — код 2 і порожньо"; else bad "немає конфігу: rc=$rc"; fi

# ─── 7. Мутації ─────────────────────────────────────────────────────────────
if [[ -z "${A8_STATE_UNDER_TEST:-}" && $fail == 0 ]]; then
  src="$(<"$SCRIPT")"
  n=0
  mutate() { # mutate <назва> <було> <стало>
    local rest="${src#*"$2"}" m="$T/mut.$((++n)).sh"
    if [[ "$rest" == "$src" || "$rest" == *"$2"* ]]; then
      bad "мутант «$1»: текст не знайдено рівно один раз"
      return
    fi
    printf '%s\n' "${src/"$2"/"$3"}" >"$m"
    if ! bash -n "$m" 2>/dev/null; then
      bad "мутант «$1» ламає синтаксис"
    elif QUIET=1 A8_STATE_UNDER_TEST="$m" bash "$0" >/dev/null 2>&1; then
      bad "мутант ВИЖИВ: $1"
    else
      ok "мутанта вбито: $1"
    fi
  }
  mutate "id без перевірки" '{id: (.id | word)' '{id: .id'
  mutate "executor задачі без перевірки" '((.executor // "claude") | word), since' '(.executor // "claude"), since'
  mutate "порядок не тіку" 'LC_ALL=C sort | head' 'LC_ALL=C sort -r | head'
  mutate "список без межі" 'MAX_LIST=50' 'MAX_LIST=500'
  mutate "час постановки замість узяття" 'stat -c %Z' 'stat -c %Y'
  mutate "зіпсований запис зникає" ' || jq -nc '"'"'{id: null, executor: null, since: null}'"'" ''
  mutate "теки немає — порожньо" '    echo null
    return' '    echo "[]"
    return'
  mutate "guard завжди ok" 'check >/dev/null 2>&1 || grc=$?' 'check >/dev/null 2>&1 || true'
  mutate "зіпсована пауза квоти мовчить" '*) quota_invalid=true ;;' '*) ;;'
  mutate "минула пауза квоти — зіпсована" 'go | "go expired") ;;' 'go) ;;'
  mutate "зіпсований лічильник — нуль" '{1,6}$ ]] || used=null' '{1,6}$ ]] || used=0'
  mutate "systemd без межі часу" 'timeout "$STEP_S" "$SYSTEMCTL"' '"$SYSTEMCTL"'
  mutate "невідомий стан служби — не йде" '*) running=null ;;' '*) running=false ;;'
  mutate "тік, що йде, не видно" 'activating | active |' 'active |'
  mutate "лише живий журнал" 'for f in runs.log runs.log.1 runs.log.1.gz' 'for f in runs.log'
  mutate "журнал без .gz" 'runs.log.1 runs.log.1.gz' 'runs.log.1'
  mutate "обірваний рядок журналу валить читання" 'inputs | fromjson? |' 'inputs | fromjson |'
  mutate "події журналу рахуються прогонами" 'and .event == "run")' ')'
  mutate "перший прогін замість останнього" '| last // empty' '| first // empty'
  mutate "STOP не видно" '|| stop=true' '|| stop=false'
  mutate "паузи не видно" '|| paused=true' '|| paused=false'
  mutate "аргументи приймаються" '(($# == 0)) || die' 'true || die'
  mutate "диск — вільне замість зайнятого" 'used_pct\":$pct' 'used_pct\":$((100 - pct))'
fi

if ((fail)); then
  echo "FAIL"
  exit 1
fi
[[ -n "${QUIET:-}" ]] || echo "Усі тести пройдено."
