#!/usr/bin/env bash
# dash-defects.test.sh — тест приймання збирача «Вади після рецензії» (смуга Gemini).
#
# ВАДА — помилка, що пройшла рецензію і потрапила в main (ADR-045 п.7–8). Запис вади —
# issue flatcraft з міткою `вада` і рядками в тілі:
#   Внесено в PR: #<n>
#   Клас: <клас з docs/promts/inputs/fail-classes/classes.tsv>
#   Виконавець: claude|gemini        (лише для гілок ai/*)
#
# ЩО ДОВОДИТЬ. tools/scripts/dash-defects.sh:
#   - розбирає запис (жирний, CRLF, номер без «#», «Класифікація:» не перехоплює «Клас:»);
#   - не рахує вадами: PR серед issue, `not_planned`, `duplicate`, вади з PR, якого немає,
#     який не злито чи злито не в main (останні три видно в переліку з причиною);
#   - рахує «вад на 10 злитих PR» разом, за автором і за рецензентом в ОДНОМУ вікні для вад
#     і для знаменника, і показує тих, у кого вад 0;
#   - рецензентів бере з усього журналу agy: лише «PR #n» на початку задачі, лише результат
#     «ok…», без тіней, без повторів, з екранованим «\|»;
#   - правило трьох рахує однією лічбою: рядки cases.tsv плюс вади, яких там ще немає;
#   - нічого не пише і нічого не публікує: задачу «Змінити процес» створює fail-classes.sh;
#   - збій gh, журналу чи реєстру — `error`, а не нуль вад; записів немає — `not_measured`.
#
# ЧОГО НЕ ДОВОДИТЬ. Що справжній gh відповідає так, як підставний; що запис вади називає
# справді той PR, який її вніс; що всі вади взагалі записано. Перше перевіряє yurii очима,
# друге й третє — той, хто записує ваду (git blame, а не пам'ять).
#
# Правити цей файл виконавцю задачі заборонено (orchestrator-autonomy.md §8 п.1).
#
# Запуск: bash tools/acceptance/dash-defects.test.sh  (вихід 0 — прийнято, 1 — ні, 2 — збій
# середовища)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${DASH_DEFECTS_UNDER_TEST:-$ROOT/tools/scripts/dash-defects.sh}"
SCHEMA_SH="$ROOT/tools/scripts/dash-schema.sh"
NOW=2026-12-21T12:00:00Z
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
  echo "✗ немає tools/scripts/dash-defects.sh"
  echo "НЕ прийнято."
  exit 1
fi

T="$(mktemp -d)" || exit 2
[[ -n "$T" && -d "$T" ]] || exit 2
trap 'rm -rf "$T"' EXIT

# ─── Фікстури ───────────────────────────────────────────────────────────────
# issue <номер> <state_reason|-> <тіло> [pr] → об'єкт issue, як у REST GitHub
issue() {
  jq -nc --argjson n "$1" --arg r "$2" --arg b "$3" --arg pr "${4:-}" \
    '{number: $n, title: ("Вада " + ($n | tostring)), body: $b,
      html_url: ("https://example.test/issues/" + ($n | tostring)),
      state: (if $r == "-" then "open" else "closed" end),
      state_reason: (if $r == "-" then null else $r end)}
     + (if $pr == "" then {} else {pull_request: {url: "https://example.test/pull"}} end)'
}
# pull <номер> <merged_at|-> <гілка> [<база>] → об'єкт PR
pull() {
  jq -nc --argjson n "$1" --arg m "$2" --arg h "$3" --arg b "${4:-main}" \
    '{number: $n, state: "closed", merged_at: (if $m == "-" then null else $m end),
      head: {ref: $h}, base: {ref: $b}}'
}

