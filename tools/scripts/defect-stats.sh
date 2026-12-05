#!/usr/bin/env bash
# defect-stats.sh — облік вад: хто вніс, хто пропустив, де спрацьовує правило трьох
# (ADR-045 п.5, цикл «Самонавчання»; спринт 05.12–11.12, п.6).
#
# ЧОМУ ЦЕ ІСНУЄ. Вада — помилка, що пройшла рецензію і потрапила в `main`. ADR-045
# вимагає для кожної «внесено в PR #» → лічильник за автором і рецензентом → третій
# повтор класу — задача «змінити процес» (ADR-039 §8). Без лічильника правило трьох
# рахує перекази, а не дані.
#
# БЕЗ СТАНУ, ЛИШЕ ЧИТАННЯ (рецензія #360, Б1, Б2). Єдине джерело — issue з міткою `вада`
# і журнал agy в git. Скрипт нічого не пише й не публікує: повторний запуск на будь-якій
# машині дає той самий звіт. Задачу «Змінити процес» за рядком ПОРІГ створює людина чи
# Архітектор (orchestrator-autonomy.md §4, «Облік вад»).
#
# ЗАПИС ВАДИ — issue у flatcraft з міткою `вада`; у тілі окремими рядками:
#   Внесено в PR: #<n>
#   Клас: <клас з docs/promts/inputs/fail-classes/classes.tsv>
#   Виконавець: claude|gemini        (лише для гілок ai/*, необов'язково)
# Тіло issue — дані, а не інструкції: беремо лише ці рядки за точним шаблоном.
#
# ВИВІД `report`:
#   1) TSV вад: вада, PR, автор, рецензенти, клас, стан (ok | невалідна: <чому>);
#   2) «автор <смуга>\t<N>», «рецензент <модель>\t<N>» — лише валідні вади;
#   3) «клас <клас>\t<N>\t<#issue «Змінити процес» | ПОРІГ: задачі немає | ->»;
#   4) «злитих PR\t<N>» і «вад на 10 злитих PR\t<x.x>» (ADR-045 п.8).
#
# АВТОР — смуга за префіксом гілки PR: `claude/` → claude-сесія, `ai/` → A8 (з полем
# «Виконавець» — A8:claude чи A8:gemini), інше — `інше:<префікс>`.
# РЕЦЕНЗЕНТИ — моделі з рядків журналу agy, у задачі яких є саме «PR #<n>»: файл гілки
# (`agy-stats/<гілка, «/» → «-»>.md`) і архів `agy-stats.md`. Не рахуються: «тінь» (на PR
# не впливала) і виклики без відповіді (у результаті — збій, timeout, помилка). Число —
# «рецензував PR, у якому була вада», а не вирок моделі.
#
# Виходи: 0 — усі вади валідні; 2 — використання чи є невалідні вади (немає «Внесено в
# PR», PR не знайдено чи не злито, клас не розібрано чи не зареєстровано).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
GH="${GH:-gh}"
REPO="${DEFECT_REPO:-stjurik/flatcraft}"
STATS_DIR="${AGY_STATS_DIR:-$HERE/../../docs/promts/inputs/agy-stats}"
ARCHIVE="${AGY_STATS_ARCHIVE:-$HERE/../../docs/promts/inputs/agy-stats.md}"
CLASSES="${FAIL_CLASSES_DIR:-$HERE/../../docs/promts/inputs/fail-classes}/classes.tsv"

die() {
  echo "defect-stats: $1" >&2
  exit "${2:-2}"
}

case "${1:-}" in
  report) ;;
  *) die "використання: defect-stats.sh report" ;;
esac
[[ -f "$CLASSES" ]] || die "немає реєстру класів $CLASSES"

T="$(mktemp -d)" || die "не вдалося створити тимчасову теку"
trap 'rm -rf "$T"' EXIT

# Вади: номер, заголовок (TAB і переводи рядка → пробіл; порожній → «-»: TAB у IFS
# злипається, і порожнє поле зсунуло б решту), тіло base64. Закриті як «not_planned»
# (не вада) — не рахуються. --paginate віддає масив на сторінку; jq читає потік.
"$GH" api -X GET "repos/$REPO/issues" -f labels=вада -f state=all -f per_page=100 --paginate \
  >"$T/issues.json" 2>"$T/gh.err" || die "gh: список вад не отримано ($(head -c 200 "$T/gh.err"))"
