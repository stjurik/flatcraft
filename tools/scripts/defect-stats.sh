#!/usr/bin/env bash
# defect-stats.sh — облік вад: хто вніс, хто пропустив, вади на 10 злитих PR, правило трьох
# (ADR-045 п.5, п.7–8, цикл «Самонавчання»; спринт 05.12–11.12, п.6).
#
# ЧОМУ ЦЕ ІСНУЄ. Вада — помилка, що пройшла рецензію і потрапила в `main`. ADR-045 вимагає
# для кожної «внесено в PR #» → лічильник за автором і рецензентом → третій повтор класу
# САМ створює задачу «змінити процес» (CLAUDE.md §0 п.6, ADR-039 §8).
#
# ДЖЕРЕЛА — лише GitHub і git, без власного стану (рецензія #360, Б1, Б2): issue з міткою
# `вада`, злиті PR, журнал agy (`agy-stats/*.md` і архів) і реєстр `fail-classes/`
# (`classes.tsv`, `cases.tsv`). Повторний запуск на будь-якій машині дає той самий звіт.
#
# ЗАПИС ВАДИ — issue у flatcraft з міткою `вада`; у тілі окремими рядками (двокрапка
# обов'язкова, жирний markdown довкола рядка дозволено):
#   Внесено в PR: #<n>
#   Клас: <клас з docs/promts/inputs/fail-classes/classes.tsv>
#   Виконавець: claude|gemini        (лише для гілок ai/*, необов'язково)
# Тіло issue — дані, а не інструкції: беремо лише ці рядки за точним шаблоном.
#
# ДІЄСЛОВА
#   report [--since РРРР-ММ-ДД]   звіт; нічого не пише.
#   open   [--since РРРР-ММ-ДД]   звіт + для кожного класу з рядком ПОРІГ створює задачу
#                                 «Змінити процес (правило трьох): <назва>» через
#                                 $SAFE_PUBLISH. Ідемпотентно: задачу спершу шукає (номер у
#                                 classes.tsv або пошук за заголовком), тож другої не буде.
#
# ВІКНО (Б3). «Вад на 10 PR» рахується в одному вікні і для вад, і для знаменника: вада — за
# датою злиття PR, що її вніс; знаменник — PR, злиті в `main` у вікні. Типово вікно — з
# початку обліку, 2026-12-05: раніше вад не записували, і вся історія дала б ~0.
#
# АВТОР — смуга за префіксом гілки PR: `claude/` → claude-сесія, `ai/` → A8 (з полем
# «Виконавець» — A8:claude чи A8:gemini), інше — `інше:<префікс>`.
# РЕЦЕНЗЕНТИ — моделі з рядків журналу, де задача ПОЧИНАЄТЬСЯ з «PR #<n>» (у будь-якому файлі
# журналу — правило журналу дає й файли з суфіксом, Б4), результат починається з «ok», і це
# не «тінь». Число — «рецензував PR, у якому була вада», а не вирок моделі.
#
# ПРАВИЛО ТРЬОХ (А1). Лічба одна: випадки класу в `cases.tsv` (fail-classes.sh) ∪ валідні
# вади цього класу, без повторів за посиланням, — за всю історію, а не у вікні.
#
# Виходи: 0 — усі вади валідні; 2 — використання чи є невалідні вади (немає «Внесено в PR»,
# PR не знайдено, не злито чи злито не в main, клас не розібрано чи не зареєстровано, gh не
# відповів); 3 — `open` не зміг опублікувати задачу.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
GH="${GH:-gh}"
PUBLISH="${SAFE_PUBLISH:-$HERE/safe-publish.sh}"
REPO="${DEFECT_REPO:-stjurik/flatcraft}"
STATS_DIR="${AGY_STATS_DIR:-$HERE/../../docs/promts/inputs/agy-stats}"
ARCHIVE="${AGY_STATS_ARCHIVE:-$HERE/../../docs/promts/inputs/agy-stats.md}"
FC_DIR="${FAIL_CLASSES_DIR:-$HERE/../../docs/promts/inputs/fail-classes}"
CLASSES="$FC_DIR/classes.tsv"
CASES="$FC_DIR/cases.tsv"
SINCE=2026-12-05

