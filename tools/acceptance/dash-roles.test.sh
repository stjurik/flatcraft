#!/usr/bin/env bash
# dash-roles.test.sh — тест приймання збирача «Довідка: ролі й моделі» (П-3 спринту 22.12,
# смуга Gemini).
#
# ЩО ДОВОДИТЬ. tools/scripts/dash-roles.sh зводить реєстр ролей, стан іспиту кожної
# моделі й перелік `agy models` в один розділ пульта `roles`: хто в якій ролі, з якого
# пулу, за яким рішенням; і окремо — моделі, які в agy є, а ролі не мають. Чого не
# виміряно (agy немає, іспит не порахувався), те розділ називає і зеленим не стає.
# Віджет показує це словами, а не сирим JSON. Збирач підключено до пульта.
#
# ЧОГО НЕ ДОВОДИТЬ. Що `agy models` не змінить вигляду: фікстура повторює вивід від
# 22.12.2026 (рядок-заголовок, далі «ідентифікатор, табуляція, назва»). Не знайде збирач
# жодного ідентифікатора — розділ стане error, а не порожнім.
#
# Правити цей файл виконавцю задачі заборонено (orchestrator-autonomy.md §8 п.1).
#
# Запуск: bash tools/acceptance/dash-roles.test.sh  (вихід 0 — прийнято)
# Для мутантів зразка: DASH_ROLES_UNDER_TEST — збирач, DASH_RENDER_UNDER_TEST — render.js.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${DASH_ROLES_UNDER_TEST:-$ROOT/tools/scripts/dash-roles.sh}"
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
  echo "✗ немає tools/scripts/dash-roles.sh"
  echo "НЕ прийнято."
  exit 1
fi
# Змінні з середовища запуску не мають підмінити заглушки.
unset DASH_AGY DASH_ROLES_TIMEOUT_S DASH_ROLES_REGISTRY DASH_ROLES_SUMMARY

T="$(mktemp -d)" || exit 2
[[ -n "$T" && -d "$T" ]] || exit 2
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"

# ─── Фікстури: малий реєстр тієї самої форми, що docs/promts/model-registry.json ──
cat >"$T/registry.json" <<'JSON'
{
  "schema_version": 1,
  "pools": [
    { "id": "sub", "title": "Підписка", "usage_name": null },
    { "id": "g", "title": "agy «Gemini»", "usage_name": "Gemini Models" }
  ],
  "models": [
    { "id": "main", "title": "Модель А", "family": "gemini", "effort": "high", "pool": "g", "agy_id": "gemini-9-alpha-high", "journal": ["Gemini 9 Alpha (High)"], "exam_from": null, "status": "active" },
    { "id": "second", "title": "Модель Б", "family": "gemini", "effort": "medium", "pool": "g", "agy_id": "gemini-9-beta-medium", "journal": ["Gemini 9 Beta (Medium)"], "exam_from": null, "status": "active" },
    { "id": "human", "title": "Модель В", "family": "claude", "effort": null, "pool": "sub", "agy_id": null, "journal": [], "exam_from": null, "status": "active" },
    { "id": "next", "title": "Модель Г", "family": "gemini", "effort": "high", "pool": "g", "agy_id": "gemini-gamma-high", "journal": [], "exam_from": null, "status": "exam" },
    { "id": "gone", "title": "Модель Д", "family": "gemini", "effort": "low", "pool": "g", "agy_id": "gemini-8-delta-low", "journal": ["Gemini 8 Delta (Low)"], "exam_from": null, "status": "retired" }
  ],
  "roles": [
    { "id": "review", "title": "Рецензент <b>PR</b>", "input": "diff", "output": "вердикт", "never": "правки" },
    { "id": "lead", "title": "Ведучий", "input": "план", "output": "задачі", "never": "merge" }
  ],
  "assignments": [
    { "role": "review", "model": "next", "order": 3, "when": "іспит", "status": "exam", "decision": { "date": "2026-12-20", "ref": "запис #69" } },
    { "role": "review", "model": "second", "order": 2, "when": "А не відповіла", "status": "active", "decision": { "date": "2026-10-31", "ref": "§3.1" } },
    { "role": "review", "model": "main", "order": 1, "when": null, "status": "active", "decision": { "date": "2026-12-02", "ref": "запис #31" } },
    { "role": "lead", "model": "main", "order": 1, "when": "потім", "status": "planned", "decision": { "date": "2026-12-22", "ref": "ADR" } },
    { "role": "lead", "model": "human", "order": 1, "when": null, "status": "active", "decision": { "date": "2026-11-19", "ref": "запис #27" } }
  ],
  "history": [
    { "date": "2026-10-20", "role": "review", "from": "gone", "to": "second", "why": "стара", "ref": "§1" },
    { "date": "2026-12-02", "role": "review", "from": "second", "to": "main", "why": "зникла", "ref": "§2" }
  ]
}
JSON
cat >"$T/summary.sh" <<'SH'
#!/usr/bin/env bash
cat <<'OUT'
| Модель | Викликів усього | У вікні | З вигадками | Частка | Вигадок | Знахідок | Вердикт |
| ------ | --------------- | ------- | ----------- | ------ | ------- | -------- | ------- |
| Gemini 8 Delta (Low) | 66 | 0 | 0 | — | 0 | — | рано судити (0/10) |
| Gemini 9 Alpha (High) (окрема сесія) | 2 | 2 | 0 | 0% | 0 | 1 | рано судити (2/10) |
| Gemini 9 Alpha (High) | 55 | 10 | 3 | 30% | 4 | 46 | Рев'юер тримається; поза іспитом: 45 |
| невідомо → Gemini 9 Alpha (High) | 1 | 1 | 1 | 100% | 2 | 3 | рано судити (1/10) |
OUT
SH
SECRET="tok-$(printf 'x%.0s' {1..24})-не-публікувати"
{
  printf '%s\n' "Fetching available models..." "$SECRET"
  printf '%s\t%s\n' \
    gemini-9-alpha-low "Gemini 9 Alpha (Low)" \
    gemini-9-alpha-high "Gemini 9 Alpha (High)" \
    gemini-9-beta-medium "Gemini 9 Beta (Medium)" \
    gemini-gamma-xhigh "Gemini Gamma (XHigh)" \
    gemini-9-omega-medium "Gemini 9 Omega (Medium)" \
    gemini-9-omega-high "Gemini 9 Omega (High)" \
    gemini-9-omega-high "Gemini 9 Omega (High)" \
    gemini-8-delta-low "Gemini 8 Delta (Low)" \
    claude-zeta-7-1-thinking "Claude Zeta 7.1 (Thinking)"
} >"$T/models.txt"
stub_agy() { # stub_agy <тіло>
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >"%s/agy-args"\n%s\n' "$T" "$1" >"$T/bin/agy"
  chmod +x "$T/bin/agy"
}
stub_agy "cat '$T/models.txt'"

