#!/usr/bin/env bash
# model-registry.test.sh — реєстр ролей і моделей (docs/promts/model-registry.json) не
# розходиться з правилами й журналом.
#
# ЧОМУ. Реєстр читає пульт (вкладка «Довідка»), а норма живе текстом у
# orchestrator-autonomy.md §3.1. Дві копії без перевірки розійдуться: 01.12 Flash і Argon
# зникли з agy, і заміну вписували в кілька місць руками. Тому тут:
#   1. кожна модель журналу agy є в реєстрі рівно раз — нова модель робить CI червоним,
#      доки її не впишуть. «невідомо → X» — та сама X (непідтверджений виклик, його
#      рахує agy-stats-summary.sh), а мітка моделі на іспиті може випередити журнал;
#   2. моделі з таблиці §3.1 (id і мітка лога) = моделі Gemini з чинною роллю в реєстрі;
#   3. дати іспиту «з нуля» = MODEL_WINDOW_STARTS у agy-stats-summary.sh;
#   4. посилання всередині реєстру цілі, модель без ролі не чинна, а модель, якій роль
#      забрали, чинної ролі не має;
#   5. основний рецензент — іншої родини, ніж автор PR (CLAUDE.md §0 п.2).
#
# ЧОГО НЕ ДОВОДИТЬ. Що роль, дату чи посилання вписано правильно: це звіряє рецензент.
# Що модель справді є в `agy models`: тут agy не кличеться.
#
# Порядок рядків журналу не потрібен, тож мілкий клон CI годиться.
# Запуск: bash tools/scripts/model-registry.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
REGISTRY="$ROOT/docs/promts/model-registry.json"
RULES_DOC="$ROOT/docs/promts/orchestrator-autonomy.md"
SUMMARY="$HERE/agy-stats-summary.sh"
# shellcheck source=tools/scripts/journal-rules.sh
source "$HERE/journal-rules.sh"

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
T="$(mktemp -d)" || exit 2
trap 'rm -rf "$T"' EXIT

