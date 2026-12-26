#!/usr/bin/env bash
# dash-a8.test.sh — тест приймання збирача «A8 зараз» (П-6 спринту 22.12, смуга Gemini).
#
# ЩО ДОВОДИТЬ. tools/scripts/dash-a8.sh питає в A8 одну фіксовану команду (`a8-state` через
# ключ лише для читання) і друкує розділ пульта `a8`: чи йде черга, чи живий таймер, останній
# прогін, диск, задачі по порядку. Невиміряне каже «не виміряно» і зеленим не стає; сирий
# вивід ssh і невідомі поля в розділ не потрапляють. Віджет показує рядки словами. Підключено.
#
# ЧОГО НЕ ДОВОДИТЬ. Що справжня A8 відповідає вчасно й саме так: ssh тут підроблений, а форму
# відповіді взято з шапки tools/scripts/a8-state.sh. Це yurii бачить очима на пульті.
#
# Правити цей файл виконавцю задачі заборонено (orchestrator-autonomy.md §8 п.1).
#
# Запуск: bash tools/acceptance/dash-a8.test.sh  (вихід 0 — прийнято)
# Для мутантів зразка: DASH_A8_UNDER_TEST — збирач, DASH_RENDER_UNDER_TEST — render.js.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${DASH_A8_UNDER_TEST:-$ROOT/tools/scripts/dash-a8.sh}"
RENDER="${DASH_RENDER_UNDER_TEST:-$ROOT/tools/dashboard/render.js}"
SCHEMA_SH="$ROOT/tools/scripts/dash-schema.sh"
fail=0
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}
for c in jq node; do
  command -v "$c" >/dev/null || {
    echo "✗ немає $c"
    exit 2
  }
done
if [[ ! -r "$SCRIPT" ]]; then
  echo "✗ немає tools/scripts/dash-a8.sh"
  echo "НЕ прийнято."
  exit 1
fi
unset DASH_SSH DASH_A8_TIMEOUT_S

T="$(mktemp -d)" || exit 2
[[ -n "$T" && -d "$T" ]] || exit 2
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
NOW=2026-12-28T12:00:00Z
SECRET="приватне-$(printf 'x%.0s' {1..24})"
export T SECRET

# ssh: `-G a8-ro` друкує налаштування, як справжній; `… a8-ro a8-state` — відповідь A8.
# Будь-що інше — чужа команда: записуємо й відмовляємо.
cat >"$T/bin/ssh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$T/ssh-calls"
if [[ " $* " == *" -G "* ]]; then
  printf 'user yurii\nhostname %s\nport 22\n' "$(cat "$T/hostname")"
  exit 0
fi
if [[ "$*" != *" a8-ro a8-state" || "$*" != *BatchMode=yes* ]]; then
  printf '%s\n' "$*" >>"$T/ssh-foreign"
  exit 126
fi
[[ -e "$T/hang" ]] && exec sleep 30
echo "ssh: $SECRET" >&2
cat "$T/reply"
exit "$(cat "$T/rc")"
SH
chmod +x "$T/bin/ssh"

BASE='{"schema":1,"at":"2026-12-28T11:59:50Z","stop":false,"guard":"ok","planned_paused":false,
 "quota_until":null,"quota_invalid":false,
 "tick":{"timer":"active","last_start":"2026-12-28T11:52:00Z","running":false},
 "today":{"used":7,"limit":12},
 "queue":{"urgent":[{"id":"hot-1","executor":"gemini","since":"2026-12-28T11:00:00Z"}],
  "planned":[{"id":"zeta-2","executor":"gemini","since":"2026-12-28T09:00:00Z"},{"id":"alpha-3","executor":"claude","since":"2026-12-28T10:00:00Z"}],
  "running":[{"id":"now-4","executor":"gemini","since":"2026-12-28T11:52:00Z"}],"failed":2,"done":30,"rejected":1},
 "last_run":{"task":"prev-5","result":"ok","exit_class":"success","executor":"gemini","at":"2026-12-28T11:40:00Z","duration_s":600},
 "disk":{"used_pct":76,"avail_gb":52}}'