NOW=2026-12-22T12:00:00Z
run() { # run <файл-виходу> [ENV=…]… — збирач на фікстурах, $rc — код виходу
  local out="$1"
  shift
  env PATH="$T/bin:$PATH" DASH_ROLES_REGISTRY="$T/registry.json" DASH_ROLES_SUMMARY="$T/summary.sh" "$@" \
    timeout 60 bash "$SCRIPT" --now "$NOW" >"$out" 2>"$out.err"
  rc=$?
}
valid() { [[ "$(bash "$SCHEMA_SH" validate "$1" 2>&1)" == ok ]]; }
is() { # is <назва> <файл> <фільтр jq> <очікуваний compact JSON>
  local got
  got="$(jq -c "$3" "$2" 2>/dev/null)"
  if [[ "$got" == "$4" ]]; then ok "$1"; else bad "$1 — очікував $4, маю ${got:-нічого}"; fi
}
clean() { ! grep -qF -- "$SECRET" "$1" "$1.err"; }

# ─── 1. Повний збір ─────────────────────────────────────────────────────────
O="$T/o1.json"
run "$O"
if [[ $rc -eq 0 ]] && valid "$O"; then ok "код 0, обгортка проходить dash-schema.sh validate"; else
  bad "rc=$rc або обгортка невалідна: $(head -c 300 "$O" "$O.err" 2>/dev/null)"
fi
is "обгортка: roles, «Довідка: ролі й моделі», ok, measured, 3600 с" "$O" \
  '[.section, .title, .status, .origin, .interval_s, .collected_at]' \
  '["roles","Довідка: ролі й моделі","ok","measured",3600,"2026-12-22T12:00:00Z"]'
is "ролі — у порядку реєстру, з входом, виходом і забороною" "$O" \
  '[.data.roles[] | [.id, .title, .input, .output, .never]]' \
  '[["review","Рецензент <b>PR</b>","diff","вердикт","правки"],["lead","Ведучий","план","задачі","merge"]]'
is "моделі ролі — за order, запланована остання" "$O" \
  '[.data.roles[] | [.models[] | [.title, .order, .status]]]' \
  '[[["Модель А",1,"active"],["Модель Б",2,"active"],["Модель Г",3,"exam"]],[["Модель В",1,"active"],["Модель А",1,"planned"]]]'
