#!/usr/bin/env bash
# dash-usage.test.sh — тест приймання збирача «Куди йде квота» (П-4 спринту 22.12,
# смуга Gemini).
#
# ЩО ДОВОДИТЬ. tools/scripts/dash-usage.sh рахує виклики за останні 7 днів із журналу
# рецензій: за роллю × моделлю × пулом і за PR. Невідому модель чи роль не губить і не
# приписує чужій. Журнал або реєстр не прочитано — error без часткових чисел. Чого
# журнал не бачить (виконавець A8, сесії Claude Code), те віджет називає словами.
#
# ЧОГО НЕ ДОВОДИТЬ. Що в журнал записано всі виклики: рядок потрапляє туди з merge PR, тож
# останні дні неповні. Тому розділ показує дату останнього рядка.
#
# Правити цей файл виконавцю задачі заборонено (orchestrator-autonomy.md §8 п.1).
#
# Запуск: bash tools/acceptance/dash-usage.test.sh  (вихід 0 — прийнято)
# Для мутантів зразка: DASH_USAGE_UNDER_TEST — збирач (лежить у теці з dash-schema.sh і
# journal-rules.sh), DASH_RENDER_UNDER_TEST — render.js.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${DASH_USAGE_UNDER_TEST:-$ROOT/tools/scripts/dash-usage.sh}"
RENDER="${DASH_RENDER_UNDER_TEST:-$ROOT/tools/dashboard/render.js}"
SCHEMA_SH="$ROOT/tools/scripts/dash-schema.sh"
fail=0
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}
for c in jq node git; do
  command -v "$c" >/dev/null || {
    echo "✗ немає $c"
    exit 2
  }
done
if [[ ! -r "$SCRIPT" ]]; then
  echo "✗ немає tools/scripts/dash-usage.sh"
  echo "НЕ прийнято."
  exit 1
fi
unset DASH_USAGE_JOURNAL DASH_USAGE_REGISTRY

T="$(mktemp -d)" || exit 2
[[ -n "$T" && -d "$T" ]] || exit 2
trap 'rm -rf "$T"' EXIT

# ─── Фікстури ───────────────────────────────────────────────────────────────
cat >"$T/registry.json" <<'JSON'
{
  "schema_version": 1,
  "pools": [
    { "id": "sub", "title": "Підписка", "usage_name": null },
    { "id": "g", "title": "agy «Gemini»", "usage_name": "Gemini Models" },
    { "id": "c", "title": "agy «Claude»", "usage_name": "Claude and GPT models" }
  ],
  "models": [
    { "id": "a", "title": "Модель <b>А</b>", "effort": "high", "pool": "g", "agy_id": "alpha-high", "journal": ["Alpha (High)", "Alpha Нова (High)"], "status": "active" },
    { "id": "b", "title": "Модель Б", "effort": "medium", "pool": "g", "agy_id": "beta-medium", "journal": ["Beta (Medium)"], "status": "active" },
    { "id": "c", "title": "Модель В", "effort": "high", "pool": "c", "agy_id": "gamma-high", "journal": ["Gamma (High)"], "status": "active" },
    { "id": "s", "title": "Модель В (сесія)", "effort": null, "pool": "sub", "agy_id": null, "journal": ["gamma (окрема сесія)"], "status": "active" }
  ],
  "roles": [], "assignments": [], "history": []
}
JSON
HEAD_ROW='| Дата | Задача | Модель agy | Результат | Вердикт підтверджений | Кейсів прийнято/відхилено | Вигаданих фактів (скільки / які) | Справжніх знахідок |'
SEP_ROW='| --- | --- | --- | --- | --- | --- | --- | --- |'
row() { printf '| %s | %s | %s | %s | ✅ | 1 / 0 | 0 | 0 |\n' "$1" "$2" "$3" "${4:-ok — один виклик}"; }
SECRET="zmist-$(printf 'y%.0s' {1..20})-комірки"
mkdir -p "$T/j/agy-stats"
{
  printf '# Архів\n\n%s\n%s\n' "$HEAD_ROW" "$SEP_ROW"
  row 2026-12-15 "PR #900 — рецензія основна" "Alpha (High)"
  row 2026-12-16 "PR #101 \`aa\` — Рецензія основна (ризиковий: дозволи й безпека), повторна після правок за контрприкладами" "Alpha (High)"
  row 2026-12-17 "PR #101 — контрприклади" "Beta (Medium)" "збій — timeout"
  row 2026-12-17 "PR #101 — контрприклади" "Beta (Medium)" "**збій**: порожній вивід"
} >"$T/j/agy-stats.md"
{
  printf '%s\n%s\n' "$HEAD_ROW" "$SEP_ROW"
  row 2026-12-20 "PR #101 — погляд на безпеку (виклик 2; виклик 1 — збій)" "Gamma (High)" "ok (виклик 1: збій)"
  row 2026-12-21 "PR #102 — Рецензія одна (правила-текст), див. PR #7 і a\\|b" "Alpha Нова (High)"
  row 2026-12-22 "PR #103 — рецензія постановки (ризикова задача) — роль контрприклади" "Beta (Medium)"
  row 2026-12-22 "PR #103 — контрприклади до постановки, редакція 2" "Beta (Medium)"
} >"$T/j/agy-stats/one.md"
{
  printf '%s\n%s\n' "$HEAD_ROW" "$SEP_ROW"
  row 2026-12-22 "PR #101 — КОНТРПРИКЛАДИ" "gamma (окрема сесія)"
  row 2026-12-22 "виклик без PR: чернетка hart-inbox #6 — роль Розвідник" "невідомо → Alpha (High)"
  row 2026-12-22 "виклик без PR: $SECRET" "Omega (Low)" "ok — $SECRET"
  row 2026-12-22 "PR #102 — рецензія основна" "невідомо"
  row 2026-12-21 "PR #105 — рецензія основна" "Beta (Medium)"
  row 2026-12-23 "PR #104 — рецензія основна" "Alpha (High)"
} >"$T/j/agy-stats/two.md"