D="$T/data"
mkdir -p "$D"
{
  issue 11 - $'Що сталося: впало.\r\nВнесено в PR: #400\r\nКлас: no-caller\r\nВиконавець: gemini\r\n'
  issue 12 completed $'Класифікація: критична\n**Внесено в PR: #401**\n**Клас:** cmd-from-text'
  issue 13 - $'Внесено в PR: 40\nКлас: no-caller'
  issue 14 - $'Внесено в PR: #403\nКлас: no-caller'
  issue 15 - $'Внесено в PR: #404\nКлас: no-caller'
  issue 16 - $'Внесено в PR не знаю який #400\nКлас: no-caller'
  issue 17 not_planned $'Внесено в PR: #400\nКлас: no-caller'
  issue 18 duplicate $'Внесено в PR: #400\nКлас: no-caller'
  issue 19 - $'Внесено в PR: #400\nКлас: no-caller' pr
  issue 20 - $'Внесено в PR: #402\nКлас: новий клас\nВиконавець: gemini'
  issue 21 - $'Внесено в PR: #406\nКлас: no-caller\nВиконавець: claude'
  issue 22 - $'Внесено в PR: #999\nКлас: no-caller'
  issue 23 - $'Внесено в PR: #402'
} | jq -s . >"$D/issues.json"
{
  pull 40 2026-12-04T23:59:59Z claude/old
  pull 400 2026-12-06T10:00:00Z ai/x
  pull 401 2026-12-05T00:00:00Z claude/y
  pull 402 2026-12-10T10:00:00Z claude/z
  pull 403 - ai/w
  pull 404 2026-12-10T10:00:00Z claude/sub feat/epic
  pull 405 2026-12-11T10:00:00Z docs/d
  pull 406 2026-12-12T10:00:00Z ai/v
  pull 407 2026-12-13T10:00:00Z claude/k
  pull 408 2026-12-14T10:00:00Z claude/l
} | jq -s . >"$D/pulls.json"

# Журнал: архів і тека agy-stats/ поруч, як у docs/promts/inputs/.
J="$T/journal"
mkdir -p "$J/agy-stats"
HEAD_ROW='| Дата | Задача | Модель agy | Результат | Вердикт | Кейсів | Вигаданих фактів | Знахідок |'
SEP_ROW='| --- | --- | --- | --- | --- | --- | --- | --- |'
jr() { printf '| 2026-12-10 | %s | %s | %s | так | 1 / 0 | 0 | 0 |\n' "$1" "$2" "$3"; }
{
  echo "# Архів"
  echo
  echo "$HEAD_ROW"
  echo "$SEP_ROW"
  jr "PR #405 — рецензія основна" "Gemini 3.8 Flash (High)" "ok — межі чисті"
  jr "PR #40 — рецензія основна" "Gemini 3.8 Flash (High)" "ok — межі чисті"
  jr "PR #4000 — рецензія основна" "Чужа модель А" "ok — межі чисті"
  jr "Тест-кейси до PR #402 — роль Тест-інженер" "Чужа модель Б" "ok — межі чисті"
} >"$J/agy-stats.md"
{
  echo "$HEAD_ROW"
  echo "$SEP_ROW"
  jr "PR #400 — рецензія основна" "Gemini 4 Hydrogen (High)" "ok — межі чисті"
  jr "PR #400 — рецензія дельти" "Gemini 4 Hydrogen (High)" "ok — межі чисті"
  jr "PR #400 — тінь контрприкладів" "Тіньова модель А" "ok — межі чисті"
  jr "PR #400 — Тінь" "Тіньова модель Б" "ok — межі чисті"
  jr "PR #400 — погляд (у тіні)" "Тіньова модель В" "ok — межі чисті"
} >"$J/agy-stats/ai-x.md"
{
  echo "$HEAD_ROW"
  echo "$SEP_ROW"
  jr 'PR #400 — контрприклади: a \| b' "Gemini 4 Neon (Medium)" "ok — межі чисті"
  jr "PR #401 — рецензія основна" "Gemini 4 Hydrogen (High)" "ok (перевірив timeout і збій у curl)"
  jr "PR #401 — контрприклади" "Claude Sonnet 5.5 (High)" "збій — порожньо, а не ok"
  jr "PR #401 — контрприклади" "Claude Sonnet 5.5 (High)" "квота 429"
  jr "PR #407 (фікс регресії з PR #401) — рецензія" "Gemini 4 Neon (Medium)" "ok — межі чисті"
  jr "PR #402 — тіньовий іспит, рецензія основна" "Gemini 4 Hydrogen (High)" "ok — межі чисті"
  jr "PR #408 — рецензія основна" "Gemini 4 Hydrogen (High)" "ok — межі чисті"
} >"$J/agy-stats/claude-y-pr401.md"

