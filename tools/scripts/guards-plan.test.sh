#!/usr/bin/env bash
# guards-plan.test.sh — жоден тест не губиться, а сумнів завжди означає «запустити все».
# Запуск: tools/scripts/guards-plan.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PLAN="$HERE/guards-plan.sh"
CI="$HERE/../../.github/workflows/ci.yml"
NIGHTLY="$HERE/../../.github/workflows/guards-nightly.yml"
fail=0

check() { # назва, очікуване, фактичне
  if [[ "$2" == "$3" ]]; then echo "✓ $1"; else
    echo "✗ $1: очікував «$2», маю «$3»"
    fail=1
  fi
}
needs() { check "$1" "$2" "$(printf '%b' "$3" | bash "$PLAN" needs-heavy)"; }

needs "сайт, воркер і документи — без важких" false 'apps/web/a.tsx\npackages/db/b.ts\nworkers/cad/c.py\ndocs/x.md\nCLAUDE.md\n'
needs "скрипт серед продуктових файлів — усе" true 'apps/web/a.tsx\ntools/scripts/a8-tick-logic.sh\n'
needs "скрипт першим рядком — усе" true 'tools/scripts/orch-gh.sh\napps/web/a.tsx\n'
needs "останній рядок без переведення теж рахується" true 'apps/web/a.tsx\ninfra/ansible/a8.yml'
needs "сам план — усе" true 'tools/scripts/guards-plan.sh\n'
needs "будь-який скрипт — усе" true 'docs/x.md\ntools/scripts/agy-stats-summary.sh\n'
needs "*.md не в корені й не в docs — усе" true 'tools/README.md\n'
needs "infra — усе" true 'infra/compose/Caddyfile\n'
needs ".github — усе" true '.github/workflows/ci.yml\n'
needs ".claude — усе" true '.claude/settings.autonomous.json\n'
needs "хук lefthook — усе" true 'lefthook.yml\n'
needs "невідома тека — усе" true 'appsx/a.ts\n'
needs "ім'я в лапках git — усе" true '"docs/\\\\320\\\\267.md"\n'
needs "«..» у шляху — усе" true 'docs/../tools/x.sh\n'
needs "порожній перелік — усе" true ''

# Кожен *.test.sh — рівно в одному місці: або в одній із частин легких, або у важких.
total="$(sed -n 's/^ *GUARD_PARTS: *"\([0-9]*\)".*/\1/p' "$CI")"
[[ "$total" =~ ^[1-9][0-9]*$ ]] || { echo "✗ у ci.yml не знайдено GUARD_PARTS"; fail=1; total=1; }
got="$({
  for ((p = 1; p <= total; p++)); do bash "$PLAN" light "$p" "$total"; done
  bash "$PLAN" heavy-json | tr -d '[]"\n' | tr ',' '\n'
  echo
} | sort)"
want="$(for t in "$HERE"/*.test.sh; do basename "$t" .test.sh; done | sort)"
check "легкі + важкі = усі тести, без повторів" "$want" "$got"

[[ "$(bash "$PLAN" heavy-json)" == '["'*'"]' ]]
check "важких не нуль (порожня матриця зламала б job)" 0 "$?"

# Сам сторож — серед легких: у важких він мовчав би саме на тих PR, які пропускають важкі.
check "guards-plan іде на кожному PR" 1 "$(bash "$PLAN" light 1 1 | grep -cx guards-plan)"

check "heavy-json — масив імен наявних тестів" "" "$(bash "$PLAN" heavy-json | python3 -I -c '
import json, os, sys
bad = [n for n in json.load(sys.stdin) if not os.path.isfile(f"{sys.argv[1]}/{n}.test.sh")]
print(*bad)' "$HERE" 2>&1)"

# Перелік названо вдруге навмисно: розширити його (`tools/agy`, `infra/…`) чи спорожнити —
# означає пропускати важкі тести частіше, тож зміна мусить бути видима й тут.
check "безпечні лише чотири теки" "/* !/apps/ !/packages/ !/workers/ !/docs/ !/*.md" "$(bash "$PLAN" sparse | paste -sd' ')"

parts="$(sed -n 's/^ *part: *\[\(.*\)\].*/\1/p' "$CI" | tr -d ' ')"
check "матриця легких у ci.yml покриває всі частини" "$(seq -s, 1 "$total")" "$parts"

# sparse-checkout важких прибирає рівно те, що план дозволяє не перевіряти. Без
# `cone-mode: false` шаблони з «!» не діють, тож вимагаємо і його.
want_sparse="$(bash "$PLAN" sparse; echo 'sparse-checkout-cone-mode: false')"
for wf in "$CI" "$NIGHTLY"; do
  sparse="$(awk '/sparse-checkout: \|/{on=1; next} on && /^ *- /{exit} on{gsub(/^ +/, ""); print} on && /^sparse-checkout-cone-mode/{exit}' "$wf")"
  check "sparse-checkout у $(basename "$wf") збігається з планом" "$want_sparse" "$sparse"
done

bash "$PLAN" light 5 4 >/dev/null 2>&1
check "частина поза межами — помилка" 2 "$?"
bash "$PLAN" >/dev/null 2>&1
check "без команди — помилка" 2 "$?"

((fail == 0)) && echo "Усі тести пройдено." || echo "FAIL"
exit "$fail"