N=0
run() { # run <jq-зміна відповіді A8> [ENV=…]… → $O, $rc
  O="$T/o$((++N)).json"
  echo a8.example >"$T/hostname"
  echo 0 >"$T/rc"
  jq -c "$1" <<<"$BASE" >"$T/reply" || exit 2
  collect "${@:2}"
}
collect() {
  env PATH="$T/bin:$PATH" "$@" timeout 60 bash "$SCRIPT" --now "$NOW" >"$O" 2>"$O.err"
  rc=$?
}
# expect <назва> <status> <черга> <таймер> <останній прогін> <диск>
expect() {
  local got want
  got="$(jq -c '[.status] + [.data.checks[] | .state]' "$O" 2>/dev/null)"
  want="$(jq -nc '$ARGS.positional' --args "${@:2}")"
  if [[ $rc -eq 0 && "$got" == "$want" ]] && [[ "$(bash "$SCHEMA_SH" validate "$O" 2>&1)" == ok ]] &&
    ! grep -qF -- "$SECRET" "$O" "$O.err" &&
    jq -e 'all(.data.checks[]; (.note | type == "string" and length > 0)) and (.data | has("queue"))
      and (.status == "ok" or .data.queue == null)' "$O" >/dev/null; then
    ok "$1"
  else
    bad "$1 — rc=$rc, очікував $want, маю ${got:-нічого}; валідність: $(bash "$SCHEMA_SH" validate "$O" 2>&1)$(grep -qF -- "$SECRET" "$O" "$O.err" && echo '; сирий вивід ssh у розділі чи stderr')"
  fi
}
note() { # note <назва> <id> <рядок>… — усі рядки є в note
  local n s miss=""
  n="$(jq -r --arg id "$2" '.data.checks[] | select(.id == $id) | .note' "$O" 2>/dev/null)"
  for s in "${@:3}"; do grep -qiF -- "$s" <<<"$n" || miss+=" «$s»"; done
  if [[ -z "$miss" ]]; then ok "$1"; else bad "$1 — у «$n» немає$miss"; fi
}
is() { # is <назва> <jq-вираз> <очікуваний JSON>
  local got
  got="$(jq -c "$2" "$O" 2>/dev/null)"
  if [[ "$got" == "$3" ]]; then ok "$1"; else bad "$1 — маю ${got:-нічого}, очікував $3"; fi
}
NM=not_measured

# ─── 1. Усе працює ──────────────────────────────────────────────────────────
run .
MAIN="$O"
expect "усе працює" ok ok ok ok ok
is "обгортка" '[.section, .title, .source, .origin, .interval_s, .collected_at, [.data.checks[].id]]' \
  '["a8","A8 зараз","tools/scripts/dash-a8.sh","measured",900,"2026-12-28T12:00:00Z",["work","tick","last_run","disk"]]'
note "черга: скільки задач узято сьогодні" work 7 12
note "останній прогін: яка задача" last_run prev-5
note "диск: відсоток і вільне місце" disk "76%" "52 ГБ"
is "час таймера й останнього прогону" '[.data.checks[1:3][] | .at]' '["2026-12-28T11:52:00Z","2026-12-28T11:40:00Z"]'
is "чекають: термінові попереду, далі порядок A8, а не абетка" '[.data.queue.waiting[] | [.id, .urgent, .executor, .since]]' \
  '[["hot-1",true,"gemini","2026-12-28T11:00:00Z"],["zeta-2",false,"gemini","2026-12-28T09:00:00Z"],["alpha-3",false,"claude","2026-12-28T10:00:00Z"]]'
is "виконується і лічильники" '.data.queue | [.running, .failed, .rejected]' \
  '[[{"id":"now-4","executor":"gemini","since":"2026-12-28T11:52:00Z"}],2,1]'

# ─── 2. Черга стоїть ────────────────────────────────────────────────────────
run '.stop = true | .guard = "kill_switch"'
expect "STOP — не працює" ok down ok ok ok
note "названо STOP" work STOP
run '.stop = true'
expect "STOP видно, навіть коли запобіжник каже ok" ok down ok ok ok
run '.guard = "kill_switch"'
expect "STOP бачить лише запобіжник — не працює" ok down ok ok ok
note "названо STOP і тут" work STOP
run '.guard = "paused" | .stop = null'
expect "пауза після падінь важить більше за невиміряний STOP" ok down ok ok ok
note "названо паузу" work пауз
run '.guard = "guard_error"'
expect "запобіжник зламався — не працює" ok down ok ok ok
run '.guard = "daily_limit" | .today.used = 12'
expect "денний ліміт — увага" ok warn ok ok ok
note "названо ліміт" work ліміт
run '.quota_until = "2026-12-28T13:00:00Z"'
expect "пауза квоти — увага" ok warn ok ok ok
note "названо квоту" work квот
run '.quota_until = "2026-12-28T11:00:00Z"'
expect "пауза квоти вже минула — працює" ok ok ok ok ok
run '.planned_paused = true'
expect "плановий потік стоїть — увага" ok warn ok ok ok
note "названо плановий потік" work планов
for f in '.stop = null' '.guard = null' '.guard = "новий-стан"' '.planned_paused = null'; do
  run "$f"
  expect "$f — не виміряно, а не «працює»" ok $NM ok ok ok
