#!/usr/bin/env bash
# dash-inbox.test.sh — тест приймання збирача «Чекає на вас» (#166, смуга Gemini, пілот).
#
# ЩО ДОВОДИТЬ. tools/scripts/dash-inbox.sh --from <тека> складає розділ пульта `inbox`
# з відкритих PR flatcraft і записів hart-inbox з міткою `чекає-yurii` і впорядковує
# їх за правилом ADR-042 §7 (шість класів), джерела — за рішенням yurii 2026-11-15 і
# 2026-11-17 (hart-inbox замість #78; CLAUDE.md §0 п.4–5):
#   1 розблоковує інших — готовий PR, на який інший відкритий PR посилається рядком
#     «Merge після: #N», а сам він не чекає відкритого PR;
#   2 має термін — запис `чекає-yurii`, у назві «до РРРР-ММ-ДД[ ГГ:ХХ]», раніший термін
#     вгорі; запис «[рішення B …» без такого терміну — тут же, внизу класу, з why
#     «термін не розпізнано»;
#   3 решта готових PR — «Merge після» на вже не відкритий PR або без ланцюжка
#     (why «ланцюжок не вказано»);
#   4 рішення без терміну — запис `чекає-yurii` з назвою «[рішення …»;
#   5 ручні кроки — решта записів `чекає-yurii`;
#   6 чекає не на вас — draft, CI іде чи червоний, немає рецензії (review `pending` чи
#     `none`), чекає відкритого PR (і цикл «Merge після»).
# Готовий PR = не draft, checks success і рецензія (статус `review` на голові) success.
# PR, на який посилаються, але який сам не готовий чи сам чекає відкритого PR, — не клас 1,
# а клас 6. Why класу 1 називає, кого розблоковує («розблоковує #N»). Усередині класів 1,
# 3–6 — старіше (created_at) вгорі; у класі 2 термін порівнюється з годиною й хвилиною.
# Кожен рядок має непорожнє why.
#
# ЧОГО НЕ ДОВОДИТЬ. Що без --from скрипт правильно бере дані через gh: тут лише те,
# що без gh розділ чесно not_measured, а коли gh упав — error без сирого виводу gh.
# Збір через gh перевіряє рецензія і yurii очима.
#
# Правити цей файл виконавцю задачі заборонено (orchestrator-autonomy.md §8 п.1).
#
# Запуск: bash tools/acceptance/dash-inbox.test.sh  (вихід 0 — прийнято)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${DASH_INBOX_UNDER_TEST:-$ROOT/tools/scripts/dash-inbox.sh}"
SCHEMA_SH="$ROOT/tools/scripts/dash-schema.sh"
NOW=2026-12-16T12:00:00Z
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
  echo "✗ немає tools/scripts/dash-inbox.sh"
  echo "НЕ прийнято."
  exit 1
fi

T="$(mktemp -d)" || exit 2
[[ -n "$T" && -d "$T" ]] || exit 2
trap 'rm -rf "$T"' EXIT

# pr <number> <created_at-дата> <draft> <sha> [<рядок тіла>] → об'єкт PR
pr() {
  jq -nc --argjson n "$1" --arg d "$2" --argjson draft "$3" --arg sha "$4" --arg body "${5:-}" \
    '{number: $n, title: ("PR " + ($n | tostring)), draft: $draft,
      created_at: ($d + "T09:00:00Z"), html_url: ("https://example.test/pull/" + ($n | tostring)),
      body: ("Опис.\n" + $body + "\n"), head_sha: $sha}'
}
# rec <number> <created_at-дата> <назва> <мітки через кому> → запис hart-inbox
rec() {
  jq -nc --argjson n "$1" --arg d "$2" --arg t "$3" --arg l "$4" \
    '{number: $n, title: $t, created_at: ($d + "T09:00:00Z"),
      html_url: ("https://example.test/issues/" + ($n | tostring)), labels: ($l | split(","))}'
}