NOW=2026-12-22T12:00:00Z
run() { # run <файл-виходу> [ENV=…]…
  local out="$1"
  shift
  env DASH_USAGE_JOURNAL="$T/j/agy-stats.md" DASH_USAGE_REGISTRY="$T/registry.json" "$@" \
    timeout 60 bash "$SCRIPT" --now "$NOW" >"$out" 2>"$out.err"
  rc=$?
}
valid() { [[ "$(bash "$SCHEMA_SH" validate "$1" 2>&1)" == ok ]]; }
is() { # is <назва> <файл> <фільтр jq> <очікуваний compact JSON>
  local got
  got="$(jq -c "$3" "$2" 2>/dev/null)"
  if [[ "$got" == "$4" ]]; then ok "$1"; else bad "$1 — очікував $4, маю ${got:-нічого}"; fi
}

# ─── 1. Підрахунок ──────────────────────────────────────────────────────────
O="$T/o1.json"
run "$O"
if [[ $rc -eq 0 ]] && valid "$O"; then ok "код 0, обгортка проходить dash-schema.sh validate"; else
  bad "rc=$rc або обгортка невалідна: $(head -c 300 "$O" "$O.err" 2>/dev/null)"
fi
is "обгортка: usage, назва, ok, measured, 3600 с" "$O" \
  '[.section, .title, .source, .status, .origin, .interval_s, .collected_at]' \
  '["usage","Куди йде квота: виклики за 7 днів","tools/scripts/dash-usage.sh","ok","measured",3600,"2026-12-22T12:00:00Z"]'
is "вікно — сьогодні й шість попередніх днів; 15.12 і завтрашній рядок не рахуються" "$O" \
  '[.data.window.from, .data.window.to, .data.total, .data.failed, .data.last_row]' '["2026-12-16","2026-12-22",12,2,"2026-12-22"]'
is "рядки: роль за текстом задачі, модель і пул за реєстром; порядок ролей сталий" "$O" \
  '[.data.rows[] | [.role, .title, .model, .effort, .pool, .calls, .failed]] | sort' \
  "$(jq -c 'sort' <<'JSON'
