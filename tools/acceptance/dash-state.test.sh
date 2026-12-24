#!/usr/bin/env bash
# dash-state.test.sh — тест приймання збирача «Стан: чи працює система» (П-5 спринту 22.12,
# смуга Gemini).
#
# ЩО ДОВОДИТЬ. tools/scripts/dash-state.sh друкує розділ пульта `state` з чотирма рядками:
# оркестратор (вік серцебиття), CI на main, staging, бекап. Рядок, якого не вдалося
# виміряти, каже «не виміряно» і зеленим не стає; текст приватних записів у розділ не
# потрапляє; збирач нічого не пише в GitHub. Віджет показує рядки словами. Підключено.
#
# ЧОГО НЕ ДОВОДИТЬ. Що справжній GitHub відповідає вчасно і що staging справді живий:
# gh і curl тут підроблені. Це yurii бачить очима на пульті.
#
# Правити цей файл виконавцю задачі заборонено (orchestrator-autonomy.md §8 п.1).
#
# Запуск: bash tools/acceptance/dash-state.test.sh  (вихід 0 — прийнято)
# Для мутантів зразка: DASH_STATE_UNDER_TEST — збирач, DASH_RENDER_UNDER_TEST — render.js.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${DASH_STATE_UNDER_TEST:-$ROOT/tools/scripts/dash-state.sh}"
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
  echo "✗ немає tools/scripts/dash-state.sh"
  echo "НЕ прийнято."
  exit 1
fi
unset DASH_GH DASH_CURL DASH_STATE_TIMEOUT_S

T="$(mktemp -d)" || exit 2
[[ -n "$T" && -d "$T" ]] || exit 2
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/base"
NOW=2026-12-22T12:00:00Z
SECRET="приватне-$(printf 'x%.0s' {1..24})"

# ─── Підроблені gh і curl ───────────────────────────────────────────────────
# gh: лише читання (GET). Відповіді — з теки $FX; виклики — у $T/gh-calls. Без --paginate
# віддає одну сторінку коментарів, з ним — дві підряд, як справжній.
cat >"$T/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$T/gh-calls"
[[ -e "$FX/gh-hang" ]] && exec sleep 30
[[ "${1:-}" == api ]] || exit 1
shift
method="" q="" path="" pages=0 slurp=0 expr=""
while (($#)); do
  case "$1" in
    -X | --method) method="$2"; shift 2 ;;
    --method=*) method="${1#*=}"; shift ;;
    -X?*) method="${1#-X}"; shift ;;
    -f | -F | --field | --raw-field) q+="&$2"; [[ -n "$method" ]] || method=POST; shift 2 ;;
    -f?* | -F?* | --field=* | --raw-field=*) q+="&$(sed -E 's/^(--[a-z-]+=|-[fF])//' <<<"$1")"; [[ -n "$method" ]] || method=POST; shift ;;
    --input) [[ -n "$method" ]] || method=POST; shift 2 ;;
    --input=*) [[ -n "$method" ]] || method=POST; shift ;;
    -H | --header | --hostname | --cache | -p | --preview) shift 2 ;;
    -q | --jq) expr="$2"; shift 2 ;;
    --paginate) pages=1; shift ;;
    --slurp) slurp=1; shift ;;
    -*) shift ;;
    *) path="$1"; shift ;;
  esac