# Реєстр класів: два випадки з тим самим посиланням — це два випадки; посилання на
# коментар у записі вади — та сама вада (№21), вдруге її не рахуємо.
F="$T/fail-classes"
mkdir -p "$F"
printf '%s\t%s\t%s\n' \
  no-caller "код є, запускає його ніщо" 285 \
  cmd-from-text "команда з тексту" - \
  two-cases "два випадки" - \
  four-cases "чотири випадки" - \
  no-cases "жодного випадку" - >"$F/classes.tsv"
c() { printf '2026-10-01\t%s\t%s\t%s\n' "$1" "$2" "$3"; }
{
  c no-caller а https://example.test/issues/285
  c no-caller б https://example.test/issues/285
  c no-caller в "https://example.test/issues/21#issuecomment-7"
  c cmd-from-text а https://example.test/issues/1
  c cmd-from-text б https://example.test/issues/2
  c two-cases а https://example.test/issues/3
  c two-cases б https://example.test/issues/4
  c four-cases а https://example.test/issues/5
  c four-cases б https://example.test/issues/6
  c four-cases в https://example.test/issues/7
  c four-cases г https://example.test/issues/8
} >"$F/cases.tsv"

# run <файл виводу> <аргументи…> — скрипт на фікстурах журналу й реєстру; $rc — код виходу
run() {
  local o="$1"
  shift
  DASH_DEFECTS_JOURNAL="${JOURNAL_FIX:-$J/agy-stats.md}" FAIL_CLASSES_DIR="${CLASSES_FIX:-$F}" \
    timeout 60 bash "$SCRIPT" --now "$NOW" "$@" >"$o" 2>"$o.err"
  rc=$?
}
valid() { [[ "$(bash "$SCHEMA_SH" validate "$1" 2>&1)" == ok ]]; }
# eq <назва> <файл> <вираз jq> <очікуваний compact JSON>
eq() {
  local got
  got="$(jq -cS "$3" "$2" 2>/dev/null)"
  if [[ "$got" == "$(jq -cnS "$4")" ]]; then
    ok "$1"
  else
    bad "$1
    очікував: $(jq -cnS "$4")
    отримав:  ${got:-<не JSON>}"
  fi
}

# ─── Основний прогін ────────────────────────────────────────────────────────
before="$(cat "$F"/* "$J/agy-stats.md" "$J"/agy-stats/* | cksum)$(find "$F" "$J" "$D" | LC_ALL=C sort | cksum)"
O="$T/main.json"
run "$O" --from "$D"
if [[ $rc -eq 0 ]] && valid "$O"; then
  ok "код 0, обгортка проходить dash-schema.sh validate"
else
  bad "rc=$rc або обгортка невалідна: $(head -c 400 "$O" "$O.err" 2>/dev/null)"
fi
eq "обгортка: defects, «Вади після рецензії», ok, measured, 3600 с" "$O" \
  '[.section, .title, .status, .origin, .interval_s]' '["defects", "Вади після рецензії", "ok", "measured", 3600]'
eq "вікно — з початку обліку, 2026-12-05" "$O" '.data.since' '"2026-12-05"'

eq "перелік вад: PR, автор, вікно, стан (issue 17, 18, 19 — не вади)" "$O" \
  '[.data.defects[] | [.number, .pr, .author, .in_window, .valid]] | sort' '[
    [11, 400, "A8:gemini", true, true],
    [12, 401, "claude", true, true],
    [13, 40, "claude", false, true],
    [14, 403, null, false, false],
    [15, 404, null, false, false],
    [16, null, null, false, false],
    [20, 402, "claude", true, true],
    [21, 406, "A8:claude", true, true],
    [22, 999, null, false, false],
    [23, 402, "claude", true, true]]'