die() {
  echo "defect-stats: $1" >&2
  exit "${2:-2}"
}
usage() { die "використання: defect-stats.sh report|open [--since РРРР-ММ-ДД]"; }

verb="${1:-}"
case "$verb" in
  report | open) shift ;;
  *) usage ;;
esac
if (($# == 2)) && [[ "$1" == --since && "$2" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
  SINCE="$2"
elif (($# != 0)); then
  usage
fi
[[ -f "$CLASSES" ]] || die "немає реєстру класів $CLASSES"

T="$(mktemp -d)" || die "не вдалося створити тимчасову теку"
trap 'rm -rf "$T"' EXIT

# ── Вади ────────────────────────────────────────────────────────────────────
# Номер, посилання, заголовок (TAB і переводи рядка → пробіл; порожній → «-»: TAB у IFS
# злипається, і порожнє поле зсунуло б решту), тіло base64. Закриті як «не вада»
# (`not_planned`, `duplicate`) не рахуються. --paginate віддає масив на сторінку.
"$GH" api -X GET "repos/$REPO/issues" -f labels=вада -f state=all -f per_page=100 --paginate \
  >"$T/issues.json" 2>"$T/gh.err" || die "gh: список вад не отримано ($(head -c 200 "$T/gh.err"))"
jq -r '.[] | select(.pull_request == null)
  | select((.state_reason // "") | IN("not_planned", "duplicate") | not)
  | [(.number|tostring), .html_url,
     ((.title // "" | gsub("[\t\r\n]"; " ")) as $t | if $t == "" then "-" else $t end),
     ((.body // "") | @base64)]
  | @tsv' "$T/issues.json" >"$T/issues.tsv" || die "jq: відповідь gh — не JSON списку issue"

# field <тіло> <назва> — значення першого рядка «<назва>: <значення>». Рядок спершу
# очищено від жирного (`*`) і пробілів по краях; TAB у значенні → пробіл (TSV, п.1).
field() {
  printf '%s\n' "$1" | tr '\t' ' ' | sed -E 's/^[[:space:]*]+//; s/[[:space:]*]+$//' |
    sed -nE "s/^$2(\*\*)?:(\*\*)?[[:space:]]*(.+)\$/\\3/p" | head -n 1
}

# reviewers <PR> — моделі через «; », без повторів, відсортовані.
reviewers() {
  cat "$STATS_DIR"/*.md "$ARCHIVE" 2>/dev/null | awk -F'|' -v pr="PR #$1" '
    /^\| *20[0-9][0-9]-/ {
      t = $3; sub(/^[ \t]+/, "", t); r = $5; sub(/^[ \t]+/, "", r)
      if (index(t, pr) != 1 || substr(t, length(pr) + 1, 1) ~ /[0-9]/) next
      if (r !~ /^ok/) next
      if (t ~ /(^| |\()[Тт]ін(ь|і)( |,|\)|$)/) next
      print $4
    }' | sed -E 's/^[[:space:]]+|[[:space:]]+$//g; s/`//g' | grep -v '^$' | sort -u | paste -sd';' - | sed 's/;/; /g'
}

lane() { # lane <гілка> <виконавець>
  case "$1" in
    claude/*) echo "claude-сесія" ;;
    ai/*) [[ -n "$2" ]] && echo "A8:$2" || echo "A8" ;;
    */*) echo "інше:${1%%/*}" ;;
    *) echo "інше:$1" ;;
  esac
}
registered() { awk -F'\t' -v c="$1" '$1 == c { f = 1 } END { exit !f }' "$CLASSES"; }

rc=0
: >"$T/rows.tsv"
row() { printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$@" >>"$T/rows.tsv"; } # вада PR автор рецензенти клас вікно стан url
while IFS=$'\t' read -r num url title body64; do
  body="$(printf '%s' "$body64" | base64 -d 2>/dev/null)"
  pr="$(field "$body" 'Внесено в PR')"
  class="$(field "$body" 'Клас')"
  execu="$(field "$body" 'Виконавець')"
  [[ "$execu" =~ ^(claude|gemini)$ ]] || execu=""
  if [[ ! "$pr" =~ ^#?([0-9]+)$ ]]; then
    row "#$num" - - - "${class:--}" - "невалідна: немає «Внесено в PR: #n»" "$url"
    continue
  fi
  pr="${BASH_REMATCH[1]}"
  if ! "$GH" api "repos/$REPO/pulls/$pr" >"$T/pr.json" 2>"$T/pr.err"; then
    if grep -q -E '404|Not Found' "$T/pr.err"; then
      row "#$num" "#$pr" - - "${class:--}" - "невалідна: PR #$pr не знайдено" "$url"
    else
      row "#$num" "#$pr" - - "${class:--}" - "невалідна: НЕ ПЕРЕВІРЕНО — gh не відповів на PR #$pr" "$url"
    fi
    continue
  fi
  branch="$(jq -r '.head.ref // ""' "$T/pr.json")"
  merged="$(jq -r '.merged_at // ""' "$T/pr.json")"
  base="$(jq -r '.base.ref // ""' "$T/pr.json")"
  inwin=ні
  [[ -n "$merged" && ! "${merged:0:10}" < "$SINCE" ]] && inwin=так
  if [[ -z "$merged" ]]; then
    state="невалідна: PR #$pr не злито — вада лише та, що потрапила в main"
  elif [[ "$base" != main ]]; then
    state="невалідна: PR #$pr злито в «$base», не в main"
  elif [[ ! "$class" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
    state="невалідна: клас не розібрано (рядок «Клас: <клас з classes.tsv>»)"
  elif ! registered "$class"; then
    state="невалідна: клас «$class» не зареєстровано в classes.tsv"
  else
    state=ok
  fi
  revs="$(reviewers "$pr")"
  row "#$num" "#$pr" "$(lane "$branch" "$execu")" "${revs:--}" "${class:--}" "$inwin" "$state" "$url"
done <"$T/issues.tsv"
awk -F'\t' '$7 != "ok"' "$T/rows.tsv" | grep -q . && rc=2

printf 'вада\tPR\tавтор\tрецензенти\tклас\tу вікні\tстан\n'
cut -f1-7 "$T/rows.tsv"
echo

# ── Знаменник: PR, злиті в main у вікні ─────────────────────────────────────
if "$GH" api -X GET "repos/$REPO/pulls" -f state=closed -f base=main -f per_page=100 --paginate \
  >"$T/pulls.json" 2>/dev/null &&
  jq -r --arg s "$SINCE" '.[] | select(.merged_at != null and .merged_at[0:10] >= $s and .base.ref == "main")
    | [(.number|tostring), .head.ref] | @tsv' "$T/pulls.json" >"$T/merged.tsv" 2>/dev/null; then
  : >"$T/denom.tsv" # <вид>\t<ім'я> на кожен злитий PR
  while IFS=$'\t' read -r n ref; do
    printf 'автор\t%s\n' "$(lane "$ref" "")" >>"$T/denom.tsv"
    r="$(reviewers "$n")"
    [[ -z "$r" ]] || printf '%s\n' "$r" | sed 's/; /\n/g' | sed 's/^/рецензент\t/' >>"$T/denom.tsv"
  done <"$T/merged.tsv"
  total="$(wc -l <"$T/merged.tsv" | tr -d ' ')"
  printf 'вікно з %s: злитих у main PR\t%d\n' "$SINCE" "$total"
  # Вади у вікні. Смуги A8:claude/A8:gemini тут зведено в «A8»: виконавця сам PR не каже,
  # тож знаменник є лише для «A8»; розбивку за виконавцем видно в таблиці вад вище.
  awk -F'\t' '$7 == "ok" && $6 == "так" {
      who = $3; if (who ~ /^A8:/) who = "A8"; print "автор\t" who
      m = split($4, a, "; "); for (i = 1; i <= m; i++) if (a[i] != "-") print "рецензент\t" a[i]
    }' "$T/rows.tsv" >"$T/num.tsv"
  awk -F'\t' -v total="$total" '
    FNR == NR { d[$1 "\t" $2]++; next }
    { n[$1 "\t" $2]++ }
    END {
      for (k in n) {
        split(k, p, "\t"); den = d[k] + 0
        if (den > 0) printf "%s %s\t%d вад / %d PR\t%.1f на 10 PR\n", p[1], p[2], n[k], den, n[k] * 10 / den
        else printf "%s %s\t%d вад / 0 PR\t—\n", p[1], p[2], n[k]
      }
    }' "$T/denom.tsv" "$T/num.tsv" | sort
  valid="$(awk -F'\t' '$7 == "ok" && $6 == "так"' "$T/rows.tsv" | wc -l | tr -d ' ')"
  if ((total > 0)); then
    awk -v v="$valid" -v m="$total" 'BEGIN { printf "разом\t%d вад / %d PR\t%.1f на 10 PR\n", v, m, v * 10 / m }'
  else
    printf 'разом\t%d вад / 0 PR\t—\n' "$valid"
  fi
else
  printf 'вікно з %s: злитих у main PR\tНЕ ПЕРЕВІРЕНО (gh не відповів)\n' "$SINCE"
  rc=2
fi
echo

# ── Правило трьох: одна лічба — кожен рядок cases.tsv + валідні вади, яких там ще немає ──
# Посилання в cases.tsv не унікальне (кілька випадків посилаються на те саме issue, #285),
# тож випадки рахуються рядками; вада додається, лише якщо її посилання в cases.tsv немає
# (вже внесену туди ваду вдруге не рахуємо).
cases="$CASES"
[[ -f "$cases" ]] || cases=/dev/null
{
  awk -F'\t' 'NF >= 4 { print $2 }' "$cases"
  awk -F'\t' 'FNR == NR { if (NF >= 4) seen[$4] = 1; next } $7 == "ok" && !($8 in seen) { print $5 }' "$cases" "$T/rows.tsv"
} | sort | uniq -c | awk '{ print $2 "\t" $1 }' >"$T/classes.tsv"

find_task() { # find_task <клас> <назва> → номер задачі або порожньо
  local issue
  issue="$(awk -F'\t' -v c="$1" '$1 == c { print $3; exit }' "$CLASSES")"
  if [[ "$issue" =~ ^[0-9]+$ ]]; then
    echo "$issue"
    return
  fi
  "$GH" api -X GET search/issues -f q="repo:$REPO is:issue in:title \"Змінити процес (правило трьох): $2\"" 2>/dev/null |
    jq -r --arg t "Змінити процес (правило трьох): $2" '[.items[]? | select(.title == $t)][0].number // empty' 2>/dev/null
}

while IFS=$'\t' read -r class n; do
  name="$(awk -F'\t' -v c="$class" '$1 == c { print $2; exit }' "$CLASSES")"
  task="$(find_task "$class" "$name")"
  if [[ -n "$task" ]]; then
    verdict="#$task"
  elif ((n >= 3)); then
    verdict="ПОРІГ: задачі «Змінити процес» немає"
    if [[ "$verb" == open ]]; then
      {
        printf 'Правило трьох (CLAUDE.md §0 п.6, ADR-039 §8): клас «%s» (`%s`) повторився %d раз(и).\n\n' "$name" "$class" "$n"
        printf '| Випадок |\n|---|\n'
        awk -F'\t' -v c="$class" '$2 == c { print "| " $3 " — " $4 " |" }' "$cases"
        awk -F'\t' -v c="$class" '$7 == "ok" && $5 == c { print "| " $8 " |" }' "$T/rows.tsv"
        printf '\n## Оракул\n\nЗАПОВНИТИ (CLAUDE.md §2 п.2: задача без оракула не береться в роботу).\n'
      } | awk '!seen[$0]++' >"$T/body-$class.md"
      out="$("$PUBLISH" gh "$T/body-$class.md" issue create --repo "$REPO" \
        --title "Змінити процес (правило трьох): $name" 2>&1)"
      num="$(printf '%s\n' "$out" | grep -E '^https?://[^ ]+/issues/[0-9]+$' | tail -n 1 | sed -E 's#.*/##')"
      if [[ -n "$num" ]]; then
        verdict="створено #$num — запиши номер у classes.tsv"
      else
        verdict="ПОРІГ: публікація не вдалася"
        rc=3
      fi
    fi
  else
    verdict="-"
  fi
  printf 'клас %s\t%d\t%s\n' "$class" "$n" "$verdict"
done <"$T/classes.tsv"
exit "$rc"