done
if [[ "${method:-GET}" != GET ]]; then echo "$method $path" >>"$T/gh-writes"; exit 1; fi
u="$path"; [[ "$u" == *\?* ]] || u+="?"
u="$(printf '%b' "$(sed 's/%/\\x/g' <<<"/${u#/}$q")")"
reply() { if [[ -n "$expr" ]]; then jq -r "$expr" "$1"; else cat "$1"; fi; }
case "$u" in
  /repos/stjurik/flatcraft/actions/workflows/ci.yml/runs\?*branch=main*)
    [[ -e "$FX/ci-fail" ]] && { echo "HTTP 502 $SECRET" >&2; exit 1; }
    reply "$FX/runs.json" ;;
  /repos/stjurik/flatcraft/actions/*) reply "$T/runs-other.json" ;;
  /repos/stjurik/hart-inbox/issues\?*labels=спринт*)
    [[ -e "$FX/inbox-fail" ]] && { echo "HTTP 404 $SECRET" >&2; exit 1; }
    [[ "$u" == *state=all* || "$u" == *state=closed* ]] && { reply "$T/issues-closed.json"; exit; }
    reply "$FX/issues.json" ;;
  /repos/stjurik/hart-inbox/issues/*/comments\?*)
    n="${u#*/issues/}"; n="${n%%/*}"
    [[ "$u" =~ [\?\&]page=([0-9]+) ]] && p="${BASH_REMATCH[1]}" || p=1
    if ((pages && slurp)); then jq -s . "$FX/comments-$n-1.json" "$FX/comments-$n-2.json"
    elif ((pages)); then reply "$FX/comments-$n-1.json"; reply "$FX/comments-$n-2.json"
    elif [[ -e "$FX/comments-$n-$p.json" ]]; then reply "$FX/comments-$n-$p.json"
    else echo '[]'; fi ;;
  *) echo "gh-заглушка: невідомий шлях $u" >&2; exit 1 ;;
esac
SH
# curl: адреса відповідає, доки її немає в $FX/down. Код — і через -w, і через -f.
cat >"$T/bin/curl" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$T/curl-calls"
[[ -e "$FX/curl-hang" ]] && exec sleep 30
f=0 w="" o="" codes=0 urls=()
while (($#)); do
  case "$1" in
    -w | --write-out) w="$2"; shift 2 ;;
    -o | --output) o="$2"; shift 2 ;;
    -m | --max-time | --connect-timeout | -H | --header | --retry | -A | --max-redirs) shift 2 ;;
    --fail | --fail-with-body) f=1; shift ;;
    --*) shift ;;
    -*) [[ "$1" == *f* ]] && f=1; [[ "$1" == *o ]] && { o="$2"; shift; }; [[ "$1" == *w ]] && { w="$2"; shift; }; shift ;;
    *) urls+=("$1"); shift ;;
  esac
done
rc=0
for u in "${urls[@]}"; do
  case "$u" in https://staging.hart.crimea.ua | https://staging.hart.crimea.ua/ | https://api-staging.hart.crimea.ua/health) code=200 ;; *) code=404 ;; esac
  while read -r d how; do [[ "$u" == *"//$d"* ]] && code="$how"; done <"$FX/down"
  [[ -n "$o" ]] || echo "$SECRET"
  if [[ "$code" == 000 ]]; then rc=7; elif ((code >= 400 && f)); then rc=22; fi
  [[ -z "$w" ]] || printf '%b' "$(sed -E "s/%\{(http_code|response_code)\}/$code/g; s/%\{[a-z_]+\}//g" <<<"$w")"
done
exit $rc
SH
chmod +x "$T/bin/gh" "$T/bin/curl"
export T SECRET

# ─── Фікстури: базова — усе працює ──────────────────────────────────────────
run_() { # run_ <status> <conclusion|null> <sha> <updated_at>
  jq -nc --arg s "$1" --arg c "$2" --arg sha "$3" --arg u "$4" \
    '{status: $s, conclusion: (if $c == "null" then null else $c end), head_branch: "main", event: "push", head_sha: $sha, updated_at: $u,
      run_started_at: $u, created_at: $u, html_url: ("https://github.com/stjurik/flatcraft/actions/runs/" + $sha[0:4])}'
}
runs() { jq -sc '{total_count: length, workflow_runs: .}'; }
com() { # com <created_at> <updated_at> <текст>
  jq -nc --arg c "$1" --arg u "$2" --arg b "$3" '{id: 1, created_at: $c, updated_at: $u, user: {login: "stjurik"}, body: $b}'
}
B="$T/base"
: >"$B/down"
{ run_ completed success aaaa1111bbbb2222 2026-12-22T10:00:00Z; run_ completed failure cccc1111bbbb2222 2026-12-22T08:00:00Z; } | runs >"$B/runs.json"
run_ completed failure dddd1111bbbb2222 2026-12-22T11:59:00Z | runs >"$T/runs-other.json"
jq -nc '[{number: 72, title: "Спринт", state: "open", labels: [{name: "спринт"}], created_at: "2026-12-20T08:00:00Z"}]' >"$B/issues.json"
jq -nc '[{number: 60, title: "Старий спринт", state: "closed", labels: [{name: "спринт"}], created_at: "2026-12-10T08:00:00Z"}]' >"$T/issues-closed.json"
# Свіжіший коментар іншої ролі лише згадує серцебиття — це не ознака життя оркестратора.
com 2026-12-22T11:55:00Z 2026-12-22T11:55:00Z "Архітектор → оркестратор: **Серцебиття** бачу $SECRET" | jq -sc . >"$B/comments-72-1.json"
com 2026-12-20T13:30:00Z 2026-12-22T11:20:00Z "**Серцебиття** — 2026-12-22 11:20 UTC, сесія Sonnet.
- крок: $SECRET" | jq -sc . >"$B/comments-72-2.json"