eq "рядок вади несе назву й посилання з GitHub" "$O" \
  '.data.defects[] | select(.number == 11) | [.title, .url]' '["Вада 11", "https://example.test/issues/11"]'
eq "у невалідної вади є причина, у валідної — null" "$O" \
  '[.data.defects[] | (.valid and .reason == null) or ((.valid | not) and ((.reason // "") | length > 0))] | all' 'true'
reason() { jq -r --argjson n "$1" '.data.defects[] | select(.number == $n) | .reason' "$O" 2>/dev/null; }
# Формулювання причини вільне (#402 його не задає): має бути видно, про який PR мова.
check_reason() { # check_reason <номер issue> <номер PR>
  if [[ "$(reason "$1")" =~ (^|[^0-9])$2([^0-9]|$) ]]; then ok "причина №$1 називає PR $2"; else bad "причина №$1 — очікував номер PR $2, отримав «$(reason "$1")»"; fi
}
check_reason 14 403
check_reason 15 404
check_reason 22 999

eq "рецензенти: увесь журнал, без тіней, збоїв, повторів і чужих PR" "$O" \
  '[.data.defects[] | select(.valid) | [.number, (.reviewers | sort)]] | sort' '[
    [11, ["Gemini 4 Hydrogen (High)", "Gemini 4 Neon (Medium)"]],
    [12, ["Gemini 4 Hydrogen (High)"]],
    [13, ["Gemini 3.8 Flash (High)"]],
    [20, ["Gemini 4 Hydrogen (High)"]],
    [21, []],
    [23, ["Gemini 4 Hydrogen (High)"]]]'

eq "разом: 5 вад на 7 злитих PR — 7.1 на 10" "$O" \
  '.data.totals | [.defects, .merged, .per10]' '[5, 7, 7.1]'
eq "за автором: A8:* зведено в A8, автор без вад — з нулем" "$O" \
  '[.data.by_author[] | [.name, .defects, .merged, .per10]] | sort' \
  '[["A8", 2, 2, 10], ["claude", 3, 4, 7.5], ["інше:docs", 0, 1, 0]]'
eq "за рецензентом: у вікні, рецензент без вад — з нулем" "$O" \
  '[.data.by_reviewer[] | [.name, .defects, .merged, .per10]] | sort' \
  '[["Gemini 3.8 Flash (High)", 0, 1, 0], ["Gemini 4 Hydrogen (High)", 4, 4, 10], ["Gemini 4 Neon (Medium)", 1, 2, 5]]'

eq "клас: незареєстрований чи без рядка — null, але вада рахується в темпі" "$O" \
  '[.data.defects[] | select(.valid) | [.number, .class]] | sort' \
  '[[11, "no-caller"], [12, "cmd-from-text"], [13, "no-caller"], [20, null], [21, "no-caller"], [23, null]]'
eq "правило трьох: одна лічба cases.tsv + нові вади; поріг лише без задачі" "$O" \
  '[.data.classes[] | [.class, .cases, .task, .threshold]] | sort' \
  '[["cmd-from-text", 3, null, true], ["four-cases", 4, null, true], ["no-caller", 5, 285, false],
    ["no-cases", 0, null, false], ["two-cases", 2, null, false]]'
eq "to_register: валідні вади з класом, яких ще немає в cases.tsv" "$O" \
  '[.data.to_register[] | [.number, .class, .url]] | sort' \
  '[[11, "no-caller", "https://example.test/issues/11"], [12, "cmd-from-text", "https://example.test/issues/12"],
    [13, "no-caller", "https://example.test/issues/13"]]'
s="$(jq -r '.data.summary' "$O" 2>/dev/null)"
if [[ "$s" == *"5 вад"* && "$s" == *"7 PR"* && "$s" == *"7.1"* && "$s" == *"невалідних записів: 4"* ]]; then
  ok "summary словами: 5 вад, 7 PR, 7.1, невалідних записів: 4"