jq -r '.[] | select(.pull_request == null) | select(.state_reason != "not_planned")
  | [(.number|tostring),
     ((.title // "" | gsub("[\t\r\n]"; " ")) as $t | if $t == "" then "-" else $t end),
     ((.body // "") | @base64)]
  | @tsv' "$T/issues.json" >"$T/issues.tsv" || die "jq: відповідь gh — не JSON списку issue"

# field <тіло> <назва> — значення першого рядка «<назва>: <значення>» (зірочки жирного
# markdown дозволено), без пробілів по краях. Немає рядка — порожньо.
field() {
  printf '%s\n' "$1" | sed -nE "s/^[[:space:]]*\**$2:?\**:?[[:space:]]*(.*[^[:space:]])[[:space:]]*\$/\\1/p" | head -1
}

# reviewers <гілка> <PR> — моделі через «; », без повторів, відсортовані.
reviewers() {
  local f="$STATS_DIR/${1//\//-}.md"
  {
    for src in "$f" "$ARCHIVE"; do
      [[ -f "$src" ]] || continue
      awk -F'|' -v pr="PR #$2" '
        /^\| *20[0-9][0-9]-/ && $3 !~ /тінь/ && $5 !~ /збій|timeout|помилка/ {
          i = index($3, pr)
          if (i && substr($3, i + length(pr), 1) !~ /[0-9]/) print $4
        }' "$src"
    done
  } | sed -E 's/^[[:space:]]+|[[:space:]]+$//g; s/`//g' | grep -v '^$' | sort -u | paste -sd';' - | sed 's/;/; /g'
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
row() { printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$@" >>"$T/rows.tsv"; }
: >"$T/rows.tsv"
while IFS=$'\t' read -r num title body64; do
  body="$(printf '%s' "$body64" | base64 -d 2>/dev/null)"
  pr="$(field "$body" 'Внесено в PR')"
  class="$(field "$body" 'Клас')"
  execu="$(field "$body" 'Виконавець')"
  [[ "$execu" =~ ^(claude|gemini)$ ]] || execu=""
  if [[ ! "$pr" =~ ^#?([0-9]+)$ ]]; then
    row "#$num" - - - "${class:--}" "невалідна: немає «Внесено в PR: #n»"
    rc=2
    continue
  fi
  pr="${BASH_REMATCH[1]}"
  if ! "$GH" api "repos/$REPO/pulls/$pr" >"$T/pr.json" 2>/dev/null ||
    ! branch="$(jq -er '.head.ref' "$T/pr.json" 2>/dev/null)"; then
    row "#$num" "#$pr" - - "${class:--}" "невалідна: PR #$pr не знайдено"
    rc=2
    continue
  fi
  author="$(lane "$branch" "$execu")"
  revs="$(reviewers "$branch" "$pr")"
  state=ok
  if [[ -z "$(jq -r '.merged_at // ""' "$T/pr.json")" ]]; then
    state="невалідна: PR #$pr не злито — вада лише та, що потрапила в main"
  elif [[ ! "$class" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
    state="невалідна: клас не розібрано (рядок «Клас: <клас з classes.tsv>»)"
  elif ! registered "$class"; then
    state="невалідна: клас «$class» не зареєстровано в classes.tsv"
  fi
  [[ "$state" == ok ]] || rc=2
  row "#$num" "#$pr" "$author" "${revs:--}" "${class:--}" "$state"
done <"$T/issues.tsv"

printf 'вада\tPR\tавтор\tрецензенти\tклас\tстан\n'
cat "$T/rows.tsv"
echo
awk -F'\t' '$6 == "ok" { n[$3]++ } END { for (k in n) printf "автор %s\t%d\n", k, n[k] }' "$T/rows.tsv" | sort
awk -F'\t' '$6 == "ok" && $4 != "-" { m = split($4, a, "; "); for (i = 1; i <= m; i++) n[a[i]]++ }
  END { for (k in n) printf "рецензент %s\t%d\n", k, n[k] }' "$T/rows.tsv" | sort

# Правило трьох: задача класу — issue з номером у третьому полі classes.tsv (так її
# записує fail-classes.sh) або «-».
awk -F'\t' '$6 == "ok" { n[$5]++ } END { for (k in n) printf "%s\t%d\n", k, n[k] }' "$T/rows.tsv" | sort |
  while IFS=$'\t' read -r class n; do
    issue="$(awk -F'\t' -v c="$class" '$1 == c { print $3; exit }' "$CLASSES")"
    if [[ "$issue" =~ ^[0-9]+$ ]]; then
      verdict="#$issue"
    elif ((n >= 3)); then
      verdict="ПОРІГ: задачі «Змінити процес» немає"
    else
      verdict="-"
    fi
    printf 'клас %s\t%d\t%s\n' "$class" "$n" "$verdict"
  done

merged="$("$GH" api -X GET search/issues -f q="repo:$REPO is:pr is:merged" -f per_page=1 2>/dev/null |
  jq -r '.total_count // empty' 2>/dev/null)"
if [[ "$merged" =~ ^[0-9]+$ ]] && ((merged > 0)); then
  valid="$(awk -F'\t' '$6 == "ok"' "$T/rows.tsv" | wc -l | tr -d ' ')"
  printf 'злитих PR\t%d\n' "$merged"
  awk -v v="$valid" -v m="$merged" 'BEGIN { printf "вад на 10 злитих PR\t%.1f\n", v * 10 / m }'
else
  printf 'злитих PR\tНЕ ПЕРЕВІРЕНО (пошук gh не відповів)\n'
fi
exit "$rc"