[["review","Основна рецензія","Модель <b>А</b>","high","agy «Gemini»",2,0],
 ["review","Основна рецензія","невідомо",null,null,1,0],
 ["review","Основна рецензія","Модель Б","medium","agy «Gemini»",1,0],
 ["counterexamples","Контрприклади","Модель Б","medium","agy «Gemini»",2,2],
 ["counterexamples","Контрприклади","Модель В (сесія)",null,"Підписка",1,0],
 ["security","Погляд на безпеку","Модель В","high","agy «Claude»",1,0],
 ["task_review","Рецензія постановки","Модель Б","medium","agy «Gemini»",2,0],
 ["scout","Розвідник","Модель <b>А</b>","high","agy «Gemini»",1,0],
 ["other","Інше","Omega (Low)",null,null,1,0]]
JSON
)"
is "порядок рядків: ролі одна за одною, у ролі — більше викликів вище" "$O" \
  '[.data.rows[] | [.role, .calls]]' \
  '[["review",2],["review",1],["review",1],["counterexamples",2],["counterexamples",1],["security",1],["task_review",2],["scout",1],["other",1]]'
is "пули — у порядку реєстру; виклики без відомого пулу — окремо, останніми" "$O" \
  '[.data.pools[] | [.pool, .calls]]' '[["Підписка",1],["agy «Gemini»",8],["agy «Claude»",1],[null,2]]'
is "PR — перший номер у задачі, більше викликів вище, за рівності новіший, null — після них" "$O" \
  '[.data.prs[] | [.pr, .calls]]' '[[101,5],[103,2],[102,2],[null,2],[105,1]]'
is "сума рядків, пулів і PR дорівнює total" "$O" \
  '.data | [([.rows[].calls] | add), ([.pools[].calls] | add), ([.prs[].calls] | add)] | unique' '[12]'
is "виконавець A8 — не виміряно, а не нуль" "$O" '.data.a8' '"not_measured"'
if ! grep -qF -- "$SECRET" "$O" "$O.err"; then ok "тексту клітинок «Задача» і «Результат» у розділі немає"; else bad "текст клітинки «Задача» чи «Результат» потрапив у розділ"; fi

# Межа доби — за UTC, хоч який пояс у системі: на схід від UTC вже завтра, на захід ще вчора.
O="$T/o1z.json"
for z in "2026-12-22T23:30:00Z UTC-9" "2026-12-22T00:30:00Z UTC+9"; do
  NOW="${z% *}"
  run "$O" TZ="${z#* }"
  is "вікно за UTC: $NOW у поясі ${z#* }" "$O" '[.data.window.from, .data.window.to, .data.total]' '["2026-12-16","2026-12-22",12]'
done
NOW=2026-12-22T12:00:00Z

# Решта слів, за якими визначається роль, і пул agy без викликів у непорожньому тижні.
mkdir -p "$T/k/agy-stats"
{
  printf '%s\n%s\n' "$HEAD_ROW" "$SEP_ROW"
  row 2026-12-22 "PR #1 — контрприклади на постановку" "Beta (Medium)"
  row 2026-12-22 "PR #1 — погляд безпеки, рецензія повна" "Beta (Medium)"
  row 2026-12-22 "PR #1 — рецензія повна, розбір за контрприкладами" "Beta (Medium)"
  row 2026-12-22 "PR #1 — рецензія дельти" "Beta (Medium)"
  row 2026-12-22 "PR #1 — звірка правок, роль Рев'юер" "Beta (Medium)"
} >"$T/k/agy-stats.md"
O="$T/o1k.json"
run "$O" DASH_USAGE_JOURNAL="$T/k/agy-stats.md"
is "ролі: «на постановку», «погляд безпеки», «рецензія повна», інша «рецензія…», «Рев'юер»" "$O" \
  '[.data.rows[] | [.role, .calls]]' '[["review",3],["security",1],["task_review",1]]'
is "пул agy без викликів видно нулем і тоді, коли тиждень не порожній" "$O" \
  '[.data.pools[] | [.pool, .calls]]' '[["agy «Gemini»",5],["agy «Claude»",0]]'

