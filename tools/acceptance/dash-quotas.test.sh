#!/usr/bin/env bash
# dash-quotas.test.sh — тест приймання збирача «Квоти ШІ» (смуга Gemini, пілот).
#
# ЩО ДОВОДИТЬ. tools/scripts/dash-quotas.sh розбирає вивід `agy -p '/usage'` у розділ
# пульта `quotas`: кожен рядок квоти → пул, вікно (тиждень / 5 год), залишок, час
# скидання в UTC, а для тижневого вікна — темп витрати (under / on / over). Без
# agy чи з нерозпізнаним виводом розділ чесно каже not_measured / error і не
# переносить сирий вивід у знімок. Розділ проходить dash-schema.sh validate і
# підключений у dash-collect.sh.
#
# ЧОГО НЕ ДОВОДИТЬ. Що справжній agy на T470 друкує саме такий формат: фікстура —
# дослівний вивід від yurii 2026-12-16. Змінить agy формат — розділ стане error, і
# це видно на пульті, а не мовчки.
#
# Правити цей файл виконавцю задачі заборонено (orchestrator-autonomy.md §8 п.1).
#
# Запуск: bash tools/acceptance/dash-quotas.test.sh  (вихід 0 — прийнято)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${DASH_QUOTAS_UNDER_TEST:-$ROOT/tools/scripts/dash-quotas.sh}"
SCHEMA_SH="$ROOT/tools/scripts/dash-schema.sh"
fail=0
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}

command -v jq >/dev/null || {
  echo "✗ немає jq"
  exit 2
}
if [[ ! -r "$SCRIPT" ]]; then
  echo "✗ немає tools/scripts/dash-quotas.sh"
  echo "НЕ прийнято."
  exit 1
fi

# Змінні з середовища запуску не мають підмінити заглушки: інакше на машині з DASH_AGY
# тест кликав би справжній agy (рецензія #379, Hydrogen).
unset DASH_AGY DASH_QUOTAS_TIMEOUT_S

T="$(mktemp -d)" || exit 2
[[ -n "$T" && -d "$T" ]] || exit 2
trap 'rm -rf "$T"' EXIT

# Дослівний вивід yurii 2026-12-16 (T470).
cat >"$T/usage.txt" <<'EOF'
Quota:
Gemini Models          Weekly Limit Remaining     92%  2026-12-22 01:01 CET
Gemini Models          Five Hour Limit Remaining  98%  2026-12-16 18:01 CET
Claude and GPT models  Weekly Limit Remaining     56%  2026-12-23 02:27 CET
Claude and GPT models  Five Hour Limit Remaining  67%  2026-12-16 16:00 CET
EOF