is "у моделі — рівень, назва пулу, умова й рішення" "$O" \
  '.data.roles[0].models[1] | [.effort, .pool, .when, .decision.date, .decision.ref]' \
  '["medium","agy «Gemini»","А не відповіла","2026-10-31","§3.1"]'
is "іспит — рядок саме цієї моделі, не «… (окрема сесія)» і не «невідомо → …»" "$O" \
  '.data.roles[0].models[0].exam | [.calls, .in_window, .fabricated, .verdict]' \
  "[55,10,3,\"Рев'юер тримається; поза іспитом: 45\"]"
is "немає рядка іспиту чи мітки журналу — exam null, а не нулі" "$O" \
  '[.data.roles[0].models[1].exam, .data.roles[0].models[2].exam, .data.roles[1].models[0].exam]' '[null,null,null]'
is "без ролі: рівні однієї моделі — один рядок; знята модель позначена відомою" "$O" \
  '[.data.unassigned | sort_by(.model)[] | [.model, (.levels | sort), .known]]' \
  '[["claude-zeta-7-1",["thinking"],false],["gemini-8-delta",["low"],true],["gemini-9-omega",["high","medium"],false]]'
is "agy — ok; історія замін — новіші вгорі, з назвами моделей і ролі" "$O" \
  '[.data.agy, [.data.history[] | [.date, .role, .from, .to, .why, .ref]]]' \
  '["ok",[["2026-12-02","Рецензент <b>PR</b>","Модель Б","Модель А","зникла","§2"],["2026-10-20","Рецензент <b>PR</b>","Модель Д","Модель Б","стара","§1"]]]'
if [[ "$(cat "$T/agy-args" 2>/dev/null)" == models ]] && clean "$O"; then
  ok "agy викликано рівно з «models»; решти його виводу в розділі немає"
else
  bad "аргументи agy «$(cat "$T/agy-args" 2>/dev/null)» або сирий вивід потрапив у розділ"
fi

# DASH_AGY перемагає agy з PATH.
mkdir -p "$T/alt"
printf '#!/usr/bin/env bash\necho gemini-9-sigma-low\n' >"$T/alt/agy-alt"
chmod +x "$T/alt/agy-alt"
O="$T/o1b.json"
run "$O" DASH_AGY="$T/alt/agy-alt"
is "DASH_AGY перемагає agy з PATH" "$O" '[.data.unassigned[].model]' '["gemini-9-sigma"]'

# ─── 2. Чого не виміряно — названо, і не зелене ─────────────────────────────
degraded() { # degraded <назва> <файл> <status> <data.agy>
  local got
  got="$(jq -c '[.status, .data.agy, .data.unassigned, (.data.roles | length)]' "$2" 2>/dev/null)"
  if [[ $rc -eq 0 ]] && valid "$2" && clean "$2" && [[ "$got" == "[\"$3\",\"$4\",null,2]" ]]; then
    ok "$1"
  else
    bad "$1 — rc=$rc, ${got:-нічого}"
  fi
}
O="$T/o2.json"
run "$O" DASH_AGY="$T/немає-agy"
degraded "agy немає — not_measured; ролі є, unassigned null (не порожній список)" "$O" not_measured not_measured
stub_agy "cat '$T/models.txt'; exit 3"
O="$T/o3.json"
run "$O"
degraded "agy вийшов з кодом 3 — error, хоч перелік і надруковано" "$O" error error
stub_agy "echo 'Sign in first: $SECRET' | tee /dev/stderr"
O="$T/o4.json"
run "$O"
degraded "у виводі agy жодного ідентифікатора — error, сирий вивід не переноситься" "$O" error error
stub_agy "exec sleep 30"
O="$T/o5.json"
start=$SECONDS
run "$O" DASH_ROLES_TIMEOUT_S=1
took=$((SECONDS - start))
degraded "agy висне, DASH_ROLES_TIMEOUT_S=1 — error" "$O" error error
if ((took < 4)); then ok "DASH_ROLES_TIMEOUT_S=1 справді обриває"; else bad "DASH_ROLES_TIMEOUT_S=1 — чекали $took с"; fi
# dash-collect.sh дає збирачу 10 с, а підрахунок іспиту на справжньому журналі йде близько
# 4 с (виміряно 22.12). Завис agy — розділ мусить устигнути, інакше пропадуть і ролі.
printf '#!/usr/bin/env bash\nsleep 4\nexec bash "%s"\n' "$T/summary.sh" >"$T/summary-slow.sh"
O="$T/o5b.json"
start=$SECONDS
run "$O" DASH_ROLES_SUMMARY="$T/summary-slow.sh"
took=$((SECONDS - start))
degraded "agy висне, підрахунок 4 с — error, ролі є" "$O" error error
is "agy висне — іспит, який порахувався, лишається" "$O" '.data.roles[0].models[0].exam.calls' 55
if ((took < 9)); then ok "без DASH_ROLES_TIMEOUT_S: agy висне, підрахунок 4 с — разом менше 9 с"; else bad "agy висне, підрахунок 4 с — разом $took с: dash-collect.sh обірве весь збирач на 10-й"; fi
stub_agy "cat '$T/models.txt'"