# ─── Основна фікстура: кожен клас ───────────────────────────────────────────
D="$T/main"
mkdir -p "$D"
{
  pr 101 2026-12-10 false s101
  pr 102 2026-12-09 false s102 "Merge після: #101"
  pr 103 2026-12-11 false s103 "Merge після: #90"
  pr 104 2026-12-08 false s104
  pr 105 2026-12-01 true s105
  pr 106 2026-12-02 false s106
  pr 107 2026-12-03 false s107
  pr 108 2026-12-04 false s108
  pr 109 2026-12-05 false s109
  pr 110 2026-12-06 false s110 "Merge після: #109"
  pr 111 2026-12-07 false s111 "Merge після: #109"
  pr 112 2026-12-08 false s112 "Merge після: #111"
} | jq -s . >"$D/prs.json"
jq -n '{
  s101: {checks: "success", review: "success"}, s102: {checks: "success", review: "success"},
  s103: {checks: "success", review: "success"}, s104: {checks: "success", review: "success"},
  s105: {checks: "success", review: "success"}, s106: {checks: "failure", review: "success"},
  s107: {checks: "pending", review: "success"}, s108: {checks: "success", review: "none"},
  s109: {checks: "success", review: "pending"}, s110: {checks: "success", review: "success"},
  s111: {checks: "success", review: "success"}, s112: {checks: "success", review: "success"}
}' >"$D/statuses.json"
{
  rec 51 2026-12-15 "[рішення B → ★ (а) до 2026-12-18 10:00] Перелік змінних" "чекає-yurii,справа"
  rec 52 2026-12-16 "[рішення B → ★ до 2026-12-17] Порядок етапів" "чекає-yurii"
  rec 59 2026-12-16 "[рішення B → ★ до 2026-12-18 09:30] Той самий день, раніше" "чекає-yurii"
  rec 53 2026-12-14 "[рішення B → ★ до п'ятниці] Формат звіту" "чекає-yurii"
  rec 54 2026-12-13 "[рішення A] Незворотний крок" "чекає-yurii,справа"
  rec 55 2026-12-12 "[руки A8] Прибрати старі дерева" "чекає-yurii,справа"
  rec 56 2026-12-10 "Записати пароль у сховище" "чекає-yurii"
  rec 57 2026-12-05 "[рішення A] Не yurii" "чекає-архітектора,справа"
  rec 58 2026-12-15 "Спринт 15.12–21.12" "спринт,в-роботі"
} | jq -s . >"$D/inbox.json"

O="$T/main.json"
timeout 30 bash "$SCRIPT" --from "$D" --now "$NOW" >"$O" 2>"$T/main.err"
rc=$?
if [[ $rc -eq 0 && "$(bash "$SCHEMA_SH" validate "$O" 2>&1)" == ok ]]; then
  ok "код 0, обгортка проходить dash-schema.sh validate"
else
  bad "rc=$rc або обгортка невалідна: $(head -c 400 "$O" "$T/main.err" 2>/dev/null)"
fi
if [[ "$(jq -r '[.section, .title, .status, .origin, .interval_s] | map(tostring) | join("|")' "$O" 2>/dev/null)" == "inbox|Чекає на вас|ok|measured|900" ]]; then
  ok "section inbox, «Чекає на вас», ok, measured, 900 с"
else
  bad "поля обгортки — $(jq -c '{section, title, status, origin, interval_s}' "$O" 2>/dev/null)"
fi

got="$(jq -r '[.data.items[] | "\(.class):\(.kind)#\(.number)"] | join(" ")' "$O" 2>/dev/null)"
want="1:pr#101 2:record#52 2:record#59 2:record#51 2:record#53 3:pr#104 3:pr#103 4:record#54 5:record#56 5:record#55 6:pr#105 6:pr#106 6:pr#107 6:pr#108 6:pr#109 6:pr#110 6:pr#111 6:pr#112 6:pr#102"
if [[ "$got" == "$want" ]]; then
  ok "порядок і класи — рівно за ADR-042 §7 (записи без «чекає-yurii» не показано)"
else
  bad "порядок і класи:
    очікував: $want
    отримав:  $got"
fi

why() { jq -r --arg k "$1" --argjson n "$2" '.data.items[] | select(.kind == $k and .number == $n) | .why' "$O" 2>/dev/null; }
check_why() { # check_why <kind> <number> <підрядок> <назва>
  local w
  w="$(why "$1" "$2")"
  if [[ -n "$w" && "$w" == *"$3"* ]]; then
    ok "why $1#$2 містить «$3» — $4"
  else
    bad "why $1#$2 — очікував «$3», отримав «$w» — $4"
  fi
}
check_why pr 101 "розблоковує #102" "кого розблоковує"
check_why record 53 "термін не розпізнано" "дата не у форматі РРРР-ММ-ДД не губиться"
check_why pr 104 "ланцюжок не вказано" "готовий PR без ланцюжка"
check_why pr 105 "draft" "draft не готовий"
check_why pr 106 "CI червоний" "червоний check"
check_why pr 107 "CI іде" "check ще йде"
check_why pr 108 "немає рецензії" "без статусу review"
check_why pr 102 "чекає #101" "чекає відкритого PR"
check_why pr 109 "немає рецензії" "review pending — теж немає рецензії"
check_why pr 110 "чекає #109" "посилається на неготовий PR — той не стає класом 1"
check_why pr 111 "чекає #109" "готовий, на нього посилаються, але сам чекає — не клас 1"
check_why pr 112 "чекає #111" "ланцюжок 112 → 111 → 109"
if [[ "$(jq -r '[.data.items[] | select((.why // "") == "")] | length' "$O" 2>/dev/null)" == 0 ]]; then
  ok "кожен рядок має непорожнє why"
else
  bad "є рядки без why"
fi
if [[ "$(jq -r '.data.items[] | select(.kind == "pr" and .number == 101) | .url + "|" + .title' "$O" 2>/dev/null)" == "https://example.test/pull/101|PR 101" ]] &&
  [[ "$(jq -r '.data.items[] | select(.kind == "record" and .number == 54) | .url' "$O" 2>/dev/null)" == "https://example.test/issues/54" ]]; then
  ok "рядки несуть url і назву з джерела"