NOW=2027-02-01T00:00:00Z
O="$T/o2.json"
run "$O"
if [[ $rc -eq 0 ]] && valid "$O"; then ok "порожній тиждень: код 0, обгортка валідна"; else bad "порожній тиждень: rc=$rc або обгортка невалідна"; fi
is "порожній тиждень: вікно, нуль збоїв, виконавець A8 не виміряно" "$O" \
  '.data | [.window.from, .window.to, .failed, .a8]' '["2027-01-26","2027-02-01",0,"not_measured"]'
is "порожній тиждень: нулі для пулів agy, підписки немає, дата останнього рядка лишається" "$O" \
  '[.status, .data.total, .data.rows, .data.prs, [.data.pools[] | [.pool, .calls]], .data.last_row]' \
  '["ok",0,[],[],[["agy «Gemini»",0],["agy «Claude»",0]],"2026-12-23"]'
NOW=2026-12-22T12:00:00Z

# ─── 2. Чого не прочитано — error, без часткових чисел ──────────────────────
broken() { # broken <назва> <файл>
  if [[ $rc -eq 0 ]] && valid "$2" && ! grep -qF -- "$SECRET" "$2" "$2.err" &&
    [[ "$(jq -c '[.status, (.data | keys), (.data.error | type == "string" and length > 0)]' "$2" 2>/dev/null)" == '["error",["error"],true]' ]]; then
    ok "$1 — error із причиною, код 0, чисел немає"
  else
    bad "$1 — rc=$rc, $(head -c 200 "$2" 2>/dev/null)"
  fi
}
O="$T/o3.json"
run "$O" DASH_USAGE_JOURNAL="$T/немає.md"
broken "журналу немає" "$O"
cp -r "$T/j" "$T/j2"
echo "| 2026-12-22 | $SECRET | a | b | Alpha (High) | ok | ✅ | 1 / 0 | 0 | 0 |" >>"$T/j2/agy-stats/two.md"
run "$O" DASH_USAGE_JOURNAL="$T/j2/agy-stats.md"
broken "у рядку журналу зайва клітинка" "$O"
echo '{"models": [' >"$T/broken.json"
run "$O" DASH_USAGE_REGISTRY="$T/broken.json"
broken "реєстр зіпсовано" "$O"
run "$O" DASH_USAGE_REGISTRY="$T/немає.json"
broken "реєстру немає" "$O"

# ─── 3. Справжні файли, чужа тека, мілкий клон ──────────────────────────────
S="$T/shallow"
O="$T/o4.json"
if git clone -q --depth 1 -- "file://$ROOT" "$S" 2>/dev/null && [[ "$(git -C "$S" rev-parse --is-shallow-repository)" == true ]]; then
  cp "$SCRIPT" "$S/tools/scripts/dash-usage.sh" && cp "$ROOT/docs/promts/model-registry.json" "$S/docs/promts/model-registry.json" || exit 2
  start=$SECONDS
  (cd / && timeout 60 bash "$S/tools/scripts/dash-usage.sh" --now 2026-12-05T10:00:00Z >"$O" 2>"$O.err")
  rc=$?
  took=$((SECONDS - start))
  # Тиждень 29.11–05.12 уже закритий: журнал лише дописується, а цих рядків щонайменше 50.
  got="$(jq -c '[.status, (.data.total >= 50), any(.data.rows[]; .role == "review" and .model == "Gemini 4 Hydrogen"), any(.data.prs[]; .pr == 338)]' "$O" 2>/dev/null)"
  if [[ $rc -eq 0 ]] && valid "$O" && [[ "$got" == '["ok",true,true,true]' ]]; then
    ok "справжній журнал у мілкому клоні, запуск із чужої теки — тиждень до 05.12 пораховано"
  else
    bad "справжній журнал у мілкому клоні — rc=$rc, ${got:-нічого}: $(head -c 200 "$O.err" 2>/dev/null)"
  fi
  if ((took < 9)); then ok "справжній журнал — менше 9 с"; else bad "справжній журнал — $took с: dash-collect.sh обриває на 10-й"; fi
else
  echo "✗ не вдалося підготувати мілкий клон"
  exit 2
fi