printf '#!/usr/bin/env bash\nbash "%s"\necho "відмова: %s" >&2\nexit 2\n' "$T/summary.sh" "$SECRET" >"$T/summary-bad.sh"
O="$T/o6.json"
run "$O" DASH_ROLES_SUMMARY="$T/summary-bad.sh"
if [[ $rc -eq 0 ]] && valid "$O" && clean "$O" &&
  [[ "$(jq -c '[.status, ([.data.roles[].models[].exam] | unique), (.data.roles | length)]' "$O")" == '["error",[null],2]' ]]; then
  ok "підрахунок іспиту впав — error, часткових чисел немає, ролі лишились"
else
  bad "підрахунок іспиту впав — rc=$rc, $(jq -c '[.status, [.data.roles[]?.models[]?.exam]]' "$O" 2>/dev/null)"
fi
echo '{"models": [' >"$T/broken.json"
for f in "$T/broken.json" "$T/немає.json"; do
  O="$T/o7.json"
  run "$O" DASH_ROLES_REGISTRY="$f"
  if [[ $rc -eq 0 ]] && valid "$O" && [[ "$(jq -r .status "$O")" == error ]]; then
    ok "реєстр $(basename "$f") не читається — error, код 0"
  else
    bad "реєстр $(basename "$f") — rc=$rc, $(head -c 200 "$O" 2>/dev/null)"
  fi
done

# ─── 3. Справжній реєстр репозиторію ────────────────────────────────────────
O="$T/o8.json"
env PATH="$T/bin:$PATH" DASH_ROLES_SUMMARY="$T/summary.sh" timeout 60 bash "$SCRIPT" --now "$NOW" >"$O" 2>"$O.err"
want="$(jq -c '[.roles[].id]' "$ROOT/docs/promts/model-registry.json" 2>/dev/null)"
if [[ -n "$want" ]] && valid "$O" && [[ "$(jq -c '[.data.roles[].id]' "$O")" == "$want" ]]; then
  ok "без DASH_ROLES_REGISTRY читає docs/promts/model-registry.json — усі ролі на місці"
else
  bad "справжній реєстр — $(jq -c '[.data.roles[]?.id]' "$O" 2>/dev/null), очікував ${want:-файл docs/promts/model-registry.json}"
fi

# Мілкий клон (CI, dash-collect.test.sh сценарій 16): agy-stats-summary.sh там відмовляє,
# бо порядок іспиту бере з історії git. Це «не виміряно», а не поломка.
S="$T/shallow"
O="$T/o9.json"
if git clone -q --depth 1 -- "file://$ROOT" "$S" 2>/dev/null && [[ "$(git -C "$S" rev-parse --is-shallow-repository)" == true ]]; then
  cp "$SCRIPT" "$S/tools/scripts/dash-roles.sh"
  cp "$ROOT/docs/promts/model-registry.json" "$S/docs/promts/model-registry.json"
  env PATH="$T/bin:$PATH" timeout 60 bash "$S/tools/scripts/dash-roles.sh" --now "$NOW" >"$O" 2>"$O.err"
  got="$(jq -c '[.status, .data.agy, ([.data.roles[].id] == $want), ([.data.roles[].models[].exam] | unique)]' --argjson want "${want:-null}" "$O" 2>/dev/null)"
  if valid "$O" && [[ "$got" == '["not_measured","ok",true,[null]]' ]]; then
    ok "мілкий клон без DASH_ROLES_SUMMARY — not_measured, ролі є, іспиту немає"
  else
    bad "мілкий клон без DASH_ROLES_SUMMARY — ${got:-нічого}, очікував not_measured, усі ролі, exam null"
  fi
else
  echo "✗ не вдалося підготувати мілкий клон"
  exit 2
fi

