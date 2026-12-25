#!/usr/bin/env bash
# guards-plan.sh — які shell-тести job «Guard-скрипти» запускає на цій зміні.
#
# ЧОМУ. На 2026-12-21 job ішов 165 хвилин, решта CI — до 4. З 56 тестів десять забирали
# 156 хвилин, і їх чекав кожен PR, навіть продуктовий. Ці десять читають лише
# tools/, infra/, .github/ і .claude/, тож зміна сайту чи документа їхнього результату
# не міняє.
#
# ПРАВИЛО. Важкі тести пропускаємо, лише якщо КОЖЕН змінений файл лежить у SAFE_DIRS
# або є *.md у корені.
# Невідомий шлях, порожній або нечитаний перелік — запускаємо все. Легкі тести йдуть
# завжди. Новий *.test.sh сам потрапляє в легкі: важким його робить рядок у HEAVY.
#
# ЩО ТРИМАЄ ПРАВИЛО ЧЕСНИМ. У CI важкі тести йдуть на checkout БЕЗ цих файлів
# (sparse-checkout у ci.yml). Якщо важкий тест почне читати щось звідти, він
# почервоніє, а не пропуститься мовчки.
#
# Використання:
#   git diff --name-only --no-renames A...B | guards-plan.sh needs-heavy   → true|false
#   guards-plan.sh heavy-json                                             → JSON-масив імен
#   guards-plan.sh sparse                                                 → шаблони sparse-checkout
#   guards-plan.sh light <частина 1..N> <N>                               → імена, по рядку
set -euo pipefail

DIR="${GUARDS_DIR:-$(cd "$(dirname "$0")" && pwd)}"

HEAVY=(
  a8-queue
  a8-requeue
  a8-tick
  a8-tick-logic
  check-ansible-a8
  guard-destructive
  guard-destructive-tmpdir
  install-orchestrator-profile
  orch-gh
  orch-step-gh
  orchestrator-step
)

# Єдиний перелік: з нього і правило, і шаблони sparse-checkout для важких тестів у
# ci.yml та guards-nightly.yml (guards-plan.test.sh звіряє їх із `sparse`).
SAFE_DIRS=(apps packages workers docs)
SAFE="^($(IFS='|'; echo "${SAFE_DIRS[*]}"))/|^[^/]+\.md\$"

is_heavy() {
  local h
  for h in "${HEAVY[@]}"; do [[ "$h" == "$1" ]] && return 0; done
  return 1
}

case "${1:-}" in
  needs-heavy)
    n=0
    answer=false
    while IFS= read -r f || [[ -n "$f" ]]; do
      n=$((n + 1))
      # «..» у шляху чи лапки git (нелатинські імена) — не судимо, запускаємо все.
      if [[ ! "$f" =~ $SAFE || "$f" == *..* ]]; then answer=true; fi
    done
    ((n > 0)) || answer=true
    echo "$answer"
    ;;
  heavy-json)
    printf '['
    sep=''
    for h in "${HEAVY[@]}"; do
      printf '%s"%s"' "$sep" "$h"
      sep=','
    done
    printf ']\n'
    ;;
  sparse)
    echo '/*'
    printf '!/%s/\n' "${SAFE_DIRS[@]}"
    echo '!/*.md'
    ;;
  light)
    part="${2:?частина}"
    total="${3:?скільки частин}"
    [[ "$part" =~ ^[1-9][0-9]*$ && "$total" =~ ^[1-9][0-9]*$ ]] && ((part <= total)) ||
      { echo "guards-plan: частина $part з $total — хибні числа" >&2; exit 2; }
    i=0
    for t in "$DIR"/*.test.sh; do
      [[ -e "$t" ]] || { echo "guards-plan: у $DIR немає тестів" >&2; exit 2; }
      name="$(basename "$t" .test.sh)"
      is_heavy "$name" && continue
      if ((i % total == part - 1)); then echo "$name"; fi
      i=$((i + 1))
    done
    ;;
  *)
    echo "guards-plan: needs-heavy | heavy-json | sparse | light <частина> <N>" >&2
    exit 2
    ;;
esac