fx() { # fx <назва> — копія базової фікстури, стає поточною
  FX="$T/$1"
  export FX
  cp -r "$B" "$FX"
}
run() { # run <файл-виходу> [ENV=…]… → $rc
  local out="$1"
  shift
  env PATH="$T/bin:$PATH" "$@" timeout 60 bash "$SCRIPT" --now "$NOW" >"$out" 2>"$out.err"
  rc=$?
}
valid() { [[ "$(bash "$SCHEMA_SH" validate "$1" 2>&1)" == ok ]]; }
clean() { ! grep -qF -- "$SECRET" "$1" "$1.err"; }
# expect <назва> <файл> <status> <оркестратор> <ci> <staging> <бекап>
expect() {
  local got want
  got="$(jq -c '[.status] + [.data.checks[] | .state]' "$2" 2>/dev/null)"
  want="$(jq -nc '$ARGS.positional' --args "${@:3}")"
  if [[ $rc -eq 0 && "$got" == "$want" ]] && valid "$2" && clean "$2" &&
    jq -e 'all(.data.checks[]; (.note | type == "string" and length > 0))' "$2" >/dev/null; then
    ok "$1"
  else
    bad "$1 — rc=$rc, очікував $want, маю ${got:-нічого}; валідність: $(bash "$SCHEMA_SH" validate "$2" 2>&1)$(clean "$2" || echo "; сирий текст джерела у виводі")"
  fi
}
note() { # note <назва> <файл> <id> <рядок>…  — усі рядки є в note
  local n s miss=""
  n="$(jq -r --arg id "$3" '.data.checks[] | select(.id == $id) | .note' "$2" 2>/dev/null)"
  for s in "${@:4}"; do grep -qiF -- "$s" <<<"$n" || miss+=" «$s»"; done
  if [[ -z "$miss" ]]; then ok "$1"; else bad "$1 — у «$n» немає$miss"; fi
}

# ─── 1. Усе працює ──────────────────────────────────────────────────────────
fx main
O="$T/o1.json"
run "$O"
expect "усе працює: чотири рядки, бекап — не виміряно (джерела ще немає)" "$O" ok ok ok ok not_measured
got="$(jq -c '[.section, .title, .origin, .interval_s, .collected_at, [.data.checks[].id]]' "$O" 2>/dev/null)"
if [[ "$got" == '["state","Стан: чи працює система","measured",900,"2026-12-22T12:00:00Z",["orchestrator","ci","staging","backup"]]' ]]; then
  ok "обгортка: state, назва, 900 с, порядок рядків"
else
  bad "обгортка — $got"
fi
got="$(jq -c '[.data.checks[:2][] | .at]' "$O" 2>/dev/null)"
if [[ "$got" == '["2026-12-22T11:20:00Z","2026-12-22T10:00:00Z"]' ]]; then
  ok "час серцебиття — updated_at його коментаря (друга сторінка), час CI — завершення перевірки"
else
  bad "at — $got: серцебиття з першої сторінки, чужий коментар або created_at?"
fi
note "CI: короткий коміт" "$O" ci aaaa1111
note "бекап: названо, чого бракує" "$O" backup "#394"