# agy-stats-summary.sh без аргументу бере журнал репо з ПОТОЧНОЇ теки. Пульт збирають і з
# іншої теки (розклад), тож збирач мусить назвати своє репо: перейти туди або дати шлях.
R="$T/mini"
O="$T/o10.json"
mkdir -p "$R/tools/scripts" "$R/tools/dashboard" "$R/docs/promts/inputs" && git -c init.defaultBranch=main init -q "$R" || exit 2
cp "$SCRIPT" "$R/tools/scripts/dash-roles.sh"
cp "$SCHEMA_SH" "$R/tools/scripts/"
cp "$ROOT/tools/dashboard/snapshot.schema.json" "$R/tools/dashboard/"
cp "$T/registry.json" "$R/docs/promts/model-registry.json"
cat >"$R/tools/scripts/agy-stats-summary.sh" <<SH
#!/usr/bin/env bash
f="\${1:-\$(git rev-parse --show-toplevel)/docs/promts/inputs/agy-stats.md}"
[[ "\$(cd "\$(dirname "\$f")" && pwd -P)" == "$(cd "$R/docs/promts/inputs" && pwd -P)" ]] || exit 2
exec bash "$T/summary.sh"
SH
(cd / && env PATH="$T/bin:$PATH" timeout 60 bash "$R/tools/scripts/dash-roles.sh" --now "$NOW" >"$O" 2>"$O.err")
is "запуск із чужої теки — іспит рахується за журналом свого репо" "$O" \
  '[.status, .data.roles[0].models[0].exam.calls]' '["ok",55]'

# ─── 4. Віджет і підключення ────────────────────────────────────────────────
widget() { # widget <файл-обгортки> → HTML розділу
  node -e '
    const R = require(require("node:path").resolve(process.argv[1]));
    const env = JSON.parse(require("node:fs").readFileSync(process.argv[2], "utf8"));
    process.stdout.write(R.renderSection(env, Date.parse(env.collected_at), {}));
  ' "$RENDER" "$1" 2>/dev/null
}
H="$(widget "$T/o1.json")"
miss=""
for s in "Рецензент &lt;b&gt;PR&lt;/b&gt;" "Ведучий" "Модель А" "Модель Б" "Модель В" "Модель Г" "agy «Gemini»" "Підписка" \
  "diff" "вердикт" "правки" "план" "задачі" "А не відповіла" "стара" "gemini-8-delta" \
  "поза іспитом: 45" "запис #31" "2026-12-02" "gemini-9-omega" "claude-zeta-7-1" "Без ролі" "merge" "зникла"; do
  grep -qF -- "$s" <<<"$H" || miss+=" «$s»"
done
if [[ -n "$H" && -z "$miss" ]]; then ok "віджет: ролі, моделі, пул, іспит, рішення, «Без ролі», історія"; else bad "віджет: немає$miss"; fi
if [[ -n "$H" ]] && ! grep -qE '<b>PR</b>|без віджета|&quot;(title|order)&quot;|undefined|\bnull\b|\[object' <<<"$H"; then
  ok "віджет: назви екрановано, немає сирого JSON, null чи undefined"
else
  bad "віджет: сирий HTML, JSON, null або undefined"
fi
# «не виміряно» є і в позначці стану розділу, тож тут дивимось лише на тіло (panel-b).
H="$(widget "$T/o2.json")"
B="${H#*panel-b}"
if [[ "$B" != "$H" ]] && grep -qF "Модель А" <<<"$B" && grep -qiF "не виміряно" <<<"$B" && ! grep -qE '\bst-good\b' <<<"$H"; then
  ok "віджет без agy: ролі видно, про моделі без ролі сказано «не виміряно», зеленого немає"
else
  bad "віджет без agy — ролей немає, не сказано «не виміряно» або є зелена позначка"
fi
H="$(widget "$T/o7.json")"
if [[ -n "$H" ]] && ! grep -qE 'undefined|\bnull\b' <<<"$H"; then ok "віджет без data.roles не падає"; else bad "віджет без data.roles упав"; fi

if grep -qE '^[[:space:]]*"roles\|dash-roles\.sh\|Довідка: ролі й моделі\|tools/scripts/dash-roles\.sh\|3600"' "$ROOT/tools/scripts/dash-collect.sh"; then
  ok "dash-collect.sh: рядок збирача roles у COLLECTORS"
else
  bad "dash-collect.sh: немає рядка «roles|dash-roles.sh|Довідка: ролі й моделі|tools/scripts/dash-roles.sh|3600» у COLLECTORS"
fi
if grep -E 'key: "roles"' "$ROOT/tools/dashboard/index.html" | grep -q 'tab: "help"'; then
  ok "index.html: розділ roles — у вкладці «Довідка»"
else
  bad "index.html: немає { key: \"roles\", …, tab: \"help\" } у SECTIONS (одним рядком)"
fi

if ((fail == 0)); then
  echo "Прийнято."
  exit 0
fi
echo "НЕ прийнято."
exit 1