journal_rows "$ROOT/docs/promts/inputs/agy-stats.md" unordered >"$T/rows" || {
  echo "✗ журнал agy не прочитано"
  exit 2
}
# journal_models <рядки> — моделі журналу без префікса «невідомо →».
journal_models() {
  awk -F'|' '{ gsub(/^[ \t]+|[ \t]+$/, "", $4); print $4 }' "$1" |
    sed -E 's/^(Н|н)евідомо[[:space:]]*→[[:space:]]*//' | sort -u
}
journal_models "$T/rows" >"$T/journal-models"
[[ -s "$T/journal-models" ]] || {
  echo "✗ у журналі agy немає жодної моделі"
  exit 2
}
# Таблиця §3.1: колонки «--model» і «Мітка в лозі» рядків із моделлю Gemini → id<TAB>мітка.
awk -F'|' '/^### 3\.1\./ { on = 1; next } /^###? / { on = 0 }
  on && NF == 6 { id = $4; label = $5; gsub(/[ `]/, "", id); gsub(/^[ `]+|[ `]+$/, "", label)
    if (id ~ /^gemini-[a-z0-9.-]+$/) print id "\t" label }' "$RULES_DOC" | sort -u >"$T/table"
[[ -s "$T/table" ]] || {
  echo "✗ у §3.1 не знайдено таблиці моделей — змінився її вигляд, правте розбір тут"
  exit 2
}
sed -n 's/^MODEL_WINDOW_STARTS="${AGY_MODEL_WINDOW_STARTS:-\(.*\)}"$/\1/p' "$SUMMARY" |
  tr ';' '\n' | sort >"$T/windows"
[[ -s "$T/windows" ]] || {
  echo "✗ у agy-stats-summary.sh не знайдено MODEL_WINDOW_STARTS — правте розбір тут"
  exit 2
}

# problems <реєстр> — друкує порушення по рядку; порожньо — реєстр узгоджений.
problems() {
  local r="$1"
  jq -e . "$r" >/dev/null 2>&1 || {
    echo "не JSON"
    return
  }
  jq -r '
    def dups: group_by(.) | map(select(length > 1) | .[0]) | .[];
    . as $r
    | ($r.models | map({(.id): .}) | add) as $m
    | ([$r.roles[].id]) as $roles
    | ([$r.pools[].id]) as $pools
    | (["active", "exam", "retired"]) as $mstat
    | (if $r.schema_version != 1 then "schema_version не 1" else empty end),
      ([$r.models[].id] | dups | "модель \(.) — двічі"),
      ([$r.roles[].id] | dups | "роль \(.) — двічі"),
      ([$r.models[].journal[]] | dups | "мітка журналу «\(.)» — у двох моделей"),
      ([$r.models[].agy_id | values] | dups | "agy_id \(.) — двічі"),
      ($r.models[] | . as $x
        | (if ($x.pool as $p | $pools | index($p)) == null then "модель \($x.id): пулу \($x.pool) немає" else empty end),
          (if ($x.status as $s | $mstat | index($s)) == null then "модель \($x.id): статус \($x.status)" else empty end),
          (if ($x.family | IN("claude", "gemini") | not) then "модель \($x.id): родина \($x.family)" else empty end),
          ([$r.assignments[] | select(.model == $x.id and .status != "planned") | .status] | unique) as $a
        | (if $x.status == "retired" and ($a | length) > 0 then "модель \($x.id) без ролі, а призначення є" else empty end),
          (if $x.status == "active" and ($a | index("active")) == null then "модель \($x.id) чинна, а чинної ролі немає" else empty end),
          (if $x.status == "exam" and $a != ["exam"] then "модель \($x.id) на іспиті, а призначення — \($a)" else empty end)),
      ($r.assignments[]
        | (if ($m[.model] // null) == null then "призначення \(.role): моделі \(.model) немає" else empty end),
          (if (.role as $x | $roles | index($x)) == null then "призначення: ролі \(.role) немає" else empty end),
          (if (.status | IN("active", "exam", "planned") | not) then "призначення \(.role)/\(.model): статус \(.status)" else empty end),
          (if ((.decision.date // "") | test("^20[0-9]{2}-[0-9]{2}-[0-9]{2}$") | not) or ((.decision.ref // "") == "")
           then "призначення \(.role)/\(.model): немає дати чи посилання рішення" else empty end)),
      ($r.roles[] | .id as $id
        | [$r.assignments[] | select(.role == $id and .status != "planned") | .order] | sort
        | if . != [range(1; length + 1)] or length == 0 then "роль \($id): порядок \(.) — не 1..n" else empty end),
      ($r.assignments[] | select(.status == "active")
        | if .role == "review-claude-pr" and $m[.model].family == "claude" then "PR від Claude рецензує Claude (\(.model))"
          elif .role == "review-gemini-pr" and $m[.model].family == "gemini" then "PR від Gemini рецензує Gemini (\(.model))"
          else empty end),
      ($r.history[]
        | (if ($m[.from] // null) == null or ($m[.to] // null) == null then "історія \(.date): моделі \(.from) чи \(.to) немає" else empty end),
          (if (.role as $x | $roles | index($x)) == null then "історія \(.date): ролі \(.role) немає" else empty end),
          (. as $h | $r.assignments[] | select(.role == $h.role and .model == $h.from and .order == 1 and .status == "active")
            | "історія \($h.date): \($h.from) замінено, а в ролі \($h.role) вона перша"))
  ' "$r" 2>&1

  jq -r '.models[].journal[]' "$r" 2>/dev/null | sort -u >"$T/reg-journal"
  comm -23 "$T/journal-models" "$T/reg-journal" | sed 's/^/модель журналу agy поза реєстром: /'
  jq -r '.models[] | select(.status != "exam") | .journal[]' "$r" 2>/dev/null | sort -u >"$T/reg-expected"
  comm -13 "$T/journal-models" "$T/reg-expected" | sed 's/^/мітка реєстру, якої в журналі немає: /'

  jq -r '. as $r | .models[] | select(.family == "gemini" and .status == "active") | "\(.agy_id)\t\(.journal[0])"' \
    "$r" 2>/dev/null | sort -u >"$T/reg-table"
  comm -23 "$T/table" "$T/reg-table" | sed 's/^/у таблиці §3.1 є, у чинних реєстру немає: /'
  comm -13 "$T/table" "$T/reg-table" | sed 's/^/чинна в реєстрі, у таблиці §3.1 немає: /'

  jq -r '.models[] | select(.exam_from != null and .status != "exam") | "\(.journal[0])=\(.exam_from)"' \
    "$r" 2>/dev/null | sort >"$T/reg-windows"
  comm -3 "$T/windows" "$T/reg-windows" | sed 's/^\t*/іспит «з нуля» — розбіжність з agy-stats-summary.sh: /'
}

out="$(problems "$REGISTRY")"
if [[ -z "$out" ]]; then
  ok "реєстр узгоджений: $(wc -l <"$T/journal-models") моделей журналу, $(wc -l <"$T/table") моделі таблиці §3.1"
else
  bad "реєстр:"
  printf '    %s\n' "$out"
fi

# Непідтверджений виклик відомої моделі не робить чужий PR червоним, невідомої — робить.
printf '| 2026-12-22 | x | %s | y |\n' "невідомо → Gemini 4 Neon (Medium)" "Невідомо→Gemini Helium (High)" \
  "невідомо → Gemini 5 Нова (High)" >"$T/unk"
got="$(journal_models "$T/unk" | comm -23 - "$T/reg-journal")"
if [[ "$got" == "Gemini 5 Нова (High)" ]]; then
  ok "«невідомо → X» звіряється як X"
else
  bad "«невідомо → X» — поза реєстром: ${got:-нічого}, очікував лише «Gemini 5 Нова (High)»"
fi

# ─── Мутанти реєстру: кожне правило вище мусить когось ловити ────────────────
mutate() { # mutate <назва> <фільтр jq> <текст, який мусить бути серед порушень>
  local got
  if ! jq "$2" "$REGISTRY" >"$T/mut.json" 2>/dev/null || cmp -s <(jq -S . "$REGISTRY") <(jq -S . "$T/mut.json"); then
    bad "мутант «$1»: нічого не змінив"
    return
  fi
  got="$(problems "$T/mut.json")"
  if grep -qF -- "$3" <<<"$got"; then ok "мутанта вбито: $1"; else bad "мутант ВИЖИВ: $1 (порушення: ${got:-немає})"; fi
}
mutate "модель журналу не вписано" 'del(.models[] | select(.id == "sonnet-46-agy"))' "поза реєстром: Claude Sonnet 4.6"
mutate "мітка журналу з помилкою" '(.models[] | select(.id == "neon-medium").journal) = ["Gemini 4 Neon"]' "якої в журналі немає: Gemini 4 Neon"
mutate "мітка у двох моделей" '(.models[] | select(.id == "helium-high").journal) = ["Gemini 4 Neon (Medium)"]' "у двох моделей"
mutate "у §3.1 інша модель" '(.models[] | select(.id == "hydrogen-high").agy_id) = "gemini-4-carbon-high"' "у чинних реєстру немає: gemini-4-hydrogen-high"
mutate "дата іспиту розійшлась" '(.models[] | select(.id == "neon-medium").exam_from) = "2026-11-19"' "розбіжність з agy-stats-summary.sh"
mutate "призначення на невідому модель" '.assignments[0].model = "xx"' "моделі xx немає"
mutate "призначення на невідому роль" '.assignments[0].role = "xx"' "ролі xx немає"
mutate "рішення без посилання" '.assignments[0].decision.ref = ""' "немає дати чи посилання"
mutate "рішення без дати" '.assignments[0].decision.date = "20.12"' "немає дати чи посилання"
mutate "невідомий пул" '.models[1].pool = "xx"' "пулу xx немає"
mutate "Claude рецензує Claude" '(.assignments[] | select(.role == "review-claude-pr" and .order == 2).model) = "sonnet-session"' "PR від Claude рецензує Claude"
mutate "Gemini рецензує Gemini" '(.assignments[] | select(.role == "review-gemini-pr" and .order == 1).model) = "neon-medium"' "PR від Gemini рецензує Gemini"
mutate "дірка в ланцюжку" 'del(.assignments[] | select(.role == "counterexamples" and .order == 2))' "роль counterexamples: порядок"
mutate "роль без моделі" 'del(.assignments[] | select(.role == "tie-break"))' "роль tie-break: порядок"
mutate "знята модель лишилась у ролі" '(.assignments[] | select(.role == "tie-break").model) = "argon-medium"' "argon-medium без ролі, а призначення є"
mutate "чинна модель без ролі" '(.models[] | select(.id == "argon-high").status) = "active"' "argon-high чинна, а чинної ролі немає"
mutate "іспит без призначення" 'del(.assignments[] | select(.model == "helium-high"))' "helium-high на іспиті"
mutate "замінену модель повернуто першою" '(.history[] | select(.to == "hydrogen-high").from) = "hydrogen-high"' "замінено, а в ролі"
mutate "історія з невідомою моделлю" '.history[0].from = "xx"' "історія 2026-09-24: моделі xx"

((fail)) && {
  echo "FAIL"
  exit 1
}
echo "Усі тести пройдено."