# ─── 2. Оркестратор ─────────────────────────────────────────────────────────
hb() { com 2026-12-20T13:30:00Z "$1" "${2:-**Серцебиття** — крок}" | jq -sc . >"$FX/comments-72-2.json"; }
fx hb-edge && hb 2026-12-22T09:00:00Z
O="$T/o2.json"
run "$O"
expect "серцебиття рівно 3 год — ще працює" "$O" ok ok ok ok not_measured
fx hb-old && hb 2026-12-22T08:59:59Z
run "$O"
expect "серцебиття 3 год 1 с — не працює" "$O" ok down ok ok not_measured
fx hb-older && hb 2026-12-22T05:30:00Z
run "$O"
note "мовчання названо в годинах" "$O" orchestrator "6 год"
fx hb-none && echo '[]' >"$FX/comments-72-2.json"
run "$O"
expect "серцебиття немає зовсім — не працює" "$O" ok down ok ok not_measured
fx hb-future && hb 2026-12-22T14:00:00Z
run "$O"
expect "серцебиття з майбутнього — не виміряно, а не «працює»" "$O" ok not_measured ok ok not_measured
A8="## Серцебиття оркестратора
host: A8
at: 2026-12-22T11:50:00Z
result: ok
ok_at: %s
sig: 00"
fx hb-a8 && hb 2026-12-22T11:50:00Z "${A8/\%s/2026-12-22T11:45:00Z}"
run "$O"
expect "серцебиття A8 — працює" "$O" ok ok ok ok not_measured
if [[ "$(jq -r '.data.checks[0].at' "$O")" == 2026-12-22T11:45:00Z ]]; then ok "A8: час — ok_at"; else bad "A8: час — $(jq -r '.data.checks[0].at' "$O"), а не ok_at"; fi
fx hb-a8-old && hb 2026-12-22T11:50:00Z "${A8/\%s/2026-12-22T07:00:00Z}"
run "$O"
expect "A8 відмічається, але останній успішний крок 5 год тому — не працює" "$O" ok down ok ok not_measured
fx hb-a8-never && hb 2026-12-22T11:50:00Z "${A8/\%s/—}"
run "$O"
expect "A8 без жодного успішного кроку — не працює" "$O" ok down ok ok not_measured
# Свіже серцебиття — по черзі в кожному з двох записів: брати завжди перший чи завжди останній не можна.
two() { # two <назва> <серцебиття #72> <серцебиття #90>
  fx "$1"
  jq -nc '[72, 90] | map({number: ., title: "Спринт", state: "open", labels: [{name: "спринт"}], created_at: "2026-12-20T08:00:00Z"})' >"$FX/issues.json"
  hb "$2"
  echo '[]' >"$FX/comments-90-2.json"
  com 2026-12-22T00:30:00Z "$3" "**Серцебиття** — новий спринт" | jq -sc . >"$FX/comments-90-1.json"
}
two two-new 2026-12-22T01:00:00Z 2026-12-22T11:30:00Z
run "$O"
expect "два відкриті спринти: свіже серцебиття в новішому" "$O" ok ok ok ok not_measured
two two-old 2026-12-22T11:30:00Z 2026-12-22T01:00:00Z
run "$O"
expect "два відкриті спринти: свіже серцебиття в старішому" "$O" ok ok ok ok not_measured
fx no-sprint && echo '[]' >"$FX/issues.json"
run "$O"
expect "немає відкритого запису спринту — не виміряно" "$O" ok not_measured ok ok not_measured