else
  bad "url/назва рядків не з джерела"
fi

# ─── Цикл «Merge після» — не висне, обидва в класі 6 з «цикл» ──────────────
D="$T/cycle"
mkdir -p "$D"
{
  pr 201 2026-12-10 false s201 "Merge після: #202"
  pr 202 2026-12-11 false s202 "Merge після: #201"
} | jq -s . >"$D/prs.json"
jq -n '{s201: {checks: "success", review: "success"}, s202: {checks: "success", review: "success"}}' >"$D/statuses.json"
echo '[]' >"$D/inbox.json"
O="$T/cycle.json"
start=$SECONDS
timeout 30 bash "$SCRIPT" --from "$D" --now "$NOW" >"$O" 2>/dev/null
rc=$?
got="$(jq -r '[.data.items[] | "\(.class):\(.kind)#\(.number)"] | join(" ")' "$O" 2>/dev/null)"
if [[ $rc -eq 0 && "$got" == "6:pr#201 6:pr#202" ]] && [[ "$(jq -r '[.data.items[].why] | all(contains("цикл"))' "$O" 2>/dev/null)" == true ]]; then
  ok "цикл «Merge після» (201 ↔ 202) — обидва в класі 6 з «цикл», за $((SECONDS - start)) с"
else
  bad "цикл — rc=$rc, отримав «$got», why: $(jq -c '[.data.items[]?.why]' "$O" 2>/dev/null)"
fi

# ─── Порожньо — ok, items [] ────────────────────────────────────────────────
D="$T/empty"
mkdir -p "$D"
echo '[]' >"$D/prs.json"
echo '{}' >"$D/statuses.json"
echo '[]' >"$D/inbox.json"
O="$T/empty.json"
timeout 30 bash "$SCRIPT" --from "$D" --now "$NOW" >"$O" 2>/dev/null
rc=$?
if [[ $rc -eq 0 && "$(jq -r '.status + "|" + (.data.items | length | tostring)' "$O" 2>/dev/null)" == "ok|0" ]] &&
  [[ "$(bash "$SCHEMA_SH" validate "$O" 2>&1)" == ok ]]; then
  ok "нічого не чекає — status ok, items порожній"
else
  bad "порожній вхід — $(head -c 300 "$O" 2>/dev/null)"
fi

# ─── Без --from і без gh — not_measured, код 0 ──────────────────────────────
O="$T/nogh.json"
DASH_GH="$T/немає-gh" timeout 30 bash "$SCRIPT" --now "$NOW" >"$O" 2>/dev/null
rc=$?
if [[ $rc -eq 0 && "$(jq -r .status "$O" 2>/dev/null)" == not_measured ]] &&
  [[ "$(bash "$SCHEMA_SH" validate "$O" 2>&1)" == ok ]]; then
  ok "gh немає (DASH_GH на неіснуючий шлях) — not_measured, код 0"
else
  bad "без gh — rc=$rc, $(head -c 300 "$O" 2>/dev/null)"
fi

# ─── gh упав — error, код 0, сирого виводу gh ніде немає ────────────────────
mkdir -p "$T/bin"
printf '%s\n' '#!/usr/bin/env bash' 'echo "SECRET-gh-raw-out"; echo "SECRET-gh-raw-err" >&2; exit 1' >"$T/bin/gh-fail"
chmod +x "$T/bin/gh-fail"
O="$T/ghfail.json"
DASH_GH="$T/bin/gh-fail" timeout 30 bash "$SCRIPT" --now "$NOW" >"$O" 2>"$T/ghfail.err"
rc=$?
if [[ $rc -eq 0 && "$(jq -r .status "$O" 2>/dev/null)" == error ]] &&
  [[ "$(bash "$SCHEMA_SH" validate "$O" 2>&1)" == ok ]] &&
  ! grep -q SECRET "$O" "$T/ghfail.err"; then
  ok "gh упав — error, код 0, сирого виводу gh немає ні в обгортці, ні в stderr"
else
  bad "gh упав — rc=$rc, $(head -c 300 "$O" "$T/ghfail.err" 2>/dev/null)"
fi

# ─── Підключено в dash-collect.sh ────────────────────────────────────────────
if grep -qE '^[[:space:]]*"inbox\|dash-inbox\.sh\|Чекає на вас\|tools/scripts/dash-inbox\.sh\|900"' "$ROOT/tools/scripts/dash-collect.sh"; then
  ok "dash-collect.sh: рядок збирача inbox у COLLECTORS"
else
  bad "dash-collect.sh: немає рядка «inbox|dash-inbox.sh|Чекає на вас|tools/scripts/dash-inbox.sh|900» у COLLECTORS"
fi

if ((fail == 0)); then
  echo "Прийнято."
  exit 0
fi
echo "НЕ прийнято."
exit 1