else
  bad "summary — отримав «$s»"
fi
if [[ "$before" == "$(cat "$F"/* "$J/agy-stats.md" "$J"/agy-stats/* | cksum)$(find "$F" "$J" "$D" | LC_ALL=C sort | cksum)" ]]; then
  ok "реєстр, журнал і вхідні дані не змінено, нових файлів немає"
else
  bad "скрипт щось записав у реєстр, журнал чи теку --from"
fi

# ─── Та сама відповідь у locale C (mawk і gawk читають кирилицю байтами) ─────
O2="$T/lc.json"
LC_ALL=C run "$O2" --from "$D"
# Порядок у масивах #402 не задає, тому порівнюємо вміст, а не байти.
sorted() { jq -cS 'walk(if type == "array" then sort else . end)' "$1" 2>/dev/null; }
if [[ -s "$O2" && "$(sorted "$O")" == "$(sorted "$O2")" ]]; then ok "LC_ALL=C — ті самі дані"; else bad "LC_ALL=C — вивід інший: $(jq -c '.data.by_reviewer' "$O2" 2>/dev/null)"; fi

# ─── --since зсуває вікно і для вад, і для знаменника ───────────────────────
O2="$T/since.json"
run "$O2" --from "$D" --since 2026-12-12
eq "--since 2026-12-12: 1 вада на 3 PR" "$O2" '[.data.since, .data.totals.defects, .data.totals.merged, .data.totals.per10]' '["2026-12-12", 1, 3, 3.3]'
eq "--since не чіпає правило трьох (воно за всю історію)" "$O2" '[.data.classes[] | select(.class == "no-caller") | .cases]' '[5]'
run "$O2" --from "$D" --since 2026-12-06
eq "--since 2026-12-06: 4 вади на 6 PR — 6.7, округлення до найближчого" "$O2" '[.data.totals.defects, .data.totals.merged, .data.totals.per10]' '[4, 6, 6.7]'
run "$O2" --from "$D" --since 2026-12-20
eq "у вікні жодного PR — per10 null, а не ділення на нуль" "$O2" '[.status, .data.totals.defects, .data.totals.merged, .data.totals.per10]' '["ok", 0, 0, null]'
run "$O2" --from "$D" --since вчора
if [[ $rc -eq 2 ]]; then ok "--since не дата — код 2"; else bad "--since не дата — код $rc замість 2"; fi
run "$O2" --from "$D" --зайве
if [[ $rc -eq 2 ]]; then ok "невідомий прапорець — код 2"; else bad "невідомий прапорець — код $rc замість 2"; fi

# ─── Записів вад немає — «не виміряно», а не зелений нуль ───────────────────
mkdir -p "$T/none"
cp "$D/pulls.json" "$T/none/"
echo '[]' >"$T/none/issues.json"
O2="$T/none.json"
run "$O2" --from "$T/none"
if valid "$O2" && [[ $rc -eq 0 && "$(jq -r .status "$O2")" == not_measured && "$(jq -r .data.summary "$O2")" == *"не записано"* ]]; then
  ok "жодного запису — not_measured і «не записано» в summary"
else
  bad "жодного запису — rc=$rc, $(head -c 300 "$O2")"
fi

