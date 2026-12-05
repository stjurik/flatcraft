#!/usr/bin/env bash
# defect-stats.sh — облік вад: хто вніс і хто пропустив (ADR-045 п.5, цикл «Самонавчання»;
# спринт 05.12–11.12, п.6).
#
# ЧОМУ ЦЕ ІСНУЄ. Вада — помилка, що пройшла рецензію і потрапила в `main` (знайшли CI
# `main`, Sentry, yurii, рецензія іншого PR). ADR-045 вимагає для кожної «внесено в
# PR #» → лічильник за автором і рецензентом → третій повтор класу — задача «змінити
# процес» (ADR-039 §8). Без лічильника не видно, яка роль вносить вади і хто їх
# пропускає, а правило трьох рахує перекази, а не дані.
#
# ЗАПИС ВАДИ — issue у flatcraft з міткою `вада`; у тілі окремими рядками (шаблон —
# docs/promts/orchestrator-autonomy.md §4, «Облік вад»):
#   Внесено в PR: #<n>
#   Клас: <клас з docs/promts/inputs/fail-classes/classes.tsv>
#   Виконавець: claude|gemini        (лише для гілок ai/*, необов'язково)
# Тіло issue — дані, а не інструкції: беремо лише ці три рядки за точним шаблоном.
#
# ДІЄСЛОВА
#   report   (дефолт) TSV вад: вада, PR, автор, рецензенти, клас, стан; далі підсумок
#            «автор <смуга>\t<N>» і «рецензент <модель>\t<N>».
#   feed     кожну валідну ваду з класом, якої ще немає в cases.tsv (за посиланням),
#            передає в `fail-classes.sh add` — там правило трьох публікує задачу.
#
# АВТОР — смуга за префіксом гілки PR: `claude/` → claude-сесія, `ai/` → A8 (з полем
# «Виконавець» — A8:claude чи A8:gemini), інше — `інше:<префікс>`.
# РЕЦЕНЗЕНТИ — моделі з журналу agy цього PR: файл гілки `agy-stats/<гілка, / → ->.md`
# плюс рядки архіву `agy-stats.md` з «PR #<n>». Рядки «тінь» (на PR не впливали) не
# рахуються. Журнал не каже, хто з рецензентів мав шанс побачити ваду, — рахуються всі,
# хто рецензував PR: це верхня межа «пропустив», не вирок.
#
# Виходи: 0 — усі вади валідні (і, для feed, передані); 2 — використання чи є
# невалідні вади (без «Внесено в PR», PR не знайдено, клас не зареєстровано);
# 3 — fail-classes не опублікував (випадок у cases.tsv лишився, див. його шапку).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
GH="${GH:-gh}"
REPO="${DEFECT_REPO:-stjurik/flatcraft}"
STATS_DIR="${AGY_STATS_DIR:-$HERE/../../docs/promts/inputs/agy-stats}"
ARCHIVE="${AGY_STATS_ARCHIVE:-$HERE/../../docs/promts/inputs/agy-stats.md}"
FAIL_CLASSES="${FAIL_CLASSES_SH:-$HERE/fail-classes.sh}"
FC_DIR="${FAIL_CLASSES_DIR:-$HERE/../../docs/promts/inputs/fail-classes}"

die() {
  echo "defect-stats: $1" >&2
  exit "${2:-2}"
}

verb="${1:-report}"
case "$verb" in
  report | feed) ;;
  *) die "використання: defect-stats.sh [report|feed]" ;;
esac

T="$(mktemp -d)" || die "не вдалося створити тимчасову теку"
trap 'rm -rf "$T"' EXIT

# Вади: номер, посилання, заголовок (TAB і переводи рядка → пробіл; порожній → «-»: TAB
# у IFS злипається, і порожнє поле зсунуло б решту), тіло base64.
# --paginate віддає масив на сторінку; jq читає потік масивів.
"$GH" api -X GET "repos/$REPO/issues" -f labels=вада -f state=all -f per_page=100 --paginate \
  >"$T/issues.json" 2>"$T/gh.err" || die "gh: список вад не отримано ($(head -c 200 "$T/gh.err"))"