# ─── 3. CI ──────────────────────────────────────────────────────────────────
ci() { runs >"$FX/runs.json"; }
fx ci-red && { run_ completed failure eeee1111bbbb2222 2026-12-22T11:00:00Z; run_ completed success aaaa1111bbbb2222 2026-12-22T10:00:00Z; } | ci
O="$T/o3.json"
run "$O"
expect "останній завершений CI червоний — не працює" "$O" ok ok down ok not_measured
note "червоний CI: короткий коміт" "$O" ci eeee1111
fx ci-timeout && run_ completed timed_out eeee1111bbbb2222 2026-12-22T11:00:00Z | ci
run "$O"
expect "CI timed_out — не працює" "$O" ok ok down ok not_measured
fx ci-running && { run_ in_progress null ffff1111bbbb2222 2026-12-22T11:50:00Z; run_ completed failure eeee1111bbbb2222 2026-12-22T11:00:00Z; } | ci
run "$O"
expect "нова перевірка йде — судить остання завершена" "$O" ok ok down ok not_measured
note "сказано, що йде нова перевірка, і названо коміт завершеної" "$O" ci "йде" eeee1111
fx ci-running-green && { run_ in_progress null ffff1111bbbb2222 2026-12-22T11:50:00Z; run_ completed success aaaa1111bbbb2222 2026-12-22T10:00:00Z; } | ci
run "$O"
expect "нова перевірка йде після зеленої — працює" "$O" ok ok ok ok not_measured
note "зелена завершена: сказано, що йде нова, і названо коміт" "$O" ci "йде" aaaa1111
fx ci-cancelled && { run_ completed cancelled ffff1111bbbb2222 2026-12-22T11:50:00Z; run_ completed success aaaa1111bbbb2222 2026-12-22T10:00:00Z; } | ci
run "$O"
expect "скасована перевірка пропускається" "$O" ok ok ok ok not_measured
fx ci-none && run_ queued null ffff1111bbbb2222 2026-12-22T11:50:00Z | ci
run "$O"
expect "жодної завершеної перевірки — не виміряно" "$O" ok ok not_measured ok not_measured

# ─── 4. Staging ─────────────────────────────────────────────────────────────
O="$T/o4.json"
fx st-api && echo "api-staging.hart.crimea.ua 502" >"$FX/down"
run "$O"
expect "API staging відповідає 502 — не працює" "$O" ok ok ok down not_measured
note "названо, що саме не відповідає" "$O" staging API
fx st-web && echo "staging.hart.crimea.ua 000" >"$FX/down"
run "$O"
expect "сайт staging мовчить — не працює" "$O" ok ok ok down not_measured
note "названо сайт" "$O" staging сайт

# ─── 5. Джерела немає або воно впало ────────────────────────────────────────
O="$T/o5.json"
fx gh-ci-fail && : >"$FX/ci-fail"
run "$O"
expect "GitHub не віддав CI — error, решта рядків є" "$O" error ok not_measured ok not_measured
fx gh-inbox-fail && : >"$FX/inbox-fail"
run "$O"
expect "GitHub не віддав записів — error, решта рядків є" "$O" error not_measured ok ok not_measured
fx gh-html && echo "<html>$SECRET" >"$FX/runs.json"
run "$O"
expect "замість JSON — сторінка: error" "$O" error ok not_measured ok not_measured
fx no-gh
run "$O" DASH_GH="$T/немає"
expect "gh немає — not_measured, staging виміряно" "$O" not_measured not_measured not_measured ok not_measured
fx no-curl
run "$O" DASH_CURL="$T/немає"
expect "curl немає — not_measured, решту виміряно" "$O" not_measured ok ok not_measured not_measured
fx offline && : >"$FX/ci-fail" && : >"$FX/inbox-fail" &&
  printf '%s\n' "staging.hart.crimea.ua 000" "api-staging.hart.crimea.ua 000" >"$FX/down"
run "$O"
expect "мовчить усе — це мережа машини, а не падіння staging" "$O" error not_measured not_measured not_measured not_measured

# dash-collect.sh обриває збирач на 10-й секунді: завислі джерела мусять вкластися.
fx hang && : >"$FX/gh-hang" && : >"$FX/curl-hang"
start=$SECONDS
run "$O"
took=$((SECONDS - start))
expect "усі джерела висять — розділ усе одно є" "$O" error not_measured not_measured not_measured not_measured
if ((took < 9)); then ok "усі джерела висять — менше 9 с"; else bad "усі джерела висять — $took с"; fi
start=$SECONDS
run "$O" DASH_STATE_TIMEOUT_S=1
if ((SECONDS - start < 4)); then ok "DASH_STATE_TIMEOUT_S=1 справді обриває"; else bad "DASH_STATE_TIMEOUT_S=1 — $((SECONDS - start)) с"; fi

if [[ -s "$T/gh-calls" && ! -e "$T/gh-writes" ]]; then ok "GitHub — лише читання"; else bad "записи в GitHub або gh не кликано: $(cat "$T/gh-writes" 2>/dev/null)"; fi