# ─── Збій джерела — error, а не «вад немає» ─────────────────────────────────
is_error() { # is_error <назва> <файл>
  if [[ $rc -eq 0 ]] && valid "$2" && [[ "$(jq -r .status "$2")" == error ]] && ! grep -q SECRET "$2" "$2.err"; then
    ok "$1 — error, код 0, без сирого виводу"
  else
    bad "$1 — rc=$rc, $(head -c 300 "$2" "$2.err" 2>/dev/null)"
  fi
}
O2="$T/err.json"
CLASSES_FIX="$T/немає" run "$O2" --from "$D"
is_error "немає реєстру класів" "$O2"
JOURNAL_FIX="$T/немає.md" run "$O2" --from "$D"
is_error "немає журналу" "$O2"
cp -r "$J" "$T/journal-bad"
echo '| 2026-12-10 | PR #400 — SECRET | a | b | Модель | ok | так | 1 | 0 | 0 |' >>"$T/journal-bad/agy-stats/ai-x.md"
JOURNAL_FIX="$T/journal-bad/agy-stats.md" run "$O2" --from "$D"
is_error "рядок журналу зі зсунутими колонками" "$O2"
mkdir -p "$T/notjson"
cp "$D/issues.json" "$T/notjson/"
echo "SECRET не JSON" >"$T/notjson/pulls.json"
run "$O2" --from "$T/notjson"
is_error "pulls.json — не JSON" "$O2"

# ─── Через gh: ті самі дані сторінками ──────────────────────────────────────
# Підставний gh віддає по 3 об'єкти на сторінку: без --paginate — лише першу, з ним — усі,
# масив за масивом. Приймає лише GET двох списків; збій — за STUB_FAIL=issues|pulls.
# Мітку приймає полем (-X GET -f labels=вада) чи закодованою в URL: сиру кирилицю в URL
# справжній GitHub відхиляє (перевірено 2026-12-21).
mkdir -p "$T/bin"
cat >"$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
export LC_ALL=C
all="$*"
method=GET fields=0 pag=0 slurp=0 q="" path=""
[[ "$1" == api ]] || { echo "SECRET: лише gh api" >&2; exit 1; }
shift
while (($#)); do
  case "$1" in
    -X | --method) method="$2"; explicit=1; shift ;;
    --method=*) method="${1#*=}"; explicit=1 ;;
    -X?*) method="${1#-X}"; explicit=1 ;;
    --input | --input=*) echo "SECRET: тіло запиту заборонено: $all" >&2; exit 1 ;;
    -f | -F | --field | --raw-field) fields=1; path+="&$2"; shift ;;
    --paginate) pag=1 ;;
    --slurp) slurp=1 ;;
    -q | --jq) q="$2"; shift ;;
    -H | --header) shift ;;
    -*) ;;
    *[!\ -~]*) echo "SECRET: кирилиця в URL — справжній GitHub віддає не JSON" >&2; exit 1 ;;
    *) path="$1&$path" ;;
  esac
  shift
done
((fields)) && [[ -z "${explicit:-}" ]] && method=POST
[[ "$method" == GET ]] || { echo "SECRET: запис заборонено: $all" >&2; exit 1; }
printf '%s\n' "$path" >>"$STUB_LOG"
path="${path//%D0%B2%D0%B0%D0%B4%D0%B0/вада}"
path="${path//%d0%b2%d0%b0%d0%b4%d0%b0/вада}"
case "$path" in
  *repos/stjurik/flatcraft/issues[?\&]*) kind=issues ;;
  *repos/stjurik/flatcraft/pulls[?\&]*) kind=pulls ;;
  *) echo "SECRET: невідомий шлях $path" >&2; exit 1 ;;
esac
[[ "${STUB_FAIL:-}" == "$kind" ]] && { echo "SECRET-out"; echo "SECRET-err 403" >&2; exit 1; }
if [[ "$kind" == issues ]]; then
  [[ "$path" == *labels=вада* ]] || { echo "SECRET: без мітки" >&2; exit 1; }
  f='.'; [[ "$path" == *state=all* ]] || f='map(select(.state == "open"))'
else
  [[ "$path" == *state=closed* || "$path" == *state=all* ]] || { echo '[]'; exit 0; }
  f='.'; [[ "$path" == *base=main* ]] && f='map(select(.base.ref == "main"))'