done
run '.today.used = null'
expect "лічильника немає — черга працює" ok ok ok ok ok
if ! jq -r '.data.checks[0].note' "$O" | grep -q null; then ok "лічильника немає — у примітці немає null"; else bad "у примітці null"; fi

# ─── 3. Таймер ──────────────────────────────────────────────────────────────
run '.tick.timer = "inactive"'
expect "таймер вимкнено — не працює" ok ok down ok ok
run '.tick.last_start = "2026-12-28T11:14:50Z" | .last_run.at = "2026-12-28T08:30:00Z"'
expect "45 хв без старту — ще працює" ok ok ok ok ok
run '.tick.last_start = "2026-12-28T11:14:49Z" | .last_run.at = "2026-12-28T08:30:00Z"'
expect "понад 45 хв без старту — не працює" ok ok down ok ok
run '.tick.last_start = "2026-12-28T08:00:00Z" | .tick.running = true | .last_run.at = "2026-12-28T08:30:00Z"'
expect "довга задача ще йде — працює" ok ok ok ok ok
run '.tick.last_start = "2026-12-28T08:00:00Z" | .last_run.at = "2026-12-28T11:50:00Z"'
expect "довга задача щойно скінчилась — працює" ok ok ok ok ok
run '.tick.last_start = "2026-12-28T08:00:00Z" | .tick.running = null | .last_run.at = "2026-12-28T08:30:00Z"'
expect "невідомо, чи йде задача, — не виміряно" ok ok $NM ok ok
run '.tick.last_start = null'
expect "старту не видно — не виміряно" ok ok $NM ok ok
run '.tick.timer = null'
expect "стану таймера не видно — не виміряно" ok ok $NM ok ok

# ─── 4. Останній прогін і диск ──────────────────────────────────────────────
run '.last_run.result = "failed" | .last_run.exit_class = "no_result"'
expect "останній прогін упав — увага" ok ok ok warn ok
note "названо задачу й причину" last_run prev-5 no_result
run '.last_run = null'
expect "прогонів не видно — не виміряно" ok ok ok $NM ok
for d in 79:ok 80:warn 89:warn 90:down; do
  run ".disk.used_pct = ${d%:*}"
  expect "диск ${d%:*}%" ok ok ok ok "${d#*:}"
done
run '.disk = null'
expect "диска не виміряно" ok ok ok ok $NM

# ─── 5. Черга не читається ──────────────────────────────────────────────────
run '.queue.planned = null'
is "планової черги не прочитано — «чекають» невідомо, а не порожньо" '.data.queue | [.waiting, .failed]' '[null,2]'
run '.queue.urgent = null'
is "термінової черги не прочитано — теж невідомо, решту виміряно" '[.status, .data.queue.waiting, .data.queue.failed]' '["ok",null,2]'
run '.queue.urgent = [] | .queue.planned = [{"id":null,"executor":null,"since":null}]'
is "зіпсований файл задачі лишається в черзі" '[.data.queue.waiting[].id]' '[null]'