# run <файл-виходу> [ENV=...] -- [аргументи скрипта]: stdout → файл, $rc — код виходу.
run() {
  local out="$1"
  shift
  local envs=()
  while (($#)) && [[ "$1" != -- ]]; do
    envs+=("$1")
    shift
  done
  [[ "${1:-}" == -- ]] && shift
  env "${envs[@]}" timeout 60 bash "$SCRIPT" "$@" >"$out" 2>"$out.err"
  rc=$?
}

valid() { [[ "$(bash "$SCHEMA_SH" validate "$1" 2>&1)" == ok ]]; }
row() { # row <файл> <пул> <week|5h> → JSON рядка
  jq -c --arg p "$2" --arg w "$3" '.data.pools[] | select(.pool == $p and .window == $w)' "$1" 2>/dev/null
}

NOW=2026-12-18T12:00:00Z

# ─── 1. --from: вивід yurii, середина тижня ──────────────────────────────────
O="$T/o1.json"
run "$O" -- --from "$T/usage.txt" --now "$NOW"
if [[ $rc -eq 0 ]] && valid "$O"; then
  ok "--from: код 0, обгортка проходить dash-schema.sh validate"
else
  bad "--from: rc=$rc або обгортка невалідна: $(cat "$O" "$O.err" 2>/dev/null | head -5)"
fi
if [[ "$(jq -r '[.section, .title, .status, .origin, .interval_s] | join("|")' "$O" 2>/dev/null)" == "quotas|Квоти ШІ|ok|reading|3600" ]]; then
  ok "--from: section quotas, «Квоти ШІ», ok, origin reading (показ, переданий людиною), 3600 с"
else
  bad "--from: поля обгортки — $(jq -c '{section, title, status, origin, interval_s}' "$O" 2>/dev/null)"
fi
if [[ "$(jq -r '.data.pools | length' "$O" 2>/dev/null)" == 4 ]] &&
  [[ "$(jq -r '[.data.pools[] | .pool + "/" + .window] | join(",")' "$O" 2>/dev/null)" == "Gemini Models/week,Gemini Models/5h,Claude and GPT models/week,Claude and GPT models/5h" ]]; then
  ok "чотири рядки в порядку виводу agy, вікна week і 5h"
else
  bad "рядки — $(jq -c '[.data.pools[]? | {pool, window}]' "$O" 2>/dev/null)"
fi

# Тиждень Gemini: скидання 22.12 01:01 CET = 00:01Z; початок вікна 15.12 00:01Z;
# на 18.12 12:00Z минуло 302340 с з 604800 → 49%. Витрачено 8% → темп under.
G="$(row "$O" "Gemini Models" week)"
if [[ "$(jq -r '[.remaining_pct, .used_pct, .elapsed_pct, .reset_at, .pace] | map(tostring) | join("|")' <<<"$G" 2>/dev/null)" == "92|8|49|2026-12-22T00:01:00Z|under" ]]; then
  ok "Gemini, тиждень: 92% лишилось, 8% витрачено, 49% тижня минуло, скидання в UTC, темп under"
else
  bad "Gemini, тиждень — $G"
fi
# Тиждень Claude/GPT: скидання 23.12 02:27 CET = 01:27Z; минуло 210780 с → 34%; витрачено 44 → on.
C="$(row "$O" "Claude and GPT models" week)"
if [[ "$(jq -r '[.remaining_pct, .used_pct, .elapsed_pct, .reset_at, .pace] | map(tostring) | join("|")' <<<"$C" 2>/dev/null)" == "56|44|34|2026-12-23T01:27:00Z|on" ]]; then
  ok "Claude/GPT, тиждень: 44% витрачено при 34% тижня — темп on"
else
  bad "Claude/GPT, тиждень — $C"
fi
G5="$(row "$O" "Gemini Models" 5h)"
if [[ "$(jq -r '[.remaining_pct, .used_pct, .reset_at] | map(tostring) | join("|")' <<<"$G5" 2>/dev/null)" == "98|2|2026-12-16T17:01:00Z" ]] &&
  [[ "$(jq -r '[has("pace"), has("elapsed_pct")] | map(tostring) | join("|")' <<<"$G5" 2>/dev/null)" == "false|false" ]]; then
  ok "Gemini, 5 год: 98% лишилось, 2% витрачено, скидання 17:01Z, полів pace і elapsed_pct немає (лише для тижня)"
else
  bad "Gemini, 5 год — $G5"
fi

# ─── 2. Межі темпу: поріг 15 відсоткових пунктів, межа — ще on ──────────────
mkusage() { # mkusage <файл> <залишок Gemini тиждень, %>
  sed "s/Weekly Limit Remaining     92%/Weekly Limit Remaining     $2%/" "$T/usage.txt" >"$1"
}
pace_of() { # pace_of <залишок%> → темп тижня Gemini на $NOW (минуло 49%)
  mkusage "$T/u-$1.txt" "$1"
  run "$T/p-$1.json" -- --from "$T/u-$1.txt" --now "$NOW"
  jq -r '.data.pools[] | select(.pool == "Gemini Models" and .window == "week") | .pace' "$T/p-$1.json" 2>/dev/null
}
[[ "$(pace_of 67)" == under ]] && ok "витрачено 33 при 49 минулого — under (33 + 15 < 49)" || bad "витрачено 33 при 49 — очікував under, отримав «$(pace_of 67)»"
[[ "$(pace_of 66)" == on ]] && ok "витрачено 34 при 49 — межа, ще on" || bad "витрачено 34 при 49 — очікував on, отримав «$(pace_of 66)»"
[[ "$(pace_of 36)" == on ]] && ok "витрачено 64 при 49 — межа, ще on" || bad "витрачено 64 при 49 — очікував on, отримав «$(pace_of 36)»"
[[ "$(pace_of 35)" == over ]] && ok "витрачено 65 при 49 — over (65 > 49 + 15)" || bad "витрачено 65 при 49 — очікував over, отримав «$(pace_of 35)»"

# ─── 2а. elapsed_pct обмежене 0..100 ────────────────────────────────────────
# Після скидання (вивід застарів) — 100; до початку тижневого вікна — 0.
elapsed_at() { # elapsed_at <now> → elapsed_pct|pace тижня Gemini
  run "$T/e.json" -- --from "$T/usage.txt" --now "$1"
  jq -r '.data.pools[] | select(.pool == "Gemini Models" and .window == "week") | "\(.elapsed_pct)|\(.pace)"' "$T/e.json" 2>/dev/null
}
got="$(elapsed_at 2026-12-23T00:00:00Z)"
[[ "$got" == "100|under" ]] && ok "now після скидання — elapsed_pct 100 (не більше), темп under" || bad "now після скидання — очікував «100|under», отримав «$got»"
got="$(elapsed_at 2026-12-14T00:00:00Z)"
[[ "$got" == "0|on" ]] && ok "now до початку тижневого вікна — elapsed_pct 0 (не менше), темп on" || bad "now до початку вікна — очікував «0|on», отримав «$got»"

# ─── 3. Літній час (CEST) і невідомий пул ───────────────────────────────────
cat >"$T/summer.txt" <<'EOF'
Quota:
Other Models           Weekly Limit Remaining     10%  2026-07-22 01:01 CEST
EOF
O="$T/o3.json"
run "$O" -- --from "$T/summer.txt" --now 2026-07-20T12:00:00Z
R="$(row "$O" "Other Models" week)"
if [[ "$(jq -r '.reset_at' <<<"$R" 2>/dev/null)" == 2026-07-21T23:01:00Z ]]; then
  ok "CEST переведено в UTC (01:01 CEST = 23:01Z попереднього дня); пул з новою назвою не загублено"
else
  bad "CEST чи новий пул — $(cat "$O" 2>/dev/null | head -3)"
fi

# ─── 4. Без --from: сам кличе agy -p /usage, origin measured ────────────────
mkdir -p "$T/bin"
cat >"$T/bin/agy" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >"$T/agy-args"
cat "$T/usage.txt"
EOF
chmod +x "$T/bin/agy"
O="$T/o4.json"
run "$O" PATH="$T/bin:$PATH" -- --now "$NOW"
if [[ $rc -eq 0 ]] && valid "$O" && [[ "$(jq -r '.status + "|" + .origin' "$O")" == "ok|measured" ]] &&
  [[ "$(cat "$T/agy-args" 2>/dev/null)" == "-p /usage" ]] && [[ "$(jq -r '.data.pools | length' "$O")" == 4 ]]; then
  ok "без --from: викликає agy рівно з «-p /usage», origin measured, 4 рядки"
else
  bad "без --from — rc=$rc, аргументи agy «$(cat "$T/agy-args" 2>/dev/null)», $(head -c 300 "$O" 2>/dev/null)"
fi

# DASH_AGY на справжню заглушку поза PATH — скрипт кличе саме її.
mkdir -p "$T/alt"
cat >"$T/alt/agy-alt" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >"$T/agy-alt-args"
cat "$T/usage.txt"
EOF
chmod +x "$T/alt/agy-alt"
O="$T/o4b.json"
# У PATH лежить інша робоча заглушка: DASH_AGY має перемогти її, а не бути запасним
# варіантом після пошуку в PATH (дельта-рецензія #379, Hydrogen п. 3).
rm -f "$T/agy-args"
run "$O" PATH="$T/bin:$PATH" DASH_AGY="$T/alt/agy-alt" -- --now "$NOW"
if [[ $rc -eq 0 ]] && valid "$O" && [[ "$(jq -r '.status + "|" + .origin' "$O" 2>/dev/null)" == "ok|measured" ]] &&
  [[ "$(cat "$T/agy-alt-args" 2>/dev/null)" == "-p /usage" ]] && [[ ! -e "$T/agy-args" ]]; then
  ok "DASH_AGY на заглушку поза PATH — скрипт кличе саме її (не agy з PATH), з «-p /usage»"
else
  bad "DASH_AGY — rc=$rc, аргументи «$(cat "$T/agy-alt-args" 2>/dev/null)», $(head -c 300 "$O" 2>/dev/null)"
fi

# ─── 5. agy немає → not_measured, код 0, валідно ────────────────────────────
O="$T/o5.json"
run "$O" DASH_AGY="$T/немає-agy" -- --now "$NOW"
if [[ $rc -eq 0 ]] && valid "$O" && [[ "$(jq -r .status "$O")" == not_measured ]]; then
  ok "agy немає (DASH_AGY на неіснуючий шлях) — not_measured, код 0"
else
  bad "agy немає — rc=$rc, $(head -c 300 "$O" 2>/dev/null)"
fi

# ─── 6. Нерозпізнаний вивід → error, сирий вивід не переноситься ────────────
SECRET="tok-$(printf 'x%.0s' {1..24})-не-публікувати"
cat >"$T/bin/agy" <<EOF
#!/usr/bin/env bash
echo "Щось нове: $SECRET"
EOF
O="$T/o6.json"
run "$O" PATH="$T/bin:$PATH" -- --now "$NOW"
if [[ $rc -eq 0 ]] && valid "$O" && [[ "$(jq -r .status "$O")" == error ]] &&
  ! grep -qF -- "$SECRET" "$O" "$O.err"; then
  ok "нерозпізнаний вивід — error, сирий текст не потрапив ні в обгортку, ні в stderr"
else
  bad "нерозпізнаний вивід — rc=$rc, $(head -c 300 "$O" 2>/dev/null)"
fi

# ─── 7. agy падає / висне → error, код 0 ────────────────────────────────────
printf '#!/usr/bin/env bash\nexit 3\n' >"$T/bin/agy"
O="$T/o7.json"
run "$O" PATH="$T/bin:$PATH" -- --now "$NOW"
if [[ $rc -eq 0 ]] && valid "$O" && [[ "$(jq -r .status "$O")" == error ]]; then
  ok "agy вийшов з кодом 3 — error, код 0"
else
  bad "agy падає — rc=$rc, $(head -c 300 "$O" 2>/dev/null)"
fi
printf '#!/usr/bin/env bash\nsleep 30\n' >"$T/bin/agy"
O="$T/o8.json"
start=$SECONDS
run "$O" PATH="$T/bin:$PATH" DASH_QUOTAS_TIMEOUT_S=1 -- --now "$NOW"
if [[ $rc -eq 0 ]] && ((SECONDS - start < 15)) && valid "$O" && [[ "$(jq -r .status "$O")" == error ]]; then
  ok "agy висне — DASH_QUOTAS_TIMEOUT_S=1 обриває, error, код 0"
else
  bad "agy висне — rc=$rc за $((SECONDS - start)) с, $(head -c 300 "$O" 2>/dev/null)"
fi

# ─── 8. Підключено в dash-collect.sh ────────────────────────────────────────
if grep -qE '^[[:space:]]*"quotas\|dash-quotas\.sh\|Квоти ШІ\|tools/scripts/dash-quotas\.sh\|3600"' "$ROOT/tools/scripts/dash-collect.sh"; then
  ok "dash-collect.sh: рядок збирача quotas у COLLECTORS"
else
  bad "dash-collect.sh: немає рядка «quotas|dash-quotas.sh|Квоти ШІ|tools/scripts/dash-quotas.sh|3600» у COLLECTORS"
fi

if ((fail == 0)); then
  echo "Прийнято."
  exit 0
fi
echo "НЕ прийнято."
exit 1