fi
pages="$(jq -c "$f | [range(0; length; 3) as \$i | .[\$i:\$i + 3]] | .[]" "$STUB_DATA/$kind.json")"
((pag)) || pages="$(head -n 1 <<<"$pages")"
if ((slurp)); then jq -cs . <<<"$pages"
elif [[ -n "$q" ]]; then jq -r "$q" <<<"$pages"
else printf '%s\n' "$pages"; fi
STUB
chmod +x "$T/bin/gh"
export STUB_DATA="$D" STUB_LOG="$T/gh.log"
O2="$T/gh.json"
DASH_GH="$T/bin/gh" run "$O2"
# №15: з фільтром base=main PR #404 у відповіді немає взагалі — причина може бути іншою.
norm='.data | del(.defects[] | .reason)'
if [[ $rc -eq 0 ]] && valid "$O2" && [[ "$(jq -cS "$norm" "$O2")" == "$(jq -cS "$norm" "$O")" ]]; then
  ok "через gh (сторінки, лише GET) — ті самі дані, що з --from"
else
  bad "через gh — rc=$rc, відмінність: $(diff <(jq -S "$norm" "$O" 2>&1) <(jq -S "$norm" "$O2" 2>&1) | head -20) $(head -c 300 "$O2.err")"
fi
calls="$(wc -l <"$T/gh.log" 2>/dev/null || echo 0)"
if ((calls >= 2 && calls <= 3)); then
  ok "запитів gh: $calls — не по одному на ваду чи PR (тайм-аут збирача 10 с)"
else
  bad "запитів gh: $calls, очікував 2–3"
fi
STUB_FAIL=issues DASH_GH="$T/bin/gh" run "$O2"
is_error "gh упав на списку вад" "$O2"
STUB_FAIL=pulls DASH_GH="$T/bin/gh" run "$O2"
is_error "gh упав на списку PR" "$O2"
DASH_GH="$T/немає-gh" run "$O2"
if [[ $rc -eq 0 ]] && valid "$O2" && [[ "$(jq -r .status "$O2")" == not_measured ]]; then
  ok "gh немає — not_measured, код 0"
else
  bad "gh немає — rc=$rc, $(head -c 300 "$O2")"
fi

# ─── Типові шляхи: справжні журнал і реєстр репозиторію ─────────────────────
mkdir -p "$T/real"
issue 1 - $'Внесено в PR: #351\nКлас: no-caller' | jq -s . >"$T/real/issues.json"
pull 351 2026-12-05T10:00:00Z claude/a | jq -s . >"$T/real/pulls.json"
O2="$T/real.json"
env -u DASH_DEFECTS_JOURNAL -u FAIL_CLASSES_DIR \
  timeout 60 bash "$SCRIPT" --from "$T/real" --now "$NOW" >"$O2" 2>/dev/null
if [[ "$(jq -r '.status' "$O2" 2>/dev/null)" == ok ]] &&
  [[ "$(jq -r '.data.defects[0] | .class + "|" + (.reviewers | join(";"))' "$O2" 2>/dev/null)" == "no-caller|"*"Gemini 4 Hydrogen (High)"* ]]; then
  ok "без змінних середовища читає журнал і реєстр репозиторію (рецензенти PR #351)"
else
  bad "типові шляхи — $(head -c 300 "$O2" 2>/dev/null)"
fi

# ─── Підключено до пульта ───────────────────────────────────────────────────
if grep -qE '^[[:space:]]*"defects\|dash-defects\.sh\|Вади після рецензії\|tools/scripts/dash-defects\.sh\|3600"' "$ROOT/tools/scripts/dash-collect.sh"; then
  ok "dash-collect.sh: рядок збирача defects у COLLECTORS"
else
  bad "dash-collect.sh: немає рядка «defects|dash-defects.sh|Вади після рецензії|tools/scripts/dash-defects.sh|3600» у COLLECTORS"
fi
if grep -qE 'key: "defects", title: "Вади після рецензії"' "$ROOT/tools/dashboard/index.html"; then
  ok "сторінка пульта показує розділ defects"
else
  bad "tools/dashboard/index.html: немає { key: \"defects\", title: \"Вади після рецензії\" … } у SECTIONS"
fi

if ((fail == 0)); then
  echo "Прийнято."
  exit 0
fi
echo "НЕ прийнято."
exit 1