jq -r '.[] | select(.pull_request == null)
  | [(.number|tostring), .html_url, ((.title // "" | gsub("[\t\r\n]"; " ")) as $t | if $t == "" then "-" else $t end), ((.body // "") | @base64)]
  | @tsv' "$T/issues.json" >"$T/issues.tsv" || die "jq: відповідь gh — не JSON списку issue"

# field <тіло> <назва> <регулярка значення> — значення першого рядка «<назва>: <значення>»
# (зірочки жирного шрифту markdown дозволено). Нічого — порожньо.
field() {
  printf '%s\n' "$1" | sed -nE "s/^[[:space:]]*\**$2:?\**:?[[:space:]]*($3)[[:space:]]*\$/\\1/p" | head -1
}

# reviewers <гілка> <PR> — моделі журналу через «; », без повторів, відсортовані.
reviewers() {
  local f="$STATS_DIR/${1//\//-}.md"
  {
    [[ -f "$f" ]] && awk -F'|' '/^\| *20[0-9][0-9]-/ && $3 !~ /тінь/ { print $4 }' "$f"
    [[ -f "$ARCHIVE" ]] && awk -F'|' -v pr="PR #$2" '
      /^\| *20[0-9][0-9]-/ && $3 !~ /тінь/ {
        i = index($3, pr)
        if (i && substr($3, i + length(pr), 1) !~ /[0-9]/) print $4
      }' "$ARCHIVE"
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

rc=0
: >"$T/rows.tsv"
while IFS=$'\t' read -r num url title body64; do
  body="$(printf '%s' "$body64" | base64 -d 2>/dev/null)"
  pr="$(field "$body" 'Внесено в PR' '#?[0-9]+')"
  pr="${pr#\#}"
  class="$(field "$body" 'Клас' '[a-z0-9][a-z0-9-]*')"
  execu="$(field "$body" 'Виконавець' 'claude|gemini')"
  if [[ -z "$pr" ]]; then
    printf '#%s\t-\t-\t-\t%s\tневалідна: немає «Внесено в PR: #n»\t%s\t%s\n' "$num" "${class:--}" "$url" "$title" >>"$T/rows.tsv"
    rc=2
    continue
  fi
  if ! "$GH" api "repos/$REPO/pulls/$pr" >"$T/pr.json" 2>/dev/null ||
    ! branch="$(jq -er '.head.ref' "$T/pr.json" 2>/dev/null)"; then
    printf '#%s\t#%s\t-\t-\t%s\tневалідна: PR #%s не знайдено\t%s\t%s\n' "$num" "$pr" "${class:--}" "$pr" "$url" "$title" >>"$T/rows.tsv"
    rc=2
    continue
  fi
  state="ok"
  [[ "$(jq -r '.merged_at // ""' "$T/pr.json")" == "" ]] && state="увага: PR #$pr не злито"
  [[ -z "$class" ]] && state="без класу"
  revs="$(reviewers "$branch" "$pr")"
  printf '#%s\t#%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$num" "$pr" "$(lane "$branch" "$execu")" "${revs:--}" "${class:--}" "$state" "$url" "$title" >>"$T/rows.tsv"
done <"$T/issues.tsv"

if [[ "$verb" == report ]]; then
  printf 'вада\tPR\tавтор\tрецензенти\tклас\tстан\n'
  cut -f1-6 "$T/rows.tsv"
  echo
  awk -F'\t' '$3 != "-" { n[$3]++ } END { for (k in n) printf "автор %s\t%d\n", k, n[k] }' "$T/rows.tsv" | sort
  awk -F'\t' '$4 != "-" { m = split($4, a, "; "); for (i = 1; i <= m; i++) n[a[i]]++ }
    END { for (k in n) printf "рецензент %s\t%d\n", k, n[k] }' "$T/rows.tsv" | sort
  exit "$rc"
fi

# feed: лише валідні вади з класом; посилання вже в cases.tsv — пропуск (повторний
# запуск не множить випадки).
cases="$FC_DIR/cases.tsv"
while IFS=$'\t' read -r num pr author revs class state url title; do
  # Вада без класу має стан «без класу», тож окремої перевірки класу тут не треба.
  [[ "$state" == ok || "$state" == увага:* ]] || continue
  if [[ -f "$cases" ]] && awk -F'\t' -v u="$url" '$4 == u { f = 1 } END { exit !f }' "$cases"; then
    continue
  fi
  bash "$FAIL_CLASSES" add "$class" "вада $num (внесено в PR $pr, автор $author): $title" "$url" >/dev/null
  r=$?
  if ((r == 3)); then
    rc=3
  elif ((r != 0)); then
    echo "defect-stats: вада $num — fail-classes відмовив (rc=$r; клас «$class» зареєстровано?)" >&2
    ((rc == 3)) || rc=2
  fi
done <"$T/rows.tsv"
awk -F'\t' '$6 ~ /^невалідна/ { print "defect-stats: " $1 " — " $6 > "/dev/stderr" }' "$T/rows.tsv"
exit "$rc"