# ─── 6. Віджет і підключення ────────────────────────────────────────────────
widget() {
  node -e '
    const R = require(require("node:path").resolve(process.argv[1]));
    const env = JSON.parse(require("node:fs").readFileSync(process.argv[2], "utf8"));
    process.stdout.write(R.renderSection(env, Date.parse(env.collected_at), {}));
  ' "$RENDER" "$1" 2>/dev/null
}
body() { local h; h="$(widget "$1")"; [[ "$h" == *panel-b* ]] && printf '%s' "${h#*panel-b}"; }
has() { # has <назва> <html> <рядок>…
  local s miss=""
  for s in "${@:3}"; do grep -qF -- "$s" <<<"$2" || miss+=" «$s»"; done
  if [[ -n "$2" && -z "$miss" ]]; then ok "$1"; else bad "$1 — немає$miss"; fi
}
count() { grep -oE "\\b$2\\b" <<<"$1" | wc -l; }
jq '.data.checks[0].title = "Орк <b>x</b>" | .data.checks[2].state = "down" | .data.checks[2].note = "API <i>мовчить</i>"' "$T/o1.json" >"$T/w1.json"
H="$(body "$T/w1.json")"
has "віджет: рядки словами, назви й примітки екрановано" "$H" "Орк &lt;b&gt;x" "API &lt;i&gt;мовчить" "працює" "не працює" "не виміряно" "aaaa1111" "#394"
if [[ "$(count "$H" st-good) $(count "$H" st-crit) $(count "$H" st-none)" == "2 1 1" ]]; then
  ok "віджет: два зелені, один червоний, один сірий"
else
  bad "віджет: st-good/st-crit/st-none = $(count "$H" st-good)/$(count "$H" st-crit)/$(count "$H" st-none), очікував 2/1/1"
fi
if [[ -n "$H" ]] && ! grep -qE 'undefined|\bnull\b|NaN|\[object|not_measured|&quot;(id|state)&quot;' <<<"$H"; then
  ok "віджет: немає сирого JSON, null, undefined"
else
  bad "віджет: сирий JSON, null або undefined"
fi
jq '.status = "error"' "$T/w1.json" >"$T/w2.json"
H="$(widget "$T/w2.json")"
if [[ -n "$H" ]] && grep -qF aaaa1111 <<<"$H" && ! grep -qE '\bst-good\b' <<<"$H"; then ok "розділ error — рядки видно, зеленого немає"; else bad "розділ error — рядків немає або є зелене"; fi
jq '.collected_at = "2026-12-22T11:00:00Z"' "$T/w1.json" >"$T/w3.json"
H="$(node -e 'const R = require(require("node:path").resolve(process.argv[1])); const e = JSON.parse(require("node:fs").readFileSync(process.argv[2], "utf8"));
  process.stdout.write(R.renderSection(e, Date.parse("2026-12-22T12:00:00Z"), {}));' "$RENDER" "$T/w3.json" 2>/dev/null)"
if [[ -n "$H" ]] && ! grep -qE '\bst-good\b' <<<"$H"; then ok "знімок годинної давнини — зеленого немає"; else bad "знімок годинної давнини — є зелене"; fi
jq '.data = {} | .status = "error"' "$T/w1.json" >"$T/w4.json"
H="$(widget "$T/w4.json")"
if [[ -n "$H" ]] && ! grep -qE 'undefined|\bnull\b' <<<"$H"; then ok "віджет без data.checks не падає"; else bad "віджет без data.checks упав"; fi

if grep -qE '^[[:space:]]*"state\|dash-state\.sh\|Стан: чи працює система\|tools/scripts/dash-state\.sh\|900"' "$ROOT/tools/scripts/dash-collect.sh"; then
  ok "dash-collect.sh: рядок збирача state у COLLECTORS"
else
  bad "dash-collect.sh: немає рядка «state|dash-state.sh|Стан: чи працює система|tools/scripts/dash-state.sh|900» у COLLECTORS"
fi
if grep -E 'key: "state"' "$ROOT/tools/dashboard/index.html" | grep -q 'tab: "state"'; then
  ok "index.html: розділ state — у вкладці «Стан»"
else
  bad "index.html: немає { key: \"state\", …, tab: \"state\" } у SECTIONS (одним рядком)"
fi

if ((fail == 0)); then
  echo "Прийнято."
  exit 0
fi
echo "НЕ прийнято."
exit 1