# ─── 6. Відповідь, якій не можна вірити ─────────────────────────────────────
ALL="$NM $NM $NM $NM"
run ".extra = \"$SECRET\" | .queue.planned[0].prompt = \"$SECRET\""
expect "невідомі поля в розділ не йдуть" ok ok ok ok ok
run ".queue.planned[0].id = \"a b $SECRET\" | .last_run.result = \"failed\" | .last_run.task = \"<b>$SECRET\" | .last_run.exit_class = \"$SECRET\""
if ! grep -qF -- "$SECRET" "$O" "$O.err" && [[ $rc -eq 0 ]]; then ok "id чи назва не за формою — текст не проходить"; else bad "текст замість id потрапив у розділ (rc=$rc)"; fi
is "id не за формою стає null, задача лишається" '[.data.queue.waiting[].id]' '["hot-1",null,"alpha-3"]'
run '.queue.running[0].since = "2026-12-28T11:52:00+02:00" | .last_run.at = "учора"'
is "час не в UTC стає null" '[.data.queue.running[0].since, .data.checks[2].at]' '[null,null]'
run '.schema = 2'
# shellcheck disable=SC2086
expect "інша версія відповіді — error" error $ALL
for at in 2026-12-28T11:44:59Z 2026-12-28T12:15:01Z; do
  run ".at = \"$at\""
  # shellcheck disable=SC2086
  expect "годинники розходяться понад 15 хв ($at) — error" error $ALL
done
run '.at = "2026-12-28T11:45:00Z" | .tick.last_start = "2026-12-28T11:14:00Z" | .last_run.at = "2026-12-28T08:30:00Z"'
expect "вік рахується від годинника A8" ok ok ok ok ok
for reply in "" "<html>$SECRET" "[]" "$(jq -c . <<<"$BASE")$(jq -c . <<<"$BASE")"; do
  run .
  printf '%s\n' "$reply" >"$T/reply"
  collect
  # shellcheck disable=SC2086
  expect "відповідь «${reply:0:8}…» — error" error $ALL
done

# ─── 7. A8 не відповіла ─────────────────────────────────────────────────────
for code in 255 126 2; do
  run .
  echo $code >"$T/rc"
  collect
  # shellcheck disable=SC2086
  expect "ssh, код $code — error, хоч би що надруковано" error $ALL
done
# Без запису в налаштуваннях ssh -G повертає саму назву: ключа ще немає, і це не поломка.
run .
echo a8-ro >"$T/hostname"
echo 255 >"$T/rc"
collect
# shellcheck disable=SC2086
expect "a8-ro не налаштовано — не виміряно" $NM $ALL
note "сказано, що саме не налаштовано" work a8-ro
run . DASH_SSH="$T/немає"
# shellcheck disable=SC2086
expect "ssh немає — не виміряно" $NM $ALL
: >"$T/hang"
start=$SECONDS
run .
# shellcheck disable=SC2086
expect "A8 висить — error" error $ALL
if ((SECONDS - start < 9)); then ok "A8 висить — менше 9 с"; else bad "A8 висить — $((SECONDS - start)) с"; fi
start=$SECONDS
run . DASH_A8_TIMEOUT_S=1
# shellcheck disable=SC2086
expect "коротка межа — теж error" error $ALL
if ((SECONDS - start < 4)); then ok "DASH_A8_TIMEOUT_S=1 справді обриває"; else bad "DASH_A8_TIMEOUT_S=1 — $((SECONDS - start)) с"; fi
rm -f "$T/hang" "$T/ssh-calls"
run .
if [[ "$(grep -vc -- ' -G \|^-G ' "$T/ssh-calls")" == 1 ]]; then ok "за збір — один вхід на A8"; else bad "за збір — не один вхід на A8: $(cat "$T/ssh-calls")"; fi
if [[ -s "$T/ssh-calls" && ! -e "$T/ssh-foreign" ]]; then
  ok "на A8 — лише «a8-ro a8-state», без запиту пароля"
else
  bad "чужа команда чи без BatchMode=yes: $(cat "$T/ssh-foreign" 2>/dev/null)"
fi

# ─── 8. Віджет і підключення ────────────────────────────────────────────────
widget() { # widget <файл> [зараз]
  node -e '
    const R = require(require("node:path").resolve(process.argv[1]));
    const env = JSON.parse(require("node:fs").readFileSync(process.argv[2], "utf8"));
    process.stdout.write(R.renderSection(env, Date.parse(process.argv[3] || env.collected_at), {}));
  ' "$RENDER" "$1" "${2:-}" 2>/dev/null
}
body() { local h; h="$(widget "$1")"; [[ "$h" == *panel-b* ]] && printf '%s' "${h#*panel-b}"; }
has() { # has <назва> <html> <рядок>…
  local s miss=""
  for s in "${@:3}"; do grep -qF -- "$s" <<<"$2" || miss+=" «$s»"; done
  if [[ -n "$2" && -z "$miss" ]]; then ok "$1"; else bad "$1 — немає$miss"; fi
}
count() { grep -oE "\\b$2\\b" <<<"$1" | wc -l; }
# Кожен стан — один раз: працює, увага, не працює, не виміряно.
jq '.data.checks[0].title = "Черга <b>x</b>" | .data.checks[1].state = "warn" | .data.checks[2].state = "down"
  | .data.checks[2].note = "упав <i>раз</i>" | .data.checks[3].state = "not_measured"
  | .data.queue.waiting[1].id = "<u>z"' "$MAIN" >"$T/w1.json"