# ─── 4. Віджет і підключення ────────────────────────────────────────────────
widget() { # widget <файл-обгортки> → HTML розділу
  node -e '
    const R = require(require("node:path").resolve(process.argv[1]));
    const env = JSON.parse(require("node:fs").readFileSync(process.argv[2], "utf8"));
    process.stdout.write(R.renderSection(env, Date.parse(env.collected_at), {}));
  ' "$RENDER" "$1" 2>/dev/null
}
body() { local h; h="$(widget "$1")"; [[ "$h" == *panel-b* ]] && printf '%s' "${h#*panel-b}"; }
# Слова без першої літери — щоб велика чи мала на початку не важила.
has() { # has <назва> <html> <рядок>…
  local s miss=""
  for s in "${@:3}"; do grep -qF -- "$s" <<<"$2" || miss+=" «$s»"; done
  if [[ -n "$2" && -z "$miss" ]]; then ok "$1"; else bad "$1 — немає$miss"; fi
}
raw() { grep -qE 'undefined|\bnull\b|NaN|\[object|not_measured|&quot;(role|calls|pool)&quot;|<b>А</b>' <<<"$1"; }
# Числа — такі, яких немає більше ніде в розділі: видно, що надруковано саме їх.
jq '.data.rows[0].calls = 4711 | .data.rows[2].failed = 3907 | .data.pools[1].calls = 5813 | .data.prs[0].calls = 6229 | .data.rows[1].pool = "Пул-рядка"' "$T/o1.json" >"$T/w1.json"
H="$(body "$T/w1.json")"
has "віджет: ролі, моделі, пули й PR з числами" "$H" "Основна рецензія" "Контрприклади" "Погляд на безпеку" "Рецензія постановки" \
  "Розвідник" "Інше" "Модель &lt;b&gt;А&lt;/b&gt;" "Модель Б" "Omega (Low)" "agy «Gemini»" "agy «Claude»" "#101" "#103" 4711 3907 5813 6229 "Пул-рядка"
has "віджет: сказано, чого журнал не бачить, і дату останнього рядка" "$H" "урнал" "иконавець A8" "есії Claude Code" "е виміряно" "2026-12-22" "ул невідомий" "ез PR"
if [[ -n "$H" ]] && ! raw "$H"; then ok "віджет: немає сирого HTML, JSON, null чи undefined"; else bad "віджет: сирий HTML, JSON, null або undefined"; fi
H="$(body "$T/o2.json")"
has "віджет, порожній тиждень: сказано, що викликів у журналі немає, і коли був останній" "$H" "емає" "2026-12-23"
if [[ -n "$H" ]] && ! raw "$H"; then ok "віджет, порожній тиждень: без null і undefined"; else bad "віджет, порожній тиждень: null, undefined або порожньо"; fi
run "$T/o5.json" DASH_USAGE_JOURNAL="$T/немає.md"
jq '.data.error = "причина-збою"' "$T/o5.json" >"$T/w5.json"
H="$(widget "$T/w5.json")"
if grep -qF "причина-збою" <<<"$H" && ! grep -qE 'undefined|\bnull\b|\bst-good\b' <<<"$H"; then ok "віджет без чисел показує причину, не зелений"; else bad "віджет без чисел: немає причини, є зелене або впав"; fi

if grep -qE '^[[:space:]]*"usage\|dash-usage\.sh\|Куди йде квота: виклики за 7 днів\|tools/scripts/dash-usage\.sh\|3600"' "$ROOT/tools/scripts/dash-collect.sh"; then
  ok "dash-collect.sh: рядок збирача usage у COLLECTORS"
else
  bad "dash-collect.sh: немає рядка «usage|dash-usage.sh|Куди йде квота: виклики за 7 днів|tools/scripts/dash-usage.sh|3600» у COLLECTORS"
fi
if grep -E 'key: "usage"' "$ROOT/tools/dashboard/index.html" | grep -q 'tab: "resources"'; then
  ok "index.html: розділ usage — у вкладці «Ресурси»"
else
  bad "index.html: немає { key: \"usage\", …, tab: \"resources\" } у SECTIONS (одним рядком)"
fi

if ((fail == 0)); then
  echo "Прийнято."
  exit 0
fi
echo "НЕ прийнято."
exit 1