H="$(body "$T/w1.json")"
has "віджет: стани словами, текст екрановано" "$H" "Черга &lt;b&gt;x" "упав &lt;i&gt;раз" "&lt;u&gt;z" \
  "працює" "увага" "не працює" "не виміряно" "hot-1" "alpha-3" "now-4" "терміново" \
  "Виконується" "Чекають" "Упало"
got="$(count "$H" st-good) $(count "$H" st-warn) $(count "$H" st-crit) $(count "$H" st-none)"
if [[ "$got" == "1 1 1 1" ]]; then ok "віджет: кожен стан має свою позначку"; else bad "віджет: good/warn/crit/none = $got, очікував 1 1 1 1"; fi
a="${H%%hot-1*}" b="${H%%alpha-3*}"
if [[ -n "$H" && ${#a} -lt ${#b} && "$b" == *"&lt;u&gt;z"* ]]; then ok "віджет: порядок черги збережено"; else bad "віджет: порядок черги інший"; fi
F="$(jq '.data.queue.failed = 47' "$MAIN" >"$T/w6.json" && body "$T/w6.json")"
has "віджет: скільки задач упало" "$F" 47
clean() { [[ -n "$1" ]] && ! grep -qE 'undefined|\bnull\b|NaN|\[object|not_measured|&quot;(id|state)&quot;' <<<"$1"; }
if clean "$H"; then ok "віджет: немає сирого JSON, null, undefined"; else bad "віджет: сирий JSON, null або undefined"; fi
jq '.data.queue = {running: [], waiting: [], failed: 0, rejected: 0}' "$MAIN" >"$T/w2.json"
E="$(body "$T/w2.json")"
has "віджет: порожня черга так і названа" "$E" "порожня"
jq '.data.queue.waiting = [{id: null, executor: null, since: null, urgent: false}] | .data.queue.running = null' "$MAIN" >"$T/w3.json"
H="$(body "$T/w3.json")"
if clean "$H" && ! grep -qF порожня <<<"$H"; then ok "віджет: невідоме не показано як порожнє"; else bad "віджет: null у черзі показано як порожню чергу або сирим"; fi
jq '.status = "error"' "$MAIN" >"$T/w4.json"
H="$(widget "$T/w4.json")"
if [[ "$H" == *prev-5* ]] && ! grep -qE '\bst-good\b' <<<"$H"; then ok "розділ error — рядки видно, зеленого немає"; else bad "розділ error — рядків немає або є зелене"; fi
H="$(widget "$MAIN" 2026-12-28T13:00:00Z)"
if [[ "$H" == *prev-5* ]] && ! grep -qE '\bst-good\b' <<<"$H"; then ok "знімок годинної давнини — зеленого немає"; else bad "знімок годинної давнини — є зелене"; fi
jq '.data = {} | .status = "error"' "$MAIN" >"$T/w5.json"
H="$(widget "$T/w5.json")"
if [[ "$H" == *panel-b* ]] && clean "$H"; then ok "віджет без даних не падає"; else bad "віджет без даних упав"; fi

LINE='a8|dash-a8.sh|A8 зараз|tools/scripts/dash-a8.sh|900'
if grep -qxF "  \"$LINE\"" "$ROOT/tools/scripts/dash-collect.sh"; then
  ok "dash-collect.sh: рядок збирача a8 у COLLECTORS"
else
  bad "dash-collect.sh: немає рядка «$LINE» у COLLECTORS"
fi
if grep -E 'key: "a8"' "$ROOT/tools/dashboard/index.html" | grep -q 'tab: "state"'; then
  ok "index.html: розділ a8 — у вкладці «Стан»"
else
  bad "index.html: немає { key: \"a8\", …, tab: \"state\" } у SECTIONS (одним рядком)"
fi

if ((fail == 0)); then
  echo "Прийнято."
  exit 0
fi
echo "НЕ прийнято."
exit 1
